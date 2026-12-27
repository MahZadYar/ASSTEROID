function [SOut, stats] = remove_allData_duplicates(matFile, options)
% remove_allData_duplicates  Deduplicate (period, radius) rows in a MAT dataset.
%
%   [SOut, stats] = remove_allData_duplicates()
%   [SOut, stats] = remove_allData_duplicates(matFile, Tolerance=1e-3, Keep="first", Save=true)
%
%   Delegates deduplication to dedupGeometries while supporting both unified
%   db.Sim databases and legacy allData structs.
%
%   See also: dedupGeometries, remove_extremes

    arguments
        matFile (1,1) string = "allData.mat"
        options.Tolerance (1,1) double {mustBeNonnegative} = 1e-3
        options.Keep (1,1) string {mustBeMember(options.Keep, ["first", "last"])} = "first"
        options.Save (1,1) logical = true
    end

    if ~isfile(matFile)
        error("remove_allData_duplicates:FileNotFound", ...
            "File %s not found.", matFile);
    end

    S = load(matFile);
    if isfield(S, "db") && isstruct(S.db) && isfield(S.db, "Sim")
        [simOut, stats] = dedupGeometries(S.db.Sim, ...
            Tolerance=options.Tolerance, Keep=options.Keep);
        SOut = S.db;
        SOut.Sim = simOut;
        saveVar = "db";
    elseif isfield(S, "allData") && isstruct(S.allData)
        [SOut, stats] = dedupGeometries(S.allData, ...
            Tolerance=options.Tolerance, Keep=options.Keep);
        saveVar = "allData";
    else
        error("remove_allData_duplicates:InvalidFormat", ...
            "MAT file %s must contain 'db.Sim' or 'allData'.", matFile);
    end

    if stats.removedCount == 0
        fprintf("No duplicate geometry entries detected. Nothing to remove.\n");
        return;
    end

    fprintf("Detected %d duplicate entries out of %d. Retaining %d unique rows.\n", ...
        stats.removedCount, stats.inputCount, stats.outputCount);

    if options.Save
        if saveVar == "db"
            DatabaseEngine.saveDatabase(SOut, matFile);
        else
            allData = SOut; %#ok<NASGU>
            w = whos("allData");
            if w.bytes >= 1.9e9
                save(matFile, "allData", "-v7.3");
            else
                save(matFile, "allData", "-v7");
            end
        end
        fprintf("Removed %d duplicate entries and saved updated dataset to %s.\n", ...
            stats.removedCount, matFile);
    end
end
