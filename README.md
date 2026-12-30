# ☄️ ASSTEROID

**Adaptive Sampling, Surrogate Training, Exploration and Refinement for Optimal Inverse Design**

[![MATLAB](https://img.shields.io/badge/MATLAB-R2024a%20%7C%20R2026a-241ec3.svg)](https://www.mathworks.com/products/matlab.html)
[![Version](https://img.shields.io/badge/Version-8.0.0-7f00e0.svg)](https://github.com/MahZadYar/ASSTEROID/releases)
[![DOI](https://img.shields.io/badge/Zenodo_DOI-10.5281%2Fzenodo.25794419-7f00e0.svg)](https://doi.org/10.5281/zenodo.25794419)
[![License: MIT](https://img.shields.io/badge/License-MIT-27928d.svg)](LICENSE)
[![Companion Data](https://img.shields.io/badge/Dataset-REE--AuNPoM--Hex-c9942c.svg)](#ree-aunpom-hex-three-pillar-ecosystem)
[![Visual Showcase](https://img.shields.io/badge/Showcase-GitHub%20Pages-27928d.svg)](https://mahzadyar.github.io/REE-AuNPoM-Hex/)

---

## Overview

**☄️ ASSTEROID v8.0.0** is the publication-release closed-loop computational framework accompanying **`REE-AuNPoM-Hex`**: *Raman Enhancement Efficacy: A Spatially and Spectrally Aware Design Metric for Plasmonic SERS Metasurfaces* (Maziar Moussavi & Sigitas Tamulevičius, Institute of Materials Science, Kaunas University of Technology). It couples physics-informed dual-frame deep neural network surrogates with automated full-wave 3D finite-element method (FEM) sweeps, replacing expensive numerical simulations with high-throughput inference ($> 100{,}000$ spectra/s, $> 1.5 \times 10^5 \times$ speedup over full-wave FEM).

The unified seven-stage MVC platform (`ASSTEROID.m`) and scriptable CLI workflows cover:
1. 💾 **Stage 0 — Master Database Management**: Unified Structure-of-Arrays (SoA) database (`db.Global`, `db.Sim`, `db.Interp`, `db.Pred`, `db.Optima`, `db.Basins`, `db.Model`, `db.RI`, `db.Schema`), atomic persistence with version stamping (`assteroidVersion.m`), working-analyte selection (`db.Global.SelectedAnalytes`), HDF5/ONNX export, and interactive tree inspection.
2. 📥 **Stage 1 — Automated Data Ingestion & QA**: Parsing COMSOL parametric sweep exports into SoA datasets with electromagnetic passivity checks ($0 \le \mathrm{Abs} \le 1$), geometry deduplication (`dedupGeometries.m`), unit-cell loading factors (`corr_calc.m`), out-of-sample optima FEM verification (`db.Optima.Sim`), and simultaneous multi-analyte metric reductions (`*_<KEY>`).
3. 🎯 **Stage 2 — Curvature- & Density-Aware Adaptive Sampling**: Directing COMSOL parameter sweeps toward informative modal territories using 9-point discrete Laplacian curvature operators and dual-tier minimum-distance rejection sampling, plus surrogate-guided adaptive spectral knot placement (`generateAdaptiveSpectralGrid.m`).
4. 🧠 **Stage 3 — Physics-Informed Dual-Frame Surrogate Training**: Training the default **Co-Moving Dual-Frame Ray Tensor Network (`ray_tensor`, `822,666` default 4-head learnables)** paired with the 9D **`v4_ray`** feature schema (Static Laser Frame $\mathcal{F}_L$ + Co-Moving Scattering Frame $\mathcal{F}_R$), piecewise learning-rate scheduling (`MaxEpochs=2150`, `LearningRate=1e-3`, `LearnRateDropFactor=0.85`, `LearnRateDropPeriod=50`, `GradientThreshold=1.0`), Peak-Weighted MSE (`peak_mse`), Duan log-normal smearing calibration, $C^2$-smooth gold dispersion, optional IDW sample weighting, and four-tier evaluation (Holdout, IDW global expectation, Optima RoI, and full-wave FEM optima verification). Selectable ablations: `gs_tensor` (`v3_physics`), `tensor_resnet`, `lean_resnet`, and `resnet`.
5. 🔮 **Stage 4 — Dense Landscape Exploration & Spectral Integration**: Ultra-dense sub-nanometer grid inference ($N = 400{,}650$ dual-frame surrogate grid in the `REE-AuNPoM-Hex` release) with per-batch OOM-free scalar reduction (`StoreSpectra=false`), non-conflicting branch merging (`MergeExisting`), HDF5/SVD/uint16 `SpectralStorage` codecs, and Modified Akima (`makima`) quadrature across $[100, 4200]\,\text{cm}^{-1}$ for all 9 built-in gas-phase Raman analytes (`SF6`, `SO2`, `CO2`, `C2H2`, `H2S`, `CH4`, `C2H4`, `NH3`, `H2O`) plus custom spectra.
6. 🔍 **Stage 5 — Topology-Aware Multimodal Optimization**: Partitioning the multi-objective landscape into **11 canonical $m|n_p^\pm$ modal catchment basins** (`0|1`, `1|0`, `1|1`, `1|2-`, `1|2+`, `1|3-`, `1|3+`, `2|2`, `2|3`, `2|4`, `2|5`) via marker-controlled watershed segmentation (`db.Basins`), persistent archiving of **132 primary / 165 total optima** (`db.Optima`), in-place overwrite matching, and in-basin MultiStart `fmincon` refinement driven by exact analytical `dlgradient` differentiation.
7. 🌌 **Stage 6 — Multi-Dimensional Visualization & Export**: Interactive 1D spectra, 2D maps (standardized window $\tilde{P}_{L,R} \in [0.70, 1.80] \times \phi \in [0.10, 0.98]$), and 3D `viewer3d`/`volshow` spectral volumes styled strictly with the unified OKHSL palette (`AssteroidColormap.txt`, `Fira Sans` / `Fira Math`).

---

## Repository Structure

```text
ASSTEROID/
├── ASSTEROID.m                  # Main entry point: unified 7-stage MVC GUI launcher
├── start_app.m                  # Convenience alias (delegates to ASSTEROID)
├── setup_project.m              # Path initialization (strips legacy/ from path)
├── .zenodo.json                 # GitHub-Zenodo automated DOI metadata (v8.0.0)
├── CITATION.cff                 # Machine-readable software citation metadata
├── CHANGELOG.md                 # SemVer release history
│
├── src/                         # Modular core library
│   ├── app/                     # MVC controllers (Stages 0–6) & AssteroidSession state store
│   ├── io/                      # Sweep parsers, dispersion loaders, 9-gas catalog, COMSOL 6.4 H5 export
│   ├── data/                    # DatabaseEngine, SpectralStorage, dedupGeometries, branch merging
│   ├── physics/                 # Two-frequency ORT EF, corr_calc (kappa_S, kappa_V), makima integration
│   ├── sampling/                # Adaptive parameter & spectral sampling workflows
│   ├── modeling/                # ray_tensor / gs_tensor / ResNet builders, training, watershed, fmincon
│   ├── orchestration/           # Config -> Workflow -> ProgressReporter engine
│   ├── vis/                     # OKHSL styling, colormaps, 2D maps, 3D volshow renderers
│   └── utils/                   # assteroidVersion, metric/variant parsers, key sanitizers
│
├── scripts/                     # Executable GUI & CLI entry points
│   ├── apps/                    # Refactored MVC shell (assteroid_app.m) + HTML5/CSS/JS views
│   ├── pipeline/                # Standalone CLI workflows (import, train, predict, optimize, export, COMSOL H5)
│   └── sampling/                # Standalone adaptive sampling CLI
│
├── tests/                       # Automated test suites (run_all_tests.m, 47 suites)
├── docs/                        # Architectural specs, notation dictionary, paper-to-code map
└── tools/                       # Consistency & sweep-completeness audit utilities
```

---

## Operational Pipeline & Architecture

```mermaid
flowchart LR
    subgraph S1 ["Stage 1: Ingestion & QA"]
        Raw["Raw FEM Sweeps<br/>(COMSOL .dat / .csv)"] --> Ingest["readSweepTable<br/>dedupGeometries"]
        Ingest --> QA["Passivity, kappa_S/V<br/>& 9-Gas Reduction"]
        QA --> SoA[("Master SoA DB<br/>database.mat")]
    end

    subgraph S2 ["Stage 2: Adaptive Sampling"]
        SoA --> Curv["9-Pt Laplacian &<br/>IDW Density"]
        Curv --> Reject["Dual-Tier Rejection<br/>(r/P <= 0.49)"]
        Reject --> Batch["COMSOL Sweep Batch"]
        Batch -.->|Solver Loop| Raw
    end

    subgraph S3 ["Stage 3: Surrogate Learning"]
        SoA --> Feat["v4_ray 9D Features<br/>(F_L + F_R Frames)"]
        Feat --> Net["ray_tensor (822,666 params)<br/>Piecewise Adam + peak_mse"]
        Net --> Model[("db.Model<br/>ray_tensor_model.mat")]
    end

    subgraph S4 ["Stage 4: Dense Prediction"]
        Model --> Grid["Dense Grid Inference<br/>(N = 400,650)"]
        Grid --> Quad["makima Quadrature<br/>[100, 4200] cm^-1"]
        Quad --> Maps["Continuous EE Landscapes<br/>& *_<KEY> Scalars"]
    end

    subgraph S5 ["Stage 5: Multimodal Optimization"]
        Maps --> WS["Watershed Segmentation<br/>(11 m|n_p+/- Basins)"]
        WS --> MS["In-Basin MultiStart fmincon<br/>(Analytical dlgradient)"]
        MS --> Opt[("db.Optima & db.Basins<br/>132 Primary / 165 Total")]
    end

    subgraph S6 ["Stage 6: Visualization & Export"]
        Opt --> Vis["1D / 2D / 3D OKHSL Views<br/>HDF5 / ONNX / MAT"]
    end

    style S1 fill:#080050,stroke:#241ec3,color:#f8f8f8
    style S2 fill:#080050,stroke:#241ec3,color:#f8f8f8
    style S3 fill:#1f003e,stroke:#7f00e0,color:#f8f8f8
    style S4 fill:#1f003e,stroke:#7f00e0,color:#f8f8f8
    style S5 fill:#003634,stroke:#27928d,color:#f8f8f8
    style S6 fill:#3e2900,stroke:#c9942c,color:#f8f8f8
```

### Closed-Loop Active Learning & Verification

```mermaid
flowchart TD
    FEM["Full-Wave 3D FEM Solver<br/>(COMSOL Multiphysics 6.4)"]

    subgraph Core ["ASSTEROID v8.0.0 Engine"]
        DB[("Stage 0: Master Database<br/>(SoA + HDF5 Sidecar)")]
        Ingest["Stage 1: Ingestion & QA"]
        Sampling["Stage 2: Adaptive Parameter & Spectral Sampling"]
        Train["Stage 3: Dual-Frame ray_tensor Surrogate"]
        Pred["Stage 4: Dense Prediction & 9-Gas Integration"]
        Opt["Stage 5: 11-Basin Watershed + MultiStart"]
        Vis["Stage 6: Interactive 1D / 2D / 3D OKHSL Views"]

        Ingest --> DB
        DB --> Sampling
        DB --> Train
        Train --> Pred
        Pred --> Opt
        Opt --> Vis
    end

    FEM -->|Raw Sweeps / H5 Phasors| Ingest
    Sampling -->|Refined Parameter Batch| FEM
    Opt -.->|Tier 4 Out-of-Sample Re-Simulation| FEM

    classDef okhsl stroke:#7f00e0,stroke-width:2px;
    class Core okhsl;
```

---

## Data Model & Canonical Metrics

ASSTEROID computes the eight canonical optical figures of merit—four monochromatic laser-line ($\lambda_L = 785\,\text{nm}$) benchmarks and four two-frequency unit-cell Enhancement Efficacy ($\mathrm{EE}$) metrics—plus simultaneous clean-keyed per-analyte variants (`*_<KEY>`) across the nine built-in gas-phase Raman benchmarks (ordered monotonically by dominant Stokes shift $\Delta\widetilde{\nu}_0$): **`SF6`** ($774$), **`SO2`** ($1151$), **`CO2`** ($1388$), **`C2H2`** ($1974$), **`H2S`** ($2617$), **`CH4`** ($2917$), **`C2H4`** ($3021$), **`NH3`** ($3337$), and **`H2O`** ($3657\,\text{cm}^{-1}$).

| Metric Symbol | Canonical Field (Legacy Alias) | Description |
| :--- | :--- | :--- |
| $\mathrm{Abs}^L$ | `Abs_laser` (`Absorptance_laser`) | Far-field absorptance $1 - R(\omega_L)$ |
| $\mathrm{EF}_{\max}^L$ | `EF_max_laser` (`M2_max_laser`) | Pointwise hotspot maximum $\max_{\mathbf{r}} \|\widetilde{\mathbf{E}}_L\|^4 / |E_{0,L}|^4$ |
| $\mathrm{EE}_S^L$ | `EE_S_laser` (`EF_surf_laser`) | Laser-line surface Enhancement Efficacy ($\kappa_S \langle \mathrm{EF}^L \rangle_S$) |
| $\mathrm{EE}_V^L$ | `EE_V_laser` (`EF_vol_laser`) | Laser-line volumetric Enhancement Efficacy ($\kappa_V \langle \mathrm{EF}^L \rangle_V$) |
| $\mathrm{EE}_S^{\text{broad}}$ | `EE_S_broad` (`EF_surf_avg`) | Uniform broadband surface Enhancement Efficacy ($[100, 4200]\,\text{cm}^{-1}$) |
| $\mathrm{EE}_V^{\text{broad}}$ | `EE_V_broad` (`EF_vol_avg`) | Uniform broadband volumetric Enhancement Efficacy ($[100, 4200]\,\text{cm}^{-1}$) |
| $\mathrm{EE}_S^{\text{analyte}}$ | `EE_S_analyte` / `EE_S_<KEY>` | Analyte-weighted surface Enhancement Efficacy |
| $\mathrm{EE}_V^{\text{analyte}}$ | `EE_V_analyte` / `EE_V_<KEY>` | Analyte-weighted volumetric Enhancement Efficacy |

```mermaid
classDiagram
    class MasterDatabase {
        +struct Global (SchemaVersion, SoftwareVersion, SelectedAnalytes)
        +struct Sim (N=6,138 Scattered FEM Baseline)
        +struct Interp (Uniform Interpolant Grid)
        +struct Pred (N=400,650 Dense Surrogate Grid)
        +struct Optima (132 Primary / 165 Total + Sim Verification)
        +struct Basins (11 Canonical m|n_p+/- Watershed Territories)
        +struct Model (ray_tensor, Metrics, Smearing Factors)
        +struct RI (C2-Smooth Au Dispersion)
    }
    class SoABranch {
        +double[] period [N x 1, nm]
        +double[] radius [N x 1, nm]
        +double[] kappa_S [N x 1]
        +double[] kappa_V [N x 1]
        +double[] lambda [1 x L or N x L, nm]
        +double[] RamanShift [1 x L or N x L, cm^-1]
        +double[,] Abs / EF_max / EE_V / EE_S [N x L]
        +double[] *_laser / *_broad / *_<KEY> [N x 1]
    }
    MasterDatabase *-- SoABranch : Sim, Interp, Pred
```

---

## Getting Started

### Prerequisites
- **MATLAB**: R2024a or later (validated on R2026a).
- **Required Toolboxes**: Deep Learning Toolbox (`dlnetwork`, `dlgradient`), Optimization Toolbox (`fmincon`, `MultiStart`), Statistics and Machine Learning Toolbox (`scatteredInterpolant`).
- **Optional Toolboxes**: Parallel Computing Toolbox (background training/saving & MultiStart), Image Processing Toolbox (`watershed`, `volshow`).

### Installation & Launch

```bash
git clone https://github.com/MahZadYar/ASSTEROID.git
cd ASSTEROID
```

```matlab
% 1. Initialize MATLAB path (automatically excludes legacy/)
setup_project

% 2. Launch unified 7-stage MVC application
ASSTEROID              % or: start_app
ASSTEROID("path/to/Database")
```

### Scriptable CLI Batch Pipeline

```matlab
setup_project

% Stage 1: Import COMSOL sweeps (or export .mph probes + 3D near-fields to HDF5)
run("scripts/pipeline/run_import_prl_sweep.m")
% run("scripts/pipeline/run_export_comsol_h5.m")

% Stage 2: Adaptive parameter sampling
run("scripts/sampling/run_AdaptiveParameterSampling.m")

% Stage 3: Train dual-frame ray_tensor surrogate (piecewise 12h default schedule)
run("scripts/pipeline/run_dnn_pipeline.m")

% Stage 4: Generate dense predictions & render Enhancement Efficacy landscapes
run("scripts/pipeline/run_prediction_vis.m")

% Stage 5: Topology-aware watershed + MultiStart optimization
run("scripts/pipeline/run_locate_maxima.m")

% Export publication HDF5 + ONNX artifacts
run("scripts/pipeline/run_export_database.m")
```

---

## Testing & Verification

```matlab
setup_project

% Run all 47 automated test suites:
summary = run_all_tests();
assert(all(summary.Passed));

% Selected suites:
run("tests/test_v8_release_readiness.m")    % Version, .zenodo.json, CITATION.cff, dedup, corr_calc, predictor
run("tests/test_ray_tensor.m")              % ray_tensor architecture, v4_ray invariants, piecewise schedule
run("tests/test_gs_tensor.m")               % gs_tensor architecture, bounded heads, v3_physics
run("tests/test_multi_analyte_pipeline.m")  % 9-gas *<KEY> suite, SelectedAnalytes, Tier 4 FEM verification
run("tests/test_comsol_h5_export.m")        % COMSOL 6.4 HDF5 archive & two-frequency EF math
```

---

## Documentation

Full specifications live in [`docs/`](docs/):
- [Application Architecture](docs/app_architecture.md) — 7-stage MVC controllers, session store, HTML5/CSS OKHSL theme.
- [Paper to Code Reference](docs/paper_to_code_reference.md) — Equations ↔ source functions mapping.
- [Physical & Mathematical Notation](docs/notation_table.md) — Symbol glossary & dual-frame definitions.
- [Optimization & Seed Curation Guide](docs/optimization_workflow_guide.md) — Watershed basins & `dlgradient` MultiStart.
- [Feature Preprocessing System](docs/feature_preprocessing_system.md) — `v4_ray` / `v3_physics` scale invariants & dispersion.
- [Orchestration Patterns](docs/orchestration_patterns.md) — `Config → Workflow → ProgressReporter` conventions.
- [Surrogate Checkpoint Guide](docs/checkpoint_guide.md) — Portable temp checkpointing, resumption, and fine-tuning.
- [Release History](CHANGELOG.md) — Complete SemVer changelog (`v5.3.0` → `v8.0.0`).

---

## `REE-AuNPoM-Hex` Three-Pillar Ecosystem

1. **Software Engine (this repository)**: [`MahZadYar/ASSTEROID`](https://github.com/MahZadYar/ASSTEROID) (`v8.0.0`, MIT License) · Zenodo `v8.0.0` DOI [`10.5281/zenodo.25794420`](https://doi.org/10.5281/zenodo.25794420) · Concept DOI [`10.5281/zenodo.25794419`](https://doi.org/10.5281/zenodo.25794419).
2. **Canonical Dataset & Formal Verification Archive**: `REE-AuNPoM-Hex` (CC BY 4.0 datasets / MIT proofs) — `REE-AuNPoM-Hex_database.mat` ($N = 6{,}138$ baseline FEM sweeps, $N = 400{,}650$ surrogate grid, 11 `m|n_p±` basins, 132 primary / 165 total optima, embedded `ray_tensor` model), `REE-AuNPoM-Hex_dataset.h5` (including 54 refined tetrahedral 3D near-field exports), `REE-AuNPoM-Hex_unitcell.mph`, `raw_comsol_sweeps.zip`, and 84 zero-`sorry` Lean 4 theorems.
3. **Interactive Visual Showcase**: [https://mahzadyar.github.io/REE-AuNPoM-Hex/](https://mahzadyar.github.io/REE-AuNPoM-Hex/) — WebGL 3D `.glb` models, Main/SI figure atlas, and dual-frame spectral movies (S1–S4).

---

## Citation

Please cite both the `ASSTEROID` software release (see [`CITATION.cff`](CITATION.cff) / [`.zenodo.json`](.zenodo.json)) and the accompanying manuscript:

```bibtex
@software{Moussavi2026_ASSTEROID_v8,
  author    = {Moussavi, Maziar and Tamulevi{\v{c}}ius, Sigitas},
  title     = {ASSTEROID v8.0.0: Adaptive Sampling, Surrogate Training, Exploration and Refinement for Optimal Inverse Design},
  year      = {2026},
  version   = {8.0.0},
  publisher = {Zenodo},
  doi       = {10.5281/zenodo.25794420},
  url       = {https://doi.org/10.5281/zenodo.25794420},
  note      = {Concept (all-versions) DOI: 10.5281/zenodo.25794419}
}

@article{Moussavi2026_REE_AuNPoM_Hex,
  author  = {Moussavi, Maziar and Tamulevi{\v{c}}ius, Sigitas},
  title   = {Raman Enhancement Efficacy: A Spatially and Spectrally Aware Design Metric for Plasmonic SERS Metasurfaces},
  journal = {ACS Nano},
  year    = {2026},
  note    = {Manuscript in submission; accompanying software ASSTEROID v8.0.0 (REE-AuNPoM-Hex).}
}
```

---

## License & Contact

Released under the [MIT License](LICENSE).

- **Maziar Moussavi** — Institute of Materials Science, Kaunas University of Technology ([maziar.moussavi@ktu.lt](mailto:maziar.moussavi@ktu.lt))
- **Prof. Sigitas Tamulevičius** — Institute of Materials Science & Department of Physics, Kaunas University of Technology ([sigitas.tamulevicius@ktu.lt](mailto:sigitas.tamulevicius@ktu.lt))
