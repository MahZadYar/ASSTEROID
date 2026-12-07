% test_comsol_h5_export.m — Unit & integration tests for COMSOL HDF5 archive,
% two-frequency EF physics post-processor, and headless config/validation.

fprintf("Running COMSOL HDF5 Archive & Two-Frequency EF tests...\n");

testRoot = fileparts(mfilename("fullpath"));
addpath(fileparts(testRoot));
setup_project;

tmpH5 = fullfile(tempdir, sprintf("assteroid_test_comsol_%d.h5", randi(1e9)));
cleanupTmp = onCleanup(@() deleteIfFile(tmpH5)); %#ok<NASGU>

%% 1. Archive initialization, parameters, and probe table round-trip
ComsolH5Archive.initArchive(tmpH5, struct( ...
    "model_file", "MockSphere.mph", ...
    "length_unit", "nm", ...
    "source_dataset", "dset2"));

params = struct( ...
    "name", {"period", "particle_r", "wl"}, ...
    "value", {850, 220, 785}, ...
    "unit", {"nm", "nm", "nm"}, ...
    "def", {"850[nm]", "220[nm]", "785[nm]"}, ...
    "descr", {"Hexagonal pitch", "Sphere radius", "Laser wavelength"});
ComsolH5Archive.writeParameters(tmpH5, params);

probeTbl = struct( ...
    "tag", "tbl52", ...
    "headers", {{"period (nm)", "particle_r (nm)", "lambda0 (nm)", "EF_vol (1), <EE>vol", "Absorptance (%), Atotal"}}, ...
    "data", [850, 220, 785, 1200.5, 82.1; 850, 220, 850, 950.2, 64.0], ...
    "filename", "SweepPropeTable.dat");
ComsolH5Archive.writeProbeTable(tmpH5, "tbl52", probeTbl);

[tblRead, rawHdr] = ComsolH5Archive.readProbeTable(tmpH5, "tbl52");
assert(height(tblRead) == 2 && width(tblRead) == 5, "Probe table shape mismatch.");
assert(numel(rawHdr) == 5 && rawHdr(4) == "EF_vol (1), <EE>vol", "Probe headers mismatch.");
assert(max(abs(table2array(tblRead) - probeTbl.data), [], "all") < 1e-12, "Probe table values mismatch.");

%% 2. Multi-geometry streaming near-field write (distinct meshes) + chunked deflate verification
[cubeCoords, cubeTets] = buildUnitCubeTetMesh();
[sqCoords, sqTris] = buildUnitSquareTriMesh();

wlVec = [785.0, 810.0, 850.0, 920.0];
ramanShift = (1e7 / 785.0) - (1e7 ./ wlVec);

% Geometry 1: 8-node cube tet mesh + 4-node square tri mesh, streamed in 2 wavelength batches
nNodes1 = size(cubeCoords, 2);
rng(42);
E_vol1 = complex(randn(nNodes1, 3, numel(wlVec)), randn(nNodes1, 3, numel(wlVec)));
E_surf1 = complex(randn(size(sqCoords, 2), 3, numel(wlVec)), randn(size(sqCoords, 2), 3, numel(wlVec)));

ComsolH5Archive.initNearfieldRegion(tmpH5, "geom_0001", "volume", ...
    single(cubeCoords), uint32(cubeTets), ...
    LambdaNm=wlVec, RamanShiftCm1=ramanShift, ...
    GeomMeta=struct("period_nm", 850, "particle_r_nm", 220), ...
    RegionMeta=struct("selection_tag", "sel9", "edim", "domain"), ...
    DeflateLevel=4);
ComsolH5Archive.writeNearfieldFieldBatch(tmpH5, "geom_0001", "volume", 1, E_vol1(:, :, 1:2));
ComsolH5Archive.writeNearfieldFieldBatch(tmpH5, "geom_0001", "volume", 3, E_vol1(:, :, 3:4));

ComsolH5Archive.initNearfieldRegion(tmpH5, "geom_0001", "surface", ...
    single(sqCoords), uint32(sqTris), ...
    LambdaNm=wlVec, RamanShiftCm1=ramanShift, ...
    GeomMeta=struct("period_nm", 850, "particle_r_nm", 220), ...
    RegionMeta=struct("selection_tag", "sel8", "edim", "boundary"), ...
    DeflateLevel=4);
ComsolH5Archive.writeNearfieldFieldBatch(tmpH5, "geom_0001", "surface", 1, E_surf1);

% Geometry 2: scaled mesh with different node count (simulating COMSOL remeshing per P,D)
coords2 = single(cubeCoords * 1.25);
E_vol2 = complex(randn(nNodes1, 3, numel(wlVec)), randn(nNodes1, 3, numel(wlVec)));
ComsolH5Archive.initNearfieldRegion(tmpH5, "geom_0002", "volume", ...
    coords2, uint32(cubeTets), ...
    LambdaNm=wlVec, RamanShiftCm1=ramanShift, ...
    GeomMeta=struct("period_nm", 920, "particle_r_nm", 260), ...
    RegionMeta=struct("selection_tag", "sel9", "edim", "domain"));
ComsolH5Archive.writeNearfieldFieldBatch(tmpH5, "geom_0002", "volume", 1, E_vol2);

sumTbl = table( ...
    ["geom_0001"; "geom_0002"], [1; 2], [850; 920], [220; 260], [4; 4], [nNodes1; nNodes1], [4; 0], ...
    'VariableNames', {'geom_keys','outersolnum','period_nm','particle_r_nm','num_wl','num_vol_nodes','num_surf_nodes'});
ComsolH5Archive.writeNearfieldSummary(tmpH5, sumTbl);

% Verify chunking and deflate filters via h5info
dsInfo = h5info(char(tmpH5), '/nearfield/geom_0001/volume/E_re');
assert(isequal(dsInfo.Dataspace.Size, [nNodes1, 3, 4]), "E_re dataset shape mismatch.");
assert(isequal(dsInfo.ChunkSize, [nNodes1, 3, 1]), "E_re chunk size must slice 1 wavelength per chunk.");
assert(~isempty(dsInfo.Filters), "E_re must have HDF5 compression/shuffle filters enabled.");

% Verify catalog and slice reads (contiguous and non-contiguous)
cat = ComsolH5Archive.listArchive(tmpH5);
assert(ismember("tbl52", cat.probeTables), "Missing probe table in catalog.");
assert(height(cat.summary) == 2, "Summary table row count mismatch.");

meshRead = ComsolH5Archive.readNearfieldMesh(tmpH5, "geom_0001", "volume");
assert(max(abs(meshRead.coords - cubeCoords), [], "all") < 1e-6, "Coords readback mismatch.");
assert(isequal(meshRead.elements, cubeTets), "Elements readback mismatch.");

E_slice = ComsolH5Archive.readNearfieldFieldSlice(tmpH5, "geom_0001", "volume", [2, 4]);
relErr = max(abs(E_slice - E_vol1(:, :, [2, 4])), [], "all") / max(abs(E_vol1), [], "all");
assert(relErr < 1e-6, "Non-contiguous complex slice readback accuracy error.");

%% 3. Physics verification: computeTwoFreqEFFromFields
% Constant field across unit cube / square: E_L = [1+2i, 0, 0], E_R = [3-1i, 4i, 0]
% Unconjugated dot: (1+2i)*(3-1i) = (3 + 2) + (6 - 1)i = 5 + 5i => |dot|^2 = 50
% Conjugated dot: conj(1+2i)*(3-1i) = (1-2i)*(3-1i) = (3 - 2) + (-1 - 6)i = 1 - 7i => |dot|^2 = 50
% Test phase difference using non-zero y component: E_L = [1+2i, 1, 0], E_R = [1+2i, -1i, 0]
E_const = zeros(nNodes1, 3, 2);
E_const(:, :, 1) = repmat([1 + 2i, 1, 0], nNodes1, 1);
E_const(:, :, 2) = repmat([1 + 2i, -1i, 0], nNodes1, 1);

resUnconj = computeTwoFreqEFFromFields(E_const, [785, 850], ...
    LambdaLaserNm=785, CouplingMode="unconjugated", ...
    Coords=cubeCoords, Elements=cubeTets, PeriodNm=850, RadiusNm=220);
resConj = computeTwoFreqEFFromFields(E_const, [785, 850], ...
    LambdaLaserNm=785, CouplingMode="conjugated", ...
    Coords=cubeCoords, Elements=cubeTets, PeriodNm=850, RadiusNm=220);

expectedUnconjW2 = abs((1 + 2i)^2 - 1i)^2; % (-3 + 4i - i)^2 => |-3 + 3i|^2 = 18
expectedConjW2   = abs(abs(1 + 2i)^2 - 1i)^2; % |5 - i|^2 = 26
assert(abs(resUnconj.accessible_measure - 1.0) < 1e-12, "Unit cube tetrahedral volume must be 1.0.");
assert(abs(resUnconj.EF_mean(2) - expectedUnconjW2) < 1e-11, "Unconjugated two-frequency EF mismatch.");
expectedKappaV = 1.0 - pi * ((440.0)^3) / (3.0 * sqrt(3.0) * 3000.0 * (850.0^2));
assert(abs(resUnconj.kappa - expectedKappaV) < 1e-12, "kappa_V must normalize by full h_sup=3000 nm cell height.");
assert(abs(resUnconj.EE(2) - expectedKappaV * expectedUnconjW2) < 1e-11, "Volumetric EE mismatch.");
assert(abs(resConj.EF_mean(2) - expectedConjW2) < 1e-11, "Conjugated two-frequency EF mismatch.");
assert(abs(resUnconj.EF_max_laser - 36.0) < 1e-11, "Laser EF_max mismatch (||[1+2i,1,0]||^4 = 6^2 = 36).");

% Verify 0-based element connectivity (as returned by COMSOL mpheval pd.t) is auto-normalized
resZeroIdx = computeTwoFreqEFFromFields(E_const, [785, 850], ...
    Coords=cubeCoords, Elements=cubeTets - 1, PeriodNm=850, RadiusNm=220);
assert(abs(resZeroIdx.accessible_measure - 1.0) < 1e-12, "0-based element normalization failed.");
assert(abs(resZeroIdx.EF_mean(2) - expectedUnconjW2) < 1e-11, "0-based element EF_mean mismatch.");

% Surface integral on unit square (area = 1.0)
E_sq = zeros(4, 3, 2);
E_sq(:, :, 1) = repmat([2, 0, 0], 4, 1);
E_sq(:, :, 2) = repmat([3, 0, 0], 4, 1);
resSurf = computeTwoFreqEFFromFields(E_sq, [785, 850], ...
    Coords=sqCoords, Elements=sqTris, ElementDim=2, PeriodNm=850, RadiusNm=220);
assert(abs(resSurf.accessible_measure - 1.0) < 1e-12, "Unit square tri area must be 1.0.");
assert(abs(resSurf.EF_mean(1) - 16.0) < 1e-12 && abs(resSurf.EF_mean(2) - 36.0) < 1e-12, "Surface EF mean mismatch.");
expectedKappaS = 1 + (2*pi/sqrt(3)) * (440/850)^2;
assert(abs(resSurf.kappa - expectedKappaS) < 1e-12, "kappa_S mismatch.");
assert(abs(resSurf.EE(2) - expectedKappaS * 36.0) < 1e-11, "Surface EE mismatch.");

% Edge cases: 1 node, 1 wavelength, and three_invariants
res1x1 = computeTwoFreqEFFromFields(reshape([2+1i, 0, 0], [1, 3, 1]), 785, ...
    CouplingMode="three_invariants", InvariantWeights=[0.5, 0.25, 0.25]);
assert(isequal(size(res1x1.EF_twofreq), [1, 1]) && abs(res1x1.EF_twofreq - 25.0) < 1e-12, "1x1 edge case failed.");

% Store derived EF_twofreq scalar field in H5 and verify readback
ComsolH5Archive.writeNearfieldScalarField(tmpH5, "geom_0001", "volume", "EF_twofreq", ...
    single(resUnconj.EF_twofreq));
efRead = h5read(char(tmpH5), '/nearfield/geom_0001/volume/EF_twofreq');
assert(isequal(size(efRead), [nNodes1, 2]), "EF_twofreq dataset shape mismatch.");

%% 4. Config and error-guard validation
cfg1 = exportComsolArchiveConfig(ModelFile="sample.mph");
assert(cfg1.Mode == "extract_existing" && endsWith(cfg1.OutputH5, "sample_nearfield.h5"), "Config defaults mismatch.");

threw = false;
try
    exportComsolArchiveConfig(ModelFile="sample.mph", Mode="solve_and_stream", PeriodNm=[800; 900], RadiusNm=200);
catch ME
    threw = strcmp(ME.identifier, "exportComsolArchiveConfig:InvalidSweepList");
end
assert(threw, "solve_and_stream config must validate matching PeriodNm/RadiusNm lengths.");

threwBadPath = false;
try
    connectComsolLiveLink(ComsolPath="C:\__nonexistent_comsol_path__");
catch ME
    threwBadPath = strcmp(ME.identifier, "connectComsolLiveLink:InvalidComsolPath");
end
assert(threwBadPath, "connectComsolLiveLink must fail cleanly on invalid ComsolPath.");

fprintf("PASSED all COMSOL HDF5 Archive & Two-Frequency EF tests!\n");

%% Helper geometry builders
function [coords, tets] = buildUnitCubeTetMesh()
    coords = [ ...
        0, 1, 1, 0, 0, 1, 1, 0; ...
        0, 0, 1, 1, 0, 0, 1, 1; ...
        0, 0, 0, 0, 1, 1, 1, 1];
    % Standard 6-tetrahedron decomposition of the unit cube (1-based)
    tets = [ ...
        1, 1, 1, 1, 1, 1; ...
        2, 3, 4, 8, 5, 6; ...
        3, 4, 8, 5, 6, 2; ...
        7, 7, 7, 7, 7, 7];
end

function [coords, tris] = buildUnitSquareTriMesh()
    coords = [ ...
        0, 1, 1, 0; ...
        0, 0, 1, 1; ...
        0, 0, 0, 0];
    tris = [1, 1; 2, 3; 3, 4];
end

function deleteIfFile(p)
    if isfile(p)
        delete(p);
    end
end
