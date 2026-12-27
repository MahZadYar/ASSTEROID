classdef TrainingController < handle
% TRAININGCONTROLLER Controller for Stage 3 DNN Surrogate Model Training.
%
%   Coordinates training parameter collection, dataset preparation,
%   surrogate network training execution, training diagnostic plots,
%   and model persistence back into the AssteroidSession state store.
%
%   See also: AssteroidSession, DatabaseController, OptimizeController, runTrainingWorkflow

    properties (SetAccess = private)
        session (1,1) AssteroidSession
        fig           = []
        htmlComponent = []
        visPanel      = []
    end

    properties (SetAccess = private)
        % Background (process-worker) training state
        asyncActive (1,1) logical = false
        trainFuture   = []
        trainQueue    = []
        trainState    = struct()
    end

    methods
        function obj = TrainingController(session, fig, htmlComponent, visPanel)
        % TRAININGCONTROLLER Construct controller attached to session and UI.
            arguments
                session     (1,1) AssteroidSession
                fig               = []
                htmlComponent     = []
                visPanel          = []
            end
            obj.session = session;
            obj.fig = fig;
            obj.htmlComponent = htmlComponent;
            obj.visPanel = visPanel;
        end

        function handleEvent(obj, eventName, eventData)
        % HANDLEEVENT Dispatch event received from training_tab.html.
            if nargin < 3, eventData = struct(); end

            fig_ = obj.fig;

            try
                switch eventName
                    case "RunTraining"
                        obj.runTrainingPipeline(eventData);
                    case {"StopTraining", "StopProcess"}
                        obj.stopTraining();
                    case {"RefreshDbState", "ClientReady"}
                        if ~isempty(fig_) && isvalid(fig_) && isfield(fig_.UserData, "app") ...
                                && isfield(fig_.UserData.app, "broadcastDbStatus")
                            fig_.UserData.app.broadcastDbStatus();
                        else
                            obj.sendToHTML("DbStatus", obj.session.getStatusStruct());
                        end
                        db_ = obj.getDb();
                        if isfield(db_, "Model") && isstruct(db_.Model) && isfield(db_.Model, "PerformanceReport") ...
                                && isstruct(db_.Model.PerformanceReport)
                            obj.sendPerformanceReport(db_.Model.PerformanceReport);
                            vp_ = obj.visPanel;
                            if ~isempty(vp_) && isvalid(vp_)
                                try
                                    delete(allchild(vp_));
                                    visualizePerformanceReport(db_.Model.PerformanceReport, Parent=vp_);
                                catch
                                end
                            end
                        end
                    case "SaveDatabaseRequest"
                        if ~isempty(fig_) && isvalid(fig_)
                            if isfield(fig_.UserData, "app") && isfield(fig_.UserData.app, "saveDbFile")
                                fig_.UserData.app.saveDbFile();
                            else
                                obj.session.saveDatabase();
                            end
                            if isfield(fig_.UserData, "app") && isfield(fig_.UserData.app, "broadcastDbStatus")
                                fig_.UserData.app.broadcastDbStatus();
                            end
                        else
                            obj.session.saveDatabase();
                        end
                        obj.sendToHTML("SaveComplete", "Database saved.");
                    case "BrowseCheckpointFile"
                        obj.browseCheckpointFile(eventData);
                    case "BrowseCheckpointDir"
                        obj.browseCheckpointDir(eventData);
                    case "FindLatestCheckpoint"
                        workDir = obj.session.workDir;
                        res = obj.findLatestCheckpointFile(workDir);
                        obj.sendToHTML("LatestCheckpointFound", res);
                    case {"EvaluateModelPerformance", "evaluateModelPerformance"}
                        obj.evaluateModelPerformance(eventData);
                    otherwise
                        fprintf("[TrainingController] Unknown event: %s\n", eventName);
                end
            catch ME
                if obj.isStopRequested() || strcmp(ME.identifier, "Process:Terminated")
                    obj.notifyStopped("Training terminated by user.");
                else
                    fprintf("[TrainingController] Error: %s\n%s\n", ME.message, getReport(ME));
                    obj.sendToHTML("TrainError", ME.message);
                end
            end
        end

        function runTrainingPipeline(obj, d)
        % RUNTRAININGPIPELINE Execute DNN training workflow.
            if obj.isProcessRunning()
                obj.sendToHTML("TrainError", ...
                    "A process is already running. Please wait for it to finish or click Stop.");
                return;
            end

            progressDisplayMode = obj.safeStr(d, "progressDisplayMode", "app-panel");
            useAppProgressPanel = strcmpi(progressDisplayMode, "app-panel");

            if useAppProgressPanel
                rep = obj.makeReporter();
                obj.sendToHTML("Progress", struct( ...
                    "message", "Progress display: App Right Panel (MATLAB monitor disabled)", ...
                    "fraction", 0));
            else
                rep = ProgressReporter.console();
                rep.StopCheckFcn = @() obj.isStopRequested();
                obj.sendToHTML("Progress", struct( ...
                    "message", "Progress display: MATLAB Default Monitor", ...
                    "fraction", 0));
            end

            obj.setRunning(true);
            % Released on exit unless training was handed to a background worker
            % (the worker completion callback releases it in that case).
            cObj = onCleanup(@() obj.releaseRunningUnlessAsync()); %#ok<NASGU>

            workDir = obj.session.workDir;

            % Resolve raw simulation files from session database
            rawFiles = obj.resolveSimDataFiles();
            if isempty(rawFiles)
                obj.sendToHTML("TrainError", ...
                    "No simulation data loaded. Load data in the Database tab.");
                return;
            end

            [metricsList, metricsErr] = resolveRequestedTrainMetrics(d, obj.getDb());
            if strlength(metricsErr) > 0
                obj.sendToHTML("TrainError", metricsErr);
                return;
            end

            % Architecture + layer sizes (gs_tensor default; legacy resnet /
            % tensor_resnet remain selectable). Shared with assteroid_app.
            networkConfig = networkConfigFromUI(d);

            targetLossWeights = parseNumberList(obj.safeStr(d, "targetLossWeights", ""), []);
            extraTrainingOptions = parseNameValuePairs(obj.safeStr(d, "extraTrainingOptions", ""));

            riFile = obj.resolveRiFile();

            continueTraining = obj.safeBool(d, "continueTraining", false);
            pretrainedSource = obj.safeStr(d, "pretrainedSource", "db");
            customPretrainedFile = strtrim(obj.safeStr(d, "customPretrainedFile", ""));

            if continueTraining
                if (pretrainedSource == "file" || customPretrainedFile ~= "") && isfile(customPretrainedFile)
                    preTrainedModelFile = string(customPretrainedFile);
                else
                    preTrainedModelFile = obj.resolvePretrainedModel();
                end
                if preTrainedModelFile == "" || ~isfile(preTrainedModelFile)
                    obj.sendToHTML("TrainError", ...
                        "Continue Training is enabled, but no valid pretrained model or checkpoint file was found. Please browse for a valid .mat file or uncheck 'Continue Training'.");
                    return;
                end
            else
                preTrainedModelFile = "";
            end

            defaultModelFile = fullfile(tempdir, "sers_dnn_model.mat");
            if obj.safeBool(d, "saveArtifacts", true) && ~isempty(rawFiles)
                [~, baseName, ~] = fileparts(rawFiles(1));
                defaultModelFile = fullfile(workDir, baseName + "_model.mat");
            end

            plotsMode = obj.safeStr(d, "plots", "none");
            if useAppProgressPanel, plotsMode = "none"; end

            featureSchema = obj.safeStr(d, "featureSchema", "v4_ray");
            if networkConfig.architecture == "ray_tensor" && featureSchema ~= "v4_ray"
                obj.sendToHTML("Log", struct("text", "Info: ray_tensor selected — automatically upgrading FeatureSchema to v4_ray.", "level", "info"));
                featureSchema = "v4_ray";
            end
            splitMode     = obj.safeStr(d, "splitMode", "geometry");
            incVertGap    = obj.safeBool(d, "includeVerticalGap", false) && featureSchema == "v2_physics";
            gapHeightUm   = obj.safeNum(d, "gapHeightUm", 0.005);

            includeOptimaSim = obj.safeBool(d, "includeOptimaSim", false);
            optimaSimSplit   = obj.safeStr(d, "optimaSimSplit", "stratified");
            optimaSimData    = struct();
            if includeOptimaSim
                db_ = obj.getDb();
                if isfield(db_, "Optima") && isstruct(db_.Optima) ...
                        && isfield(db_.Optima, "Sim") && isstruct(db_.Optima.Sim) ...
                        && structRowCount(db_.Optima.Sim) > 0
                    optimaSimData = db_.Optima.Sim;
                else
                    obj.sendToHTML("TrainError", ...
                        "Include db.Optima.Sim is checked, but db.Optima.Sim is empty. Import the optima FEM sweep in Stage 1 first.");
                    return;
                end
            end

            defaultCpPath = fullfile(workDir, "DNNCheckpoints");
            cpPath = obj.safeStr(d, "checkpointPath", "");
            if cpPath == "" || cpPath == "DNNCheckpoints"
                cpPath = defaultCpPath;
            end
            if ~isfolder(cpPath)
                try mkdir(cpPath); catch; end
            end

            cfg = trainingConfig( ...
                WorkDir             = workDir, ...
                DatabaseFile        = "", ...
                RawDataFiles        = rawFiles(:)', ...
                RICsvFile           = riFile, ...
                OutputModelFile     = defaultModelFile, ...
                PreTrainedModelFile = preTrainedModelFile, ...
                ContinueTraining    = continueTraining, ...
                RatioLimit          = [obj.safeNum(d,"ratioLimitMin",0), obj.safeNum(d,"ratioLimitMax",0.49)], ...
                MetricsToTrain      = metricsList, ...
                MaxEpochs           = obj.safeNum(d, "maxEpochs", 2150), ...
                MiniBatchSize       = obj.safeNum(d, "miniBatchSize", 1024), ...
                LearningRate        = obj.safeNum(d, "learningRate", 1e-3), ...
                Verbose             = obj.safeBool(d, "verbose", true), ...
                Holdout             = obj.safeNum(d, "holdout", 0.2), ...
                ValSplit            = obj.safeNum(d, "valSplit", 0.5), ...
                FeatureSchema       = featureSchema, ...
                SplitMode           = splitMode, ...
                IncludeOptimaSim    = includeOptimaSim, ...
                OptimaSimSplit      = optimaSimSplit, ...
                OptimaSimData       = optimaSimData, ...
                IncludeVerticalGap  = incVertGap, ...
                GapHeightUm         = gapHeightUm, ...
                SaveArtifacts       = obj.safeBool(d, "saveArtifacts", true), ...
                FeatureLogTransform = obj.safeBool(d, "featureLogTransform", true), ...
                IncludeRatios       = obj.safeBool(d, "includeRatios", featureSchema == "v1_legacy"), ...
                TargetLogTransform  = obj.safeBool(d, "targetLogTransform", true), ...
                Optimizer           = obj.safeStr(d, "optimizer", "adam"), ...
                LossFunction        = obj.safeStr(d, "lossFunction", "mse"), ...
                SampleWeighting     = obj.safeStr(d, "sampleWeighting", "none"), ...
                LearnRateSchedule   = obj.safeStr(d, "learnRateSchedule", "piecewise"), ...
                LearnRateDropFactor = obj.safeNum(d, "learnRateDropFactor", 0.85), ...
                LearnRateDropPeriod = obj.safeNum(d, "learnRateDropPeriod", 50), ...
                GradientThreshold   = obj.safeNum(d, "gradientThreshold", 1.0), ...
                GradientThresholdMethod = obj.safeStr(d, "gradientThresholdMethod", "l2norm"), ...
                L2Regularization    = obj.safeNum(d, "l2Regularization", 0.0001), ...
                Momentum                = obj.safeNum(d, "momentum", 0.9), ...
                GradientDecayFactor      = obj.safeNum(d, "gradientDecayFactor", 0.9), ...
                SquaredGradientDecayFactor = obj.safeNum(d, "squaredGradientDecayFactor", 0.999), ...
                Epsilon                 = obj.safeNum(d, "epsilon", 1e-8), ...
                Shuffle                 = obj.safeStr(d, "shuffle", "every-epoch"), ...
                ValidationFrequency     = obj.safeNum(d, "validationFrequency", NaN), ...
                ValidationPatience      = obj.safeNum(d, "validationPatience", NaN), ...
                VerboseFrequency        = obj.safeNum(d, "verboseFrequency", NaN), ...
                Plots                   = plotsMode, ...
                ObjectiveMetricName     = obj.safeStr(d, "objectiveMetricName", "loss"), ...
                OutputNetwork           = obj.safeStr(d, "outputNetwork", "auto"), ...
                ExecutionEnvironment    = obj.safeStr(d, "executionEnvironment", "auto"), ...
                PreprocessingEnvironment = obj.safeStr(d, "preprocessingEnvironment", "serial"), ...
                Acceleration            = obj.safeStr(d, "acceleration", "auto"), ...
                CheckpointPath          = cpPath, ...
                CheckpointFrequency     = obj.safeNum(d, "checkpointFrequency", NaN), ...
                CheckpointFrequencyUnit = obj.safeStr(d, "checkpointFrequencyUnit", "epoch"), ...
                ResetInputNormalization = obj.safeBool(d, "resetInputNormalization", true), ...
                BatchNormalizationStatistics = obj.safeStr(d, "batchNormalizationStatistics", "auto"), ...
                SequenceLength          = obj.safeStr(d, "sequenceLength", "longest"), ...
                SequencePaddingDirection = obj.safeStr(d, "sequencePaddingDirection", "right"), ...
                SequencePaddingValue    = obj.safeNum(d, "sequencePaddingValue", 0), ...
                InputDataFormats        = obj.safeStr(d, "inputDataFormats", "auto"), ...
                TargetDataFormats       = obj.safeStr(d, "targetDataFormats", "auto"), ...
                CategoricalInputEncoding = obj.safeStr(d, "categoricalInputEncoding", "integer"), ...
                CategoricalTargetEncoding = obj.safeStr(d, "categoricalTargetEncoding", "auto"), ...
                ExtraTrainingOptions    = extraTrainingOptions, ...
                NetworkConfig       = networkConfig, ...
                TargetLossWeights   = targetLossWeights);

            cfg.stopTrainingFcn = @() obj.isStopRequested();

            % Setup real-time Log-Log Loss vs Iteration plot in right panel (visPanel)
            vp = obj.visPanel;
            if (isempty(vp) || ~isvalid(vp)) && ~isempty(obj.fig) && isvalid(obj.fig) ...
                    && isfield(obj.fig.UserData, "handles") && isfield(obj.fig.UserData.handles, "trainingVisPanel")
                vp = obj.fig.UserData.handles.trainingVisPanel;
            end
            hasVisPanel = ~isempty(vp) && isvalid(vp);
            trainAx = [];
            hTrainLoss = [];
            hValLoss = [];
            lastIterLogged = 0;
            lastLossLogged = NaN;

            if hasVisPanel
                try
                    delete(allchild(vp));
                    trainAx = uiaxes(vp);
                    trainAx.Units = "normalized";
                    trainAx.Position = [0.10, 0.12, 0.86, 0.80];
                    trainAx.XScale = "log";
                    trainAx.YScale = "log";
                    trainAx.XGrid = "on";
                    trainAx.YGrid = "on";
                    trainAx.Color = [12, 16, 32]/255;          % ASSTEROID deep dark background (#0c1020)
                    trainAx.GridColor = [35, 50, 86]/255;      % Slate navy grid (#233256)
                    trainAx.GridAlpha = 0.5;
                    trainAx.XColor = [160, 178, 214]/255;      % Slate text (#a0b2d6)
                    trainAx.YColor = [160, 178, 214]/255;
                    title(trainAx, "Surrogate DNN Training Loss & Validation vs. Iteration (Log-Log Scale)", ...
                        "Color", [248, 248, 248]/255, "FontSize", 12, "FontWeight", "bold");
                    xlabel(trainAx, "Iteration (log scale)", ...
                        "Color", [248, 248, 248]/255, "FontSize", 11, "FontWeight", "bold");
                    ylabel(trainAx, "Loss (log scale)", ...
                        "Color", [248, 248, 248]/255, "FontSize", 11, "FontWeight", "bold");

                    hTrainLoss = animatedline(trainAx, ...
                        "Color", [72, 178, 172]/255, ...       % ASSTEROID Teal (#48b2ac)
                        "LineWidth", 0.5, ...                  % Minimum line thickness
                        "LineStyle", "-", ...
                        "DisplayName", "Training Loss");
                    hValLoss = animatedline(trainAx, ...
                        "Color", [235, 179, 79]/255, ...       % ASSTEROID Gold (#ebb34f)
                        "LineWidth", 1.5, ...
                        "LineStyle", "-", ...                  % Solid line
                        "Marker", "none", ...                  % No point data
                        "DisplayName", "Validation Loss");

                    legend(trainAx, [hTrainLoss, hValLoss], ...
                        "TextColor", [248, 248, 248]/255, ...
                        "Color", [19, 26, 51]/255, ...         % ASSTEROID tertiary bg (#131a33)
                        "EdgeColor", [35, 50, 86]/255, ...     % ASSTEROID border (#233256)
                        "Location", "northeast");
                    applyAssteroidPlotStyle(trainAx, Theme="dark", ApplyColors=false);
                    drawnow;
                catch ME_ax
                    fprintf("[TrainingController] Error initializing live training axes: %s\n", ME_ax.message);
                end
            end

            maxEpochsVal = obj.safeNum(d, "maxEpochs", 200);
            totalItersLocked = NaN;

            % Preferred path: run trainnet in a separate MATLAB process so the GUI
            % thread is never blocked (and never sits inside drawnow) during training.
            execMode = lower(obj.safeStr(d, "executionMode", "worker"));
            if useAppProgressPanel && execMode ~= "in-process" && obj.canUseProcessWorker()
                try
                    obj.startWorkerTraining(cfg, cpPath, trainAx, hTrainLoss, hValLoss, maxEpochsVal);
                    return;
                catch ME_pool
                    obj.asyncActive = false;
                    obj.sendToHTML("Progress", struct("message", ...
                        "Background worker unavailable (" + string(ME_pool.message) + ...
                        "). Falling back to in-process training.", "fraction", 0));
                end
            end

            % Buffers for batching plot additions and UI updates once per epoch
            trainIterBuf = [];
            trainLossBuf = [];
            valIterBuf   = [];
            valLossBuf   = [];
            lastPlottedEpoch = 0;

            cfg.iterationCallback = @(info) onIterProgress(info);

            function onIterProgress(info)
                if ~isstruct(info) || ~isfield(info, "State")
                    return;
                end

                % Set and lock X-axis limits to [1 totalIterations] so it doesn't rescale
                if isfield(info, "TotalIterations") && isfinite(double(info.TotalIterations)) && double(info.TotalIterations) >= 1
                    totIters = max(2, double(info.TotalIterations));
                    if isnan(totalItersLocked) || totalItersLocked ~= totIters
                        totalItersLocked = totIters;
                        if ~isempty(trainAx) && isvalid(trainAx)
                            try
                                trainAx.XLim = [1, totIters];
                                trainAx.XLimMode = "manual";
                            catch
                            end
                        end
                    end
                end

                if strcmpi(string(info.State), "start")
                    return;
                end
                if ~strcmpi(string(info.State), "iteration")
                    return;
                end

                curIter = double(info.Iteration);
                curEpoch = double(info.Epoch);
                curLoss = NaN;
                if isfield(info, "TrainingLoss") && ~isempty(info.TrainingLoss)
                    tLossDbl = double(info.TrainingLoss);
                    if isscalar(tLossDbl) && isfinite(tLossDbl)
                        curLoss = tLossDbl;
                    elseif ~isempty(tLossDbl)
                        curLoss = mean(tLossDbl(isfinite(tLossDbl)), 'all');
                    end
                elseif isfield(info, "Loss") && ~isempty(info.Loss)
                    tLossDbl = double(info.Loss);
                    if isscalar(tLossDbl) && isfinite(tLossDbl)
                        curLoss = tLossDbl;
                    elseif ~isempty(tLossDbl)
                        curLoss = mean(tLossDbl(isfinite(tLossDbl)), 'all');
                    end
                end

                curValLoss = NaN;
                if isfield(info, "ValidationLoss") && ~isempty(info.ValidationLoss)
                    vLossDbl = double(info.ValidationLoss);
                    if isscalar(vLossDbl) && isfinite(vLossDbl)
                        curValLoss = vLossDbl;
                    elseif ~isempty(vLossDbl)
                        curValLoss = mean(vLossDbl(isfinite(vLossDbl)), 'all');
                    end
                end

                curLr = NaN;
                if isfield(info, "LearnRate") && ~isempty(info.LearnRate)
                    curLr = double(info.LearnRate);
                elseif isfield(info, "BaseLearnRate") && ~isempty(info.BaseLearnRate)
                    curLr = double(info.BaseLearnRate);
                end

                if isfinite(curIter) && curIter >= 1
                    lastIterLogged = curIter;
                    % Accumulate all iteration data into buffers (preserving full iteration curve)
                    if isfinite(curLoss) && curLoss > 0
                        trainIterBuf(end+1) = curIter; %#ok<AGROW>
                        trainLossBuf(end+1) = curLoss; %#ok<AGROW>
                    end
                    if isfinite(curValLoss) && curValLoss > 0
                        valIterBuf(end+1) = curIter; %#ok<AGROW>
                        valLossBuf(end+1) = curValLoss; %#ok<AGROW>
                    end
                end
                if isfinite(curLoss)
                    lastLossLogged = curLoss;
                end

                % Trigger graph and UI updates strictly once per epoch (or on initial/final iteration)
                isEpochTransition = (curEpoch > lastPlottedEpoch && curEpoch > 1);
                isFirstIteration  = (curIter == 1);
                isFinalIteration  = (~isnan(totalItersLocked) && curIter >= totalItersLocked);

                if isEpochTransition || isFirstIteration || isFinalIteration
                    flushEpochPlotAndUi(curEpoch, curIter, curLoss, curValLoss, curLr);
                end
            end

            function flushEpochPlotAndUi(epVal, itVal, lossVal, valLossVal, lrVal)
                if ~isempty(trainAx) && isvalid(trainAx)
                    try
                        if ~isempty(trainIterBuf)
                            addpoints(hTrainLoss, trainIterBuf, trainLossBuf);
                            trainIterBuf = [];
                            trainLossBuf = [];
                        end
                        if ~isempty(valIterBuf)
                            addpoints(hValLoss, valIterBuf, valLossBuf);
                            valIterBuf = [];
                            valLossBuf = [];
                        end

                        subText = sprintf("Epoch %d / %d | Iteration %d | Train Loss: %.4e", ...
                            epVal, maxEpochsVal, itVal, lossVal);
                        if isfinite(valLossVal) && valLossVal > 0
                            subText = subText + sprintf(" | Val Loss: %.4e", valLossVal);
                        end
                        if isfinite(lrVal)
                            subText = subText + sprintf(" | LR: %.1e", lrVal);
                        end
                        subtitle(trainAx, subText, "Color", [167, 187, 249]/255, "FontName", "Fira Sans", "FontSize", 9.5);
                        drawnow limitrate;
                    catch
                    end
                end

                % Send epoch progress and metrics to HTML UI
                frac = min(1.0, epVal / max(1, maxEpochsVal));
                progStruct = struct( ...
                    "fraction", frac, ...
                    "epoch", epVal, ...
                    "maxEpochs", maxEpochsVal, ...
                    "iteration", itVal, ...
                    "loss", lossVal, ...
                    "valLoss", valLossVal, ...
                    "message", sprintf("Epoch %d/%d (Iter %d) - Loss: %.4e", epVal, maxEpochsVal, itVal, lossVal));
                if isfinite(lrVal)
                    progStruct.lr = lrVal;
                end
                obj.sendToHTML("Progress", progStruct);
                lastPlottedEpoch = epVal;
            end

            results = runTrainingWorkflow(cfg, rep);

            % Persist the trained model FIRST, before any graphics work, so that a
            % stalled renderer can never cost the training result.
            obj.applyTrainingResults(results, cfg);

            % Flush remaining buffered points. No drawnow here: graphics are
            % flushed automatically when this callback returns to the event loop.
            if ~isempty(trainAx) && isvalid(trainAx)
                try
                    if ~isempty(trainIterBuf), addpoints(hTrainLoss, trainIterBuf, trainLossBuf); end
                    if ~isempty(valIterBuf),   addpoints(hValLoss, valIterBuf, valLossBuf);       end
                catch
                end
            end

            obj.finalizeTrainingUi(results, trainAx, lastIterLogged, lastLossLogged, obj.isStopRequested());
        end

        % ==================================================================
        %  Shared post-training steps (in-process and worker paths)
        % ==================================================================
        function applyTrainingResults(obj, results, cfg)
        % APPLYTRAININGRESULTS Merge trained model/RI into the live database and save.
        %   Only db.Model and db.RI are mutated; every other branch is preserved.
            db = obj.getDb();
            if ~isstruct(db)
                db = struct();
            end

            if isfield(results, "dbModel") && isstruct(results.dbModel) && ~isempty(fieldnames(results.dbModel))
                db.Model = results.dbModel;
            elseif isfield(results, "model") && isstruct(results.model)
                if ~isfield(db, "Model") || ~isstruct(db.Model)
                    db.Model = struct();
                end
                if isfield(results.model, "net")
                    db.Model.Net = results.model.net;
                end
                if isfield(results.model, "targetNames")
                    db.Model.TargetNames = cellstr(results.model.targetNames);
                end
                if isfield(cfg, "outputModelFile") && isfile(string(cfg.outputModelFile))
                    db.Model.NetFile = string(cfg.outputModelFile);
                end
            end
            if isfield(results, "model") && isstruct(results.model)
                db.Model.Model = results.model;
                obj.session.model = results.model;
                obj.session.modelLoaded = true;
            end

            hasRi = isfield(results, "ri") && isstruct(results.ri) && isfield(results.ri, "nFunc");
            if hasRi
                obj.session.ri = results.ri;
                obj.session.riLoaded = true;
                if ~isfield(db, "RI") || ~isstruct(db.RI)
                    db.RI = struct();
                end
                db.RI.lambda = results.ri.lambda(:);
                db.RI.n      = results.ri.n(:);
                db.RI.k      = results.ri.k(:);
                db.RI.nFunc  = results.ri.nFunc;
                db.RI.kFunc  = results.ri.kFunc;
            end

            obj.session.db = db;

            if ~isempty(obj.fig) && isvalid(obj.fig)
                obj.fig.UserData.db = db;
                if isfield(obj.fig.UserData, "visExport")
                    ve = obj.fig.UserData.visExport;
                    ve.model = obj.session.model;
                    ve.modelLoaded = true;
                    if hasRi
                        ve.ri = results.ri;
                    end
                    obj.fig.UserData.visExport = ve;
                end
                app = struct();
                if isfield(obj.fig.UserData, "app"), app = obj.fig.UserData.app; end
                if isfield(app, "markDbDirty")
                    try app.markDbDirty(); catch; end
                else
                    obj.fig.UserData.dbDirty = true;
                end
                if isfield(app, "saveDbFile")
                    try
                        app.saveDbFile();
                    catch ME_save
                        fprintf("[TrainingController] Database save after training failed: %s\n", ME_save.message);
                        obj.sendToHTML("Progress", struct("message", ...
                            "Model is in memory but the database could not be saved automatically (" + ...
                            string(ME_save.message) + "). Use Save DB.", "fraction", 1));
                    end
                end
                if isfield(app, "broadcastDbStatus")
                    try app.broadcastDbStatus(); catch; end
                end
            else
                obj.session.dbDirty = true;
                try obj.session.saveDatabase(); catch; end
            end
        end

        function finalizeTrainingUi(obj, results, trainAx, lastIter, lastLoss, stopped)
        % FINALIZETRAININGUI Final plot annotations and completion notifications.
            if ~isempty(trainAx) && isvalid(trainAx)
                try
                    if stopped
                        title(trainAx, sprintf("Training Stopped Early at Iteration %d (Loss: %.4e) — Model Saved", ...
                            round(lastIter), lastLoss), ...
                            "Color", [235, 179, 79]/255, "FontName", "Fira Sans", "FontSize", 12, "FontWeight", "bold");
                        subtitle(trainAx, "Model saved to disk and database. Click 'Evaluate DB Model' to inspect Three-Tier generalization.", ...
                            "Color", [167, 187, 249]/255, "FontName", "Fira Sans", "FontSize", 9.5);
                    else
                        title(trainAx, sprintf("Training Complete — Final Loss: %.4e (%d Iterations)", ...
                            lastLoss, round(lastIter)), ...
                            "Color", [72, 178, 172]/255, "FontName", "Fira Sans", "FontSize", 12, "FontWeight", "bold");
                        subtitle(trainAx, "Model saved to disk and database. Click 'Evaluate DB Model' to compute and display full Three-Tier Generalization metrics", ...
                            "Color", [167, 187, 249]/255, "FontName", "Fira Sans", "FontSize", 9.5);
                    end
                catch
                end
            end

            % Dispatch three-tier performance report to UI if available
            if isfield(results, "performanceReport") && isstruct(results.performanceReport) ...
                    && ~isempty(fieldnames(results.performanceReport))
                obj.sendPerformanceReport(results.performanceReport);
            elseif isfield(obj.session.db, "Model") && isfield(obj.session.db.Model, "PerformanceReport") ...
                    && isstruct(obj.session.db.Model.PerformanceReport)
                obj.sendPerformanceReport(obj.session.db.Model.PerformanceReport);
            end

            elapsedTotal = NaN;
            if isfield(results, "elapsedTotal"), elapsedTotal = results.elapsedTotal; end
            if stopped
                obj.notifyStopped(sprintf("Training stopped early by user at iteration %d (loss: %.4e). Model saved to disk and database.", ...
                    round(lastIter), lastLoss));
            else
                obj.sendToHTML("TrainComplete", sprintf("Training complete in %.1f s. Model saved to disk and database.", elapsedTotal));
            end
        end

        % ==================================================================
        %  Background (process-worker) training
        % ==================================================================
        function tf = canUseProcessWorker(~)
        % CANUSEPROCESSWORKER True when a local process pool can host training.
            try
                tf = license("test", "Distrib_Computing_Toolbox") == 1 ...
                    && exist("parfeval", "file") > 0;
                if tf
                    p = gcp("nocreate");
                    if ~isempty(p) && ~isa(p, "parallel.ProcessPool")
                        tf = false;   % a thread/cluster pool is active; do not replace it
                    end
                end
            catch
                tf = false;
            end
        end

        function startWorkerTraining(obj, cfg, cpPath, trainAx, hTrainLoss, hValLoss, maxEpochsVal)
        % STARTWORKERTRAINING Submit runTrainingWorker to a process worker and return.
            pool = gcp("nocreate");
            if isempty(pool)
                obj.sendToHTML("Progress", struct("message", ...
                    "Starting background training worker (one-time, ~20-40 s)...", "fraction", 0));
                pool = parpool("Processes", 1, "IdleTimeout", 120);
            end

            % Worker-safe config: strip closures that reference the GUI.
            cfgW = cfg;
            for fName = ["stopTrainingFcn", "iterationCallback"]
                if isfield(cfgW, fName), cfgW = rmfield(cfgW, fName); end
            end
            cfgW.plots = "none";

            stamp = string(datetime("now", "Format", "yyyyMMdd_HHmmssSSS"));
            stopFile = string(fullfile(tempdir, "assteroid_train_stop_" + stamp + ".flag"));
            if isfile(stopFile), delete(stopFile); end
            if strlength(string(cpPath)) == 0
                cpPath = fullfile(obj.session.workDir, "DNNCheckpoints");
            end
            resultFile = string(fullfile(cpPath, "last_training_result.mat"));

            q = parallel.pool.DataQueue;
            afterEach(q, @(m) obj.onWorkerMessage(m));

            obj.trainState = struct( ...
                "cfg", cfg, "stopFile", stopFile, "resultFile", resultFile, ...
                "trainAx", trainAx, "hTrainLoss", hTrainLoss, "hValLoss", hValLoss, ...
                "maxEpochs", maxEpochsVal, "totalIters", NaN, ...
                "lastIter", 0, "lastLoss", NaN, "stopSignalled", false);
            obj.trainQueue = q;
            obj.trainFuture = parfeval(pool, @runTrainingWorker, 1, cfgW, q, stopFile, resultFile, 1.0);
            afterAll(obj.trainFuture, @(f) obj.onWorkerFinished(f), 0, "PassFuture", true);
            obj.asyncActive = true;

            obj.sendToHTML("Progress", struct("message", ...
                "Training is running in a background MATLAB worker — the app stays responsive.", ...
                "fraction", 0));
        end

        function onWorkerMessage(obj, m)
        % ONWORKERMESSAGE DataQueue callback (client main thread, event-loop idle).
        %   Never calls drawnow; graphics flush when the callback returns.
            if ~obj.asyncActive || ~isstruct(m) || ~isfield(m, "kind")
                return;
            end
            try
                obj.forwardStopIfRequested();
                switch string(m.kind)
                    case "report"
                        obj.sendToHTML("Progress", m.data);
                    case "start"
                        obj.lockIterAxis(m.totalIterations);
                    case "iter"
                        obj.lockIterAxis(m.totalIterations);
                        st = obj.trainState;
                        ax = st.trainAx;
                        if ~isempty(ax) && isvalid(ax)
                            if ~isempty(m.iter),    addpoints(st.hTrainLoss, m.iter, m.loss);       end
                            if ~isempty(m.valIter), addpoints(st.hValLoss, m.valIter, m.valLoss);   end
                            subText = sprintf("Epoch %d / %d | Iteration %d | Train Loss: %.4e", ...
                                m.epoch, st.maxEpochs, m.iteration, m.lastLoss);
                            if isfinite(m.lastValLoss) && m.lastValLoss > 0
                                subText = subText + sprintf(" | Val Loss: %.4e", m.lastValLoss);
                            end
                            if isfinite(m.lr)
                                subText = subText + sprintf(" | LR: %.1e", m.lr);
                            end
                            subtitle(ax, subText, "Color", [167, 187, 249]/255, "FontName", "Fira Sans", "FontSize", 9.5);
                        end
                        if isfinite(m.iteration), obj.trainState.lastIter = m.iteration; end
                        if isfinite(m.lastLoss),  obj.trainState.lastLoss = m.lastLoss;  end

                        progStruct = struct( ...
                            "fraction", min(1.0, m.epoch / max(1, st.maxEpochs)), ...
                            "epoch", m.epoch, ...
                            "maxEpochs", st.maxEpochs, ...
                            "iteration", m.iteration, ...
                            "loss", m.lastLoss, ...
                            "valLoss", m.lastValLoss, ...
                            "message", sprintf("Epoch %d/%d (Iter %d) - Loss: %.4e", ...
                                m.epoch, st.maxEpochs, m.iteration, m.lastLoss));
                        if isfinite(m.lr), progStruct.lr = m.lr; end
                        obj.sendToHTML("Progress", progStruct);
                end
            catch ME
                fprintf("[TrainingController] UI update skipped: %s\n", ME.message);
            end
        end

        function onWorkerFinished(obj, f)
        % ONWORKERFINISHED afterAll callback: persist results, then update UI.
            st = obj.trainState;
            obj.asyncActive = false;
            obj.trainFuture = [];
            obj.trainQueue = [];
            try
                if isfield(st, "stopFile") && isfile(st.stopFile), delete(st.stopFile); end
            catch
            end

            try
                if ~isempty(f.Error)
                    err = f.Error;
                    if iscell(err), err = err{1}; end
                    errId = ""; errMsg = "Unknown worker error";
                    try errId = string(err.identifier); errMsg = string(err.message); catch; end
                    if contains(errId, "Cancel", "IgnoreCase", true) || st.stopSignalled
                        obj.notifyStopped("Training worker was cancelled. Use 'Find latest checkpoint' to resume from the last saved checkpoint.");
                    else
                        try fprintf("[TrainingController] Worker error:\n%s\n", getReport(err)); catch; end
                        obj.sendToHTML("TrainError", "Training failed in background worker: " + errMsg);
                    end
                else
                    out = fetchOutputs(f);
                    obj.applyTrainingResults(out, st.cfg);
                    stopped = isfield(out, "stopped") && logical(out.stopped);
                    obj.finalizeTrainingUi(out, st.trainAx, st.lastIter, st.lastLoss, stopped);
                end
            catch ME
                fprintf("[TrainingController] Post-training error: %s\n%s\n", ME.message, getReport(ME));
                msg = "Post-training step failed: " + string(ME.message);
                if isfield(st, "resultFile")
                    msg = msg + " | Recovery copy: " + string(st.resultFile);
                end
                obj.sendToHTML("TrainError", msg);
            end
            obj.setRunning(false);
        end

        function requestWorkerStop(obj, force)
        % REQUESTWORKERSTOP Ask the background worker to stop.
        %   First request: graceful stop at the next iteration (model is saved).
        %   force=true (or a repeated request): cancel the worker immediately.
            if nargin < 2, force = false; end
            if ~obj.asyncActive || isempty(obj.trainFuture)
                return;
            end
            if force || obj.trainState.stopSignalled
                try cancel(obj.trainFuture); catch; end
                obj.sendToHTML("TrainStopAck", "Force-cancelling background training worker...");
                return;
            end
            try
                fid = fopen(obj.trainState.stopFile, "w");
                if fid > 0, fclose(fid); end
            catch
            end
            obj.trainState.stopSignalled = true;
            obj.sendToHTML("TrainStopAck", ...
                "Stopping at the next iteration; the model trained so far will be saved. Click Stop again to force-cancel.");
        end

        function tf = isWorkerActive(obj)
        % ISWORKERACTIVE True while a background training job is running.
            tf = obj.asyncActive && ~isempty(obj.trainFuture);
        end

        function browseCheckpointFile(obj, d)
        % BROWSECHECKPOINTFILE Browse for a checkpoint .mat file.
            tempCpDir = string(fullfile(tempdir, "ASSTEROID_DNNCheckPoints"));
            startDir = obj.session.workDir;
            if isfolder(fullfile(obj.session.workDir, "DNNCheckpoints"))
                startDir = fullfile(obj.session.workDir, "DNNCheckpoints");
            elseif isfolder(fullfile(obj.session.workDir, "Database", "DNNCheckpoints"))
                startDir = fullfile(obj.session.workDir, "Database", "DNNCheckpoints");
            elseif isfolder(tempCpDir)
                startDir = tempCpDir;
            elseif isfolder("C:/tmp/DNNCheckPoints")
                startDir = "C:/tmp/DNNCheckPoints";
            end
            if isfield(d, "path") && strlength(string(d.path)) > 0
                selectedPath = string(d.path);
                [~, f, ext] = fileparts(selectedPath);
                obj.sendToHTML("CheckpointFileSelected", struct( ...
                    "filePath", selectedPath, "fileName", string(f + ext)));
                return;
            end
            [cpFile, cpPath] = uigetfile({'*.mat', 'Model & Checkpoint Files (*.mat)'; '*.*', 'All Files (*.*)'}, ...
                'Select Pretrained Model or Checkpoint File', startDir);
            if ischar(cpFile) || isstring(cpFile)
                selectedPath = fullfile(cpPath, cpFile);
                obj.sendToHTML("CheckpointFileSelected", struct( ...
                    "filePath", string(selectedPath), "fileName", string(cpFile)));
            end
        end

        function browseCheckpointDir(obj, d)
        % BROWSECHECKPOINTDIR Browse for a checkpoint save directory.
            if isfield(d, "path") && strlength(string(d.path)) > 0
                obj.sendToHTML("CheckpointDirSelected", struct("dirPath", string(d.path)));
                return;
            end
            startDir = obj.session.workDir;
            if isfolder(fullfile(startDir, "DNNCheckpoints"))
                startDir = fullfile(startDir, "DNNCheckpoints");
            end
            cpDir = uigetdir(startDir, 'Select Checkpoint Save Directory');
            if ischar(cpDir) || isstring(cpDir)
                obj.sendToHTML("CheckpointDirSelected", struct("dirPath", string(cpDir)));
            end
        end

        function res = findLatestCheckpointFile(~, workDir)
        % FINDLATESTCHECKPOINTFILE Locate newest checkpoint file in candidate folders.
            tempCpDir = string(fullfile(tempdir, "ASSTEROID_DNNCheckPoints"));
            tempArchiveDir = string(fullfile(tempdir, "ASSTEROID_DNNCheckPoints_archive"));
            candidateDirs = [
                fullfile(workDir, "DNNCheckpoints"), ...
                fullfile(workDir, "Database", "DNNCheckpoints"), ...
                tempCpDir, ...
                string(workDir), ...
                tempArchiveDir
            ];
            if isfolder("C:/tmp/DNNCheckPoints")
                candidateDirs(end+1) = "C:/tmp/DNNCheckPoints";
            end
            if isfolder("C:/tmp/DNNCheckPoints_archive")
                candidateDirs(end+1) = "C:/tmp/DNNCheckPoints_archive";
            end
            allFiles = [];
            for k = 1:numel(candidateDirs)
                dPath = candidateDirs(k);
                if isfolder(dPath)
                    files = dir(fullfile(dPath, "**", "*.mat"));
                    if ~isempty(files)
                        if isempty(allFiles), allFiles = files;
                        else, allFiles = [allFiles; files]; %#ok<AGROW>
                        end
                    end
                end
            end

            res = struct("found", false, "filePath", "", "fileName", "", "dateStr", "", "infoStr", "");
            if isempty(allFiles), return; end

            [~, sortIdx] = sort([allFiles.datenum], "descend");
            allFiles = allFiles(sortIdx);

            for k = 1:numel(allFiles)
                fPath = fullfile(allFiles(k).folder, allFiles(k).name);
                try
                    vars = whos('-file', fPath);
                    varNames = {vars.name};
                    if any(ismember(varNames, {'net', 'Net', 'model', 'Model'}))
                        res.found = true;
                        res.filePath = string(fPath);
                        res.fileName = string(allFiles(k).name);
                        res.dateStr = string(allFiles(k).date);
                        if ismember('info', varNames)
                            S = load(fPath, 'info');
                            if isfield(S, 'info') && isstruct(S.info)
                                if isfield(S.info, 'Epoch') && isfield(S.info, 'Iteration')
                                    res.infoStr = sprintf("Epoch %d, Iteration %d", S.info.Epoch, S.info.Iteration);
                                elseif isfield(S.info, 'Epoch')
                                    res.infoStr = sprintf("Epoch %d", S.info.Epoch);
                                end
                            end
                        end
                        return;
                    end
                catch
                    continue;
                end
            end
        end
    end

    %% Helpers and Lifecycle Controls
    methods
        function db = getDb(obj)
            if ~isempty(obj.fig) && isvalid(obj.fig) && isstruct(obj.fig.UserData) ...
                    && isfield(obj.fig.UserData, "db") && isstruct(obj.fig.UserData.db)
                db = obj.fig.UserData.db;
            else
                db = obj.session.db;
            end
        end

        function rawFiles = resolveSimDataFiles(obj)
            rawFiles = resolveSimDataFile(obj.getDb());
            if isempty(rawFiles) && ~isempty(obj.fig) && isvalid(obj.fig)
                rawFiles = resolveSimDataFile(obj.fig);
            end
        end

        function riFile = resolveRiFile(obj)
            riFile = resolveRiFile(obj.getDb());
            if riFile == "" && ~isempty(obj.fig) && isvalid(obj.fig)
                riFile = resolveRiFile(obj.fig);
            end
        end

        function modelFile = resolvePretrainedModel(obj)
            modelFile = resolvePretrainedModel(obj.getDb());
            if modelFile == "" && ~isempty(obj.fig) && isvalid(obj.fig)
                modelFile = resolvePretrainedModel(obj.fig);
            end
        end

        function sendToHTML(obj, eventName, payload)
            if ~isempty(obj.htmlComponent) && isvalid(obj.htmlComponent)
                try
                    sendEventToHTMLSource(obj.htmlComponent, eventName, payload);
                catch
                end
            end
            if ~isempty(obj.fig) && isvalid(obj.fig) && isstruct(obj.fig.UserData) && isfield(obj.fig.UserData, "app")
                if strcmp(eventName, "Progress") && isstruct(payload)
                    pct = 0;
                    if isfield(payload, "fraction") && ~isempty(payload.fraction), pct = payload.fraction * 100;
                    elseif isfield(payload, "percent") && ~isempty(payload.percent), pct = payload.percent;
                    elseif isfield(payload, "epoch") && isfield(payload, "maxEpochs") && payload.maxEpochs > 0
                        pct = (payload.epoch / payload.maxEpochs) * 100;
                    end
                    msg = ""; if isfield(payload, "message"), msg = payload.message; end
                    mObj = struct();
                    if isfield(payload, "iteration"), mObj.Iter = payload.iteration; end
                    if isfield(payload, "loss") && isfinite(payload.loss), mObj.Loss = sprintf("%.3e", payload.loss); end
                    if isfield(payload, "valLoss") && isfinite(payload.valLoss), mObj.ValLoss = sprintf("%.3e", payload.valLoss); end
                    try obj.fig.UserData.app.updateProgress(pct, msg, "Stage 3 — Training", mObj); catch; end
                elseif (contains(lower(eventName), "error") || contains(lower(eventName), "complete") || contains(lower(eventName), "stop"))
                    if contains(lower(eventName), "error")
                        lvl = "error";
                    elseif contains(lower(eventName), "stop")
                        lvl = "warning";
                    else
                        lvl = "success";
                    end
                    try obj.fig.UserData.app.logMessage(string(payload), lvl, "Stage 3 — Training"); catch; end
                end
            end
        end

        function rep = makeReporter(obj)
            rep = ProgressReporter.fromCallback( ...
                @(type, step, data) obj.sendToHTML("Progress", data));
            rep.StopCheckFcn = @() obj.isStopRequested();
        end

        function setRunning(obj, isRunning)
            if ~isempty(obj.fig) && isvalid(obj.fig)
                if isfield(obj.fig.UserData, "app") && isfield(obj.fig.UserData.app, "setProcessRunning")
                    obj.fig.UserData.app.setProcessRunning(isRunning, "Training");
                elseif isfield(obj.fig.UserData, "process")
                    obj.fig.UserData.process.isRunning = logical(isRunning);
                end
                if isfield(obj.fig.UserData, "training")
                    obj.fig.UserData.training.isRunning = isRunning;
                end
                if isRunning
                    if isfield(obj.fig.UserData, "process")
                        obj.fig.UserData.process.stopRequested = false;
                    end
                    if isfield(obj.fig.UserData, "training")
                        obj.fig.UserData.training.stopRequested = false;
                    end
                end
            end
            obj.session.setProcessRunning(isRunning, "Training");
        end

        function running = isProcessRunning(obj)
            running = false;
            if ~isempty(obj.fig) && isvalid(obj.fig)
                if isfield(obj.fig.UserData, "process") && isfield(obj.fig.UserData.process, "isRunning")
                    running = logical(obj.fig.UserData.process.isRunning);
                end
            end
            if ~running
                running = obj.session.process.isRunning;
            end
        end

        function stopReq = isStopRequested(obj)
            stopReq = false;
            if ~isempty(obj.fig) && isvalid(obj.fig)
                if isfield(obj.fig.UserData, "app") && isfield(obj.fig.UserData.app, "isProcessStopRequested")
                    stopReq = obj.fig.UserData.app.isProcessStopRequested();
                elseif isfield(obj.fig.UserData, "process") && isfield(obj.fig.UserData.process, "stopRequested")
                    stopReq = logical(obj.fig.UserData.process.stopRequested);
                end
                if ~stopReq && isfield(obj.fig.UserData, "training") && isfield(obj.fig.UserData.training, "stopRequested")
                    stopReq = logical(obj.fig.UserData.training.stopRequested);
                end
            end
            if ~stopReq
                stopReq = obj.session.isStopRequested();
            end
        end

        function stopTraining(obj)
            relayedByApp = false;
            if ~isempty(obj.fig) && isvalid(obj.fig)
                if isfield(obj.fig.UserData, "app") && isfield(obj.fig.UserData.app, "requestProcessStop")
                    % App-level stop also relays to the background worker
                    obj.fig.UserData.app.requestProcessStop();
                    relayedByApp = true;
                elseif isfield(obj.fig.UserData, "process")
                    obj.fig.UserData.process.stopRequested = true;
                end
                if isfield(obj.fig.UserData, "training")
                    obj.fig.UserData.training.stopRequested = true;
                end
            end
            obj.session.requestStop();
            if obj.isWorkerActive()
                if ~relayedByApp
                    obj.requestWorkerStop();
                end
            else
                obj.sendToHTML("TrainStopAck", "Stopping training at current iteration and saving model...");
            end
        end

        function forwardStopIfRequested(obj)
        % FORWARDSTOPIFREQUESTED Relay an app-level stop flag to the worker.
            if obj.isWorkerActive() && ~obj.trainState.stopSignalled && obj.isStopRequested()
                obj.requestWorkerStop();
            end
        end

        function releaseRunningUnlessAsync(obj)
            if ~obj.asyncActive
                obj.setRunning(false);
            end
        end

        function lockIterAxis(obj, totIters)
            if isempty(totIters) || ~isfinite(totIters) || totIters < 1
                return;
            end
            totIters = max(2, double(totIters));
            if isequal(obj.trainState.totalIters, totIters)
                return;
            end
            obj.trainState.totalIters = totIters;
            ax = obj.trainState.trainAx;
            if ~isempty(ax) && isvalid(ax)
                try
                    ax.XLim = [1, totIters];
                    ax.XLimMode = "manual";
                catch
                end
            end
        end

        function notifyStopped(obj, msg)
            obj.sendToHTML("TrainStopped", msg);
            if ~isempty(obj.fig) && isvalid(obj.fig)
                if isfield(obj.fig.UserData, "app") && isfield(obj.fig.UserData.app, "notifyProcessStopped")
                    obj.fig.UserData.app.notifyProcessStopped("Training", msg);
                else
                    obj.sendToHTML("Progress", struct("status", "Stopped", "message", msg));
                end
            else
                obj.sendToHTML("Progress", struct("status", "Stopped", "message", msg));
            end
        end

        function v = safeNum(~, s, f, d)
            v = d;
            if isfield(s, f) && ~isempty(s.(f))
                val = double(s.(f));
                if isfinite(val), v = val; end
            end
        end

        function v = safeStr(~, s, f, d)
            v = string(d);
            if isfield(s, f) && ~isempty(s.(f))
                v = string(s.(f));
            end
        end

        function v = safeBool(~, s, f, d)
            v = logical(d);
            if isfield(s, f) && ~isempty(s.(f))
                v = logical(s.(f));
            end
        end

        function sendPerformanceReport(obj, perfReport)
        % SENDPERFORMANCEREPORT Format and push three-tier metrics to HTML.
            if isempty(perfReport) || ~isstruct(perfReport) || ~isfield(perfReport, "globalBiased")
                return;
            end

            try
                tblB = perfReport.globalBiased;
                tblU = perfReport.globalUnbiased;
                tblR = [];
                if isfield(perfReport, "roiCombined") && ~isempty(perfReport.roiCombined)
                    tblR = perfReport.roiCombined;
                end

                nTargets = height(tblB);
                targetRows = cell(nTargets, 1);

                femSS = table();
                hasFem = isfield(perfReport, "optimaFem") && isstruct(perfReport.optimaFem) ...
                    && isfield(perfReport.optimaFem, "available") && perfReport.optimaFem.available ...
                    && isfield(perfReport.optimaFem, "spectralSummary") && ~isempty(perfReport.optimaFem.spectralSummary);
                if hasFem
                    femSS = perfReport.optimaFem.spectralSummary;
                end

                for k = 1:nTargets
                    tName = string(tblB.Target{k});
                    rowStruct = struct( ...
                        'name', tName, ...
                        'holdoutNRMSE', round(double(tblB.NRMSE_Pct(k)), 2), ...
                        'holdoutNRMSLE', round(double(tblB.N_RMSLE_Pct(k)), 2), ...
                        'holdoutR2', round(double(tblB.R2(k)), 4), ...
                        'idwNRMSE', round(double(tblU.IDW_NRMSE_Pct(k)), 2), ...
                        'idwR2', round(double(tblU.IDW_R2(k)), 4), ...
                        'roiNRMSE', NaN, ...
                        'roiR2', NaN, ...
                        'femNRMSE', NaN, ...
                        'femUnseenNRMSE', NaN, ...
                        'femR2', NaN);

                    if ~isempty(tblR) && ismember("Target", tblR.Properties.VariableNames)
                        rIdx = find(string(tblR.Target) == tName, 1);
                        if ~isempty(rIdx)
                            rowStruct.roiNRMSE = round(double(tblR.RoI_NRMSE_Pct(rIdx)), 2);
                            rowStruct.roiR2 = round(double(tblR.RoI_R2(rIdx)), 4);
                        end
                    end
                    if hasFem
                        fIdx = find(string(femSS.Target) == localCanonicalChannel(tName), 1);
                        if ~isempty(fIdx)
                            rowStruct.femNRMSE = round(double(femSS.NRMSE_All_Pct(fIdx)), 2);
                            rowStruct.femUnseenNRMSE = round(double(femSS.NRMSE_Unseen_Pct(fIdx)), 2);
                            rowStruct.femR2 = round(double(femSS.R2_All(fIdx)), 4);
                        end
                    end
                    targetRows{k} = rowStruct;
                end

                % Tier 4 integrated eight-metric table (one row per metric)
                femPayload = struct('available', false, 'numVerified', 0, 'numUnique', 0, ...
                    'numWavelengths', 0, 'message', "", 'metrics', {cell(0, 1)});
                if isfield(perfReport, "optimaFem") && isstruct(perfReport.optimaFem) && isfield(perfReport.optimaFem, "message")
                    femPayload.message = string(perfReport.optimaFem.message);
                end
                if hasFem
                    of = perfReport.optimaFem;
                    femPayload.available = true;
                    femPayload.numVerified = double(of.numVerified);
                    femPayload.numUnique = double(of.numUniqueGeometries);
                    femPayload.numWavelengths = double(of.numWavelengthsMedian);
                    mRows = cell(0, 1);
                    if ~isempty(of.scalar)
                        for k = 1:height(of.scalar)
                            mName = string(of.scalar.Metric(k));
                            mr = struct('metric', mName, ...
                                'medianAPE', round(double(of.scalar.MedianAPE_Pct(k)), 2), ...
                                'maxAPE', round(double(of.scalar.MaxAPE_Pct(k)), 2), ...
                                'rhoGeom', round(double(of.scalar.SpearmanRho(k)), 3), ...
                                'rhoBasin', NaN, 'topAgree', "", 'regret', NaN);
                            if ~isempty(of.basinRanking)
                                j = find(of.basinRanking.OptimizedMetric == mName, 1);
                                if ~isempty(j)
                                    mr.rhoBasin = round(double(of.basinRanking.SpearmanRho(j)), 3);
                                    if of.basinRanking.TopBasinAgree(j), mr.topAgree = "yes"; else, mr.topAgree = "no"; end
                                    mr.regret = round(double(of.basinRanking.RegretPct(j)), 2);
                                end
                            end
                            mRows{end+1, 1} = mr; %#ok<AGROW>
                        end
                    end
                    femPayload.metrics = mRows;
                end

                ts = "";
                if isfield(perfReport, "timestamp"), ts = string(perfReport.timestamp); end
                numTest = 0;
                if isfield(perfReport, "numTestSamples"), numTest = double(perfReport.numTestSamples); end
                numRoi = 0;
                if isfield(perfReport, "numRoiSamples"), numRoi = double(perfReport.numRoiSamples); end
                latex = "";
                if isfield(perfReport, "latexSummary"), latex = string(perfReport.latexSummary); end
                if isfield(perfReport, "latexOptimaSummary") && strlength(string(perfReport.latexOptimaSummary)) > 0
                    latex = latex + newline + newline + string(perfReport.latexOptimaSummary);
                end
                numRoiOpt = 0; numRoiCov = 0; numRoiGeom = 0;
                if isfield(perfReport, "numRoiOptima"), numRoiOpt = double(perfReport.numRoiOptima); end
                if isfield(perfReport, "numRoiOptimaCovered"), numRoiCov = double(perfReport.numRoiOptimaCovered); end
                if isfield(perfReport, "numRoiGeometries"), numRoiGeom = double(perfReport.numRoiGeometries); end

                payload = struct( ...
                    'hasReport', true, ...
                    'timestamp', ts, ...
                    'numTestSamples', numTest, ...
                    'numRoiSamples', numRoi, ...
                    'numRoiOptima', numRoiOpt, ...
                    'numRoiOptimaCovered', numRoiCov, ...
                    'numRoiGeometries', numRoiGeom, ...
                    'latexSummary', latex, ...
                    'optimaFem', femPayload, ...
                    'targets', {targetRows});

                obj.sendToHTML("TrainingPerformanceReport", payload);
            catch ME_send
                fprintf("[TrainingController] Error sending performance report: %s\n", ME_send.message);
            end
        end

        function evaluateModelPerformance(obj, ~)
        % EVALUATEMODELPERFORMANCE Evaluate three-tier metrics for currently loaded model.
            setup_project;
            db_ = obj.getDb();
            hasModelInDb = isfield(db_, "Model") && isstruct(db_.Model) && ~isempty(fieldnames(db_.Model));
            if ~obj.session.modelLoaded && ~hasModelInDb
                obj.sendToHTML("TrainError", "No trained model found in session or db.Model. Train a model or load one from Database tab.");
                return;
            end

            try
                obj.sendToHTML("Progress", struct("status", "Evaluating", "message", "Resolving trained model and simulation dataset..."));

                ri = getDefaultRefractiveIndex(SearchDir=obj.session.workDir, WavelengthUnit="um");

                % Resolve model
                model = obj.session.model;
                if isempty(model) && hasModelInDb
                    if isfield(db_.Model, "Model") && isstruct(db_.Model.Model)
                        model = db_.Model.Model;
                    elseif isfield(db_.Model, "Net") && ~isempty(db_.Model.Net)
                        model = db_.Model;
                    elseif isfield(db_.Model, "NetFile") && isfile(string(db_.Model.NetFile))
                        try
                            [model, ~] = loadAndValidateModel(ModelFile=string(db_.Model.NetFile), Ri=ri);
                        catch
                        end
                    end
                end

                if isempty(model)
                    obj.sendToHTML("TrainError", "Unable to resolve trained model network from session or db.Model.");
                    return;
                end

                targetFields = ["Absorptance", "EF_vol", "EF_surf"];
                if isfield(model, "targetNames") && ~isempty(model.targetNames)
                    targetFields = string(model.targetNames);
                end

                % Resolve evaluation dataset: reuse cached/saved split if available, otherwise build fresh
                ds = [];
                if isprop(obj.session, "dataset") && ~isempty(obj.session.dataset) ...
                        && isstruct(obj.session.dataset) && isfield(obj.session.dataset, "XTest") && ~isempty(obj.session.dataset.XTest)
                    ds = obj.session.dataset;
                elseif ((isstruct(model) && isfield(model, "dataset")) || (isobject(model) && isprop(model, "dataset"))) ...
                        && ~isempty(model.dataset) && isstruct(model.dataset) ...
                        && isfield(model.dataset, "XTest") && ~isempty(model.dataset.XTest)
                    ds = model.dataset;
                end
                if isempty(ds) && isfield(db_, "Model") && isstruct(db_.Model)
                    if isfield(db_.Model, "Dataset") && isstruct(db_.Model.Dataset) ...
                            && isfield(db_.Model.Dataset, "XTest") && ~isempty(db_.Model.Dataset.XTest)
                        ds = db_.Model.Dataset;
                    elseif isfield(db_.Model, "NetFile") && isfile(string(db_.Model.NetFile))
                        try
                            loadedNet = load(string(db_.Model.NetFile), "dataset");
                            if isfield(loadedNet, "dataset") && isstruct(loadedNet.dataset) ...
                                    && isfield(loadedNet.dataset, "XTest") && ~isempty(loadedNet.dataset.XTest)
                                ds = loadedNet.dataset;
                            end
                        catch
                        end
                    end
                end

                if isempty(ds)
                    % Check simulation data
                    simData = [];
                    if isfield(db_, "Sim") && isstruct(db_.Sim) && ~isempty(fieldnames(db_.Sim))
                        simData = db_.Sim;
                    end
                    if isempty(simData)
                        rawFiles = obj.resolveSimDataFiles();
                        if ~isempty(rawFiles)
                            for rf = reshape(rawFiles, 1, [])
                                if isfile(rf)
                                    try
                                        loaded = load(rf);
                                        if isfield(loaded, "allData") && isstruct(loaded.allData)
                                            simData = loaded.allData;
                                            break;
                                        elseif isfield(loaded, "Sim") && isstruct(loaded.Sim)
                                            simData = loaded.Sim;
                                            break;
                                        end
                                    catch
                                    end
                                end
                            end
                        end
                    end
                    if isempty(simData)
                        obj.sendToHTML("TrainError", "Simulation data required for evaluation (db.Sim is empty). Load simulation data in Database tab.");
                        return;
                    end

                    obj.sendToHTML("Progress", struct("status", "Evaluating", "message", "Preparing dataset splits and feature matrices..."));
                    ds = prepare_training_dataset(simData, ri, TargetFields=targetFields);
                end

                dbOptima = [];
                if isfield(db_, "Optima") && isstruct(db_.Optima)
                    dbOptima = db_.Optima;
                end

                % Tier 4 analyte: active app/session analyte file, else db.Optima.Sim metadata (import-time spectrum)
                aFile = "";
                if ~isempty(obj.fig) && isvalid(obj.fig) && isfield(obj.fig.UserData, "app") ...
                        && isfield(obj.fig.UserData.app, "resolveAnalyteFile")
                    aFile = string(obj.fig.UserData.app.resolveAnalyteFile());
                end
                analyteSpec = resolveAnalyteSpectrum(obj.session, ExplicitFile=aFile, FallbackToDefault=false);

                hasOptimaSim = isstruct(dbOptima) && isfield(dbOptima, "Sim") && isstruct(dbOptima.Sim) ...
                    && ~isempty(fieldnames(dbOptima.Sim));
                progressMsg = "Computing Tier 1 (Holdout), Tier 2 (IDW), and Tier 3 (Optima RoI) metrics...";
                if hasOptimaSim
                    progressMsg = "Computing Tier 1 (Holdout), Tier 2 (IDW), Tier 3 (Optima RoI) and Tier 4 (FEM-verified optima) metrics...";
                end
                obj.sendToHTML("Progress", struct("status", "Evaluating", "message", progressMsg));
                perfReport = computeSurrogateEvaluationMetrics(model, ds, dbOptima, Verbose=true, ...
                    Ri=ri, AnalyteSpectrum=analyteSpec);

                % Update session and database state (stores PerformanceReport, Model.Evaluation, Optima.Verification)
                obj.session.db = storeEvaluationResultsInDb(obj.session.db, perfReport);
                if ~isempty(obj.session.model)
                    obj.session.model.performanceReport = perfReport;
                end
                obj.session.markDirty();

                if ~isempty(obj.fig) && isvalid(obj.fig)
                    obj.fig.UserData.db = obj.session.db;
                    app = struct();
                    if isfield(obj.fig.UserData, "app"), app = obj.fig.UserData.app; end
                    if isfield(app, "markDbDirty")
                        try app.markDbDirty(); catch; end
                    else
                        obj.fig.UserData.dbDirty = true;
                    end
                    if isfield(app, "saveDbFile") && strlength(obj.session.dbFile) > 0 && isfile(obj.session.dbFile)
                        try app.saveDbFile(); catch; end
                    end
                    if isfield(app, "broadcastDbStatus")
                        try app.broadcastDbStatus(); catch; end
                    end
                elseif strlength(obj.session.dbFile) > 0 && isfile(obj.session.dbFile)
                    try obj.session.saveDatabase(); catch; end
                end

                % Dispatch report to HTML UI
                obj.sendPerformanceReport(perfReport);

                % Render diagnostic plots in right panel if available
                vp = obj.visPanel;
                if ~isempty(vp) && isvalid(vp)
                    try
                        delete(allchild(vp));
                        visualizePerformanceReport(perfReport, Parent=vp);
                    catch ME_vis
                        fprintf("[TrainingController] Visualization error: %s\n", ME_vis.message);
                    end
                end

                obj.sendToHTML("Progress", struct("status", "Idle", "message", "Generalization performance report evaluated and displayed successfully."));
            catch ME_eval
                fprintf("[TrainingController] Evaluation error: %s\n", ME_eval.message);
                for k = 1:numel(ME_eval.stack)
                    fprintf("   Line %d: %s (%s)\n", ME_eval.stack(k).line, ME_eval.stack(k).name, ME_eval.stack(k).file);
                end
                obj.sendToHTML("TrainError", "Evaluation error: " + string(ME_eval.message));
                obj.sendToHTML("Progress", struct("status", "Error", "message", "Evaluation failed: " + string(ME_eval.message)));
            end
        end
    end
end

function canon = localCanonicalChannel(name)
%localCanonicalChannel Map legacy channel aliases to canonical Tier 4 channel names.
    switch lower(string(name))
        case {"abs", "absorptance"}
            canon = "Abs";
        case {"ef_max", "e4_max", "m2_max", "e4"}
            canon = "EF_max";
        case {"ee_v", "ef_vol"}
            canon = "EE_V";
        case {"ee_s", "ef_surf"}
            canon = "EE_S";
        otherwise
            canon = string(name);
    end
end