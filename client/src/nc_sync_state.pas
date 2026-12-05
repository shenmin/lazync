unit nc_sync_state;

{$mode objfpc}{$H+}
{$codepage utf8}

interface

uses
    Classes,
    nc_string_map;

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
        procedure load_binary_map(state_path : string; files : Tnc_string_map;
            directories : Tnc_string_map; out change_cursor : string);
        procedure load_legacy_json_map(state_path : string;
            files : Tnc_string_map; directories : Tnc_string_map;
            out change_cursor : string);
        procedure save_sorted(state_path : string; sorted_files : TStringList;
            sorted_directories : TStringList; files_lookup : Tnc_string_map;
            change_cursor : string);
    public
        constructor create(server_url : string; instance_id : string;
            account_id : string; binding_id : string);
        procedure load(state_path : string; binding_json_path : string;
            legacy_json_path : string; files : TStringList;
            directories : TStringList; out change_cursor : string);
        procedure load_map(state_path : string; binding_json_path : string;
            legacy_json_path : string; files : Tnc_string_map;
            directories : Tnc_string_map; out change_cursor : string);
        procedure save(state_path : string; files : TStringList;
            directories : TStringList; change_cursor : string);
        procedure save_map(state_path : string; files : Tnc_string_map;
            directories : Tnc_string_map; change_cursor : string);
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
    nc_sync_state_io_buffer_bytes = 65536;

type
    Tnc_buffered_state_reader = class
    private
        f_buf_len : LongInt;
        f_buf_pos : LongInt;
        f_buffer : array[0..nc_sync_state_io_buffer_bytes - 1] of Byte;
        f_stream : TStream;
        f_stream_size : Int64;
        f_total_read : Int64;
    public
        constructor create(stream : TStream);
        procedure read_exact(var dest; size : LongInt);
        function read_string(max_length : LongWord) : string;
        function remaining : Int64;
    end;

    Tnc_buffered_state_writer = class
    private
        f_buf_pos : LongInt;
        f_buffer : array[0..nc_sync_state_io_buffer_bytes - 1] of Byte;
        f_stream : TStream;
    public
        constructor create(stream : TStream);
        procedure flush;
        procedure write_bytes(const src; size : LongInt);
        procedure write_string(const value : string; max_length : LongWord);
    end;

constructor Tnc_buffered_state_reader.create(stream : TStream);
begin
    inherited Create;
    f_stream := stream;
    f_stream_size := stream.Size;
    f_total_read := stream.Position;
    f_buf_pos := 0;
    f_buf_len := 0;
end;

function Tnc_buffered_state_reader.remaining : Int64;
begin
    result := f_stream_size - f_total_read;
end;

procedure Tnc_buffered_state_reader.read_exact(var dest; size : LongInt);
var
    available : LongInt;
    copied : LongInt;
    dest_ptr : PByte;
    read_now : LongInt;
begin
    if (size < 0) or (remaining < size) then
    begin
        raise Exception.Create('Sync state file is truncated.');
    end;

    if size = 0 then
    begin
        exit;
    end;

    available := f_buf_len - f_buf_pos;

    if size <= available then
    begin
        Move(f_buffer[f_buf_pos], dest, size);
        Inc(f_buf_pos, size);
        Inc(f_total_read, size);
        exit;
    end;

    dest_ptr := PByte(@dest);
    copied := 0;

    if available > 0 then
    begin
        Move(f_buffer[f_buf_pos], dest_ptr^, available);
        Inc(dest_ptr, available);
        Inc(copied, available);
        Inc(f_total_read, available);
        f_buf_pos := 0;
        f_buf_len := 0;
    end;

    while copied < size do
    begin
        if size - copied >= nc_sync_state_io_buffer_bytes then
        begin
            read_now := f_stream.Read(dest_ptr^, size - copied);

            if read_now <= 0 then
            begin
                raise Exception.Create('Sync state file is truncated.');
            end;

            Inc(dest_ptr, read_now);
            Inc(copied, read_now);
            Inc(f_total_read, read_now);
        end
        else
        begin
            f_buf_len := f_stream.Read(f_buffer[0],
                nc_sync_state_io_buffer_bytes);
            f_buf_pos := 0;

            if f_buf_len <= 0 then
            begin
                raise Exception.Create('Sync state file is truncated.');
            end;

            read_now := size - copied;

            if read_now > f_buf_len then
            begin
                read_now := f_buf_len;
            end;

            Move(f_buffer[0], dest_ptr^, read_now);
            Inc(f_buf_pos, read_now);
            Inc(dest_ptr, read_now);
            Inc(copied, read_now);
            Inc(f_total_read, read_now);
        end;
    end;
end;

function Tnc_buffered_state_reader.read_string(
    max_length : LongWord) : string;
var
    value_length : LongWord;
begin
    read_exact(value_length, SizeOf(value_length));

    if (value_length > max_length) or (remaining < value_length) then
    begin
        raise Exception.Create('Sync state string length is invalid.');
    end;

    SetLength(result, value_length);

    if value_length > 0 then
    begin
        read_exact(Pointer(result)^, LongInt(value_length));
    end;
end;

constructor Tnc_buffered_state_writer.create(stream : TStream);
begin
    inherited Create;
    f_stream := stream;
    f_buf_pos := 0;
end;

procedure Tnc_buffered_state_writer.flush;
begin
    if f_buf_pos > 0 then
    begin
        f_stream.WriteBuffer(f_buffer[0], f_buf_pos);
        f_buf_pos := 0;
    end;
end;

procedure Tnc_buffered_state_writer.write_bytes(const src; size : LongInt);
begin
    if size <= 0 then
    begin
        exit;
    end;

    if size <= nc_sync_state_io_buffer_bytes - f_buf_pos then
    begin
        Move(src, f_buffer[f_buf_pos], size);
        Inc(f_buf_pos, size);
        exit;
    end;

    flush;

    if size >= nc_sync_state_io_buffer_bytes then
    begin
        f_stream.WriteBuffer(src, size);
    end
    else
    begin
        Move(src, f_buffer[0], size);
        f_buf_pos := size;
    end;
end;

procedure Tnc_buffered_state_writer.write_string(const value : string;
    max_length : LongWord);
var
    value_length : LongWord;
begin
    if Length(value) > max_length then
    begin
        raise Exception.Create('Sync state string length is invalid.');
    end;

    value_length := Length(value);
    write_bytes(value_length, SizeOf(value_length));

    if value_length > 0 then
    begin
        write_bytes(Pointer(value)^, LongInt(value_length));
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

procedure nc_clear_state_map(files : Tnc_string_map);
var
    index : Integer;
begin
    if not files.owns_objects then
    begin
        for index := files.count - 1 downto 0 do
        begin
            files.object_at(index).Free;
        end;
    end;

    files.clear;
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

procedure Tnc_sync_state_store.load_binary_map(state_path : string;
    files : Tnc_string_map; directories : Tnc_string_map;
    out change_cursor : string);
var
    directory_count : LongWord;
    file_count : LongWord;
    identity_kind : Byte;
    index : LongWord;
    magic : RawByteString;
    normalized_path : string;
    reader : Tnc_buffered_state_reader;
    state_item : Tnc_sync_state_item;
    state_stream : TFileStream;
begin
    state_stream := TFileStream.Create(state_path,
        fmOpenRead or fmShareDenyWrite);
    reader := nil;
    try
        if (state_stream.Size < Length(nc_sync_state_magic) + 1) or
            (state_stream.Size > nc_sync_state_max_bytes) then
        begin
            raise Exception.Create('Sync state file size is invalid.');
        end;

        reader := Tnc_buffered_state_reader.create(state_stream);
        SetLength(magic, Length(nc_sync_state_magic));
        reader.read_exact(Pointer(magic)^, Length(magic));

        if magic <> nc_sync_state_magic then
        begin
            raise Exception.Create('Sync state format is invalid.');
        end;

        reader.read_exact(identity_kind, SizeOf(identity_kind));

        if identity_kind = nc_sync_state_url_identity then
        begin
            if (f_binding_id <> '') or
                (reader.read_string(2048) <> f_server_url) then
            begin
                raise Exception.Create('Sync state identity is invalid.');
            end;
        end
        else if identity_kind = nc_sync_state_binding_identity then
        begin
            if (f_binding_id = '') or
                (reader.read_string(64) <> f_instance_id) or
                (reader.read_string(64) <> f_account_id) or
                (reader.read_string(64) <> f_binding_id) then
            begin
                raise Exception.Create('Sync state identity is invalid.');
            end;
        end
        else
        begin
            raise Exception.Create('Sync state identity type is invalid.');
        end;

        change_cursor := reader.read_string(96);
        reader.read_exact(file_count, SizeOf(file_count));

        if file_count > nc_sync_max_file_count then
        begin
            raise Exception.Create('Sync state contains too many files.');
        end;

        files.reserve(Integer(file_count));

        for index := 1 to file_count do
        begin
            state_item := Tnc_sync_state_item.Create;
            try
                nc_validate_state_path(reader.read_string(
                    nc_max_relative_path_bytes), normalized_path);
                state_item.relative_path := normalized_path;
                reader.read_exact(state_item.size, SizeOf(state_item.size));
                reader.read_exact(state_item.modified,
                    SizeOf(state_item.modified));
                state_item.content_hash := LowerCase(reader.read_string(64));

                if (state_item.size < 0) or
                    (not nc_is_sha256_hex(state_item.content_hash)) then
                begin
                    raise Exception.Create(
                        'Sync state file metadata is invalid.');
                end;

                if not files.add_if_absent(normalized_path, state_item) then
                begin
                    raise Exception.Create(
                        'Sync state contains duplicate file paths.');
                end;

                state_item := nil;
            finally
                state_item.Free;
            end;
        end;

        reader.read_exact(directory_count, SizeOf(directory_count));

        if directory_count > nc_sync_max_directory_count then
        begin
            raise Exception.Create(
                'Sync state contains too many directories.');
        end;

        directories.reserve(Integer(directory_count));

        for index := 1 to directory_count do
        begin
            nc_validate_state_path(reader.read_string(
                nc_max_relative_path_bytes), normalized_path);

            if files.contains(normalized_path) then
            begin
                raise Exception.Create(
                    'Sync state path is both a file and a directory.');
            end;

            if not directories.add_if_absent(normalized_path) then
            begin
                raise Exception.Create(
                    'Sync state contains duplicate directory paths.');
            end;
        end;

        if reader.remaining <> 0 then
        begin
            raise Exception.Create('Sync state file has trailing data.');
        end;
    finally
        reader.Free;
        state_stream.Free;
    end;
end;

procedure Tnc_sync_state_store.load_legacy_json_map(state_path : string;
    files : Tnc_string_map; directories : Tnc_string_map;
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

        files.reserve(file_array.Count);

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

                if not files.add_if_absent(normalized_path, state_item) then
                begin
                    raise Exception.Create(
                        'Legacy sync state contains duplicate file paths.');
                end;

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

            directories.reserve(directory_array.Count);

            for index := 0 to directory_array.Count - 1 do
            begin
                if directory_array[index].JSONType <> jtString then
                begin
                    raise Exception.Create(
                        'Legacy sync state directory entry is invalid.');
                end;

                nc_validate_state_path(directory_array.Strings[index],
                    normalized_path);

                if files.contains(normalized_path) then
                begin
                    raise Exception.Create(
                        'Sync state path is both a file and a directory.');
                end;

                if not directories.add_if_absent(normalized_path) then
                begin
                    raise Exception.Create(
                        'Legacy sync state contains duplicate directory paths.');
                end;
            end;
        end;
    finally
        data.Free;
    end;
end;

procedure Tnc_sync_state_store.load_map(state_path : string;
    binding_json_path : string; legacy_json_path : string;
    files : Tnc_string_map; directories : Tnc_string_map;
    out change_cursor : string);
var
    migrated_path : string;
begin
    if (files.count <> 0) or (directories.count <> 0) then
    begin
        raise Exception.Create('Sync state destination must be empty.');
    end;

    change_cursor := '';
    migrated_path := '';
    try
        if FileExists(state_path) then
        begin
            nc_assert_path_has_no_links(state_path);
            load_binary_map(state_path, files, directories, change_cursor);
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
        load_legacy_json_map(migrated_path, files, directories, change_cursor);
        save_map(state_path, files, directories, change_cursor);
        nc_delete_file_checked(migrated_path);
    except
        nc_clear_state_map(files);
        directories.clear;
        change_cursor := '';
        raise;
    end;
end;

procedure Tnc_sync_state_store.load(state_path : string;
    binding_json_path : string; legacy_json_path : string;
    files : TStringList; directories : TStringList;
    out change_cursor : string);
var
    directories_map : Tnc_string_map;
    directories_sorted : Boolean;
    files_map : Tnc_string_map;
    files_sorted : Boolean;
begin
    if (files.Count <> 0) or (directories.Count <> 0) then
    begin
        raise Exception.Create('Sync state destination must be empty.');
    end;

    files_sorted := files.Sorted;
    directories_sorted := directories.Sorted;
    files_map := Tnc_string_map.create(true);
    directories_map := Tnc_string_map.create(false);
    try
        load_map(state_path, binding_json_path, legacy_json_path, files_map,
            directories_map, change_cursor);
        files_map.to_sorted_list(files);
        files_map.owns_objects := false;
        directories_map.to_sorted_list(directories);

        if files_sorted then
        begin
            files.Sorted := true;
        end;

        if directories_sorted then
        begin
            directories.Sorted := true;
        end;
    except
        nc_clear_state_items(files);
        directories.Clear;
        change_cursor := '';
        files_map.Free;
        directories_map.Free;
        raise;
    end;

    files_map.Free;
    directories_map.Free;
end;

procedure Tnc_sync_state_store.save_sorted(state_path : string;
    sorted_files : TStringList; sorted_directories : TStringList;
    files_lookup : Tnc_string_map; change_cursor : string);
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
    writer : Tnc_buffered_state_writer;
begin
    if (sorted_files.Count > nc_sync_max_file_count) or
        (sorted_directories.Count > nc_sync_max_directory_count) or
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
    writer := nil;
    try
        temp_stream := TFileStream.Create(temp_path, fmCreate, 384);
        writer := Tnc_buffered_state_writer.create(temp_stream);
        writer.write_bytes(Pointer(nc_sync_state_magic)^,
            Length(nc_sync_state_magic));

        if f_binding_id <> '' then
        begin
            identity_kind := nc_sync_state_binding_identity;
            writer.write_bytes(identity_kind, SizeOf(identity_kind));
            writer.write_string(f_instance_id, 64);
            writer.write_string(f_account_id, 64);
            writer.write_string(f_binding_id, 64);
        end
        else
        begin
            identity_kind := nc_sync_state_url_identity;
            writer.write_bytes(identity_kind, SizeOf(identity_kind));
            writer.write_string(f_server_url, 2048);
        end;

        writer.write_string(change_cursor, 96);
        file_count := sorted_files.Count;
        writer.write_bytes(file_count, SizeOf(file_count));

        for index := 0 to sorted_files.Count - 1 do
        begin
            state_item := Tnc_sync_state_item(sorted_files.Objects[index]);
            nc_validate_state_path(state_item.relative_path,
                normalized_path);

            if (normalized_path <> sorted_files[index]) or
                (state_item.size < 0) or
                (not nc_is_sha256_hex(state_item.content_hash)) then
            begin
                raise Exception.Create('Sync state entry is invalid.');
            end;

            writer.write_string(state_item.relative_path,
                nc_max_relative_path_bytes);
            writer.write_bytes(state_item.size, SizeOf(state_item.size));
            writer.write_bytes(state_item.modified,
                SizeOf(state_item.modified));
            writer.write_string(LowerCase(state_item.content_hash), 64);
        end;

        directory_count := sorted_directories.Count;
        writer.write_bytes(directory_count, SizeOf(directory_count));

        for index := 0 to sorted_directories.Count - 1 do
        begin
            nc_validate_state_path(sorted_directories[index], normalized_path);

            if files_lookup.contains(normalized_path) then
            begin
                raise Exception.Create(
                    'Sync state path is both a file and a directory.');
            end;

            writer.write_string(normalized_path, nc_max_relative_path_bytes);
        end;

        writer.flush;
        FreeAndNil(writer);

        if not FileFlush(temp_stream.Handle) then
        begin
            raise Exception.Create('Unable to flush sync state file.');
        end;

        FreeAndNil(temp_stream);
        nc_atomic_replace_file(temp_path, state_path);
        temp_path := '';
    finally
        writer.Free;
        temp_stream.Free;

        if (temp_path <> '') and nc_path_exists(temp_path) then
        begin
            SysUtils.DeleteFile(temp_path);
        end;
    end;
end;

procedure Tnc_sync_state_store.save_map(state_path : string;
    files : Tnc_string_map; directories : Tnc_string_map;
    change_cursor : string);
var
    sorted_directories : TStringList;
    sorted_files : TStringList;
begin
    sorted_files := TStringList.Create;
    sorted_directories := TStringList.Create;
    try
        files.to_sorted_list(sorted_files);
        directories.to_sorted_list(sorted_directories);
        save_sorted(state_path, sorted_files, sorted_directories, files,
            change_cursor);
    finally
        sorted_directories.Free;
        sorted_files.Free;
    end;
end;

procedure Tnc_sync_state_store.save(state_path : string;
    files : TStringList; directories : TStringList;
    change_cursor : string);
var
    files_lookup : Tnc_string_map;
    index : Integer;
begin
    files_lookup := Tnc_string_map.create(false, files.Count);
    try
        for index := 0 to files.Count - 1 do
        begin
            if not files_lookup.add_if_absent(files[index],
                files.Objects[index]) then
            begin
                raise Exception.Create(
                    'Sync state contains duplicate file paths.');
            end;
        end;

        save_sorted(state_path, files, directories, files_lookup,
            change_cursor);
    finally
        files_lookup.Free;
    end;
end;

end.
