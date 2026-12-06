unit nc_server_auth;

{$mode objfpc}{$H+}
{$codepage utf8}

interface

uses
    Classes;

const
    nc_min_password_characters = 8;
    nc_max_password_bytes = 512;
    nc_max_user_grants = 128;
    nc_max_devices_per_user = 32;

type
    Tnc_auth_grant = record
        path : string;
        writable : Boolean;
    end;

    Tnc_auth_grants = array of Tnc_auth_grant;

    Tnc_auth_context = record
        authenticated : Boolean;
        account_id : string;
        username : string;
        device_id : string;
        administrator : Boolean;
        csrf_token : string;
        expires_unix : Int64;
        grants : Tnc_auth_grants;
    end;

    Tnc_auth_user_info = record
        account_id : string;
        username : string;
        administrator : Boolean;
        enabled : Boolean;
        device_count : Integer;
        grants : Tnc_auth_grants;
    end;

    Tnc_auth_user_infos = array of Tnc_auth_user_info;

    Tnc_auth_device_info = record
        device_id : string;
        name : string;
        created_unix : Int64;
        last_used_unix : Int64;
        current_session : Boolean;
    end;

    Tnc_auth_device_infos = array of Tnc_auth_device_info;

    Tnc_login_status = (
        nc_login_success,
        nc_login_invalid,
        nc_login_rate_limited
    );

    Tnc_auth_manager = class
    private
        f_attempts : TObject;
        f_dummy_password_hash : string;
        f_initialized : Boolean;
        f_lock : TObject;
        f_managed_admin_username : string;
        f_password_checks : Integer;
        f_password_iterations : Integer;
        f_sessions : TObject;
        f_session_lifetime_seconds : Int64;
        f_temp_path : string;
        f_users : TObject;
        f_users_need_save : Boolean;
        f_users_path : string;
        function build_context_unlocked(user_object : TObject;
            session_object : TObject) : Tnc_auth_context;
        function create_session_unlocked(user_object : TObject;
            now_unix : Int64; out session_token : string;
            device_id : string = '') : TObject;
        function find_account_unlocked(account_id : string) : TObject;
        function attempt_blocked_unlocked(key : string;
            now_unix : Int64) : Boolean;
        procedure clear_attempt_unlocked(key : string);
        function find_attempt_unlocked(key : string) : TObject;
        function record_failure_unlocked(key : string; limit : Integer;
            now_unix : Int64) : Boolean;
        function find_device_unlocked(device_id : string;
            out user_object : TObject) : TObject;
        function find_user_unlocked(username : string) : TObject;
        procedure invalidate_device_sessions_unlocked(device_id : string);
        procedure invalidate_user_sessions_unlocked(username : string);
        procedure load_users_unlocked;
        procedure prune_attempts_unlocked(now_unix : Int64);
        procedure prune_sessions_unlocked(now_unix : Int64);
        procedure save_users_unlocked;
    public
        constructor create(users_path : string; temp_path : string;
            password_iterations : Integer; session_lifetime_seconds : Int64);
        destructor destroy; override;
        procedure initialize(admin_username : string;
            admin_password : string);
        function login(username : string; password : string;
            remote_address : string; out session_token : string;
            out context : Tnc_auth_context) : Tnc_login_status;
        function authenticate(session_token : string;
            out context : Tnc_auth_context) : Boolean;
        procedure logout(session_token : string);
        function issue_device(username : string; device_name : string;
            out device_id : string; out device_token : string) : Boolean;
        function refresh_device(device_id : string; device_token : string;
            remote_address : string; out session_token : string;
            out context : Tnc_auth_context) : Tnc_login_status;
        function revoke_device(device_id : string; device_token : string;
            remote_address : string) : Tnc_login_status;
        function list_devices(const context : Tnc_auth_context;
            target_username : string = '') : Tnc_auth_device_infos;
        procedure rename_device(const context : Tnc_auth_context;
            target_username : string; device_id : string;
            device_name : string);
        function revoke_device_by_id(const context : Tnc_auth_context;
            target_username : string; device_id : string) : Boolean;
        function list_users : Tnc_auth_user_infos;
        function get_user(username : string; out user_info : Tnc_auth_user_info) : Boolean;
        procedure create_user(username : string; password : string;
            administrator : Boolean; enabled : Boolean;
            const grants : Tnc_auth_grants);
        procedure update_user(username : string; new_password : string;
            administrator : Boolean; enabled : Boolean;
            const grants : Tnc_auth_grants);
        procedure delete_user(username : string);

        property users_path : string read f_users_path;
        property managed_admin_username : string
            read f_managed_admin_username;
    end;

function nc_password_hash(password : string; iterations : Integer) : string;
function nc_password_verify(password : string; encoded_hash : string) : Boolean;
function nc_auth_username_valid(username : string) : Boolean;
function nc_auth_password_valid(password : string) : Boolean;
function nc_auth_device_name_valid(device_name : string) : Boolean;
function nc_auth_path_allowed(const context : Tnc_auth_context;
    relative_path : string; require_write : Boolean) : Boolean;
function nc_auth_path_visible(const context : Tnc_auth_context;
    relative_path : string) : Boolean;
function nc_auth_default_directory(const context : Tnc_auth_context) : string;
procedure nc_auth_read_roots(const context : Tnc_auth_context; roots : TStrings);
procedure nc_auth_write_roots(const context : Tnc_auth_context;
    roots : TStrings);

implementation

uses
    Contnrs,
    DateUtils,
    fpjson,
    jsonparser,
    SyncObjs,
    SysUtils,
    nc_error_codes,
    nc_errors,
    nc_file_ops,
    nc_hash,
    nc_path_rules,
    nc_server_security;

const
    nc_max_users = 1000;
    nc_max_users_file_bytes = 4194304;
    nc_max_sessions = 4096;
    nc_max_sessions_per_user = 16;
    { Failed sign-ins per user name and source address. }
    nc_login_failure_limit = 5;
    { Failed sign-ins per source address across all user names. }
    nc_login_address_failure_limit = 30;
    { Failed device refreshes or revocations per source address. }
    nc_device_address_failure_limit = 30;
    nc_login_window_seconds = 300;
    nc_max_login_attempts = 8192;
    { PBKDF2 is deliberately expensive; bound the CPU any client can consume. }
    nc_max_concurrent_password_checks = 4;
    nc_max_device_name_bytes = 128;

type
    Tnc_auth_device = class
    public
        device_id : string;
        token_hash : string;
        name : string;
        created_unix : Int64;
        last_used_unix : Int64;
        destructor destroy; override;
    end;

    Tnc_auth_user = class
    public
        account_id : string;
        username : string;
        password_hash : string;
        administrator : Boolean;
        enabled : Boolean;
        grants : Tnc_auth_grants;
        devices : TObjectList;
        constructor create;
        destructor destroy; override;
    end;

    Tnc_auth_session = class
    public
        device_id : string;
        token_hash : string;
        username : string;
        csrf_token : string;
        expires_unix : Int64;
        created_unix : Int64;
        destructor destroy; override;
    end;

    Tnc_login_attempt = class
    public
        key : string;
        failure_count : Integer;
        window_started_unix : Int64;
        blocked_until_unix : Int64;
        last_seen_unix : Int64;
    end;

destructor Tnc_auth_device.destroy;
begin
    if Length(token_hash) > 0 then
    begin
        FillChar(Pointer(token_hash)^, Length(token_hash), 0);
    end;

    token_hash := '';
    inherited Destroy;
end;

constructor Tnc_auth_user.create;
begin
    inherited Create;
    devices := TObjectList.Create(true);
end;

destructor Tnc_auth_user.destroy;
begin
    if Length(password_hash) > 0 then
    begin
        FillChar(Pointer(password_hash)^, Length(password_hash), 0);
    end;

    password_hash := '';
    devices.Free;
    inherited Destroy;
end;

destructor Tnc_auth_session.destroy;
begin
    if Length(token_hash) > 0 then
    begin
        FillChar(Pointer(token_hash)^, Length(token_hash), 0);
    end;

    token_hash := '';
    csrf_token := '';
    inherited Destroy;
end;

function nc_now_unix : Int64;
begin
    result := DateTimeToUnix(Now, false);
end;

function nc_auth_identifier_valid(value : string) : Boolean;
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

function nc_auth_token_hash_valid(value : string) : Boolean;
var
    index : Integer;
begin
    result := Length(value) = 64;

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

procedure nc_clear_auth_context(out context : Tnc_auth_context);
begin
    context.authenticated := false;
    context.account_id := '';
    context.username := '';
    context.device_id := '';
    context.administrator := false;
    context.csrf_token := '';
    context.expires_unix := 0;
    context.grants := nil;
end;

function nc_utf8_character_count(value : string) : Integer; forward;

function nc_auth_device_name_valid(device_name : string) : Boolean;
var
    character_count : Integer;
    index : Integer;
begin
    device_name := Trim(device_name);
    character_count := nc_utf8_character_count(device_name);
    result := (character_count >= 1) and
        (Length(device_name) <= nc_max_device_name_bytes);

    if not result then
    begin
        exit;
    end;

    for index := 1 to Length(device_name) do
    begin
        if (Byte(device_name[index]) < 32) or
            (Byte(device_name[index]) = 127) then
        begin
            result := false;
            exit;
        end;
    end;
end;

function nc_normalize_device_name(device_name : string) : string;
begin
    result := Trim(device_name);

    if result = '' then
    begin
        result := 'Lazync client';
    end;

    if not nc_auth_device_name_valid(result) then
    begin
        nc_raise_error(nc_error_bad_request,
            'Device name must contain valid UTF-8 without control characters and at most 128 bytes.',
            400);
    end;
end;

function nc_utf8_character_count(value : string) : Integer;
var
    byte_value : Byte;
    continuation_count : Integer;
    index : Integer;
    next_index : Integer;
begin
    result := 0;
    index := 1;

    while index <= Length(value) do
    begin
        byte_value := Byte(value[index]);

        if byte_value < $80 then
        begin
            continuation_count := 0;
        end
        else if (byte_value >= $c2) and (byte_value <= $df) then
        begin
            continuation_count := 1;
        end
        else if (byte_value >= $e0) and (byte_value <= $ef) then
        begin
            continuation_count := 2;
        end
        else if (byte_value >= $f0) and (byte_value <= $f4) then
        begin
            continuation_count := 3;
        end
        else
        begin
            result := -1;
            exit;
        end;

        if index + continuation_count > Length(value) then
        begin
            result := -1;
            exit;
        end;

        for next_index := index + 1 to index + continuation_count do
        begin
            if (Byte(value[next_index]) < $80) or
                (Byte(value[next_index]) > $bf) then
            begin
                result := -1;
                exit;
            end;
        end;

        if (continuation_count = 2) and
            (((byte_value = $e0) and (Byte(value[index + 1]) < $a0)) or
            ((byte_value = $ed) and (Byte(value[index + 1]) > $9f))) then
        begin
            result := -1;
            exit;
        end;

        if (continuation_count = 3) and
            (((byte_value = $f0) and (Byte(value[index + 1]) < $90)) or
            ((byte_value = $f4) and (Byte(value[index + 1]) > $8f))) then
        begin
            result := -1;
            exit;
        end;

        Inc(result);
        Inc(index, continuation_count + 1);
    end;
end;

function nc_normalize_username(username : string) : string;
begin
    result := Trim(username);

    if not nc_auth_username_valid(result) then
    begin
        nc_raise_error(nc_error_bad_request,
            'Username must contain between 1 and 64 valid UTF-8 characters.', 400);
    end;
end;

function nc_auth_username_valid(username : string) : Boolean;
var
    character_count : Integer;
    index : Integer;
begin
    username := Trim(username);
    character_count := nc_utf8_character_count(username);
    result := (character_count >= 1) and (character_count <= 64) and
        (Length(username) <= 128);

    if not result then
    begin
        exit;
    end;

    for index := 1 to Length(username) do
    begin
        if (Byte(username[index]) < 32) or (Byte(username[index]) = 127) then
        begin
            result := false;
            exit;
        end;
    end;
end;

function nc_auth_password_valid(password : string) : Boolean;
var
    character_count : Integer;
begin
    character_count := nc_utf8_character_count(password);
    result := (character_count >= nc_min_password_characters) and
        (Length(password) <= nc_max_password_bytes);
end;

procedure nc_validate_password(password : string);
begin
    if not nc_auth_password_valid(password) then
    begin
        nc_raise_error(nc_error_bad_request,
            Format('Password must contain at least %d UTF-8 characters and at most %d bytes.',
            [nc_min_password_characters, nc_max_password_bytes]), 400);
    end;
end;

function nc_normalize_grant_path(path : string) : string;
var
    message : string;
    status : Tnc_path_status;
begin
    path := Trim(path);

    if path = '*' then
    begin
        result := '*';
        exit;
    end;

    status := nc_check_relative_path(path, result, message);

    if status <> nc_path_ok then
    begin
        nc_raise_error(nc_error_bad_request,
            'Invalid permission directory: ' + message, 400);
    end;
end;

function nc_normalized_grants(const grants : Tnc_auth_grants) : Tnc_auth_grants;
var
    index : Integer;
    other_index : Integer;
begin
    result := nil;

    if Length(grants) > nc_max_user_grants then
    begin
        nc_raise_error(nc_error_bad_request,
            'A user has too many directory permissions.', 400);
    end;

    SetLength(result, Length(grants));

    for index := 0 to Length(grants) - 1 do
    begin
        result[index].path := nc_normalize_grant_path(grants[index].path);
        result[index].writable := grants[index].writable;

        for other_index := 0 to index - 1 do
        begin
            if result[other_index].path = result[index].path then
            begin
                nc_raise_error(nc_error_bad_request,
                    'A permission directory is listed more than once.', 400);
            end;
        end;
    end;
end;

function nc_password_hash(password : string; iterations : Integer) : string;
var
    salt : string;
begin
    nc_validate_password(password);

    if (iterations < 1) or (iterations > 10000000) then
    begin
        nc_raise_error(nc_error_config_invalid,
            'Password hash iteration count is out of range.', 500);
    end;

    salt := nc_make_unique_id;
    result := 'pbkdf2-sha256$' + IntToStr(iterations) + '$' + salt + '$' +
        nc_pbkdf2_sha256(password, salt, iterations);
end;

function nc_password_verify(password : string; encoded_hash : string) : Boolean;
var
    actual_hash : string;
    expected_hash : string;
    iterations : Integer;
    parts : TStringList;
    salt : string;
begin
    result := false;
    parts := TStringList.Create;
    try
        parts.StrictDelimiter := true;
        parts.Delimiter := '$';
        parts.QuoteChar := #0;
        parts.DelimitedText := encoded_hash;

        if (parts.Count <> 4) or (parts[0] <> 'pbkdf2-sha256') or
            (not TryStrToInt(parts[1], iterations)) or (iterations < 1) or
            (iterations > 10000000) then
        begin
            exit;
        end;

        salt := parts[2];
        expected_hash := LowerCase(parts[3]);

        if (Length(salt) < 16) or (Length(salt) > 128) or
            (not nc_is_sha256_hex(expected_hash)) then
        begin
            exit;
        end;

        actual_hash := nc_pbkdf2_sha256(password, salt, iterations);
        result := nc_constant_time_equal(actual_hash, expected_hash);
    finally
        actual_hash := '';
        parts.Free;
    end;
end;

function nc_password_hash_valid(encoded_hash : string) : Boolean;
var
    iterations : Integer;
    parts : TStringList;
begin
    result := false;
    parts := TStringList.Create;
    try
        parts.StrictDelimiter := true;
        parts.Delimiter := '$';
        parts.QuoteChar := #0;
        parts.DelimitedText := encoded_hash;

        if (parts.Count = 4) and (parts[0] = 'pbkdf2-sha256') and
            TryStrToInt(parts[1], iterations) and (iterations >= 1) and
            (iterations <= 10000000) and (Length(parts[2]) >= 16) and
            (Length(parts[2]) <= 128) and nc_is_sha256_hex(parts[3]) then
        begin
            result := true;
        end;
    finally
        parts.Free;
    end;
end;

function nc_copy_grants(const grants : Tnc_auth_grants) : Tnc_auth_grants;
var
    index : Integer;
begin
    result := nil;
    SetLength(result, Length(grants));

    for index := 0 to Length(grants) - 1 do
    begin
        result[index] := grants[index];
    end;
end;

function nc_is_full_access_grant(const grants : Tnc_auth_grants) : Boolean;
begin
    result := (Length(grants) = 1) and (grants[0].path = '*') and
        grants[0].writable;
end;

function nc_path_is_under_root(relative_path : string; root_path : string) : Boolean;
begin
    result := (root_path = '*') or (relative_path = root_path) or
        (Copy(relative_path, 1, Length(root_path) + 1) = root_path + '/');
end;

function nc_auth_path_allowed(const context : Tnc_auth_context;
    relative_path : string; require_write : Boolean) : Boolean;
var
    index : Integer;
begin
    result := false;

    if not context.authenticated then
    begin
        exit;
    end;

    if context.administrator then
    begin
        result := true;
        exit;
    end;

    for index := 0 to Length(context.grants) - 1 do
    begin
        if nc_path_is_under_root(relative_path, context.grants[index].path) and
            ((not require_write) or context.grants[index].writable) then
        begin
            result := true;
            exit;
        end;
    end;
end;

function nc_auth_path_visible(const context : Tnc_auth_context;
    relative_path : string) : Boolean;
var
    index : Integer;
begin
    result := false;

    if not context.authenticated then
    begin
        exit;
    end;

    if context.administrator then
    begin
        result := true;
        exit;
    end;

    for index := 0 to Length(context.grants) - 1 do
    begin
        if (context.grants[index].path = '*') or
            (relative_path = '') or
            nc_path_is_under_root(relative_path, context.grants[index].path) or
            nc_path_is_under_root(context.grants[index].path,
            relative_path) then
        begin
            result := true;
            exit;
        end;
    end;
end;

function nc_auth_default_directory(const context : Tnc_auth_context) : string;
var
    index : Integer;
begin
    result := '';

    if (not context.authenticated) or context.administrator then
    begin
        exit;
    end;

    for index := 0 to Length(context.grants) - 1 do
    begin
        if context.grants[index].path = '*' then
        begin
            exit;
        end;
    end;

    if Length(context.grants) > 0 then
    begin
        result := context.grants[0].path;
    end;
end;

procedure nc_auth_read_roots(const context : Tnc_auth_context; roots : TStrings);
var
    index : Integer;
begin
    roots.Clear;

    if context.administrator then
    begin
        roots.Add('*');
        exit;
    end;

    for index := 0 to Length(context.grants) - 1 do
    begin
        roots.Add(context.grants[index].path);
    end;
end;

procedure nc_auth_write_roots(const context : Tnc_auth_context;
    roots : TStrings);
var
    index : Integer;
begin
    roots.Clear;

    if context.administrator then
    begin
        roots.Add('*');
        exit;
    end;

    for index := 0 to Length(context.grants) - 1 do
    begin
        if context.grants[index].writable then
        begin
            roots.Add(context.grants[index].path);
        end;
    end;
end;

constructor Tnc_auth_manager.create(users_path : string; temp_path : string;
    password_iterations : Integer; session_lifetime_seconds : Int64);
begin
    inherited Create;
    f_users_path := ExpandFileName(users_path);
    f_temp_path := ExpandFileName(temp_path);
    f_password_iterations := password_iterations;
    f_session_lifetime_seconds := session_lifetime_seconds;

    if (f_password_iterations < 1) or (f_password_iterations > 10000000) then
    begin
        nc_raise_error(nc_error_config_invalid,
            'Password iteration count is out of range.', 500);
    end;

    if (f_session_lifetime_seconds < 300) or
        (f_session_lifetime_seconds > 2592000) then
    begin
        nc_raise_error(nc_error_config_invalid,
            'Session lifetime is out of range.', 500);
    end;

    f_users := TObjectList.Create(true);
    f_sessions := TObjectList.Create(true);
    f_attempts := TStringList.Create;
    TStringList(f_attempts).CaseSensitive := true;
    TStringList(f_attempts).UseLocale := false;
    TStringList(f_attempts).Duplicates := dupError;
    TStringList(f_attempts).OwnsObjects := true;
    TStringList(f_attempts).Sorted := true;
    f_lock := TCriticalSection.Create;
    f_password_checks := 0;
    f_dummy_password_hash := 'pbkdf2-sha256$' +
        IntToStr(f_password_iterations) +
        '$0123456789abcdef0123456789abcdef$' +
        nc_pbkdf2_sha256('invalid-login-password',
        '0123456789abcdef0123456789abcdef', f_password_iterations);
    f_initialized := false;
    f_managed_admin_username := '';
    f_users_need_save := false;
end;

destructor Tnc_auth_manager.destroy;
begin
    f_dummy_password_hash := '';
    TStringList(f_attempts).Free;
    TObjectList(f_sessions).Free;
    TObjectList(f_users).Free;
    TCriticalSection(f_lock).Free;
    inherited Destroy;
end;

function Tnc_auth_manager.find_user_unlocked(username : string) : TObject;
var
    index : Integer;
    user : Tnc_auth_user;
begin
    result := nil;

    for index := 0 to TObjectList(f_users).Count - 1 do
    begin
        user := Tnc_auth_user(TObjectList(f_users)[index]);

        if SameText(user.username, username) then
        begin
            result := user;
            exit;
        end;
    end;
end;

function Tnc_auth_manager.find_account_unlocked(account_id : string) : TObject;
var
    index : Integer;
    user : Tnc_auth_user;
begin
    result := nil;

    for index := 0 to TObjectList(f_users).Count - 1 do
    begin
        user := Tnc_auth_user(TObjectList(f_users)[index]);

        if user.account_id = account_id then
        begin
            result := user;
            exit;
        end;
    end;
end;

function Tnc_auth_manager.find_device_unlocked(device_id : string;
    out user_object : TObject) : TObject;
var
    device : Tnc_auth_device;
    device_index : Integer;
    user : Tnc_auth_user;
    user_index : Integer;
begin
    result := nil;
    user_object := nil;

    for user_index := 0 to TObjectList(f_users).Count - 1 do
    begin
        user := Tnc_auth_user(TObjectList(f_users)[user_index]);

        for device_index := 0 to user.devices.Count - 1 do
        begin
            device := Tnc_auth_device(user.devices[device_index]);

            if device.device_id = device_id then
            begin
                result := device;
                user_object := user;
                exit;
            end;
        end;
    end;
end;

function Tnc_auth_manager.find_attempt_unlocked(key : string) : TObject;
var
    index : Integer;
begin
    index := TStringList(f_attempts).IndexOf(key);

    if index < 0 then
    begin
        result := nil;
    end
    else
    begin
        result := TStringList(f_attempts).Objects[index];
    end;
end;

function Tnc_auth_manager.attempt_blocked_unlocked(key : string;
    now_unix : Int64) : Boolean;
var
    attempt : Tnc_login_attempt;
begin
    attempt := Tnc_login_attempt(find_attempt_unlocked(key));
    result := Assigned(attempt) and (attempt.blocked_until_unix > now_unix);
end;

procedure Tnc_auth_manager.clear_attempt_unlocked(key : string);
var
    index : Integer;
begin
    index := TStringList(f_attempts).IndexOf(key);

    if index >= 0 then
    begin
        TStringList(f_attempts).Delete(index);
    end;
end;

{ Records one failure and returns true when the key is now blocked. The table
  is bounded; when it is full the least recently seen entry is evicted. }
function Tnc_auth_manager.record_failure_unlocked(key : string;
    limit : Integer; now_unix : Int64) : Boolean;
var
    attempt : Tnc_login_attempt;
    attempts : TStringList;
    index : Integer;
    oldest_index : Integer;
begin
    attempts := TStringList(f_attempts);
    attempt := Tnc_login_attempt(find_attempt_unlocked(key));

    if not Assigned(attempt) then
    begin
        if attempts.Count >= nc_max_login_attempts then
        begin
            oldest_index := 0;

            for index := 1 to attempts.Count - 1 do
            begin
                if Tnc_login_attempt(attempts.Objects[index]).last_seen_unix <
                    Tnc_login_attempt(attempts.Objects[oldest_index]).last_seen_unix then
                begin
                    oldest_index := index;
                end;
            end;

            attempts.Delete(oldest_index);
        end;

        attempt := Tnc_login_attempt.Create;
        attempt.key := key;
        attempt.window_started_unix := now_unix;
        attempts.AddObject(key, attempt);
    end
    else if attempt.window_started_unix < now_unix - nc_login_window_seconds then
    begin
        attempt.failure_count := 0;
        attempt.window_started_unix := now_unix;
        attempt.blocked_until_unix := 0;
    end;

    Inc(attempt.failure_count);
    attempt.last_seen_unix := now_unix;
    result := attempt.failure_count >= limit;

    if result then
    begin
        attempt.blocked_until_unix := now_unix + nc_login_window_seconds;
    end;
end;

procedure Tnc_auth_manager.prune_sessions_unlocked(now_unix : Int64);
var
    index : Integer;
begin
    for index := TObjectList(f_sessions).Count - 1 downto 0 do
    begin
        if Tnc_auth_session(TObjectList(f_sessions)[index]).expires_unix <=
            now_unix then
        begin
            TObjectList(f_sessions).Delete(index);
        end;
    end;
end;

procedure Tnc_auth_manager.prune_attempts_unlocked(now_unix : Int64);
var
    attempt : Tnc_login_attempt;
    index : Integer;
begin
    for index := TStringList(f_attempts).Count - 1 downto 0 do
    begin
        attempt := Tnc_login_attempt(TStringList(f_attempts).Objects[index]);

        if (attempt.last_seen_unix < now_unix - (nc_login_window_seconds * 2)) and
            (attempt.blocked_until_unix <= now_unix) then
        begin
            TStringList(f_attempts).Delete(index);
        end;
    end;
end;

function Tnc_auth_manager.build_context_unlocked(user_object : TObject;
    session_object : TObject) : Tnc_auth_context;
var
    session : Tnc_auth_session;
    user : Tnc_auth_user;
begin
    nc_clear_auth_context(result);
    user := Tnc_auth_user(user_object);
    session := Tnc_auth_session(session_object);
    result.authenticated := true;
    result.account_id := user.account_id;
    result.username := user.username;
    result.device_id := session.device_id;
    result.administrator := user.administrator;
    result.csrf_token := session.csrf_token;
    result.expires_unix := session.expires_unix;
    result.grants := nc_copy_grants(user.grants);
end;

function Tnc_auth_manager.create_session_unlocked(user_object : TObject;
    now_unix : Int64; out session_token : string;
    device_id : string) : TObject;
var
    index : Integer;
    session : Tnc_auth_session;
    session_count : Integer;
    user : Tnc_auth_user;
begin
    user := Tnc_auth_user(user_object);
    prune_sessions_unlocked(now_unix);
    session_count := 0;

    for index := TObjectList(f_sessions).Count - 1 downto 0 do
    begin
        if SameText(Tnc_auth_session(
            TObjectList(f_sessions)[index]).username, user.username) then
        begin
            Inc(session_count);

            if session_count >= nc_max_sessions_per_user then
            begin
                TObjectList(f_sessions).Delete(index);
            end;
        end;
    end;

    while TObjectList(f_sessions).Count >= nc_max_sessions do
    begin
        TObjectList(f_sessions).Delete(0);
    end;

    session_token := nc_make_unique_id + nc_make_unique_id;
    session := Tnc_auth_session.Create;
    session.device_id := device_id;
    session.token_hash := nc_sha256_string(session_token);
    session.username := user.username;
    session.csrf_token := nc_new_csrf_token;
    session.created_unix := now_unix;
    session.expires_unix := now_unix + f_session_lifetime_seconds;
    TObjectList(f_sessions).Add(session);
    result := session;
end;

procedure Tnc_auth_manager.save_users_unlocked;
var
    device : Tnc_auth_device;
    device_index : Integer;
    device_json : TJSONObject;
    devices_json : TJSONArray;
    grant : Tnc_auth_grant;
    grant_json : TJSONObject;
    grants_json : TJSONArray;
    index : Integer;
    root_json : TJSONObject;
    user : Tnc_auth_user;
    user_json : TJSONObject;
    users_json : TJSONArray;
begin
    root_json := TJSONObject.Create;
    users_json := TJSONArray.Create;
    try
        root_json.Add('format', 2);

        for index := 0 to TObjectList(f_users).Count - 1 do
        begin
            user := Tnc_auth_user(TObjectList(f_users)[index]);
            user_json := TJSONObject.Create;
            grants_json := TJSONArray.Create;
            devices_json := TJSONArray.Create;
            user_json.Add('account_id', user.account_id);
            user_json.Add('username', user.username);
            user_json.Add('password_hash', user.password_hash);
            user_json.Add('administrator', user.administrator);
            user_json.Add('enabled', user.enabled);

            for grant in user.grants do
            begin
                grant_json := TJSONObject.Create;
                grant_json.Add('path', grant.path);
                grant_json.Add('writable', grant.writable);
                grants_json.Add(grant_json);
            end;

            user_json.Add('grants', grants_json);

            for device_index := 0 to user.devices.Count - 1 do
            begin
                device := Tnc_auth_device(user.devices[device_index]);
                device_json := TJSONObject.Create;
                device_json.Add('device_id', device.device_id);
                device_json.Add('token_hash', device.token_hash);
                device_json.Add('name', device.name);
                device_json.Add('created_unix', device.created_unix);
                device_json.Add('last_used_unix', device.last_used_unix);
                devices_json.Add(device_json);
            end;

            user_json.Add('devices', devices_json);
            users_json.Add(user_json);
        end;

        root_json.Add('users', users_json);
        users_json := nil;

        if FileExists(f_users_path) then
        begin
            nc_write_string_file_atomic(f_users_path, f_temp_path,
                RawByteString(root_json.AsJSON));
        end
        else
        begin
            nc_write_new_private_string_file_atomic(f_users_path, f_temp_path,
                RawByteString(root_json.AsJSON));
        end;

        f_users_need_save := false;
    finally
        users_json.Free;
        root_json.Free;
    end;
end;

procedure Tnc_auth_manager.load_users_unlocked;
var
    content : RawByteString;
    data : TJSONData;
    device : Tnc_auth_device;
    device_index : Integer;
    device_json : TJSONObject;
    devices_json : TJSONArray;
    existing_user : TObject;
    file_stream : TFileStream;
    format_version : Integer;
    grant_index : Integer;
    grant_json : TJSONObject;
    grants_json : TJSONArray;
    index : Integer;
    root_json : TJSONObject;
    user : Tnc_auth_user;
    user_json : TJSONObject;
    users_json : TJSONArray;
begin
    file_stream := TFileStream.Create(f_users_path, fmOpenRead or fmShareDenyWrite);
    try
        if (file_stream.Size < 1) or
            (file_stream.Size > nc_max_users_file_bytes) then
        begin
            nc_raise_error(nc_error_config_invalid,
                'The users file has an invalid size.', 500);
        end;

        SetLength(content, file_stream.Size);
        file_stream.ReadBuffer(Pointer(content)^, file_stream.Size);
    finally
        file_stream.Free;
    end;

    data := nil;
    try
        try
            data := GetJSON(UTF8String(content));
        except
            on err : Exception do
            begin
                nc_raise_error(nc_error_config_invalid,
                    'The users file is not valid JSON.', 500);
            end;
        end;

        if (not Assigned(data)) or (data.JSONType <> jtObject) then
        begin
            nc_raise_error(nc_error_config_invalid,
                'The users file root must be a JSON object.', 500);
        end;

        root_json := TJSONObject(data);

        format_version := root_json.Get('format', 0);

        if (format_version <> 1) and (format_version <> 2) then
        begin
            nc_raise_error(nc_error_config_invalid,
                'The users file format is not supported.', 500);
        end;

        users_json := root_json.Get('users', TJSONArray(nil));

        if (not Assigned(users_json)) or (users_json.Count < 1) or
            (users_json.Count > nc_max_users) then
        begin
            nc_raise_error(nc_error_config_invalid,
                'The users file contains an invalid user count.', 500);
        end;

        TObjectList(f_users).Clear;
        for index := 0 to users_json.Count - 1 do
        begin
            if users_json[index].JSONType <> jtObject then
            begin
                nc_raise_error(nc_error_config_invalid,
                    'A users file entry is not an object.', 500);
            end;

            user_json := TJSONObject(users_json[index]);
            user := Tnc_auth_user.Create;
            try
                if format_version = 1 then
                begin
                    user.account_id := nc_make_unique_id;
                    f_users_need_save := true;
                end
                else
                begin
                    user.account_id := LowerCase(Trim(
                        user_json.Get('account_id', '')));
                end;

                user.username := nc_normalize_username(
                    user_json.Get('username', ''));
                user.password_hash := user_json.Get('password_hash', '');
                user.administrator := user_json.Get('administrator', false);
                user.enabled := user_json.Get('enabled', true);

                if (not nc_auth_identifier_valid(user.account_id)) or
                    Assigned(find_account_unlocked(user.account_id)) or
                    Assigned(find_user_unlocked(user.username)) or
                    (not nc_password_hash_valid(user.password_hash)) then
                begin
                    nc_raise_error(nc_error_config_invalid,
                        'The users file contains a duplicate user or invalid identity or password hash.', 500);
                end;

                grants_json := user_json.Get('grants', TJSONArray(nil));

                if not Assigned(grants_json) then
                begin
                    nc_raise_error(nc_error_config_invalid,
                        'A users file entry has no grants array.', 500);
                end;

                if grants_json.Count > nc_max_user_grants then
                begin
                    nc_raise_error(nc_error_config_invalid,
                        'A users file entry has too many grants.', 500);
                end;

                SetLength(user.grants, grants_json.Count);

                for grant_index := 0 to grants_json.Count - 1 do
                begin
                    if grants_json[grant_index].JSONType <> jtObject then
                    begin
                        nc_raise_error(nc_error_config_invalid,
                            'A users file grant is not an object.', 500);
                    end;

                    grant_json := TJSONObject(grants_json[grant_index]);
                    user.grants[grant_index].path := nc_normalize_grant_path(
                        grant_json.Get('path', ''));
                    user.grants[grant_index].writable :=
                        grant_json.Get('writable', false);
                end;

                user.grants := nc_normalized_grants(user.grants);

                if format_version = 2 then
                begin
                    devices_json := user_json.Get('devices', TJSONArray(nil));

                    if (not Assigned(devices_json)) or
                        (devices_json.Count > nc_max_devices_per_user) then
                    begin
                        nc_raise_error(nc_error_config_invalid,
                            'A users file entry has an invalid devices array.', 500);
                    end;

                    for device_index := 0 to devices_json.Count - 1 do
                    begin
                        if devices_json[device_index].JSONType <> jtObject then
                        begin
                            nc_raise_error(nc_error_config_invalid,
                                'A users file device is not an object.', 500);
                        end;

                        device_json := TJSONObject(devices_json[device_index]);
                        device := Tnc_auth_device.Create;
                        try
                            device.device_id := LowerCase(Trim(
                                device_json.Get('device_id', '')));
                            device.token_hash := LowerCase(Trim(
                                device_json.Get('token_hash', '')));
                            device.name := nc_normalize_device_name(
                                device_json.Get('name', ''));
                            device.created_unix := device_json.Get(
                                'created_unix', Int64(0));
                            device.last_used_unix := device_json.Get(
                                'last_used_unix', Int64(0));

                            if (not nc_auth_identifier_valid(
                                device.device_id)) or
                                (not nc_auth_token_hash_valid(
                                device.token_hash)) or
                                (device.created_unix < 1) or
                                (device.last_used_unix <
                                device.created_unix) or
                                Assigned(find_device_unlocked(
                                device.device_id, existing_user)) then
                            begin
                                nc_raise_error(nc_error_config_invalid,
                                    'The users file contains an invalid or duplicate device.', 500);
                            end;

                            for grant_index := 0 to user.devices.Count - 1 do
                            begin
                                if Tnc_auth_device(user.devices[
                                    grant_index]).device_id =
                                    device.device_id then
                                begin
                                    nc_raise_error(nc_error_config_invalid,
                                        'The users file contains a duplicate device.', 500);
                                end;
                            end;

                            user.devices.Add(device);
                            device := nil;
                        finally
                            device.Free;
                        end;
                    end;
                end;

                TObjectList(f_users).Add(user);
                user := nil;
            finally
                user.Free;
            end;
        end;

    finally
        data.Free;

        if Length(content) > 0 then
        begin
            FillChar(Pointer(content)^, Length(content), 0);
        end;
    end;
end;

procedure Tnc_auth_manager.initialize(admin_username : string;
    admin_password : string);
var
    admin_user : Tnc_auth_user;
    old_administrator : Boolean;
    old_devices : TObjectList;
    old_enabled : Boolean;
    old_grants : Tnc_auth_grants;
    old_password_hash : string;
    password_hash : string;
    password_needs_update : Boolean;
    user_needs_update : Boolean;
begin
    admin_username := nc_normalize_username(admin_username);
    nc_validate_password(admin_password);
    password_hash := '';
    old_password_hash := '';
    old_devices := nil;
    TCriticalSection(f_lock).Acquire;
    try
        if f_initialized then
        begin
            exit;
        end;

        f_managed_admin_username := admin_username;
        nc_assert_path_has_no_links(ExtractFileDir(f_users_path));

        if FileExists(f_users_path) then
        begin
            nc_assert_path_has_no_links(f_users_path);
            load_users_unlocked;
        end;

        admin_user := Tnc_auth_user(find_user_unlocked(admin_username));

        if not Assigned(admin_user) then
        begin
            if TObjectList(f_users).Count >= nc_max_users then
            begin
                nc_raise_error(nc_error_conflict,
                    'The configured administrator cannot be created because the maximum user count has been reached.',
                    409);
            end;

            admin_user := Tnc_auth_user.Create;
            try
                admin_user.account_id := nc_make_unique_id;
                admin_user.username := admin_username;
                admin_user.password_hash := nc_password_hash(
                    admin_password, f_password_iterations);
                admin_user.administrator := true;
                admin_user.enabled := true;
                SetLength(admin_user.grants, 1);
                admin_user.grants[0].path := '*';
                admin_user.grants[0].writable := true;
                TObjectList(f_users).Add(admin_user);
                try
                    save_users_unlocked;
                except
                    TObjectList(f_users).Extract(admin_user);
                    raise;
                end;

                admin_user := nil;
            finally
                admin_user.Free;
            end;
        end
        else
        begin
            password_needs_update :=
                (not nc_password_verify(admin_password,
                admin_user.password_hash)) or
                (Pos('pbkdf2-sha256$' + IntToStr(f_password_iterations) + '$',
                admin_user.password_hash) <> 1);
            user_needs_update := password_needs_update or
                (not admin_user.administrator) or (not admin_user.enabled) or
                (not nc_is_full_access_grant(admin_user.grants));

            if user_needs_update then
            begin
                old_administrator := admin_user.administrator;
                old_enabled := admin_user.enabled;
                old_grants := nc_copy_grants(admin_user.grants);
                old_password_hash := admin_user.password_hash;

                if password_needs_update then
                begin
                    password_hash := nc_password_hash(admin_password,
                        f_password_iterations);
                    admin_user.password_hash := password_hash;
                    old_devices := admin_user.devices;
                    admin_user.devices := TObjectList.Create(true);
                end;

                admin_user.administrator := true;
                admin_user.enabled := true;
                SetLength(admin_user.grants, 1);
                admin_user.grants[0].path := '*';
                admin_user.grants[0].writable := true;

                try
                    save_users_unlocked;
                except
                    admin_user.password_hash := old_password_hash;
                    admin_user.administrator := old_administrator;
                    admin_user.enabled := old_enabled;
                    admin_user.grants := old_grants;

                    if Assigned(old_devices) then
                    begin
                        admin_user.devices.Free;
                        admin_user.devices := old_devices;
                        old_devices := nil;
                    end;

                    raise;
                end;

                old_devices.Free;
                old_devices := nil;
            end;
        end;

        if f_users_need_save then
        begin
            save_users_unlocked;
        end;

        f_initialized := true;
    finally
        TCriticalSection(f_lock).Release;
        admin_password := '';
        password_hash := '';
        old_password_hash := '';
        old_devices.Free;
    end;
end;

function Tnc_auth_manager.login(username : string; password : string;
    remote_address : string; out session_token : string;
    out context : Tnc_auth_context) : Tnc_login_status;
var
    address_blocked : Boolean;
    address_key : string;
    current_hash : string;
    current_username : string;
    now_unix : Int64;
    password_valid : Boolean;
    user : Tnc_auth_user;
    user_blocked : Boolean;
    user_key : string;
begin
    session_token := '';
    nc_clear_auth_context(context);
    result := nc_login_invalid;
    current_username := Trim(username);
    remote_address := LowerCase(Copy(Trim(remote_address), 1, 128));
    user_key := 'u'#1 + LowerCase(Copy(current_username, 1, 128)) + #1 +
        remote_address;
    address_key := 'a'#1 + remote_address;
    now_unix := nc_now_unix;
    current_hash := '';

    TCriticalSection(f_lock).Acquire;
    try
        prune_attempts_unlocked(now_unix);

        if attempt_blocked_unlocked(user_key, now_unix) or
            attempt_blocked_unlocked(address_key, now_unix) or
            (f_password_checks >= nc_max_concurrent_password_checks) then
        begin
            result := nc_login_rate_limited;
            exit;
        end;

        Inc(f_password_checks);
        user := Tnc_auth_user(find_user_unlocked(current_username));

        if Assigned(user) and user.enabled then
        begin
            current_hash := user.password_hash;
            current_username := user.username;
        end;
    finally
        TCriticalSection(f_lock).Release;
    end;

    if current_hash = '' then
    begin
        current_hash := f_dummy_password_hash;
    end;

    try
        password_valid := nc_password_verify(password, current_hash);
    except
        TCriticalSection(f_lock).Acquire;
        Dec(f_password_checks);
        TCriticalSection(f_lock).Release;
        raise;
    end;

    now_unix := nc_now_unix;
    TCriticalSection(f_lock).Acquire;
    try
        Dec(f_password_checks);
        user := Tnc_auth_user(find_user_unlocked(current_username));

        if password_valid and Assigned(user) and user.enabled and
            nc_constant_time_equal(user.password_hash, current_hash) then
        begin
            clear_attempt_unlocked(user_key);
            context := build_context_unlocked(user,
                create_session_unlocked(user, now_unix, session_token));
            result := nc_login_success;
            exit;
        end;

        user_blocked := record_failure_unlocked(user_key,
            nc_login_failure_limit, now_unix);
        address_blocked := record_failure_unlocked(address_key,
            nc_login_address_failure_limit, now_unix);

        if user_blocked or address_blocked then
        begin
            result := nc_login_rate_limited;
        end;
    finally
        TCriticalSection(f_lock).Release;
        current_hash := '';
    end;
end;

function Tnc_auth_manager.authenticate(session_token : string;
    out context : Tnc_auth_context) : Boolean;
var
    index : Integer;
    now_unix : Int64;
    session : Tnc_auth_session;
    token_hash : string;
    user : Tnc_auth_user;
begin
    nc_clear_auth_context(context);
    result := false;

    if (Length(session_token) < 32) or (Length(session_token) > 512) then
    begin
        exit;
    end;

    token_hash := nc_sha256_string(session_token);
    now_unix := nc_now_unix;
    TCriticalSection(f_lock).Acquire;
    try
        prune_sessions_unlocked(now_unix);

        for index := 0 to TObjectList(f_sessions).Count - 1 do
        begin
            session := Tnc_auth_session(TObjectList(f_sessions)[index]);

            if nc_constant_time_equal(session.token_hash, token_hash) then
            begin
                user := Tnc_auth_user(find_user_unlocked(session.username));

                if (not Assigned(user)) or (not user.enabled) then
                begin
                    TObjectList(f_sessions).Delete(index);
                    exit;
                end;

                session.expires_unix := now_unix + f_session_lifetime_seconds;
                context := build_context_unlocked(user, session);
                result := true;
                exit;
            end;
        end;
    finally
        TCriticalSection(f_lock).Release;
    end;
end;

procedure Tnc_auth_manager.logout(session_token : string);
var
    index : Integer;
    token_hash : string;
begin
    token_hash := nc_sha256_string(session_token);
    TCriticalSection(f_lock).Acquire;
    try
        for index := TObjectList(f_sessions).Count - 1 downto 0 do
        begin
            if nc_constant_time_equal(Tnc_auth_session(
                TObjectList(f_sessions)[index]).token_hash, token_hash) then
            begin
                TObjectList(f_sessions).Delete(index);
            end;
        end;
    finally
        TCriticalSection(f_lock).Release;
    end;
end;

function Tnc_auth_manager.issue_device(username : string;
    device_name : string; out device_id : string;
    out device_token : string) : Boolean;
var
    device : Tnc_auth_device;
    existing_user : TObject;
    index : Integer;
    oldest_index : Integer;
    oldest_time : Int64;
    removed_device : Tnc_auth_device;
    user : Tnc_auth_user;
begin
    result := false;
    device_id := '';
    device_token := '';
    removed_device := nil;
    device_name := nc_normalize_device_name(device_name);
    TCriticalSection(f_lock).Acquire;
    try
        user := Tnc_auth_user(find_user_unlocked(Trim(username)));

        if (not Assigned(user)) or (not user.enabled) then
        begin
            exit;
        end;

        if user.devices.Count >= nc_max_devices_per_user then
        begin
            oldest_index := 0;
            oldest_time := Tnc_auth_device(user.devices[0]).last_used_unix;

            for index := 1 to user.devices.Count - 1 do
            begin
                if Tnc_auth_device(user.devices[index]).last_used_unix <
                    oldest_time then
                begin
                    oldest_index := index;
                    oldest_time := Tnc_auth_device(
                        user.devices[index]).last_used_unix;
                end;
            end;

            removed_device := Tnc_auth_device(user.devices[oldest_index]);
            user.devices.Extract(removed_device);
        end;

        repeat
            device_id := nc_make_unique_id;
        until not Assigned(find_device_unlocked(device_id, existing_user));

        device_token := nc_make_unique_id + nc_make_unique_id;
        device := Tnc_auth_device.Create;
        device.device_id := device_id;
        device.token_hash := nc_sha256_string(device_token);
        device.name := device_name;
        device.created_unix := nc_now_unix;
        device.last_used_unix := device.created_unix;
        user.devices.Add(device);
        try
            save_users_unlocked;
        except
            user.devices.Extract(device);
            device.Free;

            if Assigned(removed_device) then
            begin
                user.devices.Add(removed_device);
                removed_device := nil;
            end;

            device_id := '';
            device_token := '';
            raise;
        end;

        if Assigned(removed_device) then
        begin
            invalidate_device_sessions_unlocked(removed_device.device_id);
        end;

        removed_device.Free;
        removed_device := nil;
        result := true;
    finally
        removed_device.Free;
        TCriticalSection(f_lock).Release;
    end;
end;

function Tnc_auth_manager.refresh_device(device_id : string;
    device_token : string; remote_address : string;
    out session_token : string;
    out context : Tnc_auth_context) : Tnc_login_status;
var
    address_key : string;
    credential_valid : Boolean;
    device : Tnc_auth_device;
    old_last_used_unix : Int64;
    now_unix : Int64;
    token_hash : string;
    user_object : TObject;
    user : Tnc_auth_user;
begin
    result := nc_login_invalid;
    session_token := '';
    nc_clear_auth_context(context);
    device_id := LowerCase(Trim(device_id));
    address_key := 'd'#1 + LowerCase(Copy(Trim(remote_address), 1, 128));
    credential_valid := nc_auth_identifier_valid(device_id) and
        (Length(device_token) >= 32) and (Length(device_token) <= 512);
    token_hash := '';

    if credential_valid then
    begin
        token_hash := nc_sha256_string(device_token);
    end;

    now_unix := nc_now_unix;
    TCriticalSection(f_lock).Acquire;
    try
        prune_attempts_unlocked(now_unix);

        if attempt_blocked_unlocked(address_key, now_unix) then
        begin
            result := nc_login_rate_limited;
            exit;
        end;

        device := nil;
        user := nil;

        if credential_valid then
        begin
            device := Tnc_auth_device(find_device_unlocked(device_id,
                user_object));
            user := Tnc_auth_user(user_object);
        end;

        if (not Assigned(device)) or (not Assigned(user)) or
            (not user.enabled) or
            (not nc_constant_time_equal(device.token_hash, token_hash)) then
        begin
            if record_failure_unlocked(address_key,
                nc_device_address_failure_limit, now_unix) then
            begin
                result := nc_login_rate_limited;
            end;

            exit;
        end;

        old_last_used_unix := device.last_used_unix;
        device.last_used_unix := now_unix;
        try
            save_users_unlocked;
        except
            device.last_used_unix := old_last_used_unix;
            raise;
        end;

        context := build_context_unlocked(user,
            create_session_unlocked(user, now_unix, session_token,
            device.device_id));
        result := nc_login_success;
    finally
        TCriticalSection(f_lock).Release;
        token_hash := '';
        device_token := '';
    end;
end;

function Tnc_auth_manager.revoke_device(device_id : string;
    device_token : string; remote_address : string) : Tnc_login_status;
var
    address_key : string;
    credential_valid : Boolean;
    device : Tnc_auth_device;
    index : Integer;
    now_unix : Int64;
    token_hash : string;
    user_object : TObject;
    user : Tnc_auth_user;
begin
    result := nc_login_invalid;
    device_id := LowerCase(Trim(device_id));
    address_key := 'd'#1 + LowerCase(Copy(Trim(remote_address), 1, 128));
    credential_valid := nc_auth_identifier_valid(device_id) and
        (Length(device_token) >= 32) and (Length(device_token) <= 512);
    token_hash := '';

    if credential_valid then
    begin
        token_hash := nc_sha256_string(device_token);
    end;

    now_unix := nc_now_unix;
    TCriticalSection(f_lock).Acquire;
    try
        prune_attempts_unlocked(now_unix);

        if attempt_blocked_unlocked(address_key, now_unix) then
        begin
            result := nc_login_rate_limited;
            exit;
        end;

        device := nil;
        user := nil;

        if credential_valid then
        begin
            device := Tnc_auth_device(find_device_unlocked(device_id,
                user_object));
            user := Tnc_auth_user(user_object);

            if not Assigned(device) then
            begin
                result := nc_login_success;
                exit;
            end;
        end;

        if (not Assigned(device)) or (not Assigned(user)) or
            (not nc_constant_time_equal(device.token_hash, token_hash)) then
        begin
            if record_failure_unlocked(address_key,
                nc_device_address_failure_limit, now_unix) then
            begin
                result := nc_login_rate_limited;
            end;

            exit;
        end;

        user.devices.Extract(device);
        try
            save_users_unlocked;
        except
            user.devices.Add(device);
            raise;
        end;

        for index := TObjectList(f_sessions).Count - 1 downto 0 do
        begin
            if Tnc_auth_session(TObjectList(f_sessions)[index]).device_id =
                device_id then
            begin
                TObjectList(f_sessions).Delete(index);
            end;
        end;

        device.Free;
        result := nc_login_success;
    finally
        TCriticalSection(f_lock).Release;
        token_hash := '';
        device_token := '';
    end;
end;

procedure Tnc_auth_manager.invalidate_device_sessions_unlocked(
    device_id : string);
var
    index : Integer;
begin
    for index := TObjectList(f_sessions).Count - 1 downto 0 do
    begin
        if Tnc_auth_session(TObjectList(f_sessions)[index]).device_id =
            device_id then
        begin
            TObjectList(f_sessions).Delete(index);
        end;
    end;
end;

procedure Tnc_auth_manager.invalidate_user_sessions_unlocked(username : string);
var
    index : Integer;
begin
    for index := TObjectList(f_sessions).Count - 1 downto 0 do
    begin
        if SameText(Tnc_auth_session(TObjectList(f_sessions)[index]).username,
            username) then
        begin
            TObjectList(f_sessions).Delete(index);
        end;
    end;
end;

function Tnc_auth_manager.list_devices(const context : Tnc_auth_context;
    target_username : string) : Tnc_auth_device_infos;
var
    device : Tnc_auth_device;
    index : Integer;
    other_index : Integer;
    resolved_username : string;
    swap : Tnc_auth_device_info;
    user : Tnc_auth_user;
begin
    result := nil;

    if not context.authenticated then
    begin
        nc_raise_error(nc_error_unauthorized, 'Authentication is required.',
            401);
    end;

    resolved_username := Trim(target_username);

    if resolved_username = '' then
    begin
        resolved_username := context.username;
    end;

    if (not SameText(resolved_username, context.username)) and
        (not context.administrator) then
    begin
        nc_raise_error(nc_error_forbidden,
            'Administrator access is required.', 403);
    end;

    TCriticalSection(f_lock).Acquire;
    try
        user := Tnc_auth_user(find_user_unlocked(resolved_username));

        if not Assigned(user) then
        begin
            nc_raise_error(nc_error_not_found, 'User not found.', 404);
        end;

        SetLength(result, user.devices.Count);

        for index := 0 to user.devices.Count - 1 do
        begin
            device := Tnc_auth_device(user.devices[index]);
            result[index].device_id := device.device_id;
            result[index].name := device.name;
            result[index].created_unix := device.created_unix;
            result[index].last_used_unix := device.last_used_unix;
            result[index].current_session :=
                SameText(user.username, context.username) and
                (context.device_id <> '') and
                (device.device_id = context.device_id);
        end;
    finally
        TCriticalSection(f_lock).Release;
    end;

    for index := 0 to Length(result) - 2 do
    begin
        for other_index := index + 1 to Length(result) - 1 do
        begin
            if ((not result[index].current_session) and
                result[other_index].current_session) or
                ((result[index].current_session =
                result[other_index].current_session) and
                ((result[index].last_used_unix <
                result[other_index].last_used_unix) or
                ((result[index].last_used_unix =
                result[other_index].last_used_unix) and
                (result[index].created_unix <
                result[other_index].created_unix)) or
                ((result[index].last_used_unix =
                result[other_index].last_used_unix) and
                (result[index].created_unix =
                result[other_index].created_unix) and
                (CompareStr(result[index].device_id,
                result[other_index].device_id) > 0)))) then
            begin
                swap := result[index];
                result[index] := result[other_index];
                result[other_index] := swap;
            end;
        end;
    end;
end;

procedure Tnc_auth_manager.rename_device(const context : Tnc_auth_context;
    target_username : string; device_id : string; device_name : string);
var
    device : Tnc_auth_device;
    index : Integer;
    old_name : string;
    resolved_username : string;
    user : Tnc_auth_user;
begin
    if not context.authenticated then
    begin
        nc_raise_error(nc_error_unauthorized, 'Authentication is required.',
            401);
    end;

    device_id := LowerCase(Trim(device_id));

    if not nc_auth_identifier_valid(device_id) then
    begin
        nc_raise_error(nc_error_bad_request, 'Invalid device identifier.',
            400);
    end;

    device_name := Trim(device_name);

    if not nc_auth_device_name_valid(device_name) then
    begin
        nc_raise_error(nc_error_bad_request,
            'Device name must contain between 1 and 128 bytes of valid UTF-8 without control characters.',
            400);
    end;

    resolved_username := Trim(target_username);

    if resolved_username = '' then
    begin
        resolved_username := context.username;
    end;

    if (not SameText(resolved_username, context.username)) and
        (not context.administrator) then
    begin
        nc_raise_error(nc_error_forbidden,
            'Administrator access is required.', 403);
    end;

    TCriticalSection(f_lock).Acquire;
    try
        user := Tnc_auth_user(find_user_unlocked(resolved_username));

        if not Assigned(user) then
        begin
            nc_raise_error(nc_error_not_found, 'User not found.', 404);
        end;

        device := nil;

        for index := 0 to user.devices.Count - 1 do
        begin
            if Tnc_auth_device(user.devices[index]).device_id = device_id then
            begin
                device := Tnc_auth_device(user.devices[index]);
                break;
            end;
        end;

        if not Assigned(device) then
        begin
            nc_raise_error(nc_error_not_found,
                'Device credential not found.', 404);
        end;

        if device.name = device_name then
        begin
            exit;
        end;

        old_name := device.name;
        device.name := device_name;
        try
            save_users_unlocked;
        except
            device.name := old_name;
            raise;
        end;
    finally
        TCriticalSection(f_lock).Release;
    end;
end;

function Tnc_auth_manager.revoke_device_by_id(const context : Tnc_auth_context;
    target_username : string; device_id : string) : Boolean;
var
    device : Tnc_auth_device;
    index : Integer;
    resolved_username : string;
    user : Tnc_auth_user;
begin
    result := false;

    if not context.authenticated then
    begin
        nc_raise_error(nc_error_unauthorized, 'Authentication is required.',
            401);
    end;

    device_id := LowerCase(Trim(device_id));

    if not nc_auth_identifier_valid(device_id) then
    begin
        nc_raise_error(nc_error_bad_request, 'Invalid device identifier.',
            400);
    end;

    resolved_username := Trim(target_username);

    if resolved_username = '' then
    begin
        resolved_username := context.username;
    end;

    if (not SameText(resolved_username, context.username)) and
        (not context.administrator) then
    begin
        nc_raise_error(nc_error_forbidden,
            'Administrator access is required.', 403);
    end;

    TCriticalSection(f_lock).Acquire;
    try
        user := Tnc_auth_user(find_user_unlocked(resolved_username));

        if not Assigned(user) then
        begin
            nc_raise_error(nc_error_not_found, 'User not found.', 404);
        end;

        device := nil;

        for index := 0 to user.devices.Count - 1 do
        begin
            if Tnc_auth_device(user.devices[index]).device_id = device_id then
            begin
                device := Tnc_auth_device(user.devices[index]);
                break;
            end;
        end;

        if not Assigned(device) then
        begin
            exit;
        end;

        user.devices.Extract(device);
        try
            save_users_unlocked;
        except
            user.devices.Add(device);
            raise;
        end;

        invalidate_device_sessions_unlocked(device_id);
        device.Free;
        result := true;
    finally
        TCriticalSection(f_lock).Release;
    end;
end;

function Tnc_auth_manager.list_users : Tnc_auth_user_infos;
var
    index : Integer;
    other_index : Integer;
    swap : Tnc_auth_user_info;
    user : Tnc_auth_user;
begin
    result := nil;
    TCriticalSection(f_lock).Acquire;
    try
        SetLength(result, TObjectList(f_users).Count);

        for index := 0 to TObjectList(f_users).Count - 1 do
        begin
            user := Tnc_auth_user(TObjectList(f_users)[index]);
            result[index].account_id := user.account_id;
            result[index].username := user.username;
            result[index].administrator := user.administrator;
            result[index].enabled := user.enabled;
            result[index].device_count := user.devices.Count;
            result[index].grants := nc_copy_grants(user.grants);
        end;
    finally
        TCriticalSection(f_lock).Release;
    end;

    for index := 0 to Length(result) - 2 do
    begin
        for other_index := index + 1 to Length(result) - 1 do
        begin
            if CompareText(result[index].username,
                result[other_index].username) > 0 then
            begin
                swap := result[index];
                result[index] := result[other_index];
                result[other_index] := swap;
            end;
        end;
    end;
end;

function Tnc_auth_manager.get_user(username : string;
    out user_info : Tnc_auth_user_info) : Boolean;
var
    user : Tnc_auth_user;
begin
    user_info.account_id := '';
    user_info.username := '';
    user_info.administrator := false;
    user_info.enabled := false;
    user_info.device_count := 0;
    user_info.grants := nil;
    TCriticalSection(f_lock).Acquire;
    try
        user := Tnc_auth_user(find_user_unlocked(Trim(username)));
        result := Assigned(user);

        if result then
        begin
            user_info.account_id := user.account_id;
            user_info.username := user.username;
            user_info.administrator := user.administrator;
            user_info.enabled := user.enabled;
            user_info.device_count := user.devices.Count;
            user_info.grants := nc_copy_grants(user.grants);
        end;
    finally
        TCriticalSection(f_lock).Release;
    end;
end;

procedure Tnc_auth_manager.create_user(username : string; password : string;
    administrator : Boolean; enabled : Boolean; const grants : Tnc_auth_grants);
var
    normalized_grants : Tnc_auth_grants;
    password_hash : string;
    user : Tnc_auth_user;
begin
    username := nc_normalize_username(username);
    normalized_grants := nc_normalized_grants(grants);
    password_hash := nc_password_hash(password, f_password_iterations);
    TCriticalSection(f_lock).Acquire;
    try
        if TObjectList(f_users).Count >= nc_max_users then
        begin
            nc_raise_error(nc_error_conflict,
                'The maximum user count has been reached.', 409);
        end;

        if Assigned(find_user_unlocked(username)) then
        begin
            nc_raise_error(nc_error_conflict,
                'A user with this name already exists.', 409);
        end;

        user := Tnc_auth_user.Create;
        user.account_id := nc_make_unique_id;
        user.username := username;
        user.password_hash := password_hash;
        user.administrator := administrator;
        user.enabled := enabled;
        user.grants := normalized_grants;
        TObjectList(f_users).Add(user);
        try
            save_users_unlocked;
        except
            TObjectList(f_users).Extract(user);
            user.Free;
            raise;
        end;
    finally
        TCriticalSection(f_lock).Release;
        password_hash := '';
    end;
end;

procedure Tnc_auth_manager.update_user(username : string;
    new_password : string; administrator : Boolean; enabled : Boolean;
    const grants : Tnc_auth_grants);
var
    admin_count : Integer;
    index : Integer;
    normalized_grants : Tnc_auth_grants;
    old_administrator : Boolean;
    old_devices : TObjectList;
    old_enabled : Boolean;
    old_grants : Tnc_auth_grants;
    old_password_hash : string;
    password_hash : string;
    user : Tnc_auth_user;
begin
    username := nc_normalize_username(username);

    if SameText(username, f_managed_admin_username) then
    begin
        nc_raise_error(nc_error_conflict,
            'The server-configured administrator can only be changed by root in the server configuration.',
            409);
    end;

    normalized_grants := nc_normalized_grants(grants);
    password_hash := '';
    old_devices := nil;

    if new_password <> '' then
    begin
        password_hash := nc_password_hash(new_password,
            f_password_iterations);
    end;

    TCriticalSection(f_lock).Acquire;
    try
        user := Tnc_auth_user(find_user_unlocked(username));

        if not Assigned(user) then
        begin
            nc_raise_error(nc_error_not_found, 'User not found.', 404);
        end;

        admin_count := 0;

        for index := 0 to TObjectList(f_users).Count - 1 do
        begin
            if Tnc_auth_user(TObjectList(f_users)[index]).administrator and
                Tnc_auth_user(TObjectList(f_users)[index]).enabled then
            begin
                Inc(admin_count);
            end;
        end;

        if user.administrator and user.enabled and
            ((not administrator) or (not enabled)) and (admin_count <= 1) then
        begin
            nc_raise_error(nc_error_conflict,
                'The last enabled administrator cannot be disabled or demoted.', 409);
        end;

        old_administrator := user.administrator;
        old_enabled := user.enabled;
        old_grants := nc_copy_grants(user.grants);
        old_password_hash := user.password_hash;
        user.administrator := administrator;
        user.enabled := enabled;
        user.grants := normalized_grants;

        if password_hash <> '' then
        begin
            user.password_hash := password_hash;
        end;

        if (password_hash <> '') or (not enabled) then
        begin
            old_devices := user.devices;
            user.devices := TObjectList.Create(true);
        end;

        try
            save_users_unlocked;
        except
            user.administrator := old_administrator;
            user.enabled := old_enabled;
            user.grants := old_grants;
            user.password_hash := old_password_hash;

            if Assigned(old_devices) then
            begin
                user.devices.Free;
                user.devices := old_devices;
                old_devices := nil;
            end;

            raise;
        end;

        old_devices.Free;
        old_devices := nil;

        if (password_hash <> '') or (not enabled) then
        begin
            invalidate_user_sessions_unlocked(user.username);
        end;
    finally
        TCriticalSection(f_lock).Release;
        password_hash := '';
        old_devices.Free;
    end;
end;

procedure Tnc_auth_manager.delete_user(username : string);
var
    admin_count : Integer;
    index : Integer;
    user : Tnc_auth_user;
begin
    username := nc_normalize_username(username);

    if SameText(username, f_managed_admin_username) then
    begin
        nc_raise_error(nc_error_conflict,
            'The server-configured administrator can only be deleted by root through the server configuration.',
            409);
    end;

    TCriticalSection(f_lock).Acquire;
    try
        user := Tnc_auth_user(find_user_unlocked(username));

        if not Assigned(user) then
        begin
            nc_raise_error(nc_error_not_found, 'User not found.', 404);
        end;

        admin_count := 0;

        for index := 0 to TObjectList(f_users).Count - 1 do
        begin
            if Tnc_auth_user(TObjectList(f_users)[index]).administrator and
                Tnc_auth_user(TObjectList(f_users)[index]).enabled then
            begin
                Inc(admin_count);
            end;
        end;

        if user.administrator and user.enabled and (admin_count <= 1) then
        begin
            nc_raise_error(nc_error_conflict,
                'The last enabled administrator cannot be deleted.', 409);
        end;

        invalidate_user_sessions_unlocked(user.username);
        TObjectList(f_users).Extract(user);
        try
            save_users_unlocked;
            user.Free;
        except
            TObjectList(f_users).Add(user);
            raise;
        end;
    finally
        TCriticalSection(f_lock).Release;
    end;
end;

end.
