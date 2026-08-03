unit nc_single_instance;

{$mode objfpc}{$H+}

interface

function nc_claim_client_instance : Boolean;
function nc_client_activation_requested : Boolean;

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
    nc_client_activation_event_name = 'Local\LazyncClient-v1-Activate';
    nc_client_mutex_name = 'Local\LazyncClient-v1-Mutex';

var
    nc_activation_event : THandle = 0;
    nc_instance_mutex : THandle = 0;
{$ENDIF}

function nc_claim_client_instance : Boolean;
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

    nc_instance_mutex := CreateMutexW(nil, false,
        PWideChar(WideString(nc_client_mutex_name)));

    if nc_instance_mutex = 0 then
    begin
        raise Exception.Create('Unable to create the Lazync instance lock: ' +
            SysErrorMessage(GetLastError) + '.');
    end;

    mutex_error := GetLastError;
    nc_activation_event := CreateEventW(nil, false, false,
        PWideChar(WideString(nc_client_activation_event_name)));

    if nc_activation_event = 0 then
    begin
        CloseHandle(nc_instance_mutex);
        nc_instance_mutex := 0;
        raise Exception.Create('Unable to create the Lazync activation event: ' +
            SysErrorMessage(GetLastError) + '.');
    end;

    result := mutex_error <> nc_already_exists_error;

    if (not result) and (not SetEvent(nc_activation_event)) then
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

{$IFDEF WINDOWS}
procedure nc_release_client_instance;
begin
    if nc_activation_event <> 0 then
    begin
        CloseHandle(nc_activation_event);
        nc_activation_event := 0;
    end;

    if nc_instance_mutex <> 0 then
    begin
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
