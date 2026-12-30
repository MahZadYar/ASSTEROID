function meta = summarizeProjectMetadata(db)
% SUMMARIZEPROJECTMETADATA Discover canonical design-parameter and target-metric identifiers.
%
%   meta = summarizeProjectMetadata(db) inspects db.Schema, db.Sim, and
%   db.Pred without modifying db and returns structured identifier arrays
%   suitable as machine-readable references in db.Global and across tabs.
%
%   Returned struct fields:
%       designParams  - 1xK string array of input + spectral coordinates
%                       (e.g., ["period", "radius", "lambda"])
%       targetMetrics - 1xM string array of primary target metric names
%                       (e.g., ["Abs", "EF_max", "EE_V", "EE_S"])
%       allMetrics    - 1xA string array of all discovered spectral metrics
%                       (including diagnostic columns such as "ECC")
%
%   See also: createDatabaseStruct, discoverSimSpectralMetrics, DatabaseController

    meta = struct( ...
        "designParams",  strings(1, 0), ...
        "targetMetrics", strings(1, 0), ...
        "allMetrics",    strings(1, 0));

    if ~isstruct(db) || isempty(fieldnames(db))
        return;
    end

    %% 1. Design Parameters (prefer db.Schema input/spectral roles, else db.Sim/db.Pred)
    params = strings(1, 0);
    if isfield(db, "Schema") && isstruct(db.Schema) && ~isempty(db.Schema)
        params = extractSchemaNames(db.Schema, ["input", "spectral"]);
    end

    if isempty(params)
        coordBranch = struct();
        if isfield(db, "Sim") && isstruct(db.Sim) && structRowCount(db.Sim) > 0
            coordBranch = db.Sim;
        elseif isfield(db, "Pred") && isstruct(db.Pred) && structRowCount(db.Pred) > 0
            coordBranch = db.Pred;
        end
        if ~isempty(fieldnames(coordBranch))
            aliasGroups = {["period", "p"], ["radius", "r"], ["lambda", "lambda_nm"]};
            canonNames  = ["period", "radius", "lambda"];
            for gIdx = 1:numel(aliasGroups)
                cands = aliasGroups{gIdx};
                for c = cands
                    if isfield(coordBranch, c) && isnumeric(coordBranch.(c)) && ~isempty(coordBranch.(c))
                        params(end+1) = canonNames(gIdx); %#ok<AGROW>
                        break;
                    end
                end
            end
        end
    end
    meta.designParams = unique(strtrim(params(strlength(strtrim(params)) > 0)), "stable");

    %% 2. Target Metrics (prefer db.Sim, fall back to db.Pred, then db.Schema metric role)
    allMetrics = strings(1, 0);
    defTargets = strings(1, 0);

    if isfield(db, "Sim") && isstruct(db.Sim) && structRowCount(db.Sim) > 0
        [allMetrics, defTargets] = discoverSimSpectralMetrics(db.Sim);
    end
    if isempty(allMetrics) && isfield(db, "Pred") && isstruct(db.Pred) && structRowCount(db.Pred) > 0
        [allMetrics, defTargets] = discoverSimSpectralMetrics(db.Pred);
        if isempty(allMetrics)
            allMetrics = discoverEncodedSpectralMetrics(db.Pred);
            defTargets = excludeDiagnostics(allMetrics);
        end
    end
    if isempty(allMetrics) && isfield(db, "Schema") && isstruct(db.Schema) && ~isempty(db.Schema)
        allMetrics = extractSchemaNames(db.Schema, "metric");
        defTargets = excludeDiagnostics(allMetrics);
    end

    meta.allMetrics    = unique(strtrim(allMetrics(strlength(strtrim(allMetrics)) > 0)), "stable");
    meta.targetMetrics = unique(strtrim(defTargets(strlength(strtrim(defTargets)) > 0)), "stable");
end

function names = extractSchemaNames(schema, roles)
    names = strings(1, 0);
    if ~isfield(schema, "name") || ~isfield(schema, "role")
        return;
    end
    roleOrder = string(roles);
    for rIdx = 1:numel(roleOrder)
        targetRole = lower(roleOrder(rIdx));
        for k = 1:numel(schema)
            if lower(strtrim(string(schema(k).role))) == targetRole
                nm = strtrim(string(schema(k).name));
                if strlength(nm) > 0
                    names(end+1) = nm; %#ok<AGROW>
                end
            end
        end
    end
    names = unique(names, "stable");
end

function out = excludeDiagnostics(names)
    diag = ["ECC", "ECCheck", "SkinDepth"];
    out = names(~ismember(names, diag));
    if isempty(out)
        out = names;
    end
end

function names = discoverEncodedSpectralMetrics(branch)
    names = strings(1, 0);
    if ~isstruct(branch) || isempty(fieldnames(branch))
        return;
    end
    fns = string(fieldnames(branch));
    for k = 1:numel(fns)
        fn = fns(k);
        val = branch.(char(fn));
        if isstruct(val) && exist("SpectralStorage", "class") == 8 && SpectralStorage.isEncodedSpectral(val)
            names(end+1) = fn; %#ok<AGROW>
        end
    end
end
