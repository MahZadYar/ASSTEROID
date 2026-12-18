%% run_AdaptiveSpectralSampling.m
% Thin CLI entry point for surrogate-guided adaptive spectral COMSOL sweep
% generation using curvature-seeded de Boor empirical error equidistribution
% (default: spline in log10 space on [100, 4200] cm^-1 + standalone 785 nm).
%
% Example:
%   setup_project;
%   results = run_AdaptiveSpectralSampling();

function results = run_AdaptiveSpectralSampling(options)
arguments
    options.DatabaseFile (1,1) string = ""
    options.OutputDir (1,1) string = ""
    options.Geometries = []
    options.Algorithm (1,1) string {mustBeMember(options.Algorithm, ["equidistribute", "greedy_prune"])} = "equidistribute"
    options.Method (1,1) string {mustBeMember(options.Method, ["spline", "makima", "pchip", "linear"])} = "spline"
    options.Scale (1,1) string {mustBeMember(options.Scale, ["log10", "linear"])} = "log10"
    options.TolPct (1,1) double {mustBePositive} = 0.5
    options.AbsTolPP (1,1) double {mustBePositive} = 1.0
    options.UseAbsGuard (1,1) logical = true
    options.ShiftMinCm1 (1,1) double {mustBeNonnegative} = 100.0
    options.ShiftMaxCm1 (1,1) double {mustBePositive} = 4200.0
    options.MinStepCm1 (1,1) double {mustBeNonnegative} = 3.0
    options.MaxGapCm1 (1,1) double {mustBePositive} = Inf
    options.EnablePruning (1,1) logical = true
end

    thisDir   = string(fileparts(mfilename("fullpath")));
    repoRoot  = fileparts(fileparts(thisDir));
    wsRoot    = fileparts(fileparts(repoRoot));
    setupFile = fullfile(repoRoot, "setup_project.m");
    if isfile(setupFile)
        run(setupFile);
    end

    dbFile = options.DatabaseFile;
    if strlength(dbFile) == 0
        dbFile = fullfile(wsRoot, "Database", "database.mat");
    end
    outDir = options.OutputDir;
    if strlength(outDir) == 0
        outDir = fullfile(wsRoot, "Database", "Params", "AdaptiveSpectral");
    end

    geoms = options.Geometries;
    if isempty(geoms)
        geoms = [ ...
            struct("Slug", "10_abs_laser",  "BasinTag", "1|0",  "OptimizedMetric", "Abs_laser",  "Label", "1|0 (Abs^L)",        "StepHalvingWindow", []), ...
            struct("Slug", "13m_eev_broad", "BasinTag", "1|3-", "OptimizedMetric", "EE_V_broad", "Label", "1|3- (EE_V^broad)",  "StepHalvingWindow", [100, 300]), ...
            struct("Slug", "13p_eev_broad", "BasinTag", "1|3+", "OptimizedMetric", "EE_V_broad", "Label", "1|3+ (EE_V^broad)",  "StepHalvingWindow", []), ...
            struct("Slug", "23_eev_h2o",    "BasinTag", "2|3",  "OptimizedMetric", "EE_V_H2O",   "Label", "2|3 (EE_V^H2O)",     "StepHalvingWindow", []) ...
        ];
    end

    cfg = adaptiveSpectralSamplingConfig( ...
        DatabaseFile = dbFile, ...
        OutputDir = outDir, ...
        Geometries = geoms, ...
        Algorithm = options.Algorithm, ...
        Method = options.Method, ...
        Scale = options.Scale, ...
        TolPct = options.TolPct, ...
        AbsTolPP = options.AbsTolPP, ...
        UseAbsGuard = options.UseAbsGuard, ...
        ShiftMinCm1 = options.ShiftMinCm1, ...
        ShiftMaxCm1 = options.ShiftMaxCm1, ...
        MinStepCm1 = options.MinStepCm1, ...
        MaxGapCm1 = options.MaxGapCm1, ...
        EnablePruning = options.EnablePruning);

    reporter = ProgressReporter(Mode="console");
    results = runAdaptiveSpectralSamplingWorkflow(cfg, reporter);
    disp(results.summaryTable);
end
