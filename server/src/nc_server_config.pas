unit nc_server_config;

{$mode objfpc}{$H+}

interface

function nc_ipv4_address_valid(value : string) : Boolean;

type
    Tnc_server_config = class
    private
        f_address : string;
        f_port : Word;
        f_use_https : Boolean;
        f_certificate_file : string;
        f_private_key_file : string;
        f_library_path : string;
        f_log_file : string;
        f_web_language : string;
        f_admin_password : string;
        f_admin_username : string;
        f_allow_insecure_http : Boolean;
        f_password_iterations : Integer;
        f_session_lifetime_minutes : Integer;
        f_trusted_proxies : string;
        f_web_secure_cookie : Boolean;
        f_max_connections : Integer;
        f_max_file_bytes : Int64;
        f_max_chunk_bytes : Int64;
        f_max_upload_bytes : Int64;
        f_max_list_entries : Integer;
        f_default_version_count : Integer;
        f_upload_session_retention_days : Integer;
        f_tombstone_retention_days : Integer;
        function resolve_path(config_dir : string; value : string) : string;
        procedure validate;
    public
        constructor create;
        function is_trusted_proxy(address : string) : Boolean;
        procedure load_defaults;
        procedure load_from_file(config_path : string);
        procedure write_example(config_path : string);

        property address : string read f_address write f_address;
        property port : Word read f_port write f_port;
        property use_https : Boolean read f_use_https write f_use_https;
        property certificate_file : string read f_certificate_file write f_certificate_file;
        property private_key_file : string read f_private_key_file write f_private_key_file;
        property library_path : string read f_library_path write f_library_path;
        property log_file : string read f_log_file write f_log_file;
        property web_language : string read f_web_language write f_web_language;
        property admin_password : string read f_admin_password
            write f_admin_password;
        property admin_username : string read f_admin_username
            write f_admin_username;
        property allow_insecure_http : Boolean read f_allow_insecure_http write f_allow_insecure_http;
        property password_iterations : Integer read f_password_iterations
            write f_password_iterations;
        property session_lifetime_minutes : Integer read f_session_lifetime_minutes
            write f_session_lifetime_minutes;
        property web_secure_cookie : Boolean read f_web_secure_cookie
            write f_web_secure_cookie;
        { Comma-separated IPv4 addresses whose X-Forwarded-For is trusted. }
        property trusted_proxies : string read f_trusted_proxies
            write f_trusted_proxies;
        property max_connections : Integer read f_max_connections write f_max_connections;
        property max_file_bytes : Int64 read f_max_file_bytes
            write f_max_file_bytes;
        property max_chunk_bytes : Int64 read f_max_chunk_bytes
            write f_max_chunk_bytes;
        property max_upload_bytes : Int64 read f_max_upload_bytes write f_max_upload_bytes;
        property max_list_entries : Integer read f_max_list_entries write f_max_list_entries;
        property default_version_count : Integer read f_default_version_count write f_default_version_count;
        property upload_session_retention_days : Integer
            read f_upload_session_retention_days
            write f_upload_session_retention_days;
        property tombstone_retention_days : Integer
            read f_tombstone_retention_days
            write f_tombstone_retention_days;
    end;

implementation

uses
    Classes,
    IniFiles,
    SysUtils,
    nc_error_codes,
    nc_errors,
    nc_file_ops,
    nc_server_auth;

constructor Tnc_server_config.create;
begin
    inherited Create;
    load_defaults;
end;

procedure Tnc_server_config.load_defaults;
begin
    f_address := '127.0.0.1';
    f_port := 8080;
    f_use_https := false;
    f_certificate_file := '';
    f_private_key_file := '';
    f_library_path := 'data/default';
    f_log_file := 'logs/lazync-server.log';
    f_web_language := 'zh';
    f_admin_password := '';
    f_admin_username := 'lazync';
    f_allow_insecure_http := false;
    f_password_iterations := 600000;
    f_session_lifetime_minutes := 1440;
    f_web_secure_cookie := false;
    f_trusted_proxies := '';
    f_max_connections := 16;
    f_max_file_bytes := 2000000000000;
    f_max_chunk_bytes := 8388608;
    f_max_upload_bytes := 268435456;
    f_max_list_entries := 500000;
    f_default_version_count := 8;
    f_upload_session_retention_days := 7;
    f_tombstone_retention_days := 30;
end;

function Tnc_server_config.resolve_path(config_dir : string; value : string) : string;
begin
    value := Trim(value);

    if (value = '') then
    begin
        result := '';
        exit;
    end;

    if (ExtractFileDrive(value) <> '') or (value[1] = '/') or (value[1] = '\') then
    begin
        result := ExpandFileName(value);
    end
    else
    begin
        result := ExpandFileName(nc_join_path(config_dir, value));
    end;
end;

function nc_ipv4_address_valid(value : string) : Boolean;
var
    octet : Integer;
    octet_count : Integer;
    octet_text : string;
    separator_position : Integer;
begin
    result := false;
    octet_count := 0;
    value := value + '.';

    while value <> '' do
    begin
        separator_position := Pos('.', value);
        octet_text := Copy(value, 1, separator_position - 1);
        Delete(value, 1, separator_position);
        Inc(octet_count);

        if (octet_text = '') or (Length(octet_text) > 3) or
            (not TryStrToInt(octet_text, octet)) or (octet < 0) or
            (octet > 255) or (IntToStr(octet) <> octet_text) then
        begin
            exit;
        end;
    end;

    result := octet_count = 4;
end;

function Tnc_server_config.is_trusted_proxy(address : string) : Boolean;
var
    entries : TStringList;
    index : Integer;
begin
    result := false;
    address := Trim(address);

    if (address = '') or (f_trusted_proxies = '') then
    begin
        exit;
    end;

    entries := TStringList.Create;
    try
        entries.StrictDelimiter := true;
        entries.Delimiter := ',';
        entries.QuoteChar := #0;
        entries.DelimitedText := f_trusted_proxies;

        for index := 0 to entries.Count - 1 do
        begin
            if Trim(entries[index]) = address then
            begin
                result := true;
                exit;
            end;
        end;
    finally
        entries.Free;
    end;
end;

procedure Tnc_server_config.validate;
var
    entries : TStringList;
    index : Integer;
    is_loopback : Boolean;
begin
    f_address := Trim(f_address);
    f_admin_username := Trim(f_admin_username);
    f_web_language := LowerCase(Trim(f_web_language));

    if (f_address = '') then
    begin
        nc_raise_error(nc_error_config_invalid, 'Server address is required.');
    end;

    if not nc_auth_password_valid(f_admin_password) then
    begin
        nc_raise_error(nc_error_config_invalid,
            Format('Security admin_password must contain at least %d valid UTF-8 characters and at most %d bytes.',
            [nc_min_password_characters, nc_max_password_bytes]));
    end;

    if SameText(f_admin_password,
        'replace-with-at-least-16-random-characters') or
        SameText(f_admin_password, 'change-me-change-me') then
    begin
        nc_raise_error(nc_error_config_invalid,
            'Security admin_password is still set to a documented placeholder.');
    end;

    if not nc_auth_username_valid(f_admin_username) then
    begin
        nc_raise_error(nc_error_config_invalid,
            'Security admin_username is invalid.');
    end;

    if (f_library_path = '') then
    begin
        nc_raise_error(nc_error_config_invalid, 'Storage library_path is required.');
    end;

    if (f_max_upload_bytes < 1) or (f_max_upload_bytes > 1073741824) then
    begin
        nc_raise_error(nc_error_config_invalid,
            'max_upload_bytes must be between 1 and 1073741824.');
    end;

    if (f_max_file_bytes < 1) or
        (f_max_file_bytes > 2000000000000) then
    begin
        nc_raise_error(nc_error_config_invalid,
            'max_file_bytes must be between 1 and 2000000000000.');
    end;

    if (f_max_chunk_bytes < 1048576) or
        (f_max_chunk_bytes > 67108864) or
        (f_max_chunk_bytes > f_max_file_bytes) then
    begin
        nc_raise_error(nc_error_config_invalid,
            'max_chunk_bytes must be between 1048576 and 67108864 and not exceed max_file_bytes.');
    end;

    if (f_max_connections < 1) or (f_max_connections > 1024) then
    begin
        nc_raise_error(nc_error_config_invalid,
            'max_connections must be between 1 and 1024.');
    end;

    if (f_max_list_entries < 1) or (f_max_list_entries > 1000000) then
    begin
        nc_raise_error(nc_error_config_invalid,
            'max_list_entries must be between 1 and 1000000.');
    end;

    if (f_default_version_count < 1) or (f_default_version_count > 1000) then
    begin
        nc_raise_error(nc_error_config_invalid,
            'default_version_count must be between 1 and 1000.');
    end;

    if (f_upload_session_retention_days < 1) or
        (f_upload_session_retention_days > 365) then
    begin
        nc_raise_error(nc_error_config_invalid,
            'upload_session_retention_days must be between 1 and 365.');
    end;

    if (f_tombstone_retention_days < 1) or
        (f_tombstone_retention_days > 3650) then
    begin
        nc_raise_error(nc_error_config_invalid,
            'tombstone_retention_days must be between 1 and 3650.');
    end;

    if (f_password_iterations < 10000) or
        (f_password_iterations > 10000000) then
    begin
        nc_raise_error(nc_error_config_invalid,
            'password_iterations must be between 10000 and 10000000.');
    end;

    if (f_session_lifetime_minutes < 5) or
        (f_session_lifetime_minutes > 43200) then
    begin
        nc_raise_error(nc_error_config_invalid,
            'session_lifetime_minutes must be between 5 and 43200.');
    end;

    if (f_web_language <> 'zh') and (f_web_language <> 'cn') and
        (f_web_language <> 'en') then
    begin
        nc_raise_error(nc_error_config_invalid, 'Web language must be zh, cn, or en.');
    end;

    if f_use_https then
    begin
        if (f_certificate_file = '') or (not FileExists(f_certificate_file)) then
        begin
            nc_raise_error(nc_error_config_invalid, 'HTTPS certificate file does not exist.');
        end;

        if (f_private_key_file = '') or (not FileExists(f_private_key_file)) then
        begin
            nc_raise_error(nc_error_config_invalid, 'HTTPS private key file does not exist.');
        end;
    end;

    f_trusted_proxies := Trim(f_trusted_proxies);

    if f_trusted_proxies <> '' then
    begin
        entries := TStringList.Create;
        try
            entries.StrictDelimiter := true;
            entries.Delimiter := ',';
            entries.QuoteChar := #0;
            entries.DelimitedText := f_trusted_proxies;

            for index := 0 to entries.Count - 1 do
            begin
                if not nc_ipv4_address_valid(Trim(entries[index])) then
                begin
                    nc_raise_error(nc_error_config_invalid,
                        'Security trusted_proxies must list IPv4 addresses separated by commas.');
                end;
            end;
        finally
            entries.Free;
        end;
    end;

    is_loopback := (LowerCase(f_address) = 'localhost') or
        (f_address = '127.0.0.1') or (f_address = '::1');

    if (not f_use_https) and (not is_loopback) and (not f_allow_insecure_http) then
    begin
        nc_raise_error(nc_error_config_invalid,
            'Plain HTTP may only bind to loopback unless allow_insecure_http is explicitly enabled.');
    end;
end;

procedure Tnc_server_config.load_from_file(config_path : string);
var
    config_dir : string;
    ini_file : TIniFile;
    port_value : Integer;
begin
    load_defaults;
    config_path := ExpandFileName(config_path);

    if not FileExists(config_path) then
    begin
        nc_raise_error(nc_error_config_invalid,
            Format('Configuration file does not exist: %s', [config_path]));
    end;

    config_dir := ExtractFileDir(config_path);
    ini_file := TIniFile.Create(config_path);
    try
        f_address := ini_file.ReadString('server', 'address', f_address);
        port_value := ini_file.ReadInteger('server', 'port', f_port);

        if (port_value < 1) or (port_value > 65535) then
        begin
            nc_raise_error(nc_error_config_invalid, 'Server port is out of range.');
        end;

        f_port := port_value;
        f_use_https := ini_file.ReadBool('server', 'use_https', f_use_https);
        f_certificate_file := resolve_path(config_dir,
            ini_file.ReadString('server', 'certificate_file', f_certificate_file));
        f_private_key_file := resolve_path(config_dir,
            ini_file.ReadString('server', 'private_key_file', f_private_key_file));
        f_library_path := resolve_path(config_dir,
            ini_file.ReadString('storage', 'library_path', f_library_path));
        f_default_version_count := ini_file.ReadInteger('storage',
            'default_version_count', f_default_version_count);
        f_upload_session_retention_days := ini_file.ReadInteger('storage',
            'upload_session_retention_days', ini_file.ReadInteger('limits',
            'upload_session_retention_days',
            f_upload_session_retention_days));
        f_tombstone_retention_days := ini_file.ReadInteger('storage',
            'tombstone_retention_days', ini_file.ReadInteger('limits',
            'tombstone_retention_days', f_tombstone_retention_days));
        f_log_file := resolve_path(config_dir,
            ini_file.ReadString('logging', 'log_file', f_log_file));
        f_web_language := ini_file.ReadString('web', 'language', f_web_language);
        f_admin_username := ini_file.ReadString('security',
            'admin_username', ini_file.ReadString('security',
            'bootstrap_username', ini_file.ReadString('security',
            'web_username', f_admin_username)));
        f_admin_password := ini_file.ReadString('security',
            'admin_password', ini_file.ReadString('security',
            'bootstrap_password', ini_file.ReadString('security',
            'access_token', f_admin_password)));
        f_allow_insecure_http := ini_file.ReadBool('security',
            'allow_insecure_http', f_allow_insecure_http);
        f_password_iterations := ini_file.ReadInteger('security',
            'password_iterations', f_password_iterations);
        f_session_lifetime_minutes := ini_file.ReadInteger('security',
            'session_lifetime_minutes', f_session_lifetime_minutes);
        f_web_secure_cookie := ini_file.ReadBool('security',
            'web_secure_cookie', f_web_secure_cookie);
        f_trusted_proxies := ini_file.ReadString('security',
            'trusted_proxies', f_trusted_proxies);
        f_max_connections := ini_file.ReadInteger('limits',
            'max_connections', f_max_connections);
        f_max_file_bytes := ini_file.ReadInt64('limits',
            'max_file_bytes', f_max_file_bytes);
        f_max_chunk_bytes := ini_file.ReadInt64('limits',
            'max_chunk_bytes', f_max_chunk_bytes);
        f_max_upload_bytes := ini_file.ReadInt64('limits',
            'max_upload_bytes', f_max_upload_bytes);
        f_max_list_entries := ini_file.ReadInteger('limits',
            'max_list_entries', f_max_list_entries);
    finally
        ini_file.Free;
    end;

    validate;
end;

procedure Tnc_server_config.write_example(config_path : string);
var
    content : RawByteString;
    config_dir : string;
    ini_file : TMemIniFile;
    lines : TStringList;
begin
    config_path := ExpandFileName(config_path);
    config_dir := ExtractFileDir(config_path);

    if (config_dir <> '') then
    begin
        nc_ensure_directory(config_dir);
    end;

    if (f_admin_password = '') then
    begin
        f_admin_password := nc_make_unique_id + nc_make_unique_id;
    end;

    ini_file := TMemIniFile.Create('');
    lines := TStringList.Create;
    try
        ini_file.WriteString('server', 'address', f_address);
        ini_file.WriteInteger('server', 'port', f_port);
        ini_file.WriteBool('server', 'use_https', f_use_https);
        ini_file.WriteString('server', 'certificate_file', f_certificate_file);
        ini_file.WriteString('server', 'private_key_file', f_private_key_file);
        ini_file.WriteString('storage', 'library_path', f_library_path);
        ini_file.WriteInteger('storage', 'default_version_count', f_default_version_count);
        ini_file.WriteInteger('storage', 'upload_session_retention_days',
            f_upload_session_retention_days);
        ini_file.WriteInteger('storage', 'tombstone_retention_days',
            f_tombstone_retention_days);
        ini_file.WriteString('logging', 'log_file', f_log_file);
        ini_file.WriteString('web', 'language', f_web_language);
        ini_file.WriteString('security', 'admin_username',
            f_admin_username);
        ini_file.WriteString('security', 'admin_password',
            f_admin_password);
        ini_file.WriteBool('security', 'allow_insecure_http', f_allow_insecure_http);
        ini_file.WriteInteger('security', 'password_iterations',
            f_password_iterations);
        ini_file.WriteInteger('security', 'session_lifetime_minutes',
            f_session_lifetime_minutes);
        ini_file.WriteBool('security', 'web_secure_cookie',
            f_web_secure_cookie);
        ini_file.WriteString('security', 'trusted_proxies',
            f_trusted_proxies);
        ini_file.WriteInteger('limits', 'max_connections', f_max_connections);
        ini_file.WriteInt64('limits', 'max_file_bytes', f_max_file_bytes);
        ini_file.WriteInt64('limits', 'max_chunk_bytes', f_max_chunk_bytes);
        ini_file.WriteInt64('limits', 'max_upload_bytes', f_max_upload_bytes);
        ini_file.WriteInteger('limits', 'max_list_entries', f_max_list_entries);
        ini_file.GetStrings(lines);
        content := RawByteString(lines.Text);
    finally
        lines.Free;
        ini_file.Free;
    end;

    nc_write_new_private_string_file_atomic(config_path, config_dir, content);
end;

end.
