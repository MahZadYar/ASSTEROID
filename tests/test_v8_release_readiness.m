% test_v8_release_readiness.m — Release gate assertions for ASSTEROID v8.0.0.
function test_v8_release_readiness()
    codebaseRoot = fileparts(fileparts(mfilename("fullpath")));
    if exist("assteroidVersion", "file") ~= 2
        addpath(codebaseRoot);
        setup_project;
    end

    fprintf("=== Starting test_v8_release_readiness ===\n");

    %% 1. Version SSoT & metadata files
    [verStr, info] = assteroidVersion();
    assert(verStr == "8.0.0", "Expected assteroidVersion == 8.0.0, got %s.", verStr);
    assert(info.Codename == "REE-AuNPoM-Hex", "Unexpected codename: %s.", info.Codename);
    assert(info.Tag == "v8.0.0", "Unexpected tag: %s.", info.Tag);

    cffPath = fullfile(codebaseRoot, "CITATION.cff");
    assert(isfile(cffPath), "CITATION.cff missing.");
    cffText = fileread(cffPath);
    assert(contains(cffText, "version: 8.0.0"), "CITATION.cff version must be 8.0.0.");

    zenPath = fullfile(codebaseRoot, ".zenodo.json");
    assert(isfile(zenPath), ".zenodo.json missing.");
    zenData = jsondecode(fileread(zenPath));
    assert(~isfield(zenData, "metadata"), "GitHub .zenodo.json must be flat (no outer 'metadata' wrapper).");
    assert(string(zenData.version) == "8.0.0", ".zenodo.json version must be 8.0.0.");
    assert(string(zenData.upload_type) == "software", ".zenodo.json upload_type must be 'software'.");
    assert(string(zenData.license) == "mit", ".zenodo.json license must be 'mit'.");

    db = createDatabaseStruct(ProjectName="REE-AuNPoM-Hex");
    assert(string(db.Global.SoftwareVersion) == "8.0.0", "db.Global.SoftwareVersion must match 8.0.0.");
    assert(~isfield(db.Global, "PaperDOI"), "db.Global must not include PaperDOI.");
    reqGlobalFields = ["Geometry", "Substrate", "Solver", "DesignParams", "TargetMetrics"];
    for gf = reqGlobalFields
        assert(isfield(db.Global, gf), "db.Global missing required field '%s'.", gf);
    end

    sess = AssteroidSession(tempdir);
    st = sess.getStatusStruct();
    assert(string(st.softwareVersion) == "8.0.0", "Session status softwareVersion must match 8.0.0.");
    fprintf("  [1] Version SSoT, CITATION.cff, .zenodo.json, db.Global & session PASSED.\n");

    %% 2. Monotonic 9-gas catalog order
    cat = getBuiltInAnalyteCatalog();
    expectedOrder = ["SF6", "SO2", "CO2", "C2H2", "H2S", "CH4", "C2H4", "NH3", "H2O"];
    assert(isequal([cat.key], expectedOrder), "Built-in analyte catalog must be ordered monotonically by Stokes shift.");
    fprintf("  [2] Monotonic 9-gas analyte catalog order PASSED.\n");

    %% 3. dedupGeometries & corr_calc unit checks
    S = struct( ...
        "period", [700; 700.0004; 800; 900], ...
        "radius", [150; 150.0002; 160; 170], ...
        "lambda", linspace(785, 1100, 8), ...
        "EE_V",   [1; 2; 3; 4] .* ones(1, 8));
    [Sdedup, dStats] = dedupGeometries(S, Tolerance=1e-3, Keep="first");
    assert(dStats.removedCount == 1 && dStats.outputCount == 3, "dedupGeometries should remove 1 duplicate.");
    assert(isequal(size(Sdedup.lambda), [1, 8]), "Shared [1 x L] lambda must be preserved.");
    assert(isequal(Sdedup.EE_V(:, 1), [1; 3; 4]), "Keep='first' must retain row 1.");

    [kS, kV] = corr_calc(800, 200);
    D = 400; P = 800;
    assert(abs(kS - (1 + (2*pi/sqrt(3))*(D/P)^2)) < 1e-12, "corr_calc kappa_S formula mismatch.");
    assert(abs(kV - (1 - (pi*D^3)/(3*sqrt(3)*3000*P^2))) < 1e-12, "corr_calc kappa_V formula mismatch.");
    fprintf("  [3] dedupGeometries & corr_calc PASSED.\n");

    %% 4. createDataPredictor with [1 x L] lambda + SpectralStorage encoding
    [pg, rg] = meshgrid([700, 800, 900], [120, 160, 200]);
    p = pg(:); r = rg(:);
    lam = linspace(785, 1100, 12);
    simRaw = struct( ...
        "period", p, ...
        "radius", r, ...
        "lambda", lam, ...
        "EE_V",   100 + (p - 700) + (r - 120) + linspace(0, 50, 12));
    simEnc = SpectralStorage.encodeBranch(simRaw, Mode="log_uint16");
    assert(SpectralStorage.isEncodedSpectral(simEnc.EE_V), "Expected encoded SpectralStorage field.");
    pred = createDataPredictor(simEnc, TargetNames="EE_V", InterpMethod="linear", SpectralMethod="linear");
    yOut = pred.predictSpectral(800, 160, [800, 950]);
    assert(isequal(size(yOut), [2, 1]) && all(isfinite(yOut)), ...
        "createDataPredictor must handle [1 x L] lambda and SpectralStorage inputs.");
    fprintf("  [4] createDataPredictor [1xL] + SpectralStorage PASSED.\n");

    %% 5. validatePipelineConfig Windows backslash preservation
    badCfg = struct( ...
        "workDir", "D:\OneDrive\Missing", ...
        "rawDataFiles", "D:\OneDrive\Missing\nonexistent.mat", ...
        "riCsvFile", "", ...
        "outputModelFile", "model.mat", ...
        "metricsToTrain", "auto");
    caught = false;
    try
        validatePipelineConfig(badCfg);
    catch ME
        caught = true;
        assert(contains(ME.message, "D:\OneDrive\Missing\nonexistent.mat"), ...
            "validatePipelineConfig must preserve Windows backslashes; got: %s", ME.message);
    end
    assert(caught, "validatePipelineConfig should error for missing file.");
    fprintf("  [5] validatePipelineConfig backslash preservation PASSED.\n");

    %% 6. Zero forbidden legacy grant strings across active files
    forbidden = ["NanoTRAACES", "WP01"];
    scanDirs = [string(codebaseRoot), fullfile(codebaseRoot, "src"), ...
                fullfile(codebaseRoot, "scripts"), fullfile(codebaseRoot, "docs"), ...
                fullfile(codebaseRoot, "tests"), fullfile(codebaseRoot, "tools")];
    exts = [".m", ".html", ".css", ".js", ".md", ".cff", ".json"];
    for dIdx = 1:numel(scanDirs)
        d = scanDirs(dIdx);
        if dIdx == 1
            entries = dir(d);
            entries = entries(~[entries.isdir]);
        else
            entries = dir(fullfile(d, "**", "*"));
            entries = entries(~[entries.isdir]);
        end
        for k = 1:numel(entries)
            [~, nm, ext] = fileparts(entries(k).name);
            if ~ismember(lower(string(ext)), exts)
                continue;
            end
            if string(nm) == "test_v8_release_readiness"
                continue;
            end
            fPath = fullfile(entries(k).folder, entries(k).name);
            if contains(fPath, [filesep 'legacy' filesep])
                continue;
            end
            txt = fileread(fPath);
            for fIdx = 1:numel(forbidden)
                assert(~contains(txt, forbidden(fIdx), "IgnoreCase", true), ...
                    "Forbidden legacy label '%s' found in %s.", forbidden(fIdx), fPath);
            end
        end
    end
    fprintf("  [6] Zero legacy grant strings across active repo PASSED.\n");

    fprintf("=== test_v8_release_readiness PASSED! ===\n");
end
