unit nc_main_form;

{$mode objfpc}{$H+}
{$codepage utf8}

interface

uses
    Classes,
    ComCtrls,
    Controls,
    ExtCtrls,
    Forms,
    Menus,
    StdCtrls,
    nc_client_config,
    nc_http_task,
    nc_remote_browser,
    nc_sync_engine,
    nc_work_queue;

type
    Tnc_main_form = class(TForm)
    private
        f_config : Tnc_client_config;
        f_tasks : TList;
        f_authenticated : Boolean;
        f_auto_login_pending : Boolean;
        f_auto_login_retry_at : QWord;
        f_auto_login_retry_delay_ms : QWord;
        f_busy : Boolean;
        f_closing : Boolean;
        f_certificate_retry_kind : Tnc_http_task_kind;
        f_certificate_retry_pending : Boolean;
        f_certificate_review_required : Boolean;
        f_certificate_verification_error : string;
        f_device_token : string;
        f_endpoint_update_pending : Boolean;
        f_endpoint_reauth_after_health : Boolean;
        f_exit_requested : Boolean;
        { Number of dialogs currently running their own message loop. The
          sync timer does no work while one is open, so its handlers cannot
          re-enter the code that opened the dialog. }
        f_modal_depth : Integer;
        { A shutdown request that arrived while a dialog was open; it is
          carried out once the dialog has returned. }
        f_shutdown_pending : Boolean;
        f_last_notification_at : QWord;
        f_last_notification_key : string;
        f_session_token : string;
        f_sync_engine : Tnc_sync_engine;
        { Stopped engines that are still finishing a transfer or hash. They
          are freed from the timer once their thread has exited, so the UI
          never waits for network or disk work. }
        f_retiring_engines : TList;
        f_sync_start_pending : Boolean;
        f_sync_paused : Boolean;
        f_sync_refresh_pending : Boolean;
        f_sync_status_code : Integer;
        f_sync_timer : TTimer;
        f_pending_account_id : string;
        f_pending_binding_active : Boolean;
        f_pending_binding_id : string;
        f_pending_certificate_pin_sha256 : string;
        f_pending_device_id : string;
        f_pending_device_token : string;
        f_pending_folder : string;
        f_pending_instance_id : string;
        f_pending_username : string;
        f_reauth_required : Boolean;
        f_unbind_pending : Boolean;
        f_updating_binding_ui : Boolean;
        f_files_directory : string;
        f_files_loaded : Boolean;
        f_files_total_count : Integer;
        f_remote_entries : Tnc_remote_entries;

        f_header_panel : TPanel;
        f_logo_image : TImage;
        f_language_panel : TPanel;
        f_connection_label : TLabel;
        f_sync_status_label : TLabel;
        f_version_label : TLabel;
        f_language_combo : TComboBox;
        f_website_link : TStaticText;
        f_page_control : TPageControl;
        f_login_tab : TTabSheet;
        f_files_tab : TTabSheet;
        f_settings_tab : TTabSheet;
        f_filters_tab : TTabSheet;
        f_activity_tab : TTabSheet;

        f_server_label : TLabel;
        f_username_label : TLabel;
        f_password_label : TLabel;
        f_server_edit : TEdit;
        f_username_edit : TEdit;
        f_password_edit : TEdit;
        f_unlink_button : TButton;
        f_test_button : TButton;
        f_login_button : TButton;
        f_login_status_label : TLabel;

        f_refresh_button : TButton;
        f_files_up_button : TButton;
        f_files_path_label : TLabel;
        f_files_summary_label : TLabel;
        f_file_list : TListView;

        f_folder_label : TLabel;
        f_device_name_label : TLabel;
        f_proxy_label : TLabel;
        f_folder_edit : TEdit;
        f_device_name_edit : TEdit;
        f_proxy_edit : TEdit;
        f_browse_button : TButton;
        f_save_button : TButton;
        f_devices_button : TButton;
        f_startup_check : TCheckBox;
        f_settings_status_label : TLabel;

        f_filter_kind_combo : TComboBox;
        f_filter_pattern_edit : TEdit;
        f_filter_list : TListBox;
        f_add_filter_button : TButton;
        f_remove_filter_button : TButton;

        f_queue_panel : TPanel;
        f_queue_header_panel : TPanel;
        f_queue_summary_label : TLabel;
        f_queue_details_button : TButton;
        f_queue_retry_button : TButton;
        f_queue_cancel_button : TButton;
        f_queue_ignore_button : TButton;
        f_queue_list : TListView;
        f_activity_splitter : TSplitter;
        f_activity_memo : TMemo;
        f_queue_items : Tnc_work_item_snapshots;
        f_queue_total_count : Integer;
        f_last_queue_revision : QWord;
        f_last_queue_countdown_tick : QWord;

        f_tray_icon : TTrayIcon;
        f_tray_menu : TPopupMenu;
        f_tray_open_item : TMenuItem;
        f_tray_scan_item : TMenuItem;
        f_tray_pause_item : TMenuItem;
        f_tray_web_item : TMenuItem;
        f_tray_exit_item : TMenuItem;

        procedure append_activity(message : string);
        procedure browse_folder(sender : TObject);
        procedure build_activity_tab;
        procedure build_files_tab;
        procedure build_filters_tab;
        procedure build_header;
        procedure build_login_tab;
        procedure build_settings_tab;
        procedure build_tray;
        procedure build_ui;
        procedure cleanup_delivered_tasks;
        procedure complete_local_unbind;
        function current_ca_file : string;
        function current_certificate_pin_sha256 : string;
        procedure configure_form_label(label_control : TLabel;
            top_position : Integer);
        procedure drain_sync_events;
        function directory_entries_url : string;
        function form_label_width(label_control : TLabel) : Integer;
        function health_url : string;
        function device_issue_url : string;
        function device_refresh_url : string;
        function device_rename_url : string;
        function device_revoke_url : string;
        procedure invalidate_device_credential;
        function is_cn : Boolean;
        function item_is_filtered(relative_path : string;
            is_directory : Boolean) : Boolean;
        procedure layout_header_status;
        procedure layout_tabs;
        procedure load_config;
        procedure migrate_bound_ca_file;
        procedure parse_remote_directory(content : RawByteString);
        procedure position_form_label(label_control : TLabel;
            field_left : Integer; top_position : Integer);
        procedure persist_filters;
        procedure persist_pending_certificate_pin;
        procedure remove_legacy_credentials;
        procedure render_remote_entries;
        procedure request_complete(task : Tnc_http_task);
        procedure schedule_auto_login_retry;
        function server_base_url : string;
        function shell_icon_index(file_name : string;
            is_directory : Boolean) : Integer;
        function login_url : string;
        procedure set_authenticated(value : Boolean);
        procedure update_binding_ui;
        procedure set_busy(value : Boolean);
        procedure set_sync_status(status_code : Integer);
        procedure start_sync;
        procedure start_request(kind : Tnc_http_task_kind; url : string;
            needs_session : Boolean);
        procedure start_device_request(kind : Tnc_http_task_kind);
        procedure start_certificate_probe(retry_kind : Tnc_http_task_kind;
            verification_error : string);
        procedure stop_sync;
        procedure reap_retired_engines(wait : Boolean);
        procedure show_main_window;
        procedure show_tray_notification(notification_key : string;
            title : string; message : string; flags : TBalloonFlags);
        procedure restore_saved_binding;
        function ui_text(en_text : string; cn_text : string) : string;
        procedure update_file_navigation;
        procedure update_language;
        procedure update_queue_buttons;
        procedure refresh_work_queue_ui(force : Boolean);
        function format_work_kind(kind : Tnc_work_item_kind) : string;
        function format_work_state(state : Tnc_work_item_state) : string;
        function format_work_progress(
            const item : Tnc_work_item_snapshot) : string;
        function format_work_details(const item : Tnc_work_item_snapshot;
            now_unix : Int64) : string;
        function selected_work_item(
            out item : Tnc_work_item_snapshot) : Boolean;
        procedure update_tray;
        function web_url : string;

        procedure on_add_filter_click(sender : TObject);
        procedure on_credentials_change(sender : TObject);
        procedure on_unlink_click(sender : TObject);
        procedure on_file_list_dbl_click(sender : TObject);
        procedure on_files_up_click(sender : TObject);
        procedure on_form_close(sender : TObject; var close_action : TCloseAction);
        procedure on_form_resize(sender : TObject);
        procedure on_language_change(sender : TObject);
        procedure on_login_click(sender : TObject);
        procedure on_query_end_session(var cancel : Boolean);
        procedure on_end_session(sender : TObject);
        procedure show_error_dialog(message_text : string);
        function show_confirm_dialog(message_text : string) : Boolean;
        procedure cancel_modal_forms;
        function confirm_certificate(task : Tnc_http_task) : Boolean;
        function confirm_mass_deletion(delete_count : Integer;
            baseline_count : Integer) : Integer;
        procedure on_refresh_click(sender : TObject);
        procedure on_remove_filter_click(sender : TObject);
        procedure on_queue_select_item(sender : TObject; item : TListItem;
            selected : Boolean);
        procedure on_queue_details_click(sender : TObject);
        procedure on_queue_retry_click(sender : TObject);
        procedure on_queue_cancel_click(sender : TObject);
        procedure on_queue_ignore_click(sender : TObject);
        procedure on_manage_devices_click(sender : TObject);
        procedure on_save_settings_click(sender : TObject);
        procedure on_sync_timer(sender : TObject);
        procedure on_test_click(sender : TObject);
        procedure on_tray_exit_click(sender : TObject);
        procedure on_tray_open_click(sender : TObject);
        procedure on_tray_pause_click(sender : TObject);
        procedure on_tray_scan_click(sender : TObject);
        procedure on_tray_web_click(sender : TObject);
        procedure on_website_click(sender : TObject);
        procedure on_website_mouse_enter(sender : TObject);
        procedure on_website_mouse_leave(sender : TObject);
    public
        constructor create(the_owner : TComponent); override;
        destructor destroy; override;
    end;

var
    nc_client_main_form : Tnc_main_form;
    nc_client_config_path : string = '';

implementation

uses
    DateUtils,
    Dialogs,
    fpjson,
    Graphics,
    jsonparser,
    LCLIntf,
    SysUtils,
    synacode,
    nc_auth_protocol,
    nc_certificate_dialog,
    nc_delete_confirm_dialog,
    nc_device_dialog,
    nc_errors,
    nc_file_ops,
    nc_filter_rules,
    nc_http_client,
    nc_managed_folder,
    nc_path_rules,
    nc_secure_credentials,
    nc_single_instance,
    nc_version,
    nc_work_item_dialog
    {$IFDEF WINDOWS}
    , CommCtrl
    , ShellApi
    , Windows
    {$ENDIF}
    ;

const
    nc_sync_ui_inactive = 0;
    nc_sync_ui_starting = 1;
    nc_sync_ui_running = 2;
    nc_sync_ui_error = 3;
    nc_sync_ui_conflict = 4;
    nc_sync_ui_paused = 5;
    nc_sync_ui_reconnecting = 6;
    nc_auto_login_initial_retry_ms = 15000;
    nc_auto_login_max_retry_ms = 300000;
    nc_notification_throttle_ms = 300000;
    nc_form_label_left = 0;
    nc_form_field_left = 148;
    nc_form_field_width = 468;
    nc_page_horizontal_margin = 16;
    nc_control_horizontal_gap = 12;
    nc_side_button_width = 105;
    nc_window_outer_height = 500;
    nc_ui_font_name = 'Microsoft YaHei UI';
    nc_project_website = 'https://www.lazync.org';

constructor Tnc_main_form.create(the_owner : TComponent);
begin
    inherited Create(the_owner);
    f_tasks := TList.Create;
    f_config := Tnc_client_config.create(nc_client_config_path);
    f_authenticated := false;
    f_auto_login_pending := false;
    f_auto_login_retry_at := 0;
    f_auto_login_retry_delay_ms := nc_auto_login_initial_retry_ms;
    f_busy := false;
    f_closing := false;
    f_queue_items := nil;
    f_queue_total_count := 0;
    f_last_queue_revision := 0;
    f_last_queue_countdown_tick := 0;
    f_certificate_retry_kind := nc_http_task_health;
    f_certificate_retry_pending := false;
    f_certificate_review_required := false;
    f_certificate_verification_error := '';
    f_device_token := '';
    f_endpoint_update_pending := false;
    f_endpoint_reauth_after_health := false;
    f_exit_requested := false;
    f_modal_depth := 0;
    f_shutdown_pending := false;
    f_last_notification_at := 0;
    f_last_notification_key := '';
    f_session_token := '';
    f_sync_engine := nil;
    f_retiring_engines := TList.Create;
    f_sync_start_pending := false;
    f_sync_paused := false;
    f_sync_refresh_pending := false;
    f_sync_status_code := nc_sync_ui_inactive;
    f_pending_account_id := '';
    f_pending_binding_active := false;
    f_pending_binding_id := '';
    f_pending_certificate_pin_sha256 := '';
    f_pending_device_id := '';
    f_pending_device_token := '';
    f_pending_folder := '';
    f_pending_instance_id := '';
    f_pending_username := '';
    f_reauth_required := false;
    f_unbind_pending := false;
    f_updating_binding_ui := false;
    f_files_directory := '';
    f_files_loaded := false;
    f_files_total_count := 0;
    f_remote_entries := nil;
    build_ui;
    f_sync_timer := TTimer.Create(self);
    f_sync_timer.Enabled := false;
    f_sync_timer.Interval := 500;
    f_sync_timer.OnTimer := @on_sync_timer;
    load_config;
    update_language;
    set_authenticated(false);
    restore_saved_binding;
    if f_config.has_binding then
    begin
        f_page_control.ActivePage := f_files_tab;
    end;
    Application.OnQueryEndSession := @on_query_end_session;
    Application.OnEndSession := @on_end_session;
    f_sync_timer.Enabled := true;
end;

destructor Tnc_main_form.destroy;
var
    index : Integer;
    task : Tnc_http_task;
begin
    f_closing := true;
    Application.OnQueryEndSession := nil;
    Application.OnEndSession := nil;

    if Assigned(f_tray_icon) then
    begin
        f_tray_icon.Visible := false;
    end;

    if Assigned(f_password_edit) then
    begin
        f_password_edit.OnChange := nil;
        f_password_edit.Text := '';
    end;

    f_session_token := '';
    f_device_token := '';
    f_pending_device_token := '';
    f_pending_certificate_pin_sha256 := '';
    f_certificate_verification_error := '';

    if Assigned(f_sync_timer) then
    begin
        f_sync_timer.Enabled := false;
    end;

    if Assigned(f_sync_engine) then
    begin
        f_sync_engine.Terminate;
        FreeAndNil(f_sync_engine);
    end;

    if Assigned(f_retiring_engines) then
    begin
        reap_retired_engines(true);
        FreeAndNil(f_retiring_engines);
    end;

    if Assigned(f_tasks) then
    begin
        for index := 0 to f_tasks.Count - 1 do
        begin
            task := Tnc_http_task(f_tasks[index]);
            task.Terminate;
        end;

        for index := 0 to f_tasks.Count - 1 do
        begin
            task := Tnc_http_task(f_tasks[index]);
            task.WaitFor;
            TThread.RemoveQueuedEvents(task);
            task.Free;
        end;
    end;

    f_tasks.Free;
    f_config.Free;
    inherited Destroy;
end;

procedure Tnc_main_form.build_ui;
begin
    Caption := 'Lazync Client';
    BorderStyle := bsSingle;
    BorderIcons := [biSystemMenu, biMinimize];
    Width := 820;
    Height := nc_window_outer_height;
    {$IFDEF WINDOWS}
    Height := nc_window_outer_height - GetSystemMetrics(SM_CYCAPTION) -
        GetSystemMetrics(SM_CYFIXEDFRAME) * 2;
    {$ENDIF}
    Position := poScreenCenter;
    Color := $00f6f7f8;
    Font.Name := nc_ui_font_name;
    Font.Size := 9;
    OnClose := @on_form_close;
    Icon.Assign(Application.Icon);

    build_header;

    f_page_control := TPageControl.Create(self);
    f_page_control.Parent := self;
    f_page_control.Align := alClient;
    f_page_control.BorderSpacing.Around := 14;
    f_page_control.Font.Name := nc_ui_font_name;
    f_page_control.Font.Size := 9;

    f_login_tab := TTabSheet.Create(self);
    f_login_tab.PageControl := f_page_control;
    f_files_tab := TTabSheet.Create(self);
    f_files_tab.PageControl := f_page_control;
    f_settings_tab := TTabSheet.Create(self);
    f_settings_tab.PageControl := f_page_control;
    f_filters_tab := TTabSheet.Create(self);
    f_filters_tab.PageControl := f_page_control;
    f_activity_tab := TTabSheet.Create(self);
    f_activity_tab.PageControl := f_page_control;

    build_login_tab;
    build_files_tab;
    build_settings_tab;
    build_filters_tab;
    build_activity_tab;
    build_tray;
    OnResize := @on_form_resize;
    on_form_resize(self);
end;

procedure Tnc_main_form.build_header;
var
    logo_path : string;
    logo_png : TPortableNetworkGraphic;
begin
    f_header_panel := TPanel.Create(self);
    f_header_panel.Parent := self;
    f_header_panel.Align := alTop;
    f_header_panel.Height := 70;
    f_header_panel.BevelOuter := bvNone;
    f_header_panel.Color := $00ffffff;

    f_logo_image := TImage.Create(self);
    f_logo_image.Parent := f_header_panel;
    f_logo_image.SetBounds(14, 8, 180, 53);
    f_logo_image.Center := true;
    f_logo_image.Proportional := false;
    f_logo_image.Stretch := false;

    logo_path := nc_join_path(ExtractFileDir(ParamStr(0)),
        'lazync-client-logo.png');

    if FileExists(logo_path) then
    begin
        logo_png := TPortableNetworkGraphic.Create;
        try
            logo_png.LoadFromFile(logo_path);
            f_logo_image.Picture.Assign(logo_png);
        finally
            logo_png.Free;
        end;
    end
    else if Assigned(Application.Icon) then
    begin
        f_logo_image.Proportional := true;
        f_logo_image.Stretch := true;
        f_logo_image.AntialiasingMode := amOn;
        f_logo_image.Picture.Icon.Assign(Application.Icon);
    end;

    f_connection_label := TLabel.Create(self);
    f_connection_label.Parent := f_header_panel;
    f_connection_label.Left := 300;
    f_connection_label.Top := 42;
    f_connection_label.Font.Color := clGrayText;

    f_sync_status_label := TLabel.Create(self);
    f_sync_status_label.Parent := f_header_panel;
    f_sync_status_label.Left := 380;
    f_sync_status_label.Top := 42;
    f_sync_status_label.Font.Color := clGrayText;

    f_version_label := TLabel.Create(self);
    f_version_label.Parent := f_header_panel;
    f_version_label.Left := 212;
    f_version_label.Top := 43;
    f_version_label.Caption := 'v' + nc_version_text;
    f_version_label.Font.Size := 8;
    f_version_label.Font.Color := clGrayText;

    f_language_panel := TPanel.Create(self);
    f_language_panel.Parent := f_header_panel;
    f_language_panel.Align := alRight;
    f_language_panel.Width := 184;
    f_language_panel.BevelOuter := bvNone;
    f_language_panel.Color := $00ffffff;

    f_language_combo := TComboBox.Create(self);
    f_language_combo.Parent := f_language_panel;
    f_language_combo.SetBounds(10, 8, 150, 30);
    f_language_combo.Style := csDropDownList;
    f_language_combo.Items.Add('English');
    f_language_combo.Items.Add('中文');
    f_language_combo.OnChange := @on_language_change;

    f_website_link := TStaticText.Create(self);
    f_website_link.Parent := f_language_panel;
    f_website_link.SetBounds(10, 42, 150, 18);
    f_website_link.AutoSize := false;
    f_website_link.Alignment := taRightJustify;
    f_website_link.BorderStyle := sbsNone;
    f_website_link.Transparent := true;
    f_website_link.Caption := nc_project_website;
    f_website_link.Font.Color := clHotLight;
    f_website_link.Font.Style := [fsUnderline];
    f_website_link.Cursor := crHandPoint;
    f_website_link.ShowHint := true;
    f_website_link.OnClick := @on_website_click;
    f_website_link.OnMouseEnter := @on_website_mouse_enter;
    f_website_link.OnMouseLeave := @on_website_mouse_leave;
end;

procedure Tnc_main_form.configure_form_label(label_control : TLabel;
    top_position : Integer);
begin
    label_control.Left := nc_form_label_left;
    label_control.Top := top_position;
    label_control.AutoSize := false;
    label_control.Alignment := taLeftJustify;
end;

function Tnc_main_form.form_label_width(label_control : TLabel) : Integer;
begin
    Canvas.Font.Assign(label_control.Font);
    result := Canvas.TextWidth(label_control.Caption);
end;

procedure Tnc_main_form.position_form_label(label_control : TLabel;
    field_left : Integer; top_position : Integer);
var
    text_width : Integer;
begin
    text_width := form_label_width(label_control);
    label_control.SetBounds(field_left - nc_control_horizontal_gap -
        text_width, top_position, text_width, 30);
    label_control.Layout := tlCenter;
end;

procedure Tnc_main_form.layout_header_status;
var
    connection_width : Integer;
    sync_width : Integer;
    version_width : Integer;
begin
    if (not Assigned(f_connection_label)) or
        (not Assigned(f_sync_status_label)) or
        (not Assigned(f_version_label)) then
    begin
        exit;
    end;

    Canvas.Font.Assign(f_version_label.Font);
    version_width := Canvas.TextWidth(f_version_label.Caption) + 2;
    Canvas.Font.Assign(f_connection_label.Font);
    connection_width := Canvas.TextWidth(f_connection_label.Caption) + 2;
    Canvas.Font.Assign(f_sync_status_label.Font);
    sync_width := Canvas.TextWidth(f_sync_status_label.Caption) + 2;
    f_version_label.AutoSize := false;
    f_connection_label.AutoSize := false;
    f_sync_status_label.AutoSize := false;
    f_version_label.SetBounds(212, 43, version_width, 18);
    f_connection_label.SetBounds(f_version_label.Left + version_width + 20,
        42, connection_width, 18);
    f_sync_status_label.SetBounds(f_connection_label.Left + connection_width +
        16, 42, sync_width, 18);
end;

procedure Tnc_main_form.layout_tabs;
var
    action_top : Integer;
    button_group_left : Integer;
    button_group_width : Integer;
    content_height : Integer;
    content_width : Integer;
    control_height : Integer;
    control_left : Integer;
    control_width : Integer;
    field_left : Integer;
    folder_top : Integer;
    label_width : Integer;
    path_left : Integer;
    right_edge : Integer;
    side_control_left : Integer;
begin
    if (not Assigned(f_login_tab)) or
        (f_login_tab.ClientWidth <= nc_page_horizontal_margin * 2) then
    begin
        exit;
    end;

    label_width := form_label_width(f_server_label);
    if form_label_width(f_username_label) > label_width then
    begin
        label_width := form_label_width(f_username_label);
    end;
    if form_label_width(f_password_label) > label_width then
    begin
        label_width := form_label_width(f_password_label);
    end;
    if form_label_width(f_folder_label) > label_width then
    begin
        label_width := form_label_width(f_folder_label);
    end;

    field_left := nc_page_horizontal_margin + label_width +
        nc_control_horizontal_gap;
    right_edge := f_login_tab.ClientWidth - nc_page_horizontal_margin;
    side_control_left := right_edge - nc_side_button_width;

    position_form_label(f_server_label, field_left, 20);
    position_form_label(f_username_label, field_left, 58);

    f_server_edit.SetBounds(field_left, 20, right_edge - field_left, 30);
    f_username_edit.SetBounds(field_left, 58, right_edge - field_left, 30);

    f_password_edit.SetBounds(field_left, 96,
        right_edge - field_left, 30);
    folder_top := 96;
    if f_password_label.Visible then
    begin
        position_form_label(f_password_label, field_left, 96);
        folder_top := 134;
    end;

    position_form_label(f_folder_label, field_left, folder_top);
    f_folder_edit.SetBounds(field_left, folder_top,
        side_control_left - nc_control_horizontal_gap - field_left, 30);
    f_browse_button.SetBounds(side_control_left, folder_top - 1,
        nc_side_button_width, 32);

    button_group_width := 0;
    if f_test_button.Visible then
    begin
        button_group_width := 140;
    end;
    if f_login_button.Visible then
    begin
        if button_group_width > 0 then
        begin
            Inc(button_group_width, nc_control_horizontal_gap);
        end;
        Inc(button_group_width, 140);
    end;
    if f_unlink_button.Visible then
    begin
        if button_group_width > 0 then
        begin
            Inc(button_group_width, nc_control_horizontal_gap);
        end;
        Inc(button_group_width, 190);
    end;

    button_group_left := (f_login_tab.ClientWidth - button_group_width) div 2;
    control_left := button_group_left;
    action_top := folder_top + 50;
    if f_test_button.Visible then
    begin
        f_test_button.SetBounds(control_left, action_top, 140, 34);
        Inc(control_left, 140 + nc_control_horizontal_gap);
    end;
    if f_login_button.Visible then
    begin
        f_login_button.SetBounds(control_left, action_top, 140, 34);
        Inc(control_left, 140 + nc_control_horizontal_gap);
    end;
    if f_unlink_button.Visible then
    begin
        f_unlink_button.SetBounds(control_left, action_top, 190, 34);
    end;
    f_login_status_label.Left := field_left;
    f_login_status_label.Top := action_top + 46;
    f_login_status_label.Width := right_edge - field_left;
    f_login_status_label.Height := 50;

    label_width := form_label_width(f_device_name_label);
    if form_label_width(f_proxy_label) > label_width then
    begin
        label_width := form_label_width(f_proxy_label);
    end;
    field_left := nc_page_horizontal_margin + label_width +
        nc_control_horizontal_gap;
    right_edge := f_settings_tab.ClientWidth - nc_page_horizontal_margin;

    position_form_label(f_device_name_label, field_left, 20);
    f_device_name_edit.SetBounds(field_left, 20, right_edge - field_left, 30);
    position_form_label(f_proxy_label, field_left, 58);
    f_proxy_edit.SetBounds(field_left, 58, right_edge - field_left, 30);
    control_width := 0;
    control_height := 0;
    f_startup_check.GetPreferredSize(control_width, control_height);
    f_startup_check.AutoSize := false;
    f_startup_check.SetBounds(field_left, 98 +
        (28 - control_height) div 2, control_width, control_height);
    f_save_button.SetBounds(field_left, 140, 160, 34);
    f_devices_button.SetBounds(field_left + 172, 140, 180, 34);
    f_settings_status_label.SetBounds(field_left, 188,
        right_edge - field_left, 54);

    right_edge := f_files_tab.ClientWidth - nc_page_horizontal_margin;
    content_width := right_edge - nc_page_horizontal_margin;
    f_files_up_button.Left := nc_page_horizontal_margin;
    f_refresh_button.Left := nc_page_horizontal_margin + 52;
    path_left := nc_page_horizontal_margin + 176;
    f_files_path_label.SetBounds(path_left, 18,
        right_edge - path_left, 34);
    f_files_summary_label.SetBounds(nc_page_horizontal_margin, 62,
        content_width, 22);
    content_height := f_files_tab.ClientHeight - 88 -
        nc_page_horizontal_margin;
    f_file_list.SetBounds(nc_page_horizontal_margin, 88,
        content_width, content_height);

    right_edge := f_filters_tab.ClientWidth - nc_page_horizontal_margin;
    content_width := right_edge - nc_page_horizontal_margin;
    f_filter_kind_combo.Left := nc_page_horizontal_margin;
    path_left := nc_page_horizontal_margin + 184;
    f_remove_filter_button.Left := right_edge -
        f_remove_filter_button.Width;
    f_add_filter_button.Left := f_remove_filter_button.Left -
        nc_control_horizontal_gap - f_add_filter_button.Width;
    f_filter_pattern_edit.SetBounds(path_left, 18,
        f_add_filter_button.Left - nc_control_horizontal_gap - path_left,
        30);
    content_height := f_filters_tab.ClientHeight - 66 -
        nc_page_horizontal_margin;
    f_filter_list.SetBounds(nc_page_horizontal_margin, 66,
        content_width, content_height);

    if Assigned(f_queue_header_panel) and
        (f_queue_header_panel.ClientWidth > 400) then
    begin
        right_edge := f_queue_header_panel.ClientWidth;
        f_queue_ignore_button.SetBounds(right_edge - 84, 2, 84, 30);
        f_queue_cancel_button.SetBounds(
            f_queue_ignore_button.Left - 8 - 84, 2, 84, 30);
        f_queue_retry_button.SetBounds(
            f_queue_cancel_button.Left - 8 - 96, 2, 96, 30);
        f_queue_details_button.SetBounds(
            f_queue_retry_button.Left - 8 - 88, 2, 88, 30);
        f_queue_summary_label.SetBounds(0, 7,
            f_queue_details_button.Left - 10, 22);
    end;
end;

procedure Tnc_main_form.build_login_tab;
begin
    f_server_label := TLabel.Create(self);
    f_server_label.Parent := f_login_tab;
    configure_form_label(f_server_label, 20);

    f_server_edit := TEdit.Create(self);
    f_server_edit.Parent := f_login_tab;
    f_server_edit.SetBounds(nc_form_field_left, 20,
        nc_form_field_width, 30);
    f_server_edit.Anchors := [akLeft, akTop, akRight];
    f_server_edit.OnChange := @on_credentials_change;

    f_username_label := TLabel.Create(self);
    f_username_label.Parent := f_login_tab;
    configure_form_label(f_username_label, 58);

    f_username_edit := TEdit.Create(self);
    f_username_edit.Parent := f_login_tab;
    f_username_edit.SetBounds(nc_form_field_left, 58,
        nc_form_field_width, 30);
    f_username_edit.Anchors := [akLeft, akTop, akRight];
    f_username_edit.OnChange := @on_credentials_change;

    f_password_label := TLabel.Create(self);
    f_password_label.Parent := f_login_tab;
    configure_form_label(f_password_label, 96);

    f_password_edit := TEdit.Create(self);
    f_password_edit.Parent := f_login_tab;
    f_password_edit.SetBounds(nc_form_field_left, 96,
        nc_form_field_width, 30);
    f_password_edit.Anchors := [akLeft, akTop, akRight];
    f_password_edit.PasswordChar := '*';
    f_password_edit.OnChange := @on_credentials_change;

    f_folder_label := TLabel.Create(self);
    f_folder_label.Parent := f_login_tab;
    configure_form_label(f_folder_label, 134);

    f_folder_edit := TEdit.Create(self);
    f_folder_edit.Parent := f_login_tab;
    f_folder_edit.SetBounds(nc_form_field_left, 134,
        nc_form_field_width, 30);
    f_folder_edit.Anchors := [akLeft, akTop, akRight];
    f_folder_edit.OnChange := @on_credentials_change;

    f_browse_button := TButton.Create(self);
    f_browse_button.Parent := f_login_tab;
    f_browse_button.SetBounds(628, 133, 105, 32);
    f_browse_button.Anchors := [akTop, akRight];
    f_browse_button.OnClick := @browse_folder;

    f_test_button := TButton.Create(self);
    f_test_button.Parent := f_login_tab;
    f_test_button.SetBounds(nc_form_field_left, 184, 140, 34);
    f_test_button.OnClick := @on_test_click;

    f_login_button := TButton.Create(self);
    f_login_button.Parent := f_login_tab;
    f_login_button.SetBounds(300, 184, 140, 34);
    f_login_button.Default := true;
    f_login_button.OnClick := @on_login_click;

    f_unlink_button := TButton.Create(self);
    f_unlink_button.Parent := f_login_tab;
    f_unlink_button.SetBounds(452, 184, 190, 34);
    f_unlink_button.OnClick := @on_unlink_click;

    f_login_status_label := TLabel.Create(self);
    f_login_status_label.Parent := f_login_tab;
    f_login_status_label.Anchors := [akLeft, akTop, akRight];
    f_login_status_label.AutoSize := false;
    f_login_status_label.WordWrap := true;
    f_login_status_label.SetBounds(nc_form_field_left, 268, 600, 50);
end;

procedure Tnc_main_form.build_files_tab;
var
    column : TListColumn;
begin
    f_files_up_button := TButton.Create(self);
    f_files_up_button.Parent := f_files_tab;
    f_files_up_button.SetBounds(18, 18, 42, 34);
    f_files_up_button.Caption := '↑';
    f_files_up_button.ShowHint := true;
    f_files_up_button.OnClick := @on_files_up_click;

    f_refresh_button := TButton.Create(self);
    f_refresh_button.Parent := f_files_tab;
    f_refresh_button.SetBounds(70, 18, 108, 34);
    f_refresh_button.OnClick := @on_refresh_click;

    f_files_path_label := TLabel.Create(self);
    f_files_path_label.Parent := f_files_tab;
    f_files_path_label.SetBounds(194, 18, 560, 34);
    f_files_path_label.Anchors := [akLeft, akTop, akRight];
    f_files_path_label.AutoSize := false;
    f_files_path_label.Layout := tlCenter;
    f_files_path_label.Font.Style := [fsBold];
    f_files_path_label.ShowHint := true;

    f_files_summary_label := TLabel.Create(self);
    f_files_summary_label.Parent := f_files_tab;
    f_files_summary_label.SetBounds(18, 62, 736, 22);
    f_files_summary_label.Anchors := [akLeft, akTop, akRight];
    f_files_summary_label.AutoSize := false;
    f_files_summary_label.Font.Color := clGrayText;

    f_file_list := TListView.Create(self);
    f_file_list.Parent := f_files_tab;
    f_file_list.SetBounds(18, 88, 736, 418);
    f_file_list.Anchors := [akLeft, akTop, akRight, akBottom];
    f_file_list.ViewStyle := vsReport;
    f_file_list.ReadOnly := true;
    f_file_list.RowSelect := true;
    f_file_list.HideSelection := false;
    f_file_list.GridLines := false;
    f_file_list.Font.Name := nc_ui_font_name;
    f_file_list.Font.Size := 9;
    f_file_list.OnDblClick := @on_file_list_dbl_click;

    column := f_file_list.Columns.Add;
    column.Caption := 'Name';
    column.Width := 430;
    column := f_file_list.Columns.Add;
    column.Caption := 'Size';
    column.Width := 110;
    column.Alignment := taRightJustify;
    column := f_file_list.Columns.Add;
    column.Caption := 'Modified';
    column.Width := 170;
end;

procedure Tnc_main_form.build_settings_tab;
begin
    f_device_name_label := TLabel.Create(self);
    f_device_name_label.Parent := f_settings_tab;
    configure_form_label(f_device_name_label, 20);

    f_device_name_edit := TEdit.Create(self);
    f_device_name_edit.Parent := f_settings_tab;
    f_device_name_edit.SetBounds(nc_form_field_left, 20,
        nc_form_field_width, 30);
    f_device_name_edit.Anchors := [akLeft, akTop, akRight];
    f_device_name_edit.MaxLength := nc_max_client_device_name_bytes;

    f_proxy_label := TLabel.Create(self);
    f_proxy_label.Parent := f_settings_tab;
    configure_form_label(f_proxy_label, 58);

    f_proxy_edit := TEdit.Create(self);
    f_proxy_edit.Parent := f_settings_tab;
    f_proxy_edit.SetBounds(nc_form_field_left, 58,
        nc_form_field_width, 30);
    f_proxy_edit.Anchors := [akLeft, akTop, akRight];
    f_proxy_edit.OnChange := @on_credentials_change;

    f_startup_check := TCheckBox.Create(self);
    f_startup_check.Parent := f_settings_tab;
    f_startup_check.SetBounds(nc_form_field_left, 98, 520, 28);
    f_startup_check.AutoSize := true;

    f_save_button := TButton.Create(self);
    f_save_button.Parent := f_settings_tab;
    f_save_button.SetBounds(nc_form_field_left, 140, 160, 34);
    f_save_button.OnClick := @on_save_settings_click;

    f_devices_button := TButton.Create(self);
    f_devices_button.Parent := f_settings_tab;
    f_devices_button.SetBounds(nc_form_field_left + 172, 140, 180, 34);
    f_devices_button.Enabled := false;
    f_devices_button.OnClick := @on_manage_devices_click;

    f_settings_status_label := TLabel.Create(self);
    f_settings_status_label.Parent := f_settings_tab;
    f_settings_status_label.Anchors := [akLeft, akTop, akRight];
    f_settings_status_label.AutoSize := false;
    f_settings_status_label.WordWrap := true;
    f_settings_status_label.SetBounds(nc_form_field_left, 188, 600, 54);
end;

procedure Tnc_main_form.build_filters_tab;
begin
    f_filter_kind_combo := TComboBox.Create(self);
    f_filter_kind_combo.Parent := f_filters_tab;
    f_filter_kind_combo.SetBounds(18, 18, 170, 30);
    f_filter_kind_combo.Style := csDropDownList;
    f_filter_kind_combo.Items.Add('file');
    f_filter_kind_combo.Items.Add('directory');
    f_filter_kind_combo.Items.Add('glob');
    f_filter_kind_combo.Items.Add('extension');
    f_filter_kind_combo.ItemIndex := 2;

    f_filter_pattern_edit := TEdit.Create(self);
    f_filter_pattern_edit.Parent := f_filters_tab;
    f_filter_pattern_edit.SetBounds(202, 18, 330, 30);
    f_filter_pattern_edit.Anchors := [akLeft, akTop, akRight];
    f_filter_pattern_edit.Text := '**/.git/**';

    f_add_filter_button := TButton.Create(self);
    f_add_filter_button.Parent := f_filters_tab;
    f_add_filter_button.SetBounds(546, 17, 98, 32);
    f_add_filter_button.Anchors := [akTop, akRight];
    f_add_filter_button.OnClick := @on_add_filter_click;

    f_remove_filter_button := TButton.Create(self);
    f_remove_filter_button.Parent := f_filters_tab;
    f_remove_filter_button.SetBounds(656, 17, 98, 32);
    f_remove_filter_button.Anchors := [akTop, akRight];
    f_remove_filter_button.OnClick := @on_remove_filter_click;

    f_filter_list := TListBox.Create(self);
    f_filter_list.Parent := f_filters_tab;
    f_filter_list.SetBounds(18, 66, 736, 440);
    f_filter_list.Anchors := [akLeft, akTop, akRight, akBottom];
end;

procedure Tnc_main_form.build_activity_tab;
var
    column : TListColumn;
begin
    f_queue_panel := TPanel.Create(self);
    f_queue_panel.Parent := f_activity_tab;
    f_queue_panel.Align := alTop;
    f_queue_panel.BevelOuter := bvNone;
    f_queue_panel.Height := 185;
    f_queue_panel.Constraints.MinHeight := 120;
    f_queue_panel.BorderSpacing.Left := nc_page_horizontal_margin;
    f_queue_panel.BorderSpacing.Right := nc_page_horizontal_margin;
    f_queue_panel.BorderSpacing.Top := 12;

    f_queue_header_panel := TPanel.Create(self);
    f_queue_header_panel.Parent := f_queue_panel;
    f_queue_header_panel.Align := alTop;
    f_queue_header_panel.BevelOuter := bvNone;
    f_queue_header_panel.Height := 34;
    f_queue_header_panel.BorderSpacing.Bottom := 6;

    f_queue_summary_label := TLabel.Create(self);
    f_queue_summary_label.Parent := f_queue_header_panel;
    f_queue_summary_label.SetBounds(0, 7, 360, 22);
    f_queue_summary_label.AutoSize := false;
    f_queue_summary_label.Font.Color := clGrayText;

    f_queue_details_button := TButton.Create(self);
    f_queue_details_button.Parent := f_queue_header_panel;
    f_queue_details_button.SetBounds(342, 2, 88, 30);
    f_queue_details_button.Enabled := false;
    f_queue_details_button.OnClick := @on_queue_details_click;

    f_queue_retry_button := TButton.Create(self);
    f_queue_retry_button.Parent := f_queue_header_panel;
    f_queue_retry_button.SetBounds(438, 2, 96, 30);
    f_queue_retry_button.Enabled := false;
    f_queue_retry_button.OnClick := @on_queue_retry_click;

    f_queue_cancel_button := TButton.Create(self);
    f_queue_cancel_button.Parent := f_queue_header_panel;
    f_queue_cancel_button.SetBounds(542, 2, 84, 30);
    f_queue_cancel_button.Enabled := false;
    f_queue_cancel_button.OnClick := @on_queue_cancel_click;

    f_queue_ignore_button := TButton.Create(self);
    f_queue_ignore_button.Parent := f_queue_header_panel;
    f_queue_ignore_button.SetBounds(634, 2, 84, 30);
    f_queue_ignore_button.Enabled := false;
    f_queue_ignore_button.OnClick := @on_queue_ignore_click;

    f_queue_list := TListView.Create(self);
    f_queue_list.Parent := f_queue_panel;
    f_queue_list.Align := alClient;
    f_queue_list.ViewStyle := vsReport;
    f_queue_list.ReadOnly := true;
    f_queue_list.RowSelect := true;
    f_queue_list.HideSelection := false;
    f_queue_list.GridLines := false;
    f_queue_list.Font.Name := nc_ui_font_name;
    f_queue_list.Font.Size := 9;
    f_queue_list.OnSelectItem := @on_queue_select_item;
    f_queue_list.OnDblClick := @on_queue_details_click;

    column := f_queue_list.Columns.Add;
    column.Caption := 'Path';
    column.Width := 250;
    column := f_queue_list.Columns.Add;
    column.Caption := 'Action';
    column.Width := 80;
    column := f_queue_list.Columns.Add;
    column.Caption := 'Status';
    column.Width := 95;
    column := f_queue_list.Columns.Add;
    column.Caption := 'Progress';
    column.Width := 135;
    column := f_queue_list.Columns.Add;
    column.Caption := 'Details';
    column.Width := 190;

    f_activity_splitter := TSplitter.Create(self);
    f_activity_splitter.Parent := f_activity_tab;
    f_activity_splitter.Align := alTop;
    f_activity_splitter.Top := f_queue_panel.Top + f_queue_panel.Height;
    f_activity_splitter.Height := 6;
    f_activity_splitter.MinSize := 90;

    f_activity_memo := TMemo.Create(self);
    f_activity_memo.Parent := f_activity_tab;
    f_activity_memo.Align := alClient;
    f_activity_memo.Constraints.MinHeight := 90;
    f_activity_memo.BorderSpacing.Left := nc_page_horizontal_margin;
    f_activity_memo.BorderSpacing.Right := nc_page_horizontal_margin;
    f_activity_memo.BorderSpacing.Bottom := nc_page_horizontal_margin;
    f_activity_memo.BorderSpacing.Top := 4;
    f_activity_memo.ReadOnly := true;
    f_activity_memo.ScrollBars := ssAutoVertical;
    f_activity_memo.Font.Name := nc_ui_font_name;
    f_activity_memo.Font.Size := 9;
    f_activity_memo.Lines.Add('Lazync client ' + nc_version_text);
end;

procedure Tnc_main_form.build_tray;
var
    separator_item : TMenuItem;
begin
    f_tray_menu := TPopupMenu.Create(self);

    f_tray_open_item := TMenuItem.Create(f_tray_menu);
    f_tray_open_item.Default := true;
    f_tray_open_item.OnClick := @on_tray_open_click;
    f_tray_menu.Items.Add(f_tray_open_item);

    f_tray_scan_item := TMenuItem.Create(f_tray_menu);
    f_tray_scan_item.OnClick := @on_tray_scan_click;
    f_tray_menu.Items.Add(f_tray_scan_item);

    f_tray_pause_item := TMenuItem.Create(f_tray_menu);
    f_tray_pause_item.OnClick := @on_tray_pause_click;
    f_tray_menu.Items.Add(f_tray_pause_item);

    separator_item := TMenuItem.Create(f_tray_menu);
    separator_item.Caption := '-';
    f_tray_menu.Items.Add(separator_item);

    f_tray_web_item := TMenuItem.Create(f_tray_menu);
    f_tray_web_item.OnClick := @on_tray_web_click;
    f_tray_menu.Items.Add(f_tray_web_item);

    separator_item := TMenuItem.Create(f_tray_menu);
    separator_item.Caption := '-';
    f_tray_menu.Items.Add(separator_item);

    f_tray_exit_item := TMenuItem.Create(f_tray_menu);
    f_tray_exit_item.OnClick := @on_tray_exit_click;
    f_tray_menu.Items.Add(f_tray_exit_item);

    f_tray_icon := TTrayIcon.Create(self);
    f_tray_icon.PopUpMenu := f_tray_menu;
    f_tray_icon.OnDblClick := @on_tray_open_click;
    f_tray_icon.BalloonTimeout := 5000;
    update_tray;
    f_tray_icon.Visible := true;
end;

procedure Tnc_main_form.load_config;
begin
    try
        f_config.load;

        if (f_config.language = 'zh') then
        begin
            f_language_combo.ItemIndex := 1;
        end
        else
        begin
            f_language_combo.ItemIndex := 0;
        end;

        try
            migrate_bound_ca_file;
        except
            on migration_error : Exception do
            begin
                append_activity(ui_text(
                    'Unable to preserve the trusted CA bundle: ',
                    '无法持久保存可信 CA 证书包：') +
                    migration_error.Message);
            end;
        end;

        f_server_edit.Text := f_config.server_url;
        f_username_edit.Text := f_config.username;
        f_folder_edit.Text := f_config.sync_folder;
        f_device_name_edit.Text := f_config.device_name;
        f_proxy_edit.Text := f_config.proxy_url;
        f_startup_check.Checked := f_config.start_with_windows;
        f_filter_list.Items.Assign(f_config.filters);

        if f_config.start_with_windows then
        begin
            f_config.apply_startup_setting;
        end;

    except
        on err : Exception do
        begin
            append_activity('Configuration error: ' + err.Message);
        end;
    end;
end;

procedure Tnc_main_form.migrate_bound_ca_file;
var
    imported_ca_file : string;
    original_ca_file : string;
begin
    if (not f_config.has_binding) or
        (Trim(f_config.account.ca_file) = '') then
    begin
        exit;
    end;

    original_ca_file := f_config.account.ca_file;
    imported_ca_file := f_config.import_ca_file(original_ca_file);

    if SameFileName(imported_ca_file, original_ca_file) then
    begin
        exit;
    end;

    f_config.account.ca_file := imported_ca_file;
    f_config.last_ca_file := imported_ca_file;
    try
        f_config.save;
    except
        f_config.account.ca_file := original_ca_file;
        f_config.last_ca_file := original_ca_file;
        raise;
    end;

    append_activity(ui_text(
        'The trusted CA bundle was copied into Lazync private storage.',
        '可信 CA 证书包已复制到 Lazync 私有存储。'));
end;

function Tnc_main_form.is_cn : Boolean;
begin
    result := f_language_combo.ItemIndex = 1;
end;

function Tnc_main_form.ui_text(en_text : string; cn_text : string) : string;
begin
    if is_cn then
    begin
        result := cn_text;
    end
    else
    begin
        result := en_text;
    end;
end;

procedure Tnc_main_form.update_language;
begin
    Caption := ui_text('Lazync Client', 'Lazync 客户端');
    if f_config.has_binding then
    begin
        f_login_tab.Caption := ui_text('Account', '账号');
    end
    else
    begin
        f_login_tab.Caption := ui_text('Login', '登录');
    end;
    f_files_tab.Caption := ui_text('Files', '文件');
    f_settings_tab.Caption := ui_text('Settings', '设置');
    f_filters_tab.Caption := ui_text('Filters', '过滤');
    f_activity_tab.Caption := ui_text('Activity', '活动');
    f_website_link.Hint := ui_text('Open the project website',
        '打开项目官网');
    f_server_label.Caption := ui_text('Server URL', '服务器地址');
    f_username_label.Caption := ui_text('Username', '用户名');
    f_password_label.Caption := ui_text('Password', '密码');
    f_test_button.Caption := ui_text('Test server', '测试服务器');
    if f_config.has_binding then
    begin
        if f_reauth_required then
        begin
            f_login_button.Caption := ui_text('Sign in again', '重新登录');
        end
        else if f_endpoint_update_pending then
        begin
            f_login_button.Caption := ui_text('Verify and switch',
                '验证并切换');
        end
        else if f_certificate_review_required then
        begin
            f_login_button.Caption := ui_text('Review certificate',
                '检查证书');
        end;
    end
    else
    begin
        f_login_button.Caption := ui_text('Sign in', '登录');
    end;
    f_unlink_button.Caption := ui_text('Sign out and unlink',
        '退出登录并解绑');
    f_refresh_button.Caption := ui_text('Refresh', '刷新');
    f_refresh_button.Hint := ui_text('Refresh this folder', '刷新当前目录');
    f_refresh_button.ShowHint := true;
    f_files_up_button.Hint := ui_text('Go to the parent folder', '返回上一级目录');
    f_folder_label.Caption := ui_text('Managed folder', '托管目录');
    f_device_name_label.Caption := ui_text('Device name', '设备名称');
    f_proxy_label.Caption := ui_text('HTTP proxy', 'HTTP 代理');
    if f_config.has_binding then
    begin
        f_browse_button.Caption := ui_text('Open folder', '打开目录');
    end
    else
    begin
        f_browse_button.Caption := ui_text('Browse', '选择');
    end;
    f_startup_check.Caption := ui_text('Start Lazync when Windows starts',
        'Windows 启动时运行 Lazync');
    f_save_button.Caption := ui_text('Save settings', '保存设置');
    f_devices_button.Caption := ui_text('Manage devices...',
        '管理已授权设备...');
    f_add_filter_button.Caption := ui_text('Add', '添加');
    f_remove_filter_button.Caption := ui_text('Remove', '删除');
    f_file_list.Columns[0].Caption := ui_text('Name', '名称');
    f_file_list.Columns[1].Caption := ui_text('Size', '大小');
    f_file_list.Columns[2].Caption := ui_text('Modified', '修改时间');
    f_queue_details_button.Caption := ui_text('Details...', '详情...');
    f_queue_retry_button.Caption := ui_text('Retry now', '立即重试');
    f_queue_cancel_button.Caption := ui_text('Cancel', '取消');
    f_queue_ignore_button.Caption := ui_text('Ignore', '忽略');
    f_queue_list.Columns[0].Caption := ui_text('Path', '路径');
    f_queue_list.Columns[1].Caption := ui_text('Action', '操作');
    f_queue_list.Columns[2].Caption := ui_text('Status', '状态');
    f_queue_list.Columns[3].Caption := ui_text('Progress', '进度');
    f_queue_list.Columns[4].Caption := ui_text('Details', '详情');
    refresh_work_queue_ui(true);
    layout_tabs;
    set_sync_status(f_sync_status_code);

    if f_authenticated then
    begin
        f_connection_label.Caption := ui_text('Connected', '已连接');
        f_login_status_label.Caption := ui_text('Authenticated.', '身份验证成功。');
    end
    else
    begin
        if f_config.has_binding then
        begin
            f_connection_label.Caption := ui_text('Offline', '离线');
            f_login_status_label.Caption := ui_text(
                'The saved binding is reconnecting.',
                '正在重新连接已保存的绑定。');
        end
        else
        begin
            f_connection_label.Caption := ui_text('Not connected', '未连接');
            f_login_status_label.Caption := ui_text(
                'Enter the server URL, username, password, and managed folder.',
                '请输入服务器地址、用户名、密码和托管目录。');
        end;
    end;

    layout_header_status;
    update_file_navigation;

    if f_files_loaded then
    begin
        render_remote_entries;
    end
    else
    begin
        f_files_summary_label.Caption := ui_text('No remote folder loaded.',
            '尚未加载远程目录。');
    end;

    update_tray;
    update_binding_ui;
end;

function Tnc_main_form.server_base_url : string;
begin
    result := Trim(f_server_edit.Text);

    while (Length(result) > 0) and (result[Length(result)] = '/') do
    begin
        Delete(result, Length(result), 1);
    end;
end;

function Tnc_main_form.current_ca_file : string;
begin
    result := '';

    if f_config.has_binding then
    begin
        result := f_config.account.ca_file;
    end;
end;

function Tnc_main_form.current_certificate_pin_sha256 : string;
begin
    result := LowerCase(Trim(f_pending_certificate_pin_sha256));

    if (result = '') and f_config.has_binding then
    begin
        result := LowerCase(Trim(
            f_config.account.certificate_pin_sha256));
    end;
end;

function Tnc_main_form.shell_icon_index(file_name : string;
    is_directory : Boolean) : Integer;
{$IFDEF WINDOWS}
var
    attributes : DWord;
    flags : DWord;
    icon_info : TSHFileInfoW;
    list_handle : HWND;
    system_image_list : DWORD_PTR;
    wide_file_name : WideString;
{$ENDIF}
begin
    result := -1;
    {$IFDEF WINDOWS}
    FillChar(icon_info, SizeOf(icon_info), 0);
    wide_file_name := WideString(file_name);

    if is_directory then
    begin
        attributes := FILE_ATTRIBUTE_DIRECTORY;
    end
    else
    begin
        attributes := FILE_ATTRIBUTE_NORMAL;
    end;

    flags := SHGFI_SMALLICON or SHGFI_SYSICONINDEX or
        SHGFI_USEFILEATTRIBUTES;
    system_image_list := SHGetFileInfoW(PWideChar(wide_file_name),
        attributes, icon_info, SizeOf(icon_info), flags);

    if system_image_list = 0 then
    begin
        exit;
    end;

    list_handle := f_file_list.Handle;

    if ListView_GetImageList(list_handle, LVSIL_SMALL) = 0 then
    begin
        SetWindowLongPtrW(list_handle, GWL_STYLE,
            GetWindowLongPtrW(list_handle, GWL_STYLE) or
            LVS_SHAREIMAGELISTS);
        ListView_SetImageList(list_handle, system_image_list, LVSIL_SMALL);
    end;

    result := icon_info.iIcon;
    {$ENDIF}
end;

function Tnc_main_form.health_url : string;
begin
    result := server_base_url + '/api/v1/health';
end;

function Tnc_main_form.login_url : string;
begin
    result := server_base_url + '/api/v1/auth/login';
end;

function Tnc_main_form.device_issue_url : string;
begin
    result := server_base_url + '/api/v1/auth/device';
end;

function Tnc_main_form.device_refresh_url : string;
begin
    result := server_base_url + '/api/v1/auth/device/refresh';
end;

function Tnc_main_form.device_rename_url : string;
begin
    result := server_base_url + '/api/v1/auth/devices/rename';
end;

function Tnc_main_form.device_revoke_url : string;
begin
    result := server_base_url + '/api/v1/auth/device/revoke';
end;

function Tnc_main_form.directory_entries_url : string;
begin
    result := server_base_url + '/api/v1/directories/entries';

    if f_files_directory <> '' then
    begin
        result := result + '?path=' + EncodeURLElement(f_files_directory);
    end;
end;

function Tnc_main_form.web_url : string;
begin
    result := server_base_url + '/web/files';
end;

procedure Tnc_main_form.append_activity(message : string);
begin
    f_activity_memo.Lines.Add(FormatDateTime('hh:nn:ss', Now) + '  ' + message);

    while f_activity_memo.Lines.Count > 2001 do
    begin
        f_activity_memo.Lines.Delete(1);
    end;
end;

procedure Tnc_main_form.restore_saved_binding;
var
    existing_active : Boolean;
    existing_binding_id : string;
    legacy_token : string;
    legacy_marker : Boolean;
    password : string;
begin
    legacy_token := '';
    password := '';
    if not nc_secure_credentials_available then
    begin
        if f_config.has_binding then
        begin
            f_reauth_required := true;
            f_login_status_label.Caption := ui_text(
                'Secure credential storage is unavailable.',
                '安全凭据存储不可用。');
        end;

        update_binding_ui;
        exit;
    end;

    try
        if f_config.has_binding then
        begin
            nc_validate_managed_folder_candidate(
                f_config.active_binding.local_root,
                f_config.account.instance_id, f_config.account.account_id,
                false, existing_binding_id, legacy_marker, existing_active);

            if existing_binding_id <> f_config.active_binding.binding_id then
            begin
                raise Tnc_error.create('folder_binding_mismatch',
                    'The configured Lazync folder binding does not match.',
                    409);
            end;

            if not existing_active then
            begin
                append_activity(ui_text(
                    'Completing an interrupted local unlink operation.',
                    '正在完成上次中断的本地解绑操作。'));
                complete_local_unbind;
                exit;
            end;

            nc_require_managed_binding(
                f_config.active_binding.local_root,
                f_config.account.instance_id, f_config.account.account_id,
                f_config.active_binding.binding_id);

            if nc_load_device_token(f_config.account.credential_id,
                f_device_token) then
            begin
                f_auto_login_pending := true;
                f_auto_login_retry_at := 0;
                f_auto_login_retry_delay_ms :=
                    nc_auto_login_initial_retry_ms;
                f_reauth_required := false;
                set_sync_status(nc_sync_ui_reconnecting);
                append_activity(ui_text(
                    'The saved device binding is reconnecting.',
                    '正在使用已保存的设备绑定重新连接。'));
            end
            else
            begin
                f_reauth_required := true;
                f_login_status_label.Caption := ui_text(
                    'This binding needs you to sign in again.',
                    '此绑定需要重新登录。');
            end;
        end;
        if (not f_config.has_binding) and
            f_config.legacy_remember_password then
        begin
            if nc_load_password(server_base_url,
                Trim(f_username_edit.Text), password) then
            begin
                f_password_edit.Text := password;
                append_activity(ui_text(
                    'A legacy saved password is available for one-time migration.',
                    '旧版保存的密码可用于一次性迁移。'));
            end
            else if nc_load_access_token(server_base_url, legacy_token) then
            begin
                f_password_edit.Text := legacy_token;
                append_activity(ui_text(
                    'A legacy saved credential is available for one-time migration.',
                    '旧版保存的凭据可用于一次性迁移。'));
            end;
        end;
    except
        on err : Exception do
        begin
            password := '';
            append_activity(ui_text('Unable to read the saved credential: ',
                '无法读取已保存的安全凭据：') + err.Message);
            f_reauth_required := f_config.has_binding;
            show_tray_notification('credential-read',
                ui_text('Lazync credential error', 'Lazync 凭据错误'),
                ui_text('The saved device credential could not be read.',
                    '无法读取已保存的设备凭据。'), bfError);
        end;
    end;

    legacy_token := '';
    password := '';
    update_binding_ui;
end;

procedure Tnc_main_form.remove_legacy_credentials;
begin
    try
        if (server_base_url <> '') and (Trim(f_username_edit.Text) <> '') then
        begin
            nc_delete_password(server_base_url, Trim(f_username_edit.Text));
        end;

        if server_base_url <> '' then
        begin
            nc_delete_access_token(server_base_url);
        end;
    except
        on err : Exception do
        begin
            append_activity(ui_text(
                'Unable to remove a migrated legacy credential: ',
                '无法删除已迁移的旧版凭据：') + err.Message);
        end;
    end;
end;

procedure Tnc_main_form.invalidate_device_credential;
begin
    f_auto_login_pending := false;

    try
        if f_config.has_binding then
        begin
            nc_delete_device_token(f_config.account.credential_id);
        end;
    except
        on err : Exception do
        begin
            append_activity(ui_text(
                'Unable to delete the rejected device credential: ',
                '无法删除已失效的设备凭据：') + err.Message);
        end;
    end;

    f_device_token := '';
    f_password_edit.Text := '';
    f_session_token := '';
    f_reauth_required := f_config.has_binding;
    set_authenticated(false);
    set_sync_status(nc_sync_ui_error);
    update_binding_ui;
    show_tray_notification('authentication',
        ui_text('Lazync sign-in required', 'Lazync 需要重新登录'),
        ui_text(
            'The device credential was revoked. Sign in again to keep this folder bound.',
            '设备凭据已失效，请重新登录以继续使用此目录绑定。'), bfError);
end;

procedure Tnc_main_form.schedule_auto_login_retry;
var
    retry_seconds : QWord;
begin
    retry_seconds := f_auto_login_retry_delay_ms div 1000;
    f_auto_login_pending := true;
    f_auto_login_retry_at := GetTickCount64 + f_auto_login_retry_delay_ms;
    append_activity(ui_text('Automatic sign-in will retry in ',
        '自动登录将在 ') + IntToStr(retry_seconds) +
        ui_text(' seconds.', ' 秒后重试。'));

    if f_auto_login_retry_delay_ms < nc_auto_login_max_retry_ms then
    begin
        f_auto_login_retry_delay_ms := f_auto_login_retry_delay_ms * 2;

        if f_auto_login_retry_delay_ms > nc_auto_login_max_retry_ms then
        begin
            f_auto_login_retry_delay_ms := nc_auto_login_max_retry_ms;
        end;
    end;
end;

procedure Tnc_main_form.show_main_window;
begin
    Application.ShowMainForm := true;
    Application.Restore;
    WindowState := wsNormal;
    Show;
    BringToFront;
end;

procedure Tnc_main_form.show_tray_notification(notification_key : string;
    title : string; message : string; flags : TBalloonFlags);
var
    current_tick : QWord;
begin
    if not Assigned(f_tray_icon) then
    begin
        exit;
    end;

    current_tick := GetTickCount64;

    if (notification_key = f_last_notification_key) and
        (current_tick - f_last_notification_at < nc_notification_throttle_ms) then
    begin
        exit;
    end;

    f_last_notification_key := notification_key;
    f_last_notification_at := current_tick;
    f_tray_icon.BalloonFlags := flags;
    f_tray_icon.BalloonTitle := Copy(title, 1, 63);
    f_tray_icon.BalloonHint := Copy(message, 1, 240);
    f_tray_icon.ShowBalloonHint;
end;

procedure Tnc_main_form.update_tray;
begin
    if not Assigned(f_tray_icon) then
    begin
        exit;
    end;

    f_tray_open_item.Caption := ui_text('Open Lazync', '打开 Lazync');
    f_tray_scan_item.Caption := ui_text('Scan now', '立即扫描');

    if f_sync_paused then
    begin
        f_tray_pause_item.Caption := ui_text('Resume syncing', '继续同步');
    end
    else
    begin
        f_tray_pause_item.Caption := ui_text('Pause syncing', '暂停同步');
    end;

    f_tray_web_item.Caption := ui_text('Open Web files', '打开 Web 文件页');
    f_tray_exit_item.Caption := ui_text('Exit Lazync', '退出 Lazync');
    f_tray_scan_item.Enabled := Assigned(f_sync_engine) and
        (not f_sync_paused);
    f_tray_pause_item.Enabled := f_authenticated;
    f_tray_web_item.Enabled := server_base_url <> '';

    if Assigned(f_sync_status_label) then
    begin
        f_tray_icon.Hint := Copy('Lazync - ' + f_sync_status_label.Caption,
            1, 127);
    end
    else
    begin
        f_tray_icon.Hint := 'Lazync';
    end;

    f_tray_icon.Icon.Assign(Application.Icon);
end;

procedure Tnc_main_form.cleanup_delivered_tasks;
var
    index : Integer;
    task : Tnc_http_task;
begin
    for index := f_tasks.Count - 1 downto 0 do
    begin
        task := Tnc_http_task(f_tasks[index]);

        if task.delivered then
        begin
            f_tasks.Delete(index);
            TThread.RemoveQueuedEvents(task);
            task.Free;
        end;
    end;
end;

procedure Tnc_main_form.complete_local_unbind;
var
    account_id : string;
    binding_id : string;
    ca_file : string;
    certificate_pin_sha256 : string;
    credential_id : string;
    device_id : string;
    filters : TStringList;
    instance_id : string;
    local_root : string;
    marker_inactive : Boolean;
    proxy_url : string;
    remote_root : string;
    rollback_error : string;
    server_url : string;
    username : string;
begin
    { An engine may have been started while the revocation was pending, and
      a stopped engine may still be writing its state into the folder. }
    stop_sync;
    reap_retired_engines(true);

    if not f_config.has_binding then
    begin
        f_pending_device_id := '';
        f_pending_device_token := '';
        f_pending_certificate_pin_sha256 := '';
        f_certificate_review_required := false;
        f_unbind_pending := false;
        exit;
    end;

    instance_id := f_config.account.instance_id;
    account_id := f_config.account.account_id;
    username := f_config.account.username;
    server_url := f_config.account.server_url;
    ca_file := f_config.account.ca_file;
    certificate_pin_sha256 :=
        f_config.account.certificate_pin_sha256;
    proxy_url := f_config.account.proxy_url;
    credential_id := f_config.account.credential_id;
    device_id := f_config.account.device_id;
    binding_id := f_config.active_binding.binding_id;
    local_root := f_config.active_binding.local_root;
    remote_root := f_config.active_binding.remote_root;
    filters := TStringList.Create;
    marker_inactive := false;
    try
        filters.Assign(f_config.active_binding.filters);
        try
            nc_unbind_managed_folder(local_root, instance_id, account_id,
                binding_id);
            marker_inactive := true;
        except
            on marker_error : Tnc_error do
            begin
                if Copy(marker_error.code, 1, 7) <> 'folder_' then
                begin
                    raise;
                end;

                append_activity(ui_text(
                    'The folder marker was unavailable; the revoked local configuration will still be removed. ',
                    '目录绑定标记不可用；仍将清除已撤销凭据的本地配置。') +
                    marker_error.Message);
            end;
        end;

        f_config.clear_binding;

        try
            f_config.save;
        except
            on save_error : Exception do
            begin
                rollback_error := '';
                try
                    f_config.establish_binding(instance_id, account_id,
                        username, server_url, ca_file, proxy_url,
                        credential_id, binding_id, device_id, local_root,
                        remote_root, filters, certificate_pin_sha256);

                    if marker_inactive then
                    begin
                        nc_bind_managed_folder(local_root, instance_id,
                            account_id, binding_id);
                    end;

                    f_config.save;
                except
                    on restore_error : Exception do
                    begin
                        rollback_error := restore_error.Message;
                    end;
                end;

                try
                    nc_delete_device_token(credential_id);
                except
                    on credential_error : Exception do
                    begin
                        append_activity(credential_error.Message);
                    end;
                end;

                f_device_token := '';
                f_pending_device_id := '';
                f_pending_device_token := '';
                f_unbind_pending := false;
                f_reauth_required := f_config.has_binding;
                set_authenticated(false);
                update_binding_ui;

                if rollback_error <> '' then
                begin
                    raise Exception.Create(
                        'The server credential was revoked, but the local binding could not be updated or restored: ' +
                        save_error.Message + ' / ' + rollback_error);
                end;

                raise Exception.Create(
                    'The server credential was revoked, but the local binding could not be updated: ' +
                    save_error.Message);
            end;
        end;

        try
            nc_delete_device_token(credential_id);
        except
            on credential_error : Exception do
            begin
                append_activity(ui_text(
                    'The revoked Windows credential could not be removed: ',
                    '无法删除已撤销的 Windows 凭据：') +
                    credential_error.Message);
            end;
        end;

        try
            nc_delete_password(server_url, username);
            nc_delete_access_token(server_url);
        except
            on credential_error : Exception do
            begin
                append_activity(credential_error.Message);
            end;
        end;

        f_device_token := '';
        f_pending_device_id := '';
        f_pending_device_token := '';
        f_pending_certificate_pin_sha256 := '';
        f_certificate_review_required := false;
        f_endpoint_update_pending := false;
        f_endpoint_reauth_after_health := false;
        f_reauth_required := false;
        f_auto_login_pending := false;
        f_auto_login_retry_at := 0;
        f_password_edit.Text := '';
        f_folder_edit.Text := f_config.sync_folder;
        f_sync_paused := false;
        set_authenticated(false);
        update_binding_ui;
        f_page_control.ActivePage := f_login_tab;
        f_login_status_label.Caption := ui_text(
            'Signed out. Local files were kept.',
            '已退出登录，本地文件已保留。');
        append_activity(ui_text(
            'The account and local folder were unlinked. Local files were not deleted.',
            '账号与本地目录已解绑，本地文件未被删除。'));
        show_tray_notification('signed-out',
            ui_text('Lazync signed out', 'Lazync 已退出登录'),
            ui_text('The local folder was unlinked; its files were kept.',
                '本地目录已解绑，其中的文件已保留。'), bfInfo);
    finally
        filters.Free;
    end;
end;

procedure Tnc_main_form.drain_sync_events;
var
    mass_choice : Integer;
    sync_event : Tnc_sync_event;
begin
    if not Assigned(f_sync_engine) then
    begin
        exit;
    end;

    while Assigned(f_sync_engine) and f_sync_engine.pop_event(sync_event) do
    begin
        case sync_event.kind of
            nc_sync_started:
            begin
                set_sync_status(nc_sync_ui_running);
                append_activity(ui_text('Automatic synchronization started for ',
                    '自动同步已启动：') + Trim(f_folder_edit.Text));
            end;

            nc_sync_uploaded:
            begin
                set_sync_status(nc_sync_ui_running);
                append_activity(ui_text('Uploaded: ', '已上传：') +
                    sync_event.relative_path);
                f_sync_refresh_pending := true;
            end;

            nc_sync_downloaded:
            begin
                set_sync_status(nc_sync_ui_running);
                append_activity(ui_text('Downloaded: ', '已下载：') +
                    sync_event.relative_path);
                f_sync_refresh_pending := true;
            end;

            nc_sync_deleted:
            begin
                set_sync_status(nc_sync_ui_running);
                append_activity(ui_text('Deleted locally: ',
                    '本地已删除：') + sync_event.relative_path);
                f_sync_refresh_pending := true;
            end;

            nc_sync_remote_deleted:
            begin
                set_sync_status(nc_sync_ui_running);
                append_activity(ui_text(
                    'Deleted on server (moved to Trash): ',
                    '已在服务端删除（移入回收站）：') +
                    sync_event.relative_path);
                f_sync_refresh_pending := true;
            end;

            nc_sync_remote_kept:
            begin
                set_sync_status(nc_sync_ui_running);
                append_activity(ui_text(
                    'Kept newer server version after local deletion: ',
                    '本地删除后服务端已有新版本，已保留并重新下载：') +
                    sync_event.relative_path);
                show_tray_notification('sync-remote-kept',
                    ui_text('Server file was updated',
                        '服务端文件已有新版本'),
                    ui_text('Downloaded the newer server version of: ',
                        '已保留并重新下载服务端新版本：') +
                    sync_event.relative_path, bfInfo);
                f_sync_refresh_pending := true;
            end;

            nc_sync_conflict_copy:
            begin
                set_sync_status(nc_sync_ui_running);
                append_activity(ui_text(
                    'Saved local conflict copy: ',
                    '已保留本地冲突副本：') + sync_event.message);
                show_tray_notification('sync-conflict-copy',
                    ui_text('Conflict copy saved',
                        '已保留冲突副本'),
                    ui_text('Both versions were kept; local copy saved as: ',
                        '双方修改均已保留，本地副本已另存为：') +
                    sync_event.message, bfInfo);
                f_sync_refresh_pending := true;
            end;

            nc_sync_mass_delete_prompt:
            begin
                set_sync_status(nc_sync_ui_paused);
                append_activity(Format(ui_text(
                    'Paused mass deletion (%d of %d files) awaiting confirmation.',
                    '检测到 %d / %d 个本地文件缺失，已暂停同步并等待确认。'),
                    [sync_event.item_count, sync_event.total_count]));
                show_tray_notification('sync-mass-delete',
                    ui_text('Confirm mass file deletion',
                        '确认大批量文件删除'),
                    Format(ui_text(
                        '%d local files are missing. Open Lazync to confirm.',
                        '检测到 %d 个本地文件缺失，请确认处理方式。'),
                        [sync_event.item_count]), bfWarning);
                mass_choice := confirm_mass_deletion(sync_event.item_count,
                    sync_event.total_count);

                if f_shutdown_pending or f_closing or
                    (not Assigned(f_sync_engine)) then
                begin
                    break;
                end;

                if mass_choice = Ord(nc_mass_delete_dialog_approve) then
                begin
                    set_sync_status(nc_sync_ui_running);
                    append_activity(ui_text(
                        'Confirmed mass deletion on server.',
                        '已确认同步删除到服务端。'));
                    f_sync_engine.resolve_mass_delete(nc_mass_delete_approve);
                end
                else if mass_choice = Ord(nc_mass_delete_dialog_restore) then
                begin
                    set_sync_status(nc_sync_ui_running);
                    append_activity(ui_text(
                        'Restoring missing files from server.',
                        '正在从服务端恢复缺失文件到本地。'));
                    f_sync_engine.resolve_mass_delete(
                        nc_mass_delete_restore_local);
                end
                else
                begin
                    f_sync_paused := true;
                    stop_sync;
                    set_sync_status(nc_sync_ui_paused);
                    append_activity(ui_text(
                        'Synchronization kept paused before mass deletion.',
                        '已保持暂停同步，未向服务端传播删除。'));
                    break;
                end;
            end;

            nc_sync_directory_uploaded:
            begin
                set_sync_status(nc_sync_ui_running);
                append_activity(ui_text('Folder created on server: ',
                    '服务端已创建文件夹：') + sync_event.relative_path);
                f_sync_refresh_pending := true;
            end;

            nc_sync_directory_downloaded:
            begin
                set_sync_status(nc_sync_ui_running);
                append_activity(ui_text('Folder created locally: ',
                    '本地已创建文件夹：') + sync_event.relative_path);
                f_sync_refresh_pending := true;
            end;

            nc_sync_skipped:
            begin
                append_activity(ui_text('Not synchronized: ',
                    '未同步：') + sync_event.relative_path + '  ' +
                    sync_event.message);
                show_tray_notification('sync-skipped',
                    ui_text('Some items are not synchronized',
                        '部分项目未同步'),
                    ui_text('A file or folder name is not supported: ',
                        '文件或文件夹名称不受支持：') +
                    sync_event.relative_path, bfWarning);
            end;

            nc_sync_conflict:
            begin
                set_sync_status(nc_sync_ui_conflict);
                append_activity(ui_text('Sync conflict: ', '同步冲突：') +
                    sync_event.relative_path + '  ' + sync_event.message);
                show_tray_notification('sync-conflict',
                    ui_text('Lazync sync conflict', 'Lazync 同步冲突'),
                    ui_text('A file needs conflict resolution: ',
                        '文件需要解决冲突：') + sync_event.relative_path,
                    bfWarning);
            end;

            nc_sync_error:
            begin
                append_activity(ui_text('Automatic synchronization error: ',
                    '自动同步错误：') + sync_event.relative_path + '  ' +
                    sync_event.message);

                if (sync_event.status_code = 401) or
                    sync_event.connection_failure then
                begin
                    f_session_token := '';
                    set_authenticated(false);

                    if sync_event.status_code = 401 then
                    begin
                        f_login_status_label.Caption := ui_text(
                            'The session expired. Signing in again.',
                            '会话已过期，正在重新登录。');
                    end
                    else
                    begin
                        f_login_status_label.Caption := ui_text(
                            'Offline. Lazync is reconnecting automatically.',
                            '当前离线，Lazync 正在自动重连。');
                    end;

                    if f_config.has_binding and
                        (f_device_token <> '') then
                    begin
                        f_auto_login_pending := true;
                        if sync_event.status_code = 401 then
                        begin
                            f_auto_login_retry_at := 0;
                        end
                        else
                        begin
                            f_auto_login_retry_at := GetTickCount64 + 1000;
                        end;

                        set_sync_status(nc_sync_ui_reconnecting);
                    end
                    else
                    begin
                        f_reauth_required := f_config.has_binding;
                        set_sync_status(nc_sync_ui_error);
                        update_binding_ui;
                    end;

                    if sync_event.status_code <> 401 then
                    begin
                        show_tray_notification('offline',
                            ui_text('Lazync is offline', 'Lazync 已离线'),
                            ui_text(
                                'The connection was interrupted. Lazync will reconnect automatically.',
                                '连接已中断，Lazync 将自动重连。'),
                            bfWarning);
                    end;

                    break;
                end;

                set_sync_status(nc_sync_ui_error);
                show_tray_notification('sync-error',
                    ui_text('Lazync needs attention', 'Lazync 需要处理'),
                    ui_text('Automatic synchronization encountered a persistent error.',
                        '自动同步遇到持续错误。'), bfError);
            end;

            nc_sync_stopped:
            begin
                if f_authenticated then
                begin
                    set_sync_status(nc_sync_ui_error);
                    append_activity(ui_text('Automatic synchronization stopped.',
                        '自动同步已停止。'));
                end
                else
                begin
                    set_sync_status(nc_sync_ui_inactive);
                end;
            end;
        end;
    end;
end;

procedure Tnc_main_form.set_authenticated(value : Boolean);
begin
    f_authenticated := value;
    f_refresh_button.Enabled := value and (not f_busy);
    f_file_list.Enabled := value and (not f_busy);
    f_devices_button.Enabled := value and (not f_busy) and
        f_config.has_binding;

    if value then
    begin
        f_files_directory := '';
        f_files_loaded := false;
        f_files_total_count := 0;
        f_remote_entries := nil;
        f_file_list.Items.Clear;
        f_files_summary_label.Caption := ui_text('Loading remote folder...',
            '正在加载远程目录...');
    end;

    if not value then
    begin
        { A pause chosen by the user survives session renewal and
          reconnects; it is cleared only when the folder is unlinked. }
        f_session_token := '';
        f_sync_refresh_pending := false;
        stop_sync;
        f_files_directory := '';
        f_files_loaded := false;
        f_files_total_count := 0;
        f_remote_entries := nil;
        f_file_list.Items.Clear;
        f_files_summary_label.Caption := ui_text('No remote folder loaded.',
            '尚未加载远程目录。');
    end;

    if value then
    begin
        f_connection_label.Caption := ui_text('Connected', '已连接');
        f_connection_label.Font.Color := $00547a16;
    end
    else
    begin
        if f_config.has_binding then
        begin
            f_connection_label.Caption := ui_text('Offline', '离线');
        end
        else
        begin
            f_connection_label.Caption := ui_text('Not connected', '未连接');
        end;
        f_connection_label.Font.Color := clGrayText;
    end;

    layout_header_status;
    update_file_navigation;
    update_tray;
    update_binding_ui;
end;

procedure Tnc_main_form.update_binding_ui;
var
    bound : Boolean;
begin
    if (not Assigned(f_config)) or f_updating_binding_ui then
    begin
        exit;
    end;

    f_updating_binding_ui := true;
    try
        bound := f_config.has_binding;
        f_server_edit.ReadOnly := bound;
        f_username_edit.ReadOnly := bound;
        f_password_edit.ReadOnly := bound and (not f_reauth_required);
        f_unlink_button.Visible := bound;
        f_login_button.Visible := (not bound) or f_reauth_required or
            f_endpoint_update_pending or f_certificate_review_required;
        f_password_label.Visible := (not bound) or f_reauth_required;
        f_password_edit.Visible := (not bound) or f_reauth_required;
        f_test_button.Visible := not bound;
        f_folder_edit.ReadOnly := bound;
        if bound then
        begin
            f_server_edit.Color := clBtnFace;
            f_username_edit.Color := clBtnFace;
            f_folder_edit.Color := clBtnFace;
        end
        else
        begin
            f_server_edit.Color := clWindow;
            f_username_edit.Color := clWindow;
            f_folder_edit.Color := clWindow;
        end;

        if f_password_edit.ReadOnly then
        begin
            f_password_edit.Color := clBtnFace;
        end
        else
        begin
            f_password_edit.Color := clWindow;
        end;

        f_browse_button.Enabled := (not f_busy) and ((not bound) or
            DirectoryExists(f_folder_edit.Text));
        if bound then
        begin
            f_browse_button.Caption := ui_text('Open folder', '打开目录');
        end
        else
        begin
            f_browse_button.Caption := ui_text('Browse', '选择');
        end;
        if (not bound) and (f_page_control.ActivePage <> f_login_tab) then
        begin
            f_page_control.ActivePage := f_login_tab;
        end;

        f_files_tab.TabVisible := bound;
        f_settings_tab.TabVisible := bound;
        f_filters_tab.TabVisible := bound;
        f_activity_tab.TabVisible := bound;

        if bound then
        begin
            if not f_endpoint_update_pending then
            begin
                f_server_edit.Text := f_config.account.server_url;
            end;

            f_username_edit.Text := f_config.account.username;
            f_device_name_edit.Text := f_config.device_name;
            f_proxy_edit.Text := f_config.account.proxy_url;
            f_devices_button.Enabled := (not f_busy) and f_authenticated;
            f_folder_edit.Text := f_config.active_binding.local_root;
            f_filter_list.Items.Assign(f_config.active_binding.filters);
            f_login_tab.Caption := ui_text('Account', '账号');
            f_unlink_button.Caption := ui_text(
                'Sign out and unlink', '退出登录并解绑');

            if f_reauth_required then
            begin
                f_login_button.Caption := ui_text('Sign in again',
                    '重新登录');
            end
            else if f_endpoint_update_pending then
            begin
                f_login_button.Caption := ui_text('Verify and switch',
                    '验证并切换');
            end
            else if f_certificate_review_required then
            begin
                f_login_button.Caption := ui_text('Review certificate',
                    '检查证书');
            end;
        end
        else
        begin
            f_devices_button.Enabled := false;
            f_login_tab.Caption := ui_text('Login', '登录');
            f_login_button.Caption := ui_text('Sign in', '登录');
        end;

        layout_tabs;
    finally
        f_updating_binding_ui := false;
    end;
end;

procedure Tnc_main_form.set_busy(value : Boolean);
begin
    f_busy := value;
    f_server_edit.Enabled := not value;
    f_username_edit.Enabled := not value;
    f_password_edit.Enabled := not value;
    f_device_name_edit.Enabled := not value;
    f_proxy_edit.Enabled := not value;
    f_folder_edit.Enabled := not value;
    f_test_button.Enabled := not value;
    f_login_button.Enabled := not value;
    f_unlink_button.Enabled := not value;
    f_devices_button.Enabled := (not value) and f_authenticated and
        f_config.has_binding;
    f_browse_button.Enabled := (not value) and
        ((not f_config.has_binding) or DirectoryExists(f_folder_edit.Text));
    f_refresh_button.Enabled := (not value) and f_authenticated;
    f_files_up_button.Enabled := (not value) and f_authenticated and
        (f_files_directory <> '');
    f_file_list.Enabled := (not value) and f_authenticated;
    update_tray;
end;

procedure Tnc_main_form.set_sync_status(status_code : Integer);
begin
    f_sync_status_code := status_code;

    case status_code of
        nc_sync_ui_starting:
        begin
            f_sync_status_label.Caption := ui_text('Sync: starting',
                '同步：正在启动');
            f_sync_status_label.Font.Color := clGrayText;
        end;

        nc_sync_ui_running:
        begin
            f_sync_status_label.Caption := ui_text('Sync: active',
                '同步：运行中');
            f_sync_status_label.Font.Color := $00547a16;
        end;

        nc_sync_ui_error:
        begin
            f_sync_status_label.Caption := ui_text('Sync: attention needed',
                '同步：需要处理');
            f_sync_status_label.Font.Color := clRed;
        end;

        nc_sync_ui_conflict:
        begin
            f_sync_status_label.Caption := ui_text('Sync: conflict',
                '同步：存在冲突');
            f_sync_status_label.Font.Color := $000080ff;
        end;

        nc_sync_ui_paused:
        begin
            f_sync_status_label.Caption := ui_text('Sync: paused',
                '同步：已暂停');
            f_sync_status_label.Font.Color := $00a06920;
        end;

        nc_sync_ui_reconnecting:
        begin
            f_sync_status_label.Caption := ui_text('Sync: reconnecting',
                '同步：正在重连');
            f_sync_status_label.Font.Color := $00a06920;
        end;

        else
        begin
            f_sync_status_label.Caption := ui_text('Sync: inactive',
                '同步：未运行');
            f_sync_status_label.Font.Color := clGrayText;
        end;
    end;

    layout_header_status;
    update_tray;
end;

procedure Tnc_main_form.start_sync;
begin
    stop_sync;

    { An unlink in progress or a pending exit must not be overtaken by an
      engine started from the tray or the settings. }
    if (not f_authenticated) or f_closing or f_unbind_pending or
        f_exit_requested or f_shutdown_pending or
        (not f_config.has_binding) then
    begin
        exit;
    end;

    if f_sync_paused then
    begin
        set_sync_status(nc_sync_ui_paused);
        exit;
    end;

    { The previous engine still holds the folder lock; the timer starts the
      new one as soon as it has exited. }
    if f_retiring_engines.Count > 0 then
    begin
        f_sync_start_pending := true;
        set_sync_status(nc_sync_ui_starting);
        exit;
    end;

    try
        nc_require_managed_binding(f_config.active_binding.local_root,
            f_config.account.instance_id, f_config.account.account_id,
            f_config.active_binding.binding_id);
        f_sync_engine := Tnc_sync_engine.create(server_base_url,
            f_session_token, current_ca_file,
            Trim(f_proxy_edit.Text), f_config.active_binding.local_root,
            f_filter_list.Items, 2000, '', f_config.account.instance_id,
            f_config.account.account_id,
            f_config.active_binding.binding_id,
            current_certificate_pin_sha256);
        set_sync_status(nc_sync_ui_starting);
        f_sync_engine.Start;
    except
        on err : Exception do
        begin
            FreeAndNil(f_sync_engine);
            set_sync_status(nc_sync_ui_error);
            append_activity(ui_text('Unable to start automatic upload: ',
                '无法启动自动上传：') + err.Message);
            show_tray_notification('sync-start',
                ui_text('Lazync needs attention', 'Lazync 需要处理'),
                ui_text('Automatic upload could not be started.',
                    '自动上传无法启动。'), bfError);
        end;
    end;
end;

procedure Tnc_main_form.stop_sync;
begin
    f_sync_start_pending := false;

    if Assigned(f_sync_engine) then
    begin
        f_sync_engine.Terminate;
        f_retiring_engines.Add(f_sync_engine);
        f_sync_engine := nil;
        reap_retired_engines(false);
    end;

    set_sync_status(nc_sync_ui_inactive);
    refresh_work_queue_ui(true);
end;

procedure Tnc_main_form.reap_retired_engines(wait : Boolean);
var
    engine : Tnc_sync_engine;
    index : Integer;
begin
    for index := f_retiring_engines.Count - 1 downto 0 do
    begin
        engine := Tnc_sync_engine(f_retiring_engines[index]);

        if wait or engine.Finished then
        begin
            f_retiring_engines.Delete(index);
            engine.Free;
        end;
    end;
end;

procedure Tnc_main_form.start_request(kind : Tnc_http_task_kind; url : string;
    needs_session : Boolean);
var
    session_token : string;
    password : string;
    task : Tnc_http_task;
    timeout_ms : Integer;
    username : string;
begin
    cleanup_delivered_tasks;

    if f_busy then
    begin
        exit;
    end;

    if (server_base_url = '') then
    begin
        f_login_status_label.Caption := ui_text('Server URL is required.',
            '必须填写服务器地址。');
        exit;
    end;

    session_token := '';
    username := '';
    password := '';
    timeout_ms := 10000;

    if kind = nc_http_task_login then
    begin
        username := Trim(f_username_edit.Text);
        password := f_password_edit.Text;

        if username = '' then
        begin
            f_login_status_label.Caption := ui_text('Username is required.',
                '必须填写用户名。');
            exit;
        end;

        if password = '' then
        begin
            f_login_status_label.Caption := ui_text('Password is required.',
                '必须填写密码。');
            exit;
        end;

        if not nc_url_allows_credentials(server_base_url) then
        begin
            f_login_status_label.Caption := ui_text(
                'Passwords require HTTPS, except on this computer.',
                '密码必须通过 HTTPS 发送，本机回环连接除外。');
            exit;
        end;

        timeout_ms := 30000;
    end
    else if needs_session then
    begin
        session_token := f_session_token;

        if session_token = '' then
        begin
            f_login_status_label.Caption := ui_text(
                'Sign in before accessing files.', '请先登录再访问文件。');
            exit;
        end;
    end;

    task := Tnc_http_task.create(kind, url, session_token, username,
        password, current_ca_file, Trim(f_proxy_edit.Text), timeout_ms,
        @request_complete, current_certificate_pin_sha256);
    f_tasks.Add(task);
    set_busy(true);
    task.Start;
end;

procedure Tnc_main_form.start_device_request(kind : Tnc_http_task_kind);
var
    device_id : string;
    device_name : string;
    device_token : string;
    session_token : string;
    task : Tnc_http_task;
    url : string;
begin
    cleanup_delivered_tasks;

    if f_busy then
    begin
        exit;
    end;

    if server_base_url = '' then
    begin
        f_login_status_label.Caption := ui_text(
            'Server URL is required.', '必须填写服务器地址。');
        exit;
    end;

    if not nc_url_allows_credentials(server_base_url) then
    begin
        f_login_status_label.Caption := ui_text(
            'Device credentials require HTTPS, except on this computer.',
            '设备凭据必须通过 HTTPS 发送，本机回环连接除外。');
        set_sync_status(nc_sync_ui_error);
        exit;
    end;

    device_id := '';
    device_name := '';
    device_token := '';
    session_token := '';

    case kind of
        nc_http_task_device_issue:
        begin
            url := device_issue_url;
            session_token := f_session_token;
            device_name := f_config.device_name;
        end;

        nc_http_task_device_refresh:
        begin
            if not f_config.has_binding then
            begin
                exit;
            end;

            url := device_refresh_url;
            device_id := f_config.account.device_id;
            device_token := f_device_token;
        end;

        nc_http_task_device_rename:
        begin
            if not f_config.has_binding then
            begin
                exit;
            end;

            url := device_rename_url;
            session_token := f_session_token;
            device_id := f_config.account.device_id;
            device_name := f_config.device_name;
        end;

        nc_http_task_device_revoke:
        begin
            url := device_revoke_url;
            session_token := f_session_token;
            device_id := f_pending_device_id;
            device_token := f_pending_device_token;
        end;

        nc_http_task_logout:
        begin
            url := server_base_url + '/api/v1/auth/logout';
            session_token := f_session_token;
        end;

        else
        begin
            raise Exception.Create('Unsupported device request kind.');
        end;
    end;

    if ((kind = nc_http_task_device_refresh) or
        (kind = nc_http_task_device_revoke)) and
        ((device_id = '') or (device_token = '')) then
    begin
        exit;
    end;

    if (kind = nc_http_task_device_rename) and
        ((session_token = '') or (device_id = '') or (device_name = '')) then
    begin
        exit;
    end;

    task := Tnc_http_task.create_device(kind, url, session_token, device_id,
        device_token, device_name, current_ca_file,
        Trim(f_proxy_edit.Text), 30000, @request_complete,
        current_certificate_pin_sha256);
    f_tasks.Add(task);
    set_busy(true);
    task.Start;
end;

procedure Tnc_main_form.start_certificate_probe(
    retry_kind : Tnc_http_task_kind; verification_error : string);
begin
    if f_certificate_retry_pending or
        (Copy(LowerCase(server_base_url), 1, 8) <> 'https://') then
    begin
        exit;
    end;

    f_certificate_retry_kind := retry_kind;
    f_certificate_retry_pending := true;
    f_certificate_verification_error := verification_error;
    f_login_status_label.Caption := ui_text(
        'Reading the server certificate without sending credentials...',
        '正在读取服务器证书，不会发送账号凭据...');
    append_activity(f_login_status_label.Caption);
    start_request(nc_http_task_certificate_probe, health_url, false);

    if not f_busy then
    begin
        f_certificate_retry_pending := false;
    end;
end;

procedure Tnc_main_form.request_complete(task : Tnc_http_task);
var
    account_id : string;
    binding_id : string;
    credential_id : string;
    data : TJSONData;
    device_id : string;
    device_token : string;
    endpoint_update_failed : Boolean;
    existing_active : Boolean;
    existing_binding_id : string;
    instance_id : string;
    legacy_marker : Boolean;
    login_after_health : Boolean;
    logout_session_token : string;
    marker_activated : Boolean;
    next_kind : Tnc_http_task_kind;
    old_certificate_pin_sha256 : string;
    old_device_id : string;
    old_last_proxy_url : string;
    old_last_server_url : string;
    old_proxy_url : string;
    old_server_url : string;
    response_session_token : string;
    refresh_after : Boolean;
    probe_after : Boolean;
    response : Tnc_http_result;
    response_json : TJSONObject;
    selected_folder : string;
    start_next : Boolean;
    retry_after_certificate : Boolean;
    retry_kind : Tnc_http_task_kind;
    task_kind : Tnc_http_task_kind;
    username : string;
    was_bound : Boolean;
begin
    if f_closing then
    begin
        exit;
    end;

    task.WaitFor;
    task_kind := task.kind;
    response := task.response;
    refresh_after := false;
    start_next := false;
    login_after_health := false;
    logout_session_token := '';
    endpoint_update_failed := false;
    probe_after := false;
    retry_after_certificate := false;
    retry_kind := nc_http_task_health;
    next_kind := nc_http_task_health;

    try
        if not response.ok then
        begin
            append_activity(Format('%s: %s', [response.error_code,
                response.error_message]));

            probe_after := (task_kind <> nc_http_task_certificate_probe) and
                nc_http_result_needs_certificate_probe(response) and
                (Copy(LowerCase(server_base_url), 1, 8) = 'https://');

            if not probe_after then
            begin
                case task_kind of
                nc_http_task_certificate_probe:
                begin
                    f_certificate_retry_pending := false;
                    f_login_status_label.Caption := ui_text(
                        'TLS verification failed and the certificate could not be read: ',
                        'TLS 验证失败，并且无法读取服务器证书：') +
                        f_certificate_verification_error + ' / ' +
                        response.error_message;

                    if f_certificate_retry_kind =
                        nc_http_task_device_refresh then
                    begin
                        set_authenticated(false);
                        schedule_auto_login_retry;
                        set_sync_status(nc_sync_ui_reconnecting);
                    end
                    else
                    begin
                        set_sync_status(nc_sync_ui_error);
                    end;

                    if f_certificate_retry_kind =
                        nc_http_task_device_revoke then
                    begin
                        f_pending_device_id := '';
                        f_pending_device_token := '';
                        f_unbind_pending := false;

                        if f_authenticated then
                        begin
                            start_sync;
                        end;
                    end;

                    f_certificate_verification_error := '';
                end;

                nc_http_task_health:
                begin
                    if f_endpoint_update_pending then
                    begin
                        f_endpoint_update_pending := false;
                        f_endpoint_reauth_after_health := false;
                        update_binding_ui;
                        f_login_status_label.Caption := ui_text(
                            'The new endpoint is unavailable. The previous endpoint is still in use.',
                            '新连接地址不可用，仍使用原连接地址。');

                        if f_authenticated then
                        begin
                            start_sync;
                        end;
                    end
                    else
                    begin
                        f_login_status_label.Caption := ui_text(
                            'Server test failed: ', '服务器测试失败：') +
                            response.error_message;
                    end;
                end;

                nc_http_task_login:
                begin
                    endpoint_update_failed := f_endpoint_update_pending;

                    if f_endpoint_update_pending then
                    begin
                        f_endpoint_update_pending := false;
                        f_endpoint_reauth_after_health := false;
                        update_binding_ui;
                    end;

                    set_authenticated(false);
                    f_reauth_required := f_config.has_binding;

                    if endpoint_update_failed then
                    begin
                        f_login_status_label.Caption := ui_text(
                            'The new endpoint was rejected. The previous endpoint is still configured.',
                            '新连接地址验证失败，已恢复原连接地址。');
                    end
                    else if response.status_code = 401 then
                    begin
                        f_login_status_label.Caption := ui_text(
                            'The username or password was rejected.',
                            '用户名或密码不正确。');
                    end
                    else
                    begin
                        f_login_status_label.Caption := ui_text(
                            'Sign-in failed: ', '登录失败：') +
                            response.error_message;
                    end;

                    set_sync_status(nc_sync_ui_error);
                    update_binding_ui;
                end;

                nc_http_task_device_refresh:
                begin
                    if f_endpoint_update_pending then
                    begin
                        f_endpoint_update_pending := false;
                        f_endpoint_reauth_after_health := false;
                        update_binding_ui;
                        f_login_status_label.Caption := ui_text(
                            'The new endpoint was rejected. The previous endpoint is still in use.',
                            '新连接地址验证失败，仍使用原连接地址。');
                        append_activity(f_login_status_label.Caption + ' ' +
                            response.error_message);

                        if f_authenticated then
                        begin
                            start_sync;
                        end;
                    end
                    else
                    begin
                        set_authenticated(false);

                        if response.status_code = 401 then
                        begin
                            invalidate_device_credential;
                        end
                        else if response.connection_failure then
                        begin
                            f_login_status_label.Caption := ui_text(
                                'Offline. Lazync will reconnect automatically.',
                                '当前离线，Lazync 将自动重新连接。');
                            schedule_auto_login_retry;
                            set_sync_status(nc_sync_ui_reconnecting);
                        end
                        else if (response.status_code = 429) or
                            (response.status_code = 502) or
                            (response.status_code = 503) or
                            (response.status_code = 504) then
                        begin
                            { The server is throttling, restarting, or behind
                              an unavailable proxy; the credential is intact. }
                            f_login_status_label.Caption := ui_text(
                                'The server is temporarily unavailable. Lazync will reconnect automatically.',
                                '服务器暂时不可用，Lazync 将自动重新连接。');
                            schedule_auto_login_retry;
                            set_sync_status(nc_sync_ui_reconnecting);
                        end
                        else
                        begin
                            f_login_status_label.Caption := ui_text(
                                'Automatic reconnect failed: ',
                                '自动重连失败：') + response.error_message;
                            set_sync_status(nc_sync_ui_error);
                            update_binding_ui;
                        end;
                    end;
                end;

                nc_http_task_device_issue:
                begin
                    endpoint_update_failed := f_endpoint_update_pending;

                    if f_endpoint_update_pending then
                    begin
                        f_endpoint_update_pending := false;
                        f_endpoint_reauth_after_health := false;
                        update_binding_ui;
                    end;

                    logout_session_token := f_session_token;
                    set_authenticated(false);
                    f_reauth_required := f_config.has_binding;
                    if endpoint_update_failed then
                    begin
                        f_login_status_label.Caption := ui_text(
                            'The new endpoint could not be saved. The previous endpoint is still configured.',
                            '无法保存新连接地址，已恢复原连接地址。');
                    end
                    else
                    begin
                        f_login_status_label.Caption := ui_text(
                            'Unable to create the persistent device binding: ',
                            '无法创建设备持久绑定：') +
                            response.error_message;
                    end;
                    set_sync_status(nc_sync_ui_error);
                    update_binding_ui;

                    if logout_session_token <> '' then
                    begin
                        f_session_token := logout_session_token;
                        start_next := true;
                        next_kind := nc_http_task_logout;
                    end;
                end;

                nc_http_task_device_revoke:
                begin
                    if f_unbind_pending then
                    begin
                        f_login_status_label.Caption := ui_text(
                            'Sign-out failed. The account and folder remain bound.',
                            '退出失败，账号与目录仍保持绑定。');
                        append_activity(f_login_status_label.Caption + ' ' +
                            response.error_message);
                        show_tray_notification('device-revoke',
                            ui_text('Lazync sign-out failed',
                                'Lazync 退出失败'),
                            ui_text(
                                'The server could not revoke this device. The existing binding was retained.',
                                '服务器未能撤销此设备，现有绑定已保留。'),
                            bfWarning);

                        if f_authenticated then
                        begin
                            start_sync;
                        end;
                    end
                    else
                    begin
                        append_activity(ui_text(
                            'A temporary device credential could not be revoked.',
                            '无法撤销临时设备凭据。'));
                    end;

                    f_pending_device_id := '';
                    f_pending_device_token := '';
                    f_unbind_pending := false;
                end;

                nc_http_task_device_rename:
                begin
                    if response.status_code = 404 then
                    begin
                        append_activity(ui_text(
                            'Device name saved locally (server does not support remote device rename yet).',
                            '设备名称已在本地保存（服务端尚未支持远程重命名接口）。'));
                    end
                    else
                    begin
                        append_activity(ui_text(
                            'Unable to update the device name on the server: ',
                            '无法同步更新服务端设备名称：') +
                            response.error_message);
                    end;
                end;

                nc_http_task_entries:
                begin
                    if response.status_code = 401 then
                    begin
                        set_authenticated(false);
                        f_login_status_label.Caption := ui_text(
                            'The session expired. Reconnecting.',
                            '会话已过期，正在重新连接。');

                        if (f_device_token <> '') and f_config.has_binding then
                        begin
                            f_auto_login_pending := true;
                            f_auto_login_retry_at := 0;
                            set_sync_status(nc_sync_ui_reconnecting);
                        end
                        else
                        begin
                            f_reauth_required := f_config.has_binding;
                            update_binding_ui;
                        end;
                    end;

                    f_files_summary_label.Caption := ui_text(
                        'Unable to load this folder: ',
                        '无法加载当前目录：') + response.error_message;
                end;
                end;
            end;
        end
        else
        begin
            case task_kind of
                nc_http_task_certificate_probe:
                begin
                    f_certificate_retry_pending := false;
                    retry_kind := f_certificate_retry_kind;

                    if SameText(response.certificate_sha256,
                        current_certificate_pin_sha256) then
                    begin
                        f_login_status_label.Caption := ui_text(
                            'The certificate matches the saved fingerprint, but the connection still failed: ',
                            '证书与已保存指纹一致，但连接仍然失败：') +
                            f_certificate_verification_error;

                        if retry_kind = nc_http_task_device_refresh then
                        begin
                            set_authenticated(false);
                            schedule_auto_login_retry;
                            set_sync_status(nc_sync_ui_reconnecting);
                        end
                        else
                        begin
                            set_sync_status(nc_sync_ui_error);
                        end;

                        if retry_kind = nc_http_task_device_revoke then
                        begin
                            f_pending_device_id := '';
                            f_pending_device_token := '';
                            f_unbind_pending := false;

                            if f_authenticated then
                            begin
                                start_sync;
                            end;
                        end
                        else if retry_kind =
                            nc_http_task_device_issue then
                        begin
                            set_authenticated(false);
                        end;
                    end
                    else if f_shutdown_pending or f_exit_requested then
                    begin
                        { Closing: the certificate was neither accepted nor
                          rejected, so nothing is recorded. }
                    end
                    else if confirm_certificate(task) then
                    begin
                        f_pending_certificate_pin_sha256 :=
                            response.certificate_sha256;
                        retry_after_certificate := true;
                        f_login_status_label.Caption := ui_text(
                            'Certificate accepted. Verifying the server identity...',
                            '已接受证书，正在验证服务器身份...');
                        append_activity(f_login_status_label.Caption);
                    end
                    else
                    begin
                        f_auto_login_pending := false;
                        f_certificate_review_required :=
                            f_config.has_binding;
                        f_login_status_label.Caption := ui_text(
                            'The server certificate was not trusted. No credentials were sent.',
                            '未信任服务器证书，客户端没有发送账号凭据。');
                        set_sync_status(nc_sync_ui_error);
                        update_binding_ui;

                        if retry_kind = nc_http_task_device_revoke then
                        begin
                            f_pending_device_id := '';
                            f_pending_device_token := '';
                            f_unbind_pending := false;

                            if f_authenticated then
                            begin
                                start_sync;
                            end;
                        end
                        else if retry_kind = nc_http_task_device_issue then
                        begin
                            set_authenticated(false);
                        end;
                    end;

                    f_certificate_verification_error := '';
                end;

                nc_http_task_health:
                begin
                    if f_endpoint_update_pending then
                    begin
                        data := GetJSON(UTF8String(response.body));
                        try
                            if (not Assigned(data)) or (data.JSONType <> jtObject) then
                            begin
                                raise Exception.Create(
                                    'Health response is not a JSON object.');
                            end;

                            response_json := TJSONObject(data);
                            instance_id := LowerCase(response_json.Get(
                                'instance_id', ''));

                            if instance_id <>
                                f_config.account.instance_id then
                            begin
                                raise Exception.Create(ui_text(
                                    'The new endpoint belongs to a different Lazync server.',
                                    '新的连接地址属于另一台 Lazync 服务器。'));
                            end;
                        finally
                            data.Free;
                        end;

                        login_after_health :=
                            f_endpoint_reauth_after_health;
                        f_endpoint_reauth_after_health := false;

                        if not login_after_health then
                        begin
                            start_next := true;
                            next_kind := nc_http_task_device_refresh;
                        end;

                        f_login_status_label.Caption := ui_text(
                            'Server identity verified. Authenticating...',
                            '服务器身份已验证，正在认证...');
                        append_activity(f_login_status_label.Caption);
                    end
                    else
                    begin
                        f_login_status_label.Caption := ui_text(
                            'Server is reachable.', '服务器可访问。');
                        append_activity(ui_text(
                            'Server health check succeeded.',
                            '服务器健康检查成功。'));
                    end;
                end;

                nc_http_task_login:
                begin
                    nc_parse_login_response(response.body,
                        response_session_token, instance_id, account_id,
                        username);
                    f_session_token := response_session_token;

                    f_pending_instance_id := instance_id;
                    f_pending_account_id := account_id;
                    f_pending_username := username;

                    if f_config.has_binding then
                    begin
                        if (f_config.account.instance_id <> instance_id) or
                            (f_config.account.account_id <> account_id) then
                        begin
                            raise Exception.Create(ui_text(
                                'This endpoint belongs to a different server or account.',
                                '此地址属于其他服务器或账号。'));
                        end;

                        f_pending_folder :=
                            f_config.active_binding.local_root;
                        f_pending_binding_id :=
                            f_config.active_binding.binding_id;
                        f_pending_binding_active := true;
                        start_next := true;
                        next_kind := nc_http_task_device_issue;
                    end
                    else
                    begin
                        selected_folder := ExpandFileName(
                            Trim(f_folder_edit.Text));
                        nc_validate_managed_folder_candidate(
                            selected_folder, instance_id, account_id,
                            true, existing_binding_id, legacy_marker,
                            existing_active);

                        if existing_binding_id <> '' then
                        begin
                            binding_id := existing_binding_id;
                        end
                        else
                        begin
                            binding_id := nc_make_unique_id;
                        end;

                        f_pending_folder := selected_folder;
                        f_pending_binding_id := binding_id;
                        f_pending_binding_active := existing_active;
                        start_next := true;
                        next_kind := nc_http_task_device_issue;
                        f_login_status_label.Caption := ui_text(
                            'Creating the folder binding...',
                            '正在创建目录绑定...');
                    end;
                end;

                nc_http_task_device_issue:
                begin
                    nc_parse_device_response(response.body, instance_id,
                        account_id, device_id, device_token);

                    if (instance_id <> f_pending_instance_id) or
                        (account_id <> f_pending_account_id) then
                    begin
                        raise Exception.Create(
                            'Device response identity does not match the login.');
                    end;

                    f_pending_device_id := device_id;
                    f_pending_device_token := device_token;
                    was_bound := f_config.has_binding;

                    if was_bound then
                    begin
                        old_device_id := f_config.account.device_id;
                        old_server_url := f_config.account.server_url;
                        old_certificate_pin_sha256 :=
                            f_config.account.certificate_pin_sha256;
                        old_proxy_url := f_config.account.proxy_url;
                        old_last_server_url := f_config.last_server_url;
                        old_last_proxy_url := f_config.last_proxy_url;
                        try
                            nc_store_device_token(
                                f_config.account.credential_id,
                                device_token);
                            f_config.account.device_id := device_id;

                            if f_endpoint_update_pending then
                            begin
                                f_config.account.server_url := server_base_url;
                                f_config.account.proxy_url :=
                                    Trim(f_proxy_edit.Text);
                                f_config.last_server_url :=
                                    f_config.account.server_url;
                                f_config.last_proxy_url :=
                                    f_config.account.proxy_url;
                            end;

                            if f_pending_certificate_pin_sha256 <> '' then
                            begin
                                f_config.account.certificate_pin_sha256 :=
                                    f_pending_certificate_pin_sha256;
                            end;

                            f_config.save;
                        except
                            f_config.account.device_id := old_device_id;
                            f_config.account.server_url := old_server_url;
                            f_config.account.certificate_pin_sha256 :=
                                old_certificate_pin_sha256;
                            f_config.account.proxy_url := old_proxy_url;
                            f_config.last_server_url := old_last_server_url;
                            f_config.last_proxy_url := old_last_proxy_url;

                            if f_device_token <> '' then
                            begin
                                nc_store_device_token(
                                    f_config.account.credential_id,
                                    f_device_token);
                            end
                            else
                            begin
                                nc_delete_device_token(
                                    f_config.account.credential_id);
                            end;

                            start_next := true;
                            next_kind := nc_http_task_device_revoke;
                            raise;
                        end;
                    end
                    else
                    begin
                        credential_id := nc_make_unique_id;
                        marker_activated := false;
                        try
                            nc_bind_managed_folder(f_pending_folder,
                                f_pending_instance_id,
                                f_pending_account_id,
                                f_pending_binding_id);
                            marker_activated := true;
                            nc_store_device_token(credential_id,
                                device_token);
                            f_config.establish_binding(
                                f_pending_instance_id,
                                f_pending_account_id,
                                f_pending_username, server_base_url,
                                '',
                                Trim(f_proxy_edit.Text), credential_id,
                                f_pending_binding_id, device_id,
                                f_pending_folder, '', f_filter_list.Items,
                                f_pending_certificate_pin_sha256);
                            f_config.save;
                        except
                            if f_config.has_binding then
                            begin
                                f_config.clear_binding;
                            end;

                            try
                                nc_delete_device_token(credential_id);
                            except
                                on cleanup_error : Exception do
                                begin
                                    append_activity(cleanup_error.Message);
                                end;
                            end;

                            if marker_activated and
                                (not f_pending_binding_active) then
                            begin
                                try
                                    nc_unbind_managed_folder(
                                        f_pending_folder,
                                        f_pending_instance_id,
                                        f_pending_account_id,
                                        f_pending_binding_id);
                                except
                                    on cleanup_error : Exception do
                                    begin
                                        append_activity(
                                            cleanup_error.Message);
                                    end;
                                end;
                            end;

                            start_next := true;
                            next_kind := nc_http_task_device_revoke;
                            raise;
                        end;
                    end;

                    f_device_token := device_token;
                    f_pending_device_token := '';
                    f_pending_device_id := '';
                    f_pending_certificate_pin_sha256 := '';
                    f_endpoint_update_pending := false;
                    f_certificate_review_required := false;
                    f_reauth_required := false;
                    f_auto_login_pending := false;
                    f_auto_login_retry_delay_ms :=
                        nc_auto_login_initial_retry_ms;
                    remove_legacy_credentials;
                    f_password_edit.Text := '';
                    set_authenticated(true);
                    update_binding_ui;
                    start_sync;
                    f_login_status_label.Caption := ui_text(
                        'This account and folder are bound.',
                        '账号与本地目录已绑定。');
                    append_activity(ui_text(
                        'Persistent account and folder binding created.',
                        '已创建持久账号与目录绑定。'));
                    f_page_control.ActivePage := f_files_tab;
                    refresh_after := true;
                end;

                nc_http_task_device_refresh:
                begin
                    nc_parse_refresh_response(response.body,
                        response_session_token, instance_id, account_id);

                    if (instance_id <> f_config.account.instance_id) or
                        (account_id <> f_config.account.account_id) then
                    begin
                        raise Exception.Create(
                            'Refresh response identity does not match the binding.');
                    end;

                    f_session_token := response_session_token;

                    if f_endpoint_update_pending then
                    begin
                        old_server_url := f_config.account.server_url;
                        old_certificate_pin_sha256 :=
                            f_config.account.certificate_pin_sha256;
                        old_proxy_url := f_config.account.proxy_url;
                        old_last_server_url := f_config.last_server_url;
                        old_last_proxy_url := f_config.last_proxy_url;
                        f_config.account.server_url := server_base_url;
                        f_config.account.proxy_url := Trim(f_proxy_edit.Text);
                        if f_pending_certificate_pin_sha256 <> '' then
                        begin
                            f_config.account.certificate_pin_sha256 :=
                                f_pending_certificate_pin_sha256;
                        end;
                        f_config.last_server_url :=
                            f_config.account.server_url;
                        f_config.last_proxy_url := f_config.account.proxy_url;
                        try
                            f_config.save;
                        except
                            f_config.account.server_url := old_server_url;
                            f_config.account.certificate_pin_sha256 :=
                                old_certificate_pin_sha256;
                            f_config.account.proxy_url := old_proxy_url;
                            f_config.last_server_url := old_last_server_url;
                            f_config.last_proxy_url := old_last_proxy_url;
                            raise;
                        end;

                        f_endpoint_update_pending := false;
                        append_activity(ui_text(
                            'The verified server endpoint was saved.',
                            '已保存验证通过的服务器连接地址。'));
                    end;

                    persist_pending_certificate_pin;

                    f_auto_login_pending := false;
                    f_auto_login_retry_delay_ms :=
                        nc_auto_login_initial_retry_ms;
                    f_reauth_required := false;
                    f_certificate_review_required := false;
                    set_authenticated(true);
                    start_sync;
                    f_login_status_label.Caption := ui_text(
                        'Connected using this device binding.',
                        '已通过设备绑定连接。');
                    append_activity(ui_text(
                        'Persistent device session restored.',
                        '已恢复持久设备会话。'));
                    refresh_after := true;
                end;

                nc_http_task_device_revoke:
                begin
                    if f_unbind_pending then
                    begin
                        complete_local_unbind;
                    end
                    else
                    begin
                        f_pending_device_id := '';
                        f_pending_device_token := '';
                        append_activity(ui_text(
                            'The temporary device credential was revoked.',
                            '已撤销临时设备凭据。'));
                    end;

                    f_unbind_pending := false;
                end;

                nc_http_task_device_rename:
                begin
                    persist_pending_certificate_pin;
                    append_activity(ui_text(
                        'Device name updated on server.',
                        '服务端设备名称已更新。'));
                end;

                nc_http_task_logout:
                begin
                    f_session_token := '';
                end;

                nc_http_task_entries:
                begin
                    persist_pending_certificate_pin;
                    parse_remote_directory(response.body);
                    append_activity(ui_text('Remote folder refreshed.',
                        '远程目录已刷新。'));
                end;
            end;
        end;
    except
        on err : Exception do
        begin
            if (task_kind in [nc_http_task_health, nc_http_task_login,
                nc_http_task_device_issue, nc_http_task_device_refresh]) and
                f_endpoint_update_pending then
            begin
                endpoint_update_failed := true;
                f_endpoint_update_pending := false;
                f_endpoint_reauth_after_health := false;
                update_binding_ui;

                if f_authenticated then
                begin
                    start_sync;
                end;
            end;

            if (task_kind in [nc_http_task_login,
                nc_http_task_device_issue]) and (not start_next) and
                (f_session_token <> '') then
            begin
                start_next := true;
                next_kind := nc_http_task_logout;
            end;

            append_activity(ui_text('Request handling failed: ',
                '请求处理失败：') + err.Message);
            set_sync_status(nc_sync_ui_error);

            if task_kind = nc_http_task_entries then
            begin
                f_files_summary_label.Caption := ui_text(
                    'Unable to read the folder response.',
                    '无法读取目录响应。');
            end
            else
            begin
                if endpoint_update_failed then
                begin
                    f_login_status_label.Caption := ui_text(
                        'The new endpoint could not be verified. The previous endpoint is still configured. ',
                        '新连接地址验证失败，已恢复原连接地址。') +
                        err.Message;
                end
                else
                begin
                    f_login_status_label.Caption := err.Message;
                end;
            end;
        end;
    end;

    set_busy(false);

    if probe_after and (not f_closing) then
    begin
        start_certificate_probe(task_kind, response.error_message);
    end
    else if retry_after_certificate and (not f_closing) then
    begin
        case retry_kind of
            nc_http_task_health:
                start_request(nc_http_task_health, health_url, false);

            nc_http_task_login:
                start_request(nc_http_task_login, login_url, false);

            nc_http_task_device_issue,
            nc_http_task_device_refresh,
            nc_http_task_device_rename,
            nc_http_task_device_revoke,
            nc_http_task_logout:
                start_device_request(retry_kind);

            nc_http_task_entries:
                start_request(nc_http_task_entries,
                    directory_entries_url, true);

            nc_http_task_session:
                start_request(nc_http_task_session,
                    server_base_url + '/api/v1/session', true);
        end;
    end
    else if login_after_health and (not f_closing) then
    begin
        start_request(nc_http_task_login, login_url, false);
    end
    else if start_next and (not f_closing) then
    begin
        start_device_request(next_kind);
    end
    else if refresh_after and (not f_closing) then
    begin
        start_request(nc_http_task_entries, directory_entries_url, true);
    end;

    device_token := '';
    logout_session_token := '';
    response_session_token := '';
end;

function Tnc_main_form.item_is_filtered(relative_path : string;
    is_directory : Boolean) : Boolean;
var
    index : Integer;
    kind_text : string;
    pattern : string;
    rule : Tnc_filter_rule;
    separator_pos : Integer;
begin
    result := false;

    for index := 0 to f_filter_list.Items.Count - 1 do
    begin
        separator_pos := Pos(': ', f_filter_list.Items[index]);

        if separator_pos <= 0 then
        begin
            continue;
        end;

        kind_text := Copy(f_filter_list.Items[index], 1, separator_pos - 1);
        pattern := Copy(f_filter_list.Items[index], separator_pos + 2,
            MaxInt);

        if kind_text = 'file' then
        begin
            rule := nc_make_filter_rule(nc_filter_exact_file, pattern, true);
        end
        else if kind_text = 'directory' then
        begin
            rule := nc_make_filter_rule(nc_filter_exact_dir, pattern, true);
        end
        else if kind_text = 'extension' then
        begin
            rule := nc_make_filter_rule(nc_filter_extension, pattern, true);
        end
        else
        begin
            rule := nc_make_filter_rule(nc_filter_glob, pattern, true);
        end;

        if nc_filter_match_path(rule, relative_path, is_directory) then
        begin
            result := true;
            exit;
        end;
    end;
end;

procedure Tnc_main_form.parse_remote_directory(content : RawByteString);
var
    directory_path : string;
    entries : Tnc_remote_entries;
    total_count : Integer;
begin
    nc_parse_remote_directory(content, directory_path, total_count, entries);
    f_files_directory := directory_path;
    f_files_total_count := total_count;
    f_remote_entries := entries;
    f_files_loaded := true;
    render_remote_entries;
end;

procedure Tnc_main_form.render_remote_entries;
var
    index : Integer;
    item : TListItem;
    is_directory : Boolean;
    shown_count : Integer;
begin
    shown_count := 0;
    f_file_list.Items.BeginUpdate;
    try
        f_file_list.Items.Clear;

        for index := 0 to Length(f_remote_entries) - 1 do
        begin
            is_directory := f_remote_entries[index].kind =
                nc_remote_entry_directory;

            if item_is_filtered(f_remote_entries[index].relative_path,
                is_directory) then
            begin
                continue;
            end;

            item := f_file_list.Items.Add;
            item.Caption := f_remote_entries[index].name;
            item.Data := Pointer(PtrUInt(index + 1));
            item.ImageIndex := shell_icon_index(f_remote_entries[index].name,
                is_directory);

            if is_directory then
            begin
                item.SubItems.Add('-');
            end
            else
            begin
                item.SubItems.Add(nc_format_file_size(
                    f_remote_entries[index].size));
            end;

            if f_remote_entries[index].modified_unix > 0 then
            begin
                item.SubItems.Add(FormatDateTime('yyyy-mm-dd hh:nn',
                    UnixToDateTime(
                    f_remote_entries[index].modified_unix, false)));
            end
            else
            begin
                item.SubItems.Add('-');
            end;

            Inc(shown_count);
        end;
    finally
        f_file_list.Items.EndUpdate;
    end;

    if f_files_total_count = 0 then
    begin
        f_files_summary_label.Caption := ui_text('This folder is empty.',
            '当前目录为空。');
    end
    else
    begin
        f_files_summary_label.Caption := Format(ui_text(
            '%d shown of %d items in this folder',
            '当前目录显示 %d 项，共 %d 项'),
            [shown_count, f_files_total_count]);
    end;

    update_file_navigation;
end;

procedure Tnc_main_form.update_file_navigation;
var
    display_path : string;
begin
    if f_files_directory = '' then
    begin
        display_path := '/';
        f_files_path_label.Hint := '/';
    end
    else
    begin
        display_path := '/ ' + StringReplace(f_files_directory, '/',
            ' / ', [rfReplaceAll]);
        f_files_path_label.Hint := '/' + f_files_directory;
    end;

    f_files_path_label.Caption := display_path;
    f_files_up_button.Enabled := f_authenticated and (not f_busy) and
        (f_files_directory <> '');
end;

procedure Tnc_main_form.browse_folder(sender : TObject);
var
    dialog : TSelectDirectoryDialog;
    dialog_accepted : Boolean;
    selected_folder : string;
begin
    if f_config.has_binding then
    begin
        if (not DirectoryExists(f_config.active_binding.local_root)) or
            (not OpenDocument(f_config.active_binding.local_root)) then
        begin
            show_error_dialog(ui_text('Unable to open the managed folder.',
                '无法打开托管目录。'));
        end;

        exit;
    end;

    dialog := TSelectDirectoryDialog.Create(self);
    try
        dialog.Title := ui_text(
            'Choose or create the local folder for this account',
            '选择或创建要绑定到此账号的本地目录');
        dialog.FileName := Trim(f_folder_edit.Text);

        Inc(f_modal_depth);
        try
            dialog_accepted := dialog.Execute;
        finally
            Dec(f_modal_depth);
        end;

        if dialog_accepted then
        begin
            selected_folder := ExpandFileName(dialog.FileName);
            f_folder_edit.Text := selected_folder;
            f_folder_edit.SelStart := Length(f_folder_edit.Text);
        end;
    finally
        dialog.Free;
    end;
end;

procedure Tnc_main_form.persist_filters;
begin
    try
        f_config.filters.Assign(f_filter_list.Items);
        f_config.save;

        if f_authenticated then
        begin
            start_sync;
        end;

        if f_files_loaded then
        begin
            render_remote_entries;
        end;
    except
        on err : Exception do
        begin
            append_activity(ui_text('Unable to save filters: ', '无法保存过滤规则：') +
                err.Message);
        end;
    end;
end;

procedure Tnc_main_form.persist_pending_certificate_pin;
var
    old_pin : string;
begin
    if (f_pending_certificate_pin_sha256 = '') or
        (not f_config.has_binding) then
    begin
        exit;
    end;

    if SameText(f_config.account.certificate_pin_sha256,
        f_pending_certificate_pin_sha256) then
    begin
        f_pending_certificate_pin_sha256 := '';
        exit;
    end;

    old_pin := f_config.account.certificate_pin_sha256;
    f_config.account.certificate_pin_sha256 :=
        f_pending_certificate_pin_sha256;
    try
        f_config.save;
        f_pending_certificate_pin_sha256 := '';
    except
        f_config.account.certificate_pin_sha256 := old_pin;
        raise;
    end;

    append_activity(ui_text(
        'The verified server certificate was saved for this binding.',
        '已为此绑定保存验证通过的服务器证书。'));
end;

procedure Tnc_main_form.on_test_click(sender : TObject);
begin
    append_activity(ui_text('Testing server reachability.', '正在测试服务器连通性。'));
    start_request(nc_http_task_health, health_url, false);
end;

procedure Tnc_main_form.on_login_click(sender : TObject);
var
    selected_folder : string;
begin
    if not nc_secure_credentials_available then
    begin
        f_login_status_label.Caption := ui_text(
            'Windows secure credential storage is required.',
            '需要 Windows 安全凭据存储才能建立持久绑定。');
        exit;
    end;

    if f_config.has_binding and f_certificate_review_required and
        (not f_endpoint_update_pending) and (not f_reauth_required) then
    begin
        if (f_device_token = '') and (not nc_load_device_token(
            f_config.account.credential_id, f_device_token)) then
        begin
            f_reauth_required := true;
            update_binding_ui;
            f_login_status_label.Caption := ui_text(
                'The device credential is unavailable. Enter the password to reconnect.',
                '设备凭据不可用，请输入密码重新连接。');
            f_password_edit.SetFocus;
            exit;
        end;

        f_auto_login_pending := false;
        f_login_status_label.Caption := ui_text(
            'Checking the server certificate...',
            '正在检查服务器证书...');
        set_sync_status(nc_sync_ui_starting);
        start_device_request(nc_http_task_device_refresh);
        exit;
    end;

    if f_config.has_binding and f_endpoint_update_pending then
    begin
        try
            if not nc_url_allows_credentials(server_base_url) then
            begin
                raise Exception.Create(ui_text(
                    'The new endpoint must use HTTPS, except on this computer.',
                    '新的连接地址必须使用 HTTPS，本机回环连接除外。'));
            end;

            if (not f_reauth_required) and (f_device_token = '') and
                (not nc_load_device_token(
                f_config.account.credential_id, f_device_token)) then
            begin
                f_reauth_required := true;
                update_binding_ui;
                f_password_edit.SetFocus;
                raise Exception.Create(ui_text(
                    'The device credential is unavailable. Sign in again to verify this endpoint.',
                    '设备凭据不可用，请重新登录以验证此连接地址。'));
            end;

            if f_reauth_required and (f_password_edit.Text = '') then
            begin
                raise Exception.Create(ui_text('Password is required.',
                    '必须填写密码。'));
            end;

            f_auto_login_pending := false;
            f_endpoint_reauth_after_health := f_reauth_required;
            stop_sync;
            set_sync_status(nc_sync_ui_starting);
            f_login_status_label.Caption := ui_text(
                'Verifying the new server endpoint...',
                '正在验证新的服务器连接地址...');
            append_activity(f_login_status_label.Caption);
            start_request(nc_http_task_health, health_url, false);

            if not f_busy then
            begin
                f_endpoint_reauth_after_health := false;

                if f_authenticated then
                begin
                    start_sync;
                end;

                raise Exception.Create(f_login_status_label.Caption);
            end;
        except
            on err : Exception do
            begin
                f_login_status_label.Caption := err.Message;
                append_activity(err.Message);
            end;
        end;

        exit;
    end;

    if not f_config.has_binding then
    begin
        try
            selected_folder := Trim(f_folder_edit.Text);
            if selected_folder = '' then
            begin
                raise Exception.Create(ui_text(
                    'Managed folder is required.',
                    '必须填写托管目录。'));
            end;

            selected_folder := ExpandFileName(selected_folder);
            if FileExists(selected_folder) then
            begin
                raise Exception.Create(ui_text(
                    'The managed folder path points to a file.',
                    '托管目录路径指向了一个文件。'));
            end;

            f_folder_edit.Text := selected_folder;
            f_folder_edit.SelStart := Length(f_folder_edit.Text);
        except
            on err : Exception do
            begin
                f_login_status_label.Caption := err.Message;
                f_folder_edit.SetFocus;
                exit;
            end;
        end;
    end;

    f_auto_login_pending := false;
    f_config.last_server_url := server_base_url;
    f_config.last_username := Trim(f_username_edit.Text);
    f_config.last_proxy_url := Trim(f_proxy_edit.Text);
    if not f_config.has_binding then
    begin
        f_config.sync_folder := selected_folder;
    end;
    try
        f_config.save;
    except
        on err : Exception do
        begin
            f_login_status_label.Caption := ui_text(
                'Unable to save the sign-in settings: ',
                '无法保存登录设置：') + err.Message;
            append_activity(f_login_status_label.Caption);
            exit;
        end;
    end;
    set_sync_status(nc_sync_ui_starting);
    append_activity(ui_text('Verifying the account.', '正在验证账号。'));
    start_request(nc_http_task_login, login_url, false);

    if not f_busy then
    begin
        set_sync_status(nc_sync_ui_error);
    end;
end;

procedure Tnc_main_form.on_refresh_click(sender : TObject);
begin
    f_files_summary_label.Caption := ui_text('Refreshing folder...',
        '正在刷新目录...');
    start_request(nc_http_task_entries, directory_entries_url, true);
end;

procedure Tnc_main_form.on_file_list_dbl_click(sender : TObject);
var
    entry_index : PtrUInt;
begin
    if f_busy or (not f_authenticated) or
        (not Assigned(f_file_list.Selected)) then
    begin
        exit;
    end;

    entry_index := PtrUInt(f_file_list.Selected.Data);

    if (entry_index = 0) or
        (entry_index > PtrUInt(Length(f_remote_entries))) then
    begin
        exit;
    end;

    Dec(entry_index);

    if f_remote_entries[entry_index].kind <> nc_remote_entry_directory then
    begin
        exit;
    end;

    f_files_directory := f_remote_entries[entry_index].relative_path;
    update_file_navigation;
    f_files_summary_label.Caption := ui_text('Loading folder...',
        '正在加载目录...');
    start_request(nc_http_task_entries, directory_entries_url, true);
end;

procedure Tnc_main_form.on_files_up_click(sender : TObject);
begin
    if f_busy or (not f_authenticated) or (f_files_directory = '') then
    begin
        exit;
    end;

    f_files_directory := nc_parent_directory(f_files_directory);
    update_file_navigation;
    f_files_summary_label.Caption := ui_text('Loading folder...',
        '正在加载目录...');
    start_request(nc_http_task_entries, directory_entries_url, true);
end;

procedure Tnc_main_form.on_credentials_change(sender : TObject);
begin
    if f_updating_binding_ui then
    begin
        exit;
    end;

    if f_config.has_binding then
    begin
        if sender = f_server_edit then
        begin
            f_pending_certificate_pin_sha256 := '';
            f_endpoint_update_pending :=
                server_base_url <> f_config.account.server_url;
            update_binding_ui;

            if f_endpoint_update_pending then
            begin
                f_login_status_label.Caption := ui_text(
                    'Verify the new endpoint before it is saved.',
                    '保存新连接地址前必须先验证。');
            end;
        end;
    end
    else
    begin
        f_auto_login_pending := false;

        if sender = f_server_edit then
        begin
            f_pending_certificate_pin_sha256 := '';
        end;
    end;

    update_tray;
end;

procedure Tnc_main_form.on_unlink_click(sender : TObject);
var
    device_token : string;
begin
    if (not f_config.has_binding) or f_busy then
    begin
        exit;
    end;

    if f_endpoint_update_pending then
    begin
        f_endpoint_update_pending := false;
        f_endpoint_reauth_after_health := false;
        update_binding_ui;
    end;

    if not show_confirm_dialog(ui_text(
        'Sign out and unlink this folder? Local files will not be deleted.',
        '确定退出登录并解绑此目录吗？本地文件不会被删除。')) then
    begin
        exit;
    end;

    f_auto_login_pending := false;
    device_token := '';

    try
        if not nc_load_device_token(f_config.account.credential_id,
            device_token) then
        begin
            device_token := f_device_token;
        end;

        if not nc_opaque_token_valid(device_token) then
        begin
            f_reauth_required := true;
            update_binding_ui;
            f_password_edit.SetFocus;
            raise Exception.Create(ui_text(
                'The device credential is unavailable. Sign in again before unlinking.',
                '设备凭据不可用，请重新登录后再解绑。'));
        end;

        f_pending_device_id := f_config.account.device_id;
        f_pending_device_token := device_token;
        f_unbind_pending := true;
        stop_sync;
        f_login_status_label.Caption := ui_text(
            'Revoking this device and unlinking the folder...',
            '正在撤销此设备并解绑目录...');
        append_activity(f_login_status_label.Caption);
        start_device_request(nc_http_task_device_revoke);
    except
        on err : Exception do
        begin
            f_pending_device_id := '';
            f_pending_device_token := '';
            f_unbind_pending := false;
            f_login_status_label.Caption := err.Message;
            append_activity(f_login_status_label.Caption);

            if f_authenticated then
            begin
                start_sync;
            end;
        end;
    end;

    device_token := '';
end;

procedure Tnc_main_form.on_form_close(sender : TObject;
    var close_action : TCloseAction);
begin
    if f_exit_requested or Application.Terminated then
    begin
        close_action := caFree;
    end
    else
    begin
        close_action := caHide;
    end;
end;

procedure Tnc_main_form.on_form_resize(sender : TObject);
var
    available_width : Integer;
    {$IFDEF WINDOWS}
    client_rect : Windows.TRect;
    {$ENDIF}
    name_width : Integer;
begin
    layout_tabs;

    if (not Assigned(f_file_list)) or (f_file_list.Columns.Count < 3) then
    begin
        exit;
    end;

    available_width := f_file_list.ClientWidth;
    {$IFDEF WINDOWS}
    FillChar(client_rect, SizeOf(client_rect), 0);
    if Windows.GetClientRect(Handle, client_rect) and
        (available_width > client_rect.Right - 80) then
    begin
        available_width := client_rect.Right - 80;
    end;
    {$ENDIF}
    name_width := available_width - 304;

    if name_width < 280 then
    begin
        name_width := 280;
    end;

    if f_file_list.Columns[0].Width <> name_width then
    begin
        f_file_list.Columns[0].Width := name_width;
    end;

    if f_file_list.Columns[1].Width <> 110 then
    begin
        f_file_list.Columns[1].Width := 110;
    end;

    if f_file_list.Columns[2].Width <> 170 then
    begin
        f_file_list.Columns[2].Width := 170;
    end;
end;

procedure Tnc_main_form.on_language_change(sender : TObject);
begin
    update_language;

    if is_cn then
    begin
        f_config.language := 'zh';
    end
    else
    begin
        f_config.language := 'en';
    end;

    try
        f_config.save;
    except
        on err : Exception do
        begin
            append_activity('Configuration error: ' + err.Message);
        end;
    end;
end;

procedure Tnc_main_form.on_website_click(sender : TObject);
{$IFDEF WINDOWS}
var
    operation : WideString;
    shell_result : PtrInt;
    website_url : WideString;
{$ENDIF}
begin
    {$IFDEF WINDOWS}
    operation := 'open';
    website_url := WideString(nc_project_website);
    shell_result := PtrInt(ShellExecuteW(Handle, PWideChar(operation),
        PWideChar(website_url), nil, nil, SW_SHOWNORMAL));
    if shell_result <= 32 then
    begin
        show_error_dialog(ui_text('Unable to open the project website.',
            '无法打开项目官网。'));
    end;
    {$ELSE}
    if not OpenURL(nc_project_website) then
    begin
        show_error_dialog(ui_text('Unable to open the project website.',
            '无法打开项目官网。'));
    end;
    {$ENDIF}
end;

procedure Tnc_main_form.on_website_mouse_enter(sender : TObject);
begin
    Screen.Cursor := crHandPoint;
end;

procedure Tnc_main_form.on_website_mouse_leave(sender : TObject);
begin
    Screen.Cursor := crDefault;
end;

procedure Tnc_main_form.on_save_settings_click(sender : TObject);
var
    name_changed : Boolean;
    new_device_name : string;
begin
    try
        if not f_config.has_binding then
        begin
            raise Exception.Create(ui_text(
                'Sign in and bind a folder first.',
                '请先登录并绑定本地目录。'));
        end;

        if Trim(f_device_name_edit.Text) = '' then
        begin
            new_device_name := nc_default_client_device_name;
        end
        else
        begin
            new_device_name := nc_normalize_client_device_name(
                f_device_name_edit.Text);
        end;

        name_changed := f_config.device_name <> new_device_name;
        f_config.device_name := new_device_name;
        f_device_name_edit.Text := new_device_name;
        f_config.account.proxy_url := Trim(f_proxy_edit.Text);
        f_config.last_proxy_url := Trim(f_proxy_edit.Text);
        f_config.start_with_windows := f_startup_check.Checked;
        f_config.active_binding.filters.Assign(f_filter_list.Items);

        f_config.apply_startup_setting;
        f_config.save;
        if f_authenticated then
        begin
            start_sync;

            if name_changed and (not f_busy) then
            begin
                start_device_request(nc_http_task_device_rename);
            end;
        end;
        f_settings_status_label.Caption := ui_text('Settings saved.', '设置已保存。');
        append_activity(ui_text('Settings saved.', '设置已保存。'));
    except
        on err : Exception do
        begin
            f_settings_status_label.Caption := ui_text('Save failed: ', '保存失败：') +
                err.Message;
            append_activity(f_settings_status_label.Caption);
        end;
    end;
end;

procedure Tnc_main_form.on_manage_devices_click(sender : TObject);
var
    updated_name : string;
begin
    if Assigned(sender) then
    begin
    end;

    if (not f_authenticated) or (not f_config.has_binding) or f_busy then
    begin
        exit;
    end;

    updated_name := f_config.device_name;
    Inc(f_modal_depth);
    try
        nc_show_device_manager_dialog(self, server_base_url,
            f_session_token, current_ca_file,
            current_certificate_pin_sha256, Trim(f_proxy_edit.Text),
            f_config.account.device_id, is_cn, updated_name);
    finally
        Dec(f_modal_depth);
    end;

    if f_shutdown_pending then
    begin
        exit;
    end;

    if (updated_name <> '') and (updated_name <> f_config.device_name) then
    begin
        try
            f_config.device_name := nc_normalize_client_device_name(
                updated_name);
            f_device_name_edit.Text := f_config.device_name;
            f_config.save;
        except
            on err : Exception do
            begin
                append_activity('Configuration error: ' + err.Message);
            end;
        end;
    end;
end;

procedure Tnc_main_form.on_sync_timer(sender : TObject);
begin
    if f_closing then
    begin
        exit;
    end;

    { The shutdown event resets when read, so a request is remembered. }
    if nc_client_shutdown_requested then
    begin
        f_shutdown_pending := true;
    end;

    if f_modal_depth > 0 then
    begin
        if f_shutdown_pending then
        begin
            cancel_modal_forms;
        end;

        exit;
    end;

    if f_shutdown_pending then
    begin
        f_exit_requested := true;
        Close;
        exit;
    end;

    if nc_client_activation_requested then
    begin
        show_main_window;
    end;

    on_form_resize(self);
    cleanup_delivered_tasks;

    if f_retiring_engines.Count > 0 then
    begin
        reap_retired_engines(false);

        if f_sync_start_pending and (f_retiring_engines.Count = 0) then
        begin
            f_sync_start_pending := false;
            start_sync;
        end;
    end;

    if Assigned(f_sync_engine) then
    begin
        f_sync_engine.touch_shell_status;
    end;

    drain_sync_events;
    refresh_work_queue_ui(false);

    if f_auto_login_pending and (not f_authenticated) and (not f_busy) and
        (GetTickCount64 >= f_auto_login_retry_at) then
    begin
        f_auto_login_pending := false;
        set_sync_status(nc_sync_ui_reconnecting);
        append_activity(ui_text('Reconnecting the saved device binding.',
            '正在重新连接已保存的设备绑定。'));
        start_device_request(nc_http_task_device_refresh);

        if not f_busy then
        begin
            schedule_auto_login_retry;
        end;
    end;

    if f_sync_refresh_pending and f_authenticated and (not f_busy) then
    begin
        f_sync_refresh_pending := false;
        start_request(nc_http_task_entries, directory_entries_url, true);
    end;
end;

procedure Tnc_main_form.on_query_end_session(var cancel : Boolean);
begin
    { Another program may still cancel the shutdown, so nothing changes
      here; on_end_session runs only when the session really ends. }
    cancel := false;
end;

procedure Tnc_main_form.on_end_session(sender : TObject);
begin
    { Windows ends the process soon after this returns. Sync state is saved
      as it changes, so the engines are only asked to stop; the Restart
      Manager (installer, updates) also sees the client exit promptly. }
    f_exit_requested := true;
    stop_sync;
    Close;
end;

procedure Tnc_main_form.show_error_dialog(message_text : string);
begin
    Inc(f_modal_depth);
    try
        MessageDlg(message_text, mtError, [mbOK], 0);
    finally
        Dec(f_modal_depth);
    end;
end;

function Tnc_main_form.show_confirm_dialog(message_text : string) : Boolean;
begin
    Inc(f_modal_depth);
    try
        result := MessageDlg(message_text, mtConfirmation, [mbYes, mbNo],
            0) = mrYes;
    finally
        Dec(f_modal_depth);
    end;
end;

function Tnc_main_form.confirm_certificate(task : Tnc_http_task) : Boolean;
begin
    Inc(f_modal_depth);
    try
        result := nc_confirm_server_certificate(self, server_base_url,
            current_certificate_pin_sha256, task.response.certificate_sha256,
            task.response.certificate_subject,
            task.response.certificate_issuer,
            task.response.certificate_info, f_certificate_verification_error,
            is_cn);
    finally
        Dec(f_modal_depth);
    end;

    { A shutdown that cancelled the dialog is not a rejection by the user. }
    if f_shutdown_pending then
    begin
        result := false;
    end;
end;

function Tnc_main_form.confirm_mass_deletion(delete_count : Integer;
    baseline_count : Integer) : Integer;
begin
    Inc(f_modal_depth);
    try
        result := Ord(nc_confirm_mass_deletion(self, delete_count,
            baseline_count, Trim(f_folder_edit.Text), is_cn));
    finally
        Dec(f_modal_depth);
    end;

    if f_shutdown_pending then
    begin
        result := Ord(nc_mass_delete_dialog_keep_paused);
    end;
end;

{ Ends open LCL dialogs (such as the certificate review) as cancelled.
  Native message boxes cannot be closed this way; they keep the pending
  shutdown waiting until the user answers them. }
procedure Tnc_main_form.cancel_modal_forms;
var
    index : Integer;
begin
    for index := Screen.CustomFormCount - 1 downto 0 do
    begin
        if fsModal in Screen.CustomForms[index].FormState then
        begin
            Screen.CustomForms[index].ModalResult := mrCancel;
        end;
    end;
end;

procedure Tnc_main_form.on_tray_open_click(sender : TObject);
begin
    show_main_window;
end;

procedure Tnc_main_form.on_tray_scan_click(sender : TObject);
begin
    if Assigned(f_sync_engine) and (not f_sync_paused) then
    begin
        f_sync_engine.request_scan;
        append_activity(ui_text('Immediate scan requested.',
            '已请求立即扫描。'));
    end;
end;

procedure Tnc_main_form.on_tray_pause_click(sender : TObject);
begin
    if not f_authenticated then
    begin
        exit;
    end;

    if f_sync_paused then
    begin
        f_sync_paused := false;
        append_activity(ui_text('Upload syncing resumed.',
            '上传同步已继续。'));
        start_sync;
    end
    else
    begin
        f_sync_paused := true;
        stop_sync;
        set_sync_status(nc_sync_ui_paused);
        append_activity(ui_text('Upload syncing paused.',
            '上传同步已暂停。'));
    end;
end;

procedure Tnc_main_form.on_tray_web_click(sender : TObject);
begin
    if (server_base_url = '') or (not OpenURL(web_url)) then
    begin
        append_activity(ui_text('Unable to open the Web file page.',
            '无法打开 Web 文件页。'));
    end;
end;

procedure Tnc_main_form.on_tray_exit_click(sender : TObject);
begin
    f_exit_requested := true;
    Close;
end;

procedure Tnc_main_form.on_add_filter_click(sender : TObject);
var
    message : string;
    normalized : string;
    pattern : string;
    status : Tnc_path_status;
begin
    pattern := Trim(f_filter_pattern_edit.Text);

    if (pattern = '') or (Length(pattern) > nc_max_relative_path_bytes) then
    begin
        append_activity(ui_text('Filter pattern is empty or too long.',
            '过滤模式为空或过长。'));
        exit;
    end;

    if (f_filter_kind_combo.Text = 'file') or
        (f_filter_kind_combo.Text = 'directory') then
    begin
        status := nc_check_relative_path(pattern, normalized, message);

        if (status <> nc_path_ok) then
        begin
            append_activity(ui_text('Invalid filter: ', '过滤规则无效：') + message);
            exit;
        end;

        pattern := normalized;
    end
    else if (Pos('../', nc_normalize_relative_path(pattern)) > 0) or
        (Copy(pattern, 1, 1) = '/') then
    begin
        append_activity(ui_text('Invalid filter pattern.', '过滤模式无效。'));
        exit;
    end;

    if (f_filter_list.Items.IndexOf(f_filter_kind_combo.Text + ': ' + pattern) < 0) then
    begin
        f_filter_list.Items.Add(f_filter_kind_combo.Text + ': ' + pattern);
        persist_filters;
        append_activity(ui_text('Filter added.', '过滤规则已添加。'));
    end;
end;

procedure Tnc_main_form.on_remove_filter_click(sender : TObject);
begin
    if (f_filter_list.ItemIndex >= 0) then
    begin
        f_filter_list.Items.Delete(f_filter_list.ItemIndex);
        persist_filters;
        append_activity(ui_text('Filter removed.', '过滤规则已删除。'));
    end;
end;

function Tnc_main_form.format_work_kind(kind : Tnc_work_item_kind) : string;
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

function Tnc_main_form.format_work_state(state : Tnc_work_item_state) : string;
begin
    case state of
        nc_work_queued:
            result := ui_text('Queued', '排队中');
        nc_work_transferring:
            result := ui_text('Transferring', '传输中');
        nc_work_backoff:
            result := ui_text('Retry wait', '等待重试');
        nc_work_conflict:
            result := ui_text('Conflict', '冲突');
        nc_work_cancelled:
            result := ui_text('Cancelled', '已取消');
        nc_work_ignored:
            result := ui_text('Ignored', '已忽略');
    end;
end;

function Tnc_main_form.format_work_progress(
    const item : Tnc_work_item_snapshot) : string;
var
    percent : Int64;
begin
    if item.kind = nc_work_delete then
    begin
        if item.total_bytes > 0 then
        begin
            result := nc_format_file_size(item.total_bytes);
        end
        else
        begin
            result := '-';
        end;
        exit;
    end;

    if (item.total_bytes > 0) and
        ((item.state = nc_work_transferring) or
        (item.transferred_bytes > 0)) then
    begin
        percent := (item.transferred_bytes * 100) div item.total_bytes;

        if percent < 0 then
        begin
            percent := 0;
        end
        else if percent > 100 then
        begin
            percent := 100;
        end;

        result := Format('%d%% (%s / %s)', [percent,
            nc_format_file_size(item.transferred_bytes),
            nc_format_file_size(item.total_bytes)]);
    end
    else if item.total_bytes > 0 then
    begin
        result := nc_format_file_size(item.total_bytes);
    end
    else
    begin
        result := '-';
    end;
end;

function Tnc_main_form.format_work_details(
    const item : Tnc_work_item_snapshot; now_unix : Int64) : string;
var
    remaining_seconds : Int64;
begin
    case item.state of
        nc_work_backoff,
        nc_work_conflict:
        begin
            remaining_seconds := item.retry_at_unix - now_unix;

            if remaining_seconds > 0 then
            begin
                result := Format(ui_text('Retry in %ds (#%d)',
                    '%d 秒后重试（第 %d 次）'),
                    [remaining_seconds, item.attempts]);
            end
            else
            begin
                result := Format(ui_text('Retrying soon (#%d)',
                    '即将重试（第 %d 次）'), [item.attempts]);
            end;

            if item.error_message <> '' then
            begin
                result := result + ': ' + item.error_message;
            end;
        end;

        nc_work_cancelled:
            result := ui_text('Cancelled by user', '已由用户取消');

        nc_work_ignored:
            result := ui_text('Ignored until file changes',
                '已忽略（文件变更后恢复）');

        else
            result := item.error_message;
    end;
end;

function Tnc_main_form.selected_work_item(
    out item : Tnc_work_item_snapshot) : Boolean;
var
    selected_index : Integer;
begin
    result := false;
    item := Default(Tnc_work_item_snapshot);

    if (not Assigned(f_queue_list)) or
        (not Assigned(f_queue_list.Selected)) then
    begin
        exit;
    end;

    selected_index := f_queue_list.Selected.Index;

    if (selected_index >= 0) and (selected_index < Length(f_queue_items)) then
    begin
        item := f_queue_items[selected_index];
        result := true;
    end;
end;

procedure Tnc_main_form.update_queue_buttons;
var
    has_engine : Boolean;
    has_selection : Boolean;
    item : Tnc_work_item_snapshot;
begin
    if not Assigned(f_queue_retry_button) then
    begin
        exit;
    end;

    has_selection := Assigned(f_sync_engine) and selected_work_item(item);

    if Assigned(f_queue_details_button) then
    begin
        f_queue_details_button.Enabled := has_selection;
    end;

    has_engine := has_selection and (not f_sync_paused);

    if not has_engine then
    begin
        f_queue_retry_button.Enabled := false;
        f_queue_cancel_button.Enabled := false;
        f_queue_ignore_button.Enabled := false;
        exit;
    end;

    f_queue_retry_button.Enabled := item.state <> nc_work_transferring;
    f_queue_cancel_button.Enabled := not (item.state in
        [nc_work_cancelled, nc_work_ignored]);
    f_queue_ignore_button.Enabled := item.state <> nc_work_ignored;
end;

procedure Tnc_main_form.refresh_work_queue_ui(force : Boolean);
var
    current_revision : QWord;
    has_countdown : Boolean;
    index : Integer;
    list_item : TListItem;
    now_tick : QWord;
    now_unix : Int64;
    selected_id : string;
    selected_snapshot : Tnc_work_item_snapshot;
begin
    if not Assigned(f_queue_list) then
    begin
        exit;
    end;

    if not Assigned(f_sync_engine) then
    begin
        if force or (Length(f_queue_items) > 0) or
            (f_last_queue_revision <> 0) then
        begin
            f_queue_items := nil;
            f_queue_total_count := 0;
            f_last_queue_revision := 0;
            f_queue_list.Items.Clear;
            f_queue_summary_label.Caption := ui_text('Work queue: idle',
                '工作队列：空闲');
            update_queue_buttons;
        end;
        exit;
    end;

    current_revision := f_sync_engine.work_queue_revision;
    now_tick := GetTickCount64;
    has_countdown := false;

    for index := 0 to Length(f_queue_items) - 1 do
    begin
        if f_queue_items[index].state in
            [nc_work_backoff, nc_work_conflict] then
        begin
            has_countdown := true;
            break;
        end;
    end;

    if (not force) and (current_revision = f_last_queue_revision) and
        ((not has_countdown) or
        (now_tick - f_last_queue_countdown_tick < 1000)) then
    begin
        exit;
    end;

    selected_id := '';

    if selected_work_item(selected_snapshot) then
    begin
        selected_id := selected_snapshot.item_id;
    end;

    f_last_queue_revision := current_revision;
    f_last_queue_countdown_tick := now_tick;
    f_queue_items := f_sync_engine.snapshot_work_queue(500,
        f_queue_total_count);
    now_unix := DateTimeToUnix(Now, false);

    f_queue_list.Items.BeginUpdate;
    try
        f_queue_list.Items.Clear;

        for index := 0 to Length(f_queue_items) - 1 do
        begin
            list_item := f_queue_list.Items.Add;
            list_item.Caption := f_queue_items[index].relative_path;
            list_item.SubItems.Add(format_work_kind(f_queue_items[index].kind));
            list_item.SubItems.Add(
                format_work_state(f_queue_items[index].state));
            list_item.SubItems.Add(format_work_progress(f_queue_items[index]));
            list_item.SubItems.Add(
                format_work_details(f_queue_items[index], now_unix));

            if (selected_id <> '') and
                (f_queue_items[index].item_id = selected_id) then
            begin
                list_item.Selected := true;
                list_item.Focused := true;
            end;
        end;
    finally
        f_queue_list.Items.EndUpdate;
    end;

    if f_queue_total_count <= 0 then
    begin
        f_queue_summary_label.Caption := ui_text('Work queue: idle',
            '工作队列：空闲');
    end
    else if Length(f_queue_items) < f_queue_total_count then
    begin
        f_queue_summary_label.Caption := Format(ui_text(
            'Work queue: showing %d of %d items',
            '工作队列：显示前 %d / %d 项'),
            [Length(f_queue_items), f_queue_total_count]);
    end
    else
    begin
        f_queue_summary_label.Caption := Format(ui_text(
            'Work queue: %d item(s)', '工作队列：%d 项'),
            [f_queue_total_count]);
    end;

    update_queue_buttons;
end;

procedure Tnc_main_form.on_queue_select_item(sender : TObject;
    item : TListItem; selected : Boolean);
begin
    if Assigned(sender) and Assigned(item) and selected then
    begin
    end;

    update_queue_buttons;
end;

procedure Tnc_main_form.on_queue_details_click(sender : TObject);
var
    dialog_action : Tnc_work_item_dialog_action;
    item : Tnc_work_item_snapshot;
begin
    if Assigned(sender) then
    begin
    end;

    if (not Assigned(f_sync_engine)) or (not selected_work_item(item)) then
    begin
        exit;
    end;

    Inc(f_modal_depth);
    try
        dialog_action := nc_show_work_item_dialog(self, item,
            Trim(f_folder_edit.Text), not f_sync_paused, is_cn);
    finally
        Dec(f_modal_depth);
    end;

    if f_shutdown_pending or (not Assigned(f_sync_engine)) then
    begin
        exit;
    end;

    case dialog_action of
        nc_work_dialog_retry:
        begin
            if f_sync_engine.retry_work_item(item.item_id) then
            begin
                append_activity(ui_text('Retry requested: ',
                    '已请求立即重试：') + item.relative_path);
                refresh_work_queue_ui(true);
            end;
        end;

        nc_work_dialog_cancel:
        begin
            if f_sync_engine.cancel_work_item(item.item_id) then
            begin
                append_activity(ui_text('Cancelled queue item: ',
                    '已取消队列项：') + item.relative_path);
                refresh_work_queue_ui(true);
            end;
        end;

        nc_work_dialog_ignore:
        begin
            if f_sync_engine.ignore_work_item(item.item_id) then
            begin
                append_activity(ui_text('Ignored queue item: ',
                    '已忽略队列项：') + item.relative_path);
                refresh_work_queue_ui(true);
            end;
        end;
    end;
end;

procedure Tnc_main_form.on_queue_retry_click(sender : TObject);
var
    item : Tnc_work_item_snapshot;
begin
    if Assigned(sender) then
    begin
    end;

    if Assigned(f_sync_engine) and selected_work_item(item) and
        f_sync_engine.retry_work_item(item.item_id) then
    begin
        append_activity(ui_text('Retry requested: ', '已请求立即重试：') +
            item.relative_path);
        refresh_work_queue_ui(true);
    end;
end;

procedure Tnc_main_form.on_queue_cancel_click(sender : TObject);
var
    item : Tnc_work_item_snapshot;
begin
    if Assigned(sender) then
    begin
    end;

    if Assigned(f_sync_engine) and selected_work_item(item) and
        f_sync_engine.cancel_work_item(item.item_id) then
    begin
        append_activity(ui_text('Cancelled queue item: ', '已取消队列项：') +
            item.relative_path);
        refresh_work_queue_ui(true);
    end;
end;

procedure Tnc_main_form.on_queue_ignore_click(sender : TObject);
var
    item : Tnc_work_item_snapshot;
begin
    if Assigned(sender) then
    begin
    end;

    if Assigned(f_sync_engine) and selected_work_item(item) and
        f_sync_engine.ignore_work_item(item.item_id) then
    begin
        append_activity(ui_text('Ignored queue item: ', '已忽略队列项：') +
            item.relative_path);
        refresh_work_queue_ui(true);
    end;
end;

end.
