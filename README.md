# ☄️ ASSTEROID

**Adaptive Sampling, Surrogate Training, Exploration and Refinement for Optimal Inverse Design**

[![MATLAB](https://img.shields.io/badge/MATLAB-R2026a%20%7C%20R2026b-blue.svg)](https://www.mathworks.com/products/matlab.html)
[![Version](https://img.shields.io/badge/Version-7.5.0-7f00e0.svg)](https://github.com/MahZadYar/ASSTEROID/releases)
[![License: MIT](https://img.shields.io/badge/License-MIT-yellow.svg)](LICENSE)
[![DOI](https://img.shields.io/badge/DOI-10.1021%2Facsnano.XXXXXXX-orange.svg)](#citation)
[![Zenodo](https://img.shields.io/badge/Data-10.5281%2Fzenodo.XXXXXXX-blue.svg)](#dataset--trained-models)

---

## Overview

**☄️ ASSTEROID** is a closed-loop computational framework engineered for simulation-driven inverse design, high-dimensional surrogate modeling, and multimodal optimization. It couples deep neural network surrogates with automated finite-element method (FEM) parametric sweeps, replacing computationally prohibitive numerical simulations with high-throughput inference ($> 100{,}000$ spectra/s, $> 1.5 \times 10^5 \times$ speedup over full-wave FEM).

While ASSTEROID is demonstrated on the rational geometric design of Nanoparticle-on-Mirror (NPoM) plasmonic gas sensors using rigorous Optical Reciprocity Theorem (ORT) electrodynamics, its modular operational architecture generalizes to any parametric engineering workflow requiring:
1. 💾 **Master Database Management**: Programmatic state tracking, interactive data tree inspection, metadata archiving, and persistent modal basin repository (`db.Basins`) alongside optimal design solutions (`db.Optima`).
2. 📥 **Automated Data Ingestion & QA**: Parsing multi-parameter solver outputs into high-performance Structure-of-Arrays (SoA) datasets with electromagnetic passivity verification.
3. 🎯 **Curvature- & Density-Aware Adaptive Sampling**: Directing subsequent simulation batches toward informative, high-enhancement modal regions using 9-point discrete Laplacian curvature operators and dual-tier minimum-distance rejection sampling.
4. 🧠 **Physics-Informed Factorized Tensor Surrogates**: Training multi-task surrogates (default Geometry–Spectrum Factorized Tensor Network `"gs_tensor"` with a λ-blind geometry encoder and bounded heads; legacy `"resnet"` / `"tensor_resnet"` selectable) featuring $C^2$-smooth gold dispersion (`smoothdata` Savitzky-Golay + `makima` Hermite interpolation), geometric scale invariance, target-specific scaling (linear for $\mathrm{Abs}$, decadic $\log_{10}(1+y)$ for the Enhancement Efficacy spectra with Duan's log-normal smearing calibration), Peak-Weighted MSE (`"peak_mse"`), Layer Normalization, and a three-tier performance evaluation suite (Empirical, Inverse Density Weighted, and Modal Optima RoI).
5. 🔮 **Dense Landscape Exploration & Spectral Integration**: Ultra-dense sub-nanometer grid inference coupled with Modified Akima piecewise cubic Hermite interpolation (`makima`) for continuous figures of merit.
6. 🔍 **Topology-Aware Multimodal Optimization**: Partitioning the multi-objective optical landscape into discrete topological catchment basins via marker-controlled watershed segmentation (`imextendedmax`, `imimposemin`, `watershed`), persistent territorial archiving (`db.Basins`) for cross-metric multimodal comparison, interactive basin merging and curation with 25% alpha fills, and in-basin MultiStart gradient ascent (`fmincon` with SQP/Interior-Point) featuring 50% dynamic range filtering and summit-contracted jump-retry boundaries driven by analytical neural graph gradients (`dlgradient`).
7. 🌌 **Multi-Dimensional 3D Visualization & Export**: Rendering 1D spectra, 2D scattered/contour maps, 3D volume slices, and exporting to HDF5, ONNX, and relational MAT tables.

> **Associated Publication:**  
> Maziar Moussavi, Sigitas Tamulevičius, *"Raman Enhancement Efficacy: A Spatially and Spectrally Aware Design Metric for Plasmonic SERS Metasurfaces"*, 2026. [DOI: 10.1021/acsnano.XXXXXXX (Tentative)](#citation).

---

## Repository Structure

```
ASSTEROID/
│
├── ASSTEROID.m                  ← ☄️ MAIN ENTRY POINT: Unified GUI application launcher
├── start_app.m                  ← Convenience wrapper (delegates to ASSTEROID)
├── setup_project.m              ← Path initialization (run once per session)
│
├── src/                         ← Modular core library
│   ├── app/                     ← Application controllers (v5.0 decoupled MVC) & session state
│   ├── io/                      ← File I/O: sweep table parsers, dispersion loaders, analyte spectra
│   ├── data/                    ← High-performance SoA database engine (~4GB), merge, validate
│   ├── physics/                 ← SERS electrodynamics, ORT metrics, makima spectral integration
│   ├── sampling/                ← Adaptive sampling: Laplacian curvature, density models, rejection
│   ├── modeling/                ← gs_tensor / ResNet surrogate builders, Adam training, fmincon optimization
│   ├── orchestration/           ← Unified Config → Workflow → (Visualize) engine
│   ├── vis/                     ← Visualization: publication heatmaps, Pareto scatters, 3D volshow
│   └── utils/                   ← Column mapping, alias management, unit/matrix helpers
│
├── scripts/                     ← Executable command-line & app entry points
│   ├── apps/                    ← GUI components (HTML5 views, shared design tokens & JS bridge)
│   ├── pipeline/                ← Standalone CLI batch workflows (Stages 1, 3, 4, 5)
│   └── sampling/                ← Standalone adaptive sampling CLI (Stage 2)
│
├── tests/                       ← Automated test suites (run_all_tests.m, 100% passing)
├── docs/                        ← Technical specifications, conventions, and architectural docs
└── legacy/                      ← Archived standalone scripts and prototype utilities
```

---

## The Operational Pipeline & Architecture

The computational framework operates either via the unified interactive application ([`start_app.m`](start_app.m) / [`ASSTEROID.m`](ASSTEROID.m)) or through modular CLI scripts under [`scripts/pipeline/`](scripts/pipeline/) and [`scripts/sampling/`](scripts/sampling/).

### End-to-End Workflow Flowchart

```mermaid
flowchart LR
    subgraph S1 ["📥 Stage 1: Ingestion & QA"]
        Raw["Raw FEM Sweeps<br/>(COMSOL .dat / .csv)"] --> Ingest["readSweepTable<br/>mapHeaders"]
        Ingest --> QA["Passivity Checks &<br/>Footprint Normalization"]
        QA --> SoA[("Master SoA DB<br/>allData.mat")]
    end

    subgraph S2 ["🎯 Stage 2: Adaptive Sampling"]
        SoA --> Curv["9-Pt Laplacian Curvature &nabla;&sup2;F<br/>&amp; Performance Density &rho;"]
        Curv --> Rejection["Dual-Tier Rejection<br/>(d_min &amp; r/P &le; 0.49)"]
        Rejection --> SweepExport["COMSOL Sweep Tables<br/>(New Simulation Batch)"]
        SweepExport -.->|Direct Solver Feed| Raw
    end

    subgraph S3 ["🧠 Stage 3: Surrogate Learning"]
        SoA --> Feat["Physics Feature Engine<br/>8-In / 3-Head (Target-Specific)"]
        Feat --> ResNet["Deep Residual ResNet<br/>Adam + Checkpointing"]
        ResNet --> NetFile[("Trained Model<br/>sers_dnn_model.mat")]
    end

    subgraph S4 ["🔮 Stage 4: Dense Prediction"]
        NetFile --> DenseInference["Dense Grid Inference<br/>&gt; 1.2M Coordinates"]
        DenseInference --> Quad["makima Splines &<br/>Raman Quadrature"]
        Quad --> Efficacies["Continuous Optical<br/>Enhancement Efficacy Landscapes"]
    end

    subgraph S5 ["🔍 Stage 5: Multimodal Optimization"]
        Efficacies --> PeakFinder["Topological Watershed Partitioning<br/>(H-Maxima &amp; Catchment Basins)"]
        PeakFinder --> Curation["Interactive Basin Curation<br/>&amp; Semantic Modal Tagging"]
        Curation --> MultiStart["In-Basin MultiStart fmincon (SQP)<br/>Analytical dlgradient &amp; Coalescence"]
        MultiStart --> OptimaFile[("maximaResults.mat<br/>Optimal Geometries")]
    end

    subgraph S6 ["🌌 Stage 6: 3D Visualization"]
        OptimaFile --> VisEngine["1D Spectra | 2D Maps | 3D Volumes<br/>HDF5 / ONNX / Relational MAT"]
    end
```

### Closed-Loop Active Learning Architecture

```mermaid
flowchart TD
    FEM["⚡ Full-Wave 3D FEM Solver<br/>(COMSOL Multiphysics)"]
    
    subgraph ASSTEROID_Platform ["☄️ ASSTEROID Active Learning Engine"]
        Ingest["📥 Stage 1: Data Ingestion &amp; Quality Control"]
        DB[("💾 Stage 0: Master Database<br/>(Structure-of-Arrays)")]
        Sampling["🎯 Stage 2: Adaptive Density Estimation<br/>(&nabla;&sup2;F Curvature + Metric Density)"]
        Train["🧠 Stage 3: Physics-Informed ResNet<br/>(Material Dispersion + Scale Invariance)"]
        Pred["🔮 Stage 4: High-Throughput Inference<br/>(&gt; 100,000 spectra/s)"]
        Opt["🔍 Stage 5: Watershed Topology Optimization<br/>(Basin Curation + In-Basin MultiStart SQP)"]
        Vis["🌌 Stage 6: Multi-Dimensional Visualization<br/>(Interactive 1D / 2D / 3D Canvas)"]
        
        Ingest --> DB
        DB --> Sampling
        DB --> Train
        Train --> Pred
        Pred --> Opt
        Opt --> Vis
    end

    FEM -->|Raw Optical Spectra| Ingest
    Sampling -->|Export Refined Parameter Batch| FEM
    Opt -.->|Validation Re-Simulation| FEM

    classDef loop stroke:#00e8ff,stroke-width:2px;
    class ASSTEROID_Platform loop;
```

---

### Detailed Stage Breakdown

#### 💾 Stage 0: Master Database Management
* **GUI Component:** Stage 0 Tab (`scripts/apps/database_tab.html`)
* **Core Utilities:** [`src/data/createDatabaseStruct.m`](src/data/createDatabaseStruct.m), [`src/data/exportDatabaseToHDF5.m`](src/data/exportDatabaseToHDF5.m)
* **Function:** Maintains project metadata, provides interactive tree browsing of hierarchical database branches (`db.Sim`, `db.Interp`, `db.Pred`, `db.Optima`, `db.Basins`, `db.Model`, `db.RI`, `db.Schema`), tracks dirty/unsaved states, and handles robust transactional saving/loading.

#### 📥 Stage 1: Data Ingestion & Quality Control
* **CLI Entry Point:** [`scripts/pipeline/run_import_prl_sweep.m`](scripts/pipeline/run_import_prl_sweep.m)
* **Core Orchestrator:** [`src/orchestration/runImportSweepWorkflow.m`](src/orchestration/runImportSweepWorkflow.m)
* **Function:** Ingests raw full-wave FEM parametric sweep exports (`.dat`/`.csv`), normalizes headers across solver versions, validates electromagnetic passivity ($0 \leq \mathrm{Abs} \leq 1$), compensates for varying unit-cell footprints ($A_{\text{cell}} = \frac{\sqrt{3}}{2}P^2$), and merges records into the canonical Structure-of-Arrays database.

#### 🎯 Stage 2: Adaptive Exploration & Rejection Sampling
* **CLI Entry Point:** [`scripts/sampling/run_AdaptiveParameterSampling.m`](scripts/sampling/run_AdaptiveParameterSampling.m)
* **Core Orchestrator:** [`src/orchestration/runAdaptiveSamplingWorkflow.m`](src/orchestration/runAdaptiveSamplingWorkflow.m)
* **Function:** Identifies undersampled or highly dynamic regions by evaluating discrete 9-point Laplacian curvatures ($\nabla^2 F$) and metric scores. Enforces physical interparticle gap limits ($r/P \leq 0.49$) and dual-tier minimum Euclidean distance separation ($d_{\min}$), generating focused coordinate tables formatted directly for COMSOL batch execution.

#### 🧠 Stage 3: Physics-Informed Deep Surrogate Training
* **CLI Entry Point:** [`scripts/pipeline/run_dnn_pipeline.m`](scripts/pipeline/run_dnn_pipeline.m)
* **Core Orchestrator:** [`src/orchestration/runTrainingWorkflow.m`](src/orchestration/runTrainingWorkflow.m)
* **Function:** Trains an 8-input (`v3_physics`), 3-head neural surrogate—by default the **Geometry–Spectrum Factorized Tensor Network (`"gs_tensor"`)**, a λ-blind geometry encoder $G(P, r)$ gating a spectral–geometric residual stream through geometry-conditioned bilinear residual blocks with identity skips and physically bounded heads; the legacy **Standard Residual Network (`"resnet"`)**, **Low-Rank Tensor-Product ResNet (`"tensor_resnet"`)** and the **`"lean_resnet"`** ablation remain selectable—mapping geometric scale ($\ln P, \ln r, \ln \lambda$), $C^2$-smoothed experimental gold permittivity ($\varepsilon_1(\lambda), \varepsilon_2(\lambda)$), electrodynamic ratios ($P/\lambda, r/\lambda$) and the log lateral gap ($\ln g_{\text{norm}}$) to far-field absorptance $\mathrm{Abs}(\lambda)$ and the unit-cell-normalized volumetric and surface Enhancement Efficacy spectra $\mathrm{EE}_V(\lambda)$ and $\mathrm{EE}_S(\lambda)$. Supports both uniform `"mse"` and **Peak-Weighted MSE (`"peak_mse"`)** ($w_{\text{peak}}(T) = 1 + 0.5\max(T,0)^2$), automatic Duan log-normal smearing calibration to eliminate Jensen's inequality peak underestimation, Layer Normalization, GELU activations, and real-time epoch-throttled log-log training diagnostics. Computes a three-tier performance audit (Empirical Holdout, Inverse Density Weighted global design-space expectation, and Resonance Optima Regions of Interest) with automated LaTeX table generation.

#### 🔮 Stage 4: Dense Landscape Prediction & Spectral Enhancement Efficacy
* **CLI Entry Point:** [`scripts/pipeline/run_prediction_vis.m`](scripts/pipeline/run_prediction_vis.m)
* **Core Orchestrator:** [`src/orchestration/runPredictionVisWorkflow.m`](src/orchestration/runPredictionVisWorkflow.m)
* **Function:** Evaluates the surrogate across an ultra-dense continuous grid ($> 1.2 \times 10^6$ nodes at $\Delta P = \Delta r = 0.7 \, \text{nm}$). Reconstructs high-resolution continuous Stokes spectra ($100$--$4200 \, \text{cm}^{-1}$) via Modified Akima Hermite splines (`makima`) and evaluates all single-wavelength and spectrally integrated optical Enhancement Efficacy landscapes (including simultaneous multi-analyte `*_<KEY>` reductions for selected working analytes).

#### 🔍 Stage 5: Topology-Aware Multimodal Optimization & Basin Curation
* **CLI Entry Point:** [`scripts/pipeline/run_locate_maxima.m`](scripts/pipeline/run_locate_maxima.m)
* **Core Orchestrator:** [`src/orchestration/runLocalizationWorkflow.m`](src/orchestration/runLocalizationWorkflow.m)
* **Function:** Partitions complex multimodal optical landscapes into discrete catchment basins via marker-controlled topological watershed segmentation (`imextendedmax`, `imimposemin`, `watershed`). Characterizes each basin by summit coordinates, catchment area, boundary saddle elevation, and topological depth/prominence. Enables interactive basin merging, polygon boundary visualization with 25% transparent color fills, custom sensitivity input, and persistent cross-metric territory archiving (`db.Basins`). Refines parameters using in-basin stratified MultiStart gradient ascent (`fmincon` with SQP/Interior-Point) featuring 50% dynamic range starting point filtering, summit-contracted jump retry handling, and exact analytical automatic differentiation (`dlgradient`), enforcing physical packing ($r/P \leq 0.49$) and classifying trajectory coalescence (`peak`, `ridge`, `multi`, `single`, `duplicate of X`, `fallback`).

#### 🌌 Stage 6: Multi-Dimensional 3D Visualization & Export
* **GUI Component:** Stage 6 Tab (`scripts/apps/visualize_tab.html`)
* **Core Rendering:** [`src/vis/buildSpectralVolume.m`](src/vis/buildSpectralVolume.m), [`src/vis/renderAnnotatedVolume.m`](src/vis/renderAnnotatedVolume.m)
* **Function:** Renders synchronized 1D spectra, interactive 2D scattered/interpolated maps, and 3D volumetric slices with local maxima overlays. Exports figures, tabular CSVs, ONNX models, and full HDF5 databases.

---

## Data Model & Metric Reference

### Canonical Metrics
ASSTEROID operates across the eight canonical optical figures of merit—four single-wavelength ($\lambda_L = 785\text{ nm}$) benchmarks ($\mathrm{Abs}^L, \mathrm{EF}_{\max}^L, \mathrm{EE}_S^L, \mathrm{EE}_V^L$) and four two-frequency unit-cell Enhancement Efficacy metrics ($\mathrm{EE}_S^{\text{broad}}, \mathrm{EE}_V^{\text{broad}}, \mathrm{EE}_S^{\text{analyte}}, \mathrm{EE}_V^{\text{analyte}}$)—plus simultaneous clean-keyed per-analyte variants (`*_<KEY>`, e.g., `EE_V_SF6`, `EE_V_CO2`, `EE_V_CH4`, `EE_V_H2S`) across the built-in 9-gas Raman fingerprint library (`CH4`, `C2H4`, `H2S`, `NH3`, `C2H2`, `H2O`, `SF6`, `SO2`, `CO2`) and user-registered custom spectra (with selectable workspace working analytes via `db.Global.SelectedAnalytes`, plus backward-compatible `*_analyte_<KEY>` reading):

| Metric Symbol | Canonical Field (Legacy Alias) | Description | Physical Focus |
|:---|:---|:---|:---|
| $\mathrm{Abs}^L$ | `Abs_laser` (`Absorptance_laser`) | Far-field optical absorptance $1 - R(\omega_L)$ | Energy dissipation & coupling |
| $\mathrm{EF}_{\max}^L$ | `EF_max_laser` (`M2_max_laser`) | Single-point hotspot maximum $\max \|\widetilde{\mathbf{E}}_L\|^4 / |E_{0,L}|^4$ | Peak local field localization |
| $\mathrm{EE}_S^L$ | `EE_S_laser` (`EF_surf_laser`) | Single-wavelength surface Enhancement Efficacy ($\kappa_S \langle \mathrm{EF}^L \rangle_S$) | Surface loading at laser line |
| $\mathrm{EE}_V^L$ | `EE_V_laser` (`EF_vol_laser`) | Single-wavelength volumetric Enhancement Efficacy ($\kappa_V \langle \mathrm{EF}^L \rangle_V$) | Volumetric loading at laser line |
| $\mathrm{EE}_S^{\text{broad}}$ | `EE_S_broad` (`EF_surf_avg`) | Broadband surface Enhancement Efficacy ($[100, 4200]\text{ cm}^{-1}$) | Surface enhancement across Raman band |
| $\mathrm{EE}_V^{\text{broad}}$ | `EE_V_broad` (`EF_vol_avg`) | Broadband volumetric Enhancement Efficacy ($[100, 4200]\text{ cm}^{-1}$) | Volumetric enhancement across Raman band |
| $\mathrm{EE}_S^{\text{analyte}}$ | `EE_S_analyte` / `EE_S_<KEY>` (`EE_S_analyte_<KEY>`) | Analyte-weighted surface Enhancement Efficacy | Surface overlap with molecular Raman fingerprint |
| $\mathrm{EE}_V^{\text{analyte}}$ | `EE_V_analyte` / `EE_V_<KEY>` (`EE_V_analyte_<KEY>`) | Analyte-weighted volumetric Enhancement Efficacy | Volumetric overlap with molecular Raman fingerprint |

### Structure-of-Arrays (SoA) Format
All dataset MAT files store variables in a memory-aligned SoA layout:
* **Geometry Vectors:** `period` ($N \times 1$ in nm), `radius` ($N \times 1$ in nm), `kappa_S`, `kappa_V` ($N \times 1$)
* **Spectral Coordinates:** `lambda` ($1 \times L$ or $N \times L$ in nm), `RamanShift` ($1 \times L$ or $N \times L$ in $\text{cm}^{-1}$)
* **Full Spectral Responses:** `Abs`, `EF_max`, `EE_V`, `EE_S` ($N \times L$ numeric matrices; legacy aliases `Absorptance`, `EF_vol`, `EF_surf` supported)
* **Integrated Scalars:** `*_laser`, `*_broad` / `*_avg`, `*_analyte`, and per-analyte `*_<KEY>` ($N \times 1$ in `double`)

```mermaid
classDiagram
    class MasterDatabase {
        +struct Sim (Scattered FEM Data)
        +struct Interp (Uniform Interpolant Grid)
        +struct Pred (Dense Surrogate Predictions)
        +struct Optima (Converged Mode Optima)
        +struct Model (Trained ResNet, Metadata &amp; PerformanceReport)
        +struct RI (Au Optical Dispersion)
    }
    class SoABranch {
        +double[] period [N x 1, nm]
        +double[] radius [N x 1, nm]
        +double[] lambda [N x L, nm]
        +double[] RamanShift [N x L, cm^-1]
        +double[,] Absorptance [N x L]
        +double[,] EF_vol [N x L]
        +double[,] EF_surf [N x L]
        +double[] EF_vol_avg [N x 1]
        +double[] EF_vol_analyte [N x 1]
    }
    MasterDatabase *-- SoABranch : Sim, Interp, Pred
```

---

## Getting Started

### Prerequisites
* **MATLAB**: R2023b or later (validated on R2024a and R2026a).
* **Required Toolboxes:**
  * Deep Learning Toolbox (`dlnetwork`, `dlgradient`, GPU acceleration)
  * Optimization Toolbox (`fmincon`, `MultiStart`)
  * Statistics and Machine Learning Toolbox (`scatteredInterpolant`, Latin hypercube routines)
  * Parallel Computing Toolbox (optional, for multi-threaded batch operations)
  * Image Processing Toolbox (optional, for volumetric rendering via `volshow`)
* **Hardware:** Modern x86-64 / ARM64 workstation. NVIDIA GPU (CUDA compute capability $\geq 3.5$) recommended for deep surrogate training and dense evaluations.

### Installation & Initialization

1. **Clone the Repository:**
   ```bash
   git clone https://github.com/MahZadYar/ASSTEROID.git
   cd ASSTEROID
   ```

2. **Initialize MATLAB Search Path:**
   Launch MATLAB and run:
   ```matlab
   setup_project
   ```
   This automatically adds all functional packages (`src/`, `scripts/`, `tests/`) to your session path.

---

## Usage

### Option 1: Interactive Graphical Application (Recommended)

Launch the unified 5-stage UI from the MATLAB command window:
```matlab
% Launch via the canonical entry point:
ASSTEROID

% Or using the convenience script:
start_app

% Optionally specify a custom working project directory (e.g., Database/):
ASSTEROID("path/to/Database")
```

The application provides:
* Embedded HTML5 control panels with live parameter validation
* Interactive 2D contour and 3D volume visualization canvases
* Real-time training loss curves, automated checkpointing, and early-stopping diagnostics
* Interactive candidate seed selection, manual coordinate editing, and semantic modal tagging canvas
* Trajectory tracking for localized MultiStart gradient refinement (`fmincon` with SQP / Interior-Point)

### Interactive Multimodal Seed Curation & Optimization Workflow
The optimization canvas (Stage 5) provides a robust 4-step interactive cycle:
1. **Preview Landscape**: Evaluates the surrogate across an ultra-dense $(P, r)$ grid for any canonical metric ($\mathrm{Abs}^L, \mathrm{EF}_{\max}^L, \mathrm{EE}_S^L, \mathrm{EE}_V^L, \mathrm{EE}_S^{\text{broad}}, \mathrm{EE}_V^{\text{broad}}, \mathrm{EE}_S^{\text{analyte}}, \mathrm{EE}_V^{\text{analyte}}$, or any selected keyed `<KEY>` target such as `EE_V_H2S`).
2. **Topological Seed Detection**: Automatically identifies discrete candidate stationary points ($\nabla F \approx 0, \nabla^2 F < 0$) using 8-connected local extrema filtering and non-maximum suppression.
3. **Manual Curation & Semantic Tagging**: Researchers can prune boundary artifacts, adjust coordinates directly in the reactive table, and assign physical modal tags (*Mode I*, *Mode II+*, *SLR Dipole*).
4. **Continuous Refinement**: Dispatches MultiStart constrained optimization (`fmincon` with analytical `dlgradient`) from curated seeds, preserving custom tags and saving full convergence histories (`IterPath`) to `maximaResults.mat`.

### Option 2: Scriptable CLI Batch Pipeline

Each stage can be executed independently from MATLAB scripts. Each script contains a self-documenting configuration block at the top:

```matlab
% 1. Ingest raw COMSOL simulation sweep (or export .mph probes + 3D near-fields to HDF5)
run("scripts/pipeline/run_import_prl_sweep.m")
% run("scripts/pipeline/run_export_comsol_h5.m")

% 2. Synthesize adaptive sampling points for next simulation batch
run("scripts/sampling/run_AdaptiveParameterSampling.m")

% 3. Train physics-informed deep residual surrogate (with auto-checkpointing)
run("scripts/pipeline/run_dnn_pipeline.m")

% 4. Generate dense grid predictions & render efficacy landscapes
run("scripts/pipeline/run_prediction_vis.m")

% 5. Execute topology-aware multi-modal maxima localization
run("scripts/pipeline/run_locate_maxima.m")
```

---

## Documentation

Comprehensive architectural specifications, mathematical formalisms, and user manuals are located in [`docs/`](docs/):
* [Application Architecture](docs/app_architecture.md): Complete architecture of the unified app, state machines, and JavaScript-MATLAB bridge.
* [Optimization & Seed Curation Guide](docs/optimization_workflow_guide.md): Multimodal peak extraction, interactive seed curation, tag preservation, and MultiStart SQP refinement.
* [Feature Preprocessing System](docs/feature_preprocessing_system.md): Mathematical formulations for geometric scale invariance, dispersion lookup, and logarithmic compression.
* [Orchestration Patterns](docs/orchestration_patterns.md): Unified Config → Workflow → ProgressReporter execution patterns.
* [Paper to Code Reference](docs/paper_to_code_reference.md): Detailed cross-reference linking formulas in the publication to source functions.
* [Physical & Mathematical Notation](docs/notation_table.md): Parameter symbol glossary and dimensional units.
* [Surrogate Checkpoint Guide](docs/checkpoint_guide.md): Checkpointing, training interruption handling, and fine-tuning procedures.

---

## What's New in Version 7.5.0

* 🛰️ **Headless COMSOL 6.4 LiveLink → HDF5 Probe & Option A 3D Near-Field Pipeline (Non-UI)**: Added [`connectComsolLiveLink`](src/io/connectComsolLiveLink.m), [`inspectComsolModel`](src/io/inspectComsolModel.m), [`exportComsolToH5`](src/io/exportComsolToH5.m), [`ComsolH5Archive`](src/io/ComsolH5Archive.m), [`exportComsolArchiveConfig`](src/orchestration/exportComsolArchiveConfig.m), [`exportComsolArchiveWorkflow`](src/orchestration/exportComsolArchiveWorkflow.m), [`runComsolSweepToH5`](src/orchestration/runComsolSweepToH5.m), and CLI runner [`run_export_comsol_h5`](scripts/pipeline/run_export_comsol_h5.m) to extract COMSOL probe tables (`mphtable`) and Option A unstructured FEM volume/surface complex electric-field phasors (`mpheval`) into chunked, deflate-compressed, single-precision HDF5 archives—including a `solve_and_stream` outer sweep mode that avoids multi-gigabyte `.mph` files caused by `keepsol = all`.
* ⚡ **Vectorized Two-Frequency Reciprocity EF Post-Processing from Exported Phasors**: Added [`computeTwoFreqEFFromFields`](src/physics/computeTwoFreqEFFromFields.m) to compute unconjugated, conjugated, isotropic-magnitude, and three-invariant two-frequency local $\mathrm{EF}(\mathbf{r}; \omega_L, \omega_R)$, $\mathrm{EF}^L(\mathbf{r})$, and exact simplex-integrated $\langle\mathrm{EF}\rangle_D$ / $\mathrm{EE}_D$ directly from archived complex $(E_x, E_y, E_z)$ tensors without re-running COMSOL.

## What's New in Version 7.3.0

* 📐 **Co-Moving Dual-Frame Ray Tensor Network (`"ray_tensor"`) & `v4_ray` Physics Schema**: Added [`ray_tensor`](src/modeling/buildSurrogateNetwork.m) (`822,666` default 4-head learnables) paired with the 9-input [`v4_ray`](src/modeling/buildPhysicsFeatures.m) schema (`log_p_L`, `log_r_L`, `log_g_norm`, `log_p_R`, `log_r_R`, `s_shift`, `eps1`, `eps2`, `log_h_over_r`) using a weight-shared `"CBT"` atlas encoder (`rayPackFrames`, `rayUnpackPump`, `rayUnpackStokes`, `rayAverageFrames`), zero-at-$\lambda_L$ `shift_gate`, optional linear ray warping (`rayWarp`), and decoupled single-wavelength (`Abs`, `EF_max`) vs. two-frequency (`EE_V`, `EE_S`) readout heads. Preserves `"gs_tensor"` and `"v3_physics"` as programmatic defaults while automatically upgrading Stage 3 UI selections (`TrainingController`, `assteroid_app.m`, `training_tab.html`) to `"v4_ray"` when `"ray_tensor"` is chosen.
* ⚖️ **Optional Inverse-Density Sample Weighting (`SampleWeighting="idw"`)**: Added geometry-space IDW sample weights (`sampleWeightsTrain` in [`prepare_training_dataset`](src/modeling/prepare_training_dataset.m), bounded to `[0.25, 4.0]` with mean `1`) with custom weighted training/evaluation loss routing in [`train_surrogate_dnn`](src/modeling/train_surrogate_dnn.m), [`trainingConfig`](src/orchestration/trainingConfig.m), [`runTrainingWorkflow`](src/orchestration/runTrainingWorkflow.m), and Stage 3 UI controls.

## What's New in Version 7.2.0

* 🎯 **In-Place `db.Optima` Overwrite on Save**: Added default-checked *Overwrite matching* persistence (`chkOverwriteMatchingOptima`) in [`optimization_tab.html`](scripts/apps/optimization_tab.html) and [`OptimizeController.m`](src/app/controllers/OptimizeController.m) to update matching `(optimizedMetric, basinTag)` optima rows in-place rather than appending duplicates.

## What's New in Version 7.1.3

* 🧹 **Clean Keyed Analyte Output by Default**: Unchecked the legacy `predIncludeLegacyAnalyte` (`_analyte`) toggle by default in Stage 4 ([visualization_export_tab.html](scripts/apps/visualization_export_tab.html)) and skipped loading/computing generic `*_analyte` in [`PredictionController`](src/app/controllers/PredictionController.m) unless explicitly requested, so `db.Pred` stores only clean keyed `<metric>_<KEY>` arrays (e.g. `EE_V_SF6`, `EE_V_SO2`, `EE_V_CO2`).

## What's New in Version 7.1.2

* ⚡ **OOM-Free Per-Batch Scalar Reduction & `StoreSpectra=false` Mode**: Moved `_laser`, `_broad`, `_analyte`, and `_<KEY>` spectral integrations inside the geometry batch loop of [`predict_dense_spectrum`](src/modeling/predict_dense_spectrum.m), eliminating the multi-gigabyte post-batch `stokesMat` / `trapz` allocation spike, and added `StoreSpectra=false` forwarding from Stage 4 [`PredictionController`](src/app/controllers/PredictionController.m) when only scalar variants (e.g., `EE_V_SF6`, `EE_V_SO2`, `EE_V_CO2`) are requested.

## What's New in Version 7.1.1

* 🧩 **Non-Conflicting Branch Merge in Stage 4 Predict (`MergeExisting`, default ON)**: Stage 4 (`visualization_export_tab.html`, `PredictionController`, `storePredictionResults`) now preserves non-conflicting existing columns (including prior `<KEY>` analyte scalars, `EE_V_broad`, and HDF5-sidecarred/compressed spectral arrays) when predicting on a matching `(period, radius)` grid, overwriting only re-selected fields—while safely guarding incompatible wavelength axes, cleaning up unreferenced sidecar `.h5` files, and providing a toggle to replace the entire branch when unchecked.

## What's New in Version 7.1

* 🔬 **Low-Shift Gas-Phase Analyte Expansion (`SF6`, `SO2`, `CO2` — 9 Built-In Analytes)**: Expanded the built-in unit-area-normalized Raman spectrum catalog (`getBuiltInAnalyteCatalog`, `getDefaultAnalyteSpectrum`, `knownAnalyteKeysRegistry`) from 6 to 9 gases across $[100, 4200]\,\text{cm}^{-1}$ ($\lambda_L = 785\,\text{nm}$, $296\,\text{K}$, $20\,\text{cm}^{-1}$ FWHM) by adding three sub-$1500\,\text{cm}^{-1}$ standards: **`32SF6`** (SHeCaSDa polarizability sticks, $129{,}814$ transitions, $\nu_1 = 774\,\text{cm}^{-1}$), **`SO2`** (NIST/CCCBDB MP2=FULL/aug-cc-pVTZ, $\nu_1 = 1151\,\text{cm}^{-1}$), and **`CO2`** (NIST/CCCBDB Fermi dyad $\nu_- / \nu_+ = 1285 / 1388\,\text{cm}^{-1}$), along with updated Stage 0/1/4/5/6 presets and multi-analyte pipeline tests.

## What's New in Version 7.0.3

* 🖥️ **Readable Desktop UI Plot Sizing (`Context="ui"`)**: Updated [`applyAssteroidPlotStyle.m`](src/vis/applyAssteroidPlotStyle.m), live training views ([`TrainingController.m`](src/app/controllers/TrainingController.m), [`assteroid_app.m`](scripts/apps/assteroid_app.m)), and diagnostic plots to default to desktop-readable `Fira Sans` / `Fira Math` UI sizes (`10 pt` regular ticks/legends, `9 pt` bold callouts, `9.5 pt` subtitles, `11 pt` bold axis/colorbar labels, `12 pt` bold titles), while retaining `Context="print"` for compact `6–9 pt` publication exports.

## What's New in Version 7.0.2

* 🖋️ **Balanced `Fira Math` Regular & Bold Stroke Rendering**: Switched [`pubAssteroidMath.m`](src/vis/pubAssteroidMath.m) and [`applyAssteroidPlotStyle.m`](src/vis/applyAssteroidPlotStyle.m) from `Fira Math Light` / `Fira Math SemiBold` to native `{\rm\fontname{Fira Math}...}` (regular) and `{\bf\fontname{Fira Math}...}` (bold), matching `Fira Sans` Regular and Bold stroke weights cleanly across both vector PDFs and 300 DPI PNG exports with zero `SceneNode` warnings.

## What's New in Version 7.0.1

* 🖋️ **Global `6–9 pt` OKHSL & `Fira Sans` / `Fira Math` Plot Standardization**: Added [`applyAssteroidPlotStyle.m`](src/vis/applyAssteroidPlotStyle.m) and [`pubAssteroidMath.m`](src/vis/pubAssteroidMath.m) to enforce strict typographic hierarchy (`7 pt` regular tick numbers, `7 pt` bold callouts, `8 pt` regular legends, `8 pt` bold labels, `9 pt` bold titles), clean `AssteroidColormap.txt` defaults (`loadColormap.m`, 2D/3D renderers, optimization/sampling/training views), and OKHSL swatches across all visualization figures and GUI axes.

## What's New in Version 7.0

* 🧪 **Simultaneous Multi-Analyte Suite & Clean `<KEY>` Naming (`*_<KEY>`)**: Keyed analyte metrics drop the redundant `_analyte_` infix and store directly as clean identifiers such as `EE_V_CH4`, `EE_V_C2H4`, `EE_V_H2S`, `EE_V_NH3`, `EE_V_C2H2`, `EE_V_H2O`, `EE_V_SF6`, `EE_V_SO2`, `EE_V_CO2`, and sanitized custom keys (e.g., `EE_V_CO_probe`) across Stages 0, 1, 4, 5, and 6 ([`knownAnalyteKeysRegistry`](src/utils/knownAnalyteKeysRegistry.m), [`parseMetricVariantName`](src/utils/parseMetricVariantName.m), [`resolveDerivedMetricField`](src/utils/resolveDerivedMetricField.m)), while retaining full backward-compatible reading of legacy `*_analyte_<KEY>` and generic single-analyte `*_analyte`.
* ✅ **Workspace Working Analytes Selection (`db.Global.SelectedAnalytes`)**: Stage 0 adds an interactive **Working Analytes** chip matrix (`SetSelectedAnalytes` with *All* / *Built-in* / *Clear* controls and ★ active-fallback selection), synchronized automatically into Stage 1 (`RecalculateDerived` / import), Stage 4 (dense prediction pills), Stage 5 (optimization target selector), and Stage 6 (grouped 2D scalar fields ordered with working analytes first).
* 🎨 **Unified OKHSL v7.0 Platform Theme & Polish**: Full visual overhaul across all seven HTML5 tabs, global console, and MATLAB plot canvases built strictly on the canonical `Pallette.svg` OKHSL hierarchy — `A10`–`A40` cobalt fills/backgrounds, `B50`/`B60` electric-violet primary buttons & interactive rims, `C60`–`C80` SERS-teal highlights & completion indicators, `D70`/`D80` luminous gold warnings/optima callouts, and semantic red error/abort controls — anchored by unified `.stage-header` banners (`v7.0` pill) and a Stage 0 `ASSTEROID v7.0` release launch card.

## What's New in Version 6.5

* 🎯 **FEM Verification Branch for Optima (`db.Optima.Sim`)**: Stage 1 gains a *Target Branch* selector. With `"Optima.Sim"`, a dense COMSOL verification sweep of the saved optima is matched geometry-by-geometry to `db.Optima` (Euclidean $(P, r)$ tolerance, default $0.5\text{ nm}$) and stored row-aligned with the optima, keeping `db.Sim` (the training database) free of NaN padding and the verification set strictly out-of-sample. Multi-batch sweeps merge incrementally; unmatched optima and unused geometries are reported ([`mergeOptimaVerificationData`](src/data/mergeOptimaVerificationData.m)).
* 🧪 **Tier 4 Surrogate Evaluation**: `EvaluateModelPerformance` adds full-wave FEM verification of the optima ([`computeOptimaFemVerificationMetrics`](src/modeling/computeOptimaFemVerificationMetrics.m)): spectral fidelity on training-grid vs. unseen wavelengths, the eight integrated metrics computed with identical spectral integration, per-optimum errors, and basin-ranking agreement with regret. Tier 3 now evaluates shared optimum geometries once and normalizes NRMSE by the global test range.

## What's New in Version 6.4

* ⚡ **Symmetric Progressive Dual-Stream Backbone (`"gs_tensor"`)**: Fully symmetric parallel encoder design balancing the $\lambda$-blind geometry encoder $G(P, r)$ ($3 \to 64 \to 128$ via `geo_fc1` [64] $\to$ `geo_ln1` $\to$ `geo_act1` $\to$ `geo_fc2` [128] $\to$ `geo_ln2` $\to$ `geo_act2`) and the spectral-geometric trunk $S(\mathbf{x})$ ($8 \to 128 \to 256$ via `spec_fc1` [128] $\to$ `spec_ln1` $\to$ `spec_act1` $\to$ `spec_fc2` [256] $\to$ `spec_ln2` $\to$ `spec_act2`). This symmetric funneling eliminates early bottlenecking, delivering exactly 473,987 learnables at default sizes (~5.4× fewer than `tensor_resnet`'s 2,546,691).
* 🎚️ **Selectable Spectral Trunk Input Decoupling (`specFeatures`)**: Stage 3 GUI and `buildSurrogateNetwork` now expose three spectral input modes:
  - `"all"` (default, 8D, 473,987 parameters): full multi-scale input vector feeding the spectral stream.
  - `"no_geo_logs"` (5D, 473,603 parameters): slices out $\ln P, \ln r, \ln g_{\text{norm}}$ from the spectral trunk, providing a cleaner separation where geometry enters solely via scale ratios and the geometry gate.
  - `"spectral_only"` (3D, 473,347 parameters): pure DeepONet-style separation where the trunk receives strictly optical coordinates $[\ln\lambda, \varepsilon_1, \varepsilon_2]$.
* 🏷️ **Symmetric `geo_` and `spec_` Layer Taxonomy**: All layers in both parallel branches adhere to symmetric, standardized naming conventions across the network graph (`geo_slice`, `geo_fc<k>`, `geo_ln<k>`, `geo_act<k>` vs `spec_slice`, `spec_fc<k>`, `spec_ln<k>`, `spec_act<k>`), streamlining visual topology inspection and gradient tracking.

### Previous Highlights (Version 6.3)

* 🧭 **Geometry–Spectrum Factorized Tensor Network (`"gs_tensor"`, new default)**: A physics-structured surrogate backbone with ~5.7× fewer learnables than `tensor_resnet` (450,435 vs 2,546,691 at default sizes). A λ-blind geometry encoder $G(P, r)$ (`sliceLayer` of $\ln P, \ln r, \ln g_{\text{norm}}$) multiplicatively gates a spectral–geometric residual stream through geometry-conditioned bilinear residual blocks $\mathbf{h}_k = \mathbf{h}_{k-1} + \mathbf{W}_{o,k}(\mathbf{a}_k \odot \mathbf{s}_k)$ with parameter-free identity skips, replacing the redundant `proj1`/`proj2` projections and repeated input concatenations. Built entirely from MATLAB R2026b built-in layers ([`buildSurrogateNetwork`](src/modeling/buildSurrogateNetwork.m)).
* 🧱 **Physically bounded output heads**: `sigmoidLayer` keeps far-field absorptance within $[0, \mathrm{Abs}_{\max}]$ and `softplusLayer` keeps $\log_{10}(1 + \mathrm{EE}_D) \ge 0$, followed by a fixed `scalingLayer` into the standardized loss space — smooth, kink-free bounds for `dlgradient`-driven optimization. Duan smearing is stored as `targetTransform.SmearingFactor` for bounded heads.
* 📐 **`v3_physics` feature schema (8 inputs, new default)**: Drops the redundant $h_{\text{gap}}/\lambda$ column (a constant multiple of $1/\lambda$ for a fixed gap) and uses $\ln g_{\text{norm}}$ for the lateral gap to resolve the near-touching regime. `v2_physics` and `v1_legacy` models load and predict unchanged.
* 🎛️ **Exposed sizes & live parameter estimate**: Stage 3 exposes model width, residual blocks, geometry-encoder width/depth, head sizes, hidden activation (GELU/Swish/tanh), bounded heads and zero-init residual outputs, with a live learnable-count estimate. The legacy `"tensor_resnet"` / `"resnet"` backbones and the `"lean_resnet"` ablation remain selectable.

### Previous Highlights (Version 6.0)

* 🧮 **Low-Rank Tensor-Product ResNet (`"tensor_resnet"`)**: Selectable alongside the standard `"resnet"` backbone in Stage 3 (`NetworkConfig.architecture = "tensor_resnet"`, `tensorRank = R`). Replaces the purely additive Block 2 bottleneck with a rank-$R$ Bilinear/Tucker Hadamard tensor contraction (`tt_core_a`, `tt_core_b`, `multiplicationLayer`), directly capturing multiplicative coupling across $(P, r, \lambda)$ for smooth 3D manifolds while preserving exact analytical `dlgradient` differentiation in `find_local_maxima`.
* 🎯 **Peak-Weighted MSE (`"peak_mse"`) & Duan Smearing Calibration**: Introduces a resonance-focused loss function ($w_{\text{peak}}(T) = 1 + 0.5\max(T, 0)^2$) and post-training Duan log-normal smearing bias calibration (`localCalibrateLogTargetBias` + `denormalizeModelTargets`) to eliminate Jensen's inequality underestimation ($10^{\mathbb{E}[\hat{Z}]} < \mathbb{E}[10^Z]$) and peak shaving on $\text{EF}_{\text{vol}}$ and $\text{EF}_{\text{surf}}$.
* 🌊 **$C^2$-Smooth Optical Dispersion & Session RI Synchronization**: Replaces piecewise-linear `'linear'` refractive index interpolation (`resolveRefractiveIndexStruct`, `getDefaultRefractiveIndex`, `load_gold_refractive_index`) with wavelength-coordinate Savitzky-Golay filtering (`smoothdata`) and Modified Akima (`'makima'`) cubic Hermite splines, automatically upgrading legacy 141-point `db.RI` tables and synchronizing `db.RI` / `session.ri` upon training completion to eliminate 1D spectral staircase jaggedness and covariate shift.
* 📈 **Real-Time Log-Log Training Diagnostics & Global Console**: Adds epoch-batched live log-log training/validation loss curves on the right visualization canvas, early-stop-and-save controls, and a collapsible bottom system console with progress bar and telemetry pills.

### Previous Highlights (Version 5.3)

* 💾 **Persistent Basin Architecture (`db.Basins`)**: Master database branch storing segmented modal catchment territories (label rasters, boundary polygons, summit coordinates) decoupled from specific metric values, enabling seamless cross-metric multi-objective exploration.
* 🔗 **Topological Basin Merging**: Interactive merging of adjacent watershed partitions into single composite modal basins, automatically electing overall summits and consolidating territorial boundaries.
* 🎯 **Dynamic Range Start Filtering & Contraction**: MultiStart gradient ascent start points are filtered to $> 50\%$ of local basin elevation range ($F \ge F_{\min} + 0.5(F_{\text{peak}} - F_{\min})$), with an automatic 50% bounding-box contraction retry if a trajectory escapes its owning basin.
* 🎛️ **High-Precision Sensitivity Input**: Replaced rigid slider with direct numerical precision input for $H$-maxima depth threshold (supporting sensitivity down to $0.0001\%$).
* 🏷️ **Streamlined UI & Auto-Tagging**: Default sequential `"Seed #"` labeling, clean tag-only 2D plot overlays, dedicated `Detect Basins` button, and bottom global console stream with unified emergency process abort.

---

## Testing & Verification

Comprehensive test suites are located in [`tests/`](tests/). Run all tests to verify your installation:

```matlab
setup_project

% Run complete automated test suite (44 suites, 100% passing):
summary = run_all_tests();
disp(summary)

% Or run specific diagnostic tests individually:
run("tests/test_soa_conversion.m")          % SoA conversion and grid reshaping
run("tests/test_unit_conversion.m")         % Dimensional unit consistency
run("tests/test_interp_column_order.m")     % Spectral column alignment verification
run("tests/test_defaults.m")                % Built-in dispersion and analyte checks
run("tests/test_multi_analyte_pipeline.m")  % Multi-analyte *<KEY> suite & SelectedAnalytes
run("tests/test_comsol_h5_export.m")        % COMSOL HDF5 archive & two-frequency EF math
run("tests/test_surrogate_v2.m")            % Benchmark surrogate pipeline, log targets, AD gradients
run("tests/test_gs_tensor.m")               % gs_tensor architecture, bounded heads, v3 features
```

---

## Dataset & Trained Models

Curated simulation datasets, trained ResNet surrogate checkpoints, and COMSOL multiphysics models are archived on Zenodo:
* **Zenodo Repository:** [https://doi.org/10.5281/zenodo.XXXXXXX](https://doi.org/10.5281/zenodo.XXXXXXX) (Tentative)
  * `allData.mat`: Master Structure-of-Arrays dataset containing 3,500 validated NPoM geometries across 20 wavelengths ($\approx 70{,}000$ points).
  * `sers_dnn_model_sphere_785_new.mat`: Pre-trained ResNet surrogate model.
  * `McPeak.csv`: Experimental spectroscopic ellipsometry dispersion data for Au.

---

## Citation

If you use ASSTEROID or its surrogate-assisted inverse design methodology in your research, please cite:

```bibtex
@article{Moussavi2026_RationalDesign,
  author    = {Moussavi, Maziar and Tamulevi{\v{c}}ius, Sigitas},
  title     = {Raman Enhancement Efficacy: A Spatially and Spectrally Aware Design Metric for Plasmonic SERS Metasurfaces},
  journal   = {ACS Nano},
  year      = {2026},
  volume    = {XX},
  number    = {X},
  pages     = {XXXX--XXXX},
  doi       = {10.1021/acsnano.XXXXXXX}
}
```

---

## License & Acknowledgments

This research is supported by the **NanoTRAACES** project at the Institute of Materials Science, Kaunas University of Technology.

For licensing, commercial inquiries, or academic collaboration, please contact:
* **Maziar Moussavi**: [maziar.moussavi@ktu.lt](mailto:maziar.moussavi@ktu.lt)
* **Prof. Sigitas Tamulevičius**: [sigitas.tamulevicius@ktu.lt](mailto:sigitas.tamulevicius@ktu.lt)
