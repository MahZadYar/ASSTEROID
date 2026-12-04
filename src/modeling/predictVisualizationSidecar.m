function infoOut = predictVisualizationSidecar(options)
%predictVisualizationSidecar Headless surrogate predictor for standalone visualization sidecar H5 files.
%
%   infoOut = predictVisualizationSidecar(Name=Value) evaluates a trained
%   ASSTEROID surrogate model (e.g., ray_tensor from Database/database.mat)
%   on expanded dimensionless dual-frame grids (Static Laser-Scaled Frame
%   (P/lambda_L, D/P) and Co-Moving Scattering-Scaled Frame (P/lambda_R, D/P))
%   or an expanded physical (P, D) grid, writing predictions exclusively to a
%   standalone HDF5 visualization sidecar without modifying db.Pred or
%   Database/database.mat.
%
%   Works completely headlessly (no UI required).
%
%   Key Name-Value Options:
%       DatabaseFile         - Path to database.mat containing db.Model & db.RI
%       Model                - Optional model struct override (or db.Model)
%       Ri                   - Optional RI struct override
%       OutputH5             - Output HDF5 file path
%       FrameMode            - "dual_frames" (default) | "static_laser" |
%                              "comoving_scattering" | "physical_pd"
%       LambdaLaserNm        - Pump laser wavelength in nm (default: 785.0)
%       ShiftRangeCm1        - [min, max] Raman shift in cm^-1 (default: [0, 4200])
%       NumLambda            - Number of shift-uniform lambda samples (default: 241)
%       LambdaNm             - Optional explicit wavelength vector in nm (overrides ShiftRangeCm1/NumLambda)
%       ULim                 - Dimensionless period limits P/lambda (default: [0.70, 1.78])
%       PhiLim               - Packing factor limits D/P (default: [0.19, 0.98])
%       Nu                   - Grid points along P/lambda (default: 360)
%       Nphi                 - Grid points along D/P (default: 280)
%       PLimNm               - Physical P limits in nm for FrameMode="physical_pd" (default: [400, 2100])
%       DLimNm               - Physical D limits in nm for FrameMode="physical_pd" (default: [100, 2058])
%       StepPNm              - Step in P (nm) for FrameMode="physical_pd" (default: 5)
%       StepDNm              - Step in D (nm) for FrameMode="physical_pd" (default: 5)
%       BroadbandWindowCm1   - Integration window for *_broad in StaticLaser (default: [100, 4200])
%       Metrics              - Metrics to export (default: all model targets)
%       StorageType          - "log_uint16" (default) | "single"
%       ChunkSize            - Inference batch rows (default: 200000)
%       MiniBatchSize        - Neural net mini-batch size (default: 32768)
%       ExecutionEnvironment - "auto" (default) | "gpu" | "cpu"
%       Overwrite            - Overwrite existing OutputH5 (default: true)
%       Verbose              - Print progress logs (default: true)
%
%   See also: predictSurrogateSpectrum, SpectralStorage, buildPhysicsFeatures

    arguments
        options.DatabaseFile (1,1) string = ""
        options.Model = []
        options.Ri = []
        options.OutputH5 (1,1) string = ""
        options.FrameMode (1,1) string {mustBeMember(options.FrameMode, ...
            ["dual_frames", "static_laser", "comoving_scattering", "physical_pd"])} = "dual_frames"
        options.LambdaLaserNm (1,1) double {mustBePositive} = 785.0
        options.ShiftRangeCm1 (1,2) double = [0.0, 4200.0]
        options.NumLambda (1,1) double {mustBePositive, mustBeInteger} = 241
        options.LambdaNm (:,1) double = double.empty(0, 1)
        options.ULim (1,2) double = [0.60, 1.80]
        options.PhiLim (1,2) double = [0.175, 0.98]
        options.Nu (1,1) double {mustBePositive, mustBeInteger} = 241
        options.Nphi (1,1) double {mustBePositive, mustBeInteger} = 201
        options.PLimNm (1,2) double = [400.0, 2100.0]
        options.DLimNm (1,2) double = [100.0, 2058.0]
        options.StepPNm (1,1) double {mustBePositive} = 5.0
        options.StepDNm (1,1) double {mustBePositive} = 5.0
        options.BroadbandWindowCm1 (1,2) double = [100.0, 4200.0]
        options.Metrics string = string.empty(0, 1)
        options.StorageType (1,1) string {mustBeMember(options.StorageType, ["log_uint16", "single"])} = "log_uint16"
        options.ChunkSize (1,1) double {mustBePositive, mustBeInteger} = 200000
        options.MiniBatchSize (1,1) double {mustBePositive, mustBeInteger} = 32768
        options.ExecutionEnvironment (1,1) string {mustBeMember(options.ExecutionEnvironment, ["auto", "gpu", "cpu"])} = "auto"
        options.Overwrite (1,1) logical = true
        options.Verbose (1,1) logical = true
    end

    tStart = tic;

    %% 1. Resolve Model, RI, and Output Path
    [model, ri, dbPath] = localResolveModelAndRI(options.DatabaseFile, options.Model, options.Ri);
    model = ensureModelFlags(model);

    if strlength(options.OutputH5) == 0
        outDir = fileparts(dbPath);
        if strlength(outDir) == 0, outDir = string(pwd); end
        if options.FrameMode == "physical_pd"
            options.OutputH5 = fullfile(outDir, "database_Vis_expanded_pd.h5");
        else
            options.OutputH5 = fullfile(outDir, "database_Vis_dualframe.h5");
        end
    end

    outDir = fileparts(options.OutputH5);
    if strlength(outDir) > 0 && ~isfolder(outDir)
        mkdir(outDir);
    end
    if options.Overwrite && isfile(options.OutputH5)
        delete(options.OutputH5);
    end

    targetNames = string(model.targetNames(:))';
    if isempty(options.Metrics)
        metrics = targetNames;
    else
        metrics = string(options.Metrics(:))';
        missingM = setdiff(metrics, targetNames);
        if ~isempty(missingM)
            error("predictVisualizationSidecar:UnknownMetric", ...
                "Requested metrics [%s] not in model.targetNames [%s].", ...
                strjoin(missingM, ", "), strjoin(targetNames, ", "));
        end
    end
    [~, metricCols] = ismember(metrics, targetNames);

    %% 2. Resolve Spectral Axis (nm & Raman shift cm^-1)
    lamLNm = options.LambdaLaserNm;
    if ~isempty(options.LambdaNm)
        lambdaNm = double(options.LambdaNm(:)');
    else
        shiftTargets = linspace(options.ShiftRangeCm1(1), options.ShiftRangeCm1(2), options.NumLambda);
        lambdaNm = 1e7 ./ (1e7 / lamLNm - shiftTargets);
    end
    lambdaUm   = lambdaNm(:) * 1e-3;
    ramanShift = (1e7 / lamLNm - 1e7 ./ lambdaNm);
    nL = numel(lambdaUm);

    execEnv = localResolveExecEnv(options.ExecutionEnvironment);
    [nLam, kLam] = evalRefractiveIndex(ri, lambdaUm);

    if options.Verbose
        fprintf("[predictVisualizationSidecar] Mode=%s | Env=%s | N_lam=%d [%.1f, %.1f] nm -> %s\n", ...
            options.FrameMode, execEnv, nL, min(lambdaNm), max(lambdaNm), options.OutputH5);
    end

    infoOut = struct( ...
        "outputH5", options.OutputH5, ...
        "frameMode", options.FrameMode, ...
        "lambdaNm", lambdaNm, ...
        "ramanShiftCm1", ramanShift, ...
        "metrics", metrics, ...
        "groups", struct());

    %% 3. Run Requested Prediction Mode(s)
    if options.FrameMode == "dual_frames" || options.FrameMode == "static_laser"
        grpStatic = localPredictStaticLaserFrame( ...
            model, lambdaUm, lambdaNm, ramanShift, nLam, kLam, lamLNm, ...
            options.ULim, options.PhiLim, options.Nu, options.Nphi, ...
            options.BroadbandWindowCm1, metrics, metricCols, options.OutputH5, ...
            options.StorageType, options.ChunkSize, options.MiniBatchSize, execEnv, options.Verbose);
        infoOut.groups.StaticLaser = grpStatic;
    end

    if options.FrameMode == "dual_frames" || options.FrameMode == "comoving_scattering"
        grpComov = localPredictComovingFrame( ...
            model, lambdaUm, lambdaNm, ramanShift, nLam, kLam, ...
            options.ULim, options.PhiLim, options.Nu, options.Nphi, ...
            metrics, metricCols, options.OutputH5, ...
            options.StorageType, options.ChunkSize, options.MiniBatchSize, execEnv, options.Verbose);
        infoOut.groups.ComovingScattering = grpComov;
    end

    if options.FrameMode == "physical_pd"
        grpPred = localPredictPhysicalPD( ...
            model, lambdaUm, lambdaNm, ramanShift, nLam, kLam, lamLNm, ...
            options.PLimNm, options.DLimNm, options.StepPNm, options.StepDNm, ...
            metrics, metricCols, options.OutputH5, ...
            options.StorageType, options.ChunkSize, options.MiniBatchSize, execEnv, options.Verbose);
        infoOut.groups.Pred = grpPred;
    end

    %% 4. Write Root Provenance Attributes
    h5Char = char(options.OutputH5);
    h5writeatt(h5Char, '/', 'frameMode', char(options.FrameMode));
    h5writeatt(h5Char, '/', 'lambdaLaserNm', double(lamLNm));
    h5writeatt(h5Char, '/', 'numLambda', double(nL));
    h5writeatt(h5Char, '/', 'storageType', char(options.StorageType));
    h5writeatt(h5Char, '/', 'createdAt', char(datetime("now", "Format", "yyyy-MM-dd'T'HH:mm:ss")));
    if isfield(model, "architecture")
        h5writeatt(h5Char, '/', 'modelArchitecture', char(string(model.architecture)));
    end

    infoOut.elapsedSec = toc(tStart);
    if options.Verbose
        d = dir(options.OutputH5);
        fprintf("[predictVisualizationSidecar] Complete in %.2f s (%.2f MB)\n", ...
            infoOut.elapsedSec, d.bytes / 1e6);
    end
end

%% ========================================================================
function grpInfo = localPredictStaticLaserFrame( ...
    model, lambdaUm, lambdaNm, ramanShift, nLam, kLam, lamLNm, ...
    uLim, phiLim, nU, nPhi, broadWin, metrics, metricCols, h5Path, ...
    storageType, chunkSize, miniBatch, execEnv, verbose)

    uVec   = linspace(uLim(1), uLim(2), nU)';
    phiVec = linspace(phiLim(1), phiLim(2), nPhi)';
    [Ug, Phig] = meshgrid(uVec, phiVec); % [nPhi x nU], row=phi, col=u

    Pnm = Ug(:) * lamLNm;
    Dnm = Phig(:) .* Pnm;
    pUm = Pnm * 1e-3;
    rUm = max(0.5 * Dnm * 1e-3, 1e-4);
    nG  = numel(pUm);
    nL  = numel(lambdaUm);

    if verbose
        fprintf("  [StaticLaser] %dx%d (%d geometries) x %d wavelengths = %d queries...\n", ...
            nPhi, nU, nG, nL, nG * nL);
    end

    % Geometry varies fastest, wavelength slowest -> reshape [nG x nL x nT]
    lamStack = repelem(lambdaUm(:), nG, 1);
    nStack   = repelem(nLam(:), nG, 1);
    kStack   = repelem(kLam(:), nG, 1);
    rawFeat  = [repmat(pUm, nL, 1), repmat(rUm, nL, 1), lamStack, nStack, kStack];

    preds = localRunBatchedInference(model, rawFeat, chunkSize, miniBatch, execEnv);
    nT = size(preds, 2);
    Y  = reshape(preds, nG, nL, nT);

    groupPath = "/StaticLaser";
    axisStruct = struct("lambda", lambdaNm(:)', "RamanShift", ramanShift(:)', ...
        "period", Pnm, "radius", 0.5 * Dnm);
    SpectralStorage.writeAxisMetadataH5(h5Path, groupPath, axisStruct);
    localWriteVectorH5(h5Path, groupPath + "/u", uVec);
    localWriteVectorH5(h5Path, groupPath + "/phi", phiVec);
    localWriteVectorH5(h5Path, groupPath + "/D_nm", Dnm);

    h5Char = char(h5Path);
    h5writeatt(h5Char, char(groupPath), 'nU', double(nU));
    h5writeatt(h5Char, char(groupPath), 'nPhi', double(nPhi));
    h5writeatt(h5Char, char(groupPath), 'uLim', double(uLim));
    h5writeatt(h5Char, char(groupPath), 'phiLim', double(phiLim));

    % Broadband integration mask
    broadMask = (ramanShift >= broadWin(1)) & (ramanShift <= broadWin(2));
    broadShift = ramanShift(broadMask);
    canBroad = numel(broadShift) >= 2 && (broadShift(end) > broadShift(1));

    encs = struct();
    for i = 1:numel(metrics)
        mName = metrics(i);
        mat   = double(Y(:, :, metricCols(i)));
        encs.(mName) = SpectralStorage.writeSidecarH5(mat, mName, h5Path, groupPath, storageType);
        if canBroad
            broadVec = trapz(broadShift, mat(:, broadMask), 2) ./ (broadShift(end) - broadShift(1));
            localWriteVectorH5(h5Path, groupPath + "/" + mName + "_broad", broadVec);
        end
    end
    grpInfo = struct("nU", nU, "nPhi", nPhi, "nGeometries", nG, "encodings", encs);
end

function grpInfo = localPredictComovingFrame( ...
    model, lambdaUm, lambdaNm, ramanShift, nLam, kLam, ...
    uLim, phiLim, nU, nPhi, metrics, metricCols, h5Path, ...
    storageType, chunkSize, miniBatch, execEnv, verbose)

    uVec   = linspace(uLim(1), uLim(2), nU)';
    phiVec = linspace(phiLim(1), phiLim(2), nPhi)';
    [Ug, Phig] = meshgrid(uVec, phiVec);
    uFlat   = Ug(:);
    phiFlat = Phig(:);
    nG = numel(uFlat);
    nL = numel(lambdaUm);

    if verbose
        fprintf("  [ComovingScattering] %dx%d (%d grid pts) x %d wavelengths = %d queries...\n", ...
            nPhi, nU, nG, nL, nG * nL);
    end

    % At slice k, P_um = u * lambdaUm(k), r_um = 0.5 * phi * P_um
    lamStack = repelem(lambdaUm(:), nG, 1);
    pUmAll   = repmat(uFlat, nL, 1) .* lamStack;
    rUmAll   = max(0.5 * repmat(phiFlat, nL, 1) .* pUmAll, 1e-4);
    nStack   = repelem(nLam(:), nG, 1);
    kStack   = repelem(kLam(:), nG, 1);
    rawFeat  = [pUmAll, rUmAll, lamStack, nStack, kStack];

    preds = localRunBatchedInference(model, rawFeat, chunkSize, miniBatch, execEnv);
    nT = size(preds, 2);
    Y  = reshape(preds, nG, nL, nT);

    groupPath = "/ComovingScattering";
    axisStruct = struct("lambda", lambdaNm(:)', "RamanShift", ramanShift(:)');
    SpectralStorage.writeAxisMetadataH5(h5Path, groupPath, axisStruct);
    localWriteVectorH5(h5Path, groupPath + "/u", uVec);
    localWriteVectorH5(h5Path, groupPath + "/phi", phiVec);

    h5Char = char(h5Path);
    h5writeatt(h5Char, char(groupPath), 'nU', double(nU));
    h5writeatt(h5Char, char(groupPath), 'nPhi', double(nPhi));
    h5writeatt(h5Char, char(groupPath), 'uLim', double(uLim));
    h5writeatt(h5Char, char(groupPath), 'phiLim', double(phiLim));

    encs = struct();
    for i = 1:numel(metrics)
        mName = metrics(i);
        mat   = double(Y(:, :, metricCols(i)));
        encs.(mName) = SpectralStorage.writeSidecarH5(mat, mName, h5Path, groupPath, storageType);
        avgVec = mean(mat, 2, "omitnan");
        localWriteVectorH5(h5Path, groupPath + "/" + mName + "_spectral_avg", avgVec);
    end
    grpInfo = struct("nU", nU, "nPhi", nPhi, "nGridPts", nG, "encodings", encs);
end

function grpInfo = localPredictPhysicalPD( ...
    model, lambdaUm, lambdaNm, ramanShift, nLam, kLam, lamLNm, ...
    pLimNm, dLimNm, stepPNm, stepDNm, metrics, metricCols, h5Path, ...
    storageType, chunkSize, miniBatch, execEnv, verbose)

    pNm = (pLimNm(1):stepPNm:pLimNm(2))';
    dNm = (dLimNm(1):stepDNm:dLimNm(2))';
    [Pg, Dg] = meshgrid(pNm, dNm);
    valid = Dg <= 0.98 * Pg;
    Pvalid = Pg(valid);
    Dvalid = Dg(valid);
    pUm = Pvalid(:) * 1e-3;
    rUm = 0.5 * Dvalid(:) * 1e-3;
    nG  = numel(pUm);
    nL  = numel(lambdaUm);

    if verbose
        fprintf("  [PhysicalPD] %d valid (P,D) geometries x %d wavelengths = %d queries...\n", ...
            nG, nL, nG * nL);
    end

    lamStack = repelem(lambdaUm(:), nG, 1);
    rawFeat  = [repmat(pUm, nL, 1), repmat(rUm, nL, 1), lamStack, ...
                repelem(nLam(:), nG, 1), repelem(kLam(:), nG, 1)];
    preds = localRunBatchedInference(model, rawFeat, chunkSize, miniBatch, execEnv);
    nT = size(preds, 2);
    Y  = reshape(preds, nG, nL, nT);

    groupPath = "/Pred";
    axisStruct = struct("lambda", lambdaNm(:)', "RamanShift", ramanShift(:)', ...
        "period", Pvalid(:), "radius", 0.5 * Dvalid(:));
    SpectralStorage.writeAxisMetadataH5(h5Path, groupPath, axisStruct);
    h5writeatt(char(h5Path), char(groupPath), 'lambdaLaserNm', double(lamLNm));

    encs = struct();
    for i = 1:numel(metrics)
        mName = metrics(i);
        mat   = double(Y(:, :, metricCols(i)));
        encs.(mName) = SpectralStorage.writeSidecarH5(mat, mName, h5Path, groupPath, storageType);
    end
    grpInfo = struct("nGeometries", nG, "encodings", encs);
end

function preds = localRunBatchedInference(model, rawFeat, chunkSize, miniBatch, execEnv)
    numRows = size(rawFeat, 1);
    nT      = numel(model.targetNames);
    preds   = zeros(numRows, nT);
    chunk   = max(1, round(chunkSize));
    mb      = min(max(1, round(miniBatch)), chunk);

    for s = 1:chunk:numRows
        e  = min(s + chunk - 1, numRows);
        Xn = normalizeModelFeatures(rawFeat(s:e, :), model);
        bs = min(mb, size(Xn, 1));
        Z  = minibatchpredict(model.net, single(Xn), ...
            MiniBatchSize=bs, ExecutionEnvironment=execEnv);
        preds(s:e, :) = model.denormalize(double(gather(Z)));
    end
end

function [model, ri, dbPath] = localResolveModelAndRI(dbFile, modelIn, riIn)
    dbPath = dbFile;
    if strlength(dbPath) == 0 && (isempty(modelIn) || isempty(riIn))
        thisDir = string(fileparts(mfilename("fullpath")));
        assteroidDir = fileparts(fileparts(thisDir));
        wpRoot = fileparts(fileparts(assteroidDir));
        cand = fullfile(wpRoot, "Database", "database.mat");
        if isfile(cand)
            dbPath = cand;
        end
    end

    S = [];
    if isempty(modelIn) || isempty(riIn)
        if ~isfile(dbPath)
            error("predictVisualizationSidecar:MissingDatabase", ...
                "DatabaseFile not found and Model/Ri not provided: %s", dbPath);
        end
        tmp = load(dbPath, "db");
        S = tmp.db;
    end

    if isempty(modelIn)
        model = S.Model;
    else
        model = modelIn;
    end
    if isstruct(model) && ~isfield(model, "net") && isfield(model, "Model")
        model = model.Model;
    end

    if isempty(riIn)
        ri = S.RI;
    else
        ri = riIn;
    end
end

function execEnv = localResolveExecEnv(req)
    execEnv = req;
    if execEnv == "auto"
        try
            if canUseGPU() && gpuDeviceCount() > 0
                execEnv = "gpu";
            else
                execEnv = "cpu";
            end
        catch
            execEnv = "cpu";
        end
    end
end

function localWriteVectorH5(h5Path, dsPath, arr)
    h5Char = char(h5Path);
    dsChar = char(dsPath);
    idxSlash = find(dsChar == '/', 1, 'last');
    groupChar = dsChar(1:max(1, idxSlash - 1));
    SpectralStorage.ensureH5GroupAndReplace(h5Char, groupChar, dsChar);
    h5create(h5Char, dsChar, size(arr), 'Datatype', 'double');
    h5write(h5Char, dsChar, double(arr));
end
