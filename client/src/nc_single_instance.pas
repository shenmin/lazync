unit nc_single_instance;

{$mode objfpc}{$H+}

interface

{ Claims the single client instance. When another instance already runs,
  it is asked to show its window unless activate_existing is false (a
  minimized start, such as sign-in or restart after an update). }
function nc_claim_client_instance(activate_existing : Boolean = true) : Boolean;
function nc_client_activation_requested : Boolean;
function nc_client_shutdown_requested : Boolean;
function nc_request_client_shutdown(timeout_ms : Cardinal = 15000) : Boolean;

implementation

uses
    SysUtils
    {$IFDEF WINDOWS}
    , Windows
    {$ENDIF}
    ;

{$IFDEF WINDOWS}
const
    nc_already_exists_error = 183;
    {$IFDEF NC_TEST_INSTANCE}
    nc_client_activation_event_name = 'Local\LazyncClient-Test-v1-Activate';
    nc_client_mutex_name = 'Local\LazyncClient-Test-v1-Mutex';
    nc_client_shutdown_event_name = 'Local\LazyncClient-Test-v1-Shutdown';
    {$ELSE}
    nc_client_activation_event_name = 'Local\LazyncClient-v1-Activate';
    nc_client_mutex_name = 'Local\LazyncClient-v1-Mutex';
    nc_client_shutdown_event_name = 'Local\LazyncClient-v1-Shutdown';
    {$ENDIF}

function ConvertStringSecurityDescriptorToSecurityDescriptorW(
    descriptor : PWideChar; revision : DWord; out security_descriptor : Pointer;
    descriptor_size : PDWord) : LongBool; stdcall; external 'advapi32.dll';

const
    { Owner and SYSTEM have full access. Elevated administrators may wait
      for and signal the instance objects (SYNCHRONIZE plus query/modify
      state), so an uninstaller elevated with another administrator account
      can still ask this user's client to exit. }
    nc_instance_object_sddl = 'D:(A;;GA;;;OW)(A;;GA;;;SY)(A;;0x00100003;;;BA)';

var
    nc_instance_security : TSecurityAttributes;
    nc_instance_security_ready : Boolean = false;
    nc_activation_event : THandle = 0;
    nc_instance_mutex : THandle = 0;
    nc_instance_mutex_owned : Boolean = false;
    nc_shutdown_event : THandle = 0;
{$ENDIF}

{$IFDEF WINDOWS}
{ Security attributes for the objects this instance creates; nil (the
  default DACL) if the descriptor cannot be built. }
function nc_instance_security_attributes : PSecurityAttributes;
var
    descriptor : Pointer;
begin
    if not nc_instance_security_ready then
    begin
        descriptor := nil;

        if not ConvertStringSecurityDescriptorToSecurityDescriptorW(
            PWideChar(UnicodeString(nc_instance_object_sddl)), 1, descriptor,
            nil) then
        begin
            result := nil;
            exit;
        end;

        nc_instance_security.nLength := SizeOf(nc_instance_security);
        nc_instance_security.lpSecurityDescriptor := descriptor;
        nc_instance_security.bInheritHandle := false;
        nc_instance_security_ready := true;
    end;

    result := @nc_instance_security;
end;
{$ENDIF}

function nc_claim_client_instance(activate_existing : Boolean) : Boolean;
{$IFDEF WINDOWS}
var
    mutex_error : DWORD;
{$ENDIF}
begin
    {$IFDEF WINDOWS}
    if nc_instance_mutex <> 0 then
    begin
        result := true;
        exit;
    end;

    nc_instance_mutex := CreateMutexW(nc_instance_security_attributes, true,
        PWideChar(WideString(nc_client_mutex_name)));

    if nc_instance_mutex = 0 then
    begin
        raise Exception.Create('Unable to create the Lazync instance lock: ' +
            SysErrorMessage(GetLastError) + '.');
    end;

    mutex_error := GetLastError;
    nc_instance_mutex_owned := mutex_error <> nc_already_exists_error;
    nc_activation_event := CreateEventW(nc_instance_security_attributes,
        false, false,
        PWideChar(WideString(nc_client_activation_event_name)));

    if nc_activation_event = 0 then
    begin
        CloseHandle(nc_instance_mutex);
        nc_instance_mutex := 0;
        nc_instance_mutex_owned := false;
        raise Exception.Create('Unable to create the Lazync activation event: ' +
            SysErrorMessage(GetLastError) + '.');
    end;

    nc_shutdown_event := CreateEventW(nc_instance_security_attributes,
        false, false,
        PWideChar(WideString(nc_client_shutdown_event_name)));

    if nc_shutdown_event = 0 then
    begin
        CloseHandle(nc_activation_event);
        nc_activation_event := 0;
        CloseHandle(nc_instance_mutex);
        nc_instance_mutex := 0;
        nc_instance_mutex_owned := false;
        raise Exception.Create('Unable to create the Lazync shutdown event: ' +
            SysErrorMessage(GetLastError) + '.');
    end;

    result := nc_instance_mutex_owned;

    if (not result) and activate_existing and
        (not SetEvent(nc_activation_event)) then
    begin
        raise Exception.Create('Unable to activate the running Lazync client: ' +
            SysErrorMessage(GetLastError) + '.');
    end;
    {$ELSE}
    result := true;
    {$ENDIF}
end;

function nc_client_activation_requested : Boolean;
begin
    {$IFDEF WINDOWS}
    result := (nc_activation_event <> 0) and
        (WaitForSingleObject(nc_activation_event, 0) = WAIT_OBJECT_0);
    {$ELSE}
    result := false;
    {$ENDIF}
end;

function nc_client_shutdown_requested : Boolean;
begin
    {$IFDEF WINDOWS}
    result := (nc_shutdown_event <> 0) and
        (WaitForSingleObject(nc_shutdown_event, 0) = WAIT_OBJECT_0);
    {$ELSE}
    result := false;
    {$ENDIF}
end;

function nc_request_client_shutdown(timeout_ms : Cardinal) : Boolean;
{$IFDEF WINDOWS}
var
    attempt : Integer;
    event_error : DWord;
    event_handle : THandle;
    mutex_handle : THandle;
    wait_result : DWord;
{$ENDIF}
begin
    {$IFDEF WINDOWS}
    mutex_handle := OpenMutexW(SYNCHRONIZE or MUTEX_MODIFY_STATE, false,
        PWideChar(WideString(nc_client_mutex_name)));

    if mutex_handle = 0 then
    begin
        if GetLastError = ERROR_FILE_NOT_FOUND then
        begin
            result := true;
            exit;
        end;

        raise Exception.Create('Unable to open the Lazync instance lock: ' +
            SysErrorMessage(GetLastError) + '.');
    end;

    try
        event_handle := 0;

        for attempt := 1 to 20 do
        begin
            event_handle := OpenEventW(EVENT_MODIFY_STATE, false,
                PWideChar(WideString(nc_client_shutdown_event_name)));

            if event_handle <> 0 then
            begin
                break;
            end;

            event_error := GetLastError;

            if event_error <> ERROR_FILE_NOT_FOUND then
            begin
                raise Exception.Create(
                    'Unable to open the Lazync shutdown event: ' +
                    SysErrorMessage(event_error) + '.');
            end;

            wait_result := WaitForSingleObject(mutex_handle, 10);

            if (wait_result = WAIT_OBJECT_0) or
                (wait_result = WAIT_ABANDONED) then
            begin
                ReleaseMutex(mutex_handle);
                result := true;
                exit;
            end;

            if wait_result <> WAIT_TIMEOUT then
            begin
                raise Exception.Create(
                    'Unable to inspect the Lazync instance lock: ' +
                    SysErrorMessage(GetLastError) + '.');
            end;
        end;

        if event_handle = 0 then
        begin
            result := false;
            exit;
        end;

        try
            if not SetEvent(event_handle) then
            begin
                raise Exception.Create('Unable to request Lazync shutdown: ' +
                    SysErrorMessage(GetLastError) + '.');
            end;
        finally
            CloseHandle(event_handle);
        end;

        wait_result := WaitForSingleObject(mutex_handle, timeout_ms);

        if (wait_result = WAIT_OBJECT_0) or
            (wait_result = WAIT_ABANDONED) then
        begin
            ReleaseMutex(mutex_handle);
            result := true;
        end
        else if wait_result = WAIT_TIMEOUT then
        begin
            result := false;
        end
        else
        begin
            raise Exception.Create('Unable to wait for Lazync shutdown: ' +
                SysErrorMessage(GetLastError) + '.');
        end;
    finally
        CloseHandle(mutex_handle);
    end;
    {$ELSE}
    result := true;
    {$ENDIF}
end;

{$IFDEF WINDOWS}
procedure nc_release_client_instance;
begin
    if nc_shutdown_event <> 0 then
    begin
        CloseHandle(nc_shutdown_event);
        nc_shutdown_event := 0;
    end;

    if nc_activation_event <> 0 then
    begin
        CloseHandle(nc_activation_event);
        nc_activation_event := 0;
    end;

    if nc_instance_mutex <> 0 then
    begin
        if nc_instance_mutex_owned then
        begin
            ReleaseMutex(nc_instance_mutex);
            nc_instance_mutex_owned := false;
        end;

        CloseHandle(nc_instance_mutex);
        nc_instance_mutex := 0;
    end;
end;
{$ENDIF}

finalization
    {$IFDEF WINDOWS}
    nc_release_client_instance;
    {$ENDIF}

end.
