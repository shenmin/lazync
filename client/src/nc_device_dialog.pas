unit nc_device_dialog;

{$mode objfpc}{$H+}
{$codepage utf8}

interface

uses
    Controls,
    Forms;

procedure nc_show_device_manager_dialog(form_owner : TCustomForm;
    server_base_url : string; session_token : string; ca_file : string;
    certificate_pin_sha256 : string; proxy_url : string;
    bound_device_id : string; chinese : Boolean;
    var updated_bound_device_name : string);

implementation

uses
    Classes,
    ComCtrls,
    DateUtils,
    Dialogs,
    ExtCtrls,
    fpjson,
    Graphics,
    LCLIntf,
    StdCtrls,
    SysUtils,
    nc_auth_protocol,
    nc_client_config,
    nc_http_client;

type
    Tnc_device_op_kind = (
        nc_device_op_list,
        nc_device_op_rename,
        nc_device_op_revoke
    );

    Tnc_device_op_thread = class;
    Tnc_device_op_complete = procedure(worker : Tnc_device_op_thread) of object;

    Tnc_device_op_thread = class(TThread)
    private
        f_ca_file : string;
        f_certificate_pin_sha256 : string;
        f_delivered : Boolean;
        f_device_id : string;
        f_device_name : string;
        f_kind : Tnc_device_op_kind;
        f_on_complete : Tnc_device_op_complete;
        f_proxy_url : string;
        f_response : Tnc_http_result;
        f_server_base_url : string;
        f_session_token : string;
        procedure deliver;
    protected
        procedure Execute; override;
    public
        constructor create(kind : Tnc_device_op_kind;
            server_base_url : string; session_token : string;
            ca_file : string; certificate_pin_sha256 : string;
            proxy_url : string; device_id : string; device_name : string;
            on_complete : Tnc_device_op_complete);
        property delivered : Boolean read f_delivered;
        property device_id : string read f_device_id;
        property device_name : string read f_device_name;
        property kind : Tnc_device_op_kind read f_kind;
        property response : Tnc_http_result read f_response;
    end;

    Tnc_device_dialog = class(TForm)
    private
        f_bound_device_id : string;
        f_bound_device_name : string;
        f_busy : Boolean;
        f_ca_file : string;
        f_certificate_pin_sha256 : string;
        f_chinese : Boolean;
        f_close_button : TButton;
        f_devices : Tnc_remote_device_items;
        f_list_view : TListView;
        f_name_edit : TEdit;
        f_proxy_url : string;
        f_refresh_button : TButton;
        f_rename_button : TButton;
        f_revoke_button : TButton;
        f_server_base_url : string;
        f_session_device_id : string;
        f_session_token : string;
        f_status_label : TLabel;
        f_web_button : TButton;
        f_worker : Tnc_device_op_thread;
        procedure cleanup_worker(wait_for_finish : Boolean);
        function format_unix_local(value : Int64) : string;
        function is_this_computer(const item : Tnc_remote_device_item) : Boolean;
        procedure on_form_close_query(sender : TObject;
            var can_close : Boolean);
        procedure on_list_select(sender : TObject; item : TListItem;
            selected : Boolean);
        procedure on_name_change(sender : TObject);
        procedure on_refresh_click(sender : TObject);
        procedure on_rename_click(sender : TObject);
        procedure on_revoke_click(sender : TObject);
        procedure on_web_click(sender : TObject);
        procedure on_worker_complete(worker : Tnc_device_op_thread);
        procedure populate_list(select_device_id : string);
        function selected_device(out item : Tnc_remote_device_item) : Boolean;
        procedure set_busy(value : Boolean; status_text : string);
        procedure start_operation(kind : Tnc_device_op_kind;
            device_id : string; device_name : string; status_text : string);
        function ui_text(en_text : string; cn_text : string) : string;
        procedure update_controls;
    protected
        procedure DoShow; override;
    public
        constructor create_dialog(form_owner : TCustomForm;
            server_base_url : string; session_token : string;
            ca_file : string; certificate_pin_sha256 : string;
            proxy_url : string; bound_device_id : string;
            initial_bound_name : string; chinese : Boolean);
        destructor destroy; override;
        property bound_device_name : string read f_bound_device_name;
    end;

constructor Tnc_device_op_thread.create(kind : Tnc_device_op_kind;
    server_base_url : string; session_token : string; ca_file : string;
    certificate_pin_sha256 : string; proxy_url : string; device_id : string;
    device_name : string; on_complete : Tnc_device_op_complete);
begin
    inherited Create(true);
    FreeOnTerminate := false;
    f_kind := kind;
    f_server_base_url := server_base_url;
    f_session_token := session_token;
    f_ca_file := ca_file;
    f_certificate_pin_sha256 := LowerCase(Trim(certificate_pin_sha256));
    f_proxy_url := proxy_url;
    f_device_id := LowerCase(Trim(device_id));
    f_device_name := Trim(device_name);
    f_on_complete := on_complete;
    f_delivered := false;
end;

procedure Tnc_device_op_thread.Execute;
var
    client : Tnc_http_client;
    json : TJSONObject;
begin
    try
        client := Tnc_http_client.create;
        try
            client.session_token := f_session_token;
            client.ca_file := f_ca_file;
            client.certificate_pin_sha256 := f_certificate_pin_sha256;
            client.proxy_url := f_proxy_url;

            case f_kind of
                nc_device_op_list:
                begin
                    f_response := client.get_text(f_server_base_url +
                        '/api/v1/auth/devices', 20000);
                end;

                nc_device_op_rename:
                begin
                    json := TJSONObject.Create;
                    try
                        json.Add('device_id', f_device_id);
                        json.Add('device_name', f_device_name);
                        f_response := client.post_json(f_server_base_url +
                            '/api/v1/auth/devices/rename',
                            RawByteString(json.AsJSON), 20000);
                    finally
                        json.Free;
                    end;
                end;

                nc_device_op_revoke:
                begin
                    json := TJSONObject.Create;
                    try
                        json.Add('device_id', f_device_id);
                        f_response := client.post_json(f_server_base_url +
                            '/api/v1/auth/devices/revoke',
                            RawByteString(json.AsJSON), 20000);
                    finally
                        json.Free;
                    end;
                end;
            end;
        finally
            client.Free;
        end;
    except
        on err : Exception do
        begin
            f_response.ok := false;
            f_response.status_code := 0;
            f_response.body := '';
            f_response.error_code := 'client_error';
            f_response.error_message := err.Message;
            f_response.connection_failure := false;
        end;
    end;

    f_session_token := '';

    if not Terminated then
    begin
        TThread.Queue(self, @deliver);
    end;
end;

procedure Tnc_device_op_thread.deliver;
begin
    try
        if Assigned(f_on_complete) and (not Terminated) then
        begin
            f_on_complete(self);
        end;
    finally
        f_delivered := true;
    end;
end;

function Tnc_device_dialog.ui_text(en_text : string;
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

function Tnc_device_dialog.format_unix_local(value : Int64) : string;
begin
    if value > 0 then
    begin
        result := FormatDateTime('yyyy-mm-dd hh:nn',
            UniversalTimeToLocal(UnixToDateTime(value, false)));
    end
    else
    begin
        result := '-';
    end;
end;

function Tnc_device_dialog.is_this_computer(
    const item : Tnc_remote_device_item) : Boolean;
begin
    result := item.current_session or
        ((f_bound_device_id <> '') and
        SameText(item.device_id, f_bound_device_id));
end;

function Tnc_device_dialog.selected_device(
    out item : Tnc_remote_device_item) : Boolean;
var
    idx : Integer;
begin
    result := false;
    item := Default(Tnc_remote_device_item);

    if (not Assigned(f_list_view)) or
        (not Assigned(f_list_view.Selected)) then
    begin
        exit;
    end;

    idx := f_list_view.Selected.Index;

    if (idx >= 0) and (idx < Length(f_devices)) then
    begin
        item := f_devices[idx];
        result := true;
    end;
end;

procedure Tnc_device_dialog.cleanup_worker(wait_for_finish : Boolean);
begin
    if not Assigned(f_worker) then
    begin
        exit;
    end;

    if wait_for_finish then
    begin
        f_worker.Terminate;
        f_worker.WaitFor;
        TThread.RemoveQueuedEvents(f_worker);
        FreeAndNil(f_worker);
    end
    else if f_worker.delivered then
    begin
        f_worker.WaitFor;
        TThread.RemoveQueuedEvents(f_worker);
        FreeAndNil(f_worker);
    end;
end;

procedure Tnc_device_dialog.set_busy(value : Boolean; status_text : string);
begin
    f_busy := value;

    if status_text <> '' then
    begin
        f_status_label.Caption := status_text;
    end;

    update_controls;
end;

procedure Tnc_device_dialog.update_controls;
var
    has_sel : Boolean;
    item : Tnc_remote_device_item;
begin
    has_sel := selected_device(item);
    f_list_view.Enabled := not f_busy;
    f_refresh_button.Enabled := not f_busy;
    f_web_button.Enabled := f_server_base_url <> '';
    f_name_edit.Enabled := (not f_busy) and has_sel;
    f_rename_button.Enabled := (not f_busy) and has_sel and
        (Trim(f_name_edit.Text) <> '');
    f_revoke_button.Enabled := (not f_busy) and has_sel and
        (not is_this_computer(item));
end;

procedure Tnc_device_dialog.populate_list(select_device_id : string);
var
    index : Integer;
    list_item : TListItem;
    selected_item : Tnc_remote_device_item;
begin
    f_list_view.Items.BeginUpdate;
    try
        f_list_view.Items.Clear;

        for index := 0 to Length(f_devices) - 1 do
        begin
            list_item := f_list_view.Items.Add;
            list_item.Caption := f_devices[index].device_name;

            if is_this_computer(f_devices[index]) then
            begin
                list_item.SubItems.Add(ui_text('This computer', '当前此电脑'));
                f_bound_device_name := f_devices[index].device_name;
            end
            else
            begin
                list_item.SubItems.Add(ui_text('Authorized', '已授权'));
            end;

            list_item.SubItems.Add(format_unix_local(
                f_devices[index].last_used_unix));
            list_item.SubItems.Add(Copy(f_devices[index].device_id, 1, 12) +
                '...');

            if (select_device_id <> '') and
                SameText(f_devices[index].device_id, select_device_id) then
            begin
                list_item.Selected := true;
                list_item.Focused := true;
            end;
        end;

        if (not Assigned(f_list_view.Selected)) and
            (f_list_view.Items.Count > 0) then
        begin
            f_list_view.Items[0].Selected := true;
            f_list_view.Items[0].Focused := true;
        end;
    finally
        f_list_view.Items.EndUpdate;
    end;

    if selected_device(selected_item) then
    begin
        f_name_edit.Text := selected_item.device_name;
    end
    else
    begin
        f_name_edit.Text := '';
    end;

    update_controls;
end;

procedure Tnc_device_dialog.start_operation(kind : Tnc_device_op_kind;
    device_id : string; device_name : string; status_text : string);
begin
    cleanup_worker(false);

    if Assigned(f_worker) then
    begin
        exit;
    end;

    set_busy(true, status_text);
    f_worker := Tnc_device_op_thread.create(kind, f_server_base_url,
        f_session_token, f_ca_file, f_certificate_pin_sha256, f_proxy_url,
        device_id, device_name, @on_worker_complete);
    f_worker.Start;
end;

procedure Tnc_device_dialog.on_worker_complete(worker : Tnc_device_op_thread);
var
    op_kind : Tnc_device_op_kind;
    parsed_devices : Tnc_remote_device_items;
    parsed_session_device_id : string;
    resp : Tnc_http_result;
    target_id : string;
    target_name : string;
begin
    if worker <> f_worker then
    begin
        exit;
    end;

    op_kind := worker.kind;
    resp := worker.response;
    target_id := worker.device_id;
    target_name := worker.device_name;

    if not resp.ok then
    begin
        if resp.status_code = 404 then
        begin
            set_busy(false, ui_text(
                'This server does not support remote device management yet.',
                '当前服务端版本尚未支持远程设备管理接口。'));
        end
        else
        begin
            set_busy(false, ui_text('Request failed: ', '请求失败：') +
                resp.error_message);
        end;

        exit;
    end;

    try
        if op_kind = nc_device_op_list then
        begin
            nc_parse_device_list_response(resp.body, parsed_session_device_id,
                parsed_devices);
            f_session_device_id := parsed_session_device_id;
            f_devices := parsed_devices;
            populate_list(target_id);
            set_busy(false, Format(ui_text('%d authorized device(s).',
                '共 %d 台已授权设备。'), [Length(f_devices)]));
        end
        else if op_kind = nc_device_op_rename then
        begin
            if (f_bound_device_id <> '') and
                SameText(target_id, f_bound_device_id) then
            begin
                f_bound_device_name := target_name;
            end;

            f_worker.WaitFor;
            FreeAndNil(f_worker);
            start_operation(nc_device_op_list, target_id, '',
                ui_text('Device renamed. Refreshing...',
                '重命名成功，正在刷新列表...'));
        end
        else if op_kind = nc_device_op_revoke then
        begin
            f_worker.WaitFor;
            FreeAndNil(f_worker);
            start_operation(nc_device_op_list, '', '',
                ui_text('Device revoked. Refreshing...',
                '已撤销该设备凭据，正在刷新列表...'));
        end;
    except
        on err : Exception do
        begin
            set_busy(false, err.Message);
        end;
    end;
end;

procedure Tnc_device_dialog.on_list_select(sender : TObject; item : TListItem;
    selected : Boolean);
var
    dev : Tnc_remote_device_item;
begin
    if Assigned(sender) and Assigned(item) then
    begin
    end;

    if selected and selected_device(dev) then
    begin
        f_name_edit.Text := dev.device_name;
    end;

    update_controls;
end;

procedure Tnc_device_dialog.on_name_change(sender : TObject);
begin
    if Assigned(sender) then
    begin
    end;

    update_controls;
end;

procedure Tnc_device_dialog.on_refresh_click(sender : TObject);
var
    dev : Tnc_remote_device_item;
    keep_id : string;
begin
    if Assigned(sender) then
    begin
    end;

    keep_id := '';

    if selected_device(dev) then
    begin
        keep_id := dev.device_id;
    end;

    start_operation(nc_device_op_list, keep_id, '',
        ui_text('Loading authorized devices...', '正在加载已授权设备...'));
end;

procedure Tnc_device_dialog.on_rename_click(sender : TObject);
var
    dev : Tnc_remote_device_item;
    normalized_name : string;
begin
    if Assigned(sender) then
    begin
    end;

    if not selected_device(dev) then
    begin
        exit;
    end;

    if Trim(f_name_edit.Text) = '' then
    begin
        f_status_label.Caption := ui_text('Enter a non-empty device name.',
            '请输入非空的设备名称。');
        exit;
    end;

    try
        normalized_name := nc_normalize_client_device_name(f_name_edit.Text);
    except
        on err : Exception do
        begin
            f_status_label.Caption := err.Message;
            exit;
        end;
    end;

    start_operation(nc_device_op_rename, dev.device_id, normalized_name,
        ui_text('Saving device name...', '正在保存设备名称...'));
end;

procedure Tnc_device_dialog.on_revoke_click(sender : TObject);
var
    dev : Tnc_remote_device_item;
begin
    if Assigned(sender) then
    begin
    end;

    if (not selected_device(dev)) or is_this_computer(dev) then
    begin
        exit;
    end;

    if MessageDlg(Format(ui_text(
        'Revoke device "%s"? Its saved credential and active sessions will be invalidated immediately, without deleting local files on that device.',
        '确定远程撤销设备“%s”吗？该设备保存的登录凭据与活跃会话将立即失效，但不会删除该设备上的本地文件。'),
        [dev.device_name]), mtConfirmation, [mbYes, mbNo], 0) <> mrYes then
    begin
        exit;
    end;

    start_operation(nc_device_op_revoke, dev.device_id, '',
        ui_text('Revoking device credential...', '正在撤销设备凭据...'));
end;

procedure Tnc_device_dialog.on_web_click(sender : TObject);
var
    lang_code : string;
begin
    if Assigned(sender) then
    begin
    end;

    if f_server_base_url = '' then
    begin
        exit;
    end;

    if f_chinese then
    begin
        lang_code := 'zh';
    end
    else
    begin
        lang_code := 'en';
    end;

    OpenURL(f_server_base_url + '/web/devices?lang=' + lang_code);
end;

procedure Tnc_device_dialog.on_form_close_query(sender : TObject;
    var can_close : Boolean);
begin
    if Assigned(sender) then
    begin
    end;

    cleanup_worker(true);
    can_close := true;
end;

procedure Tnc_device_dialog.DoShow;
begin
    inherited DoShow;
    start_operation(nc_device_op_list, f_bound_device_id, '',
        ui_text('Loading authorized devices...', '正在加载已授权设备...'));
end;

constructor Tnc_device_dialog.create_dialog(form_owner : TCustomForm;
    server_base_url : string; session_token : string; ca_file : string;
    certificate_pin_sha256 : string; proxy_url : string;
    bound_device_id : string; initial_bound_name : string; chinese : Boolean);
var
    body_panel : TPanel;
    column : TListColumn;
    hint_label : TLabel;
    name_label : TLabel;
begin
    inherited CreateNew(form_owner, 1);
    f_chinese := chinese;
    f_server_base_url := server_base_url;
    f_session_token := session_token;
    f_ca_file := ca_file;
    f_certificate_pin_sha256 := certificate_pin_sha256;
    f_proxy_url := proxy_url;
    f_bound_device_id := LowerCase(Trim(bound_device_id));
    f_bound_device_name := initial_bound_name;
    f_session_device_id := '';
    f_devices := nil;
    f_worker := nil;
    f_busy := false;
    OnCloseQuery := @on_form_close_query;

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
    ClientHeight := 406;
    Color := clWindow;
    Font.Name := 'Microsoft YaHei UI';
    Font.Size := 9;
    Caption := ui_text('Authorized Sync Devices', '已授权同步设备');

    body_panel := TPanel.Create(self);
    body_panel.Parent := self;
    body_panel.BevelOuter := bvNone;
    body_panel.SetBounds(20, 16, 600, 374);

    hint_label := TLabel.Create(self);
    hint_label.Parent := body_panel;
    hint_label.SetBounds(0, 0, 600, 38);
    hint_label.WordWrap := true;
    hint_label.Caption := ui_text(
        'Rename devices or remotely revoke lost/retired computers. To unlink this computer, use "Sign out and unlink" on the Account tab.',
        '可重命名已登录设备或远程撤销遗失/停用电脑的凭据。如需解绑当前电脑，请在“账号”页点击“退出登录并解绑”。');

    f_list_view := TListView.Create(self);
    f_list_view.Parent := body_panel;
    f_list_view.SetBounds(0, 44, 600, 202);
    f_list_view.ViewStyle := vsReport;
    f_list_view.ReadOnly := true;
    f_list_view.RowSelect := true;
    f_list_view.HideSelection := false;
    f_list_view.OnSelectItem := @on_list_select;

    column := f_list_view.Columns.Add;
    column.Caption := ui_text('Device name', '设备名称');
    column.Width := 215;
    column := f_list_view.Columns.Add;
    column.Caption := ui_text('Role', '状态');
    column.Width := 115;
    column := f_list_view.Columns.Add;
    column.Caption := ui_text('Last active', '最近活跃');
    column.Width := 135;
    column := f_list_view.Columns.Add;
    column.Caption := ui_text('Device ID', '设备 ID');
    column.Width := 125;

    name_label := TLabel.Create(self);
    name_label.Parent := body_panel;
    name_label.SetBounds(0, 260, 88, 22);
    name_label.Caption := ui_text('Device name', '设备名称');

    f_name_edit := TEdit.Create(self);
    f_name_edit.Parent := body_panel;
    f_name_edit.SetBounds(94, 256, 262, 28);
    f_name_edit.MaxLength := nc_max_client_device_name_bytes;
    f_name_edit.OnChange := @on_name_change;

    f_rename_button := TButton.Create(self);
    f_rename_button.Parent := body_panel;
    f_rename_button.SetBounds(366, 255, 108, 30);
    f_rename_button.Caption := ui_text('Rename', '重命名');
    f_rename_button.OnClick := @on_rename_click;

    f_revoke_button := TButton.Create(self);
    f_revoke_button.Parent := body_panel;
    f_revoke_button.SetBounds(482, 255, 118, 30);
    f_revoke_button.Caption := ui_text('Revoke device', '撤销此设备');
    f_revoke_button.OnClick := @on_revoke_click;

    f_status_label := TLabel.Create(self);
    f_status_label.Parent := body_panel;
    f_status_label.SetBounds(0, 296, 600, 26);
    f_status_label.AutoSize := false;
    f_status_label.Font.Color := clGrayText;

    f_refresh_button := TButton.Create(self);
    f_refresh_button.Parent := body_panel;
    f_refresh_button.SetBounds(0, 336, 110, 34);
    f_refresh_button.Caption := ui_text('Refresh', '刷新');
    f_refresh_button.OnClick := @on_refresh_click;

    f_web_button := TButton.Create(self);
    f_web_button.Parent := body_panel;
    f_web_button.SetBounds(120, 336, 150, 34);
    f_web_button.Caption := ui_text('Open Web page', '打开网页设备页');
    f_web_button.OnClick := @on_web_click;

    f_close_button := TButton.Create(self);
    f_close_button.Parent := body_panel;
    f_close_button.SetBounds(490, 336, 110, 34);
    f_close_button.Caption := ui_text('Close', '关闭');
    f_close_button.ModalResult := mrCancel;
    f_close_button.Default := true;
    f_close_button.Cancel := true;
    ActiveControl := f_close_button;
    update_controls;
end;

destructor Tnc_device_dialog.destroy;
begin
    cleanup_worker(true);
    f_session_token := '';
    inherited Destroy;
end;

procedure nc_show_device_manager_dialog(form_owner : TCustomForm;
    server_base_url : string; session_token : string; ca_file : string;
    certificate_pin_sha256 : string; proxy_url : string;
    bound_device_id : string; chinese : Boolean;
    var updated_bound_device_name : string);
var
    dialog : Tnc_device_dialog;
begin
    dialog := Tnc_device_dialog.create_dialog(form_owner, server_base_url,
        session_token, ca_file, certificate_pin_sha256, proxy_url,
        bound_device_id, updated_bound_device_name, chinese);
    try
        dialog.ShowModal;
        updated_bound_device_name := dialog.bound_device_name;
    finally
        dialog.Free;
    end;
end;

end.
