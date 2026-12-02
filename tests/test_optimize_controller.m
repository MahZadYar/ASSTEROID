%% test_optimize_controller.m
% Unit tests for OptimizeController (Stage 5 MVC Controller)

setup_project;
fprintf("=== Starting test_optimize_controller ===\n");

testDir = fullfile(tempdir, "test_opt_controller");
if ~isfolder(testDir), mkdir(testDir); end

%% 1. Initialize session and headless controller
session = AssteroidSession(testDir);
assert(isstruct(session.db), "Session db must be a struct.");

ctl = OptimizeController(session, [], [], []);

%% 2. Test MetricChanged event
ctl.handleEvent("MetricChanged", struct("metric", "Absorptance", "metricVariant", "laser"));
fprintf("  ✓ MetricChanged event handled cleanly.\n");

%% 3. Test SaveOptimaToDb event
sampleSeeds = [
    struct("Tag", "Peak_A", "P", 720.5, "R", 115.0), ...
    struct("Tag", "Peak_B", "P", 840.0, "R", 185.5)
];

ctl.handleEvent("SaveOptimaToDb", struct("seeds", sampleSeeds));
assert(isfield(session.db, "Optima"), "session.db.Optima must exist after saving optima.");
assert(numel(session.db.Optima.period) == 2, "Expected 2 saved optima in database.");
assert(session.db.Optima.period(1) == 720.5, "First period mismatch.");
assert(session.db.Optima.radius(2) == 185.5, "Second radius mismatch.");
assert(session.db.Optima.basinTag(1) == "Peak_A", "First tag mismatch.");
fprintf("  ✓ SaveOptimaToDb event correctly updated session.db.Optima.\n");

%% 4. Test GetDbOptima event
ctl.handleEvent("GetDbOptima", struct());
fprintf("  ✓ GetDbOptima handled cleanly.\n");

%% 5. Test DeleteDbOptima event
ctl.handleEvent("DeleteDbOptima", struct("indices", 1));
assert(numel(session.db.Optima.period) == 1, "Expected 1 remaining optimum after deleting index 1.");
assert(session.db.Optima.basinTag(1) == "Peak_B", "Remaining optimum should be Peak_B.");
fprintf("  ✓ DeleteDbOptima correctly pruned selected index.\n");

%% 6. Test SetSeedsFromDbOptima event
ctl.handleEvent("SetSeedsFromDbOptima", struct("indices", 1));
fprintf("  ✓ SetSeedsFromDbOptima transferred DB optima to active seeds.\n");

%% 7. Test UpdateSeeds event
updatedSeeds = [
    struct("Tag", "Custom_Optimum_1", "P", 750.0, "R", 120.0, "Value", 145.2), ...
    struct("Tag", "Custom_Optimum_2", "P", 880.0, "R", 190.0, "Value", 98.7)
];
ctl.handleEvent("UpdateSeeds", struct("seeds", updatedSeeds));
curSeeds = ctl.getOptimizeState("currentSeeds");
assert(numel(curSeeds) == 2, "Expected 2 currentSeeds.");
assert(curSeeds(1).Tag == "Custom_Optimum_1", "Expected updated tag Custom_Optimum_1.");
assert(curSeeds(2).P == 880.0, "Expected updated period 880.0.");
fprintf("  ✓ UpdateSeeds preserved renamed tags and updated coordinates.\n");

%% 7b. Test MergeBasins event
dummyBasinMap = struct();
dummyBasinMap.labels = uint32([1 1 2 2; 1 1 2 2]);
dummyBasinMap.pAxis_nm = [400 600 800 1000];
dummyBasinMap.rAxis_nm = [100 200];
dummyBasinMap.basinIds = [1; 2];
dummyBasinMap.peakValue = [145.2; 98.7];
dummyBasinMap.saddle = [50; 50];
dummyBasinMap.polygons = [
    struct("BasinId", 1, "P_nm", [400 600 600 400], "R_nm", [100 100 200 200]), ...
    struct("BasinId", 2, "P_nm", [800 1000 1000 800], "R_nm", [100 100 200 200])
];
ctl.updateOptimizeState("basinMap", dummyBasinMap);
ctl.updateOptimizeState("basinMapMeta", struct("metric", "EF_vol", "variant", "avg", "sensitivity", 0.001, "pLimits", [400 1400], "rLimits", [50 700]));

mergedSeed = struct("Tag", "Custom_Optimum_1", "P", 750.0, "R", 120.0, "Value", 145.2, "BasinId", 1);
ctl.handleEvent("MergeBasins", struct("targetBasinId", 1, "mergedBasinIds", [1 2], "seeds", [mergedSeed]));
bmAfter = ctl.getOptimizeState("basinMap");
assert(all(bmAfter.labels(:) == 1), "All cells should now have BasinId 1.");
assert(numel(bmAfter.basinIds) == 1 && bmAfter.basinIds == 1, "Only BasinId 1 should remain.");
assert(numel(bmAfter.polygons) == 1 && bmAfter.polygons(1).BasinId == 1, "Only polygon for BasinId 1 should remain.");
curSeedsAfter = ctl.getOptimizeState("currentSeeds");
assert(numel(curSeedsAfter) == 1, "Expected 1 seed after merge.");
assert(curSeedsAfter(1).Tag == "Custom_Optimum_1", "Winner tag should be preserved.");
metaAfter = ctl.getOptimizeState("basinMapMeta");
assert(isfield(metaAfter, "isUserMerged") && metaAfter.isUserMerged, "Meta should be marked isUserMerged.");

% Verify merging a subset keeps other unmerged seeds intact
dummyBasinMap3 = struct();
dummyBasinMap3.labels = uint32([1 1 2 2 3 3; 1 1 2 2 3 3]);
dummyBasinMap3.pAxis_nm = [400 500 600 700 800 900];
dummyBasinMap3.rAxis_nm = [100 200];
dummyBasinMap3.basinIds = [1; 2; 3];
dummyBasinMap3.peakValue = [150; 120; 80];
dummyBasinMap3.saddle = [50; 50; 40];
dummyBasinMap3.polygons = [
    struct("BasinId", 1, "P_nm", [400 500 500 400], "R_nm", [100 100 200 200]), ...
    struct("BasinId", 2, "P_nm", [600 700 700 600], "R_nm", [100 100 200 200]), ...
    struct("BasinId", 3, "P_nm", [800 900 900 800], "R_nm", [100 100 200 200])
];
ctl.updateOptimizeState("basinMap", dummyBasinMap3);

allThreeSeeds = [
    struct("Tag", "A", "P", 450.0, "R", 150.0, "Value", 150.0, "BasinId", 1), ...
    struct("Tag", "C", "P", 850.0, "R", 150.0, "Value", 80.0, "BasinId", 3)  % B was merged into A; C remained unselected
];
ctl.handleEvent("MergeBasins", struct("targetBasinId", 1, "mergedBasinIds", [1 2], "seeds", allThreeSeeds));
curSeedsSubset = ctl.getOptimizeState("currentSeeds");
assert(numel(curSeedsSubset) == 2, "Expected 2 seeds (merged A and untouched C).");
assert(curSeedsSubset(1).Tag == "A" && curSeedsSubset(2).Tag == "C", "Unmerged seed C must be preserved.");
bmSubset = ctl.getOptimizeState("basinMap");
assert(ismember(1, bmSubset.basinIds) && ismember(3, bmSubset.basinIds), "Basins 1 and 3 must remain.");
assert(~ismember(2, bmSubset.basinIds), "Basin 2 must be removed.");
fprintf("  ✓ MergeBasins correctly merged subset and preserved untouched seeds.\n");

%% 8. Test ExportResults to MAT (only optima list, not whole DB)
matPath = fullfile(testDir, "exported_optima.mat");
ctl.handleEvent("ExportResults", struct("exportFormat", "mat", "path", matPath, "seeds", updatedSeeds));
assert(isfile(matPath), "MAT export file must exist.");
loadedMat = load(matPath);
assert(isfield(loadedMat, "optima"), "MAT export must contain 'optima'.");
assert(isfield(loadedMat, "optimaTable"), "MAT export must contain 'optimaTable'.");
assert(~isfield(loadedMat, "lastRes"), "MAT export must NOT contain lastRes.");
assert(~isfield(loadedMat, "allData"), "MAT export must NOT contain allData.");
assert(numel(loadedMat.optima) == 2, "Expected 2 exported optima entries in MAT.");
assert(string(loadedMat.optima(1).Tag) == "Custom_Optimum_1", "First optima tag mismatch in MAT.");
assert(loadedMat.optima(1).MetricValue == 145.2, "MetricValue mismatch in MAT.");
fprintf("  ✓ ExportResults (MAT) successfully saved only the optima list without full db.\n");

%% 9. Test ExportResults to CSV
csvPath = fullfile(testDir, "exported_optima.csv");
ctl.handleEvent("ExportResults", struct("exportFormat", "csv", "path", csvPath, "seeds", updatedSeeds));
assert(isfile(csvPath), "CSV export file must exist.");
loadedCsv = readtable(csvPath, "TextType", "string");
assert(height(loadedCsv) == 2, "Expected 2 exported optima entries in CSV.");
assert(loadedCsv.Tag(1) == "Custom_Optimum_1", "First optima tag mismatch in CSV.");
assert(loadedCsv.Period_nm(1) == 750.0, "Period_nm mismatch in CSV.");
assert(loadedCsv.Radius_nm(1) == 120.0, "Radius_nm mismatch in CSV.");
assert(loadedCsv.MetricValue(1) == 145.2, "MetricValue mismatch in CSV.");
fprintf("  ✓ ExportResults (CSV) successfully saved only the optima table and values.\n");

%% 9b. Test SaveBasinsToDb and LoadBasinsFromDb
threeSeeds = [
    struct("Tag", "A", "P", 450.0, "R", 150.0, "Value", 150.0, "BasinId", 1), ...
    struct("Tag", "B", "P", 650.0, "R", 150.0, "Value", 120.0, "BasinId", 2), ...
    struct("Tag", "C", "P", 850.0, "R", 150.0, "Value", 80.0,  "BasinId", 3)
];
ctl.updateOptimizeState("basinMap", dummyBasinMap3);
ctl.updateOptimizeState("currentSeeds", threeSeeds);
ctl.handleEvent("SaveBasinsToDb", struct("seeds", threeSeeds));
assert(isfield(session.db, "Basins"), "session.db.Basins must exist.");
assert(numel(session.db.Basins.basinId) == 3, "Expected 3 basins saved in db.Basins.");
assert(session.db.Basins.tag(1) == "A", "First saved basin tag mismatch.");
assert(session.db.Basins.period(1) == 450.0, "First saved basin period mismatch.");
assert(session.db.Basins.radius(1) == 150.0, "First saved basin radius mismatch.");
assert(isfield(session.db.Basins, "labels") && ~isempty(session.db.Basins.labels), "labels mask must be stored.");
assert(isfield(session.db.Basins, "polygons") && numel(session.db.Basins.polygons) == 3, "3 polygons must be stored.");
fprintf("  ✓ SaveBasinsToDb successfully populated db.Basins with territories and tags.\n");

% Clear controller RAM state and load from db.Basins
ctl.updateOptimizeState("basinMap", []);
ctl.updateOptimizeState("currentSeeds", []);
ctl.handleEvent("LoadBasinsFromDb", struct());
loadedBm = ctl.getOptimizeState("basinMap");
loadedSeeds = ctl.getOptimizeState("currentSeeds");
assert(~isempty(loadedBm) && isstruct(loadedBm), "basinMap must be reconstructed from db.Basins.");
assert(isfield(loadedBm, "values"), "loadedBm must have values field.");
assert(numel(loadedBm.basinIds) == 3, "Expected 3 reconstructed basin IDs.");
assert(numel(loadedSeeds) == 3, "Expected 3 reconstructed seeds.");
assert(loadedSeeds(1).Tag == "A", "Reconstructed seed tag mismatch.");

% Verify storedBasinMap allows cross-metric reuse when isFromDbBasins = true
meta = ctl.getOptimizeState("basinMapMeta");
assert(isfield(meta, "isFromDbBasins") && meta.isFromDbBasins, "basinMapMeta must have isFromDbBasins = true.");
reusedBm = ctl.storedBasinMap("Absorptance", "laser", 0.05, [400 1400], [50 700]);
assert(~isempty(reusedBm), "storedBasinMap must return persistent basinMap across different metrics.");

% Verify SaveBasinsToDb preserves user-sorted table order (e.g. sorted by Tag)
reorderedSeeds = threeSeeds([3, 1, 2]);
ctl.handleEvent("SaveBasinsToDb", struct("seeds", reorderedSeeds));
assert(isequal(string(session.db.Basins.tag(:)), [reorderedSeeds.Tag]'), ...
    "SaveBasinsToDb must save basins in the current table order.");
assert(isequal(double(session.db.Basins.basinId(:)), [reorderedSeeds.BasinId]'), ...
    "Saved basinId order must match table order.");
assert(isequal(double([session.db.Basins.polygons.BasinId]), [reorderedSeeds.BasinId]), ...
    "Saved polygon order must match table order.");
ctl.handleEvent("LoadBasinsFromDb", struct());
reloadedSeeds = ctl.getOptimizeState("currentSeeds");
assert(isequal(string({reloadedSeeds.Tag}), string({reorderedSeeds.Tag})), ...
    "LoadBasinsFromDb must restore basins in saved table order.");
fprintf("  ✓ LoadBasinsFromDb successfully restored basins and preserved sorted table order.\n");

%% 9c. Test fast scalar PreviewMetric on encoded db.Pred + live UpdateColorScale
[pG, rG] = meshgrid(500:50:800, 100:25:200);
nPts = numel(pG);
lamVec = linspace(785, 950, 20);
rawBranch = struct( ...
    "period", pG(:), ...
    "radius", rG(:), ...
    "lambda", repmat(lamVec, nPts, 1), ...
    "EE_V", 10 .^ (1 + rand(nPts, 20) * 3), ...
    "EE_V_laser", 10 .^ (1 + (pG(:)-500)/300 * 3));
session.db.Pred = SpectralStorage.encodeBranch(rawBranch, Mode="log_uint16");

% Verify DecodeSpectral=false skips encoded spectral matrix while keeping scalar
soaFast = extractBranchAsSoA(session.db, "Pred", DecodeSpectral=false);
assert(isfield(soaFast, "EE_V_laser"), "Scalar EE_V_laser must be extracted.");
assert(~isfield(soaFast, "EE_V"), "Encoded spectral EE_V must be skipped when DecodeSpectral=false.");

% Preview with axes and verify LogScale + live UpdateColorScale
figTest = uifigure("Visible", "off");
cFig = onCleanup(@() delete(figTest));
axTest = uiaxes(figTest);
ctlVis = OptimizeController(session, figTest, [], axTest);

ctlVis.handleEvent("PreviewMetric", struct( ...
    "dataSource", "predictions", ...
    "metric", "EE_V", ...
    "metricVariant", "laser", ...
    "logScale", false));
hSurf = findobj(axTest, "Tag", "OptimizeHeatmapSurface");
assert(~isempty(hSurf), "PreviewMetric must create OptimizeHeatmapSurface.");
cLin = hSurf(1).CData;
assert(max(cLin(:)) > 100, "Linear CData should retain unlogged scale (>100).");

% Live toggle to log10
ctlVis.handleEvent("UpdateColorScale", struct("logScale", true));
cLog = hSurf(1).CData;
assert(max(cLog(:)) < 5 && max(cLog(:)) > 0, "Log CData should be log10-scaled (<5).");

% Live toggle back to linear
ctlVis.handleEvent("UpdateColorScale", struct("logScale", false));
cLin2 = hSurf(1).CData;
assert(max(abs(cLin2(:) - cLin(:)), [], "omitnan") < 1e-12, "Toggling back to linear must restore exact values.");
fprintf("  ✓ Fast scalar PreviewMetric (DecodeSpectral=false) & live UpdateColorScale (log10/linear) verified.\n");

%% 9d. Test Detect + Refine with LogScale=true, BasinMinArea, BasinConnectivity, RatioLimit
% Build predictions with a 1e5 peak and a 250 secondary peak in separate regions
F2d = 1e5 * exp(-((pG - 750).^2 + (rG - 175).^2) / (2 * 35^2)) ...
    + 250 * exp(-((pG - 550).^2 + (rG - 125).^2) / (2 * 35^2)) + 1;
predBranch = struct( ...
    "period", pG(:), ...
    "radius", rG(:), ...
    "lambda", repmat(lamVec, nPts, 1), ...
    "EE_V", repmat(F2d(:), 1, numel(lamVec)), ...
    "EE_V_laser", F2d(:));
session.db.Pred = predBranch;

ctlLog = OptimizeController(session, [], [], []);
ctlLog.handleEvent("RunOptimize", struct( ...
    "mode", "detect", ...
    "dataSource", "predictions", ...
    "metric", "EE_V", ...
    "metricVariant", "laser", ...
    "logScale", true, ...
    "useWatershedBasins", true, ...
    "basinSensitivity", 1.0, ...
    "basinMinArea", 2, ...
    "basinConnectivity", 4, ...
    "ratioLimitMin", 0, ...
    "ratioLimitMax", 0.49, ...
    "candidateTopN", 10));
bmLog = ctlLog.getOptimizeState("basinMap");
bmMeta = ctlLog.getOptimizeState("basinMapMeta");
assert(~isempty(bmLog) && numel(bmLog.basinIds) == 2, "Expected 2 basins detected on log10 surface.");
assert(bmLog.logScale && bmMeta.logScale, "basinMap and metadata must record logScale=true.");
assert(bmMeta.minArea == 2 && bmMeta.connectivity == 4 && isequal(bmMeta.ratioLimit, [0, 0.49]), ...
    "basinMapMeta must record minArea, connectivity, and ratioLimit.");
assert(max(bmLog.peakValue) > 5e4 && min(bmLog.peakValue) > 150, ...
    "Detected basin peakValue must remain in linear scale.");

% Also verify find_local_maxima LogScale=true returns linear metric values
predInterp = createDataPredictor(predBranch);
[maxTblLog, solsLog] = find_local_maxima([], [], lamVec * 1e-3, ...
    Predictor=predInterp, MetricName="EE_V", ...
    PBounds=[0.5, 0.8], RBounds=[0.1, 0.2], ...
    InitialPoints=[0.74, 0.17], StartPointsOnly=true, ...
    NumMaxima=1, UseParallel=false, LogScale=true);
assert(height(maxTblLog) == 1 && maxTblLog.EE_V_avg(1) > 1e4, ...
    "find_local_maxima with LogScale=true must return linear EE_V_avg.");
assert(-solsLog(1).Fval > 1e4, "solutions.Fval must be inverted back to negative linear value.");
fprintf("  ✓ Watershed detection & find_local_maxima with LogScale=true, MinArea, Connectivity, RatioLimit verified.\n");

%% 9e. Regression test: RunOptimize (detect + refine) must NEVER overwrite encoded db.Pred with decoded matrices
sessionEnc = AssteroidSession(testDir);
sessionEnc.db = createDatabaseStruct();
sessionEnc.db.Pred = SpectralStorage.encodeBranch(predBranch, Mode="log_uint16");
assert(SpectralStorage.isEncodedSpectral(sessionEnc.db.Pred.EE_V), "Setup: db.Pred.EE_V must be encoded.");
ctlEnc = OptimizeController(sessionEnc, [], [], []);
ctlEnc.handleEvent("RunOptimize", struct( ...
    "mode", "detect", ...
    "dataSource", "predictions", ...
    "metric", "EE_V", ...
    "metricVariant", "laser", ...
    "logScale", true, ...
    "useWatershedBasins", true));
assert(~isempty(ctlEnc.getOptimizeState("basinMap")), ...
    "Detect on encoded db.Pred must succeed and populate basinMap.");
assert(SpectralStorage.isEncodedSpectral(sessionEnc.db.Pred.EE_V), ...
    "Detect must keep db.Pred.EE_V encoded.");
seedsEnc = struct("Tag", "Seed 1", "P", 700, "R", 150, "Value", 1e3, "BasinId", 1);
ctlEnc.handleEvent("RunOptimize", struct( ...
    "mode", "refine", ...
    "dataSource", "predictions", ...
    "metric", "EE_V", ...
    "metricVariant", "laser", ...
    "logScale", true, ...
    "useWatershedBasins", true, ...
    "multiStartUseParallel", false, ...
    "seeds", seedsEnc));
assert(~isempty(ctlEnc.getOptimizeState("lastResults")), ...
    "Refine on encoded db.Pred must succeed.");
assert(SpectralStorage.isEncodedSpectral(sessionEnc.db.Pred.EE_V), ...
    "Refine write-back must NEVER overwrite encoded db.Pred.EE_V with decoded doubles.");
fprintf("  ✓ RunOptimize (detect + refine) preserved SpectralStorage encoding on db.Pred.\n");

%% 9f. Test SaveOptimaToDb overwrite-matching (default=true) vs append (false)
sessionOv = AssteroidSession(testDir);
sessionOv.db = createDatabaseStruct();
ctlOv = OptimizeController(sessionOv, [], [], []);

% Initial save of two zones for EE_V / laser
ctlOv.handleEvent("SaveOptimaToDb", struct( ...
    "metric", "EE_V", ...
    "metricVariant", "laser", ...
    "seeds", [struct("Tag", "1|3-", "P", 904, "R", 374, "Value", 4900), ...
              struct("Tag", "2|3",  "P", 1230, "R", 390, "Value", 2700)]));
assert(numel(sessionOv.db.Optima.period) == 2, "Initial save should have 2 optima rows.");

% Re-save same metric + same tag "1|3-" with default overwriteMatching (omitted -> true)
ctlOv.handleEvent("SaveOptimaToDb", struct( ...
    "metric", "EE_V", ...
    "metricVariant", "laser", ...
    "seeds", struct("Tag", "1|3-", "P", 905, "R", 375, "Value", 4950)));
assert(numel(sessionOv.db.Optima.period) == 2, "Default overwriteMatching=true must overwrite in-place without adding rows.");
assert(sessionOv.db.Optima.period(1) == 905 && sessionOv.db.Optima.radius(1) == 375, "Updated P/R must be written to matching row.");
assert(sessionOv.db.Optima.metricValue(1) == 4950, "Updated metricValue must be written to matching row.");

% Save same tag "1|3-" under a different metric (EE_V / broad) -> must append (metric differs)
ctlOv.handleEvent("SaveOptimaToDb", struct( ...
    "metric", "EE_V", ...
    "metricVariant", "broad", ...
    "seeds", struct("Tag", "1|3-", "P", 904, "R", 375, "Value", 550)));
assert(numel(sessionOv.db.Optima.period) == 3, "Different optimizedMetric must append a new row.");

% Save same metric + tag with overwriteMatching=false -> must append duplicate
ctlOv.handleEvent("SaveOptimaToDb", struct( ...
    "metric", "EE_V", ...
    "metricVariant", "laser", ...
    "overwriteMatching", false, ...
    "seeds", struct("Tag", "1|3-", "P", 906, "R", 376, "Value", 4960)));
assert(numel(sessionOv.db.Optima.period) == 4, "overwriteMatching=false must append instead of overwriting.");

% Heterogeneous cell-array seeds (different fields + empty Value=[] from JS NaN) with overwriteMatching=true
hetSeeds = { ...
    struct("Tag", "1|3-", "P", 907, "R", 377, "Value", [], "BasinId", 5), ...
    struct("Tag", "2|3",  "P", 1235, "R", 392, "Value", 2750) ...
};
ctlOv.handleEvent("SaveOptimaToDb", struct( ...
    "metric", "EE_V", ...
    "metricVariant", "laser", ...
    "overwriteMatching", true, ...
    "seeds", {hetSeeds}));
assert(numel(sessionOv.db.Optima.period) == 3, "Duplicate 1|3- rows must be deduplicated when overwriting.");
assert(any(sessionOv.db.Optima.period == 907) && any(sessionOv.db.Optima.period == 1235), ...
    "Heterogeneous cell-array seeds must overwrite matching rows cleanly.");
fprintf("  ✓ SaveOptimaToDb overwriteMatching (default=true vs false, heterogeneous cell seeds) verified.\n");

%% 9g. Test batched evaluateMetricAtPoints (predictPointsBatch), vectorized reshapeSoAToVolume, and UpdateSeeds -> SaveOptimaToDb
localMockCounter("reset");
mockLamUm = linspace(0.785, 0.950, 25);
mockTarget = "EE_V";

mockPred = struct( ...
    "targetNames", {{char(mockTarget)}}, ...
    "predictPointsBatch", @localMockPredictBatch, ...
    "predictGrid", @localMockPredictGrid);

predBranchUpd = predBranch;
predBranchUpd.EE_V_broad = F2d(:);

mockRes = struct( ...
    "allData", predBranchUpd, ...
    "predictor", mockPred, ...
    "cfg", struct("metricVariant", "broad", "stokesShiftLimits", [100, 4200], "lambdaLaser", 785), ...
    "metrics", {{struct("metricName", "EF_vol", "lambdaSamples", mockLamUm, "basinMap", [])}});

batchSeeds = [ ...
    struct("Tag", "B1", "P", 700, "R", 150, "Value", NaN), ...
    struct("Tag", "B2", "P", 800, "R", 180, "Value", NaN), ...
    struct("Tag", "B3", "P", 650, "R", 120, "Value", NaN)];

batchVals = evaluateMetricAtPoints(mockRes, "EF_vol", batchSeeds);
counts = localMockCounter("get");
assert(counts.batch == 1 && counts.grid == 0, ...
    "evaluateMetricAtPoints must use single predictPointsBatch call across all seeds.");
assert(all(isfinite(batchVals)) && batchVals(2) > batchVals(1) && batchVals(1) > batchVals(3), ...
    "Batched seed values must match monotonic ordering of mock model.");

% Verify vectorized reshapeSoAToVolume for both 2D and 3D regular grids
[vol2D, p2D, r2D] = reshapeSoAToVolume(predBranch, "EE_V_laser");
assert(isequal(size(vol2D), [numel(r2D), numel(p2D)]), "2D reshapeSoAToVolume dimensions mismatch.");
[vol3D, ~, ~] = reshapeSoAToVolume(predBranch, "EE_V");
assert(isequal(size(vol3D), [numel(r2D), numel(p2D), numel(lamVec)]), "3D reshapeSoAToVolume dimensions mismatch.");
assert(max(abs(vol3D(:, :, 1) - vol2D), [], "all", "omitnan") < 1e-12, "3D slice 1 must match 2D slice.");

% Verify UpdateSeeds (two-pass plotOptimizeHeatmap) followed by SaveOptimaToDb on uiaxes
figUpd = uifigure("Visible", "off");
cUpdFig = onCleanup(@() delete(figUpd));
axUpd = uiaxes(figUpd);
sessionUpd = AssteroidSession(testDir);
sessionUpd.db = createDatabaseStruct();
ctlUpd = OptimizeController(sessionUpd, figUpd, [], axUpd);
ctlUpd.updateOptimizeState("lastResults", mockRes);
ctlUpd.handleEvent("MetricChanged", struct("metric", "EF_vol", "metricVariant", "broad"));
ctlUpd.handleEvent("UpdateSeeds", struct("seeds", batchSeeds));
rects = findall(axUpd, "Type", "rectangle");
assert(numel(rects) == numel(batchSeeds), "Expected one backing rectangle per annotated seed.");
curUpd = ctlUpd.getOptimizeState("currentSeeds");
ctlUpd.handleEvent("SaveOptimaToDb", struct("seeds", curUpd, "metric", "EF_vol", "metricVariant", "broad"));
assert(numel(sessionUpd.db.Optima.period) == numel(batchSeeds), ...
    "SaveOptimaToDb immediately after UpdateSeeds must persist all updated optima.");
fprintf("  ✓ Batched evaluateMetricAtPoints, vectorized reshapeSoAToVolume, and UpdateSeeds->SaveOptimaToDb verified.\n");

%% 10. Clean up
try
    rmdir(testDir, "s");
catch
end

fprintf("=== ALL OPTIMIZE CONTROLLER TESTS PASSED! ===\n");

function out = localMockCounter(op)
    persistent bCnt gCnt
    if isempty(bCnt) || op == "reset"
        bCnt = 0; gCnt = 0;
    elseif op == "batch"
        bCnt = bCnt + 1;
    elseif op == "grid"
        gCnt = gCnt + 1;
    end
    out = struct("batch", bCnt, "grid", gCnt);
end

function Yb = localMockPredictBatch(pUm, rUm, lamVec)
    localMockCounter("batch");
    nG = numel(pUm);
    nL = numel(lamVec);
    Yb = zeros(nG, nL, 1);
    for ii = 1:nG
        Yb(ii, :, 1) = 100 * pUm(ii) + 10 * rUm(ii) + (lamVec(:)' - 0.785) * 100;
    end
end

function soaG = localMockPredictGrid(varargin)
    localMockCounter("grid");
    soaG = struct();
end
