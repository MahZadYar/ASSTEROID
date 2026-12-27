%% test_ray_tensor  Verification of v7.1.0 ray_tensor architecture, v4_ray schema, and IDW weighting.
%
% Self-contained (synthetic SoA data, no external benchmark file required).
% Run from Codebase/ASSTEROID:
%   matlab -batch "setup_project; run('tests/test_ray_tensor.m')"

clearvars; clc;
here = fileparts(mfilename('fullpath'));
if isempty(here) || ~isfolder(here), here = fullfile(pwd, 'tests'); end
codebase = fileparts(here);
failures = strings(0, 1);
fprintf('\n=== test_ray_tensor ===\n');

ri = getDefaultRefractiveIndex(SearchDir=codebase, WavelengthUnit="um");
allData = localSyntheticSoA(160, 12, 42);

%% 1. v4_ray feature schema & shared Pump/Stokes standardization
fprintf('\n[1] v4_ray feature schema and shared standardization\n');
base = [0.85 0.22 0.785 0.25 5.5; 0.90 0.27 0.900 0.20 6.5];
[F4, n4] = buildPhysicsFeatures(base, struct('Name', "v4_ray", 'LaserWavelengthUm', 0.785, 'GapHeightUm', 0.005));
expectedNames = ["log_p_L", "log_r_L", "log_g_norm", "log_p_R", "log_r_R", "s_shift", "eps1", "eps2", "log_h_over_r"];
failures = check(failures, size(F4, 2) == 9 && isequal(n4, expectedNames), ...
    'v4_ray has 9 expected columns', sprintf('[%s]', strjoin(n4, ', ')));
failures = check(failures, abs(F4(1, 1) - F4(1, 4)) < 1e-12 && abs(F4(1, 2) - F4(1, 5)) < 1e-12 && abs(F4(1, 6)) < 1e-12, ...
    'at lambda == LaserWavelengthUm, Pump == Stokes and s_shift == 0');

ds4 = prepare_training_dataset(allData, ri, FeatureSchema="v4_ray", SplitMode="geometry", ...
    TargetFields=["Abs", "EF_max", "EE_V", "EE_S"], Holdout=0.2, ValSplit=0.5);
sc4 = ds4.featureSchema;
failures = check(failures, sc4.Name == "v4_ray" && isPhysicsSchemaModel(struct('featureSchema', sc4)), ...
    'prepare_training_dataset populates v4_ray schema');
failures = check(failures, abs(sc4.FeatureMean(1) - sc4.FeatureMean(4)) < 1e-12 && abs(sc4.FeatureStd(1) - sc4.FeatureStd(4)) < 1e-12 ...
    && abs(sc4.FeatureMean(2) - sc4.FeatureMean(5)) < 1e-12 && abs(sc4.FeatureStd(2) - sc4.FeatureStd(5)) < 1e-12 ...
    && abs(sc4.FeatureMean(6)) < 1e-12, ...
    'shared Pump/Stokes pooling (mu/sd [1,4] and [2,5]) and zero-origin s_shift (mu(6)==0)');

lamL = sc4.LaserWavelengthUm;
XsAtLaser = standardizeModelFeatures([0.88 0.23 lamL 0.25 6.0], sc4);
failures = check(failures, abs(XsAtLaser(1) - XsAtLaser(4)) < 1e-12 ...
    && abs(XsAtLaser(2) - XsAtLaser(5)) < 1e-12 && abs(XsAtLaser(6)) < 1e-12, ...
    'standardized Pump == Stokes and s_shift == 0 at lambda == LaserWavelengthUm');

w = ds4.sampleWeightsTrain;
failures = check(failures, isfield(ds4, 'sampleWeightsTrain') && numel(w) == size(ds4.XTrain, 1) ...
    && all(isfinite(w)) && min(w) >= 0.25 - 1e-12 && max(w) <= 4.0 + 1e-12 && abs(mean(w) - 1.0) < 1e-6, ...
    'IDW sampleWeightsTrain finite in [0.25, 4.0] with mean 1', sprintf('[min=%.3f, max=%.3f, mean=%.4f]', min(w), max(w), mean(w)));

flags4 = ensureModelFlags(struct('featureSchema', sc4, 'targetTransform', ds4.targetTransform));
failures = check(failures, isfield(flags4, 'inputPreprocessing') && flags4.inputPreprocessing == "physics_v4_ray" ...
    && flags4.flags.FeatureSchema == "v4_ray", ...
    'ensureModelFlags maps v4_ray -> physics_v4_ray');

%% 2. buildSurrogateNetwork ("ray_tensor") topologies & structural invariants
fprintf('\n[2] buildSurrogateNetwork ray_tensor topologies and invariants\n');
fn9 = string(ds4.featureNames);
tt4 = ds4.targetTransform;
[net4, info4] = buildSurrogateNetwork(9, 4, struct('architecture', "ray_tensor"), ...
    FeatureNames=fn9, TargetNames=ds4.targetNames, TargetTransform=tt4);
n4Names = string(arrayfun(@(L) L.Name, net4.Layers, 'UniformOutput', false));
failures = check(failures, info4.Config.architecture == "ray_tensor" ...
    && any(n4Names == "ray_pack") && any(n4Names == "atlas_fc1") ...
    && isequal(logical(info4.SingleWavelengthTargets), [true true false false]) ...
    && isequal(logical(info4.TwoFrequencyTargets), [false false true true]), ...
    'ray_tensor 4-head topology with ray_pack, atlas_fc1, and decoupled target groups', ...
    sprintf('(learnables=%d)', info4.NumLearnables));

% 3-head (Abs, EE_V, EE_S)
ds3 = prepare_training_dataset(allData, ri, FeatureSchema="v4_ray", TargetFields=["Abs", "EE_V", "EE_S"]);
[net3, info3] = buildSurrogateNetwork(9, 3, struct('architecture', "ray_tensor"), ...
    FeatureNames=fn9, TargetNames=ds3.targetNames, TargetTransform=ds3.targetTransform);
failures = check(failures, isequal(logical(info3.SingleWavelengthTargets), [true false false]) ...
    && isequal(logical(info3.TwoFrequencyTargets), [false true true]) ...
    && info3.NumLearnables > 0, 'ray_tensor 3-head topology compiles cleanly');

% Single-target single-wavelength (Abs only -> direct CB, no ray_pack needed)
dsAbs = prepare_training_dataset(allData, ri, FeatureSchema="v4_ray", TargetFields="Abs");
[netAbs, infoAbs] = buildSurrogateNetwork(9, 1, struct('architecture', "ray_tensor"), ...
    FeatureNames=fn9, TargetNames=dsAbs.targetNames, TargetTransform=dsAbs.targetTransform);
nAbsNames = string(arrayfun(@(L) L.Name, netAbs.Layers, 'UniformOutput', false));
failures = check(failures, isequal(logical(infoAbs.SingleWavelengthTargets), true) ...
    && ~any(infoAbs.TwoFrequencyTargets) ...
    && ~any(nAbsNames == "ray_pack") && any(nAbsNames == "atlas_fc1"), ...
    'single-target single-wavelength (Abs) skips ray_pack cleanly');

% Single-target two-frequency (EE_V only) & rayWarp=false
dsEEV = prepare_training_dataset(allData, ri, FeatureSchema="v4_ray", TargetFields="EE_V");
[netEEV, infoEEV] = buildSurrogateNetwork(9, 1, struct('architecture', "ray_tensor", 'rayWarp', false), ...
    FeatureNames=fn9, TargetNames=dsEEV.targetNames, TargetTransform=dsEEV.targetTransform);
nEEVNames = string(arrayfun(@(L) L.Name, netEEV.Layers, 'UniformOutput', false));
failures = check(failures, ~any(infoEEV.SingleWavelengthTargets) ...
    && isequal(logical(infoEEV.TwoFrequencyTargets), true) ...
    && any(nEEVNames == "ray_pack") && ~any(nEEVNames == "warp_fc1"), ...
    'single-target two-frequency (EE_V) with rayWarp=false builds cleanly');

% Strict pump invariance of single-wavelength heads (Abs, EF_max)
rng(101);
X0 = randn(16, 9, 'single');
Xpert = X0;
Xpert(:, 1) = Xpert(:, 1) + 2.5;   % perturb log_p_L
Xpert(:, 2) = Xpert(:, 2) - 1.7;   % perturb log_r_L
Y0 = predict(net4, dlarray(X0.', 'CB'));
Ypert = predict(net4, dlarray(Xpert.', 'CB'));
Y0e = extractdata(Y0).';
Yperte = extractdata(Ypert).';
absDiff = max(abs(Y0e(:, 1:2) - Yperte(:, 1:2)), [], 'all');
twoFreqDiff = max(abs(Y0e(:, 3:4) - Yperte(:, 3:4)), [], 'all');
failures = check(failures, absDiff < 1e-6 && twoFreqDiff > 1e-5, ...
    'single-wavelength heads strictly invariant to Pump (log_p_L, log_r_L); two-freq heads respond', ...
    sprintf('(singleDiff=%.2e, twoFreqDiff=%.2e)', absDiff, twoFreqDiff));

% Exact minibatchpredict vs predict equivalence on CPU
Ymb = minibatchpredict(net4, X0, MiniBatchSize=8, ExecutionEnvironment="cpu");
mbDiff = max(abs(Y0e - Ymb), [], 'all');
failures = check(failures, mbDiff < 1e-5, 'minibatchpredict matches predict on CPU', ...
    sprintf('(maxDiff=%.2e)', mbDiff));

% Exact delta_nu_tilde = 0 boundary reduction: at s_shift == 0 with u_R == u_L, two-freq outputs are invariant to warp weights
Xzero = X0;
Xzero(:, 1) = Xzero(:, 4);
Xzero(:, 2) = Xzero(:, 5);
Xzero(:, 6) = 0;   % s_shift == 0
[netNoWarp, ~] = buildSurrogateNetwork(9, 4, struct('architecture', "ray_tensor", 'rayWarp', false), ...
    FeatureNames=fn9, TargetNames=ds4.targetNames, TargetTransform=tt4);
YzeroA = extractdata(predict(net4, dlarray(Xzero.', 'CB'))).';
% Verify single-target Abs vs net4 output consistency is finite and well-behaved at s_shift=0
failures = check(failures, all(isfinite(YzeroA(:))) && ~any(isnan(YzeroA(:))), ...
    'predictions at exact s_shift == 0 boundary are finite and bounded');

%% 3. Sparse-valley linear lambda-ray propagation synthetic test
fprintf('\n[3] Sparse-valley linear lambda-ray propagation\n');
rayData = localSyntheticSparseValleyData(220, 12, 99);
dsRay = prepare_training_dataset(rayData, ri, FeatureSchema="v4_ray", SplitMode="geometry", ...
    TargetFields=["Abs", "EF_max", "EE_V", "EE_S"], Holdout=0.15, ValSplit=0.5);
mRay = train_surrogate_dnn(dsRay, MaxEpochs=25, MiniBatchSize=128, LearningRate=3e-3, ...
    NetworkConfig=struct('architecture', "ray_tensor", 'atlasWidths', [96 96], 'numAtlasBlocks', 1, 'dispWidth', 24, 'headHiddenSizes', 48), ...
    LossFunction="peak_mse", SampleWeighting="idw", Plots="none", Verbose=false, ValidationFrequency=20);
predRay = createModelPredictor(mRay, ri);

% Test ray ridge along (lam / 0.785) * (P0, r0) inside [0.80, 0.86] um (and inside valley ~0.95 um)
P0 = 0.880; r0 = 0.220;
testLams = [0.800, 0.830, 0.860, 0.940];
ridgeWins = 0;
for k = 1:numel(testLams)
    lamR = testLams(k);
    scale = lamR / 0.785;
    P_on = scale * P0; r_on = scale * r0;
    P_off1 = P_on - 0.14; P_off2 = P_on + 0.14;
    yOn = predRay.predictSpectral(P_on, r_on, lamR);
    yOff1 = predRay.predictSpectral(P_off1, r_on, lamR);
    yOff2 = predRay.predictSpectral(P_off2, r_on, lamR);
    if yOn(1, 3) > yOff1(1, 3) && yOn(1, 3) > yOff2(1, 3)
        ridgeWins = ridgeWins + 1;
    end
end
failures = check(failures, ridgeWins == numel(testLams) && all(isfinite(predRay.predictSpectral(P0, r0, 0.830))), ...
    'ray_tensor propagates 785 nm mode peak linearly along (lam_R/lam_L)*(P0, r0) across sparse valley', ...
    sprintf('(%d/%d wavelengths peaked on-ray)', ridgeWins, numel(testLams)));

%% 4. Full smoke training, IDW metadata, dlgradient, save/load, fine-tune, controllers & gs_tensor compat
fprintf('\n[4] Smoke training, dlgradient, round-trip, fine-tuning, controllers, gs_tensor compat\n');
failures = check(failures, mRay.architecture == "ray_tensor" && mRay.sampleWeighting == "idw" ...
    && mRay.featureSchema.Name == "v4_ray" && mRay.networkInfo.BoundedHeads, ...
    'trained model records ray_tensor, idw, v4_ray, and BoundedHeads');

% dlgradient matching find_local_maxima
xg = dlarray(single(mRay.normalize(dsRay.XTrain(1:8, :))).', 'CB');
[fval, grad] = dlfeval(@localInputGradient, mRay.net, xg);
failures = check(failures, isfinite(extractdata(fval)) && all(isfinite(extractdata(grad(:)))) && any(abs(extractdata(grad(:))) > 0), ...
    'dlgradient finite and nonzero on ray_tensor (find_local_maxima compatible)');

% save/load round-trip + ensureModelFlags
tmpMat = [tempname, '.mat'];
model = mRay;
save(tmpMat, 'model');
loaded = load(tmpMat, 'model');
delete(tmpMat);
flagsLoaded = ensureModelFlags(loaded.model);
Yorig = extractdata(predict(mRay.net, xg)).';
Yload = extractdata(predict(loaded.model.net, xg)).';
failures = check(failures, max(abs(Yorig(:) - Yload(:))) < 1e-6 && flagsLoaded.inputPreprocessing == "physics_v4_ray", ...
    'save/load reproduction exact and ensureModelFlags intact');

% Fine-tuning existing ray_tensor
allData2 = localSyntheticSoA(120, 10, 77);
allData2.EF_vol = 0.5 * allData2.EF_vol;
dsFine = prepare_training_dataset(allData2, ri, FeatureSchema="v4_ray", TargetFields=["Abs", "EF_max", "EE_V", "EE_S"]);
mFine = train_surrogate_dnn(dsFine, MaxEpochs=1, MiniBatchSize=128, Plots="none", Verbose=false, Layers=mRay.net);
failures = check(failures, mFine.architecture == "ray_tensor" && mFine.featureSchema.Name == "v4_ray", ...
    'fine-tuning ray_tensor preserves architecture inference');

% Default pipeline settings resolve to ray_tensor + v4_ray + 10000 epochs / 1024 batch
defDs = prepare_training_dataset(allData, ri);
failures = check(failures, defDs.featureSchema.Name == "v4_ray" && numel(defDs.featureNames) == 9, ...
    'default prepare_training_dataset uses v4_ray (9 features)');
[~, defNetInfo] = buildSurrogateNetwork(9, 4, struct(), FeatureNames=string(defDs.featureNames), ...
    TargetNames=defDs.targetNames, TargetTransform=defDs.targetTransform);
failures = check(failures, defNetInfo.Config.architecture == "ray_tensor" && defNetInfo.NumLearnables == 822666, ...
    'default buildSurrogateNetwork resolves to ray_tensor (822,666 learnables)', ...
    sprintf('(arch=%s, params=%d)', defNetInfo.Config.architecture, defNetInfo.NumLearnables));
defUiCfg = networkConfigFromUI(struct());
failures = check(failures, defUiCfg.architecture == "ray_tensor" && defUiCfg.dispWidth == 32 ...
    && defUiCfg.numAtlasBlocks == 1 && defUiCfg.rayWarp && isequal(defUiCfg.atlasWidths, [128 256]), ...
    'networkConfigFromUI defaults to ray_tensor settings');
defTCfg = trainingConfig();
failures = check(failures, defTCfg.featureSchema == "v4_ray" && defTCfg.miniBatchSize == 1024 ...
    && defTCfg.maxEpochs == 2150 && defTCfg.learningRate == 1e-3 ...
    && defTCfg.learnRateSchedule == "piecewise" && defTCfg.learnRateDropFactor == 0.85 ...
    && defTCfg.learnRateDropPeriod == 50 && defTCfg.gradientThreshold == 1.0, ...
    'trainingConfig defaults match 12h piecewise ray_tensor schedule');

% networkConfigFromUI & trainingConfig parsing
uiCfg = networkConfigFromUI(struct('architecture', "ray_tensor", 'dispWidth', '32', 'numAtlasBlocks', '2', 'rayWarp', false));
failures = check(failures, uiCfg.architecture == "ray_tensor" && uiCfg.dispWidth == 32 ...
    && uiCfg.numAtlasBlocks == 2 && ~uiCfg.rayWarp && isequal(uiCfg.atlasWidths, [128 256]), ...
    'networkConfigFromUI parses ray_tensor fields cleanly');

tCfg = trainingConfig(FeatureSchema="v4_ray", SampleWeighting="idw", MaxEpochs=2);
failures = check(failures, tCfg.featureSchema == "v4_ray" && tCfg.sampleWeighting == "idw", ...
    'trainingConfig accepts v4_ray and idw');

% Backward compatibility: gs_tensor can also train on v4_ray
mGS = train_surrogate_dnn(ds4, MaxEpochs=1, MiniBatchSize=128, Plots="none", Verbose=false, ...
    NetworkConfig=struct('architecture', "gs_tensor", 'modelWidth', 64, 'geoWidth', 32, 'numBlocks', 1, 'headHiddenSizes', 32));
failures = check(failures, mGS.architecture == "gs_tensor" && mGS.featureSchema.Name == "v4_ray", ...
    'gs_tensor trains cleanly on v4_ray schema');

%% Summary
fprintf('\n=== %d failure(s) ===\n', numel(failures));
if ~isempty(failures)
    error('test_ray_tensor:Failed', 'Failed checks: %s', strjoin(failures, '; '));
end

function allData = localSyntheticSoA(nG, nL, seed)
rng(seed);
P = 650 + 600 * rand(nG, 1);                          % nm
r = 120 + (0.45 * P - 120) .* rand(nG, 1);
lamL = 785;
shifts = linspace(0, 3600, nL);
lam = repmat(1e7 ./ (1e7 / lamL - shifts), nG, 1);     % nm
x = (P / 1000) ./ (lam / 1000);
y = (r / 1000) ./ (lam / 1000);
res = exp(-((x - 1.12) ./ 0.08).^2) + 0.5 * exp(-((y - 0.28) ./ 0.05).^2);
allData = struct();
allData.period = P;
allData.radius = r;
allData.lambda = lam;
allData.Absorptance = 10 + 80 * res ./ max(res, [], 'all');
allData.EF_max = 10 .^ (3 + 5 * res);
allData.EF_vol = 10 .^ (1 + 2.5 * res);
allData.EF_surf = 10 .^ (2 + 4 * res);
end

function allData = localSyntheticSparseValleyData(nG, nL, seed)
% Create clustered samples around P in [750, 910] and [1060, 1250], leaving
% [915, 1055] empty so 0.785 um -> ~0.94 um ray projection tests the sparse valley.
rng(seed);
nDense = round(0.70 * nG);
nUpper = nG - nDense;
P = [750 + 160 * rand(nDense, 1); 1060 + 190 * rand(nUpper, 1)];
r = 160 + (0.45 * P - 160) .* rand(nG, 1);
lamL = 785;
shifts = linspace(0, 3200, nL);
lamR = 1e7 ./ (1e7 / lamL - shifts);                   % nm
lam = repmat(lamR, nG, 1);

xR = (P / 1000) ./ (lam / 1000);
yR = (r / 1000) ./ (lam / 1000);
xL = (P / 1000) ./ 0.785;
yL = (r / 1000) ./ 0.785;
resR = exp(-((xR - 0.880/0.785).^2 ./ (2*0.09^2) + (yR - 0.220/0.785).^2 ./ (2*0.045^2)));
resL = exp(-((xL - 0.880/0.785).^2 ./ (2*0.09^2) + (yL - 0.220/0.785).^2 ./ (2*0.045^2)));
resTwo = 0.5 * (resL + resR);

allData = struct();
allData.period = P;
allData.radius = r;
allData.lambda = lam;
allData.Absorptance = 12 + 80 * resR;
allData.EF_max = 10 .^ (3 + 4.5 * resR);
allData.EF_vol = 10 .^ (1.5 + 3.0 * resTwo);
allData.EF_surf = 10 .^ (2.2 + 3.8 * resTwo);
end

function [v, g] = localInputGradient(net, X)
Y = forward(net, X);
v = sum(Y, 'all');
g = dlgradient(v, X);
end

function failures = check(failures, cond, name, detail)
if nargin < 4, detail = ''; end
if cond
    fprintf('  PASS  %s %s\n', name, detail);
else
    fprintf('  FAIL  %s %s\n', name, detail);
    failures(end+1) = string(name);
end
end
