unit nc_windows_restart;

{$mode objfpc}{$H+}

interface

procedure nc_register_client_restart(config_path : string);

implementation

uses
    SysUtils
    {$IFDEF WINDOWS}
    , Windows
    {$ENDIF}
    ;

{$IFDEF WINDOWS}
const
    nc_restart_no_crash = $1;
    nc_restart_no_hang = $2;

function nc_register_application_restart(command_line : PWideChar;
    flags : DWord) : HResult; stdcall;
    external 'kernel32.dll' name 'RegisterApplicationRestart';
{$ENDIF}

procedure nc_register_client_restart(config_path : string);
{$IFDEF WINDOWS}
var
    command_line : UnicodeString;
{$ENDIF}
begin
    {$IFDEF WINDOWS}
    command_line := '--minimized';

    if Trim(config_path) <> '' then
    begin
        command_line := command_line + ' --config "' +
            UTF8Decode(ExpandFileName(config_path)) + '"';
    end;

    nc_register_application_restart(PWideChar(command_line),
        nc_restart_no_crash or nc_restart_no_hang);
    {$ENDIF}
end;

end.
