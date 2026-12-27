function [out1, out2] = corr_calc(periodOrData, radius, options)
% corr_calc  Compute geometric loading factors (kappa_S, kappa_V) or log-metric correlations.
%
%   [kappa_S, kappa_V] = corr_calc(period, radius)
%   [kappa_S, kappa_V] = corr_calc(period, radius, HSup=3000)
%       Evaluates the hexagonal unit-cell geometric loading capacity factors:
%           kappa_S = 1 + (2*pi/sqrt(3)) * (D/P)^2
%           kappa_V = 1 - (pi*D^3) / (3*sqrt(3)*h_sup*P^2)
%       where D = 2*radius and period, radius, h_sup share the same length unit (nm).
%
%   [corrTables, nPairsTables] = corr_calc()
%   [corrTables, nPairsTables] = corr_calc(dataSource, OutputDir=pwd, ExportCsv=true)
%       Computes pairwise Pearson log-correlations across spectral and integrated
%       Enhancement Efficacy metric sets from a MAT file ("database.mat" or
%       "prl_sweep.mat") or in-memory SoA struct.
%
%   See also: recomputeDerivedMetrics, computeTwoFreqEFFromFields

    arguments
        periodOrData = "prl_sweep.mat"
        radius = []
        options.HSup (1,1) double {mustBePositive} = 3000
        options.ExportCsv (1,1) logical = true
        options.OutputDir (1,1) string = string(pwd)
    end

    % Mode 1: Geometric loading factors kappa_S and kappa_V
    if isnumeric(periodOrData) && ~isempty(radius) && isnumeric(radius)
        P = double(periodOrData);
        D = 2 .* double(radius);
        out1 = 1 + (2 * pi / sqrt(3)) .* (D ./ P).^2;
        out2 = 1 - (pi .* D.^3) ./ (3 * sqrt(3) * options.HSup .* P.^2);
        return;
    end

    % Mode 2: Pairwise log-correlation analysis across metric sets
    if isstruct(periodOrData)
        if isfield(periodOrData, "Sim") && isstruct(periodOrData.Sim)
            data = periodOrData.Sim;
        else
            data = periodOrData;
        end
        baseName = "dataset";
    else
        filename = string(periodOrData);
        if ~isfile(filename)
            error("corr_calc:FileNotFound", "File not found: %s", filename);
        end
        raw = load(filename);
        if isfield(raw, "db") && isstruct(raw.db) && isfield(raw.db, "Sim")
            data = raw.db.Sim;
        elseif isfield(raw, "allData") && isstruct(raw.allData)
            data = raw.allData;
        else
            error("corr_calc:InvalidFormat", ...
                "MAT file %s must contain 'db.Sim' or 'allData'.", filename);
        end
        [~, baseName, ~] = fileparts(filename);
    end

    metricSet1 = {'EE_V','EE_S','EF_max','Abs','ECC', ...
                  'EF_vol','EF_surf','E_vol','E_surf', ...
                  'M_vol','M_surf','M2_vol','M2_surf', ...
                  'intW_vol','Absorptance','EF_vol_M', ...
                  'EF_surf_M','EF_Abs'};

    metricSet2 = {'EE_V_broad','EE_S_broad','EE_V_analyte','EE_S_analyte', ...
                  'EE_V_laser','EE_S_laser','EF_max_laser','Abs_laser', ...
                  'EF_vol_avg','EF_surf_avg', ...
                  'EF_vol_laser','EF_surf_laser', ...
                  'EF_vol_M_avg','EF_surf_M_avg', ...
                  'M_vol_laser','M_surf_laser', ...
                  'Absorptance_laser','EF_Abs_avg'};

    metricSets = {metricSet1, metricSet2};
    setNames = {'metricSet1', 'metricSet2'};

    out1 = struct();
    out2 = struct();

    for setIdx = 1:numel(metricSets)
        metricNames = metricSets{setIdx};
        setName = setNames{setIdx};

        nMax = numel(metricNames);
        cols = cell(1, nMax);
        labels = cell(1, nMax);
        count = 0;

        for k = 1:nMax
            name = metricNames{k};
            if ~isfield(data, name)
                continue;
            end
            v = data.(name);
            if SpectralStorage.isEncodedSpectral(v)
                v = SpectralStorage.decodeField(v);
            end
            if ~isnumeric(v) && ~islogical(v)
                warning("corr_calc:NonNumericField", 'Field "%s" is not numeric; skipping.', name);
                continue;
            end
            count = count + 1;
            cols{count} = double(v(:));
            labels{count} = name;
        end

        if count == 0
            warning("corr_calc:NoMetrics", "No numeric fields found for %s; skipping.", setName);
            continue;
        end

        cols = cols(1:count);
        labels = labels(1:count);

        maxRows = max(cellfun(@numel, cols));
        M = nan(maxRows, count);
        for j = 1:count
            colj = cols{j};
            M(1:numel(colj), j) = colj;
        end

        Mlog = nan(size(M));
        posMask = isfinite(M) & (M > 0);
        Mlog(posMask) = log(M(posMask));
        C = corrcoef(Mlog, "Rows", "pairwise");
        corrTable = array2table(C, VariableNames=labels, RowNames=labels);

        Npairs = zeros(count, count);
        for i = 1:count
            for j = 1:count
                Npairs(i, j) = sum(posMask(:, i) & posMask(:, j));
            end
        end
        validPairsTable = array2table(Npairs, VariableNames=labels, RowNames=labels);

        out1.(setName) = corrTable;
        out2.(setName) = validPairsTable;

        if options.ExportCsv
            if ~isfolder(options.OutputDir)
                mkdir(options.OutputDir);
            end
            outcsv = fullfile(options.OutputDir, sprintf("%s_correlation_%s.csv", baseName, setName));
            writetable(corrTable, char(outcsv), WriteRowNames=true);
            outNpairs = fullfile(options.OutputDir, sprintf("%s_correlation_%s_npairs.csv", baseName, setName));
            writetable(validPairsTable, char(outNpairs), WriteRowNames=true);
        end
    end
end
