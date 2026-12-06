classdef ComsolH5Archive
%COMSOLH5ARCHIVE Streaming, chunked, compressed HDF5 reader/writer for COMSOL results.
%
%   Manages self-describing HDF5 archives holding COMSOL model metadata,
%   evaluated parameters, probe/sweep tables (from mphtable), and per-geometry
%   3D volume / 2D surface near-field meshes and complex electric-field phasors
%   (from Option A mpheval).
%
%   HDF5 Hierarchy:
%     /                                 Root attrs: schema_version, model_file, ...
%     /parameters/                      Model parameters (names, values, units, ...)
%     /probes/<tableTag>/               Probe tables (data, headers, units)
%     /nearfield/summary/               Per-geometry table (geom_keys, period_nm, ...)
%     /nearfield/geom_<kkkk>/           One group per (P, D) mesh geometry:
%         lambda_nm                     [1 x N_wl] double
%         raman_shift_cm1               [1 x N_wl] double
%         <region>/                     e.g. "volume" or "surface"
%             coords                    [3 x N_nodes] single
%             elements                  [nV x N_elem] uint32 (1-based vertex indices)
%             element_indices           [1 x N_nodes] int32 (optional ve mapping)
%             E_re, E_im                [N_nodes x 3 x N_wl] single, chunked/deflated
%             EF_twofreq                [N_nodes x N_wl] single (optional derived field)
%
%   Note on MATLAB vs Python h5py array ordering:
%     MATLAB writes column-major datasets. A dataset of MATLAB shape
%     [N_nodes, 3, N_wl] appears in Python h5py as shape (N_wl, 3, N_nodes),
%     meaning chunking along the last MATLAB dimension (1 wavelength per chunk)
%     yields contiguous wavelength slices in both MATLAB and Python.
%
%   See also: exportComsolToH5, runComsolSweepToH5, computeTwoFreqEFFromFields

    methods (Static)

        function initArchive(h5File, meta)
        %INITARCHIVE Create or overwrite an HDF5 archive and write root metadata.
            arguments
                h5File (1,1) string
                meta (1,1) struct = struct()
            end

            h5Dir = fileparts(h5File);
            if strlength(h5Dir) > 0 && ~isfolder(h5Dir)
                mkdir(h5Dir);
            end
            if isfile(h5File)
                delete(h5File);
            end

            h5Char = char(h5File);
            fid = H5F.create(h5Char, 'H5F_ACC_TRUNC', 'H5P_DEFAULT', 'H5P_DEFAULT');
            H5F.close(fid);

            writeRootAttr(h5Char, "schema_version", "1.0");
            writeRootAttr(h5Char, "created_utc", string(datetime("now", "TimeZone", "UTC", "Format", "yyyy-MM-dd'T'HH:mm:ss'Z'")));
            writeRootAttr(h5Char, "matlab_order_note", "MATLAB column-major [N_nodes, 3, N_wl] maps to row-major (N_wl, 3, N_nodes) in h5py.");

            fn = string(fieldnames(meta));
            for i = 1:numel(fn)
                val = meta.(fn(i));
                if isstring(val) || ischar(val) || isnumeric(val) || islogical(val)
                    writeRootAttr(h5Char, fn(i), val);
                end
            end
        end

        function writeParameters(h5File, params)
        %WRITEPARAMETERS Store COMSOL mphevaluate parameter metadata under /parameters.
            arguments
                h5File (1,1) string
                params struct
            end

            if isempty(params)
                return;
            end

            h5Char = char(h5File);
            grp = '/parameters';
            ensureGroup(h5Char, grp);

            n = numel(params);
            names = strings(n, 1);
            values = nan(n, 1);
            units = strings(n, 1);
            defs = strings(n, 1);
            descrs = strings(n, 1);

            for i = 1:n
                if isfield(params, 'name'),  names(i) = string(params(i).name); end
                if isfield(params, 'value') && isnumeric(params(i).value) && isscalar(params(i).value)
                    values(i) = double(params(i).value);
                end
                if isfield(params, 'unit'),  units(i) = string(params(i).unit); end
                if isfield(params, 'def'),   defs(i) = string(params(i).def); end
                if isfield(params, 'descr'), descrs(i) = string(params(i).descr); end
            end

            replaceAndWriteString1D(h5Char, [grp '/names'], names);
            replaceAndWriteNumeric(h5Char, [grp '/values'], values, 'double', [min(n, 1024), 1], 4, false);
            replaceAndWriteString1D(h5Char, [grp '/units'], units);
            replaceAndWriteString1D(h5Char, [grp '/definitions'], defs);
            replaceAndWriteString1D(h5Char, [grp '/descriptions'], descrs);
        end

        function writeProbeTable(h5File, tableTag, tblStruct)
        %WRITEPROBETABLE Store a COMSOL mphtable struct under /probes/<tableTag>.
            arguments
                h5File (1,1) string
                tableTag (1,1) string
                tblStruct (1,1) struct
            end

            h5Char = char(h5File);
            ensureGroup(h5Char, '/probes');
            grp = ['/probes/' char(sanitizeH5Segment(tableTag))];
            ensureGroup(h5Char, grp);

            data = double(tblStruct.data);
            if isempty(data)
                data = zeros(0, 0);
            end
            [nr, nc] = size(data);
            chunk = [min(max(nr, 1), 4096), min(max(nc, 1), 64)];
            if nr > 0 && nc > 0
                replaceAndWriteNumeric(h5Char, [grp '/data'], data, 'double', chunk, 4, true);
            end

            if isfield(tblStruct, 'headers') && ~isempty(tblStruct.headers)
                headers = string(tblStruct.headers(:));
                replaceAndWriteString1D(h5Char, [grp '/headers'], headers);
            end
            if isfield(tblStruct, 'tag')
                h5writeatt(h5Char, grp, 'table_tag', char(string(tblStruct.tag)));
            else
                h5writeatt(h5Char, grp, 'table_tag', char(tableTag));
            end
            if isfield(tblStruct, 'filename') && ~isempty(tblStruct.filename)
                h5writeatt(h5Char, grp, 'source_filename', char(string(tblStruct.filename)));
            end
        end

        function initNearfieldRegion(h5File, geomKey, regionName, coords, elements, options)
        %INITNEARFIELDREGION Initialize geometry mesh and chunked E_re/E_im datasets.
            arguments
                h5File (1,1) string
                geomKey (1,1) string
                regionName (1,1) string
                coords (3,:) single
                elements (:,:) uint32
                options.ElementMap (1,:) int32 = int32.empty(1, 0)
                options.LambdaNm (1,:) double = double.empty(1, 0)
                options.RamanShiftCm1 (1,:) double = double.empty(1, 0)
                options.GeomMeta (1,1) struct = struct()
                options.RegionMeta (1,1) struct = struct()
                options.DeflateLevel (1,1) double {mustBeInteger, mustBeInRange(options.DeflateLevel, 0, 9)} = 4
                options.NodeChunk (1,1) double {mustBePositive, mustBeInteger} = 32768
            end

            h5Char = char(h5File);
            ensureGroup(h5Char, '/nearfield');
            geomGrp = ['/nearfield/' char(sanitizeH5Segment(geomKey))];
            ensureGroup(h5Char, geomGrp);

            if ~isempty(options.LambdaNm)
                nWl = numel(options.LambdaNm);
                replaceAndWriteNumeric(h5Char, [geomGrp '/lambda_nm'], double(options.LambdaNm(:)'), ...
                    'double', [1, min(nWl, 1024)], 4, false);
            else
                error("ComsolH5Archive:MissingWavelengths", ...
                    "LambdaNm must be non-empty when initializing a nearfield region.");
            end

            if ~isempty(options.RamanShiftCm1)
                nWl = numel(options.RamanShiftCm1);
                replaceAndWriteNumeric(h5Char, [geomGrp '/raman_shift_cm1'], double(options.RamanShiftCm1(:)'), ...
                    'double', [1, min(nWl, 1024)], 4, false);
            end

            writeGroupAttrs(h5Char, geomGrp, options.GeomMeta);

            regGrp = [geomGrp '/' char(sanitizeH5Segment(regionName))];
            ensureGroup(h5Char, regGrp);

            nNodes = size(coords, 2);
            nElem = size(elements, 2);
            nVert = size(elements, 1);

            if nNodes > 0
                replaceAndWriteNumeric(h5Char, [regGrp '/coords'], coords, 'single', ...
                    [3, min(nNodes, 65536)], options.DeflateLevel, true);
            end
            if nElem > 0 && nVert > 0
                replaceAndWriteNumeric(h5Char, [regGrp '/elements'], elements, 'uint32', ...
                    [nVert, min(nElem, 65536)], options.DeflateLevel, true);
            end
            if ~isempty(options.ElementMap)
                replaceAndWriteNumeric(h5Char, [regGrp '/element_indices'], options.ElementMap, 'int32', ...
                    [1, min(numel(options.ElementMap), 65536)], options.DeflateLevel, true);
            end

            % Pre-create chunked 3D [N_nodes x 3 x N_wl] real/imag field datasets
            nWl = numel(options.LambdaNm);
            if nNodes > 0 && nWl > 0
                nodeChunk = min(nNodes, options.NodeChunk);
                for dsLeaf = ["E_re", "E_im"]
                    dsPath = [regGrp '/' char(dsLeaf)];
                    deleteDatasetIfExists(h5Char, dsPath);
                    h5create(h5Char, dsPath, [nNodes, 3, nWl], ...
                        'Datatype', 'single', ...
                        'ChunkSize', [nodeChunk, 3, 1], ...
                        'Deflate', options.DeflateLevel, ...
                        'Shuffle', true);
                end
            end

            writeGroupAttrs(h5Char, regGrp, options.RegionMeta);
        end

        function writeNearfieldFieldBatch(h5File, geomKey, regionName, wlStartIdx, E_complexBatch)
        %WRITENEARFIELDFIELDBATCH Stream a batch of [N_nodes x 3 x nBatch] complex fields to HDF5.
            arguments
                h5File (1,1) string
                geomKey (1,1) string
                regionName (1,1) string
                wlStartIdx (1,1) double {mustBePositive, mustBeInteger}
                E_complexBatch (:,3,:)
            end

            h5Char = char(h5File);
            regGrp = ['/nearfield/' char(sanitizeH5Segment(geomKey)) '/' char(sanitizeH5Segment(regionName))];
            [nNodes, ~, nBatch] = size(E_complexBatch);
            if nNodes == 0 || nBatch == 0
                return;
            end

            startIdx = [1, 1, wlStartIdx];
            countVec = [nNodes, 3, nBatch];
            h5write(h5Char, [regGrp '/E_re'], single(real(E_complexBatch)), startIdx, countVec);
            h5write(h5Char, [regGrp '/E_im'], single(imag(E_complexBatch)), startIdx, countVec);
        end

        function writeNearfieldScalarField(h5File, geomKey, regionName, fieldName, values, options)
        %WRITENEARFIELDSCALARFIELD Write a derived [N_nodes x N_wl] scalar field (e.g. EF_twofreq).
            arguments
                h5File (1,1) string
                geomKey (1,1) string
                regionName (1,1) string
                fieldName (1,1) string
                values (:,:) single
                options.DeflateLevel (1,1) double {mustBeInteger, mustBeInRange(options.DeflateLevel, 0, 9)} = 4
                options.NodeChunk (1,1) double {mustBePositive, mustBeInteger} = 32768
                options.Attributes (1,1) struct = struct()
            end

            [nNodes, nWl] = size(values);
            if nNodes == 0 || nWl == 0
                return;
            end
            h5Char = char(h5File);
            regGrp = ['/nearfield/' char(sanitizeH5Segment(geomKey)) '/' char(sanitizeH5Segment(regionName))];
            dsPath = [regGrp '/' char(sanitizeH5Segment(fieldName))];
            chunk = [min(nNodes, options.NodeChunk), 1];
            replaceAndWriteNumeric(h5Char, dsPath, values, 'single', chunk, options.DeflateLevel, true);
            writeDatasetAttrs(h5Char, dsPath, options.Attributes);
        end

        function writeNearfieldSummary(h5File, summaryTbl)
        %WRITENEARFIELDSUMMARY Write geometry index table under /nearfield/summary.
            arguments
                h5File (1,1) string
                summaryTbl table
            end

            h5Char = char(h5File);
            ensureGroup(h5Char, '/nearfield');
            grp = '/nearfield/summary';
            ensureGroup(h5Char, grp);

            if height(summaryTbl) == 0
                return;
            end

            vars = string(summaryTbl.Properties.VariableNames);
            for i = 1:numel(vars)
                vn = vars(i);
                col = summaryTbl.(vn);
                dsPath = [grp '/' char(vn)];
                if isstring(col) || iscellstr(col)
                    replaceAndWriteString1D(h5Char, dsPath, string(col(:)));
                elseif isnumeric(col) || islogical(col)
                    vals = double(col(:));
                    replaceAndWriteNumeric(h5Char, dsPath, vals, 'double', [min(numel(vals), 1024), 1], 4, false);
                end
            end
        end

        function catalog = listArchive(h5File)
        %LISTARCHIVE Inspect root metadata, probe tables, and nearfield summary of an .h5 archive.
            arguments
                h5File (1,1) string
            end
            if ~isfile(h5File)
                error("ComsolH5Archive:FileNotFound", "HDF5 file not found: %s", h5File);
            end

            info = h5info(char(h5File));
            catalog = struct();
            catalog.h5File = h5File;
            catalog.rootAttributes = attrsToStruct(info.Attributes);
            catalog.probeTables = strings(0, 1);
            catalog.nearfieldGeometries = strings(0, 1);
            catalog.summary = table();

            grpNames = string({info.Groups.Name});
            if ismember("/probes", grpNames)
                pInfo = h5info(char(h5File), '/probes');
                for i = 1:numel(pInfo.Groups)
                    [~, nm] = fileparts(pInfo.Groups(i).Name);
                    catalog.probeTables(end+1, 1) = string(nm); %#ok<AGROW>
                end
            end

            if ismember("/nearfield", grpNames)
                nfInfo = h5info(char(h5File), '/nearfield');
                for i = 1:numel(nfInfo.Groups)
                    [~, nm] = fileparts(nfInfo.Groups(i).Name);
                    if nm == "summary"
                        catalog.summary = readSummaryTable(char(h5File), '/nearfield/summary');
                    else
                        catalog.nearfieldGeometries(end+1, 1) = string(nm); %#ok<AGROW>
                    end
                end
            end
        end

        function [tbl, rawHeaders] = readProbeTable(h5File, tableTag)
        %READPROBETABLE Read a probe table from /probes/<tableTag> into a MATLAB table.
            arguments
                h5File (1,1) string
                tableTag (1,1) string = "tbl52"
            end
            h5Char = char(h5File);
            grp = ['/probes/' char(sanitizeH5Segment(tableTag))];
            data = h5read(h5Char, [grp '/data']);
            rawHeaders = string(h5read(h5Char, [grp '/headers']));
            varNames = matlab.lang.makeUniqueStrings(matlab.lang.makeValidName(cellstr(rawHeaders)));
            tbl = array2table(data, 'VariableNames', varNames);
            tbl.Properties.VariableDescriptions = cellstr(rawHeaders);
        end

        function mesh = readNearfieldMesh(h5File, geomKey, regionName)
        %READNEARFIELDMESH Read mesh coordinates, simplex connectivity, and wavelength axis.
            arguments
                h5File (1,1) string
                geomKey (1,1) string
                regionName (1,1) string = "volume"
            end
            h5Char = char(h5File);
            geomGrp = ['/nearfield/' char(sanitizeH5Segment(geomKey))];
            regGrp = [geomGrp '/' char(sanitizeH5Segment(regionName))];

            mesh = struct();
            mesh.geomKey = geomKey;
            mesh.regionName = regionName;
            mesh.lambda_nm = double(h5read(h5Char, [geomGrp '/lambda_nm']));
            try
                mesh.raman_shift_cm1 = double(h5read(h5Char, [geomGrp '/raman_shift_cm1']));
            catch
                mesh.raman_shift_cm1 = [];
            end
            mesh.coords = double(h5read(h5Char, [regGrp '/coords']));
            mesh.elements = double(h5read(h5Char, [regGrp '/elements']));

            gInfo = h5info(h5Char, geomGrp);
            rInfo = h5info(h5Char, regGrp);
            mesh.geomAttributes = attrsToStruct(gInfo.Attributes);
            mesh.regionAttributes = attrsToStruct(rInfo.Attributes);
        end

        function E = readNearfieldFieldSlice(h5File, geomKey, regionName, wlIndices, options)
        %READNEARFIELDFIELDSLICE Read selected wavelength slice(s) [N_nodes x 3 x nSel] from HDF5.
            arguments
                h5File (1,1) string
                geomKey (1,1) string
                regionName (1,1) string = "volume"
                wlIndices (1,:) double {mustBePositive, mustBeInteger} = 1
                options.Precision (1,1) string {mustBeMember(options.Precision, ["double", "single"])} = "double"
            end

            h5Char = char(h5File);
            regGrp = ['/nearfield/' char(sanitizeH5Segment(geomKey)) '/' char(sanitizeH5Segment(regionName))];
            dsInfo = h5info(h5Char, [regGrp '/E_re']);
            sz = dsInfo.Dataspace.Size;
            nNodes = sz(1);
            nSel = numel(wlIndices);

            if isUniformUnitStride(wlIndices)
                startIdx = [1, 1, wlIndices(1)];
                countVec = [nNodes, 3, nSel];
                rePart = h5read(h5Char, [regGrp '/E_re'], startIdx, countVec);
                imPart = h5read(h5Char, [regGrp '/E_im'], startIdx, countVec);
            else
                rePart = zeros(nNodes, 3, nSel, 'single');
                imPart = zeros(nNodes, 3, nSel, 'single');
                for k = 1:nSel
                    w = wlIndices(k);
                    rePart(:, :, k) = h5read(h5Char, [regGrp '/E_re'], [1, 1, w], [nNodes, 3, 1]);
                    imPart(:, :, k) = h5read(h5Char, [regGrp '/E_im'], [1, 1, w], [nNodes, 3, 1]);
                end
            end

            if options.Precision == "double"
                E = complex(double(rePart), double(imPart));
            else
                E = complex(rePart, imPart);
            end
        end
    end
end

%% Local HDF5 Low-Level Helpers
function ensureGroup(h5Char, groupPath)
    fid = H5F.open(h5Char, 'H5F_ACC_RDWR', 'H5P_DEFAULT');
    cFid = onCleanup(@() H5F.close(fid));
    parts = strsplit(string(groupPath), "/");
    cur = "";
    for i = 1:numel(parts)
        if strlength(parts(i)) == 0
            continue;
        end
        cur = cur + "/" + parts(i);
        curChar = char(cur);
        if ~H5L.exists(fid, curChar, 'H5P_DEFAULT')
            gid = H5G.create(fid, curChar, 'H5P_DEFAULT', 'H5P_DEFAULT', 'H5P_DEFAULT');
            H5G.close(gid);
        end
    end
end

function deleteDatasetIfExists(h5Char, dsPath)
    fid = H5F.open(h5Char, 'H5F_ACC_RDWR', 'H5P_DEFAULT');
    cFid = onCleanup(@() H5F.close(fid));
    if H5L.exists(fid, dsPath, 'H5P_DEFAULT')
        H5L.delete(fid, dsPath, 'H5P_DEFAULT');
    end
end

function replaceAndWriteNumeric(h5Char, dsPath, data, dtype, chunk, deflateLvl, shuffleFlag)
    deleteDatasetIfExists(h5Char, dsPath);
    if deflateLvl > 0
        h5create(h5Char, dsPath, size(data), ...
            'Datatype', dtype, ...
            'ChunkSize', chunk, ...
            'Deflate', deflateLvl, ...
            'Shuffle', shuffleFlag);
    else
        h5create(h5Char, dsPath, size(data), 'Datatype', dtype);
    end
    h5write(h5Char, dsPath, cast(data, dtype));
end

function replaceAndWriteString1D(h5Char, dsPath, strVec)
    deleteDatasetIfExists(h5Char, dsPath);
    strCol = string(strVec(:));
    h5create(h5Char, dsPath, size(strCol), 'Datatype', 'string');
    h5write(h5Char, dsPath, strCol);
end

function writeRootAttr(h5Char, attrName, val)
    if isstring(val) && isscalar(val)
        val = char(val);
    elseif islogical(val)
        val = uint8(val);
    end
    h5writeatt(h5Char, '/', char(attrName), val);
end

function writeGroupAttrs(h5Char, grpPath, s)
    flds = string(fieldnames(s));
    for i = 1:numel(flds)
        v = s.(flds(i));
        if isempty(v)
            continue;
        elseif isstring(v)
            if isscalar(v)
                v = char(v);
            else
                v = char(strjoin(v, "; "));
            end
        elseif islogical(v)
            v = uint8(v);
        elseif ~isnumeric(v) && ~ischar(v)
            continue;
        end
        h5writeatt(h5Char, grpPath, char(flds(i)), v);
    end
end

function writeDatasetAttrs(h5Char, dsPath, s)
    writeGroupAttrs(h5Char, dsPath, s);
end

function s = attrsToStruct(attrArray)
    s = struct();
    for i = 1:numel(attrArray)
        nm = matlab.lang.makeValidName(attrArray(i).Name);
        s.(nm) = attrArray(i).Value;
    end
end

function tbl = readSummaryTable(h5Char, grpPath)
    sInfo = h5info(h5Char, grpPath);
    tbl = table();
    for i = 1:numel(sInfo.Datasets)
        dn = sInfo.Datasets(i).Name;
        val = h5read(h5Char, [grpPath '/' dn]);
        if iscellstr(val) || isstring(val)
            tbl.(dn) = string(val(:));
        else
            tbl.(dn) = val(:);
        end
    end
end

function out = sanitizeH5Segment(raw)
    out = regexprep(string(raw), "[^A-Za-z0-9_.\-]", "_");
    if strlength(out) == 0
        out = "unnamed";
    end
end

function tf = isUniformUnitStride(idx)
    if isempty(idx)
        tf = false;
    elseif isscalar(idx)
        tf = true;
    else
        tf = all(diff(idx) == 1);
    end
end
