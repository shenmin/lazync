unit nc_shell_status;

{$mode objfpc}{$H+}
{$codepage utf8}
{$Q-}

interface

uses
    Classes,
    SysUtils
    {$ifdef windows},
    Windows
    {$endif};

type
    Tnc_shell_file_status = (
        nc_shell_status_none,
        nc_shell_status_synced,
        nc_shell_status_uploading,
        nc_shell_status_error
    );

    Tnc_shell_status_path = record
        file_path : string;
        status : Tnc_shell_file_status;
    end;

    Tnc_shell_status_paths = array of Tnc_shell_status_path;

    Tnc_shell_status_publisher = class
    private
        f_active : Boolean;
        f_entry_count : LongWord;
        f_mapping_name : UnicodeString;
        f_root_path : string;
        f_snapshot_hash : QWord;
        f_truncated : Boolean;
        {$ifdef windows}
        f_mapping : THandle;
        f_view : Pointer;
        f_write_lock : TRTLCriticalSection;
        {$endif}
        procedure notify_item(file_path : string);
        procedure notify_root;
    public
        constructor create(root_path : string;
            mapping_name : UnicodeString = '');
        destructor destroy; override;
        procedure clear;
        procedure publish(const paths : Tnc_shell_status_paths);
        procedure set_status(file_path : string;
            status : Tnc_shell_file_status);
        procedure touch;
        property active : Boolean read f_active;
        property entry_count : LongWord read f_entry_count;
        property truncated : Boolean read f_truncated;
    end;

    Tnc_shell_status_reader = class
    private
        f_mapping_name : UnicodeString;
        {$ifdef windows}
        f_last_open_attempt : LongWord;
        f_mapping : THandle;
        f_open_lock : TRTLCriticalSection;
        f_view : Pointer;
        procedure close_mapping;
        function open_mapping(out view : Pointer) : Boolean;
        {$endif}
    public
        constructor create(mapping_name : UnicodeString = '');
        destructor destroy; override;
        function get_status(file_path : UnicodeString;
            out status : Tnc_shell_file_status) : Boolean;
    end;

const
    nc_shell_status_default_mapping = 'Local\LazyncShellStatus-v1';
    nc_shell_status_max_entries = 131072;

implementation

const
    nc_shell_status_capacity = 262144;
    nc_shell_status_format = 1;
    nc_shell_status_header_size = 64;
    nc_shell_status_magic_one = $4c415a59;
    nc_shell_status_magic_two = $4e435354;
    nc_shell_status_retry_ms = 2000;
    nc_shell_status_stale_ms = 30000;

type
    Tnc_shell_map_header = packed record
        magic_one : LongWord;
        magic_two : LongWord;
        format : LongWord;
        sequence : LongInt;
        heartbeat : LongInt;
        entry_count : LongWord;
        capacity : LongWord;
        owner_process_id : LongWord;
        reserved : array[0..7] of LongWord;
    end;

    Pnc_shell_map_header = ^Tnc_shell_map_header;

    Tnc_shell_map_entry = packed record
        hash_one : QWord;
        hash_two : QWord;
        status : LongInt;
        reserved : LongWord;
    end;

    Pnc_shell_map_entry = ^Tnc_shell_map_entry;

    Tnc_shell_hashed_path = record
        hash_one : QWord;
        hash_two : QWord;
        status : Tnc_shell_file_status;
    end;

    Tnc_shell_hashed_paths = array of Tnc_shell_hashed_path;

function nc_shell_mapping_size : PtrUInt;
begin
    result := nc_shell_status_header_size +
        (PtrUInt(nc_shell_status_capacity) * SizeOf(Tnc_shell_map_entry));
end;

function nc_shell_entry(view : Pointer; index : LongWord) : Pnc_shell_map_entry;
begin
    result := Pnc_shell_map_entry(PtrUInt(view) + nc_shell_status_header_size +
        (PtrUInt(index) * SizeOf(Tnc_shell_map_entry)));
end;

function nc_normalize_shell_path(file_path : UnicodeString) : UnicodeString;
var
    index : Integer;
begin
    result := file_path;

    if Copy(result, 1, 8) = '\\?\UNC\' then
    begin
        result := '\\' + Copy(result, 9, MaxInt);
    end
    else if Copy(result, 1, 4) = '\\?\' then
    begin
        Delete(result, 1, 4);
    end;

    for index := 1 to Length(result) do
    begin
        if result[index] = '/' then
        begin
            result[index] := '\';
        end;
    end;

    while (Length(result) > 3) and
        (result[Length(result)] = '\') do
    begin
        Delete(result, Length(result), 1);
    end;

    result := WideLowerCase(result);
end;

procedure nc_hash_shell_path(file_path : UnicodeString; out hash_one : QWord;
    out hash_two : QWord);
const
    nc_fnv_prime = QWord(1099511628211);
var
    character_value : QWord;
    index : Integer;
    normalized_path : UnicodeString;
begin
    normalized_path := nc_normalize_shell_path(file_path);
    hash_one := QWord($cbf29ce484222325);
    hash_two := QWord($84222325cbf29ce4);

    for index := 1 to Length(normalized_path) do
    begin
        character_value := Ord(normalized_path[index]);
        hash_one := (hash_one xor character_value) * nc_fnv_prime;
        hash_two := (hash_two xor (character_value + QWord($9e37))) *
            nc_fnv_prime;
    end;

    if hash_one = 0 then
    begin
        hash_one := 1;
    end;

    if hash_two = 0 then
    begin
        hash_two := 1;
    end;
end;

function nc_hash_snapshot(const paths : Tnc_shell_hashed_paths) : QWord;
const
    nc_fnv_prime = QWord(1099511628211);
var
    index : Integer;
begin
    result := QWord($cbf29ce484222325);

    for index := 0 to Length(paths) - 1 do
    begin
        result := (result xor paths[index].hash_one) * nc_fnv_prime;
        result := (result xor paths[index].hash_two) * nc_fnv_prime;
        result := (result xor Ord(paths[index].status)) * nc_fnv_prime;
    end;
end;

function nc_find_shell_entry(view : Pointer; hash_one : QWord;
    hash_two : QWord; out entry : Pnc_shell_map_entry) : Boolean;
var
    index : LongWord;
    probe_count : LongWord;
begin
    result := false;
    entry := nil;
    index := LongWord(hash_one and (nc_shell_status_capacity - 1));

    for probe_count := 0 to nc_shell_status_capacity - 1 do
    begin
        entry := nc_shell_entry(view, index);

        if entry^.hash_one = 0 then
        begin
            exit;
        end;

        if (entry^.hash_one = hash_one) and
            (entry^.hash_two = hash_two) then
        begin
            result := true;
            exit;
        end;

        index := (index + 1) and (nc_shell_status_capacity - 1);
    end;

    entry := nil;
end;

{$ifdef windows}

procedure nc_begin_shell_write(header : Pnc_shell_map_header);
begin
    if not Odd(InterlockedIncrement(header^.sequence)) then
    begin
        InterlockedIncrement(header^.sequence);
    end;
end;

procedure nc_end_shell_write(header : Pnc_shell_map_header);
begin
    if Odd(InterlockedIncrement(header^.sequence)) then
    begin
        InterlockedIncrement(header^.sequence);
    end;
end;

{$endif}

constructor Tnc_shell_status_publisher.create(root_path : string;
    mapping_name : UnicodeString);
{$ifdef windows}
var
    header : Pnc_shell_map_header;
{$endif}
begin
    inherited Create;
    f_root_path := ExpandFileName(root_path);
    f_truncated := false;

    if mapping_name = '' then
    begin
        f_mapping_name := nc_shell_status_default_mapping;
    end
    else
    begin
        f_mapping_name := mapping_name;
    end;

    {$ifdef windows}
    InitCriticalSection(f_write_lock);
    f_mapping := CreateFileMappingW(INVALID_HANDLE_VALUE, nil, PAGE_READWRITE,
        0, nc_shell_mapping_size, PWideChar(f_mapping_name));

    if f_mapping = 0 then
    begin
        exit;
    end;

    f_view := MapViewOfFile(f_mapping, FILE_MAP_ALL_ACCESS, 0, 0,
        nc_shell_mapping_size);

    if not Assigned(f_view) then
    begin
        CloseHandle(f_mapping);
        f_mapping := 0;
        exit;
    end;

    header := Pnc_shell_map_header(f_view);
    nc_begin_shell_write(header);
    FillChar(nc_shell_entry(f_view, 0)^,
        PtrUInt(nc_shell_status_capacity) * SizeOf(Tnc_shell_map_entry), 0);
    header^.magic_one := nc_shell_status_magic_one;
    header^.magic_two := nc_shell_status_magic_two;
    header^.format := nc_shell_status_format;
    header^.entry_count := 0;
    header^.capacity := nc_shell_status_capacity;
    header^.owner_process_id := GetCurrentProcessId;
    header^.heartbeat := 0;
    FillChar(header^.reserved, SizeOf(header^.reserved), 0);
    nc_end_shell_write(header);
    f_active := true;
    touch;
    {$endif}
end;

destructor Tnc_shell_status_publisher.destroy;
begin
    clear;
    {$ifdef windows}
    if Assigned(f_view) then
    begin
        UnmapViewOfFile(f_view);
        f_view := nil;
    end;

    if f_mapping <> 0 then
    begin
        CloseHandle(f_mapping);
        f_mapping := 0;
    end;

    DoneCriticalSection(f_write_lock);
    {$endif}
    inherited Destroy;
end;

procedure Tnc_shell_status_publisher.notify_item(file_path : string);
{$ifdef windows}
var
    wide_path : UnicodeString;
{$endif}
begin
    {$ifdef windows}
    wide_path := UTF8Decode(file_path);
    SHChangeNotify($00002000, $0005, PWideChar(wide_path), nil);
    {$endif}
end;

procedure Tnc_shell_status_publisher.notify_root;
{$ifdef windows}
var
    wide_path : UnicodeString;
{$endif}
begin
    {$ifdef windows}
    wide_path := UTF8Decode(f_root_path);
    SHChangeNotify($00001000, $0005, PWideChar(wide_path), nil);
    {$endif}
end;

procedure Tnc_shell_status_publisher.clear;
{$ifdef windows}
var
    had_entries : Boolean;
    header : Pnc_shell_map_header;
{$endif}
begin
    f_truncated := false;
    {$ifdef windows}
    if not Assigned(f_view) then
    begin
        exit;
    end;

    had_entries := false;
    EnterCriticalSection(f_write_lock);
    try
        header := Pnc_shell_map_header(f_view);
        had_entries := header^.entry_count > 0;
        nc_begin_shell_write(header);
        FillChar(nc_shell_entry(f_view, 0)^,
            PtrUInt(nc_shell_status_capacity) * SizeOf(Tnc_shell_map_entry), 0);
        header^.entry_count := 0;
        header^.heartbeat := 0;
        nc_end_shell_write(header);
        f_entry_count := 0;
        f_snapshot_hash := 0;
    finally
        LeaveCriticalSection(f_write_lock);
    end;

    if had_entries then
    begin
        notify_root;
    end;
    {$endif}
end;

procedure nc_select_shell_paths(const paths : Tnc_shell_status_paths;
    out selected : Tnc_shell_status_paths; out was_truncated : Boolean);
const
    nc_priority_order : array[0..2] of Tnc_shell_file_status = (
        nc_shell_status_error,
        nc_shell_status_uploading,
        nc_shell_status_synced
    );
var
    count : Integer;
    index : Integer;
    priority_index : Integer;
    priority_status : Tnc_shell_file_status;
begin
    selected := nil;
    was_truncated := Length(paths) > nc_shell_status_max_entries;

    if not was_truncated then
    begin
        SetLength(selected, Length(paths));
        count := 0;

        for index := 0 to Length(paths) - 1 do
        begin
            if paths[index].status <> nc_shell_status_none then
            begin
                selected[count] := paths[index];
                Inc(count);
            end;
        end;

        SetLength(selected, count);
        exit;
    end;

    SetLength(selected, nc_shell_status_max_entries);
    count := 0;

    for priority_index := Low(nc_priority_order) to High(nc_priority_order) do
    begin
        priority_status := nc_priority_order[priority_index];

        for index := 0 to Length(paths) - 1 do
        begin
            if count >= nc_shell_status_max_entries then
            begin
                break;
            end;

            if paths[index].status = priority_status then
            begin
                selected[count] := paths[index];
                Inc(count);
            end;
        end;

        if count >= nc_shell_status_max_entries then
        begin
            break;
        end;
    end;

    SetLength(selected, count);
end;

procedure Tnc_shell_status_publisher.publish(
    const paths : Tnc_shell_status_paths);
{$ifdef windows}
var
    actual_entries : LongWord;
    changed_count : Integer;
    changed_paths : array of Boolean;
    do_notify_root : Boolean;
    entry : Pnc_shell_map_entry;
    hashed_paths : Tnc_shell_hashed_paths;
    header : Pnc_shell_map_header;
    had_snapshot : Boolean;
    index : Integer;
    new_path_count : Integer;
    old_entry_count : LongWord;
    selected_paths : Tnc_shell_status_paths;
    slot_index : LongWord;
    snapshot_hash : QWord;
    unchanged_snapshot : Boolean;
    was_truncated : Boolean;
{$else}
var
    selected_paths : Tnc_shell_status_paths;
    was_truncated : Boolean;
{$endif}
begin
    nc_select_shell_paths(paths, selected_paths, was_truncated);
    f_truncated := was_truncated;
    {$ifdef windows}
    if not Assigned(f_view) then
    begin
        exit;
    end;

    SetLength(hashed_paths, Length(selected_paths));

    for index := 0 to Length(selected_paths) - 1 do
    begin
        nc_hash_shell_path(UTF8Decode(selected_paths[index].file_path),
            hashed_paths[index].hash_one, hashed_paths[index].hash_two);
        hashed_paths[index].status := selected_paths[index].status;
    end;

    snapshot_hash := nc_hash_snapshot(hashed_paths);
    unchanged_snapshot := false;
    do_notify_root := false;
    changed_paths := nil;

    EnterCriticalSection(f_write_lock);
    try
        if (f_entry_count = LongWord(Length(selected_paths))) and
            (f_snapshot_hash = snapshot_hash) then
        begin
            unchanged_snapshot := true;
        end
        else
        begin
            had_snapshot := f_entry_count > 0;
            old_entry_count := f_entry_count;
            changed_count := 0;
            new_path_count := 0;

            if had_snapshot then
            begin
                SetLength(changed_paths, Length(hashed_paths));

                for index := 0 to Length(hashed_paths) - 1 do
                begin
                    if not nc_find_shell_entry(f_view,
                        hashed_paths[index].hash_one,
                        hashed_paths[index].hash_two, entry) then
                    begin
                        changed_paths[index] := true;
                        Inc(changed_count);
                        Inc(new_path_count);
                    end
                    else if entry^.status <> Ord(hashed_paths[index].status) then
                    begin
                        changed_paths[index] := true;
                        Inc(changed_count);
                    end;
                end;
            end;

            header := Pnc_shell_map_header(f_view);
            nc_begin_shell_write(header);
            FillChar(nc_shell_entry(f_view, 0)^,
                PtrUInt(nc_shell_status_capacity) * SizeOf(Tnc_shell_map_entry),
                0);
            actual_entries := 0;

            for index := 0 to Length(hashed_paths) - 1 do
            begin
                slot_index := LongWord(hashed_paths[index].hash_one and
                    (nc_shell_status_capacity - 1));
                entry := nc_shell_entry(f_view, slot_index);

                while (entry^.hash_one <> 0) and
                    ((entry^.hash_one <> hashed_paths[index].hash_one) or
                    (entry^.hash_two <> hashed_paths[index].hash_two)) do
                begin
                    slot_index := (slot_index + 1) and
                        (nc_shell_status_capacity - 1);
                    entry := nc_shell_entry(f_view, slot_index);
                end;

                if entry^.hash_one = 0 then
                begin
                    Inc(actual_entries);
                end;

                entry^.hash_one := hashed_paths[index].hash_one;
                entry^.hash_two := hashed_paths[index].hash_two;
                entry^.status := Ord(hashed_paths[index].status);
            end;

            header^.entry_count := actual_entries;
            header^.heartbeat := LongInt(GetTickCount);
            nc_end_shell_write(header);
            f_entry_count := actual_entries;
            f_snapshot_hash := snapshot_hash;
            do_notify_root := (not had_snapshot) or (new_path_count > 0) or
                (changed_count > 256) or (old_entry_count > f_entry_count);
        end;
    finally
        LeaveCriticalSection(f_write_lock);
    end;

    if unchanged_snapshot then
    begin
        touch;
        exit;
    end;

    if do_notify_root then
    begin
        notify_root;
    end
    else
    begin
        for index := 0 to Length(changed_paths) - 1 do
        begin
            if changed_paths[index] then
            begin
                notify_item(selected_paths[index].file_path);
            end;
        end;
    end;
    {$else}
    f_entry_count := Length(selected_paths);
    {$endif}
end;

procedure Tnc_shell_status_publisher.set_status(file_path : string;
    status : Tnc_shell_file_status);
{$ifdef windows}
var
    did_change : Boolean;
    entry : Pnc_shell_map_entry;
    hash_one : QWord;
    hash_two : QWord;
    header : Pnc_shell_map_header;
{$endif}
begin
    {$ifdef windows}
    if not Assigned(f_view) then
    begin
        exit;
    end;

    nc_hash_shell_path(UTF8Decode(file_path), hash_one, hash_two);
    did_change := false;
    EnterCriticalSection(f_write_lock);
    try
        header := Pnc_shell_map_header(f_view);

        if not nc_find_shell_entry(f_view, hash_one, hash_two, entry) then
        begin
            if status = nc_shell_status_none then
            begin
                exit;
            end;

            if (not Assigned(entry)) or
                (header^.entry_count >= nc_shell_status_max_entries) then
            begin
                f_truncated := true;
                InterlockedExchange(header^.heartbeat, LongInt(GetTickCount));
                exit;
            end;

            nc_begin_shell_write(header);
            entry^.hash_two := hash_two;
            entry^.status := Ord(status);
            entry^.reserved := 0;
            entry^.hash_one := hash_one;
            Inc(header^.entry_count);
            header^.heartbeat := LongInt(GetTickCount);
            nc_end_shell_write(header);
            f_entry_count := header^.entry_count;
            f_snapshot_hash := 0;
            did_change := true;
        end
        else if entry^.status = Ord(status) then
        begin
            InterlockedExchange(header^.heartbeat, LongInt(GetTickCount));
        end
        else
        begin
            nc_begin_shell_write(header);
            entry^.status := Ord(status);
            header^.heartbeat := LongInt(GetTickCount);
            nc_end_shell_write(header);
            f_snapshot_hash := 0;
            did_change := true;
        end;
    finally
        LeaveCriticalSection(f_write_lock);
    end;

    if did_change then
    begin
        notify_item(file_path);
    end;
    {$endif}
end;

procedure Tnc_shell_status_publisher.touch;
{$ifdef windows}
var
    header : Pnc_shell_map_header;
{$endif}
begin
    {$ifdef windows}
    if Assigned(f_view) then
    begin
        header := Pnc_shell_map_header(f_view);
        InterlockedExchange(header^.heartbeat, LongInt(GetTickCount));
    end;
    {$endif}
end;

constructor Tnc_shell_status_reader.create(mapping_name : UnicodeString);
begin
    inherited Create;

    if mapping_name = '' then
    begin
        f_mapping_name := nc_shell_status_default_mapping;
    end
    else
    begin
        f_mapping_name := mapping_name;
    end;

    {$ifdef windows}
    InitCriticalSection(f_open_lock);
    f_last_open_attempt := GetTickCount - nc_shell_status_retry_ms;
    {$endif}
end;

destructor Tnc_shell_status_reader.destroy;
begin
    {$ifdef windows}
    close_mapping;
    DoneCriticalSection(f_open_lock);
    {$endif}
    inherited Destroy;
end;

{$ifdef windows}

procedure Tnc_shell_status_reader.close_mapping;
begin
    if Assigned(f_view) then
    begin
        UnmapViewOfFile(f_view);
        f_view := nil;
    end;

    if f_mapping <> 0 then
    begin
        CloseHandle(f_mapping);
        f_mapping := 0;
    end;
end;

{ Explorer calls overlay handlers from several threads even though the class
  is registered as apartment threaded. The view is published once and stays
  mapped until the reader is destroyed, so readers only lock while opening. }
function Tnc_shell_status_reader.open_mapping(out view : Pointer) : Boolean;
var
    mapping : THandle;
    now_tick : LongWord;
begin
    view := f_view;
    ReadBarrier;
    result := Assigned(view);

    if result then
    begin
        exit;
    end;

    EnterCriticalSection(f_open_lock);
    try
        view := f_view;
        result := Assigned(view);

        if result then
        begin
            exit;
        end;

        now_tick := GetTickCount;

        if LongWord(now_tick - f_last_open_attempt) < nc_shell_status_retry_ms then
        begin
            exit;
        end;

        f_last_open_attempt := now_tick;
        mapping := OpenFileMappingW(FILE_MAP_READ, false,
            PWideChar(f_mapping_name));

        if mapping = 0 then
        begin
            exit;
        end;

        view := MapViewOfFile(mapping, FILE_MAP_READ, 0, 0,
            nc_shell_mapping_size);

        if not Assigned(view) then
        begin
            CloseHandle(mapping);
            exit;
        end;

        f_mapping := mapping;
        WriteBarrier;
        f_view := view;
        result := true;
    finally
        LeaveCriticalSection(f_open_lock);
    end;
end;

{$endif}

function Tnc_shell_status_reader.get_status(file_path : UnicodeString;
    out status : Tnc_shell_file_status) : Boolean;
{$ifdef windows}
var
    entry : Pnc_shell_map_entry;
    hash_one : QWord;
    hash_two : QWord;
    header : Pnc_shell_map_header;
    now_tick : LongWord;
    sequence_after : LongInt;
    sequence_before : LongInt;
    status_value : LongInt;
    view : Pointer;
{$endif}
begin
    result := false;
    status := nc_shell_status_none;
    {$ifdef windows}
    if (file_path = '') or (not open_mapping(view)) then
    begin
        exit;
    end;

    header := Pnc_shell_map_header(view);

    if (header^.magic_one <> nc_shell_status_magic_one) or
        (header^.magic_two <> nc_shell_status_magic_two) or
        (header^.format <> nc_shell_status_format) or
        (header^.capacity <> nc_shell_status_capacity) or
        (header^.entry_count > nc_shell_status_capacity div 2) then
    begin
        exit;
    end;

    now_tick := GetTickCount;

    if (header^.heartbeat = 0) or
        (LongWord(now_tick - LongWord(header^.heartbeat)) >
        nc_shell_status_stale_ms) or (header^.entry_count = 0) then
    begin
        exit;
    end;

    sequence_before := header^.sequence;
    ReadBarrier;

    if Odd(sequence_before) then
    begin
        exit;
    end;

    nc_hash_shell_path(file_path, hash_one, hash_two);

    if not nc_find_shell_entry(view, hash_one, hash_two, entry) then
    begin
        exit;
    end;

    status_value := entry^.status;
    ReadBarrier;
    sequence_after := header^.sequence;

    if (sequence_before <> sequence_after) or Odd(sequence_after) or
        (status_value < Ord(Low(Tnc_shell_file_status))) or
        (status_value > Ord(High(Tnc_shell_file_status))) then
    begin
        exit;
    end;

    status := Tnc_shell_file_status(status_value);
    result := status <> nc_shell_status_none;
    {$endif}
end;

end.
