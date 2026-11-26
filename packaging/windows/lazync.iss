#ifndef AppVersion
  #error AppVersion must be defined by the package script
#endif
#ifndef AppNumericVersion
  #error AppNumericVersion must be defined by the package script
#endif
#ifndef StageDir
  #error StageDir must be defined by the package script
#endif
#ifndef RepositoryRoot
  #error RepositoryRoot must be defined by the package script
#endif
#ifndef InstallerOutputDir
  #error InstallerOutputDir must be defined by the package script
#endif
#ifndef ChineseLanguageFile
  #error ChineseLanguageFile must be defined by the package script
#endif

#define AppName "Lazync"
#define AppPublisher "Lazync Project"
#define AppUrl "https://www.lazync.org"
#define PowerShellPath "{sys}\WindowsPowerShell\v1.0\powershell.exe"

[Setup]
AppId={{08ED2FF7-42B9-422D-BEB4-AB4F39AF44E8}
AppName={#AppName}
AppVersion={#AppVersion}
AppVerName={#AppName} {#AppVersion}
AppPublisher={#AppPublisher}
AppPublisherURL={#AppUrl}
AppSupportURL={#AppUrl}
AppUpdatesURL={#AppUrl}
VersionInfoVersion={#AppNumericVersion}
VersionInfoCompany={#AppPublisher}
VersionInfoDescription=Lazync Windows Client Setup
VersionInfoProductName={#AppName}
DefaultDirName={autopf}\Lazync
DefaultGroupName={#AppName}
DisableProgramGroupPage=yes
LicenseFile={#RepositoryRoot}\LICENSE
SetupIconFile={#RepositoryRoot}\client\lazync_client.ico
UninstallDisplayIcon={app}\lazync_client.exe
OutputDir={#InstallerOutputDir}
OutputBaseFilename=lazync-client-{#AppVersion}-windows-x64-setup
ArchitecturesAllowed=x64
ArchitecturesInstallIn64BitMode=x64
MinVersion=10.0
PrivilegesRequired=admin
WizardStyle=modern
Compression=lzma2/max
SolidCompression=yes
CloseApplications=no
RestartApplications=no
ChangesAssociations=no
SetupLogging=yes
UsePreviousAppDir=yes
UsePreviousLanguage=yes
UsePreviousTasks=yes
#ifdef SignToolName
SignTool={#SignToolName}
SignedUninstaller=yes
#else
SignedUninstaller=no
#endif

[Languages]
Name: "english"; MessagesFile: "compiler:Default.isl"
Name: "chinesesimplified"; MessagesFile: "{#ChineseLanguageFile}"

[Tasks]
Name: "explorerintegration"; Description: "{cm:ExplorerIntegration}"; GroupDescription: "{cm:AdditionalTasks}"
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; GroupDescription: "{cm:AdditionalIcons}"; Flags: unchecked

[Files]
Source: "{#StageDir}\*"; DestDir: "{app}"; Flags: recursesubdirs createallsubdirs replacesameversion

[Icons]
Name: "{autoprograms}\Lazync"; Filename: "{app}\lazync_client.exe"
Name: "{autodesktop}\Lazync"; Filename: "{app}\lazync_client.exe"; Tasks: desktopicon

[Run]
Filename: "{#PowerShellPath}"; Parameters: "-NoProfile -ExecutionPolicy Bypass -File ""{app}\register_shell_overlays.ps1"" -SourceDirectory ""{app}"""; StatusMsg: "{cm:RegisteringExplorerIntegration}"; Flags: runhidden waituntilterminated; Tasks: explorerintegration
Filename: "{#PowerShellPath}"; Parameters: "-NoProfile -ExecutionPolicy Bypass -File ""{app}\unregister_shell_overlays.ps1"""; StatusMsg: "{cm:RemovingExplorerIntegration}"; Flags: runhidden waituntilterminated; Check: explorer_integration_not_selected
Filename: "{app}\lazync_client.exe"; Description: "{cm:LaunchProgram,Lazync}"; Flags: nowait postinstall skipifsilent runasoriginaluser; Check: not client_restarts

[UninstallRun]
Filename: "{#PowerShellPath}"; Parameters: "-NoProfile -ExecutionPolicy Bypass -File ""{app}\unregister_shell_overlays.ps1"""; Flags: runhidden waituntilterminated skipifdoesntexist; RunOnceId: "RemoveExplorerIntegration"

[UninstallDelete]
Type: filesandordirs; Name: "{app}\ShellExtension"
; The Explorer extension always lives in the protected Program Files tree
; (register_shell_overlays.ps1), also when {app} is a custom directory.
Type: filesandordirs; Name: "{commonpf64}\Lazync\ShellExtension"
Type: dirifempty; Name: "{commonpf64}\Lazync"

[CustomMessages]
english.AdditionalTasks=Additional tasks:
english.ExplorerIntegration=Install Explorer status icons and managed-folder artwork
english.RegisteringExplorerIntegration=Registering Explorer integration...
english.RemovingExplorerIntegration=Removing previous Explorer integration...
english.ClientShutdownFailed=The running Lazync client could not be stopped. Exit Lazync from its tray icon and retry.
english.ClientShutdownCode=The running Lazync client returned shutdown error code %1. Exit Lazync from its tray icon and retry.
english.ClientUninstallFailed=Lazync could not prepare the client for uninstall. Exit Lazync from its tray icon and retry.
english.ClientUninstallCode=Lazync client uninstall preparation returned error code %1. Exit Lazync from its tray icon and retry.
chinesesimplified.AdditionalTasks=其他任务：
chinesesimplified.ExplorerIntegration=安装资源管理器同步状态角标和托管目录图标
chinesesimplified.RegisteringExplorerIntegration=正在注册资源管理器集成...
chinesesimplified.RemovingExplorerIntegration=正在移除旧的资源管理器集成...
chinesesimplified.ClientShutdownFailed=无法停止正在运行的 Lazync 客户端。请从托盘图标退出 Lazync 后重试。
chinesesimplified.ClientShutdownCode=正在运行的 Lazync 客户端返回关闭错误代码 %1。请从托盘图标退出 Lazync 后重试。
chinesesimplified.ClientUninstallFailed=无法为卸载准备 Lazync 客户端。请从托盘图标退出 Lazync 后重试。
chinesesimplified.ClientUninstallCode=Lazync 客户端的卸载准备返回错误代码 %1。请从托盘图标退出 Lazync 后重试。

[Code]
const
    { The client's single-instance lock (nc_single_instance.pas). Elevated
      administrators may open it, so Setup can see a running client. }
    client_instance_mutex = 'Local\LazyncClient-v1-Mutex';

var
    client_stopped: Boolean;
    client_started: Boolean;

function explorer_integration_not_selected(): Boolean;
begin
    Result := not WizardIsTaskSelected('explorerintegration');
end;

{ An upgrade that stopped the running client starts it again, so the
  Finished page does not offer to launch it as well. }
function client_restarts(): Boolean;
begin
    Result := client_stopped;
end;

{ Starts the installed client as the user who started Setup, in the
  notification area as at Windows sign-in. }
procedure start_client();
var
    client_path: String;
    result_code: Integer;
begin
    client_path := ExpandConstant('{app}\lazync_client.exe');

    if FileExists(client_path) and ExecAsOriginalUser(client_path,
        '--minimized', '', SW_SHOWNORMAL, ewNoWait, result_code) then
    begin
        client_started := True;
    end;
end;

function PrepareToInstall(var needs_restart: Boolean): String;
var
    client_path: String;
    client_running: Boolean;
    result_code: Integer;
begin
    Result := '';
    client_path := ExpandConstant('{app}\lazync_client.exe');

    if not FileExists(client_path) then
    begin
        exit;
    end;

    { --shutdown also succeeds when no client is running, so the instance
      lock tells whether to start the client again after the upgrade. }
    client_running := CheckForMutexes(client_instance_mutex);

    { Administrators may signal the client's instance objects, so the
      elevated request reaches the client whether it runs as the original
      user or elevated (as when Setup was started from an elevated prompt),
      which the original account cannot reach. The original account is the
      fallback for a client whose objects carry the default security. }
    if not Exec(client_path, '--shutdown', '', SW_HIDE,
        ewWaitUntilTerminated, result_code) then
    begin
        result_code := -1;
    end;

    if result_code <> 0 then
    begin
        if not ExecAsOriginalUser(client_path, '--shutdown', '', SW_HIDE,
            ewWaitUntilTerminated, result_code) then
        begin
            Result := CustomMessage('ClientShutdownFailed');
            exit;
        end;
    end;

    if result_code <> 0 then
    begin
        Result := FmtMessage(CustomMessage('ClientShutdownCode'), [IntToStr(
            result_code)]);
        exit;
    end;

    client_stopped := client_running;
end;

procedure CurStepChanged(CurStep: TSetupStep);
begin
    if (CurStep = ssPostInstall) and client_stopped then
    begin
        start_client();
    end;
end;

{ A cancelled or failed upgrade leaves the previous version installed:
  start it again rather than leave the user without a running client. }
procedure DeinitializeSetup();
begin
    if client_stopped and not client_started then
    begin
        start_client();
    end;
end;

{ The uninstaller runs elevated, possibly as a different administrator
  account than the person who uses Lazync, so --prepare-uninstall only
  cleans up that account. Remove the startup entry of every signed-in user
  whose entry starts this installation. }
procedure remove_startup_entries(client_path: String);
var
    index: Integer;
    run_key: String;
    user_keys: TArrayOfString;
    value: String;
begin
    if not RegGetSubkeyNames(HKEY_USERS, '', user_keys) then
    begin
        exit;
    end;

    for index := 0 to GetArrayLength(user_keys) - 1 do
    begin
        run_key := user_keys[index] +
            '\Software\Microsoft\Windows\CurrentVersion\Run';

        if RegQueryStringValue(HKEY_USERS, run_key, 'Lazync', value) and
            (Pos(Lowercase(client_path), Lowercase(value)) > 0) then
        begin
            RegDeleteValue(HKEY_USERS, run_key, 'Lazync');
        end;
    end;
end;

function InitializeUninstall(): Boolean;
var
    client_path: String;
    message_text: String;
    result_code: Integer;
begin
    Result := True;
    client_path := ExpandConstant('{app}\lazync_client.exe');

    if not FileExists(client_path) then
    begin
        exit;
    end;

    remove_startup_entries(client_path);

    if not Exec(client_path, '--prepare-uninstall', '', SW_HIDE,
        ewWaitUntilTerminated, result_code) then
    begin
        message_text := CustomMessage('ClientUninstallFailed');
        SuppressibleMsgBox(message_text, mbError, MB_OK, IDOK);
        Result := False;
        exit;
    end;

    if result_code <> 0 then
    begin
        message_text := FmtMessage(CustomMessage('ClientUninstallCode'), [IntToStr(
            result_code)]);
        SuppressibleMsgBox(message_text, mbError, MB_OK, IDOK);
        Result := False;
    end;
end;

{ Explorer keeps the overlay DLL loaded until the user signs out, so the
  UninstallDelete entries cannot remove it. A file that cannot be deleted now is
  renamed (a loaded DLL can be renamed) and deleted at the next restart;
  the new name keeps a reinstall of the same version from losing its files
  at that restart. Returns whether the directory is gone now. }
function remove_tree_now_or_at_restart(path: String): Boolean;
var
    child_path: String;
    find_rec: TFindRec;
    pending_path: String;
begin
    if FindFirst(AddBackslash(path) + '*', find_rec) then
    begin
        try
            repeat
                if (find_rec.Name <> '.') and (find_rec.Name <> '..') then
                begin
                    child_path := AddBackslash(path) + find_rec.Name;

                    if (find_rec.Attributes and FILE_ATTRIBUTE_DIRECTORY) <> 0 then
                    begin
                        remove_tree_now_or_at_restart(child_path);
                    end
                    else if not DeleteFile(child_path) then
                    begin
                        pending_path := child_path + '.' +
                            GetDateTimeString('yyyymmddhhnnsszzz', #0, #0) +
                            '.delete';

                        if RenameFile(child_path, pending_path) then
                        begin
                            RestartReplace(pending_path, '');
                        end
                        else
                        begin
                            RestartReplace(child_path, '');
                        end;
                    end;
                end;
            until not FindNext(find_rec);
        finally
            FindClose(find_rec);
        end;
    end;

    Result := RemoveDir(path);

    if not Result then
    begin
        RestartReplace(path, '');
    end;
end;

procedure CurUninstallStepChanged(CurUninstallStep: TUninstallStep);
var
    extension_parent: String;
    extension_root: String;
begin
    if CurUninstallStep <> usPostUninstall then
    begin
        exit;
    end;

    extension_parent := ExpandConstant('{commonpf64}\Lazync');
    extension_root := AddBackslash(extension_parent) + 'ShellExtension';

    if DirExists(extension_root) and
        (not remove_tree_now_or_at_restart(extension_root)) and
        (not RemoveDir(extension_parent)) then
    begin
        RestartReplace(extension_parent, '');
    end;
end;
