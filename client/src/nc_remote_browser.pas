unit nc_remote_browser;

{$mode objfpc}{$H+}
{$codepage utf8}

interface

type
    Tnc_remote_entry_kind = (
        nc_remote_entry_file,
        nc_remote_entry_directory
    );

    Tnc_remote_entry = record
        relative_path : string;
        name : string;
        kind : Tnc_remote_entry_kind;
        size : Int64;
        modified_unix : Int64;
    end;

    Tnc_remote_entries = array of Tnc_remote_entry;

procedure nc_parse_remote_directory(content : RawByteString;
    out directory_path : string; out total_count : Integer;
    out entries : Tnc_remote_entries);
function nc_format_file_size(size : Int64) : string;
function nc_parent_directory(relative_path : string) : string;

implementation

uses
    Classes,
    fpjson,
    jsonparser,
    SysUtils,
    nc_path_rules;

const
    nc_max_remote_directory_entries = 100000;

function nc_checked_path(raw_path : string; allow_empty : Boolean) : string;
var
    message : string;
    status : Tnc_path_status;
begin
    if allow_empty and (raw_path = '') then
    begin
        result := '';
        exit;
    end;

    status := nc_check_relative_path(raw_path, result, message);

    if (status <> nc_path_ok) or (result <> raw_path) then
    begin
        raise Exception.Create('Remote directory response contains an invalid path.');
    end;
end;

function nc_child_path(directory_path : string; name : string) : string;
begin
    if (name = '') or (Pos('/', name) > 0) or (Pos('\', name) > 0) then
    begin
        raise Exception.Create('Remote directory response contains an invalid name.');
    end;

    if directory_path = '' then
    begin
        result := name;
    end
    else
    begin
        result := directory_path + '/' + name;
    end;
end;

procedure nc_parse_remote_directory(content : RawByteString;
    out directory_path : string; out total_count : Integer;
    out entries : Tnc_remote_entries);
var
    data : TJSONData;
    entry_array : TJSONArray;
    entry_data : TJSONObject;
    entry_kind : string;
    expected_path : string;
    index : Integer;
    json : TJSONObject;
    parsed_entries : Tnc_remote_entries;
    raw_path : string;
    seen_paths : TStringList;
begin
    directory_path := '';
    total_count := 0;
    entries := nil;
    SetCodePage(content, CP_UTF8, false);
    data := GetJSON(UTF8String(content));
    seen_paths := TStringList.Create;
    try
        if not (data is TJSONObject) then
        begin
            raise Exception.Create(
                'Server returned an invalid remote directory response.');
        end;

        json := TJSONObject(data);

        if (not json.Get('ok', false)) or
            (not (json.Find('entries') is TJSONArray)) then
        begin
            raise Exception.Create(
                'Server returned an invalid remote directory response.');
        end;

        directory_path := nc_checked_path(json.Get('path', ''), true);
        entry_array := TJSONArray(json.Find('entries'));
        total_count := json.Get('total', -1);

        if (total_count < 0) or
            (total_count > nc_max_remote_directory_entries) or
            (total_count <> entry_array.Count) then
        begin
            raise Exception.Create(
                'Remote directory entry count is inconsistent.');
        end;

        seen_paths.Sorted := true;
        seen_paths.CaseSensitive := false;
        SetLength(parsed_entries, entry_array.Count);

        for index := 0 to entry_array.Count - 1 do
        begin
            if not (entry_array[index] is TJSONObject) then
            begin
                raise Exception.Create(
                    'Remote directory response contains an invalid entry.');
            end;

            entry_data := TJSONObject(entry_array[index]);
            parsed_entries[index].name := entry_data.Get('name', '');
            raw_path := entry_data.Get('path', '');
            parsed_entries[index].relative_path :=
                nc_checked_path(raw_path, false);
            expected_path := nc_child_path(directory_path,
                parsed_entries[index].name);

            if parsed_entries[index].relative_path <> expected_path then
            begin
                raise Exception.Create(
                    'Remote directory response contains an entry outside its directory.');
            end;

            if seen_paths.IndexOf(parsed_entries[index].relative_path) >= 0 then
            begin
                raise Exception.Create(
                    'Remote directory response contains duplicate entries.');
            end;

            seen_paths.Add(parsed_entries[index].relative_path);
            entry_kind := entry_data.Get('type', '');

            if entry_kind = 'directory' then
            begin
                parsed_entries[index].kind := nc_remote_entry_directory;
            end
            else if entry_kind = 'file' then
            begin
                parsed_entries[index].kind := nc_remote_entry_file;
            end
            else
            begin
                raise Exception.Create(
                    'Remote directory response contains an invalid entry type.');
            end;

            parsed_entries[index].size := entry_data.Get('size', Int64(-1));
            parsed_entries[index].modified_unix :=
                entry_data.Get('modified_unix', Int64(-1));

            if (parsed_entries[index].size < 0) or
                (parsed_entries[index].modified_unix < 0) or
                ((parsed_entries[index].kind = nc_remote_entry_directory) and
                (parsed_entries[index].size <> 0)) then
            begin
                raise Exception.Create(
                    'Remote directory response contains invalid entry metadata.');
            end;
        end;

        entries := parsed_entries;
    finally
        seen_paths.Free;
        data.Free;
    end;
end;

function nc_format_file_size(size : Int64) : string;
const
    nc_kilobyte = Int64(1024);
    nc_megabyte = Int64(1024) * nc_kilobyte;
    nc_gigabyte = Int64(1024) * nc_megabyte;
    nc_terabyte = Int64(1024) * nc_gigabyte;
var
    divisor : Int64;
    suffix : string;
begin
    if size < 0 then
    begin
        raise Exception.Create('File size cannot be negative.');
    end;

    if size < nc_kilobyte then
    begin
        result := IntToStr(size) + ' B';
        exit;
    end;

    if size < nc_megabyte then
    begin
        divisor := nc_kilobyte;
        suffix := ' KB';
    end
    else if size < nc_gigabyte then
    begin
        divisor := nc_megabyte;
        suffix := ' MB';
    end
    else if size < nc_terabyte then
    begin
        divisor := nc_gigabyte;
        suffix := ' GB';
    end
    else
    begin
        divisor := nc_terabyte;
        suffix := ' TB';
    end;

    result := FormatFloat('0.#', size / divisor) + suffix;
end;

function nc_parent_directory(relative_path : string) : string;
var
    index : Integer;
begin
    result := '';

    for index := Length(relative_path) downto 1 do
    begin
        if relative_path[index] = '/' then
        begin
            result := Copy(relative_path, 1, index - 1);
            exit;
        end;
    end;
end;

end.
