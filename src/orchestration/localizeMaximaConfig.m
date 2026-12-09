function cfg = localizeMaximaConfig(options)
    % localizeMaximaConfig  Build configuration struct for maxima localization.
    %
    %   cfg = localizeMaximaConfig(Name=Value) creates a validated configuration
    %   struct for runLocalizationWorkflow. All parameters have sensible defaults
    %   and can be overridden individually. This config builder enables both CLI
    %   scripts and uihtml apps to construct workflow configurations consistently.
    %
    %   See also: runLocalizationWorkflow, computeDenseGridParams, ProgressReporter

    arguments
        options.DataSource (1,1) string {mustBeMember(options.DataSource, ["model", "interpolation", "predictions"])} = "model"
        options.DataFile (1,1) string = ""
        options.DiscreteOnly (1,1) logical = false
        options.WorkDir (1,1) string = string(pwd)
        options.ModelFile (1,1) string = ""
        options.RiCsvFile (1,1) string = ""
        options.PredictionFile (1,1) string = ""
        options.AnalyteSpectrumFile (1,1) string = ""
        options.AnalyteSpectrum (1,1) struct = struct()
        options.AnalyteLibrary (:,:) struct = struct([])
        options.LambdaLaser (1,1) double {mustBePositive} = 785
        options.PLimits (1,2) double {mustBePositive} = [750, 950]
        options.RLimits (1,2) double {mustBePositive} = [50, 700]
        options.StokesShiftLimits (1,2) double = [0, 0]
        options.Resolution (1,1) double {mustBePositive} = 0.7
        options.StokesShiftResolution (1,1) double {mustBePositive} = 1
        options.CoordFrame (1,1) string {mustBeMember(options.CoordFrame, ["PR", "dimensionless"])} = "PR"
        options.PLamLimits (1,2) double {mustBePositive} = [0.7, 1.8]
        options.DPLimits (1,2) double {mustBePositive} = [0.1, 0.98]
        options.NumPLam (1,1) double {mustBePositive, mustBeInteger} = 800
        options.NumDP (1,1) double {mustBePositive, mustBeInteger} = 500
        options.LinkMetricsToGrid (1,1) logical = true
        options.MetricsShiftLimits (1,2) double = [100, 4200]
        options.MetricsToLocate (1,:) string = ["Absorptance", "EF_vol", "EF_surf"]
        options.RatioLimit (1,2) double = [0, Inf]
        options.RecomputePredictions (1,1) logical = true
        options.NumLocalMaxima (1,1) double {mustBePositive, mustBeInteger} = 20
        options.MultiStartPoints (1,1) double {mustBePositive, mustBeInteger} = 20
        options.MultiStartUseParallel (1,1) logical = true
        options.ShowIterationPaths (1,1) logical = false
        options.MultiStartDisplay (1,1) string {mustBeMember(options.MultiStartDisplay, ["off", "final", "iter", "diagnose"])} = "off"
        options.FunctionTolerance (1,1) double {mustBePositive} = 1e-6
        options.StepTolerance (1,1) double {mustBePositive} = 1e-5
        options.MaxIterations (1,1) double {mustBePositive, mustBeInteger} = 300
        options.FminconAlgorithm (1,1) string {mustBeMember(options.FminconAlgorithm, ["interior-point", "sqp", "active-set", "sqp-legacy"])} = "interior-point"
        options.MaxFunctionEvaluations (1,1) double {mustBePositive, mustBeInteger} = 1000
        options.ConstraintTolerance (1,1) double {mustBePositive} = 1e-5
        options.OptimalityTolerance (1,1) double {mustBePositive} = 1e-4
        options.UseAnalyticalGradients (1,1) logical = true
        options.UseGradientSeedInit (1,1) logical = true
        options.GradientSeedCount (1,1) double = 0
        options.GradientSeedGridSize (1,1) double {mustBePositive, mustBeInteger} = 20
        options.InitialPoints (:,2) double = zeros(0, 2)
        options.InitialCandidates table = table()
        options.GradientPercentile (1,1) double {mustBeNonnegative} = 1
        options.LaplacianFactor (1,1) double {mustBeNonnegative} = 0.5
        options.NeighborSuppressionRadius (1,1) double {mustBeNonnegative, mustBeInteger} = 3
        options.LocalWindowRadiusSteps (1,1) double {mustBePositive, mustBeInteger} = 6
        options.MinLocalWindow (1,1) double {mustBePositive} = 0.001
        options.TuningRadius (1,1) double {mustBePositive} = 0.02
        options.NeighborTolerance (1,1) double {mustBeNonnegative} = 1e-9
        options.BasinRetryCount (1,1) double {mustBePositive, mustBeInteger} = 2
        options.BasinRetryShrinkFactor (1,1) double {mustBePositive} = 1.0
        options.DestinationBoundPadding (1,1) double {mustBeNonnegative} = 0
        options.KeepRejectedSeeds (1,1) logical = true
        options.AllowGridEdgeOptima (1,1) logical = true
        options.AllowBasinBorderOptima (1,1) logical = false
        options.AnalyteWeightThreshold (1,1) double {mustBeNonnegative} = 1e-4
        options.BorderRejectFraction (1,1) double {mustBeNonnegative} = 0.02
        options.MetricVariant (1,1) string {mustBeValidMetricVariantOpt(options.MetricVariant)} = "avg"
        options.UseWatershedBasins (1,1) logical = true
        options.BasinSensitivity (1,1) double {mustBeNonnegative} = 0.0095
        options.BasinMinArea (1,1) double {mustBePositive} = 4
        options.BasinConnectivity (1,1) double {mustBeMember(options.BasinConnectivity, [4, 8])} = 8
        options.LogScale (1,1) logical = true
        options.InBasinStarts (1,1) double {mustBePositive, mustBeInteger} = 5
        options.BasinValueThreshold (1,1) double {mustBeInRange(options.BasinValueThreshold, 0, 100)} = 50
        options.BasinMap struct = struct([])
    end

    %% Normalise metrics using centralised alias resolver
    metricsNormalized = normalizeMetricNames(options.MetricsToLocate);
    if isempty(metricsNormalized)
        error("localizeMaximaConfig:NoMetrics", ...
            "MetricsToLocate must contain at least one valid metric.");
    end

    %% Validate data source requirements
    if options.DataSource == "model" && strlength(options.ModelFile) == 0
        % ModelFile will be resolved at workflow time; just warn if empty
    end
    if options.DataSource == "interpolation" && strlength(options.DataFile) == 0
        warning("localizeMaximaConfig:NoDataFile", ...
            "DataSource='interpolation' but DataFile is empty. " + ...
            "Provide a DataFile path before running the workflow.");
    end

    %% Compute dense grid parameters
    gridParams = computeDenseGridParams( ...
        LambdaLaser=options.LambdaLaser, ...
        PLimits=options.PLimits, ...
        RLimits=options.RLimits, ...
        StokesShiftLimits=options.StokesShiftLimits, ...
        Resolution=options.Resolution, ...
        StokesShiftResolution=options.StokesShiftResolution, ...
        OutputUnit="um", ...
        CoordFrame=options.CoordFrame, ...
        PLamLimits=options.PLamLimits, ...
        DPLimits=options.DPLimits, ...
        NumPLam=options.NumPLam, ...
        NumDP=options.NumDP);

    %% Build config struct
    cfg = struct();

    % Data source
    cfg.dataSource = options.DataSource;
    cfg.DataSource = options.DataSource;
    cfg.dataFile = options.DataFile;
    cfg.discreteOnly = options.DiscreteOnly;
    cfg.DiscreteOnly = options.DiscreteOnly;

    % File paths
    cfg.workDir = options.WorkDir;
    cfg.modelFile = options.ModelFile;
    cfg.riCsvFile = options.RiCsvFile;
    cfg.predictionFile = options.PredictionFile;
    cfg.analyteSpectrumFile = options.AnalyteSpectrumFile;
    cfg.analyteSpectrum = options.AnalyteSpectrum;
    cfg.analyteLibrary = options.AnalyteLibrary;

    % Grid (pre-computed, in µm for model consumption)
    cfg.coordFrame = gridParams.coordFrame;
    cfg.gridParams = gridParams;
    cfg.lambdaLaser = options.LambdaLaser;
    cfg.pLimits = gridParams.pLimits;
    cfg.rLimits = gridParams.rLimits;
    cfg.pLamLimits = options.PLamLimits;
    cfg.dpLimits = options.DPLimits;
    cfg.numPLam = options.NumPLam;
    cfg.numDP = options.NumDP;
    cfg.pList = gridParams.pList;
    cfg.rList = gridParams.rList;
    cfg.pLamSamples = gridParams.pLamSamples;
    cfg.dpSamples = gridParams.dpSamples;
    cfg.stokesShiftLimits = options.StokesShiftLimits;
    cfg.resolution = options.Resolution;
    cfg.stokesShiftResolution = options.StokesShiftResolution;

    % Metrics window
    cfg.linkMetricsToGrid = options.LinkMetricsToGrid;
    if options.LinkMetricsToGrid
        cfg.metricsShiftLimits = options.StokesShiftLimits;
    else
        cfg.metricsShiftLimits = options.MetricsShiftLimits;
    end

    % Metrics
    cfg.metricsToLocate = metricsNormalized;
    cfg.ratioLimit = options.RatioLimit;

    % Prediction control
    cfg.recomputePredictions = options.RecomputePredictions;
    cfg.RecomputePredictions = options.RecomputePredictions;

    % MultiStart
    cfg.numLocalMaxima = options.NumLocalMaxima;
    cfg.multiStartPoints = options.MultiStartPoints;
    cfg.multiStartUseParallel = options.MultiStartUseParallel;
    cfg.MultiStartUseParallel = options.MultiStartUseParallel;
    cfg.showIterationPaths = options.ShowIterationPaths;
    cfg.multiStartDisplay = options.MultiStartDisplay;
    cfg.functionTolerance = options.FunctionTolerance;
    cfg.stepTolerance = options.StepTolerance;
    cfg.maxIterations = options.MaxIterations;
    cfg.fminconAlgorithm = options.FminconAlgorithm;
    cfg.maxFunctionEvaluations = options.MaxFunctionEvaluations;
    cfg.constraintTolerance = options.ConstraintTolerance;
    cfg.optimalityTolerance = options.OptimalityTolerance;
    cfg.useAnalyticalGradients = options.UseAnalyticalGradients;
    cfg.useGradientSeedInit = options.UseGradientSeedInit;
    cfg.gradientSeedCount = options.GradientSeedCount;
    cfg.gradientSeedGridSize = options.GradientSeedGridSize;
    cfg.initialPoints = options.InitialPoints;
    cfg.initialCandidates = options.InitialCandidates;

    % Candidate detection
    cfg.gradientPercentile = options.GradientPercentile;
    cfg.laplacianFactor = options.LaplacianFactor;
    cfg.neighborSuppressionRadius = options.NeighborSuppressionRadius;
    cfg.localWindowRadiusSteps = options.LocalWindowRadiusSteps;
    cfg.minLocalWindow = options.MinLocalWindow;
    cfg.tuningRadius = options.TuningRadius;
    cfg.neighborTolerance = options.NeighborTolerance;
    cfg.basinRetryCount = options.BasinRetryCount;
    cfg.basinRetryShrinkFactor = options.BasinRetryShrinkFactor;
    cfg.destinationBoundPadding = options.DestinationBoundPadding;
    cfg.keepRejectedSeeds = options.KeepRejectedSeeds;
    cfg.allowGridEdgeOptima = options.AllowGridEdgeOptima;
    cfg.allowBasinBorderOptima = options.AllowBasinBorderOptima;
    cfg.analyteWeightThreshold = options.AnalyteWeightThreshold;
    cfg.borderRejectFraction = options.BorderRejectFraction;
    cfg.metricVariant = options.MetricVariant;

    % Watershed basins
    cfg.useWatershedBasins = options.UseWatershedBasins;
    cfg.basinSensitivity = options.BasinSensitivity;
    cfg.basinMinArea = options.BasinMinArea;
    cfg.basinConnectivity = options.BasinConnectivity;
    cfg.logScale = options.LogScale;
    cfg.inBasinStarts = options.InBasinStarts;
    cfg.basinValueThreshold = options.BasinValueThreshold;
    cfg.basinMap = options.BasinMap;
end

function mustBeValidMetricVariantOpt(v)
    p = parseMetricVariantName(v, IsVariantToken=true);
    if ~(p.isVariantToken && p.variantKind ~= "spectral")
        error("localizeMaximaConfig:InvalidMetricVariant", ...
            "Invalid MetricVariant '%s'. Expected laser, broad, broadband, avg, analyte, weighted, or an analyte key.", v);
    end
end
