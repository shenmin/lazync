unit nc_certificate_dialog;

{$mode objfpc}{$H+}
{$codepage utf8}

interface

uses
    Controls,
    Forms;

function nc_confirm_server_certificate(form_owner : TCustomForm;
    server_url : string; previous_sha256 : string;
    certificate_sha256 : string; certificate_subject : string;
    certificate_issuer : string; certificate_info : string;
    verification_error : string; chinese : Boolean) : Boolean;

implementation

uses
    Classes,
    ExtCtrls,
    Graphics,
    StdCtrls,
    SysUtils;

type
    Tnc_certificate_dialog = class(TForm)
    private
        f_chinese : Boolean;
        function ui_text(en_text : string; cn_text : string) : string;
        procedure add_value_row(parent_control : TWinControl;
            label_text : string; value_text : string; top_position : Integer;
            monospace : Boolean = false);
    public
        constructor create_dialog(form_owner : TCustomForm;
            server_url : string; previous_sha256 : string;
            certificate_sha256 : string; certificate_subject : string;
            certificate_issuer : string; certificate_info : string;
            verification_error : string; chinese : Boolean);
    end;

function nc_format_fingerprint(value : string) : string;
begin
    result := UpperCase(Trim(value));
end;

function Tnc_certificate_dialog.ui_text(en_text : string;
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

procedure Tnc_certificate_dialog.add_value_row(parent_control : TWinControl;
    label_text : string; value_text : string; top_position : Integer;
    monospace : Boolean);
var
    label_control : TLabel;
    value_control : TEdit;
begin
    label_control := TLabel.Create(self);
    label_control.Parent := parent_control;
    label_control.SetBounds(0, top_position + 6, 104, 22);
    label_control.Caption := label_text;

    value_control := TEdit.Create(self);
    value_control.Parent := parent_control;
    value_control.SetBounds(112, top_position, 544, 30);
    value_control.ReadOnly := true;
    value_control.Color := clBtnFace;
    value_control.Text := value_text;

    if monospace then
    begin
        value_control.Font.Name := 'Consolas';
        value_control.Font.Size := 9;
    end;
end;

constructor Tnc_certificate_dialog.create_dialog(form_owner : TCustomForm;
    server_url : string; previous_sha256 : string;
    certificate_sha256 : string; certificate_subject : string;
    certificate_issuer : string; certificate_info : string;
    verification_error : string; chinese : Boolean);
var
    button_panel : TPanel;
    cancel_button : TButton;
    content_panel : TPanel;
    details_memo : TMemo;
    details_label : TLabel;
    explanation_label : TLabel;
    old_fingerprint_label : string;
    title_label : TLabel;
    trust_button : TButton;
begin
    inherited CreateNew(form_owner, 1);
    f_chinese := chinese;
    Caption := ui_text('Review server certificate', '检查服务器证书');
    BorderStyle := bsDialog;
    BorderIcons := [biSystemMenu];
    Position := poOwnerFormCenter;
    ClientWidth := 688;
    ClientHeight := 520;
    Color := clWindow;
    Font.Name := 'Microsoft YaHei UI';
    Font.Size := 9;

    content_panel := TPanel.Create(self);
    content_panel.Parent := self;
    content_panel.Align := alClient;
    content_panel.BevelOuter := bvNone;
    content_panel.BorderSpacing.Around := 16;

    title_label := TLabel.Create(self);
    title_label.Parent := content_panel;
    title_label.SetBounds(0, 0, 656, 28);
    title_label.AutoSize := false;
    title_label.Font.Size := 12;
    title_label.Font.Style := [fsBold];
    title_label.Font.Color := $002020c0;

    if previous_sha256 = '' then
    begin
        title_label.Caption := ui_text(
            'This server certificate is not trusted automatically',
            '此服务器证书无法自动信任');
        old_fingerprint_label := '';
    end
    else
    begin
        title_label.Caption := ui_text(
            'The server certificate has changed',
            '服务器证书已经变更');
        old_fingerprint_label := nc_format_fingerprint(previous_sha256);
    end;

    explanation_label := TLabel.Create(self);
    explanation_label.Parent := content_panel;
    explanation_label.SetBounds(0, 32, 656, 46);
    explanation_label.AutoSize := false;
    explanation_label.WordWrap := true;
    explanation_label.Caption := ui_text(
        'Verify the SHA-256 fingerprint with the server administrator. Trusting it will bind future connections to this exact certificate; a later change will be blocked.',
        '请向服务器管理员核对 SHA-256 指纹。信任后，后续连接将固定到此证书；证书再次变化时客户端会阻止连接。');

    add_value_row(content_panel, ui_text('Server', '服务器'), server_url,
        84);
    add_value_row(content_panel, ui_text('Subject', '使用者'),
        certificate_subject, 120);
    add_value_row(content_panel, ui_text('Issuer', '颁发者'),
        certificate_issuer, 156);
    add_value_row(content_panel, ui_text('SHA-256', 'SHA-256'),
        nc_format_fingerprint(certificate_sha256), 192, true);

    if old_fingerprint_label <> '' then
    begin
        add_value_row(content_panel, ui_text('Previous', '原指纹'),
            old_fingerprint_label, 228, true);
    end;

    details_label := TLabel.Create(self);
    details_label.Parent := content_panel;
    details_label.SetBounds(0, 270, 656, 22);
    details_label.Caption := ui_text('Certificate details', '证书详情');

    details_memo := TMemo.Create(self);
    details_memo.Parent := content_panel;
    details_memo.SetBounds(0, 292, 656, 132);
    details_memo.ReadOnly := true;
    details_memo.ScrollBars := ssAutoBoth;
    details_memo.WordWrap := false;
    details_memo.Font.Name := 'Consolas';
    details_memo.Font.Size := 8;
    details_memo.Lines.Text := ui_text('Verification error: ',
        '验证错误：') + verification_error + LineEnding + LineEnding +
        certificate_info;

    button_panel := TPanel.Create(self);
    button_panel.Parent := self;
    button_panel.Align := alBottom;
    button_panel.Height := 64;
    button_panel.BevelOuter := bvNone;
    button_panel.Color := $00f5f5f5;

    cancel_button := TButton.Create(self);
    cancel_button.Parent := button_panel;
    cancel_button.SetBounds(420, 15, 112, 34);
    cancel_button.Caption := ui_text('Cancel', '取消');
    cancel_button.ModalResult := mrCancel;
    cancel_button.Cancel := true;
    cancel_button.Default := true;

    trust_button := TButton.Create(self);
    trust_button.Parent := button_panel;
    trust_button.SetBounds(540, 15, 132, 34);
    trust_button.Caption := ui_text('Trust certificate', '信任此证书');
    trust_button.ModalResult := mrOk;
end;

function nc_confirm_server_certificate(form_owner : TCustomForm;
    server_url : string; previous_sha256 : string;
    certificate_sha256 : string; certificate_subject : string;
    certificate_issuer : string; certificate_info : string;
    verification_error : string; chinese : Boolean) : Boolean;
var
    dialog : Tnc_certificate_dialog;
begin
    dialog := Tnc_certificate_dialog.create_dialog(form_owner, server_url,
        previous_sha256, certificate_sha256, certificate_subject,
        certificate_issuer, certificate_info, verification_error, chinese);
    try
        result := dialog.ShowModal = mrOk;
    finally
        dialog.Free;
    end;
end;

end.
