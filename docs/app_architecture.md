# ☄️ ASSTEROID App Architecture & Integration (Version 8.0.0)

**Scope:** Decoupled MVC controller architecture, session state management, shared HTML5 design token system, and MATLAB backend coupling  
**Audience:** Developers maintaining or extending the computational platform  
**Implementation:** [`scripts/apps/assteroid_app.m`](../scripts/apps/assteroid_app.m) (launched via [`ASSTEROID.m`](../ASSTEROID.m) or [`start_app.m`](../start_app.m))  
**Controller Layer:** [`src/app/controllers/`](../src/app/controllers/) | **Session State:** [`src/app/state/`](../src/app/state/) | **Database Engine:** [`src/data/DatabaseEngine.m`](../src/data/DatabaseEngine.m)

---

## 1. Quick Start for Developers

### App Entry Points

```matlab
ASSTEROID             % Canonical launcher: initializes paths and launches assteroid_app
start_app             % Convenience alias (delegates to ASSTEROID)
assteroid_app         % Direct app figure constructor
```

### Full 7-Stage Architectural Hierarchy

```mermaid
flowchart TD
    subgraph App ["☄️ ASSTEROID Main Platform (uifigure)"]
        Session["🧠 AssteroidSession (src/app/state/)<br/><i>Centralized session buffers, dirty tracking, DB state</i>"]
        DBEngine["💾 DatabaseEngine (src/data/DatabaseEngine.m)<br/><i>High-performance ~4GB dataset manager, transactional safety</i>"]
        TG["Main Tab Group (uitabgroup)"]

        TG --> S0["💾 Stage 0: Database Manager<br/><code>database_tab.html</code><br/><i>DatabaseController.m</i>"]
        TG --> S1["📥 Stage 1: Ingestion & QA<br/><code>import_tab.html</code><br/><i>ImportController.m</i>"]
        TG --> S2["🎯 Stage 2: Adaptive Sampling<br/><code>adaptive_sampling_app.html</code><br/><i>SamplingController.m</i>"]
        TG --> S3["🧠 Stage 3: DNN Surrogate Training<br/><code>training_tab.html</code><br/><i>TrainingController.m</i>"]
        TG --> S4["🔮 Stage 4: Dense Landscape Prediction<br/><code>visualization_export_tab.html</code><br/><i>PredictionController.m</i>"]
        TG --> S5["🔍 Stage 5: Multimodal Optimization<br/><code>optimization_tab.html</code><br/><i>OptimizeController.m</i>"]
        TG --> S6["🌌 Stage 6: Multi-Dimensional Visualization<br/><code>visualize_tab.html</code><br/><i>VisualizeController.m</i>"]

        Console["🖥️ Global Console & Process Monitor<br/><i>Live stdout/stderr stream + Unified emergency stop button</i>"]
    end
    Session <--> DBEngine
    Session <--> TG
    TG <--> Console
```

Each stage integrates:

- **HTML5/CSS3 View (`uihtml`)** ([`scripts/apps/*_tab.html`](../scripts/apps/)) — Responsive UI styled with shared design tokens
- **Specialized MATLAB Controller** ([`src/app/controllers/*Controller.m`](../src/app/controllers/)) — Decoupled event router and workflow coordinator
- **MATLAB Visualizer Panel** — High-performance 2D contour, training convergence, or 3D volumetric axes
- **Bidirectional Event Bridge** ([`scripts/apps/shared/js/matlab_bridge.js`](../scripts/apps/shared/js/matlab_bridge.js)) — Robust event dispatching and contract serialization

---

## 2. Decoupled MVC Controller Architecture

Version 5.0 enforces a strict Model-View-Controller (MVC) separation:

```mermaid
graph LR
    subgraph View ["View Layer (HTML5/CSS)"]
        HTML["*_tab.html views"]
        Tokens["assteroid_tokens.css"]
        Comps["assteroid_components.css"]
        Bridge["matlab_bridge.js"]
    end

    subgraph Controller ["Controller Layer (MATLAB)"]
        Router["assteroid_app.m"]
        Ctrl["*Controller.m classes<br/>(src/app/controllers/)"]
    end

    subgraph Model ["Model & State Layer"]
        Session["AssteroidSession.m<br/>(src/app/state/)"]
        Engine["DatabaseEngine.m<br/>(src/data/)"]
        Workflows["Core Pipelines<br/>(src/orchestration/)"]
    end

    HTML -->|sendEventToMATLAB| Bridge
    Bridge --> Router
    Router --> Ctrl
    Ctrl <--> Session
    Ctrl <--> Engine
    Ctrl --> Workflows
    Workflows --> Ctrl
    Ctrl -->|sendEventToHTMLSource| Bridge
    Bridge --> HTML
```

### Central Session State: `AssteroidSession`

**Location:** [`src/app/state/AssteroidSession.m`](../src/app/state/AssteroidSession.m)

```matlab
session = AssteroidSession(workFolder);
% Manages:
%   session.workDir         - Active workspace directory
%   session.db              - Current in-memory Structure-of-Arrays (SoA) database
%   session.dbFile          - Absolute path to active .mat database
%   session.dbDirty         - Boolean unsaved-changes indicator
%   session.visState        - Visualization and grid inference cache
%   session.process         - Running workflow state, background job handles
%   session.broadcastDbStatus() - Cross-stage reactive event broadcaster
```

### High-Performance Master Database Engine: `DatabaseEngine`

**Location:** [`src/data/DatabaseEngine.m`](../src/data/DatabaseEngine.m)

Designed to handle large databases scaling to **~4GB** without memory leaks or UI latency:

- **Chunked In-Place Loading:** Validates SoA headers before deep loading, avoiding redundant copies of massive 2D spectral arrays (`[N_geom × 406]`).
- **Transactional Writes:** Saves to temporary shadow files (`*.mat.tmp`) before atomic rename, preventing database corruption if a save is interrupted.
- **Dirty-State Auditing:** Tracks state mutations; automatically signals Stage 0 and status banners across tabs when data has unsaved changes.
- **Log Notifications:** Dispatches event notifications and console logs when multi-gigabyte operations commence and conclude.

---

## 3. Cosmic Design Tokens & Shared Component System

Visual styling across all 7 HTML views and MATLAB figure axes is governed by a unified atomic token hierarchy derived from [`docs/Pallette.svg`](Pallette.svg):

### The Four Spectral Color Families

| Family | Role | Primary Key (Middle Column) | Tonal Variants |
| :--- | :--- | :--- | :--- |
| **Row A (Cobalt Blue)** | Backgrounds, Structural Borders, Info | **`A40` (`#241ec3`)** | `A10` (`#000117`) to `A90` (`#d1ddff`) |
| **Row B (Electric Violet)** | Deep Neural Surrogates & AI Models | **`B50` (`#7f00e0`)** | `B10` (`#060011`) to `B95` (`#f1ebff`) |
| **Row C (SERS Teal)** | Primary Brand Accent, SERS Enhancements | **`C60` (`#27928d`) / `C70` (`#48b2ac`)** | `C12` (`#000808`) to `C98` (`#e4fffc`) |
| **Row D (Luminous Gold)** | Optima Maxima, Resonant Hotspots, Warnings | **`D70` (`#c9942c`) / `D80` (`#ebb34f`)** | `D15` (`#110a00`) to `D98` (`#fff8eb`) |
| **Row G (Neutrals)** | Contrast Hierarchy & Typography | `G10` (`#030303`) to `G98` (`#f8f8f8`) | `G10`–`G40` surfaces; `G50`–`G98` text |

### Continuous Colormap & Typography Alignment

The continuous colormap used in 2D/3D surface plots ([`src/vis/AssteroidColormap.txt`](../src/vis/AssteroidColormap.txt)) directly interpolates the 13 monotonic OKHSL key stops (`A10` → `D98`) of `Pallette.svg`, bridging qualitative UI tokens and physical field representations, while 1D metric curves in [`src/vis/plotSpectraLines.m`](../src/vis/plotSpectraLines.m) follow the uniform 60% lightness 8-metric hue grammar (`D60` Gold → `Abs`, `C60` Teal → `EF_max`, `B60` Purple → `EE_V`, `A60` Blue → `EE_S`). All MATLAB plots enforce **`Fira Sans`** (prose/labels) and **`Fira Math`** (dense mathematical expressions) via [`src/vis/applyAssteroidPlotStyle.m`](../src/vis/applyAssteroidPlotStyle.m) and [`src/vis/pubAssteroidMath.m`](../src/vis/pubAssteroidMath.m), defaulting to readable desktop UI sizing (`Context="ui"`: `10 pt` regular ticks/legends, `9 pt` regular annotations, `9.5 pt` subtitles, `11 pt` bold axis/colorbar labels & subplot titles, `12 pt` bold super-titles) while supporting `6–9 pt` publication sizing (`Context="print"`: `7 pt` regular ticks/notes, `8 pt` regular legends & axis/colorbar labels, `8 pt` bold subplot titles, `9 pt` bold super-titles; see workspace `STYLE.md`).

### Shared CSS & JavaScript Resources

- [`scripts/apps/shared/css/assteroid_tokens.css`](../scripts/apps/shared/css/assteroid_tokens.css): Atomic tokens (`--pal-*`) and semantic roles (`--bg-primary: #060812;`, `--bg-secondary: #0c1020;`, `--accent: #48b2ac;`, `--border: #162038;`).
- [`scripts/apps/shared/css/assteroid_components.css`](../scripts/apps/shared/css/assteroid_components.css): Unified buttons (`.btn-primary`, `.btn-purple`, `.btn-gold`), status badges, progress bars, cards, and custom scrollbars.
- [`scripts/apps/shared/js/matlab_bridge.js`](../scripts/apps/shared/js/matlab_bridge.js): Unified bi-directional communication layer providing `window.matlabBridge.send()`, `on()`, and progress reporting.

---

## 4. Stage-by-Stage Implementation Reference

### Stage 0: Master Database Manager

- **HTML View:** [`scripts/apps/database_tab.html`](../scripts/apps/database_tab.html)
- **Controller:** [`src/app/controllers/DatabaseController.m`](../src/app/controllers/DatabaseController.m)
- **Features:** Hierarchical dataset browser across all branches (`db.Sim`, `db.Interp`, `db.Pred`, `db.Optima` with sub-branches `db.Optima.Sim` (FEM verification), `db.Optima.Pred`, `db.Optima.Interp`, `db.Basins`, `db.Model`, `db.RI`, `db.Schema`), schema compliance checking, dirty status tracking, transactional atomic file writes (defaulting to `Database/database.mat` and exporting publication HDF5/ONNX bundles to `Database/Published/` when present), curated `db.Global` project metadata (`ProjectName`, `Authors`, `Geometry`, `Substrate`, `Solver`, `DesignParams`, `TargetMetrics`, `Description` — with `PaperDOI` removed and structured identifier references derived via [`summarizeProjectMetadata`](../src/data/summarizeProjectMetadata.m) from `db.Schema`/`db.Sim`/`db.Pred` on status refresh, save, HDF5 export, and `AutoFillMetadata`), built-in 9-analyte gas-phase Raman fingerprint library ($\text{SF}_6$, $\text{SO}_2$, $\text{CO}_2$, $\text{C}_2\text{H}_2$, $\text{H}_2\text{S}$, $\text{CH}_4$, $\text{C}_2\text{H}_4$, $\text{NH}_3$, $\text{H}_2\text{O}$) plus user-registered custom analytes in `db.Global.AnalyteLibrary` (`AddCustomAnalyte` / `RemoveCustomAnalyte`), workspace **Working Analytes** selection persisted in `db.Global.SelectedAnalytes` (`SetSelectedAnalytes` with quick *All* / *Built-in* / *Clear* toggles and ★ active-fallback assignment), `#v7LaunchHero` release overview card (v8.0.0), unified OKHSL styling (`assteroid_tokens.css` / `assteroid_components.css`), version stamping (`assteroidVersion()`), and unified session state projection (`AssteroidSession.getStatusStruct()` exposing `analyteLibrary`, `analyteKeys`, `selectedAnalytes`, `simAnalyteKeys`, `predAnalyteKeys`, `designParams`, `targetMetrics`, `autoDesignParams`, and `autoTargetMetrics`).
- **Key Events:** `RequestDbStatus`, `LoadDatabase`, `SaveDatabase`, `BackupDatabase`, `UpdateMetadata`, `AutoFillMetadata`, `BrowseBranchFile`, `LoadBranch`, `ClearBranch`, `AddCustomAnalyte`, `RemoveCustomAnalyte`, `SetSelectedAnalytes`.

### Stage 1: Ingestion & Sweep QA

- **HTML View:** [`scripts/apps/import_tab.html`](../scripts/apps/import_tab.html)
- **Controller:** [`src/app/controllers/ImportController.m`](../src/app/controllers/ImportController.m)
- **Features:** Multi-file COMSOL sweep parsing (browsing into `Database/Raw/Simulation/` when present), electromagnetic passivity check ($0 \leq \mathrm{Abs} \leq 1$), non-finite (`±Inf`) probe outlier sanitization to `NaN`, unit normalization, schema-aware fine-grained coordinate $(p, r, \lambda)$ merge semantics with configurable geometry coordinate match tolerance ($\Delta p, \Delta r$, default $10^{-3}\text{ nm}$) and wavelength match tolerance ($\Delta\lambda$, default $10^{-4}\text{ nm}$), dynamic NaN padding for multi-batch spectral extensions and metric introductions (e.g. `E4_max`), partial-batch backfilling, direct in-memory `db.Sim` synchronization, deprecated `prl_sweep.mat` file decoupling, and QA plot generation. The packing base is the in-memory session database (`ExistingDb`), so unsaved branches (e.g. freshly saved `db.Optima`) are never replaced by the on-disk file.
- **Target branch & multi-analyte ingestion:** `TargetBranch = "Sim"` (default) or `"Optima.Sim"`, with selectable `AnalyteKeys` / `AnalyteLibrary` (initialized from `selectedAnalytes` with `working` / `all` / `none` pills) to compute clean keyed scalar reductions (`*_<KEY>`, e.g., `EE_V_CH4`, `EE_V_H2S`) simultaneously alongside active `*_analyte`, `*_broad`, and `*_laser` during both `RunImport` and `RecalculateDerived`. The `"Optima.Sim"` target imports the high-resolution FEM verification sweep of saved optima via [`mergeOptimaVerificationData`](../src/data/mergeOptimaVerificationData.m): each imported geometry is matched to the nearest `db.Optima` row (Euclidean $(P, r)$ distance $\le$ `OptimaMatchTolerance`, default $0.5\text{ nm}$) and stored **row-aligned** with `db.Optima` in `db.Optima.Sim` (canonical `period`/`radius` of the optimum, simulated `femPeriod`/`femRadius`, `matchDistance`, `optimaIndex`, `isVerified`, `basinTag`, `optimizedMetric`, `surrogateMetricValue`, plus the spectral fields and derived `_laser`/`_broad`/`_analyte`/`_<KEY>` scalars). Optima sharing one geometry share one FEM simulation; merge mode assembles multi-batch sweeps (wavelength union) while preserving row alignment; unmatched optima and unused geometries are reported (`ImportWarning`). `db.Sim` and the surrogate training set are untouched, and the Raman window is checked against `db.Sim.StokesWindow`. `RecalculateDerived` also honours the target branch.
- **Key Events:** `PreviewFile`, `RunImport`, `RecalculateDerived`, `BrowseFile`, `RefreshDbState`, `SaveDatabaseRequest`, `StopProcess`.

### Stage 2: Adaptive Parameter Sampling

- **HTML View:** [`scripts/apps/adaptive_sampling_app.html`](../scripts/apps/adaptive_sampling_app.html)
- **Controller:** [`src/app/controllers/SamplingController.m`](../src/app/controllers/SamplingController.m)
- **Features:** 9-point Laplacian curvature calculation, dual-tier minimum-distance rejection sampling, failed/unconverged geometry extraction, and COMSOL batch table export.
- **Key Events:** `ComputeDensity`, `GenerateBatch`, `HighlightNanPoints`, `ExportBatch`.

### Stage 3: DNN Surrogate Training

- **HTML View:** [`scripts/apps/training_tab.html`](../scripts/apps/training_tab.html)
- **Controller:** [`src/app/controllers/TrainingController.m`](../src/app/controllers/TrainingController.m)
- **Features:** Dynamic target discovery from `db.Sim` via [`discoverSimSpectralMetrics`](../src/data/discoverSimSpectralMetrics.m) and [`resolveRequestedTrainMetrics`](../src/orchestration/resolveRequestedTrainMetrics.m) (`DbStatus.simSpectralMetrics` populates `#metricsToTrainGrid` automatically on load/refresh, with `"auto"` CLI target discovery, `EF_max`/`M2_max`/`E4_max` aliasing, and non-finite `±Inf` probe outlier filtering across `YTrainRaw`/`YValidationRaw`/`YTestRaw`), physics-informed 9-input co-moving dual-frame (`v4_ray`, default since v7.5.5) or 8-input (`v3_physics`) surrogate configuration with five selectable backbones: the **Co-Moving Dual-Frame Ray Tensor Network (`"ray_tensor"`, default since v7.5.5, 822,666 4-head learnables)** pairing weight-shared Pump/Stokes `"CBT"` atlas encoding (`rayPackFrames`/`rayUnpackPump`/`rayUnpackStokes`/`rayAverageFrames`) with a zero-at-$\lambda_L$ `shift_gate`, optional linear ray warp (`rayWarp`), dispersion residual width (`dispWidth`), atlas residual blocks (`numAtlasBlocks`), and decoupled single-wavelength vs. two-frequency readout heads — the **Geometry–Spectrum Factorized Tensor Network (`"gs_tensor"`, v6.4, 507,268 learnables for 4 heads / 473,987 for 3 heads)** with a $\lambda$-blind Geometry Stem (`geo_slice` $\to$ `geo_fc1 [64]` $\to$ `geo_fc2 [128]`) gating a Geo-Spectral Trunk (`spec_fc1 [128]` $\to$ `spec_fc2 [256]`, with selectable `specFeatures`: `"all"`, `"no_geo_logs"`, `"spectral_only"`) through geometry-conditioned bilinear residual blocks with identity skips and decoupled physically bounded readout heads (`h1_*`..`h4_*` for $\mathrm{Abs}, \mathrm{EF}_{\max}, \mathrm{EE}_V, \mathrm{EE}_S$; `sigmoidLayer` for absorptance, `softplusLayer` for log-transformed $\mathrm{EF}_{\max}$ and $\mathrm{EE}_D$, fixed `scalingLayer` z-scoring) — plus its ungated ablation `"lean_resnet"` (432,260 learnables for 4 heads / 398,979 for 3 heads), and the legacy Standard Residual Network (`"resnet"`) and Low-Rank Tensor-Product ResNet (`"tensor_resnet"`, rank-$R$ Bilinear/Tucker Hadamard core). All sizes and optional inverse-density sample weighting (`SampleWeighting`: `"none"` | `"idw"`) are exposed in the UI (gs/lean/ray: model width, residual blocks, geometry/spectral or atlas/dispersion encoder widths, ray-warp toggle, head sizes, hidden activation, bounded heads, zero-init residual outputs; legacy: FC1a/FC1b/FC2a, rank R) with a live learnable-parameter estimate; the UI payload is converted by [`networkConfigFromUI`](../src/utils/networkConfigFromUI.m) and the network is assembled by [`buildSurrogateNetwork`](../src/modeling/buildSurrogateNetwork.m). Also: uniform `"mse"` or resonance-focused Peak-Weighted MSE (`"peak_mse"`), Duan log-normal smearing calibration, learning rate schedules (polynomial/cosine/piecewise/warmup), real-time epoch-throttled log-log loss curves on the right panel, full per-iteration training history persistence (`iteration`, `epoch`, `trainingLoss`, `trainingRMSE`, `learningRate`, `elapsedSec`, `validationIteration`, `validationEpoch`, `validationLoss`, `validationRMSE`, `outputNetworkIteration`, `stopReason`) stored in `model.trainingHistory` and `db.Model.TrainingHistory` (plottable offline via [`plotTrainingHistory`](../src/orchestration/plotTrainingHistory.m)), LayerNorm monitoring, Four-Tier Generalization evaluation (`EvaluateModelPerformance` via [`computeSurrogateEvaluationMetrics`](../src/modeling/computeSurrogateEvaluationMetrics.m) with per-target finite masking: Tier 1 holdout, Tier 2 IDW, Tier 3 optima RoI — unique optimum geometries, global-range NRMSE — and, when `db.Optima.Sim` exists, Tier 4 full-wave FEM verification via [`computeOptimaFemVerificationMetrics`](../src/modeling/computeOptimaFemVerificationMetrics.m): spectral fidelity on training-grid vs unseen wavelengths, the eight integrated metrics with identical spectral integration, per-optimum errors and basin-ranking agreement/regret; LaTeX tables `latexSummary` + `latexOptimaSummary`; persisted into `db.Model.Evaluation`, `db.Model.PerformanceReport`, and `db.Optima.Verification` via [`storeEvaluationResultsInDb`](../src/modeling/storeEvaluationResultsInDb.m) and auto-saved when a database file is open), and checkpoint persistence.
- **Key Events:** `RunTraining`, `StopTraining`, `RefreshDbState`, `ClientReady`, `EvaluateModelPerformance`, `BrowseCheckpointFile`, `BrowseCheckpointDir`, `FindLatestCheckpoint`, `SaveDatabaseRequest`.
- **Execution model (background worker):** In *App Right Panel* progress mode, `trainnet` never runs on the GUI thread. `TrainingController.startWorkerTraining` submits [`runTrainingWorker`](../src/orchestration/runTrainingWorker.m) to a 1-worker local process pool (`parfeval`) and returns immediately, so the app stays fully responsive.
  - Progress streams back via `parallel.pool.DataQueue` (time-throttled to ~1 s); `afterEach` updates the loss curve without calling `drawnow`.
  - **Stop:** the first click writes a flag file and `trainnet` stops at the next iteration (the partial model is still saved); a second click force-cancels the worker.
  - **Persistence order:** the worker writes `OutputModelFile` and a recovery copy `DNNCheckpoints/last_training_result.mat` *before* returning. On completion the client merges `db.Model`/`db.RI` into the live database and saves it *before* any plot updates.
  - Closing the app during training requests a graceful stop and keeps the pool alive so the model is still written.
  - Set `executionMode = "in-process"` (or choose the MATLAB monitor) to use the legacy in-process path.

```mermaid
sequenceDiagram
    participant UI as "training_tab.html"
    participant TC as "TrainingController (GUI thread)"
    participant W as "Process worker (runTrainingWorker)"
    UI->>TC: RunTraining
    TC->>W: parfeval(cfg, DataQueue, stopFile, resultFile)
    TC-->>UI: returns immediately (app responsive)
    loop every ~1 s
        W-->>TC: DataQueue "iter" batch
        TC-->>UI: Progress + loss curve
    end
    UI->>TC: StopProcess (optional)
    TC->>W: create stop flag file
    W->>W: save model + recovery file
    W-->>TC: future finished (afterAll)
    TC->>TC: merge db.Model and save DB, then update plots
    TC-->>UI: TrainComplete
```

### Stage 4: Dense Landscape Prediction

- **HTML View:** [`scripts/apps/visualization_export_tab.html`](../scripts/apps/visualization_export_tab.html)
- **Controller:** [`src/app/controllers/PredictionController.m`](../src/app/controllers/PredictionController.m)
- **Features:** Dynamic metric/variant table synchronized automatically from `db.Model` (`modelTargetNames` via [`discoverModelTargetMetrics`](../src/data/discoverModelTargetMetrics.m)) in DNN mode or `db.Sim` (`simSpectralMetrics` via [`discoverSimSpectralMetrics`](../src/data/discoverSimSpectralMetrics.m)) in Interpolation mode, base target derivation via [`deriveBaseTargetsFromSelection`](../src/data/deriveBaseTargetsFromSelection.m), canonical/alias field selection (`Abs`/`EF_max`/`EE_V`/`EE_S` and custom fields, including simultaneous per-analyte `<metric>_<KEY>` pills with `Working` / `All` / `None` quick toggles synchronized to `DbStatus.selectedAnalytes`) via [`selectPredictionFieldsCanonical`](../src/data/selectPredictionFieldsCanonical.m), [`knownAnalyteKeysRegistry`](../src/utils/knownAnalyteKeysRegistry.m), and [`parseMetricVariantName`](../src/utils/parseMetricVariantName.m), **Dual Coordinate Frame Grid Definition** supporting both Physical `(P, r)` and **Static Laser Frame** `(P/\lambda_L, D/P)` (`CoordFrame="dimensionless"`, point-count sampling `NumPLam × NumDP` via [`computeDenseGridParams`](../src/orchestration/computeDenseGridParams.m) and `PairedCoords=true` in [`predict_dense_spectrum`](../src/modeling/predict_dense_spectrum.m) / [`createDataPredictor`](../src/modeling/createDataPredictor.m) while storing canonical `(period, radius, lambda)` in nm), ultra-dense sub-nanometer inference ($> 100{,}000$ spectra/s), Makima/linear/Pchip spectral interpolation, vectorized simultaneous multi-analyte vibrational weighting (via [`resolveAnalyteLibrary`](../src/data/resolveAnalyteLibrary.m) and [`computeAnalyteGridWeights`](../src/physics/computeAnalyteGridWeights.m) alongside active [`resolveAnalyteSpectrum`](../src/data/resolveAnalyteSpectrum.m), covering built-in 296 K gas-phase $\text{CH}_4$, $\text{C}_2\text{H}_4$, $\text{H}_2\text{S}$, $\text{NH}_3$, $\text{C}_2\text{H}_2$, $\text{H}_2\text{O}$, $\text{SF}_6$, $\text{SO}_2$, $\text{CO}_2$ plus custom registered analytes), **Spectral Array Compression / HDF5 Sidecar** via [`SpectralStorage`](../src/data/SpectralStorage.m) (`none` with `1×L` deduplicated axes, `single`, `log_uint16`, `svd` log-space factorization $C \times B$, and external chunked/deflate `sidecar_h5` `.h5` files—keeping all `[N×1]` scalar variants in original `double`), target branch routing (`db.Pred`, `db.Optima.Pred`, `db.Interp`, `db.Optima.Interp`) with **preserve non-conflicting existing fields** enabled by default (merging newly predicted columns onto matching `(period, radius)` grids while keeping prior analytes and encoded spectra intact, and cleaning orphaned HDF5 sidecars when replacing), and selective variant export (`exportDensePredictions` supporting `"<KEY>"` and legacy `"analyte_<KEY>"`).
- **Key Events:** `PredictInterpolate`, `OpenInVisualize`, `RefreshDbState`, `SaveDatabaseRequest`, `StopProcess`.

### Stage 5: Topology-Aware Multimodal Optimization

- **HTML View:** [`scripts/apps/optimization_tab.html`](../scripts/apps/optimization_tab.html)
- **Controller:** [`src/app/controllers/OptimizeController.m`](../src/app/controllers/OptimizeController.m)
- **Features:** Dual-frame workspace supporting Physical `(P, r)` and **Static Laser Frame** `(P/\lambda_L, D/P)` grids (`CoordFrame="dimensionless"` with `checkPredFrameCompatibility` mismatch guard when reading `db.Pred` and automatic `(P/\lambda_L, D/P)` $\leftrightarrow$ `(P, r)` sector mapping during `fmincon` refinement so `db.Optima` and `db.Basins` remain in canonical nm coordinates), fast selective scalar preview on `db.Pred` (`extractBranchAsSoA` with `DecodeSpectral=false` + [`detectSpatialGrid`](../src/vis/detectSpatialGrid.m) / vectorized `uniquetol`/`sub2ind` heatmap gridding in [`plotOptimizeHeatmap`](../src/vis/plotOptimizeHeatmap.m) and [`reshapeSoAToVolume`](../src/data/reshapeSoAToVolume.m)), non-re-entrant two-pass annotation rendering (`drawnow nocallbacks` in `plotOptimizeHeatmap` plus `isUpdatingSeeds` guard in `OptimizeController`), single-batch `predictPointsBatch` re-evaluation in `evaluateMetricAtPoints`, live `log10` vs linear colormap toggle (`UpdateColorScale`) coupled with `LogScale` mode for [`detect_watershed_basins`](../src/modeling/detect_watershed_basins.m) and [`find_local_maxima`](../src/modeling/find_local_maxima.m) (segmenting and optimizing on $\log_{10}(\text{metric})$ while returning and saving linear-scale values), marker-controlled topological watershed segmentation with exposed `Sensitivity`, `MinArea`, `Connectivity` (4/8), and $r/P$ `RatioLimit` controls, 25% transparent alpha basin polygons, interactive basin merging, persistent modal territory management (`db.Basins`), dynamic per-analyte objective selection (`analyte` and keyed `<KEY>` variants under `#optAnalyteVariantsGroup`, prioritized/filtered by `DbStatus.selectedAnalytes`), automatic on-the-fly spectral integration (`ensureDerivedMetricSlice`, `parseMetricVariantName`) with clean `<metric>_<KEY>` persistence in `db.Optima` and a default-checked **Overwrite matching** option (`chkOverwriteMatchingOptima`, `overwriteMatching=true` in `SaveOptimaToDb`) that updates existing rows with matching `optimizedMetric` and `basinTag` in-place instead of appending duplicates, top 50% dynamic range core starting point selection, jump-retry bound contraction, and in-basin `fmincon` gradient ascent powered by analytical neural graph automatic differentiation (`dlgradient`).
- **Key Events:** `PreviewMetric`, `UpdateColorScale`, `DetectBasins`, `MergeBasins`, `SaveBasinsToDb`, `LoadBasinsFromDb`, `SaveOptimaToDb`, `GetDbOptima`, `DeleteDbOptima`, `SetSeedsFromDbOptima`, `UpdateSeeds`, `RunFineTune`, `ExportResults`.

### Stage 6: Multi-Dimensional Scientific Visualization

- **HTML View:** [`scripts/apps/visualize_tab.html`](../scripts/apps/visualize_tab.html)
- **Controller:** [`src/app/controllers/VisualizeController.m`](../src/app/controllers/VisualizeController.m)
- **Features:** Synchronized 1D spectra plots (supporting `Main Sim` from `db.Sim` and `Optima Sim` from `db.Optima.Sim` with a saved-optima dropdown selector that auto-fills $(P, r)$ for direct overlay against `Model (DNN)` or `Interpolation`), 2D response heatmaps and 3D volumes supporting **Physical `(P, r)`** and **Static Laser Frame `(P/\lambda_L, D/P)`** axes (detected automatically via [`detectSpatialGrid`](../src/vis/detectSpatialGrid.m), normalizing 3D voxel aspect ratios in [`renderAnnotatedVolume`](../src/vis/renderAnnotatedVolume.m) when displaying unitless `(P/\lambda_L, D/P)` axes), across `db.Sim`, `db.Optima.Sim`, `db.Interp`, and `db.Pred`, with grouped scalar selectors (`stdScalarFields`, `analyteScalarFields`, `otherScalarFields`) distinguishing standard variants from keyed `_<KEY>` analyte fields ordered by `selectedAnalytes`, lazy column-slice decoding for `SpectralStorage`-compressed or HDF5-sidecarred spectral arrays, live responsive Raman shift range slider with real-time in-place CData updates for Delaunay/Voronoi patches and pcolor surfaces, defaulting scattered data to ungridded exact-point Delaunay `patch` meshes alongside bounded Voronoi `patch` cells, native `pcolor` for regular grids, and optional `pcolor` grid interpolation via natural neighbor, linear, or nearest-sample at configurable spatial resolution in nm / raster size), and interactive 3D volumetric slicing via MATLAB `viewer3d` (decimating prior to decoding/reading HDF5) with custom colormaps and live transfer-function opacity tuning via `computeVolumeAlphaMap` (configurable curve profile: Power law $u^\gamma$, Logarithmic, Linear, Sigmoid, Exponential; adjustable Gamma $\gamma \in [0.1, 5.0]$; peak opacity ceiling $5\%$--$100\%$ with real-time `< 1 ms` GPU Alphamap updates via slider drag).
- **Key Events:** `Render`, `Update2DSlice`, `Update3DAlpha`, `ClearTraces`, `VisModeSelect`, `RequestBranchInfo`, `RefreshDbState`.

---

## 5. Event Flow: HTML ↔ MATLAB

```mermaid
sequenceDiagram
    autonumber
    actor User as Researcher
    participant HTML as HTML View (uihtml)
    participant Bridge as matlab_bridge.js
    participant App as assteroid_app.m (Event Router)
    participant Ctrl as Specialized Controller
    participant Session as AssteroidSession
    participant Core as Scientific Pipeline (src/)

    User->>HTML: Clicks Button / Adjusts Controls
    HTML->>Bridge: window.matlabBridge.send(EventName, payload)
    Bridge->>App: htmlComponent.sendEventToMATLAB()
    App->>Ctrl: handleEvent(src, event, fig)
    Ctrl->>Session: Inspects / Mutates State
    Ctrl->>Core: Invokes Pipeline Workflow
    loop Real-Time Execution
        Core-->>Ctrl: ProgressReporter callback
        Ctrl-->>Bridge: sendEventToHTMLSource("Progress", status)
        Bridge-->>HTML: Updates progress bar / badge
    end
    Core-->>Ctrl: Returns results
    Ctrl->>Session: Updates session.db / session.visState
    Ctrl-->>Bridge: sendEventToHTMLSource("EventComplete", results)
    Bridge-->>HTML: Updates interactive UI tables & controls
    Ctrl->>App: Updates MATLAB plot axes (contour / 3D / traces)
```

---

## 6. Testing & Validation

All controllers, database operations, and workflows are validated via the automated test suite runner:

```matlab
setup_project;
summary = run_all_tests();
```

- **Total Test Suites:** 44
- **Current Pass Rate:** 100% (44/44 passing)
- **Dedicated Controller Tests:**
  - `tests/test_database_controller.m`
  - `tests/test_database_engine.m`
  - `tests/test_import_controller.m`
  - `tests/test_optima_verification_import.m` (`db.Optima.Sim` import + Tier 4)
  - `tests/test_sampling_controller.m`
  - `tests/test_training_controller.m`
  - `tests/test_prediction_controller.m`
  - `tests/test_optimize_controller.m`
  - `tests/test_visualize_controller.m`
