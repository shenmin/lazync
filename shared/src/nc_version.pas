unit nc_version;

{$mode objfpc}{$H+}

interface

const
    {$IFDEF NC_RELEASE_BUILD}
    {$I nc_build_version.inc}
    {$ELSE}
    nc_version_text = '0.1.0-dev';
    nc_build_commit = 'unknown';
    nc_build_dirty = true;
    {$ENDIF}
    nc_app_name = 'Lazync';
    nc_protocol_version = 1;
    nc_storage_schema_version = 1;

function nc_detailed_version_text : string;

implementation

function nc_detailed_version_text : string;
var
    build_commit : string;
begin
    result := nc_version_text;
    build_commit := nc_build_commit;

    if build_commit <> 'unknown' then
    begin
        result := result + ' (commit ' + Copy(build_commit, 1, 12);

        if nc_build_dirty then
        begin
            result := result + ', dirty';
        end;

        result := result + ')';
    end;
end;

end.
