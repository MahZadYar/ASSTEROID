# Changelog

All notable changes to **ASSTEROID** (*Adaptive Sampling, Surrogate Training, Exploration and Refinement for Optimal Inverse Design*) are documented in this file.

The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [8.0.0] - 2026-12-30

Publication & Zenodo DOI release aligned with **`REE-AuNPoM-Hex`**: *Raman Enhancement Efficacy: A Spatially and Spectrally Aware Design Metric for Plasmonic SERS Metasurfaces* (Maziar Moussavi & Sigitas Tamulevičius, Institute of Materials Science, Kaunas University of Technology).

### Added
- **Centralized Version & Provenance SSoT**: Added [`src/utils/assteroidVersion.m`](src/utils/assteroidVersion.m) (`8.0.0`, `REE-AuNPoM-Hex`) and stamped `SoftwareVersion` into `db.Global` (`createDatabaseStruct`, `DatabaseEngine.saveDatabase`, `saveDatabaseAsync`), HDF5 root attribute `software_version` (`exportDatabaseToHDF5`), and `AssteroidSession.getStatusStruct()`.
- **Canonical Deduplication Utility**: Added [`src/data/dedupGeometries.m`](src/data/dedupGeometries.m) supporting `(period, radius)` and legacy `(p, r)` coordinates, configurable rounding tolerance, `Keep="first"|"last"`, and preservation of shared `[1 x L]` spectral axes.
- **Zenodo & Release Readiness**: Added flat GitHub-format [`.zenodo.json`](.zenodo.json), this `CHANGELOG.md`, and automated release-readiness verification (`tests/test_v8_release_readiness.m`).
- **Structured Project Metadata References**: Replaced the premature `PaperDOI` field in `db.Global` with canonical system metadata (`Geometry`, `Substrate`, `Solver`) and machine-readable identifier reference arrays (`DesignParams`, `TargetMetrics`), auto-detected from `db.Schema`, `db.Sim`, and `db.Pred` via [`src/data/summarizeProjectMetadata.m`](src/data/summarizeProjectMetadata.m) on save, HDF5 export, status refresh, and Stage 0 **Auto-detect** (`AutoFillMetadata`).

### Changed
- **Default 12h Piecewise `ray_tensor` Training Schedule**: Preserved and promoted the calibrated publication training defaults (`MaxEpochs=2150`, `LearningRate=1e-3`, `LearnRateSchedule="piecewise"`, `LearnRateDropFactor=0.85`, `LearnRateDropPeriod=50`, `GradientThreshold=1.0`, `FeatureSchema="v4_ray"`) across `trainingConfig.m`, `train_surrogate_dnn.m`, `TrainingController.m`, `training_tab.html`, `run_dnn_pipeline.m`, and `test_ray_tensor.m`.
- **Refactored MVC Shell (`assteroid_app.m`)**: Slimmed `scripts/apps/assteroid_app.m` from `6,313` lines down to `<1,800` lines by removing 69+ unreachable pre-MVC fallback handlers and dead local functions while wiring `assteroidVersion()` and `resolveRefractiveIndexStruct` into `fig.UserData.app`, replacing `feature('getpid')` with `matlabProcessID()`, and replacing `parula` fallback colormaps with 13-node OKHSL interpolation.
- **Portable Checkpoint Paths**: Replaced hardcoded `C:/tmp/DNNCheckPoints` primary paths with `fullfile(tempdir, "ASSTEROID_DNNCheckPoints")` / `_archive` in `train_surrogate_dnn.m` and `TrainingController.m` (retaining legacy read-only lookup fallback when present).
- **Refactored Data & Physics Utilities**: Converted `remove_allData_duplicates.m` (delegating to `dedupGeometries`) and `remove_extremes.m` into clean validated functions; converted `src/physics/corr_calc.m` into a dual-mode utility computing hexagonal loading factors (`[kappa_S, kappa_V] = corr_calc(period, radius)`) and pairwise log-correlations.
- **Canonical Nomenclature, Windows & Monotonic 9-Gas Order**: Reordered `getBuiltInAnalyteCatalog.m` and UI badges monotonically by dominant Stokes shift (`SF6`, `SO2`, `CO2`, `C2H2`, `H2S`, `CH4`, `C2H4`, `NH3`, `H2O`); standardized default dimensionless windows to `[0.70, 1.80] x [0.10, 0.98]` and Raman shift windows to `[100, 4200] cm^-1`; replaced legacy `Stokes frame` / `bare efficacy` / `#00e8ff` cyan / `parula` strings across UI, JS, CLI scripts, and docs; scrubbed legacy grant labels from all active files.
- **Modernized CLI Scripts & HTML5/CSS UI**: Updated all HTML views, CSS headers (`.v8-version-pill` alongside `.v7-version-pill`), `matlab_bridge.js` OKHSL toasts, standalone apps, and `scripts/{pipeline,sampling}/*.m` to `v8.0.0`, `database.mat`, `ray_tensor_model.mat`, and `REE-AuNPoM-Hex_dataset.h5` / `REE-AuNPoM-Hex_ray_tensor.onnx`; redesigned the Stage 2 Adaptive Sampling tab (`adaptive_sampling_app.html`) to match the unified OKHSL layout across Stages 0–6.
- **Documentation & Tests**: Overhauled `README.md`, `CITATION.cff`, `docs/*.md`, and `src/orchestration/CONVENTIONS.md` to match the final manuscript (11 canonical `m|n_p±` basins, 132 primary / 165 total optima, 3-pillar `REE-AuNPoM-Hex` ecosystem); hardened `test_database_engine.m`, `test_nan_points_extraction.m`, `test_reproduce_bug.m`, and `test_pipeline.m` for portable execution.

### Fixed
- **`createDataPredictor` `[1 x L]` & `SpectralStorage` Support**: Fixed `N_sim = size(lambdaAll, 1)` bug (changed to `numel(allData.period)` with row clamping and `SpectralStorage.decodeField(...)` decoding), eliminating `Index in position 1 exceeds array bounds` warnings in `test_multi_analyte_pipeline.m` and `test_optimize_controller.m`.
- **`validatePipelineConfig` Backslash Parsing**: Added `'%s'` format specifier to `MException(...)` so Windows file paths with backslashes are never truncated as escape sequences.
- **`remove_extremes.m` Syntax Error (`ENDCT2`)** and **`audit_simulation_consistency.m` Duplicate Branch (`IFBDUP`)**.
- **Missing `fig.UserData.app.resolveRefractiveIndexStruct` Binding** called by `DatabaseController.m`.
- **Zero-Warning Static Analysis**: Resolved all `codeIssues` errors and warnings across `src/`, `scripts/`, and `tools/`, upgrading `mustBeInRange` validators to `mustBeBetween`.
- **Console Log-Level Classification**: Replaced substring `/fault/` matching in `console_panel.html` with word-boundary `classifyLogLevel(text)` so informational `"default"` messages (e.g., default analyte/RI loads) are never colored red as errors.
- **HDF5 Empty Struct-Array Export Guard**: Guarded `exportDatabaseToHDF5>walkStruct` against empty and non-scalar struct arrays (such as `db.Basins.polygons`), fixing crashes when exporting freshly initialized databases.
- **R2026a `uihtml` String-Scalar Coercion**: Added `asText()` / `asList()` helpers in `database_tab.html` to safely unwrap 1-element JS arrays emitted by MATLAB R2026a `sendEventToHTMLSource`, eliminating `TypeError` warnings on `DbStatus` across all 7 tabs.

## [7.7.1] - 2026-12-20
- Maintenance alignment and baseline calibration prior to the `v8.0.0` publication release.

## [7.7.0] - 2026-12-18
- Added surrogate-guided adaptive spectral knot placement (`generateAdaptiveSpectralGrid.m`, `runAdaptiveSpectralSamplingWorkflow.m`).

## [7.5.0] - 2026-12-06
- Added headless COMSOL 6.4 LiveLink → HDF5 probe and Option A 3D near-field export pipeline (`ComsolH5Archive`, `exportComsolToH5`, `exportComsolArchiveWorkflow`, `run_export_comsol_h5.m`) and vectorized two-frequency reciprocity post-processing (`computeTwoFreqEFFromFields.m`).

## [7.3.0] - 2026-11-28
- Added Co-Moving Dual-Frame Ray Tensor Network (`ray_tensor`, `822,666` default 4-head learnables), `v4_ray` 9D physics feature schema, and optional geometry-space IDW sample weighting.

## [7.2.0] - 2026-11-20
- Added in-place `db.Optima` overwrite matching `(optimizedMetric, basinTag)` on save.

## [7.1.0] - 2026-11-15
- Expanded built-in Raman gas library to 9 species (added `SF6`, `SO2`, `CO2`), added clean keyed `*_<KEY>` defaults, per-batch OOM-free scalar reduction (`StoreSpectra=false`), and non-conflicting Stage 4 branch merging (`MergeExisting`).

## [7.0.0] - 2026-11-05
- Simultaneous multi-analyte suite, workspace working-analyte selection (`db.Global.SelectedAnalytes`), unified OKHSL dark theme across all 7 HTML5 tabs, and `Fira Sans` / `Fira Math` plot standardization (`applyAssteroidPlotStyle.m`).

## [6.5.0] - 2026-10-25
- Added out-of-sample optima FEM verification branch (`db.Optima.Sim`) and Tier 4 surrogate verification audit (`computeOptimaFemVerificationMetrics.m`).

## [6.3.0] - 2026-10-15
- Introduced Geometry–Spectrum Factorized Tensor Network (`gs_tensor`), physically bounded output heads, and `v3_physics` 8D feature schema.

## [6.0.0] - 2026-09-28
- Added Low-Rank Tensor-Product ResNet (`tensor_resnet`), Peak-Weighted MSE (`peak_mse`), Duan log-normal smearing calibration, $C^2$-smooth gold dispersion, and live log-log diagnostics.

## [5.3.0] - 2026-09-01
- Persistent watershed modal catchment basin architecture (`db.Basins`), basin merging, 50% dynamic-range MultiStart seed filtering, and unified global console.
