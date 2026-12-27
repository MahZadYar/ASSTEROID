function [verStr, info] = assteroidVersion()
% assteroidVersion  Return the canonical ASSTEROID release version and metadata.
%
%   verStr = assteroidVersion() returns the semantic version string (e.g., "8.0.0").
%   [verStr, info] = assteroidVersion() also returns a metadata struct containing
%   the release tag, display title, release date, project codename, and public
%   repository/showcase URLs.
%
%   Example:
%       [ver, meta] = assteroidVersion();
%       fprintf("%s (%s)\n", meta.DisplayTitle, meta.Codename);
%
%   See also: createDatabaseStruct, DatabaseEngine, AssteroidSession

    verStr = "8.0.0";
    if nargout > 1
        info = struct( ...
            "Version",       verStr, ...
            "Tag",           "v" + verStr, ...
            "DisplayTitle",  "ASSTEROID v" + verStr, ...
            "ReleaseDate",   "2026-12-26", ...
            "Codename",      "REE-AuNPoM-Hex", ...
            "RepositoryURL", "https://github.com/MahZadYar/ASSTEROID", ...
            "ShowcaseURL",   "https://mahzadyar.github.io/REE-AuNPoM-Hex/");
    end
end
