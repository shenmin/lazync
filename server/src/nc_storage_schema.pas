unit nc_storage_schema;

{$mode objfpc}{$H+}
{$codepage utf8}

interface

procedure nc_ensure_storage_schema(meta_path : string; temp_path : string);

implementation

uses
    Classes,
    fpjson,
    jsonparser,
    SysUtils,
    nc_error_codes,
    nc_errors,
    nc_file_ops,
    nc_version;

const
    nc_storage_schema_file_name = 'storage.json';
    nc_storage_schema_max_bytes = 65536;

function nc_read_storage_schema(schema_path : string) : Integer;
var
    content : RawByteString;
    data : TJSONData;
    file_stream : TFileStream;
    format_version : Integer;
    root_json : TJSONObject;
begin
    nc_assert_path_has_no_links(schema_path);
    file_stream := TFileStream.Create(schema_path,
        fmOpenRead or fmShareDenyWrite);
    try
        if (file_stream.Size < 1) or
            (file_stream.Size > nc_storage_schema_max_bytes) then
        begin
            nc_raise_error(nc_error_config_invalid,
                'The storage schema file has an invalid size.', 500);
        end;

        SetLength(content, file_stream.Size);
        file_stream.ReadBuffer(Pointer(content)^, file_stream.Size);
    finally
        file_stream.Free;
    end;

    data := nil;
    try
        try
            data := GetJSON(UTF8String(content));
        except
            on err : Exception do
            begin
                nc_raise_error(nc_error_config_invalid,
                    'The storage schema file is not valid JSON.', 500);
            end;
        end;

        if (not Assigned(data)) or (data.JSONType <> jtObject) then
        begin
            nc_raise_error(nc_error_config_invalid,
                'The storage schema file root must be a JSON object.', 500);
        end;

        root_json := TJSONObject(data);
        format_version := root_json.Get('format', 0);

        if format_version <> 1 then
        begin
            nc_raise_error(nc_error_config_invalid,
                'The storage schema metadata format is not supported.', 500);
        end;

        result := root_json.Get('storage_schema', 0);

        if result < 1 then
        begin
            nc_raise_error(nc_error_config_invalid,
                'The storage schema version is invalid.', 500);
        end;
    finally
        data.Free;
    end;
end;

procedure nc_write_storage_schema(schema_path : string; temp_path : string);
var
    root_json : TJSONObject;
begin
    root_json := TJSONObject.Create;
    try
        root_json.Add('format', 1);
        root_json.Add('storage_schema', nc_storage_schema_version);
        root_json.Add('created_by_version', nc_version_text);
        root_json.Add('created_by_commit', nc_build_commit);
        nc_write_new_private_string_file_atomic(schema_path, temp_path,
            RawByteString(root_json.AsJSON));
    finally
        root_json.Free;
    end;
end;

procedure nc_ensure_storage_schema(meta_path : string; temp_path : string);
var
    schema_path : string;
    storage_schema : Integer;
begin
    nc_assert_path_has_no_links(meta_path);
    nc_assert_path_has_no_links(temp_path);
    schema_path := nc_join_path(meta_path, nc_storage_schema_file_name);

    if not FileExists(schema_path) then
    begin
        nc_write_storage_schema(schema_path, temp_path);
        nc_assert_path_has_no_links(schema_path);
        exit;
    end;

    storage_schema := nc_read_storage_schema(schema_path);

    if storage_schema > nc_storage_schema_version then
    begin
        nc_raise_error(nc_error_config_invalid,
            Format('The file library requires storage schema %d, but this server supports up to %d.',
            [storage_schema, nc_storage_schema_version]), 500);
    end;

    if storage_schema < nc_storage_schema_version then
    begin
        nc_raise_error(nc_error_config_invalid,
            Format('The file library uses storage schema %d and requires an explicit migration to %d.',
            [storage_schema, nc_storage_schema_version]), 500);
    end;
end;

end.
