function info = inspectComsolModel(model, options)
%INSPECTCOMSOLMODEL Inspect datasets, tables, selections, parameters, and sweeps in a COMSOL model.
%
%   info = inspectComsolModel(model) inspects an open LiveLink COMSOL model
%   object and returns a structured inventory of its datasets, tables,
%   selections, evaluated parameters, and inner/outer solution mappings.
%
%   info = inspectComsolModel(mphFilePath, Name=Value) connects via
%   connectComsolLiveLink, loads the model, inspects it, and disconnects.
%
%   Name-Value Options:
%       ComponentTag - Component tag to inspect for selections/geometry (default: "comp1")
%       GeometryTag  - Geometry tag for length unit query (default: "geom1")
%       ComsolPath   - Passed to connectComsolLiveLink if model is a path
%       Port         - Passed to connectComsolLiveLink if model is a path (default: 2036)
%
%   Output fields:
%       info.datasets         - Table of dataset tags, labels, types, parent solutions
%       info.tables           - Table of table/evaluation-group tags and labels
%       info.selections       - Table of selection tags, labels, dimensions, entity counts
%       info.parameters       - Struct array from mphevaluate(model)
%       info.solutionInfo     - Raw output from mphsolutioninfo(model,'cellmap','on')
%       info.solDetails       - Per-solution struct array (soltag, study, numMesh,
%                               numOuter, numInner, outerNames, outerValues,
%                               innerName, innerValues, primaryDataset)
%       info.recommendedDataset - Best dataset tag for sweep/solution field extraction
%       info.lengthUnit       - Geometry length unit (e.g. "nm" or "m")
%
%   See also: connectComsolLiveLink, exportComsolToH5

    arguments
        model
        options.ComponentTag (1,1) string = "comp1"
        options.GeometryTag (1,1) string = "geom1"
        options.ComsolPath (1,1) string = ""
        options.Port (1,1) double {mustBePositive, mustBeInteger} = 2036
    end

    if isstring(model) || ischar(model)
        [session, mdl] = connectComsolLiveLink( ...
            ModelFile=string(model), ...
            ComsolPath=options.ComsolPath, ...
            Port=options.Port);
        cleanupObj = session; %#ok<NASGU>
        model = mdl;
    end

    info = struct();
    info.lengthUnit = queryLengthUnit(model, options.ComponentTag, options.GeometryTag);
    info.datasets = queryDatasets(model);
    info.tables = queryTables(model);
    info.selections = querySelections(model, options.ComponentTag);

    try
        info.parameters = mphevaluate(model);
    catch
        info.parameters = struct([]);
    end

    try
        sinfo = mphsolutioninfo(model, 'cellmap', 'on');
    catch
        sinfo = struct('solutions', {{}});
    end
    info.solutionInfo = sinfo;

    solTags = string(sinfo.solutions(:));
    solDetails = repmat(struct( ...
        "soltag", "", ...
        "study", "", ...
        "sequencetype", "", ...
        "datasets", strings(0, 1), ...
        "primaryDataset", "", ...
        "numMesh", 0, ...
        "numOuter", 0, ...
        "numInner", 0, ...
        "outerNames", strings(0, 1), ...
        "outerValues", [], ...
        "innerName", "", ...
        "innerValues", []), numel(solTags), 1);

    for i = 1:numel(solTags)
        st = solTags(i);
        sub = sinfo.(char(st));
        if ischar(sub.dataset)
            dsets = string(sub.dataset);
        else
            dsets = string(sub.dataset(:));
        end

        det = solDetails(i);
        det.soltag = st;
        det.study = string(sub.study);
        det.sequencetype = string(sub.sequencetype);
        det.datasets = dsets;
        if ~isempty(dsets)
            det.primaryDataset = dsets(1);
        end

        try
            si = mphsolinfo(model, 'soltag', char(st), 'nu', 'on');
            if isfield(si, 'nummesh') && ~isempty(si.nummesh)
                det.numMesh = double(si.nummesh);
            end
            if isfield(si, 'paramsweepnames') && ~isempty(si.paramsweepnames)
                det.outerNames = string(si.paramsweepnames(:));
            end
            if isfield(si, 'paramsweepvals') && ~isempty(si.paramsweepvals)
                det.outerValues = double(si.paramsweepvals);
                if ~isempty(det.outerNames) && size(det.outerValues, 1) == numel(det.outerNames)
                    det.numOuter = size(det.outerValues, 2);
                elseif ~isempty(det.outerNames) && size(det.outerValues, 2) == numel(det.outerNames)
                    det.outerValues = det.outerValues.';
                    det.numOuter = size(det.outerValues, 2);
                else
                    det.numOuter = size(det.outerValues, 2);
                end
            end
            if isfield(si, 'solpar') && ~isempty(si.solpar)
                det.innerName = string(si.solpar);
            end
            if isfield(si, 'solvals') && ~isempty(si.solvals)
                det.innerValues = double(si.solvals(:));
                det.numInner = numel(det.innerValues);
            end
        catch
        end

        % Derive outer/inner counts from map if mphsolinfo did not populate them
        if det.numOuter == 0 && isfield(sub, 'map') && ~isempty(sub.map)
            det.numOuter = numel(unique(sub.map(:, end)));
            det.numInner = numel(unique(sub.map(:, end - 1)));
        end
        solDetails(i) = det;
    end
    info.solDetails = solDetails;
    info.recommendedDataset = pickRecommendedDataset(solDetails, info.datasets);
end

function u = queryLengthUnit(model, compTag, geomTag)
    u = "";
    try
        u = string(model.component(char(compTag)).geom(char(geomTag)).lengthUnit());
    catch
        try
            u = string(model.geom(char(geomTag)).lengthUnit());
        catch
        end
    end
end

function tbl = queryDatasets(model)
    try
        [tags, labels] = mphtags(model, 'dataset');
    catch
        tags = {};
        labels = {};
    end
    n = numel(tags);
    tagCol = strings(n, 1);
    lblCol = strings(n, 1);
    typeCol = strings(n, 1);
    solCol = strings(n, 1);
    for i = 1:n
        tagCol(i) = string(tags{i});
        lblCol(i) = string(labels{i});
        try
            di = mphdatasetinfo(model, tags{i});
            typeCol(i) = string(di.type);
            if isfield(di, 'sol') && ~isempty(di.sol)
                solCol(i) = string(di.sol);
            end
        catch
        end
    end
    tbl = table(tagCol, lblCol, typeCol, solCol, ...
        'VariableNames', {'Tag', 'Label', 'Type', 'Solution'});
end

function tbl = queryTables(model)
    try
        [tags, labels] = mphtags(model, 'table');
    catch
        tags = {};
        labels = {};
    end
    tbl = table(string(tags(:)), string(labels(:)), ...
        'VariableNames', {'Tag', 'Label'});
end

function tbl = querySelections(model, compTag)
    tags = strings(0, 1);
    labels = strings(0, 1);
    dims = zeros(0, 1);
    counts = zeros(0, 1);
    try
        selContainer = model.component(char(compTag)).selection();
        rawTags = cell(selContainer.tags());
        for i = 1:numel(rawTags)
            tg = char(rawTags{i});
            sNode = selContainer.get(tg);
            tags(end+1, 1) = string(tg); %#ok<AGROW>
            labels(end+1, 1) = string(sNode.label()); %#ok<AGROW>
            try
                sinfo = mphgetselection(sNode);
                if isfield(sinfo, 'dimension')
                    dims(end+1, 1) = double(sinfo.dimension); %#ok<AGROW>
                else
                    dims(end+1, 1) = NaN; %#ok<AGROW>
                end
                if isfield(sinfo, 'entities')
                    counts(end+1, 1) = numel(sinfo.entities); %#ok<AGROW>
                else
                    counts(end+1, 1) = NaN; %#ok<AGROW>
                end
            catch
                dims(end+1, 1) = NaN; %#ok<AGROW>
                counts(end+1, 1) = NaN; %#ok<AGROW>
            end
        end
    catch
    end
    tbl = table(tags, labels, dims, counts, ...
        'VariableNames', {'Tag', 'Label', 'Dimension', 'EntityCount'});
end

function dset = pickRecommendedDataset(solDetails, dsTable)
    dset = "";
    if ~isempty(solDetails)
        % Aggregate ParametricStore counts per dataset (COMSOL reports each su# as its own ParametricStore)
        allDsets = unique([solDetails.primaryDataset]);
        allDsets = allDsets(strlength(allDsets) > 0);
        bestScore = -1;
        for k = 1:numel(allDsets)
            ds = allDsets(k);
            hits = solDetails([solDetails.primaryDataset] == ds);
            nStore = sum([hits.sequencetype] == "ParametricStore");
            nParam = sum([hits.sequencetype] == "Parametric");
            maxIn = max([hits.numInner]);
            score = max(nStore, 1) * 10000 + nParam * 5000 + maxIn;
            if score > bestScore
                bestScore = score;
                dset = ds;
            end
        end
        if strlength(dset) > 0
            return;
        end
    end
    if ~isempty(dsTable) && height(dsTable) > 0
        solRows = dsTable(dsTable.Type == "Solution", :);
        if height(solRows) > 0
            dset = solRows.Tag(1);
        else
            dset = dsTable.Tag(1);
        end
    end
end
