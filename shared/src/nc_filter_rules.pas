unit nc_filter_rules;

{$mode objfpc}{$H+}

interface

type
    Tnc_filter_rule_kind = (
        nc_filter_exact_file,
        nc_filter_exact_dir,
        nc_filter_glob,
        nc_filter_extension
    );

    Tnc_filter_rule = record
        kind : Tnc_filter_rule_kind;
        pattern : string;
        enabled : Boolean;
    end;

function nc_make_filter_rule(kind : Tnc_filter_rule_kind; pattern : string; enabled : Boolean) : Tnc_filter_rule;
function nc_filter_match_path(rule : Tnc_filter_rule; relative_path : string; is_dir : Boolean) : Boolean;

implementation

uses
    SysUtils,
    nc_path_rules;

function nc_make_filter_rule(kind : Tnc_filter_rule_kind; pattern : string; enabled : Boolean) : Tnc_filter_rule;
begin
    result.kind := kind;
    result.pattern := pattern;
    result.enabled := enabled;
end;

function nc_trim_trailing_slash(value : string) : string;
begin
    result := value;

    while (Length(result) > 0) and (result[Length(result)] = '/') do
    begin
        Delete(result, Length(result), 1);
    end;
end;

function nc_glob_match(pattern : string; text : string) : Boolean;
var
    memo : array of ShortInt;
    pattern_length : Integer;
    text_length : Integer;

    function memo_index(pattern_index : Integer; text_index : Integer) : Integer;
    begin
        result := pattern_index * (text_length + 2) + text_index;
    end;

    function match_at(pattern_index : Integer; text_index : Integer) : Boolean;
    var
        cached : ShortInt;
        double_star : Boolean;
        next_pattern_index : Integer;
    begin
        cached := memo[memo_index(pattern_index, text_index)];

        if (cached >= 0) then
        begin
            result := cached = 1;
            exit;
        end;

        if (pattern_index > pattern_length) then
        begin
            result := text_index > text_length;
        end
        else if (pattern[pattern_index] = '*') then
        begin
            double_star := (pattern_index < pattern_length) and
                (pattern[pattern_index + 1] = '*');

            if double_star then
            begin
                next_pattern_index := pattern_index + 2;

                if (next_pattern_index <= pattern_length) and
                    (pattern[next_pattern_index] = '/') then
                begin
                    Inc(next_pattern_index);
                end;

                result := match_at(next_pattern_index, text_index) or
                    ((text_index <= text_length) and match_at(pattern_index, text_index + 1));
            end
            else
            begin
                result := match_at(pattern_index + 1, text_index) or
                    ((text_index <= text_length) and (text[text_index] <> '/') and
                    match_at(pattern_index, text_index + 1));
            end;
        end
        else if (text_index > text_length) then
        begin
            result := false;
        end
        else if (pattern[pattern_index] = '?') then
        begin
            result := (text[text_index] <> '/') and
                match_at(pattern_index + 1, text_index + 1);
        end
        else
        begin
            result := (pattern[pattern_index] = text[text_index]) and
                match_at(pattern_index + 1, text_index + 1);
        end;

        if result then
        begin
            memo[memo_index(pattern_index, text_index)] := 1;
        end
        else
        begin
            memo[memo_index(pattern_index, text_index)] := 0;
        end;
    end;

begin
    pattern_length := Length(pattern);
    text_length := Length(text);
    SetLength(memo, (pattern_length + 2) * (text_length + 2));
    FillChar(memo[0], Length(memo) * SizeOf(ShortInt), $ff);
    result := match_at(1, 1);
end;

function nc_path_extension(relative_path : string) : string;
var
    index : SizeInt;
    last_dot : SizeInt;
    last_slash : SizeInt;
begin
    last_dot := 0;
    last_slash := 0;

    for index := 1 to Length(relative_path) do
    begin
        if (relative_path[index] = '/') then
        begin
            last_slash := index;
        end
        else if (relative_path[index] = '.') then
        begin
            last_dot := index;
        end;
    end;

    if (last_dot > last_slash) then
    begin
        result := Copy(relative_path, last_dot, Length(relative_path) - last_dot + 1);
    end
    else
    begin
        result := '';
    end;
end;

function nc_filter_match_path(rule : Tnc_filter_rule; relative_path : string; is_dir : Boolean) : Boolean;
var
    normalized_path : string;
    normalized_pattern : string;
    prefix : string;
begin
    result := false;

    if not rule.enabled then
    begin
        exit;
    end;

    normalized_path := LowerCase(nc_normalize_relative_path(relative_path));
    normalized_pattern := LowerCase(nc_normalize_relative_path(rule.pattern));

    case rule.kind of
        nc_filter_exact_file:
        begin
            result := (not is_dir) and (normalized_path = normalized_pattern);
        end;

        nc_filter_exact_dir:
        begin
            normalized_pattern := nc_trim_trailing_slash(normalized_pattern);
            prefix := normalized_pattern + '/';
            result := (normalized_path = normalized_pattern) or
                (Copy(normalized_path, 1, Length(prefix)) = prefix);
        end;

        nc_filter_glob:
        begin
            result := nc_glob_match(normalized_pattern, normalized_path);
        end;

        nc_filter_extension:
        begin
            if (normalized_pattern <> '') and (normalized_pattern[1] <> '.') then
            begin
                normalized_pattern := '.' + normalized_pattern;
            end;

            result := (not is_dir) and (nc_path_extension(normalized_path) = normalized_pattern);
        end;
    end;
end;

end.
