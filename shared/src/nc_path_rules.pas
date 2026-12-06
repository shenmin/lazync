unit nc_path_rules;

{$mode objfpc}{$H+}
{$codepage utf8}

interface

const
    nc_max_relative_path_bytes = 2048;
    nc_max_path_depth = 64;
    nc_max_path_segment_bytes = 240;
    nc_max_physical_path_bytes = 3800;

type
    Tnc_path_status = (
        nc_path_ok,
        nc_path_empty,
        nc_path_absolute,
        nc_path_parent_ref,
        nc_path_too_long,
        nc_path_too_deep,
        nc_path_segment_too_long,
        nc_path_invalid_char,
        nc_path_reserved_name
    );

function nc_normalize_relative_path(raw_path : string) : string;
function nc_check_relative_path(raw_path : string; out normalized_path : string; out message : string) : Tnc_path_status;
function nc_path_status_to_code(status : Tnc_path_status) : string;
function nc_path_status_to_text(status : Tnc_path_status) : string;
{ Case-insensitive comparison key for a path. Two paths with the same key are
  the same file on Windows and on other case-insensitive file systems. Every
  code point is mapped to upper case and back to lower case, which also
  matches letters such as final and medial sigma. A path without non-ASCII
  letters folds exactly like LowerCase. }
function nc_path_case_key(relative_path : string) : string;
function nc_utf8_truncate_bytes(const text : string;
    max_bytes : Integer) : string;
function nc_build_conflict_copy_path(const relative_path : string;
    const timestamp_tag : string; const short_tag : string;
    attempt : Integer; out conflict_path : string) : Boolean;

implementation

uses
    Character,
    Classes,
    SysUtils,
    nc_error_codes;

function nc_path_case_key(relative_path : string) : string;
var
    index : Integer;
    needs_unicode : Boolean;
begin
    needs_unicode := false;

    for index := 1 to Length(relative_path) do
    begin
        if Ord(relative_path[index]) >= $80 then
        begin
            needs_unicode := true;
            break;
        end;
    end;

    if not needs_unicode then
    begin
        result := LowerCase(relative_path);
        exit;
    end;

    result := UTF8Encode(Character.ToLower(Character.ToUpper(
        UTF8Decode(relative_path))));
end;

function nc_utf8_truncate_bytes(const text : string;
    max_bytes : Integer) : string;
var
    b : Byte;
    b2 : Byte;
    b3 : Byte;
    b4 : Byte;
    pos_idx : Integer;
    seq_len : Integer;
begin
    if max_bytes <= 0 then
    begin
        result := '';
        exit;
    end;

    if Length(text) <= max_bytes then
    begin
        result := text;
        exit;
    end;

    pos_idx := 1;

    while pos_idx <= Length(text) do
    begin
        b := Ord(text[pos_idx]);

        if b < $80 then
        begin
            seq_len := 1;
        end
        else if (b >= $C2) and (b <= $DF) then
        begin
            if pos_idx + 1 > Length(text) then
            begin
                break;
            end;

            b2 := Ord(text[pos_idx + 1]);

            if (b2 and $C0) <> $80 then
            begin
                break;
            end;

            seq_len := 2;
        end
        else if (b >= $E0) and (b <= $EF) then
        begin
            if pos_idx + 2 > Length(text) then
            begin
                break;
            end;

            b2 := Ord(text[pos_idx + 1]);
            b3 := Ord(text[pos_idx + 2]);

            if ((b2 and $C0) <> $80) or ((b3 and $C0) <> $80) then
            begin
                break;
            end;

            seq_len := 3;
        end
        else if (b >= $F0) and (b <= $F4) then
        begin
            if pos_idx + 3 > Length(text) then
            begin
                break;
            end;

            b2 := Ord(text[pos_idx + 1]);
            b3 := Ord(text[pos_idx + 2]);
            b4 := Ord(text[pos_idx + 3]);

            if ((b2 and $C0) <> $80) or ((b3 and $C0) <> $80) or
                ((b4 and $C0) <> $80) then
            begin
                break;
            end;

            seq_len := 4;
        end
        else
        begin
            break;
        end;

        if pos_idx + seq_len - 1 > max_bytes then
        begin
            break;
        end;

        Inc(pos_idx, seq_len);
    end;

    result := Copy(text, 1, pos_idx - 1);
end;

function nc_sanitize_conflict_token(const raw_tag : string) : string;
var
    ch : Char;
    index : Integer;
begin
    result := '';

    for index := 1 to Length(raw_tag) do
    begin
        ch := raw_tag[index];

        if ch in ['0'..'9', 'a'..'z', 'A'..'Z', '-', '_'] then
        begin
            result := result + ch;
        end;
    end;
end;

function nc_build_conflict_copy_path(const relative_path : string;
    const timestamp_tag : string; const short_tag : string;
    attempt : Integer; out conflict_path : string) : Boolean;
var
    base_name : string;
    candidate : string;
    clean_short : string;
    clean_stamp : string;
    dir_prefix : string;
    dot_pos : Integer;
    ext : string;
    index : Integer;
    max_seg_bytes : Integer;
    max_stem_bytes : Integer;
    message : string;
    normalized : string;
    slash_pos : Integer;
    stem : string;
    suffix : string;
begin
    conflict_path := '';
    result := false;

    if nc_check_relative_path(relative_path, normalized, message) <>
        nc_path_ok then
    begin
        exit;
    end;

    slash_pos := LastDelimiter('/', normalized);

    if slash_pos > 0 then
    begin
        dir_prefix := Copy(normalized, 1, slash_pos);
        base_name := Copy(normalized, slash_pos + 1, MaxInt);
    end
    else
    begin
        dir_prefix := '';
        base_name := normalized;
    end;

    dot_pos := 0;

    for index := Length(base_name) downto 2 do
    begin
        if base_name[index] = '.' then
        begin
            dot_pos := index;
            break;
        end;
    end;

    if (dot_pos > 1) and (Length(base_name) - dot_pos + 1 <= 40) then
    begin
        stem := Copy(base_name, 1, dot_pos - 1);
        ext := Copy(base_name, dot_pos, MaxInt);
    end
    else
    begin
        stem := base_name;
        ext := '';
    end;

    clean_stamp := nc_sanitize_conflict_token(timestamp_tag);

    if clean_stamp = '' then
    begin
        clean_stamp := '00000000-000000';
    end;

    clean_short := Copy(LowerCase(nc_sanitize_conflict_token(short_tag)), 1, 8);
    suffix := ' (conflict ' + clean_stamp;

    if clean_short <> '' then
    begin
        suffix := suffix + '-' + clean_short;
    end;

    if attempt > 0 then
    begin
        suffix := suffix + '-' + IntToStr(attempt);
    end;

    suffix := suffix + ')' + ext;
    max_seg_bytes := nc_max_path_segment_bytes;

    if nc_max_relative_path_bytes - Length(dir_prefix) < max_seg_bytes then
    begin
        max_seg_bytes := nc_max_relative_path_bytes - Length(dir_prefix);
    end;

    if Length(suffix) > max_seg_bytes then
    begin
        { Drop extension only when parent path approaches 2048-byte limit. }
        ext := '';
        suffix := ' (conflict ' + clean_stamp;

        if clean_short <> '' then
        begin
            suffix := suffix + '-' + clean_short;
        end;

        if attempt > 0 then
        begin
            suffix := suffix + '-' + IntToStr(attempt);
        end;

        suffix := suffix + ')';

        if Length(suffix) > max_seg_bytes then
        begin
            exit;
        end;
    end;

    max_stem_bytes := max_seg_bytes - Length(suffix);
    stem := nc_utf8_truncate_bytes(stem, max_stem_bytes);

    if (stem = '') and (max_stem_bytes >= 4) then
    begin
        stem := 'file';
    end;

    if stem = '' then
    begin
        Delete(suffix, 1, 1);
    end;

    candidate := dir_prefix + stem + suffix;

    if nc_check_relative_path(candidate, conflict_path, message) =
        nc_path_ok then
    begin
        result := conflict_path <> normalized;
    end;
end;

procedure nc_split_path(path : string; list : TStrings);
var
    index : Integer;
    part : string;
begin
    list.Clear;
    part := '';

    for index := 1 to Length(path) do
    begin
        if (path[index] = '/') then
        begin
            list.Add(part);
            part := '';
        end
        else
        begin
            part := part + path[index];
        end;
    end;

    list.Add(part);
end;

function nc_is_absolute_path(raw_path : string) : Boolean;
begin
    result := false;

    if (raw_path = '') then
    begin
        exit;
    end;

    if (raw_path[1] = '/') or (raw_path[1] = '\') then
    begin
        result := true;
        exit;
    end;

    if (Length(raw_path) >= 2) and (raw_path[2] = ':') then
    begin
        result := true;
        exit;
    end;

    if (Length(raw_path) >= 2) and
        (((raw_path[1] = '/') and (raw_path[2] = '/')) or
        ((raw_path[1] = '\') and (raw_path[2] = '\'))) then
    begin
        result := true;
    end;
end;

function nc_has_invalid_char(segment : string) : Boolean;
var
    index : Integer;
    value : Byte;
begin
    result := false;

    if (segment = '') then
    begin
        exit;
    end;

    for index := 1 to Length(segment) do
    begin
        value := Ord(segment[index]);

        if (value < 32) or
            (segment[index] in ['<', '>', ':', '"', '|', '?', '*']) then
        begin
            result := true;
            exit;
        end;
    end;

    if (segment[Length(segment)] = ' ') or (segment[Length(segment)] = '.') then
    begin
        result := true;
    end;
end;

function nc_is_windows_reserved_name(segment : string) : Boolean;
var
    base_name : string;
    dot_pos : Integer;
begin
    base_name := UpperCase(segment);
    dot_pos := Pos('.', base_name);

    if (dot_pos > 0) then
    begin
        base_name := Copy(base_name, 1, dot_pos - 1);
    end;

    result :=
        (base_name = 'CON') or
        (base_name = 'PRN') or
        (base_name = 'AUX') or
        (base_name = 'NUL') or
        (base_name = 'COM1') or
        (base_name = 'COM2') or
        (base_name = 'COM3') or
        (base_name = 'COM4') or
        (base_name = 'COM5') or
        (base_name = 'COM6') or
        (base_name = 'COM7') or
        (base_name = 'COM8') or
        (base_name = 'COM9') or
        (base_name = 'LPT1') or
        (base_name = 'LPT2') or
        (base_name = 'LPT3') or
        (base_name = 'LPT4') or
        (base_name = 'LPT5') or
        (base_name = 'LPT6') or
        (base_name = 'LPT7') or
        (base_name = 'LPT8') or
        (base_name = 'LPT9');
end;

function nc_normalize_relative_path(raw_path : string) : string;
var
    index : Integer;
    part : string;
    normalized : string;
    parts : TStringList;
begin
    normalized := StringReplace(raw_path, '\', '/', [rfReplaceAll]);

    while (Pos('//', normalized) > 0) do
    begin
        normalized := StringReplace(normalized, '//', '/', [rfReplaceAll]);
    end;

    result := '';
    parts := TStringList.Create;
    try
        nc_split_path(normalized, parts);

        for index := 0 to parts.Count - 1 do
        begin
            part := parts[index];

            if (part = '') or (part = '.') then
            begin
                continue;
            end;

            if (result <> '') then
            begin
                result := result + '/';
            end;

            result := result + part;
        end;
    finally
        parts.Free;
    end;
end;

function nc_check_relative_path(raw_path : string; out normalized_path : string; out message : string) : Tnc_path_status;
var
    depth : Integer;
    index : Integer;
    segment : string;
    parts : TStringList;
begin
    normalized_path := '';
    message := '';

    if (raw_path = '') then
    begin
        message := 'Path is empty.';
        result := nc_path_empty;
        exit;
    end;

    if nc_is_absolute_path(raw_path) then
    begin
        message := 'Absolute paths are not allowed.';
        result := nc_path_absolute;
        exit;
    end;

    normalized_path := nc_normalize_relative_path(raw_path);

    if (normalized_path = '') then
    begin
        message := 'Path is empty after normalization.';
        result := nc_path_empty;
        exit;
    end;

    if (Length(normalized_path) > nc_max_relative_path_bytes) then
    begin
        message := Format('Path is longer than %d UTF-8 bytes.', [nc_max_relative_path_bytes]);
        result := nc_path_too_long;
        exit;
    end;

    parts := TStringList.Create;
    try
        nc_split_path(normalized_path, parts);
        depth := parts.Count;

        if (depth > nc_max_path_depth) then
        begin
            message := Format('Path depth is greater than %d.', [nc_max_path_depth]);
            result := nc_path_too_deep;
            exit;
        end;

        for index := 0 to parts.Count - 1 do
        begin
            segment := parts[index];

            if (segment = '..') then
            begin
                message := 'Parent directory references are not allowed.';
                result := nc_path_parent_ref;
                exit;
            end;

            if (Length(segment) > nc_max_path_segment_bytes) then
            begin
                message := Format('Path segment is longer than %d UTF-8 bytes.', [nc_max_path_segment_bytes]);
                result := nc_path_segment_too_long;
                exit;
            end;

            if nc_has_invalid_char(segment) then
            begin
                message := 'Path contains a Windows-incompatible character or segment ending.';
                result := nc_path_invalid_char;
                exit;
            end;

            if nc_is_windows_reserved_name(segment) then
            begin
                message := 'Path segment uses a Windows reserved name.';
                result := nc_path_reserved_name;
                exit;
            end;
        end;
    finally
        parts.Free;
    end;

    message := 'Path is valid.';
    result := nc_path_ok;
end;

function nc_path_status_to_code(status : Tnc_path_status) : string;
begin
    case status of
        nc_path_ok:
            result := nc_error_ok;
        nc_path_empty:
            result := nc_error_path_empty;
        nc_path_absolute:
            result := nc_error_path_absolute;
        nc_path_parent_ref:
            result := nc_error_path_parent_ref;
        nc_path_too_long:
            result := nc_error_path_too_long;
        nc_path_too_deep:
            result := nc_error_path_too_deep;
        nc_path_segment_too_long:
            result := nc_error_path_segment_too_long;
        nc_path_invalid_char:
            result := nc_error_path_invalid_char;
        nc_path_reserved_name:
            result := nc_error_path_reserved_name;
    end;
end;

function nc_path_status_to_text(status : Tnc_path_status) : string;
begin
    case status of
        nc_path_ok:
            result := 'OK';
        nc_path_empty:
            result := 'Empty path';
        nc_path_absolute:
            result := 'Absolute path';
        nc_path_parent_ref:
            result := 'Parent directory reference';
        nc_path_too_long:
            result := 'Path too long';
        nc_path_too_deep:
            result := 'Path too deep';
        nc_path_segment_too_long:
            result := 'Path segment too long';
        nc_path_invalid_char:
            result := 'Invalid path character';
        nc_path_reserved_name:
            result := 'Windows reserved name';
    end;
end;

end.
