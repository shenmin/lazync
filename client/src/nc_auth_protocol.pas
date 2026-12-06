unit nc_auth_protocol;

{$mode objfpc}{$H+}
{$codepage utf8}

interface

type
    Tnc_remote_device_item = record
        device_id : string;
        device_name : string;
        created_unix : Int64;
        last_used_unix : Int64;
        current_session : Boolean;
    end;

    Tnc_remote_device_items = array of Tnc_remote_device_item;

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
procedure nc_parse_device_list_response(content : RawByteString;
    out current_device_id : string; out devices : Tnc_remote_device_items);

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

procedure nc_parse_device_list_response(content : RawByteString;
    out current_device_id : string; out devices : Tnc_remote_device_items);
var
    char_index : Integer;
    data : TJSONData;
    devices_array : TJSONArray;
    index : Integer;
    item_json : TJSONObject;
    raw_name : string;
    response_json : TJSONObject;
begin
    current_device_id := '';
    devices := nil;
    data := GetJSON(UTF8String(content));
    try
        if (not Assigned(data)) or (data.JSONType <> jtObject) then
        begin
            raise Exception.Create(
                'Device list response is not a JSON object.');
        end;

        response_json := TJSONObject(data);

        if not response_json.Get('ok', false) then
        begin
            raise Exception.Create(
                'Device list response did not report success.');
        end;

        current_device_id := LowerCase(Trim(
            response_json.Get('current_device_id', '')));

        if (current_device_id <> '') and
            (not nc_identifier_valid(current_device_id)) then
        begin
            raise Exception.Create(
                'Device list response contains an invalid session device ID.');
        end;

        devices_array := response_json.Get('devices', TJSONArray(nil));

        if (not Assigned(devices_array)) or (devices_array.Count > 256) then
        begin
            raise Exception.Create(
                'Device list response contains an invalid devices array.');
        end;

        SetLength(devices, devices_array.Count);

        for index := 0 to devices_array.Count - 1 do
        begin
            if devices_array[index].JSONType <> jtObject then
            begin
                raise Exception.Create(
                    'Device list entry is not a JSON object.');
            end;

            item_json := TJSONObject(devices_array[index]);
            devices[index].device_id := LowerCase(Trim(
                item_json.Get('device_id', '')));
            raw_name := Trim(item_json.Get('device_name', ''));
            devices[index].created_unix := item_json.Get('created_unix',
                Int64(-1));
            devices[index].last_used_unix := item_json.Get('last_used_unix',
                Int64(-1));
            devices[index].current_session := item_json.Get('current_session',
                false);

            if (not nc_identifier_valid(devices[index].device_id)) or
                (raw_name = '') or (Length(raw_name) > 128) or
                (devices[index].created_unix < 0) or
                (devices[index].last_used_unix < 0) then
            begin
                devices := nil;
                raise Exception.Create(
                    'Device list response contains invalid device metadata.');
            end;

            for char_index := 1 to Length(raw_name) do
            begin
                if (Byte(raw_name[char_index]) < 32) or
                    (Byte(raw_name[char_index]) = 127) then
                begin
                    devices := nil;
                    raise Exception.Create(
                        'Device list response contains invalid characters.');
                end;
            end;

            devices[index].device_name := raw_name;
        end;
    finally
        data.Free;
    end;
end;

end.
