unit nc_secure_credentials;

{$mode objfpc}{$H+}

interface

function nc_secure_credentials_available : Boolean;
function nc_load_password(server_url : string; username : string;
    out password : string) : Boolean;
procedure nc_store_password(server_url : string; username : string;
    password : string);
procedure nc_delete_password(server_url : string; username : string);
function nc_load_access_token(server_url : string;
    out access_token : string) : Boolean;
procedure nc_store_access_token(server_url : string; access_token : string);
procedure nc_delete_access_token(server_url : string);
function nc_load_device_token(credential_id : string;
    out device_token : string) : Boolean;
procedure nc_store_device_token(credential_id : string;
    device_token : string);
procedure nc_delete_device_token(credential_id : string);

implementation

uses
    SysUtils,
    nc_hash
    {$IFDEF WINDOWS}
    , JwaWinCred
    , Windows
    {$ENDIF}
    ;

function nc_normalize_credential_url(server_url : string) : string;
begin
    result := LowerCase(Trim(server_url));

    while (Length(result) > 0) and (result[Length(result)] = '/') do
    begin
        Delete(result, Length(result), 1);
    end;

    if result = '' then
    begin
        raise Exception.Create('Server URL is required for secure credential storage.');
    end;
end;

function nc_credential_target(server_url : string) : WideString;
begin
    result := WideString('Lazync/access-token/' +
        nc_sha256_string(nc_normalize_credential_url(server_url)));
end;

function nc_password_target(server_url : string; username : string) : WideString;
begin
    username := Trim(username);

    if (username = '') or (Length(username) > 128) then
    begin
        raise Exception.Create(
            'Username is required for secure credential storage.');
    end;

    result := WideString('Lazync/password/' + nc_sha256_string(
        nc_normalize_credential_url(server_url) + #1 + LowerCase(username)));
end;

function nc_device_credential_target(credential_id : string) : WideString;
var
    index : Integer;
begin
    credential_id := LowerCase(Trim(credential_id));

    if Length(credential_id) <> 32 then
    begin
        raise Exception.Create('Lazync credential identity is invalid.');
    end;

    for index := 1 to Length(credential_id) do
    begin
        if not (credential_id[index] in ['0'..'9', 'a'..'f']) then
        begin
            raise Exception.Create('Lazync credential identity is invalid.');
        end;
    end;

    result := WideString('Lazync/device-token/' + credential_id);
end;

procedure nc_validate_password_secret(password : string);
begin
    if (Length(password) < 1) or (Length(password) > 512) then
    begin
        raise Exception.Create(
            'Password must contain between 1 and 512 UTF-8 bytes.');
    end;
end;

procedure nc_validate_access_token(access_token : string);
var
    index : Integer;
begin
    if (Length(access_token) < 16) or (Length(access_token) > 512) then
    begin
        raise Exception.Create(
            'Access token must contain between 16 and 512 characters.');
    end;

    for index := 1 to Length(access_token) do
    begin
        if (Ord(access_token[index]) < 33) or
            (Ord(access_token[index]) > 126) then
        begin
            raise Exception.Create(
                'Access token must contain printable ASCII characters only.');
        end;
    end;
end;

{$IFDEF WINDOWS}
const
    nc_error_not_found = 1168;

procedure nc_raise_credential_error(operation : string; error_code : DWORD);
begin
    raise Exception.Create(operation + ' failed: ' +
        SysErrorMessage(error_code) + ' (' + IntToStr(error_code) + ').');
end;
{$ENDIF}

function nc_secure_credentials_available : Boolean;
begin
    {$IFDEF WINDOWS}
    result := true;
    {$ELSE}
    result := false;
    {$ENDIF}
end;

function nc_load_password(server_url : string; username : string;
    out password : string) : Boolean;
{$IFDEF WINDOWS}
var
    blob : RawByteString;
    credential : PCREDENTIALW;
    error_code : DWORD;
    target_name : WideString;
{$ENDIF}
begin
    password := '';
    result := false;
    {$IFDEF WINDOWS}
    target_name := nc_password_target(server_url, username);
    credential := nil;

    if not CredReadW(PWideChar(target_name), CRED_TYPE_GENERIC, 0,
        credential) then
    begin
        error_code := GetLastError;

        if error_code = nc_error_not_found then
        begin
            exit;
        end;

        nc_raise_credential_error('Reading the Lazync password', error_code);
    end;

    try
        if (credential^.CredentialBlobSize < 1) or
            (credential^.CredentialBlobSize > 512) or
            (credential^.CredentialBlob = nil) then
        begin
            raise Exception.Create('Stored Lazync password is invalid.');
        end;

        SetLength(blob, credential^.CredentialBlobSize);
        Move(credential^.CredentialBlob^, Pointer(blob)^,
            credential^.CredentialBlobSize);
        SetLength(password, Length(blob));
        Move(Pointer(blob)^, Pointer(password)^, Length(blob));
        nc_validate_password_secret(password);
        result := true;
    finally
        if Length(blob) > 0 then
        begin
            FillChar(Pointer(blob)^, Length(blob), 0);
        end;

        blob := '';
        CredFree(credential);
    end;
    {$ENDIF}
end;

procedure nc_store_password(server_url : string; username : string;
    password : string);
{$IFDEF WINDOWS}
var
    blob : RawByteString;
    comment : WideString;
    credential : CREDENTIALW;
    error_code : DWORD;
    target_name : WideString;
    user_name : WideString;
{$ENDIF}
begin
    nc_validate_password_secret(password);
    {$IFDEF WINDOWS}
    target_name := nc_password_target(server_url, username);
    comment := WideString('Lazync password for ' + Trim(username) + ' at ' +
        nc_normalize_credential_url(server_url));
    user_name := WideString(Trim(username));
    SetLength(blob, Length(password));

    if Length(blob) > 0 then
    begin
        Move(Pointer(password)^, Pointer(blob)^, Length(blob));
    end;
    FillChar(credential, SizeOf(credential), 0);
    credential.Type_ := CRED_TYPE_GENERIC;
    credential.TargetName := PWideChar(target_name);
    credential.Comment := PWideChar(comment);
    credential.CredentialBlobSize := Length(blob);
    credential.CredentialBlob := PByte(Pointer(blob));
    credential.Persist := CRED_PERSIST_LOCAL_MACHINE;
    credential.UserName := PWideChar(user_name);
    try
        if not CredWriteW(@credential, 0) then
        begin
            error_code := GetLastError;
            nc_raise_credential_error('Saving the Lazync password',
                error_code);
        end;
    finally
        if Length(blob) > 0 then
        begin
            FillChar(Pointer(blob)^, Length(blob), 0);
        end;

        blob := '';
    end;
    {$ELSE}
    raise Exception.Create('Secure credential storage is unavailable.');
    {$ENDIF}
end;

procedure nc_delete_password(server_url : string; username : string);
{$IFDEF WINDOWS}
var
    error_code : DWORD;
    target_name : WideString;
{$ENDIF}
begin
    {$IFDEF WINDOWS}
    target_name := nc_password_target(server_url, username);

    if not CredDeleteW(PWideChar(target_name), CRED_TYPE_GENERIC, 0) then
    begin
        error_code := GetLastError;

        if error_code <> nc_error_not_found then
        begin
            nc_raise_credential_error('Deleting the Lazync password',
                error_code);
        end;
    end;
    {$ENDIF}
end;

function nc_load_access_token(server_url : string;
    out access_token : string) : Boolean;
{$IFDEF WINDOWS}
var
    blob : RawByteString;
    credential : PCREDENTIALW;
    error_code : DWORD;
    target_name : WideString;
{$ENDIF}
begin
    access_token := '';
    result := false;
    {$IFDEF WINDOWS}
    target_name := nc_credential_target(server_url);
    credential := nil;

    if not CredReadW(PWideChar(target_name), CRED_TYPE_GENERIC, 0,
        credential) then
    begin
        error_code := GetLastError;

        if error_code = nc_error_not_found then
        begin
            exit;
        end;

        nc_raise_credential_error('Reading the Lazync credential', error_code);
    end;

    try
        if (credential^.CredentialBlobSize < 16) or
            (credential^.CredentialBlobSize > CRED_MAX_CREDENTIAL_BLOB_SIZE) or
            (credential^.CredentialBlob = nil) then
        begin
            raise Exception.Create('Stored Lazync access token is invalid.');
        end;

        SetLength(blob, credential^.CredentialBlobSize);
        Move(credential^.CredentialBlob^, Pointer(blob)^,
            credential^.CredentialBlobSize);
        SetLength(access_token, Length(blob));
        Move(Pointer(blob)^, Pointer(access_token)^, Length(blob));
        nc_validate_access_token(access_token);
        result := true;
    finally
        if Length(blob) > 0 then
        begin
            FillChar(Pointer(blob)^, Length(blob), 0);
        end;

        blob := '';
        CredFree(credential);
    end;
    {$ENDIF}
end;

procedure nc_store_access_token(server_url : string; access_token : string);
{$IFDEF WINDOWS}
var
    blob : RawByteString;
    comment : WideString;
    credential : CREDENTIALW;
    error_code : DWORD;
    target_name : WideString;
    user_name : WideString;
{$ENDIF}
begin
    nc_validate_access_token(access_token);
    {$IFDEF WINDOWS}
    target_name := nc_credential_target(server_url);
    comment := WideString('Lazync access token for ' +
        nc_normalize_credential_url(server_url));
    user_name := WideString('Lazync');
    SetLength(blob, Length(access_token));

    if Length(blob) > 0 then
    begin
        Move(Pointer(access_token)^, Pointer(blob)^, Length(blob));
    end;

    FillChar(credential, SizeOf(credential), 0);
    credential.Type_ := CRED_TYPE_GENERIC;
    credential.TargetName := PWideChar(target_name);
    credential.Comment := PWideChar(comment);
    credential.CredentialBlobSize := Length(blob);
    credential.CredentialBlob := PByte(Pointer(blob));
    credential.Persist := CRED_PERSIST_LOCAL_MACHINE;
    credential.UserName := PWideChar(user_name);
    try
        if not CredWriteW(@credential, 0) then
        begin
            error_code := GetLastError;
            nc_raise_credential_error('Saving the Lazync credential',
                error_code);
        end;
    finally
        if Length(blob) > 0 then
        begin
            FillChar(Pointer(blob)^, Length(blob), 0);
        end;

        blob := '';
    end;
    {$ELSE}
    raise Exception.Create('Secure credential storage is unavailable.');
    {$ENDIF}
end;

procedure nc_delete_access_token(server_url : string);
{$IFDEF WINDOWS}
var
    error_code : DWORD;
    target_name : WideString;
{$ENDIF}
begin
    {$IFDEF WINDOWS}
    target_name := nc_credential_target(server_url);

    if not CredDeleteW(PWideChar(target_name), CRED_TYPE_GENERIC, 0) then
    begin
        error_code := GetLastError;

        if error_code <> nc_error_not_found then
        begin
            nc_raise_credential_error('Deleting the Lazync credential',
                error_code);
        end;
    end;
    {$ENDIF}
end;

function nc_load_device_token(credential_id : string;
    out device_token : string) : Boolean;
{$IFDEF WINDOWS}
var
    blob : RawByteString;
    credential : PCREDENTIALW;
    error_code : DWORD;
    target_name : WideString;
{$ENDIF}
begin
    device_token := '';
    result := false;
    {$IFDEF WINDOWS}
    target_name := nc_device_credential_target(credential_id);
    credential := nil;

    if not CredReadW(PWideChar(target_name), CRED_TYPE_GENERIC, 0,
        credential) then
    begin
        error_code := GetLastError;

        if error_code = nc_error_not_found then
        begin
            exit;
        end;

        nc_raise_credential_error('Reading the Lazync device credential',
            error_code);
    end;

    try
        if (credential^.CredentialBlobSize < 16) or
            (credential^.CredentialBlobSize >
            CRED_MAX_CREDENTIAL_BLOB_SIZE) or
            (credential^.CredentialBlob = nil) then
        begin
            raise Exception.Create(
                'Stored Lazync device credential is invalid.');
        end;

        SetLength(blob, credential^.CredentialBlobSize);
        Move(credential^.CredentialBlob^, Pointer(blob)^,
            credential^.CredentialBlobSize);
        SetLength(device_token, Length(blob));
        Move(Pointer(blob)^, Pointer(device_token)^, Length(blob));
        nc_validate_access_token(device_token);
        result := true;
    finally
        if Length(blob) > 0 then
        begin
            FillChar(Pointer(blob)^, Length(blob), 0);
        end;

        blob := '';
        CredFree(credential);
    end;
    {$ENDIF}
end;

procedure nc_store_device_token(credential_id : string;
    device_token : string);
{$IFDEF WINDOWS}
var
    blob : RawByteString;
    comment : WideString;
    credential : CREDENTIALW;
    error_code : DWORD;
    target_name : WideString;
    user_name : WideString;
{$ENDIF}
begin
    nc_validate_access_token(device_token);
    {$IFDEF WINDOWS}
    target_name := nc_device_credential_target(credential_id);
    comment := WideString('Lazync persistent device credential');
    user_name := WideString('Lazync');
    SetLength(blob, Length(device_token));

    if Length(blob) > 0 then
    begin
        Move(Pointer(device_token)^, Pointer(blob)^, Length(blob));
    end;

    FillChar(credential, SizeOf(credential), 0);
    credential.Type_ := CRED_TYPE_GENERIC;
    credential.TargetName := PWideChar(target_name);
    credential.Comment := PWideChar(comment);
    credential.CredentialBlobSize := Length(blob);
    credential.CredentialBlob := PByte(Pointer(blob));
    credential.Persist := CRED_PERSIST_LOCAL_MACHINE;
    credential.UserName := PWideChar(user_name);
    try
        if not CredWriteW(@credential, 0) then
        begin
            error_code := GetLastError;
            nc_raise_credential_error('Saving the Lazync device credential',
                error_code);
        end;
    finally
        if Length(blob) > 0 then
        begin
            FillChar(Pointer(blob)^, Length(blob), 0);
        end;

        blob := '';
    end;
    {$ELSE}
    raise Exception.Create('Secure credential storage is unavailable.');
    {$ENDIF}
end;

procedure nc_delete_device_token(credential_id : string);
{$IFDEF WINDOWS}
var
    error_code : DWORD;
    target_name : WideString;
{$ENDIF}
begin
    {$IFDEF WINDOWS}
    target_name := nc_device_credential_target(credential_id);

    if not CredDeleteW(PWideChar(target_name), CRED_TYPE_GENERIC, 0) then
    begin
        error_code := GetLastError;

        if error_code <> nc_error_not_found then
        begin
            nc_raise_credential_error('Deleting the Lazync device credential',
                error_code);
        end;
    end;
    {$ENDIF}
end;

end.
