function [SOut, stats] = dedupGeometries(S, options)
% dedupGeometries  Remove duplicate (period, radius) rows from a SoA struct.
%
%   [SOut, stats] = dedupGeometries(S)
%   [SOut, stats] = dedupGeometries(S, Tolerance=1e-3, Keep="first")
%
%   Deduplicates geometry entries along dimension 1 for every field whose
%   first dimension matches the geometry count N. Supports both canonical
%   (period, radius) and legacy (p, r) field names, and leaves shared [1 x L]
%   axes (e.g., lambda, RamanShift) and scalar metadata untouched.
%
%   Name-Value Arguments:
%       Tolerance - Nonnegative rounding tolerance in coordinate units (default: 1e-3)
%       Keep      - "first" (default) or "last" occurrence to retain
%
%   Outputs:
%       SOut  - Deduplicated SoA struct (rows kept in ascending original order)
%       stats - Summary struct with inputCount, outputCount, removedCount,
%               keptIndices, tolerance, and keep
%
%   See also: remove_allData_duplicates, remove_extremes, combine_dbs

    arguments
        S (1,1) struct
        options.Tolerance (1,1) double {mustBeNonnegative} = 1e-3
        options.Keep (1,1) string {mustBeMember(options.Keep, ["first", "last"])} = "first"
    end

    if isfield(S, "period") && isfield(S, "radius")
        pVec = double(S.period(:));
        rVec = double(S.radius(:));
    elseif isfield(S, "p") && isfield(S, "r")
        pVec = double(S.p(:));
        rVec = double(S.r(:));
    else
        error("dedupGeometries:MissingCoords", ...
            "Input struct must contain ('period', 'radius') or ('p', 'r') fields.");
    end

    N = numel(pVec);
    if N ~= numel(rVec)
        error("dedupGeometries:SizeMismatch", ...
            "Length mismatch between period (%d) and radius (%d).", N, numel(rVec));
    end

    if options.Tolerance > 0
        key = round([pVec, rVec] ./ options.Tolerance);
    else
        key = [pVec, rVec];
    end

    [~, uniqueIdx] = unique(key, "rows", char(options.Keep));
    idxKeep = sort(uniqueIdx(:), "ascend");

    SOut = S;
    nRemoved = N - numel(idxKeep);
    if nRemoved > 0
        fields = fieldnames(SOut);
        for k = 1:numel(fields)
            fn = fields{k};
            value = SOut.(fn);
            if isempty(value) || isstruct(value) || size(value, 1) ~= N
                continue;
            end
            subs = repmat({':'}, 1, ndims(value));
            subs{1} = idxKeep;
            if isnumeric(value) || islogical(value) || isstring(value) || iscell(value)
                SOut.(fn) = value(subs{:});
            else
                warning("dedupGeometries:UnsupportedType", ...
                    "Skipping field '%s' of unsupported type %s.", fn, class(value));
            end
        end
    end

    stats = struct( ...
        "inputCount",   N, ...
        "outputCount",  numel(idxKeep), ...
        "removedCount", nRemoved, ...
        "keptIndices",  idxKeep, ...
        "tolerance",    options.Tolerance, ...
        "keep",         options.Keep);
end
