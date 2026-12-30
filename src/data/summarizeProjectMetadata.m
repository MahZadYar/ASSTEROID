function meta = summarizeProjectMetadata(db)
% SUMMARIZEPROJECTMETADATA Derive design-space and metric summaries from a database.
%
%   meta = summarizeProjectMetadata(db) inspects db.Sim, db.Pred, and
%   db.Schema without modifying db and returns concise, human-readable
%   metadata summaries suitable for db.Global attributes and Stage 0 UI.
%
%   Returned struct fields:
%       autoDesignSpace - (1,1) string, formatted parameter bounds summary
%       designParams    - 1xK cellstr of discovered input parameter names
%       spectralMetrics - 1xM cellstr of discovered spectral metric names
%       scalarFamilies  - 1xF cellstr of derived scalar variant families
%       detectedMetrics - 1xC cellstr of compact badge labels for UI chips
%       autoMetricNames - (1,1) string, formatted metric summary
%
%   See also: createDatabaseStruct, discoverSimSpectralMetrics, parseMetricVariantName

    meta = struct( ...
        "autoDesignSpace", "", ...
        "designParams",    {{}}, ...
        "spectralMetrics", {{}}, ...
        "scalarFamilies",  {{}}, ...
        "detectedMetrics", {{}}, ...
        "autoMetricNames", "");

    if ~isstruct(db) || isempty(fieldnames(db))
        return;
    end

    %% 1. Design Parameter Space (prefer db.Sim, fall back to db.Pred)
    coordBranch = struct();
    if isfield(db, "Sim") && isstruct(db.Sim) && structRowCount(db.Sim) > 0
        coordBranch = db.Sim;
    elseif isfield(db, "Pred") && isstruct(db.Pred) && structRowCount(db.Pred) > 0
        coordBranch = db.Pred;
    end

    dsParts = strings(1, 0);
    designParams = strings(1, 0);
    covered = ["period", "radius", "p", "r", "lambda", "lambda_nm", "LaserWl", "lambda_exc_nm"];

    if ~isempty(fieldnames(coordBranch))
        pVals = extractFiniteVector(coordBranch, ["period", "p"]);
        rVals = extractFiniteVector(coordBranch, ["radius", "r"]);
        lVals = extractFiniteVector(coordBranch, ["lambda", "lambda_nm"]);
        wlL   = extractFiniteVector(coordBranch, ["LaserWl", "lambda_exc_nm"]);

        if ~isempty(pVals)
            dsParts(end+1) = sprintf("P: %s nm", formatRange(pVals));
            designParams(end+1) = "period";
        end
        if ~isempty(rVals)
            dsParts(end+1) = sprintf("r: %s nm", formatRange(rVals));
            designParams(end+1) = "radius";
        end
        if ~isempty(pVals) && ~isempty(rVals)
            pCol = extractRawColumn(coordBranch, ["period", "p"]);
            rCol = extractRawColumn(coordBranch, ["radius", "r"]);
            if numel(pCol) == numel(rCol) && ~isempty(pCol)
                valid = isfinite(pCol) & isfinite(rCol) & pCol > 0;
                if any(valid)
                    phi = (2 .* rCol(valid)) ./ pCol(valid);
                    dsParts(end+1) = sprintf("D/P: %.2f-%.2f", min(phi), max(phi));
                end
            end
        end
        if ~isempty(lVals)
            dsParts(end+1) = sprintf("lambda: %s nm", formatRange(lVals));
            designParams(end+1) = "lambda";
        end
        if ~isempty(wlL)
            wlUnique = unique(wlL);
            if isscalar(wlUnique)
                dsParts(end+1) = sprintf("lambda_L: %s nm", formatNumber(wlUnique));
            else
                dsParts(end+1) = sprintf("lambda_L: %s nm", formatRange(wlUnique));
            end
        end

        % Include any custom schema input columns not already covered
        if isfield(db, "Schema") && isstruct(db.Schema)
            [customParts, customNames] = summarizeCustomSchemaInputs(db.Schema, coordBranch, covered);
            dsParts = [dsParts, customParts];
            designParams = [designParams, customNames];
        end
    end

    if ~isempty(dsParts)
        meta.autoDesignSpace = strjoin(dsParts, " | ");
    end
    meta.designParams = cellstr(designParams);

    %% 2. Spectral Metrics & Derived Scalar Variant Families
    specMetrics = strings(1, 0);
    if isfield(db, "Sim") && isstruct(db.Sim) && structRowCount(db.Sim) > 0
        specMetrics = discoverSimSpectralMetrics(db.Sim);
    end
    if isempty(specMetrics) && isfield(db, "Pred") && isstruct(db.Pred) && structRowCount(db.Pred) > 0
        specMetrics = discoverSimSpectralMetrics(db.Pred);
        if isempty(specMetrics)
            specMetrics = discoverEncodedSpectralMetrics(db.Pred);
        end
    end

    hasLaser = false;
    hasBroad = false;
    hasGenericAnalyte = false;
    analyteKeys = strings(1, 0);

    branches = ["Sim", "Pred"];
    for bIdx = 1:numel(branches)
        bn = branches(bIdx);
        if ~isfield(db, bn) || ~isstruct(db.(bn)) || isempty(fieldnames(db.(bn)))
            continue;
        end
        fns = string(fieldnames(db.(bn)));
        for k = 1:numel(fns)
            info = parseMetricVariantName(fns(k));
            if ~info.isDerived || info.isVariantToken
                continue;
            end
            switch info.variantKind
                case "laser"
                    hasLaser = true;
                case "broad"
                    hasBroad = true;
                case "analyte"
                    if strlength(info.analyteKey) > 0
                        if ~ismember(info.analyteKey, analyteKeys)
                            analyteKeys(end+1) = info.analyteKey; %#ok<AGROW>
                        end
                    else
                        hasGenericAnalyte = true;
                    end
            end
        end
    end

    scalarFamilies = strings(1, 0);
    familyBadges = strings(1, 0);
    if hasLaser
        scalarFamilies(end+1) = "_laser";
        familyBadges(end+1) = "+laser";
    end
    if hasBroad
        scalarFamilies(end+1) = "_broad";
        familyBadges(end+1) = "+broad";
    end
    nKeyed = numel(analyteKeys);
    if nKeyed > 0
        scalarFamilies(end+1) = sprintf("_analyte (%d)", nKeyed);
        if nKeyed == 1
            familyBadges(end+1) = "+1 analyte";
        else
            familyBadges(end+1) = sprintf("+%d analytes", nKeyed);
        end
    elseif hasGenericAnalyte
        scalarFamilies(end+1) = "_analyte";
        familyBadges(end+1) = "+analyte";
    end

    meta.spectralMetrics = cellstr(specMetrics);
    meta.scalarFamilies  = cellstr(scalarFamilies);
    meta.detectedMetrics = cellstr([specMetrics, familyBadges]);

    if ~isempty(specMetrics) && ~isempty(scalarFamilies)
        meta.autoMetricNames = strjoin(specMetrics, ", ") + " | Derived: " + strjoin(scalarFamilies, ", ");
    elseif ~isempty(specMetrics)
        meta.autoMetricNames = strjoin(specMetrics, ", ");
    elseif ~isempty(scalarFamilies)
        meta.autoMetricNames = "Derived: " + strjoin(scalarFamilies, ", ");
    end
end

function vec = extractFiniteVector(branch, candidates)
    vec = [];
    raw = extractRawColumn(branch, candidates);
    if ~isempty(raw)
        vec = raw(isfinite(raw));
    end
end

function raw = extractRawColumn(branch, candidates)
    raw = [];
    for k = 1:numel(candidates)
        fn = candidates(k);
        if isfield(branch, fn)
            v = branch.(fn);
            if isnumeric(v) && ~isempty(v)
                raw = double(v(:));
                return;
            end
        end
    end
end

function [parts, names] = summarizeCustomSchemaInputs(schema, branch, covered)
    parts = strings(1, 0);
    names = strings(1, 0);

    entries = {};
    if isfield(schema, "columns") && isstruct(schema.columns)
        cols = schema.columns;
        for i = 1:numel(cols)
            entries{end+1} = cols(i); %#ok<AGROW>
        end
    elseif isfield(schema, "inputs") && isstruct(schema.inputs)
        cols = schema.inputs;
        for i = 1:numel(cols)
            entries{end+1} = cols(i); %#ok<AGROW>
        end
    elseif isfield(schema, "role")
        for i = 1:numel(schema)
            entries{end+1} = schema(i); %#ok<AGROW>
        end
    end

    for i = 1:numel(entries)
        c = entries{i};
        if ~isfield(c, "name"), continue; end
        if isfield(c, "role") && lower(string(c.role)) ~= "input", continue; end
        nm = string(c.name);
        if ismember(nm, covered) || ismember(nm, names), continue; end
        vals = extractFiniteVector(branch, nm);
        if isempty(vals), continue; end
        unitStr = "";
        if isfield(c, "unit") && strlength(strtrim(string(c.unit))) > 0
            unitStr = " " + strtrim(string(c.unit));
        end
        parts(end+1) = sprintf("%s: %s%s", nm, formatRange(vals), unitStr); %#ok<AGROW>
        names(end+1) = nm; %#ok<AGROW>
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

function s = formatRange(vals)
    vMin = min(vals);
    vMax = max(vals);
    if abs(vMax - vMin) < 1e-12
        s = formatNumber(vMin);
    else
        s = formatNumber(vMin) + "-" + formatNumber(vMax);
    end
end

function s = formatNumber(x)
    if abs(x - round(x)) < 1e-6
        s = string(sprintf("%.0f", round(x)));
    elseif abs(x) >= 100
        s = string(sprintf("%.1f", x));
    else
        s = string(sprintf("%.4g", x));
    end
end
