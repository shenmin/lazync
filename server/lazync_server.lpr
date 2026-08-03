program lazync_server;

{$mode objfpc}{$H+}
{$codepage utf8}

uses
    {$IFDEF UNIX}
    cthreads,
    BaseUnix,
    {$ENDIF}
    SysUtils,
    opensslsockets,
    nc_server_app,
    nc_server_config,
    nc_version;

{$IFDEF UNIX}
procedure nc_configure_unix_signals;
var
    signal_action : SigActionRec;
begin
    FillChar(signal_action, SizeOf(signal_action), 0);
    signal_action.sa_handler := SigActionHandler(SIG_IGN);
    fpSigEmptySet(signal_action.sa_mask);

    if fpSigAction(SIGPIPE, @signal_action, nil) <> 0 then
    begin
        raise EOSError.CreateFmt('Could not ignore SIGPIPE: %s', [
            SysErrorMessage(fpgeterrno)]);
    end;
end;
{$ENDIF}

function nc_arg_value(name : string; default_value : string) : string;
var
    index : Integer;
begin
    result := default_value;

    for index := 1 to ParamCount - 1 do
    begin
        if (ParamStr(index) = name) then
        begin
            result := ParamStr(index + 1);
            exit;
        end;
    end;
end;

function nc_has_arg(name : string) : Boolean;
var
    index : Integer;
begin
    result := false;

    for index := 1 to ParamCount do
    begin
        if (ParamStr(index) = name) then
        begin
            result := true;
            exit;
        end;
    end;
end;

procedure nc_print_usage;
begin
    WriteLn('Lazync server');
    WriteLn('Usage: lazync_server [--config path] [--check-config]');
    WriteLn('                     [--write-example-config path] [--version]');
end;

procedure nc_validate_arguments;
var
    argument : string;
    index : Integer;
begin
    index := 1;

    while (index <= ParamCount) do
    begin
        argument := ParamStr(index);

        if (argument = '--config') or (argument = '--write-example-config') then
        begin
            if (index = ParamCount) or
                (Copy(ParamStr(index + 1), 1, 2) = '--') then
            begin
                raise Exception.Create('Missing value for argument: ' + argument);
            end;

            Inc(index, 2);
        end
        else if (argument = '--check-config') or (argument = '--version') or
            (argument = '--help') or (argument = '-h') then
        begin
            Inc(index);
        end
        else
        begin
            raise Exception.Create('Unknown argument: ' + argument);
        end;
    end;
end;

var
    app : Tnc_server_app;
    config_path : string;
    config_check : Tnc_server_config;
    example_config_path : string;
begin
    SetMultiByteConversionCodePage(CP_UTF8);
    SetMultiByteRTLFileSystemCodePage(CP_UTF8);
    {$IFDEF UNIX}
    nc_configure_unix_signals;
    {$ENDIF}
    app := nil;
    try
        try
            nc_validate_arguments;

            if nc_has_arg('--help') or nc_has_arg('-h') then
            begin
                nc_print_usage;
                exit;
            end;

            if nc_has_arg('--version') then
            begin
                WriteLn(nc_version_text);
                exit;
            end;

            example_config_path := nc_arg_value('--write-example-config', '');

            if (example_config_path <> '') then
            begin
                if nc_has_arg('--check-config') then
                begin
                    raise Exception.Create(
                        '--write-example-config cannot be combined with --check-config.');
                end;

                app := Tnc_server_app.create;
                app.write_example_config(example_config_path);
                WriteLn('Example config written to ', example_config_path);
                exit;
            end;

            config_path := nc_arg_value('--config', 'lazync-server.ini');

            if nc_has_arg('--check-config') then
            begin
                config_check := Tnc_server_config.create;
                try
                    config_check.load_from_file(config_path);
                    WriteLn('Configuration is valid.');
                finally
                    config_check.Free;
                end;

                exit;
            end;

            app := Tnc_server_app.create;
            app.start(config_path);
        except
            on err : Exception do
            begin
                WriteLn(StdErr, 'Lazync server failed: ', err.Message);
                ExitCode := 1;
            end;
        end;
    finally
        app.Free;
    end;
end.
