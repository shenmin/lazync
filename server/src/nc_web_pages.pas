unit nc_web_pages;

{$mode objfpc}{$H+}

interface

uses
    Classes,
    nc_file_library,
    nc_server_auth;

function nc_web_text(lang : string; en_text : string; cn_text : string) : string;
function nc_web_script : string;
function nc_render_web_error(lang : string; message : string) : string;
function nc_render_login_page(lang : string; csrf_token : string;
    error_html : string) : string;
function nc_render_files_page(lang : string; current_directory : string;
    const entries : Tnc_library_entries;
    const context : Tnc_auth_context) : string;
function nc_render_history_page(lang : string; relative_path : string;
    versions : TStrings; const context : Tnc_auth_context) : string;
function nc_render_trash_page(lang : string; const entries : Tnc_trash_entries;
    restored_path : string; const context : Tnc_auth_context) : string;
function nc_render_devices_page(lang : string;
    const devices : Tnc_auth_device_infos; notice_kind : string;
    const context : Tnc_auth_context) : string;
function nc_render_users_page(lang : string; const users : Tnc_auth_user_infos;
    const context : Tnc_auth_context;
    managed_admin_username : string) : string;
function nc_render_user_edit_page(lang : string;
    const user_info : Tnc_auth_user_info;
    const devices : Tnc_auth_device_infos; notice_kind : string;
    const context : Tnc_auth_context) : string;

implementation

uses
    DateUtils,
    httpdefs,
    SysUtils;

function nc_html_escape(value : string) : string;
begin
    result := StringReplace(value, '&', '&amp;', [rfReplaceAll]);
    result := StringReplace(result, '<', '&lt;', [rfReplaceAll]);
    result := StringReplace(result, '>', '&gt;', [rfReplaceAll]);
    result := StringReplace(result, '"', '&quot;', [rfReplaceAll]);
    result := StringReplace(result, '''', '&#39;', [rfReplaceAll]);
end;

function nc_web_text(lang : string; en_text : string; cn_text : string) : string;
begin
    if (lang = 'cn') or (lang = 'zh') then
    begin
        result := cn_text;
    end
    else
    begin
        result := en_text;
    end;
end;

function nc_brand_svg : string;
begin
    result :=
        '<svg class="brand-logo" xmlns="http://www.w3.org/2000/svg" viewBox="-24 -24 1112 326" role="img" aria-label="Lazync">' +
        '<title>Lazync</title><defs>' +
        '<linearGradient id="lz-main" gradientUnits="userSpaceOnUse" x1="18" y1="218" x2="126" y2="0"><stop offset="0" stop-color="#0A82CF"/><stop offset="1" stop-color="#0A5DC8"/></linearGradient>' +
        '<linearGradient id="lz-wave" gradientUnits="userSpaceOnUse" x1="82" y1="150" x2="240" y2="108"><stop offset="0" stop-color="#1B92DF"/><stop offset="1" stop-color="#39C5EC"/></linearGradient></defs>' +
        '<path fill="url(#lz-main)" d="M62 0H122L68 166C97 157 116 158 139 170C168 185 191 190 211 178C220 172 227 163 232 154C229 178 218 199 198 213C181 226 162 228 143 223C128 219 117 214 100 214H0Z"/>' +
        '<path fill="url(#lz-wave)" d="M82 150C98 132 116 121 135 115C151 110 166 116 181 123C201 133 221 134 240 108C236 128 227 143 215 152C199 164 181 168 163 160C142 151 126 140 106 143C96 144 88 147 82 150Z"/>' +
        '<g transform="translate(267,-65) scale(1.4)" fill="none" stroke="#071F37" stroke-width="24" stroke-linecap="round" stroke-linejoin="round">' +
        '<g><circle cx="50" cy="150" r="38"/><path d="M88 112V188"/></g>' +
        '<g transform="translate(123,0)"><path d="M12 112H78L12 188H78"/></g>' +
        '<g transform="translate(235,0)"><path d="M12 112V150A38 38 0 0 0 88 150"/><path d="M88 112V209Q88 233 66 233"/></g>' +
        '<g transform="translate(357,0)"><path d="M12 188V112"/><path d="M12 150A38 38 0 0 1 88 150V188"/></g>' +
        '<g transform="translate(477,0)"><path d="M79 126A38 38 0 1 0 79 174"/></g></g></svg>';
end;

function nc_web_style : string;
begin
    result :=
        ':root{color-scheme:light;--ink:#122033;--muted:#647184;--line:#dce3ea;--soft:#f4f7f9;--blue:#0969a2;--green:#087f5b;--red:#b42318}' +
        '*{box-sizing:border-box}body{margin:0;font-family:Segoe UI,Arial,sans-serif;background:#f7f9fb;color:var(--ink);letter-spacing:0}' +
        'header{background:#fff;border-bottom:1px solid var(--line)}.bar{max-width:1180px;min-height:72px;margin:0 auto;padding:10px 24px;display:flex;align-items:center;justify-content:space-between;gap:24px}' +
        '.brand-logo{display:block;width:154px;height:46px}.nav{display:flex;align-items:center;justify-content:flex-end;gap:16px;flex-wrap:wrap}.nav form{margin:0}' +
        'main{max-width:1180px;margin:0 auto;padding:32px 24px 56px}.page-head{display:flex;align-items:flex-end;justify-content:space-between;gap:20px;margin-bottom:20px}' +
        'h1{font-size:28px;line-height:1.2;margin:0}h2{font-size:20px;margin:0 0 18px}p{line-height:1.55}.muted{color:var(--muted)}.path{font-family:Consolas,monospace;word-break:break-all}.num{white-space:nowrap}' +
        'a{color:var(--blue);text-decoration:none;font-weight:600}a:hover{text-decoration:underline}.active{color:var(--ink)}' +
        '.table-wrap{width:100%;max-width:100%;overflow-x:auto}table{border-collapse:collapse;width:100%;background:#fff;border:1px solid var(--line)}th,td{border-bottom:1px solid #e8edf1;padding:12px 14px;text-align:left;vertical-align:middle}' +
        'th{background:var(--soft);color:#4b596a;font-size:12px;text-transform:uppercase}.empty{padding:42px;text-align:center;color:var(--muted)}' +
        'button,.button{display:inline-flex;align-items:center;justify-content:center;min-height:36px;border:1px solid #aeb9c5;border-radius:5px;background:#fff;color:var(--ink);padding:7px 13px;font:600 14px Segoe UI,Arial,sans-serif;cursor:pointer;text-decoration:none}' +
        'button:hover,.button:hover{background:#f2f5f7;text-decoration:none}button:disabled{cursor:not-allowed;opacity:.72}.primary{border-color:#0876bd;background:#0876bd;color:#fff}.primary:hover{background:#0668a7}.danger{border-color:#d7aaa6;color:var(--red)}.danger:hover{background:#fff1f0}' +
        'input[type=text],input[type=password],input[type=file]{width:100%;min-height:40px;border:1px solid #b7c2cd;border-radius:5px;background:#fff;padding:8px 10px;font:15px Segoe UI,Arial,sans-serif;color:var(--ink)}' +
        'input:focus{outline:2px solid #9ed7f5;outline-offset:1px;border-color:#1486c6}.field{display:grid;gap:7px;align-content:start}.field label{font-size:13px;font-weight:650;color:#445164}.check{display:flex;align-items:center;gap:8px;min-height:36px}' +
        'form[aria-busy=true]{cursor:progress}.is-busy{cursor:wait}.is-busy:before{content:"";width:13px;height:13px;margin-right:8px;border:2px solid currentColor;border-right-color:transparent;border-radius:50%;animation:lazync-spin .7s linear infinite}@keyframes lazync-spin{to{transform:rotate(360deg)}}' +
        '.form-grid{display:grid;grid-template-columns:repeat(2,minmax(0,1fr));gap:16px;align-items:start}.span-2{grid-column:1/-1}.actions{display:flex;gap:10px;align-items:center;flex-wrap:wrap}' +
        '.breadcrumbs{display:flex;align-items:center;gap:7px;flex-wrap:wrap;margin:8px 0 0}.breadcrumbs span{color:#8a96a5}.file-tools{display:grid;grid-template-columns:minmax(0,1.35fr) minmax(260px,.65fr);gap:22px;padding:18px 0;margin-bottom:20px;border-top:1px solid var(--line);border-bottom:1px solid var(--line);align-items:start}.tool-form{display:grid;grid-template-columns:minmax(0,1fr) auto;gap:10px;align-items:end;align-content:start}.tool-form .check{grid-column:1/-1}.entry-name{display:flex;align-items:center;gap:10px;min-width:0}.entry-name a{overflow-wrap:anywhere}.entry-icon{position:relative;display:inline-block;flex:0 0 18px;width:18px;height:20px;border:2px solid #738195;border-radius:2px}.entry-icon.file:after{content:"";position:absolute;right:-2px;top:-2px;width:6px;height:6px;background:#fff;border-left:2px solid #738195;border-bottom:2px solid #738195}.entry-icon.folder{height:14px;margin-top:4px;border-color:#1a7db6}.entry-icon.folder:before{content:"";position:absolute;left:-2px;top:-7px;width:9px;height:6px;border:2px solid #1a7db6;border-bottom:0;border-radius:2px 2px 0 0}.row-actions{display:flex;align-items:center;gap:12px;flex-wrap:wrap}.row-actions form{margin:0}.row-actions button{min-height:30px;padding:4px 9px}' +
        '.section{padding:28px 0;border-top:1px solid var(--line)}.section:first-child{border-top:0;padding-top:0}.notice{border-left:4px solid #1689c7;background:#eef8fd;padding:10px 13px;margin:0 0 18px}.error{border-left-color:var(--red);background:#fff1f0;color:#7a271a}' +
        '.badge{display:inline-block;border-radius:4px;padding:3px 7px;background:#e8f5ee;color:#12663f;font-size:12px;font-weight:700}.badge.off{background:#eef1f4;color:#66717d}.badge.admin{background:#eaf3fb;color:#155b8c}.badge.read{background:#f0f2f4;color:#4d5966}.badge.write{background:#e8f5ee;color:#12663f}' +
        '.login-main{min-height:calc(100vh - 72px);display:grid;place-items:center;padding:32px 18px}.login-panel{width:min(430px,100%);background:#fff;border:1px solid var(--line);border-radius:7px;padding:30px}.login-brand{display:flex;justify-content:center;margin-bottom:26px}.login-brand .brand-logo{width:210px;height:62px}.login-form{display:grid;gap:16px}' +
        '.grant-row{display:grid;grid-template-columns:minmax(0,1fr) 150px;gap:12px;align-items:end;margin-bottom:10px}.user-actions{display:flex;gap:8px;align-items:center;flex-wrap:wrap}.user-actions form{margin:0}.device-rename{display:flex;gap:8px;align-items:center;flex-wrap:wrap;margin:0}.device-rename input[type=text]{width:220px;max-width:100%;min-height:32px;padding:5px 8px;font-size:14px}.device-meta{font-size:12px;margin-top:4px}' +
        '@media(prefers-reduced-motion:reduce){.is-busy:before{animation-duration:1.4s}}' +
        '@media(max-width:760px){.bar{align-items:center;padding:10px 14px;gap:8px;flex-wrap:wrap}.bar>a{flex:0 0 auto}.brand-logo{width:132px;height:40px}.nav{width:auto;flex:0 0 100%;justify-content:flex-start;gap:12px}.nav-user{display:none}main{padding:24px 12px 44px}.page-head{align-items:flex-start;flex-direction:column}.form-grid,.file-tools{grid-template-columns:1fr}.tool-form{grid-template-columns:1fr}.tool-form .check{grid-column:auto}.span-2{grid-column:auto}.grant-row{grid-template-columns:1fr}.hide-mobile{display:none}th,td{padding:10px 8px}.login-panel{padding:24px 20px}}';
end;

function nc_web_script : string;
begin
    result :=
        '(function(){"use strict";' +
        'function reset_form(form){var buttons=form.querySelectorAll("[data-lazync-submit]");var index;' +
        'form.removeAttribute("aria-busy");delete form.dataset.submitting;' +
        'for(index=0;index<buttons.length;index+=1){buttons[index].disabled=false;buttons[index].classList.remove("is-busy");' +
        'if(Object.prototype.hasOwnProperty.call(buttons[index].dataset,"lazyncLabel")){buttons[index].textContent=buttons[index].dataset.lazyncLabel;delete buttons[index].dataset.lazyncLabel;}' +
        'delete buttons[index].dataset.lazyncSubmit;}}' +
        'document.addEventListener("submit",function(event){var buttons;var form=event.target;var index;var label;var submitter;' +
        'if(!form||form.tagName!=="FORM"){return;}' +
        'if(form.dataset.submitting==="true"){event.preventDefault();return;}' +
        'if(!form.checkValidity()){return;}event.preventDefault();form.dataset.submitting="true";form.setAttribute("aria-busy","true");' +
        'submitter=event.submitter||form.querySelector("button[type=submit],input[type=submit]");buttons=form.querySelectorAll("button[type=submit],input[type=submit]");' +
        'for(index=0;index<buttons.length;index+=1){buttons[index].dataset.lazyncSubmit="1";buttons[index].disabled=true;}' +
        'if(submitter){submitter.dataset.lazyncLabel=submitter.textContent;label=form.dataset.busyLabel||document.body.dataset.busyLabel||"Working...";submitter.textContent=label;submitter.classList.add("is-busy");}' +
        'window.requestAnimationFrame(function(){window.requestAnimationFrame(function(){HTMLFormElement.prototype.submit.call(form);});});});' +
        'window.addEventListener("pageshow",function(){var forms=document.querySelectorAll("form[data-submitting=true]");var index;for(index=0;index<forms.length;index+=1){reset_form(forms[index]);}});' +
        '}());';
end;

function nc_web_document(title : string; lang : string; body : string) : string;
var
    html_lang : string;
begin
    if (lang = 'zh') or (lang = 'cn') then
    begin
        html_lang := 'zh-CN';
    end
    else
    begin
        html_lang := 'en';
    end;

    result := '<!doctype html><html lang="' + html_lang + '"><head>' +
        '<meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">' +
        '<title>' + nc_html_escape(title) + '</title><style>' + nc_web_style +
        '</style><script src="/web/lazync.js" defer></script></head><body data-busy-label="' +
        nc_web_text(lang, 'Working...', '&#22788;&#29702;&#20013;...') + '">' +
        body + '</body></html>';
end;

function nc_header(lang : string; const context : Tnc_auth_context;
    active_page : string) : string;
var
    devices_class : string;
    files_class : string;
    lang_base : string;
    trash_class : string;
    users_class : string;
begin
    files_class := '';
    trash_class := '';
    devices_class := '';
    users_class := '';
    lang_base := '/web/files';

    if active_page = 'files' then
    begin
        files_class := ' class="active"';
    end
    else if active_page = 'trash' then
    begin
        trash_class := ' class="active"';
        lang_base := '/web/trash';
    end
    else if active_page = 'devices' then
    begin
        devices_class := ' class="active"';
        lang_base := '/web/devices';
    end
    else if active_page = 'users' then
    begin
        users_class := ' class="active"';
        lang_base := '/web/admin/users';
    end;

    result := '<header><div class="bar"><a href="/web/files?lang=' +
        HTTPEncode(lang) + '" aria-label="Lazync">' + nc_brand_svg +
        '</a><nav class="nav"><a' + files_class +
        ' href="/web/files?lang=' + HTTPEncode(lang) + '">' +
        nc_web_text(lang, 'Files', '&#25991;&#20214;') + '</a>' +
        '<a' + trash_class + ' href="/web/trash?lang=' + HTTPEncode(lang) +
        '">' + nc_web_text(lang, 'Trash', '&#22238;&#25910;&#31449;') +
        '</a>' +
        '<a' + devices_class + ' href="/web/devices?lang=' + HTTPEncode(lang) +
        '">' + nc_web_text(lang, 'Devices', '&#35774;&#22791;') + '</a>';

    if context.administrator then
    begin
        result := result + '<a' + users_class +
            ' href="/web/admin/users?lang=' + HTTPEncode(lang) + '">' +
            nc_web_text(lang, 'Users', '&#29992;&#25143;') + '</a>';
    end;

    result := result + '<a href="' + lang_base + '?lang=en">EN</a>' +
        '<a href="' + lang_base + '?lang=zh">&#20013;&#25991;</a>' +
        '<span class="nav-user muted">' + nc_html_escape(context.username) +
        '</span><form method="post" action="/web/logout?lang=' +
        HTTPEncode(lang) + '"><input type="hidden" name="csrf_token" value="' +
        nc_html_escape(context.csrf_token) + '"><button type="submit">' +
        nc_web_text(lang, 'Sign out', '&#36864;&#20986;') +
        '</button></form></nav></div></header>';
end;

function nc_format_size(value : Int64) : string;
begin
    if value >= 1073741824 then
    begin
        result := FormatFloat('0.0', value / 1073741824) + ' GiB';
    end
    else if value >= 1048576 then
    begin
        result := FormatFloat('0.0', value / 1048576) + ' MiB';
    end
    else if value >= 1024 then
    begin
        result := FormatFloat('0.0', value / 1024) + ' KiB';
    end
    else
    begin
        result := IntToStr(value) + ' B';
    end;
end;

function nc_render_web_error(lang : string; message : string) : string;
var
    body : string;
begin
    body := '<header><div class="bar">' + nc_brand_svg +
        '</div></header><main><h1>' + nc_web_text(lang, 'Request failed',
        '&#35831;&#27714;&#22833;&#36133;') + '</h1><p>' +
        nc_html_escape(message) + '</p><p><a href="/web/files?lang=' +
        HTTPEncode(lang) + '">' + nc_web_text(lang, 'Back to Lazync',
        '&#36820;&#22238; Lazync') + '</a></p></main>';
    result := nc_web_document('Lazync', lang, body);
end;

function nc_render_login_page(lang : string; csrf_token : string;
    error_html : string) : string;
var
    body : string;
begin
    body := '<header><div class="bar"><span></span><nav class="nav">' +
        '<a href="/web/login?lang=en">EN</a><a href="/web/login?lang=zh">&#20013;&#25991;</a>' +
        '</nav></div></header><main class="login-main"><section class="login-panel">' +
        '<div class="login-brand">' + nc_brand_svg + '</div><h1>' +
        nc_web_text(lang, 'Sign in', '&#30331;&#24405;') + '</h1><p class="muted">' +
        nc_web_text(lang, 'Use your Lazync account to continue.',
        '&#20351;&#29992; Lazync &#29992;&#25143;&#36134;&#21495;&#32487;&#32493;&#12290;') + '</p>';

    if error_html <> '' then
    begin
        body := body + '<p class="notice error">' +
            error_html + '</p>';
    end;

    body := body + '<form class="login-form" data-busy-label="' +
        nc_web_text(lang, 'Signing in...',
        '&#27491;&#22312;&#30331;&#24405;...') +
        '" method="post" action="/web/login?lang=' +
        HTTPEncode(lang) + '"><input type="hidden" name="csrf_token" value="' +
        nc_html_escape(csrf_token) + '"><div class="field"><label for="username">' +
        nc_web_text(lang, 'Username', '&#29992;&#25143;&#21517;') +
        '</label><input id="username" name="username" type="text" maxlength="128" autocomplete="username" required autofocus></div>' +
        '<div class="field"><label for="password">' +
        nc_web_text(lang, 'Password', '&#23494;&#30721;') +
        '</label><input id="password" name="password" type="password" maxlength="512" autocomplete="current-password" required></div>' +
        '<button class="primary" type="submit">' +
        nc_web_text(lang, 'Sign in', '&#30331;&#24405;') +
        '</button></form></section></main>';
    result := nc_web_document('Lazync Login', lang, body);
end;

function nc_web_files_url(lang : string; directory_path : string) : string;
begin
    result := '/web/files?lang=' + HTTPEncode(lang);

    if directory_path <> '' then
    begin
        result := result + '&dir=' + HTTPEncode(directory_path);
    end;
end;

function nc_render_breadcrumbs(lang : string;
    current_directory : string) : string;
var
    current_path : string;
    remaining_path : string;
    separator_pos : Integer;
    segment : string;
begin
    result := '<nav class="breadcrumbs" aria-label="' +
        nc_web_text(lang, 'Current directory', '&#24403;&#21069;&#30446;&#24405;') +
        '"><a href="' + nc_web_files_url(lang, '') + '">' +
        nc_web_text(lang, 'Files', '&#25991;&#20214;') + '</a>';
    current_path := '';
    remaining_path := current_directory;

    while remaining_path <> '' do
    begin
        separator_pos := Pos('/', remaining_path);

        if separator_pos > 0 then
        begin
            segment := Copy(remaining_path, 1, separator_pos - 1);
            Delete(remaining_path, 1, separator_pos);
        end
        else
        begin
            segment := remaining_path;
            remaining_path := '';
        end;

        if current_path = '' then
        begin
            current_path := segment;
        end
        else
        begin
            current_path := current_path + '/' + segment;
        end;

        result := result + '<span>/</span><a href="' +
            nc_web_files_url(lang, current_path) + '">' +
            nc_html_escape(segment) + '</a>';
    end;

    result := result + '</nav>';
end;

function nc_render_files_page(lang : string; current_directory : string;
    const entries : Tnc_library_entries;
    const context : Tnc_auth_context) : string;
var
    body : string;
    can_write_directory : Boolean;
    can_write_entry : Boolean;
    entry_url : string;
    index : Integer;
    modified_text : string;
begin
    can_write_directory := nc_auth_path_allowed(context,
        current_directory, true);
    body := nc_header(lang, context, 'files') +
        '<main><div class="page-head"><div><h1>' +
        nc_web_text(lang, 'Files', '&#25991;&#20214;') + '</h1>' +
        nc_render_breadcrumbs(lang, current_directory) +
        '<p class="muted">' + Format(nc_web_text(lang, '%d items',
        '%d &#20010;&#39033;&#30446;'), [Length(entries)]) + '</p></div></div>';

    if can_write_directory then
    begin
        body := body + '<section class="file-tools"><form class="tool-form" ' +
            'method="post" enctype="multipart/form-data" action="/web/files/upload?lang=' +
            HTTPEncode(lang) + '"><input type="hidden" name="csrf_token" value="' +
            nc_html_escape(context.csrf_token) + '"><input type="hidden" name="directory" value="' +
            nc_html_escape(current_directory) + '"><div class="field"><label for="upload_file">' +
            nc_web_text(lang, 'Upload file', '&#19978;&#20256;&#25991;&#20214;') +
            '</label><input id="upload_file" name="upload_file" type="file" required></div>' +
            '<button class="primary" type="submit">' +
            nc_web_text(lang, 'Upload', '&#19978;&#20256;') + '</button>' +
            '<label class="check"><input type="checkbox" name="overwrite" value="1">' +
            nc_web_text(lang, 'Replace an existing file',
            '&#35206;&#30422;&#21516;&#21517;&#25991;&#20214;') + '</label></form>' +
            '<form class="tool-form" method="post" action="/web/files/create-directory?lang=' +
            HTTPEncode(lang) + '"><input type="hidden" name="csrf_token" value="' +
            nc_html_escape(context.csrf_token) + '"><input type="hidden" name="directory" value="' +
            nc_html_escape(current_directory) + '"><div class="field"><label for="directory_name">' +
            nc_web_text(lang, 'New folder', '&#26032;&#24314;&#25991;&#20214;&#22841;') +
            '</label><input id="directory_name" name="name" type="text" maxlength="255" required></div>' +
            '<button type="submit">' + nc_web_text(lang, 'Create',
            '&#21019;&#24314;') + '</button></form></section>';
    end;

    body := body + '<div class="table-wrap"><table><thead><tr><th>' +
        nc_web_text(lang, 'Name', '&#21517;&#31216;') +
        '</th><th class="hide-mobile">' + nc_web_text(lang, 'Modified',
        '&#20462;&#25913;&#26102;&#38388;') + '</th><th>' +
        nc_web_text(lang, 'Size', '&#22823;&#23567;') + '</th><th>' +
        nc_web_text(lang, 'Actions', '&#25805;&#20316;') +
        '</th></tr></thead><tbody>';

    for index := 0 to Length(entries) - 1 do
    begin
        if entries[index].modified_unix > 0 then
        begin
            modified_text := FormatDateTime('yyyy-mm-dd hh:nn',
                UnixToDateTime(entries[index].modified_unix, false));
        end
        else
        begin
            modified_text := '-';
        end;

        can_write_entry := nc_auth_path_allowed(context,
            entries[index].relative_path, true);

        if entries[index].is_directory then
        begin
            entry_url := nc_web_files_url(lang,
                entries[index].relative_path);
            body := body + '<tr><td><div class="entry-name"><span class="entry-icon folder" aria-hidden="true"></span><a href="' +
                entry_url + '">' + nc_html_escape(entries[index].name) +
                '</a></div></td><td class="hide-mobile num">' +
                modified_text + '</td><td class="num">-</td><td><div class="row-actions">';
        end
        else
        begin
            entry_url := '/web/files/download?lang=' + HTTPEncode(lang) +
                '&path=' + HTTPEncode(entries[index].relative_path);
            body := body + '<tr><td><div class="entry-name"><span class="entry-icon file" aria-hidden="true"></span><a href="' +
                entry_url + '">' + nc_html_escape(entries[index].name) +
                '</a></div></td><td class="hide-mobile num">' +
                modified_text + '</td><td class="num">' +
                nc_format_size(entries[index].size) +
                '</td><td><div class="row-actions"><a href="' + entry_url + '">' +
                nc_web_text(lang, 'Download', '&#19979;&#36733;') +
                '</a><a href="/web/files/history?lang=' + HTTPEncode(lang) +
                '&path=' + HTTPEncode(entries[index].relative_path) + '">' +
                nc_web_text(lang, 'History', '&#21382;&#21490;&#29256;&#26412;') +
                '</a>';
        end;

        if can_write_entry then
        begin
            body := body + '<form method="post" action="/web/files/delete?lang=' +
                HTTPEncode(lang) + '"><input type="hidden" name="csrf_token" value="' +
                nc_html_escape(context.csrf_token) + '"><input type="hidden" name="directory" value="' +
                nc_html_escape(current_directory) + '"><input type="hidden" name="path" value="' +
                nc_html_escape(entries[index].relative_path) + '"><input type="hidden" name="kind" value="';

            if entries[index].is_directory then
            begin
                body := body + 'directory"><label class="check"><input type="checkbox" name="recursive" value="1"> ' +
                    nc_web_text(lang, 'Include contents',
                    '&#21547;&#23376;&#39033;&#31227;&#20837;&#22238;&#25910;&#31449;') +
                    '</label>';
            end
            else
            begin
                body := body + 'file">';
            end;

            body := body + '<button class="danger" type="submit" title="' +
                nc_web_text(lang, 'Delete', '&#21024;&#38500;') + '">' +
                nc_web_text(lang, 'Delete', '&#21024;&#38500;') +
                '</button></form>';
        end;

        body := body + '</div></td></tr>';
    end;

    if Length(entries) = 0 then
    begin
        body := body + '<tr><td colspan="4" class="empty">' +
            nc_web_text(lang, 'This folder is empty.',
            '&#27492;&#25991;&#20214;&#22841;&#20026;&#31354;&#12290;') +
            '</td></tr>';
    end;

    body := body + '</tbody></table></div></main>';
    result := nc_web_document('Lazync Files', lang, body);
end;

function nc_render_history_page(lang : string; relative_path : string;
    versions : TStrings; const context : Tnc_auth_context) : string;
var
    body : string;
    can_restore : Boolean;
    index : Integer;
begin
    can_restore := nc_auth_path_allowed(context, relative_path, true);
    body := nc_header(lang, context, 'files') +
        '<main><div class="page-head"><div><h1>' +
        nc_web_text(lang, 'Version history', '&#21382;&#21490;&#29256;&#26412;') +
        '</h1><p class="path muted">' + nc_html_escape(relative_path) +
        '</p></div><a class="button" href="/web/files?lang=' +
        HTTPEncode(lang) + '">' + nc_web_text(lang, 'Back to files',
        '&#36820;&#22238;&#25991;&#20214;') +
        '</a></div><div class="table-wrap"><table><thead><tr><th>' + nc_web_text(lang, 'Version ID',
        '&#29256;&#26412; ID') + '</th><th>' + nc_web_text(lang, 'Action',
        '&#25805;&#20316;') + '</th></tr></thead><tbody>';

    for index := versions.Count - 1 downto 0 do
    begin
        body := body + '<tr><td class="path">' +
            nc_html_escape(versions[index]) + '</td><td>';

        if can_restore then
        begin
            body := body + '<form method="post" action="/web/files/restore-version?lang=' +
                HTTPEncode(lang) + '"><input type="hidden" name="path" value="' +
                nc_html_escape(relative_path) +
                '"><input type="hidden" name="version_id" value="' +
                nc_html_escape(versions[index]) +
                '"><input type="hidden" name="csrf_token" value="' +
                nc_html_escape(context.csrf_token) +
                '"><button type="submit">' + nc_web_text(lang,
                'Restore as current',
                '&#24674;&#22797;&#20026;&#24403;&#21069;&#25991;&#20214;') +
                '</button></form>';
        end
        else
        begin
            body := body + '<span class="muted">' + nc_web_text(lang,
                'Read only', '&#21482;&#35835;') + '</span>';
        end;

        body := body + '</td></tr>';
    end;

    if versions.Count = 0 then
    begin
        body := body + '<tr><td colspan="2" class="empty">' +
            nc_web_text(lang, 'No historical versions.',
            '&#26242;&#26080;&#21382;&#21490;&#29256;&#26412;&#12290;') +
            '</td></tr>';
    end;

    body := body + '</tbody></table></div></main>';
    result := nc_web_document('Lazync History', lang, body);
end;

function nc_render_trash_page(lang : string; const entries : Tnc_trash_entries;
    restored_path : string; const context : Tnc_auth_context) : string;
var
    body : string;
    can_restore : Boolean;
    deleted_text : string;
    index : Integer;
begin
    body := nc_header(lang, context, 'trash') +
        '<main><div class="page-head"><div><h1>' +
        nc_web_text(lang, 'Trash', '&#22238;&#25910;&#31449;') +
        '</h1><p class="muted">' + nc_web_text(lang,
        'View and restore deleted files while preserving file identity and version history.',
        '&#26597;&#30475;&#24182;&#24674;&#22797;&#24050;&#21024;&#38500;&#30340;&#25991;&#20214;&#65292;&#24674;&#22797;&#21518;&#20445;&#30041;&#21407;&#26377;&#25991;&#20214;&#36523;&#20221;&#19982;&#21382;&#21490;&#29256;&#26412;&#12290;') +
        '</p></div><a class="button" href="/web/files?lang=' +
        HTTPEncode(lang) + '">' + nc_web_text(lang, 'Back to files',
        '&#36820;&#22238;&#25991;&#20214;') + '</a></div>';

    if restored_path <> '' then
    begin
        body := body + '<p class="notice">' + nc_web_text(lang,
            'Restored file: ',
            '&#24050;&#24674;&#22797;&#25991;&#20214;&#65306;') +
            '<span class="path">' + nc_html_escape(restored_path) +
            '</span></p>';
    end;

    body := body + '<div class="table-wrap"><table><thead><tr><th>' +
        nc_web_text(lang, 'Original path', '&#21407;&#36335;&#24452;') +
        '</th><th class="hide-mobile">' + nc_web_text(lang, 'Deleted',
        '&#21024;&#38500;&#26102;&#38388;') + '</th><th>' +
        nc_web_text(lang, 'Size', '&#22823;&#23567;') + '</th><th>' +
        nc_web_text(lang, 'Action', '&#25805;&#20316;') +
        '</th></tr></thead><tbody>';

    for index := 0 to Length(entries) - 1 do
    begin
        if entries[index].deleted_unix > 0 then
        begin
            deleted_text := FormatDateTime('yyyy-mm-dd hh:nn',
                UnixToDateTime(entries[index].deleted_unix, false));
        end
        else
        begin
            deleted_text := '-';
        end;

        can_restore := nc_auth_path_allowed(context,
            entries[index].relative_path, true);
        body := body + '<tr><td><div class="entry-name"><span class="entry-icon file" aria-hidden="true"></span><span class="path">' +
            nc_html_escape(entries[index].relative_path) +
            '</span></div></td><td class="hide-mobile num">' + deleted_text +
            '</td><td class="num">' + nc_format_size(entries[index].size) +
            '</td><td><div class="row-actions">';

        if can_restore then
        begin
            body := body + '<form data-busy-label="' + nc_web_text(lang,
                'Restoring...', '&#27491;&#22312;&#24674;&#22797;...') +
                '" method="post" action="/web/trash/restore?lang=' +
                HTTPEncode(lang) + '"><input type="hidden" name="csrf_token" value="' +
                nc_html_escape(context.csrf_token) +
                '"><input type="hidden" name="trash_id" value="' +
                nc_html_escape(entries[index].trash_id) +
                '"><button type="submit">' + nc_web_text(lang, 'Restore',
                '&#24674;&#22797;') + '</button></form>';
        end
        else
        begin
            body := body + '<span class="muted">' + nc_web_text(lang,
                'Read only', '&#21482;&#35835;') + '</span>';
        end;

        body := body + '</div></td></tr>';
    end;

    if Length(entries) = 0 then
    begin
        body := body + '<tr><td colspan="4" class="empty">' +
            nc_web_text(lang, 'Trash is empty.',
            '&#22238;&#25910;&#31449;&#20026;&#31354;&#12290;') +
            '</td></tr>';
    end;

    body := body + '</tbody></table></div></main>';
    result := nc_web_document('Lazync Trash', lang, body);
end;

function nc_format_unix_utc(value : Int64) : string;
begin
    if value > 0 then
    begin
        result := FormatDateTime('yyyy-mm-dd hh:nn',
            UnixToDateTime(value, false)) + ' UTC';
    end
    else
    begin
        result := '-';
    end;
end;

function nc_render_devices_page(lang : string;
    const devices : Tnc_auth_device_infos; notice_kind : string;
    const context : Tnc_auth_context) : string;
var
    body : string;
    index : Integer;
begin
    body := nc_header(lang, context, 'devices') +
        '<main><div class="page-head"><div><h1>' +
        nc_web_text(lang, 'Devices',
        '&#24050;&#25480;&#26435;&#35774;&#22791;') +
        '</h1><p class="muted">' + nc_web_text(lang,
        'View, rename, and remotely revoke persistent sync client credentials for your account.',
        '&#26597;&#30475;&#12289;&#37325;&#21629;&#21517;&#24182;&#36828;&#31243;&#25764;&#38144;&#24403;&#21069;&#36134;&#21495;&#24050;&#30331;&#24405;&#30340;&#21516;&#27493;&#23458;&#25143;&#31471;&#35774;&#22791;&#20973;&#25454;&#12290;') +
        '</p></div><a class="button" href="/web/files?lang=' +
        HTTPEncode(lang) + '">' + nc_web_text(lang, 'Back to files',
        '&#36820;&#22238;&#25991;&#20214;') + '</a></div>';

    if notice_kind = 'saved' then
    begin
        body := body + '<p class="notice">' + nc_web_text(lang,
            'Device name updated.',
            '&#35774;&#22791;&#21517;&#31216;&#24050;&#26356;&#26032;&#12290;') +
            '</p>';
    end
    else if notice_kind = 'revoked' then
    begin
        body := body + '<p class="notice">' + nc_web_text(lang,
            'Device credential revoked.',
            '&#35774;&#22791;&#20973;&#25454;&#24050;&#25764;&#38144;&#12290;') +
            '</p>';
    end;

    body := body + '<div class="table-wrap"><table><thead><tr><th>' +
        nc_web_text(lang, 'Device', '&#35774;&#22791;') +
        '</th><th class="hide-mobile">' +
        nc_web_text(lang, 'Authorized', '&#25480;&#26435;&#26102;&#38388;') +
        '</th><th>' +
        nc_web_text(lang, 'Last active', '&#26368;&#36817;&#27963;&#36291;') +
        '</th><th>' +
        nc_web_text(lang, 'Action', '&#25805;&#20316;') +
        '</th></tr></thead><tbody>';

    for index := 0 to Length(devices) - 1 do
    begin
        body := body + '<tr><td><form class="device-rename" data-busy-label="' +
            nc_web_text(lang, 'Saving...', '&#20445;&#23384;&#20013;...') +
            '" method="post" action="/web/devices/rename?lang=' +
            HTTPEncode(lang) + '"><input type="hidden" name="csrf_token" value="' +
            nc_html_escape(context.csrf_token) +
            '"><input type="hidden" name="device_id" value="' +
            nc_html_escape(devices[index].device_id) +
            '"><input type="text" name="device_name" maxlength="128" required value="' +
            nc_html_escape(devices[index].name) +
            '" aria-label="' + nc_web_text(lang, 'Device name',
            '&#35774;&#22791;&#21517;&#31216;') +
            '"><button type="submit">' +
            nc_web_text(lang, 'Save', '&#20445;&#23384;') +
            '</button></form><div class="device-meta muted"><span class="path">' +
            nc_html_escape(devices[index].device_id) + '</span>';

        if devices[index].current_session then
        begin
            body := body + ' <span class="badge">' +
                nc_web_text(lang, 'Current session',
                '&#24403;&#21069;&#20250;&#35805;') + '</span>';
        end;

        body := body + '</div></td><td class="hide-mobile num">' +
            nc_format_unix_utc(devices[index].created_unix) +
            '</td><td class="num">' +
            nc_format_unix_utc(devices[index].last_used_unix) +
            '</td><td><div class="row-actions"><form data-busy-label="' +
            nc_web_text(lang, 'Revoking...',
            '&#27491;&#22312;&#25764;&#38144;...') +
            '" method="post" action="/web/devices/revoke?lang=' +
            HTTPEncode(lang) + '"><input type="hidden" name="csrf_token" value="' +
            nc_html_escape(context.csrf_token) +
            '"><input type="hidden" name="device_id" value="' +
            nc_html_escape(devices[index].device_id) +
            '"><button class="danger" type="submit">' +
            nc_web_text(lang, 'Revoke', '&#25764;&#38144;') +
            '</button></form></div></td></tr>';
    end;

    if Length(devices) = 0 then
    begin
        body := body + '<tr><td colspan="4" class="empty">' +
            nc_web_text(lang, 'No authorized sync devices.',
            '&#26242;&#26080;&#24050;&#25480;&#26435;&#30340;&#21516;&#27493;&#35774;&#22791;&#12290;') +
            '</td></tr>';
    end;

    body := body + '</tbody></table></div></main>';
    result := nc_web_document('Lazync Devices', lang, body);
end;

function nc_grants_summary(lang : string; const grants : Tnc_auth_grants) : string;
var
    index : Integer;
    mode_text : string;
begin
    result := '';

    for index := 0 to Length(grants) - 1 do
    begin
        if result <> '' then
        begin
            result := result + '<br>';
        end;

        if grants[index].writable then
        begin
            mode_text := '<span class="badge write">' +
                nc_web_text(lang, 'Read/write', '&#35835;&#20889;') + '</span>';
        end
        else
        begin
            mode_text := '<span class="badge read">' +
                nc_web_text(lang, 'Read only', '&#21482;&#35835;') + '</span>';
        end;

        result := result + '<span class="path">' +
            nc_html_escape(grants[index].path) + '</span> ' + mode_text;
    end;

    if result = '' then
    begin
        result := '<span class="muted">' + nc_web_text(lang,
            'No directory access', '&#26080;&#30446;&#24405;&#26435;&#38480;') +
            '</span>';
    end;
end;

function nc_render_users_page(lang : string; const users : Tnc_auth_user_infos;
    const context : Tnc_auth_context;
    managed_admin_username : string) : string;
var
    body : string;
    index : Integer;
    is_managed : Boolean;
begin
    body := nc_header(lang, context, 'users') +
        '<main><section class="section"><div class="page-head"><div><h1>' +
        nc_web_text(lang, 'Users', '&#29992;&#25143;&#31649;&#29702;') +
        '</h1><p class="muted">' + nc_web_text(lang,
        'Manage sign-in and library directory access.',
        '&#31649;&#29702;&#30331;&#24405;&#36134;&#21495;&#21644;&#21487;&#35775;&#38382;&#30340;&#25991;&#20214;&#24211;&#30446;&#24405;&#12290;') +
        '</p></div></div><div class="table-wrap"><table><thead><tr><th>' +
        nc_web_text(lang, 'User', '&#29992;&#25143;') + '</th><th>' +
        nc_web_text(lang, 'Status', '&#29366;&#24577;') + '</th><th class="hide-mobile">' +
        nc_web_text(lang, 'Directory access', '&#30446;&#24405;&#26435;&#38480;') +
        '</th><th class="hide-mobile">' +
        nc_web_text(lang, 'Devices', '&#35774;&#22791;&#25968;') +
        '</th><th>' + nc_web_text(lang, 'Actions', '&#25805;&#20316;') +
        '</th></tr></thead><tbody>';

    for index := 0 to Length(users) - 1 do
    begin
        is_managed := SameText(users[index].username,
            managed_admin_username);
        body := body + '<tr><td><strong>' + nc_html_escape(users[index].username) +
            '</strong>';

        if users[index].administrator then
        begin
            body := body + ' <span class="badge admin">' +
                nc_web_text(lang, 'Administrator', '&#31649;&#29702;&#21592;') +
                '</span>';
        end;

        if is_managed then
        begin
            body := body + ' <span class="badge">' +
                nc_web_text(lang, 'Server config',
                '&#26381;&#21153;&#31471;&#37197;&#32622;') + '</span>';
        end;

        body := body + '</td><td>';

        if users[index].enabled then
        begin
            body := body + '<span class="badge">' + nc_web_text(lang,
                'Enabled', '&#24050;&#21551;&#29992;') + '</span>';
        end
        else
        begin
            body := body + '<span class="badge off">' + nc_web_text(lang,
                'Disabled', '&#24050;&#20572;&#29992;') + '</span>';
        end;

        body := body + '</td><td class="hide-mobile">';

        if users[index].administrator then
        begin
            body := body + '<span class="muted">' + nc_web_text(lang,
                'Entire library, read/write',
                '&#25972;&#20010;&#25991;&#20214;&#24211;&#65292;&#35835;&#20889;') + '</span>';
        end
        else
        begin
            body := body + nc_grants_summary(lang, users[index].grants);
        end;

        body := body + '</td><td class="hide-mobile num">' +
            IntToStr(users[index].device_count) +
            '</td><td><div class="user-actions">';

        if is_managed then
        begin
            body := body + '<span class="muted">' + nc_web_text(lang,
                'Managed by root', '&#30001; root &#31649;&#29702;') + '</span>';

            if SameText(users[index].username, context.username) then
            begin
                body := body + '<a class="button" href="/web/devices?lang=' +
                    HTTPEncode(lang) + '">' + nc_web_text(lang, 'My devices',
                    '&#25105;&#30340;&#35774;&#22791;') + '</a>';
            end;
        end
        else
        begin
            body := body + '<a class="button" href="/web/admin/users/edit?lang=' +
                HTTPEncode(lang) + '&username=' + HTTPEncode(users[index].username) + '">' +
                nc_web_text(lang, 'Edit', '&#32534;&#36753;') + '</a>';

            if not SameText(users[index].username, context.username) then
            begin
                body := body + '<form method="post" action="/web/admin/users/delete?lang=' +
                    HTTPEncode(lang) + '"><input type="hidden" name="username" value="' +
                    nc_html_escape(users[index].username) +
                    '"><input type="hidden" name="csrf_token" value="' +
                    nc_html_escape(context.csrf_token) +
                    '"><button class="danger" type="submit">' + nc_web_text(lang,
                    'Delete', '&#21024;&#38500;') + '</button></form>';
            end;
        end;

        body := body + '</div></td></tr>';
    end;

    body := body + '</tbody></table></div></section><section class="section"><h2>' +
        nc_web_text(lang, 'Add user', '&#28155;&#21152;&#29992;&#25143;') +
        '</h2><form method="post" action="/web/admin/users/create?lang=' +
        HTTPEncode(lang) + '"><input type="hidden" name="csrf_token" value="' +
        nc_html_escape(context.csrf_token) + '"><div class="form-grid">' +
        '<div class="field"><label for="new-username">' + nc_web_text(lang,
        'Username', '&#29992;&#25143;&#21517;') +
        '</label><input id="new-username" name="username" type="text" maxlength="128" autocomplete="off" required></div>' +
        '<div class="field"><label for="new-password">' + nc_web_text(lang,
        'Initial password', '&#21021;&#22987;&#23494;&#30721;') +
        '</label><input id="new-password" name="password" type="password" maxlength="512" autocomplete="new-password" required>' +
        '<span class="muted">' + Format(nc_web_text(lang,
        'At least %d characters.', '&#33267;&#23569; %d &#20010;&#23383;&#31526;&#12290;'),
        [nc_min_password_characters]) + '</span></div>' +
        '<label class="check"><input type="checkbox" name="enabled" value="1" checked> ' +
        nc_web_text(lang, 'Enabled', '&#21551;&#29992;') + '</label>' +
        '<label class="check"><input type="checkbox" name="administrator" value="1"> ' +
        nc_web_text(lang, 'Administrator', '&#31649;&#29702;&#21592;') + '</label>';

    for index := 0 to 3 do
    begin
        body := body + '<div class="grant-row span-2"><div class="field"><label for="new-grant-' +
            IntToStr(index) + '">' + Format(nc_web_text(lang,
            'Directory %d (optional)', '&#30446;&#24405; %d&#65288;&#21487;&#36873;&#65289;'),
            [index + 1]) + '</label><input id="new-grant-' + IntToStr(index) +
            '" name="grant_path_' + IntToStr(index) +
            '" type="text" maxlength="2048" placeholder="shared/documents"></div>' +
            '<label class="check"><input type="checkbox" name="grant_write_' +
            IntToStr(index) + '" value="1"> ' +
            nc_web_text(lang, 'Read/write', '&#35835;&#20889;') +
            '</label></div>';
    end;

    body := body + '<div class="actions span-2"><button class="primary" type="submit">' +
        nc_web_text(lang, 'Add user', '&#28155;&#21152;&#29992;&#25143;') +
        '</button></div></div></form></section></main>';
    result := nc_web_document('Lazync Users', lang, body);
end;

function nc_render_user_edit_page(lang : string;
    const user_info : Tnc_auth_user_info;
    const devices : Tnc_auth_device_infos; notice_kind : string;
    const context : Tnc_auth_context) : string;
var
    body : string;
    checked_text : string;
    grant_count : Integer;
    index : Integer;
    path_value : string;
begin
    body := nc_header(lang, context, 'users') +
        '<main><div class="page-head"><div><h1>' + nc_web_text(lang,
        'Edit user', '&#32534;&#36753;&#29992;&#25143;') + '</h1><p class="muted">' +
        nc_html_escape(user_info.username) +
        '</p></div><a class="button" href="/web/admin/users?lang=' +
        HTTPEncode(lang) + '">' + nc_web_text(lang, 'Back to users',
        '&#36820;&#22238;&#29992;&#25143;&#21015;&#34920;') +
        '</a></div>';

    if notice_kind = 'revoked' then
    begin
        body := body + '<p class="notice">' + nc_web_text(lang,
            'Device credential revoked.',
            '&#35774;&#22791;&#20973;&#25454;&#24050;&#25764;&#38144;&#12290;') +
            '</p>';
    end;

    body := body + '<form method="post" action="/web/admin/users/update?lang=' +
        HTTPEncode(lang) + '"><input type="hidden" name="username" value="' +
        nc_html_escape(user_info.username) +
        '"><input type="hidden" name="csrf_token" value="' +
        nc_html_escape(context.csrf_token) + '"><section class="section"><div class="form-grid">';

    if user_info.enabled then
    begin
        checked_text := ' checked';
    end
    else
    begin
        checked_text := '';
    end;

    body := body + '<label class="check"><input type="checkbox" name="enabled" value="1"' +
        checked_text + '> ' + nc_web_text(lang, 'Enabled', '&#21551;&#29992;') +
        '</label>';

    if user_info.administrator then
    begin
        checked_text := ' checked';
    end
    else
    begin
        checked_text := '';
    end;

    body := body + '<label class="check"><input type="checkbox" name="administrator" value="1"' +
        checked_text + '> ' + nc_web_text(lang, 'Administrator',
        '&#31649;&#29702;&#21592;') + '</label><div class="field span-2"><label for="reset-password">' +
        nc_web_text(lang, 'New password (leave blank to keep current)',
        '&#26032;&#23494;&#30721;&#65288;&#30041;&#31354;&#34920;&#31034;&#19981;&#20462;&#25913;&#65289;') +
        '</label><input id="reset-password" name="password" type="password" maxlength="512" autocomplete="new-password"></div></div></section>' +
        '<section class="section"><h2>' + nc_web_text(lang,
        'Directory access', '&#30446;&#24405;&#26435;&#38480;') +
        '</h2><p class="muted">' + nc_web_text(lang,
        'Use * for the entire library. Administrators always have full read/write access.',
        '&#20351;&#29992; * &#34920;&#31034;&#25972;&#20010;&#25991;&#20214;&#24211;&#12290;&#31649;&#29702;&#21592;&#22987;&#32456;&#25317;&#26377;&#20840;&#37096;&#35835;&#20889;&#26435;&#38480;&#12290;') + '</p>';

    grant_count := Length(user_info.grants) + 3;

    if grant_count < 4 then
    begin
        grant_count := 4;
    end;

    if grant_count > nc_max_user_grants then
    begin
        grant_count := nc_max_user_grants;
    end;

    for index := 0 to grant_count - 1 do
    begin
        path_value := '';
        checked_text := '';

        if index < Length(user_info.grants) then
        begin
            path_value := user_info.grants[index].path;

            if user_info.grants[index].writable then
            begin
                checked_text := ' checked';
            end;
        end;

        body := body + '<div class="grant-row"><div class="field"><label for="grant-' +
            IntToStr(index) + '">' + Format(nc_web_text(lang,
            'Directory %d', '&#30446;&#24405; %d'), [index + 1]) +
            '</label><input id="grant-' + IntToStr(index) +
            '" name="grant_path_' + IntToStr(index) +
            '" type="text" maxlength="2048" value="' +
            nc_html_escape(path_value) + '"></div><label class="check"><input type="checkbox" name="grant_write_' +
            IntToStr(index) + '" value="1"' + checked_text + '> ' +
            nc_web_text(lang, 'Read/write', '&#35835;&#20889;') +
            '</label></div>';
    end;

    body := body + '<div class="actions"><button class="primary" type="submit">' +
        nc_web_text(lang, 'Save changes', '&#20445;&#23384;&#20462;&#25913;') +
        '</button><a class="button" href="/web/admin/users?lang=' +
        HTTPEncode(lang) + '">' + nc_web_text(lang, 'Cancel', '&#21462;&#28040;') +
        '</a></div></section></form>' +
        '<section class="section"><h2>' + nc_web_text(lang,
        'Authorized devices', '&#24050;&#25480;&#26435;&#35774;&#22791;') +
        '</h2><p class="muted">' + nc_web_text(lang,
        'Remotely revoking a device immediately invalidates its saved credential and active sessions without deleting local files.',
        '&#36828;&#31243;&#25764;&#38144;&#35774;&#22791;&#20250;&#31435;&#21363;&#20351;&#20854;&#35774;&#22791;&#20973;&#25454;&#19982;&#27963;&#36291;&#20250;&#35805;&#22833;&#25928;&#65292;&#20294;&#19981;&#20250;&#21024;&#38500;&#35774;&#22791;&#19978;&#30340;&#26412;&#22320;&#25991;&#20214;&#12290;') +
        '</p><div class="table-wrap"><table><thead><tr><th>' +
        nc_web_text(lang, 'Device', '&#35774;&#22791;') +
        '</th><th class="hide-mobile">' +
        nc_web_text(lang, 'Authorized', '&#25480;&#26435;&#26102;&#38388;') +
        '</th><th>' +
        nc_web_text(lang, 'Last active', '&#26368;&#36817;&#27963;&#36291;') +
        '</th><th>' +
        nc_web_text(lang, 'Action', '&#25805;&#20316;') +
        '</th></tr></thead><tbody>';

    for index := 0 to Length(devices) - 1 do
    begin
        body := body + '<tr><td><strong>' +
            nc_html_escape(devices[index].name) +
            '</strong><div class="device-meta muted"><span class="path">' +
            nc_html_escape(devices[index].device_id) +
            '</span></div></td><td class="hide-mobile num">' +
            nc_format_unix_utc(devices[index].created_unix) +
            '</td><td class="num">' +
            nc_format_unix_utc(devices[index].last_used_unix) +
            '</td><td><div class="row-actions"><form data-busy-label="' +
            nc_web_text(lang, 'Revoking...',
            '&#27491;&#22312;&#25764;&#38144;...') +
            '" method="post" action="/web/admin/users/devices/revoke?lang=' +
            HTTPEncode(lang) + '"><input type="hidden" name="csrf_token" value="' +
            nc_html_escape(context.csrf_token) +
            '"><input type="hidden" name="username" value="' +
            nc_html_escape(user_info.username) +
            '"><input type="hidden" name="device_id" value="' +
            nc_html_escape(devices[index].device_id) +
            '"><button class="danger" type="submit">' +
            nc_web_text(lang, 'Revoke', '&#25764;&#38144;') +
            '</button></form></div></td></tr>';
    end;

    if Length(devices) = 0 then
    begin
        body := body + '<tr><td colspan="4" class="empty">' +
            nc_web_text(lang, 'No authorized sync devices.',
            '&#26242;&#26080;&#24050;&#25480;&#26435;&#30340;&#21516;&#27493;&#35774;&#22791;&#12290;') +
            '</td></tr>';
    end;

    body := body + '</tbody></table></div></section></main>';
    result := nc_web_document('Lazync User', lang, body);
end;

end.
