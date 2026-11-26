program lazync_client;

{$mode objfpc}{$H+}
{$codepage utf8}

uses
    {$IFDEF WINDOWS}
    Windows,
    {$ENDIF}
    SysUtils,
    Interfaces,
    Forms,
    Dialogs,
    nc_client_maintenance,
    nc_single_instance,
    nc_windows_restart,
    nc_main_form;

type
    Tnc_client_command = (
        nc_client_run,
        nc_client_shutdown,
        nc_client_prepare_uninstall
    );

{ The GUI build shows text written to StdErr in a message box, which would
  block Setup while it waits for a maintenance command. Write the reason
  only to a redirected standard error handle; Setup acts on the exit code. }
procedure nc_report_maintenance_error(message_text : string);
{$IFDEF WINDOWS}
var
    error_handle : THandle;
    error_text : UTF8String;
{$ENDIF}
begin
    {$IFDEF WINDOWS}
    error_handle := GetStdHandle(STD_ERROR_HANDLE);

    if (error_handle = 0) or (error_handle = INVALID_HANDLE_VALUE) then
    begin
        exit;
    end;

    error_text := UTF8String('Lazync client maintenance failed: ' +
        message_text + LineEnding);
    FileWrite(error_handle, PAnsiChar(error_text)^, Length(error_text));
    {$ELSE}
    WriteLn(StdErr, 'Lazync client maintenance failed: ', message_text);
    {$ENDIF}
end;

procedure nc_read_arguments(out config_path : string;
    out start_minimized : Boolean; out command : Tnc_client_command);
var
    argument : string;
    config_seen : Boolean;
    index : Integer;
    minimized_seen : Boolean;
begin
    config_path := '';
    start_minimized := false;
    command := nc_client_run;
    config_seen := false;
    minimized_seen := false;
    index := 1;

    while (index <= ParamCount) do
    begin
        argument := ParamStr(index);

        if (argument = '--config') then
        begin
            if config_seen then
            begin
                raise Exception.Create('The --config option may only be specified once.');
            end;

            if (index = ParamCount) or
                (Copy(ParamStr(index + 1), 1, 2) = '--') then
            begin
                raise Exception.Create('Missing value for argument: --config');
            end;

            config_path := ParamStr(index + 1);
            config_seen := true;
            Inc(index, 2);
        end
        else if (argument = '--minimized') then
        begin
            if minimized_seen then
            begin
                raise Exception.Create(
                    'The --minimized option may only be specified once.');
            end;

            start_minimized := true;
            minimized_seen := true;
            Inc(index);
        end
        else if (argument = '--shutdown') or
            (argument = '--prepare-uninstall') then
        begin
            if command <> nc_client_run then
            begin
                raise Exception.Create(
                    'Only one client maintenance command may be specified.');
            end;

            if argument = '--shutdown' then
            begin
                command := nc_client_shutdown;
            end
            else
            begin
                command := nc_client_prepare_uninstall;
            end;

            Inc(index);
        end
        else
        begin
            raise Exception.Create('Unknown argument: ' + argument);
        end;
    end;

    if (command <> nc_client_run) and start_minimized then
    begin
        raise Exception.Create(
            '--minimized cannot be combined with a maintenance command.');
    end;
end;

{$R *.res}
{$IFDEF NC_RELEASE_BUILD}
{$I lazync_client_version_resource.inc}
{$ENDIF}

var
    client_command : Tnc_client_command;
    start_minimized : Boolean;

begin
    SetMultiByteConversionCodePage(CP_UTF8);
    SetMultiByteRTLFileSystemCodePage(CP_UTF8);
    RequireDerivedFormResource := false;
    Application.Scaled := true;
    Application.Initialize;
    client_command := nc_client_run;

    try
        nc_read_arguments(nc_client_config_path, start_minimized,
            client_command);

        if client_command = nc_client_shutdown then
        begin
            if nc_request_client_shutdown then
            begin
                halt(0);
            end;

            halt(3);
        end;

        if client_command = nc_client_prepare_uninstall then
        begin
            if not nc_request_client_shutdown then
            begin
                halt(3);
            end;

            nc_prepare_client_uninstall(nc_client_config_path);
            halt(0);
        end;

        if not nc_claim_client_instance(not start_minimized) then
        begin
            halt(0);
        end;

        nc_register_client_restart(nc_client_config_path);
    except
        on err : Exception do
        begin
            if client_command = nc_client_run then
            begin
                MessageDlg('Lazync', err.Message, mtError, [mbOK], 0);
            end
            else
            begin
                nc_report_maintenance_error(err.Message);
            end;

            halt(2);
        end;
    end;

    Application.ShowMainForm := not start_minimized;
    Application.CreateForm(Tnc_main_form, nc_client_main_form);
    Application.Run;
end.
