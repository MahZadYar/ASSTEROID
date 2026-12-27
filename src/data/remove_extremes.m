function [SOut, stats] = remove_extremes(matFile, options)
% remove_extremes  Clamp or drop near-touching geometries exceeding r/P threshold.
%
%   [SOut, stats] = remove_extremes()
%   [SOut, stats] = remove_extremes(matFile, Threshold=0.492, Interpolate=true, Save=true)
%
%   Supports both unified db.Sim databases (period, radius) and legacy allData
%   structs (p, r). When Interpolate is true, offending rows are clamped to
%   r = Threshold * P and interpolated via natural-neighbor scatteredInterpolant;
%   otherwise, offending rows are dropped across all row-aligned fields.
%
%   See also: dedupGeometries, remove_allData_duplicates

    arguments
        matFile (1,1) string = "prl_sweep.mat"
        options.Threshold (1,1) double {mustBePositive} = 0.492
        options.Interpolate (1,1) logical = true
        options.ExportFile (1,1) string = ""
        options.Save (1,1) logical = true
    end

    if ~isfile(matFile)
        error("remove_extremes:FileNotFound", "File not found: %s", matFile);
    end

    raw = load(matFile);
    if isfield(raw, "db") && isstruct(raw.db) && isfield(raw.db, "Sim")
        data = raw.db.Sim;
        saveMode = "db";
    elseif isfield(raw, "allData") && isstruct(raw.allData)
        data = raw.allData;
        saveMode = "allData";
    else
        error("remove_extremes:InvalidFormat", ...
            "File %s must contain 'db.Sim' or 'allData'.", matFile);
    end

    if isfield(data, "period") && isfield(data, "radius")
        pField = "period";
        rField = "radius";
    elseif isfield(data, "p") && isfield(data, "r")
        pField = "p";
        rField = "r";
    else
        error("remove_extremes:MissingCoords", ...
            "Dataset must contain ('period', 'radius') or ('p', 'r') fields.");
    end

    pVals = double(data.(pField)(:));
    rVals = double(data.(rField)(:));
    if numel(pVals) ~= numel(rVals)
        error("remove_extremes:SizeMismatch", ...
            "Size mismatch between %s (%d) and %s (%d).", pField, numel(pVals), rField, numel(rVals));
    end

    N = numel(pVals);
    invalidIdx = (rVals ./ pVals) > options.Threshold;
    validIdx = ~invalidIdx;
    nFlagged = nnz(invalidIdx);

    stats = struct( ...
        "inputCount",   N, ...
        "flaggedCount", nFlagged, ...
        "outputCount",  N, ...
        "threshold",    options.Threshold, ...
        "interpolated", options.Interpolate);

    if nFlagged == 0
        fprintf("No entries exceed the r/P threshold of %.3f; no changes applied.\n", options.Threshold);
        if saveMode == "db"
            SOut = raw.db;
        else
            SOut = data;
        end
        return;
    end

    fieldNames = fieldnames(data);
    if options.Interpolate
        rClamped = rVals;
        rClamped(invalidIdx) = pVals(invalidIdx) .* options.Threshold;

        for i = 1:numel(fieldNames)
            fn = fieldNames{i};
            if strcmp(fn, pField) || strcmp(fn, rField)
                continue;
            end
            value = data.(fn);
            if ~(isnumeric(value) || islogical(value)) || size(value, 1) ~= N
                continue;
            end
            if size(value, 2) == 1
                F = scatteredInterpolant(pVals(validIdx), rVals(validIdx), ...
                    double(value(validIdx)), "natural", "nearest");
                value(invalidIdx) = F(pVals(invalidIdx), rClamped(invalidIdx));
            else
                for col = 1:size(value, 2)
                    F = scatteredInterpolant(pVals(validIdx), rVals(validIdx), ...
                        double(value(validIdx, col)), "natural", "nearest");
                    value(invalidIdx, col) = F(pVals(invalidIdx), rClamped(invalidIdx));
                end
            end
            data.(fn) = value;
        end
        data.(rField) = reshape(rClamped, size(data.(rField)));
    else
        for i = 1:numel(fieldNames)
            fn = fieldNames{i};
            value = data.(fn);
            if isempty(value) || isstruct(value) || size(value, 1) ~= N
                continue;
            end
            subs = repmat({':'}, 1, ndims(value));
            subs{1} = validIdx;
            data.(fn) = value(subs{:});
        end
        stats.outputCount = nnz(validIdx);
    end

    if saveMode == "db"
        SOut = raw.db;
        SOut.Sim = data;
    else
        SOut = data;
    end

    if options.Save
        outPath = options.ExportFile;
        if strlength(outPath) == 0
            outPath = matFile;
        end
        if saveMode == "db"
            DatabaseEngine.saveDatabase(SOut, outPath);
        else
            allData = SOut; %#ok<NASGU>
            w = whos("allData");
            if w.bytes >= 1.9e9
                save(outPath, "allData", "-v7.3");
            else
                save(outPath, "allData", "-v7");
            end
        end
        fprintf("Updated dataset saved to %s (%d flagged row(s)).\n", outPath, nFlagged);
    end
end
