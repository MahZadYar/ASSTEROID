function results = runAdaptiveSpectralSamplingWorkflow(cfg, reporter, options)
%runAdaptiveSpectralSamplingWorkflow Generate & export adaptive spectral COMSOL grids.
%
%   results = runAdaptiveSpectralSamplingWorkflow(cfg, reporter, Name=Value)
%   evaluates dense 1 cm^-1 continuous surrogate spectra for each target
%   geometry (P*, r*), builds a minimal error-controlled wavelength grid via
%   generateAdaptiveSpectralGrid, and optionally exports COMSOL sweep files
%   via exportAdaptiveSpectralSweepToComsol.
%
%   Inputs:
%       cfg      - Struct from adaptiveSpectralSamplingConfig
%       reporter - ProgressReporter instance (default: silent)
%
%   Optional Name-Value:
%       Model - Pre-loaded surrogate model struct (avoids re-reading DB)
%       Ri    - Pre-loaded refractive-index struct
%
%   Output:
%       results - Struct containing .cfg, .elapsedTotal, .items (struct array
%                 with geometry metadata, grid, exported files), and .summaryTable.
%
%   See also: adaptiveSpectralSamplingConfig, generateAdaptiveSpectralGrid,
%             exportAdaptiveSpectralSweepToComsol

arguments
    cfg (1,1) struct
    reporter = ProgressReporter.silent()
    options.Model = []
    options.Ri = []
    options.Optima = []
end

    tStart = tic;

    try
        reporter.start("Init", "Preparing surrogate model and refractive index...");
        mdl = options.Model;
        ri  = options.Ri;
        dbOptima = options.Optima;
        if isempty(dbOptima)
            dbOptima = struct();
        end

        needsDbLoad = isempty(mdl) || isempty(ri);
        if ~needsDbLoad && isempty(fieldnames(dbOptima)) && ...
                strlength(cfg.databaseFile) > 0 && isfile(cfg.databaseFile) && ...
                geometriesNeedOptimaLookup(cfg.geometries)
            needsDbLoad = true;
        end

        if needsDbLoad
            if strlength(cfg.databaseFile) == 0 || ~isfile(cfg.databaseFile)
                error("runAdaptiveSpectralSamplingWorkflow:MissingDatabase", ...
                    "DatabaseFile must point to an existing database.mat when Model/Ri/Optima are not provided.");
            end
            S = load(cfg.databaseFile, "db");
            if isempty(mdl)
                mdl = S.db.Model.Model;
            end
            if isempty(ri)
                ri = resolveRefractiveIndexStruct(S.db.RI);
            end
            if isempty(fieldnames(dbOptima)) && isfield(S.db, "Optima")
                dbOptima = S.db.Optima;
            end
        end

        targetNames = string(mdl.targetNames(:)');
        idxPrimary  = find(targetNames == cfg.primaryMetric, 1);
        if isempty(idxPrimary)
            error("runAdaptiveSpectralSamplingWorkflow:MissingTarget", ...
                "PrimaryMetric '%s' not found in model targets [%s].", ...
                cfg.primaryMetric, strjoin(targetNames, ", "));
        end
        idxAbs = find(targetNames == "Abs", 1);

        geomList = normalizeGeometryList(cfg.geometries, dbOptima);
        nGeom = numel(geomList);
        if nGeom == 0
            error("runAdaptiveSpectralSamplingWorkflow:NoGeometries", ...
                "No target geometries supplied.");
        end

        algorithm = "equidistribute";
        if isfield(cfg, "algorithm") && strlength(string(cfg.algorithm)) > 0
            algorithm = string(cfg.algorithm);
        end
        includeLaserAnchor = true;
        if isfield(cfg, "includeLaserAnchor")
            includeLaserAnchor = logical(cfg.includeLaserAnchor);
        end
        maxKnots = 200;
        if isfield(cfg, "maxKnots")
            maxKnots = cfg.maxKnots;
        end
        eqIters = 20;
        if isfield(cfg, "equidistributeIters")
            eqIters = cfg.equidistributeIters;
        end

        shiftFine = (cfg.shiftMinCm1:cfg.fineStepCm1:cfg.shiftMaxCm1)';
        lamStokesUm = 1 ./ ((1e3 / cfg.lambdaLaserNm) - shiftFine * 1e-4);
        prependLaserPred = includeLaserAnchor && (cfg.shiftMinCm1 > 0);
        if prependLaserPred
            lamEvalUm = [cfg.lambdaLaserNm * 1e-3; lamStokesUm];
        else
            lamEvalUm = lamStokesUm;
        end
        reporter.complete("Init", sprintf("Loaded model (%s) for %d geometry(ies).", cfg.primaryMetric, nGeom));
    catch ME
        reporter.fail("Init", ME.message);
        rethrow(ME);
    end

    if cfg.exportFiles && strlength(cfg.outputDir) > 0 && ~isfolder(cfg.outputDir)
        mkdir(cfg.outputDir);
    end

    items = repmat(struct( ...
        "slug", "", "label", "", "basinTag", "", "optimizedMetric", "", ...
        "periodNm", NaN, "radiusNm", NaN, "grid", struct(), "files", struct()), nGeom, 1);
    sumRows = cell(nGeom, 1);

    try
        reporter.start("Sample", sprintf("Computing adaptive %s / %s(%s) grids (tol=%.3g%%)...", ...
            algorithm, cfg.method, cfg.scale, cfg.tolPct));
        execEnv = "cpu";
        if isfield(cfg, "executionEnvironment") && strlength(string(cfg.executionEnvironment)) > 0
            execEnv = string(cfg.executionEnvironment);
        end
        for k = 1:nGeom
            g = geomList(k);
            Y = squeeze(predictSurrogateSpectrum(mdl, g.periodNm * 1e-3, g.radiusNm * 1e-3, lamEvalUm, ri, ...
                ExecutionEnvironment = execEnv));
            if size(Y, 2) ~= numel(targetNames)
                Y = Y';
            end

            laserValEE  = NaN;
            laserValAbs = NaN;
            if prependLaserPred
                laserValEE = double(Y(1, idxPrimary));
                if ~isempty(idxAbs)
                    laserValAbs = double(Y(1, idxAbs));
                end
                Ystokes = Y(2:end, :);
            else
                Ystokes = Y;
            end

            eeCurve = double(Ystokes(:, idxPrimary));
            if any(~isfinite(eeCurve))
                error("runAdaptiveSpectralSamplingWorkflow:NonFinitePrediction", ...
                    "Non-finite primary prediction (%s) for geometry '%s' (P=%.4f nm, r=%.4f nm).", ...
                    cfg.primaryMetric, g.slug, g.periodNm, g.radiusNm);
            end
            absArg = [];
            absTolUse = Inf;
            if cfg.useAbsGuard && ~isempty(idxAbs)
                absArg = double(Ystokes(:, idxAbs));
                if any(~isfinite(absArg))
                    error("runAdaptiveSpectralSamplingWorkflow:NonFinitePrediction", ...
                        "Non-finite Abs prediction for geometry '%s' (P=%.4f nm, r=%.4f nm).", ...
                        g.slug, g.periodNm, g.radiusNm);
                end
                absTolUse = cfg.absTolPP;
            end

            grid = generateAdaptiveSpectralGrid(shiftFine, eeCurve, ...
                Algorithm = algorithm, ...
                AbsCurve = absArg, ...
                Method = cfg.method, ...
                Scale = cfg.scale, ...
                TolPct = cfg.tolPct, ...
                AbsTolPP = absTolUse, ...
                SignalFloorFraction = cfg.signalFloorFraction, ...
                LambdaLaserNm = cfg.lambdaLaserNm, ...
                IncludeLaserAnchor = includeLaserAnchor, ...
                LaserValueEE = laserValEE, ...
                LaserValueAbs = laserValAbs, ...
                MandatoryShiftsCm1 = cfg.mandatoryShiftsCm1, ...
                ExtraAnchorShiftsCm1 = g.extraAnchorShiftsCm1, ...
                IncludeRayleighAnchor = cfg.includeRayleighAnchor, ...
                PeriodNm = g.periodNm, ...
                Nsup = cfg.nsup, ...
                LockPeakAnchors = cfg.lockPeakAnchors, ...
                MinStepCm1 = cfg.minStepCm1, ...
                MaxGapCm1 = cfg.maxGapCm1, ...
                MaxKnots = maxKnots, ...
                EquidistributeIters = eqIters, ...
                MaxIterations = cfg.maxIterations, ...
                EnablePruning = cfg.enablePruning, ...
                StepHalvingWindow = g.stepHalvingWindow, ...
                RoundDigits = cfg.roundDigits);

            files = struct();
            if cfg.exportFiles && strlength(cfg.outputDir) > 0
                files = exportAdaptiveSpectralSweepToComsol(grid, ...
                    OutputDir = cfg.outputDir, ...
                    Slug = g.slug, ...
                    PeriodNm = g.periodNm, ...
                    RadiusNm = g.radiusNm, ...
                    BasinTag = g.basinTag, ...
                    OptimizedMetric = g.optimizedMetric, ...
                    Label = g.label, ...
                    RoundDigits = cfg.roundDigits);
            end

            items(k).slug            = g.slug;
            items(k).label           = g.label;
            items(k).basinTag        = g.basinTag;
            items(k).optimizedMetric = g.optimizedMetric;
            items(k).periodNm        = g.periodNm;
            items(k).radiusNm        = g.radiusNm;
            items(k).grid            = grid;
            items(k).files           = files;

            sumRows{k} = struct( ...
                "Slug", g.slug, ...
                "BasinTag", g.basinTag, ...
                "OptimizedMetric", g.optimizedMetric, ...
                "Algorithm", algorithm, ...
                "Method", cfg.method, ...
                "PeriodNm", g.periodNm, ...
                "RadiusNm", g.radiusNm, ...
                "DiameterNm", 2 * g.radiusNm, ...
                "NKnots", grid.nKnots, ...
                "NStokes", grid.nStokesKnots, ...
                "NBaseKnots", grid.nBaseKnots, ...
                "NStepHalf", grid.nStepHalvingAdded, ...
                "MinStepCm1", grid.minStepActualCm1, ...
                "MedStepCm1", grid.medStepActualCm1, ...
                "MaxStepCm1", grid.maxStepActualCm1, ...
                "MaxErrEE_Pct", grid.maxRelErrEE_Pct, ...
                "MedErrEE_Pct", grid.medRelErrEE_Pct, ...
                "MaxErrAbs_PP", grid.maxAbsErrAbs_PP, ...
                "IntErr_Pct", grid.integratedEE_ErrPct, ...
                "Converged", grid.converged);

            reporter.progress("Sample", k / nGeom, sprintf( ...
                "[%d/%d] %s: N=%d (%d Stokes, %d base, +%d half) | step=[%.0f..%.0f] cm^-1 | maxErr_EE=%.3f%% | maxErr_Abs=%.3f pp | intErr=%.4f%%", ...
                k, nGeom, g.slug, grid.nKnots, grid.nStokesKnots, grid.nBaseKnots, grid.nStepHalvingAdded, ...
                grid.minStepActualCm1, grid.maxStepActualCm1, grid.maxRelErrEE_Pct, grid.maxAbsErrAbs_PP, grid.integratedEE_ErrPct));
        end
        reporter.complete("Sample", sprintf("Generated adaptive spectral grids for %d geometry(ies).", nGeom));
    catch ME
        reporter.fail("Sample", ME.message);
        rethrow(ME);
    end

    results = struct();
    results.cfg          = cfg;
    results.elapsedTotal = toc(tStart);
    results.items        = items;
    results.summaryTable = struct2table(vertcat(sumRows{:}));
end

function geomList = normalizeGeometryList(raw, dbOptima)
    if isempty(raw)
        geomList = struct("slug", {}, "label", {}, "basinTag", {}, "optimizedMetric", {}, ...
            "periodNm", {}, "radiusNm", {}, "stepHalvingWindow", {}, "extraAnchorShiftsCm1", {});
        return;
    end
    if istable(raw)
        raw = table2struct(raw);
    end
    n = numel(raw);
    geomList = repmat(struct( ...
        "slug", "", "label", "", "basinTag", "", "optimizedMetric", "", ...
        "periodNm", NaN, "radiusNm", NaN, "stepHalvingWindow", [], "extraAnchorShiftsCm1", []), n, 1);

    for k = 1:n
        r = raw(k);
        bTag = getStr(r, "BasinTag", getStr(r, "basinTag", ""));
        mTag = getStr(r, "OptimizedMetric", getStr(r, "optimizedMetric", ""));
        pNm  = getNum(r, "PeriodNm", getNum(r, "periodNm", NaN));
        rNm  = getNum(r, "RadiusNm", getNum(r, "radiusNm", NaN));

        if (~isfinite(pNm) || ~isfinite(rNm)) && isstruct(dbOptima) && isfield(dbOptima, "period")
            idx = find(string(dbOptima.basinTag(:)) == bTag & string(dbOptima.optimizedMetric(:)) == mTag, 1);
            if isempty(idx)
                error("runAdaptiveSpectralSamplingWorkflow:OptimumNotFound", ...
                    "Could not resolve optimum (%s, %s) in db.Optima.", bTag, mTag);
            end
            pNm = double(dbOptima.period(idx));
            rNm = double(dbOptima.radius(idx));
        end
        if ~(isfinite(pNm) && pNm > 0 && isfinite(rNm) && rNm > 0)
            error("runAdaptiveSpectralSamplingWorkflow:InvalidGeometry", ...
                "Geometry '%s' (%s, %s) has invalid PeriodNm=%.4g or RadiusNm=%.4g.", ...
                getStr(r, "Slug", getStr(r, "slug", "")), bTag, mTag, pNm, rNm);
        end

        slug = getStr(r, "Slug", getStr(r, "slug", ""));
        if strlength(slug) == 0
            bClean = strrep(strrep(strrep(bTag, "|", ""), "-", "m"), "+", "p");
            slug = lower(bClean + "_" + mTag);
            slug = regexprep(slug, "[^a-z0-9_]+", "_");
        end
        lbl = getStr(r, "Label", getStr(r, "label", bTag + " " + mTag));

        shWin = [];
        if isfield(r, "StepHalvingWindow") && ~isempty(r.StepHalvingWindow)
            shWin = double(r.StepHalvingWindow(:)');
        elseif isfield(r, "stepHalvingWindow") && ~isempty(r.stepHalvingWindow)
            shWin = double(r.stepHalvingWindow(:)');
        end

        exAnc = [];
        if isfield(r, "ExtraAnchorShiftsCm1") && ~isempty(r.ExtraAnchorShiftsCm1)
            exAnc = double(r.ExtraAnchorShiftsCm1(:)');
        elseif isfield(r, "extraAnchorShiftsCm1") && ~isempty(r.extraAnchorShiftsCm1)
            exAnc = double(r.extraAnchorShiftsCm1(:)');
        end

        geomList(k).slug                 = slug;
        geomList(k).label                = lbl;
        geomList(k).basinTag             = bTag;
        geomList(k).optimizedMetric      = mTag;
        geomList(k).periodNm             = pNm;
        geomList(k).radiusNm             = rNm;
        geomList(k).stepHalvingWindow    = shWin;
        geomList(k).extraAnchorShiftsCm1 = exAnc;
    end
end

function needed = geometriesNeedOptimaLookup(raw)
    needed = false;
    if isempty(raw)
        return;
    end
    if istable(raw)
        raw = table2struct(raw);
    end
    for k = 1:numel(raw)
        pNm = getNum(raw(k), "PeriodNm", getNum(raw(k), "periodNm", NaN));
        rNm = getNum(raw(k), "RadiusNm", getNum(raw(k), "radiusNm", NaN));
        if ~(isfinite(pNm) && pNm > 0 && isfinite(rNm) && rNm > 0)
            needed = true;
            return;
        end
    end
end

function s = getStr(st, field, defaultVal)
    s = string(defaultVal);
    if isfield(st, field) && ~isempty(st.(field))
        val = string(st.(field));
        if strlength(val) > 0 && ~ismissing(val)
            s = val;
        end
    end
end

function v = getNum(st, field, defaultVal)
    v = double(defaultVal);
    if isfield(st, field) && ~isempty(st.(field)) && isnumeric(st.(field))
        val = double(st.(field)(1));
        if isfinite(val)
            v = val;
        end
    end
end
