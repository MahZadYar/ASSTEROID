classdef DatabaseController < handle
% DATABASECONTROLLER Controller for Stage 0 Database Manager.
%
%   Coordinates database loading, atomic saving, tree inspection, branch
%   data loading/clearing, and metadata synchronization between the
%   database_tab.html UI and the AssteroidSession state.
%
%   See also: AssteroidSession, DatabaseEngine, assteroid_app

    properties (SetAccess = private)
        session (1,1) AssteroidSession
        fig     matlab.ui.Figure
        htmlComponent
    end

    methods
        function obj = DatabaseController(session, fig, htmlComponent)
        % DATABASECONTROLLER Construct controller attached to session and UI.
            obj.session = session;
            obj.fig = fig;
            obj.htmlComponent = htmlComponent;
        end

        function handleEvent(obj, eventName, eventData)
        % HANDLEEVENT Dispatch events received from database_tab.html.
            fig_ = obj.fig;
            sess = obj.session;

            try
                switch eventName
                    case "BrowseDbFile"
                        [file, path] = uigetfile( ...
                            {"*.mat", "MAT Files"}, "Select Database File", sess.workDir);
                        if file ~= 0
                            fullPath = fullfile(path, file);
                            obj.sendToHTML("BrowseResult", ...
                                struct("field", "dbFile", "path", fullPath));
                        end

                    case "LoadDatabase"
                        dbPath = "";
                        if isstruct(eventData) && isfield(eventData, "path")
                            dbPath = string(eventData.path);
                        end
                        if dbPath == ""
                            obj.sendToHTML("Error", "No file path specified.");
                            return;
                        end
                        if ~isfile(dbPath)
                            obj.sendToHTML("Error", "File not found: " + dbPath);
                            return;
                        end

                        obj.sendProgress(sprintf("Initiating database load: '%s'...", dbPath));
                        drawnow;

                        reporter = @(msg, type) obj.sendProgress(msg);
                        info = sess.loadDatabase(dbPath, reporter);

                        % Sync legacy fig.UserData for backward compatibility
                        if ~isempty(fig_) && isvalid(fig_)
                            fig_.UserData.db = sess.db;
                            fig_.UserData.dbFile = sess.dbFile;
                            fig_.UserData.dbDirty = false;
                            fig_.UserData.workDir = sess.workDir;

                            % Cache model and RI into visExport
                            if isfield(fig_.UserData, "visExport") && isstruct(fig_.UserData.visExport)
                                if isfield(sess.db, "Model") && isstruct(sess.db.Model)
                                    if isfield(sess.db.Model, "Model") && isstruct(sess.db.Model.Model)
                                        fig_.UserData.visExport.model = sess.db.Model.Model;
                                        fig_.UserData.visExport.modelLoaded = true;
                                    elseif isfield(sess.db.Model, "Net") && ~isempty(sess.db.Model.Net)
                                        fig_.UserData.visExport.model = sess.db.Model;
                                        fig_.UserData.visExport.modelLoaded = true;
                                    end
                                end
                                if isfield(sess.db, "RI") && isstruct(sess.db.RI)
                                    if isfield(fig_.UserData, "app") && isfield(fig_.UserData.app, "resolveRefractiveIndexStruct")
                                        fig_.UserData.visExport.ri = fig_.UserData.app.resolveRefractiveIndexStruct();
                                    end
                                end
                                fig_.UserData.visExport.analyteSpectrum = sess.analyteSpectrum;
                            end
                        end

                        obj.sendToHTML("LoadComplete", ...
                            sprintf("Database loaded: %s (%.2f s, %s)", ...
                                dbPath, info.elapsed, info.sizeString));
                        obj.broadcastStatus();

                    case "SaveDatabase"
                        if isstruct(eventData) && isfield(eventData, "path") && strlength(string(eventData.path)) > 0
                            sess.dbFile = string(eventData.path);
                        end
                        if sess.dbFile == ""
                            [file, path] = uiputfile( ...
                                {"*.mat", "MAT Files"}, "Save Database As", ...
                                fullfile(sess.workDir, "database.mat"));
                            if file == 0, return; end
                            sess.dbFile = string(fullfile(path, file));
                        end

                        obj.sendProgress(sprintf("Initiating database save: '%s'...", sess.dbFile));
                        drawnow;

                        reporter = @(msg, type) obj.sendProgress(msg);
                        info = sess.saveDatabase(sess.dbFile, reporter);

                        if ~isempty(fig_) && isvalid(fig_)
                            fig_.UserData.dbDirty = false;
                        end

                        obj.sendToHTML("SaveComplete", ...
                            sprintf("Database saved in %.2f s (Size: %s, %.1f MB/s).", ...
                                info.elapsed, info.sizeString, info.rateMBs));
                        obj.broadcastStatus();

                    case "BrowseSaveAs"
                        [file, path] = uiputfile( ...
                            {"*.mat", "MAT Files"}, "Save Database As", ...
                            fullfile(sess.workDir, "database.mat"));
                        if file ~= 0
                            savePath = string(fullfile(path, file));
                            obj.sendProgress(sprintf("Initiating database save to '%s'...", savePath));
                            drawnow;

                            reporter = @(msg, type) obj.sendProgress(msg);
                            info = sess.saveDatabase(savePath, reporter);

                            if ~isempty(fig_) && isvalid(fig_)
                                fig_.UserData.dbFile = sess.dbFile;
                                fig_.UserData.dbDirty = false;
                            end

                            obj.sendToHTML("SaveComplete", ...
                                sprintf("Database saved in %.2f s (Size: %s, %.1f MB/s).", ...
                                    info.elapsed, info.sizeString, info.rateMBs));
                            obj.broadcastStatus();
                        end

                    case "NewDatabase"
                        sess.db = createDatabaseStruct();
                        sess.dbFile = "";
                        sess.markDirty();
                        if ~isempty(fig_) && isvalid(fig_)
                            fig_.UserData.db = sess.db;
                            fig_.UserData.dbFile = "";
                            fig_.UserData.dbDirty = true;
                        end
                        obj.broadcastStatus();

                    case "UpdateMetadata"
                        if ~isfield(sess.db, "Global") || ~isstruct(sess.db.Global)
                            sess.db.Global = struct();
                        end
                        if isfield(eventData, "projectName"),   sess.db.Global.ProjectName   = string(eventData.projectName); end
                        if isfield(eventData, "authors"),       sess.db.Global.Authors       = string(eventData.authors); end
                        if isfield(eventData, "geometry"),      sess.db.Global.Geometry      = string(eventData.geometry); end
                        if isfield(eventData, "substrate"),     sess.db.Global.Substrate     = string(eventData.substrate); end
                        if isfield(eventData, "solver"),        sess.db.Global.Solver        = string(eventData.solver); end
                        if isfield(eventData, "designParams"),  sess.db.Global.DesignParams  = DatabaseController.parseIdentifierList(eventData.designParams); end
                        if isfield(eventData, "targetMetrics"), sess.db.Global.TargetMetrics = DatabaseController.parseIdentifierList(eventData.targetMetrics); end
                        if isfield(eventData, "description"),   sess.db.Global.Description   = string(eventData.description); end
                        sess.markDirty();
                        if ~isempty(fig_) && isvalid(fig_)
                            fig_.UserData.db = sess.db;
                            fig_.UserData.dbDirty = true;
                        end
                        obj.broadcastStatus();

                    case "AutoFillMetadata"
                        if ~isfield(sess.db, "Global") || ~isstruct(sess.db.Global)
                            sess.db.Global = struct();
                        end
                        meta = summarizeProjectMetadata(sess.db);
                        updated = false;
                        if ~isempty(meta.designParams)
                            sess.db.Global.DesignParams = meta.designParams;
                            updated = true;
                        end
                        if ~isempty(meta.targetMetrics)
                            sess.db.Global.TargetMetrics = meta.targetMetrics;
                            updated = true;
                        end
                        if updated
                            sess.markDirty();
                            if ~isempty(fig_) && isvalid(fig_)
                                fig_.UserData.db = sess.db;
                                fig_.UserData.dbDirty = true;
                            end
                            obj.sendProgress("Auto-detected design parameters and target metrics from loaded database.");
                            obj.broadcastStatus();
                        else
                            obj.sendProgress("No schema, simulation, or prediction branches loaded yet to auto-detect references.");
                        end

                    case "InspectDb"
                        treeData = DatabaseController.serializeToTree(sess.db, "db", 4);
                        obj.sendToHTML("DbTree", treeData);

                    case "BrowseWorkDir"
                        d = uigetdir(sess.workDir, "Select Working Directory");
                        if d ~= 0
                            sess.workDir = string(d);
                            if ~isempty(fig_) && isvalid(fig_)
                                fig_.UserData.workDir = sess.workDir;
                            end
                            obj.broadcastStatus();
                        end

                    case "ExportHDF5"
                        exportDir = sess.workDir;
                        if isfolder(fullfile(sess.workDir, "Published"))
                            exportDir = fullfile(sess.workDir, "Published");
                        end
                        hdfFile = fullfile(exportDir, "database_export.h5");
                        [f, p] = uiputfile("*.h5", "Export HDF5", hdfFile);
                        if f ~= 0
                            exportDatabaseToHDF5(sess.db, fullfile(p, f));
                            obj.sendToHTML("ExportComplete", sprintf("Exported to %s", fullfile(p, f)));
                        end

                    case "ExportONNX"
                        if isfield(sess.db, "Model") && isfield(sess.db.Model, "Net") && ~isempty(sess.db.Model.Net)
                            exportDir = sess.workDir;
                            if isfolder(fullfile(sess.workDir, "Published"))
                                exportDir = fullfile(sess.workDir, "Published");
                            end
                            onnxFile = fullfile(exportDir, "surrogate_model.onnx");
                            [f, p] = uiputfile("*.onnx", "Export ONNX", onnxFile);
                            if f ~= 0
                                exportModelToOnnx(sess.db.Model.Net, fullfile(p, f));
                                obj.sendToHTML("ExportComplete", sprintf("ONNX exported to %s", fullfile(p, f)));
                            end
                        else
                            obj.sendToHTML("Error", "No trained model available to export.");
                        end

                    case "BrowseBranchFile"
                        branchName = string(eventData.branch);
                        fieldId = string(eventData.field);
                        filterSpec = DatabaseController.getBranchFileFilter(branchName);
                        [file, path] = uigetfile(filterSpec, ...
                            "Select file for " + branchName, sess.workDir);
                        if file ~= 0
                            obj.sendToHTML("BrowseResult", ...
                                struct("field", fieldId, "path", fullfile(path, file)));
                        end

                    case "LoadBranch"
                        branchName = string(eventData.branch);
                        filePath = string(eventData.path);
                        resolvedPath = obj.loadBranch(branchName, filePath);
                        obj.sendToHTML("LoadComplete", ...
                            sprintf("%s branch loaded from %s", branchName, resolvedPath));

                    case "AddCustomAnalyte"
                        fp = "";
                        if isstruct(eventData) && isfield(eventData, "path")
                            fp = strtrim(string(eventData.path));
                        end
                        if strlength(fp) == 0 || ~isfile(fp)
                            error("DatabaseController:FileNotFound", "Analyte file not found: %s", fp);
                        end
                        spec = resolveAnalyteSpectrum(sess, ExplicitFile=fp, FallbackToDefault=false);
                        kCustom = sanitizeAnalyteKey(fp);
                        [~, stem, ~] = fileparts(char(fp));
                        lbl = string(stem) + " (Custom)";
                        if ~isfield(sess.db, "Global") || ~isstruct(sess.db.Global)
                            sess.db.Global = struct();
                        end
                        obj.upsertCustomAnalyteLibrary(kCustom, lbl, fp, spec);
                        if isfield(sess.db.Global, "SelectedAnalytes")
                            curSel = strtrim(string(sess.db.Global.SelectedAnalytes(:)'));
                            curSel = curSel(strlength(curSel) > 0);
                            if ~any(strcmpi(curSel, kCustom))
                                sess.db.Global.SelectedAnalytes = [curSel, kCustom];
                            end
                        end
                        if ~isfield(sess.db.Global, "AnalyteSpectrumFile") || strlength(string(sess.db.Global.AnalyteSpectrumFile)) == 0
                            sess.db.Global.AnalyteSpectrumFile = fp;
                            sess.analyteSpectrum = spec;
                        end
                        sess.markDirty();
                        obj.syncFigStateAfterBranchChange("Analyte", fp);
                        obj.broadcastStatus();
                        obj.sendToHTML("LoadComplete", sprintf("Added custom analyte '%s' from %s", kCustom, fp));

                    case "RemoveCustomAnalyte"
                        rk = "";
                        if isstruct(eventData) && isfield(eventData, "key")
                            rk = strtrim(string(eventData.key));
                        end
                        if isfield(sess.db, "Global") && isfield(sess.db.Global, "AnalyteLibrary") ...
                                && isstruct(sess.db.Global.AnalyteLibrary) && strlength(rk) > 0
                            lib = sess.db.Global.AnalyteLibrary;
                            keep = arrayfun(@(e) ~strcmpi(string(e.key), rk), lib);
                            sess.db.Global.AnalyteLibrary = lib(keep);
                            if isfield(sess.db.Global, "SelectedAnalytes")
                                curSel = strtrim(string(sess.db.Global.SelectedAnalytes(:)'));
                                sess.db.Global.SelectedAnalytes = curSel(~strcmpi(curSel, rk));
                            end
                            sess.markDirty();
                            obj.broadcastStatus();
                        end

                    case "SetSelectedAnalytes"
                        selKeys = string.empty(1, 0);
                        if isstruct(eventData) && isfield(eventData, "keys") && ~isempty(eventData.keys)
                            rawK = eventData.keys;
                            if iscell(rawK)
                                selKeys = strtrim(string(cellfun(@string, rawK, "UniformOutput", true)));
                            else
                                selKeys = strtrim(string(rawK(:)'));
                            end
                            selKeys = unique(selKeys(strlength(selKeys) > 0), "stable");
                        end
                        if ~isfield(sess.db, "Global") || ~isstruct(sess.db.Global)
                            sess.db.Global = struct();
                        end
                        sess.db.Global.SelectedAnalytes = selKeys;
                        sess.markDirty();
                        obj.broadcastStatus();

                    case "ClearBranch"
                        branchName = string(eventData.branch);
                        obj.clearBranch(branchName);
                        obj.sendToHTML("LoadComplete", ...
                            sprintf("%s branch cleared.", branchName));

                    case "RefreshDbState"
                        obj.broadcastStatus();

                    case "StopProcess"
                        sess.requestStop();

                    otherwise
                        fprintf("[DatabaseController] Unhandled event: %s\n", eventName);
                end
            catch ME
                fprintf("[DatabaseController] ERROR in %s: %s\n", eventName, ME.message);
                obj.sendToHTML("Error", ME.message);
            end
        end

        function resolvedPath = loadBranch(obj, branchName, filePath)
        % LOADBRANCH Load a file or built-in preset into a database branch.
            sess = obj.session;
            branchName = string(branchName);
            fpStr = strtrim(string(filePath));

            if ~isfield(sess.db, "Global") || ~isstruct(sess.db.Global)
                sess.db.Global = struct();
            end

            if branchName == "Analyte"
                if startsWith(lower(fpStr), "default:")
                    fpStr = resolveDefaultAnalyteSpectrumPath(fpStr, Strict=true);
                elseif strlength(fpStr) > 0 && ~isfile(fpStr)
                    [candPath, ~, ~, isBuiltIn] = resolveDefaultAnalyteSpectrumPath(fpStr, Strict=false);
                    if isBuiltIn
                        fpStr = candPath;
                    end
                end
            end

            if strlength(fpStr) == 0 || ~isfile(fpStr)
                error("DatabaseController:FileNotFound", "File not found: %s", fpStr);
            end
            resolvedPath = fpStr;

            switch branchName
                case "Sim"
                    S = load(fpStr);
                    if isfield(S, "allData")
                        soaData = S.allData;
                    elseif isfield(S, "db") && isstruct(S.db) && isfield(S.db, "Sim")
                        soaData = S.db.Sim;
                    else
                        error("loadBranchData:InvalidSim", ...
                            "File does not contain 'allData' or 'db.Sim'.");
                    end
                    sess.db.Sim = soaData;
                    sess.db.Global.SimFile = fpStr;

                case "Model"
                    S = load(fpStr);
                    if isfield(S, "model") && isstruct(S.model)
                        sess.db.Model.Model = S.model;
                        if isfield(S.model, "net"), sess.db.Model.Net = S.model.net; end
                        if isfield(S.model, "targetNames"), sess.db.Model.TargetNames = cellstr(S.model.targetNames); end
                        sess.model = S.model;
                        sess.modelLoaded = true;
                    elseif isfield(S, "trainedModel")
                        if isstruct(S.trainedModel) && isfield(S.trainedModel, "net")
                            sess.db.Model.Model = S.trainedModel;
                            sess.db.Model.Net = S.trainedModel.net;
                            sess.model = S.trainedModel;
                            sess.modelLoaded = true;
                        else
                            sess.db.Model.Net = S.trainedModel;
                        end
                    elseif isfield(S, "net")
                        sess.db.Model.Net = S.net;
                    elseif isfield(S, "db") && isstruct(S.db) && isfield(S.db, "Model")
                        sess.db.Model = S.db.Model;
                        if isfield(S.db.Model, "Model") && isstruct(S.db.Model.Model)
                            sess.model = S.db.Model.Model;
                            sess.modelLoaded = true;
                        end
                    else
                        error("loadBranchData:InvalidModel", ...
                            "File does not contain a recognized model variable.");
                    end
                    sess.db.Model.NetFile = fpStr;
                    notify(sess, "ModelLoaded");

                case "RI"
                    [~, ~, ext] = fileparts(fpStr);
                    if strcmpi(ext, ".csv")
                        ri = load_gold_refractive_index(fpStr);
                        sess.db.RI = ri;
                    elseif strcmpi(ext, ".mat")
                        S = load(fpStr);
                        if isfield(S, "ri"), sess.db.RI = S.ri;
                        elseif isfield(S, "RI"), sess.db.RI = S.RI;
                        else
                            error("loadBranchData:InvalidRI", ...
                                "MAT file does not contain 'ri' or 'RI' variable.");
                        end
                    end
                    sess.db.RI.SourceFile = fpStr;
                    sess.ri = sess.db.RI;
                    sess.riLoaded = true;
                    notify(sess, "RiLoaded");

                case "Pred"
                    S = load(fpStr);
                    if isfield(S, "allData")
                        sess.db.Pred = S.allData;
                    elseif isfield(S, "predictions")
                        sess.db.Pred = convertGridToSoA(S.predictions);
                    elseif isfield(S, "db") && isstruct(S.db) && isfield(S.db, "Pred")
                        sess.db.Pred = S.db.Pred;
                    else
                        error("loadBranchData:InvalidPred", ...
                            "File does not contain predictions in a recognized format.");
                    end

                case "Analyte"
                    analyteSpec = resolveAnalyteSpectrum(sess, ExplicitFile=fpStr, FallbackToDefault=false);
                    sess.db.Global.AnalyteSpectrumFile = fpStr;
                    sess.analyteSpectrum = analyteSpec;
                    [~, ~, ~, isBI] = resolveDefaultAnalyteSpectrumPath(fpStr, Strict=false);
                    if ~isBI
                        kCustom = sanitizeAnalyteKey(fpStr);
                        [~, stem, ~] = fileparts(char(fpStr));
                        obj.upsertCustomAnalyteLibrary(kCustom, string(stem) + " (Custom)", fpStr, analyteSpec);
                    end

                otherwise
                    error("DatabaseController:UnknownBranch", ...
                        "Unknown branch: %s", branchName);
            end

            sess.markDirty();
            obj.syncFigStateAfterBranchChange(branchName, fpStr);
            obj.broadcastStatus();
        end

        function clearBranch(obj, branchName)
        % CLEARBRANCH Clear a specific branch in session and synced UI state.
            sess = obj.session;
            branchName = string(branchName);

            switch branchName
                case "Sim"
                    sess.db.Sim = struct();
                    if isfield(sess.db, "Global") && isfield(sess.db.Global, "SimFile")
                        sess.db.Global.SimFile = "";
                    end
                case "Model"
                    sess.db.Model = struct("Net", [], "NetFile", "");
                    sess.model = [];
                    sess.modelLoaded = false;
                case "RI"
                    sess.db.RI = struct();
                    sess.ri = [];
                    sess.riLoaded = false;
                case "Pred"
                    sess.db.Pred = struct();
                case "Analyte"
                    if isfield(sess.db, "Global") && isfield(sess.db.Global, "AnalyteSpectrumFile")
                        sess.db.Global.AnalyteSpectrumFile = "";
                    end
                    sess.analyteSpectrum = struct();
                otherwise
                    error("DatabaseController:UnknownBranch", ...
                        "Unknown branch: %s", branchName);
            end

            sess.markDirty();
            obj.syncFigStateAfterBranchChange(branchName, "");
            obj.broadcastStatus();
        end

        function broadcastStatus(obj)
        % BROADCASTSTATUS Push updated session summary to all HTML panels.
            fig_ = obj.fig;
            if ~isempty(fig_) && isvalid(fig_) && isfield(fig_.UserData, "app") ...
                    && isfield(fig_.UserData.app, "broadcastDbStatus")
                obj.fig.UserData.app.broadcastDbStatus();
                return;
            end

            status = obj.session.getStatusStruct();
            obj.sendToHTML("DbStatus", status);

            if ~isempty(fig_) && isvalid(fig_) && isfield(fig_.UserData, "handles") ...
                    && isfield(fig_.UserData.handles, "htmlPanels")
                panels = fig_.UserData.handles.htmlPanels;
                for k = 1:numel(panels)
                    if isvalid(panels(k)) && panels(k) ~= obj.htmlComponent
                        try
                            sendEventToHTMLSource(panels(k), "DbStatus", status);
                        catch
                        end
                    end
                end
            end
        end

    end

    methods (Access = private)
        function upsertCustomAnalyteLibrary(obj, key, label, filePath, spec)
            sess = obj.session;
            if ~isfield(sess.db, "Global") || ~isstruct(sess.db.Global)
                sess.db.Global = struct();
            end
            entry = struct("key", string(key), "label", string(label), ...
                "filePath", string(filePath), "spectrum", spec);
            if ~isfield(sess.db.Global, "AnalyteLibrary") || ~isstruct(sess.db.Global.AnalyteLibrary) ...
                    || isempty(sess.db.Global.AnalyteLibrary)
                sess.db.Global.AnalyteLibrary = entry;
                return;
            end
            lib = sess.db.Global.AnalyteLibrary;
            idx = find(arrayfun(@(e) strcmpi(string(e.key), string(key)), lib), 1);
            if isempty(idx)
                lib(end+1) = entry;
            else
                lib(idx) = entry;
            end
            sess.db.Global.AnalyteLibrary = lib;
        end

        function syncFigStateAfterBranchChange(obj, branchName, fpStr)
            fig_ = obj.fig;
            if isempty(fig_) || ~isvalid(fig_) || ~isstruct(fig_.UserData)
                return;
            end
            sess = obj.session;
            fig_.UserData.db = sess.db;
            fig_.UserData.dbDirty = sess.dbDirty;

            if ~isfield(fig_.UserData, "visExport") || ~isstruct(fig_.UserData.visExport)
                fig_.UserData.visExport = struct();
            end
            switch branchName
                case "Model"
                    fig_.UserData.visExport.model = sess.model;
                    fig_.UserData.visExport.modelLoaded = sess.modelLoaded;
                    if sess.modelLoaded && isfield(fig_.UserData, "app") && isfield(fig_.UserData.app, "resolveRefractiveIndexStruct")
                        try
                            fig_.UserData.visExport.ri = fig_.UserData.app.resolveRefractiveIndexStruct();
                        catch
                        end
                    end
                case "RI"
                    if strlength(fpStr) > 0 && isfield(fig_.UserData, "app") && isfield(fig_.UserData.app, "resolveRefractiveIndexStruct")
                        try
                            fig_.UserData.visExport.ri = fig_.UserData.app.resolveRefractiveIndexStruct(fpStr);
                        catch
                            fig_.UserData.visExport.ri = sess.ri;
                        end
                    else
                        fig_.UserData.visExport.ri = sess.ri;
                    end
                case "Analyte"
                    fig_.UserData.visExport.analyteSpectrum = sess.analyteSpectrum;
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
                    if isfield(payload, "fraction") && ~isempty(payload.fraction), pct = payload.fraction * 100; end
                    msg = ""; if isfield(payload, "message"), msg = payload.message; end
                    try obj.fig.UserData.app.updateProgress(pct, msg, "Stage 0 — Database"); catch; end
                elseif (strcmp(eventName, "Error") || strcmp(eventName, "ExportComplete") || strcmp(eventName, "SaveComplete") || strcmp(eventName, "LoadComplete"))
                    if strcmp(eventName, "Error"), lvl = "error";
                    else, lvl = "success"; end
                    try obj.fig.UserData.app.logMessage(string(payload), lvl, "Stage 0 — Database"); catch; end
                end
            end
        end

        function sendProgress(obj, msg)
            timestamp = string(datetime("now", "Format", "HH:mm:ss"));
            fullMsg = sprintf("[%s] %s", timestamp, msg);
            obj.sendToHTML("Progress", struct("message", fullMsg, "fraction", []));
            fprintf("%s\n", fullMsg);
        end
    end

    methods (Static)
        function filterSpec = getBranchFileFilter(branchName)
        % GETBRANCHFILEFILTER Return uigetfile filter spec for a database branch.
            switch string(branchName)
                case "Sim"
                    filterSpec = {"*.mat", "MAT Files (Simulation Data)"};
                case "Model"
                    filterSpec = {"*.mat", "MAT Files (Trained Model)"};
                case "RI"
                    filterSpec = {"*.csv;*.mat", "CSV or MAT Files (Refractive Index)"};
                case "Pred"
                    filterSpec = {"*.mat", "MAT Files (Predictions)"};
                case "Analyte"
                    filterSpec = {"*.dat;*.txt;*.csv;*.mat", "Spectrum Files"};
                otherwise
                    filterSpec = {"*.*", "All Files"};
            end
        end

        function node = serializeToTree(val, name, maxDepth)
        % SERIALIZETOTREE Recursively serialize a MATLAB value into a tree struct.
            if nargin < 3, maxDepth = 4; end
            node = struct('name', string(name), 'type', '', 'size', '', ...
                          'value', '', 'children', {{}});

            if isstruct(val) && isscalar(val)
                node.type = 'struct';
                fns = fieldnames(val);
                node.size = sprintf('1×1 struct (%d fields)', numel(fns));
                if maxDepth > 0
                    for k = 1:numel(fns)
                        child = DatabaseController.serializeToTree(val.(fns{k}), fns{k}, maxDepth - 1);
                        node.children{end+1} = child;
                    end
                else
                    node.value = sprintf('{%s}', strjoin(string(fns), ', '));
                end

            elseif isstruct(val) && numel(val) > 1
                node.type = 'struct[]';
                node.size = sprintf('%s struct (%d fields)', mat2str(size(val)), numel(fieldnames(val)));
                if maxDepth > 0
                    nShow = min(numel(val), 5);
                    for k = 1:nShow
                        child = DatabaseController.serializeToTree(val(k), sprintf('[%d]', k), maxDepth - 1);
                        node.children{end+1} = child;
                    end
                    if numel(val) > nShow
                        node.children{end+1} = struct('name', sprintf('... +%d more', numel(val) - nShow), ...
                            'type', '', 'size', '', 'value', '', 'children', {{}});
                    end
                end

            elseif isnumeric(val) || islogical(val)
                node.type = class(val);
                node.size = mat2str(size(val));
                nEl = numel(val);
                if nEl == 0
                    node.value = '[]';
                elseif nEl == 1
                    node.value = num2str(val, '%.6g');
                elseif nEl <= 10
                    node.value = mat2str(val, 6);
                else
                    flat = val(:)';
                    head = flat(1:min(4, nEl));
                    tail = flat(max(1, nEl-1):nEl);
                    node.value = sprintf('[%s ... %s]', ...
                        strjoin(string(num2str(head', '%.4g')), ' '), ...
                        strjoin(string(num2str(tail', '%.4g')), ' '));
                end

            elseif ischar(val) || isstring(val)
                node.type = 'string';
                sv = string(val);
                if strlength(sv) > 120
                    node.value = extractBefore(sv, 121) + "…";
                else
                    node.value = sv;
                end
                node.size = sprintf('1×%d', strlength(sv));

            elseif iscell(val)
                node.type = 'cell';
                node.size = mat2str(size(val));
                if maxDepth > 0
                    nShow = min(numel(val), 8);
                    for k = 1:nShow
                        child = DatabaseController.serializeToTree(val{k}, sprintf('{%d}', k), maxDepth - 1);
                        node.children{end+1} = child;
                    end
                    if numel(val) > nShow
                        node.children{end+1} = struct('name', sprintf('... +%d more', numel(val) - nShow), ...
                            'type', '', 'size', '', 'value', '', 'children', {{}});
                    end
                else
                    node.value = sprintf('{%d elements}', numel(val));
                end

            elseif isa(val, 'dlnetwork') || isa(val, 'SeriesNetwork') || isa(val, 'DAGNetwork')
                node.type = class(val);
                try
                    node.size = sprintf('%d layers', numel(val.Layers));
                catch
                    node.size = '?';
                end
                node.value = '<neural network>';

            elseif isobject(val)
                node.type = class(val);
                node.size = mat2str(size(val));
                node.value = '<object>';

            elseif isa(val, 'function_handle')
                node.type = 'function_handle';
                node.value = func2str(val);
            else
                node.type = class(val);
                node.value = '<unsupported>';
            end
        end

        function list = parseIdentifierList(raw)
        % PARSEIDENTIFIERLIST Convert comma/semicolon text, cellstr, or string array to 1xK string identifiers.
            list = strings(1, 0);
            if isempty(raw)
                return;
            end
            if iscell(raw)
                tokens = string(raw(:)');
            elseif isstring(raw) || ischar(raw)
                tokens = string(raw(:)');
            else
                return;
            end
            out = strings(1, 0);
            for k = 1:numel(tokens)
                parts = strtrim(split(tokens(k), [",", ";"]));
                parts = parts(strlength(parts) > 0);
                if ~isempty(parts)
                    out = [out, reshape(parts, 1, [])]; %#ok<AGROW>
                end
            end
            if ~isempty(out)
                list = unique(out, "stable");
            end
        end
    end
end
