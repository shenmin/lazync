program lazync_client;

{$mode objfpc}{$H+}
{$codepage utf8}

uses
    SysUtils,
    Interfaces,
    Forms,
    Dialogs,
    nc_single_instance,
    nc_main_form;

procedure nc_read_arguments(out config_path : string;
    out start_minimized : Boolean);
var
    argument : string;
    config_seen : Boolean;
    index : Integer;
    minimized_seen : Boolean;
begin
    config_path := '';
    start_minimized := false;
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
        else
        begin
            raise Exception.Create('Unknown argument: ' + argument);
        end;
    end;
end;

{$R *.res}

var
    start_minimized : Boolean;

begin
    SetMultiByteConversionCodePage(CP_UTF8);
    SetMultiByteRTLFileSystemCodePage(CP_UTF8);
    RequireDerivedFormResource := false;
    Application.Scaled := true;
    Application.Initialize;

    try
        nc_read_arguments(nc_client_config_path, start_minimized);

        if not nc_claim_client_instance then
        begin
            halt(0);
        end;
    except
        on err : Exception do
        begin
            MessageDlg('Lazync', err.Message, mtError, [mbOK], 0);
            halt(2);
        end;
    end;

    Application.ShowMainForm := not start_minimized;
    Application.CreateForm(Tnc_main_form, nc_client_main_form);
    Application.Run;
end.
