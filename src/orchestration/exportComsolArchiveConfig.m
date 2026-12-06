function cfg = exportComsolArchiveConfig(options)
%EXPORTCOMSOLARCHIVECONFIG Build validated config for headless COMSOL -> HDF5 export.
%
%   cfg = exportComsolArchiveConfig(Name=Value) creates a configuration
%   struct for exportComsolArchiveWorkflow and runComsolSweepToH5, following
%   ASSTEROID's Config -> Workflow orchestration pattern without UI coupling.
%
%   Name-Value Options:
%       ModelFile          - Path to input .mph file (required)
%       OutputH5           - Destination .h5 file path (defaults alongside ModelFile)
%       Mode               - "extract_existing" (default) | "solve_and_stream"
%       Dataset            - Solution dataset tag (default: "" -> auto-detect)
%       TableTags          - Probe table tag(s) to extract (default: "" -> auto-detect)
%       ExportRegions      - Regions to extract: ["volume", "surface"] (default)
%       VolumeSelection    - Volume selection tag/label/IDs (default: "sel9")
%       SurfaceSelection   - Surface selection tag/label/IDs (default: "sel8")
%       VolumeExprs        - Volume E-field expressions (default: ["ewfd.Ex","ewfd.Ey","ewfd.Ez"])
%       SurfaceExprs       - Surface E-field expressions (default: ["Ex_air","Ey_air","Ez_air"])
%       OuterSolIndices    - "all" (default) | "last" | integer indices (extract_existing)
%       WlIndices          - "all" (default) | integer inner solution indices
%       WlBatchSize        - Wavelengths per mpheval batch (default: 16)
%       Refine             - mpheval mesh refinement (default: 1)
%       Pattern            - "lagrange" (default) | "gauss"
%       Smooth             - "material" (default) | "internal" | "none" | "everywhere"
%       ComputeTwoFreqEF   - Compute and store EF_twofreq dataset (default: true)
%       LambdaLaserNm      - Laser wavelength in nm (default: 785.0)
%       CouplingMode       - "unconjugated" (default) | "conjugated" | "isotropic_magnitude"
%       DeflateLevel       - HDF5 gzip compression level 0..9 (default: 4)
%       PeriodNm           - Vector of periods (nm) for Mode="solve_and_stream"
%       RadiusNm           - Vector of radii (nm) for Mode="solve_and_stream"
%       StudyTag           - Study tag to execute per geometry (default: "std2")
%       ParamNodeTag       - Parametric sweep node tag under StudyTag (default: "param")
%       KeepMphLastOnly    - Force keepsol='last' during solve_and_stream (default: true)
%       ComsolPath         - Optional COMSOL installation path
%       Port               - COMSOL mphserver port (default: 2036)
%
%   See also: exportComsolArchiveWorkflow, exportComsolToH5, runComsolSweepToH5

    arguments
        options.ModelFile (1,1) string = ""
        options.OutputH5 (1,1) string = ""
        options.Mode (1,1) string {mustBeMember(options.Mode, ["extract_existing", "solve_and_stream"])} = "extract_existing"
        options.Dataset (1,1) string = ""
        options.TableTags string = string.empty(0, 1)
        options.ExportRegions string = ["volume", "surface"]
        options.VolumeSelection = "sel3"
        options.SurfaceSelection = "sel2"
        options.VolumeExprs (1,3) string = ["ewfd.Ex", "ewfd.Ey", "ewfd.Ez"]
        options.SurfaceExprs (1,3) string = ["Ex_air", "Ey_air", "Ez_air"]
        options.OuterSolIndices = "all"
        options.WlIndices = "all"
        options.WlBatchSize (1,1) double {mustBePositive, mustBeInteger} = 16
        options.Refine (1,1) double {mustBePositive, mustBeInteger} = 1
        options.Pattern (1,1) string {mustBeMember(options.Pattern, ["lagrange", "gauss"])} = "lagrange"
        options.Smooth (1,1) string {mustBeMember(options.Smooth, ["material", "internal", "none", "everywhere"])} = "material"
        options.ComputeTwoFreqEF (1,1) logical = true
        options.LambdaLaserNm (1,1) double {mustBePositive} = 785.0
        options.CouplingMode (1,1) string {mustBeMember(options.CouplingMode, ...
            ["unconjugated", "conjugated", "isotropic_magnitude"])} = "unconjugated"
        options.DeflateLevel (1,1) double {mustBeInteger, mustBeInRange(options.DeflateLevel, 0, 9)} = 4
        options.PeriodNm (:,1) double = double.empty(0, 1)
        options.RadiusNm (:,1) double = double.empty(0, 1)
        options.StudyTag (1,1) string = "std2"
        options.ParamNodeTag (1,1) string = "param"
        options.KeepMphLastOnly (1,1) logical = true
        options.ComsolPath (1,1) string = ""
        options.Port (1,1) double {mustBePositive, mustBeInteger} = 2036
    end

    cfg = options;
    if strlength(cfg.OutputH5) == 0 && strlength(cfg.ModelFile) > 0
        [mDir, mBase, ~] = fileparts(cfg.ModelFile);
        cfg.OutputH5 = fullfile(mDir, mBase + "_nearfield.h5");
    end

    if cfg.Mode == "solve_and_stream"
        if numel(cfg.PeriodNm) ~= numel(cfg.RadiusNm) || isempty(cfg.PeriodNm)
            error("exportComsolArchiveConfig:InvalidSweepList", ...
                "solve_and_stream mode requires matching non-empty PeriodNm and RadiusNm vectors.");
        end
    end
end
