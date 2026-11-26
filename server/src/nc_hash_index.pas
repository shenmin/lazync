unit nc_hash_index;

{$mode objfpc}{$H+}
{$codepage utf8}

{ Persistent cache of live-file SHA-256 values.

  Each entry maps a library-relative path to the file fingerprint it was
  computed for (see nc_handle_fingerprint) and the hash. A lookup succeeds only
  when the current fingerprint matches exactly, so a stale entry can cost a
  rehash but never return a wrong hash. Entries are spread over 256 shard files
  so a change rewrites only the affected shards. The index is a cache: a
  missing, damaged, or partially written shard is discarded and rebuilt from
  file content on demand. }

interface

uses
    Classes,
    SyncObjs;

type
    Tnc_hash_index = class
    private
        f_directory : string;
        f_dirty : array[0..255] of Boolean;
        f_last_flush : QWord;
        f_loaded : array[0..255] of Boolean;
        f_lock : TCriticalSection;
        f_shards : array[0..255] of TStringList;
        f_temp_path : string;
        procedure ensure_shard_unlocked(shard : Integer);
        procedure flush_unlocked;
        function shard_path(shard : Integer) : string;
    public
        constructor create(directory : string; temp_path : string);
        destructor destroy; override;
        function lookup(relative_path : string; fingerprint : string;
            out content_hash : string) : Boolean;
        procedure store(relative_path : string; fingerprint : string;
            content_hash : string);
        procedure remove(relative_path : string);
        { Writes changed shards; with only_if_due, at most every 10 seconds. }
        procedure flush(only_if_due : Boolean = false);
    end;

implementation

uses
    SysUtils,
    nc_file_ops,
    nc_hash;

const
    nc_hash_index_header = 'lazync-hash-index 1';
    nc_hash_index_flush_interval_ms = 10000;
    nc_hash_index_max_shard_bytes = 268435456;

type
    Tnc_hash_index_item = class
    public
        fingerprint : string;
        content_hash : string;
    end;

function nc_hash_index_shard(relative_path : string) : Integer;
var
    index : Integer;
    value : LongWord;
begin
    { FNV-1a; only distribution matters here. }
    value := 2166136261;

    for index := 1 to Length(relative_path) do
    begin
        value := LongWord(QWord(value xor Ord(relative_path[index])) *
            16777619);
    end;

    result := Integer(value and $ff);
end;

constructor Tnc_hash_index.create(directory : string; temp_path : string);
var
    shard : Integer;
begin
    inherited Create;
    f_directory := directory;
    f_temp_path := temp_path;
    f_lock := TCriticalSection.Create;
    f_last_flush := GetTickCount64;

    for shard := 0 to 255 do
    begin
        f_shards[shard] := nil;
        f_loaded[shard] := false;
        f_dirty[shard] := false;
    end;

    nc_ensure_directory(f_directory);
end;

destructor Tnc_hash_index.destroy;
var
    index : Integer;
    shard : Integer;
begin
    try
        flush(false);
    except
        { The index is a cache; losing unsaved entries only costs a rehash. }
    end;

    for shard := 0 to 255 do
    begin
        if Assigned(f_shards[shard]) then
        begin
            for index := 0 to f_shards[shard].Count - 1 do
            begin
                f_shards[shard].Objects[index].Free;
            end;

            f_shards[shard].Free;
        end;
    end;

    f_lock.Free;
    inherited Destroy;
end;

function Tnc_hash_index.shard_path(shard : Integer) : string;
begin
    result := nc_join_path(f_directory, LowerCase(IntToHex(shard, 2)) + '.idx');
end;

procedure Tnc_hash_index.ensure_shard_unlocked(shard : Integer);
var
    content : RawByteString;
    fields : TStringList;
    item : Tnc_hash_index_item;
    line : string;
    lines : TStringList;
    line_index : Integer;
    list : TStringList;
    stream : TFileStream;
begin
    if f_loaded[shard] then
    begin
        exit;
    end;

    list := TStringList.Create;
    list.CaseSensitive := true;
    list.UseLocale := false;
    list.Duplicates := dupIgnore;
    list.Sorted := true;
    f_shards[shard] := list;
    f_loaded[shard] := true;

    if not FileExists(shard_path(shard)) then
    begin
        exit;
    end;

    lines := TStringList.Create;
    fields := TStringList.Create;
    try
        try
            stream := TFileStream.Create(shard_path(shard),
                fmOpenRead or fmShareDenyWrite);
            try
                if (stream.Size <= 0) or
                    (stream.Size > nc_hash_index_max_shard_bytes) then
                begin
                    exit;
                end;

                SetLength(content, stream.Size);
                stream.ReadBuffer(Pointer(content)^, stream.Size);
            finally
                stream.Free;
            end;

            SetCodePage(content, CP_UTF8, false);
            lines.Text := string(content);
            content := '';

            if (lines.Count = 0) or (lines[0] <> nc_hash_index_header) then
            begin
                exit;
            end;

            fields.StrictDelimiter := true;
            fields.Delimiter := #9;
            { Paths may contain '"'; fields are never quoted. }
            fields.QuoteChar := #0;

            for line_index := 1 to lines.Count - 1 do
            begin
                line := lines[line_index];

                if line = '' then
                begin
                    continue;
                end;

                fields.DelimitedText := line;

                if (fields.Count <> 3) or
                    (not nc_is_sha256_hex(fields[0])) or (fields[1] = '') or
                    (fields[2] = '') or
                    (nc_hash_index_shard(fields[2]) <> shard) then
                begin
                    continue;
                end;

                item := Tnc_hash_index_item.Create;
                item.content_hash := LowerCase(fields[0]);
                item.fingerprint := fields[1];

                if list.IndexOf(fields[2]) >= 0 then
                begin
                    item.Free;
                    continue;
                end;

                list.AddObject(fields[2], item);
            end;
        except
            { A damaged shard is rebuilt from file content. }
            for line_index := 0 to list.Count - 1 do
            begin
                list.Objects[line_index].Free;
            end;

            list.Clear;
        end;
    finally
        fields.Free;
        lines.Free;
    end;
end;

function Tnc_hash_index.lookup(relative_path : string; fingerprint : string;
    out content_hash : string) : Boolean;
var
    item_index : Integer;
    item : Tnc_hash_index_item;
    shard : Integer;
begin
    result := false;
    content_hash := '';

    if (relative_path = '') or (fingerprint = '') then
    begin
        exit;
    end;

    shard := nc_hash_index_shard(relative_path);
    f_lock.Acquire;
    try
        ensure_shard_unlocked(shard);
        item_index := f_shards[shard].IndexOf(relative_path);

        if item_index < 0 then
        begin
            exit;
        end;

        item := Tnc_hash_index_item(f_shards[shard].Objects[item_index]);

        if item.fingerprint = fingerprint then
        begin
            content_hash := item.content_hash;
            result := true;
        end;
    finally
        f_lock.Release;
    end;
end;

procedure Tnc_hash_index.store(relative_path : string; fingerprint : string;
    content_hash : string);
var
    item_index : Integer;
    item : Tnc_hash_index_item;
    shard : Integer;
begin
    content_hash := LowerCase(content_hash);

    if (relative_path = '') or (fingerprint = '') or
        (not nc_is_sha256_hex(content_hash)) or
        (Pos(#9, relative_path) > 0) or (Pos(#10, relative_path) > 0) or
        (Pos(#13, relative_path) > 0) or (Pos(#9, fingerprint) > 0) then
    begin
        exit;
    end;

    shard := nc_hash_index_shard(relative_path);
    f_lock.Acquire;
    try
        ensure_shard_unlocked(shard);
        item_index := f_shards[shard].IndexOf(relative_path);

        if item_index >= 0 then
        begin
            item := Tnc_hash_index_item(f_shards[shard].Objects[item_index]);

            if (item.fingerprint = fingerprint) and
                (item.content_hash = content_hash) then
            begin
                exit;
            end;
        end
        else
        begin
            item := Tnc_hash_index_item.Create;

            try
                f_shards[shard].AddObject(relative_path, item);
            except
                item.Free;
                raise;
            end;
        end;

        item.fingerprint := fingerprint;
        item.content_hash := content_hash;
        f_dirty[shard] := true;
    finally
        f_lock.Release;
    end;
end;

procedure Tnc_hash_index.remove(relative_path : string);
var
    item_index : Integer;
    shard : Integer;
begin
    if relative_path = '' then
    begin
        exit;
    end;

    shard := nc_hash_index_shard(relative_path);
    f_lock.Acquire;
    try
        ensure_shard_unlocked(shard);
        item_index := f_shards[shard].IndexOf(relative_path);

        if item_index >= 0 then
        begin
            f_shards[shard].Objects[item_index].Free;
            f_shards[shard].Delete(item_index);
            f_dirty[shard] := true;
        end;
    finally
        f_lock.Release;
    end;
end;

procedure Tnc_hash_index.flush_unlocked;
var
    builder : TStringList;
    item : Tnc_hash_index_item;
    item_index : Integer;
    shard : Integer;
begin
    for shard := 0 to 255 do
    begin
        if not f_dirty[shard] then
        begin
            continue;
        end;

        builder := TStringList.Create;
        try
            builder.LineBreak := #10;
            builder.Add(nc_hash_index_header);

            for item_index := 0 to f_shards[shard].Count - 1 do
            begin
                item := Tnc_hash_index_item(f_shards[shard].Objects[item_index]);
                builder.Add(item.content_hash + #9 + item.fingerprint + #9 +
                    f_shards[shard][item_index]);
            end;

            nc_write_string_file_atomic(shard_path(shard), f_temp_path,
                RawByteString(builder.Text));
            f_dirty[shard] := false;
        finally
            builder.Free;
        end;
    end;

    f_last_flush := GetTickCount64;
end;

procedure Tnc_hash_index.flush(only_if_due : Boolean);
begin
    f_lock.Acquire;
    try
        if only_if_due and
            (GetTickCount64 - f_last_flush < nc_hash_index_flush_interval_ms) then
        begin
            exit;
        end;

        flush_unlocked;
    finally
        f_lock.Release;
    end;
end;

end.
