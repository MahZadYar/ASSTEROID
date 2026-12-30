% test_database_controller.m — Unit tests for DatabaseController & AssteroidSession
setup_project;
fprintf("=== Starting test_database_controller ===\n");

testDir = fullfile(tempdir, "test_db_controller_" + string(randi(1e6)));
if ~isfolder(testDir), mkdir(testDir); end
cleanupDbTest = onCleanup(@() rmdir(testDir, "s"));
testDbPath = fullfile(testDir, "session_test.mat");

%% 1. Initialize session
session = AssteroidSession(testDir);
assert(session.workDir == string(testDir), "Session workDir mismatch.");
assert(isstruct(session.db), "Session db should be a struct.");
assert(~session.dbDirty, "Session should not start dirty.");

%% 2. Create mock HTML component and controller
eventLog = struct('name', {}, 'data', {});
mockHtml = struct(); % We can test controller methods directly

ctl = DatabaseController(session, [], []);

%% 3. Test NewDatabase event
ctl.handleEvent("NewDatabase", struct());
assert(session.dbDirty, "Session should be dirty after NewDatabase.");
assert(isfield(session.db, "Global"), "NewDatabase should populate Global.");
fprintf("[1] NewDatabase event handling PASSED\n");

%% 4. Test UpdateMetadata event (PaperDOI removed; scientific metadata curated)
assert(~isfield(session.db.Global, "PaperDOI"), "PaperDOI must not exist in default db.Global.");
metaData = struct( ...
    "projectName", "REE-AuNPoM-Hex", ...
    "authors", "M. Moussavi, S. Tamulevicius", ...
    "geometry", "Hex-Sphr-Au", ...
    "substrate", "Au-IBC (McPeak)", ...
    "solver", "COMSOL 6.4", ...
    "designSpace", "P: 550-1413 nm | r: 40-662 nm", ...
    "metricNames", "Abs, EF_max, EE_V, EE_S", ...
    "description", "Plasmonic metasurface Raman Enhancement Efficacy sweep");
ctl.handleEvent("UpdateMetadata", metaData);
assert(session.db.Global.ProjectName == "REE-AuNPoM-Hex", "ProjectName mismatch.");
assert(session.db.Global.Authors == "M. Moussavi, S. Tamulevicius", "Authors mismatch.");
assert(session.db.Global.Geometry == "Hex-Sphr-Au", "Geometry mismatch.");
assert(session.db.Global.Substrate == "Au-IBC (McPeak)", "Substrate mismatch.");
assert(session.db.Global.Solver == "COMSOL 6.4", "Solver mismatch.");
assert(session.db.Global.DesignSpace == "P: 550-1413 nm | r: 40-662 nm", "DesignSpace mismatch.");
assert(session.db.Global.MetricNames == "Abs, EF_max, EE_V, EE_S", "MetricNames mismatch.");
assert(session.db.Global.Description == "Plasmonic metasurface Raman Enhancement Efficacy sweep", "Description mismatch.");
fprintf("[2] UpdateMetadata event handling PASSED\n");

%% 5. Test SaveDatabase event
ctl.handleEvent("SaveDatabase", struct("path", testDbPath));
assert(isfile(testDbPath), "File should be saved.");
assert(~session.dbDirty, "Session should be clean after SaveDatabase.");
fprintf("[3] SaveDatabase event handling PASSED\n");

%% 6. Test LoadDatabase event
session2 = AssteroidSession(tempdir);
ctl2 = DatabaseController(session2, [], []);
ctl2.handleEvent("LoadDatabase", struct("path", testDbPath));
assert(session2.db.Global.ProjectName == "REE-AuNPoM-Hex", "Loaded ProjectName mismatch.");
assert(session2.db.Global.Solver == "COMSOL 6.4", "Loaded Solver mismatch.");
assert(session2.db.Global.Substrate == "Au-IBC (McPeak)", "Loaded Substrate mismatch.");
assert(~session2.dbDirty, "Loaded session should be clean.");
fprintf("[4] LoadDatabase event handling PASSED\n");

%% 7. Test serializeToTree
treeNode = DatabaseController.serializeToTree(session.db, "db", 3);
assert(isstruct(treeNode), "Tree node should be a struct.");
assert(treeNode.name == "db", "Root node name should be 'db'.");
assert(~isempty(treeNode.children), "Root should have children branches.");
fprintf("[5] serializeToTree PASSED\n");

%% 8. Test LoadBranch & ClearBranch for built-in 9-analyte library
for presetInfo = { ...
        "default:CH4",  2917; ...
        "default:C2H4", 3021; ...
        "default:H2S",  2617; ...
        "default:NH3",  3337; ...
        "default:C2H2", 1974; ...
        "default:H2O",  3657; ...
        "default:SF6",   774; ...
        "default:SO2",  1151; ...
        "default:CO2",  1388}'
    presetTok = presetInfo{1};
    expPeak   = presetInfo{2};
    ctl2.handleEvent("LoadBranch", struct("branch", "Analyte", "path", presetTok));
    assert(strlength(session2.db.Global.AnalyteSpectrumFile) > 0 && ...
        isfile(session2.db.Global.AnalyteSpectrumFile), ...
        "LoadBranch failed to set valid AnalyteSpectrumFile for %s.", presetTok);
    assert(isfield(session2.analyteSpectrum, "shift_cm") && ...
        ~isempty(session2.analyteSpectrum.shift_cm), ...
        "session.analyteSpectrum not populated for %s.", presetTok);
    [~, pkIdx] = max(session2.analyteSpectrum.intensity);
    assert(session2.analyteSpectrum.shift_cm(pkIdx) == expPeak, ...
        "Peak mismatch after LoadBranch(%s): got %.1f vs %.1f.", ...
        presetTok, session2.analyteSpectrum.shift_cm(pkIdx), expPeak);
end
ctl2.handleEvent("SaveDatabase", struct("path", testDbPath));
session3 = AssteroidSession(tempdir);
ctl3 = DatabaseController(session3, [], []);
ctl3.handleEvent("LoadDatabase", struct("path", testDbPath));
assert(isfield(session3.analyteSpectrum, "shift_cm") && ...
    session3.analyteSpectrum.shift_cm(find(session3.analyteSpectrum.intensity == max(session3.analyteSpectrum.intensity), 1)) == 1388, ...
    "Loaded database must restore selected CO2 analyte spectrum.");
ctl3.handleEvent("ClearBranch", struct("branch", "Analyte"));
assert(session3.db.Global.AnalyteSpectrumFile == "" && isempty(fieldnames(session3.analyteSpectrum)), ...
    "ClearBranch('Analyte') should reset analyte file and cached spectrum.");
fprintf("[6] LoadBranch / ClearBranch 9-analyte library PASSED\n");

%% 9. Test summarizeProjectMetadata, AutoFillMetadata, legacy PaperDOI load & HDF5 export
session4 = AssteroidSession(testDir);
ctl4 = DatabaseController(session4, [], []);
ctl4.handleEvent("NewDatabase", struct());
session4.db.Sim = struct( ...
    "period",     [550; 1413], ...
    "radius",     [40; 662], ...
    "lambda",     linspace(785, 1171, 5), ...
    "LaserWl",    785, ...
    "Abs",        rand(2, 5), ...
    "EE_V",       rand(2, 5), ...
    "EE_V_laser", rand(2, 1), ...
    "EE_V_broad", rand(2, 1), ...
    "EE_V_SF6",   rand(2, 1));
session4.db.Global.Solver = "COMSOL 6.4";
meta = summarizeProjectMetadata(session4.db);
assert(contains(meta.autoDesignSpace, "P: 550-1413 nm"), "Expected P range in autoDesignSpace.");
assert(contains(meta.autoDesignSpace, "r: 40-662 nm"), "Expected r range in autoDesignSpace.");
assert(contains(meta.autoDesignSpace, "D/P:"), "Expected D/P range in autoDesignSpace.");
assert(contains(meta.autoDesignSpace, "lambda: 785-1171 nm"), "Expected lambda range in autoDesignSpace.");
assert(contains(meta.autoMetricNames, "Abs") && contains(meta.autoMetricNames, "EE_V"), ...
    "Expected Abs and EE_V in autoMetricNames.");
assert(any(string(meta.scalarFamilies) == "_laser"), "Expected _laser family.");
assert(any(string(meta.scalarFamilies) == "_broad"), "Expected _broad family.");
assert(any(contains(string(meta.scalarFamilies), "_analyte")), "Expected _analyte family.");

ctl4.handleEvent("AutoFillMetadata", struct());
assert(session4.db.Global.DesignSpace == meta.autoDesignSpace, "AutoFillMetadata should stamp DesignSpace.");
assert(session4.db.Global.MetricNames == meta.autoMetricNames, "AutoFillMetadata should stamp MetricNames.");

h5Path = fullfile(testDir, "meta_test.h5");
exportDatabaseToHDF5(session4.db, h5Path);
assert(string(h5readatt(h5Path, "/Global", "Geometry")) == "Hex-Sphr-Au", "HDF5 Geometry mismatch.");
assert(string(h5readatt(h5Path, "/Global", "Substrate")) == "McPeak-HFilm", "HDF5 Substrate mismatch.");
assert(string(h5readatt(h5Path, "/Global", "Solver")) == "COMSOL 6.4", "HDF5 Solver mismatch.");
assert(string(h5readatt(h5Path, "/Global", "DesignSpace")) == meta.autoDesignSpace, "HDF5 DesignSpace mismatch.");
assert(string(h5readatt(h5Path, "/Global", "MetricNames")) == meta.autoMetricNames, "HDF5 MetricNames mismatch.");

% Backward compatibility: status projection handles legacy PaperDOI without error
session4.db.Global.PaperDOI = "10.0000/legacy";
st4 = session4.getStatusStruct();
assert(~isfield(st4, "paperDOI"), "Status struct must no longer expose paperDOI.");
assert(st4.geometry == "Hex-Sphr-Au" && st4.solver == "COMSOL 6.4", "Status metadata mismatch.");
assert(st4.autoDesignSpace == meta.autoDesignSpace, "Status autoDesignSpace mismatch.");
fprintf("[7] summarizeProjectMetadata, AutoFillMetadata, HDF5 export & legacy compat PASSED\n");

fprintf("=== test_database_controller COMPLETED SUCCESSFULLY! ===\n");
