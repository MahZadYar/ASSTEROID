%% run_export_comsol_h5 — Headless CLI entry point for COMSOL (.mph) -> HDF5 (.h5) export
%
% Extracts COMSOL probe tables (mphtable) and Option A 3D/2D near-field
% mesh + complex electric-field phasors (mpheval) into a chunked, deflated
% HDF5 archive without opening the ASSTEROID UI.
%
% Prerequisites:
%   1. Configure MATLAB's Java runtime (jenv or MATLAB_JAVA) if using R2024b+,
%      e.g. set MATLAB_JAVA="C:\Program Files\COMSOL\COMSOL64\Multiphysics\java\win64\jre"
%   2. Ensure COMSOL LiveLink server credentials have been initialized once
%      via "COMSOL Multiphysics with MATLAB".
%
% Usage from workspace root:
%   matlab -batch "addpath('Codebase/ASSTEROID'); setup_project; run_export_comsol_h5;"
%
% See also: exportComsolArchiveConfig, exportComsolArchiveWorkflow, ComsolH5Archive

thisFile = string(mfilename("fullpath"));
assteroidRoot = fileparts(fileparts(fileparts(thisFile)));
wpRoot = fileparts(fileparts(assteroidRoot));

if ~exist("exportComsolArchiveWorkflow", "file")
    addpath(assteroidRoot);
    setup_project;
end

% Default target: adjust ModelFile / OutputH5 / OuterSolIndices as needed
defaultMph = fullfile(wpRoot, "Database", "Raw", "Simulation", "Hexagonal_Lattice_AuNPoM.mph"); % override for local COMSOL model path
defaultH5  = fullfile(wpRoot, "Database", "Raw", "Simulation", "nearfield-3d", "comsol_nearfield_export.h5");

cfg = exportComsolArchiveConfig( ...
    ModelFile        = defaultMph, ...
    OutputH5         = defaultH5, ...
    Mode             = "extract_existing", ...
    ExportRegions    = ["volume", "surface"], ...
    VolumeSelection  = "sel3", ...
    SurfaceSelection = "sel2", ...
    OuterSolIndices  = "all", ...
    WlBatchSize      = 16, ...
    ComputeTwoFreqEF = true, ...
    LambdaLaserNm    = 785.0, ...
    DeflateLevel     = 4);

reporter = ProgressReporter(Mode="console");
report = exportComsolArchiveWorkflow(cfg, reporter);
disp(report.summary);
