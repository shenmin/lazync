unit nc_upload_manager;

{$mode objfpc}{$H+}
{$codepage utf8}

interface

uses
    Classes,
    SyncObjs,
    nc_file_library,
    nc_hash,
    nc_string_map;

const
    nc_default_upload_retention_seconds = Int64(7) * 24 * 60 * 60;

type
    Tnc_upload_status = record
        upload_id : string;
        account_id : string;
        relative_path : string;
        size : Int64;
        content_hash : string;
        expected_current_hash : string;
        chunk_size : Int64;
        received_bytes : Int64;
        created_unix : Int64;
        updated_unix : Int64;
    end;

    Tnc_upload_maintenance_status = record
        retention_seconds : Int64;
        active_sessions : Integer;
        active_received_bytes : Int64;
        expired_cleaned_total : Int64;
        corrupt_cleaned_total : Int64;
        cancelled_total : Int64;
        orphan_parts_cleaned_total : Int64;
        reclaimed_bytes_total : Int64;
        last_cleanup_unix : Int64;
    end;

    Tnc_upload_manager = class
    private
        f_cancelled_total : Int64;
        f_corrupt_cleaned_total : Int64;
        f_expired_cleaned_total : Int64;
        f_last_cleanup_unix : Int64;
        f_library : Tnc_file_library;
        f_lock : TCriticalSection;
        f_max_chunk_bytes : Int64;
        f_max_file_bytes : Int64;
        f_orphan_parts_cleaned_total : Int64;
        f_reclaimed_bytes_total : Int64;
        f_retention_seconds : Int64;
        f_sessions : Tnc_string_map;
        f_uploads_path : string;
        function build_maintenance_status_unlocked : Tnc_upload_maintenance_status;
        procedure cleanup_orphan_parts_unlocked(out cleaned_count : Int64;
            out reclaimed_bytes : Int64);
        procedure cleanup_stale_sessions_unlocked(now_unix : Int64;
            out cleaned_count : Int64; out reclaimed_bytes : Int64);
        function find_session_unlocked(upload_id : string) : TObject;
        procedure free_sessions_unlocked;
        function load_session_unlocked(upload_id : string;
            now_unix : Int64; out was_expired : Boolean) : TObject;
        procedure load_sessions_unlocked;
        function manifest_path_unlocked(upload_id : string) : string;
        function part_path_unlocked(upload_id : string) : string;
        function remove_session_at_unlocked(index : Integer) : Int64;
        function remove_session_by_id_unlocked(upload_id : string) : Int64;
        procedure save_session_unlocked(session_object : TObject);
        function session_status_unlocked(session_object : TObject) : Tnc_upload_status;
        procedure validate_owner_unlocked(session_object : TObject;
            account_id : string);
    public
        constructor create(file_library : Tnc_file_library;
            max_file_bytes : Int64; max_chunk_bytes : Int64;
            retention_seconds : Int64 = nc_default_upload_retention_seconds);
        destructor destroy; override;
        procedure initialize;
        function get_maintenance_status : Tnc_upload_maintenance_status;
        function run_maintenance(force_sweep : Boolean;
            out swept_expired : Int64; out swept_orphans : Int64;
            out swept_reclaimed_bytes : Int64) : Tnc_upload_maintenance_status;
        function start_upload(account_id : string; relative_path : string;
            size : Int64; content_hash : string;
            expected_current_hash : string;
            out status : Tnc_upload_status) : Boolean;
        function get_status(account_id : string; upload_id : string;
            out status : Tnc_upload_status) : Boolean;
        procedure write_chunk(account_id : string; upload_id : string;
            offset : Int64; content : RawByteString; content_hash : string;
            out status : Tnc_upload_status);
        function commit_upload(account_id : string; upload_id : string;
            out status : Tnc_upload_status; out created : Boolean) : Int64;
        procedure cancel_upload(account_id : string; upload_id : string);

        property uploads_path : string read f_uploads_path;
        property retention_seconds : Int64 read f_retention_seconds;
    end;

implementation

uses
    DateUtils,
    fpjson,
    jsonparser,
    SysUtils,
    nc_error_codes,
    nc_errors,
    nc_file_ops;

const
    { Format 2 adds the running SHA-256 state of the received prefix, so a
      commit only checks the digest and renames the part file. }
    nc_upload_manifest_format = 2;
    nc_max_active_uploads = 1024;
    nc_max_upload_manifest_bytes = 65536;
    nc_upload_maintenance_interval_seconds = 60;

type
    Tnc_upload_session = class
    public
        value : Tnc_upload_status;
        context : Tnc_sha256_context;
    end;

function nc_upload_now_unix : Int64;
begin
    result := DateTimeToUnix(Now, false);
end;

function nc_upload_id_valid(value : string) : Boolean;
var
    index : Integer;
begin
    result := Length(value) = 32;

    for index := 1 to Length(value) do
    begin
        if not (value[index] in ['0'..'9', 'a'..'f']) then
        begin
            result := false;
            exit;
        end;
    end;
end;

function nc_part_file_size(const path : string) : Int64;
var
    stream : TFileStream;
begin
    result := 0;

    if not FileExists(path) then
    begin
        exit;
    end;

    try
        stream := TFileStream.Create(path, fmOpenRead or fmShareDenyNone);
        try
            result := stream.Size;
        finally
            stream.Free;
        end;
    except
        result := 0;
    end;
end;

constructor Tnc_upload_manager.create(file_library : Tnc_file_library;
    max_file_bytes : Int64; max_chunk_bytes : Int64;
    retention_seconds : Int64);
begin
    inherited Create;

    if not Assigned(file_library) then
    begin
        raise Exception.Create('Upload manager requires a file library.');
    end;

    if retention_seconds < 1 then
    begin
        raise Exception.Create(
            'Upload session retention must be at least one second.');
    end;

    f_library := file_library;
    f_max_file_bytes := max_file_bytes;
    f_max_chunk_bytes := max_chunk_bytes;
    f_retention_seconds := retention_seconds;
    f_cancelled_total := 0;
    f_corrupt_cleaned_total := 0;
    f_expired_cleaned_total := 0;
    f_orphan_parts_cleaned_total := 0;
    f_reclaimed_bytes_total := 0;
    f_last_cleanup_unix := 0;
    f_uploads_path := nc_join_path(f_library.meta_path, 'uploads');
    f_lock := TCriticalSection.Create;
    f_sessions := Tnc_string_map.create(true);
end;

destructor Tnc_upload_manager.destroy;
begin
    f_lock.Acquire;
    try
        free_sessions_unlocked;
    finally
        f_lock.Release;
    end;

    f_sessions.Free;
    f_lock.Free;
    inherited Destroy;
end;

procedure Tnc_upload_manager.free_sessions_unlocked;
begin
    f_sessions.clear;
end;

function Tnc_upload_manager.manifest_path_unlocked(
    upload_id : string) : string;
begin
    result := nc_join_path(f_uploads_path, upload_id + '.json');
end;

function Tnc_upload_manager.part_path_unlocked(upload_id : string) : string;
begin
    result := nc_join_path(f_uploads_path, upload_id + '.part');
end;

function Tnc_upload_manager.find_session_unlocked(
    upload_id : string) : TObject;
begin
    result := nil;

    if not nc_upload_id_valid(upload_id) then
    begin
        exit;
    end;

    f_sessions.try_get_object(upload_id, result);
end;

function Tnc_upload_manager.session_status_unlocked(
    session_object : TObject) : Tnc_upload_status;
begin
    result := Tnc_upload_session(session_object).value;
end;

procedure Tnc_upload_manager.validate_owner_unlocked(
    session_object : TObject; account_id : string);
begin
    if not Assigned(session_object) then
    begin
        nc_raise_error(nc_error_not_found, 'Upload session not found.', 404);
    end;

    if Tnc_upload_session(session_object).value.account_id <> account_id then
    begin
        nc_raise_error(nc_error_not_found, 'Upload session not found.', 404);
    end;
end;

procedure Tnc_upload_manager.save_session_unlocked(session_object : TObject);
var
    json : TJSONObject;
    session : Tnc_upload_session;
begin
    session := Tnc_upload_session(session_object);
    json := TJSONObject.Create;
    try
        json.Add('format', nc_upload_manifest_format);
        json.Add('upload_id', session.value.upload_id);
        json.Add('account_id', session.value.account_id);
        json.Add('path', session.value.relative_path);
        json.Add('size', session.value.size);
        json.Add('sha256', session.value.content_hash);
        json.Add('expected_current_hash',
            session.value.expected_current_hash);
        json.Add('chunk_size', session.value.chunk_size);
        json.Add('received_bytes', session.value.received_bytes);
        json.Add('hash_state', nc_sha256_context_to_text(session.context));
        json.Add('created_unix', session.value.created_unix);
        json.Add('updated_unix', session.value.updated_unix);
        nc_write_string_file_atomic(manifest_path_unlocked(
            session.value.upload_id), f_library.tmp_path,
            RawByteString(json.AsJSON));
    finally
        json.Free;
    end;
end;

function Tnc_upload_manager.remove_session_at_unlocked(index : Integer) : Int64;
var
    part_path : string;
    session : Tnc_upload_session;
begin
    session := Tnc_upload_session(f_sessions.object_at(index));
    part_path := part_path_unlocked(session.value.upload_id);
    result := nc_part_file_size(part_path);
    nc_delete_file_checked(manifest_path_unlocked(session.value.upload_id));
    nc_delete_file_checked(part_path);
    f_sessions.delete_at(index);
end;

function Tnc_upload_manager.remove_session_by_id_unlocked(
    upload_id : string) : Int64;
var
    index : Integer;
begin
    index := f_sessions.index_of(upload_id);

    if index < 0 then
    begin
        result := 0;
        exit;
    end;

    result := remove_session_at_unlocked(index);
end;

function Tnc_upload_manager.load_session_unlocked(upload_id : string;
    now_unix : Int64; out was_expired : Boolean) : TObject;
var
    data : TJSONData;
    file_content : RawByteString;
    file_stream : TFileStream;
    manifest_path : string;
    part_exists : Boolean;
    session : Tnc_upload_session;
begin
    result := nil;
    was_expired := false;
    session := nil;
    data := nil;
    file_stream := nil;
    manifest_path := manifest_path_unlocked(upload_id);
    try
        try
            if not nc_upload_id_valid(upload_id) then
            begin
                exit;
            end;

            file_stream := TFileStream.Create(manifest_path,
                fmOpenRead or fmShareDenyWrite);

            if (file_stream.Size < 1) or
                (file_stream.Size > nc_max_upload_manifest_bytes) then
            begin
                exit;
            end;

            SetLength(file_content, file_stream.Size);
            file_stream.ReadBuffer(Pointer(file_content)^,
                file_stream.Size);
            FreeAndNil(file_stream);
            SetCodePage(file_content, CP_UTF8, false);
            data := GetJSON(UTF8String(file_content));

            if not (data is TJSONObject) then
            begin
                exit;
            end;

            session := Tnc_upload_session.Create;
            session.value.upload_id := TJSONObject(data).Get(
                'upload_id', '');
            session.value.account_id := TJSONObject(data).Get(
                'account_id', '');
            session.value.relative_path := TJSONObject(data).Get(
                'path', '');
            session.value.size := TJSONObject(data).Get('size', Int64(-1));
            session.value.content_hash := LowerCase(TJSONObject(data).Get(
                'sha256', ''));
            session.value.expected_current_hash := LowerCase(
                TJSONObject(data).Get('expected_current_hash', ''));
            session.value.chunk_size := TJSONObject(data).Get(
                'chunk_size', Int64(0));
            session.value.received_bytes := TJSONObject(data).Get(
                'received_bytes', Int64(-1));
            session.value.created_unix := TJSONObject(data).Get(
                'created_unix', Int64(0));
            session.value.updated_unix := TJSONObject(data).Get(
                'updated_unix', Int64(0));

            { Older manifests carry no hash state; those uploads restart. }
            if not nc_sha256_context_from_text(TJSONObject(data).Get(
                'hash_state', ''), session.context) then
            begin
                exit;
            end;

            if (TJSONObject(data).Get('format', 0) <>
                nc_upload_manifest_format) or
                (session.value.upload_id <> upload_id) or
                (session.value.account_id = '') or
                (session.value.relative_path = '') or
                (session.value.size < 0) or
                (session.value.size > f_max_file_bytes) or
                (not nc_is_sha256_hex(session.value.content_hash)) or
                ((session.value.expected_current_hash <> '') and
                (session.value.expected_current_hash <> '!absent') and
                (not nc_is_sha256_hex(
                session.value.expected_current_hash))) or
                (session.value.chunk_size <> f_max_chunk_bytes) or
                (session.value.received_bytes < 0) or
                (session.value.received_bytes > session.value.size) or
                (Int64(session.context.total_len) <>
                session.value.received_bytes) or
                (session.value.updated_unix <= 0) then
            begin
                exit;
            end;

            if now_unix - session.value.updated_unix > f_retention_seconds then
            begin
                was_expired := true;
                exit;
            end;

            part_exists := FileExists(part_path_unlocked(upload_id));

            if part_exists then
            begin
                file_stream := TFileStream.Create(
                    part_path_unlocked(upload_id),
                    fmOpenReadWrite or fmShareDenyWrite);

                if file_stream.Size < session.value.received_bytes then
                begin
                    exit;
                end;

                if file_stream.Size > session.value.received_bytes then
                begin
                    file_stream.Size := session.value.received_bytes;
                end;

                FreeAndNil(file_stream);
            end
            else if (session.value.received_bytes <>
                session.value.size) or
                (not f_library.file_matches(session.value.relative_path,
                session.value.size, session.value.content_hash)) then
            begin
                exit;
            end;

            result := session;
            session := nil;
        except
            result := nil;
        end;
    finally
        file_stream.Free;
        data.Free;
        session.Free;
    end;
end;

procedure Tnc_upload_manager.cleanup_orphan_parts_unlocked(
    out cleaned_count : Int64; out reclaimed_bytes : Int64);
var
    part_path : string;
    part_size : Int64;
    search_rec : TSearchRec;
    upload_id : string;
begin
    cleaned_count := 0;
    reclaimed_bytes := 0;

    if FindFirst(IncludeTrailingPathDelimiter(f_uploads_path) + '*.part',
        faAnyFile, search_rec) <> 0 then
    begin
        exit;
    end;

    try
        repeat
            if (search_rec.Attr and faDirectory) <> 0 then
            begin
                continue;
            end;

            upload_id := ChangeFileExt(search_rec.Name, '');

            if nc_upload_id_valid(upload_id) and
                (not f_sessions.contains(upload_id)) then
            begin
                part_path := part_path_unlocked(upload_id);
                part_size := nc_part_file_size(part_path);
                nc_delete_file_checked(part_path);
                Inc(cleaned_count);
                Inc(reclaimed_bytes, part_size);
                Inc(f_orphan_parts_cleaned_total);
                Inc(f_reclaimed_bytes_total, part_size);
            end;
        until FindNext(search_rec) <> 0;
    finally
        FindClose(search_rec);
    end;
end;

procedure Tnc_upload_manager.cleanup_stale_sessions_unlocked(
    now_unix : Int64; out cleaned_count : Int64; out reclaimed_bytes : Int64);
var
    index : Integer;
    part_size : Int64;
    session : Tnc_upload_session;
begin
    cleaned_count := 0;
    reclaimed_bytes := 0;

    for index := f_sessions.count - 1 downto 0 do
    begin
        session := Tnc_upload_session(f_sessions.object_at(index));

        if now_unix - session.value.updated_unix > f_retention_seconds then
        begin
            part_size := remove_session_at_unlocked(index);
            Inc(cleaned_count);
            Inc(reclaimed_bytes, part_size);
            Inc(f_expired_cleaned_total);
            Inc(f_reclaimed_bytes_total, part_size);
        end;
    end;

    f_last_cleanup_unix := now_unix;
end;

function Tnc_upload_manager.build_maintenance_status_unlocked : Tnc_upload_maintenance_status;
var
    index : Integer;
    session : Tnc_upload_session;
begin
    result.retention_seconds := f_retention_seconds;
    result.active_sessions := f_sessions.count;
    result.active_received_bytes := 0;

    for index := 0 to f_sessions.count - 1 do
    begin
        session := Tnc_upload_session(f_sessions.object_at(index));
        Inc(result.active_received_bytes, session.value.received_bytes);
    end;

    result.expired_cleaned_total := f_expired_cleaned_total;
    result.corrupt_cleaned_total := f_corrupt_cleaned_total;
    result.cancelled_total := f_cancelled_total;
    result.orphan_parts_cleaned_total := f_orphan_parts_cleaned_total;
    result.reclaimed_bytes_total := f_reclaimed_bytes_total;
    result.last_cleanup_unix := f_last_cleanup_unix;
end;

procedure Tnc_upload_manager.load_sessions_unlocked;
var
    cleaned_orphans : Int64;
    index : Integer;
    now_unix : Int64;
    orphan_bytes : Int64;
    part_path : string;
    part_size : Int64;
    search_rec : TSearchRec;
    session : TObject;
    upload_id : string;
    was_expired : Boolean;
begin
    free_sessions_unlocked;
    now_unix := nc_upload_now_unix;

    if FindFirst(IncludeTrailingPathDelimiter(f_uploads_path) + '*.json',
        faAnyFile, search_rec) = 0 then
    begin
        try
            repeat
                upload_id := ChangeFileExt(search_rec.Name, '');

                if (search_rec.Attr and faDirectory) <> 0 then
                begin
                    continue;
                end;

                session := load_session_unlocked(upload_id, now_unix,
                    was_expired);

                if Assigned(session) then
                begin
                    f_sessions.put(upload_id, session);
                end
                else if nc_upload_id_valid(upload_id) then
                begin
                    part_path := part_path_unlocked(upload_id);
                    part_size := nc_part_file_size(part_path);
                    nc_delete_file_checked(manifest_path_unlocked(upload_id));
                    nc_delete_file_checked(part_path);
                    Inc(f_reclaimed_bytes_total, part_size);

                    if was_expired then
                    begin
                        Inc(f_expired_cleaned_total);
                    end
                    else
                    begin
                        Inc(f_corrupt_cleaned_total);
                    end;
                end;
            until FindNext(search_rec) <> 0;
        finally
            FindClose(search_rec);
        end;
    end;

    for index := f_sessions.count - 1 downto nc_max_active_uploads do
    begin
        part_size := remove_session_at_unlocked(index);
        Inc(f_expired_cleaned_total);
        Inc(f_reclaimed_bytes_total, part_size);
    end;

    cleanup_orphan_parts_unlocked(cleaned_orphans, orphan_bytes);
    f_last_cleanup_unix := now_unix;
end;

procedure Tnc_upload_manager.initialize;
begin
    f_lock.Acquire;
    try
        nc_ensure_directory(f_uploads_path);
        nc_assert_path_has_no_links(f_uploads_path);
        load_sessions_unlocked;
    finally
        f_lock.Release;
    end;
end;

function Tnc_upload_manager.get_maintenance_status : Tnc_upload_maintenance_status;
begin
    f_lock.Acquire;
    try
        result := build_maintenance_status_unlocked;
    finally
        f_lock.Release;
    end;
end;

function Tnc_upload_manager.run_maintenance(force_sweep : Boolean;
    out swept_expired : Int64; out swept_orphans : Int64;
    out swept_reclaimed_bytes : Int64) : Tnc_upload_maintenance_status;
var
    expired_bytes : Int64;
    now_unix : Int64;
    orphan_bytes : Int64;
begin
    swept_expired := 0;
    swept_orphans := 0;
    swept_reclaimed_bytes := 0;
    f_lock.Acquire;
    try
        now_unix := nc_upload_now_unix;

        if force_sweep or
            (now_unix - f_last_cleanup_unix >=
            nc_upload_maintenance_interval_seconds) then
        begin
            cleanup_stale_sessions_unlocked(now_unix, swept_expired,
                expired_bytes);
            cleanup_orphan_parts_unlocked(swept_orphans, orphan_bytes);
            swept_reclaimed_bytes := expired_bytes + orphan_bytes;
        end;

        result := build_maintenance_status_unlocked;
    finally
        f_lock.Release;
    end;
end;

function Tnc_upload_manager.start_upload(account_id : string;
    relative_path : string; size : Int64; content_hash : string;
    expected_current_hash : string; out status : Tnc_upload_status) : Boolean;
var
    already_committed : Boolean;
    cleaned_count : Int64;
    cleaned_bytes : Int64;
    file_stream : TFileStream;
    index : Integer;
    now_unix : Int64;
    session : Tnc_upload_session;
begin
    result := false;
    content_hash := LowerCase(Trim(content_hash));
    expected_current_hash := LowerCase(Trim(expected_current_hash));

    if (size < 0) or (size > f_max_file_bytes) then
    begin
        nc_raise_error(nc_error_payload_too_large,
            'File size exceeds the configured limit.', 413);
    end;

    if not nc_is_sha256_hex(content_hash) then
    begin
        nc_raise_error(nc_error_bad_request,
            'File hash must be a hexadecimal SHA-256 value.', 400);
    end;

    if (expected_current_hash <> '') and
        (expected_current_hash <> '!absent') and
        (not nc_is_sha256_hex(expected_current_hash)) then
    begin
        nc_raise_error(nc_error_bad_request,
            'Expected current hash is invalid.', 400);
    end;

    f_lock.Acquire;
    try
        now_unix := nc_upload_now_unix;
        cleanup_stale_sessions_unlocked(now_unix, cleaned_count, cleaned_bytes);

        for index := 0 to f_sessions.count - 1 do
        begin
            session := Tnc_upload_session(f_sessions.object_at(index));

            if (session.value.account_id = account_id) and
                (session.value.relative_path = relative_path) and
                (session.value.size = size) and
                (session.value.content_hash = content_hash) and
                (session.value.expected_current_hash =
                expected_current_hash) then
            begin
                status := session.value;
                exit;
            end;
        end;

        if f_sessions.count >= nc_max_active_uploads then
        begin
            nc_raise_error(nc_error_conflict,
                'Too many resumable uploads are active.', 409);
        end;

        already_committed := f_library.file_matches(relative_path, size,
            content_hash);
        session := Tnc_upload_session.Create;
        try
            session.value.upload_id := nc_make_unique_id;
            session.value.account_id := account_id;
            session.value.relative_path := relative_path;
            session.value.size := size;
            session.value.content_hash := content_hash;
            session.value.expected_current_hash := expected_current_hash;
            session.value.chunk_size := f_max_chunk_bytes;
            nc_sha256_init(session.context);

            if already_committed then
            begin
                { Nothing will be received; record the final length so the
                  manifest stays consistent. }
                session.value.received_bytes := size;
                session.context.total_len := QWord(size);
                session.context.buffer_len := Integer(size mod 64);
            end
            else
            begin
                session.value.received_bytes := 0;
            end;

            session.value.created_unix := now_unix;
            session.value.updated_unix := now_unix;

            if not already_committed then
            begin
                file_stream := TFileStream.Create(part_path_unlocked(
                    session.value.upload_id), fmCreate, 384);
                try
                    if not FileFlush(file_stream.Handle) then
                    begin
                        nc_raise_error(nc_error_storage_failure,
                            'Unable to initialize upload storage.');
                    end;
                finally
                    file_stream.Free;
                end;
            end;

            save_session_unlocked(session);
            f_sessions.put(session.value.upload_id, session);
            status := session.value;
            session := nil;
            result := true;
        finally
            if Assigned(session) then
            begin
                nc_delete_file_checked(part_path_unlocked(
                    session.value.upload_id));
                nc_delete_file_checked(manifest_path_unlocked(
                    session.value.upload_id));
            end;

            session.Free;
        end;
    finally
        f_lock.Release;
    end;
end;

function Tnc_upload_manager.get_status(account_id : string;
    upload_id : string; out status : Tnc_upload_status) : Boolean;
var
    cleaned_bytes : Int64;
    cleaned_count : Int64;
    session_object : TObject;
begin
    f_lock.Acquire;
    try
        cleanup_stale_sessions_unlocked(nc_upload_now_unix, cleaned_count,
            cleaned_bytes);
        session_object := find_session_unlocked(LowerCase(Trim(upload_id)));
        validate_owner_unlocked(session_object, account_id);
        status := session_status_unlocked(session_object);
        result := true;
    finally
        f_lock.Release;
    end;
end;

procedure Tnc_upload_manager.write_chunk(account_id : string;
    upload_id : string; offset : Int64; content : RawByteString;
    content_hash : string; out status : Tnc_upload_status);
var
    actual_hash : string;
    cleaned_bytes : Int64;
    cleaned_count : Int64;
    file_stream : TFileStream;
    old_context : Tnc_sha256_context;
    old_received : Int64;
    session : Tnc_upload_session;
    session_object : TObject;
begin
    content_hash := LowerCase(Trim(content_hash));

    if not nc_is_sha256_hex(content_hash) then
    begin
        nc_raise_error(nc_error_bad_request,
            'Chunk hash must be a hexadecimal SHA-256 value.', 400);
    end;

    if (Length(content) < 1) or (Length(content) > f_max_chunk_bytes) then
    begin
        nc_raise_error(nc_error_payload_too_large,
            'Chunk size exceeds the configured limit.', 413);
    end;

    actual_hash := nc_sha256_string(content);

    if actual_hash <> content_hash then
    begin
        nc_raise_error(nc_error_hash_mismatch,
            'Chunk hash does not match its content.', 422);
    end;

    f_lock.Acquire;
    try
        cleanup_stale_sessions_unlocked(nc_upload_now_unix, cleaned_count,
            cleaned_bytes);
        session_object := find_session_unlocked(LowerCase(Trim(upload_id)));
        validate_owner_unlocked(session_object, account_id);
        session := Tnc_upload_session(session_object);

        if offset <> session.value.received_bytes then
        begin
            nc_raise_error(nc_error_conflict,
                'Chunk offset does not match the resumable upload position.',
                409);
        end;

        if Int64(Length(content)) > session.value.size - offset then
        begin
            nc_raise_error(nc_error_payload_too_large,
                'Chunk exceeds the declared file size.', 413);
        end;

        file_stream := TFileStream.Create(part_path_unlocked(upload_id),
            fmOpenReadWrite or fmShareDenyWrite);
        try
            if file_stream.Size <> offset then
            begin
                nc_raise_error(nc_error_storage_failure,
                    'Upload storage position is inconsistent.');
            end;

            file_stream.Position := offset;
            file_stream.WriteBuffer(Pointer(content)^, Length(content));

            if not FileFlush(file_stream.Handle) then
            begin
                file_stream.Size := offset;
                nc_raise_error(nc_error_storage_failure,
                    'Unable to flush uploaded chunk.');
            end;

            old_received := session.value.received_bytes;
            old_context := session.context;
            nc_sha256_update(session.context, PByte(Pointer(content)),
                Length(content));
            session.value.received_bytes := file_stream.Size;
            session.value.updated_unix := nc_upload_now_unix;

            try
                save_session_unlocked(session);
            except
                file_stream.Size := old_received;
                session.value.received_bytes := old_received;
                session.context := old_context;
                raise;
            end;
        finally
            file_stream.Free;
        end;

        status := session.value;
    finally
        f_lock.Release;
    end;
end;

function Tnc_upload_manager.commit_upload(account_id : string;
    upload_id : string; out status : Tnc_upload_status;
    out created : Boolean) : Int64;
var
    cleaned_bytes : Int64;
    cleaned_count : Int64;
    file_stream : TFileStream;
    part_size : Int64;
    session : Tnc_upload_session;
    session_object : TObject;
begin
    f_lock.Acquire;
    try
        cleanup_stale_sessions_unlocked(nc_upload_now_unix, cleaned_count,
            cleaned_bytes);
        upload_id := LowerCase(Trim(upload_id));
        session_object := find_session_unlocked(upload_id);
        validate_owner_unlocked(session_object, account_id);
        session := Tnc_upload_session(session_object);
        status := session.value;

        if session.value.received_bytes <> session.value.size then
        begin
            nc_raise_error(nc_error_conflict,
                'Upload is incomplete.', 409);
        end;

        created := not f_library.file_exists(session.value.relative_path);

        if not created then
        begin
            if f_library.file_matches(session.value.relative_path,
                session.value.size, session.value.content_hash) then
            begin
                result := session.value.size;
                part_size := remove_session_by_id_unlocked(upload_id);
                Inc(f_reclaimed_bytes_total, part_size);
                exit;
            end;
        end;

        if not FileExists(part_path_unlocked(upload_id)) then
        begin
            remove_session_by_id_unlocked(upload_id);
            nc_raise_error(nc_error_conflict,
                'Previously committed file changed. Start a new upload.', 409);
        end;

        file_stream := TFileStream.Create(part_path_unlocked(upload_id),
            fmOpenRead or fmShareDenyWrite);
        try
            if file_stream.Size <> session.value.size then
            begin
                nc_raise_error(nc_error_storage_failure,
                    'Upload storage size is inconsistent.');
            end;
        finally
            file_stream.Free;
        end;

        { Every chunk was verified and folded into the running hash, so the
          part file is committed by renaming it instead of copying it. }
        if nc_sha256_final_hex(session.context) <> session.value.content_hash then
        begin
            part_size := remove_session_by_id_unlocked(upload_id);
            Inc(f_corrupt_cleaned_total);
            Inc(f_reclaimed_bytes_total, part_size);
            nc_raise_error(nc_error_hash_mismatch,
                'Uploaded content hash does not match.', 422);
        end;

        result := f_library.commit_prepared_file(session.value.relative_path,
            part_path_unlocked(upload_id), session.value.content_hash,
            session.value.expected_current_hash);

        remove_session_by_id_unlocked(upload_id);
    finally
        f_lock.Release;
    end;
end;

procedure Tnc_upload_manager.cancel_upload(account_id : string;
    upload_id : string);
var
    cleaned_bytes : Int64;
    cleaned_count : Int64;
    part_size : Int64;
    session_object : TObject;
begin
    f_lock.Acquire;
    try
        cleanup_stale_sessions_unlocked(nc_upload_now_unix, cleaned_count,
            cleaned_bytes);
        upload_id := LowerCase(Trim(upload_id));
        session_object := find_session_unlocked(upload_id);
        validate_owner_unlocked(session_object, account_id);
        part_size := remove_session_by_id_unlocked(upload_id);
        Inc(f_cancelled_total);
        Inc(f_reclaimed_bytes_total, part_size);
    finally
        f_lock.Release;
    end;
end;

end.
