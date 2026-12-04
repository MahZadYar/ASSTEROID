function tests = test_predict_vis_sidecar
%test_predict_vis_sidecar Verify headless dual-frame and expanded physical_pd sidecar prediction.
    tests = functiontests(localfunctions);
end

function setupOnce(testCase)
    thisDir = fileparts(mfilename("fullpath"));
    assteroidRoot = fileparts(thisDir);
    if ~exist("predictVisualizationSidecar", "file")
        addpath(assteroidRoot);
        setup_project;
    end
    wpRoot = fileparts(fileparts(assteroidRoot));
    dbPath = fullfile(wpRoot, "Database", "database.mat");
    testCase.assumeTrue(isfile(dbPath), "Database/database.mat required for surrogate sidecar test.");
    S = load(dbPath, "db");
    testCase.TestData.model = S.db.Model.Model;
    testCase.TestData.ri    = S.db.RI;
    testCase.TestData.tmpDir = tempname;
    mkdir(testCase.TestData.tmpDir);
    testCase.addTeardown(@() rmdir(testCase.TestData.tmpDir, "s"));
end

function testDualFramesSidecar(testCase)
    outH5 = fullfile(testCase.TestData.tmpDir, "vis_dual.h5");
    info = predictVisualizationSidecar( ...
        Model         = testCase.TestData.model, ...
        Ri            = testCase.TestData.ri, ...
        OutputH5      = outH5, ...
        FrameMode     = "dual_frames", ...
        ShiftRangeCm1 = [0, 4200], ...
        NumLambda     = 5, ...
        ULim          = [0.70, 1.78], ...
        PhiLim        = [0.19, 0.98], ...
        Nu            = 12, ...
        Nphi          = 10, ...
        Metrics       = ["Abs", "EE_V"], ...
        StorageType   = "log_uint16", ...
        Verbose       = false);

    testCase.verifyTrue(isfile(outH5));
    testCase.verifyEqual(info.frameMode, "dual_frames");

    % Verify StaticLaser datasets and expanded ComovingScattering datasets
    uS = h5read(outH5, "/StaticLaser/u");
    phiS = h5read(outH5, "/StaticLaser/phi");
    eeRawS = h5read(outH5, "/StaticLaser/EE_V");
    eeBroadS = h5read(outH5, "/StaticLaser/EE_V_broad");
    testCase.verifyEqual(numel(uS), 12);
    testCase.verifyEqual(numel(phiS), 10);
    testCase.verifyEqual(size(eeRawS), [120, 5]);
    testCase.verifyEqual(numel(eeBroadS), 120);
    testCase.verifyTrue(all(isfinite(eeBroadS)));

    eeRawC = h5read(outH5, "/ComovingScattering/EE_V");
    eeAvgC = h5read(outH5, "/ComovingScattering/EE_V_spectral_avg");
    testCase.verifyEqual(size(eeRawC), [120, 5]);
    testCase.verifyEqual(numel(eeAvgC), 120);
    testCase.verifyTrue(all(isfinite(eeAvgC)));

    % Verify log_uint16 roundtrip decoding via SpectralStorage
    enc = info.groups.ComovingScattering.encodings.EE_V;
    decoded = SpectralStorage.decodeSidecarBlock(eeRawC, enc);
    testCase.verifyTrue(all(decoded(:) > 0));
end

function testExpandedPhysicalPDSidecar(testCase)
    outH5 = fullfile(testCase.TestData.tmpDir, "vis_pd.h5");
    info = predictVisualizationSidecar( ...
        Model         = testCase.TestData.model, ...
        Ri            = testCase.TestData.ri, ...
        OutputH5      = outH5, ...
        FrameMode     = "physical_pd", ...
        ShiftRangeCm1 = [0, 4200], ...
        NumLambda     = 4, ...
        PLimNm        = [1400, 2000], ...
        DLimNm        = [400, 1800], ...
        StepPNm       = 200, ...
        StepDNm       = 200, ...
        Metrics       = "EE_V", ...
        StorageType   = "single", ...
        Verbose       = false);

    testCase.verifyTrue(isfile(outH5));
    p = h5read(outH5, "/Pred/period");
    ee = h5read(outH5, "/Pred/EE_V");
    testCase.verifyTrue(max(p) >= 1800);
    testCase.verifyEqual(size(ee, 1), numel(p));
    testCase.verifyEqual(size(ee, 2), 4);
    testCase.verifyTrue(all(isfinite(ee(:))));
end
