unit nc_tombstone_store;

{$mode objfpc}{$H+}
{$codepage utf8}

{ Persistent sharded cross-device tombstone store.

  Records path-level deletion and move tombstones for files and directories so
  reconnecting or out-of-cursor sync clients can distinguish server-side
  deletions and moves from new local items without unbounded metadata growth.
  Entries expire after configured retention_days while advancing
  purged_before_unix; Web Trash (.lazync/trash) is never modified here. }

interface

uses
    Classes,
    SyncObjs,
    nc_string_map;

const
    nc_default_tombstone_retention_days = 30;
    nc_min_tombstone_retention_days = 1;
    nc_max_tombstone_retention_days = 3650;

type
    Tnc_tombstone_entry_kind = (
        nc_tombstone_file,
        nc_tombstone_directory
    );

    Tnc_tombstone_entry = record
        relative_path : string;
        kind : Tnc_tombstone_entry_kind;
        deleted_unix : Int64;
        file_size : Int64;
        content_hash : string;
        file_id : string;
        moved_to : string;
    end;

    Tnc_tombstone_entries = array of Tnc_tombstone_entry;

    Tnc_tombstone_filter = function(
        const entry : Tnc_tombstone_entry) : Boolean of object;

    Tnc_tombstone_store = class
    private
        f_directory : string;
        f_dirty : array[0..255] of Boolean;
        f_last_flush : QWord;
        f_last_sweep_tick : QWord;
        f_last_sweep_unix : Int64;
        f_loaded : array[0..255] of Boolean;
        f_lock : TCriticalSection;
        f_purged_before_unix : Int64;
        f_retention_days : Integer;
        f_shards : array[0..255] of Tnc_string_map;
        f_state_dirty : Boolean;
        f_temp_path : string;
        procedure ensure_shard_unlocked(shard : Integer);
        procedure flush_unlocked;
        procedure load_state_unlocked;
        procedure save_state_unlocked;
        function shard_path(shard : Integer) : string;
        function state_path : string;
        function sweep_unlocked(now_unix : Int64;
            out swept_count : Int64) : Int64;
    public
        constructor create(directory : string; temp_path : string;
            retention_days : Integer = nc_default_tombstone_retention_days);
        destructor destroy; override;
        procedure initialize;
        procedure flush(only_if_due : Boolean = false);
        function lookup(const relative_path : string;
            out entry : Tnc_tombstone_entry) : Boolean;
        procedure record_file_tombstone(const relative_path : string;
            deleted_unix : Int64; file_size : Int64;
            const content_hash : string; const file_id : string;
            const moved_to : string = '');
        procedure record_directory_tombstone(const relative_path : string;
            deleted_unix : Int64);
        procedure remove_tombstone(const relative_path : string);
        procedure remove_tombstone_and_ancestors(const relative_path : string);
        function list_after(after_path : string; limit : Integer;
            since_unix : Int64; filter : Tnc_tombstone_filter;
            out next_after : string;
            out has_more : Boolean) : Tnc_tombstone_entries;
        function run_maintenance(force : Boolean;
            out swept_count : Int64) : Int64;

        property retention_days : Integer read f_retention_days
            write f_retention_days;
        property purged_before_unix : Int64 read f_purged_before_unix;
        property last_sweep_unix : Int64 read f_last_sweep_unix;
    end;

implementation

uses
    DateUtils,
    fpjson,
    jsonparser,
    SysUtils,
    nc_file_ops,
    nc_hash,
    nc_path_rules;

const
    nc_tombstone_shard_header = 'lazync-tombstones 1';
    nc_tombstone_state_schema = 1;
    nc_tombstone_flush_interval_ms = 5000;
    nc_tombstone_sweep_interval_ms = 3600000;
    nc_tombstone_max_shard_bytes = 268435456;
    nc_tombstone_max_state_bytes = 65536;

type
    Tnc_tombstone_item = class
    public
        value : Tnc_tombstone_entry;
    end;

function nc_tombstone_shard(const relative_path : string) : Integer;
var
    index : Integer;
    value : LongWord;
begin
    value := 2166136261;

    for index := 1 to Length(relative_path) do
    begin
        value := LongWord(QWord(value xor Ord(relative_path[index])) *
            16777619);
    end;

    result := Integer(value and $ff);
end;

function nc_valid_hex_id(const value : string) : Boolean;
var
    index : Integer;
begin
    result := (Length(value) = 32) or (Length(value) = 64);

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

function nc_compare_tombstone_items(list : TStringList; index1 : Integer;
    index2 : Integer) : Integer;
begin
    result := CompareStr(list[index1], list[index2]);
end;

constructor Tnc_tombstone_store.create(directory : string; temp_path : string;
    retention_days : Integer);
var
    shard : Integer;
begin
    inherited Create;
    f_directory := ExpandFileName(directory);
    f_temp_path := ExpandFileName(temp_path);
    f_lock := TCriticalSection.Create;
    f_last_flush := GetTickCount64;
    f_last_sweep_tick := 0;
    f_last_sweep_unix := 0;
    f_purged_before_unix := 0;
    f_state_dirty := false;

    if retention_days < nc_min_tombstone_retention_days then
    begin
        f_retention_days := nc_min_tombstone_retention_days;
    end
    else if retention_days > nc_max_tombstone_retention_days then
    begin
        f_retention_days := nc_max_tombstone_retention_days;
    end
    else
    begin
        f_retention_days := retention_days;
    end;

    for shard := 0 to 255 do
    begin
        f_shards[shard] := nil;
        f_loaded[shard] := false;
        f_dirty[shard] := false;
    end;
end;

destructor Tnc_tombstone_store.destroy;
var
    shard : Integer;
begin
    try
        flush(false);
    except
    end;

    for shard := 0 to 255 do
    begin
        f_shards[shard].Free;
    end;

    f_lock.Free;
    inherited Destroy;
end;

function Tnc_tombstone_store.shard_path(shard : Integer) : string;
begin
    result := nc_join_path(f_directory, LowerCase(IntToHex(shard, 2)) + '.tmb');
end;

function Tnc_tombstone_store.state_path : string;
begin
    result := nc_join_path(f_directory, 'state.json');
end;

procedure Tnc_tombstone_store.load_state_unlocked;
var
    content : RawByteString;
    data : TJSONData;
    obj : TJSONObject;
    stream : TFileStream;
begin
    if not FileExists(state_path) then
    begin
        exit;
    end;

    nc_assert_path_has_no_links(state_path);
    data := nil;
    try
        try
            stream := TFileStream.Create(state_path,
                fmOpenRead or fmShareDenyWrite);
            try
                if (stream.Size <= 0) or
                    (stream.Size > nc_tombstone_max_state_bytes) then
                begin
                    exit;
                end;

                SetLength(content, stream.Size);
                stream.ReadBuffer(Pointer(content)^, Length(content));
            finally
                stream.Free;
            end;

            SetCodePage(content, CP_UTF8, false);
            data := GetJSON(UTF8String(content));

            if data is TJSONObject then
            begin
                obj := TJSONObject(data);

                if obj.Get('schema', 0) = nc_tombstone_state_schema then
                begin
                    f_purged_before_unix := obj.Get('purged_before_unix',
                        Int64(0));
                    f_last_sweep_unix := obj.Get('last_sweep_unix', Int64(0));

                    if f_purged_before_unix < 0 then
                    begin
                        f_purged_before_unix := 0;
                    end;

                    if f_last_sweep_unix < 0 then
                    begin
                        f_last_sweep_unix := 0;
                    end;
                end;
            end;
        except
        end;
    finally
        data.Free;
    end;
end;

procedure Tnc_tombstone_store.save_state_unlocked;
var
    json : TJSONObject;
begin
    nc_ensure_directory(f_directory);
    nc_assert_path_has_no_links(f_directory);
    json := TJSONObject.Create;
    try
        json.Add('schema', nc_tombstone_state_schema);
        json.Add('retention_days', f_retention_days);
        json.Add('purged_before_unix', f_purged_before_unix);
        json.Add('last_sweep_unix', f_last_sweep_unix);
        nc_write_string_file_atomic(state_path, f_temp_path,
            RawByteString(json.FormatJSON + LineEnding));
        f_state_dirty := false;
    finally
        json.Free;
    end;
end;

procedure Tnc_tombstone_store.ensure_shard_unlocked(shard : Integer);
var
    content : RawByteString;
    deleted_val : Int64;
    fields : TStringList;
    item : Tnc_tombstone_item;
    kind_text : string;
    line : string;
    line_index : Integer;
    lines : TStringList;
    map : Tnc_string_map;
    message : string;
    moved_norm : string;
    path_norm : string;
    size_val : Int64;
    stream : TFileStream;
begin
    if f_loaded[shard] then
    begin
        exit;
    end;

    map := Tnc_string_map.create(true);
    f_shards[shard] := map;
    f_loaded[shard] := true;

    if not FileExists(shard_path(shard)) then
    begin
        exit;
    end;

    nc_assert_path_has_no_links(shard_path(shard));
    lines := TStringList.Create;
    fields := TStringList.Create;
    try
        try
            stream := TFileStream.Create(shard_path(shard),
                fmOpenRead or fmShareDenyWrite);
            try
                if (stream.Size <= 0) or
                    (stream.Size > nc_tombstone_max_shard_bytes) then
                begin
                    exit;
                end;

                SetLength(content, stream.Size);
                stream.ReadBuffer(Pointer(content)^, Length(content));
            finally
                stream.Free;
            end;

            lines.Text := string(content);

            if (lines.Count = 0) or
                (lines[0] <> nc_tombstone_shard_header) then
            begin
                exit;
            end;

            fields.StrictDelimiter := true;
            fields.Delimiter := #9;
            fields.QuoteChar := #0;

            for line_index := 1 to lines.Count - 1 do
            begin
                line := lines[line_index];

                if line = '' then
                begin
                    continue;
                end;

                fields.DelimitedText := line;

                if fields.Count < 7 then
                begin
                    continue;
                end;

                if nc_check_relative_path(fields[0], path_norm,
                    message) <> nc_path_ok then
                begin
                    continue;
                end;

                if nc_tombstone_shard(path_norm) <> shard then
                begin
                    continue;
                end;

                kind_text := fields[1];

                if (kind_text <> 'file') and (kind_text <> 'directory') then
                begin
                    continue;
                end;

                if (not TryStrToInt64(fields[2], deleted_val)) or
                    (deleted_val <= 0) or
                    (not TryStrToInt64(fields[3], size_val)) or
                    (size_val < 0) then
                begin
                    continue;
                end;

                moved_norm := '';

                if fields[6] <> '' then
                begin
                    if nc_check_relative_path(fields[6], moved_norm,
                        message) <> nc_path_ok then
                    begin
                        moved_norm := '';
                    end;
                end;

                item := Tnc_tombstone_item.Create;
                item.value.relative_path := path_norm;

                if kind_text = 'directory' then
                begin
                    item.value.kind := nc_tombstone_directory;
                    item.value.file_size := 0;
                    item.value.content_hash := '';
                    item.value.file_id := '';
                    item.value.moved_to := '';
                end
                else
                begin
                    item.value.kind := nc_tombstone_file;
                    item.value.file_size := size_val;

                    if nc_is_sha256_hex(LowerCase(fields[4])) then
                    begin
                        item.value.content_hash := LowerCase(fields[4]);
                    end
                    else
                    begin
                        item.value.content_hash := '';
                    end;

                    if nc_valid_hex_id(LowerCase(fields[5])) then
                    begin
                        item.value.file_id := LowerCase(fields[5]);
                    end
                    else
                    begin
                        item.value.file_id := '';
                    end;

                    item.value.moved_to := moved_norm;
                end;

                item.value.deleted_unix := deleted_val;
                map.put(path_norm, item);
            end;
        except
            map.clear;
        end;
    finally
        fields.Free;
        lines.Free;
    end;
end;

procedure Tnc_tombstone_store.flush_unlocked;
var
    index : Integer;
    item : Tnc_tombstone_item;
    kind_text : string;
    lines : TStringList;
    map : Tnc_string_map;
    path : string;
    shard : Integer;
begin
    nc_ensure_directory(f_directory);
    nc_assert_path_has_no_links(f_directory);
    lines := TStringList.Create;
    try
        for shard := 0 to 255 do
        begin
            if not f_dirty[shard] then
            begin
                continue;
            end;

            path := shard_path(shard);
            map := f_shards[shard];

            if (not Assigned(map)) or (map.count = 0) then
            begin
                if FileExists(path) then
                begin
                    nc_assert_path_has_no_links(path);
                    SysUtils.DeleteFile(path);
                end;

                f_dirty[shard] := false;
                continue;
            end;

            lines.Clear;
            lines.Add(nc_tombstone_shard_header);

            for index := 0 to map.count - 1 do
            begin
                item := Tnc_tombstone_item(map.object_at(index));

                if item.value.kind = nc_tombstone_directory then
                begin
                    kind_text := 'directory';
                end
                else
                begin
                    kind_text := 'file';
                end;

                lines.Add(item.value.relative_path + #9 + kind_text + #9 +
                    IntToStr(item.value.deleted_unix) + #9 +
                    IntToStr(item.value.file_size) + #9 +
                    item.value.content_hash + #9 +
                    item.value.file_id + #9 +
                    item.value.moved_to);
            end;

            nc_write_string_file_atomic(path, f_temp_path,
                RawByteString(lines.Text));
            f_dirty[shard] := false;
        end;
    finally
        lines.Free;
    end;

    if f_state_dirty then
    begin
        save_state_unlocked;
    end;

    f_last_flush := GetTickCount64;
end;

function Tnc_tombstone_store.sweep_unlocked(now_unix : Int64;
    out swept_count : Int64) : Int64;
var
    cutoff_unix : Int64;
    had_expired : Boolean;
    index : Integer;
    item : Tnc_tombstone_item;
    map : Tnc_string_map;
    shard : Integer;
begin
    swept_count := 0;
    had_expired := false;
    cutoff_unix := now_unix - Int64(f_retention_days) * 86400;

    for shard := 0 to 255 do
    begin
        if (not f_loaded[shard]) and (not FileExists(shard_path(shard))) then
        begin
            continue;
        end;

        ensure_shard_unlocked(shard);
        map := f_shards[shard];

        for index := map.count - 1 downto 0 do
        begin
            item := Tnc_tombstone_item(map.object_at(index));

            if item.value.deleted_unix < cutoff_unix then
            begin
                map.delete_at(index);
                f_dirty[shard] := true;
                Inc(swept_count);
                had_expired := true;
            end;
        end;
    end;

    if had_expired and (cutoff_unix > f_purged_before_unix) then
    begin
        f_purged_before_unix := cutoff_unix;
    end;

    f_last_sweep_unix := now_unix;
    f_last_sweep_tick := GetTickCount64;
    f_state_dirty := true;
    flush_unlocked;
    result := f_purged_before_unix;
end;

procedure Tnc_tombstone_store.initialize;
var
    swept_count : Int64;
begin
    f_lock.Acquire;
    try
        nc_ensure_directory(f_directory);
        nc_assert_path_has_no_links(f_directory);
        load_state_unlocked;
        sweep_unlocked(DateTimeToUnix(Now, false), swept_count);
    finally
        f_lock.Release;
    end;
end;

procedure Tnc_tombstone_store.flush(only_if_due : Boolean);
begin
    f_lock.Acquire;
    try
        if only_if_due and
            (GetTickCount64 - f_last_flush <
            nc_tombstone_flush_interval_ms) then
        begin
            exit;
        end;

        flush_unlocked;
    finally
        f_lock.Release;
    end;
end;

function Tnc_tombstone_store.lookup(const relative_path : string;
    out entry : Tnc_tombstone_entry) : Boolean;
var
    obj : TObject;
    shard : Integer;
begin
    entry.relative_path := '';
    entry.kind := nc_tombstone_file;
    entry.deleted_unix := 0;
    entry.file_size := 0;
    entry.content_hash := '';
    entry.file_id := '';
    entry.moved_to := '';
    result := false;

    if relative_path = '' then
    begin
        exit;
    end;

    shard := nc_tombstone_shard(relative_path);
    f_lock.Acquire;
    try
        if (not f_loaded[shard]) and (not FileExists(shard_path(shard))) then
        begin
            exit;
        end;

        ensure_shard_unlocked(shard);

        if f_shards[shard].try_get_object(relative_path, obj) then
        begin
            entry := Tnc_tombstone_item(obj).value;
            result := true;
        end;
    finally
        f_lock.Release;
    end;
end;

procedure Tnc_tombstone_store.record_file_tombstone(
    const relative_path : string; deleted_unix : Int64; file_size : Int64;
    const content_hash : string; const file_id : string;
    const moved_to : string);
var
    item : Tnc_tombstone_item;
    obj : TObject;
    shard : Integer;
begin
    if relative_path = '' then
    begin
        exit;
    end;

    if deleted_unix <= 0 then
    begin
        deleted_unix := DateTimeToUnix(Now, false);
    end;

    shard := nc_tombstone_shard(relative_path);
    f_lock.Acquire;
    try
        ensure_shard_unlocked(shard);

        if f_shards[shard].try_get_object(relative_path, obj) then
        begin
            item := Tnc_tombstone_item(obj);
        end
        else
        begin
            item := Tnc_tombstone_item.Create;
            f_shards[shard].put(relative_path, item);
        end;

        item.value.relative_path := relative_path;
        item.value.kind := nc_tombstone_file;
        item.value.deleted_unix := deleted_unix;
        item.value.file_size := file_size;
        item.value.content_hash := LowerCase(Trim(content_hash));
        item.value.file_id := LowerCase(Trim(file_id));
        item.value.moved_to := moved_to;
        f_dirty[shard] := true;
    finally
        f_lock.Release;
    end;
end;

procedure Tnc_tombstone_store.record_directory_tombstone(
    const relative_path : string; deleted_unix : Int64);
var
    item : Tnc_tombstone_item;
    obj : TObject;
    shard : Integer;
begin
    if relative_path = '' then
    begin
        exit;
    end;

    if deleted_unix <= 0 then
    begin
        deleted_unix := DateTimeToUnix(Now, false);
    end;

    shard := nc_tombstone_shard(relative_path);
    f_lock.Acquire;
    try
        ensure_shard_unlocked(shard);

        if f_shards[shard].try_get_object(relative_path, obj) then
        begin
            item := Tnc_tombstone_item(obj);
        end
        else
        begin
            item := Tnc_tombstone_item.Create;
            f_shards[shard].put(relative_path, item);
        end;

        item.value.relative_path := relative_path;
        item.value.kind := nc_tombstone_directory;
        item.value.deleted_unix := deleted_unix;
        item.value.file_size := 0;
        item.value.content_hash := '';
        item.value.file_id := '';
        item.value.moved_to := '';
        f_dirty[shard] := true;
    finally
        f_lock.Release;
    end;
end;

procedure Tnc_tombstone_store.remove_tombstone(const relative_path : string);
var
    shard : Integer;
begin
    if relative_path = '' then
    begin
        exit;
    end;

    shard := nc_tombstone_shard(relative_path);
    f_lock.Acquire;
    try
        if (not f_loaded[shard]) and (not FileExists(shard_path(shard))) then
        begin
            exit;
        end;

        ensure_shard_unlocked(shard);

        if f_shards[shard].remove(relative_path) then
        begin
            f_dirty[shard] := true;
        end;
    finally
        f_lock.Release;
    end;
end;

procedure Tnc_tombstone_store.remove_tombstone_and_ancestors(
    const relative_path : string);
var
    current : string;
    slash_pos : Integer;
begin
    current := relative_path;

    while current <> '' do
    begin
        remove_tombstone(current);
        slash_pos := LastDelimiter('/', current);

        if slash_pos > 0 then
        begin
            current := Copy(current, 1, slash_pos - 1);
        end
        else
        begin
            current := '';
        end;
    end;
end;

function Tnc_tombstone_store.list_after(after_path : string;
    limit : Integer; since_unix : Int64; filter : Tnc_tombstone_filter;
    out next_after : string;
    out has_more : Boolean) : Tnc_tombstone_entries;
var
    entry : Tnc_tombstone_entry;
    index : Integer;
    item : Tnc_tombstone_item;
    map : Tnc_string_map;
    out_count : Integer;
    shard : Integer;
    sorted : TStringList;
begin
    result := nil;
    next_after := '';
    has_more := false;

    if limit < 1 then
    begin
        limit := 1;
    end;

    sorted := TStringList.Create;
    sorted.CaseSensitive := true;
    sorted.Sorted := false;
    f_lock.Acquire;
    try
        for shard := 0 to 255 do
        begin
            if (not f_loaded[shard]) and
                (not FileExists(shard_path(shard))) then
            begin
                continue;
            end;

            ensure_shard_unlocked(shard);
            map := f_shards[shard];

            for index := 0 to map.count - 1 do
            begin
                item := Tnc_tombstone_item(map.object_at(index));
                entry := item.value;

                if (since_unix > 0) and (entry.deleted_unix < since_unix) then
                begin
                    continue;
                end;

                if (after_path <> '') and
                    (CompareStr(entry.relative_path, after_path) <= 0) then
                begin
                    continue;
                end;

                if Assigned(filter) and (not filter(entry)) then
                begin
                    continue;
                end;

                sorted.AddObject(entry.relative_path, item);
            end;
        end;

        sorted.CustomSort(@nc_compare_tombstone_items);
        out_count := sorted.Count;

        if out_count > limit then
        begin
            out_count := limit;
            has_more := true;
        end;

        SetLength(result, out_count);

        for index := 0 to out_count - 1 do
        begin
            result[index] := Tnc_tombstone_item(sorted.Objects[index]).value;
        end;

        if out_count > 0 then
        begin
            next_after := result[out_count - 1].relative_path;
        end
        else
        begin
            next_after := after_path;
        end;
    finally
        f_lock.Release;
        sorted.Free;
    end;
end;

function Tnc_tombstone_store.run_maintenance(force : Boolean;
    out swept_count : Int64) : Int64;
begin
    swept_count := 0;
    f_lock.Acquire;
    try
        if (not force) and (f_last_sweep_tick <> 0) and
            (GetTickCount64 - f_last_sweep_tick <
            nc_tombstone_sweep_interval_ms) then
        begin
            result := f_purged_before_unix;
            exit;
        end;

        result := sweep_unlocked(DateTimeToUnix(Now, false), swept_count);
    finally
        f_lock.Release;
    end;
end;

end.
