function plotOptimizeHeatmap(results, baseMetric, metricVariant, ax, originalSeeds, refinedOptima, attemptTrajectories, showMultiStartPaths, basinMap, options)
%plotOptimizeHeatmap Plot metric heatmap with seeds, optima, and trajectories.
%   Renders a pcolor heatmap for the specified metric from localization results,
%   overlaying original seed positions (X), refined optima (filled circles with
%   annotations), and optional MultiStart iteration paths.
%
%   plotOptimizeHeatmap(results, baseMetric, metricVariant, ax, ...)
%
%   Inputs:
%       results              - Localization workflow results struct with .allData.
%       baseMetric           - Base metric name (e.g., "EF_vol").
%       metricVariant        - Variant: "avg", "laser", or "weighted"/"analyte".
%       ax                   - Target axes handle.
%       originalSeeds        - (optional) Struct array of original seeds with .P, .R.
%       refinedOptima        - (optional) Struct array of refined optima.
%       attemptTrajectories  - (optional) Struct array from extractAttemptTrajectories.
%       showMultiStartPaths  - (optional) Logical, whether to draw iteration paths.
%       basinMap             - (optional) Struct from detect_watershed_basins. Each
%                              displayed seed's basin is filled with the seed
%                              colour (25 % opacity, dashed outline).
%
%   Name-Value Arguments:
%       LogScale             - Logical, render log10(Z) colormap (default: false).

    arguments
        results struct
        baseMetric string
        metricVariant string
        ax
        originalSeeds = []
        refinedOptima = []
        attemptTrajectories = []
        showMultiStartPaths (1,1) logical = false
        basinMap = []
        options.LogScale (1,1) logical = false
    end

    if ~isfield(results, "allData") || isempty(results.allData)
        text(ax, 0.5, 0.5, "No data available", HorizontalAlignment="center");
        return;
    end

    allData = results.allData;

    % Resolve derived field name (_laser / _broad / _avg / _analyte / _<KEY>)
    parsedVar = parseMetricVariantName(metricVariant, IsVariantToken=true);
    if strlength(parsedVar.variant) > 0 && parsedVar.variantKind ~= "spectral"
        variantForField = parsedVar.variant;
    else
        variantForField = "avg";
    end
    avgFieldName = resolveDerivedMetricField(baseMetric, variantForField, allData);
    if ~isfield(allData, avgFieldName)
        text(ax, 0.5, 0.5, "Metric data not available: " + avgFieldName, HorizontalAlignment="center");
        return;
    end

    avgData = allData.(avgFieldName);

    % Reshape to 2D grid (vectorized)
    P = double(allData.period(:));
    R = double(allData.radius(:));
    validPR = isfinite(P) & isfinite(R);
    vIdx = find(validPR);
    vIdx = vIdx(vIdx <= numel(avgData));
    if isempty(vIdx)
        text(ax, 0.5, 0.5, "No valid data for metric: " + avgFieldName, HorizontalAlignment="center");
        return;
    end
    [pUniq, ~, pIdx] = uniquetol(P(vIdx), 1e-6, DataScale=1);
    [rUniq, ~, rIdx] = uniquetol(R(vIdx), 1e-6, DataScale=1);

    [pGrid, rGrid] = meshgrid(pUniq, rUniq);
    Z = NaN(size(pGrid));
    linIdx = sub2ind(size(Z), rIdx, pIdx);
    Z(linIdx) = double(avgData(vIdx));

    if ~isnumeric(Z) || all(isnan(Z(:))) || isempty(Z)
        text(ax, 0.5, 0.5, "No valid data for metric: " + avgFieldName, HorizontalAlignment="center");
        return;
    end

    pGrid = double(pGrid);
    rGrid = double(rGrid);
    Z = double(Z);

    if ~isvalid(ax) || ~isgraphics(ax, "axes")
        fprintf("[plotOptimizeHeatmap] ERROR: Invalid axes object\n");
        return;
    end

    ZPlot = Z;
    if options.LogScale
        ZPlot(ZPlot <= 0) = NaN;
        ZPlot = log10(ZPlot);
    end

    % Plot heatmap
    cla(ax);
    hSurf = pcolor(ax, pGrid, rGrid, ZPlot);
    hSurf.Tag = "OptimizeHeatmapSurface";
    shading(ax, "interp");
    cmap = loadColormap("AssteroidColormap.txt", 256);
    colormap(ax, cmap);
    cb = colorbar(ax);
    xlabel(ax, "Period (nm)");
    ylabel(ax, "Radius (nm)");
    if parsedVar.variantKind == "laser"
        baseTitle = baseMetric + " (at laser " + pubAssteroidMath("\lambda", Weight="bold") + ")";
    elseif parsedVar.variantKind == "analyte"
        if strlength(parsedVar.analyteKey) > 0
            baseTitle = baseMetric + " (" + parsedVar.analyteKey + " analyte)";
        else
            baseTitle = baseMetric + " (analyte-weighted)";
        end
    else
        baseTitle = baseMetric + " (broadband avg)";
    end
    if options.LogScale
        title(ax, baseTitle + " [log10]");
    else
        title(ax, baseTitle);
    end
    hSurf.UserData = struct( ...
        "Z_linear", Z, ...
        "logScale", options.LogScale, ...
        "baseTitle", baseTitle, ...
        "cb", cb);
    axis(ax, "tight");
    hold(ax, "on");

    % Determine seed count for color assignment using OKHSL qualitative cycle
    seedCount = 0;
    if ~isempty(originalSeeds), seedCount = max(seedCount, numel(originalSeeds)); end
    if ~isempty(refinedOptima), seedCount = max(seedCount, numel(refinedOptima)); end
    if ~isempty(attemptTrajectories)
        seedCount = max(seedCount, max(arrayfun(@(t) t.SeedIndex, attemptTrajectories)));
    end
    seedCount = max(1, seedCount);
    okhslCycle = [ ...
        72, 178, 172; ...  % C70 Teal
       201, 148,  44; ...  % D70 Gold
       153,  78, 243; ...  % B60 Purple
        93, 120, 218; ...  % A60 Blue
       107, 209, 203; ...  % C80 Bright Teal
       235, 179,  79; ...  % D80 Bright Gold
       173, 135, 237; ...  % B70 Light Purple
       128, 154, 236; ...  % A70 Light Blue
        39, 146, 141; ...  % C60 Anchor Teal
       167, 118,   0; ...  % D60 Deep Gold
       127,   0, 224; ...  % B50 Anchor Purple
        56,  74, 224] / 255; % A50 Blue
    seedColors = okhslCycle(mod(0:seedCount-1, size(okhslCycle, 1)) + 1, :);

    % Basin territories (drawn first so markers and labels stay on top)
    if ~isempty(basinMap) && isstruct(basinMap) && isfield(basinMap, "labels")
        if ~isempty(refinedOptima)
            basinSeeds = refinedOptima;
        else
            basinSeeds = originalSeeds;
        end
        try
            renderBasinTerritories(ax, basinMap, basinSeeds, seedColors);
        catch basinErr
            fprintf("[plotOptimizeHeatmap] Basin overlay warning: %s\n", basinErr.message);
        end
    end

    % Overlay original seed positions (empty O markers)
    if ~isempty(originalSeeds)
        originalSeeds = originalSeeds(:);
        for i = 1:numel(originalSeeds)
            s = originalSeeds(i);
            if isstruct(s) && isfield(s, "P") && isfield(s, "R")
                pVal = double(s.P);
                rVal = double(s.R);
                if isfinite(pVal) && isfinite(rVal)
                    sIdx = max(1, min(i, size(seedColors, 1)));
                    clr = seedColors(sIdx, :);
                    plot(ax, pVal, rVal, "o", MarkerSize=6, ...
                        MarkerFaceColor="none", MarkerEdgeColor=clr, ...
                        HandleVisibility="off");
                end
            end
        end
    end

    % Overlay refined optima (filled circles with annotations)
    if ~isempty(refinedOptima)
        refinedOptima = refinedOptima(:);
        for i = 1:numel(refinedOptima)
            s = refinedOptima(i);
            if isstruct(s) && isfield(s, "P") && isfield(s, "R")
                pVal = double(s.P);
                rVal = double(s.R);
                if isfinite(pVal) && isfinite(rVal)
                    sIdx = max(1, min(i, size(seedColors, 1)));
                    clr = seedColors(sIdx, :);
                    plot(ax, pVal, rVal, "o", MarkerSize=7, ...
                        MarkerFaceColor=clr, MarkerEdgeColor=clr, ...
                        LineWidth=1.2, HandleVisibility="off");
                end
            end
        end

        % Text annotations with detail overlay (two-pass batch avoids per-label
        % drawnow callbacks that stress textextentservice or allow re-entrant clearing)
        nOpt = numel(refinedOptima);
        textHandles = gobjects(nOpt, 1);
        for i = 1:nOpt
            s = refinedOptima(i);
            if isstruct(s) && isfield(s, "P") && isfield(s, "R")
                if isfield(s, "Tag") && strlength(s.Tag) > 0
                    tagStr = string(s.Tag);
                else
                    tagStr = sprintf("Optimum %d", i);
                end

                txtLines = ['\bf' char(tagStr) '\rm'];

                try
                    textHandles(i) = text(ax, s.P, s.R, txtLines, ...
                        Interpreter="tex", ...
                        Color="white", FontName="Fira Sans", FontSize=9, ...
                        BackgroundColor="none", EdgeColor="none", ...
                        HorizontalAlignment="center", VerticalAlignment="bottom", ...
                        Margin=3);
                catch textErr
                    fprintf("[plotOptimizeHeatmap] Annotation warning: %s\n", textErr.message);
                end
            end
        end

        validMaskT = arrayfun(@(h) ~isempty(h) && isvalid(h), textHandles);
        if any(validMaskT) && isvalid(ax)
            try
                drawnow nocallbacks;
                xRange = diff(ax.XLim);
                yRange = diff(ax.YLim);
                padX = max(0.002 * xRange, 0.5);
                padY = max(0.008 * yRange, 0.5);
                for i = find(validMaskT)'
                    t = textHandles(i);
                    if ~isvalid(t) || ~isvalid(ax)
                        continue;
                    end
                    ext = get(t, "Extent");
                    if numel(ext) == 4 && all(isfinite(ext)) && ext(3) > 0 && ext(4) > 0
                        rectPos = [ext(1) - padX, ext(2) - padY, ext(3) + 2 * padX, ext(4) + 2 * padY];
                        hRect = rectangle(ax, Position=rectPos, FaceColor=[0 0 0], EdgeColor="none");
                        hRect.FaceAlpha = 0.25;
                        try
                            uistack(hRect, "bottom");
                            uistack(t, "top");
                        catch
                        end
                    end
                end
            catch textErr
                fprintf("[plotOptimizeHeatmap] Annotation warning: %s\n", textErr.message);
            end
        end
    end

    % Overlay MultiStart attempt paths
    if showMultiStartPaths && ~isempty(attemptTrajectories)
        renderTrajectoryPaths(ax, attemptTrajectories, seedColors);
    end

    % Overlay raw data measurement points (interpolation mode)
    if isfield(allData, "rawDataPoints") && isstruct(allData.rawDataPoints)
        rawPts = allData.rawDataPoints;
        if isfield(rawPts, "P") && isfield(rawPts, "R")
            plot(ax, rawPts.P, rawPts.R, "k.", MarkerSize=4, DisplayName="Raw data points");
        end
    end

    % Custom data cursor for diagnostics (standard figure only; uifigure does not support datacursormode)
    try
        figParent = ancestor(ax, "figure");
        if ~isempty(figParent) && ~isprop(figParent, "AutoResizeChildren")
            dcm = datacursormode(figParent);
            dcm.UpdateFcn = @optimizeHeatmapDataCursorText;
        end
    catch
    end

    hold(ax, "off");
    applyAssteroidPlotStyle(ax, ApplyColors=false);
end

function renderBasinTerritories(ax, basinMap, seeds, seedColors)
%renderBasinTerritories  Fill seeded basins with the seed colour, outline the rest.
    seededIds = [];
    if ~isempty(seeds) && isstruct(seeds)
        seeds = seeds(:);
        for i = 1:numel(seeds)
            s = seeds(i);
            if ~isfield(s, "P") || ~isfield(s, "R") || ~isfinite(double(s.P)) || ~isfinite(double(s.R))
                continue;
            end
            % Position lookup, except when the point sits within one cell of
            % its stored basin (refined optima on a watershed line).
            bid = assignSeedsToBasins(basinMap, s.P, s.R);
            if isfield(s, "BasinId") && isnumeric(s.BasinId) && isscalar(s.BasinId) ...
                    && isfinite(s.BasinId) && s.BasinId > 0 && bid ~= s.BasinId ...
                    && localNearBasin(basinMap, s.P, s.R, s.BasinId)
                bid = double(s.BasinId);
            end
            if bid == 0
                continue;
            end
            [px, py] = localBasinOutline(basinMap, bid);
            if isempty(px)
                continue;
            end
            clr = seedColors(max(1, min(i, size(seedColors, 1))), :);
            patch(ax, px, py, clr, FaceAlpha=0.25, EdgeColor=clr, LineStyle="--", ...
                LineWidth=1.2, HandleVisibility="off", PickableParts="none", HitTest="off");
            seededIds(end + 1) = bid; %#ok<AGROW>
        end
    end

    % Listed basins without a seed: faint dotted outline for context
    if isfield(basinMap, "polygons") && ~isempty(basinMap.polygons)
        for k = 1:numel(basinMap.polygons)
            poly = basinMap.polygons(k);
            if any(seededIds == poly.BasinId) || isempty(poly.P_nm)
                continue;
            end
            plot(ax, poly.P_nm, poly.R_nm, ":", Color=[0.85 0.85 0.85], LineWidth=0.75, ...
                HandleVisibility="off", PickableParts="none", HitTest="off");
        end
    end
end

function tf = localNearBasin(basinMap, P_nm, R_nm, bid)
%localNearBasin  True when the cell nearest (P, R) or one of its 8 neighbours is in bid.
    [~, ip] = min(abs(double(basinMap.pAxis_nm(:)) - double(P_nm)));
    [~, ir] = min(abs(double(basinMap.rAxis_nm(:)) - double(R_nm)));
    L = basinMap.labels;
    nb = L(max(ir-1, 1):min(ir+1, size(L, 1)), max(ip-1, 1):min(ip+1, size(L, 2)));
    tf = any(nb(:) == bid);
end

function [px, py] = localBasinOutline(basinMap, bid)
%localBasinOutline  Outer boundary (nm) of basin bid, from cache or bwboundaries.
    px = [];  py = [];
    if isfield(basinMap, "polygons") && ~isempty(basinMap.polygons)
        k = find([basinMap.polygons.BasinId] == bid, 1);
        if ~isempty(k) && ~isempty(basinMap.polygons(k).P_nm)
            px = basinMap.polygons(k).P_nm(:);
            py = basinMap.polygons(k).R_nm(:);
            return;
        end
    end
    B = bwboundaries(basinMap.labels == bid, 8, "noholes");
    if isempty(B)
        return;
    end
    [~, longest] = max(cellfun(@(b) size(b, 1), B));
    b = B{longest};
    px = double(basinMap.pAxis_nm(b(:, 2)));  px = px(:);
    py = double(basinMap.rAxis_nm(b(:, 1)));  py = py(:);
end

function renderTrajectoryPaths(ax, trajectories, seedColors)
%renderTrajectoryPaths Draw MultiStart iteration paths on axes.
    trajectories = trajectories(:);
    for i = 1:numel(trajectories)
        tr = trajectories(i);
        if ~isstruct(tr) || ~isfield(tr, "StartP") || ~isfield(tr, "StartR") || ...
                ~isfield(tr, "EndP") || ~isfield(tr, "EndR")
            continue;
        end
        if ~(isfinite(tr.StartP) && isfinite(tr.StartR) && isfinite(tr.EndP) && isfinite(tr.EndR))
            continue;
        end
        try
            sIdx = max(1, min(tr.SeedIndex, size(seedColors, 1)));
            clr = seedColors(sIdx, :);
            isAccepted = true;
            if isfield(tr, "Accepted"), isAccepted = logical(tr.Accepted); end
            lineClr = 0.75 * clr + 0.25;

            hasIterPath = isfield(tr, "IterPath") && isstruct(tr.IterPath) && ...
                isfield(tr.IterPath, "x") && size(tr.IterPath.x, 1) > 1;
            if hasIterPath
                pathX = tr.IterPath.x;
                nPts = size(pathX, 1);
                arrowFrac = 0.35;
                for seg = 1:(nPts - 1)
                    x1 = pathX(seg, 1);  y1 = pathX(seg, 2);
                    x2 = pathX(seg + 1, 1);  y2 = pathX(seg + 1, 2);
                    dx = x2 - x1;  dy = y2 - y1;
                    plot(ax, [x1, x2], [y1, y2], "-", ...
                        Color=lineClr, LineWidth=0.5, HandleVisibility="off");
                    len = hypot(dx, dy);
                    if len > 0
                        ux = dx * arrowFrac;
                        uy = dy * arrowFrac;
                        quiver(ax, x2 - ux, y2 - uy, ux, uy, 0, ...
                            Color=lineClr, LineWidth=0.5, ...
                            MaxHeadSize=2, HandleVisibility="off");
                    end
                end
                if nPts > 2
                    dotClr = 0.5 * clr + 0.5;
                    plot(ax, pathX(2:end-1, 1), pathX(2:end-1, 2), ...
                        ".", Color=dotClr, MarkerSize=4, HandleVisibility="off");
                end
            else
                plot(ax, [tr.StartP, tr.EndP], [tr.StartR, tr.EndR], ...
                    "-", Color=lineClr, LineWidth=0.5, HandleVisibility="off");
            end

            ud = buildTrajectoryUserData(tr, hasIterPath);
            if isAccepted
                h = plot(ax, tr.StartP, tr.StartR, ".", Color=clr, ...
                    MarkerSize=5, HandleVisibility="off");
            else
                rejClr = 0.6 * clr + 0.4;
                h = plot(ax, tr.StartP, tr.StartR, "x", Color=rejClr, ...
                    LineWidth=0.8, MarkerSize=6, HandleVisibility="off");
            end
            h.UserData = ud;
        catch pathErr
            fprintf("[plotOptimizeHeatmap] Trajectory warning: %s\n", pathErr.message);
        end
    end
end

function ud = buildTrajectoryUserData(tr, hasIterPath)
%buildTrajectoryUserData Build UserData struct for trajectory marker diagnostics.
    ud = struct();
    if isfield(tr, "ExitFlag") && isfield(tr, "ConstrViol") && ...
       isfield(tr, "Iterations") && isfield(tr, "FirstOrderOpt") && isfield(tr, "DistFromSeed")
        ud.SeedIndex = tr.SeedIndex;
        ud.ExitFlag = tr.ExitFlag;
        ud.Iterations = tr.Iterations;
        ud.ConstrViol = tr.ConstrViol;
        ud.FirstOrderOpt = tr.FirstOrderOpt;
        ud.DistFromSeed = tr.DistFromSeed;
        if isfield(tr, "Accepted")
            ud.Accepted = logical(tr.Accepted);
        end
        if hasIterPath
            ud.IterSteps = size(tr.IterPath.x, 1);
        end
    end
end

function txt = optimizeHeatmapDataCursorText(~, event_obj)
%optimizeHeatmapDataCursorText Custom datacursor text for heatmap diagnostics.
    pos = event_obj.Position;
    target = event_obj.Target;

    txt = {sprintf("Period: %.1f nm", pos(1)), ...
           sprintf("Radius: %.1f nm", pos(2))};

    if isstruct(target.UserData) && isfield(target.UserData, "SeedIndex")
        ud = target.UserData;
        txt{end + 1} = "──────────────";
        txt{end + 1} = sprintf("Seed: #%d", ud.SeedIndex);
        if isfield(ud, "Accepted")
            if ud.Accepted
                txt{end + 1} = "Status: ACCEPTED";
            else
                txt{end + 1} = "Status: REJECTED";
            end
        end
        if isfield(ud, "ExitFlag")
            txt{end + 1} = sprintf("ExitFlag: %d", ud.ExitFlag);
        end
        if isfield(ud, "Iterations")
            if isnan(ud.Iterations)
                txt{end + 1} = "Iterations: N/A";
            else
                txt{end + 1} = sprintf("Iterations: %d", ud.Iterations);
            end
        end
        if isfield(ud, "IterSteps")
            txt{end + 1} = sprintf("Tracked steps: %d", ud.IterSteps);
        end
        if isfield(ud, "ConstrViol")
            txt{end + 1} = sprintf("ConstrViol: %.2e", ud.ConstrViol);
        end
        if isfield(ud, "FirstOrderOpt")
            txt{end + 1} = sprintf("OptGap: %.2e", ud.FirstOrderOpt);
        end
        if isfield(ud, "DistFromSeed")
            txt{end + 1} = sprintf("Dist: %.2f nm", ud.DistFromSeed);
        end
    end
end
