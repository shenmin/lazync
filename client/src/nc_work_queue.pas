unit nc_work_queue;

{$mode objfpc}{$H+}
{$codepage utf8}

interface

uses
    Classes,
    SyncObjs,
    nc_string_map;

const
    nc_work_queue_max_persisted_items = 200000;

type
    Tnc_work_item_kind = (
        nc_work_upload,
        nc_work_download,
        nc_work_delete
    );

    Tnc_work_item_state = (
        nc_work_queued,
        nc_work_transferring,
        nc_work_backoff,
        nc_work_conflict,
        nc_work_cancelled,
        nc_work_ignored
    );

    Tnc_work_command_kind = (
        nc_work_cmd_retry,
        nc_work_cmd_cancel,
        nc_work_cmd_ignore
    );

    Tnc_work_command = record
        kind : Tnc_work_command_kind;
        item_id : string;
        relative_path : string;
    end;

    Tnc_work_item_snapshot = record
        item_id : string;
        relative_path : string;
        kind : Tnc_work_item_kind;
        state : Tnc_work_item_state;
        total_bytes : Int64;
        transferred_bytes : Int64;
        attempts : Integer;
        retry_at_unix : Int64;
        updated_unix : Int64;
        error_message : string;
        signature : string;
        remote_hash : string;
    end;

    Tnc_work_item_snapshots = array of Tnc_work_item_snapshot;

    Tnc_work_queue = class
    private
        f_account_id : string;
        f_binding_id : string;
        f_commands : array of Tnc_work_command;
        f_command_count : Integer;
        f_dirty : Boolean;
        f_id_to_path : Tnc_string_map;
        f_instance_id : string;
        f_items : Tnc_string_map;
        f_last_save_tick : QWord;
        f_lock : TCriticalSection;
        f_revision : QWord;
        f_server_url : string;
        f_skip_count : LongInt;
        procedure bump_revision_unlocked(mark_dirty : Boolean);
        function ensure_item_unlocked(const relative_path : string;
            kind : Tnc_work_item_kind) : TObject;
        procedure enqueue_command_unlocked(kind : Tnc_work_command_kind;
            const item_id : string; const relative_path : string);
        procedure remove_item_unlocked(const relative_path : string);
        procedure set_state_unlocked(entry_object : TObject;
            new_state : Tnc_work_item_state);
    public
        constructor create(server_url : string; instance_id : string = '';
            account_id : string = ''; binding_id : string = '');
        destructor destroy; override;
        procedure clear;
        procedure load(file_path : string;
            resumed_local_paths : Tnc_string_map;
            resumed_remote_paths : Tnc_string_map);
        procedure flush(file_path : string; force : Boolean);
        procedure mark_queued(const relative_path : string;
            kind : Tnc_work_item_kind; total_bytes : Int64;
            const signature : string; const remote_hash : string = '');
        procedure mark_transferring(const relative_path : string;
            kind : Tnc_work_item_kind; total_bytes : Int64;
            transferred_bytes : Int64; const signature : string;
            const remote_hash : string = '');
        procedure update_progress(const relative_path : string;
            transferred_bytes : Int64; total_bytes : Int64 = -1);
        procedure mark_backoff(const relative_path : string;
            kind : Tnc_work_item_kind; total_bytes : Int64;
            attempts : Integer; retry_delay_ms : QWord;
            is_conflict : Boolean; const error_message : string;
            const signature : string; const remote_hash : string = '');
        procedure mark_ignored(const relative_path : string;
            kind : Tnc_work_item_kind; total_bytes : Int64;
            const error_message : string; const signature : string;
            const remote_hash : string = '');
        procedure complete_path(const relative_path : string);
        procedure clear_if_queued_delete(const relative_path : string);
        function should_skip_version(const relative_path : string;
            const signature : string; const remote_hash : string = '') : Boolean;
        function request_retry(const id_or_path : string;
            out target_path : string) : Boolean;
        function request_cancel(const id_or_path : string;
            out target_path : string) : Boolean;
        function request_ignore(const id_or_path : string;
            out target_path : string) : Boolean;
        function pop_command(out command : Tnc_work_command) : Boolean;
        function snapshot(max_items : Integer;
            out total_count : Integer) : Tnc_work_item_snapshots;
        function find_snapshot(const id_or_path : string;
            out item : Tnc_work_item_snapshot) : Boolean;
        function count : Integer;
        function revision : QWord;
    end;

function nc_work_item_id_for_path(const relative_path : string) : string;

implementation

uses
    DateUtils,
    SysUtils,
    nc_file_ops,
    nc_hash,
    nc_path_rules;

const
    nc_work_queue_header = 'LAZYNC-QUEUE-1';
    nc_work_queue_buffer_bytes = 65536;
    nc_work_queue_save_interval_ms = 1000;
    nc_work_queue_max_file_bytes = 134217728;

type
    Tnc_work_item_entry = class
    public
        value : Tnc_work_item_snapshot;
    end;

    Tnc_queue_writer = class
    private
        f_buffer : array[0..nc_work_queue_buffer_bytes - 1] of Byte;
        f_position : Integer;
        f_stream : TStream;
    public
        constructor create(stream : TStream);
        procedure flush_buffer;
        procedure write_bytes(const data; count : Integer);
        procedure write_line(const text : RawByteString);
    end;

function nc_now_unix : Int64;
begin
    result := DateTimeToUnix(Now, false);
end;

function nc_sanitize_single_line(const value : string) : string;
var
    index : Integer;
begin
    result := Trim(value);

    for index := 1 to Length(result) do
    begin
        if (result[index] = #9) or (result[index] = #10) or
            (result[index] = #13) or (result[index] = #0) then
        begin
            result[index] := ' ';
        end;
    end;

    if Length(result) > 512 then
    begin
        SetLength(result, 512);
    end;
end;

function nc_work_item_id_for_path(const relative_path : string) : string;
begin
    result := Copy(nc_sha256_string(RawByteString('wq:' + relative_path)),
        1, 16);
end;

function nc_kind_to_code(kind : Tnc_work_item_kind) : string;
begin
    case kind of
        nc_work_upload:
            result := 'U';
        nc_work_download:
            result := 'D';
        nc_work_delete:
            result := 'X';
    end;
end;

function nc_code_to_kind(const code : string;
    out kind : Tnc_work_item_kind) : Boolean;
begin
    result := true;

    if code = 'U' then
    begin
        kind := nc_work_upload;
    end
    else if code = 'D' then
    begin
        kind := nc_work_download;
    end
    else if code = 'X' then
    begin
        kind := nc_work_delete;
    end
    else
    begin
        kind := nc_work_upload;
        result := false;
    end;
end;

function nc_state_to_code(state : Tnc_work_item_state) : string;
begin
    case state of
        nc_work_queued:
            result := 'Q';
        nc_work_transferring:
            result := 'T';
        nc_work_backoff:
            result := 'B';
        nc_work_conflict:
            result := 'F';
        nc_work_cancelled:
            result := 'C';
        nc_work_ignored:
            result := 'I';
    end;
end;

function nc_code_to_state(const code : string;
    out state : Tnc_work_item_state) : Boolean;
begin
    result := true;

    if code = 'Q' then
    begin
        state := nc_work_queued;
    end
    else if code = 'T' then
    begin
        state := nc_work_transferring;
    end
    else if code = 'B' then
    begin
        state := nc_work_backoff;
    end
    else if code = 'F' then
    begin
        state := nc_work_conflict;
    end
    else if code = 'C' then
    begin
        state := nc_work_cancelled;
    end
    else if code = 'I' then
    begin
        state := nc_work_ignored;
    end
    else
    begin
        state := nc_work_queued;
        result := false;
    end;
end;

constructor Tnc_queue_writer.create(stream : TStream);
begin
    inherited Create;
    f_stream := stream;
    f_position := 0;
end;

procedure Tnc_queue_writer.flush_buffer;
begin
    if f_position > 0 then
    begin
        f_stream.WriteBuffer(f_buffer[0], f_position);
        f_position := 0;
    end;
end;

procedure Tnc_queue_writer.write_bytes(const data; count : Integer);
var
    chunk : Integer;
    offset : Integer;
    source : PByte;
begin
    if count <= 0 then
    begin
        exit;
    end;

    source := @data;
    offset := 0;

    while offset < count do
    begin
        if f_position = nc_work_queue_buffer_bytes then
        begin
            flush_buffer;
        end;

        chunk := count - offset;

        if chunk > nc_work_queue_buffer_bytes - f_position then
        begin
            chunk := nc_work_queue_buffer_bytes - f_position;
        end;

        Move(source[offset], f_buffer[f_position], chunk);
        Inc(f_position, chunk);
        Inc(offset, chunk);
    end;
end;

procedure Tnc_queue_writer.write_line(const text : RawByteString);
const
    lf_byte : Byte = 10;
begin
    if Length(text) > 0 then
    begin
        write_bytes(Pointer(text)^, Length(text));
    end;

    write_bytes(lf_byte, 1);
end;

function nc_split_tab_field(const line : string; var cursor : Integer;
    out field : string) : Boolean;
var
    start_pos : Integer;
begin
    if cursor > Length(line) + 1 then
    begin
        field := '';
        result := false;
        exit;
    end;

    start_pos := cursor;

    while (cursor <= Length(line)) and (line[cursor] <> #9) do
    begin
        Inc(cursor);
    end;

    field := Copy(line, start_pos, cursor - start_pos);
    Inc(cursor);
    result := true;
end;

constructor Tnc_work_queue.create(server_url : string; instance_id : string;
    account_id : string; binding_id : string);
begin
    inherited Create;
    f_server_url := LowerCase(Trim(server_url));

    while (Length(f_server_url) > 0) and
        (f_server_url[Length(f_server_url)] = '/') do
    begin
        Delete(f_server_url, Length(f_server_url), 1);
    end;

    f_instance_id := LowerCase(Trim(instance_id));
    f_account_id := LowerCase(Trim(account_id));
    f_binding_id := LowerCase(Trim(binding_id));
    f_lock := TCriticalSection.Create;
    f_items := Tnc_string_map.create(true);
    f_id_to_path := Tnc_string_map.create(false);
    f_commands := nil;
    f_command_count := 0;
    f_dirty := false;
    f_last_save_tick := 0;
    f_revision := 1;
    f_skip_count := 0;
end;

destructor Tnc_work_queue.destroy;
begin
    f_id_to_path.Free;
    f_items.Free;
    f_lock.Free;
    inherited Destroy;
end;

procedure Tnc_work_queue.bump_revision_unlocked(mark_dirty : Boolean);
begin
    Inc(f_revision);

    if mark_dirty then
    begin
        f_dirty := true;
    end;
end;

function Tnc_work_queue.ensure_item_unlocked(const relative_path : string;
    kind : Tnc_work_item_kind) : TObject;
var
    entry : Tnc_work_item_entry;
    existing : TObject;
    item_id : string;
begin
    if f_items.try_get_object(relative_path, existing) then
    begin
        entry := Tnc_work_item_entry(existing);
        entry.value.kind := kind;
        result := entry;
        exit;
    end;

    if f_items.count = 0 then
    begin
        f_last_save_tick := 0;
    end;

    item_id := nc_work_item_id_for_path(relative_path);
    entry := Tnc_work_item_entry.Create;
    entry.value.item_id := item_id;
    entry.value.relative_path := relative_path;
    entry.value.kind := kind;
    entry.value.state := nc_work_queued;
    entry.value.total_bytes := 0;
    entry.value.transferred_bytes := 0;
    entry.value.attempts := 0;
    entry.value.retry_at_unix := 0;
    entry.value.updated_unix := nc_now_unix;
    entry.value.error_message := '';
    entry.value.signature := '';
    entry.value.remote_hash := '';
    f_items.put(relative_path, entry);
    f_id_to_path.put(item_id, nil, relative_path);
    result := entry;
end;

procedure Tnc_work_queue.set_state_unlocked(entry_object : TObject;
    new_state : Tnc_work_item_state);
var
    entry : Tnc_work_item_entry;
    was_skip : Boolean;
    will_skip : Boolean;
begin
    entry := Tnc_work_item_entry(entry_object);
    was_skip := entry.value.state in [nc_work_cancelled, nc_work_ignored];
    will_skip := new_state in [nc_work_cancelled, nc_work_ignored];
    entry.value.state := new_state;

    if (not was_skip) and will_skip then
    begin
        InterlockedIncrement(f_skip_count);
    end
    else if was_skip and (not will_skip) then
    begin
        InterlockedDecrement(f_skip_count);
    end;
end;

procedure Tnc_work_queue.remove_item_unlocked(const relative_path : string);
var
    entry : Tnc_work_item_entry;
    existing : TObject;
begin
    if f_items.try_get_object(relative_path, existing) then
    begin
        entry := Tnc_work_item_entry(existing);

        if entry.value.state in [nc_work_cancelled, nc_work_ignored] then
        begin
            InterlockedDecrement(f_skip_count);
        end;

        f_id_to_path.remove(entry.value.item_id);
        f_items.remove(relative_path);
        bump_revision_unlocked(true);
    end;
end;

procedure Tnc_work_queue.enqueue_command_unlocked(kind : Tnc_work_command_kind;
    const item_id : string; const relative_path : string);
begin
    if f_command_count >= Length(f_commands) then
    begin
        if Length(f_commands) = 0 then
        begin
            SetLength(f_commands, 16);
        end
        else
        begin
            SetLength(f_commands, Length(f_commands) * 2);
        end;
    end;

    f_commands[f_command_count].kind := kind;
    f_commands[f_command_count].item_id := item_id;
    f_commands[f_command_count].relative_path := relative_path;
    Inc(f_command_count);
end;

procedure Tnc_work_queue.clear;
begin
    f_lock.Acquire;
    try
        f_items.clear;
        f_id_to_path.clear;
        f_command_count := 0;
        InterlockedExchange(f_skip_count, 0);
        bump_revision_unlocked(true);
    finally
        f_lock.Release;
    end;
end;

procedure Tnc_work_queue.load(file_path : string;
    resumed_local_paths : Tnc_string_map;
    resumed_remote_paths : Tnc_string_map);
var
    attempts_text : string;
    attempts_val : Integer;
    content : RawByteString;
    cursor : Integer;
    entry : Tnc_work_item_entry;
    error_text : string;
    file_stream : TFileStream;
    index : Integer;
    kind : Tnc_work_item_kind;
    kind_text : string;
    line : string;
    lines : TStringList;
    message : string;
    normalized_path : string;
    raw_path : string;
    remote_hash_text : string;
    retry_text : string;
    retry_val : Int64;
    saved_account : string;
    saved_binding : string;
    saved_instance : string;
    saved_server : string;
    signature_text : string;
    state : Tnc_work_item_state;
    state_text : string;
    total_text : string;
    total_val : Int64;
    transferred_text : string;
    transferred_val : Int64;
    updated_text : string;
    updated_val : Int64;
begin
    f_lock.Acquire;
    try
        f_items.clear;
        f_id_to_path.clear;
        f_command_count := 0;
        InterlockedExchange(f_skip_count, 0);
        f_dirty := false;
        f_last_save_tick := 0;

        if (file_path = '') or (not FileExists(file_path)) or
            nc_path_is_link(file_path) then
        begin
            exit;
        end;

        content := '';
        try
            file_stream := TFileStream.Create(file_path,
                fmOpenRead or fmShareDenyNone);
            try
                if (file_stream.Size < 1) or
                    (file_stream.Size > nc_work_queue_max_file_bytes) then
                begin
                    exit;
                end;

                SetLength(content, file_stream.Size);
                file_stream.ReadBuffer(Pointer(content)^, file_stream.Size);
            finally
                file_stream.Free;
            end;
        except
            exit;
        end;

        SetCodePage(content, CP_UTF8, false);
        lines := TStringList.Create;
        try
            lines.Text := string(content);

            if (lines.Count < 5) or (lines[0] <> nc_work_queue_header) then
            begin
                exit;
            end;

            saved_server := LowerCase(Trim(Copy(lines[1], 8, MaxInt)));
            saved_instance := LowerCase(Trim(Copy(lines[2], 10, MaxInt)));
            saved_account := LowerCase(Trim(Copy(lines[3], 9, MaxInt)));
            saved_binding := LowerCase(Trim(Copy(lines[4], 9, MaxInt)));

            if (Copy(lines[1], 1, 7) <> 'server=') or
                (Copy(lines[2], 1, 9) <> 'instance=') or
                (Copy(lines[3], 1, 8) <> 'account=') or
                (Copy(lines[4], 1, 8) <> 'binding=') then
            begin
                exit;
            end;

            if f_binding_id <> '' then
            begin
                if (saved_binding <> f_binding_id) or
                    ((f_instance_id <> '') and
                    (saved_instance <> f_instance_id)) or
                    ((f_account_id <> '') and
                    (saved_account <> f_account_id)) then
                begin
                    exit;
                end;
            end
            else if (f_server_url <> '') and (saved_server <> f_server_url) then
            begin
                exit;
            end;

            for index := 5 to lines.Count - 1 do
            begin
                line := lines[index];

                if line = '' then
                begin
                    continue;
                end;

                if f_items.count >= nc_work_queue_max_persisted_items then
                begin
                    break;
                end;

                cursor := 1;

                if (not nc_split_tab_field(line, cursor, kind_text)) or
                    (not nc_split_tab_field(line, cursor, state_text)) or
                    (not nc_split_tab_field(line, cursor, total_text)) or
                    (not nc_split_tab_field(line, cursor, transferred_text)) or
                    (not nc_split_tab_field(line, cursor, attempts_text)) or
                    (not nc_split_tab_field(line, cursor, retry_text)) or
                    (not nc_split_tab_field(line, cursor, updated_text)) or
                    (not nc_split_tab_field(line, cursor, signature_text)) or
                    (not nc_split_tab_field(line, cursor, remote_hash_text)) or
                    (not nc_split_tab_field(line, cursor, raw_path)) or
                    (not nc_split_tab_field(line, cursor, error_text)) then
                begin
                    continue;
                end;

                if (not nc_code_to_kind(kind_text, kind)) or
                    (not nc_code_to_state(state_text, state)) or
                    (not TryStrToInt64(total_text, total_val)) or
                    (not TryStrToInt64(transferred_text, transferred_val)) or
                    (not TryStrToInt(attempts_text, attempts_val)) or
                    (not TryStrToInt64(retry_text, retry_val)) or
                    (not TryStrToInt64(updated_text, updated_val)) or
                    (nc_check_relative_path(raw_path, normalized_path,
                    message) <> nc_path_ok) or
                    (normalized_path <> raw_path) then
                begin
                    continue;
                end;

                { An interrupted active transfer resumes as queued; the server
                  upload session or partial download holds exact byte state. }
                if state = nc_work_transferring then
                begin
                    state := nc_work_queued;
                    f_dirty := true;
                end;

                entry := Tnc_work_item_entry(ensure_item_unlocked(
                    normalized_path, kind));
                set_state_unlocked(entry, state);
                entry.value.total_bytes := total_val;
                entry.value.transferred_bytes := transferred_val;
                entry.value.attempts := attempts_val;
                entry.value.retry_at_unix := retry_val;
                entry.value.updated_unix := updated_val;
                entry.value.signature := signature_text;
                entry.value.remote_hash := LowerCase(Trim(remote_hash_text));
                entry.value.error_message := error_text;

                if state in [nc_work_queued, nc_work_backoff,
                    nc_work_conflict] then
                begin
                    if kind = nc_work_download then
                    begin
                        if Assigned(resumed_remote_paths) then
                        begin
                            resumed_remote_paths.put(normalized_path);
                        end;
                    end
                    else if Assigned(resumed_local_paths) then
                    begin
                        resumed_local_paths.put(normalized_path);
                    end;
                end;
            end;
        finally
            lines.Free;
        end;

        Inc(f_revision);
    finally
        f_lock.Release;
    end;
end;

procedure Tnc_work_queue.flush(file_path : string; force : Boolean);
var
    entry : Tnc_work_item_entry;
    file_stream : TFileStream;
    index : Integer;
    line : RawByteString;
    now_tick : QWord;
    parent_dir : string;
    snapshots : Tnc_work_item_snapshots;
    temp_path : string;
    writer : Tnc_queue_writer;
begin
    if file_path = '' then
    begin
        exit;
    end;

    snapshots := nil;
    f_lock.Acquire;
    try
        if not f_dirty then
        begin
            exit;
        end;

        now_tick := GetTickCount64;

        if (not force) and (f_last_save_tick <> 0) and
            (now_tick - f_last_save_tick < nc_work_queue_save_interval_ms) then
        begin
            exit;
        end;

        SetLength(snapshots, f_items.count);

        for index := 0 to f_items.count - 1 do
        begin
            entry := Tnc_work_item_entry(f_items.object_at(index));
            snapshots[index] := entry.value;
        end;

        f_dirty := false;
        f_last_save_tick := now_tick;
    finally
        f_lock.Release;
    end;

    parent_dir := ExtractFileDir(file_path);
    nc_assert_path_has_no_links(parent_dir);
    nc_ensure_directory(parent_dir);
    nc_assert_path_has_no_links(parent_dir);
    nc_assert_path_has_no_links(file_path);
    temp_path := nc_join_path(parent_dir,
        'queue-' + nc_make_unique_id + '.tmp');
    file_stream := nil;
    writer := nil;
    try
        file_stream := TFileStream.Create(temp_path, fmCreate, 384);
        writer := Tnc_queue_writer.create(file_stream);
        writer.write_line(nc_work_queue_header);
        writer.write_line('server=' + RawByteString(f_server_url));
        writer.write_line('instance=' + RawByteString(f_instance_id));
        writer.write_line('account=' + RawByteString(f_account_id));
        writer.write_line('binding=' + RawByteString(f_binding_id));

        for index := 0 to Length(snapshots) - 1 do
        begin
            if index >= nc_work_queue_max_persisted_items then
            begin
                break;
            end;

            line := RawByteString(
                nc_kind_to_code(snapshots[index].kind) + #9 +
                nc_state_to_code(snapshots[index].state) + #9 +
                IntToStr(snapshots[index].total_bytes) + #9 +
                IntToStr(snapshots[index].transferred_bytes) + #9 +
                IntToStr(snapshots[index].attempts) + #9 +
                IntToStr(snapshots[index].retry_at_unix) + #9 +
                IntToStr(snapshots[index].updated_unix) + #9 +
                nc_sanitize_single_line(snapshots[index].signature) + #9 +
                nc_sanitize_single_line(snapshots[index].remote_hash) + #9 +
                snapshots[index].relative_path + #9 +
                nc_sanitize_single_line(snapshots[index].error_message));
            writer.write_line(line);
        end;

        writer.flush_buffer;

        if not FileFlush(file_stream.Handle) then
        begin
            raise Exception.Create('Unable to flush work queue snapshot.');
        end;

        FreeAndNil(writer);
        FreeAndNil(file_stream);
        nc_atomic_replace_file(temp_path, file_path);
    except
        writer.Free;
        file_stream.Free;

        if nc_path_exists(temp_path) then
        begin
            SysUtils.DeleteFile(temp_path);
        end;

        f_lock.Acquire;
        try
            f_dirty := true;
        finally
            f_lock.Release;
        end;
        raise;
    end;
end;

procedure Tnc_work_queue.mark_queued(const relative_path : string;
    kind : Tnc_work_item_kind; total_bytes : Int64;
    const signature : string; const remote_hash : string);
var
    entry : Tnc_work_item_entry;
begin
    f_lock.Acquire;
    try
        entry := Tnc_work_item_entry(ensure_item_unlocked(relative_path, kind));

        if (entry.value.state = nc_work_transferring) and
            (entry.value.kind = kind) then
        begin
            exit;
        end;

        set_state_unlocked(entry, nc_work_queued);
        entry.value.total_bytes := total_bytes;

        if (entry.value.signature <> signature) or
            ((remote_hash <> '') and
            (entry.value.remote_hash <> LowerCase(remote_hash))) then
        begin
            entry.value.transferred_bytes := 0;
            entry.value.attempts := 0;
        end;

        entry.value.retry_at_unix := 0;
        entry.value.updated_unix := nc_now_unix;
        entry.value.error_message := '';
        entry.value.signature := signature;

        if remote_hash <> '' then
        begin
            entry.value.remote_hash := LowerCase(remote_hash);
        end;

        bump_revision_unlocked(true);
    finally
        f_lock.Release;
    end;
end;

procedure Tnc_work_queue.mark_transferring(const relative_path : string;
    kind : Tnc_work_item_kind; total_bytes : Int64;
    transferred_bytes : Int64; const signature : string;
    const remote_hash : string);
var
    entry : Tnc_work_item_entry;
begin
    f_lock.Acquire;
    try
        entry := Tnc_work_item_entry(ensure_item_unlocked(relative_path, kind));
        set_state_unlocked(entry, nc_work_transferring);
        entry.value.total_bytes := total_bytes;
        entry.value.transferred_bytes := transferred_bytes;
        entry.value.retry_at_unix := 0;
        entry.value.updated_unix := nc_now_unix;
        entry.value.error_message := '';
        entry.value.signature := signature;

        if remote_hash <> '' then
        begin
            entry.value.remote_hash := LowerCase(remote_hash);
        end;

        bump_revision_unlocked(true);
    finally
        f_lock.Release;
    end;
end;

procedure Tnc_work_queue.update_progress(const relative_path : string;
    transferred_bytes : Int64; total_bytes : Int64);
var
    entry : Tnc_work_item_entry;
    existing : TObject;
begin
    f_lock.Acquire;
    try
        if not f_items.try_get_object(relative_path, existing) then
        begin
            exit;
        end;

        entry := Tnc_work_item_entry(existing);

        if entry.value.state <> nc_work_transferring then
        begin
            exit;
        end;

        if total_bytes >= 0 then
        begin
            entry.value.total_bytes := total_bytes;
        end;

        if transferred_bytes < 0 then
        begin
            transferred_bytes := 0;
        end;

        if (entry.value.total_bytes > 0) and
            (transferred_bytes > entry.value.total_bytes) then
        begin
            transferred_bytes := entry.value.total_bytes;
        end;

        if entry.value.transferred_bytes <> transferred_bytes then
        begin
            entry.value.transferred_bytes := transferred_bytes;
            entry.value.updated_unix := nc_now_unix;
            bump_revision_unlocked(false);
        end;
    finally
        f_lock.Release;
    end;
end;

procedure Tnc_work_queue.mark_backoff(const relative_path : string;
    kind : Tnc_work_item_kind; total_bytes : Int64;
    attempts : Integer; retry_delay_ms : QWord;
    is_conflict : Boolean; const error_message : string;
    const signature : string; const remote_hash : string);
var
    delay_seconds : Int64;
    entry : Tnc_work_item_entry;
    now_unix : Int64;
begin
    f_lock.Acquire;
    try
        entry := Tnc_work_item_entry(ensure_item_unlocked(relative_path, kind));

        if entry.value.state in [nc_work_cancelled, nc_work_ignored] then
        begin
            exit;
        end;

        now_unix := nc_now_unix;
        delay_seconds := Int64((retry_delay_ms + 999) div 1000);

        if is_conflict then
        begin
            set_state_unlocked(entry, nc_work_conflict);
        end
        else
        begin
            set_state_unlocked(entry, nc_work_backoff);
        end;

        if total_bytes >= 0 then
        begin
            entry.value.total_bytes := total_bytes;
        end;

        entry.value.attempts := attempts;
        entry.value.retry_at_unix := now_unix + delay_seconds;
        entry.value.updated_unix := now_unix;
        entry.value.error_message := nc_sanitize_single_line(error_message);
        entry.value.signature := signature;

        if remote_hash <> '' then
        begin
            entry.value.remote_hash := LowerCase(remote_hash);
        end;

        bump_revision_unlocked(true);
    finally
        f_lock.Release;
    end;
end;

procedure Tnc_work_queue.mark_ignored(const relative_path : string;
    kind : Tnc_work_item_kind; total_bytes : Int64;
    const error_message : string; const signature : string;
    const remote_hash : string);
var
    entry : Tnc_work_item_entry;
begin
    f_lock.Acquire;
    try
        entry := Tnc_work_item_entry(ensure_item_unlocked(relative_path, kind));
        set_state_unlocked(entry, nc_work_ignored);

        if total_bytes >= 0 then
        begin
            entry.value.total_bytes := total_bytes;
        end;

        entry.value.retry_at_unix := 0;
        entry.value.updated_unix := nc_now_unix;
        entry.value.error_message := nc_sanitize_single_line(error_message);
        entry.value.signature := signature;
        entry.value.remote_hash := LowerCase(Trim(remote_hash));
        bump_revision_unlocked(true);
    finally
        f_lock.Release;
    end;
end;

procedure Tnc_work_queue.complete_path(const relative_path : string);
begin
    f_lock.Acquire;
    try
        remove_item_unlocked(relative_path);
    finally
        f_lock.Release;
    end;
end;

procedure Tnc_work_queue.clear_if_queued_delete(const relative_path : string);
var
    entry : Tnc_work_item_entry;
    existing : TObject;
begin
    f_lock.Acquire;
    try
        if f_items.try_get_object(relative_path, existing) then
        begin
            entry := Tnc_work_item_entry(existing);

            if (entry.value.kind = nc_work_delete) and
                (entry.value.state = nc_work_queued) then
            begin
                remove_item_unlocked(relative_path);
            end;
        end;
    finally
        f_lock.Release;
    end;
end;

function Tnc_work_queue.should_skip_version(const relative_path : string;
    const signature : string; const remote_hash : string) : Boolean;
var
    entry : Tnc_work_item_entry;
    existing : TObject;
    hash_matches : Boolean;
    normalized_hash : string;
    signature_matches : Boolean;
begin
    result := false;

    if InterlockedCompareExchange(f_skip_count, 0, 0) <= 0 then
    begin
        exit;
    end;

    normalized_hash := LowerCase(Trim(remote_hash));
    f_lock.Acquire;
    try
        if not f_items.try_get_object(relative_path, existing) then
        begin
            exit;
        end;

        entry := Tnc_work_item_entry(existing);

        if not (entry.value.state in [nc_work_ignored, nc_work_cancelled]) then
        begin
            exit;
        end;

        signature_matches := (entry.value.signature = '') or
            (signature = '') or (entry.value.signature = signature);
        hash_matches := (entry.value.remote_hash = '') or
            (entry.value.remote_hash = '!absent') or
            (normalized_hash = '') or
            (normalized_hash = '!absent') or
            (entry.value.remote_hash = normalized_hash);

        if signature_matches and hash_matches then
        begin
            result := true;
        end
        else
        begin
            remove_item_unlocked(relative_path);
        end;
    finally
        f_lock.Release;
    end;
end;

function Tnc_work_queue.request_retry(const id_or_path : string;
    out target_path : string) : Boolean;
var
    entry : Tnc_work_item_entry;
    existing : TObject;
begin
    result := false;
    target_path := '';
    f_lock.Acquire;
    try
        if not f_id_to_path.try_get_value(id_or_path, target_path) then
        begin
            target_path := id_or_path;
        end;

        if not f_items.try_get_object(target_path, existing) then
        begin
            target_path := '';
            exit;
        end;

        entry := Tnc_work_item_entry(existing);

        if entry.value.state = nc_work_transferring then
        begin
            exit;
        end;

        set_state_unlocked(entry, nc_work_queued);
        entry.value.retry_at_unix := 0;
        entry.value.updated_unix := nc_now_unix;
        entry.value.error_message := '';
        enqueue_command_unlocked(nc_work_cmd_retry, entry.value.item_id,
            entry.value.relative_path);
        bump_revision_unlocked(true);
        result := true;
    finally
        f_lock.Release;
    end;
end;

function Tnc_work_queue.request_cancel(const id_or_path : string;
    out target_path : string) : Boolean;
var
    entry : Tnc_work_item_entry;
    existing : TObject;
begin
    result := false;
    target_path := '';
    f_lock.Acquire;
    try
        if not f_id_to_path.try_get_value(id_or_path, target_path) then
        begin
            target_path := id_or_path;
        end;

        if not f_items.try_get_object(target_path, existing) then
        begin
            target_path := '';
            exit;
        end;

        entry := Tnc_work_item_entry(existing);

        if entry.value.state in [nc_work_cancelled, nc_work_ignored] then
        begin
            exit;
        end;

        set_state_unlocked(entry, nc_work_cancelled);
        entry.value.retry_at_unix := 0;
        entry.value.updated_unix := nc_now_unix;
        entry.value.error_message := '';
        enqueue_command_unlocked(nc_work_cmd_cancel, entry.value.item_id,
            entry.value.relative_path);
        bump_revision_unlocked(true);
        result := true;
    finally
        f_lock.Release;
    end;
end;

function Tnc_work_queue.request_ignore(const id_or_path : string;
    out target_path : string) : Boolean;
var
    entry : Tnc_work_item_entry;
    existing : TObject;
begin
    result := false;
    target_path := '';
    f_lock.Acquire;
    try
        if not f_id_to_path.try_get_value(id_or_path, target_path) then
        begin
            target_path := id_or_path;
        end;

        if not f_items.try_get_object(target_path, existing) then
        begin
            target_path := '';
            exit;
        end;

        entry := Tnc_work_item_entry(existing);

        if entry.value.state = nc_work_ignored then
        begin
            exit;
        end;

        set_state_unlocked(entry, nc_work_ignored);
        entry.value.retry_at_unix := 0;
        entry.value.updated_unix := nc_now_unix;
        entry.value.error_message := '';
        enqueue_command_unlocked(nc_work_cmd_ignore, entry.value.item_id,
            entry.value.relative_path);
        bump_revision_unlocked(true);
        result := true;
    finally
        f_lock.Release;
    end;
end;

function Tnc_work_queue.pop_command(out command : Tnc_work_command) : Boolean;
var
    index : Integer;
begin
    result := false;
    command.kind := nc_work_cmd_retry;
    command.item_id := '';
    command.relative_path := '';
    f_lock.Acquire;
    try
        if f_command_count <= 0 then
        begin
            exit;
        end;

        command := f_commands[0];

        for index := 1 to f_command_count - 1 do
        begin
            f_commands[index - 1] := f_commands[index];
        end;

        Dec(f_command_count);
        result := true;
    finally
        f_lock.Release;
    end;
end;

function Tnc_work_queue.snapshot(max_items : Integer;
    out total_count : Integer) : Tnc_work_item_snapshots;
const
    priority_order : array[0..5] of Tnc_work_item_state = (
        nc_work_transferring,
        nc_work_conflict,
        nc_work_backoff,
        nc_work_queued,
        nc_work_cancelled,
        nc_work_ignored
    );
var
    cap_count : Integer;
    entry : Tnc_work_item_entry;
    index : Integer;
    out_index : Integer;
    order_index : Integer;
    target_state : Tnc_work_item_state;
begin
    result := nil;

    if max_items < 0 then
    begin
        max_items := 0;
    end;

    f_lock.Acquire;
    try
        total_count := f_items.count;
        cap_count := total_count;

        if cap_count > max_items then
        begin
            cap_count := max_items;
        end;

        SetLength(result, cap_count);

        if cap_count = 0 then
        begin
            exit;
        end;

        out_index := 0;

        for order_index := Low(priority_order) to High(priority_order) do
        begin
            target_state := priority_order[order_index];

            for index := 0 to f_items.count - 1 do
            begin
                entry := Tnc_work_item_entry(f_items.object_at(index));

                if entry.value.state = target_state then
                begin
                    result[out_index] := entry.value;
                    Inc(out_index);

                    if out_index >= cap_count then
                    begin
                        exit;
                    end;
                end;
            end;
        end;
    finally
        f_lock.Release;
    end;
end;

function Tnc_work_queue.find_snapshot(const id_or_path : string;
    out item : Tnc_work_item_snapshot) : Boolean;
var
    existing : TObject;
    target_path : string;
begin
    result := false;
    item := Default(Tnc_work_item_snapshot);
    f_lock.Acquire;
    try
        if not f_id_to_path.try_get_value(id_or_path, target_path) then
        begin
            target_path := id_or_path;
        end;

        if f_items.try_get_object(target_path, existing) then
        begin
            item := Tnc_work_item_entry(existing).value;
            result := true;
        end;
    finally
        f_lock.Release;
    end;
end;

function Tnc_work_queue.count : Integer;
begin
    f_lock.Acquire;
    try
        result := f_items.count;
    finally
        f_lock.Release;
    end;
end;

function Tnc_work_queue.revision : QWord;
begin
    f_lock.Acquire;
    try
        result := f_revision;
    finally
        f_lock.Release;
    end;
end;

end.
