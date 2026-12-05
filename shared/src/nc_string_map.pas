unit nc_string_map;

{$mode objfpc}{$H+}
{$codepage utf8}

{ Byte-exact UTF-8 string map and set with O(1) lookup, insertion, and
  swap-remove deletion. Entries live in a dense contiguous array 0..count-1
  for cache-friendly iteration, while an open-addressing index table maps keys
  to dense indices. Deleting at index i moves entry count-1 into slot i,
  leaving all entries below i untouched so reverse-index loops work in O(1)
  per removal without O(N^2) memmoves. }

interface

uses
    Classes;

type
    Tnc_string_map_entry = record
        key : string;
        text_value : string;
        obj : TObject;
        hash : LongWord;
    end;

    Tnc_string_map = class
    private
        f_buckets : array of Integer;
        f_count : Integer;
        f_entries : array of Tnc_string_map_entry;
        f_owns_objects : Boolean;
        f_tombstones : Integer;
        procedure ensure_capacity_for_insert;
        function find_bucket_for_entry(entry_index : Integer) : Integer;
        function find_slot(const key : string; key_hash : LongWord;
            out found : Boolean) : Integer;
        procedure grow_entries_if_needed;
        procedure rehash(new_bucket_count : Integer);
    public
        constructor create(owns_objects : Boolean = false;
            initial_capacity : Integer = 16);
        destructor destroy; override;
        procedure clear;
        procedure reserve(expected_count : Integer);
        function index_of(const key : string) : Integer;
        function contains(const key : string) : Boolean;
        function try_get_object(const key : string;
            out obj : TObject) : Boolean;
        function try_get_value(const key : string;
            out text_value : string) : Boolean;
        function get_object_or_nil(const key : string) : TObject;
        function get_value_or_empty(const key : string) : string;
        function put(const key : string; obj : TObject = nil;
            const text_value : string = '') : Integer;
        function add_if_absent(const key : string; obj : TObject = nil;
            const text_value : string = '') : Boolean;
        function remove(const key : string) : Boolean;
        function extract_object(const key : string) : TObject;
        procedure delete_at(index : Integer);
        function key_at(index : Integer) : string;
        function object_at(index : Integer) : TObject;
        function value_at(index : Integer) : string;
        procedure set_object_at(index : Integer; obj : TObject);
        procedure set_value_at(index : Integer; const text_value : string);
        procedure assign_keys_from(other : Tnc_string_map);
        procedure assign_from_strings(strings : TStrings);
        procedure to_sorted_list(target : TStringList);

        property count : Integer read f_count;
        property owns_objects : Boolean read f_owns_objects
            write f_owns_objects;
    end;

function nc_compare_byte_strings(const left_value : string;
    const right_value : string) : Integer;

implementation

uses
    SysUtils;

const
    nc_bucket_empty = -1;
    nc_bucket_empty_dword = LongWord($ffffffff);
    nc_bucket_tombstone = -2;
    nc_min_bucket_count = 32;

{$PUSH}
{$Q-}{$R-}
function nc_hash_bytes_32(const value : string) : LongWord;
var
    index : SizeInt;
    ptr : PByte;
begin
    result := LongWord($811c9dc5);

    if Length(value) > 0 then
    begin
        ptr := PByte(Pointer(value));

        for index := 1 to Length(value) do
        begin
            result := (result xor ptr^) * LongWord($01000193);
            Inc(ptr);
        end;
    end;

    result := result xor (result shr 16);
end;
{$POP}

function nc_needed_bucket_count(item_count : Integer) : Integer;
var
    target : Int64;
begin
    result := nc_min_bucket_count;

    if item_count <= 0 then
    begin
        exit;
    end;

    target := (Int64(item_count) * 10) div 7 + 2;

    while Int64(result) < target do
    begin
        if result >= (MaxInt div 2) then
        begin
            raise EOutOfMemory.Create('String map exceeded maximum bucket capacity.');
        end;

        result := result shl 1;
    end;
end;

function nc_compare_byte_strings(const left_value : string;
    const right_value : string) : Integer;
var
    cmp : SizeInt;
    left_len : SizeInt;
    min_len : SizeInt;
    right_len : SizeInt;
begin
    left_len := Length(left_value);
    right_len := Length(right_value);

    if left_len < right_len then
    begin
        min_len := left_len;
    end
    else
    begin
        min_len := right_len;
    end;

    if min_len > 0 then
    begin
        cmp := CompareByte(Pointer(left_value)^, Pointer(right_value)^,
            min_len);

        if cmp < 0 then
        begin
            result := -1;
            exit;
        end;

        if cmp > 0 then
        begin
            result := 1;
            exit;
        end;
    end;

    if left_len < right_len then
    begin
        result := -1;
    end
    else if left_len > right_len then
    begin
        result := 1;
    end
    else
    begin
        result := 0;
    end;
end;

function nc_sort_string_list_bytes(list : TStringList; index_a : Integer;
    index_b : Integer) : Integer;
begin
    result := nc_compare_byte_strings(list[index_a], list[index_b]);
end;

constructor Tnc_string_map.create(owns_objects : Boolean;
    initial_capacity : Integer);
begin
    inherited Create;
    f_owns_objects := owns_objects;
    f_count := 0;
    f_tombstones := 0;

    if initial_capacity < 0 then
    begin
        initial_capacity := 0;
    end;

    rehash(nc_needed_bucket_count(initial_capacity));

    if initial_capacity > 0 then
    begin
        SetLength(f_entries, initial_capacity);
    end;
end;

destructor Tnc_string_map.destroy;
begin
    clear;
    inherited Destroy;
end;

procedure Tnc_string_map.clear;
var
    index : Integer;
begin
    if f_owns_objects then
    begin
        for index := f_count - 1 downto 0 do
        begin
            f_entries[index].obj.Free;
            f_entries[index].obj := nil;
        end;
    end;

    for index := 0 to f_count - 1 do
    begin
        f_entries[index].key := '';
        f_entries[index].text_value := '';
        f_entries[index].obj := nil;
        f_entries[index].hash := 0;
    end;

    f_count := 0;
    f_tombstones := 0;

    if Length(f_buckets) > 0 then
    begin
        FillDWord(f_buckets[0], Length(f_buckets), nc_bucket_empty_dword);
    end;
end;

procedure Tnc_string_map.reserve(expected_count : Integer);
var
    needed_buckets : Integer;
begin
    if expected_count <= f_count then
    begin
        exit;
    end;

    needed_buckets := nc_needed_bucket_count(expected_count);

    if needed_buckets > Length(f_buckets) then
    begin
        rehash(needed_buckets);
    end;

    if expected_count > Length(f_entries) then
    begin
        SetLength(f_entries, expected_count);
    end;
end;

procedure Tnc_string_map.rehash(new_bucket_count : Integer);
var
    bucket : Integer;
    index : Integer;
    mask : Integer;
begin
    if new_bucket_count < nc_min_bucket_count then
    begin
        new_bucket_count := nc_min_bucket_count;
    end;

    SetLength(f_buckets, new_bucket_count);
    FillDWord(f_buckets[0], new_bucket_count, nc_bucket_empty_dword);
    f_tombstones := 0;
    mask := new_bucket_count - 1;

    for index := 0 to f_count - 1 do
    begin
        bucket := Integer(f_entries[index].hash) and mask;

        while f_buckets[bucket] >= 0 do
        begin
            bucket := (bucket + 1) and mask;
        end;

        f_buckets[bucket] := index;
    end;
end;

procedure Tnc_string_map.ensure_capacity_for_insert;
var
    bucket_count : Integer;
begin
    bucket_count := Length(f_buckets);

    if bucket_count < nc_min_bucket_count then
    begin
        rehash(nc_min_bucket_count);
        exit;
    end;

    if Int64(f_count + 1) * 10 > Int64(bucket_count) * 7 then
    begin
        if bucket_count >= (MaxInt div 2) then
        begin
            raise EOutOfMemory.Create(
                'String map exceeded maximum bucket capacity.');
        end;

        rehash(bucket_count shl 1);
    end
    else if Int64(f_count + f_tombstones + 1) * 10 > Int64(bucket_count) * 8 then
    begin
        rehash(nc_needed_bucket_count(f_count + 1));
    end;
end;

procedure Tnc_string_map.grow_entries_if_needed;
var
    new_cap : Integer;
begin
    if f_count < Length(f_entries) then
    begin
        exit;
    end;

    if Length(f_entries) < 16 then
    begin
        new_cap := 16;
    end
    else if Length(f_entries) >= (MaxInt div 2) then
    begin
        raise EOutOfMemory.Create('String map exceeded maximum entry count.');
    end
    else
    begin
        new_cap := Length(f_entries) shl 1;
    end;

    SetLength(f_entries, new_cap);
end;

function Tnc_string_map.find_slot(const key : string; key_hash : LongWord;
    out found : Boolean) : Integer;
var
    bucket : Integer;
    entry_index : Integer;
    first_tombstone : Integer;
    mask : Integer;
begin
    found := false;
    first_tombstone := -1;
    mask := Length(f_buckets) - 1;
    bucket := Integer(key_hash) and mask;

    while true do
    begin
        entry_index := f_buckets[bucket];

        if entry_index = nc_bucket_empty then
        begin
            if first_tombstone >= 0 then
            begin
                result := first_tombstone;
            end
            else
            begin
                result := bucket;
            end;

            exit;
        end;

        if entry_index = nc_bucket_tombstone then
        begin
            if first_tombstone < 0 then
            begin
                first_tombstone := bucket;
            end;
        end
        else if (f_entries[entry_index].hash = key_hash) and
            (f_entries[entry_index].key = key) then
        begin
            found := true;
            result := bucket;
            exit;
        end;

        bucket := (bucket + 1) and mask;
    end;
end;

function Tnc_string_map.find_bucket_for_entry(entry_index : Integer) : Integer;
var
    bucket : Integer;
    mask : Integer;
begin
    mask := Length(f_buckets) - 1;
    bucket := Integer(f_entries[entry_index].hash) and mask;

    while f_buckets[bucket] <> entry_index do
    begin
        if f_buckets[bucket] = nc_bucket_empty then
        begin
            raise Exception.Create('String map internal bucket invariant failed.');
        end;

        bucket := (bucket + 1) and mask;
    end;

    result := bucket;
end;

function Tnc_string_map.index_of(const key : string) : Integer;
var
    found : Boolean;
    slot : Integer;
begin
    if f_count = 0 then
    begin
        result := -1;
        exit;
    end;

    slot := find_slot(key, nc_hash_bytes_32(key), found);

    if found then
    begin
        result := f_buckets[slot];
    end
    else
    begin
        result := -1;
    end;
end;

function Tnc_string_map.contains(const key : string) : Boolean;
begin
    result := index_of(key) >= 0;
end;

function Tnc_string_map.try_get_object(const key : string;
    out obj : TObject) : Boolean;
var
    index : Integer;
begin
    index := index_of(key);
    result := index >= 0;

    if result then
    begin
        obj := f_entries[index].obj;
    end
    else
    begin
        obj := nil;
    end;
end;

function Tnc_string_map.try_get_value(const key : string;
    out text_value : string) : Boolean;
var
    index : Integer;
begin
    index := index_of(key);
    result := index >= 0;

    if result then
    begin
        text_value := f_entries[index].text_value;
    end
    else
    begin
        text_value := '';
    end;
end;

function Tnc_string_map.get_object_or_nil(const key : string) : TObject;
var
    index : Integer;
begin
    index := index_of(key);

    if index >= 0 then
    begin
        result := f_entries[index].obj;
    end
    else
    begin
        result := nil;
    end;
end;

function Tnc_string_map.get_value_or_empty(const key : string) : string;
var
    index : Integer;
begin
    index := index_of(key);

    if index >= 0 then
    begin
        result := f_entries[index].text_value;
    end
    else
    begin
        result := '';
    end;
end;

function Tnc_string_map.put(const key : string; obj : TObject;
    const text_value : string) : Integer;
var
    entry_index : Integer;
    found : Boolean;
    key_hash : LongWord;
    slot : Integer;
begin
    ensure_capacity_for_insert;
    key_hash := nc_hash_bytes_32(key);
    slot := find_slot(key, key_hash, found);

    if found then
    begin
        entry_index := f_buckets[slot];

        if f_owns_objects and Assigned(f_entries[entry_index].obj) and
            (f_entries[entry_index].obj <> obj) then
        begin
            f_entries[entry_index].obj.Free;
        end;

        f_entries[entry_index].obj := obj;
        f_entries[entry_index].text_value := text_value;
        result := entry_index;
        exit;
    end;

    grow_entries_if_needed;

    if f_buckets[slot] = nc_bucket_tombstone then
    begin
        Dec(f_tombstones);
    end;

    entry_index := f_count;
    f_entries[entry_index].key := key;
    f_entries[entry_index].text_value := text_value;
    f_entries[entry_index].obj := obj;
    f_entries[entry_index].hash := key_hash;
    f_buckets[slot] := entry_index;
    Inc(f_count);
    result := entry_index;
end;

function Tnc_string_map.add_if_absent(const key : string; obj : TObject;
    const text_value : string) : Boolean;
var
    entry_index : Integer;
    found : Boolean;
    key_hash : LongWord;
    slot : Integer;
begin
    ensure_capacity_for_insert;
    key_hash := nc_hash_bytes_32(key);
    slot := find_slot(key, key_hash, found);

    if found then
    begin
        result := false;
        exit;
    end;

    grow_entries_if_needed;

    if f_buckets[slot] = nc_bucket_tombstone then
    begin
        Dec(f_tombstones);
    end;

    entry_index := f_count;
    f_entries[entry_index].key := key;
    f_entries[entry_index].text_value := text_value;
    f_entries[entry_index].obj := obj;
    f_entries[entry_index].hash := key_hash;
    f_buckets[slot] := entry_index;
    Inc(f_count);
    result := true;
end;

procedure Tnc_string_map.delete_at(index : Integer);
var
    last_index : Integer;
    last_slot : Integer;
    slot : Integer;
begin
    if (index < 0) or (index >= f_count) then
    begin
        raise ERangeError.Create('String map index is out of range.');
    end;

    slot := find_bucket_for_entry(index);
    f_buckets[slot] := nc_bucket_tombstone;
    Inc(f_tombstones);

    if f_owns_objects and Assigned(f_entries[index].obj) then
    begin
        FreeAndNil(f_entries[index].obj);
    end;

    last_index := f_count - 1;

    if index < last_index then
    begin
        last_slot := find_bucket_for_entry(last_index);
        f_entries[index] := f_entries[last_index];
        f_buckets[last_slot] := index;
    end;

    f_entries[last_index].key := '';
    f_entries[last_index].text_value := '';
    f_entries[last_index].obj := nil;
    f_entries[last_index].hash := 0;
    Dec(f_count);

    if (f_count = 0) and (f_tombstones > 0) and
        (Length(f_buckets) <= 1024) then
    begin
        FillDWord(f_buckets[0], Length(f_buckets), nc_bucket_empty_dword);
        f_tombstones := 0;
    end
    else if Int64(f_tombstones) * 4 > Int64(Length(f_buckets)) then
    begin
        rehash(nc_needed_bucket_count(f_count));
    end;
end;

function Tnc_string_map.remove(const key : string) : Boolean;
var
    index : Integer;
begin
    index := index_of(key);
    result := index >= 0;

    if result then
    begin
        delete_at(index);
    end;
end;

function Tnc_string_map.extract_object(const key : string) : TObject;
var
    index : Integer;
    saved_owns : Boolean;
begin
    index := index_of(key);

    if index < 0 then
    begin
        result := nil;
        exit;
    end;

    result := f_entries[index].obj;
    saved_owns := f_owns_objects;
    f_owns_objects := false;
    try
        delete_at(index);
    finally
        f_owns_objects := saved_owns;
    end;
end;

function Tnc_string_map.key_at(index : Integer) : string;
begin
    if (index < 0) or (index >= f_count) then
    begin
        raise ERangeError.Create('String map index is out of range.');
    end;

    result := f_entries[index].key;
end;

function Tnc_string_map.object_at(index : Integer) : TObject;
begin
    if (index < 0) or (index >= f_count) then
    begin
        raise ERangeError.Create('String map index is out of range.');
    end;

    result := f_entries[index].obj;
end;

function Tnc_string_map.value_at(index : Integer) : string;
begin
    if (index < 0) or (index >= f_count) then
    begin
        raise ERangeError.Create('String map index is out of range.');
    end;

    result := f_entries[index].text_value;
end;

procedure Tnc_string_map.set_object_at(index : Integer; obj : TObject);
begin
    if (index < 0) or (index >= f_count) then
    begin
        raise ERangeError.Create('String map index is out of range.');
    end;

    if f_owns_objects and Assigned(f_entries[index].obj) and
        (f_entries[index].obj <> obj) then
    begin
        f_entries[index].obj.Free;
    end;

    f_entries[index].obj := obj;
end;

procedure Tnc_string_map.set_value_at(index : Integer;
    const text_value : string);
begin
    if (index < 0) or (index >= f_count) then
    begin
        raise ERangeError.Create('String map index is out of range.');
    end;

    f_entries[index].text_value := text_value;
end;

procedure Tnc_string_map.assign_keys_from(other : Tnc_string_map);
var
    index : Integer;
begin
    clear;

    if not Assigned(other) then
    begin
        exit;
    end;

    reserve(other.count);

    for index := 0 to other.count - 1 do
    begin
        put(other.key_at(index), nil, other.value_at(index));
    end;
end;

procedure Tnc_string_map.assign_from_strings(strings : TStrings);
var
    index : Integer;
begin
    clear;

    if not Assigned(strings) then
    begin
        exit;
    end;

    reserve(strings.Count);

    for index := 0 to strings.Count - 1 do
    begin
        put(strings[index]);
    end;
end;

procedure Tnc_string_map.to_sorted_list(target : TStringList);
var
    index : Integer;
begin
    target.Sorted := false;
    target.Clear;
    target.CaseSensitive := true;
    target.UseLocale := false;
    target.Capacity := f_count;

    for index := 0 to f_count - 1 do
    begin
        target.AddObject(f_entries[index].key, f_entries[index].obj);
    end;

    if target.Count > 1 then
    begin
        target.CustomSort(@nc_sort_string_list_bytes);
    end;
end;

end.
