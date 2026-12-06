unit nc_client_config;

{$mode objfpc}{$H+}

interface

uses
    Classes;

const
    nc_max_client_bindings = 32;
    nc_max_client_device_name_bytes = 128;

function nc_default_client_device_name : string;
function nc_normalize_client_device_name(value : string) : string;
procedure nc_remove_client_startup_entry;

type
    Tnc_client_account = class
    public
        account_id : string;
        instance_id : string;
        username : string;
        server_url : string;
        ca_file : string;
        certificate_pin_sha256 : string;
        proxy_url : string;
        credential_id : string;
        device_id : string;
        device_name : string;
    end;

    Tnc_sync_binding = class
    private
        f_filters : TStringList;
    public
        binding_id : string;
        account_id : string;
        local_root : string;
        remote_root : string;
        constructor create;
        destructor destroy; override;

        property filters : TStringList read f_filters;
    end;

    Tnc_client_config = class
    private
        f_account : Tnc_client_account;
        f_bindings : TObject;
        f_config_path : string;
        f_language : string;
        f_last_ca_file : string;
        f_last_device_name : string;
        f_last_proxy_url : string;
        f_last_server_url : string;
        f_last_username : string;
        f_legacy_filters : TStringList;
        f_legacy_remember_password : Boolean;
        f_legacy_sync_folder : string;
        f_start_with_windows : Boolean;
        function get_active_binding : Tnc_sync_binding;
        function get_binding(index : Integer) : Tnc_sync_binding;
        function get_binding_count : Integer;
        function get_ca_file : string;
        function get_device_name : string;
        function get_filters : TStringList;
        function get_proxy_url : string;
        function get_server_url : string;
        function get_sync_folder : string;
        function get_username : string;
        procedure load_filters(ini_file : TObject; section_prefix : string;
            filter_count : Integer; filters : TStrings);
        procedure reset_loaded_state;
        procedure set_ca_file(value : string);
        procedure set_device_name(value : string);
        procedure set_proxy_url(value : string);
        procedure set_server_url(value : string);
        procedure set_sync_folder(value : string);
        procedure set_username(value : string);
    public
        constructor create(config_path : string = '');
        destructor destroy; override;
        procedure load;
        procedure save;
        procedure apply_startup_setting;
        procedure establish_binding(instance_id : string; account_id : string;
            username : string; server_url : string; ca_file : string;
            proxy_url : string; credential_id : string; binding_id : string;
            device_id : string; local_root : string; remote_root : string;
            filters : TStrings;
            certificate_pin_sha256 : string = '');
        procedure clear_binding;
        function has_binding : Boolean;
        function import_ca_file(source_path : string) : string;

        property account : Tnc_client_account read f_account;
        property active_binding : Tnc_sync_binding read get_active_binding;
        property binding_count : Integer read get_binding_count;
        property bindings[index : Integer] : Tnc_sync_binding read get_binding;
        property config_path : string read f_config_path;
        property language : string read f_language write f_language;
        property last_server_url : string read f_last_server_url
            write f_last_server_url;
        property last_username : string read f_last_username
            write f_last_username;
        property last_ca_file : string read f_last_ca_file
            write f_last_ca_file;
        property last_device_name : string read f_last_device_name
            write set_device_name;
        property last_proxy_url : string read f_last_proxy_url
            write f_last_proxy_url;
        property legacy_sync_folder : string read f_legacy_sync_folder;
        property legacy_remember_password : Boolean
            read f_legacy_remember_password;
        property start_with_windows : Boolean read f_start_with_windows
            write f_start_with_windows;

        property server_url : string read get_server_url write set_server_url;
        property username : string read get_username write set_username;
        property sync_folder : string read get_sync_folder write set_sync_folder;
        property ca_file : string read get_ca_file write set_ca_file;
        property proxy_url : string read get_proxy_url write set_proxy_url;
        property device_name : string read get_device_name
            write set_device_name;
        property filters : TStringList read get_filters;
    end;

implementation

uses
    Contnrs,
    IniFiles,
    SysUtils,
    nc_file_ops,
    nc_hash,
    nc_path_rules
    {$IFDEF WINDOWS}
    , Registry
    , Windows
    {$ENDIF}
    ;

function nc_config_identifier_valid(value : string) : Boolean;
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

procedure nc_require_config_identifier(value : string; field_name : string);
begin
    if not nc_config_identifier_valid(LowerCase(Trim(value))) then
    begin
        raise Exception.Create('Invalid client configuration field: ' +
            field_name + '.');
    end;
end;

constructor Tnc_sync_binding.create;
begin
    inherited Create;
    f_filters := TStringList.Create;
end;

destructor Tnc_sync_binding.destroy;
begin
    f_filters.Free;
    inherited Destroy;
end;

function nc_default_client_device_name : string;
var
    cleaned : string;
    index : Integer;
    raw_name : string;
begin
    raw_name := Trim(SysUtils.GetEnvironmentVariable('COMPUTERNAME'));

    if raw_name = '' then
    begin
        raw_name := Trim(SysUtils.GetEnvironmentVariable('HOSTNAME'));
    end;

    cleaned := '';

    for index := 1 to Length(raw_name) do
    begin
        if (Byte(raw_name[index]) >= 32) and (Byte(raw_name[index]) <> 127) then
        begin
            cleaned := cleaned + raw_name[index];
        end;
    end;

    cleaned := Trim(nc_utf8_truncate_bytes(cleaned,
        nc_max_client_device_name_bytes));

    if cleaned = '' then
    begin
        result := 'Lazync client';
    end
    else
    begin
        result := cleaned;
    end;
end;

function nc_normalize_client_device_name(value : string) : string;
var
    index : Integer;
begin
    result := Trim(value);

    if result = '' then
    begin
        result := nc_default_client_device_name;
        exit;
    end;

    if Length(result) > nc_max_client_device_name_bytes then
    begin
        raise Exception.Create(
            'Device name must contain at most 128 UTF-8 bytes.');
    end;

    for index := 1 to Length(result) do
    begin
        if (Byte(result[index]) < 32) or (Byte(result[index]) = 127) then
        begin
            raise Exception.Create(
                'Device name contains invalid control characters.');
        end;
    end;
end;

constructor Tnc_client_config.create(config_path : string);
begin
    inherited Create;

    if Trim(config_path) = '' then
    begin
        f_config_path := IncludeTrailingPathDelimiter(GetAppConfigDir(false)) +
            'lazync-client.ini';
    end
    else
    begin
        f_config_path := ExpandFileName(config_path);
    end;

    f_bindings := TObjectList.Create(true);
    f_legacy_filters := TStringList.Create;
    f_language := 'en';
    f_last_server_url := 'http://127.0.0.1:8080';
    f_last_username := 'lazync';
    f_last_ca_file := '';
    f_last_device_name := nc_default_client_device_name;
    f_last_proxy_url := '';
    f_legacy_sync_folder := IncludeTrailingPathDelimiter(GetUserDir) +
        'Lazync';
    f_legacy_remember_password := false;
    f_start_with_windows := false;
end;

destructor Tnc_client_config.destroy;
begin
    f_account.Free;
    TObjectList(f_bindings).Free;
    f_legacy_filters.Free;
    inherited Destroy;
end;

procedure Tnc_client_config.reset_loaded_state;
begin
    FreeAndNil(f_account);
    TObjectList(f_bindings).Clear;
    f_legacy_filters.Clear;
    f_legacy_remember_password := false;
end;

function Tnc_client_config.get_binding_count : Integer;
begin
    result := TObjectList(f_bindings).Count;
end;

function Tnc_client_config.get_binding(index : Integer) : Tnc_sync_binding;
begin
    if (index < 0) or (index >= TObjectList(f_bindings).Count) then
    begin
        raise Exception.Create('Client binding index is out of range.');
    end;

    result := Tnc_sync_binding(TObjectList(f_bindings)[index]);
end;

function Tnc_client_config.get_active_binding : Tnc_sync_binding;
begin
    if TObjectList(f_bindings).Count = 0 then
    begin
        result := nil;
    end
    else
    begin
        result := Tnc_sync_binding(TObjectList(f_bindings)[0]);
    end;
end;

function Tnc_client_config.has_binding : Boolean;
begin
    result := Assigned(f_account) and
        (TObjectList(f_bindings).Count > 0) and
        (get_active_binding.account_id = f_account.account_id);
end;

function Tnc_client_config.import_ca_file(source_path : string) : string;
var
    certificate_dir : string;
    content_hash : string;
    temp_path : string;
begin
    source_path := Trim(source_path);

    if source_path = '' then
    begin
        result := '';
        exit;
    end;

    source_path := ExpandFileName(source_path);

    if not FileExists(source_path) then
    begin
        raise Exception.Create('The trusted CA bundle does not exist: ' +
            source_path);
    end;

    content_hash := nc_sha256_file(source_path);
    certificate_dir := nc_join_path(ExtractFileDir(f_config_path),
        'certificates');
    result := nc_join_path(certificate_dir, 'ca-' + content_hash + '.pem');

    if SameFileName(source_path, result) then
    begin
        exit;
    end;

    if FileExists(result) and (nc_sha256_file(result) = content_hash) then
    begin
        exit;
    end;

    nc_ensure_directory(certificate_dir);
    temp_path := nc_join_path(certificate_dir,
        nc_make_unique_id + '.tmp');
    try
        nc_copy_file_checked(source_path, temp_path);

        if nc_sha256_file(temp_path) <> content_hash then
        begin
            raise Exception.Create(
                'The imported trusted CA bundle failed verification.');
        end;

        nc_atomic_replace_file(temp_path, result);
    finally
        if FileExists(temp_path) then
        begin
            SysUtils.DeleteFile(temp_path);
        end;
    end;
end;

function Tnc_client_config.get_server_url : string;
begin
    if Assigned(f_account) then
    begin
        result := f_account.server_url;
    end
    else
    begin
        result := f_last_server_url;
    end;
end;

procedure Tnc_client_config.set_server_url(value : string);
begin
    f_last_server_url := value;

    if Assigned(f_account) then
    begin
        f_account.server_url := value;
    end;
end;

function Tnc_client_config.get_username : string;
begin
    if Assigned(f_account) then
    begin
        result := f_account.username;
    end
    else
    begin
        result := f_last_username;
    end;
end;

procedure Tnc_client_config.set_username(value : string);
begin
    f_last_username := value;

    if Assigned(f_account) then
    begin
        f_account.username := value;
    end;
end;

function Tnc_client_config.get_ca_file : string;
begin
    if Assigned(f_account) then
    begin
        result := f_account.ca_file;
    end
    else
    begin
        result := f_last_ca_file;
    end;
end;

procedure Tnc_client_config.set_ca_file(value : string);
begin
    f_last_ca_file := value;

    if Assigned(f_account) then
    begin
        f_account.ca_file := value;
    end;
end;

function Tnc_client_config.get_proxy_url : string;
begin
    if Assigned(f_account) then
    begin
        result := f_account.proxy_url;
    end
    else
    begin
        result := f_last_proxy_url;
    end;
end;

procedure Tnc_client_config.set_proxy_url(value : string);
begin
    f_last_proxy_url := value;

    if Assigned(f_account) then
    begin
        f_account.proxy_url := value;
    end;
end;

function Tnc_client_config.get_device_name : string;
begin
    if Assigned(f_account) and (Trim(f_account.device_name) <> '') then
    begin
        result := f_account.device_name;
    end
    else
    begin
        result := nc_normalize_client_device_name(f_last_device_name);
    end;
end;

procedure Tnc_client_config.set_device_name(value : string);
var
    normalized : string;
begin
    normalized := nc_normalize_client_device_name(value);
    f_last_device_name := normalized;

    if Assigned(f_account) then
    begin
        f_account.device_name := normalized;
    end;
end;

function Tnc_client_config.get_sync_folder : string;
begin
    if has_binding then
    begin
        result := get_active_binding.local_root;
    end
    else
    begin
        result := f_legacy_sync_folder;
    end;
end;

procedure Tnc_client_config.set_sync_folder(value : string);
begin
    if has_binding then
    begin
        raise Exception.Create(
            'The managed folder cannot be changed while it is bound.');
    end
    else
    begin
        f_legacy_sync_folder := value;
    end;
end;

function Tnc_client_config.get_filters : TStringList;
begin
    if has_binding then
    begin
        result := get_active_binding.filters;
    end
    else
    begin
        result := f_legacy_filters;
    end;
end;

procedure Tnc_client_config.load_filters(ini_file : TObject;
    section_prefix : string; filter_count : Integer; filters : TStrings);
var
    index : Integer;
    rule_kind : string;
    rule_pattern : string;
begin
    filters.Clear;

    if (filter_count < 0) or (filter_count > 1000) then
    begin
        raise Exception.Create('Client filter count is out of range.');
    end;

    for index := 0 to filter_count - 1 do
    begin
        rule_kind := TIniFile(ini_file).ReadString(section_prefix +
            IntToStr(index), 'kind', '');
        rule_pattern := TIniFile(ini_file).ReadString(section_prefix +
            IntToStr(index), 'pattern', '');

        if (rule_kind <> '') and (rule_pattern <> '') then
        begin
            filters.Add(rule_kind + ': ' + rule_pattern);
        end;
    end;
end;

procedure Tnc_client_config.load;
var
    account_id : string;
    binding : Tnc_sync_binding;
    binding_count_value : Integer;
    binding_section : string;
    format_version : Integer;
    index : Integer;
    ini_file : TIniFile;
    local_root : string;
    other_index : Integer;
    raw_local_root : string;
begin
    reset_loaded_state;

    if not FileExists(f_config_path) then
    begin
        exit;
    end;

    ini_file := TIniFile.Create(f_config_path);
    try
        try
            f_language := LowerCase(ini_file.ReadString('ui', 'language',
                f_language));

        if f_language <> 'zh' then
        begin
            f_language := 'en';
        end;

        f_start_with_windows := ini_file.ReadBool('local',
            'start_with_windows', f_start_with_windows);
        format_version := ini_file.ReadInteger('meta', 'format', 1);

        if format_version = 1 then
        begin
            f_last_server_url := ini_file.ReadString('connection',
                'server_url', f_last_server_url);
            f_last_username := ini_file.ReadString('connection', 'username',
                f_last_username);
            f_last_ca_file := ini_file.ReadString('connection', 'ca_file',
                f_last_ca_file);
            f_last_proxy_url := ini_file.ReadString('connection', 'proxy_url',
                f_last_proxy_url);
            f_legacy_remember_password := ini_file.ReadBool('connection',
                'remember_password', ini_file.ReadBool('connection',
                'remember_token', false));
            f_legacy_sync_folder := ini_file.ReadString('local',
                'sync_folder', f_legacy_sync_folder);
            load_filters(ini_file, 'filter_', ini_file.ReadInteger('filters',
                'count', 0), f_legacy_filters);
            exit;
        end;

        if format_version <> 2 then
        begin
            raise Exception.Create('Client configuration format is not supported.');
        end;

        f_last_server_url := ini_file.ReadString('connection',
            'last_server_url', f_last_server_url);
        f_last_username := ini_file.ReadString('connection', 'last_username',
            f_last_username);
        f_last_ca_file := ini_file.ReadString('connection', 'last_ca_file',
            f_last_ca_file);
        f_last_device_name := nc_normalize_client_device_name(
            ini_file.ReadString('connection', 'last_device_name',
            f_last_device_name));
        f_last_proxy_url := ini_file.ReadString('connection',
            'last_proxy_url', f_last_proxy_url);
        f_legacy_sync_folder := ini_file.ReadString('connection',
            'last_sync_folder', f_legacy_sync_folder);
        account_id := LowerCase(Trim(ini_file.ReadString('account',
            'account_id', '')));
        binding_count_value := ini_file.ReadInteger('bindings', 'count', 0);

        if (binding_count_value < 0) or
            (binding_count_value > nc_max_client_bindings) then
        begin
            raise Exception.Create('Client binding count is out of range.');
        end;

        if account_id = '' then
        begin
            if binding_count_value <> 0 then
            begin
                raise Exception.Create(
                    'Client bindings require an account configuration.');
            end;

            exit;
        end;

        nc_require_config_identifier(account_id, 'account_id');
        f_account := Tnc_client_account.Create;
        f_account.account_id := account_id;
        f_account.instance_id := LowerCase(Trim(ini_file.ReadString('account',
            'instance_id', '')));
        f_account.username := Trim(ini_file.ReadString('account', 'username', ''));
        f_account.server_url := Trim(ini_file.ReadString('account',
            'server_url', ''));
        f_account.ca_file := Trim(ini_file.ReadString('account', 'ca_file', ''));
        f_account.certificate_pin_sha256 := LowerCase(Trim(
            ini_file.ReadString('account', 'certificate_pin_sha256', '')));
        f_account.proxy_url := Trim(ini_file.ReadString('account',
            'proxy_url', ''));
        f_account.credential_id := LowerCase(Trim(ini_file.ReadString('account',
            'credential_id', '')));
        f_account.device_id := LowerCase(Trim(ini_file.ReadString('account',
            'device_id', '')));
        f_account.device_name := nc_normalize_client_device_name(
            ini_file.ReadString('account', 'device_name', f_last_device_name));
        nc_require_config_identifier(f_account.instance_id, 'instance_id');
        nc_require_config_identifier(f_account.credential_id, 'credential_id');
        nc_require_config_identifier(f_account.device_id, 'device_id');

        if (f_account.certificate_pin_sha256 <> '') and
            (not nc_is_sha256_hex(
            f_account.certificate_pin_sha256)) then
        begin
            raise Exception.Create(
                'Client certificate pin is not a SHA-256 value.');
        end;

        if (f_account.username = '') or (f_account.server_url = '') or
            (binding_count_value < 1) then
        begin
            raise Exception.Create('Client account configuration is incomplete.');
        end;

        for index := 0 to binding_count_value - 1 do
        begin
            binding_section := 'binding_' + IntToStr(index);
            binding := Tnc_sync_binding.Create;
            try
                binding.binding_id := LowerCase(Trim(ini_file.ReadString(
                    binding_section, 'binding_id', '')));
                binding.account_id := LowerCase(Trim(ini_file.ReadString(
                    binding_section, 'account_id', '')));
                raw_local_root := Trim(ini_file.ReadString(binding_section,
                    'local_root', ''));

                if raw_local_root = '' then
                begin
                    raise Exception.Create(
                        'Client binding local root is empty.');
                end;

                binding.local_root := ExpandFileName(raw_local_root);
                binding.remote_root := Trim(ini_file.ReadString(binding_section,
                    'remote_root', ''));
                nc_require_config_identifier(binding.binding_id,
                    binding_section + '.binding_id');

                if binding.account_id <> f_account.account_id then
                begin
                    raise Exception.Create(
                        'Client binding account identity does not match.');
                end;

                load_filters(ini_file, binding_section + '_filter_',
                    ini_file.ReadInteger(binding_section, 'filter_count', 0),
                    binding.filters);

                for other_index := 0 to TObjectList(f_bindings).Count - 1 do
                begin
                    local_root := Tnc_sync_binding(TObjectList(
                        f_bindings)[other_index]).local_root;

                    if (Tnc_sync_binding(TObjectList(f_bindings)[
                        other_index]).binding_id = binding.binding_id) or
                        SameFileName(local_root, binding.local_root) then
                    begin
                        raise Exception.Create(
                            'Client configuration contains a duplicate binding.');
                    end;
                end;

                TObjectList(f_bindings).Add(binding);
                binding := nil;
            finally
                binding.Free;
            end;
            end;
        except
            reset_loaded_state;
            raise;
        end;
    finally
        ini_file.Free;
    end;
end;

procedure Tnc_client_config.save;
var
    binding : Tnc_sync_binding;
    binding_section : string;
    content : RawByteString;
    config_dir : string;
    index : Integer;
    ini_file : TMemIniFile;
    lines : TStringList;
    rule_index : Integer;
    separator_pos : Integer;
begin
    config_dir := ExtractFileDir(f_config_path);
    nc_ensure_directory(config_dir);
    ini_file := TMemIniFile.Create('');
    lines := TStringList.Create;
    try
        ini_file.WriteInteger('meta', 'format', 2);
        ini_file.WriteString('ui', 'language', f_language);
        ini_file.WriteBool('local', 'start_with_windows',
            f_start_with_windows);
        ini_file.WriteString('connection', 'last_server_url',
            f_last_server_url);
        ini_file.WriteString('connection', 'last_username', f_last_username);
        ini_file.WriteString('connection', 'last_ca_file', f_last_ca_file);
        ini_file.WriteString('connection', 'last_device_name',
            f_last_device_name);
        ini_file.WriteString('connection', 'last_proxy_url', f_last_proxy_url);
        ini_file.WriteString('connection', 'last_sync_folder',
            f_legacy_sync_folder);

        if Assigned(f_account) then
        begin
            ini_file.WriteString('account', 'account_id', f_account.account_id);
            ini_file.WriteString('account', 'instance_id', f_account.instance_id);
            ini_file.WriteString('account', 'username', f_account.username);
            ini_file.WriteString('account', 'server_url', f_account.server_url);
            ini_file.WriteString('account', 'ca_file', f_account.ca_file);
            ini_file.WriteString('account', 'certificate_pin_sha256',
                f_account.certificate_pin_sha256);
            ini_file.WriteString('account', 'proxy_url', f_account.proxy_url);
            ini_file.WriteString('account', 'credential_id',
                f_account.credential_id);
            ini_file.WriteString('account', 'device_id', f_account.device_id);
            ini_file.WriteString('account', 'device_name',
                nc_normalize_client_device_name(f_account.device_name));
        end;

        ini_file.WriteInteger('bindings', 'count',
            TObjectList(f_bindings).Count);

        for index := 0 to TObjectList(f_bindings).Count - 1 do
        begin
            binding := Tnc_sync_binding(TObjectList(f_bindings)[index]);
            binding_section := 'binding_' + IntToStr(index);
            ini_file.WriteString(binding_section, 'binding_id',
                binding.binding_id);
            ini_file.WriteString(binding_section, 'account_id',
                binding.account_id);
            ini_file.WriteString(binding_section, 'local_root',
                binding.local_root);
            ini_file.WriteString(binding_section, 'remote_root',
                binding.remote_root);
            ini_file.WriteInteger(binding_section, 'filter_count',
                binding.filters.Count);

            for rule_index := 0 to binding.filters.Count - 1 do
            begin
                separator_pos := Pos(': ', binding.filters[rule_index]);

                if separator_pos > 0 then
                begin
                    ini_file.WriteString(binding_section + '_filter_' +
                        IntToStr(rule_index), 'kind', Copy(binding.filters[
                        rule_index], 1, separator_pos - 1));
                    ini_file.WriteString(binding_section + '_filter_' +
                        IntToStr(rule_index), 'pattern', Copy(binding.filters[
                        rule_index], separator_pos + 2, MaxInt));
                end;
            end;
        end;

        ini_file.GetStrings(lines);
        content := RawByteString(lines.Text);
    finally
        lines.Free;
        ini_file.Free;
    end;

    nc_write_string_file_atomic(f_config_path, config_dir, content);
end;

procedure Tnc_client_config.establish_binding(instance_id : string;
    account_id : string; username : string; server_url : string;
    ca_file : string; proxy_url : string; credential_id : string;
    binding_id : string; device_id : string; local_root : string;
    remote_root : string; filters : TStrings;
    certificate_pin_sha256 : string);
var
    binding : Tnc_sync_binding;
begin
    instance_id := LowerCase(Trim(instance_id));
    account_id := LowerCase(Trim(account_id));
    credential_id := LowerCase(Trim(credential_id));
    binding_id := LowerCase(Trim(binding_id));
    device_id := LowerCase(Trim(device_id));
    nc_require_config_identifier(instance_id, 'instance_id');
    nc_require_config_identifier(account_id, 'account_id');
    nc_require_config_identifier(credential_id, 'credential_id');
    nc_require_config_identifier(binding_id, 'binding_id');
    nc_require_config_identifier(device_id, 'device_id');
    username := Trim(username);
    server_url := Trim(server_url);
    local_root := Trim(local_root);
    certificate_pin_sha256 := LowerCase(Trim(
        certificate_pin_sha256));

    if (certificate_pin_sha256 <> '') and
        (not nc_is_sha256_hex(certificate_pin_sha256)) then
    begin
        raise Exception.Create(
            'Certificate pin must be a SHA-256 value.');
    end;

    if (username = '') or (server_url = '') or (local_root = '') then
    begin
        raise Exception.Create('Binding identity and local root are required.');
    end;

    local_root := ExpandFileName(local_root);

    if has_binding then
    begin
        raise Exception.Create('The client already has an active binding.');
    end;

    FreeAndNil(f_account);
    TObjectList(f_bindings).Clear;
    f_account := Tnc_client_account.Create;
    f_account.account_id := account_id;
    f_account.instance_id := instance_id;
    f_account.username := username;
    f_account.server_url := server_url;
    f_account.ca_file := Trim(ca_file);
    f_account.certificate_pin_sha256 := certificate_pin_sha256;
    f_account.proxy_url := Trim(proxy_url);
    f_account.credential_id := credential_id;
    f_account.device_id := device_id;
    f_account.device_name := nc_normalize_client_device_name(
        f_last_device_name);
    binding := Tnc_sync_binding.Create;
    binding.binding_id := binding_id;
    binding.account_id := account_id;
    binding.local_root := local_root;
    binding.remote_root := Trim(remote_root);

    if Assigned(filters) then
    begin
        binding.filters.Assign(filters);
    end;

    TObjectList(f_bindings).Add(binding);
    f_last_server_url := server_url;
    f_last_username := username;
    f_last_ca_file := Trim(ca_file);
    f_last_proxy_url := Trim(proxy_url);
    f_legacy_sync_folder := local_root;
    f_legacy_filters.Clear;
    f_legacy_remember_password := false;
end;

procedure Tnc_client_config.clear_binding;
begin
    if Assigned(f_account) then
    begin
        f_last_server_url := f_account.server_url;
        f_last_username := f_account.username;
        f_last_ca_file := f_account.ca_file;
        f_last_proxy_url := f_account.proxy_url;

        if Trim(f_account.device_name) <> '' then
        begin
            f_last_device_name := f_account.device_name;
        end;
    end;

    if has_binding then
    begin
        f_legacy_sync_folder := get_active_binding.local_root;
    end;

    FreeAndNil(f_account);
    TObjectList(f_bindings).Clear;
    f_legacy_filters.Clear;
    f_legacy_remember_password := false;
end;

procedure nc_remove_client_startup_entry;
{$IFDEF WINDOWS}
var
    registry : TRegistry;
begin
    registry := TRegistry.Create;
    try
        registry.RootKey := HKEY_CURRENT_USER;

        if registry.OpenKeyReadOnly(
            'Software\Microsoft\Windows\CurrentVersion\Run') and
            registry.ValueExists('Lazync') then
        begin
            registry.CloseKey;

            if not registry.OpenKey(
                'Software\Microsoft\Windows\CurrentVersion\Run', false) then
            begin
                raise Exception.Create(
                    'Unable to open the Windows startup registry key.');
            end;

            registry.DeleteValue('Lazync');
        end;
    finally
        registry.Free;
    end;
end;
{$ELSE}
begin
end;
{$ENDIF}

procedure Tnc_client_config.apply_startup_setting;
{$IFDEF WINDOWS}
var
    command_line : string;
    default_config_path : string;
    registry : TRegistry;
begin
    if not f_start_with_windows then
    begin
        nc_remove_client_startup_entry;
        exit;
    end;

    registry := TRegistry.Create;
    try
        registry.RootKey := HKEY_CURRENT_USER;

        if not registry.OpenKey(
            'Software\Microsoft\Windows\CurrentVersion\Run', true) then
        begin
            raise Exception.Create(
                'Unable to open the Windows startup registry key.');
        end;

        command_line := '"' + ExpandFileName(ParamStr(0)) +
            '" --minimized';
        default_config_path := IncludeTrailingPathDelimiter(
            GetAppConfigDir(false)) + 'lazync-client.ini';

        if not SameFileName(f_config_path, default_config_path) then
        begin
            command_line := command_line + ' --config "' +
                f_config_path + '"';
        end;

        registry.WriteString('Lazync', command_line);
    finally
        registry.Free;
    end;
end;
{$ELSE}
begin
end;
{$ENDIF}

end.
