function report = runComsolSweepToH5(cfg, reporter)
%RUNCOMSOLSWEEPTOH5 Solve (P, D) sweep geometry-by-geometry and stream 3D fields to HDF5.
%
%   report = runComsolSweepToH5(cfg, reporter) solves each (PeriodNm(k),
%   RadiusNm(k)) geometry sequentially in COMSOL while keeping only the
%   active solution in COMSOL memory (keepsol='last') so the .mph never
%   bloats, immediately extracting Option A near-fields and accumulated probe
%   tables into a single compressed, chunked HDF5 archive.
%
%   See also: exportComsolArchiveConfig, exportComsolToH5, ComsolH5Archive

    arguments
        cfg (1,1) struct
        reporter = ProgressReporter(Mode="console")
    end

    tStart = tic;
    nGeom = numel(cfg.PeriodNm);
    reporter.start("SweepInit", sprintf("Connecting LiveLink and loading template %s...", cfg.ModelFile));
    [session, model] = connectComsolLiveLink( ...
        ModelFile=cfg.ModelFile, ...
        ComsolPath=cfg.ComsolPath, ...
        Port=cfg.Port);
    cleanupSession = session; %#ok<NASGU>

    info = inspectComsolModel(model);
    rootMeta = struct( ...
        "model_file", cfg.ModelFile, ...
        "length_unit", info.lengthUnit, ...
        "field_unit", "V/m", ...
        "source_dataset", "dset1", ...
        "sweep_mode", "solve_and_stream", ...
        "num_planned_geometries", nGeom);
    ComsolH5Archive.initArchive(cfg.OutputH5, rootMeta);
    if ~isempty(info.parameters)
        ComsolH5Archive.writeParameters(cfg.OutputH5, info.parameters);
    end

    studyNode = model.study(char(cfg.StudyTag));
    hasParamNode = false;
    try
        paramNode = studyNode.feature(char(cfg.ParamNodeTag));
        hasParamNode = true;
    catch
        paramNode = [];
    end

    if hasParamNode && cfg.KeepMphLastOnly
        try
            paramNode.set('keepsol', 'last');
        catch
        end
    end
    reporter.complete("SweepInit", sprintf("Ready to solve and stream %d geometries.", nGeom));

    reporter.start("SweepLoop", "Running geometry-by-geometry COMSOL solve & HDF5 stream...");
    accumProbeRows = [];
    probeHeaders = strings(0, 1);
    probeTagWritten = "tbl52";

    for k = 1:nGeom
        if reporter.isStopRequested()
            reporter.warn("SweepLoop", sprintf("Stopped early at geometry %d/%d.", k - 1, nGeom));
            break;
        end

        pVal = cfg.PeriodNm(k);
        rVal = cfg.RadiusNm(k);

        % Update global parameters and single-point parametric sweep entry
        model.param.set('period', sprintf('%.8g[nm]', pVal));
        model.param.set('particle_r', sprintf('%.8g[nm]', rVal));
        if hasParamNode
            paramNode.set('sweeptype', 'sparse');
            paramNode.set('pname', {'period', 'particle_r'});
            paramNode.set('plistarr', {sprintf('%.10g', pVal), sprintf('%.10g', rVal)});
            paramNode.set('punit', {'nm', 'nm'});
        end

        mphrun(model, char(cfg.StudyTag));

        % Extract current geometry's fields from active solution dataset (dset1 by default or dset2 last)
        dsetUse = cfg.Dataset;
        if strlength(dsetUse) == 0
            dsetUse = "dset1";
        end

        subRep = exportComsolToH5(model, cfg.OutputH5, ...
            Dataset=dsetUse, ...
            TableTags=string.empty(0, 1), ...
            ExportRegions=cfg.ExportRegions, ...
            VolumeSelection=cfg.VolumeSelection, ...
            SurfaceSelection=cfg.SurfaceSelection, ...
            VolumeExprs=cfg.VolumeExprs, ...
            SurfaceExprs=cfg.SurfaceExprs, ...
            OuterSolIndices="last", ...
            WlIndices=cfg.WlIndices, ...
            WlBatchSize=cfg.WlBatchSize, ...
            Refine=cfg.Refine, ...
            Pattern=cfg.Pattern, ...
            Smooth=cfg.Smooth, ...
            ComputeTwoFreqEF=cfg.ComputeTwoFreqEF, ...
            LambdaLaserNm=cfg.LambdaLaserNm, ...
            CouplingMode=cfg.CouplingMode, ...
            DeflateLevel=cfg.DeflateLevel, ...
            AppendMode=true, ...
            Reporter=ProgressReporter(Mode="silent"));

        % Snapshot latest probe table rows cleanly
        if ~isempty(subRep.exportedTables)
            probeTagWritten = subRep.exportedTables(1);
            try
                tblData = mphtable(model, char(probeTagWritten));
                accumProbeRows = tblData.data;
                probeHeaders = string(tblData.headers(:));
            catch
            end
        end

        reporter.progress("SweepLoop", k / nGeom, ...
            sprintf("[%d/%d] Streamed P=%.2f nm, r=%.2f nm", k, nGeom, pVal, rVal));
    end

    if ~isempty(accumProbeRows)
        ComsolH5Archive.writeProbeTable(cfg.OutputH5, probeTagWritten, struct( ...
            "data", accumProbeRows, ...
            "headers", probeHeaders, ...
            "tag", probeTagWritten));
    end
    reporter.complete("SweepLoop", sprintf("Sweep-to-HDF5 completed in %.1f s.", toc(tStart)));

    cat = ComsolH5Archive.listArchive(cfg.OutputH5);
    report = struct( ...
        "outputH5", cfg.OutputH5, ...
        "probeTables", cat.probeTables, ...
        "summary", cat.summary, ...
        "elapsedSec", toc(tStart));
end
