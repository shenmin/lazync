unit nc_client_maintenance;

{$mode objfpc}{$H+}

interface

procedure nc_prepare_client_uninstall(config_path : string);

implementation

uses
    SysUtils,
    nc_client_config,
    nc_managed_folder;

procedure nc_prepare_client_uninstall(config_path : string);
var
    config : Tnc_client_config;
begin
    nc_remove_client_startup_entry;
    config := Tnc_client_config.create(config_path);
    try
        if not FileExists(config.config_path) then
        begin
            exit;
        end;

        config.load;

        if config.has_binding and
            DirectoryExists(config.active_binding.local_root) then
        begin
            nc_remove_managed_folder_icon(
                config.active_binding.local_root);
        end;

        if config.start_with_windows then
        begin
            config.start_with_windows := false;
            config.save;
        end;
    finally
        config.Free;
    end;
end;

end.
