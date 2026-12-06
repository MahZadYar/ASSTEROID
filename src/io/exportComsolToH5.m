function report = exportComsolToH5(modelOrPath, outputH5, options)
%EXPORTCOMSOLTOH5 Extract probe tables and Option A near-field meshes/phasors to HDF5.
%
%   report = exportComsolToH5(modelOrPath, outputH5, Name=Value) extracts
%   model parameters, COMSOL probe/evaluation tables (via mphtable), and
%   3D volume / 2D surface complex electric-field phasors on FEM mesh nodes
%   (via Option A mpheval) from a solved .mph file or LiveLink model object,
%   streaming slices directly into a compressed, chunked HDF5 archive.
%
%   Inputs:
%       modelOrPath - LiveLink COMSOL model object OR path to a .mph file
%       outputH5    - Destination .h5 file path
%
%   Name-Value Options:
%       Dataset           - Solution dataset tag (default: "" -> auto-detect via inspectComsolModel)
%       TableTags         - Table tags to export (default: string.empty -> auto-detect e.g. tbl52)
%       ExportRegions     - Regions to extract: subset of ["volume", "surface"] (default: ["volume", "surface"])
%       VolumeSelection   - Selection tag, label, or entity IDs for 3D volume (default: "sel9")
%       SurfaceSelection  - Selection tag, label, or entity IDs for 2D surface (default: "sel8")
%       VolumeExprs       - 3-element expressions for volume E-field (default: ["ewfd.Ex","ewfd.Ey","ewfd.Ez"])
%       SurfaceExprs      - 3-element expressions for surface E-field (default: ["Ex_air","Ey_air","Ez_air"])
%       OuterSolIndices   - "all" (default) | "last" | positive integer vector
%       WlIndices         - "all" (default) | positive integer vector of inner solnum indices
%       WlBatchSize       - Inner wavelengths evaluated per mpheval batch (default: 16)
%       Refine            - mpheval element refinement (default: 1)
%       Pattern           - mpheval point pattern: "lagrange" (default) | "gauss"
%       Smooth            - mpheval smoothing: "material" (default) | "internal" | "none" | "everywhere"
%       ComputeTwoFreqEF  - Also write two-frequency EF_twofreq dataset (default: true)
%       LambdaLaserNm     - Laser wavelength in nm for Raman shift & EF_twofreq (default: 785.0)
%       CouplingMode      - Passed to computeTwoFreqEFFromFields (default: "unconjugated")
%       DeflateLevel      - HDF5 gzip compression 0..9 (default: 4)
%       AppendMode        - Keep existing HDF5 archive and append/update geometries (default: false)
%       ComsolPath        - Passed to connectComsolLiveLink if modelOrPath is a path
%       Port              - LiveLink server port if modelOrPath is a path (default: 2036)
%       Reporter          - Optional ProgressReporter instance
%
%   Output:
%       report - Struct summarizing exported probes, geometries, wavelengths, and timing.
%
%   See also: connectComsolLiveLink, inspectComsolModel, ComsolH5Archive, runComsolSweepToH5

    arguments
        modelOrPath
        outputH5 (1,1) string
        options.Dataset (1,1) string = ""
        options.TableTags string = string.empty(0, 1)
        options.ExportRegions string = ["volume", "surface"]
        options.VolumeSelection = "sel9"
        options.SurfaceSelection = "sel8"
        options.VolumeExprs (1,3) string = ["ewfd.Ex", "ewfd.Ey", "ewfd.Ez"]
        options.SurfaceExprs (1,3) string = ["Ex_air", "Ey_air", "Ez_air"]
        options.OuterSolIndices = "all"
        options.WlIndices = "all"
        options.WlBatchSize (1,1) double {mustBePositive, mustBeInteger} = 16
        options.Refine (1,1) double {mustBePositive, mustBeInteger} = 1
        options.Pattern (1,1) string {mustBeMember(options.Pattern, ["lagrange", "gauss"])} = "lagrange"
        options.Smooth (1,1) string {mustBeMember(options.Smooth, ["material", "internal", "none", "everywhere"])} = "material"
        options.ComputeTwoFreqEF (1,1) logical = true
        options.LambdaLaserNm (1,1) double {mustBePositive} = 785.0
        options.CouplingMode (1,1) string = "unconjugated"
        options.DeflateLevel (1,1) double {mustBeInteger, mustBeInRange(options.DeflateLevel, 0, 9)} = 4
        options.AppendMode (1,1) logical = false
        options.ComsolPath (1,1) string = ""
        options.Port (1,1) double {mustBePositive, mustBeInteger} = 2036
        options.Reporter = []
    end

    tStart = tic;
    rep = options.Reporter;
    if isempty(rep)
        rep = ProgressReporter(Mode="silent");
    end

    modelPathLabel = "";
    if isstring(modelOrPath) || ischar(modelOrPath)
        modelPathLabel = string(modelOrPath);
        rep.start("Connect", sprintf("Connecting LiveLink and loading %s...", modelPathLabel));
        [session, model] = connectComsolLiveLink( ...
            ModelFile=modelPathLabel, ...
            ComsolPath=options.ComsolPath, ...
            Port=options.Port);
        cleanupSession = session; %#ok<NASGU>
        rep.complete("Connect", "Model loaded via LiveLink.");
    else
        model = modelOrPath;
        try
            [~, fn] = mphtags(model);
            modelPathLabel = string(fn);
        catch
        end
    end

    rep.start("Inspect", "Inspecting COMSOL datasets, tables, and solutions...");
    info = inspectComsolModel(model);
    dsetTag = options.Dataset;
    if strlength(dsetTag) == 0
        dsetTag = info.recommendedDataset;
    end
    if strlength(dsetTag) == 0
        error("exportComsolToH5:NoDataset", "No Solution dataset found in COMSOL model.");
    end

    solDet = findSolDetailForDataset(info, dsetTag);
    if ~options.AppendMode
        rootMeta = struct( ...
            "model_file", modelPathLabel, ...
            "length_unit", info.lengthUnit, ...
            "field_unit", "V/m", ...
            "source_dataset", dsetTag, ...
            "source_soltag", solDet.soltag, ...
            "num_outer_stored", solDet.numOuter, ...
            "num_inner_stored", solDet.numInner);
        ComsolH5Archive.initArchive(outputH5, rootMeta);
        if ~isempty(info.parameters)
            ComsolH5Archive.writeParameters(outputH5, info.parameters);
        end
    elseif ~isfile(outputH5)
        error("exportComsolToH5:AppendTargetMissing", ...
            "AppendMode=true requires existing HDF5 file: %s", outputH5);
    end

    % 1. Extract probe tables
    tblTags = resolveTargetTableTags(options.TableTags, info.tables);
    exportedTables = strings(0, 1);
    for i = 1:numel(tblTags)
        tg = tblTags(i);
        try
            tblData = mphtable(model, char(tg));
            ComsolH5Archive.writeProbeTable(outputH5, tg, tblData);
            exportedTables(end+1, 1) = tg; %#ok<AGROW>
        catch ME
            rep.warn("Probes", sprintf("Skipping table %s: %s", tg, ME.message));
        end
    end
    rep.complete("Inspect", sprintf("Dataset %s selected (%d stored outer geometries).", dsetTag, max(1, solDet.numOuter)));

    % 2. Resolve outer indices & selections
    outerList = resolveOuterIndices(options.OuterSolIndices, solDet);
    useOuterArg = (solDet.numOuter > 0) && (solDet.sequencetype ~= "" || numel(outerList) > 0);
    % For dset1 (non-parametric store), COMSOL mpheval does not require outersolnum when numOuter == 0
    if solDet.numOuter <= 0
        outerList = 1;
        useOuterArg = false;
    end

    volSel = resolveSelectionArg(options.VolumeSelection, info.selections, "SERS Volume Accessible");
    surfSel = resolveSelectionArg(options.SurfaceSelection, info.selections, "SERS Surface Accessible");
    wantVol = any(lower(string(options.ExportRegions)) == "volume");
    wantSurf = any(lower(string(options.ExportRegions)) == "surface");

    % Determine starting geometry index if appending
    summaryRows = buildEmptySummary();
    geomOffset = 0;
    if options.AppendMode
        catExisting = ComsolH5Archive.listArchive(outputH5);
        if ~isempty(catExisting.summary) && height(catExisting.summary) > 0
            summaryRows = catExisting.summary;
            geomOffset = height(summaryRows);
        else
            geomOffset = numel(catExisting.nearfieldGeometries);
        end
    end

    % 3. Stream Option A near-field data per outer geometry
    rep.start("Nearfield", sprintf("Streaming near-field data for %d geometry(ies)...", numel(outerList)));
    nGeoms = numel(outerList);
    for gIdx = 1:nGeoms
        if rep.isStopRequested()
            rep.warn("Nearfield", "Export cancelled by stop request.");
            break;
        end

        outerNum = outerList(gIdx);
        geomKey = sprintf("geom_%04d", geomOffset + gIdx);

        [pNm, rNm] = resolveOuterParams(solDet, outerNum, info.parameters);
        [wlVec, innerAllIdx] = resolveInnerWavelengths(solDet, outerNum, useOuterArg);
        selWlMask = resolveInnerIndices(options.WlIndices, numel(wlVec));
        wlSub = wlVec(selWlMask);
        solSub = innerAllIdx(selWlMask);
        ramanShift = (1e7 / options.LambdaLaserNm) - (1e7 ./ wlSub);

        geomMeta = struct( ...
            "outersolnum", outerNum, ...
            "period_nm", pNm, ...
            "particle_r_nm", rNm, ...
            "length_unit", info.lengthUnit, ...
            "solution_tag", solDet.soltag, ...
            "dataset", dsetTag);

        nVolNodes = 0;
        nSurfNodes = 0;

        if wantVol
            nVolNodes = exportSingleRegion(model, outputH5, geomKey, "volume", ...
                dsetTag, useOuterArg, outerNum, solSub, wlSub, ramanShift, ...
                volSel, "domain", options.VolumeExprs, ["ewfd.Ex","ewfd.Ey","ewfd.Ez"], ...
                geomMeta, info.selections, options);
        end
        if wantSurf
            nSurfNodes = exportSingleRegion(model, outputH5, geomKey, "surface", ...
                dsetTag, useOuterArg, outerNum, solSub, wlSub, ramanShift, ...
                surfSel, "boundary", options.SurfaceExprs, ["ewfd.Ex","ewfd.Ey","ewfd.Ez"], ...
                geomMeta, info.selections, options);
        end

        newRow = table(string(geomKey), double(outerNum), double(pNm), double(rNm), ...
            double(numel(wlSub)), double(nVolNodes), double(nSurfNodes), ...
            'VariableNames', {'geom_keys', 'outersolnum', 'period_nm', 'particle_r_nm', ...
            'num_wl', 'num_vol_nodes', 'num_surf_nodes'});
        summaryRows = [summaryRows; newRow]; %#ok<AGROW>

        rep.progress("Nearfield", gIdx / nGeoms, ...
            sprintf("%s (P=%.2f nm, r=%.2f nm): %d wl, vol=%d, surf=%d nodes", ...
            geomKey, pNm, rNm, numel(wlSub), nVolNodes, nSurfNodes));
    end

    ComsolH5Archive.writeNearfieldSummary(outputH5, summaryRows);
    rep.complete("Nearfield", sprintf("Exported %d geometry(ies) to %s", nGeoms, outputH5));

    report = struct( ...
        "outputH5", outputH5, ...
        "dataset", dsetTag, ...
        "soltag", solDet.soltag, ...
        "exportedTables", exportedTables, ...
        "summary", summaryRows, ...
        "elapsedSec", toc(tStart));
end

%% Local Helpers
function nNodes = exportSingleRegion(model, h5File, geomKey, regionName, ...
    dsetTag, useOuterArg, outerNum, solSub, wlSub, ramanShift, ...
    selArg, edimStr, primaryExprs, fallbackExprs, geomMeta, selTable, options)

    nWl = numel(solSub);
    batchSize = min(options.WlBatchSize, nWl);
    exprsUsed = primaryExprs;
    nNodes = 0;
    coords = [];
    elements = [];
    E_laserSlice = [];
    [~, iL] = min(abs(wlSub - options.LambdaLaserNm));

    for bStart = 1:batchSize:nWl
        bEnd = min(nWl, bStart + batchSize - 1);
        solBatch = solSub(bStart:bEnd);

        [pd, exprsUsed] = callMphevalWithFallback(model, exprsUsed, fallbackExprs, ...
            dsetTag, selArg, edimStr, useOuterArg, outerNum, solBatch, options);

        if bStart == 1
            coords = single(pd.p);
            nNodes = size(coords, 2);
            if isfield(pd, 't') && ~isempty(pd.t)
                tRaw = double(pd.t);
                if min(tRaw, [], 'all') == 0
                    tRaw = tRaw + 1;
                end
                elements = uint32(tRaw);
            else
                elements = uint32.empty(0, 0);
            end
            veMap = int32.empty(1, 0);
            if isfield(pd, 've') && ~isempty(pd.ve)
                veMap = int32(pd.ve(:)');
            end
            unitStr = "";
            if isfield(pd, 'unit') && ~isempty(pd.unit)
                unitStr = strjoin(string(pd.unit), ", ");
            end

            regMeta = struct( ...
                "selection_arg", strjoin(string(selArg), ", "), ...
                "selection_label", lookupSelectionLabel(selArg, selTable), ...
                "edim", string(edimStr), ...
                "expressions", strjoin(exprsUsed, ", "), ...
                "unit", unitStr, ...
                "refine", options.Refine, ...
                "pattern", options.Pattern, ...
                "smooth", options.Smooth);

            ComsolH5Archive.initNearfieldRegion(h5File, geomKey, regionName, coords, elements, ...
                ElementMap=veMap, ...
                LambdaNm=wlSub, ...
                RamanShiftCm1=ramanShift, ...
                GeomMeta=geomMeta, ...
                RegionMeta=regMeta, ...
                DeflateLevel=options.DeflateLevel);
        end

        % pd.d1, pd.d2, pd.d3 have size [nBatch x N_nodes] -> pack as [N_nodes x 3 x nBatch]
        nBatch = numel(solBatch);
        E_batch = complex(zeros(nNodes, 3, nBatch, 'single'));
        E_batch(:, 1, :) = reshape(single(pd.d1.'), [nNodes, 1, nBatch]);
        E_batch(:, 2, :) = reshape(single(pd.d2.'), [nNodes, 1, nBatch]);
        E_batch(:, 3, :) = reshape(single(pd.d3.'), [nNodes, 1, nBatch]);

        ComsolH5Archive.writeNearfieldFieldBatch(h5File, geomKey, regionName, bStart, E_batch);

        if options.ComputeTwoFreqEF && (iL >= bStart && iL <= bEnd)
            E_laserSlice = double(E_batch(:, :, iL - bStart + 1));
        end
    end

    if options.ComputeTwoFreqEF && nNodes > 0 && ~isempty(E_laserSlice)
        EF_all = zeros(nNodes, nWl, 'single');
        for bStart = 1:batchSize:nWl
            bEnd = min(nWl, bStart + batchSize - 1);
            E_sub = ComsolH5Archive.readNearfieldFieldSlice(h5File, geomKey, regionName, bStart:bEnd, Precision="double");
            if options.CouplingMode == "unconjugated"
                dotU = reshape(sum(E_sub .* E_laserSlice, 2), [nNodes, numel(bStart:bEnd)]);
                EF_all(:, bStart:bEnd) = single(abs(dotU) .^ 2);
            else
                E_aug = cat(3, E_laserSlice, E_sub);
                wl_aug = [wlSub(iL), wlSub(bStart:bEnd)];
                resSub = computeTwoFreqEFFromFields(E_aug, wl_aug, ...
                    LaserIndex=1, CouplingMode=options.CouplingMode);
                EF_all(:, bStart:bEnd) = single(resSub.EF_twofreq(:, 2:end));
            end
        end
        ComsolH5Archive.writeNearfieldScalarField(h5File, geomKey, regionName, "EF_twofreq", EF_all, ...
            DeflateLevel=options.DeflateLevel, ...
            Attributes=struct("coupling_mode", options.CouplingMode, "lambda_laser_nm", wlSub(iL)));
    end
end

function [pd, exprsUsed] = callMphevalWithFallback(model, primaryExprs, fallbackExprs, ...
    dsetTag, selArg, edimStr, useOuterArg, outerNum, solBatch, options)

    exprCell = cellstr(primaryExprs);
    nvArgs = { ...
        'dataset', char(dsetTag), ...
        'selection', selArg, ...
        'edim', char(edimStr), ...
        'solnum', solBatch, ...
        'complexout', 'on', ...
        'refine', options.Refine, ...
        'pattern', char(options.Pattern), ...
        'smooth', char(options.Smooth)};
    if useOuterArg
        nvArgs = [nvArgs, {'outersolnum', outerNum}];
    end

    try
        pd = mpheval(model, exprCell, nvArgs{:});
        exprsUsed = primaryExprs;
    catch ME
        if ~isequal(primaryExprs, fallbackExprs)
            pd = mpheval(model, cellstr(fallbackExprs), nvArgs{:});
            exprsUsed = fallbackExprs;
        else
            rethrow(ME);
        end
    end
end

function solDet = findSolDetailForDataset(info, dsetTag)
    solDet = struct( ...
        "soltag", "", "study", "", "sequencetype", "", "datasets", strings(0,1), ...
        "primaryDataset", dsetTag, "numMesh", 1, "numOuter", 0, "numInner", 0, ...
        "outerNames", strings(0,1), "outerValues", [], "innerName", "", "innerValues", [], ...
        "map", [], "parameters", strings(0,1), "mapheaders", strings(0,1));
    if isempty(info.solDetails)
        return;
    end

    matches = false(numel(info.solDetails), 1);
    for i = 1:numel(info.solDetails)
        if any(info.solDetails(i).datasets == dsetTag)
            matches(i) = true;
        end
    end
    if ~any(matches)
        return;
    end

    cand = info.solDetails(matches);
    storeMask = ([cand.sequencetype] == "ParametricStore");
    if any(storeMask)
        stores = cand(storeMask);
        paramHits = cand([cand.sequencetype] == "Parametric");
        if ~isempty(paramHits)
            solDet.soltag = paramHits(1).soltag;
            solDet.study = paramHits(1).study;
            solDet.sequencetype = "Parametric";
        else
            solDet.soltag = stores(1).soltag;
            solDet.study = stores(1).study;
            solDet.sequencetype = "ParametricStore";
        end
        solDet.datasets = dsetTag;
        solDet.primaryDataset = dsetTag;
        solDet.numOuter = numel(stores);
        solDet.numMesh = numel(stores);
        solDet.outerNames = stores(1).outerNames;
        solDet.innerName = stores(1).innerName;
        solDet.innerValues = stores(1).innerValues;
        solDet.numInner = stores(1).numInner;

        % Assemble [nOuterParams x numOuter] outerValues and combined map across stores
        nP = numel(solDet.outerNames);
        if nP > 0
            ov = nan(nP, numel(stores));
            for k = 1:numel(stores)
                if ~isempty(stores(k).outerValues) && size(stores(k).outerValues, 1) == nP
                    ov(:, k) = stores(k).outerValues(:, 1);
                end
            end
            solDet.outerValues = ov;
        end

        combinedMap = [];
        for k = 1:numel(stores)
            stTag = char(stores(k).soltag);
            if isfield(info.solutionInfo, stTag)
                sSub = info.solutionInfo.(stTag);
                if isempty(solDet.parameters)
                    solDet.parameters = string(sSub.parameters(:));
                end
                if isempty(solDet.mapheaders) && isfield(sSub, 'mapheaders')
                    solDet.mapheaders = string(sSub.mapheaders(:));
                end
                if ~isempty(sSub.map)
                    m = sSub.map;
                    m(:, end) = k; % assign sequential outersolnum 1..numOuter
                    combinedMap = [combinedMap; m]; %#ok<AGROW>
                end
            end
        end
        solDet.map = combinedMap;
    else
        base = cand(1);
        flds = fieldnames(base);
        for f = 1:numel(flds)
            solDet.(flds{f}) = base.(flds{f});
        end
        if isfield(info.solutionInfo, char(solDet.soltag))
            sSub = info.solutionInfo.(char(solDet.soltag));
            solDet.map = sSub.map;
            solDet.parameters = string(sSub.parameters(:));
            if isfield(sSub, 'mapheaders')
                solDet.mapheaders = string(sSub.mapheaders(:));
            end
        end
    end
end

function tblTags = resolveTargetTableTags(reqTags, availTbl)
    if ~isempty(reqTags)
        tblTags = string(reqTags(:));
        return;
    end
    if isempty(availTbl) || height(availTbl) == 0
        tblTags = strings(0, 1);
        return;
    end
    % Prefer Sweep Probe Table (tbl52) and Probe Table (tbl67), or export all non-empty tables
    sweepHit = availTbl.Tag(contains(availTbl.Label, "Sweep Probe", "IgnoreCase", true) | availTbl.Tag == "tbl52");
    if ~isempty(sweepHit)
        tblTags = sweepHit;
    else
        tblTags = availTbl.Tag;
    end
end

function outList = resolveOuterIndices(req, solDet)
    nOuter = max(1, solDet.numOuter);
    if isstring(req) || ischar(req)
        key = lower(strtrim(string(req)));
        if key == "all"
            outList = 1:nOuter;
        elseif key == "last"
            outList = nOuter;
        else
            error("exportComsolToH5:BadOuterSolIndices", "Unsupported OuterSolIndices string: %s", req);
        end
    elseif isnumeric(req)
        outList = unique(double(req(:)'));
        outList = outList(outList >= 1 & outList <= nOuter);
    else
        outList = 1:nOuter;
    end
end

function [pNm, rNm] = resolveOuterParams(solDet, outerNum, paramsStruct)
    pNm = NaN;
    rNm = NaN;
    if ~isempty(solDet.outerNames) && ~isempty(solDet.outerValues) && outerNum <= size(solDet.outerValues, 2)
        for j = 1:numel(solDet.outerNames)
            nm = lower(solDet.outerNames(j));
            val = solDet.outerValues(j, outerNum);
            if nm == "period" || nm == "p"
                pNm = val;
            elseif nm == "particle_r" || nm == "r" || nm == "radius"
                rNm = val;
            end
        end
    end
    if ~isfinite(pNm) && ~isempty(paramsStruct)
        pNm = findParamValue(paramsStruct, ["period", "P"]);
    end
    if ~isfinite(rNm) && ~isempty(paramsStruct)
        rNm = findParamValue(paramsStruct, ["particle_r", "r", "radius"]);
    end
    % Heuristic SI meters -> nm conversion if < 1e-4
    if isfinite(pNm) && pNm > 0 && pNm < 1e-4, pNm = pNm * 1e9; end
    if isfinite(rNm) && rNm > 0 && rNm < 1e-4, rNm = rNm * 1e9; end
end

function v = findParamValue(paramsStruct, names)
    v = NaN;
    pNames = string({paramsStruct.name});
    for nm = names
        hit = find(strcmpi(pNames, nm), 1, 'first');
        if ~isempty(hit) && isnumeric(paramsStruct(hit).value)
            v = double(paramsStruct(hit).value);
            return;
        end
    end
end

function [wlVec, innerIdx] = resolveInnerWavelengths(solDet, outerNum, useOuterArg)
    if ~isempty(solDet.map) && size(solDet.map, 2) >= 2
        hdrs = lower(string(solDet.mapheaders));
        outerCol = find(contains(hdrs, "outer"), 1, 'first');
        innerCol = find(strcmp(hdrs, "solnum") | contains(hdrs, "inner"), 1, 'first');
        if useOuterArg
            if isempty(outerCol), outerCol = size(solDet.map, 2); end
            if isempty(innerCol), innerCol = size(solDet.map, 2) - 1; end
            rows = (solDet.map(:, outerCol) == outerNum);
        else
            if isempty(innerCol), innerCol = size(solDet.map, 2); end
            rows = true(size(solDet.map, 1), 1);
        end
        if any(rows)
            innerIdx = solDet.map(rows, innerCol).';
            wlCol = find(contains(lower(solDet.parameters), "lambda"), 1, 'first');
            if isempty(wlCol), wlCol = 1; end
            wlVec = solDet.map(rows, wlCol).';
            if all(wlVec > 0 & wlVec < 1e-4)
                wlVec = wlVec * 1e9;
            end
            return;
        end
    end
    if ~isempty(solDet.innerValues)
        wlVec = solDet.innerValues(:)';
        if all(wlVec > 0 & wlVec < 1e-4)
            wlVec = wlVec * 1e9;
        end
        innerIdx = 1:numel(wlVec);
    else
        wlVec = 1;
        innerIdx = 1;
    end
end

function mask = resolveInnerIndices(req, nWl)
    if isstring(req) || ischar(req)
        if lower(strtrim(string(req))) == "all"
            mask = 1:nWl;
        else
            error("exportComsolToH5:BadWlIndices", "Unsupported WlIndices string: %s", req);
        end
    elseif isnumeric(req)
        mask = double(req(:)');
        mask = mask(mask >= 1 & mask <= nWl);
    else
        mask = 1:nWl;
    end
end

function selArg = resolveSelectionArg(req, selTable, fallbackLabel)
    if isnumeric(req)
        selArg = double(req(:)');
        return;
    end
    reqStr = string(req);
    if strcmpi(reqStr, "all")
        selArg = 'all';
        return;
    end
    if ~isempty(selTable) && height(selTable) > 0
        if any(selTable.Tag == reqStr)
            selArg = char(reqStr);
            return;
        end
        lblMatch = selTable.Tag(strcmpi(selTable.Label, reqStr) | strcmpi(selTable.Label, fallbackLabel));
        if ~isempty(lblMatch)
            selArg = char(lblMatch(1));
            return;
        end
    end
    selArg = char(reqStr);
end

function lbl = lookupSelectionLabel(selArg, selTable)
    lbl = "";
    if isnumeric(selArg) || isempty(selTable) || height(selTable) == 0
        return;
    end
    hit = selTable.Label(selTable.Tag == string(selArg));
    if ~isempty(hit)
        lbl = hit(1);
    end
end

function tbl = buildEmptySummary()
    tbl = table(string.empty(0,1), double.empty(0,1), double.empty(0,1), double.empty(0,1), ...
        double.empty(0,1), double.empty(0,1), double.empty(0,1), ...
        'VariableNames', {'geom_keys', 'outersolnum', 'period_nm', 'particle_r_nm', ...
        'num_wl', 'num_vol_nodes', 'num_surf_nodes'});
end
