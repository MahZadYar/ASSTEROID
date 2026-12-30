function figOut = assteroid_app(workFolder)
%assteroid_app  Launch unified ASSTEROID v8.0.0 application.
%
%   assteroid_app() opens a seven-stage tabbed interface for ASSTEROID:
%   Adaptive Sampling, Surrogate Training, Exploration and Refinement for
%   Optimal Inverse Design (REE-AuNPoM-Hex publication release).
%
%     Stage 0 — Database Manager       (Load, inspect, manage working analytes, export)
%     Stage 1 — Import & Derived QA    (COMSOL sweep ingest, unit-cell metrics)
%     Stage 2 — Adaptive Sampling      (rejection-sampling new coordinates)
%     Stage 3 — DNN Training           (dual-frame ray_tensor / gs_tensor training)
%     Stage 4 — Prediction             (dense prediction / interpolation)
%     Stage 5 — Optimization           (watershed + MultiStart maxima localization)
%     Stage 6 — Visualize              (1D spectra / 2D maps / 3D volumes)
%
%   Each tab contains a control panel (uihtml) on the left and a
%   visualization area on the right. All tabs delegate to the shared
%   orchestration layer (src/orchestration/) via ProgressReporter, so
%   the same workflows run identically from CLI scripts.
%
%   Syntax:
%       assteroid_app
%       assteroid_app(workFolder)
%       fig = assteroid_app(...)
%
%   Inputs:
%       workFolder - (optional) path to the working directory. The app
%                    sets its workDir to this path and attempts to load
%                    database.mat from it on startup. Defaults to pwd.
%
%   Example:
%       assteroid_app("C:/Projects/MyExperiment")
%
%   See also: ASSTEROID, start_app, importSweepConfig, trainingConfig,
%             localizeMaximaConfig, adaptiveSamplingConfig, predictionVisConfig

    arguments
        workFolder (1,1) string = string(pwd)
    end
    workFolder = string(workFolder);

    % Sanitize path: legacy folder must never shadow src/
    codebaseRoot = fileparts(fileparts(fileparts(mfilename("fullpath"))));
    legacyDir = fullfile(codebaseRoot, "legacy");
    if contains(path, legacyDir)
        try rmpath(legacyDir); catch; end
    end

    % Singleton guard: if an instance is already running, focus it
    existing = findall(groot, "Tag", "ASSTEROID_MAIN_APP");
    if ~isempty(existing)
        existing = existing(isvalid(existing));
    end
    if isempty(existing)
        allFigs = findall(groot, "Type", "figure");
        for k = 1:numel(allFigs)
            if isvalid(allFigs(k)) && contains(string(allFigs(k).Name), "ASSTEROID")
                existing = allFigs(k);
                break;
            end
        end
    end
    if ~isempty(existing) && isvalid(existing(1))
        fig = existing(1);
        uistack(fig, "top");
        try focus(fig); catch; end
        if nargout > 0
            figOut = fig;
        end
        return;
    end

    %% Figure ----------------------------------------------------------------
    screenSize = get(0, "ScreenSize");
    figW = min(1700, screenSize(3) - 80);
    figH = min(1020, screenSize(4) - 80);

    [~, verInfo] = assteroidVersion();
    fig = uifigure("Name", sprintf("☄️ %s — %s Inverse Design Platform", verInfo.DisplayTitle, verInfo.Codename), ...
        "Tag", "ASSTEROID_MAIN_APP", ...
        "Position", [(screenSize(3)-figW)/2, (screenSize(4)-figH)/2, figW, figH], ...
        "Color", [2, 0, 35]/255, ...
        "Resize", "on", ...
        "CloseRequestFcn", @onAppClose, ...
        "DeleteFcn", @(s, ~) cleanupConsole(s));
    figOut = fig;

    %% Shared state stored on figure -----------------------------------------
    session = AssteroidSession(workFolder);
    fig.UserData = struct( ...
        "session",      session, ...
        "workDir",      workFolder, ...
        "handles",      struct(), ...
        "db",           struct(), ...
        "dbFile",       "", ...
        "dbDirty",      false, ...
        "process",      struct("isRunning", false, "stopRequested", false, "activeStage", ""));
    fig.UserData.app = struct( ...
        "broadcastDbStatus", @() broadcastDbStatus(fig), ...
        "isProcessStopRequested", @() isProcessStopRequested(fig), ...
        "setProcessRunning", @(r, s) setProcessRunning(fig, r, s), ...
        "requestProcessStop", @() requestProcessStop(fig), ...
        "notifyProcessStopped", @(s, m) notifyProcessStopped(fig, s, m), ...
        "savePlotFig", @(varargin) saveCurrentTabPlotFig(fig, varargin{:}), ...
        "saveDbFile", @() saveDbFile(fig), ...
        "markDbDirty", @() markDbDirty(fig), ...
        "resolveDbPaths", @() resolveDbPaths(fig), ...
        "resolveAnalyteFile", @() resolveAnalyteFile(fig), ...
        "resolveRefractiveIndexStruct", @(varargin) resolveRefractiveIndexStruct(fig, varargin{:}), ...
        "openInVisualizeTab", @(b, m) openInVisualizeTab(fig, b, m), ...
        "ensureVisExportModelAndRi", @(h, r) ensureVisExportModelAndRi(fig, h, r), ...
        "logMessage", @(varargin) logToConsole(fig, varargin{:}), ...
        "updateProgress", @(varargin) updateConsoleProgress(fig, varargin{:}));

    %% Main window layout (Tab Group on top, Static Console at bottom) ---------
    mainGrid = uigridlayout(fig, [2 1]);
    mainGrid.RowHeight = {"1x", 150};
    mainGrid.ColumnWidth = {"1x"};
    mainGrid.Padding = [0 0 0 0];
    mainGrid.RowSpacing = 0;
    mainGrid.BackgroundColor = [2, 0, 35]/255;

    tabGroup = uitabgroup(mainGrid, ...
        "SelectionChangedFcn", @(src, ev) handleMainTabSelection(src, ev, fig));
    tabGroup.Layout.Row = 1;
    tabGroup.Layout.Column = 1;

    %% Global Bottom Console Panel -------------------------------------------
    consoleHtml = uihtml(mainGrid);
    consoleHtml.Layout.Row = 2;
    consoleHtml.Layout.Column = 1;
    consoleHtml.HTMLSource = fullfile(fileparts(mfilename("fullpath")), "console_panel.html");
    consoleHtml.HTMLEventReceivedFcn = @(src, ev) handleConsoleEvent(src, ev, fig);
    fig.UserData.handles.consoleHtml = consoleHtml;
    fig.UserData.handles.mainGrid    = mainGrid;
    initConsoleDiary(fig);

    tabColors = [3, 0, 51]/255;

    %% ====================================================================
    %  STAGE 0 — Database Manager
    %  ====================================================================
    tab0 = uitab(tabGroup, "Title", "💾 0 Database", "BackgroundColor", tabColors);
    fig.UserData.handles.dbTab = tab0;
    [h0, ~] = buildImportTabLayout(tab0, "database_tab.html");
    dbController = DatabaseController(session, fig, h0);
    fig.UserData.handles.dbController = dbController;
    h0.HTMLEventReceivedFcn = @(src, ev) handleDatabaseEvent(src, ev, fig);
    fig.UserData.handles.dbHtml = h0;

    %% ====================================================================
    %  STAGE 1 — Import & Database
    %  ====================================================================
    tab1 = uitab(tabGroup, "Title", "📥 1 Import", "BackgroundColor", tabColors);
    [h1, visPanel1] = buildImportTabLayout(tab1, "import_tab.html");
    importController = ImportController(session, fig, h1, visPanel1);
    fig.UserData.handles.importController = importController;
    fig.UserData.handles.importHtml = h1;
    fig.UserData.handles.importVisPanel = visPanel1;
    h1.HTMLEventReceivedFcn = @(src, ev) handleImportEvent(src, ev, fig, visPanel1);

    %% ====================================================================
    %  STAGE 2 — Adaptive Sampling
    %  ====================================================================
    tab2 = uitab(tabGroup, "Title", "🎯 2 Sampling", "BackgroundColor", tabColors);
    [h2, visPanel2] = buildTabLayout(tab2, "adaptive_sampling_app.html");

    ax2 = uiaxes(visPanel2, ...
        "Units",     "normalized", ...
        "Position",  [0.05 0.05 0.9 0.9], ...
        "Color",     [4, 2, 58]/255, ...
        "XColor",    [167, 187, 249]/255, ...
        "YColor",    [167, 187, 249]/255, ...
        "GridColor", [56, 74, 224]/255, ...
        "GridAlpha", 0.28, ...
        "Box",       "on");
    ax2.XGrid = "on"; ax2.YGrid = "on";
    xlabel(ax2, "Period (nm)", "Color", [248, 248, 248]/255, "FontWeight", "bold");
    ylabel(ax2, "Radius (nm)", "Color", [248, 248, 248]/255, "FontWeight", "bold");
    title(ax2, "Sampling Density & Generated Points", "Color", [107, 209, 203]/255, "FontWeight", "bold");
    applyAssteroidPlotStyle(ax2, Theme="dark", ApplyColors=false);

    samplingController = SamplingController(session, fig, h2, ax2);
    fig.UserData.handles.samplingController = samplingController;
    fig.UserData.handles.samplingAx = ax2;
    fig.UserData.handles.samplingVisPanel = visPanel2;
    fig.UserData.handles.samplingHtml = h2;
    fig.UserData.sampling = struct( ...
        "config", [], "samples", [], "density", [], ...
        "result", [], "dataLoaded", false, "samplingComplete", false);

    h2.HTMLEventReceivedFcn = @(src, ev) handleSamplingEvent(src, ev, fig);

    %% ====================================================================
    %  STAGE 3 — DNN Training
    %  ====================================================================
    tab3 = uitab(tabGroup, "Title", "🧠 3 Training", "BackgroundColor", tabColors);
    [h3, visPanel3] = buildTabLayout(tab3, "training_tab.html");
    trainController = TrainingController(session, fig, h3, visPanel3);
    fig.UserData.handles.trainingController = trainController;
    fig.UserData.handles.trainingHtml = h3;
    fig.UserData.handles.trainingVisPanel = visPanel3;
    h3.HTMLEventReceivedFcn = @(src, ev) handleTrainingEvent(src, ev, fig, visPanel3);

    %% ====================================================================
    %  STAGE 4 — Prediction
    %  ====================================================================
    tab4 = uitab(tabGroup, "Title", "🔮 4 Predict", "BackgroundColor", tabColors);
    % Full-width HTML: prediction / interpolation only. Rendering lives in
    % Stage 6 (Visualize).
    [h4, ~] = buildImportTabLayout(tab4, "visualization_export_tab.html");
    predController = PredictionController(session, fig, h4);
    fig.UserData.handles.predController = predController;
    fig.UserData.handles.visExportHtml = h4;
    fig.UserData.training = struct("isRunning", false, "stopRequested", false);

    % Initialize visualization & export state
    fig.UserData.visExport = struct( ...
        "allData", [], "predictionsLoaded", false, ...
        "model", [], "ri", [], "modelLoaded", false, ...
        "analyteSpectrum", struct());

    h4.HTMLEventReceivedFcn = @(src, ev) handleVisExportEvent(src, ev, fig);

    %% ====================================================================
    %  STAGE 5 — Optimization
    %  ====================================================================
    tab5 = uitab(tabGroup, "Title", "🔍 5 Optimize", "BackgroundColor", tabColors);
    [h5, visPanel5] = buildOptimizeTabLayout(tab5, "optimization_tab.html");

    % Create axes in visualization panel
    ax5opt = uiaxes(visPanel5, ...
        "Units",     "normalized", ...
        "Position",  [0.05 0.05 0.9 0.9], ...
        "Color",     [4, 2, 58]/255, ...
        "XColor",    [167, 187, 249]/255, ...
        "YColor",    [167, 187, 249]/255, ...
        "GridColor", [56, 74, 224]/255, ...
        "GridAlpha", 0.28, ...
        "Box",       "on");
    ax5opt.XGrid = "on"; ax5opt.YGrid = "on";
    xlabel(ax5opt, "Period (nm)", "Color", [248, 248, 248]/255, "FontWeight", "bold");
    ylabel(ax5opt, "Radius (nm)", "Color", [248, 248, 248]/255, "FontWeight", "bold");
    title(ax5opt, "Optimization Landscape", "Color", [107, 209, 203]/255, "FontWeight", "bold");
    applyAssteroidPlotStyle(ax5opt, Theme="dark", ApplyColors=false);

    optController = OptimizeController(session, fig, h5, ax5opt);
    fig.UserData.handles.optimizeController = optController;
    fig.UserData.handles.optimizeAx = ax5opt;
    fig.UserData.handles.optimizeVisPanel = visPanel5;
    fig.UserData.handles.optimizeHtml = h5;
    fig.UserData.handles.optimizeLeft = h5;
    fig.UserData.handles.optimizeRight = h5;

    h5.HTMLEventReceivedFcn = @(src, ev) handleOptimizeEvent(src, ev, fig, ax5opt);

    %% ====================================================================
    %  STAGE 6 — Visualize (1D spectra / 2D maps / 3D volumes)
    %  ====================================================================
    tab6 = uitab(tabGroup, "Title", "🌌 6 Visualize", "BackgroundColor", tabColors);
    [h6, visPanel6] = buildTabLayout(tab6, "visualize_tab.html");
    visPanel6.AutoResizeChildren = "off";
    visPanel6.SizeChangedFcn = @(~, ~) resizeVisualizePanel(fig);

    % Pixel-unit tab group resized explicitly (deferred layout in uitabs)
    visTabGroup6 = uitabgroup(visPanel6, ...
        "Units", "pixels", ...
        "Position", [1, 1, max(10, round(visPanel6.Position(3))), max(10, round(visPanel6.Position(4)))]);

    tab6a = uitab(visTabGroup6, "Title", "1D Spectra", "BackgroundColor", [3, 0, 51]/255);
    ax6a = createDarkAxes(tab6a, "Wavelength (nm)", "Metric value", "1D Spectra");

    tab6b = uitab(visTabGroup6, "Title", "2D Map", "BackgroundColor", [3, 0, 51]/255);
    ax6b = createDarkAxes(tab6b, "Period (nm)", "Radius (nm)", "2D Map");

    tab6c = uitab(visTabGroup6, "Title", "3D Volume", "BackgroundColor", [3, 0, 51]/255);
    viewer6 = viewer3d(tab6c, ...
        "Units", "normalized", ...
        "Position", [0 0 1 1], ...
        "BackgroundColor", [2, 0, 35]/255, "BackgroundGradient", "off");

    fig.UserData.handles.mainTabGroup      = tabGroup;
    fig.UserData.handles.visualizeHtml     = h6;
    fig.UserData.handles.visualizeTab      = tab6;
    fig.UserData.handles.visualizePanel    = visPanel6;
    fig.UserData.handles.visualizeTabGroup = visTabGroup6;
    fig.UserData.handles.visualizeTab1D    = tab6a;
    fig.UserData.handles.visualizeTab2D    = tab6b;
    fig.UserData.handles.visualizeTab3D    = tab6c;
    fig.UserData.handles.visualizeAx1D     = ax6a;
    fig.UserData.handles.visualizeAx2D     = ax6b;
    fig.UserData.handles.visualizeViewer   = viewer6;

    visController = VisualizeController(session, fig, h6, ax6a, ax6b, viewer6);
    fig.UserData.handles.visController     = visController;

    % Transient render state (never written to the database)
    fig.UserData.visualize = struct( ...
        "dataPredictor", [], "dataPredictorKey", "", ...
        "traces", emptyVisualizeTraces());

    h6.HTMLEventReceivedFcn = @(src, ev) handleVisualizeEvent(src, ev, fig);
    visTabGroup6.SelectionChangedFcn = @(src, ev) handleVisSubTabSelection(src, ev, fig);

    %% Store all HTML handles -------------------------------------------------
    fig.UserData.handles.htmlPanels = [h0, h1, h2, h3, h4, h5, h6, consoleHtml];

    %% Ensure Stage 0 Database tab is the initially selected tab --------------
    tabGroup.SelectedTab = tab0;

    %% Load colormap once for reuse -------------------------------------------
    loadCustomColormap(fig);

    %% Attempt RI auto-load ---------------------------------------------------
    loadRefractiveIndexData(fig);

    %% Attempt DB auto-load ---------------------------------------------------
    dbCandidates = [
        string(fullfile(workFolder, "database.mat")), ...
        string(fullfile(workFolder, "Database", "database.mat")), ...
        string(fullfile(workFolder, "..", "Database", "database.mat")), ...
        string(fullfile(fileparts(workFolder), "Database", "database.mat"))
    ];
    defaultDb = "";
    for k = 1:numel(dbCandidates)
        if isfile(dbCandidates(k))
            defaultDb = dbCandidates(k);
            loadDbFile(fig, defaultDb);
            break;
        end
    end

    %% Startup console greeting -----------------------------------------------
    logToConsole(fig, sprintf("%s computational engine initialized (%s · Multi-Analyte Engine + OKHSL Suite). Ready.", verInfo.DisplayTitle, verInfo.Codename), "system");
    logToConsole(fig, sprintf("Working directory: %s", workFolder), "info");
    if defaultDb ~= ""
        logToConsole(fig, sprintf("Auto-loaded workspace database: %s", defaultDb), "success");
    else
        logToConsole(fig, "No workspace database found. Stage 0 — Database is ready to load or create one.", "info");
    end
    fprintf("☄️ ASSTEROID inverse design computational engine ready.\n");
    fprintf("Working directory: %s\n", workFolder);

    if nargout < 1
        clear figOut;
    end
end

function handleDatabaseEvent(~, event, fig)
%handleDatabaseEvent  Dispatch events from Stage 0 Database HTML panel.
    if interceptCommonEvents(fig, event), return; end
    if isfield(fig.UserData, "handles") && isfield(fig.UserData.handles, "dbController") ...
            && ~isempty(fig.UserData.handles.dbController)
        fig.UserData.handles.dbController.handleEvent(event.HTMLEventName, event.HTMLEventData);
    end
end

function loadDbFile(fig, dbPath)
%loadDbFile  Load a database .mat file into the app state using DatabaseEngine.
    reporter = @(msg, type) sendDbLogMessage(fig, msg, type);
    [db, info] = DatabaseEngine.loadDatabase(dbPath, reporter);

    fig.UserData.db = db;
    fig.UserData.dbFile = string(dbPath);
    fig.UserData.dbDirty = false;

    % Cache model into visExport if db has populated Model
    if isfield(fig.UserData.db, "Model") && isstruct(fig.UserData.db.Model)
        if isfield(fig.UserData.db.Model, "Model") && isstruct(fig.UserData.db.Model.Model)
            fig.UserData.visExport.model = fig.UserData.db.Model.Model;
            fig.UserData.visExport.modelLoaded = true;
        elseif isfield(fig.UserData.db.Model, "Net") && ~isempty(fig.UserData.db.Model.Net)
            fig.UserData.visExport.model = fig.UserData.db.Model;
            fig.UserData.visExport.modelLoaded = true;
        end
    end

    % Cache RI into visExport if db has populated RI
    if isfield(fig.UserData.db, "RI") && isstruct(fig.UserData.db.RI)
        fig.UserData.visExport.ri = resolveRefractiveIndexStruct(fig);
    end

    % Update workDir from db if available and folder exists on disk
    if isfield(fig.UserData.db, "Global") && isfield(fig.UserData.db.Global, "WorkDir") ...
            && strlength(string(fig.UserData.db.Global.WorkDir)) > 0 ...
            && isfolder(string(fig.UserData.db.Global.WorkDir))
        fig.UserData.workDir = string(fig.UserData.db.Global.WorkDir);
    else
        fig.UserData.workDir = string(fileparts(dbPath));
    end

    % Clear and re-resolve active analyte spectrum from loaded DB
    fig.UserData.visExport.analyteSpectrum = struct();
    if isfield(fig.UserData.db, "Global") && isfield(fig.UserData.db.Global, "AnalyteSpectrumFile") ...
            && strlength(string(fig.UserData.db.Global.AnalyteSpectrumFile)) > 0
        [loadedSpec, resolvedPath] = resolveAnalyteSpectrum(fig, FallbackToDefault=false);
        if isfield(loadedSpec, "shift_cm") && ~isempty(loadedSpec.shift_cm)
            fig.UserData.visExport.analyteSpectrum = loadedSpec;
            if strlength(resolvedPath) > 0
                fig.UserData.db.Global.AnalyteSpectrumFile = resolvedPath;
            end
        end
    end

    % Sync with AssteroidSession if available
    if isfield(fig.UserData, "session") && ~isempty(fig.UserData.session) && isvalid(fig.UserData.session)
        fig.UserData.session.db = fig.UserData.db;
        fig.UserData.session.dbFile = string(dbPath);
        fig.UserData.session.dbDirty = false;
        fig.UserData.session.workDir = fig.UserData.workDir;
        fig.UserData.session.analyteSpectrum = fig.UserData.visExport.analyteSpectrum;
        if isfield(db, "Model") && isstruct(db.Model) && ...
                ((isfield(db.Model, "Model") && ~isempty(db.Model.Model)) || ...
                 (isfield(db.Model, "Net") && ~isempty(db.Model.Net)))
            fig.UserData.session.modelLoaded = true;
        end
        if isfield(db, "RI") && isstruct(db.RI) && isfield(db.RI, "lambda") && ~isempty(db.RI.lambda)
            fig.UserData.session.riLoaded = true;
        end
    end

    if isfield(fig.UserData, "handles") && isfield(fig.UserData.handles, "mainTabGroup") && ...
       isfield(fig.UserData.handles, "dbTab") && isvalid(fig.UserData.handles.dbTab)
        fig.UserData.handles.mainTabGroup.SelectedTab = fig.UserData.handles.dbTab;
    end

    if isfield(fig.UserData, "handles") && isfield(fig.UserData.handles, "dbHtml") ...
            && isvalid(fig.UserData.handles.dbHtml)
        sendEventToHTMLSource(fig.UserData.handles.dbHtml, "LoadComplete", ...
            sprintf("Database loaded: %s (%.2f s, %s)", dbPath, info.elapsed, info.sizeString));
    end

    broadcastDbStatus(fig);
end

function saveDbFile(fig)
%saveDbFile  Persist the in-memory db struct to disk using DatabaseEngine.
    if fig.UserData.dbFile == ""
        error("saveDbFile:NoPath", "No save path set. Use Save As first.");
    end

    reporter = @(msg, type) sendDbLogMessage(fig, msg, type);
    info = DatabaseEngine.saveDatabase(fig.UserData.db, fig.UserData.dbFile, reporter);

    fig.UserData.dbDirty = false;
    if isfield(fig.UserData, "session") && ~isempty(fig.UserData.session) && isvalid(fig.UserData.session)
        fig.UserData.session.dbDirty = false;
    end

    if isfield(fig.UserData.handles, "dbHtml") && isvalid(fig.UserData.handles.dbHtml)
        sendEventToHTMLSource(fig.UserData.handles.dbHtml, "SaveComplete", ...
            sprintf("Database saved in %.2f s (Size: %s, %.1f MB/s).", ...
                info.elapsed, info.sizeString, info.rateMBs));
    end

    broadcastDbStatus(fig);
end

function sendDbLogMessage(fig, msg, ~)
%sendDbLogMessage  Forward database engine log notifications to UI panels.
    if ~isvalid(fig), return; end
    logToConsole(fig, string(msg), "info");
    if isfield(fig.UserData, "handles") && isfield(fig.UserData.handles, "htmlPanels")
        panels = fig.UserData.handles.htmlPanels;
        for i = 1:numel(panels)
            if isvalid(panels(i))
                try
                    sendEventToHTMLSource(panels(i), "Progress", ...
                        struct("message", string(msg), "fraction", []));
                catch
                end
            end
        end
    end
    fprintf("[DatabaseEngine] %s\n", msg);
end

function markDbDirty(fig)
%markDbDirty  Flag the database as having unsaved changes.
    fig.UserData.dbDirty = true;
    if isfield(fig.UserData, "session") && ~isempty(fig.UserData.session) && isvalid(fig.UserData.session)
        fig.UserData.session.db = fig.UserData.db;
        fig.UserData.session.dbDirty = true;
    end
    broadcastDbStatus(fig);
end

function broadcastDbStatus(fig)
%broadcastDbStatus  Push DB status to all HTML panels.
    if ~isvalid(fig), return; end
    status = buildDbStatusStruct(fig);

    % Update the database tab itself
    if isfield(fig.UserData.handles, "dbHtml") && isvalid(fig.UserData.handles.dbHtml)
        sendEventToHTMLSource(fig.UserData.handles.dbHtml, "DbStatus", status);
    end

    % Send auto-fill data to pipeline tabs
    if isfield(fig.UserData.handles, "htmlPanels")
        autoFill = buildAutoFillStruct(fig, status);
        panels = fig.UserData.handles.htmlPanels;
        for i = 1:numel(panels)
            if isvalid(panels(i))
                if isfield(fig.UserData.handles, "dbHtml") && panels(i) == fig.UserData.handles.dbHtml
                    continue;
                end
                sendEventToHTMLSource(panels(i), "DbAutoFill", autoFill);
                sendEventToHTMLSource(panels(i), "DbStatus", status);
            end
        end
    end
end

function status = buildDbStatusStruct(fig)
%buildDbStatusStruct  Build a struct summarizing the current DB state.
    db = fig.UserData.db;
    hasSess = isfield(fig.UserData, "session") && ~isempty(fig.UserData.session) ...
        && isvalid(fig.UserData.session);
    if hasSess
        sess = fig.UserData.session;
        if (isempty(db) || ~isstruct(db)) && ~isempty(sess.db) && isstruct(sess.db)
            db = sess.db;
            fig.UserData.db = db;
            fig.UserData.dbFile = sess.dbFile;
            fig.UserData.dbDirty = sess.dbDirty;
            fig.UserData.workDir = sess.workDir;
        elseif isstruct(db)
            sess.db = db;
            sess.dbFile = fig.UserData.dbFile;
            sess.dbDirty = fig.UserData.dbDirty;
            sess.workDir = fig.UserData.workDir;
        end
        status = sess.getStatusStruct();
        activeModel = [];
        if isfield(fig.UserData, "visExport") && isstruct(fig.UserData.visExport) ...
                && isfield(fig.UserData.visExport, "model") && ~isempty(fig.UserData.visExport.model)
            activeModel = fig.UserData.visExport.model;
        end
        mTargets = discoverModelTargetMetrics(db, activeModel);
        if ~isempty(mTargets)
            status.modelTargetNames = cellstr(mTargets);
        end
        if ~isempty(activeModel)
            status.hasModel = true;
        end
        return;
    end

    status = struct( ...
        "dbFile",        fig.UserData.dbFile, ...
        "dbDirty",       fig.UserData.dbDirty, ...
        "projectName",   "", ...
        "authors",       "", ...
        "geometry",      "", ...
        "substrate",     "", ...
        "solver",        "", ...
        "designParams",  {{}}, ...
        "targetMetrics", {{}}, ...
        "autoDesignParams",  {{}}, ...
        "autoTargetMetrics", {{}}, ...
        "description",   "", ...
        "hasSimData",    false, ...
        "simEntries",    0, ...
        "simSpectralMetrics", {{}}, ...
        "defaultTrainMetrics", {{}}, ...
        "modelTargetNames", {{}}, ...
        "hasModel",      false, ...
        "modelFile",     "", ...
        "hasPredictions", false, ...
        "predEntries",   0, ...
        "hasInterp",     false, ...
        "interpEntries", 0, ...
        "hasRI",         false, ...
        "hasAnalyte",    false, ...
        "analyteFile",   "", ...
        "analyteLibrary", {cell(0, 1)}, ...
        "analyteKeys",   {{}}, ...
        "predAnalyteKeys", {{}}, ...
        "simAnalyteKeys", {{}}, ...
        "hasOptima",     false, ...
        "optimaCount",   0, ...
        "workDir",       fig.UserData.workDir, ...
        "simFile",       "");

    if ~isstruct(db), return; end

    % Global metadata
    if isfield(db, "Global")
        g = db.Global;
        if isfield(g, "ProjectName"), status.projectName = string(g.ProjectName); end
        if isfield(g, "Authors"),     status.authors     = string(g.Authors);     end
        if isfield(g, "Geometry"),    status.geometry    = string(g.Geometry);    end
        if isfield(g, "Substrate"),   status.substrate   = string(g.Substrate);   end
        if isfield(g, "Solver"),      status.solver      = string(g.Solver);      end
        if isfield(g, "DesignParams") && ~isempty(g.DesignParams)
            dp = strtrim(string(g.DesignParams(:)'));
            dp = dp(strlength(dp) > 0);
            status.designParams = cellstr(dp);
        end
        if isfield(g, "TargetMetrics") && ~isempty(g.TargetMetrics)
            tm = strtrim(string(g.TargetMetrics(:)'));
            tm = tm(strlength(tm) > 0);
            status.targetMetrics = cellstr(tm);
        end
        if isfield(g, "Description"), status.description = string(g.Description); end
        if isfield(g, "SimFile"),     status.simFile      = string(g.SimFile);    end
    end

    try
        meta = summarizeProjectMetadata(db);
        status.autoDesignParams  = cellstr(meta.designParams);
        status.autoTargetMetrics = cellstr(meta.targetMetrics);
        if isempty(status.designParams) && ~isempty(meta.designParams)
            status.designParams = cellstr(meta.designParams);
        end
        if isempty(status.targetMetrics) && ~isempty(meta.targetMetrics)
            status.targetMetrics = cellstr(meta.targetMetrics);
        end
    catch
    end

    % Sim branch
    if isfield(db, "Sim") && isstruct(db.Sim)
        n = structRowCount(db.Sim);
        status.simEntries = n;
        status.hasSimData = n > 0;
        if status.hasSimData
            [specAll, specDef] = discoverSimSpectralMetrics(db.Sim);
            if ~isempty(specAll)
                status.simSpectralMetrics = cellstr(specAll);
            end
            if ~isempty(specDef)
                status.defaultTrainMetrics = cellstr(specDef);
            end
        end
    end

    if isempty(status.defaultTrainMetrics) && ~isempty(status.targetMetrics)
        status.defaultTrainMetrics = status.targetMetrics;
    end

    % Model branch
    if isfield(db, "Model") && isstruct(db.Model)
        m = db.Model;
        hasNet = (isfield(m, "Net") && ~isempty(m.Net)) || ...
                 (isfield(m, "Model") && ~isempty(m.Model));
        hasNetFile = isfield(m, "NetFile") && strlength(string(m.NetFile)) > 0;
        status.hasModel = hasNet || hasNetFile;
        if hasNetFile
            status.modelFile = string(m.NetFile);
        end
    end

    activeModel = [];
    if isfield(fig.UserData, "visExport") && isstruct(fig.UserData.visExport) ...
            && isfield(fig.UserData.visExport, "model") && ~isempty(fig.UserData.visExport.model)
        activeModel = fig.UserData.visExport.model;
    end
    mTargets = discoverModelTargetMetrics(db, activeModel);
    if ~isempty(mTargets)
        status.modelTargetNames = cellstr(mTargets);
    end

    % Predictions branch
    if isfield(db, "Pred") && isstruct(db.Pred)
        n = structRowCount(db.Pred);
        status.predEntries = n;
        status.hasPredictions = n > 0;
    end

    % Interpolation branch (gridded resample of db.Sim)
    if isfield(db, "Interp") && isstruct(db.Interp)
        n = structRowCount(db.Interp);
        status.interpEntries = n;
        status.hasInterp = n > 0;
    end

    % RI branch
    if isfield(db, "RI") && isstruct(db.RI)
        hasLambda = isfield(db.RI, "lambda") && ~isempty(db.RI.lambda);
        status.hasRI = hasLambda;
    end

    % Analyte spectrum
    if isfield(db, "Global") && isfield(db.Global, "AnalyteSpectrumFile") ...
            && strlength(string(db.Global.AnalyteSpectrumFile)) > 0
        status.hasAnalyte = true;
        status.analyteFile = string(db.Global.AnalyteSpectrumFile);
    end

    % Optima branch
    if isfield(db, "Optima") && isstruct(db.Optima) && isfield(db.Optima, "period")
        nOpt = numel(db.Optima.period);
        status.hasOptima = nOpt > 0;
        status.optimaCount = nOpt;
    end
end

function af = buildAutoFillStruct(~, status)
%buildAutoFillStruct  Build the auto-fill payload for pipeline tabs.
    af = struct( ...
        "workDir",    status.workDir, ...
        "modelFile",  status.modelFile, ...
        "simFile",    status.simFile);

    % Derive simFile basename for rawDataFiles in training tab
    if strlength(status.simFile) > 0
        [~, name, ext] = fileparts(status.simFile);
        af.simFileBasename = name + ext;
    else
        af.simFileBasename = "";
    end
end

function [modelFile, riCsvFile, dataFile, predictionFile] = resolveDbPaths(fig)
%resolveDbPaths  Thin delegate — see resolveDbBranchPaths.
    db = fig.UserData.db;
    if (isempty(db) || ~isstruct(db)) && isfield(fig.UserData, "session") ...
            && ~isempty(fig.UserData.session) && isvalid(fig.UserData.session) ...
            && ~isempty(fig.UserData.session.db) && isstruct(fig.UserData.session.db)
        db = fig.UserData.session.db;
        fig.UserData.db = db;
    end
    [modelFile, riCsvFile, dataFile, predictionFile] = resolveDbBranchPaths(db, fig.UserData.workDir);
end

function [ok, model, ri] = ensureVisExportModelAndRi(fig, src, reporter)
%ensureVisExportModelAndRi Ensure both trained model and RI are loaded and valid.
    ok = false;
    model = [];
    ri = [];
    if isempty(fig) || ~isvalid(fig) || ~isstruct(fig.UserData)
        return;
    end
    workDir = fig.UserData.workDir;
    [modelFile, riCsvFile, ~, ~] = resolveDbPaths(fig);
    ve = fig.UserData.visExport;

    % 1. Resolve RI
    ri = resolveRefractiveIndexStruct(fig, riCsvFile);
    ve.ri = ri;

    % 2. Resolve Model
    if isfield(ve, "model") && isstruct(ve.model) && isfield(ve.model, "net") && ~isempty(ve.model.net)
        model = ve.model;
    elseif isfield(fig.UserData.db, "Model") && isstruct(fig.UserData.db.Model) ...
            && isfield(fig.UserData.db.Model, "Model") && isstruct(fig.UserData.db.Model.Model) ...
            && isfield(fig.UserData.db.Model.Model, "net")
        model = fig.UserData.db.Model.Model;
    elseif isfield(fig.UserData.db, "Model") && isstruct(fig.UserData.db.Model) ...
            && isfield(fig.UserData.db.Model, "Net") && ~isempty(fig.UserData.db.Model.Net)
        if isstruct(fig.UserData.db.Model.Net) && isfield(fig.UserData.db.Model.Net, "net")
            model = fig.UserData.db.Model.Net;
        else
            model = struct("net", fig.UserData.db.Model.Net);
            if isfield(fig.UserData.db.Model, "TargetNames") && ~isempty(fig.UserData.db.Model.TargetNames)
                model.targetNames = cellstr(fig.UserData.db.Model.TargetNames);
            end
        end
    else
        % Try loading from file
        reporter.start("LoadModel");
        mfPath = resolvePath(modelFile, workDir);
        if ~isfile(mfPath)
            reporter.fail("LoadModel", "Model file not found: " + mfPath);
            if ~isempty(src)
                sendEventToHTMLSource(src, "VisError", "Model file not found: " + mfPath);
            end
            return;
        end
        try
            [model, loadedRi] = loadAndValidateModel( ...
                ModelFile=mfPath, RiCsvFile=riCsvFile, Ri=ri, Reporter=reporter);
            if ~isstruct(ri) || ~isfield(ri, "nFunc")
                ri = loadedRi;
                ve.ri = ri;
            end
            reporter.complete("LoadModel", "Model loaded.");
        catch ME
            reporter.fail("LoadModel", "Failed to load model: " + string(ME.message));
            if ~isempty(src)
                sendEventToHTMLSource(src, "VisError", "Failed to load model: " + string(ME.message));
            end
            return;
        end
    end

    % Validate and decorate model
    if isempty(model) || ~isfield(model, "net")
        reporter.fail("LoadModel", "No valid neural network model found in database or file.");
        if ~isempty(src)
            sendEventToHTMLSource(src, "VisError", "No valid model found in database or file. Train a model in Stage 3 or load one in Stage 0.");
        end
        return;
    end

    model = ensureModelFlags(model);
    if ~isfield(model, "targetNames") || isempty(model.targetNames)
        model.targetNames = {'Absorptance', 'EF_vol', 'EF_surf'};
    end
    if isstring(model.targetNames)
        model.targetNames = cellstr(model.targetNames);
    end

    % Normalize and denormalize fallback handles if missing
    if (~isfield(model, "normalize") || isempty(model.normalize))
        featureLogMask = [true, true, true, false, false];
        if isfield(model, "FeatureLogTransform") && ~model.FeatureLogTransform
            featureLogMask = false(1, 5);
        end
        model.normalize = @(Xraw) localNormalizeModelFeatures(Xraw, featureLogMask);
    end
    if (~isfield(model, "denormalize") || isempty(model.denormalize))
        targetLogTransform = true;
        if isfield(model, "TargetLogTransform")
            targetLogTransform = model.TargetLogTransform;
        end
        model.denormalize = @(Ytrans) localDenormalizeModelTargets(Ytrans, targetLogTransform);
    end

    % Final check on RI: if still missing nFunc, fallback to default
    if isempty(ri) || ~isstruct(ri) || ~isfield(ri, "nFunc") || ~isfield(ri, "kFunc")
        ri = getDefaultRefractiveIndex(WavelengthUnit="um");
        ve.ri = ri;
    end

    ve.model = model;
    ve.ri = ri;
    ve.modelLoaded = true;
    fig.UserData.visExport = ve;
    ok = true;
end

function Xnorm = localNormalizeModelFeatures(Xraw, featureLogMask)
    if isempty(Xraw), Xnorm = Xraw; return; end
    Xnorm = Xraw;
    if any(featureLogMask)
        for col = 1:min(size(Xraw, 2), numel(featureLogMask))
            if featureLogMask(col) && all(Xraw(:, col) > 0)
                % Natural log: prepare_training_dataset/transformFeatures uses log().
                Xnorm(:, col) = log(Xraw(:, col));
            end
        end
    end
end

function Yraw = localDenormalizeModelTargets(Ytrans, targetLogTransform)
    if isempty(Ytrans), Yraw = Ytrans; return; end
    if targetLogTransform
        Yraw = 10.^Ytrans;
    else
        Yraw = Ytrans;
    end
end

function handleMainTabSelection(~, ev, fig)
%handleMainTabSelection  Ensure deferred-layout tabs expand properly on switch.
    drawnow;
    resizeVisualizePanel(fig);
    broadcastDbStatus(fig);
    if nargin >= 2 && ~isempty(ev) && isprop(ev, "NewValue") && ~isempty(ev.NewValue)
        tabTitle = string(ev.NewValue.Title);
        logToConsole(fig, sprintf("Switched to %s", tabTitle), "system");
        if contains(tabTitle, "Visualize") || contains(tabTitle, "6")
            if isfield(fig.UserData, "handles") && isfield(fig.UserData.handles, "visController") ...
                    && ~isempty(fig.UserData.handles.visController)
                try fig.UserData.handles.visController.sendBranchInfo(); catch; end
            end
        end
    end
end

function handleVisSubTabSelection(~, ev, fig)
%handleVisSubTabSelection  Synchronize active sub-tab (1D/2D/3D) to HTML panel.
    if isempty(fig) || ~isvalid(fig) || isempty(ev) || ~isprop(ev, "NewValue") || isempty(ev.NewValue)
        return;
    end
    h = fig.UserData.handles;
    if ~isfield(h, "visualizeHtml") || ~isvalid(h.visualizeHtml), return; end
    subTab = ev.NewValue;
    mode = "1d";
    if isfield(h, "visualizeTab2D") && subTab == h.visualizeTab2D
        mode = "2d";
    elseif isfield(h, "visualizeTab3D") && subTab == h.visualizeTab3D
        mode = "3d";
    end
    try
        sendEventToHTMLSource(h.visualizeHtml, "SetVisMode", struct("mode", mode));
    catch
    end
end

function ax = createDarkAxes(parent, xLabel, yLabel, titleStr)
%createDarkAxes  uiaxes with the app's dark styling.
    ax = uiaxes(parent, "Units", "normalized", "Position", [0.05 0.05 0.9 0.9]);
    styleDarkAxes(ax, xLabel, yLabel, titleStr);
end

function [h, visPanel] = buildTabLayout(parentTab, htmlFile)
%buildTabLayout Create the standard left-HTML / right-vis split.
    grid = uigridlayout(parentTab, [1 2]);
    grid.ColumnWidth = {420, "1x"};
    grid.Padding = [0 0 0 0]; grid.ColumnSpacing = 0;
    grid.BackgroundColor = parentTab.BackgroundColor;

    % HTML control panel
    h = uihtml(grid);
    h.Layout.Column = 1;
    h.HTMLSource = fullfile(fileparts(mfilename("fullpath")), htmlFile);

    % Visualization panel
    visPanel = uipanel(grid, ...
        "BackgroundColor", [2, 0, 35]/255, ...
        "BorderType", "none");
    visPanel.Layout.Column = 2;
end

function [h, visPanel] = buildImportTabLayout(parentTab, htmlFile)
%buildImportTabLayout  Full-width HTML for the Import tab.
%   The import tab's HTML contains its own two-column flex layout
%   (control-panel on the left, data-preview on the right).
%   The visPanel is kept as a minimal column for post-import QA plots;
%   it starts hidden and can be shown/resized after import completes.
    grid = uigridlayout(parentTab, [1 1]);
    grid.ColumnWidth = {"1x"};
    grid.Padding = [0 0 0 0]; grid.ColumnSpacing = 0;
    grid.BackgroundColor = parentTab.BackgroundColor;

    % Full-width HTML component (contains its own left/right layout)
    h = uihtml(grid);
    h.Layout.Column = 1;
    h.HTMLSource = fullfile(fileparts(mfilename("fullpath")), htmlFile);

    % Create a visPanel for QA plots — hidden by default.
    % runImportPipeline can show this by adjusting grid.ColumnWidth.
    visPanel = uipanel(parentTab, ...
        "BackgroundColor", [2, 0, 35]/255, ...
        "BorderType", "none", ...
        "Visible", "off");
end

function varargout = buildOptimizeTabLayout(parentTab, htmlFile)
%buildOptimizeTabLayout Create unified left-settings/results panel and right-visualization axes.
    grid = uigridlayout(parentTab, [1 2]);
    grid.ColumnWidth = {480, "1x"};
    grid.Padding = [0 0 0 0];
    grid.ColumnSpacing = 0;
    grid.BackgroundColor = parentTab.BackgroundColor;

    htmlPath = fullfile(fileparts(mfilename("fullpath")), htmlFile);

    hUnified = uihtml(grid);
    hUnified.Layout.Column = 1;
    hUnified.HTMLSource = htmlPath;
    hUnified.Data = struct("mode", "unified");

    visPanel = uipanel(grid, ...
        "BackgroundColor", [2, 0, 35]/255, ...
        "BorderType", "none");
    visPanel.Layout.Column = 2;

    if nargout >= 3
        varargout = {hUnified, hUnified, visPanel};
    else
        varargout = {hUnified, visPanel};
    end
end

function logToConsole(fig, message, level, ~)
    if isempty(fig) || ~isvalid(fig), return; end
    if nargin < 2 || isempty(message), message = ""; end
    if nargin < 3 || isempty(level), level = "info"; end
    
    entry = struct( ...
        "message", string(message), ...
        "level", string(level), ...
        "timestamp", char(datetime('now', 'Format', 'HH:mm:ss')));
    
    if ~isfield(fig.UserData, "consoleBuffer")
        fig.UserData.consoleBuffer = {};
    end
    fig.UserData.consoleBuffer{end+1} = entry;
    if numel(fig.UserData.consoleBuffer) > 200
        fig.UserData.consoleBuffer(1) = [];
    end

    if isfield(fig.UserData, "consoleClientReady") && fig.UserData.consoleClientReady && ...
       isfield(fig.UserData, "handles") && isfield(fig.UserData.handles, "consoleHtml") && ...
       isvalid(fig.UserData.handles.consoleHtml)
        try
            sendEventToHTMLSource(fig.UserData.handles.consoleHtml, "ConsoleLog", entry);
        catch
        end
    end
end

function updateConsoleProgress(fig, percent, message, ~, metrics)
    if isempty(fig) || ~isvalid(fig), return; end
    if nargin < 2 || isempty(percent), percent = 0; end
    if nargin < 3 || isempty(message), message = ""; end
    if nargin < 5 || isempty(metrics), metrics = struct(); end
    if isfield(fig.UserData, "handles") && isfield(fig.UserData.handles, "consoleHtml") && ...
       isvalid(fig.UserData.handles.consoleHtml)
        try
            payload = struct( ...
                "percent", round(double(percent)), ...
                "message", string(message));
            if isstruct(metrics) && ~isempty(fieldnames(metrics))
                payload.metrics = metrics;
            end
            sendEventToHTMLSource(fig.UserData.handles.consoleHtml, "ConsoleProgress", payload);
        catch
        end
    end
    msgStr = string(message);
    if strlength(msgStr) > 0 && ~startsWith(msgStr, "Epoch", "IgnoreCase", true) && msgStr ~= "Complete!"
        logToConsole(fig, msgStr, "info");
    end
end

function handleConsoleEvent(~, ev, fig)
    if isempty(fig) || ~isvalid(fig), return; end
    if ~isprop(ev, "HTMLEventName") && ~isfield(ev, "HTMLEventName"), return; end
    eventName = string(ev.HTMLEventName);
    data = ev.HTMLEventData;
    switch eventName
        case "StopProcessRequest"
            requestProcessStop(fig);
        case {"SavePlotFigRequest", "SavePlotFig", "ExportPlotFig"}
            saveCurrentTabPlotFig(fig);
        case "ToggleConsoleHeight"
            if isfield(data, "height") && isfield(fig.UserData, "handles") && ...
               isfield(fig.UserData.handles, "mainGrid") && isvalid(fig.UserData.handles.mainGrid)
                h = data.height;
                fig.UserData.handles.mainGrid.RowHeight = {"1x", h};
            end
        case {"ClientReady", "ConsoleReady"}
            wasReady = isfield(fig.UserData, "consoleClientReady") && fig.UserData.consoleClientReady;
            fig.UserData.consoleClientReady = true;
            pollConsoleDiary(fig);
            if ~wasReady && isfield(fig.UserData, "consoleBuffer") && ~isempty(fig.UserData.consoleBuffer) && ...
               isfield(fig.UserData.handles, "consoleHtml") && isvalid(fig.UserData.handles.consoleHtml)
                cHtml = fig.UserData.handles.consoleHtml;
                for k = 1:numel(fig.UserData.consoleBuffer)
                    try
                        sendEventToHTMLSource(cHtml, "ConsoleLog", fig.UserData.consoleBuffer{k});
                    catch
                    end
                end
            end
    end
end

function initConsoleDiary(fig)
%initConsoleDiary  Start capturing MATLAB console stdout to live stream into console panel.
    try
        pidVal = matlabProcessID();
    catch
        pidVal = 0;
    end
    diaryFile = fullfile(tempdir, sprintf("assteroid_console_%d_%d.log", ...
        pidVal, round(posixtime(datetime('now'))*1000)));
    if isfile(diaryFile), try delete(diaryFile); catch; end; end
    diary(diaryFile);
    diary on;
    fig.UserData.consoleDiary = struct("file", diaryFile, "lastPos", 0);
    fig.UserData.consoleClientReady = false;
    fig.UserData.consoleBuffer = {};
    tConsole = timer("ExecutionMode", "fixedRate", "Period", 0.40, "BusyMode", "drop", ...
        "TimerFcn", @(~, ~) pollConsoleDiary(fig));
    fig.UserData.handles.consoleTimer = tConsole;
    start(tConsole);
end

function pollConsoleDiary(fig)
%pollConsoleDiary  Read new bytes from session diary and forward to console UI.
    if isempty(fig) || ~isvalid(fig), return; end
    if ~isfield(fig.UserData, "consoleDiary") || ~isfield(fig.UserData.handles, "consoleHtml"), return; end
    cHtml = fig.UserData.handles.consoleHtml;
    if isempty(cHtml) || ~isvalid(cHtml), return; end
    dFile = fig.UserData.consoleDiary.file;
    if ~isfile(dFile), return; end
    if ~isfield(fig.UserData, "consoleClientReady") || ~fig.UserData.consoleClientReady
        return;
    end
    % Yield during active computational workflows (training/optimization) to prevent
    % file lock contention on diary log and CEF event queue congestion.
    if isProcessRunning(fig)
        return;
    end
    try
        fInfo = dir(dFile);
        curBytes = fInfo.bytes;
        lastPos = fig.UserData.consoleDiary.lastPos;
        if curBytes > lastPos
            % Cap huge backlogs accumulated during long processes (max 32 KB per poll)
            maxChunk = 32768;
            if (curBytes - lastPos) > maxChunk
                lastPos = curBytes - maxChunk;
            end
            fid = fopen(dFile, "r");
            if fid > 0
                fseek(fid, lastPos, "bof");
                newChars = fread(fid, curBytes - lastPos, "*char")';
                fig.UserData.consoleDiary.lastPos = curBytes;
                fclose(fid);
                if ~isempty(newChars)
                    % Filter out internal CEF / uihtml warnings to permanently prevent feedback loops
                    if contains(newChars, "uihtml", "IgnoreCase", true) && ...
                       (contains(newChars, "ErrorOccuredInHTMLSource") || contains(newChars, "unsupported functionality"))
                        newChars = regexprep(newChars, '\[?\s*Warning:[^\n]*uihtml[^\n]*\n?', '');
                    end
                    if ~isempty(strtrim(newChars))
                        sendEventToHTMLSource(cHtml, "RawConsoleStream", struct("text", string(newChars)));
                    end
                end
            end
        end
    catch
    end
end

function cleanupConsole(fig)
%cleanupConsole  Stop timer, disable diary, and remove temporary session log.
    if isempty(fig), return; end
    try
        if isfield(fig.UserData, "handles") && isfield(fig.UserData.handles, "consoleTimer")
            t = fig.UserData.handles.consoleTimer;
            if ~isempty(t) && isvalid(t)
                stop(t);
                delete(t);
            end
        end
    catch
    end
    try
        diary off;
        if isfield(fig.UserData, "consoleDiary") && isfield(fig.UserData.consoleDiary, "file")
            dFile = fig.UserData.consoleDiary.file;
            if isfile(dFile)
                delete(dFile);
            end
        end
    catch
    end
end

function savedFile = saveCurrentTabPlotFig(fig, targetFile)
%saveCurrentTabPlotFig Export the current plot on the right panel as a MATLAB .fig file.
%
%   savedFile = saveCurrentTabPlotFig(fig) prompts the user via uiputfile
%   and saves the active tab's visualization to a .fig file.
%
%   savedFile = saveCurrentTabPlotFig(fig, targetFile) saves directly to
%   the specified targetFile without prompting (useful for tests/automation).

    savedFile = "";
    if isempty(fig) || ~isvalid(fig), return; end

    h = fig.UserData.handles;
    if ~isfield(h, "mainTabGroup") || isempty(h.mainTabGroup) || ~isvalid(h.mainTabGroup)
        logToConsole(fig, "Cannot export figure: Main tab group is unavailable.", "warning");
        return;
    end

    activeTab = h.mainTabGroup.SelectedTab;
    if isempty(activeTab) || ~isvalid(activeTab)
        logToConsole(fig, "Cannot export figure: No tab is currently selected.", "warning");
        return;
    end

    tabTitle = string(activeTab.Title);
    defaultName = "assteroid_plot.fig";
    targetPanelOrAx = [];

    % Determine target visualization based on active tab
    if isfield(h, "visualizeTab") && isvalid(h.visualizeTab) && activeTab == h.visualizeTab
        % Stage 6: Visualize Tab
        if isfield(h, "visualizeTabGroup") && isvalid(h.visualizeTabGroup)
            subTab = h.visualizeTabGroup.SelectedTab;
            if isfield(h, "visualizeTab1D") && isvalid(h.visualizeTab1D) && subTab == h.visualizeTab1D
                targetPanelOrAx = h.visualizeAx1D;
                defaultName = "assteroid_visualize_1D_spectra.fig";
            elseif isfield(h, "visualizeTab2D") && isvalid(h.visualizeTab2D) && subTab == h.visualizeTab2D
                targetPanelOrAx = h.visualizeAx2D;
                defaultName = "assteroid_visualize_2D_map.fig";
            elseif isfield(h, "visualizeTab3D") && isvalid(h.visualizeTab3D) && subTab == h.visualizeTab3D
                targetPanelOrAx = h.visualizeViewer;
                defaultName = "assteroid_visualize_3D_volume.fig";
            elseif ~isempty(subTab) && isvalid(subTab)
                targetPanelOrAx = subTab;
                defaultName = "assteroid_visualize_plot.fig";
            end
        elseif isfield(h, "visualizePanel") && isvalid(h.visualizePanel)
            targetPanelOrAx = h.visualizePanel;
            defaultName = "assteroid_visualize_plot.fig";
        end

    elseif contains(tabTitle, "Optimize") || contains(tabTitle, "5")
        % Stage 5: Optimize Tab
        if isfield(h, "optimizeAx") && isvalid(h.optimizeAx)
            targetPanelOrAx = h.optimizeAx;
        elseif isfield(h, "optimizeVisPanel") && isvalid(h.optimizeVisPanel)
            targetPanelOrAx = h.optimizeVisPanel;
        end
        defaultName = "assteroid_optimization_landscape.fig";

    elseif contains(tabTitle, "Training") || contains(tabTitle, "3")
        % Stage 3: Training Tab
        if isfield(h, "trainingVisPanel") && isvalid(h.trainingVisPanel)
            targetPanelOrAx = h.trainingVisPanel;
        end
        defaultName = "assteroid_training_results.fig";

    elseif contains(tabTitle, "Sampling") || contains(tabTitle, "2")
        % Stage 2: Adaptive Sampling Tab
        if isfield(h, "samplingAx") && isvalid(h.samplingAx)
            targetPanelOrAx = h.samplingAx;
        elseif isfield(h, "samplingVisPanel") && isvalid(h.samplingVisPanel)
            targetPanelOrAx = h.samplingVisPanel;
        end
        defaultName = "assteroid_sampling_density.fig";

    elseif contains(tabTitle, "Import") || contains(tabTitle, "1")
        % Stage 1: Import Tab
        if isfield(h, "importVisPanel") && isvalid(h.importVisPanel)
            targetPanelOrAx = h.importVisPanel;
        end
        defaultName = "assteroid_import_summary.fig";

    else
        % Fallback for other tabs (Database, Predict, or future extensions)
        panels = findall(activeTab, "Type", "uipanel");
        if ~isempty(panels)
            targetPanelOrAx = panels(end);
        else
            axCandidates = findall(activeTab, "-isa", "matlab.graphics.axis.AbstractAxes");
            if ~isempty(axCandidates)
                targetPanelOrAx = axCandidates(1);
            end
        end
        cleanTitle = regexprep(tabTitle, "[^\w]", "_");
        cleanTitle = regexprep(cleanTitle, "_+", "_");
        defaultName = sprintf("assteroid_%s_plot.fig", cleanTitle);
    end

    if isempty(targetPanelOrAx) || ~isvalid(targetPanelOrAx)
        logToConsole(fig, sprintf("No plot available to export on %s.", tabTitle), "warning");
        return;
    end

    % Collect child graphic objects to export
    if isa(targetPanelOrAx, "matlab.ui.container.Panel") || isa(targetPanelOrAx, "matlab.ui.container.Tab")
        % Container: check for tiledlayout, axes, viewer3d
        tLayouts = findall(targetPanelOrAx, "Type", "tiledlayout");
        axesList = findall(targetPanelOrAx, "-isa", "matlab.graphics.axis.AbstractAxes");
        viewers = findall(targetPanelOrAx, "-isa", "matlab.graphics.shape.Viewer3D");
        allCh = targetPanelOrAx.Children;
        if isempty(tLayouts) && isempty(axesList) && isempty(viewers) && isempty(allCh)
            logToConsole(fig, sprintf("No rendered plot found on %s to export.", tabTitle), "warning");
            return;
        end
        validKids = [];
        for idx = 1:numel(allCh)
            ch = allCh(idx);
            if isa(ch, "matlab.graphics.axis.AbstractAxes") || ...
               isa(ch, "matlab.graphics.illustration.ColorBar") || ...
               isa(ch, "matlab.graphics.illustration.Legend") || ...
               isa(ch, "matlab.graphics.layout.TiledChartLayout") || ...
               isa(ch, "matlab.graphics.shape.Viewer3D") || ...
               isa(ch, "matlab.ui.control.UIAxes")
                validKids = [validKids; ch]; %#ok<AGROW>
            end
        end
        if isempty(validKids)
            validKids = allCh;
        end
        childObjects = validKids;
    elseif isa(targetPanelOrAx, "matlab.graphics.axis.AbstractAxes") || isa(targetPanelOrAx, "matlab.ui.control.UIAxes")
        childObjects = targetPanelOrAx;
        if isprop(targetPanelOrAx, "Parent") && ~isempty(targetPanelOrAx.Parent) && isvalid(targetPanelOrAx.Parent)
            siblings = targetPanelOrAx.Parent.Children;
            for idx = 1:numel(siblings)
                sib = siblings(idx);
                if isa(sib, "matlab.graphics.illustration.ColorBar") && isprop(sib, "Axes") && sib.Axes == targetPanelOrAx
                    childObjects = [childObjects; sib]; %#ok<AGROW>
                elseif isa(sib, "matlab.graphics.illustration.Legend") && isprop(sib, "Axes") && sib.Axes == targetPanelOrAx
                    childObjects = [childObjects; sib]; %#ok<AGROW>
                end
            end
        end
    else
        childObjects = targetPanelOrAx;
    end

    if isempty(childObjects)
        logToConsole(fig, sprintf("No plottable objects found on %s to export.", tabTitle), "warning");
        return;
    end

    % Determine destination file
    if nargin < 2 || isempty(targetFile) || targetFile == ""
        filter = {"*.fig", "MATLAB Figure (*.fig)"};
        dialogTitle = sprintf("Save %s As MATLAB Figure (.fig)", tabTitle);
        [file, path] = uiputfile(filter, dialogTitle, defaultName);
        if isequal(file, 0) || isequal(path, 0)
            logToConsole(fig, "Figure export canceled by user.", "info");
            return;
        end
        targetFile = fullfile(path, file);
    end

    % Ensure destination folder exists
    [outDir, ~, ~] = fileparts(targetFile);
    if ~isempty(outDir) && ~isfolder(outDir)
        try mkdir(outDir); catch; end
    end

    % Create target figure, match background and colormap, and copy graphics
    newFig = figure("Visible", "off", "Color", [12, 16, 32]/255);
    try
        if isprop(targetPanelOrAx, "BackgroundColor")
            bg = targetPanelOrAx.BackgroundColor;
            if isnumeric(bg) && numel(bg) == 3
                newFig.Color = bg;
            end
        end
    catch
    end

    try
        newFig.ToolBar = "figure";
        newFig.MenuBar = "figure";
    catch
    end

    try
        copyobj(childObjects, newFig);
        try
            if isprop(targetPanelOrAx, "Colormap")
                colormap(newFig, targetPanelOrAx.Colormap);
            elseif isa(targetPanelOrAx, "matlab.graphics.axis.AbstractAxes")
                colormap(newFig, colormap(targetPanelOrAx));
            end
        catch
        end

        savefig(newFig, char(targetFile));
        savedFile = string(targetFile);
        logToConsole(fig, sprintf("Current plot saved as .fig: %s", targetFile), "success");
    catch ME
        logToConsole(fig, sprintf("Failed to save figure: %s", ME.message), "error");
    end

    if isvalid(newFig)
        delete(newFig);
    end
end

function intercepted = interceptCommonEvents(fig, event)
    intercepted = false;
    if isempty(event), return; end
    if ~isprop(event, "HTMLEventName") && ~isfield(event, "HTMLEventName"), return; end
    switch string(event.HTMLEventName)
        case "LogMessage"
            msg = ""; if isfield(event.HTMLEventData, "message"), msg = event.HTMLEventData.message; end
            lvl = "info"; if isfield(event.HTMLEventData, "level"), lvl = event.HTMLEventData.level; end
            stg = ""; if isfield(event.HTMLEventData, "stage"), stg = event.HTMLEventData.stage; end
            logToConsole(fig, msg, lvl, stg);
            intercepted = true;
        case "ProgressUpdate"
            pct = 0; if isfield(event.HTMLEventData, "percent"), pct = event.HTMLEventData.percent; end
            msg = ""; if isfield(event.HTMLEventData, "message"), msg = event.HTMLEventData.message; end
            stg = ""; if isfield(event.HTMLEventData, "stage"), stg = event.HTMLEventData.stage; end
            metrics = []; if isfield(event.HTMLEventData, "metrics"), metrics = event.HTMLEventData.metrics; end
            updateConsoleProgress(fig, pct, msg, stg, metrics);
            intercepted = true;
        case {"StopProcess", "StopProcessRequest"}
            requestProcessStop(fig);
            intercepted = true;
        case {"SavePlotFig", "SavePlotFigRequest", "ExportPlotFig"}
            saveCurrentTabPlotFig(fig);
            intercepted = true;
    end
end

function onAppClose(fig, ~)
%onAppClose Safely tear down active workflows, parallel pool, and close figure.
    if isvalid(fig)
        try requestProcessStop(fig, false); catch, end
        cleanupConsole(fig);
        % A background training worker has just been asked to stop gracefully;
        % keep its pool alive so it can still save the model + recovery file.
        trainingWorkerActive = false;
        try
            tc = fig.UserData.handles.trainingController;
            trainingWorkerActive = ~isempty(tc) && isvalid(tc) && tc.isWorkerActive();
        catch
        end
        if ~trainingWorkerActive
            try
                pool = gcp('nocreate');
                if ~isempty(pool)
                    delete(pool);
                end
            catch
            end
        end
        delete(fig);
    end
end

function requestProcessStop(fig, allowForce)
%requestProcessStop Signal immediate and indefinite termination to all stages.
%   allowForce (default true): a repeated stop request force-cancels a
%   background training worker; false only ever requests a graceful stop.
    if nargin < 2, allowForce = true; end
    if isempty(fig) || ~isvalid(fig), return; end
    setProcessStopRequested(fig, true);
    setTrainingStopRequested(fig, true);
    % Relay to a background (process-worker) training job, if any
    try
        tc = fig.UserData.handles.trainingController;
        if ~isempty(tc) && isvalid(tc) && tc.isWorkerActive()
            if allowForce
                tc.requestWorkerStop();
            else
                tc.forwardStopIfRequested();
            end
        end
    catch
    end
    activeStage = getProcessActiveStage(fig);
    msg = "Stop requested. Terminating ongoing process...";
    if activeStage ~= ""
        msg = sprintf("Stop requested. Terminating %s process...", activeStage);
    end
    broadcastProcessEvent(fig, "ProcessStopAck", struct("stage", activeStage, "message", msg));
    drawnow;
end

function notifyProcessStopped(fig, stageName, message)
%notifyProcessStopped Notify all UI panels that a process was terminated.
    if nargin < 2 || isempty(stageName), stageName = getProcessActiveStage(fig); end
    if nargin < 3 || isempty(message), message = "Process terminated by user."; end
    if isempty(fig) || ~isvalid(fig), return; end
    
    setProcessRunning(fig, false, "");
    setProcessStopRequested(fig, false);
    setTrainingStopRequested(fig, false);
    
    payload = struct("stage", string(stageName), "message", string(message), "terminated", true);
    broadcastProcessEvent(fig, "ProcessStopped", payload);
    
    % Forward stage-specific notifications for backwards compatibility
    stageStr = lower(string(stageName));
    if contains(stageStr, "train")
        broadcastProcessEvent(fig, "TrainStopped", message);
    elseif contains(stageStr, "sampl")
        broadcastProcessEvent(fig, "SamplingStopped", message);
    elseif contains(stageStr, "opt")
        broadcastProcessEvent(fig, "OptimizeStopped", message);
    elseif contains(stageStr, "import")
        broadcastProcessEvent(fig, "ImportStopped", message);
    elseif contains(stageStr, "predict") || contains(stageStr, "vis")
        broadcastProcessEvent(fig, "VisStopped", message);
    end
    drawnow;
end

function broadcastProcessEvent(fig, eventName, payload)
%broadcastProcessEvent Send event to all HTML panels in the app.
    if isempty(fig) || ~isvalid(fig), return; end
    if isfield(fig.UserData, "handles") && isfield(fig.UserData.handles, "htmlPanels")
        panels = fig.UserData.handles.htmlPanels;
        for i = 1:numel(panels)
            if isvalid(panels(i))
                try
                    sendEventToHTMLSource(panels(i), eventName, payload);
                catch
                end
            end
        end
    end
end

function setProcessRunning(fig, value, stageName)
    if isempty(fig) || ~isvalid(fig), return; end
    if ~isfield(fig.UserData, "process") || ~isstruct(fig.UserData.process)
        fig.UserData.process = struct("isRunning", false, "stopRequested", false, "activeStage", "");
    end
    fig.UserData.process.isRunning = logical(value);
    if nargin >= 3
        fig.UserData.process.activeStage = string(stageName);
    elseif ~value
        fig.UserData.process.activeStage = "";
    end
    if value
        fig.UserData.process.stopRequested = false;
        broadcastProcessEvent(fig, "ProcessStatusChanged", struct("status", "running", "stage", string(fig.UserData.process.activeStage)));
    else
        broadcastProcessEvent(fig, "ProcessStatusChanged", struct("status", "idle", "stage", ""));
    end
    if nargin >= 3 && contains(lower(string(stageName)), "train")
        setTrainingRunning(fig, value);
    end
end

function running = isProcessRunning(fig)
    running = false;
    if isempty(fig) || ~isvalid(fig), return; end
    if isfield(fig.UserData, "process") && isstruct(fig.UserData.process) && ...
       isfield(fig.UserData.process, "isRunning")
        running = logical(fig.UserData.process.isRunning);
    end
    if ~running && isfield(fig.UserData, "training") && isstruct(fig.UserData.training) && ...
       isfield(fig.UserData.training, "isRunning")
        running = logical(fig.UserData.training.isRunning);
    end
end

function stage = getProcessActiveStage(fig)
    stage = "";
    if isempty(fig) || ~isvalid(fig), return; end
    if isfield(fig.UserData, "process") && isstruct(fig.UserData.process) && ...
       isfield(fig.UserData.process, "activeStage")
        stage = string(fig.UserData.process.activeStage);
    end
end

function setProcessStopRequested(fig, value)
    if isempty(fig) || ~isvalid(fig), return; end
    if ~isfield(fig.UserData, "process") || ~isstruct(fig.UserData.process)
        fig.UserData.process = struct("isRunning", false, "stopRequested", false, "activeStage", "");
    end
    fig.UserData.process.stopRequested = logical(value);
end

function stopReq = isProcessStopRequested(fig)
    stopReq = false;
    if isempty(fig) || ~isvalid(fig), return; end
    if isfield(fig.UserData, "process") && isstruct(fig.UserData.process) && ...
       isfield(fig.UserData.process, "stopRequested")
        stopReq = logical(fig.UserData.process.stopRequested);
    end
    if ~stopReq && isfield(fig.UserData, "training") && isstruct(fig.UserData.training) && ...
       isfield(fig.UserData.training, "stopRequested")
        stopReq = logical(fig.UserData.training.stopRequested);
    end
end

function handleImportEvent(~, event, fig, ~)
%handleImportEvent  Dispatch events from Stage 1 Import HTML panel.
    if interceptCommonEvents(fig, event), return; end
    if isfield(fig.UserData, "handles") && isfield(fig.UserData.handles, "importController") ...
            && ~isempty(fig.UserData.handles.importController)
        fig.UserData.handles.importController.handleEvent(event.HTMLEventName, event.HTMLEventData);
    end
end

function handleSamplingEvent(~, event, fig)
%handleSamplingEvent  Dispatch events from Stage 2 Sampling HTML panel.
    if interceptCommonEvents(fig, event), return; end
    if isfield(fig.UserData, "handles") && isfield(fig.UserData.handles, "samplingController") ...
            && ~isempty(fig.UserData.handles.samplingController)
        fig.UserData.handles.samplingController.handleEvent(event.HTMLEventName, event.HTMLEventData);
    end
end

function handleTrainingEvent(~, event, fig, ~)
%handleTrainingEvent  Dispatch events from Stage 3 Training HTML panel.
    if interceptCommonEvents(fig, event), return; end
    if isfield(fig.UserData, "handles") && isfield(fig.UserData.handles, "trainingController") ...
            && ~isempty(fig.UserData.handles.trainingController)
        fig.UserData.handles.trainingController.handleEvent(event.HTMLEventName, event.HTMLEventData);
    end
end

function setTrainingRunning(fig, value)
if ~isvalid(fig)
    return
end
if ~isfield(fig.UserData, "training") || ~isstruct(fig.UserData.training)
    fig.UserData.training = struct("isRunning", false, "stopRequested", false);
end
fig.UserData.training.isRunning = logical(value);
if ~logical(value)
    fig.UserData.training.stopRequested = false;
end
end

function setTrainingStopRequested(fig, value)
if ~isvalid(fig)
    return
end
if ~isfield(fig.UserData, "training") || ~isstruct(fig.UserData.training)
    fig.UserData.training = struct("isRunning", false, "stopRequested", false);
end
fig.UserData.training.stopRequested = logical(value);
end

function handleOptimizeEvent(~, event, fig, ~)
%handleOptimizeEvent  Dispatch events from Stage 5 Optimization HTML panel.
    if interceptCommonEvents(fig, event), return; end
    if isfield(fig.UserData, "handles") && isfield(fig.UserData.handles, "optimizeController") ...
            && ~isempty(fig.UserData.handles.optimizeController)
        fig.UserData.handles.optimizeController.handleEvent(event.HTMLEventName, event.HTMLEventData);
    end
end

function handleVisExportEvent(~, event, fig)
%handleVisExportEvent  Dispatch events from Stage 4 Prediction HTML panel.
    if interceptCommonEvents(fig, event), return; end
    if isfield(fig.UserData, "handles") && isfield(fig.UserData.handles, "predController") ...
            && ~isempty(fig.UserData.handles.predController)
        fig.UserData.handles.predController.handleEvent(event.HTMLEventName, event.HTMLEventData);
    end
end

function handleVisualizeEvent(~, event, fig)
%handleVisualizeEvent  Dispatch events from Stage 6 Visualize HTML panel.
    if interceptCommonEvents(fig, event), return; end
    if isfield(fig.UserData, "handles") && isfield(fig.UserData.handles, "visController") ...
            && ~isempty(fig.UserData.handles.visController)
        fig.UserData.handles.visController.handleEvent(event.HTMLEventName, event.HTMLEventData);
    end
end

function openInVisualizeTab(fig, branch, mode)
%openInVisualizeTab  Switch to Stage 6 and preselect a data branch / mode.
    h = fig.UserData.handles;
    if ~isfield(h, "visualizeTab") || isempty(h.visualizeTab) || ~isvalid(h.visualizeTab)
        return;
    end
    h.mainTabGroup.SelectedTab = h.visualizeTab;   % does not fire SelectionChangedFcn
    drawnow;
    resizeVisualizePanel(fig);
    if isfield(h, "visController") && ~isempty(h.visController)
        try h.visController.sendBranchInfo(); catch, end
    end
    sendEventToHTMLSource(h.visualizeHtml, "PreselectBranch", ...
        struct("branch", string(branch), "mode", string(mode)));
end

function t = emptyVisualizeTraces()
%emptyVisualizeTraces  0x0 trace struct used by the 1D spectra view.
    t = struct("lambda", {}, "y", {}, "label", {}, "isDense", {}, "metric", {}, "group", {});
end

function loadCustomColormap(fig)
    cmFile = fullfile(fileparts(mfilename("fullpath")), "..", "..", ...
        "src", "vis", "AssteroidColormap.txt");
    if ~isfile(cmFile)
        cmFile = "AssteroidColormap.txt";
    end
    try
        cmap = loadColormap(cmFile, 256);
    catch
        stops = [0.00 0.08 0.16 0.24 0.32 0.41 0.50 0.59 0.68 0.76 0.84 0.92 1.00];
        rgb = [0.000 0.004 0.090; 0.012 0.000 0.200; 0.031 0.000 0.314; ...
               0.239 0.000 0.439; 0.365 0.000 0.651; 0.498 0.000 0.878; ...
               0.447 0.369 0.757; 0.153 0.573 0.553; 0.282 0.698 0.675; ...
               0.420 0.820 0.796; 0.988 0.851 0.624; 1.000 0.925 0.804; ...
               1.000 0.973 0.922];
        cmap = interp1(stops, rgb, linspace(0, 1, 256), "linear");
    end
    setappdata(fig, "CustomColormap", cmap);
end

function riLoaded = loadRefractiveIndexData(fig)
    riLoaded = false;
    paths = {fullfile(fig.UserData.workDir,"McPeak.csv"), ...
             fullfile(fileparts(mfilename("fullpath")),"McPeak.csv"), ...
             fullfile(pwd,"McPeak.csv")};
    for i = 1:numel(paths)
        if isfile(paths{i})
            try
                ri = load_gold_refractive_index(paths{i},"WavelengthUnit","um");
                if isfield(fig.UserData,"visState")
                    fig.UserData.visState.ri = ri;
                end
                riLoaded = true;
                return
            catch
            end
        end
    end
end
