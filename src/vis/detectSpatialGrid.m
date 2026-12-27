function [isGrid, xU, yU, linIdx, detectedFrame] = detectSpatialGrid(p, r, options)
%detectSpatialGrid  Detect whether (period, radius) samples form a regular grid
%   in Physical (P, r) or Static Laser Frame (P/lambda_L, D/P) coordinates.
%
%   [isGrid, xU, yU, linIdx, detectedFrame] = detectSpatialGrid(p, r)
%   [...] = detectSpatialGrid(p, r, CoordFrame="auto", LambdaLaser=785)
%
%   Inputs:
%       p, r - [N x 1] period and radius values (nm)
%
%   Name-Value Arguments:
%       CoordFrame  - "auto" (default) | "PR" | "dimensionless"
%       LambdaLaser - Laser wavelength in nm for P/lambda_L (default: 785)
%       RelTol      - Relative tolerance passed to detectPRGrid (default: 1e-6)
%       MinFill     - Minimum lattice fill fraction (default: 0.25)
%
%   Outputs:
%       isGrid        - Logical scalar
%       xU            - Unique x-axis coordinates (P in nm, or P/lambda_L)
%       yU            - Unique y-axis coordinates (r in nm, or D/P)
%       linIdx        - Linear indices into [numel(yU) x numel(xU)] grid
%       detectedFrame - "PR" | "dimensionless" | "scattered"
%
%   See also: detectPRGrid, reshapeSoAToVolume, plotScatteredMap2D

    arguments
        p (:,1) double
        r (:,1) double
        options.CoordFrame (1,1) string {mustBeMember(options.CoordFrame, ["auto", "PR", "dimensionless"])} = "auto"
        options.LambdaLaser (1,1) double {mustBePositive} = 785
        options.RelTol (1,1) double {mustBePositive} = 1e-6
        options.MinFill (1,1) double {mustBeBetween(options.MinFill, 0, 1)} = 0.25
    end

    isGrid = false;
    xU = zeros(1, 0);
    yU = zeros(1, 0);
    linIdx = [];
    detectedFrame = "scattered";

    if numel(p) ~= numel(r) || isempty(p) || any(~isfinite(p)) || any(~isfinite(r))
        return;
    end

    if options.CoordFrame == "PR" || options.CoordFrame == "auto"
        [okPR, px, ry, idxPR] = detectPRGrid(p, r, ...
            RelTol=options.RelTol, MinFill=options.MinFill);
        if okPR
            isGrid = true;
            xU = px;
            yU = ry;
            linIdx = idxPR;
            detectedFrame = "PR";
            return;
        end
        if options.CoordFrame == "PR"
            return;
        end
    end

    if options.CoordFrame == "dimensionless" || options.CoordFrame == "auto"
        if any(p <= 0)
            return;
        end
        u = p ./ options.LambdaLaser;
        phi = 2 .* r ./ p;
        [okDim, ux, phiy, idxDim] = detectPRGrid(u, phi, ...
            RelTol=options.RelTol, MinFill=options.MinFill);
        if okDim
            isGrid = true;
            xU = ux;
            yU = phiy;
            linIdx = idxDim;
            detectedFrame = "dimensionless";
        end
    end
end
