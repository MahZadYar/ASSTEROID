function basinIds = assignSeedsToBasins(basinMap, P_nm, R_nm)
%assignSeedsToBasins  Look up the watershed basin that contains each seed.
%
%   basinIds = assignSeedsToBasins(basinMap, P_nm, R_nm)
%
%   Each (P, R) point is snapped to the nearest grid cell of the basin map
%   and the territory label of that cell is returned. Points outside the
%   grid extent (beyond half a grid step) or on masked cells return 0.
%
%   Inputs:
%       basinMap  Struct from detect_watershed_basins (fields labels,
%                 pAxis_nm, rAxis_nm).
%       P_nm      Period coordinates in nm (vector).
%       R_nm      Radius coordinates in nm (same size as P_nm).
%
%   Output:
%       basinIds  Column vector of basin labels (0 = no basin).
%
%   See also: detect_watershed_basins

    P_nm = double(P_nm(:));
    R_nm = double(R_nm(:));
    basinIds = zeros(numel(P_nm), 1);
    if isempty(P_nm) || ~isstruct(basinMap) || ~isfield(basinMap, "labels") ...
            || isempty(basinMap.labels)
        return;
    end

    labels = basinMap.labels;
    isDim = isfield(basinMap, "coordFrame") && string(basinMap.coordFrame) == "dimensionless" ...
        && isfield(basinMap, "uAxis") && isfield(basinMap, "phiAxis");

    if isDim
        lamL = 785;
        if isfield(basinMap, "lambdaLaser") && isfinite(basinMap.lambdaLaser) && basinMap.lambdaLaser > 0
            lamL = double(basinMap.lambdaLaser);
        end
        xAxis = double(basinMap.uAxis(:));
        yAxis = double(basinMap.phiAxis(:));
        xQuery = P_nm ./ lamL;
        yQuery = 2 .* R_nm ./ P_nm;
    else
        xAxis = double(basinMap.pAxis_nm(:));
        yAxis = double(basinMap.rAxis_nm(:));
        xQuery = P_nm;
        yQuery = R_nm;
    end

    xTol = localHalfStep(xAxis);
    yTol = localHalfStep(yAxis);

    for i = 1:numel(P_nm)
        if ~isfinite(xQuery(i)) || ~isfinite(yQuery(i)) || (isDim && P_nm(i) <= 0)
            continue;
        end
        [dx, ip] = min(abs(xAxis - xQuery(i)));
        [dy, ir] = min(abs(yAxis - yQuery(i)));
        if dx > xTol || dy > yTol
            continue;
        end
        basinIds(i) = double(labels(ir, ip));
    end
end

function h = localHalfStep(ax)
    if numel(ax) > 1
        h = 0.5 * max(abs(diff(ax))) + 1e-9;
    else
        h = Inf;
    end
end
