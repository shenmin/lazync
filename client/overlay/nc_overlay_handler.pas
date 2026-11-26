unit nc_overlay_handler;

{$mode objfpc}{$H+}
{$codepage utf8}

interface

uses
    ActiveX,
    Classes,
    SysUtils,
    Windows;

const
    nc_overlay_synced_class_id : TGUID =
        '{6A7F5A2B-07D7-4B3D-9D0D-9D9A4C9B3E11}';
    nc_overlay_uploading_class_id : TGUID =
        '{A87E320D-74C8-42EE-98F4-0B2EDC0E7602}';
    nc_overlay_error_class_id : TGUID =
        '{F2A59C65-C4E7-45A9-A884-4785917E60F3}';

function nc_dll_get_class_object(const class_id : TGUID;
    const interface_id : TGUID; out object_value) : HResult; stdcall;
function nc_dll_can_unload_now : HResult; stdcall;
function nc_dll_register_server : HResult; stdcall;
function nc_dll_unregister_server : HResult; stdcall;

implementation

uses
    Registry,
    nc_shell_status;

const
    nc_class_not_available = HResult($80040111);
    nc_icon_file_flag = $00000001;
    nc_icon_index_flag = $00000002;
    nc_no_aggregation = HResult($80040110);
    nc_self_registration_failed = HResult($80040151);
type
    Tnc_overlay_kind = (
        nc_overlay_synced,
        nc_overlay_uploading,
        nc_overlay_error
    );

    Inc_shell_icon_overlay_identifier = interface(IUnknown)
        ['{0C6C4200-C589-11D0-999A-00C04FD655E1}']
        function IsMemberOf(file_path : PWideChar;
            attributes : DWord) : HResult; stdcall;
        function GetOverlayInfo(icon_file : PWideChar; icon_file_length : Integer;
            icon_index : PInteger; flags : PDWord) : HResult; stdcall;
        function GetPriority(priority : PInteger) : HResult; stdcall;
    end;

    Tnc_overlay_handler = class(TInterfacedObject,
        Inc_shell_icon_overlay_identifier)
    private
        f_kind : Tnc_overlay_kind;
        f_reader : Tnc_shell_status_reader;
        function icon_file_name : UnicodeString;
        function matching_status : Tnc_shell_file_status;
    public
        constructor create(kind : Tnc_overlay_kind);
        destructor destroy; override;
        function IsMemberOf(file_path : PWideChar;
            attributes : DWord) : HResult; stdcall;
        function GetOverlayInfo(icon_file : PWideChar; icon_file_length : Integer;
            icon_index : PInteger; flags : PDWord) : HResult; stdcall;
        function GetPriority(priority : PInteger) : HResult; stdcall;
    end;

    Tnc_overlay_class_factory = class(TInterfacedObject, IClassFactory)
    private
        f_kind : Tnc_overlay_kind;
    public
        constructor create(kind : Tnc_overlay_kind);
        destructor destroy; override;
        function CreateInstance(const outer : IUnknown; const interface_id : TGUID;
            out object_value) : HResult; stdcall;
        function LockServer(lock_server : LongBool) : HResult; stdcall;
    end;

var
    nc_overlay_lock_count : LongInt = 0;
    nc_overlay_object_count : LongInt = 0;

function nc_module_path : UnicodeString;
var
    buffer : array[0..32767] of WideChar;
    module_length : DWord;
begin
    module_length := GetModuleFileNameW(HInstance, @buffer[0], Length(buffer));

    if (module_length = 0) or (module_length >= Length(buffer)) then
    begin
        raise Exception.Create('Unable to locate the Lazync overlay module.');
    end;

    SetString(result, PWideChar(@buffer[0]), module_length);
end;

function nc_module_directory : UnicodeString;
begin
    result := ExtractFileDir(nc_module_path);
end;

function nc_class_kind(const class_id : TGUID;
    out kind : Tnc_overlay_kind) : Boolean;
begin
    result := true;

    if IsEqualGUID(class_id, nc_overlay_synced_class_id) then
    begin
        kind := nc_overlay_synced;
    end
    else if IsEqualGUID(class_id, nc_overlay_uploading_class_id) then
    begin
        kind := nc_overlay_uploading;
    end
    else if IsEqualGUID(class_id, nc_overlay_error_class_id) then
    begin
        kind := nc_overlay_error;
    end
    else
    begin
        result := false;
    end;
end;

constructor Tnc_overlay_handler.create(kind : Tnc_overlay_kind);
begin
    inherited Create;
    InterlockedIncrement(nc_overlay_object_count);
    f_kind := kind;
    f_reader := Tnc_shell_status_reader.create;
end;

destructor Tnc_overlay_handler.destroy;
begin
    f_reader.Free;
    InterlockedDecrement(nc_overlay_object_count);
    inherited Destroy;
end;

function Tnc_overlay_handler.icon_file_name : UnicodeString;
begin
    case f_kind of
        nc_overlay_synced:
        begin
            result := 'lazync-overlay-synced.ico';
        end;
        nc_overlay_uploading:
        begin
            result := 'lazync-overlay-uploading.ico';
        end;
        else
        begin
            result := 'lazync-overlay-error.ico';
        end;
    end;
end;

function Tnc_overlay_handler.matching_status : Tnc_shell_file_status;
begin
    case f_kind of
        nc_overlay_synced:
        begin
            result := nc_shell_status_synced;
        end;
        nc_overlay_uploading:
        begin
            result := nc_shell_status_uploading;
        end;
        else
        begin
            result := nc_shell_status_error;
        end;
    end;
end;

function Tnc_overlay_handler.IsMemberOf(file_path : PWideChar;
    attributes : DWord) : HResult; stdcall;
var
    status : Tnc_shell_file_status;
begin
    result := S_FALSE;

    if not Assigned(file_path) then
    begin
        exit;
    end;

    try
        if f_reader.get_status(UnicodeString(file_path), status) and
            (status = matching_status) then
        begin
            result := S_OK;
        end;
    except
        result := S_FALSE;
    end;
end;

function Tnc_overlay_handler.GetOverlayInfo(icon_file : PWideChar;
    icon_file_length : Integer; icon_index : PInteger;
    flags : PDWord) : HResult; stdcall;
var
    source_path : UnicodeString;
begin
    result := E_INVALIDARG;

    if (not Assigned(icon_file)) or (icon_file_length < 1) or
        (not Assigned(icon_index)) or (not Assigned(flags)) then
    begin
        exit;
    end;

    try
        source_path := IncludeTrailingPathDelimiter(nc_module_directory) +
            icon_file_name;

        if (Length(source_path) >= icon_file_length) or
            (GetFileAttributesW(PWideChar(source_path)) = INVALID_FILE_ATTRIBUTES) then
        begin
            result := E_FAIL;
            exit;
        end;

        Move(PWideChar(source_path)^, icon_file^,
            (Length(source_path) + 1) * SizeOf(WideChar));
        icon_index^ := 0;
        flags^ := nc_icon_file_flag or nc_icon_index_flag;
        result := S_OK;
    except
        result := E_FAIL;
    end;
end;

function Tnc_overlay_handler.GetPriority(priority : PInteger) : HResult; stdcall;
begin
    if not Assigned(priority) then
    begin
        result := E_INVALIDARG;
        exit;
    end;

    case f_kind of
        nc_overlay_error:
        begin
            priority^ := 0;
        end;
        nc_overlay_uploading:
        begin
            priority^ := 1;
        end;
        else
        begin
            priority^ := 2;
        end;
    end;

    result := S_OK;
end;

constructor Tnc_overlay_class_factory.create(kind : Tnc_overlay_kind);
begin
    inherited Create;
    InterlockedIncrement(nc_overlay_object_count);
    f_kind := kind;
end;

destructor Tnc_overlay_class_factory.destroy;
begin
    InterlockedDecrement(nc_overlay_object_count);
    inherited Destroy;
end;

function Tnc_overlay_class_factory.CreateInstance(const outer : IUnknown;
    const interface_id : TGUID; out object_value) : HResult; stdcall;
var
    handler : Tnc_overlay_handler;
begin
    Pointer(object_value) := nil;

    if outer <> nil then
    begin
        result := nc_no_aggregation;
        exit;
    end;

    handler := Tnc_overlay_handler.create(f_kind);
    result := handler.QueryInterface(interface_id, object_value);

    if result <> S_OK then
    begin
        handler.Free;
    end;
end;

function Tnc_overlay_class_factory.LockServer(lock_server : LongBool) : HResult;
    stdcall;
var
    current_count : LongInt;
begin
    if lock_server then
    begin
        InterlockedIncrement(nc_overlay_lock_count);
    end
    else
    begin
        { Decrement only while positive, without a check-then-act race. }
        repeat
            current_count := nc_overlay_lock_count;

            if current_count <= 0 then
            begin
                break;
            end;
        until InterlockedCompareExchange(nc_overlay_lock_count,
            current_count - 1, current_count) = current_count;
    end;

    result := S_OK;
end;

procedure nc_write_class_registration(registry : TRegistry;
    class_id : TGUID; display_name : string; module_path : UnicodeString);
var
    class_text : string;
begin
    class_text := GUIDToString(class_id);

    if not registry.OpenKey('Software\Classes\CLSID\' + class_text, true) then
    begin
        raise Exception.Create('Unable to register overlay class: ' + class_text);
    end;

    registry.WriteString('', display_name);
    registry.CloseKey;

    if not registry.OpenKey('Software\Classes\CLSID\' + class_text +
        '\InprocServer32', true) then
    begin
        raise Exception.Create('Unable to register overlay module: ' + class_text);
    end;

    registry.WriteString(UnicodeString(''), module_path);
    registry.WriteString('ThreadingModel', 'Apartment');
    registry.CloseKey;

    if not registry.OpenKey(
        'Software\Microsoft\Windows\CurrentVersion\Explorer\' +
        'ShellIconOverlayIdentifiers\' + display_name, true) then
    begin
        raise Exception.Create('Unable to register overlay handler: ' +
            display_name);
    end;

    registry.WriteString('', class_text);
    registry.CloseKey;
end;

procedure nc_delete_class_registration(registry : TRegistry;
    class_id : TGUID; display_name : string);
var
    class_path : string;
begin
    registry.DeleteKey(
        'Software\Microsoft\Windows\CurrentVersion\Explorer\' +
        'ShellIconOverlayIdentifiers\' + display_name);
    class_path := 'Software\Classes\CLSID\' + GUIDToString(class_id);
    registry.DeleteKey(class_path + '\InprocServer32');
    registry.DeleteKey(class_path);
end;

procedure nc_notify_registration_change;
begin
    SHChangeNotify($08000000, $0000, nil, nil);
end;

function nc_dll_get_class_object(const class_id : TGUID;
    const interface_id : TGUID; out object_value) : HResult; stdcall;
var
    factory : Tnc_overlay_class_factory;
    kind : Tnc_overlay_kind;
begin
    Pointer(object_value) := nil;

    if not nc_class_kind(class_id, kind) then
    begin
        result := nc_class_not_available;
        exit;
    end;

    factory := Tnc_overlay_class_factory.create(kind);
    result := factory.QueryInterface(interface_id, object_value);

    if result <> S_OK then
    begin
        factory.Free;
    end;
end;

function nc_dll_can_unload_now : HResult; stdcall;
begin
    if (nc_overlay_object_count = 0) and (nc_overlay_lock_count = 0) then
    begin
        result := S_OK;
    end
    else
    begin
        result := S_FALSE;
    end;
end;

function nc_dll_register_server : HResult; stdcall;
var
    module_path : UnicodeString;
    registry : TRegistry;
begin
    registry := nil;
    try
        module_path := nc_module_path;
        registry := TRegistry.Create(KEY_READ or KEY_WRITE or KEY_WOW64_64KEY);
        registry.RootKey := HKEY_LOCAL_MACHINE;
        nc_write_class_registration(registry, nc_overlay_synced_class_id,
            'Lazync Synced', module_path);
        nc_write_class_registration(registry, nc_overlay_uploading_class_id,
            'Lazync Uploading', module_path);
        nc_write_class_registration(registry, nc_overlay_error_class_id,
            'Lazync Error', module_path);
        nc_notify_registration_change;
        result := S_OK;
    except
        if Assigned(registry) then
        begin
            try
                registry.CloseKey;
                nc_delete_class_registration(registry,
                    nc_overlay_synced_class_id, 'Lazync Synced');
                nc_delete_class_registration(registry,
                    nc_overlay_uploading_class_id, 'Lazync Uploading');
                nc_delete_class_registration(registry,
                    nc_overlay_error_class_id, 'Lazync Error');
            except
            end;
        end;

        result := nc_self_registration_failed;
    end;
    registry.Free;
end;

function nc_dll_unregister_server : HResult; stdcall;
var
    registry : TRegistry;
begin
    registry := nil;
    try
        registry := TRegistry.Create(KEY_READ or KEY_WRITE or KEY_WOW64_64KEY);
        registry.RootKey := HKEY_LOCAL_MACHINE;
        nc_delete_class_registration(registry, nc_overlay_synced_class_id,
            'Lazync Synced');
        nc_delete_class_registration(registry, nc_overlay_uploading_class_id,
            'Lazync Uploading');
        nc_delete_class_registration(registry, nc_overlay_error_class_id,
            'Lazync Error');
        nc_notify_registration_change;
        result := S_OK;
    except
        result := nc_self_registration_failed;
    end;
    registry.Free;
end;

end.
