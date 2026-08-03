unit nc_server_app;

{$mode objfpc}{$H+}

interface

uses
    fphttpserver,
    ssockets,
    nc_change_journal,
    nc_file_library,
    nc_logger,
    nc_server_auth,
    nc_server_config,
    nc_upload_manager;

type
    Tnc_limited_http_connection = class(TFPHTTPConnection)
    private
        f_max_body_bytes : Int64;
        f_use_https : Boolean;
        procedure send_rejection(status_code : Integer; status_text : string;
            error_code : string; message : string);
    protected
        procedure ReadRequestContent(request : TFPHTTPConnectionRequest); override;
    public
        constructor create_limited(server_instance : TFPCustomHTTPServer;
            socket_stream : TSocketStream;
            max_body_bytes : Int64; use_https : Boolean);
    end;

    Tnc_http_server = class(TFPHTTPServer)
    private
        f_config : Tnc_server_config;
        f_auth : Tnc_auth_manager;
        f_change_journal : Tnc_change_journal;
        f_library : Tnc_file_library;
        f_logger : Tnc_logger;
        f_upload_manager : Tnc_upload_manager;
        f_login_csrf_token : string;
        f_instance_id : string;
        procedure allow_connection(sender : TObject; socket : LongInt;
            var allow : Boolean);
        function request_path(url : string) : string;
        function normalized_request_path(var request : TFPHTTPConnectionRequest;
            field_name : string; use_content_fields : Boolean = false) : string;
        function normalized_directory_path(var request : TFPHTTPConnectionRequest;
            field_name : string; use_content_fields : Boolean = false) : string;
        function default_web_directory(
            const context : Tnc_auth_context) : string;
        function require_api_auth(var request : TFPHTTPConnectionRequest;
            var response : TFPHTTPConnectionResponse; request_id : string;
            out context : Tnc_auth_context) : Boolean;
        function require_web_auth(var request : TFPHTTPConnectionRequest;
            var response : TFPHTTPConnectionResponse;
            out context : Tnc_auth_context) : Boolean;
        function request_session_token(var request : TFPHTTPConnectionRequest) : string;
        procedure set_session_cookie(var response : TFPHTTPConnectionResponse;
            session_token : string);
        procedure clear_session_cookie(var response : TFPHTTPConnectionResponse);
        procedure redirect_see_other(var response : TFPHTTPConnectionResponse;
            location : string);
        procedure require_path_access(const context : Tnc_auth_context;
            relative_path : string; require_write : Boolean);
        function request_grants(var request : TFPHTTPConnectionRequest) : Tnc_auth_grants;
        procedure require_csrf(var request : TFPHTTPConnectionRequest;
            const context : Tnc_auth_context);
        procedure require_config_admin_mutable(username : string);
        procedure apply_security_headers(var response : TFPHTTPConnectionResponse);
        procedure send_json(var response : TFPHTTPConnectionResponse; code : Integer; content : string);
        procedure send_html(var response : TFPHTTPConnectionResponse; code : Integer; content : string);
        procedure handle_web_script(var request : TFPHTTPConnectionRequest;
            var response : TFPHTTPConnectionResponse; request_id : string);
        procedure send_error(var response : TFPHTTPConnectionResponse; code : Integer;
            error_code : string; message : string; request_id : string);
        procedure send_web_error(var response : TFPHTTPConnectionResponse; code : Integer;
            message : string; lang : string);
        procedure send_method_not_allowed(var response : TFPHTTPConnectionResponse;
            allowed_methods : string; request_id : string);
        procedure handle_health(var request : TFPHTTPConnectionRequest;
            var response : TFPHTTPConnectionResponse; request_id : string);
        procedure handle_api_login(var request : TFPHTTPConnectionRequest;
            var response : TFPHTTPConnectionResponse; request_id : string);
        procedure handle_api_logout(var request : TFPHTTPConnectionRequest;
            var response : TFPHTTPConnectionResponse; request_id : string);
        procedure handle_device_issue(var request : TFPHTTPConnectionRequest;
            var response : TFPHTTPConnectionResponse; request_id : string;
            const context : Tnc_auth_context);
        procedure handle_device_refresh(var request : TFPHTTPConnectionRequest;
            var response : TFPHTTPConnectionResponse; request_id : string);
        procedure handle_device_revoke(var request : TFPHTTPConnectionRequest;
            var response : TFPHTTPConnectionResponse; request_id : string);
        procedure handle_session(var request : TFPHTTPConnectionRequest;
            var response : TFPHTTPConnectionResponse; request_id : string;
            const context : Tnc_auth_context);
        procedure handle_path_validate(var request : TFPHTTPConnectionRequest;
            var response : TFPHTTPConnectionResponse; request_id : string);
        procedure handle_changes(var request : TFPHTTPConnectionRequest;
            var response : TFPHTTPConnectionResponse; request_id : string;
            const context : Tnc_auth_context);
        procedure handle_files_list(var request : TFPHTTPConnectionRequest;
            var response : TFPHTTPConnectionResponse; request_id : string;
            const context : Tnc_auth_context);
        procedure handle_directory_entries(
            var request : TFPHTTPConnectionRequest;
            var response : TFPHTTPConnectionResponse; request_id : string;
            const context : Tnc_auth_context);
        procedure handle_directories_list(
            var request : TFPHTTPConnectionRequest;
            var response : TFPHTTPConnectionResponse; request_id : string;
            const context : Tnc_auth_context);
        procedure handle_directory_create(
            var request : TFPHTTPConnectionRequest;
            var response : TFPHTTPConnectionResponse; request_id : string;
            const context : Tnc_auth_context);
        procedure handle_file_content(var request : TFPHTTPConnectionRequest;
            var response : TFPHTTPConnectionResponse; request_id : string;
            const context : Tnc_auth_context);
        procedure handle_file_metadata(var request : TFPHTTPConnectionRequest;
            var response : TFPHTTPConnectionResponse; request_id : string;
            const context : Tnc_auth_context);
        procedure handle_file_move(var request : TFPHTTPConnectionRequest;
            var response : TFPHTTPConnectionResponse; request_id : string;
            const context : Tnc_auth_context);
        procedure handle_file_versions(var request : TFPHTTPConnectionRequest;
            var response : TFPHTTPConnectionResponse; request_id : string;
            const context : Tnc_auth_context);
        procedure handle_file_version_restore(var request : TFPHTTPConnectionRequest;
            var response : TFPHTTPConnectionResponse; request_id : string;
            const context : Tnc_auth_context);
        procedure handle_upload_start(var request : TFPHTTPConnectionRequest;
            var response : TFPHTTPConnectionResponse; request_id : string;
            const context : Tnc_auth_context);
        procedure handle_upload_status(var request : TFPHTTPConnectionRequest;
            var response : TFPHTTPConnectionResponse; request_id : string;
            const context : Tnc_auth_context);
        procedure handle_upload_chunk(var request : TFPHTTPConnectionRequest;
            var response : TFPHTTPConnectionResponse; request_id : string;
            const context : Tnc_auth_context);
        procedure handle_upload_commit(var request : TFPHTTPConnectionRequest;
            var response : TFPHTTPConnectionResponse; request_id : string;
            const context : Tnc_auth_context);
        procedure handle_upload_cancel(var request : TFPHTTPConnectionRequest;
            var response : TFPHTTPConnectionResponse; request_id : string;
            const context : Tnc_auth_context);
        procedure handle_web_login(var request : TFPHTTPConnectionRequest;
            var response : TFPHTTPConnectionResponse);
        procedure handle_web_logout(var request : TFPHTTPConnectionRequest;
            var response : TFPHTTPConnectionResponse;
            const context : Tnc_auth_context);
        procedure handle_web_files(var request : TFPHTTPConnectionRequest;
            var response : TFPHTTPConnectionResponse;
            const context : Tnc_auth_context);
        procedure handle_web_file_download(var request : TFPHTTPConnectionRequest;
            var response : TFPHTTPConnectionResponse;
            const context : Tnc_auth_context);
        procedure handle_web_file_upload(var request : TFPHTTPConnectionRequest;
            var response : TFPHTTPConnectionResponse;
            const context : Tnc_auth_context);
        procedure handle_web_create_directory(
            var request : TFPHTTPConnectionRequest;
            var response : TFPHTTPConnectionResponse;
            const context : Tnc_auth_context);
        procedure handle_web_delete_entry(var request : TFPHTTPConnectionRequest;
            var response : TFPHTTPConnectionResponse;
            const context : Tnc_auth_context);
        procedure handle_web_file_history(var request : TFPHTTPConnectionRequest;
            var response : TFPHTTPConnectionResponse;
            const context : Tnc_auth_context);
        procedure handle_web_restore_version(var request : TFPHTTPConnectionRequest;
            var response : TFPHTTPConnectionResponse;
            const context : Tnc_auth_context);
        procedure handle_web_users(var request : TFPHTTPConnectionRequest;
            var response : TFPHTTPConnectionResponse;
            const context : Tnc_auth_context);
        procedure handle_web_user_create(var request : TFPHTTPConnectionRequest;
            var response : TFPHTTPConnectionResponse;
            const context : Tnc_auth_context);
        procedure handle_web_user_edit(var request : TFPHTTPConnectionRequest;
            var response : TFPHTTPConnectionResponse;
            const context : Tnc_auth_context);
        procedure handle_web_user_update(var request : TFPHTTPConnectionRequest;
            var response : TFPHTTPConnectionResponse;
            const context : Tnc_auth_context);
        procedure handle_web_user_delete(var request : TFPHTTPConnectionRequest;
            var response : TFPHTTPConnectionResponse;
            const context : Tnc_auth_context);
        procedure handle_not_found(var response : TFPHTTPConnectionResponse; request_id : string);
    protected
        function CreateConnection(data : TSocketStream) : TFPHTTPConnection; override;
    public
        constructor create(config : Tnc_server_config; file_library : Tnc_file_library;
            auth_manager : Tnc_auth_manager; logger : Tnc_logger;
            instance_id : string; change_journal : Tnc_change_journal;
            upload_manager : Tnc_upload_manager); reintroduce;
        procedure HandleRequest(var request : TFPHTTPConnectionRequest;
            var response : TFPHTTPConnectionResponse); override;
    end;

    Tnc_server_app = class
    private
        f_config : Tnc_server_config;
        f_auth : Tnc_auth_manager;
        f_change_journal : Tnc_change_journal;
        f_library : Tnc_file_library;
        f_logger : Tnc_logger;
        f_server : Tnc_http_server;
        f_instance_id : string;
        f_upload_manager : Tnc_upload_manager;
    public
        constructor create;
        destructor destroy; override;
        procedure start(config_path : string);
        procedure write_example_config(config_path : string);
    end;

implementation

uses
    Classes,
    fpjson,
    httpdefs,
    jsonparser,
    SysUtils,
    nc_error_codes,
    nc_errors,
    nc_file_ops,
    nc_hash,
    nc_path_rules,
    nc_server_identity,
    nc_server_security,
    nc_web_pages,
    nc_version;

type
    Tnc_range_stream = class(TStream)
    private
        f_length : Int64;
        f_position : Int64;
        f_source : TStream;
        f_start : Int64;
    protected
        function GetSize : Int64; override;
    public
        constructor create(source : TStream; start_offset : Int64;
            length : Int64);
        destructor destroy; override;
        function Read(var buffer; count : LongInt) : LongInt; override;
        function Seek(const offset : Int64;
            origin : TSeekOrigin) : Int64; override;
        function Write(const buffer; count : LongInt) : LongInt; override;
    end;

constructor Tnc_range_stream.create(source : TStream;
    start_offset : Int64; length : Int64);
begin
    inherited Create;

    if (not Assigned(source)) or (start_offset < 0) or (length < 0) or
        (start_offset > source.Size) or
        (length > source.Size - start_offset) then
    begin
        source.Free;
        raise Exception.Create('Invalid response byte range.');
    end;

    f_source := source;
    f_start := start_offset;
    f_length := length;
    f_position := 0;
    f_source.Position := f_start;
end;

destructor Tnc_range_stream.destroy;
begin
    f_source.Free;
    inherited Destroy;
end;

function Tnc_range_stream.GetSize : Int64;
begin
    result := f_length;
end;

function Tnc_range_stream.Read(var buffer; count : LongInt) : LongInt;
var
    remaining : Int64;
begin
    if count < 0 then
    begin
        raise EStreamError.Create('Invalid range stream read size.');
    end;

    remaining := f_length - f_position;

    if remaining <= 0 then
    begin
        result := 0;
        exit;
    end;

    if count > remaining then
    begin
        count := remaining;
    end;

    result := f_source.Read(buffer, count);
    Inc(f_position, result);
end;

function Tnc_range_stream.Seek(const offset : Int64;
    origin : TSeekOrigin) : Int64;
var
    target : Int64;
begin
    case origin of
        soBeginning:
            target := offset;
        soCurrent:
            target := f_position + offset;
        soEnd:
            target := f_length + offset;
    else
        target := -1;
    end;

    if (target < 0) or (target > f_length) then
    begin
        raise EStreamError.Create('Range stream seek is out of bounds.');
    end;

    f_source.Position := f_start + target;
    f_position := target;
    result := f_position;
end;

function Tnc_range_stream.Write(const buffer; count : LongInt) : LongInt;
begin
    result := 0;
end;

function nc_parse_byte_range(value : string; content_size : Int64;
    out start_offset : Int64; out range_length : Int64) : Boolean;
var
    dash_index : Integer;
    end_offset : Int64;
    range_value : string;
begin
    result := false;
    start_offset := 0;
    range_length := content_size;
    value := Trim(value);

    if value = '' then
    begin
        exit;
    end;

    if Copy(LowerCase(value), 1, 6) <> 'bytes=' then
    begin
        nc_raise_error(nc_error_bad_request,
            'Range must use bytes=start-end syntax.', 416);
    end;

    range_value := Copy(value, 7, MaxInt);

    if Pos(',', range_value) > 0 then
    begin
        nc_raise_error(nc_error_bad_request,
            'Multiple byte ranges are not supported.', 416);
    end;

    dash_index := Pos('-', range_value);

    if (dash_index < 2) or
        (not TryStrToInt64(Copy(range_value, 1, dash_index - 1),
        start_offset)) or (start_offset < 0) or
        (start_offset >= content_size) then
    begin
        nc_raise_error(nc_error_bad_request,
            'Requested byte range is not satisfiable.', 416);
    end;

    if dash_index = Length(range_value) then
    begin
        end_offset := content_size - 1;
    end
    else if (not TryStrToInt64(Copy(range_value, dash_index + 1,
        MaxInt), end_offset)) or (end_offset < start_offset) then
    begin
        nc_raise_error(nc_error_bad_request,
            'Requested byte range is not satisfiable.', 416);
    end;

    if end_offset >= content_size then
    begin
        end_offset := content_size - 1;
    end;

    range_length := end_offset - start_offset + 1;
    result := true;
end;

function nc_query_int64(var request : TFPHTTPConnectionRequest;
    name : string; min_value : Int64; max_value : Int64) : Int64;
var
    raw_value : string;
begin
    raw_value := Trim(request.QueryFields.Values[name]);

    if (raw_value = '') or (not TryStrToInt64(raw_value, result)) or
        (result < min_value) or (result > max_value) then
    begin
        nc_raise_error(nc_error_bad_request,
            'Invalid query parameter: ' + name, 400);
    end;
end;

function nc_json_request_object(var request : TFPHTTPConnectionRequest) : TJSONObject;
var
    data : TJSONData;
    request_content : RawByteString;
begin
    if Length(request.Content) > 65536 then
    begin
        nc_raise_error(nc_error_payload_too_large,
            'JSON request exceeds the allowed size.', 413);
    end;

    data := nil;
    try
        request_content := RawByteString(request.Content);
        SetCodePage(request_content, CP_UTF8, false);
        data := GetJSON(UTF8String(request_content));

        if not (data is TJSONObject) then
        begin
            nc_raise_error(nc_error_bad_request,
                'Request body must be a JSON object.', 400);
        end;

        result := TJSONObject(data);
        data := nil;
    except
        on err : EJSONParser do
        begin
            nc_raise_error(nc_error_bad_request,
                'Request body contains invalid JSON.', 400);
        end;
    end;

    data.Free;
end;

function nc_normalize_api_path(value : string) : string;
var
    message : string;
    status : Tnc_path_status;
begin
    status := nc_check_relative_path(value, result, message);

    if status <> nc_path_ok then
    begin
        nc_raise_error(nc_path_status_to_code(status), message, 400);
    end;
end;

procedure nc_add_upload_status(json : TJSONObject;
    const status : Tnc_upload_status);
begin
    json.Add('upload_id', status.upload_id);
    json.Add('path', status.relative_path);
    json.Add('size', status.size);
    json.Add('sha256', status.content_hash);
    json.Add('chunk_size', status.chunk_size);
    json.Add('received_bytes', status.received_bytes);
    json.Add('created_unix', status.created_unix);
    json.Add('updated_unix', status.updated_unix);
end;

function nc_web_lang(var request : TFPHTTPConnectionRequest;
    config : Tnc_server_config) : string;
begin
    result := LowerCase(request.QueryFields.Values['lang']);

    if (result = '') then
    begin
        result := LowerCase(config.web_language);
    end;

    if (result <> 'cn') and (result <> 'zh') then
    begin
        result := 'en';
    end;
end;

function nc_web_entry_name(raw_name : string;
    strip_client_path : Boolean) : string;
var
    message : string;
    normalized_name : string;
    separator_pos : Integer;
    status : Tnc_path_status;
begin
    raw_name := StringReplace(raw_name, '\', '/', [rfReplaceAll]);

    if strip_client_path then
    begin
        separator_pos := LastDelimiter('/', raw_name);

        if separator_pos > 0 then
        begin
            raw_name := Copy(raw_name, separator_pos + 1, MaxInt);
        end;
    end
    else
    begin
        raw_name := Trim(raw_name);
    end;

    if (raw_name = '') or (Pos('/', raw_name) > 0) then
    begin
        nc_raise_error(nc_error_bad_request,
            'A single valid file or directory name is required.', 400);
    end;

    status := nc_check_relative_path(raw_name, normalized_name, message);

    if (status <> nc_path_ok) or (normalized_name <> raw_name) then
    begin
        nc_raise_error(nc_path_status_to_code(status), message, 400);
    end;

    result := normalized_name;
end;

function nc_web_child_path(directory_path : string;
    entry_name : string) : string;
var
    message : string;
    raw_path : string;
    status : Tnc_path_status;
begin
    if directory_path = '' then
    begin
        raw_path := entry_name;
    end
    else
    begin
        raw_path := directory_path + '/' + entry_name;
    end;

    status := nc_check_relative_path(raw_path, result, message);

    if status <> nc_path_ok then
    begin
        nc_raise_error(nc_path_status_to_code(status), message, 400);
    end;
end;

function nc_visible_library_entries(const entries : Tnc_library_entries;
    const context : Tnc_auth_context) : Tnc_library_entries;
var
    index : Integer;
    result_index : Integer;
    visible : Boolean;
begin
    result := nil;
    SetLength(result, Length(entries));
    result_index := 0;

    for index := 0 to Length(entries) - 1 do
    begin
        if entries[index].is_directory then
        begin
            visible := nc_auth_path_visible(context,
                entries[index].relative_path);
        end
        else
        begin
            visible := nc_auth_path_allowed(context,
                entries[index].relative_path, false);
        end;

        if visible then
        begin
            result[result_index] := entries[index];
            Inc(result_index);
        end;
    end;

    SetLength(result, result_index);
end;

function nc_web_download_name(relative_path : string) : string;
var
    separator_pos : Integer;
begin
    separator_pos := LastDelimiter('/', relative_path);

    if separator_pos > 0 then
    begin
        result := Copy(relative_path, separator_pos + 1, MaxInt);
    end
    else
    begin
        result := relative_path;
    end;

    result := StringReplace(HTTPEncode(result), '+', '%20', [rfReplaceAll]);
end;

function nc_web_files_location(lang : string; directory_path : string) : string;
begin
    result := '/web/files?lang=' + HTTPEncode(lang);

    if directory_path <> '' then
    begin
        result := result + '&dir=' + HTTPEncode(directory_path);
    end;
end;

function nc_query_integer(var request : TFPHTTPConnectionRequest; name : string;
    default_value : Integer; min_value : Integer; max_value : Integer) : Integer;
var
    raw_value : string;
begin
    raw_value := Trim(request.QueryFields.Values[name]);

    if (raw_value = '') then
    begin
        result := default_value;
        exit;
    end;

    if (not TryStrToInt(raw_value, result)) or (result < min_value) or
        (result > max_value) then
    begin
        nc_raise_error(nc_error_bad_request, 'Invalid query parameter: ' + name, 400);
    end;
end;

function nc_strip_etag(value : string) : string;
begin
    result := Trim(value);

    if (Length(result) > 2) and (Copy(result, 1, 2) = 'W/') then
    begin
        Delete(result, 1, 2);
        result := Trim(result);
    end;

    if (Length(result) >= 2) and (result[1] = '"') and
        (result[Length(result)] = '"') then
    begin
        result := Copy(result, 2, Length(result) - 2);
    end;
end;


constructor Tnc_limited_http_connection.create_limited(
    server_instance : TFPCustomHTTPServer; socket_stream : TSocketStream;
    max_body_bytes : Int64; use_https : Boolean);
begin
    inherited Create(server_instance, socket_stream);
    socket_stream.IOTimeout := 30000;
    f_max_body_bytes := max_body_bytes;
    f_use_https := use_https;
end;

procedure Tnc_limited_http_connection.send_rejection(status_code : Integer;
    status_text : string; error_code : string; message : string);
var
    body : RawByteString;
    header : RawByteString;
    request_id : string;
begin
    request_id := nc_make_unique_id;
    body := '{"ok":false,"code":"' + error_code + '","message":"' +
        message + '","request_id":"' + request_id + '"}';
    header := 'HTTP/1.1 ' + IntToStr(status_code) + ' ' + status_text + #13#10 +
        'Content-Type: application/json; charset=utf-8'#13#10 +
        'Content-Length: ' + IntToStr(Length(body)) + #13#10 +
        'Connection: close'#13#10 +
        'Cache-Control: no-store'#13#10 +
        'X-Content-Type-Options: nosniff'#13#10 +
        'X-Request-ID: ' + request_id + #13#10;

    if f_use_https then
    begin
        header := header +
            'Strict-Transport-Security: max-age=31536000'#13#10;
    end;

    header := header + #13#10 + body;
    Socket.WriteBuffer(Pointer(header)^, Length(header));
    raise EHTTPServer.CreateHelp(message, status_code);
end;

procedure Tnc_limited_http_connection.ReadRequestContent(
    request : TFPHTTPConnectionRequest);
begin
    if Trim(request.GetFieldByName('Transfer-Encoding')) <> '' then
    begin
        send_rejection(400, 'Bad Request', nc_error_bad_request,
            'Transfer-Encoding requests are not supported.');
    end;

    if request.ContentLength > f_max_body_bytes then
    begin
        send_rejection(413, 'Payload Too Large', nc_error_payload_too_large,
            'Request body exceeds the configured limit.');
    end;

    inherited ReadRequestContent(request);
end;

constructor Tnc_http_server.create(config : Tnc_server_config;
    file_library : Tnc_file_library; auth_manager : Tnc_auth_manager;
    logger : Tnc_logger; instance_id : string;
    change_journal : Tnc_change_journal;
    upload_manager : Tnc_upload_manager);
begin
    inherited Create(nil);
    f_config := config;
    f_library := file_library;
    f_auth := auth_manager;
    f_logger := logger;
    f_instance_id := instance_id;
    f_change_journal := change_journal;
    f_upload_manager := upload_manager;
    f_login_csrf_token := nc_new_csrf_token;
    OnAllowConnect := @allow_connection;
end;

procedure Tnc_http_server.allow_connection(sender : TObject; socket : LongInt;
    var allow : Boolean);
begin
    allow := ConnectionCount < f_config.max_connections;
end;

function Tnc_http_server.CreateConnection(data : TSocketStream) : TFPHTTPConnection;
var
    max_body_bytes : Int64;
begin
    max_body_bytes := f_config.max_upload_bytes;

    if f_config.max_chunk_bytes > max_body_bytes then
    begin
        max_body_bytes := f_config.max_chunk_bytes;
    end;

    result := Tnc_limited_http_connection.create_limited(self, data,
        max_body_bytes, f_config.use_https);
end;

procedure Tnc_http_server.apply_security_headers(var response : TFPHTTPConnectionResponse);
begin
    response.CustomHeaders.Values['X-Content-Type-Options'] := 'nosniff';
    response.CustomHeaders.Values['X-Frame-Options'] := 'DENY';
    response.CustomHeaders.Values['Referrer-Policy'] := 'no-referrer';
    response.CustomHeaders.Values['Content-Security-Policy'] :=
        'default-src ''none''; script-src ''self''; style-src ''unsafe-inline''; form-action ''self''; base-uri ''none''; frame-ancestors ''none''';
    response.CustomHeaders.Values['Cache-Control'] := 'no-store';

    if f_config.use_https then
    begin
        response.CustomHeaders.Values['Strict-Transport-Security'] :=
            'max-age=31536000';
    end;
end;

procedure Tnc_http_server.send_json(var response : TFPHTTPConnectionResponse;
    code : Integer; content : string);
begin
    response.Code := code;
    response.ContentType := 'application/json; charset=utf-8';
    response.Content := content;
end;

procedure Tnc_http_server.send_html(var response : TFPHTTPConnectionResponse;
    code : Integer; content : string);
begin
    response.Code := code;
    response.ContentType := 'text/html; charset=utf-8';
    response.Content := content;
end;

procedure Tnc_http_server.handle_web_script(
    var request : TFPHTTPConnectionRequest;
    var response : TFPHTTPConnectionResponse; request_id : string);
begin
    if UpperCase(request.Method) <> 'GET' then
    begin
        send_method_not_allowed(response, 'GET', request_id);
        exit;
    end;

    response.Code := 200;
    response.ContentType := 'application/javascript; charset=utf-8';
    response.Content := nc_web_script;
end;

procedure Tnc_http_server.send_error(var response : TFPHTTPConnectionResponse;
    code : Integer; error_code : string; message : string; request_id : string);
var
    json : TJSONObject;
begin
    json := TJSONObject.Create;
    try
        json.Add('ok', false);
        json.Add('code', error_code);
        json.Add('message', message);
        json.Add('request_id', request_id);
        send_json(response, code, json.AsJSON);
    finally
        json.Free;
    end;
end;

procedure Tnc_http_server.send_web_error(var response : TFPHTTPConnectionResponse;
    code : Integer; message : string; lang : string);
begin
    send_html(response, code, nc_render_web_error(lang, message));
end;

procedure Tnc_http_server.send_method_not_allowed(var response : TFPHTTPConnectionResponse;
    allowed_methods : string; request_id : string);
begin
    response.CustomHeaders.Values['Allow'] := allowed_methods;
    send_error(response, 405, nc_error_method_not_allowed,
        'Method not allowed.', request_id);
end;

function Tnc_http_server.request_path(url : string) : string;
var
    query_pos : Integer;
begin
    result := url;
    query_pos := Pos('?', result);

    if (query_pos > 0) then
    begin
        Delete(result, query_pos, MaxInt);
    end;
end;

function Tnc_http_server.normalized_request_path(var request : TFPHTTPConnectionRequest;
    field_name : string; use_content_fields : Boolean) : string;
var
    message : string;
    raw_path : string;
    status : Tnc_path_status;
begin
    if use_content_fields then
    begin
        raw_path := request.ContentFields.Values[field_name];
    end
    else
    begin
        raw_path := request.QueryFields.Values[field_name];
    end;

    if (raw_path = '') and use_content_fields then
    begin
        raw_path := request.QueryFields.Values[field_name];
    end;

    status := nc_check_relative_path(raw_path, result, message);

    if (status <> nc_path_ok) then
    begin
        nc_raise_error(nc_path_status_to_code(status), message, 400);
    end;
end;

function Tnc_http_server.normalized_directory_path(
    var request : TFPHTTPConnectionRequest; field_name : string;
    use_content_fields : Boolean) : string;
var
    raw_path : string;
begin
    if use_content_fields then
    begin
        raw_path := request.ContentFields.Values[field_name];
    end
    else
    begin
        raw_path := request.QueryFields.Values[field_name];
    end;

    raw_path := Trim(raw_path);

    if raw_path = '' then
    begin
        result := '';
    end
    else
    begin
        result := normalized_request_path(request, field_name,
            use_content_fields);
    end;
end;

function Tnc_http_server.require_api_auth(var request : TFPHTTPConnectionRequest;
    var response : TFPHTTPConnectionResponse; request_id : string;
    out context : Tnc_auth_context) : Boolean;
var
    session_token : string;
begin
    result := nc_extract_bearer_token(request.Authorization, session_token) and
        f_auth.authenticate(session_token, context);

    if not result then
    begin
        response.WWWAuthenticate := 'Bearer realm="Lazync API"';
        send_error(response, 401, nc_error_unauthorized,
            'A valid bearer token is required.', request_id);
    end;
end;

function Tnc_http_server.require_web_auth(var request : TFPHTTPConnectionRequest;
    var response : TFPHTTPConnectionResponse;
    out context : Tnc_auth_context) : Boolean;
var
    session_token : string;
begin
    session_token := request_session_token(request);
    result := f_auth.authenticate(session_token, context);

    if not result then
    begin
        clear_session_cookie(response);
        redirect_see_other(response, '/web/login?lang=' +
            HTTPEncode(nc_web_lang(request, f_config)));
    end
    else
    begin
        set_session_cookie(response, session_token);
    end;
end;

function Tnc_http_server.request_session_token(
    var request : TFPHTTPConnectionRequest) : string;
var
    cookie_header : string;
    cookie_name : string;
    index : Integer;
    item : string;
    item_start : Integer;
    separator_pos : Integer;
begin
    result := '';
    cookie_header := request.Cookie;
    item_start := 1;

    while item_start <= Length(cookie_header) do
    begin
        index := Pos(';', Copy(cookie_header, item_start, MaxInt));

        if index > 0 then
        begin
            item := Copy(cookie_header, item_start, index - 1);
            Inc(item_start, index);
        end
        else
        begin
            item := Copy(cookie_header, item_start, MaxInt);
            item_start := Length(cookie_header) + 1;
        end;

        item := Trim(item);
        separator_pos := Pos('=', item);

        if separator_pos > 0 then
        begin
            cookie_name := Trim(Copy(item, 1, separator_pos - 1));

            if SameText(cookie_name, 'lazync_session') then
            begin
                result := Copy(item, separator_pos + 1, MaxInt);
                exit;
            end;
        end;
    end;
end;

procedure Tnc_http_server.set_session_cookie(
    var response : TFPHTTPConnectionResponse; session_token : string);
var
    cookie : string;
begin
    cookie := 'lazync_session=' + session_token +
        '; Path=/; HttpOnly; SameSite=Strict; Max-Age=' +
        IntToStr(f_config.session_lifetime_minutes * 60);

    if f_config.use_https or f_config.web_secure_cookie then
    begin
        cookie := cookie + '; Secure';
    end;

    response.CustomHeaders.Values['Set-Cookie'] := cookie;
end;

procedure Tnc_http_server.clear_session_cookie(
    var response : TFPHTTPConnectionResponse);
var
    cookie : string;
begin
    cookie := 'lazync_session=; Path=/; HttpOnly; SameSite=Strict; Max-Age=0';

    if f_config.use_https or f_config.web_secure_cookie then
    begin
        cookie := cookie + '; Secure';
    end;

    response.CustomHeaders.Values['Set-Cookie'] := cookie;
end;

procedure Tnc_http_server.redirect_see_other(
    var response : TFPHTTPConnectionResponse; location : string);
begin
    response.Code := 303;
    response.CustomHeaders.Values['Location'] := location;
    response.Content := '';
end;

function Tnc_http_server.default_web_directory(
    const context : Tnc_auth_context) : string;
var
    index : Integer;
begin
    result := '';

    if nc_auth_default_directory(context) = '' then
    begin
        exit;
    end;

    for index := 0 to Length(context.grants) - 1 do
    begin
        if f_library.directory_exists(context.grants[index].path) then
        begin
            result := context.grants[index].path;
            exit;
        end;
    end;
end;

procedure Tnc_http_server.require_path_access(
    const context : Tnc_auth_context; relative_path : string;
    require_write : Boolean);
begin
    if not nc_auth_path_allowed(context, relative_path, require_write) then
    begin
        nc_raise_error(nc_error_forbidden,
            'Your account does not have access to this path.', 403);
    end;
end;

function Tnc_http_server.request_grants(
    var request : TFPHTTPConnectionRequest) : Tnc_auth_grants;
var
    grant_path : string;
    index : Integer;
    result_index : Integer;
begin
    result := nil;

    for index := 0 to nc_max_user_grants - 1 do
    begin
        grant_path := Trim(request.ContentFields.Values[
            'grant_path_' + IntToStr(index)]);

        if grant_path <> '' then
        begin
            result_index := Length(result);
            SetLength(result, result_index + 1);
            result[result_index].path := grant_path;
            result[result_index].writable :=
                request.ContentFields.Values['grant_write_' +
                IntToStr(index)] = '1';
        end;
    end;
end;

procedure Tnc_http_server.require_csrf(
    var request : TFPHTTPConnectionRequest; const context : Tnc_auth_context);
begin
    if not nc_constant_time_equal(
        request.ContentFields.Values['csrf_token'], context.csrf_token) then
    begin
        nc_raise_error(nc_error_forbidden, 'CSRF validation failed.', 403);
    end;
end;

procedure Tnc_http_server.require_config_admin_mutable(username : string);
begin
    if SameText(Trim(username), f_config.admin_username) then
    begin
        nc_raise_error(nc_error_conflict,
            'The server-configured administrator is managed by root in lazync-server.ini.',
            409);
    end;
end;

procedure Tnc_http_server.handle_health(var request : TFPHTTPConnectionRequest;
    var response : TFPHTTPConnectionResponse; request_id : string);
var
    json : TJSONObject;
begin
    if (UpperCase(request.Method) <> 'GET') then
    begin
        send_method_not_allowed(response, 'GET', request_id);
        exit;
    end;

    json := TJSONObject.Create;
    try
        json.Add('status', 'ok');
        json.Add('app', nc_app_name);
        json.Add('version', nc_version_text);
        json.Add('protocol_version', nc_protocol_version);
        json.Add('instance_id', f_instance_id);
        send_json(response, 200, json.AsJSON);
    finally
        json.Free;
    end;
end;

procedure Tnc_http_server.handle_api_login(
    var request : TFPHTTPConnectionRequest;
    var response : TFPHTTPConnectionResponse; request_id : string);
var
    context : Tnc_auth_context;
    data : TJSONData;
    json : TJSONObject;
    login_json : TJSONObject;
    login_status : Tnc_login_status;
    password : string;
    session_token : string;
    username : string;
begin
    if UpperCase(request.Method) <> 'POST' then
    begin
        send_method_not_allowed(response, 'POST', request_id);
        exit;
    end;

    if Length(request.Content) > 65536 then
    begin
        send_error(response, 413, nc_error_payload_too_large,
            'Login request is too large.', request_id);
        exit;
    end;

    data := nil;
    password := '';
    try
        try
            data := GetJSON(UTF8String(request.Content));
        except
            on err : Exception do
            begin
                nc_raise_error(nc_error_bad_request,
                    'Login body must be a JSON object.', 400);
            end;
        end;

        if (not Assigned(data)) or (data.JSONType <> jtObject) then
        begin
            nc_raise_error(nc_error_bad_request,
                'Login body must be a JSON object.', 400);
        end;

        login_json := TJSONObject(data);
        username := login_json.Get('username', '');
        password := login_json.Get('password', '');
        login_status := f_auth.login(username, password,
            request.RemoteAddress, session_token, context);

        if login_status = nc_login_rate_limited then
        begin
            response.CustomHeaders.Values['Retry-After'] := '300';
            send_error(response, 429, nc_error_rate_limited,
                'Too many failed sign-in attempts. Try again later.', request_id);
            exit;
        end;

        if login_status <> nc_login_success then
        begin
            send_error(response, 401, nc_error_unauthorized,
                'Invalid username or password.', request_id);
            exit;
        end;

        json := TJSONObject.Create;
        try
            json.Add('ok', true);
            json.Add('session_token', session_token);
            json.Add('expires_unix', context.expires_unix);
            json.Add('instance_id', f_instance_id);
            json.Add('account_id', context.account_id);
            json.Add('username', context.username);
            json.Add('administrator', context.administrator);
            json.Add('server_version', nc_version_text);
            json.Add('protocol_version', nc_protocol_version);
            send_json(response, 200, json.AsJSON);
        finally
            json.Free;
        end;
    finally
        password := '';
        data.Free;
    end;
end;

procedure Tnc_http_server.handle_api_logout(
    var request : TFPHTTPConnectionRequest;
    var response : TFPHTTPConnectionResponse; request_id : string);
var
    json : TJSONObject;
    session_token : string;
begin
    if UpperCase(request.Method) <> 'POST' then
    begin
        send_method_not_allowed(response, 'POST', request_id);
        exit;
    end;

    if nc_extract_bearer_token(request.Authorization, session_token) then
    begin
        f_auth.logout(session_token);
    end;

    json := TJSONObject.Create;
    try
        json.Add('ok', true);
        send_json(response, 200, json.AsJSON);
    finally
        json.Free;
    end;
end;

procedure Tnc_http_server.handle_device_issue(
    var request : TFPHTTPConnectionRequest;
    var response : TFPHTTPConnectionResponse; request_id : string;
    const context : Tnc_auth_context);
var
    data : TJSONData;
    device_id : string;
    device_json : TJSONObject;
    device_name : string;
    device_token : string;
    json : TJSONObject;
begin
    if UpperCase(request.Method) <> 'POST' then
    begin
        send_method_not_allowed(response, 'POST', request_id);
        exit;
    end;

    if Length(request.Content) > 65536 then
    begin
        send_error(response, 413, nc_error_payload_too_large,
            'Device request is too large.', request_id);
        exit;
    end;

    data := nil;
    device_token := '';
    try
        try
            data := GetJSON(UTF8String(request.Content));
        except
            on err : Exception do
            begin
                nc_raise_error(nc_error_bad_request,
                    'Device body must be a JSON object.', 400);
            end;
        end;

        if (not Assigned(data)) or (data.JSONType <> jtObject) then
        begin
            nc_raise_error(nc_error_bad_request,
                'Device body must be a JSON object.', 400);
        end;

        device_json := TJSONObject(data);
        device_name := device_json.Get('device_name', 'Lazync client');

        if not f_auth.issue_device(context.username, device_name,
            device_id, device_token) then
        begin
            send_error(response, 401, nc_error_unauthorized,
                'The account is no longer available.', request_id);
            exit;
        end;

        json := TJSONObject.Create;
        try
            json.Add('ok', true);
            json.Add('instance_id', f_instance_id);
            json.Add('account_id', context.account_id);
            json.Add('device_id', device_id);
            json.Add('device_token', device_token);
            send_json(response, 201, json.AsJSON);
        finally
            json.Free;
        end;
    finally
        device_token := '';
        data.Free;
    end;
end;

procedure Tnc_http_server.handle_device_refresh(
    var request : TFPHTTPConnectionRequest;
    var response : TFPHTTPConnectionResponse; request_id : string);
var
    context : Tnc_auth_context;
    data : TJSONData;
    device_id : string;
    device_json : TJSONObject;
    device_token : string;
    json : TJSONObject;
    session_token : string;
begin
    if UpperCase(request.Method) <> 'POST' then
    begin
        send_method_not_allowed(response, 'POST', request_id);
        exit;
    end;

    if Length(request.Content) > 65536 then
    begin
        send_error(response, 413, nc_error_payload_too_large,
            'Device refresh request is too large.', request_id);
        exit;
    end;

    data := nil;
    device_token := '';
    session_token := '';
    try
        try
            data := GetJSON(UTF8String(request.Content));
        except
            on err : Exception do
            begin
                nc_raise_error(nc_error_bad_request,
                    'Device refresh body must be a JSON object.', 400);
            end;
        end;

        if (not Assigned(data)) or (data.JSONType <> jtObject) then
        begin
            nc_raise_error(nc_error_bad_request,
                'Device refresh body must be a JSON object.', 400);
        end;

        device_json := TJSONObject(data);
        device_id := device_json.Get('device_id', '');
        device_token := device_json.Get('device_token', '');

        if not f_auth.refresh_device(device_id, device_token,
            session_token, context) then
        begin
            send_error(response, 401, nc_error_unauthorized,
                'The device credential is invalid or revoked.', request_id);
            exit;
        end;

        json := TJSONObject.Create;
        try
            json.Add('ok', true);
            json.Add('session_token', session_token);
            json.Add('expires_unix', context.expires_unix);
            json.Add('instance_id', f_instance_id);
            json.Add('account_id', context.account_id);
            json.Add('username', context.username);
            json.Add('administrator', context.administrator);
            json.Add('server_version', nc_version_text);
            json.Add('protocol_version', nc_protocol_version);
            send_json(response, 200, json.AsJSON);
        finally
            json.Free;
        end;
    finally
        device_token := '';
        session_token := '';
        data.Free;
    end;
end;

procedure Tnc_http_server.handle_device_revoke(
    var request : TFPHTTPConnectionRequest;
    var response : TFPHTTPConnectionResponse; request_id : string);
var
    data : TJSONData;
    device_id : string;
    device_json : TJSONObject;
    device_token : string;
    json : TJSONObject;
    session_token : string;
begin
    if UpperCase(request.Method) <> 'POST' then
    begin
        send_method_not_allowed(response, 'POST', request_id);
        exit;
    end;

    if Length(request.Content) > 65536 then
    begin
        send_error(response, 413, nc_error_payload_too_large,
            'Device revoke request is too large.', request_id);
        exit;
    end;

    data := nil;
    device_token := '';
    try
        try
            data := GetJSON(UTF8String(request.Content));
        except
            on err : Exception do
            begin
                nc_raise_error(nc_error_bad_request,
                    'Device revoke body must be a JSON object.', 400);
            end;
        end;

        if (not Assigned(data)) or (data.JSONType <> jtObject) then
        begin
            nc_raise_error(nc_error_bad_request,
                'Device revoke body must be a JSON object.', 400);
        end;

        device_json := TJSONObject(data);
        device_id := device_json.Get('device_id', '');
        device_token := device_json.Get('device_token', '');

        if not f_auth.revoke_device(device_id, device_token) then
        begin
            send_error(response, 401, nc_error_unauthorized,
                'The device credential is invalid.', request_id);
            exit;
        end;

        if nc_extract_bearer_token(request.Authorization, session_token) then
        begin
            f_auth.logout(session_token);
        end;

        json := TJSONObject.Create;
        try
            json.Add('ok', true);
            send_json(response, 200, json.AsJSON);
        finally
            json.Free;
        end;
    finally
        device_token := '';
        data.Free;
    end;
end;

procedure Tnc_http_server.handle_session(var request : TFPHTTPConnectionRequest;
    var response : TFPHTTPConnectionResponse; request_id : string;
    const context : Tnc_auth_context);
var
    json : TJSONObject;
begin
    if (UpperCase(request.Method) <> 'GET') then
    begin
        send_method_not_allowed(response, 'GET', request_id);
        exit;
    end;

    json := TJSONObject.Create;
    try
        json.Add('ok', true);
        json.Add('server_version', nc_version_text);
        json.Add('protocol_version', nc_protocol_version);
        json.Add('https', f_config.use_https);
        json.Add('instance_id', f_instance_id);
        json.Add('account_id', context.account_id);
        json.Add('username', context.username);
        json.Add('administrator', context.administrator);
        json.Add('expires_unix', context.expires_unix);
        send_json(response, 200, json.AsJSON);
    finally
        json.Free;
    end;
end;

procedure Tnc_http_server.handle_path_validate(var request : TFPHTTPConnectionRequest;
    var response : TFPHTTPConnectionResponse; request_id : string);
var
    json : TJSONObject;
    message : string;
    normalized_path : string;
    raw_path : string;
    status : Tnc_path_status;
begin
    if (UpperCase(request.Method) <> 'GET') then
    begin
        send_method_not_allowed(response, 'GET', request_id);
        exit;
    end;

    raw_path := request.QueryFields.Values['path'];
    status := nc_check_relative_path(raw_path, normalized_path, message);
    json := TJSONObject.Create;
    try
        json.Add('ok', status = nc_path_ok);
        json.Add('code', nc_path_status_to_code(status));
        json.Add('message', message);
        json.Add('normalized_path', normalized_path);

        if (status = nc_path_ok) then
        begin
            send_json(response, 200, json.AsJSON);
        end
        else
        begin
            send_json(response, 400, json.AsJSON);
        end;
    finally
        json.Free;
    end;
end;

procedure Tnc_http_server.handle_changes(
    var request : TFPHTTPConnectionRequest;
    var response : TFPHTTPConnectionResponse; request_id : string;
    const context : Tnc_auth_context);
var
    change_item : TJSONObject;
    changes_json : TJSONArray;
    events : Tnc_change_events;
    has_more : Boolean;
    index : Integer;
    json : TJSONObject;
    limit : Integer;
    next_cursor : string;
    reset_required : Boolean;
    visible : Boolean;
begin
    if UpperCase(request.Method) <> 'GET' then
    begin
        send_method_not_allowed(response, 'GET', request_id);
        exit;
    end;

    limit := nc_query_integer(request, 'limit', 500, 1, 1000);
    f_change_journal.get_events(request.QueryFields.Values['cursor'],
        limit, events, next_cursor, has_more, reset_required);
    changes_json := TJSONArray.Create;
    json := TJSONObject.Create;
    try
        for index := 0 to Length(events) - 1 do
        begin
            if events[index].kind in [nc_library_file_upsert,
                nc_library_file_delete] then
            begin
                visible := nc_auth_path_allowed(context,
                    events[index].relative_path, false);
            end
            else
            begin
                visible := nc_auth_path_visible(context,
                    events[index].relative_path);
            end;

            if not visible then
            begin
                continue;
            end;

            change_item := TJSONObject.Create;
            change_item.Add('sequence', events[index].sequence);
            change_item.Add('path', events[index].relative_path);

            case events[index].kind of
                nc_library_file_upsert:
                    begin
                        change_item.Add('entry_type', 'file');
                        change_item.Add('action', 'upsert');
                    end;
                nc_library_file_delete:
                    begin
                        change_item.Add('entry_type', 'file');
                        change_item.Add('action', 'delete');
                    end;
                nc_library_directory_upsert:
                    begin
                        change_item.Add('entry_type', 'directory');
                        change_item.Add('action', 'upsert');
                    end;
                nc_library_directory_delete:
                    begin
                        change_item.Add('entry_type', 'directory');
                        change_item.Add('action', 'delete');
                    end;
            end;

            changes_json.Add(change_item);
        end;

        json.Add('ok', true);
        json.Add('cursor', next_cursor);
        json.Add('has_more', has_more);
        json.Add('reset_required', reset_required);
        json.Add('journal_healthy', f_change_journal.healthy);
        json.Add('changes', changes_json);
        changes_json := nil;
        send_json(response, 200, json.AsJSON);
    finally
        changes_json.Free;
        json.Free;
    end;
end;

procedure Tnc_http_server.handle_upload_start(
    var request : TFPHTTPConnectionRequest;
    var response : TFPHTTPConnectionResponse; request_id : string;
    const context : Tnc_auth_context);
var
    created : Boolean;
    data : TJSONObject;
    json : TJSONObject;
    normalized_path : string;
    status : Tnc_upload_status;
begin
    if UpperCase(request.Method) <> 'POST' then
    begin
        send_method_not_allowed(response, 'POST', request_id);
        exit;
    end;

    data := nc_json_request_object(request);
    try
        normalized_path := nc_normalize_api_path(data.Get('path', ''));
        require_path_access(context, normalized_path, true);
        created := f_upload_manager.start_upload(context.account_id,
            normalized_path, data.Get('size', Int64(-1)),
            data.Get('sha256', ''),
            data.Get('expected_current_hash', ''), status);
    finally
        data.Free;
    end;

    json := TJSONObject.Create;
    try
        json.Add('ok', true);
        json.Add('created', created);
        nc_add_upload_status(json, status);

        if created then
        begin
            send_json(response, 201, json.AsJSON);
        end
        else
        begin
            send_json(response, 200, json.AsJSON);
        end;
    finally
        json.Free;
    end;
end;

procedure Tnc_http_server.handle_upload_status(
    var request : TFPHTTPConnectionRequest;
    var response : TFPHTTPConnectionResponse; request_id : string;
    const context : Tnc_auth_context);
var
    json : TJSONObject;
    status : Tnc_upload_status;
begin
    if UpperCase(request.Method) <> 'GET' then
    begin
        send_method_not_allowed(response, 'GET', request_id);
        exit;
    end;

    f_upload_manager.get_status(context.account_id,
        request.QueryFields.Values['id'], status);
    require_path_access(context, status.relative_path, true);
    json := TJSONObject.Create;
    try
        json.Add('ok', true);
        nc_add_upload_status(json, status);
        send_json(response, 200, json.AsJSON);
    finally
        json.Free;
    end;
end;

procedure Tnc_http_server.handle_upload_chunk(
    var request : TFPHTTPConnectionRequest;
    var response : TFPHTTPConnectionResponse; request_id : string;
    const context : Tnc_auth_context);
var
    json : TJSONObject;
    status : Tnc_upload_status;
    upload_id : string;
begin
    if UpperCase(request.Method) <> 'PUT' then
    begin
        send_method_not_allowed(response, 'PUT', request_id);
        exit;
    end;

    upload_id := request.QueryFields.Values['id'];
    f_upload_manager.get_status(context.account_id, upload_id, status);
    require_path_access(context, status.relative_path, true);
    f_upload_manager.write_chunk(context.account_id, upload_id,
        nc_query_int64(request, 'offset', 0, status.size),
        RawByteString(request.Content), request.QueryFields.Values['hash'],
        status);
    json := TJSONObject.Create;
    try
        json.Add('ok', true);
        nc_add_upload_status(json, status);
        send_json(response, 200, json.AsJSON);
    finally
        json.Free;
    end;
end;

procedure Tnc_http_server.handle_upload_commit(
    var request : TFPHTTPConnectionRequest;
    var response : TFPHTTPConnectionResponse; request_id : string;
    const context : Tnc_auth_context);
var
    created : Boolean;
    json : TJSONObject;
    status : Tnc_upload_status;
    upload_id : string;
    written_size : Int64;
begin
    if UpperCase(request.Method) <> 'POST' then
    begin
        send_method_not_allowed(response, 'POST', request_id);
        exit;
    end;

    upload_id := request.QueryFields.Values['id'];
    f_upload_manager.get_status(context.account_id, upload_id, status);
    require_path_access(context, status.relative_path, true);
    written_size := f_upload_manager.commit_upload(context.account_id,
        upload_id, status, created);
    json := TJSONObject.Create;
    try
        json.Add('ok', true);
        json.Add('path', status.relative_path);
        json.Add('size', written_size);
        json.Add('sha256', status.content_hash);

        if created then
        begin
            send_json(response, 201, json.AsJSON);
        end
        else
        begin
            send_json(response, 200, json.AsJSON);
        end;
    finally
        json.Free;
    end;
end;

procedure Tnc_http_server.handle_upload_cancel(
    var request : TFPHTTPConnectionRequest;
    var response : TFPHTTPConnectionResponse; request_id : string;
    const context : Tnc_auth_context);
var
    json : TJSONObject;
    status : Tnc_upload_status;
    upload_id : string;
begin
    if UpperCase(request.Method) <> 'POST' then
    begin
        send_method_not_allowed(response, 'POST', request_id);
        exit;
    end;

    upload_id := request.QueryFields.Values['id'];
    f_upload_manager.get_status(context.account_id, upload_id, status);
    require_path_access(context, status.relative_path, true);
    f_upload_manager.cancel_upload(context.account_id, upload_id);
    json := TJSONObject.Create;
    try
        json.Add('ok', true);
        json.Add('upload_id', status.upload_id);
        send_json(response, 200, json.AsJSON);
    finally
        json.Free;
    end;
end;

procedure Tnc_http_server.handle_files_list(var request : TFPHTTPConnectionRequest;
    var response : TFPHTTPConnectionResponse; request_id : string;
    const context : Tnc_auth_context);
var
    entries : Tnc_file_entries;
    file_item : TJSONObject;
    files_json : TJSONArray;
    include_hash : Boolean;
    index : Integer;
    json : TJSONObject;
    limit : Integer;
    offset : Integer;
    read_roots : TStringList;
    read_roots_json : TJSONArray;
    total_count : Integer;
begin
    if (UpperCase(request.Method) <> 'GET') then
    begin
        send_method_not_allowed(response, 'GET', request_id);
        exit;
    end;

    offset := nc_query_integer(request, 'offset', 0, 0, MaxInt);
    limit := nc_query_integer(request, 'limit', 200, 1, 1000);
    include_hash := (request.QueryFields.Values['include_hash'] = '1') or
        SameText(request.QueryFields.Values['include_hash'], 'true');
    read_roots := TStringList.Create;
    read_roots_json := TJSONArray.Create;
    files_json := TJSONArray.Create;
    json := TJSONObject.Create;
    try
        nc_auth_read_roots(context, read_roots);
        entries := f_library.list_file_entries_filtered(offset, limit,
            f_config.max_list_entries, include_hash, read_roots, total_count);

        for index := 0 to read_roots.Count - 1 do
        begin
            read_roots_json.Add(read_roots[index]);
        end;

        for index := 0 to Length(entries) - 1 do
        begin
            file_item := TJSONObject.Create;
            file_item.Add('path', entries[index].relative_path);
            file_item.Add('size', entries[index].size);
            file_item.Add('modified_unix', entries[index].modified_unix);

            if include_hash then
            begin
                file_item.Add('sha256', entries[index].sha256);
            end;

            files_json.Add(file_item);
        end;

        json.Add('ok', true);
        json.Add('offset', offset);
        json.Add('limit', limit);
        json.Add('total', total_count);
        json.Add('sync_scope_version', 1);
        json.Add('read_roots', read_roots_json);
        read_roots_json := nil;
        json.Add('files', files_json);
        files_json := nil;
        send_json(response, 200, json.AsJSON);
    finally
        read_roots_json.Free;
        files_json.Free;
        json.Free;
        read_roots.Free;
    end;
end;

procedure Tnc_http_server.handle_directories_list(
    var request : TFPHTTPConnectionRequest;
    var response : TFPHTTPConnectionResponse; request_id : string;
    const context : Tnc_auth_context);
var
    directories : Tnc_directory_entries;
    directories_json : TJSONArray;
    directory_item : TJSONObject;
    index : Integer;
    json : TJSONObject;
    limit : Integer;
    offset : Integer;
    read_roots : TStringList;
    total_count : Integer;
begin
    if UpperCase(request.Method) <> 'GET' then
    begin
        send_method_not_allowed(response, 'GET', request_id);
        exit;
    end;

    offset := nc_query_integer(request, 'offset', 0, 0, MaxInt);
    limit := nc_query_integer(request, 'limit', 200, 1, 1000);
    read_roots := TStringList.Create;
    try
        nc_auth_read_roots(context, read_roots);
        directories := f_library.list_directory_entries_filtered(offset,
            limit, f_config.max_list_entries, read_roots, total_count);
    finally
        read_roots.Free;
    end;

    directories_json := TJSONArray.Create;
    json := TJSONObject.Create;
    try
        for index := 0 to Length(directories) - 1 do
        begin
            directory_item := TJSONObject.Create;
            directory_item.Add('path',
                directories[index].relative_path);
            directories_json.Add(directory_item);
        end;

        json.Add('ok', true);
        json.Add('offset', offset);
        json.Add('limit', limit);
        json.Add('total', total_count);
        json.Add('directories', directories_json);
        directories_json := nil;
        send_json(response, 200, json.AsJSON);
    finally
        directories_json.Free;
        json.Free;
    end;
end;

procedure Tnc_http_server.handle_directory_entries(
    var request : TFPHTTPConnectionRequest;
    var response : TFPHTTPConnectionResponse; request_id : string;
    const context : Tnc_auth_context);
var
    all_entries : Tnc_library_entries;
    current_directory : string;
    entries : Tnc_library_entries;
    entries_json : TJSONArray;
    entry_item : TJSONObject;
    index : Integer;
    json : TJSONObject;
begin
    if UpperCase(request.Method) <> 'GET' then
    begin
        send_method_not_allowed(response, 'GET', request_id);
        exit;
    end;

    current_directory := normalized_directory_path(request, 'path');

    if (current_directory <> '') and
        (not nc_auth_path_visible(context, current_directory)) then
    begin
        nc_raise_error(nc_error_forbidden,
            'Your account does not have access to this directory.', 403);
    end;

    all_entries := f_library.list_directory(current_directory,
        f_config.max_list_entries);
    entries := nc_visible_library_entries(all_entries, context);
    entries_json := TJSONArray.Create;
    json := TJSONObject.Create;
    try
        for index := 0 to Length(entries) - 1 do
        begin
            entry_item := TJSONObject.Create;
            entry_item.Add('path', entries[index].relative_path);
            entry_item.Add('name', entries[index].name);

            if entries[index].is_directory then
            begin
                entry_item.Add('type', 'directory');
            end
            else
            begin
                entry_item.Add('type', 'file');
            end;

            entry_item.Add('size', entries[index].size);
            entry_item.Add('modified_unix', entries[index].modified_unix);
            entries_json.Add(entry_item);
        end;

        json.Add('ok', true);
        json.Add('path', current_directory);
        json.Add('total', Length(entries));
        json.Add('entries', entries_json);
        entries_json := nil;
        send_json(response, 200, json.AsJSON);
    finally
        entries_json.Free;
        json.Free;
    end;
end;

procedure Tnc_http_server.handle_directory_create(
    var request : TFPHTTPConnectionRequest;
    var response : TFPHTTPConnectionResponse; request_id : string;
    const context : Tnc_auth_context);
var
    created : Boolean;
    json : TJSONObject;
    normalized_path : string;
begin
    if UpperCase(request.Method) <> 'POST' then
    begin
        send_method_not_allowed(response, 'POST', request_id);
        exit;
    end;

    normalized_path := normalized_request_path(request, 'path');
    require_path_access(context, normalized_path, true);
    created := f_library.ensure_live_directory(normalized_path);
    json := TJSONObject.Create;
    try
        json.Add('ok', true);
        json.Add('path', normalized_path);
        json.Add('created', created);

        if created then
        begin
            send_json(response, 201, json.AsJSON);
        end
        else
        begin
            send_json(response, 200, json.AsJSON);
        end;
    finally
        json.Free;
    end;
end;

procedure Tnc_http_server.handle_file_content(var request : TFPHTTPConnectionRequest;
    var response : TFPHTTPConnectionResponse; request_id : string;
    const context : Tnc_auth_context);
var
    content_hash : string;
    content_size : Int64;
    current_hash : string;
    existed : Boolean;
    json : TJSONObject;
    method : string;
    normalized_path : string;
    raw_if_match : string;
    raw_if_none_match : string;
    range_length : Int64;
    range_requested : Boolean;
    range_start : Int64;
    range_stream : Tnc_range_stream;
    stream : TFileStream;
    trash_id : string;
    written_size : Int64;
begin
    method := UpperCase(request.Method);
    normalized_path := normalized_request_path(request, 'path');

    if (method = 'GET') then
    begin
        require_path_access(context, normalized_path, false);
        stream := f_library.open_live_file(normalized_path);
        range_stream := nil;
        try
            content_hash := nc_sha256_stream(stream);
            content_size := stream.Size;
            stream.Position := 0;
            raw_if_match := Trim(request.GetFieldByName('If-Match'));
            raw_if_none_match := Trim(request.GetFieldByName('If-None-Match'));

            if raw_if_match <> '' then
            begin
                current_hash := LowerCase(nc_strip_etag(raw_if_match));

                if not nc_is_sha256_hex(current_hash) then
                begin
                    nc_raise_error(nc_error_bad_request,
                        'If-Match must contain a hexadecimal SHA-256 value.',
                        400);
                end;

                if current_hash <> content_hash then
                begin
                    nc_raise_error(nc_error_conflict,
                        'The requested file version has changed.', 412);
                end;
            end;

            if (raw_if_none_match <> '') and
                ((raw_if_none_match = '*') or
                (LowerCase(nc_strip_etag(raw_if_none_match)) = content_hash)) then
            begin
                response.Code := 304;
                response.ETag := '"' + content_hash + '"';
                exit;
            end;

            if (raw_if_none_match <> '') and
                (not nc_is_sha256_hex(nc_strip_etag(raw_if_none_match))) then
            begin
                nc_raise_error(nc_error_bad_request,
                    'If-None-Match must contain a hexadecimal SHA-256 value or *.', 400);
            end;

            range_requested := nc_parse_byte_range(
                request.GetFieldByName('Range'), content_size,
                range_start, range_length);
            response.ContentType := 'application/octet-stream';
            response.ETag := '"' + content_hash + '"';
            response.CustomHeaders.Values['Accept-Ranges'] := 'bytes';

            if range_requested then
            begin
                response.Code := 206;
                response.CustomHeaders.Values['Content-Range'] :=
                    'bytes ' + IntToStr(range_start) + '-' +
                    IntToStr(range_start + range_length - 1) + '/' +
                    IntToStr(content_size);
                range_stream := Tnc_range_stream.create(stream,
                    range_start, range_length);
                stream := nil;
                response.ContentStream := range_stream;
                range_stream := nil;
            end
            else
            begin
                response.Code := 200;
                response.ContentStream := stream;
                stream := nil;
            end;

            response.FreeContentStream := true;
        finally
            range_stream.Free;
            stream.Free;
        end;

        exit;
    end;

    if (method = 'PUT') then
    begin
        require_path_access(context, normalized_path, true);

        if Length(request.Content) > f_config.max_upload_bytes then
        begin
            nc_raise_error(nc_error_payload_too_large,
                'Request body exceeds the configured upload limit.', 413);
        end;

        existed := f_library.file_exists(normalized_path);
        raw_if_match := Trim(request.GetFieldByName('If-Match'));
        raw_if_none_match := Trim(request.GetFieldByName('If-None-Match'));

        if (raw_if_match <> '') and (raw_if_none_match <> '') then
        begin
            nc_raise_error(nc_error_bad_request,
                'If-Match and If-None-Match cannot be combined for an upload.', 400);
        end;

        current_hash := '';

        if (raw_if_match <> '') then
        begin
            current_hash := LowerCase(nc_strip_etag(raw_if_match));

            if (current_hash = '') then
            begin
                nc_raise_error(nc_error_bad_request,
                    'If-Match must not be empty.', 400);
            end;
        end
        else if (raw_if_none_match = '*') then
        begin
            current_hash := '!absent';
        end
        else if (raw_if_none_match <> '') then
        begin
            nc_raise_error(nc_error_bad_request,
                'Upload If-None-Match only supports *.', 400);
        end;

        written_size := f_library.write_live_file_checked(normalized_path,
            RawByteString(request.Content), LowerCase(Trim(request.QueryFields.Values['hash'])),
            LowerCase(current_hash));
        content_hash := f_library.file_hash(normalized_path);
        json := TJSONObject.Create;
        try
            json.Add('ok', true);
            json.Add('path', normalized_path);
            json.Add('size', written_size);
            json.Add('sha256', content_hash);

            if existed then
            begin
                send_json(response, 200, json.AsJSON);
            end
            else
            begin
                send_json(response, 201, json.AsJSON);
            end;
        finally
            json.Free;
        end;

        response.ETag := '"' + content_hash + '"';
        exit;
    end;

    if (method = 'DELETE') then
    begin
        require_path_access(context, normalized_path, true);
        trash_id := f_library.delete_live_file_to_trash(normalized_path);
        json := TJSONObject.Create;
        try
            json.Add('ok', true);
            json.Add('path', normalized_path);
            json.Add('trash_id', trash_id);
            send_json(response, 200, json.AsJSON);
        finally
            json.Free;
        end;

        exit;
    end;

    send_method_not_allowed(response, 'GET, PUT, DELETE', request_id);
end;

procedure Tnc_http_server.handle_file_metadata(
    var request : TFPHTTPConnectionRequest;
    var response : TFPHTTPConnectionResponse; request_id : string;
    const context : Tnc_auth_context);
var
    content_hash : string;
    json : TJSONObject;
    normalized_path : string;
    size : Int64;
    stream : TFileStream;
begin
    if UpperCase(request.Method) <> 'GET' then
    begin
        send_method_not_allowed(response, 'GET', request_id);
        exit;
    end;

    normalized_path := normalized_request_path(request, 'path');
    require_path_access(context, normalized_path, false);
    stream := f_library.open_live_file(normalized_path);
    try
        size := stream.Size;
        content_hash := nc_sha256_stream(stream);
    finally
        stream.Free;
    end;

    json := TJSONObject.Create;
    try
        json.Add('ok', true);
        json.Add('path', normalized_path);
        json.Add('size', size);
        json.Add('sha256', content_hash);
        send_json(response, 200, json.AsJSON);
    finally
        json.Free;
    end;
end;

procedure Tnc_http_server.handle_file_move(var request : TFPHTTPConnectionRequest;
    var response : TFPHTTPConnectionResponse; request_id : string;
    const context : Tnc_auth_context);
var
    json : TJSONObject;
    source_path : string;
    target_path : string;
begin
    if (UpperCase(request.Method) <> 'POST') then
    begin
        send_method_not_allowed(response, 'POST', request_id);
        exit;
    end;

    source_path := normalized_request_path(request, 'source_path', true);
    target_path := normalized_request_path(request, 'target_path', true);
    require_path_access(context, source_path, true);
    require_path_access(context, target_path, true);
    f_library.move_live_file(source_path, target_path);
    json := TJSONObject.Create;
    try
        json.Add('ok', true);
        json.Add('source_path', source_path);
        json.Add('target_path', target_path);
        json.Add('sha256', f_library.file_hash(target_path));
        send_json(response, 200, json.AsJSON);
    finally
        json.Free;
    end;
end;

procedure Tnc_http_server.handle_file_versions(var request : TFPHTTPConnectionRequest;
    var response : TFPHTTPConnectionResponse; request_id : string;
    const context : Tnc_auth_context);
var
    index : Integer;
    json : TJSONObject;
    normalized_path : string;
    versions : TStringList;
    versions_json : TJSONArray;
begin
    if (UpperCase(request.Method) <> 'GET') then
    begin
        send_method_not_allowed(response, 'GET', request_id);
        exit;
    end;

    normalized_path := normalized_request_path(request, 'path');
    require_path_access(context, normalized_path, false);
    versions := f_library.list_versions(normalized_path);
    versions_json := TJSONArray.Create;
    json := TJSONObject.Create;
    try
        for index := 0 to versions.Count - 1 do
        begin
            versions_json.Add(versions[index]);
        end;

        json.Add('ok', true);
        json.Add('path', normalized_path);
        json.Add('versions', versions_json);
        versions_json := nil;
        send_json(response, 200, json.AsJSON);
    finally
        versions_json.Free;
        json.Free;
        versions.Free;
    end;
end;

procedure Tnc_http_server.handle_file_version_restore(
    var request : TFPHTTPConnectionRequest; var response : TFPHTTPConnectionResponse;
    request_id : string; const context : Tnc_auth_context);
var
    json : TJSONObject;
    normalized_path : string;
    version_id : string;
begin
    if (UpperCase(request.Method) <> 'POST') then
    begin
        send_method_not_allowed(response, 'POST', request_id);
        exit;
    end;

    normalized_path := normalized_request_path(request, 'path', true);
    require_path_access(context, normalized_path, true);
    version_id := request.ContentFields.Values['version_id'];

    if (version_id = '') then
    begin
        version_id := request.QueryFields.Values['version_id'];
    end;

    f_library.restore_version(normalized_path, version_id);
    json := TJSONObject.Create;
    try
        json.Add('ok', true);
        json.Add('path', normalized_path);
        json.Add('version_id', version_id);
        json.Add('sha256', f_library.file_hash(normalized_path));
        send_json(response, 200, json.AsJSON);
    finally
        json.Free;
    end;
end;

procedure Tnc_http_server.handle_web_login(
    var request : TFPHTTPConnectionRequest;
    var response : TFPHTTPConnectionResponse);
var
    context : Tnc_auth_context;
    lang : string;
    login_status : Tnc_login_status;
    password : string;
    session_token : string;
    username : string;
begin
    lang := nc_web_lang(request, f_config);

    if UpperCase(request.Method) = 'GET' then
    begin
        send_html(response, 200, nc_render_login_page(lang,
            f_login_csrf_token, ''));
        exit;
    end;

    if UpperCase(request.Method) <> 'POST' then
    begin
        response.CustomHeaders.Values['Allow'] := 'GET, POST';
        send_web_error(response, 405, 'Method not allowed.', lang);
        exit;
    end;

    if not nc_constant_time_equal(
        request.ContentFields.Values['csrf_token'], f_login_csrf_token) then
    begin
        nc_raise_error(nc_error_forbidden, 'CSRF validation failed.', 403);
    end;

    username := request.ContentFields.Values['username'];
    password := request.ContentFields.Values['password'];
    try
        login_status := f_auth.login(username, password,
            request.RemoteAddress, session_token, context);
    finally
        password := '';
    end;

    if login_status = nc_login_rate_limited then
    begin
        response.CustomHeaders.Values['Retry-After'] := '300';
        send_html(response, 429, nc_render_login_page(lang,
            f_login_csrf_token, nc_web_text(lang,
            'Too many failed sign-in attempts. Try again in five minutes.',
            '&#30331;&#24405;&#22833;&#36133;&#27425;&#25968;&#36807;&#22810;&#65292;&#35831;&#20116;&#20998;&#38047;&#21518;&#20877;&#35797;&#12290;')));
        exit;
    end;

    if login_status <> nc_login_success then
    begin
        send_html(response, 401, nc_render_login_page(lang,
            f_login_csrf_token, nc_web_text(lang,
            'Invalid username or password.',
            '&#29992;&#25143;&#21517;&#25110;&#23494;&#30721;&#38169;&#35823;&#12290;')));
        exit;
    end;

    set_session_cookie(response, session_token);
    redirect_see_other(response, nc_web_files_location(lang,
        default_web_directory(context)));
end;

procedure Tnc_http_server.handle_web_logout(
    var request : TFPHTTPConnectionRequest;
    var response : TFPHTTPConnectionResponse;
    const context : Tnc_auth_context);
var
    lang : string;
begin
    lang := nc_web_lang(request, f_config);

    if UpperCase(request.Method) <> 'POST' then
    begin
        response.CustomHeaders.Values['Allow'] := 'POST';
        send_web_error(response, 405, 'Method not allowed.', lang);
        exit;
    end;

    require_csrf(request, context);
    f_auth.logout(request_session_token(request));
    clear_session_cookie(response);
    redirect_see_other(response, '/web/login?lang=' + HTTPEncode(lang));
end;

procedure Tnc_http_server.handle_web_files(var request : TFPHTTPConnectionRequest;
    var response : TFPHTTPConnectionResponse;
    const context : Tnc_auth_context);
var
    all_entries : Tnc_library_entries;
    current_directory : string;
    entries : Tnc_library_entries;
    lang : string;
begin
    if (UpperCase(request.Method) <> 'GET') then
    begin
        response.CustomHeaders.Values['Allow'] := 'GET';
        send_web_error(response, 405, 'Method not allowed.', nc_web_lang(request, f_config));
        exit;
    end;

    lang := nc_web_lang(request, f_config);
    current_directory := normalized_directory_path(request, 'dir');

    if (current_directory <> '') and
        (not nc_auth_path_visible(context, current_directory)) then
    begin
        nc_raise_error(nc_error_forbidden,
            'Your account does not have access to this directory.', 403);
    end;

    all_entries := f_library.list_directory(current_directory,
        f_config.max_list_entries);
    entries := nc_visible_library_entries(all_entries, context);
    send_html(response, 200, nc_render_files_page(lang,
        current_directory, entries, context));
end;

procedure Tnc_http_server.handle_web_file_download(
    var request : TFPHTTPConnectionRequest;
    var response : TFPHTTPConnectionResponse;
    const context : Tnc_auth_context);
var
    normalized_path : string;
    stream : TFileStream;
begin
    if UpperCase(request.Method) <> 'GET' then
    begin
        response.CustomHeaders.Values['Allow'] := 'GET';
        send_web_error(response, 405, 'Method not allowed.',
            nc_web_lang(request, f_config));
        exit;
    end;

    normalized_path := normalized_request_path(request, 'path');
    require_path_access(context, normalized_path, false);
    stream := f_library.open_live_file(normalized_path);
    response.Code := 200;
    response.ContentType := 'application/octet-stream';
    response.CustomHeaders.Values['Content-Disposition'] :=
        'attachment; filename="download"; filename*=UTF-8' + #39 + #39 +
        nc_web_download_name(normalized_path);
    response.ContentStream := stream;
    response.FreeContentStream := true;
end;

procedure Tnc_http_server.handle_web_file_upload(
    var request : TFPHTTPConnectionRequest;
    var response : TFPHTTPConnectionResponse;
    const context : Tnc_auth_context);
var
    directory_path : string;
    expected_current_hash : string;
    file_name : string;
    lang : string;
    raw_file_name : string;
    target_path : string;
    uploaded_file : TUploadedFile;
begin
    lang := nc_web_lang(request, f_config);

    if UpperCase(request.Method) <> 'POST' then
    begin
        response.CustomHeaders.Values['Allow'] := 'POST';
        send_web_error(response, 405, 'Method not allowed.', lang);
        exit;
    end;

    require_csrf(request, context);
    directory_path := normalized_directory_path(request, 'directory', true);

    if not f_library.directory_exists(directory_path) then
    begin
        nc_raise_error(nc_error_not_found, 'Directory not found.', 404);
    end;

    uploaded_file := request.Files.FindFile('upload_file');
    raw_file_name := request.ContentFields.Values['upload_file'];

    if Assigned(uploaded_file) then
    begin
        raw_file_name := uploaded_file.FileName;

        if (uploaded_file.Size < 0) or
            (uploaded_file.Size > f_config.max_upload_bytes) then
        begin
            nc_raise_error(nc_error_payload_too_large,
                'Uploaded file exceeds the configured limit.', 413);
        end;
    end;

    file_name := nc_web_entry_name(raw_file_name, true);
    target_path := nc_web_child_path(directory_path, file_name);
    require_path_access(context, target_path, true);

    if f_library.directory_exists(target_path) then
    begin
        nc_raise_error(nc_error_conflict,
            'A directory already exists with this name.', 409);
    end;

    if f_library.file_exists(target_path) and
        (request.ContentFields.Values['overwrite'] <> '1') then
    begin
        nc_raise_error(nc_error_conflict,
            'The file already exists. Select replace to upload a new version.',
            409);
    end;

    if request.ContentFields.Values['overwrite'] = '1' then
    begin
        expected_current_hash := '';
    end
    else
    begin
        expected_current_hash := '!absent';
    end;

    if Assigned(uploaded_file) then
    begin
        f_library.write_live_stream(target_path, uploaded_file.Stream, '',
            expected_current_hash);
    end
    else
    begin
        f_library.write_live_file_checked(target_path, '', '',
            expected_current_hash);
    end;

    f_logger.info('Web upload by ' + context.username + ': ' + target_path);
    redirect_see_other(response, nc_web_files_location(lang,
        directory_path));
end;

procedure Tnc_http_server.handle_web_create_directory(
    var request : TFPHTTPConnectionRequest;
    var response : TFPHTTPConnectionResponse;
    const context : Tnc_auth_context);
var
    directory_path : string;
    entry_name : string;
    lang : string;
    target_path : string;
begin
    lang := nc_web_lang(request, f_config);

    if UpperCase(request.Method) <> 'POST' then
    begin
        response.CustomHeaders.Values['Allow'] := 'POST';
        send_web_error(response, 405, 'Method not allowed.', lang);
        exit;
    end;

    require_csrf(request, context);
    directory_path := normalized_directory_path(request, 'directory', true);

    if not f_library.directory_exists(directory_path) then
    begin
        nc_raise_error(nc_error_not_found, 'Directory not found.', 404);
    end;

    entry_name := nc_web_entry_name(
        request.ContentFields.Values['name'], false);
    target_path := nc_web_child_path(directory_path, entry_name);
    require_path_access(context, target_path, true);
    f_library.create_live_directory(target_path);
    f_logger.info('Directory created by ' + context.username + ': ' +
        target_path);
    redirect_see_other(response, nc_web_files_location(lang,
        directory_path));
end;

procedure Tnc_http_server.handle_web_delete_entry(
    var request : TFPHTTPConnectionRequest;
    var response : TFPHTTPConnectionResponse;
    const context : Tnc_auth_context);
var
    directory_path : string;
    entry_kind : string;
    lang : string;
    normalized_path : string;
begin
    lang := nc_web_lang(request, f_config);

    if UpperCase(request.Method) <> 'POST' then
    begin
        response.CustomHeaders.Values['Allow'] := 'POST';
        send_web_error(response, 405, 'Method not allowed.', lang);
        exit;
    end;

    require_csrf(request, context);
    normalized_path := normalized_request_path(request, 'path', true);
    directory_path := normalized_directory_path(request, 'directory', true);
    require_path_access(context, normalized_path, true);
    entry_kind := request.ContentFields.Values['kind'];

    if entry_kind = 'file' then
    begin
        f_library.delete_live_file_to_trash(normalized_path);
    end
    else if entry_kind = 'directory' then
    begin
        f_library.delete_live_directory(normalized_path);
    end
    else
    begin
        nc_raise_error(nc_error_bad_request,
            'Entry type must be file or directory.', 400);
    end;

    f_logger.info('Web delete by ' + context.username + ': ' +
        normalized_path);
    redirect_see_other(response, nc_web_files_location(lang,
        directory_path));
end;

procedure Tnc_http_server.handle_web_file_history(
    var request : TFPHTTPConnectionRequest;
    var response : TFPHTTPConnectionResponse;
    const context : Tnc_auth_context);
var
    lang : string;
    normalized_path : string;
    versions : TStringList;
begin
    if (UpperCase(request.Method) <> 'GET') then
    begin
        response.CustomHeaders.Values['Allow'] := 'GET';
        send_web_error(response, 405, 'Method not allowed.', nc_web_lang(request, f_config));
        exit;
    end;

    lang := nc_web_lang(request, f_config);
    normalized_path := normalized_request_path(request, 'path');
    require_path_access(context, normalized_path, false);
    versions := f_library.list_versions(normalized_path);
    try
        send_html(response, 200, nc_render_history_page(lang, normalized_path,
            versions, context));
    finally
        versions.Free;
    end;
end;

procedure Tnc_http_server.handle_web_restore_version(
    var request : TFPHTTPConnectionRequest;
    var response : TFPHTTPConnectionResponse;
    const context : Tnc_auth_context);
var
    lang : string;
    normalized_path : string;
    version_id : string;
begin
    lang := nc_web_lang(request, f_config);

    if (UpperCase(request.Method) <> 'POST') then
    begin
        response.CustomHeaders.Values['Allow'] := 'POST';
        send_web_error(response, 405, 'Method not allowed.', lang);
        exit;
    end;

    require_csrf(request, context);
    normalized_path := normalized_request_path(request, 'path', true);
    require_path_access(context, normalized_path, true);
    version_id := request.ContentFields.Values['version_id'];
    f_library.restore_version(normalized_path, version_id);
    redirect_see_other(response, '/web/files/history?lang=' +
        HTTPEncode(lang) + '&path=' + HTTPEncode(normalized_path));
end;

procedure Tnc_http_server.handle_web_users(
    var request : TFPHTTPConnectionRequest;
    var response : TFPHTTPConnectionResponse;
    const context : Tnc_auth_context);
var
    lang : string;
    users : Tnc_auth_user_infos;
begin
    if not context.administrator then
    begin
        nc_raise_error(nc_error_forbidden,
            'Administrator access is required.', 403);
    end;

    if UpperCase(request.Method) <> 'GET' then
    begin
        response.CustomHeaders.Values['Allow'] := 'GET';
        send_web_error(response, 405, 'Method not allowed.',
            nc_web_lang(request, f_config));
        exit;
    end;

    lang := nc_web_lang(request, f_config);
    users := f_auth.list_users;
    send_html(response, 200, nc_render_users_page(lang, users, context,
        f_config.admin_username));
end;

procedure Tnc_http_server.handle_web_user_create(
    var request : TFPHTTPConnectionRequest;
    var response : TFPHTTPConnectionResponse;
    const context : Tnc_auth_context);
var
    grants : Tnc_auth_grants;
    lang : string;
begin
    if not context.administrator then
    begin
        nc_raise_error(nc_error_forbidden,
            'Administrator access is required.', 403);
    end;

    lang := nc_web_lang(request, f_config);

    if UpperCase(request.Method) <> 'POST' then
    begin
        response.CustomHeaders.Values['Allow'] := 'POST';
        send_web_error(response, 405, 'Method not allowed.', lang);
        exit;
    end;

    require_csrf(request, context);
    grants := request_grants(request);
    f_auth.create_user(request.ContentFields.Values['username'],
        request.ContentFields.Values['password'],
        request.ContentFields.Values['administrator'] = '1',
        request.ContentFields.Values['enabled'] = '1', grants);
    f_logger.info('User created by ' + context.username + ': ' +
        request.ContentFields.Values['username']);
    redirect_see_other(response, '/web/admin/users?lang=' + HTTPEncode(lang));
end;

procedure Tnc_http_server.handle_web_user_edit(
    var request : TFPHTTPConnectionRequest;
    var response : TFPHTTPConnectionResponse;
    const context : Tnc_auth_context);
var
    lang : string;
    user_info : Tnc_auth_user_info;
begin
    if not context.administrator then
    begin
        nc_raise_error(nc_error_forbidden,
            'Administrator access is required.', 403);
    end;

    lang := nc_web_lang(request, f_config);

    if UpperCase(request.Method) <> 'GET' then
    begin
        response.CustomHeaders.Values['Allow'] := 'GET';
        send_web_error(response, 405, 'Method not allowed.', lang);
        exit;
    end;

    if not f_auth.get_user(request.QueryFields.Values['username'], user_info) then
    begin
        nc_raise_error(nc_error_not_found, 'User not found.', 404);
    end;

    require_config_admin_mutable(user_info.username);

    send_html(response, 200, nc_render_user_edit_page(lang, user_info,
        context));
end;

procedure Tnc_http_server.handle_web_user_update(
    var request : TFPHTTPConnectionRequest;
    var response : TFPHTTPConnectionResponse;
    const context : Tnc_auth_context);
var
    grants : Tnc_auth_grants;
    lang : string;
    username : string;
begin
    if not context.administrator then
    begin
        nc_raise_error(nc_error_forbidden,
            'Administrator access is required.', 403);
    end;

    lang := nc_web_lang(request, f_config);

    if UpperCase(request.Method) <> 'POST' then
    begin
        response.CustomHeaders.Values['Allow'] := 'POST';
        send_web_error(response, 405, 'Method not allowed.', lang);
        exit;
    end;

    require_csrf(request, context);
    username := request.ContentFields.Values['username'];
    require_config_admin_mutable(username);
    grants := request_grants(request);
    f_auth.update_user(username, request.ContentFields.Values['password'],
        request.ContentFields.Values['administrator'] = '1',
        request.ContentFields.Values['enabled'] = '1', grants);
    f_logger.info('User updated by ' + context.username + ': ' + username);
    redirect_see_other(response, '/web/admin/users?lang=' + HTTPEncode(lang));
end;

procedure Tnc_http_server.handle_web_user_delete(
    var request : TFPHTTPConnectionRequest;
    var response : TFPHTTPConnectionResponse;
    const context : Tnc_auth_context);
var
    lang : string;
    username : string;
begin
    if not context.administrator then
    begin
        nc_raise_error(nc_error_forbidden,
            'Administrator access is required.', 403);
    end;

    lang := nc_web_lang(request, f_config);

    if UpperCase(request.Method) <> 'POST' then
    begin
        response.CustomHeaders.Values['Allow'] := 'POST';
        send_web_error(response, 405, 'Method not allowed.', lang);
        exit;
    end;

    require_csrf(request, context);
    username := request.ContentFields.Values['username'];
    require_config_admin_mutable(username);

    if SameText(username, context.username) then
    begin
        nc_raise_error(nc_error_conflict,
            'You cannot delete your current account.', 409);
    end;

    f_auth.delete_user(username);
    f_logger.info('User deleted by ' + context.username + ': ' + username);
    redirect_see_other(response, '/web/admin/users?lang=' + HTTPEncode(lang));
end;

procedure Tnc_http_server.handle_not_found(var response : TFPHTTPConnectionResponse;
    request_id : string);
begin
    send_error(response, 404, nc_error_not_found, 'Endpoint not found.', request_id);
end;

procedure Tnc_http_server.HandleRequest(var request : TFPHTTPConnectionRequest;
    var response : TFPHTTPConnectionResponse);
var
    context : Tnc_auth_context;
    err_message : string;
    lang : string;
    path : string;
    request_id : string;
begin
    request_id := nc_make_unique_id;
    response.CustomHeaders.Values['X-Request-ID'] := request_id;
    apply_security_headers(response);
    path := request_path(request.Url);

    try
        f_logger.info(request_id + ' ' + request.Method + ' ' + path);

        if (Trim(request.GetFieldByName('Transfer-Encoding')) <> '') then
        begin
            send_error(response, 400, nc_error_bad_request,
                'Transfer-Encoding requests are not supported.', request_id);
            exit;
        end;

        if (path = '/api/v1/health') then
        begin
            handle_health(request, response, request_id);
            exit;
        end;

        if path = '/api/v1/auth/login' then
        begin
            handle_api_login(request, response, request_id);
            exit;
        end;

        if path = '/api/v1/auth/device/refresh' then
        begin
            handle_device_refresh(request, response, request_id);
            exit;
        end;

        if path = '/api/v1/auth/device/revoke' then
        begin
            handle_device_revoke(request, response, request_id);
            exit;
        end;

        if (Copy(path, 1, 8) = '/api/v1/') then
        begin
            if not require_api_auth(request, response, request_id,
                context) then
            begin
                exit;
            end;

            if (path = '/api/v1/session') then
            begin
                handle_session(request, response, request_id, context);
            end
            else if (path = '/api/v1/auth/logout') then
            begin
                handle_api_logout(request, response, request_id);
            end
            else if (path = '/api/v1/auth/device') then
            begin
                handle_device_issue(request, response, request_id, context);
            end
            else if (path = '/api/v1/path/validate') then
            begin
                handle_path_validate(request, response, request_id);
            end
            else if (path = '/api/v1/changes') then
            begin
                handle_changes(request, response, request_id, context);
            end
            else if (path = '/api/v1/uploads/start') then
            begin
                handle_upload_start(request, response, request_id,
                    context);
            end
            else if (path = '/api/v1/uploads/status') then
            begin
                handle_upload_status(request, response, request_id,
                    context);
            end
            else if (path = '/api/v1/uploads/chunk') then
            begin
                handle_upload_chunk(request, response, request_id,
                    context);
            end
            else if (path = '/api/v1/uploads/commit') then
            begin
                handle_upload_commit(request, response, request_id,
                    context);
            end
            else if (path = '/api/v1/uploads/cancel') then
            begin
                handle_upload_cancel(request, response, request_id,
                    context);
            end
            else if (path = '/api/v1/files/list') then
            begin
                handle_files_list(request, response, request_id, context);
            end
            else if (path = '/api/v1/directories/list') then
            begin
                handle_directories_list(request, response, request_id,
                    context);
            end
            else if (path = '/api/v1/directories/entries') then
            begin
                handle_directory_entries(request, response, request_id,
                    context);
            end
            else if (path = '/api/v1/directories/create') then
            begin
                handle_directory_create(request, response, request_id,
                    context);
            end
            else if (path = '/api/v1/files/content') then
            begin
                handle_file_content(request, response, request_id, context);
            end
            else if (path = '/api/v1/files/metadata') then
            begin
                handle_file_metadata(request, response, request_id, context);
            end
            else if (path = '/api/v1/files/move') then
            begin
                handle_file_move(request, response, request_id, context);
            end
            else if (path = '/api/v1/files/versions') then
            begin
                handle_file_versions(request, response, request_id, context);
            end
            else if (path = '/api/v1/files/versions/restore') then
            begin
                handle_file_version_restore(request, response, request_id,
                    context);
            end
            else
            begin
                handle_not_found(response, request_id);
            end;

            exit;
        end;

        if (path = '/') or (Copy(path, 1, 4) = '/web') then
        begin
            if path = '/web/lazync.js' then
            begin
                handle_web_script(request, response, request_id);
                exit;
            end;

            if path = '/web/login' then
            begin
                handle_web_login(request, response);
                exit;
            end;

            if not require_web_auth(request, response, context) then
            begin
                exit;
            end;

            if (path = '/') then
            begin
                redirect_see_other(response, '/web/files?lang=' +
                    HTTPEncode(nc_web_lang(request, f_config)));
            end
            else if (path = '/web/logout') then
            begin
                handle_web_logout(request, response, context);
            end
            else if (path = '/web/files') then
            begin
                handle_web_files(request, response, context);
            end
            else if (path = '/web/files/download') then
            begin
                handle_web_file_download(request, response, context);
            end
            else if (path = '/web/files/upload') then
            begin
                handle_web_file_upload(request, response, context);
            end
            else if (path = '/web/files/create-directory') then
            begin
                handle_web_create_directory(request, response, context);
            end
            else if (path = '/web/files/delete') then
            begin
                handle_web_delete_entry(request, response, context);
            end
            else if (path = '/web/files/history') then
            begin
                handle_web_file_history(request, response, context);
            end
            else if (path = '/web/files/restore-version') then
            begin
                handle_web_restore_version(request, response, context);
            end
            else if (path = '/web/admin/users') then
            begin
                handle_web_users(request, response, context);
            end
            else if (path = '/web/admin/users/create') then
            begin
                handle_web_user_create(request, response, context);
            end
            else if (path = '/web/admin/users/edit') then
            begin
                handle_web_user_edit(request, response, context);
            end
            else if (path = '/web/admin/users/update') then
            begin
                handle_web_user_update(request, response, context);
            end
            else if (path = '/web/admin/users/delete') then
            begin
                handle_web_user_delete(request, response, context);
            end
            else
            begin
                send_web_error(response, 404, 'Page not found.', nc_web_lang(request, f_config));
            end;

            exit;
        end;

        handle_not_found(response, request_id);
    except
        on err : Tnc_error do
        begin
            f_logger.error(request_id + ' [' + err.code + '] ' + err.Message);

            if (err.http_status >= 500) then
            begin
                err_message := 'Internal server error.';
            end
            else
            begin
                err_message := err.Message;
            end;

            if (Copy(path, 1, 4) = '/web') or (path = '/') then
            begin
                lang := nc_web_lang(request, f_config);
                send_web_error(response, err.http_status, err_message, lang);
            end
            else
            begin
                send_error(response, err.http_status, err.code, err_message, request_id);
            end;
        end;

        on err : Exception do
        begin
            f_logger.error(request_id + ' [unhandled] ' + err.ClassName + ': ' + err.Message);

            if (Copy(path, 1, 4) = '/web') or (path = '/') then
            begin
                lang := nc_web_lang(request, f_config);
                send_web_error(response, 500, 'Internal server error.', lang);
            end
            else
            begin
                send_error(response, 500, nc_error_internal,
                    'Internal server error.', request_id);
            end;
        end;
    end;
end;

constructor Tnc_server_app.create;
begin
    inherited Create;
    f_config := nil;
    f_auth := nil;
    f_change_journal := nil;
    f_library := nil;
    f_logger := nil;
    f_server := nil;
    f_instance_id := '';
    f_upload_manager := nil;
end;

destructor Tnc_server_app.destroy;
begin
    FreeAndNil(f_server);
    FreeAndNil(f_upload_manager);

    if Assigned(f_library) then
    begin
        f_library.on_change := nil;
    end;

    FreeAndNil(f_change_journal);
    FreeAndNil(f_auth);
    FreeAndNil(f_logger);
    FreeAndNil(f_library);
    FreeAndNil(f_config);
    inherited Destroy;
end;

procedure Tnc_server_app.start(config_path : string);
var
    users_file_existed : Boolean;
    users_path : string;
begin
    f_config := Tnc_server_config.create;
    f_config.load_from_file(config_path);
    f_logger := Tnc_logger.create(f_config.log_file);
    f_library := Tnc_file_library.create(f_config.library_path);
    f_library.default_version_count := f_config.default_version_count;
    f_library.initialize;
    f_change_journal := Tnc_change_journal.create(f_library.meta_path,
        f_library.tmp_path);
    f_change_journal.initialize;
    f_library.on_change := @f_change_journal.library_changed;
    f_upload_manager := Tnc_upload_manager.create(f_library,
        f_config.max_file_bytes, f_config.max_chunk_bytes);
    f_upload_manager.initialize;
    f_instance_id := nc_load_or_create_instance_id(f_library.meta_path,
        f_library.tmp_path);
    users_path := nc_join_path(f_library.meta_path, 'users.json');
    users_file_existed := FileExists(users_path);

    f_auth := Tnc_auth_manager.create(users_path, f_library.tmp_path,
        f_config.password_iterations,
        Int64(f_config.session_lifetime_minutes) * 60);
    f_auth.initialize(f_config.admin_username,
        f_config.admin_password);

    if not users_file_existed then
    begin
        f_logger.info('Created the server-configured Lazync administrator: ' +
            f_config.admin_username);
    end
    else
    begin
        f_logger.info('Synchronized the server-configured Lazync administrator: ' +
            f_config.admin_username);
    end;

    f_config.admin_password := '';
    f_server := Tnc_http_server.create(f_config, f_library, f_auth, f_logger,
        f_instance_id, f_change_journal, f_upload_manager);
    f_server.Address := f_config.address;
    f_server.Port := f_config.port;
    f_server.Threaded := true;
    f_server.AcceptIdleTimeout := 1000;
    f_server.UseSSL := f_config.use_https;

    if f_config.use_https then
    begin
        f_server.CertificateData.Certificate.FileName := f_config.certificate_file;
        f_server.CertificateData.PrivateKey.FileName := f_config.private_key_file;
    end;

    if (not f_config.use_https) and f_config.allow_insecure_http then
    begin
        f_logger.warn('Plain HTTP is enabled for a non-loopback listener.');
    end;

    f_logger.info(Format('Starting Lazync server on %s:%d.',
        [f_config.address, f_config.port]));
    f_server.Active := true;
end;

procedure Tnc_server_app.write_example_config(config_path : string);
var
    config : Tnc_server_config;
begin
    config := Tnc_server_config.create;
    try
        config.write_example(config_path);
    finally
        config.Free;
    end;
end;

end.
