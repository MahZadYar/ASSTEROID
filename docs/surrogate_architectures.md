# Surrogate Neural Network Architectures

**ASSTEROID** supports five physics-informed multilayer surrogate backbones implemented in [`src/modeling/buildSurrogateNetwork.m`](../src/modeling/buildSurrogateNetwork.m) and configured through [`src/utils/networkConfigFromUI.m`](../src/utils/networkConfigFromUI.m) and [`src/modeling/surrogateHeadSpecs.m`](../src/modeling/surrogateHeadSpecs.m). All layers use native MATLAB `dlnetwork` built-ins with no custom layer classes required, preserving full checkpoint backward compatibility across versions.

---

## Architecture Evolution Summary

| Architecture | Introduced | Default Feature Schema | Inputs | Default Learnables (4 / 3 Heads) | Key Structural Characteristic |
| :--- | :---: | :---: | :---: | :---: | :--- |
| **`ray_tensor`** *(default)* | `v7.3.0` (`v8.0.0`) | **`v4_ray`** | **9** | **822,666** *(99 layers)* | Weight-shared dual-frame atlas encoder ($\mathcal{F}_L$ + warped $\mathcal{F}_R$) with exact zero-at-$\lambda_L$ shift gate and Pump–Target bilinear interaction |
| **`gs_tensor`** | `v6.3.0–v6.4.0` | `v3_physics` | 8 | 507,268 / 473,987 | $\lambda$-blind Geometry Stem multiplicatively gating a Geo-Spectral Trunk with identity skips and bounded heads |
| **`lean_resnet`** | `v6.3.0` | `v3_physics` | 8 | 432,260 / 398,979 | Ungated ablation of `gs_tensor` (plain identity-skip residual MLP blocks) |
| **`tensor_resnet`** | `v6.0.0–v6.2.0` | `v2_physics` | 9 | ~2.55M | Legacy low-rank tensor-product ResNet with learned skip projections |
| **`resnet`** | `v5.x` | `v2_physics` | 8–9 | legacy | Baseline two-block residual MLP |

---

## 1. Current Default: Co-Moving Dual-Frame Ray Tensor Network (`ray_tensor`, `v4_ray`)

![Co-Moving Dual-Frame Ray Tensor Network (ray_tensor)](figures/surrogate-architecture.png)

*Publication diagram of the canonical `ray_tensor` surrogate architecture (822,666 learnables across 99 native MATLAB layers) deployed in `REE-AuNPoM-Hex` (`ASSTEROID v8.0.0`).*

### Key Design Principles
1. **9D Dual-Frame Physics Schema (`v4_ray`, [`buildPhysicsFeatures.m`](../src/modeling/buildPhysicsFeatures.m)):** Encodes each query $(P, r, \lambda)$ jointly in the **Static Laser Frame** $\mathcal{F}_L = (\tilde{P}_L, \phi)$ and the **Co-Moving Scattering Frame** $\mathcal{F}_R = (\tilde{P}_R, \phi)$ alongside log-geometry, lateral gap clearance $\ln g_{\text{norm}}$ ($g_{\text{norm}} = (P - 2r)/P$), and $C^2$-smooth gold dispersion $(\varepsilon_1, \varepsilon_2)$.
2. **Weight-Shared Dual-Frame Atlas Encoder (`rayPackFrames` / `rayUnpackPump` / `rayUnpackStokes` / `rayAverageFrames`):** Packs stationary pump coordinates $\mathbf{u}_L$ and target scattering coordinates $\tilde{\mathbf{u}}_R$ into `'CBT'` format so a single shared atlas encoder evaluates both electromagnetic frames identically, enforcing physical frame symmetry and cutting duplicate parameters.
3. **Zero-at-$\lambda_L$ Shift Gate & Co-Moving Ray Warp:** A learned residual dispersion stream modulates a shift gate that vanishes identically at zero Stokes shift ($\lambda_R = \lambda_L$), guaranteeing exact consistency between two-frequency predictions and the monochromatic laser-line limit.
4. **Decoupled Physically Bounded Readout Heads ([`surrogateHeadSpecs.m`](../src/modeling/surrogateHeadSpecs.m)):**
   - **Case A (Single-Wavelength):** $\mathrm{Abs}$ (`sigmoidLayer`, strictly $(0, 100)\%$) and $\log_{10}(1 + E^4_{\max})$ (`softplusLayer`, strictly $\ge 0$).
   - **Case B (Two-Frequency Bilinear Overlap):** $\log_{10}(1 + \mathrm{EE}_V)$ and $\log_{10}(1 + \mathrm{EE}_S)$ (`softplusLayer`, strictly $\ge 0$).
   - Internal fixed `scalingLayer` layers perform target z-scoring directly inside the `dlnetwork` graph, eliminating external clamping and keeping `predict(net, X)` and analytical `dlgradient` refinement end-to-end differentiable.
5. **Calibrated `v8.0.0` Training Defaults ([`trainingConfig.m`](../src/orchestration/trainingConfig.m)):**
   - Schedule: `MaxEpochs = 2150`, `LearningRate = 1e-3`, `LearnRateSchedule = "piecewise"`, `LearnRateDropFactor = 0.85`, `LearnRateDropPeriod = 50`, `GradientThreshold = 1.0`, `MiniBatchSize = 1024`.
   - Loss & calibration: Peak-Weighted MSE (`peak_mse`) and post-training Duan log-normal smearing factors ($\alpha_m = \mathbb{E}[10^{e_m}]$).

---

## 2. Previous Generation: Geometry–Spectrum Factorized Tensor Network (`gs_tensor`, `v3_physics`)

![Geometry-Spectrum Factorized Tensor Network (gs_tensor)](figures/surrogate-architecture-gs-tensor.png)

*Publication diagram of the `gs_tensor` factorized backbone (`v6.3.0–v7.2.0`; 507,268 learnables for 4 targets, 473,987 for 3 targets).*

### Key Structural Advances over Legacy `tensor_resnet`
- **Factorized Two-Stream Topology:** Separates a $\lambda$-blind **Geometry Stem** $G(P, r)$ (`sliceLayer` $\to$ `3 → 64 → 128`, 8,960 learnables) from a **Geo-Spectral Trunk** $S(\mathbf{x})$ (`8 → 128 → 256`, 34,944 learnables). Geometry-conditioned bilinear residual blocks compute:
  $$\mathbf{h}_k = \mathbf{h}_{k-1} + W_o \bigl[\mathbf{a}_k(\mathbf{h}_{k-1}) \odot \mathbf{s}_k(G)\bigr]$$
  using identity skip connections instead of learned projection shortcuts.
- **Retirement of Redundant Gap Feature ($h_{\text{gap}}/\lambda$):** With fixed vertical spacer $h_{\text{gap}} = 5\,\text{nm}$, $h_{\text{gap}}/\lambda$ is a constant multiple of $1/\lambda$—a near-exact quadratic in $\ln\lambda$ ($R^2 > 0.99999$) across the 785–1171 nm Stokes window. Dropping it reduced the input schema from 9 to 8 (`v3_physics`).
- **Logarithmic Lateral Gap ($\ln g_{\text{norm}}$):** Replacing linear $g_{\text{norm}} = (P - 2r)/P$ with $\ln g_{\text{norm}}$ expands the near-touching gap-mode regime ($g_{\text{norm}} \in [0.02, 0.10]$) from ~8% to ~41% of the standardized input range.
- **Built-In Smooth Physical Bounds:** Introduced `sliceLayer`, `sigmoidLayer`/`softplusLayer` heads, and fixed `scalingLayer` normalization inside the `dlnetwork` graph.

---

## 3. Ablation & Legacy Backbones

- **`lean_resnet` (Ungated Ablation):** Identical trunk widths, identity skips, and bounded readout heads to `gs_tensor`, but removes the $\lambda$-blind Geometry Stem and multiplicative gates to isolate the contribution of geometry–spectrum factorization.
- **`tensor_resnet` (`v6.0.0–v6.2.0`):** Earlier low-rank Bilinear/Tucker Hadamard-core ResNet (~2.55M learnables) over the `v2_physics` 9-input schema with learned skip projections and post-hoc output clamping. Retained strictly for loading historical checkpoints.
- **`resnet` (`v5.x`):** Baseline two-block residual MLP retained strictly for benchmark comparisons and loading historical checkpoints.

All five architectures can be instantiated by setting `config.architecture` in [`buildSurrogateNetwork.m`](../src/modeling/buildSurrogateNetwork.m) or selected directly in the Stage 3 UI (`scripts/apps/training_tab.html`).
