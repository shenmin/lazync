library lazync_overlay;

{$mode objfpc}{$H+}
{$codepage utf8}

uses
    nc_overlay_handler;

exports
    nc_dll_get_class_object name 'DllGetClassObject',
    nc_dll_can_unload_now name 'DllCanUnloadNow',
    nc_dll_register_server name 'DllRegisterServer',
    nc_dll_unregister_server name 'DllUnregisterServer';

{$IFDEF NC_RELEASE_BUILD}
{$I lazync_overlay_version_resource.inc}
{$ENDIF}

begin
    { Explorer calls the overlay handlers from threads the FPC RTL did not
      create, so BeginThread never enables locked reference counting. }
    IsMultiThread := true;
end.
