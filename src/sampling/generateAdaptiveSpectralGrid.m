function grid = generateAdaptiveSpectralGrid(shiftFine, eeCurve, options)
%generateAdaptiveSpectralGrid Build a minimal adaptive wavelength grid via error control.
%
%   grid = generateAdaptiveSpectralGrid(shiftFine, eeCurve, Name=Value)
%   constructs a non-uniform, self-contained Raman-shift / wavelength sweep
%   grid from a dense continuous surrogate curve (e.g., 1 cm^-1 resolution on
%   [100, 4200] cm^-1) using either:
%     1. "equidistribute" (default): Curvature-seeded de Boor empirical error
%        equidistribution with binary search over the minimal Stokes knot count
%        M*. Simultaneously slides all interior knots to balance peak normalized
%        residual error across subintervals, eliminating greedy/pruning
%        path-dependence. When MaxGapCm1 is finite, an exact closed-form
%        additive floor guarantees every interval stays <= MaxGapCm1.
%     2. "greedy_prune": Legacy two-phase greedy max-error insertion followed
%        by backward pruning (ablation).
%
%   Optional step-halving refinement inside StepHalvingWindow = [nu1, nu2]
%   inserts exact midpoints between adjacent Stokes knots for convergence checks.
%
%   The laser line (shift = 0, lambda = LambdaLaserNm) is ALWAYS placed first
%   at grid.lambdaNm(1) (either as a standalone anchor when IncludeLaserAnchor
%   is true and the Stokes window excludes 0, or moved to index 1 if 0 is in
%   the domain) so COMSOL withsol('sol1', ..., setval(lambda0, wl)) references
%   the excitation solution identically on a single shared mesh.
%
%   Inputs:
%       shiftFine - [L x 1] strictly increasing Raman shifts in cm^-1
%       eeCurve   - [L x 1] primary target spectrum (e.g., EE_V(Delta_nu))
%
%   Key Name-Value Options:
%       Algorithm            - "equidistribute" (default) | "greedy_prune"
%       AbsCurve             - Optional [L x 1] absorptance spectrum in %
%       SecondaryCurves      - Optional cell array of [L x 1] extra spectra
%       Method               - "spline" (default) | "makima" | "pchip" | "linear"
%       Scale                - "log10" (default) | "linear" for primary/secondary
%       TolPct               - Max relative error (%) on eeCurve (default: 0.5)
%       AbsTolPP             - Max absolute error (pp) on AbsCurve (default: 1.0; Inf disables)
%       SecondaryTolPct      - Max relative error (%) on SecondaryCurves (default: Inf)
%       SignalFloorFraction  - Peak fraction floor for rel error (default: 0; strict rel err)
%       FloorValue           - Positive lower clamp for log10/rel denom (default: 1e-6)
%       LambdaLaserNm        - Pump wavelength in nm (default: 785.0)
%       IncludeLaserAnchor   - Prepend standalone 0 cm^-1 / LambdaLaserNm anchor if absent (default: true)
%       EvalRangeCm1         - Optional [lo, hi] cm^-1 Stokes window slice (default: [])
%       LaserValueEE         - Optional known surrogate EE at shift = 0 (default: NaN)
%       LaserValueAbs        - Optional known surrogate Abs at shift = 0 (default: NaN)
%       MandatoryShiftsCm1   - Interior shifts always retained (default: [])
%       ExtraAnchorShiftsCm1 - Additional mandatory shifts (default: [])
%       IncludeRayleighAnchor- Add lambda_RA1 if inside span (default: false)
%       PeriodNm             - Lattice period (nm) for Rayleigh anchor (default: NaN)
%       Nsup                 - Superstrate refractive index (default: 1.0)
%       LockPeakAnchors      - Lock prominent peaks/dips of eeCurve (default: false)
%       PeakProminenceFrac   - Min prominence fraction of log10/lin span (default: 0.05)
%       MinStepCm1           - Minimum spacing between knots in cm^-1 (default: 3.0)
%       MaxGapCm1            - Optional blind-spot ceiling in cm^-1 (default: Inf; e.g. 300.0)
%       MaxKnots             - Max Stokes knots searched by equidistribute (default: 200)
%       EquidistributeIters  - Max de Boor iterations per trial M (default: 20)
%       MaxIterations        - Max greedy insertion iterations (default: 600)
%       EnablePruning        - Run Phase 2 backward pruning in greedy_prune (default: true)
%       StepHalvingWindow    - Optional [nu1, nu2] cm^-1 window for midpoint halving
%       RoundDigits          - Decimal digits for exported lambdaNm (default: 4)
%
%   Output:
%       grid - Struct containing knots (shiftCm1, lambdaNm, stokesShiftCm1,
%              stokesLambdaNm), spacing diagnostics (Stokes domain), interpolated
%              curves, pointwise & summary errors, optional step-halving midpoints,
%              and convergenceTrace.
%
%   See also: exportAdaptiveSpectralSweepToComsol, adaptiveSpectralSamplingConfig,
%             runAdaptiveSpectralSamplingWorkflow

arguments
    shiftFine (:,1) double
    eeCurve (:,1) double
    options.Algorithm (1,1) string {mustBeMember(options.Algorithm, ["equidistribute", "greedy_prune"])} = "equidistribute"
    options.AbsCurve double = []
    options.SecondaryCurves cell = {}
    options.Method (1,1) string {mustBeMember(options.Method, ["spline", "makima", "pchip", "linear"])} = "spline"
    options.Scale (1,1) string {mustBeMember(options.Scale, ["log10", "linear"])} = "log10"
    options.TolPct (1,1) double {mustBePositive} = 0.5
    options.AbsTolPP (1,1) double {mustBePositive} = 1.0
    options.SecondaryTolPct (1,1) double {mustBePositive} = Inf
    options.SignalFloorFraction (1,1) double {mustBeNonnegative, mustBeLessThan(options.SignalFloorFraction, 1)} = 0.0
    options.FloorValue (1,1) double {mustBePositive} = 1e-6
    options.LambdaLaserNm (1,1) double {mustBePositive} = 785.0
    options.IncludeLaserAnchor (1,1) logical = true
    options.EvalRangeCm1 double = []
    options.LaserValueEE (1,1) double = NaN
    options.LaserValueAbs (1,1) double = NaN
    options.MandatoryShiftsCm1 double = []
    options.ExtraAnchorShiftsCm1 double = []
    options.IncludeRayleighAnchor (1,1) logical = false
    options.PeriodNm (1,1) double = NaN
    options.Nsup (1,1) double {mustBePositive} = 1.0
    options.LockPeakAnchors (1,1) logical = false
    options.PeakProminenceFrac (1,1) double {mustBePositive} = 0.05
    options.MinStepCm1 (1,1) double {mustBeNonnegative} = 3.0
    options.MaxGapCm1 (1,1) double {mustBePositive} = Inf
    options.MaxKnots (1,1) double {mustBePositive, mustBeInteger} = 200
    options.EquidistributeIters (1,1) double {mustBePositive, mustBeInteger} = 20
    options.MaxIterations (1,1) double {mustBePositive, mustBeInteger} = 600
    options.EnablePruning (1,1) logical = true
    options.StepHalvingWindow double = []
    options.RoundDigits (1,1) double {mustBeNonnegative, mustBeInteger} = 4
end

    %% 1. Validate & prepare dense reference grid
    shiftFine = double(shiftFine(:));
    eeCurve   = double(eeCurve(:));
    if numel(shiftFine) ~= numel(eeCurve)
        error("generateAdaptiveSpectralGrid:LengthMismatch", ...
            "shiftFine (%d) and eeCurve (%d) must have equal length.", numel(shiftFine), numel(eeCurve));
    end
    if numel(shiftFine) < 4
        error("generateAdaptiveSpectralGrid:TooFewPoints", ...
            "shiftFine must contain at least 4 samples.");
    end
    [shiftFine, sortOrder] = sort(shiftFine);
    eeCurve = eeCurve(sortOrder);
    if any(diff(shiftFine) <= 0)
        error("generateAdaptiveSpectralGrid:NonUniqueShifts", ...
            "shiftFine values must be strictly distinct.");
    end
    if any(~isfinite(shiftFine)) || any(~isfinite(eeCurve))
        error("generateAdaptiveSpectralGrid:NonFiniteInput", ...
            "shiftFine and eeCurve must contain only finite values.");
    end

    hasAbs = ~isempty(options.AbsCurve);
    absCurve = [];
    if hasAbs
        absCurve = double(options.AbsCurve(:));
        if numel(absCurve) ~= numel(shiftFine)
            error("generateAdaptiveSpectralGrid:AbsLengthMismatch", ...
                "AbsCurve (%d) must match shiftFine (%d).", numel(absCurve), numel(shiftFine));
        end
        absCurve = absCurve(sortOrder);
        if any(~isfinite(absCurve))
            error("generateAdaptiveSpectralGrid:NonFiniteAbs", ...
                "AbsCurve must contain only finite values.");
        end
    end

    nSec = numel(options.SecondaryCurves);
    secCurves = cell(1, nSec);
    for c = 1:nSec
        sc = double(options.SecondaryCurves{c}(:));
        if numel(sc) ~= numel(shiftFine)
            error("generateAdaptiveSpectralGrid:SecondaryLengthMismatch", ...
                "SecondaryCurves{%d} (%d) must match shiftFine (%d).", c, numel(sc), numel(shiftFine));
        end
        secCurves{c} = sc(sortOrder);
    end

    % Auto-capture shift == 0 laser values before any EvalRangeCm1 slice
    laserValEE  = options.LaserValueEE;
    laserValAbs = options.LaserValueAbs;
    iZeroIn = find(abs(shiftFine) <= 1e-9, 1);
    if ~isempty(iZeroIn)
        if ~isfinite(laserValEE)
            laserValEE = eeCurve(iZeroIn);
        end
        if hasAbs && ~isfinite(laserValAbs)
            laserValAbs = absCurve(iZeroIn);
        end
    end

    % Optional Stokes window slicing via EvalRangeCm1 = [lo, hi]
    if ~isempty(options.EvalRangeCm1)
        if numel(options.EvalRangeCm1) ~= 2
            error("generateAdaptiveSpectralGrid:InvalidEvalRange", ...
                "EvalRangeCm1 must be empty or a 2-element [lo, hi] vector.");
        end
        evLo = min(options.EvalRangeCm1);
        evHi = max(options.EvalRangeCm1);
        if evHi <= evLo
            error("generateAdaptiveSpectralGrid:InvalidEvalRange", ...
                "EvalRangeCm1 upper bound (%.2f) must exceed lower bound (%.2f).", evHi, evLo);
        end
        sliceMask = (shiftFine >= evLo - 1e-9) & (shiftFine <= evHi + 1e-9);
        if nnz(sliceMask) < 4
            error("generateAdaptiveSpectralGrid:TooFewPointsAfterSlice", ...
                "EvalRangeCm1 [%.2f, %.2f] contains fewer than 4 samples.", evLo, evHi);
        end
        shiftFine = shiftFine(sliceMask);
        eeCurve   = eeCurve(sliceMask);
        if hasAbs
            absCurve = absCurve(sliceMask);
        end
        for c = 1:nSec
            secCurves{c} = secCurves{c}(sliceMask);
        end
    end

    shiftStokes = shiftFine;
    nS = numel(shiftStokes);
    shMin = shiftStokes(1);
    shMax = shiftStokes(end);
    span  = shMax - shMin;
    lamL  = options.LambdaLaserNm;
    shiftToLambda = @(nu) 1e7 ./ (1e7 / lamL - nu);
    lambdaToShift = @(lm) (1 / lamL - 1 ./ lm) * 1e7;

    % Working representation of primary & secondary channels
    useLog = (options.Scale == "log10");
    eePos  = max(eeCurve, options.FloorValue);
    eeWork = eePos;
    if useLog
        eeWork = log10(eePos);
    end
    eeFloor = max(options.FloorValue, options.SignalFloorFraction * max(eePos));

    secWork  = cell(1, nSec);
    secPos   = cell(1, nSec);
    secFloor = zeros(1, nSec);
    for c = 1:nSec
        sp = max(secCurves{c}, options.FloorValue);
        secPos{c} = sp;
        if useLog
            secWork{c} = log10(sp);
        else
            secWork{c} = sp;
        end
        secFloor(c) = max(options.FloorValue, options.SignalFloorFraction * max(sp));
    end

    %% 2. Assemble mandatory Stokes anchors (snapped to nearest dense-grid index)
    rawMandatory = [options.MandatoryShiftsCm1(:); options.ExtraAnchorShiftsCm1(:)];
    if options.IncludeRayleighAnchor && isfinite(options.PeriodNm) && options.PeriodNm > 0
        lamRA1 = (sqrt(3) / 2) * options.Nsup * options.PeriodNm;
        shRA1  = lambdaToShift(lamRA1);
        if isfinite(shRA1) && shRA1 >= shMin && shRA1 <= shMax
            rawMandatory(end+1, 1) = shRA1;
        end
    end
    % Always anchor Stokes span endpoints so interpolation never extrapolates
    rawMandatory = [shMin; shMax; rawMandatory];
    if any(abs(shiftStokes) <= 1e-9)
        rawMandatory = [0.0; rawMandatory];
    end

    rawMandatory = rawMandatory(isfinite(rawMandatory) & rawMandatory >= shMin - 1e-9 & rawMandatory <= shMax + 1e-9);
    anchorIdx = unique(arrayfun(@(v) nearestGridIndex(shiftStokes, v), rawMandatory), "sorted");

    % Optional locked extrema anchors
    peakAnchors = double.empty(0, 1);
    if options.LockPeakAnchors && nS >= 5
        spanW = max(eeWork) - min(eeWork);
        promW = max(options.PeakProminenceFrac * spanW, eps);
        idxPk  = findLocalExtrema(eeWork, promW, true);
        idxDip = findLocalExtrema(eeWork, promW, false);
        extIdx = unique([idxPk; idxDip], "sorted");
        if ~isempty(extIdx)
            peakAnchors = shiftStokes(extIdx);
            anchorIdx = unique([anchorIdx; extIdx], "sorted");
        end
    end
    nInitialAnchors = numel(anchorIdx);

    ctx = struct( ...
        "shiftFine", shiftStokes, ...
        "eePos", eePos, ...
        "eeWork", eeWork, ...
        "eeFloor", eeFloor, ...
        "hasAbs", hasAbs && isfinite(options.AbsTolPP), ...
        "absCurve", absCurve, ...
        "secPos", {secPos}, ...
        "secWork", {secWork}, ...
        "secFloor", secFloor, ...
        "useSec", nSec > 0 && isfinite(options.SecondaryTolPct), ...
        "method", options.Method, ...
        "useLog", useLog, ...
        "tolPct", options.TolPct, ...
        "absTolPP", options.AbsTolPP, ...
        "secTolPct", options.SecondaryTolPct);

    %% 3. Select knots via requested algorithm
    nGapSeeds = 0;
    nInserted = 0;
    nPruned   = 0;

    if options.Algorithm == "equidistribute"
        [knotIdx, traceKnots, traceMaxNormErr, traceMaxErrEE, traceMaxErrAbs] = ...
            solveEquidistribute(shiftStokes, eeWork, anchorIdx, ctx, options, span);
        nInserted = max(0, numel(knotIdx) - nInitialAnchors);
    else
        [knotIdx, nGapSeeds, nInserted, nPruned, traceKnots, traceMaxNormErr, traceMaxErrEE, traceMaxErrAbs] = ...
            solveGreedyPrune(shiftStokes, anchorIdx, ctx, options);
    end

    % Capture base Stokes knots before optional step-halving
    baseKnotIdx = knotIdx;

    %% 4. Optional Step-Halving Refinement Inside Target Stokes Window
    stepHalfNewIdx = double.empty(0, 1);
    if numel(options.StepHalvingWindow) == 2
        wLo = min(options.StepHalvingWindow);
        wHi = max(options.StepHalvingWindow);
        shK = shiftStokes(baseKnotIdx);
        for i = 1:(numel(shK) - 1)
            a = shK(i); b = shK(i + 1);
            if b >= wLo && a <= wHi
                midIdx = nearestGridIndex(shiftStokes, 0.5 * (a + b));
                if midIdx > baseKnotIdx(i) && midIdx < baseKnotIdx(i + 1)
                    stepHalfNewIdx(end+1, 1) = midIdx; %#ok<AGROW>
                end
            end
        end
        stepHalfNewIdx = unique(stepHalfNewIdx, "sorted");
        if ~isempty(stepHalfNewIdx)
            knotIdx = unique([baseKnotIdx; stepHalfNewIdx], "sorted");
        end
    end

    %% 5. Final Diagnostics & Exact Ordering (Laser Line First!)
    [finalNormErr, finalErrEE, finalErrAbs, interpEE, interpAbs] = evaluateKnotError(knotIdx, ctx);
    [baseNormErr, baseErrEE, baseErrAbs, baseInterpEE, baseInterpAbs] = evaluateKnotError(baseKnotIdx, ctx);

    stokesShifts = shiftStokes(knotIdx);
    stokesLambda = round(shiftToLambda(stokesShifts), options.RoundDigits);
    stokesMand   = ismember(knotIdx, anchorIdx);

    baseStokesShifts = shiftStokes(baseKnotIdx);
    baseStokesLambda = round(shiftToLambda(baseStokesShifts), options.RoundDigits);

    hasZeroInStokes = any(abs(stokesShifts) <= 1e-9);
    hasStandaloneLaser = options.IncludeLaserAnchor && ~hasZeroInStokes;

    if hasStandaloneLaser
        laserLambdaRound = round(lamL, options.RoundDigits);
        knotShiftsOut = [0.0; stokesShifts];
        knotLambdaOut = [laserLambdaRound; stokesLambda];
        isMandOut     = [true; stokesMand];
        baseShiftOut  = [0.0; baseStokesShifts];
        baseLambdaOut = [laserLambdaRound; baseStokesLambda];
    elseif hasZeroInStokes
        iZero = find(abs(stokesShifts) <= 1e-9, 1);
        if iZero ~= 1
            perm = [iZero; setdiff((1:numel(stokesShifts))', iZero, "stable")];
            knotShiftsOut = stokesShifts(perm);
            knotLambdaOut = stokesLambda(perm);
            isMandOut     = stokesMand(perm);
        else
            knotShiftsOut = stokesShifts;
            knotLambdaOut = stokesLambda;
            isMandOut     = stokesMand;
        end
        iZeroB = find(abs(baseStokesShifts) <= 1e-9, 1);
        if ~isempty(iZeroB) && iZeroB ~= 1
            permB = [iZeroB; setdiff((1:numel(baseStokesShifts))', iZeroB, "stable")];
            baseShiftOut  = baseStokesShifts(permB);
            baseLambdaOut = baseStokesLambda(permB);
        else
            baseShiftOut  = baseStokesShifts;
            baseLambdaOut = baseStokesLambda;
        end
    else
        knotShiftsOut = stokesShifts;
        knotLambdaOut = stokesLambda;
        isMandOut     = stokesMand;
        baseShiftOut  = baseStokesShifts;
        baseLambdaOut = baseStokesLambda;
    end

    % Spacing metrics computed strictly on ascending Stokes knots so any
    % standalone [0 -> 100 cm^-1] notch gap never pollutes maxStepActualCm1.
    dShiftStokes = diff(stokesShifts);
    dLambdaStokes = diff(shiftToLambda(stokesShifts));
    gapOkFinal = ~isfinite(options.MaxGapCm1) || (max(dShiftStokes) <= options.MaxGapCm1 + 1e-9);

    % Step-halving midpoint vectors
    midShifts = double.empty(0, 1);
    midLambda = double.empty(0, 1);
    if ~isempty(stepHalfNewIdx)
        midShifts = shiftStokes(stepHalfNewIdx);
        midLambda = round(shiftToLambda(midShifts), options.RoundDigits);
    end

    % Detect key peaks/dips on primary Stokes curve for manifest metadata
    spanP = max(eeWork) - min(eeWork);
    pkIdx  = findLocalExtrema(eeWork, max(options.PeakProminenceFrac * spanP, eps), true);
    dipIdx = findLocalExtrema(eeWork, max(options.PeakProminenceFrac * spanP, eps), false);
    detectedPeaks = struct( ...
        "peakShiftsCm1", shiftStokes(pkIdx), ...
        "peakLambdaNm", shiftToLambda(shiftStokes(pkIdx)), ...
        "peakValues", eeCurve(pkIdx), ...
        "dipShiftsCm1", shiftStokes(dipIdx), ...
        "dipLambdaNm", shiftToLambda(shiftStokes(dipIdx)), ...
        "dipValues", eeCurve(dipIdx));

    % Package output struct
    grid = struct();
    grid.shiftCm1                 = knotShiftsOut;
    grid.lambdaNm                 = knotLambdaOut;
    grid.shiftSortedCm1           = sort(knotShiftsOut);
    grid.lambdaSortedNm           = round(shiftToLambda(sort(knotShiftsOut)), options.RoundDigits);
    grid.stokesShiftCm1           = stokesShifts;
    grid.stokesLambdaNm           = stokesLambda;
    grid.baseStokesShiftCm1       = baseStokesShifts;
    grid.baseStokesLambdaNm       = baseStokesLambda;
    grid.dShiftCm1                = dShiftStokes;
    grid.dLambdaNm                = dLambdaStokes;
    grid.isMandatory              = isMandOut;
    grid.hasStandaloneLaserAnchor = hasStandaloneLaser;
    grid.laserValueEE             = laserValEE;
    grid.laserValueAbs            = laserValAbs;
    grid.nKnots                   = numel(knotShiftsOut);
    grid.nStokesKnots             = numel(stokesShifts);
    grid.nBaseKnots               = numel(baseShiftOut);
    grid.nBaseStokesKnots         = numel(baseStokesShifts);
    grid.nInitialAnchors          = nInitialAnchors;
    grid.nGapSeeds                = nGapSeeds;
    grid.nInserted                = nInserted;
    grid.nPruned                  = nPruned;
    grid.nStepHalvingAdded        = numel(stepHalfNewIdx);
    grid.nInLowShift0to100        = sum(grid.shiftSortedCm1 >= 0 & grid.shiftSortedCm1 <= 100);
    grid.minStepActualCm1         = min(dShiftStokes);
    grid.maxStepActualCm1         = max(dShiftStokes);
    grid.medStepActualCm1         = median(dShiftStokes);
    grid.converged                = (max(finalNormErr) <= 1.0) && gapOkFinal;

    % Interpolated curves & errors (final grid, on Stokes domain)
    grid.shiftFine                = shiftStokes;
    grid.sourceEE                 = eeCurve;
    grid.sourceAbs                = absCurve;
    grid.interpEE                 = interpEE;
    grid.interpAbs                = interpAbs;
    grid.relErrEE_Pct             = finalErrEE;
    grid.absErrAbs_PP             = finalErrAbs;
    grid.normErr                  = finalNormErr;
    grid.maxRelErrEE_Pct          = max(finalErrEE);
    grid.medRelErrEE_Pct          = median(finalErrEE);
    grid.maxAbsErrAbs_PP          = max(finalErrAbs);
    grid.medAbsErrAbs_PP          = median(finalErrAbs);
    grid.maxNormErr               = max(finalNormErr);

    % Base (pre-step-halving) metrics for ablation tracking
    grid.baseShiftCm1             = baseShiftOut;
    grid.baseLambdaNm             = baseLambdaOut;
    grid.baseInterpEE             = baseInterpEE;
    grid.baseInterpAbs            = baseInterpAbs;
    grid.baseRelErrEE_Pct         = baseErrEE;
    grid.baseAbsErrAbs_PP         = baseErrAbs;
    grid.baseMaxRelErrEE_Pct      = max(baseErrEE);
    grid.baseMaxAbsErrAbs_PP      = max(baseErrAbs);
    grid.baseMaxNormErr           = max(baseNormErr);

    % Integrated EE error over [100, 4200] cm^-1 (or intersection with shiftStokes)
    intLo = max(100, shMin);
    intHi = min(4200, shMax);
    mInt = (shiftStokes >= intLo) & (shiftStokes <= intHi);
    if nnz(mInt) >= 2
        iTrue = trapz(shiftStokes(mInt), eeCurve(mInt)) / (shiftStokes(find(mInt, 1, "last")) - shiftStokes(find(mInt, 1, "first")));
        iIntp = trapz(shiftStokes(mInt), interpEE(mInt)) / (shiftStokes(find(mInt, 1, "last")) - shiftStokes(find(mInt, 1, "first")));
        grid.integratedEE_True   = iTrue;
        grid.integratedEE_Interp = iIntp;
        grid.integratedEE_Makima = iIntp; % Backward-compatible alias
        grid.integratedEE_ErrPct = abs(iIntp - iTrue) / max(abs(iTrue), options.FloorValue) * 100;
    else
        grid.integratedEE_True   = NaN;
        grid.integratedEE_Interp = NaN;
        grid.integratedEE_Makima = NaN;
        grid.integratedEE_ErrPct = NaN;
    end

    grid.stepHalvingMidpointsShiftCm1 = midShifts;
    grid.stepHalvingMidpointsLambdaNm = midLambda;
    grid.detectedPeaks                = detectedPeaks;
    grid.peakAnchorsLocked            = peakAnchors;
    grid.convergenceTrace = struct( ...
        "nKnots", traceKnots, ...
        "maxNormErr", traceMaxNormErr, ...
        "maxRelErrEE_Pct", traceMaxErrEE, ...
        "maxAbsErrAbs_PP", traceMaxErrAbs);
    grid.params = struct( ...
        "algorithm", options.Algorithm, ...
        "method", options.Method, ...
        "scale", options.Scale, ...
        "tolPct", options.TolPct, ...
        "absTolPP", options.AbsTolPP, ...
        "secondaryTolPct", options.SecondaryTolPct, ...
        "signalFloorFraction", options.SignalFloorFraction, ...
        "floorValue", options.FloorValue, ...
        "lambdaLaserNm", lamL, ...
        "includeLaserAnchor", options.IncludeLaserAnchor, ...
        "evalRangeCm1", [shMin, shMax], ...
        "minStepCm1", options.MinStepCm1, ...
        "maxGapCm1", options.MaxGapCm1, ...
        "maxKnots", options.MaxKnots, ...
        "equidistributeIters", options.EquidistributeIters, ...
        "enablePruning", options.EnablePruning, ...
        "includeRayleighAnchor", options.IncludeRayleighAnchor, ...
        "lockPeakAnchors", options.LockPeakAnchors, ...
        "stepHalvingWindow", options.StepHalvingWindow, ...
        "roundDigits", options.RoundDigits);
end

%% ========================================================================
%  Algorithm 1: Curvature-Seeded de Boor Empirical Error Equidistribution
%  ========================================================================

function [bestKn, traceKnots, traceMaxNormErr, traceMaxErrEE, traceMaxErrAbs] = ...
        solveEquidistribute(shiftStokes, eeWork, anchorIdx, ctx, options, span)

    nS = numel(shiftStokes);
    switch ctx.method
        case "spline"
            pOrd = 4.0;
        case "makima"
            pOrd = 3.5;
        case "pchip"
            pOrd = 3.0;
        otherwise % "linear"
            pOrd = 2.0;
    end

    % Smooth curvature initial monitor density (catches narrow Fano cliffs on iter 1)
    winLen = min(15, max(3, floor(nS / 20)));
    d2 = [0; abs(diff(eeWork, 2)); 0];
    d2s = movmean(d2, winLen);
    maxD2 = max(d2s);
    if maxD2 > 0
        initW = (d2s / maxD2) .^ 0.35 + 0.08;
    else
        initW = ones(nS, 1);
    end
    initArea = trapz(shiftStokes, initW);
    initWNorm = initW / max(initArea, eps);

    interiorAnchors = anchorIdx(anchorIdx > 1 & anchorIdx < nS);
    stepMedian = max(median(diff(shiftStokes)), eps);
    minIdxStepBase = max(1, round(options.MinStepCm1 / stepMedian));

    % Feasible search bracket [lo, hi] for Stokes knot count M
    lo = max(4, numel(anchorIdx));
    if isfinite(options.MaxGapCm1) && span > 0
        lo = max(lo, ceil(span / options.MaxGapCm1) + 1);
    end
    hi = min(options.MaxKnots, nS);
    if lo > hi
        hi = lo;
    end

    bestM  = hi;
    bestKn = [];
    bestFound = false;

    maxTrace = ceil(log2(max(hi - lo + 2, 2))) + 4;
    traceKnots      = zeros(maxTrace, 1);
    traceMaxNormErr = zeros(maxTrace, 1);
    traceMaxErrEE   = zeros(maxTrace, 1);
    traceMaxErrAbs  = zeros(maxTrace, 1);
    nTrace = 0;

    while lo <= hi
        mid = floor((lo + hi) / 2);
        [knTrial, mxErr, mxEE, mxAbs, gapOk] = runEquidistributeForM( ...
            mid, shiftStokes, initWNorm, interiorAnchors, ctx, options, span, pOrd, minIdxStepBase);

        nTrace = nTrace + 1;
        if nTrace > numel(traceKnots)
            traceKnots(end+1, 1)      = mid;
            traceMaxNormErr(end+1, 1) = mxErr;
            traceMaxErrEE(end+1, 1)   = mxEE;
            traceMaxErrAbs(end+1, 1)  = mxAbs;
        else
            traceKnots(nTrace)      = mid;
            traceMaxNormErr(nTrace) = mxErr;
            traceMaxErrEE(nTrace)   = mxEE;
            traceMaxErrAbs(nTrace)  = mxAbs;
        end

        if mxErr <= 1.0 && gapOk
            bestM     = mid;
            bestKn    = knTrial;
            bestFound = true;
            hi        = mid - 1;
        else
            lo        = mid + 1;
        end
    end

    % If binary search did not converge within MaxKnots, run one pass at upper bound
    if ~bestFound
        [bestKn, mxErr, mxEE, mxAbs, ~] = runEquidistributeForM( ...
            bestM, shiftStokes, initWNorm, interiorAnchors, ctx, options, span, pOrd, minIdxStepBase);
        nTrace = nTrace + 1;
        traceKnots(nTrace)      = bestM;
        traceMaxNormErr(nTrace) = mxErr;
        traceMaxErrEE(nTrace)   = mxEE;
        traceMaxErrAbs(nTrace)  = mxAbs;
    end

    traceKnots      = traceKnots(1:nTrace);
    traceMaxNormErr = traceMaxNormErr(1:nTrace);
    traceMaxErrEE   = traceMaxErrEE(1:nTrace);
    traceMaxErrAbs  = traceMaxErrAbs(1:nTrace);

    % Sort convergence trace ascending by nKnots for clean diagnostics
    [traceKnots, tOrd] = sort(traceKnots);
    traceMaxNormErr = traceMaxNormErr(tOrd);
    traceMaxErrEE   = traceMaxErrEE(tOrd);
    traceMaxErrAbs  = traceMaxErrAbs(tOrd);
end

function [curBestKn, curBestErr, curBestEE, curBestAbs, curBestGapOk] = runEquidistributeForM( ...
        mid, shiftStokes, initWNorm, interiorAnchors, ctx, options, span, pOrd, minIdxStepBase)

    nS = numel(shiftStokes);
    qT = linspace(0, 1, mid)';
    dx = diff(shiftStokes);

    % Adapt minIdxStep down to 1 only if mid knots cannot physically fit with MinStepCm1
    if (mid - 1) * minIdxStepBase > (nS - 1)
        minIdxStep = max(1, floor((nS - 1) / max(mid - 1, 1)));
    else
        minIdxStep = minIdxStepBase;
    end

    % Build initial density respecting optional water-filling MaxGapCm1 floor
    initWUse = applyMaxGapFloor(initWNorm, shiftStokes, mid, span, options.MaxGapCm1, nS);
    initCdf  = normalizedCdf(initWUse, dx);
    kn = sampleQuantileKnots(initCdf, qT, nS);
    kn = enforceKnotsAndAnchors(kn, interiorAnchors, nS, minIdxStep);

    curBestKn    = kn;
    curBestErr   = Inf;
    curBestEE    = Inf;
    curBestAbs   = Inf;
    curBestGapOk = false;

    for it = 1:options.EquidistributeIters
        [normErr, errEE, errAbs] = evaluateKnotError(kn, ctx);
        mxE   = max(normErr);
        mxEE  = max(errEE);
        mxAbs = max(errAbs);
        gapOk = ~isfinite(options.MaxGapCm1) || (max(diff(shiftStokes(kn))) <= options.MaxGapCm1 + 1e-9);

        % Prefer gap-feasible iterates strictly over infeasible iterates
        isBetter = (gapOk && ~curBestGapOk) || ...
                   (gapOk == curBestGapOk && mxE < curBestErr);
        if isBetter
            curBestKn    = kn;
            curBestErr   = mxE;
            curBestEE    = mxEE;
            curBestAbs   = mxAbs;
            curBestGapOk = gapOk;
        end
        if mxE <= 1.0 && gapOk
            break;
        end

        % Build empirical interval error density: w_j = (E_j + eps)^(1/p) / h_j
        wDens = zeros(nS, 1);
        for j = 1:(mid - 1)
            a = kn(j);
            b = kn(j + 1);
            Ej = max(normErr(a:b));
            hj = max(shiftStokes(b) - shiftStokes(a), eps);
            val = ((Ej + 1e-4) ^ (1 / pOrd)) / hj;
            wDens(a:b) = max(wDens(a:b), val);
        end
        areaW = trapz(shiftStokes, wDens);
        if ~(isfinite(areaW) && areaW > 0)
            break;
        end
        wNorm = wDens / areaW;
        wUse  = applyMaxGapFloor(wNorm, shiftStokes, mid, span, options.MaxGapCm1, nS);
        cdf   = normalizedCdf(wUse, dx);

        if it <= 10
            damp = 0.80;
        elseif it <= 16
            damp = 0.55;
        else
            damp = 0.35;
        end

        targetKn = sampleQuantileKnots(cdf, qT, nS);
        newKn = kn;
        newKn(2:end-1) = round(damp * targetKn(2:end-1) + (1 - damp) * kn(2:end-1));
        newKn = enforceKnotsAndAnchors(newKn, interiorAnchors, nS, minIdxStep);

        if isequal(newKn, kn)
            break;
        end
        kn = newKn;
    end
end

function wUse = applyMaxGapFloor(wNorm, shiftStokes, mid, span, maxGapCm1, nS)
    if ~isfinite(maxGapCm1) || span <= 0
        wUse = wNorm;
        return;
    end
    gEff = 0.97 * maxGapCm1;
    if (mid - 1) * gEff > span
        c = 1.0 / ((mid - 1) * gEff);
        for kf = 1:6
            wTot = trapz(shiftStokes, max(wNorm, c));
            c = wTot / ((mid - 1) * gEff);
        end
        wUse = max(wNorm, c);
    else
        % Very tight M = ceil(span / maxGapCm1) + 1: uniform density guarantees h_j <= maxGapCm1
        wUse = ones(nS, 1);
    end
end

function cdf = normalizedCdf(w, dx)
    seg = 0.5 * (w(1:end-1) + w(2:end)) .* dx;
    cdf = [0; cumsum(seg)];
    total = cdf(end);
    if total > 0
        cdf = cdf / total;
    else
        cdf = linspace(0, 1, numel(w))';
    end
end

function kn = sampleQuantileKnots(cdf, qT, nS)
    mid = numel(qT);
    kn = zeros(mid, 1);
    kn(1) = 1;
    kn(end) = nS;
    for j = 2:(mid - 1)
        pos = find(cdf >= qT(j), 1, "first");
        if isempty(pos)
            pos = nS;
        end
        kn(j) = pos;
    end
end

function kn = enforceKnotsAndAnchors(kn, interiorAnchors, nS, minIdxStep)
    mid = numel(kn);
    kn = kn(:);
    kn(1) = 1;
    kn(end) = nS;

    if mid <= 2
        return;
    end

    % Clamp interior knots with minimal spacing
    for j = 2:(mid - 1)
        kn(j) = max(kn(j), kn(j - 1) + minIdxStep);
    end
    for j = (mid - 1):-1:2
        kn(j) = min(kn(j), kn(j + 1) - minIdxStep);
    end

    if isempty(interiorAnchors)
        return;
    end

    % Pin each interior anchor to the closest available interior knot slot
    interiorAnchors = unique(interiorAnchors(:), "sorted");
    nAnc = numel(interiorAnchors);
    nInt = mid - 2;
    if nAnc > nInt
        interiorAnchors = interiorAnchors(1:nInt);
        nAnc = nInt;
    end

    pinPos = zeros(nAnc, 1);
    minSlot = 2;
    for ia = 1:nAnc
        maxSlot = (mid - 1) - (nAnc - ia);
        [~, relIdx] = min(abs(kn(minSlot:maxSlot) - interiorAnchors(ia)));
        slot = minSlot + relIdx - 1;
        kn(slot) = interiorAnchors(ia);
        pinPos(ia) = slot;
        minSlot = slot + 1;
    end

    % Enforce monotonicity & spacing inside every segment between pinned positions
    allPins = [1; pinPos; mid];
    for s = 1:(numel(allPins) - 1)
        pL = allPins(s);
        pR = allPins(s + 1);
        nSeg = pR - pL;
        if nSeg <= 1
            continue;
        end
        idxSpan = kn(pR) - kn(pL);
        segStep = min(minIdxStep, max(1, floor(idxSpan / nSeg)));
        for j = (pL + 1):(pR - 1)
            kn(j) = max(kn(j), kn(j - 1) + segStep);
        end
        for j = (pR - 1):-1:(pL + 1)
            kn(j) = min(kn(j), kn(j + 1) - segStep);
        end
    end
end

%% ========================================================================
%  Algorithm 2: Legacy Two-Phase Greedy Insertion + Backward Pruning
%  ========================================================================

function [knotIdx, nGapSeeds, nInserted, nPruned, traceKnots, traceMaxNormErr, traceMaxErrEE, traceMaxErrAbs] = ...
        solveGreedyPrune(shiftStokes, anchorIdx, ctx, options)

    % Pre-populate even gap seeds solely where an anchor interval exceeds MaxGapCm1
    knotIdx = anchorIdx(:);
    nInitialAnchors = numel(knotIdx);
    if isfinite(options.MaxGapCm1)
        extraIdx = double.empty(0, 1);
        for ig = 1:(numel(knotIdx) - 1)
            aShift = shiftStokes(knotIdx(ig));
            bShift = shiftStokes(knotIdx(ig + 1));
            gapLen = bShift - aShift;
            if gapLen > options.MaxGapCm1 + 1e-9
                nSeg = ceil(gapLen / options.MaxGapCm1);
                seedShifts = linspace(aShift, bShift, nSeg + 1);
                seedShifts = seedShifts(2:end-1);
                for s = seedShifts
                    si = nearestGridIndex(shiftStokes, s);
                    if si > knotIdx(ig) && si < knotIdx(ig + 1)
                        extraIdx(end+1, 1) = si; %#ok<AGROW>
                    end
                end
            end
        end
        if ~isempty(extraIdx)
            knotIdx = unique([knotIdx; extraIdx], "sorted");
        end
    end
    nGapSeeds = numel(knotIdx) - nInitialAnchors;

    traceKnots = zeros(options.MaxIterations + 1, 1);
    traceMaxNormErr = zeros(options.MaxIterations + 1, 1);
    traceMaxErrEE = zeros(options.MaxIterations + 1, 1);
    traceMaxErrAbs = zeros(options.MaxIterations + 1, 1);
    nTrace = 0;
    nInserted = 0;

    for iter = 1:options.MaxIterations
        [normErr, errEE, errAbs] = evaluateKnotError(knotIdx, ctx);
        maxNormAll = max(normErr);
        nTrace = nTrace + 1;
        traceKnots(nTrace)      = numel(knotIdx);
        traceMaxNormErr(nTrace) = maxNormAll;
        traceMaxErrEE(nTrace)   = max(errEE);
        traceMaxErrAbs(nTrace)  = max(errAbs);

        if maxNormAll <= 1.0
            break;
        end

        candErr = normErr;
        if options.MinStepCm1 > 0
            knotShifts = shiftStokes(knotIdx);
            tooClose = min(abs(shiftStokes - knotShifts'), [], 2) < options.MinStepCm1;
            candErr(tooClose) = 0;
        else
            candErr(knotIdx) = 0;
        end

        [bestCandErr, bestIdx] = max(candErr);
        if bestCandErr <= 1.0 || ismember(bestIdx, knotIdx)
            break;
        end

        knotIdx = sort([knotIdx; bestIdx]);
        nInserted = nInserted + 1;
    end

    traceKnots      = traceKnots(1:nTrace);
    traceMaxNormErr = traceMaxNormErr(1:nTrace);
    traceMaxErrEE   = traceMaxErrEE(1:nTrace);
    traceMaxErrAbs  = traceMaxErrAbs(1:nTrace);

    nPruned = 0;
    if options.EnablePruning && numel(knotIdx) > numel(anchorIdx)
        isAnchor = ismember(knotIdx, anchorIdx);
        changed = true;
        while changed
            changed = false;
            bestDropPos = 0;
            bestDropErr = Inf;
            nK = numel(knotIdx);

            for p = 1:nK
                if isAnchor(p)
                    continue;
                end
                candIdx = knotIdx([1:p-1, p+1:end]);
                if isfinite(options.MaxGapCm1)
                    if any(diff(shiftStokes(candIdx)) > options.MaxGapCm1 + 1e-9)
                        continue;
                    end
                end
                candMaxErr = evaluateKnotMaxErrorLocal(knotIdx, p, candIdx, ctx);
                if candMaxErr <= 1.0 && candMaxErr < bestDropErr
                    bestDropErr = candMaxErr;
                    bestDropPos = p;
                end
            end

            if bestDropPos > 0
                knotIdx(bestDropPos) = [];
                isAnchor(bestDropPos) = [];
                nPruned = nPruned + 1;
                changed = true;
            end
        end
    end
end

%% ========================================================================
%  Shared Error Evaluation & Geometry Helpers
%  ========================================================================

function [normErr, errEE, errAbs, interpEE, interpAbs] = evaluateKnotError(knotIdx, ctx)
    xK = ctx.shiftFine(knotIdx);
    xQ = ctx.shiftFine;

    yK = ctx.eeWork(knotIdx);
    yh = interp1(xK, yK, xQ, char(ctx.method));
    if ctx.useLog
        interpEE = 10 .^ yh;
    else
        interpEE = max(yh, 0);
    end
    errEE = abs(interpEE - ctx.eePos) ./ max(ctx.eePos, ctx.eeFloor) * 100;
    normErr = errEE / ctx.tolPct;

    errAbs = zeros(size(xQ));
    interpAbs = [];
    if ctx.hasAbs
        aK = ctx.absCurve(knotIdx);
        interpAbs = interp1(xK, aK, xQ, char(ctx.method));
        errAbs = abs(interpAbs - ctx.absCurve);
        normErr = max(normErr, errAbs / ctx.absTolPP);
    end

    if ctx.useSec
        for c = 1:numel(ctx.secWork)
            sK = ctx.secWork{c}(knotIdx);
            sh = interp1(xK, sK, xQ, char(ctx.method));
            if ctx.useLog
                sLin = 10 .^ sh;
            else
                sLin = max(sh, 0);
            end
            eSec = abs(sLin - ctx.secPos{c}) ./ max(ctx.secPos{c}, ctx.secFloor(c)) * 100;
            normErr = max(normErr, eSec / ctx.secTolPct);
        end
    end
end

function maxNormErr = evaluateKnotMaxErrorLocal(oldKnotIdx, dropPos, candIdx, ctx)
    % Cubic spline has global support, so evaluate the full curve whenever method == "spline".
    nK = numel(oldKnotIdx);
    if nK <= 8 || ctx.method == "linear" || ctx.method == "spline"
        [normErr, ~, ~] = evaluateKnotError(candIdx, ctx);
        maxNormErr = max(normErr);
        return;
    end
    % Local fast check: makima/pchip only change within +-3 intervals of the dropped knot
    loK = max(1, dropPos - 3);
    hiK = min(nK, dropPos + 3);
    iLo = oldKnotIdx(loK);
    iHi = oldKnotIdx(hiK);

    subMask = (candIdx >= iLo) & (candIdx <= iHi);
    kPositions = find(subMask);
    if isempty(kPositions)
        [normErr, ~, ~] = evaluateKnotError(candIdx, ctx);
        maxNormErr = max(normErr);
        return;
    end
    kStart = max(1, kPositions(1) - 1);
    kEnd   = min(numel(candIdx), kPositions(end) + 1);
    subIdx = candIdx(kStart:kEnd);
    xSubK  = ctx.shiftFine(subIdx);
    qRange = iLo:iHi;
    xQ     = ctx.shiftFine(qRange);

    yh = interp1(xSubK, ctx.eeWork(subIdx), xQ, char(ctx.method));
    if ctx.useLog
        linH = 10 .^ yh;
    else
        linH = max(yh, 0);
    end
    localErr = abs(linH - ctx.eePos(qRange)) ./ max(ctx.eePos(qRange), ctx.eeFloor) * 100 / ctx.tolPct;
    maxNormErr = max(localErr);
    if maxNormErr > 1.0
        return;
    end

    if ctx.hasAbs
        ah = interp1(xSubK, ctx.absCurve(subIdx), xQ, char(ctx.method));
        eAbs = abs(ah - ctx.absCurve(qRange)) / ctx.absTolPP;
        maxNormErr = max(maxNormErr, max(eAbs));
        if maxNormErr > 1.0
            return;
        end
    end

    if ctx.useSec
        for c = 1:numel(ctx.secWork)
            sh = interp1(xSubK, ctx.secWork{c}(subIdx), xQ, char(ctx.method));
            if ctx.useLog
                sLin = 10 .^ sh;
            else
                sLin = max(sh, 0);
            end
            eSec = abs(sLin - ctx.secPos{c}(qRange)) ./ max(ctx.secPos{c}(qRange), ctx.secFloor(c)) * 100 / ctx.secTolPct;
            maxNormErr = max(maxNormErr, max(eSec));
            if maxNormErr > 1.0
                return;
            end
        end
    end

    if dropPos <= 4 || dropPos >= nK - 3
        [normErrFull, ~, ~] = evaluateKnotError(candIdx, ctx);
        maxNormErr = max(normErrFull);
    end
end

function idx = nearestGridIndex(x, target)
    [~, idx] = min(abs(x - target));
end

function idx = findLocalExtrema(y, minProm, findPeaks)
    if findPeaks
        sig = y;
    else
        sig = -y;
    end
    idx = double.empty(0, 1);
    n = numel(sig);
    if n < 3
        return;
    end
    if exist("islocalmax", "file") == 2
        mask = islocalmax(sig, "MinProminence", minProm);
        idx = find(mask);
    else
        for i = 2:(n - 1)
            if sig(i) > sig(i - 1) && sig(i) >= sig(i + 1)
                leftMin  = min(sig(1:i));
                rightMin = min(sig(i:end));
                if sig(i) - max(leftMin, rightMin) >= minProm
                    idx(end+1, 1) = i; %#ok<AGROW>
                end
            end
        end
    end
end
