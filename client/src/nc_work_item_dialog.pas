unit nc_work_item_dialog;

{$mode objfpc}{$H+}
{$codepage utf8}

interface

uses
    Controls,
    Forms,
    nc_work_queue;

type
    Tnc_work_item_dialog_action = (
        nc_work_dialog_close,
        nc_work_dialog_retry,
        nc_work_dialog_cancel,
        nc_work_dialog_ignore
    );

function nc_show_work_item_dialog(form_owner : TCustomForm;
    const item : Tnc_work_item_snapshot; local_root : string;
    can_act : Boolean; chinese : Boolean) : Tnc_work_item_dialog_action;

implementation

uses
    Classes,
    Clipbrd,
    DateUtils,
    ExtCtrls,
    Graphics,
    LCLIntf,
    StdCtrls,
    SysUtils
    {$IFDEF WINDOWS}
    , Windows
    {$ENDIF}
    ;

type
    Tnc_work_item_dialog = class(TForm)
    private
        f_chinese : Boolean;
        f_copy_button : TButton;
        f_diagnostic_text : string;
        f_local_path : string;
        function build_guidance_text(
            const item : Tnc_work_item_snapshot) : string;
        function format_bytes(value : Int64) : string;
        function format_kind(kind : Tnc_work_item_kind) : string;
        function format_progress(
            const item : Tnc_work_item_snapshot) : string;
        function format_state(state : Tnc_work_item_state) : string;
        function format_unix_local(value : Int64) : string;
        procedure on_copy_click(sender : TObject);
        procedure on_reveal_click(sender : TObject);
        function ui_text(en_text : string; cn_text : string) : string;
    public
        constructor create_dialog(form_owner : TCustomForm;
            const item : Tnc_work_item_snapshot; local_root : string;
            can_act : Boolean; chinese : Boolean);
    end;

function Tnc_work_item_dialog.ui_text(en_text : string;
    cn_text : string) : string;
begin
    if f_chinese then
    begin
        result := cn_text;
    end
    else
    begin
        result := en_text;
    end;
end;

function Tnc_work_item_dialog.format_bytes(value : Int64) : string;
const
    gib = Int64(1073741824);
    kib = Int64(1024);
    mib = Int64(1048576);
begin
    if value < 0 then
    begin
        result := '-';
    end
    else if value >= gib then
    begin
        result := Format('%.2f GiB', [Double(value) / Double(gib)]);
    end
    else if value >= mib then
    begin
        result := Format('%.2f MiB', [Double(value) / Double(mib)]);
    end
    else if value >= kib then
    begin
        result := Format('%.1f KiB', [Double(value) / Double(kib)]);
    end
    else
    begin
        result := Format('%d B', [value]);
    end;
end;

function Tnc_work_item_dialog.format_kind(kind : Tnc_work_item_kind) : string;
begin
    case kind of
        nc_work_upload:
            result := ui_text('Upload', '上传');
        nc_work_download:
            result := ui_text('Download', '下载');
        nc_work_delete:
            result := ui_text('Delete', '删除');
    end;
end;

function Tnc_work_item_dialog.format_state(
    state : Tnc_work_item_state) : string;
begin
    case state of
        nc_work_queued:
            result := ui_text('Queued', '排队中');
        nc_work_transferring:
            result := ui_text('Transferring', '传输中');
        nc_work_backoff:
            result := ui_text('Waiting retry', '等待重试');
        nc_work_conflict:
            result := ui_text('Conflict', '冲突');
        nc_work_cancelled:
            result := ui_text('Cancelled', '已取消');
        nc_work_ignored:
            result := ui_text('Ignored', '已忽略');
    end;
end;

function Tnc_work_item_dialog.format_progress(
    const item : Tnc_work_item_snapshot) : string;
var
    percent : Integer;
begin
    if item.total_bytes > 0 then
    begin
        percent := Integer((item.transferred_bytes * 100) div item.total_bytes);

        if percent > 100 then
        begin
            percent := 100;
        end;

        result := Format('%s / %s (%d%%)',
            [format_bytes(item.transferred_bytes),
            format_bytes(item.total_bytes), percent]);
    end
    else if item.total_bytes = 0 then
    begin
        result := '0 B';
    end
    else
    begin
        result := '-';
    end;
end;

function Tnc_work_item_dialog.format_unix_local(value : Int64) : string;
begin
    if value > 0 then
    begin
        result := FormatDateTime('yyyy-mm-dd hh:nn:ss',
            UniversalTimeToLocal(UnixToDateTime(value, false)));
    end
    else
    begin
        result := '-';
    end;
end;

function Tnc_work_item_dialog.build_guidance_text(
    const item : Tnc_work_item_snapshot) : string;
var
    lower_err : string;
begin
    lower_err := LowerCase(item.error_message);

    if item.state = nc_work_ignored then
    begin
        result := ui_text(
            'This item is currently ignored. Lazync will skip it until the local or server file changes, or until you click "Resume sync" below.',
            '此项当前已被忽略。在本地文件或服务端版本发生变化前不会继续同步；如需立即重新处理，请点击下方“恢复同步”。');
        exit;
    end;

    if item.state = nc_work_cancelled then
    begin
        result := ui_text(
            'This transfer was cancelled by the user. Click "Retry now" to re-queue it, or "Ignore" to keep skipping this version.',
            '此项传输已由用户取消。点击“立即重试”可重新加入同步队列，点击“忽略”可跳过当前版本。');
        exit;
    end;

    if item.state = nc_work_conflict then
    begin
        if (Pos('deleted on the server', lower_err) > 0) or
            (Pos('remote', lower_err) > 0) and (Pos('delet', lower_err) > 0) then
        begin
            result := ui_text(
                'The file was deleted on the server while your local copy had unsynchronized edits. Lazync kept your local file safe. Click "Retry now" to upload/re-evaluate it, or "Ignore" to keep the local file without retrying.',
                '服务端已删除该文件，但您的本地副本包含未同步修改。Lazync 已安全保留本地文件：点击“立即重试”可重新评估并上传，点击“忽略”可保留本地文件且不再重复提示。');
        end
        else if (Pos('directory', lower_err) > 0) or
            (Pos('blocks', lower_err) > 0) then
        begin
            result := ui_text(
                'A file and a folder use the same path on different sides. Rename either the local entry or the remote entry in the Web manager, then click "Retry now".',
                '本地与服务端在同一路径上分别存在文件和文件夹。请重命名本地条目或在网页端重命名远端条目，然后点击“立即重试”。');
        end
        else if Pos('case', lower_err) > 0 then
        begin
            result := ui_text(
                'Two paths differ only by letter case, which Windows folders cannot store side by side. Rename one of the items on the server Web page, then click "Retry now".',
                '存在仅大小写不同的同名路径，Windows 目录无法同时存放。请在服务端网页中重命名其中一个条目后再点击“立即重试”。');
        end
        else
        begin
            result := ui_text(
                'Lazync paused this path to avoid overwriting data. Inspect the local file via "Show in folder", then click "Retry now" to reconcile immediately or "Ignore" to suppress retries until the file changes.',
                '为避免覆盖数据，Lazync 已暂停此路径的自动覆盖。可通过“打开所在位置”检查文件，随后点击“立即重试”立即重新对账，或点击“忽略”在文件再次变化前停止重试。');
        end;

        exit;
    end;

    if (Pos('403', lower_err) > 0) or (Pos('forbidden', lower_err) > 0) or
        (Pos('read-only', lower_err) > 0) then
    begin
        result := ui_text(
            'Your account does not have write permission for this directory on the server. Ask an administrator to grant read/write access, or click "Ignore" to stop retrying.',
            '当前账号在服务端对该目录没有写入权限。请联系管理员授予读写权限，或点击“忽略”停止重试。');
        exit;
    end;

    if item.state = nc_work_backoff then
    begin
        result := ui_text(
            'The last attempt failed and is scheduled for automatic backoff retry. Click "Retry now" to try immediately, or "Ignore" to skip until the file changes.',
            '上次操作失败，已进入自动退避等待。点击“立即重试”可立即尝试，点击“忽略”可在文件变化前跳过此项。');
        exit;
    end;

    result := ui_text(
        'This item is active in the synchronization work queue.',
        '此项正在同步工作队列中等待或执行传输。');
end;

procedure Tnc_work_item_dialog.on_reveal_click(sender : TObject);
var
    parent_dir : string;
    {$IFDEF WINDOWS}
    params_wide : WideString;
    {$ENDIF}
begin
    if Assigned(sender) then
    begin
    end;

    if f_local_path = '' then
    begin
        exit;
    end;

    {$IFDEF WINDOWS}
    if FileExists(f_local_path) or DirectoryExists(f_local_path) then
    begin
        params_wide := '/select,"' + UTF8Decode(f_local_path) + '"';
        ShellExecuteW(0, 'open', 'explorer.exe', PWideChar(params_wide), nil,
            SW_SHOWNORMAL);
        exit;
    end;
    {$ENDIF}

    parent_dir := ExtractFileDir(ExcludeTrailingPathDelimiter(f_local_path));

    while (parent_dir <> '') and (not DirectoryExists(parent_dir)) do
    begin
        if ExtractFileDir(parent_dir) = parent_dir then
        begin
            break;
        end;

        parent_dir := ExtractFileDir(parent_dir);
    end;

    if (parent_dir <> '') and DirectoryExists(parent_dir) then
    begin
        OpenDocument(parent_dir);
    end;
end;

procedure Tnc_work_item_dialog.on_copy_click(sender : TObject);
begin
    if Assigned(sender) then
    begin
    end;

    Clipboard.AsText := f_diagnostic_text;

    if Assigned(f_copy_button) then
    begin
        f_copy_button.Caption := ui_text('Copied', '已复制');
    end;
end;

constructor Tnc_work_item_dialog.create_dialog(form_owner : TCustomForm;
    const item : Tnc_work_item_snapshot; local_root : string;
    can_act : Boolean; chinese : Boolean);
var
    body_panel : TPanel;
    cancel_button : TButton;
    close_button : TButton;
    detail_lines : TStringList;
    detail_memo : TMemo;
    detail_title : TLabel;
    ignore_button : TButton;
    local_edit : TEdit;
    local_label : TLabel;
    path_edit : TEdit;
    path_label : TLabel;
    retry_button : TButton;
    reveal_button : TButton;
    root_clean : string;
begin
    inherited CreateNew(form_owner, 1);
    f_chinese := chinese;
    BorderStyle := bsDialog;
    BorderIcons := [biSystemMenu];

    if Assigned(form_owner) and form_owner.Visible then
    begin
        Position := poOwnerFormCenter;
    end
    else
    begin
        Position := poScreenCenter;
    end;

    ClientWidth := 640;
    ClientHeight := 436;
    Color := clWindow;
    Font.Name := 'Microsoft YaHei UI';
    Font.Size := 9;
    Caption := ui_text('Queue Item Details', '队列项详情');

    root_clean := ExcludeTrailingPathDelimiter(Trim(local_root));

    if root_clean <> '' then
    begin
        f_local_path := root_clean + DirectorySeparator +
            StringReplace(item.relative_path, '/', DirectorySeparator,
            [rfReplaceAll]);
    end
    else
    begin
        f_local_path := '';
    end;

    body_panel := TPanel.Create(self);
    body_panel.Parent := self;
    body_panel.BevelOuter := bvNone;
    body_panel.SetBounds(20, 16, 600, 404);

    path_label := TLabel.Create(self);
    path_label.Parent := body_panel;
    path_label.SetBounds(0, 4, 96, 22);
    path_label.Caption := ui_text('Sync path', '相对路径');

    path_edit := TEdit.Create(self);
    path_edit.Parent := body_panel;
    path_edit.SetBounds(102, 0, 498, 28);
    path_edit.ReadOnly := true;
    path_edit.Color := clBtnFace;
    path_edit.Text := item.relative_path;

    local_label := TLabel.Create(self);
    local_label.Parent := body_panel;
    local_label.SetBounds(0, 40, 96, 22);
    local_label.Caption := ui_text('Local path', '本地路径');

    local_edit := TEdit.Create(self);
    local_edit.Parent := body_panel;
    local_edit.SetBounds(102, 36, 376, 28);
    local_edit.ReadOnly := true;
    local_edit.Color := clBtnFace;
    local_edit.Text := f_local_path;

    reveal_button := TButton.Create(self);
    reveal_button.Parent := body_panel;
    reveal_button.SetBounds(486, 35, 114, 30);
    reveal_button.Caption := ui_text('Show in folder', '打开所在位置');
    reveal_button.Enabled := f_local_path <> '';
    reveal_button.OnClick := @on_reveal_click;

    detail_title := TLabel.Create(self);
    detail_title.Parent := body_panel;
    detail_title.SetBounds(0, 76, 600, 22);
    detail_title.Font.Style := [fsBold];
    detail_title.Caption := ui_text('Diagnostic details & resolution',
        '诊断信息与处理建议');

    detail_lines := TStringList.Create;
    try
        detail_lines.Add(ui_text('Item ID: ', '队列项 ID：') + item.item_id);
        detail_lines.Add(ui_text('Operation: ', '操作类型：') +
            format_kind(item.kind) + '    ' +
            ui_text('Status: ', '当前状态：') + format_state(item.state));
        detail_lines.Add(ui_text('Progress: ', '传输进度：') +
            format_progress(item) + '    ' +
            ui_text('Attempts: ', '尝试次数：') + IntToStr(item.attempts));
        detail_lines.Add(ui_text('Last updated: ', '更新时间：') +
            format_unix_local(item.updated_unix) + '    ' +
            ui_text('Next retry: ', '下次重试：') +
            format_unix_local(item.retry_at_unix));

        if item.remote_hash <> '' then
        begin
            detail_lines.Add(ui_text('Remote SHA-256: ', '远端 SHA-256：') +
                item.remote_hash);
        end;

        detail_lines.Add('');

        if item.error_message <> '' then
        begin
            detail_lines.Add(ui_text('Message:', '错误或冲突详情：'));
            detail_lines.Add(item.error_message);
            detail_lines.Add('');
        end;

        detail_lines.Add(ui_text('Suggested action:', '建议操作：'));
        detail_lines.Add(build_guidance_text(item));
        f_diagnostic_text := ui_text('Sync path: ', '相对路径：') +
            item.relative_path + LineEnding +
            ui_text('Local path: ', '本地路径：') + f_local_path + LineEnding +
            detail_lines.Text;

        detail_memo := TMemo.Create(self);
        detail_memo.Parent := body_panel;
        detail_memo.SetBounds(0, 102, 600, 246);
        detail_memo.ReadOnly := true;
        detail_memo.ScrollBars := ssAutoVertical;
        detail_memo.WordWrap := true;
        detail_memo.Color := clWindow;
        detail_memo.Lines.Assign(detail_lines);
    finally
        detail_lines.Free;
    end;

    retry_button := TButton.Create(self);
    retry_button.Parent := body_panel;
    retry_button.SetBounds(0, 364, 122, 34);
    if item.state = nc_work_ignored then
    begin
        retry_button.Caption := ui_text('Resume sync', '恢复同步');
    end
    else
    begin
        retry_button.Caption := ui_text('Retry now', '立即重试');
    end;
    retry_button.Enabled := can_act and (item.state <> nc_work_transferring);
    retry_button.ModalResult := mrRetry;

    ignore_button := TButton.Create(self);
    ignore_button.Parent := body_panel;
    ignore_button.SetBounds(130, 364, 104, 34);
    ignore_button.Caption := ui_text('Ignore', '忽略');
    ignore_button.Enabled := can_act and (item.state <> nc_work_ignored);
    ignore_button.ModalResult := mrIgnore;

    cancel_button := TButton.Create(self);
    cancel_button.Parent := body_panel;
    cancel_button.SetBounds(242, 364, 104, 34);
    cancel_button.Caption := ui_text('Cancel item', '取消此项');
    cancel_button.Enabled := can_act and
        (not (item.state in [nc_work_cancelled, nc_work_ignored]));
    cancel_button.ModalResult := mrAbort;

    f_copy_button := TButton.Create(self);
    f_copy_button.Parent := body_panel;
    f_copy_button.SetBounds(362, 364, 114, 34);
    f_copy_button.Caption := ui_text('Copy details', '复制详情');
    f_copy_button.OnClick := @on_copy_click;

    close_button := TButton.Create(self);
    close_button.Parent := body_panel;
    close_button.SetBounds(486, 364, 114, 34);
    close_button.Caption := ui_text('Close', '关闭');
    close_button.ModalResult := mrCancel;
    close_button.Default := true;
    close_button.Cancel := true;
    ActiveControl := close_button;
end;

function nc_show_work_item_dialog(form_owner : TCustomForm;
    const item : Tnc_work_item_snapshot; local_root : string;
    can_act : Boolean; chinese : Boolean) : Tnc_work_item_dialog_action;
var
    dialog : Tnc_work_item_dialog;
    modal_result : Integer;
begin
    result := nc_work_dialog_close;
    dialog := Tnc_work_item_dialog.create_dialog(form_owner, item, local_root,
        can_act, chinese);
    try
        modal_result := dialog.ShowModal;

        case modal_result of
            mrRetry:
                result := nc_work_dialog_retry;
            mrAbort:
                result := nc_work_dialog_cancel;
            mrIgnore:
                result := nc_work_dialog_ignore;
        end;
    finally
        dialog.Free;
    end;
end;

end.
