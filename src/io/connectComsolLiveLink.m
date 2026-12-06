function [session, model] = connectComsolLiveLink(options)
%CONNECTCOMSOLLIVELINK Connect MATLAB to a COMSOL Multiphysics LiveLink server.
%
%   [session, model] = connectComsolLiveLink(Name=Value) locates COMSOL's
%   LiveLink for MATLAB (mli) installation, verifies the MATLAB JVM
%   environment, connects to an existing COMSOL mphserver (or launches a
%   local hidden server if needed), and optionally loads an .mph model with
%   model history recording disabled for memory efficiency.
%
%   Name-Value Options:
%       ModelFile      - Optional path to a .mph file to load via mphload
%       ModelTag       - Optional COMSOL server tag for the loaded model (default: "Model")
%       ComsolPath     - Explicit COMSOL Multiphysics root directory (auto-detected if "")
%       Port           - COMSOL server TCP port (default: 2036)
%       Host           - Server hostname/IP (default: "localhost")
%       Username       - Optional username for remote/authenticated server
%       Password       - Optional password for remote/authenticated server
%       StartIfNeeded  - Start local mphserver if Port is not listening (default: true)
%       HideServer     - Hide Windows console window when starting server (default: true)
%       NumProcessors  - Optional processor count passed to mphstartcomsolmphserver
%       TimeoutSec     - Server startup timeout in seconds (default: 60)
%       KeepHistory    - Keep model history after mphload (default: false)
%
%   Outputs:
%       session - Struct containing connection details and a cleanup handle
%                 (delete or clear session to disconnect cleanly).
%       model   - COMSOL Model object if ModelFile was provided, otherwise [].
%
%   Notes:
%       1. MATLAB R2024b+ requires an external JRE/JDK configured via jenv or
%          MATLAB_JAVA (for example COMSOL's bundled OpenJDK at
%          <ComsolPath>\java\win64\jre).
%       2. Never pass 'silent','on' to mphstartcomsolmphserver because it
%          suppresses the portfile expected by LiveLink.
%       3. First-time LiveLink server use requires setting a server login
%          once via COMSOL with MATLAB.
%
%   See also: inspectComsolModel, exportComsolToH5

    arguments
        options.ModelFile (1,1) string = ""
        options.ModelTag (1,1) string = "Model"
        options.ComsolPath (1,1) string = ""
        options.Port (1,1) double {mustBePositive, mustBeInteger} = 2036
        options.Host (1,1) string = "localhost"
        options.Username (1,1) string = ""
        options.Password (1,1) string = ""
        options.StartIfNeeded (1,1) logical = true
        options.HideServer (1,1) logical = true
        options.NumProcessors (1,1) double {mustBeNonnegative, mustBeInteger} = 0
        options.TimeoutSec (1,1) double {mustBePositive} = 60
        options.KeepHistory (1,1) logical = false
    end

    comsolRoot = resolveComsolRoot(options.ComsolPath);
    mliDir = fullfile(comsolRoot, "mli");
    if ~isfolder(mliDir) || ~isfile(fullfile(mliDir, "mphstart.m"))
        error("connectComsolLiveLink:MissingMli", ...
            "COMSOL LiveLink mli directory not found under %s.", comsolRoot);
    end

    ensureMatlabJvmReady(comsolRoot);
    addpath(char(mliDir));

    startedServer = false;
    serverPort = options.Port;
    serverPid = NaN;

    connected = tryMphStart(options.Host, serverPort, comsolRoot, ...
        options.Username, options.Password);

    if ~connected
        if ~options.StartIfNeeded
            error("connectComsolLiveLink:ConnectionFailed", ...
                "Could not connect to COMSOL mphserver at %s:%d and StartIfNeeded is false.", ...
                options.Host, serverPort);
        end
        if ~isLocalHost(options.Host)
            error("connectComsolLiveLink:RemoteStartUnsupported", ...
                "Cannot auto-start a remote COMSOL server on %s.", options.Host);
        end

        srvArgs = {'comsolpath', char(comsolRoot), 'timeout', options.TimeoutSec};
        if options.HideServer
            srvArgs = [srvArgs, {'hide', 'on'}];
        end
        if options.NumProcessors > 0
            srvArgs = [srvArgs, {'np', options.NumProcessors}];
        end

        [serverPort, serverPid] = mphstartcomsolmphserver(srvArgs{:});
        startedServer = true;
        ok = tryMphStart("localhost", serverPort, comsolRoot, ...
            options.Username, options.Password);
        if ~ok
            error("connectComsolLiveLink:ConnectAfterStartFailed", ...
                "Started local COMSOL mphserver (port %d, PID %d) but mphstart failed.", ...
                serverPort, serverPid);
        end
    end

    evalin("base", "import com.comsol.model.*; import com.comsol.model.util.*;");

    session = struct( ...
        "comsolRoot", comsolRoot, ...
        "mliDir", mliDir, ...
        "host", options.Host, ...
        "port", serverPort, ...
        "startedServer", startedServer, ...
        "serverPid", serverPid, ...
        "cleanup", onCleanup(@() safeDisconnect()));

    model = [];
    if strlength(options.ModelFile) > 0
        if ~isfile(options.ModelFile)
            error("connectComsolLiveLink:ModelNotFound", ...
                "COMSOL model file not found: %s", options.ModelFile);
        end
        if options.KeepHistory
            model = mphload(char(options.ModelFile), char(options.ModelTag), '-history');
        else
            model = mphload(char(options.ModelFile), char(options.ModelTag));
            try
                model.hist.disable;
            catch
            end
        end
    end
end

function tf = tryMphStart(host, port, comsolRoot, username, password)
    tf = false;
    try
        if strlength(username) > 0
            mphstart(char(host), port, char(comsolRoot), char(username), char(password));
        elseif isLocalHost(host)
            mphstart(port);
        else
            mphstart(char(host), port, char(comsolRoot));
        end
        tf = true;
    catch
        tf = false;
    end
end

function tf = isLocalHost(host)
    h = lower(strtrim(string(host)));
    tf = (h == "localhost" || h == "127.0.0.1" || h == "::1" || strlength(h) == 0);
end

function safeDisconnect()
    try
        com.comsol.model.util.ModelUtil.disconnect;
    catch
    end
end

function ensureMatlabJvmReady(comsolRoot)
    if ~exist("jenv", "file")
        return;
    end
    je = jenv;
    if strlength(string(je.Library)) == 0
        bundledJre = fullfile(comsolRoot, "java", "win64", "jre");
        hint = "";
        if isfolder(bundledJre)
            hint = sprintf(" Launch via scripts/pipeline/run_export_comsol_h5.ps1 or set MATLAB_JAVA=""%s"" for that process only (keeps MATLAB's global jenv unchanged).", ...
                bundledJre);
        end
        error("connectComsolLiveLink:NoJavaRuntime", ...
            "MATLAB does not have a configured Java Runtime Environment (jenv.Library is empty).%s", hint);
    end
end

function root = resolveComsolRoot(explicitPath)
    if strlength(explicitPath) > 0
        root = normalizeComsolDir(explicitPath);
        if strlength(root) > 0
            return;
        end
        error("connectComsolLiveLink:InvalidComsolPath", ...
            "Specified ComsolPath does not contain mli/mphstart.m: %s", explicitPath);
    end

    envRoot = string(getenv("COMSOL_ROOT"));
    if strlength(envRoot) > 0
        cand = normalizeComsolDir(envRoot);
        if strlength(cand) > 0
            root = cand;
            return;
        end
    end

    candidates = strings(0, 1);
    if ispc
        bases = ["C:\Program Files\COMSOL", "D:\Program Files\COMSOL"];
        for b = bases
            if isfolder(b)
                d = dir(fullfile(b, "COMSOL*"));
                for i = numel(d):-1:1
                    if d(i).isdir
                        candidates(end+1) = fullfile(b, string(d(i).name), "Multiphysics"); %#ok<AGROW>
                        candidates(end+1) = fullfile(b, string(d(i).name)); %#ok<AGROW>
                    end
                end
            end
        end
    elseif ismac
        d = dir("/Applications/COMSOL*");
        for i = numel(d):-1:1
            if d(i).isdir
                candidates(end+1) = fullfile("/Applications", string(d(i).name), "Multiphysics"); %#ok<AGROW>
            end
        end
    else
        d = dir("/usr/local/comsol*");
        for i = numel(d):-1:1
            if d(i).isdir
                candidates(end+1) = fullfile("/usr/local", string(d(i).name), "multiphysics"); %#ok<AGROW>
            end
        end
    end

    for c = candidates(:)'
        normDir = normalizeComsolDir(c);
        if strlength(normDir) > 0
            root = normDir;
            return;
        end
    end

    error("connectComsolLiveLink:ComsolNotFound", ...
        "Could not locate COMSOL Multiphysics LiveLink mli folder. Pass ComsolPath explicitly.");
end

function normDir = normalizeComsolDir(p)
    p = string(p);
    if isfile(fullfile(p, "mli", "mphstart.m"))
        normDir = p;
    elseif isfile(fullfile(p, "Multiphysics", "mli", "mphstart.m"))
        normDir = fullfile(p, "Multiphysics");
    elseif isfile(fullfile(p, "mphstart.m"))
        normDir = fileparts(p);
    else
        normDir = "";
    end
end
