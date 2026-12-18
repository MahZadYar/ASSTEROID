function cfg = adaptiveSpectralSamplingConfig(options)
%adaptiveSpectralSamplingConfig Build validated config for adaptive spectral sampling.
%
%   cfg = adaptiveSpectralSamplingConfig(Name=Value) creates a flat,
%   JSON-serializable configuration struct for
%   runAdaptiveSpectralSamplingWorkflow following ASSTEROID's
%   Config -> Workflow orchestration pattern.
%
%   Key Name-Value Options:
%       DatabaseFile          - Path to database.mat (for model/RI/Optima lookup)
%       OutputDir             - Destination directory for COMSOL sweep files
%       Geometries            - Table or struct array with fields PeriodNm, RadiusNm
%                               (optional: Slug, BasinTag, OptimizedMetric, Label,
%                               StepHalvingWindow, ExtraAnchorShiftsCm1)
%       Algorithm             - "equidistribute" (default) | "greedy_prune"
%       PrimaryMetric         - Surrogate channel for error control (default: "EE_V")
%       UseAbsGuard           - Include Abs channel in error check (default: true)
%       Method                - "spline" (default) | "makima" | "pchip" | "linear"
%       Scale                 - "log10" (default) | "linear"
%       TolPct                - Max relative error (%) on PrimaryMetric (default: 0.5)
%       AbsTolPP              - Max absolute error (pp) on Abs (default: 1.0)
%       SignalFloorFraction   - Peak-relative floor fraction (default: 0.0)
%       LambdaLaserNm         - Excitation wavelength in nm (default: 785.0)
%       IncludeLaserAnchor    - Prepend standalone 0 cm^-1 / LambdaLaserNm anchor (default: true)
%       ShiftMinCm1           - Start Stokes Raman shift in cm^-1 (default: 100.0)
%       ShiftMaxCm1           - End Stokes Raman shift in cm^-1 (default: 4200.0)
%       FineStepCm1           - Dense surrogate evaluation step in cm^-1 (default: 1.0)
%       MandatoryShiftsCm1    - Interior Stokes shifts always kept (default: [])
%       IncludeRayleighAnchor - Add lambda_RA1 if inside span (default: false)
%       Nsup                  - Superstrate refractive index (default: 1.0)
%       LockPeakAnchors       - Lock prominent extrema as mandatory (default: false)
%       MinStepCm1            - Minimum spacing between knots in cm^-1 (default: 3.0)
%       MaxGapCm1             - Optional blind-spot gap ceiling in cm^-1 (default: Inf)
%       MaxKnots              - Max Stokes knots searched by equidistribute (default: 200)
%       EquidistributeIters   - Max de Boor iterations per trial M (default: 20)
%       MaxIterations         - Max greedy insertion steps (default: 600)
%       EnablePruning         - Enable backward pruning in greedy_prune (default: true)
%       ExecutionEnvironment  - "cpu" (default) | "gpu" | "auto"
%       RoundDigits           - Decimal digits for exported lambdaNm (default: 4)
%       ExportFiles           - Write COMSOL .txt/.json/.mat files (default: true)
%
%   See also: generateAdaptiveSpectralGrid, exportAdaptiveSpectralSweepToComsol,
%             runAdaptiveSpectralSamplingWorkflow

arguments
    options.DatabaseFile (1,1) string = ""
    options.OutputDir (1,1) string = ""
    options.Geometries = []
    options.Algorithm (1,1) string {mustBeMember(options.Algorithm, ["equidistribute", "greedy_prune"])} = "equidistribute"
    options.PrimaryMetric (1,1) string = "EE_V"
    options.UseAbsGuard (1,1) logical = true
    options.Method (1,1) string {mustBeMember(options.Method, ["spline", "makima", "pchip", "linear"])} = "spline"
    options.Scale (1,1) string {mustBeMember(options.Scale, ["log10", "linear"])} = "log10"
    options.TolPct (1,1) double {mustBePositive} = 0.5
    options.AbsTolPP (1,1) double {mustBePositive} = 1.0
    options.SignalFloorFraction (1,1) double {mustBeNonnegative, mustBeLessThan(options.SignalFloorFraction, 1)} = 0.0
    options.LambdaLaserNm (1,1) double {mustBePositive} = 785.0
    options.IncludeLaserAnchor (1,1) logical = true
    options.ShiftMinCm1 (1,1) double {mustBeNonnegative} = 100.0
    options.ShiftMaxCm1 (1,1) double {mustBePositive} = 4200.0
    options.FineStepCm1 (1,1) double {mustBePositive} = 1.0
    options.MandatoryShiftsCm1 (1,:) double = []
    options.IncludeRayleighAnchor (1,1) logical = false
    options.Nsup (1,1) double {mustBePositive} = 1.0
    options.LockPeakAnchors (1,1) logical = false
    options.MinStepCm1 (1,1) double {mustBeNonnegative} = 3.0
    options.MaxGapCm1 (1,1) double {mustBePositive} = Inf
    options.MaxKnots (1,1) double {mustBePositive, mustBeInteger} = 200
    options.EquidistributeIters (1,1) double {mustBePositive, mustBeInteger} = 20
    options.MaxIterations (1,1) double {mustBePositive, mustBeInteger} = 600
    options.EnablePruning (1,1) logical = true
    options.ExecutionEnvironment (1,1) string {mustBeMember(options.ExecutionEnvironment, ["cpu", "gpu", "auto"])} = "cpu"
    options.RoundDigits (1,1) double {mustBeNonnegative, mustBeInteger} = 4
    options.ExportFiles (1,1) logical = true
end

    if options.ShiftMaxCm1 <= options.ShiftMinCm1
        error("adaptiveSpectralSamplingConfig:InvalidShiftRange", ...
            "ShiftMaxCm1 (%.1f) must exceed ShiftMinCm1 (%.1f).", ...
            options.ShiftMaxCm1, options.ShiftMinCm1);
    end

    cfg = struct();
    cfg.databaseFile          = options.DatabaseFile;
    cfg.outputDir             = options.OutputDir;
    cfg.geometries            = options.Geometries;
    cfg.algorithm             = options.Algorithm;
    cfg.primaryMetric         = options.PrimaryMetric;
    cfg.useAbsGuard           = options.UseAbsGuard;
    cfg.method                = options.Method;
    cfg.scale                 = options.Scale;
    cfg.tolPct                = options.TolPct;
    cfg.absTolPP              = options.AbsTolPP;
    cfg.signalFloorFraction   = options.SignalFloorFraction;
    cfg.lambdaLaserNm         = options.LambdaLaserNm;
    cfg.includeLaserAnchor    = options.IncludeLaserAnchor;
    cfg.shiftMinCm1           = options.ShiftMinCm1;
    cfg.shiftMaxCm1           = options.ShiftMaxCm1;
    cfg.fineStepCm1           = options.FineStepCm1;
    cfg.mandatoryShiftsCm1    = options.MandatoryShiftsCm1;
    cfg.includeRayleighAnchor = options.IncludeRayleighAnchor;
    cfg.nsup                  = options.Nsup;
    cfg.lockPeakAnchors       = options.LockPeakAnchors;
    cfg.minStepCm1            = options.MinStepCm1;
    cfg.maxGapCm1             = options.MaxGapCm1;
    cfg.maxKnots              = options.MaxKnots;
    cfg.equidistributeIters   = options.EquidistributeIters;
    cfg.maxIterations         = options.MaxIterations;
    cfg.enablePruning         = options.EnablePruning;
    cfg.executionEnvironment  = options.ExecutionEnvironment;
    cfg.roundDigits           = options.RoundDigits;
    cfg.exportFiles           = options.ExportFiles;
end
