unit nc_sync_state;

{$mode objfpc}{$H+}
{$codepage utf8}

interface

uses
    Classes;

const
    nc_sync_recommended_file_count = 300000;
    nc_sync_max_file_count = 500000;
    nc_sync_max_directory_count = 500000;

type
    Tnc_sync_state_item = class
    public
        content_hash : string;
        modified : Int64;
        relative_path : string;
        size : Int64;
    end;

    Tnc_sync_state_store = class
    private
        f_account_id : string;
        f_binding_id : string;
        f_instance_id : string;
        f_server_url : string;
        procedure load_binary(state_path : string; files : TStringList;
            directories : TStringList; out change_cursor : string);
        procedure load_legacy_json(state_path : string;
            files : TStringList; directories : TStringList;
            out change_cursor : string);
    public
        constructor create(server_url : string; instance_id : string;
            account_id : string; binding_id : string);
        procedure load(state_path : string; binding_json_path : string;
            legacy_json_path : string; files : TStringList;
            directories : TStringList; out change_cursor : string);
        procedure save(state_path : string; files : TStringList;
            directories : TStringList; change_cursor : string);
    end;

implementation

uses
    fpjson,
    jsonparser,
    SysUtils,
    nc_file_ops,
    nc_hash,
    nc_path_rules;

const
    nc_sync_state_magic : RawByteString = 'LZCST003';
    nc_sync_state_max_bytes = Int64(1200000000);
    nc_sync_legacy_state_max_bytes = 268435456;
    nc_sync_state_url_identity = 1;
    nc_sync_state_binding_identity = 2;

procedure nc_state_read_buffer(stream : TStream; var buffer;
    size : LongInt);
begin
    if (size < 0) or (stream.Size - stream.Position < size) or
        (stream.Read(buffer, size) <> size) then
    begin
        raise Exception.Create('Sync state file is truncated.');
    end;
end;

function nc_state_read_string(stream : TStream;
    max_length : LongWord) : string;
var
    value_length : LongWord;
begin
    nc_state_read_buffer(stream, value_length, SizeOf(value_length));

    if (value_length > max_length) or
        (stream.Size - stream.Position < value_length) then
    begin
        raise Exception.Create('Sync state string length is invalid.');
    end;

    SetLength(result, value_length);

    if value_length > 0 then
    begin
        nc_state_read_buffer(stream, Pointer(result)^, value_length);
    end;
end;

procedure nc_state_write_string(stream : TStream; value : string;
    max_length : LongWord);
var
    value_length : LongWord;
begin
    if Length(value) > max_length then
    begin
        raise Exception.Create('Sync state string length is invalid.');
    end;

    value_length := Length(value);
    stream.WriteBuffer(value_length, SizeOf(value_length));

    if value_length > 0 then
    begin
        stream.WriteBuffer(Pointer(value)^, value_length);
    end;
end;

procedure nc_clear_state_items(files : TStringList);
var
    index : Integer;
begin
    for index := files.Count - 1 downto 0 do
    begin
        files.Objects[index].Free;
    end;

    files.Clear;
end;

procedure nc_validate_state_path(raw_path : string;
    out normalized_path : string);
var
    message : string;
    status : Tnc_path_status;
begin
    status := nc_check_relative_path(raw_path, normalized_path, message);

    if (status <> nc_path_ok) or (normalized_path <> raw_path) then
    begin
        raise Exception.Create('Sync state path is invalid: ' + message);
    end;
end;

constructor Tnc_sync_state_store.create(server_url : string;
    instance_id : string; account_id : string; binding_id : string);
begin
    inherited Create;
    f_server_url := server_url;
    f_instance_id := LowerCase(Trim(instance_id));
    f_account_id := LowerCase(Trim(account_id));
    f_binding_id := LowerCase(Trim(binding_id));
end;

procedure Tnc_sync_state_store.load_binary(state_path : string;
    files : TStringList; directories : TStringList;
    out change_cursor : string);
var
    directory_count : LongWord;
    file_count : LongWord;
    identity_kind : Byte;
    index : LongWord;
    magic : RawByteString;
    normalized_path : string;
    state_item : Tnc_sync_state_item;
    state_stream : TFileStream;
begin
    state_stream := TFileStream.Create(state_path,
        fmOpenRead or fmShareDenyWrite);
    try
        if (state_stream.Size < Length(nc_sync_state_magic) + 1) or
            (state_stream.Size > nc_sync_state_max_bytes) then
        begin
            raise Exception.Create('Sync state file size is invalid.');
        end;

        SetLength(magic, Length(nc_sync_state_magic));
        nc_state_read_buffer(state_stream, Pointer(magic)^, Length(magic));

        if magic <> nc_sync_state_magic then
        begin
            raise Exception.Create('Sync state format is invalid.');
        end;

        nc_state_read_buffer(state_stream, identity_kind,
            SizeOf(identity_kind));

        if identity_kind = nc_sync_state_url_identity then
        begin
            if (f_binding_id <> '') or
                (nc_state_read_string(state_stream, 2048) <>
                f_server_url) then
            begin
                raise Exception.Create('Sync state identity is invalid.');
            end;
        end
        else if identity_kind = nc_sync_state_binding_identity then
        begin
            if (f_binding_id = '') or
                (nc_state_read_string(state_stream, 64) <>
                f_instance_id) or
                (nc_state_read_string(state_stream, 64) <>
                f_account_id) or
                (nc_state_read_string(state_stream, 64) <>
                f_binding_id) then
            begin
                raise Exception.Create('Sync state identity is invalid.');
            end;
        end
        else
        begin
            raise Exception.Create('Sync state identity type is invalid.');
        end;

        change_cursor := nc_state_read_string(state_stream, 96);
        nc_state_read_buffer(state_stream, file_count, SizeOf(file_count));

        if file_count > nc_sync_max_file_count then
        begin
            raise Exception.Create('Sync state contains too many files.');
        end;

        for index := 1 to file_count do
        begin
            state_item := Tnc_sync_state_item.Create;
            try
                nc_validate_state_path(nc_state_read_string(state_stream,
                    nc_max_relative_path_bytes), normalized_path);
                state_item.relative_path := normalized_path;
                nc_state_read_buffer(state_stream, state_item.size,
                    SizeOf(state_item.size));
                nc_state_read_buffer(state_stream, state_item.modified,
                    SizeOf(state_item.modified));
                state_item.content_hash := LowerCase(
                    nc_state_read_string(state_stream, 64));

                if (state_item.size < 0) or
                    (not nc_is_sha256_hex(state_item.content_hash)) then
                begin
                    raise Exception.Create(
                        'Sync state file metadata is invalid.');
                end;

                files.AddObject(normalized_path, state_item);
                state_item := nil;
            finally
                state_item.Free;
            end;
        end;

        nc_state_read_buffer(state_stream, directory_count,
            SizeOf(directory_count));

        if directory_count > nc_sync_max_directory_count then
        begin
            raise Exception.Create(
                'Sync state contains too many directories.');
        end;

        for index := 1 to directory_count do
        begin
            nc_validate_state_path(nc_state_read_string(state_stream,
                nc_max_relative_path_bytes), normalized_path);

            if files.IndexOf(normalized_path) >= 0 then
            begin
                raise Exception.Create(
                    'Sync state path is both a file and a directory.');
            end;

            directories.Add(normalized_path);
        end;

        if state_stream.Position <> state_stream.Size then
        begin
            raise Exception.Create('Sync state file has trailing data.');
        end;
    finally
        state_stream.Free;
    end;
end;

procedure Tnc_sync_state_store.load_legacy_json(state_path : string;
    files : TStringList; directories : TStringList;
    out change_cursor : string);
var
    content : RawByteString;
    data : TJSONData;
    directory_array : TJSONArray;
    entry_data : TJSONObject;
    file_array : TJSONArray;
    format_version : Integer;
    index : Integer;
    normalized_path : string;
    state_item : Tnc_sync_state_item;
    state_stream : TFileStream;
begin
    state_stream := TFileStream.Create(state_path,
        fmOpenRead or fmShareDenyWrite);
    try
        if (state_stream.Size < 1) or
            (state_stream.Size > nc_sync_legacy_state_max_bytes) then
        begin
            raise Exception.Create('Legacy sync state file size is invalid.');
        end;

        SetLength(content, state_stream.Size);
        state_stream.ReadBuffer(Pointer(content)^, state_stream.Size);
    finally
        state_stream.Free;
    end;

    SetCodePage(content, CP_UTF8, false);
    data := GetJSON(UTF8String(content));
    try
        if not (data is TJSONObject) then
        begin
            raise Exception.Create('Legacy sync state file is invalid.');
        end;

        format_version := TJSONObject(data).Get('format', 0);

        if f_binding_id <> '' then
        begin
            if format_version = 1 then
            begin
                if TJSONObject(data).Get('server_url', '') <>
                    f_server_url then
                begin
                    raise Exception.Create(
                        'Legacy sync state identity is invalid.');
                end;
            end
            else if (format_version <> 2) or
                (TJSONObject(data).Get('instance_id', '') <>
                f_instance_id) or
                (TJSONObject(data).Get('account_id', '') <>
                f_account_id) or
                (TJSONObject(data).Get('binding_id', '') <>
                f_binding_id) then
            begin
                raise Exception.Create(
                    'Legacy sync state identity is invalid.');
            end;
        end
        else if (format_version <> 1) or
            (TJSONObject(data).Get('server_url', '') <> f_server_url) then
        begin
            raise Exception.Create('Legacy sync state identity is invalid.');
        end;

        change_cursor := TJSONObject(data).Get('change_cursor', '');

        if Length(change_cursor) > 96 then
        begin
            raise Exception.Create(
                'Legacy sync state change cursor is invalid.');
        end;

        if not (TJSONObject(data).Find('files') is TJSONArray) then
        begin
            raise Exception.Create('Legacy sync state file list is invalid.');
        end;

        file_array := TJSONArray(TJSONObject(data).Find('files'));

        if file_array.Count > nc_sync_max_file_count then
        begin
            raise Exception.Create('Sync state contains too many files.');
        end;

        for index := 0 to file_array.Count - 1 do
        begin
            if not (file_array[index] is TJSONObject) then
            begin
                raise Exception.Create(
                    'Legacy sync state entry is invalid.');
            end;

            entry_data := TJSONObject(file_array[index]);
            nc_validate_state_path(entry_data.Get('path', ''),
                normalized_path);
            state_item := Tnc_sync_state_item.Create;
            try
                state_item.relative_path := normalized_path;
                state_item.size := entry_data.Get('size', Int64(-1));
                state_item.modified := entry_data.Get('modified', Int64(0));
                state_item.content_hash := LowerCase(
                    entry_data.Get('sha256', ''));

                if (state_item.size < 0) or
                    (not nc_is_sha256_hex(state_item.content_hash)) then
                begin
                    raise Exception.Create(
                        'Legacy sync state file metadata is invalid.');
                end;

                files.AddObject(normalized_path, state_item);
                state_item := nil;
            finally
                state_item.Free;
            end;
        end;

        if Assigned(TJSONObject(data).Find('directories')) then
        begin
            if not (TJSONObject(data).Find('directories') is TJSONArray) then
            begin
                raise Exception.Create(
                    'Legacy sync state directory list is invalid.');
            end;

            directory_array := TJSONArray(
                TJSONObject(data).Find('directories'));

            if directory_array.Count > nc_sync_max_directory_count then
            begin
                raise Exception.Create(
                    'Sync state contains too many directories.');
            end;

            for index := 0 to directory_array.Count - 1 do
            begin
                if directory_array[index].JSONType <> jtString then
                begin
                    raise Exception.Create(
                        'Legacy sync state directory entry is invalid.');
                end;

                nc_validate_state_path(directory_array.Strings[index],
                    normalized_path);

                if files.IndexOf(normalized_path) >= 0 then
                begin
                    raise Exception.Create(
                        'Sync state path is both a file and a directory.');
                end;

                directories.Add(normalized_path);
            end;
        end;
    finally
        data.Free;
    end;
end;

procedure Tnc_sync_state_store.load(state_path : string;
    binding_json_path : string; legacy_json_path : string;
    files : TStringList; directories : TStringList;
    out change_cursor : string);
var
    migrated_path : string;
begin
    if (files.Count <> 0) or (directories.Count <> 0) then
    begin
        raise Exception.Create('Sync state destination must be empty.');
    end;

    change_cursor := '';
    migrated_path := '';
    try
        if FileExists(state_path) then
        begin
            nc_assert_path_has_no_links(state_path);
            load_binary(state_path, files, directories, change_cursor);
            exit;
        end;

        if (binding_json_path <> '') and FileExists(binding_json_path) then
        begin
            migrated_path := binding_json_path;
        end
        else if (legacy_json_path <> '') and
            FileExists(legacy_json_path) then
        begin
            migrated_path := legacy_json_path;
        end;

        if migrated_path = '' then
        begin
            exit;
        end;

        nc_assert_path_has_no_links(migrated_path);
        load_legacy_json(migrated_path, files, directories, change_cursor);
        save(state_path, files, directories, change_cursor);
        nc_delete_file_checked(migrated_path);
    except
        nc_clear_state_items(files);
        directories.Clear;
        change_cursor := '';
        raise;
    end;
end;

procedure Tnc_sync_state_store.save(state_path : string;
    files : TStringList; directories : TStringList;
    change_cursor : string);
var
    directory_count : LongWord;
    file_count : LongWord;
    identity_kind : Byte;
    index : Integer;
    normalized_path : string;
    state_directory : string;
    state_item : Tnc_sync_state_item;
    temp_path : string;
    temp_stream : TFileStream;
begin
    if (files.Count > nc_sync_max_file_count) or
        (directories.Count > nc_sync_max_directory_count) or
        (Length(change_cursor) > 96) then
    begin
        raise Exception.Create('Sync state exceeds its supported limits.');
    end;

    state_directory := ExtractFileDir(state_path);
    nc_ensure_directory(state_directory);
    nc_assert_path_has_no_links(state_directory);
    temp_path := nc_join_path(state_directory,
        nc_make_unique_id + '.state');
    temp_stream := nil;
    try
        temp_stream := TFileStream.Create(temp_path, fmCreate, 384);
        temp_stream.WriteBuffer(Pointer(nc_sync_state_magic)^,
            Length(nc_sync_state_magic));

        if f_binding_id <> '' then
        begin
            identity_kind := nc_sync_state_binding_identity;
            temp_stream.WriteBuffer(identity_kind, SizeOf(identity_kind));
            nc_state_write_string(temp_stream, f_instance_id, 64);
            nc_state_write_string(temp_stream, f_account_id, 64);
            nc_state_write_string(temp_stream, f_binding_id, 64);
        end
        else
        begin
            identity_kind := nc_sync_state_url_identity;
            temp_stream.WriteBuffer(identity_kind, SizeOf(identity_kind));
            nc_state_write_string(temp_stream, f_server_url, 2048);
        end;

        nc_state_write_string(temp_stream, change_cursor, 96);
        file_count := files.Count;
        temp_stream.WriteBuffer(file_count, SizeOf(file_count));

        for index := 0 to files.Count - 1 do
        begin
            state_item := Tnc_sync_state_item(files.Objects[index]);
            nc_validate_state_path(state_item.relative_path,
                normalized_path);

            if (normalized_path <> files[index]) or
                (state_item.size < 0) or
                (not nc_is_sha256_hex(state_item.content_hash)) then
            begin
                raise Exception.Create('Sync state entry is invalid.');
            end;

            nc_state_write_string(temp_stream, state_item.relative_path,
                nc_max_relative_path_bytes);
            temp_stream.WriteBuffer(state_item.size,
                SizeOf(state_item.size));
            temp_stream.WriteBuffer(state_item.modified,
                SizeOf(state_item.modified));
            nc_state_write_string(temp_stream,
                LowerCase(state_item.content_hash), 64);
        end;

        directory_count := directories.Count;
        temp_stream.WriteBuffer(directory_count, SizeOf(directory_count));

        for index := 0 to directories.Count - 1 do
        begin
            nc_validate_state_path(directories[index], normalized_path);

            if files.IndexOf(normalized_path) >= 0 then
            begin
                raise Exception.Create(
                    'Sync state path is both a file and a directory.');
            end;

            nc_state_write_string(temp_stream, normalized_path,
                nc_max_relative_path_bytes);
        end;

        if not FileFlush(temp_stream.Handle) then
        begin
            raise Exception.Create('Unable to flush sync state file.');
        end;

        FreeAndNil(temp_stream);
        nc_atomic_replace_file(temp_path, state_path);
        temp_path := '';
    finally
        temp_stream.Free;

        if (temp_path <> '') and nc_path_exists(temp_path) then
        begin
            SysUtils.DeleteFile(temp_path);
        end;
    end;
end;

end.
