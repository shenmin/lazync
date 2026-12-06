unit nc_change_journal;

{$mode objfpc}{$H+}
{$codepage utf8}

interface

uses
    Classes,
    SyncObjs,
    nc_file_library;

const
    nc_change_journal_max_records = 1000000;
    nc_change_journal_retained_records = 500000;

type
    Tnc_change_event = record
        sequence : Int64;
        kind : Tnc_library_change_kind;
        relative_path : string;
        source_path : string;
        has_file_metadata : Boolean;
        file_size : Int64;
        content_hash : string;
        file_id : string;
    end;

    Tnc_change_events = array of Tnc_change_event;

    Tnc_change_journal = class
    private
        f_epoch : string;
        f_first_sequence : Int64;
        f_healthy : Boolean;
        f_journal_path : string;
        f_lock : TCriticalSection;
        f_max_records : Integer;
        f_meta_path : string;
        f_next_sequence : Int64;
        f_offset_count : Integer;
        f_offsets : array of Int64;
        f_recover_at : QWord;
        f_recover_delay_ms : Integer;
        f_retained_records : Integer;
        f_stream : TFileStream;
        f_temp_path : string;
        procedure append_offset_unlocked(record_offset : Int64);
        procedure compact_log_unlocked;
        function current_cursor_unlocked : string;
        function event_at_unlocked(index : Integer) : Tnc_change_event;
        procedure initialize_epoch_unlocked;
        procedure initialize_log_unlocked;
        procedure load_index_unlocked;
        procedure mark_unhealthy_unlocked;
        function try_recover_unlocked : Boolean;
        function parse_cursor_unlocked(cursor : string;
            out sequence : Int64) : Boolean;
        procedure record_change_unlocked(kind : Tnc_library_change_kind;
            relative_path : string; source_path : string;
            file_size : Int64; content_hash : string;
            file_id : string);
    public
        { After a failed write the journal stays unhealthy for
          recover_delay_ms and then restarts under a new epoch. }
        constructor create(meta_path : string; temp_path : string;
            max_records : Integer = nc_change_journal_max_records;
            retained_records : Integer =
            nc_change_journal_retained_records;
            recover_delay_ms : Integer = 30000);
        destructor destroy; override;
        procedure initialize;
        procedure record_change(kind : Tnc_library_change_kind;
            relative_path : string; source_path : string;
            file_size : Int64 = -1; content_hash : string = '';
            file_id : string = '');
        procedure library_changed(kind : Tnc_library_change_kind;
            relative_path : string; source_path : string;
            file_size : Int64; content_hash : string;
            file_id : string);
        function get_events(cursor : string; limit : Integer;
            out events : Tnc_change_events; out next_cursor : string;
            out has_more : Boolean; out reset_required : Boolean) : Boolean;
        function current_cursor : string;

        property healthy : Boolean read f_healthy;
    end;

implementation

uses
    SysUtils,
    nc_error_codes,
    nc_errors,
    nc_file_ops,
    nc_hash;

const
    nc_change_log_magic : RawByteString = 'LZCHG001';
    nc_change_max_record_bytes = 16384;

procedure nc_read_buffer(stream : TStream; var buffer; size : LongInt);
begin
    if (size < 0) or (stream.Read(buffer, size) <> size) then
    begin
        nc_raise_error(nc_error_storage_failure,
            'The change journal is truncated.');
    end;
end;

constructor Tnc_change_journal.create(meta_path : string;
    temp_path : string; max_records : Integer;
    retained_records : Integer; recover_delay_ms : Integer);
begin
    inherited Create;

    if (max_records < 2) or (retained_records < 1) or
        (retained_records >= max_records) then
    begin
        raise EArgumentException.Create(
            'Change journal retention values are invalid.');
    end;

    f_meta_path := ExpandFileName(meta_path);
    f_temp_path := ExpandFileName(temp_path);
    f_journal_path := nc_join_path(nc_join_path(f_meta_path, 'changes'),
        'journal.bin');
    f_lock := TCriticalSection.Create;
    f_max_records := max_records;
    f_retained_records := retained_records;
    f_stream := nil;
    f_epoch := '';
    f_first_sequence := 1;
    f_next_sequence := 1;
    f_offset_count := 0;
    f_healthy := false;
    f_recover_at := 0;
    f_recover_delay_ms := recover_delay_ms;
end;

procedure Tnc_change_journal.append_offset_unlocked(record_offset : Int64);
var
    new_capacity : Integer;
begin
    if f_offset_count >= Length(f_offsets) then
    begin
        if Length(f_offsets) < 256 then
        begin
            new_capacity := 256;
        end
        else if Length(f_offsets) >= (MaxInt div 2) then
        begin
            raise EOutOfMemory.Create(
                'Change journal offset table exceeded maximum capacity.');
        end
        else
        begin
            new_capacity := Length(f_offsets) shl 1;
        end;

        SetLength(f_offsets, new_capacity);
    end;

    f_offsets[f_offset_count] := record_offset;
    Inc(f_offset_count);
end;

procedure Tnc_change_journal.compact_log_unlocked;
var
    bytes_to_copy : Int64;
    first_retained_index : Integer;
    temp_file_path : string;
    temp_stream : TFileStream;
begin
    if f_offset_count <= f_max_records then
    begin
        exit;
    end;

    first_retained_index := f_offset_count - f_retained_records;
    bytes_to_copy := f_stream.Size - f_offsets[first_retained_index];
    temp_file_path := nc_join_path(f_temp_path,
        nc_make_unique_id + '.changes');
    temp_stream := nil;
    try
        nc_assert_path_has_no_links(f_temp_path);
        temp_stream := TFileStream.Create(temp_file_path, fmCreate, 384);
        temp_stream.WriteBuffer(Pointer(nc_change_log_magic)^,
            Length(nc_change_log_magic));
        f_stream.Position := f_offsets[first_retained_index];

        if temp_stream.CopyFrom(f_stream, bytes_to_copy) <> bytes_to_copy then
        begin
            nc_raise_error(nc_error_storage_failure,
                'Unable to copy retained change journal records.');
        end;

        if not FileFlush(temp_stream.Handle) then
        begin
            nc_raise_error(nc_error_storage_failure,
                'Unable to flush the compacted change journal.');
        end;

        FreeAndNil(temp_stream);
        FreeAndNil(f_stream);
        try
            nc_atomic_replace_file(temp_file_path, f_journal_path);
            temp_file_path := '';
        finally
            initialize_log_unlocked;
        end;

        load_index_unlocked;
    finally
        temp_stream.Free;

        if (temp_file_path <> '') and nc_path_exists(temp_file_path) then
        begin
            SysUtils.DeleteFile(temp_file_path);
        end;
    end;
end;

destructor Tnc_change_journal.destroy;
begin
    f_stream.Free;
    f_lock.Free;
    inherited Destroy;
end;

procedure Tnc_change_journal.initialize_epoch_unlocked;
var
    epoch_path : string;
    epoch_lines : TStringList;
begin
    epoch_path := nc_join_path(ExtractFileDir(f_journal_path), 'epoch');

    if FileExists(epoch_path) then
    begin
        epoch_lines := TStringList.Create;
        try
            epoch_lines.LoadFromFile(epoch_path);
            f_epoch := LowerCase(Trim(epoch_lines.Text));
        finally
            epoch_lines.Free;
        end;
    end;

    if Length(f_epoch) <> 32 then
    begin
        f_epoch := nc_make_unique_id;
        nc_write_string_file_atomic(epoch_path, f_temp_path,
            RawByteString(f_epoch + LineEnding));
    end;
end;

procedure Tnc_change_journal.initialize_log_unlocked;
var
    magic : RawByteString;
begin
    nc_ensure_directory(ExtractFileDir(f_journal_path));
    nc_assert_path_has_no_links(ExtractFileDir(f_journal_path));

    if not FileExists(f_journal_path) then
    begin
        f_stream := TFileStream.Create(f_journal_path, fmCreate, 384);
        f_stream.WriteBuffer(Pointer(nc_change_log_magic)^,
            Length(nc_change_log_magic));

        if not FileFlush(f_stream.Handle) then
        begin
            nc_raise_error(nc_error_storage_failure,
                'Unable to flush the change journal header.');
        end;

        FreeAndNil(f_stream);
    end;

    f_stream := TFileStream.Create(f_journal_path,
        fmOpenReadWrite or fmShareDenyWrite);

    if f_stream.Size < Length(nc_change_log_magic) then
    begin
        nc_raise_error(nc_error_storage_failure,
            'The change journal header is missing.');
    end;

    SetLength(magic, Length(nc_change_log_magic));
    f_stream.Position := 0;
    nc_read_buffer(f_stream, Pointer(magic)^, Length(magic));

    if magic <> nc_change_log_magic then
    begin
        nc_raise_error(nc_error_storage_failure,
            'The change journal format is invalid.');
    end;
end;

procedure Tnc_change_journal.load_index_unlocked;
var
    event_kind : Byte;
    last_good_offset : Int64;
    path_length : LongWord;
    record_length : LongWord;
    record_offset : Int64;
    sequence : Int64;
    source_length : LongWord;
begin
    f_offset_count := 0;
    f_first_sequence := 1;
    f_next_sequence := 1;
    f_stream.Position := Length(nc_change_log_magic);
    last_good_offset := f_stream.Position;

    while f_stream.Position < f_stream.Size do
    begin
        record_offset := f_stream.Position;

        if f_stream.Size - record_offset < SizeOf(record_length) then
        begin
            f_stream.Size := last_good_offset;
            break;
        end;

        nc_read_buffer(f_stream, record_length, SizeOf(record_length));

        if (record_length < SizeOf(sequence) + SizeOf(event_kind) +
            SizeOf(path_length) + SizeOf(source_length)) or
            (record_length > nc_change_max_record_bytes) then
        begin
            nc_raise_error(nc_error_storage_failure,
                'The change journal contains an invalid record.');
        end;

        if f_stream.Size - f_stream.Position < record_length then
        begin
            f_stream.Size := last_good_offset;
            break;
        end;

        nc_read_buffer(f_stream, sequence, SizeOf(sequence));
        nc_read_buffer(f_stream, event_kind, SizeOf(event_kind));
        nc_read_buffer(f_stream, path_length, SizeOf(path_length));
        nc_read_buffer(f_stream, source_length, SizeOf(source_length));

        if (event_kind > Ord(High(Tnc_library_change_kind))) or
            (path_length = 0) or
            (path_length + source_length + SizeOf(sequence) +
            SizeOf(event_kind) + SizeOf(path_length) +
            SizeOf(source_length) <> record_length) then
        begin
            nc_raise_error(nc_error_storage_failure,
                'The change journal record is malformed.');
        end;

        if f_offset_count = 0 then
        begin
            f_first_sequence := sequence;
        end
        else if sequence <> f_first_sequence + f_offset_count then
        begin
            nc_raise_error(nc_error_storage_failure,
                'The change journal sequence is not contiguous.');
        end;

        append_offset_unlocked(record_offset);
        f_stream.Position := record_offset + SizeOf(record_length) +
            record_length;
        last_good_offset := f_stream.Position;
    end;

    if f_offset_count > 0 then
    begin
        f_next_sequence := f_first_sequence + f_offset_count;
    end;

    f_stream.Position := f_stream.Size;
end;

procedure Tnc_change_journal.initialize;
begin
    f_lock.Acquire;
    try
        if Assigned(f_stream) then
        begin
            exit;
        end;

        nc_ensure_directory(f_meta_path);
        nc_ensure_directory(f_temp_path);
        nc_ensure_directory(ExtractFileDir(f_journal_path));
        nc_assert_path_has_no_links(ExtractFileDir(f_journal_path));
        initialize_epoch_unlocked;
        initialize_log_unlocked;
        load_index_unlocked;
        f_healthy := true;
    finally
        f_lock.Release;
    end;
end;

function Tnc_change_journal.current_cursor_unlocked : string;
begin
    result := f_epoch + ':' + IntToStr(f_next_sequence - 1);
end;

function Tnc_change_journal.current_cursor : string;
begin
    f_lock.Acquire;
    try
        result := current_cursor_unlocked;
    finally
        f_lock.Release;
    end;
end;

procedure Tnc_change_journal.mark_unhealthy_unlocked;
begin
    f_healthy := false;
    f_recover_at := GetTickCount64 + QWord(f_recover_delay_ms);

    { Events are being lost from now on. Without an epoch file a restart
      before recovery begins a new epoch, so saved cursors cannot continue
      past the gap. Best effort: the storage may be failing. }
    try
        SysUtils.DeleteFile(nc_join_path(ExtractFileDir(f_journal_path),
            'epoch'));
    except
    end;
end;

{ Restarts the journal under a new epoch after a write failure. Events were
  lost while it was unhealthy, so every existing cursor must become invalid;
  a new epoch makes clients take a complete snapshot and continue from the
  new cursor. }
function Tnc_change_journal.try_recover_unlocked : Boolean;
begin
    result := false;

    try
        if not Assigned(f_stream) then
        begin
            initialize_log_unlocked;
        end;

        f_epoch := nc_make_unique_id;
        nc_write_string_file_atomic(nc_join_path(ExtractFileDir(
            f_journal_path), 'epoch'), f_temp_path,
            RawByteString(f_epoch + LineEnding));
        f_stream.Size := Length(nc_change_log_magic);

        if not FileFlush(f_stream.Handle) then
        begin
            nc_raise_error(nc_error_storage_failure,
                'Unable to flush the restarted change journal.');
        end;

        f_offset_count := 0;
        SetLength(f_offsets, 0);
        f_first_sequence := f_next_sequence;
        f_stream.Position := f_stream.Size;
        f_healthy := true;
        result := true;
    except
        mark_unhealthy_unlocked;
    end;
end;

function nc_valid_journal_file_id(const value : string) : Boolean;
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

function nc_encode_journal_source(const source_path : string;
    file_size : Int64; const content_hash : string;
    const file_id : string) : string;
var
    normalized_hash : string;
    normalized_id : string;
begin
    normalized_hash := LowerCase(Trim(content_hash));
    normalized_id := LowerCase(Trim(file_id));

    if (file_size >= 0) and nc_is_sha256_hex(normalized_hash) and
        nc_valid_journal_file_id(normalized_id) then
    begin
        result := source_path + #0 + IntToStr(file_size) + #9 +
            normalized_hash + #9 + normalized_id;
    end
    else
    begin
        result := source_path;
    end;
end;

procedure nc_decode_journal_source(const raw_source : string;
    var event : Tnc_change_event);
var
    first_tab : Integer;
    hash_part : string;
    id_part : string;
    meta_part : string;
    null_pos : Integer;
    parsed_size : Int64;
    second_tab : Integer;
    size_part : string;
begin
    event.has_file_metadata := false;
    event.file_size := -1;
    event.content_hash := '';
    event.file_id := '';
    null_pos := Pos(#0, raw_source);

    if null_pos = 0 then
    begin
        event.source_path := raw_source;
        exit;
    end;

    event.source_path := Copy(raw_source, 1, null_pos - 1);
    meta_part := Copy(raw_source, null_pos + 1, MaxInt);
    first_tab := Pos(#9, meta_part);

    if first_tab <= 1 then
    begin
        exit;
    end;

    size_part := Copy(meta_part, 1, first_tab - 1);
    Delete(meta_part, 1, first_tab);
    second_tab := Pos(#9, meta_part);

    if second_tab <= 1 then
    begin
        exit;
    end;

    hash_part := LowerCase(Copy(meta_part, 1, second_tab - 1));
    id_part := LowerCase(Copy(meta_part, second_tab + 1, MaxInt));

    if TryStrToInt64(size_part, parsed_size) and (parsed_size >= 0) and
        nc_is_sha256_hex(hash_part) and nc_valid_journal_file_id(id_part) then
    begin
        event.has_file_metadata := true;
        event.file_size := parsed_size;
        event.content_hash := hash_part;
        event.file_id := id_part;
    end;
end;

procedure Tnc_change_journal.record_change_unlocked(
    kind : Tnc_library_change_kind; relative_path : string;
    source_path : string; file_size : Int64; content_hash : string;
    file_id : string);
var
    encoded_source : string;
    event_kind : Byte;
    path_length : LongWord;
    record_length : LongWord;
    record_offset : Int64;
    sequence : Int64;
    source_length : LongWord;
begin
    if not f_healthy then
    begin
        if (GetTickCount64 < f_recover_at) or (not try_recover_unlocked) then
        begin
            exit;
        end;
    end;

    encoded_source := nc_encode_journal_source(source_path, file_size,
        content_hash, file_id);
    path_length := Length(relative_path);
    source_length := Length(encoded_source);
    record_length := SizeOf(sequence) + SizeOf(event_kind) +
        SizeOf(path_length) + SizeOf(source_length) + path_length +
        source_length;

    if (path_length = 0) or (Pos(#0, source_path) > 0) or
        (record_length > nc_change_max_record_bytes) then
    begin
        mark_unhealthy_unlocked;
        exit;
    end;

    sequence := f_next_sequence;
    event_kind := Ord(kind);
    record_offset := f_stream.Size;

    try
        f_stream.Position := record_offset;
        f_stream.WriteBuffer(record_length, SizeOf(record_length));
        f_stream.WriteBuffer(sequence, SizeOf(sequence));
        f_stream.WriteBuffer(event_kind, SizeOf(event_kind));
        f_stream.WriteBuffer(path_length, SizeOf(path_length));
        f_stream.WriteBuffer(source_length, SizeOf(source_length));
        f_stream.WriteBuffer(Pointer(relative_path)^, path_length);

        if source_length > 0 then
        begin
            f_stream.WriteBuffer(Pointer(encoded_source)^, source_length);
        end;

        if not FileFlush(f_stream.Handle) then
        begin
            nc_raise_error(nc_error_storage_failure,
                'Unable to flush the change journal.');
        end;
    except
        { Drop the partial record so later appends stay readable. }
        try
            f_stream.Size := record_offset;
            f_stream.Position := record_offset;
        except
        end;

        mark_unhealthy_unlocked;
        exit;
    end;

    if f_offset_count = 0 then
    begin
        f_first_sequence := sequence;
    end;

    append_offset_unlocked(record_offset);
    Inc(f_next_sequence);
    compact_log_unlocked;
end;

procedure Tnc_change_journal.record_change(kind : Tnc_library_change_kind;
    relative_path : string; source_path : string; file_size : Int64;
    content_hash : string; file_id : string);
begin
    f_lock.Acquire;
    try
        try
            record_change_unlocked(kind, relative_path, source_path,
                file_size, content_hash, file_id);
        except
            mark_unhealthy_unlocked;
        end;
    finally
        f_lock.Release;
    end;
end;

procedure Tnc_change_journal.library_changed(
    kind : Tnc_library_change_kind; relative_path : string;
    source_path : string; file_size : Int64; content_hash : string;
    file_id : string);
begin
    f_lock.Acquire;
    try
        try
            if (kind = nc_library_file_upsert) and (source_path <> '') then
            begin
                record_change_unlocked(nc_library_file_delete, source_path, '',
                    file_size, content_hash, file_id);
            end;

            record_change_unlocked(kind, relative_path, source_path,
                file_size, content_hash, file_id);
        except
            mark_unhealthy_unlocked;
        end;
    finally
        f_lock.Release;
    end;
end;

function Tnc_change_journal.parse_cursor_unlocked(cursor : string;
    out sequence : Int64) : Boolean;
var
    separator_index : Integer;
begin
    result := false;
    sequence := 0;
    cursor := Trim(cursor);
    separator_index := LastDelimiter(':', cursor);

    if (separator_index <> 33) or
        (Copy(cursor, 1, separator_index - 1) <> f_epoch) or
        (not TryStrToInt64(Copy(cursor, separator_index + 1, MaxInt),
        sequence)) or (sequence < 0) then
    begin
        exit;
    end;

    result := true;
end;

function Tnc_change_journal.event_at_unlocked(
    index : Integer) : Tnc_change_event;
var
    event_kind : Byte;
    path_length : LongWord;
    raw_source : string;
    record_length : LongWord;
    source_length : LongWord;
begin
    result.sequence := 0;
    result.kind := nc_library_file_upsert;
    result.relative_path := '';
    result.source_path := '';
    result.has_file_metadata := false;
    result.file_size := -1;
    result.content_hash := '';
    result.file_id := '';

    if (index < 0) or (index >= f_offset_count) then
    begin
        nc_raise_error(nc_error_storage_failure,
            'The change journal index is out of range.');
    end;

    f_stream.Position := f_offsets[index];
    nc_read_buffer(f_stream, record_length, SizeOf(record_length));
    nc_read_buffer(f_stream, result.sequence, SizeOf(result.sequence));
    nc_read_buffer(f_stream, event_kind, SizeOf(event_kind));
    nc_read_buffer(f_stream, path_length, SizeOf(path_length));
    nc_read_buffer(f_stream, source_length, SizeOf(source_length));
    result.kind := Tnc_library_change_kind(event_kind);
    SetLength(result.relative_path, path_length);
    nc_read_buffer(f_stream, Pointer(result.relative_path)^, path_length);
    SetLength(raw_source, source_length);

    if source_length > 0 then
    begin
        nc_read_buffer(f_stream, Pointer(raw_source)^, source_length);
    end;

    nc_decode_journal_source(raw_source, result);
end;

function Tnc_change_journal.get_events(cursor : string; limit : Integer;
    out events : Tnc_change_events; out next_cursor : string;
    out has_more : Boolean; out reset_required : Boolean) : Boolean;
var
    available_count : Int64;
    cursor_sequence : Int64;
    event_count : Integer;
    index : Integer;
    next_event : Tnc_change_event;
    start_index : Int64;
begin
    SetLength(events, 0);
    next_cursor := '';
    has_more := false;
    reset_required := false;
    result := false;
    f_lock.Acquire;
    try
        { A server that only answers reads also leaves the unhealthy state,
          so clients stop taking a full snapshot on every poll. }
        if (not f_healthy) and (f_recover_at <> 0) and
            (GetTickCount64 >= f_recover_at) then
        begin
            try_recover_unlocked;
        end;

        next_cursor := current_cursor_unlocked;

        if (not f_healthy) or
            (not parse_cursor_unlocked(cursor, cursor_sequence)) or
            (cursor_sequence < f_first_sequence - 1) or
            (cursor_sequence >= f_next_sequence) then
        begin
            reset_required := true;
            result := true;
            exit;
        end;

        start_index := cursor_sequence - f_first_sequence + 1;

        if start_index < 0 then
        begin
            start_index := 0;
        end;

        available_count := f_offset_count - start_index;

        if available_count < 0 then
        begin
            available_count := 0;
        end;

        event_count := limit;

        if available_count < event_count then
        begin
            event_count := available_count;
        end;

        SetLength(events, event_count);

        for index := 0 to event_count - 1 do
        begin
            events[index] := event_at_unlocked(start_index + index);
        end;

        if (event_count > 1) and
            (start_index + event_count < f_offset_count) and
            (events[event_count - 1].kind = nc_library_file_delete) then
        begin
            next_event := event_at_unlocked(start_index + event_count);

            if (next_event.kind = nc_library_file_upsert) and
                (next_event.source_path =
                events[event_count - 1].relative_path) then
            begin
                Dec(event_count);
                SetLength(events, event_count);
            end;
        end;

        if event_count > 0 then
        begin
            next_cursor := f_epoch + ':' +
                IntToStr(events[High(events)].sequence);
        end;

        has_more := start_index + event_count < f_offset_count;
        result := true;
    finally
        f_lock.Release;
    end;
end;

end.
