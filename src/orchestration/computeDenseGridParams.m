function gridParams = computeDenseGridParams(options)
    % computeDenseGridParams  Compute dense (p, r, lambda) grid sample vectors.
    %
    %   gridParams = computeDenseGridParams(Name=Value) computes uniformly-spaced
    %   sample vectors for period, radius, and wavelength from physical parameters.
    %   Wavelength limits are derived from Stokes shift bounds relative to the laser
    %   wavelength using the standard relation:
    %       lambda_R = lambda_L / (1 - lambda_L * DeltaNu * 1e-7)
    %
    %   This function centralises grid computation that was previously duplicated
    %   across run_locate_maxima, run_prediction_vis, and run_prediction_vis_app.
    %
    %   Name-Value Arguments:
    %       LambdaLaser          (1,1) double — Laser wavelength in nm (default: 785)
    %       PLimits              (1,2) double — [min, max] period bounds in nm
    %       RLimits              (1,2) double — [min, max] radius bounds in nm
    %       StokesShiftLimits    (1,2) double — [min, max] Stokes shift in cm^-1
    %       Resolution           (1,1) double — Spatial resolution in nm (default: 0.75)
    %       StokesShiftResolution (1,1) double — Spectral resolution in cm^-1 (default: 2)
    %       OutputUnit           (1,1) string — "nm" or "um" for output vectors
    %
    %   Output:
    %       gridParams — struct with fields:
    %           pSamples          [1 × Np] period sample vector (in OutputUnit)
    %           rSamples          [1 × Nr] radius sample vector (in OutputUnit)
    %           lambdaSamples     [1 × Nl] wavelength sample vector (in OutputUnit)
    %           lambdaLimits      [1 × 2]  wavelength bounds in nm
    %           stokesShiftSamples [1 × Ns] Stokes shift samples in cm^-1
    %           lambdaLaser       (1,1) laser wavelength in nm
    %           resolution        (1,1) spatial resolution in nm
    %           stokesShiftResolution (1,1) spectral resolution in cm^-1
    %           pLimits           (1,2) period bounds in nm
    %           rLimits           (1,2) radius bounds in nm
    %           stokesShiftLimits (1,2) Stokes shift bounds in cm^-1
    %
    %   Example:
    %       gp = computeDenseGridParams(LambdaLaser=785, PLimits=[750,950], ...
    %           RLimits=[50,450], StokesShiftLimits=[100,4200], Resolution=0.75);
    %       % gp.pSamples in µm, gp.lambdaSamples in µm
    %
    %   See also: predict_dense_spectrum, runLocalizationWorkflow

    arguments
        options.LambdaLaser (1,1) double {mustBePositive} = 785
        options.PLimits (1,2) double {mustBePositive} = [750, 950]
        options.RLimits (1,2) double {mustBePositive} = [50, 700]
        options.StokesShiftLimits (1,2) double = [100, 4200]
        options.Resolution (1,1) double {mustBePositive} = 0.75
        options.StokesShiftResolution (1,1) double {mustBePositive} = 2
        options.OutputUnit (1,1) string {mustBeMember(options.OutputUnit, ["nm", "um"])} = "um"
        options.CoordFrame (1,1) string {mustBeMember(options.CoordFrame, ["PR", "dimensionless"])} = "PR"
        options.PLamLimits (1,2) double {mustBePositive} = [0.7, 1.8]
        options.DPLimits (1,2) double {mustBePositive} = [0.1, 0.98]
        options.NumPLam (1,1) double {mustBePositive, mustBeInteger} = 800
        options.NumDP (1,1) double {mustBePositive, mustBeInteger} = 500
        options.SpectralGridMode (1,1) string {mustBeMember(options.SpectralGridMode, ["shift", "lambda"])} = "shift"
        options.LambdaLimits (1,2) double {mustBePositive} = [785, 1213.8]
        options.NumLambda (1,1) double {mustBePositive, mustBeInteger} = 800
    end

    lambdaLaser = options.LambdaLaser;
    pLimits = sort(options.PLimits);
    rLimits = sort(options.RLimits);
    stokesLimits = sort(options.StokesShiftLimits);
    res = options.Resolution;
    stokesRes = options.StokesShiftResolution;

    if options.SpectralGridMode == "lambda"
        lambdaLimits_nm = sort(options.LambdaLimits);
        if lambdaLimits_nm(1) >= lambdaLimits_nm(2)
            error("computeDenseGridParams:InvalidLambdaLimits", ...
                "Lambda max (%.2f nm) must exceed min (%.2f nm).", lambdaLimits_nm(2), lambdaLimits_nm(1));
        end
        lambdaSamples_nm = linspace(lambdaLimits_nm(1), lambdaLimits_nm(2), options.NumLambda);
        stokesShiftSamples = (1 / lambdaLaser - 1 ./ lambdaSamples_nm) * 1e7;
        stokesLimits = [min(stokesShiftSamples), max(stokesShiftSamples)];
    else
        % Compute wavelength limits from Stokes shift bounds
        % lambda_R = lambda_L / (1 - lambda_L * DeltaNu * 1e-7)
        lambdaLimits_nm = lambdaLaser ./ (1 - lambdaLaser * stokesLimits * 1e-7);

        % Stokes shift sample vector
        stokesRange = stokesLimits(2) - stokesLimits(1);
        if stokesRange > 0
            numStokesSamples = round(stokesRange / stokesRes) + 1;
            stokesShiftSamples = linspace(stokesLimits(1), stokesLimits(2), numStokesSamples);
        else
            stokesShiftSamples = stokesLimits(1);
        end

        % Wavelength samples: laser line + Stokes shift samples converted to wavelengths.
        if numel(stokesShiftSamples) > 1
            lambdaSamples_nm = [lambdaLaser, lambdaLaser ./ (1 - lambdaLaser .* stokesShiftSamples * 1e-7)];
            lambdaSamples_nm = uniquetol(sort(lambdaSamples_nm), 1e-9 * max(lambdaSamples_nm));
        else
            lambdaSamples_nm = lambdaLaser;
        end
    end

    % Apply unit conversion
    switch options.OutputUnit
        case "um"
            scaleFactor = 1e-3;
        case "nm"
            scaleFactor = 1;
    end

    gridParams = struct();
    gridParams.coordFrame = options.CoordFrame;

    if options.CoordFrame == "dimensionless"
        pLamLimits = sort(options.PLamLimits);
        dpLimits = sort(options.DPLimits);
        if pLamLimits(1) >= pLamLimits(2)
            error("computeDenseGridParams:InvalidPLamLimits", ...
                "P/lambda_L max (%.4g) must exceed min (%.4g).", pLamLimits(2), pLamLimits(1));
        end
        if dpLimits(1) >= dpLimits(2) || dpLimits(2) >= 1
            error("computeDenseGridParams:InvalidDPLimits", ...
                "D/P bounds [%.4g, %.4g] must satisfy 0 < min < max < 1.", dpLimits(1), dpLimits(2));
        end
        if options.NumPLam < 2 || options.NumDP < 2
            error("computeDenseGridParams:InvalidDimCounts", ...
                "NumPLam and NumDP must each be at least 2.");
        end

        pLamSamples = linspace(pLamLimits(1), pLamLimits(2), options.NumPLam);
        dpSamples = linspace(dpLimits(1), dpLimits(2), options.NumDP);
        [Ug, Fg] = meshgrid(pLamSamples, dpSamples);
        pList_nm = Ug(:) * lambdaLaser;
        rList_nm = 0.5 * Fg(:) .* pList_nm;

        pSamples_nm = pLamSamples * lambdaLaser;
        rSamples_nm = linspace(min(rList_nm), max(rList_nm), options.NumDP);
        pLimits = [min(pList_nm), max(pList_nm)];
        rLimits = [min(rList_nm), max(rList_nm)];

        gridParams.pLamSamples = pLamSamples;
        gridParams.dpSamples = dpSamples;
        gridParams.pLamLimits = pLamLimits;
        gridParams.dpLimits = dpLimits;
        gridParams.numPLam = options.NumPLam;
        gridParams.numDP = options.NumDP;
        gridParams.pList = pList_nm(:)' * scaleFactor;
        gridParams.rList = rList_nm(:)' * scaleFactor;
    else
        % Period samples
        pRange = pLimits(2) - pLimits(1);
        numPSamples = round(pRange / res) + 1;
        pSamples_nm = linspace(pLimits(1), pLimits(2), numPSamples);

        % Radius samples
        rRange = rLimits(2) - rLimits(1);
        numRSamples = round(rRange / res) + 1;
        rSamples_nm = linspace(rLimits(1), rLimits(2), numRSamples);

        gridParams.pLamSamples = [];
        gridParams.dpSamples = [];
        gridParams.pLamLimits = [];
        gridParams.dpLimits = [];
        gridParams.numPLam = 0;
        gridParams.numDP = 0;
        gridParams.pList = [];
        gridParams.rList = [];
    end

    gridParams.pSamples = pSamples_nm * scaleFactor;
    gridParams.rSamples = rSamples_nm * scaleFactor;
    gridParams.lambdaSamples = lambdaSamples_nm * scaleFactor;
    gridParams.lambdaLimits = lambdaLimits_nm;
    gridParams.stokesShiftSamples = stokesShiftSamples;
    gridParams.lambdaLaser = lambdaLaser;
    gridParams.resolution = res;
    gridParams.stokesShiftResolution = stokesRes;
    gridParams.pLimits = pLimits;
    gridParams.rLimits = rLimits;
    gridParams.stokesShiftLimits = stokesLimits;
end
