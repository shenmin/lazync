unit nc_managed_folder;

{$mode objfpc}{$H+}

interface

procedure nc_prepare_managed_folder(folder_path : string);
procedure nc_validate_managed_folder_candidate(folder_path : string;
    instance_id : string; account_id : string; allow_legacy : Boolean;
    out existing_binding_id : string; out legacy_marker : Boolean;
    out existing_active : Boolean);
procedure nc_bind_managed_folder(folder_path : string; instance_id : string;
    account_id : string; binding_id : string);
procedure nc_unbind_managed_folder(folder_path : string; instance_id : string;
    account_id : string; binding_id : string);
procedure nc_require_managed_binding(folder_path : string;
    instance_id : string; account_id : string; binding_id : string);
procedure nc_verify_managed_binding(folder_path : string;
    instance_id : string; account_id : string; binding_id : string);
procedure nc_remove_managed_folder_icon(folder_path : string);

implementation

uses
    Classes,
    SysUtils,
    nc_errors,
    nc_file_ops,
    nc_hash,
    nc_version
    {$IFDEF WINDOWS}
    , Windows,
    ShlObj
    {$ENDIF}
    ;

const
    nc_desktop_ini_max_bytes = 16384;
    nc_desktop_ini_name = 'desktop.ini';
    nc_folder_icon_hash_length = 16;
    nc_folder_icon_legacy_name = 'lazync-folder.ico';
    nc_folder_icon_max_bytes = 1048576;
    nc_folder_icon_prefix = 'lazync-folder-';
    nc_folder_icon_source_name = 'lazync-folder.ico';
    nc_folder_icon_suffix = '.ico';
    nc_max_marker_bytes = 4096;

type
    Tnc_managed_marker = record
        format_version : Integer;
        instance_id : string;
        account_id : string;
        binding_id : string;
        active : Boolean;
    end;

function nc_marker_directory(folder_path : string) : string; forward;

{$IFDEF WINDOWS}

function nc_sh_get_set_folder_custom_settings(
    folder_settings : ShlObj.PSHFOLDERCUSTOMSETTINGSW;
    folder_path : LPCWSTR; read_write : DWord) : HResult; stdcall;
    external 'shell32.dll' name 'SHGetSetFolderCustomSettings';

function nc_read_limited_file(file_path : string;
    max_bytes : Int64) : RawByteString;
var
    file_stream : TFileStream;
begin
    nc_assert_path_has_no_links(file_path);
    file_stream := TFileStream.Create(file_path,
        fmOpenRead or fmShareDenyWrite);
    try
        if (file_stream.Size < 1) or (file_stream.Size > max_bytes) then
        begin
            raise Exception.Create('Managed folder artwork is invalid.');
        end;

        SetLength(result, file_stream.Size);
        file_stream.ReadBuffer(Pointer(result)^, file_stream.Size);
    finally
        file_stream.Free;
    end;
end;

function nc_desktop_ini_content(icon_file_name : string;
    icon_path : string) : RawByteString;
var
    content : UnicodeString;
begin
    content := '[.ShellClassInfo]' + #13#10 +
        'ConfirmFileOp=0' + #13#10 +
        'IconResource=' + UTF8Decode(icon_path) + ',0' + #13#10 +
        'IconFile=.lazync-client\' + UTF8Decode(icon_file_name) + #13#10 +
        'IconIndex=0' + #13#10 +
        'InfoTip=Lazync managed folder' + #13#10 +
        'LazyncManagedFolder=1' + #13#10;
    SetLength(result, 2 + Length(content) * SizeOf(WideChar));
    result[1] := #$ff;
    result[2] := #$fe;

    if Length(content) > 0 then
    begin
        Move(content[1], result[3], Length(content) * SizeOf(WideChar));
    end;
end;

procedure nc_set_shell_folder_icon(folder_path : string; icon_path : string);
var
    folder_settings : ShlObj.SHFOLDERCUSTOMSETTINGSW;
    result_code : HResult;
    wide_folder_path : UnicodeString;
    wide_icon_path : UnicodeString;
begin
    wide_folder_path := UTF8Decode(folder_path);
    wide_icon_path := UTF8Decode(icon_path);
    FillChar(folder_settings, SizeOf(folder_settings), 0);
    folder_settings.dwSize := SizeOf(folder_settings);
    folder_settings.dwMask := ShlObj.FCSM_ICONFILE;
    folder_settings.pszIconFile := PWideChar(wide_icon_path);
    folder_settings.cchIconFile := Length(wide_icon_path) + 1;
    folder_settings.iIconIndex := 0;
    result_code := nc_sh_get_set_folder_custom_settings(@folder_settings,
        PWideChar(wide_folder_path), ShlObj.FCS_FORCEWRITE);

    if result_code < 0 then
    begin
        raise Exception.CreateFmt(
            'Unable to register the managed folder icon (0x%.8x).',
            [DWord(result_code)]);
    end;
end;

function nc_read_desktop_ini_lower(file_path : string) : string;
var
    content : RawByteString;
    unicode_text : UnicodeString;
begin
    content := nc_read_limited_file(file_path, nc_desktop_ini_max_bytes);

    if (Length(content) >= 2) and (content[1] = #$ff) and
        (content[2] = #$fe) and (((Length(content) - 2) mod 2) = 0) then
    begin
        SetLength(unicode_text, (Length(content) - 2) div 2);

        if Length(unicode_text) > 0 then
        begin
            Move(content[3], unicode_text[1],
                Length(unicode_text) * SizeOf(WideChar));
        end;

        result := LowerCase(UTF8Encode(unicode_text));
    end
    else
    begin
        result := LowerCase(string(content));
    end;
end;

function nc_desktop_ini_owned(file_path : string) : Boolean;
var
    text : string;
begin
    result := false;

    if not FileExists(file_path) then
    begin
        exit;
    end;

    text := nc_read_desktop_ini_lower(file_path);
    result := (Pos('lazyncmanagedfolder=1', text) > 0) and
        (Pos('iconfile=.lazync-client\lazync-folder', text) > 0) and
        (Pos('.ico', text) > 0);
end;

function nc_desktop_ini_up_to_date(file_path : string; icon_file_name : string;
    icon_path : string) : Boolean;
var
    text : string;
begin
    result := false;

    if not FileExists(file_path) then
    begin
        exit;
    end;

    text := nc_read_desktop_ini_lower(file_path);
    result := (Pos('lazyncmanagedfolder=1', text) > 0) and
        (Pos('iconfile=.lazync-client\' + LowerCase(icon_file_name),
        text) > 0) and
        (Pos('iconresource=' + LowerCase(icon_path) + ',0', text) > 0);
end;

function nc_folder_icon_file_name(icon_content : RawByteString) : string;
begin
    result := nc_folder_icon_prefix + Copy(nc_sha256_string(
        string(icon_content)), 1, nc_folder_icon_hash_length) +
        nc_folder_icon_suffix;
end;

function nc_generated_folder_icon_name(file_name : string) : Boolean;
var
    hash_start : Integer;
    index : Integer;
    lower_name : string;
begin
    lower_name := LowerCase(file_name);

    if lower_name = nc_folder_icon_legacy_name then
    begin
        result := true;
        exit;
    end;

    result := (Length(lower_name) = Length(nc_folder_icon_prefix) +
        nc_folder_icon_hash_length + Length(nc_folder_icon_suffix)) and
        (Copy(lower_name, 1, Length(nc_folder_icon_prefix)) =
        nc_folder_icon_prefix) and
        (Copy(lower_name, Length(lower_name) -
        Length(nc_folder_icon_suffix) + 1, MaxInt) = nc_folder_icon_suffix);

    if not result then
    begin
        exit;
    end;

    hash_start := Length(nc_folder_icon_prefix) + 1;

    for index := hash_start to hash_start + nc_folder_icon_hash_length - 1 do
    begin
        if not (lower_name[index] in ['0'..'9', 'a'..'f']) then
        begin
            result := false;
            exit;
        end;
    end;
end;

function nc_path_has_attributes(path : string; required_attributes : DWord;
    forbidden_attributes : DWord) : Boolean;
var
    attributes : DWord;
    wide_path : UnicodeString;
begin
    wide_path := UTF8Decode(path);
    attributes := GetFileAttributesW(PWideChar(wide_path));
    result := (attributes <> INVALID_FILE_ATTRIBUTES) and
        ((attributes and required_attributes) = required_attributes) and
        ((attributes and forbidden_attributes) = 0);
end;

procedure nc_set_path_attributes(path : string; add_attributes : DWord;
    remove_attributes : DWord);
var
    attributes : DWord;
    updated : DWord;
    wide_path : UnicodeString;
begin
    wide_path := UTF8Decode(path);
    attributes := GetFileAttributesW(PWideChar(wide_path));

    if attributes = INVALID_FILE_ATTRIBUTES then
    begin
        raise Exception.Create('Unable to read managed folder attributes.');
    end;

    updated := (attributes or add_attributes) and (not remove_attributes);

    if updated = attributes then
    begin
        exit;
    end;

    if not SetFileAttributesW(PWideChar(wide_path), updated) then
    begin
        raise Exception.Create('Unable to update managed folder attributes.');
    end;
end;

function nc_remove_generated_folder_icons(marker_dir : string;
    keep_file_name : string; out removed_any : Boolean) : Boolean;
var
    icon_path : string;
    search_rec : TSearchRec;
begin
    result := false;
    removed_any := false;

    if (not DirectoryExists(marker_dir)) or
        (FindFirst(IncludeTrailingPathDelimiter(marker_dir) +
        'lazync-folder*.ico', faAnyFile, search_rec) <> 0) then
    begin
        exit;
    end;

    try
        repeat
            if ((search_rec.Attr and faDirectory) <> 0) or
                (not nc_generated_folder_icon_name(search_rec.Name)) then
            begin
                continue;
            end;

            result := true;

            if SameText(search_rec.Name, keep_file_name) then
            begin
                continue;
            end;

            icon_path := nc_join_path(marker_dir, search_rec.Name);
            try
                nc_assert_path_has_no_links(icon_path);
                nc_set_path_attributes(icon_path, 0,
                    FILE_ATTRIBUTE_READONLY or FILE_ATTRIBUTE_HIDDEN or
                    FILE_ATTRIBUTE_SYSTEM);
                if SysUtils.DeleteFile(icon_path) then
                begin
                    removed_any := true;
                end;
            except
                // A stale cached icon is harmless and can be retried later.
            end;
        until FindNext(search_rec) <> 0;
    finally
        SysUtils.FindClose(search_rec);
    end;
end;

procedure nc_notify_folder_icon(folder_path : string);
var
    notification_flags : DWord;
    parent_path : UnicodeString;
    wide_path : UnicodeString;
begin
    wide_path := UTF8Decode(folder_path);
    parent_path := UTF8Decode(ExtractFileDir(folder_path));
    notification_flags := ShlObj.SHCNF_PATHW or ShlObj.SHCNF_FLUSH;
    Windows.SHChangeNotify(ShlObj.SHCNE_ATTRIBUTES, notification_flags,
        PWideChar(wide_path), nil);
    Windows.SHChangeNotify(ShlObj.SHCNE_UPDATEITEM, notification_flags,
        PWideChar(wide_path), nil);

    if parent_path <> '' then
    begin
        Windows.SHChangeNotify(ShlObj.SHCNE_UPDATEDIR, notification_flags,
            PWideChar(parent_path), nil);
    end;
end;

procedure nc_apply_managed_folder_icon(folder_path : string);
var
    attrs_changed : Boolean;
    desktop_changed : Boolean;
    desktop_content : RawByteString;
    desktop_path : string;
    existing_content : RawByteString;
    icon_changed : Boolean;
    icon_content : RawByteString;
    icon_file_name : string;
    icon_path : string;
    marker_dir : string;
    source_path : string;
    stale_removed : Boolean;
begin
    try
        folder_path := ExpandFileName(Trim(folder_path));
        marker_dir := nc_marker_directory(folder_path);
        desktop_path := nc_join_path(folder_path, nc_desktop_ini_name);
        source_path := nc_join_path(ExtractFileDir(ExpandFileName(ParamStr(0))),
            nc_folder_icon_source_name);
        nc_assert_path_has_no_links(folder_path);

        if FileExists(desktop_path) and
            (not nc_desktop_ini_owned(desktop_path)) then
        begin
            exit;
        end;

        if not FileExists(source_path) then
        begin
            exit;
        end;

        icon_content := nc_read_limited_file(source_path,
            nc_folder_icon_max_bytes);
        icon_file_name := nc_folder_icon_file_name(icon_content);
        icon_path := nc_join_path(marker_dir, icon_file_name);
        existing_content := '';

        if FileExists(icon_path) then
        begin
            existing_content := nc_read_limited_file(icon_path,
                nc_folder_icon_max_bytes);
        end;

        icon_changed := existing_content <> icon_content;

        if icon_changed then
        begin
            if FileExists(icon_path) then
            begin
                nc_set_path_attributes(icon_path, 0,
                    FILE_ATTRIBUTE_READONLY or FILE_ATTRIBUTE_HIDDEN or
                    FILE_ATTRIBUTE_SYSTEM);
            end;

            nc_write_string_file_atomic(icon_path, marker_dir, icon_content);
        end;

        desktop_changed := not nc_desktop_ini_up_to_date(desktop_path,
            icon_file_name, icon_path);

        if desktop_changed then
        begin
            desktop_content := nc_desktop_ini_content(icon_file_name,
                icon_path);

            if FileExists(desktop_path) then
            begin
                nc_set_path_attributes(desktop_path, 0,
                    FILE_ATTRIBUTE_READONLY or FILE_ATTRIBUTE_HIDDEN or
                    FILE_ATTRIBUTE_SYSTEM);
            end;

            nc_write_string_file_atomic(desktop_path, folder_path,
                desktop_content);
        end;

        attrs_changed := (not nc_path_has_attributes(icon_path,
            FILE_ATTRIBUTE_HIDDEN or FILE_ATTRIBUTE_SYSTEM,
            FILE_ATTRIBUTE_READONLY)) or
            (not nc_path_has_attributes(desktop_path,
            FILE_ATTRIBUTE_HIDDEN or FILE_ATTRIBUTE_SYSTEM,
            FILE_ATTRIBUTE_READONLY)) or
            (not nc_path_has_attributes(folder_path,
            FILE_ATTRIBUTE_READONLY, 0));
        nc_remove_generated_folder_icons(marker_dir, icon_file_name,
            stale_removed);

        if (not icon_changed) and (not desktop_changed) and
            (not attrs_changed) and (not stale_removed) then
        begin
            exit;
        end;

        nc_set_path_attributes(icon_path,
            FILE_ATTRIBUTE_HIDDEN or FILE_ATTRIBUTE_SYSTEM,
            FILE_ATTRIBUTE_READONLY);
        nc_set_path_attributes(desktop_path,
            FILE_ATTRIBUTE_HIDDEN or FILE_ATTRIBUTE_SYSTEM,
            FILE_ATTRIBUTE_READONLY);
        nc_set_path_attributes(folder_path, FILE_ATTRIBUTE_READONLY, 0);

        if icon_changed or desktop_changed then
        begin
            nc_set_shell_folder_icon(folder_path, icon_path);
        end;

        nc_notify_folder_icon(folder_path);
    except
        // Folder artwork is cosmetic and must never block synchronization.
    end;
end;

procedure nc_remove_managed_folder_icon(folder_path : string);
var
    desktop_owned : Boolean;
    desktop_path : string;
    had_icon : Boolean;
    marker_dir : string;
    stale_removed : Boolean;
begin
    try
        folder_path := ExpandFileName(Trim(folder_path));
        desktop_path := nc_join_path(folder_path, nc_desktop_ini_name);
        marker_dir := nc_marker_directory(folder_path);
        desktop_owned := FileExists(desktop_path) and
            nc_desktop_ini_owned(desktop_path);

        if desktop_owned then
        begin
            nc_set_path_attributes(desktop_path, 0,
                FILE_ATTRIBUTE_READONLY or FILE_ATTRIBUTE_HIDDEN or
                FILE_ATTRIBUTE_SYSTEM);
            SysUtils.DeleteFile(desktop_path);
        end;

        had_icon := nc_remove_generated_folder_icons(marker_dir, '',
            stale_removed);

        if desktop_owned then
        begin
            nc_set_path_attributes(folder_path, 0, FILE_ATTRIBUTE_READONLY);
        end;

        if desktop_owned or had_icon then
        begin
            nc_notify_folder_icon(folder_path);
        end;
    except
        // Unlinking must succeed even when Explorer has a cosmetic file open.
    end;
end;

{$ELSE}

procedure nc_apply_managed_folder_icon(folder_path : string);
begin
end;

procedure nc_remove_managed_folder_icon(folder_path : string);
begin
end;

{$ENDIF}

function nc_marker_identifier_valid(value : string) : Boolean;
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

procedure nc_require_marker_identifier(value : string; field_name : string);
begin
    if not nc_marker_identifier_valid(LowerCase(Trim(value))) then
    begin
        raise Tnc_error.create('folder_binding_invalid',
            'The managed folder ' + field_name + ' is invalid.', 409);
    end;
end;

function nc_marker_directory(folder_path : string) : string;
begin
    result := nc_join_path(folder_path, '.lazync-client');
end;

procedure nc_hide_marker_directory(folder_path : string);
{$IFDEF WINDOWS}
var
    marker_dir : string;
begin
    marker_dir := nc_marker_directory(folder_path);

    if not DirectoryExists(marker_dir) then
    begin
        exit;
    end;

    try
        nc_set_path_attributes(marker_dir, FILE_ATTRIBUTE_HIDDEN, 0);
    except
        // Directory visibility must not prevent synchronization.
    end;
end;
{$ELSE}
begin
end;
{$ENDIF}

function nc_marker_file(folder_path : string) : string;
begin
    result := nc_join_path(nc_marker_directory(folder_path), 'root.meta');
end;

function nc_read_managed_marker(marker_file : string) : Tnc_managed_marker;
var
    active_text : string;
    marker_lines : TStringList;
    marker_stream : TFileStream;
begin
    result.format_version := 0;
    result.instance_id := '';
    result.account_id := '';
    result.binding_id := '';
    result.active := false;
    nc_assert_path_has_no_links(marker_file);
    marker_stream := TFileStream.Create(marker_file,
        fmOpenRead or fmShareDenyWrite);
    marker_lines := TStringList.Create;
    try
        if (marker_stream.Size < 1) or
            (marker_stream.Size > nc_max_marker_bytes) then
        begin
            raise Tnc_error.create('folder_marker_invalid',
                'The managed folder marker is invalid.', 409);
        end;

        marker_lines.LoadFromStream(marker_stream);
        result.format_version := StrToIntDef(Trim(
            marker_lines.Values['format']), 0);

        if result.format_version = 1 then
        begin
            result.active := true;
            exit;
        end;

        if result.format_version <> 2 then
        begin
            raise Tnc_error.create('folder_marker_invalid',
                'The managed folder marker is invalid.', 409);
        end;

        result.instance_id := LowerCase(Trim(
            marker_lines.Values['instance_id']));
        result.account_id := LowerCase(Trim(
            marker_lines.Values['account_id']));
        result.binding_id := LowerCase(Trim(
            marker_lines.Values['binding_id']));
        active_text := Trim(marker_lines.Values['active']);

        if (not nc_marker_identifier_valid(result.instance_id)) or
            (not nc_marker_identifier_valid(result.account_id)) or
            (not nc_marker_identifier_valid(result.binding_id)) or
            ((active_text <> '0') and (active_text <> '1')) then
        begin
            raise Tnc_error.create('folder_marker_invalid',
                'The managed folder marker is invalid.', 409);
        end;

        result.active := active_text = '1';
    finally
        marker_lines.Free;
        marker_stream.Free;
    end;
end;

function nc_directory_has_content(folder_path : string) : Boolean;
var
    search_rec : TSearchRec;
begin
    result := false;

    if FindFirst(IncludeTrailingPathDelimiter(folder_path) + '*', faAnyFile,
        search_rec) <> 0 then
    begin
        exit;
    end;

    try
        repeat
            if (search_rec.Name <> '.') and (search_rec.Name <> '..') then
            begin
                result := true;
                exit;
            end;
        until FindNext(search_rec) <> 0;
    finally
        SysUtils.FindClose(search_rec);
    end;
end;

procedure nc_write_managed_marker(folder_path : string; instance_id : string;
    account_id : string; binding_id : string; active : Boolean);
var
    content : RawByteString;
    marker_dir : string;
begin
    instance_id := LowerCase(Trim(instance_id));
    account_id := LowerCase(Trim(account_id));
    binding_id := LowerCase(Trim(binding_id));
    nc_require_marker_identifier(instance_id, 'server identity');
    nc_require_marker_identifier(account_id, 'account identity');
    nc_require_marker_identifier(binding_id, 'binding identity');
    marker_dir := nc_marker_directory(folder_path);
    nc_ensure_directory(marker_dir);
    nc_hide_marker_directory(folder_path);
    content := RawByteString('format=2' + LineEnding + 'instance_id=' +
        instance_id + LineEnding + 'account_id=' + account_id + LineEnding +
        'binding_id=' + binding_id + LineEnding + 'active=' +
        IntToStr(Ord(active)) + LineEnding + 'client_version=' +
        nc_version_text + LineEnding);
    nc_write_string_file_atomic(nc_marker_file(folder_path), marker_dir,
        content);
end;

procedure nc_prepare_managed_folder(folder_path : string);
var
    marker_dir : string;
    marker_file : string;
    marker : Tnc_managed_marker;
begin
    folder_path := Trim(folder_path);

    if folder_path = '' then
    begin
        raise Tnc_error.create('folder_required',
            'Managed folder is required.', 400);
    end;

    folder_path := ExpandFileName(folder_path);
    nc_assert_path_has_no_links(folder_path);

    if not DirectoryExists(folder_path) then
    begin
        nc_ensure_directory(folder_path);
    end;

    marker_dir := nc_marker_directory(folder_path);
    marker_file := nc_marker_file(folder_path);

    if FileExists(marker_file) then
    begin
        marker := nc_read_managed_marker(marker_file);

        if marker.format_version <> 1 then
        begin
            raise Tnc_error.create('folder_binding_required',
                'The selected folder requires its configured Lazync binding.',
                409);
        end;
    end
    else if nc_directory_has_content(folder_path) then
    begin
        raise Tnc_error.create('folder_not_managed',
            'The selected folder is not empty and is not managed by Lazync.',
            409);
    end;

    nc_ensure_directory(marker_dir);
    nc_hide_marker_directory(folder_path);
    nc_write_string_file_atomic(marker_file, marker_dir,
        RawByteString('format=1' + LineEnding + 'client_version=' +
        nc_version_text + LineEnding));
    nc_assert_path_has_no_links(folder_path);
end;

procedure nc_validate_managed_folder_candidate(folder_path : string;
    instance_id : string; account_id : string; allow_legacy : Boolean;
    out existing_binding_id : string; out legacy_marker : Boolean;
    out existing_active : Boolean);
var
    marker : Tnc_managed_marker;
    marker_file : string;
begin
    existing_binding_id := '';
    legacy_marker := false;
    existing_active := false;
    folder_path := Trim(folder_path);
    instance_id := LowerCase(Trim(instance_id));
    account_id := LowerCase(Trim(account_id));
    nc_require_marker_identifier(instance_id, 'server identity');
    nc_require_marker_identifier(account_id, 'account identity');

    if folder_path = '' then
    begin
        raise Tnc_error.create('folder_required',
            'Managed folder is required.', 400);
    end;

    folder_path := ExpandFileName(folder_path);
    nc_assert_path_has_no_links(folder_path);

    if not DirectoryExists(folder_path) then
    begin
        exit;
    end;

    marker_file := nc_marker_file(folder_path);

    if not FileExists(marker_file) then
    begin
        if nc_directory_has_content(folder_path) then
        begin
            raise Tnc_error.create('folder_not_managed',
                'The selected folder is not empty and is not managed by Lazync.',
                409);
        end;

        exit;
    end;

    marker := nc_read_managed_marker(marker_file);

    if marker.format_version = 1 then
    begin
        if not allow_legacy then
        begin
            raise Tnc_error.create('folder_binding_legacy',
                'The selected folder uses a legacy Lazync marker.', 409);
        end;

        legacy_marker := true;
        exit;
    end;

    if (marker.instance_id <> instance_id) or
        (marker.account_id <> account_id) then
    begin
        raise Tnc_error.create('folder_bound_elsewhere',
            'The selected folder belongs to another Lazync server or account.',
            409);
    end;

    existing_binding_id := marker.binding_id;
    existing_active := marker.active;
end;

procedure nc_bind_managed_folder(folder_path : string; instance_id : string;
    account_id : string; binding_id : string);
var
    existing_binding_id : string;
    existing_active : Boolean;
    legacy_marker : Boolean;
begin
    folder_path := ExpandFileName(Trim(folder_path));
    nc_validate_managed_folder_candidate(folder_path, instance_id, account_id,
        true, existing_binding_id, legacy_marker, existing_active);
    binding_id := LowerCase(Trim(binding_id));
    nc_require_marker_identifier(binding_id, 'binding identity');

    if (existing_binding_id <> '') and
        (existing_binding_id <> binding_id) then
    begin
        raise Tnc_error.create('folder_binding_mismatch',
            'The selected folder belongs to another Lazync binding.', 409);
    end;

    if not DirectoryExists(folder_path) then
    begin
        nc_ensure_directory(folder_path);
    end;

    nc_assert_path_has_no_links(folder_path);
    nc_write_managed_marker(folder_path, instance_id, account_id,
        binding_id, true);
    nc_apply_managed_folder_icon(folder_path);
    nc_assert_path_has_no_links(folder_path);
end;

procedure nc_unbind_managed_folder(folder_path : string; instance_id : string;
    account_id : string; binding_id : string);
var
    existing_active : Boolean;
    existing_binding_id : string;
    legacy_marker : Boolean;
begin
    folder_path := ExpandFileName(Trim(folder_path));
    binding_id := LowerCase(Trim(binding_id));
    nc_require_marker_identifier(binding_id, 'binding identity');
    nc_validate_managed_folder_candidate(folder_path, instance_id, account_id,
        false, existing_binding_id, legacy_marker, existing_active);

    if existing_binding_id = '' then
    begin
        raise Tnc_error.create('folder_binding_missing',
            'The configured Lazync folder binding is missing.', 409);
    end;

    if existing_binding_id <> binding_id then
    begin
        raise Tnc_error.create('folder_binding_mismatch',
            'The configured Lazync folder binding does not match.', 409);
    end;

    if existing_active then
    begin
        nc_write_managed_marker(folder_path, instance_id, account_id,
            binding_id, false);
    end;

    nc_hide_marker_directory(folder_path);
    nc_remove_managed_folder_icon(folder_path);
end;

procedure nc_require_managed_binding(folder_path : string;
    instance_id : string; account_id : string; binding_id : string);
var
    marker : Tnc_managed_marker;
    marker_file : string;
begin
    folder_path := ExpandFileName(Trim(folder_path));
    marker_file := nc_marker_file(folder_path);

    if not DirectoryExists(folder_path) or (not FileExists(marker_file)) then
    begin
        raise Tnc_error.create('folder_binding_missing',
            'The configured Lazync folder binding is missing.', 409);
    end;

    marker := nc_read_managed_marker(marker_file);

    if (marker.format_version <> 2) or (not marker.active) or
        (marker.instance_id <> LowerCase(Trim(instance_id))) or
        (marker.account_id <> LowerCase(Trim(account_id))) or
        (marker.binding_id <> LowerCase(Trim(binding_id))) then
    begin
        raise Tnc_error.create('folder_binding_mismatch',
            'The configured Lazync folder binding does not match.', 409);
    end;

    nc_hide_marker_directory(folder_path);
    nc_apply_managed_folder_icon(folder_path);
end;

procedure nc_verify_managed_binding(folder_path : string;
    instance_id : string; account_id : string; binding_id : string);
var
    marker : Tnc_managed_marker;
    marker_dir : string;
    marker_file : string;
begin
    folder_path := ExpandFileName(Trim(folder_path));

    if not DirectoryExists(folder_path) then
    begin
        raise Tnc_error.create('folder_binding_missing',
            'The configured Lazync folder binding is missing.', 409);
    end;

    nc_assert_path_has_no_links(folder_path);
    marker_dir := nc_marker_directory(folder_path);

    if not DirectoryExists(marker_dir) then
    begin
        raise Tnc_error.create('folder_binding_missing',
            'The configured Lazync folder binding is missing.', 409);
    end;

    nc_assert_path_has_no_links(marker_dir);

    if Trim(binding_id) = '' then
    begin
        exit;
    end;

    marker_file := nc_marker_file(folder_path);

    if not FileExists(marker_file) then
    begin
        raise Tnc_error.create('folder_binding_missing',
            'The configured Lazync folder binding is missing.', 409);
    end;

    marker := nc_read_managed_marker(marker_file);

    if (marker.format_version <> 2) or (not marker.active) or
        (marker.instance_id <> LowerCase(Trim(instance_id))) or
        (marker.account_id <> LowerCase(Trim(account_id))) or
        (marker.binding_id <> LowerCase(Trim(binding_id))) then
    begin
        raise Tnc_error.create('folder_binding_mismatch',
            'The configured Lazync folder binding does not match.', 409);
    end;
end;

end.
