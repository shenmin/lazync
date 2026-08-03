unit nc_server_security;

{$mode objfpc}{$H+}

interface

function nc_constant_time_equal(left_value : string; right_value : string) : Boolean;
function nc_extract_bearer_token(authorization : string;
    out supplied_token : string) : Boolean;
function nc_new_csrf_token : string;

implementation

uses
    SysUtils,
    nc_file_ops;

function nc_constant_time_equal(left_value : string; right_value : string) : Boolean;
var
    difference : LongWord;
    index : Integer;
    left_byte : Byte;
    max_length : Integer;
    right_byte : Byte;
begin
    max_length := Length(left_value);

    if (Length(right_value) > max_length) then
    begin
        max_length := Length(right_value);
    end;

    difference := LongWord(Length(left_value) xor Length(right_value));

    for index := 1 to max_length do
    begin
        if (index <= Length(left_value)) then
        begin
            left_byte := Byte(left_value[index]);
        end
        else
        begin
            left_byte := 0;
        end;

        if (index <= Length(right_value)) then
        begin
            right_byte := Byte(right_value[index]);
        end
        else
        begin
            right_byte := 0;
        end;

        difference := difference or (left_byte xor right_byte);
    end;

    result := difference = 0;
end;

function nc_extract_bearer_token(authorization : string;
    out supplied_token : string) : Boolean;
const
    bearer_prefix = 'Bearer ';
begin
    supplied_token := '';
    authorization := Trim(authorization);
    result := CompareText(Copy(authorization, 1, Length(bearer_prefix)),
        bearer_prefix) = 0;

    if result then
    begin
        supplied_token := Copy(authorization, Length(bearer_prefix) + 1,
            MaxInt);
        result := supplied_token <> '';
    end;
end;

function nc_new_csrf_token : string;
begin
    result := nc_make_unique_id + nc_make_unique_id;
end;

end.
