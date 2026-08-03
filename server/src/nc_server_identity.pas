unit nc_server_identity;

{$mode objfpc}{$H+}

interface

function nc_load_or_create_instance_id(meta_path : string;
    temp_path : string) : string;

implementation

uses
    Classes,
    SysUtils,
    nc_error_codes,
    nc_errors,
    nc_file_ops;

const
    nc_instance_file_name = 'instance.meta';
    nc_instance_file_max_bytes = 4096;

function nc_instance_id_valid(value : string) : Boolean;
var
    index : Integer;
begin
    result := Length(value) = 32;

    if not result then
    begin
        exit;
    end;

    for index := 1 to Length(value) do
    begin
        if not (value[index] in ['0'..'9', 'a'..'f']) then
        begin
            result := false;
            exit;
        end;
    end;
end;

function nc_read_instance_id(instance_path : string) : string;
var
    instance_lines : TStringList;
    instance_stream : TFileStream;
begin
    nc_assert_path_has_no_links(instance_path);
    instance_stream := TFileStream.Create(instance_path,
        fmOpenRead or fmShareDenyWrite);
    instance_lines := TStringList.Create;
    try
        if (instance_stream.Size < 1) or
            (instance_stream.Size > nc_instance_file_max_bytes) then
        begin
            nc_raise_error(nc_error_config_invalid,
                'The server instance identity file has an invalid size.', 500);
        end;

        instance_lines.LoadFromStream(instance_stream);

        if Trim(instance_lines.Values['format']) <> '1' then
        begin
            nc_raise_error(nc_error_config_invalid,
                'The server instance identity format is not supported.', 500);
        end;

        result := LowerCase(Trim(instance_lines.Values['instance_id']));

        if not nc_instance_id_valid(result) then
        begin
            nc_raise_error(nc_error_config_invalid,
                'The server instance identity is invalid.', 500);
        end;
    finally
        instance_lines.Free;
        instance_stream.Free;
    end;
end;

function nc_load_or_create_instance_id(meta_path : string;
    temp_path : string) : string;
var
    content : RawByteString;
    instance_path : string;
begin
    nc_assert_path_has_no_links(meta_path);
    instance_path := nc_join_path(meta_path, nc_instance_file_name);

    if FileExists(instance_path) then
    begin
        result := nc_read_instance_id(instance_path);
        exit;
    end;

    result := nc_make_unique_id;
    content := RawByteString('format=1' + LineEnding + 'instance_id=' +
        result + LineEnding);
    nc_write_new_private_string_file_atomic(instance_path, temp_path, content);
    nc_assert_path_has_no_links(instance_path);
end;

end.
