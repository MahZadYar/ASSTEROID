function files = exportAdaptiveSpectralSweepToComsol(grid, options)
%exportAdaptiveSpectralSweepToComsol Export an adaptive lambda_R grid to COMSOL sweep files.
%
%   files = exportAdaptiveSpectralSweepToComsol(grid, Name=Value) writes
%   COMSOL-ready parameter files and a machine-readable JSON/MAT manifest
%   for a single candidate geometry (P*, r*) and its adaptive spectral grid
%   returned by generateAdaptiveSpectralGrid.
%
%   Generated Files:
%     <OutputDir>/<Slug>_wave_plist.txt   - Space-separated lambda_R [nm] list
%                                           (laser line 785 nm strictly first)
%                                           for COMSOL std2 -> wave -> plist.
%     <OutputDir>/<Slug>_comsol_param.txt - Single-geometry period/particle_r/wl
%                                           COMSOL parameter file matching
%                                           exportToComsol.m conventions.
%     <OutputDir>/<Slug>_manifest.json    - Full traceable metadata & metrics.
%     <OutputDir>/<Slug>_manifest.mat     - MATLAB struct copy (grid + meta).
%     (Optional) <Slug>_step_halving_plist.txt when midpoint subset exists.
%
%   See also: generateAdaptiveSpectralGrid, exportToComsol,
%             adaptiveSpectralSamplingConfig, runAdaptiveSpectralSamplingWorkflow

arguments
    grid (1,1) struct
    options.OutputDir (1,1) string = "."
    options.Slug (1,1) string = "adaptive_spectral"
    options.PeriodNm (1,1) double = NaN
    options.RadiusNm (1,1) double = NaN
    options.BasinTag (1,1) string = ""
    options.OptimizedMetric (1,1) string = ""
    options.Label (1,1) string = ""
    options.RoundDigits (1,1) double {mustBeNonnegative, mustBeInteger} = 4
    options.WriteMat (1,1) logical = true
end

    if ~isfield(grid, "lambdaNm") || isempty(grid.lambdaNm)
        error("exportAdaptiveSpectralSweepToComsol:EmptyGrid", ...
            "grid.lambdaNm is missing or empty.");
    end
    if ~isfolder(options.OutputDir)
        mkdir(options.OutputDir);
    end

    slug = char(options.Slug);
    fmtStr = sprintf("%%.%df", options.RoundDigits);
    lamVec = double(grid.lambdaNm(:)');
    wlListStr = strjoin(compose(fmtStr, lamVec), " ");

    % 1. Wave plist (direct input to COMSOL std2 -> wave -> plist)
    wavePlistPath = string(fullfile(options.OutputDir, [slug '_wave_plist.txt']));
    writeTextFile(wavePlistPath, wlListStr + newline);

    % 2. Single-geometry COMSOL parameter file
    paramPath = string(fullfile(options.OutputDir, [slug '_comsol_param.txt']));
    headerLines = strings(0, 1);
    headerLines(end+1) = sprintf("%% Adaptive Spectral COMSOL Sweep: %s", slug);
    if strlength(options.BasinTag) > 0 || strlength(options.OptimizedMetric) > 0
        headerLines(end+1) = sprintf("%% Basin: %s | Metric: %s", options.BasinTag, options.OptimizedMetric);
    end
    if isfinite(options.PeriodNm) && isfinite(options.RadiusNm)
        headerLines(end+1) = sprintf("%% Geometry: P = %.4f nm | r = %.4f nm | D = %.4f nm | phi = %.4f", ...
            options.PeriodNm, options.RadiusNm, 2 * options.RadiusNm, (2 * options.RadiusNm) / options.PeriodNm);
    end
    if isfinite(grid.params.maxGapCm1)
        maxGapStr = sprintf("%.1f cm^-1", grid.params.maxGapCm1);
    else
        maxGapStr = "none";
    end
    algStr = "greedy_prune";
    if isfield(grid.params, "algorithm")
        algStr = string(grid.params.algorithm);
    end
    headerLines(end+1) = sprintf("%% Wavelengths: N = %d | algorithm = %s | method = %s (%s) | tol_EE = %.3g%% | tol_Abs = %.3g pp | maxGap = %s", ...
        grid.nKnots, algStr, grid.params.method, grid.params.scale, ...
        grid.params.tolPct, grid.params.absTolPP, maxGapStr);
    headerLines(end+1) = sprintf("%% Achieved: maxErr_EE = %.4f%% (med %.4f%%) | maxErr_Abs = %.4f pp | intErr = %.4f%%", ...
        grid.maxRelErrEE_Pct, grid.medRelErrEE_Pct, grid.maxAbsErrAbs_PP, grid.integratedEE_ErrPct);
    headerLines(end+1) = sprintf("%% Note: lambda_L = %.4f nm is placed strictly FIRST for COMSOL withsol('sol1', ...).", lamVec(1));

    bodyLines = strings(0, 1);
    if isfinite(options.PeriodNm)
        bodyLines(end+1) = sprintf("period ""%.4f"" [nm]", options.PeriodNm);
    end
    if isfinite(options.RadiusNm)
        bodyLines(end+1) = sprintf("particle_r ""%.4f"" [nm]", options.RadiusNm);
    end
    bodyLines(end+1) = sprintf("wl ""%s"" [nm]", wlListStr);
    writeTextFile(paramPath, strjoin([headerLines(:); bodyLines(:)], newline) + newline);

    % 3. Optional standalone step-halving midpoint list
    stepHalfPath = "";
    if isfield(grid, "stepHalvingMidpointsLambdaNm") && ~isempty(grid.stepHalvingMidpointsLambdaNm)
        midVec = double(grid.stepHalvingMidpointsLambdaNm(:)');
        midStr = strjoin(compose(fmtStr, [lamVec(1), midVec]), " ");
        stepHalfPath = string(fullfile(options.OutputDir, [slug '_step_halving_plist.txt']));
        writeTextFile(stepHalfPath, midStr + newline);
    end

    % 4. Build metadata manifest
    surrEE_knots = interp1(grid.shiftFine, grid.sourceEE, grid.shiftCm1, "linear");
    surrAbs_knots = NaN(size(grid.shiftCm1));
    if ~isempty(grid.sourceAbs)
        surrAbs_knots = interp1(grid.shiftFine, grid.sourceAbs, grid.shiftCm1, "linear");
    end
    % Populate standalone laser anchor (shift == 0) when outside shiftFine
    zeroIdx = find(abs(grid.shiftCm1) <= 1e-9);
    if ~isempty(zeroIdx)
        if isfield(grid, "laserValueEE") && isfinite(grid.laserValueEE)
            surrEE_knots(zeroIdx) = grid.laserValueEE;
        end
        if isfield(grid, "laserValueAbs") && isfinite(grid.laserValueAbs)
            surrAbs_knots(zeroIdx) = grid.laserValueAbs;
        end
    end

    manifest = struct();
    manifest.slug                 = string(options.Slug);
    manifest.label                = options.Label;
    manifest.basinTag             = options.BasinTag;
    manifest.optimizedMetric      = options.OptimizedMetric;
    manifest.periodNm             = options.PeriodNm;
    manifest.radiusNm             = options.RadiusNm;
    manifest.diameterNm           = 2 * options.RadiusNm;
    if isfinite(options.PeriodNm) && options.PeriodNm > 0
        manifest.packingFactor    = (2 * options.RadiusNm) / options.PeriodNm;
        manifest.pScaledLaser     = options.PeriodNm / grid.params.lambdaLaserNm;
    else
        manifest.packingFactor    = NaN;
        manifest.pScaledLaser     = NaN;
    end
    manifest.timestamp            = string(datetime("now", "Format", "yyyy-MM-dd'T'HH:mm:ss"));
    manifest.nKnots               = grid.nKnots;
    if isfield(grid, "nStokesKnots")
        manifest.nStokesKnots     = grid.nStokesKnots;
    else
        manifest.nStokesKnots     = grid.nKnots;
    end
    if isfield(grid, "hasStandaloneLaserAnchor")
        manifest.hasStandaloneLaserAnchor = logical(grid.hasStandaloneLaserAnchor);
    else
        manifest.hasStandaloneLaserAnchor = false;
    end
    manifest.nBaseKnots           = grid.nBaseKnots;
    manifest.nInitialAnchors      = grid.nInitialAnchors;
    manifest.nGapSeeds            = grid.nGapSeeds;
    manifest.nInserted            = grid.nInserted;
    manifest.nPruned              = grid.nPruned;
    manifest.nStepHalvingAdded    = grid.nStepHalvingAdded;
    manifest.nInLowShift0to100    = grid.nInLowShift0to100;
    manifest.converged            = grid.converged;
    manifest.minStepActualCm1     = grid.minStepActualCm1;
    manifest.medStepActualCm1     = grid.medStepActualCm1;
    manifest.maxStepActualCm1     = grid.maxStepActualCm1;
    manifest.maxRelErrEE_Pct      = grid.maxRelErrEE_Pct;
    manifest.medRelErrEE_Pct      = grid.medRelErrEE_Pct;
    manifest.maxAbsErrAbs_PP      = grid.maxAbsErrAbs_PP;
    manifest.integratedEE_True    = grid.integratedEE_True;
    if isfield(grid, "integratedEE_Interp")
        manifest.integratedEE_Interp = grid.integratedEE_Interp;
    else
        manifest.integratedEE_Interp = grid.integratedEE_Makima;
    end
    manifest.integratedEE_Makima  = grid.integratedEE_Makima;
    manifest.integratedEE_ErrPct  = grid.integratedEE_ErrPct;
    manifest.params               = grid.params;
    manifest.detectedPeaks        = grid.detectedPeaks;
    manifest.shiftCm1             = grid.shiftCm1(:)';
    manifest.lambdaNm             = grid.lambdaNm(:)';
    manifest.isMandatory          = logical(grid.isMandatory(:)');
    manifest.surrogateEE_atKnots  = surrEE_knots(:)';
    manifest.surrogateAbs_atKnots = surrAbs_knots(:)';
    if ~isempty(grid.stepHalvingMidpointsLambdaNm)
        manifest.stepHalvingMidpointsShiftCm1 = grid.stepHalvingMidpointsShiftCm1(:)';
        manifest.stepHalvingMidpointsLambdaNm = grid.stepHalvingMidpointsLambdaNm(:)';
    else
        manifest.stepHalvingMidpointsShiftCm1 = [];
        manifest.stepHalvingMidpointsLambdaNm = [];
    end

    jsonPath = string(fullfile(options.OutputDir, [slug '_manifest.json']));
    writeTextFile(jsonPath, string(jsonencode(manifest, PrettyPrint=true)));

    matPath = "";
    if options.WriteMat
        matPath = string(fullfile(options.OutputDir, [slug '_manifest.mat']));
        save(matPath, "manifest", "grid");
    end

    files = struct( ...
        "wavePlistFile", wavePlistPath, ...
        "comsolParamFile", paramPath, ...
        "stepHalvingPlistFile", stepHalfPath, ...
        "manifestJsonFile", jsonPath, ...
        "manifestMatFile", matPath);
end

function writeTextFile(filePath, content)
    fid = fopen(filePath, "w");
    if fid == -1
        error("exportAdaptiveSpectralSweepToComsol:FileOpenError", ...
            "Could not open file for writing: %s", filePath);
    end
    cleanupObj = onCleanup(@() fclose(fid));
    fprintf(fid, "%s", content);
end
