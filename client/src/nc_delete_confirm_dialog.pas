unit nc_delete_confirm_dialog;

{$mode objfpc}{$H+}
{$codepage utf8}

interface

uses
    Controls,
    Forms;

type
    Tnc_mass_delete_dialog_choice = (
        nc_mass_delete_dialog_keep_paused,
        nc_mass_delete_dialog_approve,
        nc_mass_delete_dialog_restore
    );

function nc_confirm_mass_deletion(form_owner : TCustomForm;
    delete_count : Integer; baseline_count : Integer;
    folder_path : string; chinese : Boolean) : Tnc_mass_delete_dialog_choice;

implementation

uses
    Classes,
    ExtCtrls,
    Graphics,
    StdCtrls,
    SysUtils;

type
    Tnc_delete_confirm_dialog = class(TForm)
    private
        f_chinese : Boolean;
        function ui_text(en_text : string; cn_text : string) : string;
    public
        constructor create_dialog(form_owner : TCustomForm;
            delete_count : Integer; baseline_count : Integer;
            folder_path : string; chinese : Boolean);
    end;

function Tnc_delete_confirm_dialog.ui_text(en_text : string;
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

constructor Tnc_delete_confirm_dialog.create_dialog(form_owner : TCustomForm;
    delete_count : Integer; baseline_count : Integer;
    folder_path : string; chinese : Boolean);
var
    approve_button : TButton;
    body_panel : TPanel;
    detail_label : TLabel;
    folder_edit : TEdit;
    folder_label : TLabel;
    pause_button : TButton;
    percent_value : Integer;
    restore_button : TButton;
    summary_label : TLabel;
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

    ClientWidth := 580;
    ClientHeight := 274;
    Color := clWindow;
    Font.Name := 'Microsoft YaHei UI';
    Font.Size := 9;
    Caption := ui_text('Confirm mass file deletion', '确认大批量文件删除');

    if baseline_count > 0 then
    begin
        percent_value := Integer((Int64(delete_count) * 100) div
            Int64(baseline_count));
    end
    else
    begin
        percent_value := 100;
    end;

    body_panel := TPanel.Create(self);
    body_panel.Parent := self;
    body_panel.BevelOuter := bvNone;
    body_panel.SetBounds(20, 18, 540, 236);

    summary_label := TLabel.Create(self);
    summary_label.Parent := body_panel;
    summary_label.SetBounds(0, 0, 540, 48);
    summary_label.WordWrap := true;
    summary_label.Font.Style := [fsBold];
    summary_label.Caption := Format(ui_text(
        '%d of %d synchronized files (%d%%) are missing from your local folder.',
        '本地托管目录中有 %d / %d 个已同步文件（%d%%）被删除或缺失。'),
        [delete_count, baseline_count, percent_value]);

    folder_label := TLabel.Create(self);
    folder_label.Parent := body_panel;
    folder_label.SetBounds(0, 58, 100, 22);
    folder_label.Caption := ui_text('Local folder', '本地目录');

    folder_edit := TEdit.Create(self);
    folder_edit.Parent := body_panel;
    folder_edit.SetBounds(108, 54, 432, 30);
    folder_edit.ReadOnly := true;
    folder_edit.Color := clBtnFace;
    folder_edit.Text := folder_path;

    detail_label := TLabel.Create(self);
    detail_label.Parent := body_panel;
    detail_label.SetBounds(0, 98, 540, 74);
    detail_label.WordWrap := true;
    detail_label.Caption := ui_text(
        'Synchronization was paused before removing these files from the server. ' +
        'Deleted server files move to the Web Trash so you can still restore them later, ' +
        'or you can restore the missing files back to this computer now.',
        '为防止误删，Lazync 已在向服务端传播这批删除前暂停。' +
        '同步删除后文件会移入服务端网页回收站并保留历史版本；您也可以选择立即从服务端恢复到本地，或保持暂停稍后处理。');

    approve_button := TButton.Create(self);
    approve_button.Parent := body_panel;
    approve_button.SetBounds(0, 192, 176, 36);
    approve_button.Caption := ui_text('Delete on server', '同步删除到服务端');
    approve_button.ModalResult := mrYes;

    restore_button := TButton.Create(self);
    restore_button.Parent := body_panel;
    restore_button.SetBounds(186, 192, 176, 36);
    restore_button.Caption := ui_text('Restore from server',
        '从服务端恢复到本地');
    restore_button.ModalResult := mrRetry;

    pause_button := TButton.Create(self);
    pause_button.Parent := body_panel;
    pause_button.SetBounds(372, 192, 168, 36);
    pause_button.Caption := ui_text('Keep paused', '保持暂停稍后处理');
    pause_button.ModalResult := mrCancel;
    pause_button.Default := true;
    pause_button.Cancel := true;
    ActiveControl := pause_button;
end;

function nc_confirm_mass_deletion(form_owner : TCustomForm;
    delete_count : Integer; baseline_count : Integer;
    folder_path : string; chinese : Boolean) : Tnc_mass_delete_dialog_choice;
var
    dialog : Tnc_delete_confirm_dialog;
    modal_result : Integer;
begin
    result := nc_mass_delete_dialog_keep_paused;
    dialog := Tnc_delete_confirm_dialog.create_dialog(form_owner, delete_count,
        baseline_count, folder_path, chinese);
    try
        modal_result := dialog.ShowModal;

        if modal_result = mrYes then
        begin
            result := nc_mass_delete_dialog_approve;
        end
        else if modal_result = mrRetry then
        begin
            result := nc_mass_delete_dialog_restore;
        end;
    finally
        dialog.Free;
    end;
end;

end.
