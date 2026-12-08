function [net, info] = buildSurrogateNetwork(numFeatures, numTargets, config, options)
%buildSurrogateNetwork Construct the ASSTEROID surrogate dlnetwork.
%
%   [net, info] = buildSurrogateNetwork(numFeatures, numTargets, config)
%   [net, info] = buildSurrogateNetwork(..., FeatureNames=names, ...
%                                            TargetTransform=tt)
%
%   Architectures (config.architecture):
%     "ray_tensor"    (default, v7.3) Co-Moving Dual-Frame Ray Tensor Network over the
%                     9D v4_ray schema: evaluates a weight-shared 11-mode
%                     atlas encoder E_mode(u) identically on stationary Pump
%                     u_L and warped co-moving Stokes u_R~ via 'CBT' tensor
%                     packing, cleanly separating single-wavelength targets
%                     (Abs, EF_max) from two-frequency bilinear overlap targets
%                     (EE_V, EE_S) with exact boundary reduction at lambda_L.
%     "gs_tensor"     (v6.4) Geometry-Spectrum Factorized Tensor
%                     Network: a lambda-blind Geometry Stem G(P, r)
%                     (sliceLayer -> 2-stage MLP, 3 -> 64 -> 128)
%                     multiplicatively gates a Geo-Spectral Trunk residual
%                     stream via geometry-conditioned bilinear residual blocks
%                         h_k = h_{k-1} + W_o [ a_k(h_{k-1}) .* s_k(G) ],
%                     with a 2-stage expansion trunk (8 -> 128 -> 256),
%                     identity skips and decoupled physically bounded heads
%                     h1..hM (sigmoid for absorptance, softplus for
%                     log10(1+EF_max) and log10(1+EE); 507,268 learnables for
%                     4 targets, 473,987 for 3 targets).
%     "lean_resnet"   Ablation of gs_tensor without the geometry encoder
%                     and gates (plain identity-skip residual MLP blocks).
%     "tensor_resnet" Legacy (v6.0-6.2) low-rank tensor-product ResNet.
%     "resnet"        Legacy two-block residual MLP.
%
%   Config fields (all optional):
%     Common : architecture, normalization ("layer" | "batch"),
%              useMultiHead (true), headHiddenSizes ([] -> 128 for
%              gs_tensor/lean_resnet, 512 for legacy)
%     gs/lean: modelWidth (256), stemWidths ([128 256]), stemFeatures
%              ("all" | "no_geo_logs" | "spectral_only"), geoWidths
%              ([64 128]), geoWidth (back-compat override), geoDepth (2),
%              numBlocks (2), geometryFeatures (["log_p","log_r",
%              "log_g_norm"]), gateBiasInit (1), zeroInitResidualOut
%              (true), boundedHeads (true), hiddenActivation ("gelu" |
%              "swish" | "tanh")
%     Legacy : tensorRank (512), fc1a (256), fc1b (512), proj1 (=fc1b),
%              fc2a (1024), fc2b (=fc1b)
%
%   Name-Value:
%     FeatureNames    - names of the input feature columns (required for
%                       gs_tensor geometry slice and non-default stemFeatures)
%     TargetTransform - dataset.targetTransform (Mean, Std, bounds); needed
%                       for bounded heads (see surrogateHeadSpecs)
%
%   Output info struct: Config (resolved), HeadSpecs, BoundedHeads,
%   GeometryFeatureIdx, StemFeatureIdx, StemFeatures, NumLearnables,
%   LayerTypes.
%
%   All layers are MATLAB R2026b built-ins (featureInputLayer, sliceLayer,
%   fullyConnectedLayer, layerNormalizationLayer, geluLayer, sigmoidLayer,
%   softplusLayer, scalingLayer, additionLayer, multiplicationLayer,
%   concatenationLayer); no custom layer classes are required.
%
%   See also: train_surrogate_dnn, surrogateHeadSpecs, prepare_training_dataset

arguments
    numFeatures (1,1) double {mustBeInteger, mustBePositive}
    numTargets (1,1) double {mustBeInteger, mustBePositive}
    config = struct()
    options.FeatureNames (1,:) string = strings(1, 0)
    options.TargetNames (1,:) string = strings(1, 0)
    options.TargetTransform = struct()
end

if isempty(config)
    config = struct();
end
config = localResolveConfig(config, numTargets);

info = struct();
info.HeadSpecs = surrogateHeadSpecs(options.TargetTransform, numTargets);
info.BoundedHeads = false;
info.GeometryFeatureIdx = [];
info.SingleWavelengthTargets = [];
info.TwoFrequencyTargets = [];

switch config.architecture
    case "ray_tensor"
        specs = info.HeadSpecs;
        if config.boundedHeads && ~any([specs.Kind] ~= "none")
            warning('buildSurrogateNetwork:NoBoundMetadata', ...
                ['boundedHeads requested but the target transform carries no bound ', ...
                 'metadata (Mean/Std); building unbounded heads.']);
        end
        if ~config.boundedHeads
            [specs.Kind] = deal("none");
        end
        info.HeadSpecs = specs;
        info.BoundedHeads = any([specs.Kind] ~= "none");
        [net, rayMeta] = localBuildRayTensorNetwork(numFeatures, numTargets, config, specs, ...
            options.FeatureNames, options.TargetNames);
        info.SingleWavelengthTargets = rayMeta.SingleWavelengthTargets;
        info.TwoFrequencyTargets = rayMeta.TwoFrequencyTargets;
        info.AtlasWidths = config.atlasWidths;
        info.DispWidth = config.dispWidth;
        info.RayWarp = config.rayWarp;

    case {"gs_tensor", "lean_resnet"}
        if config.architecture == "gs_tensor"
            config.geometryFeatureIdx = localResolveGeometryIdx( ...
                config.geometryFeatures, options.FeatureNames, numFeatures);
            info.GeometryFeatureIdx = config.geometryFeatureIdx;
        end
        [config.specFeatureIdx, config.useSpecSlice] = localResolveSpecIdx( ...
            config.specFeatures, options.FeatureNames, numFeatures);
        info.SpecFeatureIdx = config.specFeatureIdx;
        info.SpecFeatures = config.specFeatures;
        info.StemFeatureIdx = config.specFeatureIdx;
        info.StemFeatures = config.specFeatures;
        specs = info.HeadSpecs;
        if config.boundedHeads && ~any([specs.Kind] ~= "none")
            warning('buildSurrogateNetwork:NoBoundMetadata', ...
                ['boundedHeads requested but the target transform carries no bound ', ...
                 'metadata (Mean/Std); building unbounded heads.']);
        end
        if ~config.boundedHeads
            [specs.Kind] = deal("none");
        end
        info.HeadSpecs = specs;
        info.BoundedHeads = any([specs.Kind] ~= "none");
        net = localBuildGsTensorNetwork(numFeatures, numTargets, config, specs);
    otherwise
        [specs] = info.HeadSpecs;
        [specs.Kind] = deal("none");
        info.HeadSpecs = specs;
        net = localBuildLegacyNetwork(numFeatures, numTargets, config);
end

if ~net.Initialized
    net = initialize(net);
end

info.Config = config;
info.NumLearnables = sum(cellfun(@numel, net.Learnables.Value));
classNames = arrayfun(@(L) string(class(L)), net.Layers);
info.LayerTypes = unique(arrayfun(@(c) localLastToken(c), classNames))';
end

function s = localLastToken(c)
parts = split(c, ".");
s = parts(end);
end

%% ------------------------------------------------------------------------
%  Geometry-Spectrum Factorized Tensor Network (gs_tensor) / lean_resnet
%  ------------------------------------------------------------------------
function net = localBuildGsTensorNetwork(numFeatures, numTargets, config, specs)
W = config.modelWidth;
useGate = config.architecture == "gs_tensor";
normKind = config.normalization;
actKind = config.hiddenActivation;

net = dlnetwork;
net = addLayers(net, featureInputLayer(numFeatures, Name="input"));

% --- Spectral branch / trunk stem ----------------------------------------
specLayers = [];
if config.useSpecSlice
    specLayers = [specLayers; sliceLayer(1, config.specFeatureIdx, Name="spec_slice")];
end

for s = 1:numel(config.specWidths)
    W_s = config.specWidths(s);
    specLayers = [specLayers
        fullyConnectedLayer(W_s, Name=sprintf("spec_fc%d", s))
        localNormLayer(sprintf("spec_ln%d", s), normKind)
        localActLayer(sprintf("spec_act%d", s), actKind)]; %#ok<AGROW>
end
net = addLayers(net, specLayers);
if config.useSpecSlice
    net = connectLayers(net, "input", "spec_slice");
else
    net = connectLayers(net, "input", "spec_fc1");
end
prev = sprintf("spec_act%d", numel(config.specWidths));

% --- Geometry encoder G(P, r): lambda-blind ------------------------------
geoOut = "";
if useGate
    geo = sliceLayer(1, config.geometryFeatureIdx, Name="geo_slice");
    for d = 1:numel(config.geoWidths)
        geo = [geo
            fullyConnectedLayer(config.geoWidths(d), Name=sprintf("geo_fc%d", d))
            localNormLayer(sprintf("geo_ln%d", d), normKind)
            localActLayer(sprintf("geo_act%d", d), actKind)]; %#ok<AGROW>
    end
    net = addLayers(net, geo);
    net = connectLayers(net, "input", "geo_slice");
    if ~isempty(config.geoWidths)
        geoOut = sprintf("geo_act%d", numel(config.geoWidths));
    else
        geoOut = "geo_slice";
    end
end

% --- Geometry-conditioned bilinear residual blocks ------------------------
gateBias = config.gateBiasInit;
for k = 1:config.numBlocks
    tag = sprintf("b%d", k);
    spectral = [
        fullyConnectedLayer(W, Name=tag + "_fc_a")
        localNormLayer(tag + "_ln_a", normKind)
        localActLayer(tag + "_act_a", actKind)];
    net = addLayers(net, spectral);
    net = connectLayers(net, prev, tag + "_fc_a");

    if config.zeroInitResidualOut
        outFc = fullyConnectedLayer(W, Name=tag + "_fc_o", WeightsInitializer="zeros");
    else
        outFc = fullyConnectedLayer(W, Name=tag + "_fc_o");
    end

    if useGate
        % Linear (signed) geometric gate; bias initialised to gateBiasInit
        % so the block starts as an ungated residual MLP.
        gate = fullyConnectedLayer(W, Name=tag + "_gate", ...
            BiasInitializer=@(sz) gateBias * ones(sz, 'single'));
        net = addLayers(net, gate);
        net = addLayers(net, [
            multiplicationLayer(2, Name=tag + "_mult")
            outFc
            additionLayer(2, Name=tag + "_add")]);
        net = connectLayers(net, geoOut, tag + "_gate");
        net = connectLayers(net, tag + "_act_a", tag + "_mult/in1");
        net = connectLayers(net, tag + "_gate", tag + "_mult/in2");
    else
        net = addLayers(net, [outFc; additionLayer(2, Name=tag + "_add")]);
        net = connectLayers(net, tag + "_act_a", tag + "_fc_o");
    end
    net = connectLayers(net, prev, tag + "_add/in2");   % identity skip
    prev = tag + "_add";
end
trunkOut = prev;

% --- Decoupled, physically bounded readout heads --------------------------
if config.useMultiHead
    net = addLayers(net, concatenationLayer(1, numTargets, Name="concatOut"));
    for i = 1:numTargets
        headName = sprintf("h%d", i);
        layers = localBuildHeadLayers(headName, config.headHiddenSizes, 1, normKind, ...
            actKind, "ln", "act");
        layers = [layers; localBoundLayers(headName, specs(i))]; %#ok<AGROW>
        net = addLayers(net, layers);
        net = connectLayers(net, trunkOut, headName + "_fc1");
        net = connectLayers(net, layers(end).Name, sprintf("concatOut/in%d", i));
    end
else
    layers = localBuildHeadLayers("out", config.headHiddenSizes, numTargets, normKind, ...
        actKind, "ln", "act");
    net = addLayers(net, layers);
    net = connectLayers(net, trunkOut, "out_fc1");
    if any([specs.Kind] ~= "none")
        % Split the shared multi-output head per channel (multi-output
        % sliceLayer), bound each channel, then re-concatenate.
        net = addLayers(net, sliceLayer(1, num2cell(1:numTargets), Name="out_split"));
        net = connectLayers(net, "out_out", "out_split");
        net = addLayers(net, concatenationLayer(1, numTargets, Name="concatOut"));
        for i = 1:numTargets
            chName = sprintf("out_ch%d", i);
            bl = localBoundLayers(chName, specs(i));
            if isempty(bl)
                bl = identityLayer(Name=chName + "_identity");
            end
            net = addLayers(net, bl);
            net = connectLayers(net, sprintf("out_split/out%d", i), bl(1).Name);
            net = connectLayers(net, bl(end).Name, sprintf("concatOut/in%d", i));
        end
    end
end
end

function layers = localBoundLayers(prefix, spec)
switch spec.Kind
    case "sigmoid"
        layers = [
            sigmoidLayer(Name=prefix + "_bound")
            scalingLayer(Scale=spec.Scale, Offset=spec.Offset, Name=prefix + "_zscore")];
    case "softplus"
        layers = [
            softplusLayer(Name=prefix + "_bound")
            scalingLayer(Scale=spec.Scale, Offset=spec.Offset, Name=prefix + "_zscore")];
    otherwise
        layers = [];
end
end

function idx = localResolveGeometryIdx(requested, featureNames, numFeatures)
if isempty(featureNames)
    error('buildSurrogateNetwork:FeatureNamesRequired', ...
        'gs_tensor needs FeatureNames to locate the geometry columns (%s).', ...
        strjoin(requested, ', '));
end
if numel(featureNames) ~= numFeatures
    error('buildSurrogateNetwork:FeatureNamesSize', ...
        'FeatureNames has %d entries but the network has %d input features.', ...
        numel(featureNames), numFeatures);
end
% Aliases keep v4_ray / v2_physics / v1_legacy datasets usable with gs_tensor.
aliases = dictionary( ...
    ["log_p", "log_r", "log_g_norm"], ...
    {["log_p", "log_p_L", "p_um"], ["log_r", "log_r_L", "r_um"], ["log_g_norm", "g_norm", "p_over_r"]});
idx = zeros(1, numel(requested));
for j = 1:numel(requested)
    cands = requested(j);
    if isKey(aliases, requested(j))
        cands = aliases{requested(j)};
    end
    hit = find(ismember(featureNames, cands), 1);
    if isempty(hit)
        error('buildSurrogateNetwork:MissingGeometryFeature', ...
            'Geometry feature "%s" not found among input features [%s].', ...
            requested(j), strjoin(featureNames, ', '));
    end
    if featureNames(hit) ~= requested(j)
        warning('buildSurrogateNetwork:GeometryFeatureAlias', ...
            'Geometry feature "%s" not present; using "%s" instead.', ...
            requested(j), featureNames(hit));
    end
    idx(j) = hit;
end
if numel(unique(idx)) ~= numel(idx)
    error('buildSurrogateNetwork:DuplicateGeometryFeature', ...
        'Geometry features resolve to duplicate input columns.');
end
end

function [idx, useSlice] = localResolveSpecIdx(requested, featureNames, numFeatures)
useSlice = false;
idx = 1:numFeatures;

if isempty(requested)
    return;
end

if (isstring(requested) || ischar(requested)) && isscalar(string(requested)) && lower(string(requested)) == "all"
    return;
end

if isempty(featureNames)
    error('buildSurrogateNetwork:FeatureNamesRequiredForSpec', ...
        'Non-default specFeatures ("%s") requires FeatureNames.', string(requested));
end
if numel(featureNames) ~= numFeatures
    error('buildSurrogateNetwork:FeatureNamesSize', ...
        'FeatureNames has %d entries but the network has %d input features.', ...
        numel(featureNames), numFeatures);
end

featureNames = string(featureNames);

if (isstring(requested) || ischar(requested)) && isscalar(string(requested))
    reqStr = lower(strtrim(string(requested)));
    if reqStr == "no_geo_logs"
        % Exclude log geometric features: log_p, log_r, log_g_norm (and legacy aliases)
        geoCols = ["log_p", "p_um", "log_r", "r_um", "log_g_norm", "g_norm", "p_over_r"];
        keepMask = ~ismember(featureNames, geoCols);
        idx = find(keepMask);
        if isempty(idx)
            error('buildSurrogateNetwork:EmptySpecFeatures', ...
                'specFeatures="no_geo_logs" left zero features in [%s].', strjoin(featureNames, ', '));
        end
        useSlice = true;
        return;
    elseif reqStr == "spectral_only"
        % Retain strictly spectral/material features: log_lambda, eps1, eps2 (and aliases)
        specCols = ["log_lambda", "lambda_um", "eps1", "eps2"];
        idx = find(ismember(featureNames, specCols));
        if isempty(idx)
            error('buildSurrogateNetwork:EmptySpecFeatures', ...
                'specFeatures="spectral_only" found no matching features in [%s].', strjoin(featureNames, ', '));
        end
        useSlice = true;
        return;
    end
end

% Explicit list of feature names or numeric indices
if isnumeric(requested)
    idx = localPosIntVec(requested, 'specFeatures');
    if any(idx > numFeatures)
        error('buildSurrogateNetwork:SpecFeatureIdxRange', ...
            'specFeatures indices exceed numFeatures (%d).', numFeatures);
    end
    useSlice = (numel(idx) ~= numFeatures || ~isequal(idx, 1:numFeatures));
else
    reqNames = string(requested(:)');
    idx = zeros(1, numel(reqNames));
    for j = 1:numel(reqNames)
        hit = find(featureNames == reqNames(j), 1);
        if isempty(hit)
            error('buildSurrogateNetwork:MissingSpecFeature', ...
                'Spectral feature "%s" not found in [%s].', reqNames(j), strjoin(featureNames, ', '));
        end
        idx(j) = hit;
    end
    useSlice = (numel(idx) ~= numFeatures || ~isequal(idx, 1:numFeatures));
end
end

%% ------------------------------------------------------------------------
%  Co-Moving Dual-Frame Ray Tensor Network (ray_tensor, v7.1)
%  ------------------------------------------------------------------------
function [net, meta] = localBuildRayTensorNetwork(numFeatures, numTargets, config, specs, featureNames, targetNames)
if isempty(featureNames) || numel(featureNames) ~= numFeatures
    error('buildSurrogateNetwork:RayTensorRequiresV4Ray', ...
        'ray_tensor requires FeatureNames (length %d) from the 9D v4_ray schema.', numFeatures);
end
featureNames = string(featureNames(:)');

idxPL    = localFindRequiredFeature(featureNames, "log_p_L");
idxRL    = localFindRequiredFeature(featureNames, "log_r_L");
idxG     = localFindRequiredFeature(featureNames, "log_g_norm");
idxPR    = localFindRequiredFeature(featureNames, "log_p_R");
idxRR    = localFindRequiredFeature(featureNames, "log_r_R");
idxShift = localFindRequiredFeature(featureNames, "s_shift");
idxEps1  = localFindRequiredFeature(featureNames, "eps1");
idxEps2  = localFindRequiredFeature(featureNames, "eps2");
idxHR    = localFindRequiredFeature(featureNames, "log_h_over_r");

singleWlNames = ["abs", "absorptance", "ecc", "ef_max", "e4_max", "m2_max", ...
                 "e4", "m_vol", "m_surf", "m2_vol", "m2_surf", "e_vol", "e_surf"];
targetNames = string(targetNames(:)');
if numel(targetNames) == numTargets
    isSingleWl = ismember(lower(strtrim(targetNames)), singleWlNames);
else
    isSingleWl = ([specs.Kind] == "sigmoid");
end
hasTwoFreq = any(~isSingleWl);

meta = struct();
meta.SingleWavelengthTargets = isSingleWl;
meta.TwoFrequencyTargets = ~isSingleWl;

normKind = config.normalization;
actKind  = config.hiddenActivation;
W        = config.modelWidth;
W_atlas  = config.atlasWidths(end);
W_disp   = config.dispWidth;

net = dlnetwork;
net = addLayers(net, featureInputLayer(numFeatures, Name="input"));

% 1. Zero-at-lambda_L shift gate + narrow smooth dispersion stream
net = addLayers(net, [
    sliceLayer(1, idxShift, Name="shift_slice")
    tanhLayer(Name="shift_gate")]);
net = connectLayers(net, "input", "shift_slice");

net = addLayers(net, [
    sliceLayer(1, [idxShift, idxEps1, idxEps2, idxHR], Name="disp_slice")
    fullyConnectedLayer(W_disp, Name="disp_fc1")
    localNormLayer("disp_ln1", normKind)
    localActLayer("disp_act1", actKind)
    fullyConnectedLayer(W_disp, Name="disp_fc2")
    localNormLayer("disp_ln2", normKind)
    localActLayer("disp_act2", actKind)]);
net = connectLayers(net, "input", "disp_slice");

% 2. Co-moving Stokes coordinates (with optional zero-at-lambda_L ray warp)
net = addLayers(net, sliceLayer(1, [idxPR, idxRR], Name="stokes_pr_slice"));
net = addLayers(net, sliceLayer(1, idxG, Name="gap_slice"));
net = connectLayers(net, "input", "stokes_pr_slice");
net = connectLayers(net, "input", "gap_slice");

net = addLayers(net, concatenationLayer(1, 2, Name="stokes_warped"));
if config.rayWarp
    net = addLayers(net, fullyConnectedLayer(2, Name="warp_fc", ...
        WeightsInitializer="zeros", BiasInitializer="zeros"));
    net = addLayers(net, multiplicationLayer(2, Name="warp_mult"));
    net = addLayers(net, additionLayer(2, Name="stokes_pr_warped"));
    net = connectLayers(net, "disp_act2", "warp_fc");
    net = connectLayers(net, "warp_fc", "warp_mult/in1");
    net = connectLayers(net, "shift_gate", "warp_mult/in2");
    net = connectLayers(net, "stokes_pr_slice", "stokes_pr_warped/in1");
    net = connectLayers(net, "warp_mult", "stokes_pr_warped/in2");
    net = connectLayers(net, "stokes_pr_warped", "stokes_warped/in1");
else
    net = connectLayers(net, "stokes_pr_slice", "stokes_warped/in1");
end
net = connectLayers(net, "gap_slice", "stokes_warped/in2");

% 3. Weight-shared 11-mode Atlas encoder E_mode(u)
if hasTwoFreq
    net = addLayers(net, sliceLayer(1, [idxPL, idxRL, idxG], Name="pump_slice"));
    net = connectLayers(net, "input", "pump_slice");
    net = addLayers(net, functionLayer(@rayPackFrames, NumInputs=2, Name="ray_pack", Formattable=true));
    net = connectLayers(net, "pump_slice", "ray_pack/in1");
    net = connectLayers(net, "stokes_warped", "ray_pack/in2");
    atlasIn = "ray_pack";
else
    atlasIn = "stokes_warped";
end

atlasLayers = [];
for s = 1:numel(config.atlasWidths)
    Wa = config.atlasWidths(s);
    atlasLayers = [atlasLayers
        fullyConnectedLayer(Wa, Name=sprintf("atlas_fc%d", s))
        localNormLayer(sprintf("atlas_ln%d", s), normKind)
        localActLayer(sprintf("atlas_act%d", s), actKind)]; %#ok<AGROW>
end
net = addLayers(net, atlasLayers);
net = connectLayers(net, atlasIn, "atlas_fc1");
atlasPrev = sprintf("atlas_act%d", numel(config.atlasWidths));

for k = 1:config.numAtlasBlocks
    tag = sprintf("atlas_b%d", k);
    if config.zeroInitResidualOut
        outFc = fullyConnectedLayer(W_atlas, Name=tag + "_fc2", WeightsInitializer="zeros");
    else
        outFc = fullyConnectedLayer(W_atlas, Name=tag + "_fc2");
    end
    blk = [
        fullyConnectedLayer(W_atlas, Name=tag + "_fc1")
        localNormLayer(tag + "_ln1", normKind)
        localActLayer(tag + "_act1", actKind)
        outFc
        additionLayer(2, Name=tag + "_add")];
    net = addLayers(net, blk);
    net = connectLayers(net, atlasPrev, tag + "_fc1");
    net = connectLayers(net, atlasPrev, tag + "_add/in2");
    atlasPrev = tag + "_add";
end
atlasOut = atlasPrev;

if hasTwoFreq
    net = addLayers(net, functionLayer(@rayUnpackPump, Name="atlas_unpack_L", Formattable=true));
    net = addLayers(net, functionLayer(@rayUnpackStokes, Name="atlas_unpack_R", Formattable=true));
    net = connectLayers(net, atlasOut, "atlas_unpack_L");
    net = connectLayers(net, atlasOut, "atlas_unpack_R");
    gRNode = "atlas_unpack_R";

    % 4. Two-frequency Pump-Stokes Bilinear Interaction Core
    net = addLayers(net, multiplicationLayer(2, Name="ps_hadamard"));
    net = addLayers(net, concatenationLayer(1, 4, Name="ps_concat"));
    net = connectLayers(net, "atlas_unpack_L", "ps_hadamard/in1");
    net = connectLayers(net, "atlas_unpack_R", "ps_hadamard/in2");
    net = connectLayers(net, "atlas_unpack_L", "ps_concat/in1");
    net = connectLayers(net, "atlas_unpack_R", "ps_concat/in2");
    net = connectLayers(net, "ps_hadamard", "ps_concat/in3");
    net = connectLayers(net, "disp_act2", "ps_concat/in4");

    net = addLayers(net, [
        fullyConnectedLayer(W, Name="int_fc0")
        localNormLayer("int_ln0", normKind)
        localActLayer("int_act0", actKind)]);
    net = connectLayers(net, "ps_concat", "int_fc0");
    intPrev = "int_act0";

    for k = 1:config.numBlocks
        tag = sprintf("b%d_int", k);
        if config.zeroInitResidualOut
            outFc = fullyConnectedLayer(W, Name=tag + "_fc2", WeightsInitializer="zeros");
        else
            outFc = fullyConnectedLayer(W, Name=tag + "_fc2");
        end
        blk = [
            fullyConnectedLayer(W, Name=tag + "_fc1")
            localNormLayer(tag + "_ln1", normKind)
            localActLayer(tag + "_act1", actKind)
            outFc
            additionLayer(2, Name=tag + "_add")];
        net = addLayers(net, blk);
        net = connectLayers(net, intPrev, tag + "_fc1");
        net = connectLayers(net, intPrev, tag + "_add/in2");
        intPrev = tag + "_add";
    end
    intOut = intPrev;
else
    gRNode = atlasOut;
end

% 5. Decoupled target-physics heads
if numTargets >= 2
    net = addLayers(net, concatenationLayer(1, numTargets, Name="concatOut"));
end

for i = 1:numTargets
    headName = sprintf("h%d", i);
    baseLayers = localBuildHeadLayers(headName + "_base", config.headHiddenSizes, 1, ...
        normKind, actKind, "ln", "act");

    if isSingleWl(i)
        % Case A: Single-wavelength observable (g_R + tanh(s)*r_disp(g_R, d))
        net = addLayers(net, baseLayers);
        net = connectLayers(net, gRNode, headName + "_base_fc1");

        net = addLayers(net, concatenationLayer(1, 2, Name=headName + "_disp_cat"));
        net = connectLayers(net, gRNode, headName + "_disp_cat/in1");
        net = connectLayers(net, "disp_act2", headName + "_disp_cat/in2");

        dispRes = [
            fullyConnectedLayer(W_disp, Name=headName + "_disp_fc1")
            localNormLayer(headName + "_disp_ln1", normKind)
            localActLayer(headName + "_disp_act1", actKind)
            fullyConnectedLayer(1, Name=headName + "_disp_out", ...
                WeightsInitializer="zeros", BiasInitializer="zeros")];
        net = addLayers(net, dispRes);
        net = connectLayers(net, headName + "_disp_cat", headName + "_disp_fc1");

        net = addLayers(net, multiplicationLayer(2, Name=headName + "_disp_gate"));
        net = connectLayers(net, headName + "_disp_out", headName + "_disp_gate/in1");
        net = connectLayers(net, "shift_gate", headName + "_disp_gate/in2");

        net = addLayers(net, additionLayer(2, Name=headName + "_out"));
        net = connectLayers(net, headName + "_base_out", headName + "_out/in1");
        net = connectLayers(net, headName + "_disp_gate", headName + "_out/in2");
    else
        % Case B: Two-frequency observable (0.5*(psi(g_L)+psi(g_R)) + tanh(s)*Phi_int)
        baseLayers = [baseLayers
            functionLayer(@rayAverageFrames, Name=headName + "_base_avg", Formattable=true)]; %#ok<AGROW>
        net = addLayers(net, baseLayers);
        net = connectLayers(net, atlasOut, headName + "_base_fc1");

        ovW = max(32, round(config.headHiddenSizes(1) / 2));
        ovRes = [
            fullyConnectedLayer(ovW, Name=headName + "_ov_fc1")
            localNormLayer(headName + "_ov_ln1", normKind)
            localActLayer(headName + "_ov_act1", actKind)
            fullyConnectedLayer(1, Name=headName + "_ov_out", ...
                WeightsInitializer="zeros", BiasInitializer="zeros")];
        net = addLayers(net, ovRes);
        net = connectLayers(net, intOut, headName + "_ov_fc1");

        net = addLayers(net, multiplicationLayer(2, Name=headName + "_ov_gate"));
        net = connectLayers(net, headName + "_ov_out", headName + "_ov_gate/in1");
        net = connectLayers(net, "shift_gate", headName + "_ov_gate/in2");

        net = addLayers(net, additionLayer(2, Name=headName + "_out"));
        net = connectLayers(net, headName + "_base_avg", headName + "_out/in1");
        net = connectLayers(net, headName + "_ov_gate", headName + "_out/in2");
    end

    bLayers = localBoundLayers(headName, specs(i));
    if ~isempty(bLayers)
        net = addLayers(net, bLayers);
        net = connectLayers(net, headName + "_out", bLayers(1).Name);
        headEnd = bLayers(end).Name;
    else
        headEnd = headName + "_out";
    end

    if numTargets >= 2
        net = connectLayers(net, headEnd, sprintf("concatOut/in%d", i));
    end
end
end

function idx = localFindRequiredFeature(featureNames, reqName)
idx = find(featureNames == reqName, 1);
if isempty(idx)
    error('buildSurrogateNetwork:RayTensorRequiresV4Ray', ...
        'ray_tensor requires v4_ray feature "%s" (available: [%s]).', ...
        reqName, strjoin(featureNames, ', '));
end
end

%% ------------------------------------------------------------------------
%  Legacy architectures ("resnet", "tensor_resnet"), unchanged from v6.2
%  ------------------------------------------------------------------------
function netArchitecture = localBuildLegacyNetwork(numFeatures, numTargets, config)
netArchitecture = dlnetwork;
netArchitecture = addLayers(netArchitecture, featureInputLayer(numFeatures, 'Name', 'input'));

% --- Block 1 ---
block1 = [
    fullyConnectedLayer(config.fc1a, 'Name', 'fc1a')
    localNormLayer('bn1a', config.normalization)
    geluLayer('Name', 'gelu1a')
    fullyConnectedLayer(config.fc1b, 'Name', 'fc1b')
    localNormLayer('bn1b', config.normalization)
    geluLayer('Name', 'gelu1b')];
netArchitecture = addLayers(netArchitecture, block1);
netArchitecture = addLayers(netArchitecture, fullyConnectedLayer(config.proj1, 'Name', 'proj1'));
netArchitecture = addLayers(netArchitecture, additionLayer(2, 'Name', 'add1'));

netArchitecture = connectLayers(netArchitecture, 'input', 'fc1a');
netArchitecture = connectLayers(netArchitecture, 'gelu1b', 'add1/in1');
netArchitecture = connectLayers(netArchitecture, 'input', 'proj1');
netArchitecture = connectLayers(netArchitecture, 'proj1', 'add1/in2');

% --- Injection 1 (Mid): Concatenate Block 1 Output + Input Payload ---
netArchitecture = addLayers(netArchitecture, concatenationLayer(1, 2, 'Name', 'concat_mid'));
netArchitecture = connectLayers(netArchitecture, 'add1', 'concat_mid/in1');
netArchitecture = connectLayers(netArchitecture, 'input', 'concat_mid/in2');

% --- Block 2 ---
if strcmpi(config.architecture, "tensor_resnet")
    % Low-Rank Tensor-Product Residual Core (Bilinear / Tucker Contraction):
    % Contracts multi-scale latent factor U^(A) from concat_mid with direct
    % spectral/coordinate factor U^(B) from input via Hadamard tensor product
    % in rank-R latent space before projecting to fc2b.
    branchA = [
        fullyConnectedLayer(config.fc2a, 'Name', 'fc2a')
        localNormLayer('bn2a', config.normalization)
        geluLayer('Name', 'gelu2a')
        fullyConnectedLayer(config.tensorRank, 'Name', 'tt_core_a')
        localNormLayer('tt_bn_a', config.normalization)
        geluLayer('Name', 'tt_gelu_a')];
    branchB = [
        fullyConnectedLayer(config.tensorRank, 'Name', 'tt_core_b')
        localNormLayer('tt_bn_b', config.normalization)
        geluLayer('Name', 'tt_gelu_b')];
    postMult = [
        multiplicationLayer(2, 'Name', 'tt_mult')
        fullyConnectedLayer(config.fc2b, 'Name', 'fc2b')
        localNormLayer('bn2b', config.normalization)
        geluLayer('Name', 'gelu2b')];

    netArchitecture = addLayers(netArchitecture, branchA);
    netArchitecture = addLayers(netArchitecture, branchB);
    netArchitecture = addLayers(netArchitecture, postMult);
    netArchitecture = addLayers(netArchitecture, additionLayer(2, 'Name', 'add2'));
    netArchitecture = addLayers(netArchitecture, fullyConnectedLayer(config.fc2b, 'Name', 'proj2'));

    netArchitecture = connectLayers(netArchitecture, 'concat_mid', 'fc2a');
    netArchitecture = connectLayers(netArchitecture, 'input', 'tt_core_b');
    netArchitecture = connectLayers(netArchitecture, 'tt_gelu_a', 'tt_mult/in1');
    netArchitecture = connectLayers(netArchitecture, 'tt_gelu_b', 'tt_mult/in2');
    netArchitecture = connectLayers(netArchitecture, 'gelu2b', 'add2/in1');
    netArchitecture = connectLayers(netArchitecture, 'concat_mid', 'proj2');
    netArchitecture = connectLayers(netArchitecture, 'proj2', 'add2/in2');
else
    block2 = [
        fullyConnectedLayer(config.fc2a, 'Name', 'fc2a')
        localNormLayer('bn2a', config.normalization)
        geluLayer('Name', 'gelu2a')
        fullyConnectedLayer(config.fc2b, 'Name', 'fc2b')
        localNormLayer('bn2b', config.normalization)
        geluLayer('Name', 'gelu2b')];
    netArchitecture = addLayers(netArchitecture, block2);
    netArchitecture = addLayers(netArchitecture, additionLayer(2, 'Name', 'add2'));

    % Residual conn: proj2 projects concat_mid to match fc2b
    netArchitecture = addLayers(netArchitecture, fullyConnectedLayer(config.fc2b, 'Name', 'proj2'));

    netArchitecture = connectLayers(netArchitecture, 'concat_mid', 'fc2a');
    netArchitecture = connectLayers(netArchitecture, 'gelu2b', 'add2/in1');
    netArchitecture = connectLayers(netArchitecture, 'concat_mid', 'proj2');
    netArchitecture = connectLayers(netArchitecture, 'proj2', 'add2/in2');
end

% --- Injection 2 (Head): Concatenate Block 2 Output + Input Payload ---
netArchitecture = addLayers(netArchitecture, concatenationLayer(1, 2, 'Name', 'concat_head'));
netArchitecture = connectLayers(netArchitecture, 'add2', 'concat_head/in1');
netArchitecture = connectLayers(netArchitecture, 'input', 'concat_head/in2');

% --- Output Heads ---
if config.useMultiHead
    headInputNames = cell(1, numTargets);
    for i = 1:numTargets
        headName = sprintf('head_%d', i);
        headLayers = localBuildHeadLayers(headName, config.headHiddenSizes, 1, config.normalization);
        netArchitecture = addLayers(netArchitecture, headLayers);
        netArchitecture = connectLayers(netArchitecture, 'concat_head', [headName '_fc1']);
        headInputNames{i} = [headName '_out'];
    end

    netArchitecture = addLayers(netArchitecture, concatenationLayer(1, numTargets, 'Name', 'concatOut'));
    for i = 1:numTargets
        netArchitecture = connectLayers(netArchitecture, headInputNames{i}, sprintf('concatOut/in%d', i));
    end

    netArchitecture = addLayers(netArchitecture, localRegressionIdentityLayer('regression'));
    netArchitecture = connectLayers(netArchitecture, 'concatOut', 'regression');
else
    outLayers = localBuildHeadLayers('out', config.headHiddenSizes, numTargets, config.normalization);
    netArchitecture = addLayers(netArchitecture, outLayers);
    netArchitecture = connectLayers(netArchitecture, 'concat_head', 'out_fc1');
    netArchitecture = addLayers(netArchitecture, localRegressionIdentityLayer('regression'));
    netArchitecture = connectLayers(netArchitecture, 'out_out', 'regression');
end
end

%% ------------------------------------------------------------------------
%  Configuration
%  ------------------------------------------------------------------------
function config = localResolveConfig(configIn, numTargets)
legacyOnly = ["tensorRank", "fc1a", "fc1b", "proj1", "fc2a", "fc2b"];

config = struct();
config.architecture = "ray_tensor";    % "ray_tensor" (default) | "gs_tensor" | "lean_resnet" | "tensor_resnet" | "resnet"
config.normalization = "layer";        % "layer" (default) | "batch" (legacy)
config.useMultiHead = true;
config.headHiddenSizes = [];           % [] -> 128 (gs_tensor/lean_resnet) or 512 (legacy)
% gs_tensor / lean_resnet
config.modelWidth = 256;
config.specWidths = [128, 256];
config.specFeatures = "all";
config.stemWidths = [128, 256];
config.stemFeatures = "all";
config.geoWidths = [64, 128];
config.geoWidth = 128;
config.geoDepth = 2;
config.numBlocks = 2;
config.geometryFeatures = ["log_p", "log_r", "log_g_norm"];
config.gateBiasInit = 1;
config.zeroInitResidualOut = true;
config.boundedHeads = true;
config.hiddenActivation = "gelu";
% ray_tensor
config.atlasWidths = [128, 256];
config.numAtlasBlocks = 1;
config.dispWidth = 32;
config.rayWarp = true;
% legacy resnet / tensor_resnet
config.tensorRank = 512;
config.fc1a = 256;
config.fc1b = 512;
config.proj1 = 512;
config.fc2a = 1024;
config.fc2b = 512;

if isstruct(configIn)
    fields = fieldnames(configIn);
    % Back-compat: legacy width overrides without an explicit architecture
    % keep meaning tensor_resnet (the pre-6.3 default).
    if ~isfield(configIn, 'architecture') && any(ismember(fields, legacyOnly))
        config.architecture = "tensor_resnet";
    end
    for k = 1:numel(fields)
        config.(fields{k}) = configIn.(fields{k});
    end
end

config.architecture = lower(string(config.architecture));
if ~ismember(config.architecture, ["ray_tensor", "gs_tensor", "lean_resnet", "resnet", "tensor_resnet"])
    error('train_sers_dnn:NetworkConfig', ...
        'Network config architecture must be "ray_tensor", "gs_tensor", "lean_resnet", "resnet" or "tensor_resnet" (got "%s").', ...
        config.architecture);
end
isLegacy = ismember(config.architecture, ["resnet", "tensor_resnet"]);

if numTargets < 1
    error('train_sers_dnn:Targets', 'Number of targets must be >= 1.');
end
config.useMultiHead = logical(config.useMultiHead);
config.normalization = lower(string(config.normalization));
if ~ismember(config.normalization, ["layer", "batch"])
    error('train_sers_dnn:NetworkConfig', ...
        'Network config normalization must be "layer" or "batch" (got "%s").', config.normalization);
end
if isempty(config.headHiddenSizes)
    if isLegacy
        config.headHiddenSizes = 512;
    else
        config.headHiddenSizes = 128;
    end
end
config.headHiddenSizes = localPosIntVec(config.headHiddenSizes, 'headHiddenSizes');

if isLegacy
    if isempty(config.tensorRank)
        config.tensorRank = 128;
    end
    config.tensorRank = localPosInt(config.tensorRank, 'tensorRank');
    config.fc1a = localPosInt(config.fc1a, 'fc1a');
    config.fc1b = localPosInt(config.fc1b, 'fc1b');
    config.proj1 = localPosInt(config.proj1, 'proj1');
    config.fc2a = localPosInt(config.fc2a, 'fc2a');
    config.fc2b = localPosInt(config.fc2b, 'fc2b');
    % Auto-enforce residual connection constraints
    % The network has two residual paths:
    % 1. input → proj1 → add1/in2  (must match fc1b → add1/in1)
    % 2. add1 → add2/in2  (must match fc2b → add2/in1)
    % Therefore: proj1 must equal fc1b, and fc2b must equal proj1 (=fc1b)
    if config.proj1 ~= config.fc1b
        warning('train_sers_dnn:ArchitectureConstraint', ...
            'proj1 (%d) auto-corrected to fc1b (%d) for residual connection.', ...
            config.proj1, config.fc1b);
        config.proj1 = config.fc1b;
    end
    if config.fc2b ~= config.fc1b
        warning('train_sers_dnn:ArchitectureConstraint', ...
            'fc2b (%d) auto-corrected to fc1b (%d) for residual connection.', ...
            config.fc2b, config.fc1b);
        config.fc2b = config.fc1b;
    end
else
    % Resolve specWidths (stemWidths) and modelWidth
    widths = [];
    if isfield(configIn, 'specWidths') && ~isempty(configIn.specWidths)
        widths = configIn.specWidths;
    elseif isfield(configIn, 'stemWidths') && ~isempty(configIn.stemWidths)
        widths = configIn.stemWidths;
    end

    if ~isempty(widths)
        config.specWidths = localPosIntVec(widths, 'specWidths');
        config.modelWidth = config.specWidths(end);
    elseif isfield(configIn, 'modelWidth') && ~isempty(configIn.modelWidth)
        config.modelWidth = localPosInt(configIn.modelWidth, 'modelWidth');
        if config.modelWidth == 256
            config.specWidths = [128, 256];
        else
            config.specWidths = [round(config.modelWidth / 2), config.modelWidth];
        end
    else
        config.modelWidth = 256;
        config.specWidths = [128, 256];
    end
    config.stemWidths = config.specWidths;

    % Resolve specFeatures (stemFeatures)
    feats = "all";
    if isfield(configIn, 'specFeatures') && ~isempty(configIn.specFeatures)
        feats = configIn.specFeatures;
    elseif isfield(configIn, 'stemFeatures') && ~isempty(configIn.stemFeatures)
        feats = configIn.stemFeatures;
    end
    config.specFeatures = localSpecFeaturesStr(feats);
    config.stemFeatures = config.specFeatures;

    % Resolve geoWidths and geoDepth (defaults to [64, 128])
    if isfield(configIn, 'geoWidths') && ~isempty(configIn.geoWidths)
        config.geoWidths = localPosIntVec(configIn.geoWidths, 'geoWidths');
        config.geoDepth = numel(config.geoWidths);
        if ~isempty(config.geoWidths)
            config.geoWidth = config.geoWidths(end);
        else
            config.geoWidth = 0;
        end
    elseif (isfield(configIn, 'geoWidth') && ~isempty(configIn.geoWidth)) || ...
           (isfield(configIn, 'geoDepth') && ~isempty(configIn.geoDepth))
        gw = 128;
        gd = 2;
        if isfield(configIn, 'geoWidth') && ~isempty(configIn.geoWidth)
            gw = localPosInt(configIn.geoWidth, 'geoWidth');
        end
        if isfield(configIn, 'geoDepth') && ~isempty(configIn.geoDepth)
            gd = localNonNegInt(configIn.geoDepth, 'geoDepth');
        end
        config.geoWidths = repmat(gw, 1, gd);
        config.geoWidth = gw;
        config.geoDepth = gd;
    else
        config.geoWidths = [64, 128];
        config.geoDepth = 2;
        config.geoWidth = 128;
    end

    config.numBlocks = localNonNegInt(config.numBlocks, 'numBlocks');
    config.geometryFeatures = string(config.geometryFeatures(:)');
    if isempty(config.geometryFeatures)
        error('train_sers_dnn:NetworkConfig', 'geometryFeatures cannot be empty.');
    end
    if ~isscalar(config.gateBiasInit) || ~isfinite(config.gateBiasInit)
        error('train_sers_dnn:NetworkConfig', 'gateBiasInit must be a finite scalar.');
    end
    config.gateBiasInit = double(config.gateBiasInit);
    config.zeroInitResidualOut = logical(config.zeroInitResidualOut);
    config.boundedHeads = logical(config.boundedHeads);
    config.hiddenActivation = lower(string(config.hiddenActivation));
    if ~ismember(config.hiddenActivation, ["gelu", "swish", "tanh"])
        error('train_sers_dnn:NetworkConfig', ...
            'hiddenActivation must be "gelu", "swish" or "tanh" (got "%s").', config.hiddenActivation);
    end

    % Resolve ray_tensor options
    if isfield(configIn, 'atlasWidths') && ~isempty(configIn.atlasWidths)
        config.atlasWidths = localPosIntVec(configIn.atlasWidths, 'atlasWidths');
    else
        config.atlasWidths = config.specWidths;
    end
    config.numAtlasBlocks = localNonNegInt(config.numAtlasBlocks, 'numAtlasBlocks');
    config.dispWidth = localPosInt(config.dispWidth, 'dispWidth');
    config.rayWarp = logical(config.rayWarp);
end
end

function v = localSpecFeaturesStr(v)
if isnumeric(v)
    return;
end
v = string(v);
if isscalar(v)
    s = lower(strtrim(v));
    if ismember(s, ["all", "no_geo_logs", "spectral_only"])
        v = s;
    end
end
end

function value = localPosInt(value, name)
if ~isscalar(value) || ~isfinite(value) || value < 1
    error('train_sers_dnn:NetworkConfig', 'Network config %s must be a positive integer.', name);
end
value = round(double(value));
end

function value = localNonNegInt(value, name)
if ~isscalar(value) || ~isfinite(value) || value < 0
    error('train_sers_dnn:NetworkConfig', 'Network config %s must be a non-negative integer.', name);
end
value = round(double(value));
end

function values = localPosIntVec(values, name)
if isempty(values)
    error('train_sers_dnn:NetworkConfig', 'Network config %s cannot be empty.', name);
end
values = double(values(:)');
if any(~isfinite(values)) || any(values < 1)
    error('train_sers_dnn:NetworkConfig', 'Network config %s must be positive integers.', name);
end
values = round(values);
end

%% ------------------------------------------------------------------------
%  Shared layer factories
%  ------------------------------------------------------------------------
function layer = localNormLayer(name, kind)
% Per-layer normalisation. LayerNorm normalises each sample over its
% channels, so its behaviour does not depend on mini-batch composition.
if nargin < 2 || isempty(kind)
    kind = "layer";
end
switch lower(string(kind))
    case "batch"
        layer = batchNormalizationLayer('Name', name);
    otherwise
        layer = layerNormalizationLayer('Name', name);
end
end

function layer = localActLayer(name, kind)
switch lower(string(kind))
    case "swish"
        layer = swishLayer(Name=name);
    case "tanh"
        layer = tanhLayer(Name=name);
    otherwise
        layer = geluLayer(Name=name);
end
end

function layers = localBuildHeadLayers(prefix, hiddenSizes, outSize, normKind, actKind, normTag, actTag)
% Legacy naming (head_k_bn1 / head_k_gelu1) is kept when normTag/actTag are
% omitted so pre-6.3 architectures are reproduced layer-for-layer.
if nargin < 3 || isempty(outSize), outSize = 1; end
if nargin < 4, normKind = "layer"; end
if nargin < 5, actKind = "gelu"; end
if nargin < 6, normTag = "bn"; end
if nargin < 7, actTag = "gelu"; end
prefix = string(prefix);
hiddenSizes = localPosIntVec(hiddenSizes, 'headHiddenSizes');
layers = [];
for idx = 1:numel(hiddenSizes)
    layers = [layers
        fullyConnectedLayer(hiddenSizes(idx), 'Name', sprintf('%s_fc%d', prefix, idx))
        localNormLayer(sprintf('%s_%s%d', prefix, normTag, idx), normKind)
        localActLayer(sprintf('%s_%s%d', prefix, actTag, idx), actKind)]; %#ok<AGROW>
end
layers = [layers
    fullyConnectedLayer(outSize, 'Name', sprintf('%s_out', prefix))];
end

function layer = localRegressionIdentityLayer(name)
layer = functionLayer(@(X) X, 'Name', name, 'Formattable', true);
end
