% test_pipeline.m — Self-contained end-to-end synthetic pipeline smoke test.
function test_pipeline()
    codebaseRoot = fileparts(fileparts(mfilename("fullpath")));
    if exist("runTrainingWorkflow", "file") ~= 2
        addpath(codebaseRoot);
        setup_project;
    end

    fprintf("=== Starting test_pipeline (synthetic end-to-end) ===\n");
    rng(42);

    origPwd = pwd;
    [~, tmpLeaf] = fileparts(tempname);
    tmpDir = fullfile(tempdir, "assteroid_test_pipeline_" + string(tmpLeaf));
    mkdir(tmpDir);
    cTmp = onCleanup(@() localCleanup(origPwd, tmpDir)); %#ok<NASGU>

    % Build compact synthetic SoA database
    [Pg, Rg] = meshgrid(linspace(600, 1000, 5), linspace(100, 220, 4));
    keep = Rg(:) < Pg(:) * 0.48;
    p = Pg(keep);
    r = Rg(keep);
    lam = linspace(785, 1170, 12);
    N = numel(p);
    L = numel(lam);

    db = createDatabaseStruct(ProjectName="SyntheticPipeline", Authors="REE-AuNPoM-Hex");
    db.Sim.period = p;
    db.Sim.radius = r;
    db.Sim.lambda = lam;
    db.Sim.Abs = 0.25 + 0.3 * rand(N, L);
    db.Sim.EF_max = 1e4 * (1 + rand(N, L));
    db.Sim.EE_V = 100 * (1 + rand(N, L));
    db.Sim.EE_S = 5e3 * (1 + rand(N, L));
    [db.Sim.kappa_S, db.Sim.kappa_V] = corr_calc(p, r);

    dataFile = fullfile(tmpDir, "database.mat");
    DatabaseEngine.saveDatabase(db, dataFile);

    cfg = trainingConfig( ...
        WorkDir=tmpDir, ...
        RawDataFiles=dataFile, ...
        OutputModelFile=fullfile(tmpDir, "smoke_model.mat"), ...
        MetricsToTrain=["Abs", "EF_max", "EE_V", "EE_S"], ...
        FeatureSchema="v4_ray", ...
        MaxEpochs=2, ...
        MiniBatchSize=64, ...
        Holdout=0.25, ...
        ValSplit=0.5, ...
        Plots="none", ...
        Verbose=false, ...
        SaveArtifacts=true);

    % validatePipelineConfig must preserve Windows backslashes cleanly
    cfgVal = struct( ...
        "workDir", tmpDir, ...
        "rawDataFiles", string(dataFile), ...
        "riCsvFile", "", ...
        "outputModelFile", string(cfg.outputModelFile), ...
        "metricsToTrain", string(cfg.metricsToTrain));
    assert(validatePipelineConfig(cfgVal), "Pipeline config validation failed.");

    results = runTrainingWorkflow(cfg, ProgressReporter.silent());
    assert(isfield(results, "model") && isstruct(results.model), ...
        "Training workflow must return a model struct.");
    assert(isfile(cfg.outputModelFile), "Saved model file must exist.");
    assert(string(results.model.architecture) == "ray_tensor", ...
        "Default architecture should be ray_tensor.");

    fprintf("=== test_pipeline PASSED ===\n");
end

function localCleanup(origPwd, d)
    try cd(origPwd); catch; end
    if isfolder(d)
        try rmdir(d, "s"); catch; end
    end
end
