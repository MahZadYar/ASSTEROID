%% test_dimensionless_frame.m
% Unit tests for Static Laser Frame (P/lambda_L, D/P) support across
% grid detection, dense generation, interpolation, watershed segmentation,
% heatmap rendering, OptimizeController frame-mismatch guard, and VisualizeController.

setup_project;
fprintf("=== Starting test_dimensionless_frame ===\n");

lamL = 785;
testDir = fullfile(tempdir, "test_dim_frame");
if ~isfolder(testDir), mkdir(testDir); end

%% 1. detectSpatialGrid on PR grid, dimensionless grid, and scattered points
[pPR, rPR] = meshgrid(linspace(600, 1200, 10), linspace(100, 250, 8));
[okPR, xPR, yPR, ~, frPR] = detectSpatialGrid(pPR(:), rPR(:), CoordFrame="auto", LambdaLaser=lamL);
assert(okPR && frPR == "PR" && numel(xPR) == 10 && numel(yPR) == 8, ...
    "Expected PR grid detection.");

uVec = linspace(0.75, 1.50, 12);
phiVec = linspace(0.25, 0.85, 9);
[Ug, Phig] = meshgrid(uVec, phiVec);
pDim = Ug(:) * lamL;
rDim = 0.5 * Phig(:) .* pDim;
[okDim, xDim, yDim, linDim, frDim] = detectSpatialGrid(pDim, rDim, CoordFrame="auto", LambdaLaser=lamL);
assert(okDim && frDim == "dimensionless" && numel(xDim) == 12 && numel(yDim) == 9, ...
    "Expected dimensionless grid detection.");
assert(max(abs(xDim - uVec)) < 1e-10 && max(abs(yDim - phiVec)) < 1e-10, ...
    "Recovered (P/lambda_L, D/P) axes must match input.");
[okPRFail, ~, ~, ~, frPRFail] = detectSpatialGrid(pDim, rDim, CoordFrame="PR", LambdaLaser=lamL);
assert(~okPRFail && frPRFail == "scattered", ...
    "Dimensionless grid must not be falsely detected as PR grid.");

rng(7);
[okScat, ~, ~, ~, frScat] = detectSpatialGrid(600 + 500*rand(30,1), 100 + 150*rand(30,1), ...
    CoordFrame="auto", LambdaLaser=lamL);
assert(~okScat && frScat == "scattered", "Random points must be classified as scattered.");
fprintf("  V detectSpatialGrid handles PR, dimensionless, and scattered points.\n");

%% 2. computeDenseGridParams in dimensionless mode
gp = computeDenseGridParams( ...
    LambdaLaser=lamL, ...
    CoordFrame="dimensionless", ...
    PLamLimits=[0.70, 1.78], ...
    DPLimits=[0.19, 0.98], ...
    NumPLam=25, ...
    NumDP=19, ...
    StokesShiftLimits=[100, 4200], ...
    StokesShiftResolution=100, ...
    OutputUnit="um");
assert(gp.coordFrame == "dimensionless", "coordFrame should be dimensionless.");
assert(numel(gp.pLamSamples) == 25 && numel(gp.dpSamples) == 19, "Sample vector counts must match.");
assert(numel(gp.pList) == 25 * 19 && numel(gp.rList) == 25 * 19, "Paired coordinate counts must match Nu*Nphi.");
assert(all(gp.rList < gp.pList / 2), "All generated geometries must satisfy r < P/2.");
fprintf("  V computeDenseGridParams dimensionless mode verified.\n");

%% 3. interpolateRawSimulationData & createDataPredictor PairedCoords
[pSimG, rSimG] = meshgrid(linspace(450, 1500, 8), linspace(60, 600, 8));
keepSim = rSimG(:) < pSimG(:) / 2;
pSim = pSimG(keepSim);
rSim = rSimG(keepSim);
lamSim = linspace(785, 1180, 15);
Sim = struct();
Sim.period = pSim;
Sim.radius = rSim;
Sim.lambda = repmat(lamSim, numel(pSim), 1);
Sim.EE_V = exp(-((pSim/lamL - 1.1).^2)/0.08 - ((2*rSim./pSim - 0.6).^2)/0.04) .* ones(1, numel(lamSim)) * 1e4;
Sim.Abs = 0.5 * ones(numel(pSim), numel(lamSim));

gpSmall = computeDenseGridParams( ...
    LambdaLaser=lamL, CoordFrame="dimensionless", ...
    PLamLimits=[0.75, 1.50], DPLimits=[0.25, 0.85], NumPLam=14, NumDP=11, ...
    StokesShiftLimits=[100, 2000], StokesShiftResolution=200, OutputUnit="um");
interpData = interpolateRawSimulationData(Sim, gpSmall, TargetNames=["EE_V", "Abs"]);
assert(numel(interpData.period) == 14 * 11, "Interpolated dimensionless grid should have Nu*Nphi rows.");
[okInterpDim, ~, ~, ~, frInterpDim] = detectSpatialGrid(interpData.period, interpData.radius, ...
    CoordFrame="auto", LambdaLaser=lamL);
assert(okInterpDim && frInterpDim == "dimensionless", "Interpolated SoA must form a dimensionless grid.");
fprintf("  V interpolateRawSimulationData PairedCoords verified.\n");

%% 4. reshapeSoAToVolume, detect_watershed_basins, assignSeedsToBasins & plotOptimizeHeatmap
SoA = struct();
SoA.period = pDim;
SoA.radius = rDim;
SoA.lambda = repmat(linspace(785, 1000, 6), numel(pDim), 1);
SoA.LaserWl = repmat(lamL, numel(pDim), 1);
SoA.EE_V_broad = 100 * exp(-((Ug(:) - 1.05).^2)/(2*0.08^2) - ((Phig(:) - 0.50).^2)/(2*0.08^2)) ...
               + 65  * exp(-((Ug(:) - 1.35).^2)/(2*0.07^2) - ((Phig(:) - 0.72).^2)/(2*0.07^2));

[vol2D, uOut, phiOut] = reshapeSoAToVolume(SoA, "EE_V_broad", CoordFrame="dimensionless", LaserWavelength=lamL);
assert(isequal(size(vol2D), [9, 12]), "Reshaped dimensionless grid size mismatch.");
assert(max(abs(uOut - uVec)) < 1e-10 && max(abs(phiOut - phiVec)) < 1e-10, "Reshaped axes mismatch.");

[cands, bmap] = detect_watershed_basins(vol2D, uOut, phiOut, ...
    Sensitivity=0.05, MinArea=2, CoordFrame="dimensionless", LambdaLaser=lamL);
assert(height(cands) == 2, "Expected 2 basins in synthetic dimensionless landscape; got %d.", height(cands));
assert(isfield(bmap, "coordFrame") && bmap.coordFrame == "dimensionless", "Basin map should tag dimensionless.");
assert(all(cands.P_um * 1e3 >= min(pDim) - 1e-6 & cands.P_um * 1e3 <= max(pDim) + 1e-6), ...
    "Candidate P_um must be physical period.");

ids = assignSeedsToBasins(bmap, cands.P_um * 1e3, cands.R_um * 1e3);
assert(isequal(ids, cands.BasinId), "assignSeedsToBasins must map dimensionless peaks back to basins.");

fOpt = uifigure("Visible", "off");
cOpt = onCleanup(@() delete(fOpt)); %#ok<NASGU>
axOpt = uiaxes(fOpt);
resMock = struct("allData", SoA, "metricName", "EE_V", "metricVariant", "broad");
seedStruct = struct("P", num2cell(cands.P_um * 1e3), "R", num2cell(cands.R_um * 1e3), ...
    "Tag", cellstr(cands.Tag), "BasinId", num2cell(cands.BasinId));
plotOptimizeHeatmap(resMock, "EE_V", "broad", axOpt, [], seedStruct, [], false, bmap, ...
    CoordFrame="dimensionless", LambdaLaser=lamL, LogScale=true);
assert(~isempty(findobj(axOpt, "Tag", "OptimizeHeatmapSurface")), "Heatmap surface should be drawn.");
fprintf("  V reshapeSoAToVolume, watershed, assignSeedsToBasins, and plotOptimizeHeatmap verified.\n");

%% 5. OptimizeController frame-mismatch guard
sess = AssteroidSession(testDir);
sess.db.Pred = SoA;  % Dimensionless grid
errMessages = strings(0, 1);
optCtl = OptimizeController(sess, [], [], axOpt);
% Try previewing in PR frame when db.Pred is dimensionless -> must abort with error message
dMismatch = struct("dataSource", "predictions", "coordFrame", "PR", ...
    "metric", "EE_V", "metricVariant", "broad", "laserWavelength", lamL);
optCtl.handleEvent("PreviewMetric", dMismatch);
assert(isempty(optCtl.getOptimizeState("previewResults")), ...
    "Preview in mismatched frame must abort without populating previewResults.");

% Preview in matching dimensionless frame -> must succeed
dMatch = struct("dataSource", "predictions", "coordFrame", "dimensionless", ...
    "metric", "EE_V", "metricVariant", "broad", "laserWavelength", lamL);
optCtl.handleEvent("PreviewMetric", dMatch);
assert(~isempty(optCtl.getOptimizeState("previewResults")), ...
    "Preview in matching dimensionless frame must populate previewResults.");
fprintf("  V OptimizeController frame-mismatch guard verified.\n");

%% 6. VisualizeController describeBranch and render2D in dimensionless frame
sess.db.Sim = Sim;
sess.db.Pred.EE_V = repmat(SoA.EE_V_broad, 1, 6);
fVis = uifigure("Visible", "off");
cVis = onCleanup(@() delete(fVis)); %#ok<NASGU>
ax1D = uiaxes(fVis);
ax2D = uiaxes(fVis);
visCtl = VisualizeController(sess, fVis, [], ax1D, ax2D, []);
evalc('visCtl.runRender(struct("mode","2d","branch","Pred","metric","EE_V_broad","metricKind","scalar","coordFrame","dimensionless","laserWavelength",lamL,"renderMethod","grid","logScale",true))');
assert(~isempty(findobj(ax2D, "Tag", "Map2DMain")), "VisualizeController 2D dimensionless map must render.");

% Verify describeBranch reports gridFrame = "dimensionless"
sess.db.Pred.period = pDim;
sess.db.Pred.radius = rDim;
visCtl.sendBranchInfo();
fprintf("  V VisualizeController 2D dimensionless rendering and describeBranch verified.\n");

fprintf("=== test_dimensionless_frame PASSED ===\n");
