unit nc_auth_protocol;

{$mode objfpc}{$H+}
{$codepage utf8}

interface

function nc_opaque_token_valid(value : string) : Boolean;
procedure nc_parse_login_response(content : RawByteString;
    out session_token : string; out instance_id : string;
    out account_id : string; out username : string);
procedure nc_parse_device_response(content : RawByteString;
    out instance_id : string; out account_id : string;
    out device_id : string; out device_token : string);
procedure nc_parse_refresh_response(content : RawByteString;
    out session_token : string; out instance_id : string;
    out account_id : string);

implementation

uses
    fpjson,
    jsonparser,
    SysUtils;

function nc_identifier_valid(value : string) : Boolean;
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

function nc_opaque_token_valid(value : string) : Boolean;
var
    index : Integer;
begin
    result := (Length(value) >= 32) and (Length(value) <= 512);

    if not result then
    begin
        exit;
    end;

    for index := 1 to Length(value) do
    begin
        if (Ord(value[index]) < 33) or (Ord(value[index]) > 126) then
        begin
            result := false;
            exit;
        end;
    end;
end;

function nc_username_valid(value : string) : Boolean;
var
    index : Integer;
begin
    result := (value = Trim(value)) and (Length(value) >= 1) and
        (Length(value) <= 128);

    if not result then
    begin
        exit;
    end;

    for index := 1 to Length(value) do
    begin
        if (Byte(value[index]) < 32) or (Byte(value[index]) = 127) then
        begin
            result := false;
            exit;
        end;
    end;
end;

procedure nc_parse_login_response(content : RawByteString;
    out session_token : string; out instance_id : string;
    out account_id : string; out username : string);
var
    data : TJSONData;
    response_json : TJSONObject;
begin
    session_token := '';
    instance_id := '';
    account_id := '';
    username := '';
    data := GetJSON(UTF8String(content));
    try
        if (not Assigned(data)) or (data.JSONType <> jtObject) then
        begin
            raise Exception.Create('Login response is not a JSON object.');
        end;

        response_json := TJSONObject(data);
        session_token := response_json.Get('session_token', '');
        instance_id := LowerCase(response_json.Get('instance_id', ''));
        account_id := LowerCase(response_json.Get('account_id', ''));
        username := response_json.Get('username', '');

        if (not nc_opaque_token_valid(session_token)) or
            (not nc_identifier_valid(instance_id)) or
            (not nc_identifier_valid(account_id)) or
            (not nc_username_valid(username)) then
        begin
            session_token := '';
            raise Exception.Create(
                'Login response contains invalid identity data.');
        end;
    finally
        data.Free;
    end;
end;

procedure nc_parse_device_response(content : RawByteString;
    out instance_id : string; out account_id : string;
    out device_id : string; out device_token : string);
var
    data : TJSONData;
    response_json : TJSONObject;
begin
    instance_id := '';
    account_id := '';
    device_id := '';
    device_token := '';
    data := GetJSON(UTF8String(content));
    try
        if (not Assigned(data)) or (data.JSONType <> jtObject) then
        begin
            raise Exception.Create('Device response is not a JSON object.');
        end;

        response_json := TJSONObject(data);
        instance_id := LowerCase(response_json.Get('instance_id', ''));
        account_id := LowerCase(response_json.Get('account_id', ''));
        device_id := LowerCase(response_json.Get('device_id', ''));
        device_token := response_json.Get('device_token', '');

        if (not nc_identifier_valid(instance_id)) or
            (not nc_identifier_valid(account_id)) or
            (not nc_identifier_valid(device_id)) or
            (not nc_opaque_token_valid(device_token)) then
        begin
            device_token := '';
            raise Exception.Create(
                'Device response contains invalid identity data.');
        end;
    finally
        data.Free;
    end;
end;

procedure nc_parse_refresh_response(content : RawByteString;
    out session_token : string; out instance_id : string;
    out account_id : string);
var
    data : TJSONData;
    response_json : TJSONObject;
begin
    session_token := '';
    instance_id := '';
    account_id := '';
    data := GetJSON(UTF8String(content));
    try
        if (not Assigned(data)) or (data.JSONType <> jtObject) then
        begin
            raise Exception.Create('Refresh response is not a JSON object.');
        end;

        response_json := TJSONObject(data);
        session_token := response_json.Get('session_token', '');
        instance_id := LowerCase(response_json.Get('instance_id', ''));
        account_id := LowerCase(response_json.Get('account_id', ''));

        if (not nc_opaque_token_valid(session_token)) or
            (not nc_identifier_valid(instance_id)) or
            (not nc_identifier_valid(account_id)) then
        begin
            session_token := '';
            raise Exception.Create(
                'Refresh response contains invalid identity data.');
        end;
    finally
        data.Free;
    end;
end;

end.
