# ☄️ Notation Table

This table maps the canonical mathematical notation used in the manuscript (`Deliverables/Manuscript/src/`) to the specific variable names found in COMSOL Multiphysics and the MATLAB codebase (`Codebase/ASSTEROID/`). Use this as the authoritative reference when translating theoretical equations into code implementations.

## 1. Positional Subscript / Superscript Grammar & Code Naming Convention

### Mathematical Grammar (Manuscript & Documentation)
- **Subscript ($\text{X}_{\text{spatial}}$)**: Strictly encodes the **spatial domain property** ($\max$ for single-point maximum, $S$ for 2D accessible metallic surface, $V$ for 3D accessible open volume, $D \in \{S, V\}$, $\rho$ for general spatial density distribution).
- **Superscript ($\text{X}^{\text{spectral}}$)**: Strictly encodes the **spectral evaluation regime** ($L$ for single laser excitation wavelength $\omega_L$; $\text{broad}$ for uniform broadband spectral integration over $[\Delta\widetilde{\nu}_1, \Delta\widetilde{\nu}_2] = [100, 4200]\text{ cm}^{-1}$; $\text{analyte}$ for molecular vibrational fingerprint weighting).
- **$\mathrm{EF}$ vs. $\mathrm{EE}$ Boundary**:
  - **Enhancement Factor ($\mathrm{EF}$)** is reserved strictly for **local/pointwise** quantities ($\mathrm{EF}(\mathbf{r}; \omega_L, \omega_R)$, $\mathrm{EF}^L(\mathbf{r})$, and the single-point hotspot peak $\mathrm{EF}_{\max}^L$).
  - **Enhancement Efficacy ($\mathrm{EE}$)** is used directly as the mathematical symbol starting right at the **unit-cell-normalized spatial integration stage** ($\mathrm{EE}_D(\Delta\widetilde{\nu})$, $\mathrm{EE}_D^L$, $\mathrm{EE}_D^{\text{broad}}$, $\mathrm{EE}_D^{\text{analyte}}$).

### COMSOL & ASSTEROID Variable Naming Architecture
- **COMSOL Per-Wavelength Spectral Metrics (`[N × L]` matrices imported into ASSTEROID)**:
  - `Abs` — Far-field optical absorptance $\mathrm{Abs}(\omega) = 1 - R(\omega)$
  - `EF_max` — Per-wavelength single-point hotspot fourth-power field enhancement $E^4_{\max}(\omega) = \max_{\mathbf{r} \in \Omega_{\text{acc}}} \|\widetilde{\mathbf{E}}(\mathbf{r},\omega)\|^4 / |E_0|^4$ (at the laser line $\omega_L$, denoted $\mathrm{EF}_{\max}^L \equiv E^4_{\max}(\omega_L)$)
  - `EE_S` — Unit-cell-normalized surface Enhancement Efficacy $\mathrm{EE}_S(\Delta\widetilde{\nu}) = \kappa_S \langle \mathrm{EF}(\mathbf{r}; \omega_L, \omega_R) \rangle_S$
  - `EE_V` — Unit-cell-normalized volumetric Enhancement Efficacy $\mathrm{EE}_V(\Delta\widetilde{\nu}) = \kappa_V \langle \mathrm{EF}(\mathbf{r}; \omega_L, \omega_R) \rangle_V$
  - `ECC` — Energy conservation check $\mathrm{Abs}(\omega) + R(\omega) - 1$
  - `kappa_S`, `kappa_V` — Unit-cell geometric loading capacity factors $\kappa_S, \kappa_V$
- **ASSTEROID Derived Scalar Metrics (`[N × 1]` vectors derived in MATLAB)**:
  - For any imported spectral metric `<metric>`, the ASSTEROID suite extracts single-wavelength, broadband, active-analyte, and per-analyte library scalar reductions via `<metric>_laser`, `<metric>_broad`, `<metric>_analyte`, and `<metric>_<KEY>` (parsed via `parseMetricVariantName.m`; legacy `<metric>_analyte_<KEY>` remains supported as a read/migration fallback):
    - **Single-wavelength / laser-line benchmarks (`_laser`)**: `Abs_laser` ($\mathrm{Abs}^L$), `EF_max_laser` ($\mathrm{EF}_{\max}^L$), `EE_S_laser` ($\mathrm{EE}_S^L$), `EE_V_laser` ($\mathrm{EE}_V^L$)
    - **Broadband spectral figures of merit (`_broad`)**: `EE_S_broad` ($\mathrm{EE}_S^{\text{broad}}$), `EE_V_broad` ($\mathrm{EE}_V^{\text{broad}}$), `Abs_broad`, `EF_max_broad`
    - **Active-analyte spectral figures of merit (`_analyte`)**: `EE_S_analyte` ($\mathrm{EE}_S^{\text{analyte}}$), `EE_V_analyte` ($\mathrm{EE}_V^{\text{analyte}}$), `Abs_analyte`, `EF_max_analyte`
    - **Keyed multi-analyte spectral figures of merit (`_<KEY>`)**: e.g., `EE_V_SF6`, `EE_V_SO2`, `EE_V_CO2`, `EE_V_C2H2`, `EE_V_H2S`, `EE_V_CH4`, `EE_V_C2H4`, `EE_V_NH3`, `EE_V_H2O`, or sanitized custom `<KEY>` (`sanitizeAnalyteKey.m` / `knownAnalyteKeysRegistry.m`) from `db.Global.AnalyteLibrary` and selected workspace set `db.Global.SelectedAnalytes` (variant token `"<KEY>"`).

---

## 2. Canonical Symbol → Variable Mapping

| Article Symbol | Canonical Code Variable | Legacy Aliases (Supported) | Description | Computed / Resolved In |
| :--- | :--- | :--- | :--- | :--- |
| $P$ | `period` | `p` | Lattice periodicity (nm) | `src/data/normalizeGeometryFields.m` |
| $D = 2r$ (Diameter) | `radius` × 2 | `r`, `particle_r` | Particle size (code stores radius $r$; article discusses diameter $D = 2r$) | `src/data/normalizeGeometryFields.m` |
| $\phi \equiv D/P$ | `(2 * radius) / period` | `1 - g_norm` | **Packing Factor** (invariant across frames: $\phi = \tilde{D}_L/\tilde{P}_L = \tilde{D}_R/\tilde{P}_R$) | `src/physics/corr_calc.m`, `buildPhysicsFeatures.m` |
| $\tilde{P}_L \equiv P/\lambda_L$ | `period / LaserWl` | `p_over_lambda_L` | **Laser-Scaled Period** defining the **Static Laser Frame** $\mathcal{F}_L = (\tilde{P}_L, \phi)$ | `src/modeling/buildPhysicsFeatures.m` |
| $\tilde{P}_R \equiv P/\lambda_R$ | `period / lambda` | `p_over_lambda_R` | **Scattering-Scaled Period** defining the **Co-Moving Scattering Frame** $\mathcal{F}_R = (\tilde{P}_R, \phi)$ | `src/modeling/buildPhysicsFeatures.m` |
| $\tilde{D}_L \equiv D/\lambda_L$, $\tilde{D}_R \equiv D/\lambda_R$ | `(2*radius) / lambda_{L,R}` | `d_over_lambda` | **Laser-Scaled** / **Scattering-Scaled Diameter** contours ($\phi = \tilde{D}_{L,R}/\tilde{P}_{L,R}$) | `Deliverables/Visualizations/metric-landscapes/` |
| $\mathrm{RA}_L$, $\mathrm{RA}_R$ (`RA_L`, `RA_R`) | `2 / sqrt(3)` ($\approx 1.1547$) | `uRA1` | First-shell hexagonal Rayleigh anomaly in $\mathcal{F}_L$ ($P/\lambda_L = 2/\sqrt{3}$) and $\mathcal{F}_R$ ($P/\lambda_R = 2/\sqrt{3}$) | `Deliverables/Visualizations/metric-landscapes/` |
| $\Gamma$, $\Gamma_{\text{inst}}$ | `fwhm_cm` ($20\text{ cm}^{-1}$) | --- | Resonance damping / instrumental FWHM (**reserved exclusively for linewidths**; never use $\Gamma_{L,R}$ for $P/\lambda_{L,R}$) | `src/io/getDefaultAnalyteSpectrum.m` |
| $h_{\text{gap}}$ | `h_gap` ($5\text{ nm}$) | --- | Vertical gap between nanoparticle lower apex and mirror | COMSOL export |
| $\omega_L, \lambda_L$ | `LaserWl`, `lambdaLaser` | `lambda_exc_nm` | Excitation (laser) angular frequency / wavelength ($785\text{ nm}$) | Config in pipeline scripts |
| $\omega_R, \lambda_R$ | `lambda` / `f` | `lam0` | Stokes-shifted Raman scattering frequency / wavelength | `src/orchestration/runImportSweepWorkflow.m` |
| $\Delta\widetilde{\nu}$ | `RamanShift` | --- | Stokes Raman shift ($\text{cm}^{-1}$, $[100, 4200]\text{ cm}^{-1}$) | `src/orchestration/runImportSweepWorkflow.m` |
| $\mathrm{Abs}(\omega)$ | `Abs` | `Absorptance` | Per-wavelength far-field optical absorptance $1 - R(\omega)$ | COMSOL export / `defaultComsolVarNames.m` |
| $\mathrm{Abs}^L$ | `Abs_laser` | `Absorptance_laser` | Single-wavelength far-field optical absorptance benchmark at $\lambda_L$ | `src/orchestration/runImportSweepWorkflow.m` |
| $\mathrm{ECC}(\omega)$ | `ECC` | `ECCheck` | Energy conservation check $\mathrm{Abs}(\omega) + R(\omega) - 1$ | COMSOL export / `defaultComsolVarNames.m` |
| $M(\mathbf{r}, \omega) = \|\widetilde{\mathbf{E}}\|^2 / |E_0|^2$ | `M` (`M_vol`, `M_surf`) | --- | Local electric field intensity enhancement factor | COMSOL export / `src/physics/compute_raman_ef.m` |
| $\mathrm{EF}^L(\mathbf{r}) \approx M(\mathbf{r}, \omega_L)^2$ | `M2_vol` / `M2_surf` | --- | Pointwise zero-Stokes-shift $\|\widetilde{\mathbf{E}}(\mathbf{r}, \omega_L)\|^4 / |E_{0,L}|^4$ approximation | COMSOL export / `src/physics/compute_raman_ef.m` |
| $E^4_{\max}(\omega)$ | `EF_max` | `M2_max` | Per-wavelength single-point hotspot fourth-power field enhancement $\max_{\mathbf{r} \in \Omega_{\text{acc}}} \|\widetilde{\mathbf{E}}(\mathbf{r},\omega)\|^4 / |E_0|^4$ | COMSOL probe / `defaultComsolVarNames.m` |
| $\mathrm{EF}_{\max}^L$ | `EF_max_laser` | `EF_laser_max`, `M2_max_laser` | Single-point hotspot maximum benchmark $\mathrm{EF}_{\max}^L \equiv E^4_{\max}(\omega_L) = \max_{\mathbf{r} \in \Omega_{\text{acc}}} \mathrm{EF}^L(\mathbf{r})$ at $\lambda_L$ | `src/orchestration/runImportSweepWorkflow.m` |
| $\langle \mathrm{EF}(\mathbf{r}; \omega_L, \omega_R) \rangle_{\Omega}$ | --- | --- | General 3-invariant orientation-averaged anisotropic Raman EF (eq.~3) | Analytical formulation (`sections/02_theory.tex`) |
| $\mathrm{EF}(\mathbf{r}; \omega_L, \omega_R)$ | `EF` (4D array) | --- | Local two-frequency isotropic Enhancement Factor $\left|\widetilde{\mathbf{E}}_L(\mathbf{r}) \cdot \widetilde{\mathbf{E}}_R^{\text{rec}}(\mathbf{r})\right|^2 / (|E_{0,L}|^2 |E_{0,R}|^2)$ | COMSOL `withsol` / `src/physics/compute_raman_ef.m` |
| $A_{\text{cell}}$ | $\frac{\sqrt{3}}{2} P^2$ | --- | Hexagonal unit-cell footprint area | `src/orchestration/runImportSweepWorkflow.m` |
| $V_{\text{cell}}$ | $h_{\text{sup}} A_{\text{cell}}$ | --- | Reference empty unit-cell sensing volume ($h_{\text{sup}} = 3000\text{ nm}$) | `src/orchestration/runImportSweepWorkflow.m` |
| $\kappa_S$ | `kappa_S` | `SurfCorr`, `S_corr` | Unit-cell surface loading capacity factor $A_{\text{acc}} / A_{\text{cell}} = 1 + \frac{2\pi}{\sqrt{3}}(D/P)^2$ | `src/orchestration/runImportSweepWorkflow.m`, `src/physics/corr_calc.m` |
| $\kappa_V$ | `kappa_V` | `VolCorr`, `V_corr` | Unit-cell volumetric loading / exclusion factor $V_{\text{acc}} / V_{\text{cell}} = 1 - \frac{\pi D^3}{3\sqrt{3} h_{\text{sup}} P^2}$ | `src/orchestration/runImportSweepWorkflow.m`, `src/physics/corr_calc.m` |
| $\mathrm{EE}_S(\Delta\widetilde{\nu})$ | `EE_S` | `EF_surf` | Per-wavelength unit-cell-normalized surface Enhancement Efficacy $\kappa_S \langle \mathrm{EF}(\mathbf{r}; \omega_L, \omega_R) \rangle_S$ | COMSOL export / `runImportSweepWorkflow.m` |
| $\mathrm{EE}_V(\Delta\widetilde{\nu})$ | `EE_V` | `EF_vol` | Per-wavelength unit-cell-normalized volumetric Enhancement Efficacy $\kappa_V \langle \mathrm{EF}(\mathbf{r}; \omega_L, \omega_R) \rangle_V$ | COMSOL export / `runImportSweepWorkflow.m` |
| $\mathrm{EE}_{\mathcal{W}}(\Delta\widetilde{\nu}), \mathrm{EE}_{\rho}(\Delta\widetilde{\nu})$ | --- | --- | Generalized spatial–statistical spectral Enhancement Efficacy ($\mathcal{W}_{\text{spat}}$, specializing to $\rho(\mathbf{r})/\rho_0$ in the pure-EM ergodic baseline) | Analytical formulation (`sections/02_theory.tex`, eq.~7) |
| $\mathrm{EE}_S^L$ | `EE_S_laser` | `EF_surf_laser`, `EF_surf_approx`, `EE_S_approx` | Single-wavelength 2D surface Enhancement Efficacy benchmark at $\lambda_L$ ($\kappa_S \langle \mathrm{EF}^L(\mathbf{r}) \rangle_S$) | `src/orchestration/runImportSweepWorkflow.m`, `recomputeDerivedMetrics.m` |
| $\mathrm{EE}_V^L$ | `EE_V_laser` | `EF_vol_laser`, `EF_vol_approx`, `EE_V_approx` | Single-wavelength 3D volumetric Enhancement Efficacy benchmark at $\lambda_L$ ($\kappa_V \langle \mathrm{EF}^L(\mathbf{r}) \rangle_V$) | `src/orchestration/runImportSweepWorkflow.m`, `recomputeDerivedMetrics.m` |
| $\mathrm{EE}_{\mathcal{D}}^{\mathcal{W}}$ | --- | --- | Spectrally integrated Enhancement Efficacy weighted by unit-area $\mathcal{W}_{\text{spec}}(\Delta\widetilde{\nu})$ (eq.~11) | Analytical formulation (`sections/02_theory.tex`) |
| $\mathrm{EE}_{S}^{\text{broad}}$ | `EE_S_broad` | `EE_S_avg`, `EF_surf_broad`, `EF_surf_avg`, `BEE_surf` | Broadband surface Enhancement Efficacy (`trapz` over Raman window) | `src/orchestration/runImportSweepWorkflow.m`, `recomputeDerivedMetrics.m` |
| $\mathrm{EE}_{V}^{\text{broad}}$ | `EE_V_broad` | `EE_V_avg`, `EF_vol_broad`, `EF_vol_avg`, `BEE_vol` | Broadband volumetric Enhancement Efficacy (`trapz` over Raman window) | `src/orchestration/runImportSweepWorkflow.m`, `recomputeDerivedMetrics.m` |
| $\mathrm{EE}_{S}^{\text{analyte}}$ | `EE_S_analyte` / `EE_S_<KEY>` | `EF_surf_analyte`, `AEE_surf`, `EE_S_analyte_<KEY>`, `EF_surf_analyte_<KEY>` | Analyte-weighted surface Enhancement Efficacy (active analyte or keyed library entry) | `src/physics/computeAnalyteWeightedMetric.m`, `computeAnalyteGridWeights.m`, `recomputeDerivedMetrics.m` |
| $\mathrm{EE}_{V}^{\text{analyte}}$ | `EE_V_analyte` / `EE_V_<KEY>` | `EF_vol_analyte`, `AEE_vol`, `EE_V_analyte_<KEY>`, `EF_vol_analyte_<KEY>` | Analyte-weighted volumetric Enhancement Efficacy (active analyte or keyed library entry) | `src/physics/computeAnalyteWeightedMetric.m`, `computeAnalyteGridWeights.m`, `recomputeDerivedMetrics.m` |
| $\mathcal{W}_{\text{spec}}(\Delta\widetilde{\nu}) \propto I_{\text{analyte}}(\Delta\widetilde{\nu})$ | `analyteRamanSpectrum` | --- | Unit-area-normalized analyte Raman cross-section spectral weight ($\mathcal{W}_{\text{spec}}$) | `src/io/loadAndNormalizeAnalyteSpectrum.m` |
| $n_{\text{Au}}, k_{\text{Au}}, \varepsilon_1, \varepsilon_2$ | `n_real`, `n_imag` / `nFunc`, `kFunc` | --- | Complex refractive index and permittivity of gold | `src/io/load_gold_refractive_index.m` |
| $\nabla F$, $\nabla^2 F$ | `gradMagnitude`, `laplacianField` | --- | Fitness landscape gradients and discrete Laplacian curvature | `src/modeling/find_local_maxima.m` |

> [!IMPORTANT]
> **Official Metric Nomenclature & Deprecated Symbols**:
> - **Never use bare "efficacy" alone** (e.g., never write *"broadband surface efficacy"* or *"volumetric efficacy"*). Always write the full coined term **"Enhancement Efficacy"** or **"$\mathrm{EE}$"** (e.g., *Broadband surface Enhancement Efficacy* $\mathrm{EE}_S^{\text{broad}}$, *Analyte-weighted volumetric Enhancement Efficacy* $\mathrm{EE}_V^{\text{analyte}}$).
> - **Deprecated Mathematical Symbols (DO NOT USE in Manuscript, Docs, or Knowledgebase)**:
>   - $\eta, \eta_D^{\text{broad}}, \eta_D^{\text{analyte}} \longrightarrow$ replaced by $\mathrm{EE}, \mathrm{EE}_D^{\text{broad}}, \mathrm{EE}_D^{\text{analyte}}$
>   - $\mathrm{EF}_D^{\text{cell}}, \mathrm{EF}_{\rho}^{\text{cell}} \longrightarrow$ replaced by $\mathrm{EE}_D(\Delta\widetilde{\nu}), \mathrm{EE}_{\rho}(\omega_L, \omega_R)$
>   - $\mathrm{EF}_{D, \text{approx}}^{\text{cell}} \longrightarrow$ replaced by $\mathrm{EE}_D^L$
>   - $A_L \longrightarrow$ replaced by $\mathrm{Abs}^L$ (reserving italic $A$ strictly for geometric area)
>   - $S_{\text{corr}}, V_{\text{corr}} \longrightarrow$ replaced by $\kappa_S, \kappa_V$ ($\kappa_D$)
> - **Dimensionless Frame Nomenclature**: Use **Packing Factor** $\phi \equiv D/P$ (never *"Filling Factor"* / $f$), **Laser-Scaled Period** $\tilde{P}_L \equiv P/\lambda_L$ & **Laser-Scaled Diameter** $\tilde{D}_L \equiv D/\lambda_L$ with Rayleigh cutoff **`RA_L`** ($\mathrm{RA}_L$) for the **Static Laser Frame** $\mathcal{F}_L = (\tilde{P}_L, \phi)$, and **Scattering-Scaled Period** $\tilde{P}_R \equiv P/\lambda_R$ & **Scattering-Scaled Diameter** $\tilde{D}_R \equiv D/\lambda_R$ with Rayleigh cutoff **`RA_R`** ($\mathrm{RA}_R$) for the **Co-Moving Scattering Frame** $\mathcal{F}_R = (\tilde{P}_R, \phi)$ (never *"Normalized Period"*, *"Stokes-Scaled"*, *"Stokes Frame"*, *"Reciprocal-Scaled"*, superscript $\tilde{P}^{L,R}$, or $\Gamma_L/\Gamma_R$, as $\Gamma$ is strictly reserved for linewidths $\Gamma, \Gamma_{\text{inst}}$). See workspace-root `NOTATION.md` for full governance.

---

## 3. Auxiliary Variables (DNN Pipeline)

| Variable | Description | Computed In |
| :--- | :--- | :--- |
| `EF_vol_M` / `EF_surf_M` | $M(\omega_L) \times M(\omega_R)$ scalar intensity product (mixed diagnostic metric) | `src/orchestration/runImportSweepWorkflow.m` |
| `EF_Abs` | $\mathrm{Abs}(\omega_L) \times \mathrm{Abs}(\omega_R)$ product | `src/orchestration/runImportSweepWorkflow.m` |
| `SpCr` | Spatial correlation (corrcoef of $\|\mathbf{E}\|^2$ field across voxels) | `src/physics/compute_raman_ef.m` |
| `p_um`, `r_um`, `lambda_um` | Raw DNN base inputs (µm), together with `n`, `k` | `src/modeling/prepare_training_dataset.m` |
| `log_p`, `log_r`, `log_lambda`, `eps1`, `eps2`, `p_over_lambda`, `r_over_lambda`, `log_g_norm` | `v3_physics` DNN features $\ln P, \ln r, \ln \lambda, \varepsilon_1, \varepsilon_2, P/\lambda, r/\lambda, \ln g_{\text{norm}}$ with $g_{\text{norm}} = (P - 2r)/P$ (default since v6.3; `v2_physics` uses linear `g_norm` and optional `h_over_lambda`) | `src/modeling/buildPhysicsFeatures.m` |
| `log_p_L`, `log_r_L`, `log_g_norm`, `log_p_R`, `log_r_R`, `s_shift`, `eps1`, `eps2`, `log_h_over_r` | `v4_ray` dual-frame Static Laser ($\mathcal{F}_L$, $\lambda_L$) & Co-Moving Scattering ($\mathcal{F}_R$, $\lambda_R$) features with pooled standardization (`[1,4]`, `[2,5]`) and zero-origin `s_shift` (default since v8.0.0) | `src/modeling/buildPhysicsFeatures.m`, `src/modeling/prepare_training_dataset.m` |
| `sampleWeightsTrain` | Geometry-space IDW sample weights in `[0.25, 4.0]` (mean `1`) applied when `SampleWeighting="idw"` | `src/modeling/prepare_training_dataset.m`, `src/modeling/train_surrogate_dnn.m` |
| `ray_pack`, `atlas_*`, `shift_gate`, `warp_*`, `disp_*`, `ray_avg_*` | Weight-shared `"CBT"` atlas encoder, zero-at-$\lambda_L$ shift gate/ray-warp stream, and symmetric Pump/Stokes averaging in `"ray_tensor"` | `src/modeling/buildSurrogateNetwork.m`, `src/modeling/ray*.m` |
| `geo_slice` → `geo_act<k>` ($\mathbf{g}$) | λ-blind Geometry Stem encoding $G(P, r)$ ($3 \to 64 \to 128$) of the `gs_tensor` surrogate | `src/modeling/buildSurrogateNetwork.m` |
| `spec_slice` → `spec_act<k>` ($\mathbf{h}_0$) | Geo-Spectral Trunk encoding $S(\mathbf{x})$ ($8 \to 128 \to 256$, with `specFeatures`) of `gs_tensor` | `src/modeling/buildSurrogateNetwork.m` |
| `b<k>_gate` ($\mathbf{s}_k$), `b<k>_act_a` ($\mathbf{a}_k$), `b<k>_fc_o` ($\mathbf{W}_{o,k}$) | Geometric gate, spectral factor and rank-contraction matrix of residual block $k$: $\mathbf{h}_k = \mathbf{h}_{k-1} + \mathbf{W}_{o,k}(\mathbf{a}_k \odot \mathbf{s}_k) + \mathbf{b}_{o,k}$ | `src/modeling/buildSurrogateNetwork.m` |
| `h<m>_bound`, `h<m>_zscore` (legacy `head_<m>_*`) | Bounding activation (sigmoid for $\mathrm{Abs}$, softplus for $\log_{10}(1+\mathrm{EF}_{\max})$ and $\log_{10}(1+\mathrm{EE}_D)$) and fixed standardization of output channel $m \in \{1..4\}$ ($Z_m$) | `src/modeling/buildSurrogateNetwork.m`, `src/modeling/surrogateHeadSpecs.m` |
| `SmearingFactor` ($\alpha_m$) | Duan log-normal smearing factor applied in de-standardization, $\widehat{\mathrm{EE}}_D = \alpha_m(10^{\hat{Z}_m} - 1)$ | `src/modeling/train_surrogate_dnn.m`, `src/modeling/denormalizeModelTargets.m` |

## 4. Bidirectional Legacy Alias Resolution

All ASSTEROID data and orchestration utilities (`defaultComsolVarNames.m`, `canonicalMetricName.m`, `parseMetricVariantName.m`, `normalizeMetricNames.m`, `resolveDerivedMetricField.m`, `recomputeDerivedMetrics.m`, `renameLegacyMetricNamesInDatabase.m`) support seamless bidirectional resolution between canonical and legacy names so existing `.mat` databases and pretrained models continue to work without breaking:

| Category | Canonical Name | Accepted Legacy Aliases |
| :--- | :--- | :--- |
| Geometry | `period`, `radius` | `p`, `r`, `particle_r` |
| Per-wavelength spectral | `Abs`, `EF_max`, `EE_S`, `EE_V`, `ECC` | `Absorptance`, `M2_max`, `EF_surf`, `EF_vol`, `ECCheck` |
| Geometric loading factors | `kappa_S`, `kappa_V` | `SurfCorr`, `S_corr`, `VolCorr`, `V_corr` |
| Single-wavelength (`_laser`) | `Abs_laser`, `EF_max_laser`, `EE_S_laser`, `EE_V_laser` | `Absorptance_laser`, `EF_laser_max`, `EF_surf_laser`, `EF_surf_approx`, `EF_vol_laser`, `EF_vol_approx` |
| Broadband (`_broad`) | `EE_S_broad`, `EE_V_broad`, `Abs_broad`, `EF_max_broad` | `EE_S_avg`, `EF_surf_broad`, `EF_surf_avg`, `BEE_surf`, `EE_V_avg`, `EF_vol_broad`, `EF_vol_avg`, `BEE_vol`, `Abs_avg`, `Absorptance_avg` |
| Analyte-weighted (`_analyte` / `_<KEY>`) | `EE_S_analyte`, `EE_V_analyte`, `EE_S_<KEY>`, `EE_V_<KEY>`, `Abs_analyte`, `Abs_<KEY>`, `EF_max_analyte`, `EF_max_<KEY>` | `EE_S_analyte_<KEY>`, `EE_V_analyte_<KEY>`, `EF_surf_analyte`, `AEE_surf`, `EF_vol_analyte`, `AEE_vol`, `Absorptance_analyte`, `EF_surf_analyte_<KEY>`, `EF_vol_analyte_<KEY>` |

---

## 5. Visual Notation: Color Tokens & Colormap Standards

All ASSTEROID plotting scripts, GUI axes, and publication figures use the unified **OKHSL Color Palette** (`Pallette.svg`, `palette_reference.md`, `palette.css`, `palette.json`):

### The 4 Primary Anchor Colors (Multi-Trace Curves)
| Swatch | Hue | Hex Code | MATLAB `[r, g, b]` | OKHSL Lightness | Canonical Application |
| :---: | :---: | :---: | :---: | :---: | :--- |
| **A40** | Blue | `#241ec3` | `[36, 30, 195]/255` | 40% | Baseline FEM simulation, ground truth |
| **B50** | Purple | `#7f00e0` | `[127, 0, 224]/255` | 50% | Surrogate DNN prediction (`gs_tensor`) |
| **C60** | Teal | `#27928d` | `[39, 146, 141]/255` | 60% | Verified targets, optimization constraints |
| **D70** | Gold | `#c9942c` | `[201, 148, 44]/255` | 70% | Pareto front, global maxima ($\mathrm{EF}_{\max}^L$) |

### 8-Metric Family Color Encoding (60% OKHSL Lightness, `STYLE.md` §2)
- `D60` (`#a77600`, Gold) $\to \mathrm{Abs}^L$ / `Abs`
- `C60` (`#27928d`, Teal) $\to \mathrm{EF}_{\max}^L$ / `EF_max`
- `B60` (`#994ef3`, Purple) $\to \mathrm{EE}_V^*$ / `EE_V` (`^` 1 pt laser, `o` 2 pt broadband, `s` `B40`+`B80` two-tone analyte)
- `A60` (`#5d78da`, Blue) $\to \mathrm{EE}_S^*$ / `EE_S` (`^` 1 pt laser, `o` 2 pt broadband, `s` `A40`+`A80` two-tone analyte)

### Sequential Heatmap Colormap & Global Typography
- **Matrix File**: `src/vis/AssteroidColormap.txt` (13 monotonic nodes, interpolated via `loadColormap(path, 256)`).
- **Ramp Progression**: `A10` (0%, `#000117`) $\to$ `A15` (8%) $\to$ `A20` (16%) $\to$ `B30` (24%) $\to$ `B40` (32%) $\to$ `B50` (41%) $\to$ `BC55` (50%, `#725ec1`) $\to$ `C60` (59%) $\to$ `C70` (68%) $\to$ `C80` (76%) $\to$ `D90` (84%) $\to$ `D95` (92%) $\to$ `D98` (100%, `#fff8eb`).
- **Typography Standard (`ui` vs `print`, `STYLE.md` §3.2)**: All plots use `Fira Sans` for prose/labels and `Fira Math` (for dense formulas) via `src/vis/applyAssteroidPlotStyle.m` and `src/vis/pubAssteroidMath.m`. Interactive ASSTEROID UI plots default to `Context="ui"` (`10 pt` regular ticks/legends, `9 pt` regular callouts, `9.5 pt` subtitles, `11 pt` bold axis/colorbar labels & subplot titles, `12 pt` bold super-titles), while `Context="print"` enforces the `6–9 pt` publication hierarchy (`7 pt` regular ticks/guides, `8 pt` regular legends & axis/colorbar labels, `8 pt` bold subplot titles, `9 pt` bold figure titles).

