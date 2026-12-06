function res = computeTwoFreqEFFromFields(E, lambdaNm, options)
%COMPUTETWOFREQEFFROMFIELDS Evaluate two-frequency SERS EF and spatial EE from phasor fields.
%
%   res = computeTwoFreqEFFromFields(E, lambdaNm, Name=Value) computes the
%   pointwise two-frequency Lorentz-reciprocity Enhancement Factor
%   EF(r; omega_L, omega_R) and single-wavelength EF^L(r) from exported
%   complex Cartesian electric-field phasors E [N_nodes x 3 x N_wl].
%
%   When mesh coordinates and simplex connectivity (Coords, Elements) are
%   provided, it also evaluates exact simplex measures (tetrahedron volumes
%   or triangle areas), domain-averaged <EF>_D, and unit-cell Enhancement
%   Efficacy EE_D = kappa_D * <EF>_D (matching Paper Eqs. 5-13).
%
%   Inputs:
%       E        - Complex electric field array [N_nodes x 3 x N_wl] (V/m)
%       lambdaNm - Wavelength vector [1 x N_wl] (nm)
%
%   Name-Value Options:
%       LambdaLaserNm    - Laser wavelength in nm (default: 785.0)
%       LaserIndex       - Explicit index into lambdaNm (overrides LambdaLaserNm if > 0)
%       IncidentFieldL   - Incident amplitude |E_{0,L}| in V/m (default: 1.0)
%       IncidentFieldR   - Incident amplitude |E_{0,R}| in V/m (default: 1.0)
%       CouplingMode     - "unconjugated" (default, Paper Eq. 5 / COMSOL withsol) |
%                          "conjugated" | "isotropic_magnitude" | "three_invariants"
%       InvariantWeights - [c1, c2, c3] weights for "three_invariants" mode (default: [1, 0, 0])
%       Coords           - [3 x N_nodes] node coordinates (optional, for integration)
%       Elements         - [4 x N_tet] or [3 x N_tri] 1-based vertex indices (optional)
%       ElementDim       - 3 (volume) or 2 (surface); auto-inferred from size(Elements,1) if 0
%       PeriodNm         - Unit-cell pitch P in nm (optional, for kappa_D and EE_D)
%       RadiusNm         - Nanoparticle radius r in nm (optional, for analytic kappa_D)
%       HSupNm           - Total superstrate height h_sup in nm (default: 3000; H_cell = h_sup/2)
%       KappaOverride    - Explicit scalar kappa_D override if already known (optional)
%       ReturnNodeEF     - Return full [N_nodes x N_wl] EF matrix (default: true)
%
%   Outputs (struct res):
%       lambda_nm        - [1 x N_wl] wavelength axis (nm)
%       raman_shift_cm1  - [1 x N_wl] Raman shift relative to laser (cm^-1)
%       laser_index      - Matched index iL in lambda_nm
%       lambda_laser_nm  - Actual lambda_nm(iL)
%       coupling_mode    - Active coupling mode
%       EF_twofreq       - [N_nodes x N_wl] pointwise two-frequency EF (when ReturnNodeEF=true)
%       EF_laser         - [N_nodes x 1] single-wavelength ||E_L||^4 / |E0_L|^4
%       EF_max           - [1 x N_wl] spatial peak max_r EF(r; lambda_L, lambda_R)
%       EF_max_laser     - Scalar max_r EF^L(r)
%       EF_mean          - [1 x N_wl] simplex-weighted <EF>_D (if Coords & Elements given)
%       EE               - [1 x N_wl] unit-cell Enhancement Efficacy (if PeriodNm given)
%       EE_laser         - Scalar EE_D^L at iL (if PeriodNm given)
%       kappa            - Geometric loading factor kappa_D
%       accessible_measure - Total mesh volume V_acc or surface area A_acc
%
%   See also: ComsolH5Archive, exportComsolToH5

    arguments
        E (:,3,:)
        lambdaNm (1,:) double
        options.LambdaLaserNm (1,1) double {mustBePositive} = 785.0
        options.LaserIndex (1,1) double {mustBeNonnegative, mustBeInteger} = 0
        options.IncidentFieldL (1,1) double {mustBePositive} = 1.0
        options.IncidentFieldR (1,:) double {mustBePositive} = 1.0
        options.CouplingMode (1,1) string {mustBeMember(options.CouplingMode, ...
            ["unconjugated", "conjugated", "isotropic_magnitude", "three_invariants"])} = "unconjugated"
        options.InvariantWeights (1,3) double = [1, 0, 0]
        options.Coords (3,:) double = double.empty(3, 0)
        options.Elements (:,:) double = double.empty(0, 0)
        options.ElementDim (1,1) double {mustBeMember(options.ElementDim, [0, 2, 3])} = 0
        options.PeriodNm (1,1) double {mustBeNonnegative} = 0
        options.RadiusNm (1,1) double {mustBeNonnegative} = 0
        options.HSupNm (1,1) double {mustBePositive} = 3000.0
        options.KappaOverride (1,1) double = NaN
        options.ReturnNodeEF (1,1) logical = true
    end

    [nNodes, ~, nWl] = size(E);
    if numel(lambdaNm) ~= nWl
        error("computeTwoFreqEFFromFields:WavelengthMismatch", ...
            "Length of lambdaNm (%d) must match size(E, 3) (%d).", numel(lambdaNm), nWl);
    end

    if options.LaserIndex > 0
        if options.LaserIndex > nWl
            error("computeTwoFreqEFFromFields:BadLaserIndex", ...
                "LaserIndex (%d) exceeds N_wl (%d).", options.LaserIndex, nWl);
        end
        iL = options.LaserIndex;
    else
        [~, iL] = min(abs(lambdaNm - options.LambdaLaserNm));
    end
    lamL = lambdaNm(iL);
    ramanShift = (1e7 / lamL) - (1e7 ./ lambdaNm);

    if isscalar(options.IncidentFieldR)
        e0R2 = repmat(options.IncidentFieldR^2, 1, nWl);
    elseif numel(options.IncidentFieldR) == nWl
        e0R2 = reshape(options.IncidentFieldR.^2, 1, nWl);
    else
        error("computeTwoFreqEFFromFields:BadIncidentFieldR", ...
            "IncidentFieldR must be scalar or length N_wl (%d).", nWl);
    end
    normDenom = (options.IncidentFieldL^2) .* e0R2; % [1 x N_wl]

    E_L = double(E(:, :, iL)); % [N_nodes x 3]
    E_R = double(E);           % [N_nodes x 3 x N_wl]

    normL2 = sum(abs(E_L).^2, 2);                       % [N_nodes x 1]
    EF_laser = (normL2 .^ 2) ./ (options.IncidentFieldL^4);

    switch options.CouplingMode
        case "unconjugated"
            dotUnconj = reshape(sum(E_R .* E_L, 2), [nNodes, nWl]);
            EF_mat = (abs(dotUnconj) .^ 2) ./ normDenom;

        case "conjugated"
            dotConj = reshape(sum(E_R .* conj(E_L), 2), [nNodes, nWl]);
            EF_mat = (abs(dotConj) .^ 2) ./ normDenom;

        case "isotropic_magnitude"
            normR2 = reshape(sum(abs(E_R).^2, 2), [nNodes, nWl]);
            EF_mat = (normL2 .* normR2) ./ normDenom;

        case "three_invariants"
            w = options.InvariantWeights;
            dotUnconj = reshape(sum(E_R .* E_L, 2), [nNodes, nWl]);
            dotConj = reshape(sum(E_R .* conj(E_L), 2), [nNodes, nWl]);
            normR2 = reshape(sum(abs(E_R).^2, 2), [nNodes, nWl]);
            I1 = abs(dotUnconj) .^ 2;
            I2 = normL2 .* normR2;
            I3 = abs(dotConj) .^ 2;
            EF_mat = (w(1) * I1 + w(2) * I2 + w(3) * I3) ./ normDenom;
    end

    res = struct();
    res.lambda_nm = lambdaNm(:)';
    res.raman_shift_cm1 = ramanShift(:)';
    res.laser_index = iL;
    res.lambda_laser_nm = lamL;
    res.coupling_mode = options.CouplingMode;
    if options.ReturnNodeEF
        res.EF_twofreq = EF_mat;
    end
    res.EF_laser = EF_laser;
    res.EF_max = max(EF_mat, [], 1);
    res.EF_max_laser = max(EF_laser);

    % Optional exact simplex mesh integration
    if ~isempty(options.Coords) && ~isempty(options.Elements)
        edim = options.ElementDim;
        if edim == 0
            nV = size(options.Elements, 1);
            if nV == 4
                edim = 3;
            elseif nV == 3
                edim = 2;
            else
                error("computeTwoFreqEFFromFields:UnsupportedSimplex", ...
                    "Cannot infer ElementDim from %d-vertex elements; pass ElementDim=2 or 3.", nV);
            end
        end

        measures = computeSimplexMeasures(options.Coords, options.Elements, edim);
        totalMeas = sum(measures);
        elemMeanEF = computeElementVertexAverage(EF_mat, options.Elements); % [N_elem x N_wl]
        integralEF = (measures(:)' * elemMeanEF);                            % [1 x N_wl]

        res.accessible_measure = totalMeas;
        res.EF_mean = integralEF ./ max(totalMeas, realmin);

        kappa = resolveKappa(options, edim, totalMeas);
        res.kappa = kappa;
        if isfinite(kappa)
            res.EE = kappa .* res.EF_mean;
            res.EE_laser = res.EE(iL);
        else
            res.EE = nan(1, nWl);
            res.EE_laser = NaN;
        end
    else
        res.accessible_measure = NaN;
        res.EF_mean = nan(1, nWl);
        res.kappa = NaN;
        res.EE = nan(1, nWl);
        res.EE_laser = NaN;
    end
end

function measures = computeSimplexMeasures(coords, elements, edim)
    elem = double(elements);
    if min(elem, [], 'all') == 0
        elem = elem + 1;
    end
    p1 = coords(:, elem(1, :));
    p2 = coords(:, elem(2, :));
    p3 = coords(:, elem(3, :));
    e12 = p2 - p1;
    e13 = p3 - p1;

    if edim == 2
        cr = cross(e12, e13, 1);
        measures = 0.5 * vecnorm(cr, 2, 1);
    elseif edim == 3
        p4 = coords(:, elem(4, :));
        e14 = p4 - p1;
        % Signed volume = (1/6) * dot(e12, cross(e13, e14))
        det6 = sum(e12 .* cross(e13, e14, 1), 1);
        measures = abs(det6) / 6.0;
    else
        error("computeTwoFreqEFFromFields:BadEdim", "Unsupported edim=%d.", edim);
    end
end

function elemMean = computeElementVertexAverage(nodeVals, elements)
    elem = double(elements);
    if min(elem, [], 'all') == 0
        elem = elem + 1;
    end
    [nVert, nElem] = size(elem);
    nWl = size(nodeVals, 2);
    elemMean = zeros(nElem, nWl);
    for v = 1:nVert
        elemMean = elemMean + nodeVals(elem(v, :), :);
    end
    elemMean = elemMean / nVert;
end

function kappa = resolveKappa(options, edim, totalMeas)
    if isfinite(options.KappaOverride)
        kappa = options.KappaOverride;
        return;
    end
    if options.PeriodNm <= 0
        kappa = NaN;
        return;
    end

    P = options.PeriodNm;
    A_cell = (sqrt(3) / 2.0) * (P ^ 2);
    H_cell = options.HSupNm / 2.0;

    if edim == 2
        if options.RadiusNm > 0
            kappa = 1.0 + (2.0 * pi / sqrt(3)) * ((2.0 * options.RadiusNm / P) ^ 2);
        else
            kappa = totalMeas / A_cell;
        end
    elseif edim == 3
        V_cell = H_cell * A_cell;
        if options.RadiusNm > 0
            r = options.RadiusNm;
            kappa = (V_cell - (4.0 / 3.0) * pi * (r ^ 3)) / V_cell;
        else
            kappa = totalMeas / V_cell;
        end
    else
        kappa = NaN;
    end
end
