% test_reproduce_bug.m — Self-contained UI startup & LoadDatabase regression test.
codebaseRoot = fileparts(fileparts(mfilename("fullpath")));
addpath(codebaseRoot);
setup_project;

fprintf("=== Starting test_reproduce_bug ===\n");
close all force;

[~, tmpLeaf] = fileparts(tempname);
tmpDir = fullfile(tempdir, "assteroid_test_repro_" + string(tmpLeaf));
mkdir(tmpDir);
cTmp = onCleanup(@() localCleanup(tmpDir)); %#ok<NASGU>

% Build a self-contained temp database.mat
db = createDatabaseStruct(ProjectName="REE-AuNPoM-Hex", Authors="ASSTEROID Test");
db.Sim.period = [700; 800; 900];
db.Sim.radius = [120; 150; 180];
db.Sim.lambda = linspace(785, 1100, 10);
db.Sim.Abs = 0.2 * ones(3, 10);
db.Sim.EE_V = 100 * ones(3, 10);
dbPath = fullfile(tmpDir, "database.mat");
DatabaseEngine.saveDatabase(db, dbPath);

fig = assteroid_app(tmpDir);
cFig = onCleanup(@() close(fig)); %#ok<NASGU>
drawnow;

assert(isvalid(fig), "assteroid_app must return a valid uifigure.");
assert(contains(string(fig.Name), assteroidVersion()), ...
    "App window title must display canonical version from assteroidVersion().");

mainTg = fig.UserData.handles.mainTabGroup;
assert(contains(string(mainTg.SelectedTab.Title), "Database"), ...
    "Initial tab must be Stage 0 Database.");

% Simulate LoadDatabase event on database_tab
dbHtml = fig.UserData.handles.dbHtml;
ev = struct("HTMLEventName", "LoadDatabase", "HTMLEventData", struct("path", dbPath));
dbHtml.HTMLEventReceivedFcn(dbHtml, ev);
drawnow;

assert(isvalid(fig), "App figure must remain valid after LoadDatabase.");
assert(isfield(fig.UserData.session.db, "Sim") && numel(fig.UserData.session.db.Sim.period) == 3, ...
    "Session must load all 3 synthetic Sim rows.");
assert(contains(string(mainTg.SelectedTab.Title), "Database"), ...
    "Selected tab must remain Stage 0 Database after LoadDatabase.");

close all force;
fprintf("=== test_reproduce_bug PASSED ===\n");

function localCleanup(d)
    if isfolder(d)
        try rmdir(d, "s"); catch; end
    end
end
