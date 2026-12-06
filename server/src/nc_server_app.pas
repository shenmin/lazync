unit nc_server_app;

{$mode objfpc}{$H+}

interface

uses
    Classes,
    fphttpserver,
    ssockets,
    SyncObjs,
    nc_change_journal,
    nc_file_library,
    nc_logger,
    nc_server_auth,
    nc_server_config,
    nc_tombstone_store,
    nc_upload_manager;

type
    Tnc_stop_query = function : Boolean;
    Tnc_ready_notifier = function : Boolean of object;

    { Sends responses through the connection socket. FCL-Web binds its own
      response class to the connection through a unit-private field, so the
      Lazync connection supplies the socket explicitly. }
    Tnc_http_response = class(TFPHTTPConnectionResponse)
    private
        f_keep_alive : Boolean;
        f_prepared_body : RawByteString;
        f_sent_keep_alive : Boolean;
        f_socket : TSocketStream;
        f_use_prepared_body : Boolean;
    protected
        procedure DoSendHeaders(headers : TStrings); override;
        procedure DoSendContent; override;
    public
        property keep_alive : Boolean read f_keep_alive write f_keep_alive;
        property sent_keep_alive : Boolean read f_sent_keep_alive;
        property socket : TSocketStream read f_socket write f_socket;
    end;

    { FCL-Web picks the first free CGI<n>.tmp name for a multipart file
      without creating it, so two concurrent Web uploads could select and
      overwrite the same file. It also copies every request body into a
      second memory stream before it looks at the content type. }
    Tnc_http_request = class(TFPHTTPConnectionRequest)
    protected
        function GetTempUploadFileName(const AName, AFileName : String;
            ASize : Int64) : String; override;
        procedure InitPostVars; override;
    end;

    { Reads and validates the whole HTTP request itself. FCL-Web 3.2.2 trusts
      Content-Length when copying already buffered bytes, accepts a truncated
      body as complete, parses Content-Length as a 32-bit integer, and reads the
      body before routing or authentication. }
    Tnc_limited_http_connection = class(TFPHTTPConnection)
    private
        f_deadline : QWord;
        f_read_buffer : RawByteString;
        f_read_count : Integer;
        f_read_position : Integer;
        f_socket_handler : TSocketHandler;
        f_use_https : Boolean;
        procedure send_rejection(status_code : Integer; status_text : string;
            error_code : string; message : string);
        procedure drain_after_rejection;
        procedure apply_read_timeout;
        function fill_read_buffer : Boolean;
        function wait_for_next_request(
            server_instance : TFPCustomHTTPServer) : Boolean;
        function read_header_line(var header_bytes : Integer) : RawByteString;
        function read_request_head(out content_length : Int64;
            out expects_continue : Boolean) : TFPHTTPConnectionRequest;
        procedure read_request_body(request : TFPHTTPConnectionRequest;
            content_length : Int64);
    public
        constructor create_limited(server_instance : TFPCustomHTTPServer;
            socket_stream : TSocketStream; use_https : Boolean;
            socket_handler : TSocketHandler = nil);
        procedure HandleRequest; override;
    end;

    Tnc_http_server = class(TFPHTTPServer)
    private
        f_config : Tnc_server_config;
        f_auth : Tnc_auth_manager;
        f_change_journal : Tnc_change_journal;
        f_library : Tnc_file_library;
        f_logger : Tnc_logger;
        f_pending_handler : TSocketHandler;
        f_ready_notifier : Tnc_ready_notifier;
        f_stop_query : Tnc_stop_query;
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
        procedure handle_devices_list(var request : TFPHTTPConnectionRequest;
            var response : TFPHTTPConnectionResponse; request_id : string;
            const context : Tnc_auth_context);
        procedure handle_devices_rename(var request : TFPHTTPConnectionRequest;
            var response : TFPHTTPConnectionResponse; request_id : string;
            const context : Tnc_auth_context);
        procedure handle_devices_revoke(var request : TFPHTTPConnectionRequest;
            var response : TFPHTTPConnectionResponse; request_id : string;
            const context : Tnc_auth_context);
        procedure handle_session(var request : TFPHTTPConnectionRequest;
            var response : TFPHTTPConnectionResponse; request_id : string;
            const context : Tnc_auth_context);
        procedure handle_path_validate(var request : TFPHTTPConnectionRequest;
            var response : TFPHTTPConnectionResponse; request_id : string);
        procedure handle_changes(var request : TFPHTTPConnectionRequest;
            var response : TFPHTTPConnectionResponse; request_id : string;
            const context : Tnc_auth_context);
        procedure handle_tombstones_list(
            var request : TFPHTTPConnectionRequest;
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
        procedure handle_directory_delete(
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
        procedure handle_upload_maintenance(
            var request : TFPHTTPConnectionRequest;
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
        procedure handle_web_trash(var request : TFPHTTPConnectionRequest;
            var response : TFPHTTPConnectionResponse;
            const context : Tnc_auth_context);
        procedure handle_web_trash_restore(
            var request : TFPHTTPConnectionRequest;
            var response : TFPHTTPConnectionResponse;
            const context : Tnc_auth_context);
        procedure handle_web_devices(var request : TFPHTTPConnectionRequest;
            var response : TFPHTTPConnectionResponse;
            const context : Tnc_auth_context);
        procedure handle_web_device_rename(
            var request : TFPHTTPConnectionRequest;
            var response : TFPHTTPConnectionResponse;
            const context : Tnc_auth_context);
        procedure handle_web_device_revoke(
            var request : TFPHTTPConnectionRequest;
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
        procedure handle_web_admin_device_revoke(
            var request : TFPHTTPConnectionRequest;
            var response : TFPHTTPConnectionResponse;
            const context : Tnc_auth_context);
        procedure handle_not_found(var response : TFPHTTPConnectionResponse; request_id : string);
    protected
        function GetSocketHandler(
            const use_ssl : Boolean) : TSocketHandler; override;
        function CreateConnection(data : TSocketStream) : TFPHTTPConnection; override;
        function CreateRequest : TFPHTTPConnectionRequest; override;
        function CreateResponse(
            request : TFPHTTPConnectionRequest) : TFPHTTPConnectionResponse; override;
    public
        constructor create(config : Tnc_server_config; file_library : Tnc_file_library;
            auth_manager : Tnc_auth_manager; logger : Tnc_logger;
            instance_id : string; change_journal : Tnc_change_journal;
            upload_manager : Tnc_upload_manager); reintroduce;
        function admit_request_body(request : TFPHTTPConnectionRequest;
            out limit : Int64) : Boolean;
        function can_keep_connection_alive : Boolean;
        function client_address(request : TFPHTTPConnectionRequest) : string;
        procedure log_rejected_request(status_code : Integer;
            remote_address : string; message : string);
        procedure HandleRequest(var request : TFPHTTPConnectionRequest;
            var response : TFPHTTPConnectionResponse); override;
        property ready_notifier : Tnc_ready_notifier
            read f_ready_notifier write f_ready_notifier;
        property stop_query : Tnc_stop_query
            read f_stop_query write f_stop_query;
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
        f_listener_error : string;
        f_ready_file : string;
        f_ready_lock : TCriticalSection;
        f_stop_query : Tnc_stop_query;
        f_upload_manager : Tnc_upload_manager;
        function publish_readiness : Boolean;
        procedure server_accept_idle(sender : TObject);
    public
        constructor create;
        destructor destroy; override;
        procedure start(config_path : string;
            stop_query : Tnc_stop_query = nil; ready_file : string = '');
        procedure write_example_config(config_path : string;
            library_path : string = ''; log_file : string = '';
            reverse_proxy : Boolean = false);
    end;

implementation

uses
    {$IFDEF UNIX}
    BaseUnix,
    {$ENDIF}
    {$IFDEF LINUX}
    openssl,
    {$ENDIF}
    {$IFDEF WINDOWS}
    WinSock2,
    {$ENDIF}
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
    nc_version,
    sockets;

const
    nc_http_read_buffer_bytes = 16384;
    nc_http_max_line_bytes = 8192;
    nc_http_max_header_bytes = 65536;
    nc_http_max_header_count = 64;
    nc_http_header_timeout_ms = 30000;
    nc_http_io_timeout_ms = 30000;
    nc_http_keep_alive_idle_ms = 15000;
    nc_http_keep_alive_poll_ms = 250;
    nc_http_max_keep_alive_requests = 1000;
    nc_http_public_body_bytes = 65536;
    nc_http_authenticated_body_bytes = 1048576;
    nc_http_body_grace_ms = 60000;
    nc_http_min_body_bytes_per_second = 1024;

type
    { Exposes protected FCL-Web members to the Lazync connection reader. }
    Tnc_http_server_access = class(TFPHTTPServer);
    Tnc_http_request_access = class(TFPHTTPConnectionRequest);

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

{ Reads the optional key-based paging cursor. An empty value requests the
  first page; any other value must be a normalized relative path. }
function nc_listing_after_query(var request : TFPHTTPConnectionRequest;
    out after_path : string) : Boolean;
var
    message : string;
    normalized_path : string;
    raw_value : string;
begin
    after_path := '';
    result := request.QueryFields.IndexOfName('after') >= 0;

    if not result then
    begin
        exit;
    end;

    raw_value := request.QueryFields.Values['after'];

    if raw_value = '' then
    begin
        exit;
    end;

    if (nc_check_relative_path(raw_value, normalized_path, message) <>
        nc_path_ok) or (normalized_path <> raw_value) then
    begin
        nc_raise_error(nc_error_bad_request,
            'The listing cursor is not a valid path.', 400);
    end;

    after_path := normalized_path;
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

function nc_query_int64(var request : TFPHTTPConnectionRequest; name : string;
    default_value : Int64; min_value : Int64; max_value : Int64) : Int64;
var
    raw_value : string;
begin
    raw_value := Trim(request.QueryFields.Values[name]);

    if raw_value = '' then
    begin
        result := default_value;
        exit;
    end;

    if (not TryStrToInt64(raw_value, result)) or (result < min_value) or
        (result > max_value) then
    begin
        nc_raise_error(nc_error_bad_request, 'Invalid query parameter: ' + name, 400);
    end;
end;

type
    Tnc_request_auth_guard = class
    private
        f_context : Tnc_auth_context;
    public
        constructor create(const context : Tnc_auth_context);
        procedure require_write(const relative_path : string);
        function filter_tombstone(
            const entry : Tnc_tombstone_entry) : Boolean;
    end;

constructor Tnc_request_auth_guard.create(const context : Tnc_auth_context);
begin
    inherited Create;
    f_context := context;
end;

procedure Tnc_request_auth_guard.require_write(const relative_path : string);
begin
    if not nc_auth_path_allowed(f_context, relative_path, true) then
    begin
        nc_raise_error(nc_error_forbidden,
            'Your account does not have access to this path.', 403);
    end;
end;

function Tnc_request_auth_guard.filter_tombstone(
    const entry : Tnc_tombstone_entry) : Boolean;
begin
    if entry.kind = nc_tombstone_directory then
    begin
        result := nc_auth_path_visible(f_context, entry.relative_path);
    end
    else
    begin
        result := nc_auth_path_allowed(f_context, entry.relative_path, false);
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

function nc_create_capabilities_json : TJSONArray;
begin
    result := TJSONArray.Create;
    result.Add('conditional_file_delete');
    result.Add('conditional_file_move');
    result.Add('empty_directory_delete');
    result.Add('recursive_directory_delete');
    result.Add('change_file_metadata');
    result.Add('file_list_write_roots');
    result.Add('trash_restore');
    result.Add('tombstones');
    result.Add('upload_maintenance');
    result.Add('device_management');
end;


function nc_socket_address_text(const address : TSockAddr) : string;
begin
    if address.sa_family = AF_INET then
    begin
        result := NetAddrToStr(address.sin_addr);
    end
    else
    begin
        result := '';
    end;
end;

function nc_is_http_token(value : string) : Boolean;
var
    index : Integer;
begin
    result := value <> '';

    for index := 1 to Length(value) do
    begin
        if not (value[index] in ['A'..'Z', 'a'..'z', '0'..'9', '!', '#',
            '$', '%', '&', '''', '*', '+', '-', '.', '^', '_', '`', '|',
            '~']) then
        begin
            result := false;
            exit;
        end;
    end;
end;

function nc_parse_content_length(value : string;
    out content_length : Int64) : Boolean;
var
    index : Integer;
begin
    content_length := 0;
    result := (value <> '') and (Length(value) <= 18);

    if not result then
    begin
        exit;
    end;

    for index := 1 to Length(value) do
    begin
        if not (value[index] in ['0'..'9']) then
        begin
            result := false;
            exit;
        end;
    end;

    result := TryStrToInt64(value, content_length) and (content_length >= 0);
end;

function Tnc_http_request.GetTempUploadFileName(const AName,
    AFileName : String; ASize : Int64) : String;
var
    directory : string;
begin
    directory := RequestUploadDir;

    if directory = '' then
    begin
        directory := GetTempDir;
    end;

    result := IncludeTrailingPathDelimiter(directory) + nc_make_unique_id +
        '.tmp';
end;

{ Only form bodies carry variables; other bodies are read from Content. }
procedure Tnc_http_request.InitPostVars;
var
    content_type : string;
begin
    content_type := UpperCase(ContentType);

    if (Pos('MULTIPART/FORM-DATA', content_type) > 0) or
        (Pos('APPLICATION/X-WWW-FORM-URLENCODED', content_type) > 0) then
    begin
        inherited InitPostVars;
    end;
end;

function nc_header_has_token(value : string; expected_token : string) : Boolean;
var
    comma_index : Integer;
    remaining : string;
    token : string;
begin
    result := false;
    remaining := value;

    while remaining <> '' do
    begin
        comma_index := Pos(',', remaining);

        if comma_index > 0 then
        begin
            token := Trim(Copy(remaining, 1, comma_index - 1));
            Delete(remaining, 1, comma_index);
        end
        else
        begin
            token := Trim(remaining);
            remaining := '';
        end;

        if SameText(token, expected_token) then
        begin
            result := true;
            exit;
        end;
    end;
end;

function nc_status_allows_keep_alive(code : Integer) : Boolean;
begin
    result := (code <> 400) and (code <> 408) and (code <> 413) and
        (code <> 431) and (code < 500);
end;

function nc_request_wants_keep_alive(
    request : TFPHTTPConnectionRequest) : Boolean;
var
    connection_value : string;
begin
    connection_value := request.GetFieldByName('Connection');

    if nc_header_has_token(connection_value, 'close') then
    begin
        result := false;
    end
    else if request.ProtocolVersion = '1.1' then
    begin
        result := true;
    end
    else
    begin
        result := nc_header_has_token(connection_value, 'keep-alive');
    end;
end;

function nc_socket_wait_readable(socket_handle : THandle;
    timeout_ms : Integer) : Boolean;
{$IFDEF UNIX}
var
    poll_fd : tpollfd;
    poll_result : LongInt;
begin
    poll_fd.fd := LongInt(socket_handle);
    poll_fd.events := POLLIN;
    poll_fd.revents := 0;
    poll_result := FpPoll(@poll_fd, 1, timeout_ms);

    if poll_result < 0 then
    begin
        result := fpgeterrno <> ESysEINTR;
    end
    else
    begin
        result := poll_result > 0;
    end;
end;
{$ELSE}
var
    fd_set : WinSock2.TFDSet;
    select_result : LongInt;
    time_value : WinSock2.TTimeVal;
begin
    fd_set := Default(WinSock2.TFDSet);
    WinSock2.FD_Zero(fd_set);
    WinSock2.FD_Set(WinSock2.TSocket(socket_handle), fd_set);
    time_value.tv_sec := timeout_ms div 1000;
    time_value.tv_usec := (timeout_ms mod 1000) * 1000;
    select_result := WinSock2.select(0, @fd_set, nil, nil, @time_value);
    result := select_result <> 0;
end;
{$ENDIF}

procedure Tnc_http_response.DoSendHeaders(headers : TStrings);
var
    connection_value : string;
    effective_keep_alive : Boolean;
    has_connection : Boolean;
    header_text : RawByteString;
    index : Integer;
    no_body : Boolean;
begin
    if not Assigned(f_socket) then
    begin
        raise EHTTPServer.Create('The response is not bound to a connection.');
    end;

    header_text := Format('HTTP/1.1 %3d %s'#13#10, [Code, GetStatusCode(Code)]);
    has_connection := false;
    connection_value := '';
    no_body := ((Code >= 100) and (Code < 200)) or (Code = 204) or
        (Code = 304);
    f_prepared_body := '';
    f_use_prepared_body := false;
    f_sent_keep_alive := false;

    for index := 0 to headers.Count - 1 do
    begin
        if headers[index] = '' then
        begin
            continue;
        end;

        if SameText(Copy(headers[index], 1, 11), 'Connection:') then
        begin
            has_connection := true;
            connection_value := Trim(Copy(headers[index], 12, MaxInt));
        end;

        { FCL-Web stores ContentLength as a 32-bit Integer and omits it when
          Contents is empty (for example 303 redirects); compute the exact
          64-bit length here so persistent connections stay framed. }
        if SameText(Copy(headers[index], 1, 15), 'Content-Length:') then
        begin
            continue;
        end;

        header_text := header_text + headers[index] + #13#10;
    end;

    if not no_body then
    begin
        if Assigned(ContentStream) then
        begin
            header_text := header_text + 'Content-Length: ' +
                IntToStr(ContentStream.Size) + #13#10;
        end
        else
        begin
            f_prepared_body := RawByteString(Contents.Text);
            f_use_prepared_body := true;
            header_text := header_text + 'Content-Length: ' +
                IntToStr(Length(f_prepared_body)) + #13#10;
        end;
    end
    else
    begin
        f_use_prepared_body := true;
    end;

    effective_keep_alive := f_keep_alive and
        nc_status_allows_keep_alive(Code);

    if not has_connection then
    begin
        if effective_keep_alive then
        begin
            header_text := header_text + 'Connection: keep-alive'#13#10 +
                'Keep-Alive: timeout=15, max=1000'#13#10;
            f_sent_keep_alive := true;
        end
        else
        begin
            header_text := header_text + 'Connection: close'#13#10;
        end;
    end
    else
    begin
        f_sent_keep_alive := effective_keep_alive and
            (not nc_header_has_token(connection_value, 'close'));
    end;

    header_text := header_text + #13#10;
    f_socket.WriteBuffer(Pointer(header_text)^, Length(header_text));
end;

procedure Tnc_http_response.DoSendContent;
begin
    if Assigned(Request) and SameText(Request.Method, 'HEAD') then
    begin
        exit;
    end;

    if Assigned(ContentStream) and (not f_use_prepared_body) then
    begin
        f_socket.CopyFrom(ContentStream, 0);
    end
    else if f_use_prepared_body then
    begin
        if Length(f_prepared_body) > 0 then
        begin
            f_socket.WriteBuffer(Pointer(f_prepared_body)^,
                Length(f_prepared_body));
        end;
    end
    else
    begin
        Contents.SaveToStream(f_socket);
    end;
end;

constructor Tnc_limited_http_connection.create_limited(
    server_instance : TFPCustomHTTPServer; socket_stream : TSocketStream;
    use_https : Boolean; socket_handler : TSocketHandler);
begin
    inherited Create(server_instance, socket_stream);
    socket_stream.IOTimeout := nc_http_io_timeout_ms;
    f_socket_handler := socket_handler;
    f_use_https := use_https;
    f_deadline := 0;
    f_read_buffer := '';
    f_read_count := 0;
    f_read_position := 0;
end;

procedure Tnc_limited_http_connection.apply_read_timeout;
var
    now_tick : QWord;
    remaining : QWord;
begin
    if f_deadline = 0 then
    begin
        Socket.IOTimeout := nc_http_io_timeout_ms;
        exit;
    end;

    now_tick := GetTickCount64;

    if now_tick >= f_deadline then
    begin
        send_rejection(408, 'Request Timeout', nc_error_request_timeout,
            'The request headers were not received in time.');
    end;

    remaining := f_deadline - now_tick;

    if remaining > nc_http_io_timeout_ms then
    begin
        remaining := nc_http_io_timeout_ms;
    end;

    if remaining < 100 then
    begin
        remaining := 100;
    end;

    Socket.IOTimeout := remaining;
end;

function Tnc_limited_http_connection.fill_read_buffer : Boolean;
var
    read_count : Integer;
begin
    apply_read_timeout;

    if Length(f_read_buffer) < nc_http_read_buffer_bytes then
    begin
        SetLength(f_read_buffer, nc_http_read_buffer_bytes);
    end;

    read_count := Socket.Read(f_read_buffer[1], nc_http_read_buffer_bytes);

    if read_count < 0 then
    begin
        if (f_deadline <> 0) and (GetTickCount64 >= f_deadline) then
        begin
            send_rejection(408, 'Request Timeout', nc_error_request_timeout,
                'The request headers were not received in time.');
        end;

        raise EHTTPServer.Create('Unable to read from the client connection.');
    end;

    f_read_count := read_count;
    f_read_position := 0;
    result := read_count > 0;
end;

function Tnc_limited_http_connection.wait_for_next_request(
    server_instance : TFPCustomHTTPServer) : Boolean;
var
    http_server : Tnc_http_server;
    idle_deadline : QWord;
    now_tick : QWord;
    read_count : Integer;
    readable : Boolean;
    wait_ms : QWord;
begin
    result := false;
    http_server := Tnc_http_server(server_instance);

    if not http_server.can_keep_connection_alive then
    begin
        exit;
    end;

    if f_read_position < f_read_count then
    begin
        result := true;
        exit;
    end;

    readable := Assigned(f_socket_handler) and
        (f_socket_handler.BytesAvailable > 0);

    if not readable then
    begin
        idle_deadline := GetTickCount64 + nc_http_keep_alive_idle_ms;

        while true do
        begin
            if not http_server.can_keep_connection_alive then
            begin
                exit;
            end;

            now_tick := GetTickCount64;

            if now_tick >= idle_deadline then
            begin
                exit;
            end;

            wait_ms := idle_deadline - now_tick;

            if wait_ms > nc_http_keep_alive_poll_ms then
            begin
                wait_ms := nc_http_keep_alive_poll_ms;
            end;

            if nc_socket_wait_readable(Socket.Handle, Integer(wait_ms)) then
            begin
                readable := true;
                break;
            end;
        end;
    end;

    if (not readable) or (not http_server.Active) then
    begin
        exit;
    end;

    f_deadline := 0;
    Socket.IOTimeout := nc_http_io_timeout_ms;

    if Length(f_read_buffer) < nc_http_read_buffer_bytes then
    begin
        SetLength(f_read_buffer, nc_http_read_buffer_bytes);
    end;

    read_count := Socket.Read(f_read_buffer[1], nc_http_read_buffer_bytes);

    if read_count <= 0 then
    begin
        f_read_count := 0;
        f_read_position := 0;
        exit;
    end;

    f_read_count := read_count;
    f_read_position := 0;
    result := true;
end;

function Tnc_limited_http_connection.read_header_line(
    var header_bytes : Integer) : RawByteString;
var
    chunk_length : Integer;
    index : Integer;
    line_feed_index : Integer;
    start_index : Integer;
begin
    result := '';

    while true do
    begin
        if f_read_position >= f_read_count then
        begin
            if not fill_read_buffer then
            begin
                raise EHTTPServer.Create(
                    'The client closed the connection before completing its headers.');
            end;
        end;

        start_index := f_read_position + 1;
        line_feed_index := 0;

        for index := start_index to f_read_count do
        begin
            if f_read_buffer[index] = #10 then
            begin
                line_feed_index := index;
                break;
            end;
        end;

        if line_feed_index = 0 then
        begin
            chunk_length := f_read_count - f_read_position;
        end
        else
        begin
            chunk_length := line_feed_index - start_index;
        end;

        if (Length(result) + chunk_length > nc_http_max_line_bytes) or
            (header_bytes + chunk_length + 1 > nc_http_max_header_bytes) then
        begin
            send_rejection(431, 'Request Header Fields Too Large',
                nc_error_header_too_large,
                'The request line or headers are too large.');
        end;

        result := result + Copy(f_read_buffer, start_index, chunk_length);
        Inc(header_bytes, chunk_length);

        if line_feed_index = 0 then
        begin
            f_read_position := f_read_count;
            continue;
        end;

        Inc(header_bytes);
        f_read_position := line_feed_index;
        break;
    end;

    if (Length(result) > 0) and (result[Length(result)] = #13) then
    begin
        SetLength(result, Length(result) - 1);
    end;

    for index := 1 to Length(result) do
    begin
        if (result[index] in [#0, #10, #13]) then
        begin
            send_rejection(400, 'Bad Request', nc_error_bad_request,
                'The request headers contain invalid characters.');
        end;
    end;
end;

function Tnc_limited_http_connection.read_request_head(
    out content_length : Int64;
    out expects_continue : Boolean) : TFPHTTPConnectionRequest;
var
    connection_value : string;
    content_length_text : string;
    forwarded_for : string;
    header_bytes : Integer;
    header_count : Integer;
    if_match_value : string;
    if_none_match_value : string;
    line : string;
    method : string;
    name : string;
    path_info : string;
    protocol : string;
    query_position : Integer;
    separator_position : Integer;
    target : string;
    value : string;
begin
    content_length := 0;
    expects_continue := false;
    connection_value := '';
    content_length_text := '';
    forwarded_for := '';
    if_match_value := '';
    if_none_match_value := '';
    header_bytes := 0;
    header_count := 0;
    f_deadline := GetTickCount64 + nc_http_header_timeout_ms;
    line := read_header_line(header_bytes);

    { RFC 9112 allows one empty line before the request line. }
    if line = '' then
    begin
        line := read_header_line(header_bytes);
    end;

    separator_position := Pos(' ', line);
    method := Copy(line, 1, separator_position - 1);
    Delete(line, 1, separator_position);
    separator_position := Pos(' ', line);
    target := Copy(line, 1, separator_position - 1);
    protocol := Copy(line, separator_position + 1, MaxInt);

    if (separator_position <= 0) or (Length(method) > 16) or
        (not nc_is_http_token(method)) or (target = '') or
        (target[1] <> '/') or (Pos(' ', protocol) > 0) or
        ((protocol <> 'HTTP/1.1') and (protocol <> 'HTTP/1.0')) then
    begin
        send_rejection(400, 'Bad Request', nc_error_bad_request,
            'The HTTP request line is invalid.');
    end;

    path_info := target;
    query_position := Pos('?', path_info);

    if query_position > 0 then
    begin
        path_info := Copy(path_info, 1, query_position - 1);
    end;

    if path_info = '/' then
    begin
        path_info := '';
    end;

    result := Tnc_http_server_access(Server).CreateRequest;
    try
        Tnc_http_server_access(Server).InitRequest(result);
        result.Method := method;
        result.URL := target;
        result.PathInfo := path_info;
        result.ProtocolVersion := Copy(protocol, 6, MaxInt);

        while true do
        begin
            line := read_header_line(header_bytes);

            if line = '' then
            begin
                break;
            end;

            Inc(header_count);

            if header_count > nc_http_max_header_count then
            begin
                send_rejection(431, 'Request Header Fields Too Large',
                    nc_error_header_too_large,
                    'The request contains too many headers.');
            end;

            separator_position := Pos(':', line);

            if (line[1] in [' ', #9]) or (separator_position <= 1) then
            begin
                send_rejection(400, 'Bad Request', nc_error_bad_request,
                    'A request header is malformed.');
            end;

            name := Copy(line, 1, separator_position - 1);
            value := Trim(Copy(line, separator_position + 1, MaxInt));

            if not nc_is_http_token(name) then
            begin
                send_rejection(400, 'Bad Request', nc_error_bad_request,
                    'A request header name is invalid.');
            end;

            if SameText(name, 'Content-Length') then
            begin
                if (content_length_text <> '') and
                    (content_length_text <> value) then
                begin
                    send_rejection(400, 'Bad Request', nc_error_bad_request,
                        'Conflicting Content-Length headers were sent.');
                end;

                content_length_text := value;
            end
            else if SameText(name, 'Transfer-Encoding') then
            begin
                { Rejected while reading: a later header line with the same
                  name and an empty value would remove it from FCL-Web's
                  header list before any later check could see it. }
                send_rejection(400, 'Bad Request', nc_error_bad_request,
                    'Transfer-Encoding requests are not supported.');
            end
            else if SameText(name, 'X-Forwarded-For') then
            begin
                { RFC 9110: repeated field lines form one list. }
                if (forwarded_for <> '') and (value <> '') then
                begin
                    forwarded_for := forwarded_for + ', ' + value;
                end
                else if value <> '' then
                begin
                    forwarded_for := value;
                end;

                value := forwarded_for;
            end
            else if SameText(name, 'If-Match') then
            begin
                if value = '' then
                begin
                    send_rejection(400, 'Bad Request', nc_error_bad_request,
                        'If-Match must not be empty.');
                end;

                if if_match_value <> '' then
                begin
                    if_match_value := if_match_value + ', ' + value;
                end
                else
                begin
                    if_match_value := value;
                end;

                value := if_match_value;
            end
            else if SameText(name, 'If-None-Match') then
            begin
                if value = '' then
                begin
                    send_rejection(400, 'Bad Request', nc_error_bad_request,
                        'If-None-Match must not be empty.');
                end;

                if if_none_match_value <> '' then
                begin
                    if_none_match_value := if_none_match_value + ', ' + value;
                end
                else
                begin
                    if_none_match_value := value;
                end;

                value := if_none_match_value;
            end
            else if SameText(name, 'Connection') then
            begin
                if (connection_value <> '') and (value <> '') then
                begin
                    connection_value := connection_value + ', ' + value;
                end
                else if value <> '' then
                begin
                    connection_value := value;
                end;

                value := connection_value;
            end
            else if SameText(name, 'Expect') then
            begin
                if not SameText(value, '100-continue') then
                begin
                    send_rejection(417, 'Expectation Failed',
                        nc_error_bad_request,
                        'Only the 100-continue expectation is supported.');
                end;

                expects_continue := protocol = 'HTTP/1.1';
            end;

            result.SetFieldByName(name, value);
        end;

        if (content_length_text <> '') and
            (not nc_parse_content_length(content_length_text,
            content_length)) then
        begin
            send_rejection(400, 'Bad Request', nc_error_bad_request,
                'Content-Length must be a non-negative decimal integer.');
        end;

        result.RemoteAddress := nc_socket_address_text(Socket.RemoteAddress);
        result.ServerPort := Tnc_http_server(Server).Port;
    except
        result.Free;
        raise;
    end;

    f_deadline := 0;
end;

procedure Tnc_limited_http_connection.read_request_body(
    request : TFPHTTPConnectionRequest; content_length : Int64);
var
    available : Integer;
    body : string;
    copy_count : Int64;
    elapsed : QWord;
    read_count : Integer;
    read_request : Int64;
    received : Int64;
    started : QWord;
begin
    body := '';

    if content_length > 0 then
    begin
        SetLength(body, content_length);
        received := 0;
        available := f_read_count - f_read_position;

        if available > 0 then
        begin
            copy_count := available;

            if copy_count > content_length then
            begin
                copy_count := content_length;
            end;

            Move(f_read_buffer[f_read_position + 1], body[1], copy_count);
            Inc(f_read_position, copy_count);
            received := copy_count;
        end;

        started := GetTickCount64;
        Socket.IOTimeout := nc_http_io_timeout_ms;

        while received < content_length do
        begin
            elapsed := GetTickCount64 - started;

            if (elapsed > nc_http_body_grace_ms) and
                ((received * 1000) div Int64(elapsed) <
                nc_http_min_body_bytes_per_second) then
            begin
                send_rejection(408, 'Request Timeout',
                    nc_error_request_timeout,
                    'The request body is arriving too slowly.');
            end;

            read_request := content_length - received;

            if read_request > 1048576 then
            begin
                read_request := 1048576;
            end;

            read_count := Socket.Read(body[received + 1], read_request);

            if read_count < 0 then
            begin
                raise EHTTPServer.Create(
                    'Unable to read the request body from the client connection.');
            end;

            if read_count = 0 then
            begin
                send_rejection(400, 'Bad Request', nc_error_bad_request,
                    'The request body ended before Content-Length bytes were received.');
            end;

            Inc(received, read_count);
        end;
    end;

    request.SetFieldByName('Content-Length', IntToStr(Length(body)));
    Tnc_http_request_access(request).InitContent(body);
end;

procedure Tnc_limited_http_connection.HandleRequest;
var
    body_limit : Int64;
    body_skipped : Boolean;
    content_length : Int64;
    continue_text : RawByteString;
    expects_continue : Boolean;
    http_server : Tnc_http_server;
    keep_open : Boolean;
    request : TFPHTTPConnectionRequest;
    requests_served : Integer;
    response : TFPHTTPConnectionResponse;
begin
    try
        SetupSocket;
        http_server := Tnc_http_server(Server);
        requests_served := 0;

        repeat
            Inc(requests_served);
            request := nil;
            response := nil;
            keep_open := false;
            try
                request := read_request_head(content_length, expects_continue);

                if Trim(request.GetFieldByName('Transfer-Encoding')) <> '' then
                begin
                    send_rejection(400, 'Bad Request', nc_error_bad_request,
                        'Transfer-Encoding requests are not supported.');
                end;

                if not http_server.Active then
                begin
                    send_rejection(503, 'Service Unavailable',
                        nc_error_service_unavailable,
                        'The server is stopping.');
                end;

                body_skipped := false;

                if http_server.admit_request_body(request, body_limit) then
                begin
                    if content_length > body_limit then
                    begin
                        send_rejection(413, 'Payload Too Large',
                            nc_error_payload_too_large,
                            'Request body exceeds the configured limit.');
                    end;

                    if expects_continue and (content_length > 0) then
                    begin
                        continue_text := 'HTTP/1.1 100 Continue'#13#10#13#10;
                        Socket.WriteBuffer(Pointer(continue_text)^,
                            Length(continue_text));
                    end;

                    read_request_body(request, content_length);
                end
                else
                begin
                    { Credentials are checked before any body is accepted; the
                      route handler returns its usual authentication failure. }
                    read_request_body(request, 0);
                    body_skipped := content_length > 0;
                end;

                Tnc_http_request_access(request).InitRequestVars;
                response := http_server.CreateResponse(request);
                Tnc_http_server_access(Server).InitResponse(response);
                Tnc_http_response(response).socket := Socket;
                Tnc_http_response(response).keep_alive := (not body_skipped) and
                    (not SameText(request.Method, 'HEAD')) and
                    (requests_served < nc_http_max_keep_alive_requests) and
                    http_server.can_keep_connection_alive and
                    nc_request_wants_keep_alive(request);
                http_server.HandleRequest(request, response);

                if not response.ContentSent then
                begin
                    response.SendContent;
                end;

                keep_open := Tnc_http_response(response).sent_keep_alive;

                if body_skipped then
                begin
                    keep_open := false;
                    try
                        drain_after_rejection;
                    except
                        { The response has already been sent. }
                    end;
                end;
            finally
                if Assigned(request) then
                begin
                    Tnc_http_request_access(request).DeleteTempUploadedFiles;
                end;

                response.Free;
                request.Free;
            end;
        until (not keep_open) or
            (requests_served >= nc_http_max_keep_alive_requests) or
            (not wait_for_next_request(http_server));
    except
        on err : Exception do
        begin
            HandleRequestError(err);
        end;
    end;
end;

procedure Tnc_limited_http_connection.send_rejection(status_code : Integer;
    status_text : string; error_code : string; message : string);
var
    body : RawByteString;
    header : RawByteString;
    request_id : string;
begin
    Tnc_http_server(Server).log_rejected_request(status_code,
        nc_socket_address_text(Socket.RemoteAddress), message);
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

    try
        Socket.WriteBuffer(Pointer(header)^, Length(header));
        drain_after_rejection;
    except
        { The client may already have closed the connection. }
    end;

    raise EHTTPServer.CreateHelp(message, status_code);
end;

procedure Tnc_limited_http_connection.drain_after_rejection;
const
    shut_write = 1;
var
    buffer : array[0..4095] of Byte;
    deadline : QWord;
    read_count : Integer;
    total : Int64;
begin
    { Closing a socket with unread input makes the peer's stack send a reset,
      which can discard the rejection before the client reads it. Finish the
      send side and discard a bounded amount of remaining input first. }
    fpShutdown(Socket.Handle, shut_write);
    Socket.IOTimeout := 250;
    deadline := GetTickCount64 + 1000;
    total := 0;

    while (GetTickCount64 < deadline) and (total < 1048576) do
    begin
        read_count := Socket.Read(buffer, SizeOf(buffer));

        if read_count <= 0 then
        begin
            break;
        end;

        Inc(total, read_count);
    end;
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
    f_pending_handler := nil;
    f_ready_notifier := nil;
    f_stop_query := nil;
    f_login_csrf_token := nc_new_csrf_token;

    if config.max_connections * 2 > 128 then
    begin
        if config.max_connections * 2 > 1024 then
        begin
            QueueSize := 1024;
        end
        else
        begin
            QueueSize := Word(config.max_connections * 2);
        end;
    end
    else
    begin
        QueueSize := 128;
    end;

    OnAllowConnect := @allow_connection;
end;

procedure Tnc_http_server.allow_connection(sender : TObject; socket : LongInt;
    var allow : Boolean);
begin
    allow := ConnectionCount < f_config.max_connections;
end;

function Tnc_http_server.can_keep_connection_alive : Boolean;
begin
    result := Active and
        ((not Assigned(f_stop_query)) or (not f_stop_query())) and
        ((f_config.max_connections < 4) or
        (ConnectionCount < f_config.max_connections - 2));
end;

function Tnc_http_server.GetSocketHandler(
    const use_ssl : Boolean) : TSocketHandler;
begin
    result := inherited GetSocketHandler(use_ssl);
    f_pending_handler := result;
end;

function Tnc_http_server.CreateConnection(data : TSocketStream) : TFPHTTPConnection;
var
    handler : TSocketHandler;
begin
    handler := nil;

    if Assigned(f_pending_handler) and (f_pending_handler.Socket = data) then
    begin
        handler := f_pending_handler;
    end;

    f_pending_handler := nil;
    result := Tnc_limited_http_connection.create_limited(self, data,
        f_config.use_https, handler);
end;

function Tnc_http_server.CreateRequest : TFPHTTPConnectionRequest;
begin
    result := Tnc_http_request.Create;
end;

function Tnc_http_server.CreateResponse(
    request : TFPHTTPConnectionRequest) : TFPHTTPConnectionResponse;
begin
    result := Tnc_http_response.Create(request);
end;

function Tnc_http_server.admit_request_body(
    request : TFPHTTPConnectionRequest; out limit : Int64) : Boolean;
var
    authenticated : Boolean;
    context : Tnc_auth_context;
    method : string;
    path : string;
    session_token : string;
begin
    path := request_path(request.URL);
    method := UpperCase(request.Method);
    limit := 0;

    if (path = '/api/v1/health') or (path = '/api/v1/auth/login') or
        (path = '/api/v1/auth/device/refresh') or
        (path = '/api/v1/auth/device/revoke') or (path = '/web/login') or
        (path = '/web/lazync.js') then
    begin
        limit := nc_http_public_body_bytes;
        result := true;
        exit;
    end;

    if Copy(path, 1, 8) = '/api/v1/' then
    begin
        authenticated := nc_extract_bearer_token(request.Authorization,
            session_token) and f_auth.authenticate(session_token, context);
    end
    else
    begin
        authenticated := f_auth.authenticate(request_session_token(request),
            context);
    end;

    if not authenticated then
    begin
        result := false;
        exit;
    end;

    if (path = '/api/v1/uploads/chunk') and (method = 'PUT') then
    begin
        limit := f_config.max_chunk_bytes;
    end
    else if ((path = '/api/v1/files/content') and (method = 'PUT')) or
        ((path = '/web/files/upload') and (method = 'POST')) then
    begin
        limit := f_config.max_upload_bytes;
    end
    else
    begin
        limit := nc_http_authenticated_body_bytes;
    end;

    result := true;
end;

function nc_ipv6_address_valid(value : string) : Boolean;
var
    colon_count : Integer;
    index : Integer;
begin
    result := false;
    colon_count := 0;

    if (Length(value) < 2) or (Length(value) > 45) then
    begin
        exit;
    end;

    for index := 1 to Length(value) do
    begin
        if value[index] = ':' then
        begin
            Inc(colon_count);
        end
        else if not (value[index] in ['0'..'9', 'a'..'f', 'A'..'F',
            '.']) then
        begin
            exit;
        end;
    end;

    result := (colon_count >= 2) and (colon_count <= 7) and
        (Pos(':::', value) = 0) and
        (Pos('::', Copy(value, Pos('::', value) + 2, MaxInt)) = 0);
end;

function nc_port_text_valid(value : string) : Boolean;
var
    index : Integer;
begin
    result := (Length(value) >= 1) and (Length(value) <= 5);

    for index := 1 to Length(value) do
    begin
        if not (value[index] in ['0'..'9']) then
        begin
            result := false;
            exit;
        end;
    end;
end;

{ Returns the address of one X-Forwarded-For entry. Some proxies append the
  client port ("203.0.113.5:54321", "[2001:db8::1]:443"); it is removed so
  that every connection from one address counts against the same limit. }
function nc_forwarded_address(value : string; out address : string) : Boolean;
var
    closing_position : Integer;
    colon_position : Integer;
begin
    result := false;
    address := '';
    value := Trim(value);

    if (value <> '') and (value[1] = '[') then
    begin
        closing_position := Pos(']', value);

        if closing_position = 0 then
        begin
            exit;
        end;

        address := Copy(value, 2, closing_position - 2);
        value := Copy(value, closing_position + 1, MaxInt);

        if (value <> '') and ((value[1] <> ':') or
            (not nc_port_text_valid(Copy(value, 2, MaxInt)))) then
        begin
            exit;
        end;

        result := nc_ipv6_address_valid(address);
    end
    else if Pos(':', value) = 0 then
    begin
        address := value;
        result := nc_ipv4_address_valid(address);
    end
    else
    begin
        colon_position := Pos(':', value);

        if (Pos(':', Copy(value, colon_position + 1, MaxInt)) = 0) and
            (Pos('.', value) > 0) then
        begin
            address := Copy(value, 1, colon_position - 1);
            result := nc_ipv4_address_valid(address) and
                nc_port_text_valid(Copy(value, colon_position + 1, MaxInt));
        end
        else
        begin
            address := value;
            result := nc_ipv6_address_valid(address);
        end;
    end;

    if result then
    begin
        address := LowerCase(address);
    end;
end;

{ Returns the address used for rate limiting. Behind a configured reverse
  proxy, X-Forwarded-For is read from the right and the first address that is
  not itself a trusted proxy is the client. Entries further left are supplied
  by the client and are never trusted. }
function Tnc_http_server.client_address(
    request : TFPHTTPConnectionRequest) : string;
var
    candidate : string;
    entry_end : Integer;
    forwarded_for : string;
begin
    result := request.RemoteAddress;

    if not f_config.is_trusted_proxy(result) then
    begin
        exit;
    end;

    { Split by hand: TStringList.DelimitedText treats '"' as a quote, so a
      client could hide the entries that the proxy appended. }
    forwarded_for := request.GetFieldByName('X-Forwarded-For');

    while Trim(forwarded_for) <> '' do
    begin
        entry_end := Length(forwarded_for);

        while (entry_end > 0) and (forwarded_for[entry_end] <> ',') do
        begin
            Dec(entry_end);
        end;

        if not nc_forwarded_address(Copy(forwarded_for, entry_end + 1,
            MaxInt), candidate) then
        begin
            exit;
        end;

        result := candidate;

        if not f_config.is_trusted_proxy(candidate) then
        begin
            exit;
        end;

        forwarded_for := Copy(forwarded_for, 1, entry_end - 1);
    end;
end;

procedure Tnc_http_server.log_rejected_request(status_code : Integer;
    remote_address : string; message : string);
begin
    f_logger.warn(Format('Rejected HTTP request from %s with %d: %s',
        [remote_address, status_code, message]));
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
        json.Add('build_commit', nc_build_commit);
        json.Add('build_dirty', nc_build_dirty);
        json.Add('protocol_version', nc_protocol_version);
        json.Add('storage_schema_version', nc_storage_schema_version);
        json.Add('instance_id', f_instance_id);
        json.Add('capabilities', nc_create_capabilities_json);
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
            client_address(request), session_token, context);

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
            json.Add('device_id', context.device_id);
            json.Add('administrator', context.administrator);
            json.Add('server_version', nc_version_text);
            json.Add('protocol_version', nc_protocol_version);
            json.Add('capabilities', nc_create_capabilities_json);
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
    device_status : Tnc_login_status;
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

        device_status := f_auth.refresh_device(device_id, device_token,
            client_address(request), session_token, context);

        if device_status = nc_login_rate_limited then
        begin
            response.CustomHeaders.Values['Retry-After'] := '300';
            send_error(response, 429, nc_error_rate_limited,
                'Too many failed device credential attempts. Try again later.',
                request_id);
            exit;
        end;

        if device_status <> nc_login_success then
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
            json.Add('device_id', context.device_id);
            json.Add('administrator', context.administrator);
            json.Add('server_version', nc_version_text);
            json.Add('protocol_version', nc_protocol_version);
            json.Add('capabilities', nc_create_capabilities_json);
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
    device_status : Tnc_login_status;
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

        device_status := f_auth.revoke_device(device_id, device_token,
            client_address(request));

        if device_status = nc_login_rate_limited then
        begin
            response.CustomHeaders.Values['Retry-After'] := '300';
            send_error(response, 429, nc_error_rate_limited,
                'Too many failed device credential attempts. Try again later.',
                request_id);
            exit;
        end;

        if device_status <> nc_login_success then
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

procedure Tnc_http_server.handle_devices_list(
    var request : TFPHTTPConnectionRequest;
    var response : TFPHTTPConnectionResponse; request_id : string;
    const context : Tnc_auth_context);
var
    device_item : TJSONObject;
    devices : Tnc_auth_device_infos;
    devices_json : TJSONArray;
    index : Integer;
    json : TJSONObject;
    target_username : string;
    user_info : Tnc_auth_user_info;
begin
    if UpperCase(request.Method) <> 'GET' then
    begin
        send_method_not_allowed(response, 'GET', request_id);
        exit;
    end;

    target_username := Trim(request.QueryFields.Values['username']);

    if target_username = '' then
    begin
        target_username := context.username;
    end;

    devices := f_auth.list_devices(context, target_username);

    if f_auth.get_user(target_username, user_info) then
    begin
        target_username := user_info.username;
    end;

    devices_json := TJSONArray.Create;
    json := TJSONObject.Create;
    try
        for index := 0 to Length(devices) - 1 do
        begin
            device_item := TJSONObject.Create;
            device_item.Add('device_id', devices[index].device_id);
            device_item.Add('device_name', devices[index].name);
            device_item.Add('created_unix', devices[index].created_unix);
            device_item.Add('last_used_unix', devices[index].last_used_unix);
            device_item.Add('current_session', devices[index].current_session);
            devices_json.Add(device_item);
        end;

        json.Add('ok', true);
        json.Add('username', target_username);
        json.Add('current_device_id', context.device_id);
        json.Add('devices', devices_json);
        devices_json := nil;
        send_json(response, 200, json.AsJSON);
    finally
        devices_json.Free;
        json.Free;
    end;
end;

procedure Tnc_http_server.handle_devices_rename(
    var request : TFPHTTPConnectionRequest;
    var response : TFPHTTPConnectionResponse; request_id : string;
    const context : Tnc_auth_context);
var
    body_json : TJSONObject;
    device_id : string;
    device_name : string;
    json : TJSONObject;
    target_username : string;
begin
    if UpperCase(request.Method) <> 'POST' then
    begin
        send_method_not_allowed(response, 'POST', request_id);
        exit;
    end;

    body_json := nc_json_request_object(request);
    try
        device_id := LowerCase(Trim(body_json.Get('device_id', '')));
        device_name := Trim(body_json.Get('device_name', ''));
        target_username := Trim(body_json.Get('username', ''));
    finally
        body_json.Free;
    end;

    f_auth.rename_device(context, target_username, device_id, device_name);
    f_logger.info('Device renamed by ' + context.username + ': ' + device_id);
    json := TJSONObject.Create;
    try
        json.Add('ok', true);
        json.Add('device_id', device_id);
        json.Add('device_name', device_name);
        send_json(response, 200, json.AsJSON);
    finally
        json.Free;
    end;
end;

procedure Tnc_http_server.handle_devices_revoke(
    var request : TFPHTTPConnectionRequest;
    var response : TFPHTTPConnectionResponse; request_id : string;
    const context : Tnc_auth_context);
var
    body_json : TJSONObject;
    device_id : string;
    json : TJSONObject;
    revoked : Boolean;
    target_username : string;
begin
    if UpperCase(request.Method) <> 'POST' then
    begin
        send_method_not_allowed(response, 'POST', request_id);
        exit;
    end;

    body_json := nc_json_request_object(request);
    try
        device_id := LowerCase(Trim(body_json.Get('device_id', '')));
        target_username := Trim(body_json.Get('username', ''));
    finally
        body_json.Free;
    end;

    revoked := f_auth.revoke_device_by_id(context, target_username, device_id);

    if revoked then
    begin
        f_logger.info('Device revoked by ' + context.username + ': ' +
            device_id);
    end;

    json := TJSONObject.Create;
    try
        json.Add('ok', true);
        json.Add('device_id', device_id);
        json.Add('revoked', revoked);
        send_json(response, 200, json.AsJSON);
    finally
        json.Free;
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
        json.Add('device_id', context.device_id);
        json.Add('administrator', context.administrator);
        json.Add('expires_unix', context.expires_unix);
        json.Add('capabilities', nc_create_capabilities_json);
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

            if events[index].has_file_metadata then
            begin
                change_item.Add('size', events[index].file_size);
                change_item.Add('sha256', events[index].content_hash);
                change_item.Add('file_id', events[index].file_id);
            end;

            if (events[index].source_path <> '') and
                nc_auth_path_allowed(context, events[index].source_path,
                false) then
            begin
                change_item.Add('source_path', events[index].source_path);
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

procedure Tnc_http_server.handle_tombstones_list(
    var request : TFPHTTPConnectionRequest;
    var response : TFPHTTPConnectionResponse; request_id : string;
    const context : Tnc_auth_context);
var
    after_path : string;
    entries : Tnc_tombstone_entries;
    guard : Tnc_request_auth_guard;
    has_more : Boolean;
    index : Integer;
    item_json : TJSONObject;
    items_json : TJSONArray;
    json : TJSONObject;
    limit : Integer;
    message : string;
    next_after : string;
    raw_after : string;
    since_unix : Int64;
begin
    if UpperCase(request.Method) <> 'GET' then
    begin
        send_method_not_allowed(response, 'GET', request_id);
        exit;
    end;

    raw_after := Trim(request.QueryFields.Values['after']);

    if raw_after = '' then
    begin
        after_path := '';
    end
    else if nc_check_relative_path(raw_after, after_path, message) <>
        nc_path_ok then
    begin
        nc_raise_error(nc_error_bad_request, message, 400);
    end;

    limit := nc_query_integer(request, 'limit', 500, 1, 1000);
    since_unix := nc_query_int64(request, 'since_unix', 0, 0, High(Int64));
    guard := Tnc_request_auth_guard.create(context);
    items_json := TJSONArray.Create;
    json := TJSONObject.Create;
    try
        entries := f_library.list_tombstones_after(after_path, limit,
            since_unix, @guard.filter_tombstone, next_after, has_more);

        for index := 0 to Length(entries) - 1 do
        begin
            item_json := TJSONObject.Create;
            item_json.Add('path', entries[index].relative_path);

            if entries[index].kind = nc_tombstone_directory then
            begin
                item_json.Add('entry_type', 'directory');
            end
            else
            begin
                item_json.Add('entry_type', 'file');
                item_json.Add('size', entries[index].file_size);

                if entries[index].content_hash <> '' then
                begin
                    item_json.Add('sha256', entries[index].content_hash);
                end;

                if entries[index].file_id <> '' then
                begin
                    item_json.Add('file_id', entries[index].file_id);
                end;

                if (entries[index].moved_to <> '') and
                    nc_auth_path_allowed(context, entries[index].moved_to,
                    false) then
                begin
                    item_json.Add('moved_to', entries[index].moved_to);
                end;
            end;

            item_json.Add('deleted_unix', entries[index].deleted_unix);
            items_json.Add(item_json);
        end;

        json.Add('ok', true);
        json.Add('after', after_path);
        json.Add('next_after', next_after);
        json.Add('has_more', has_more);
        json.Add('retention_days', f_library.tombstone_retention_days);
        json.Add('purged_before_unix', f_library.tombstones_purged_before_unix);
        json.Add('tombstones', items_json);
        items_json := nil;
        send_json(response, 200, json.AsJSON);
    finally
        items_json.Free;
        json.Free;
        guard.Free;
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

procedure Tnc_http_server.handle_upload_maintenance(
    var request : TFPHTTPConnectionRequest;
    var response : TFPHTTPConnectionResponse; request_id : string;
    const context : Tnc_auth_context);
var
    json : TJSONObject;
    maintenance : Tnc_upload_maintenance_status;
    method : string;
    swept_bytes : Int64;
    swept_expired : Int64;
    swept_orphans : Int64;
begin
    method := UpperCase(request.Method);

    if (method <> 'GET') and (method <> 'POST') then
    begin
        send_method_not_allowed(response, 'GET, POST', request_id);
        exit;
    end;

    if not context.administrator then
    begin
        nc_raise_error(nc_error_forbidden,
            'Administrator access is required.', 403);
    end;

    swept_expired := 0;
    swept_orphans := 0;
    swept_bytes := 0;

    if method = 'POST' then
    begin
        maintenance := f_upload_manager.run_maintenance(true, swept_expired,
            swept_orphans, swept_bytes);
        f_logger.info(Format(
            'Upload session maintenance triggered by %s: swept %d expired session(s) and %d orphan part file(s), reclaimed %d byte(s), %d active session(s) remain.',
            [context.username, swept_expired, swept_orphans, swept_bytes,
            maintenance.active_sessions]));
    end
    else
    begin
        maintenance := f_upload_manager.get_maintenance_status;
    end;

    json := TJSONObject.Create;
    try
        json.Add('ok', true);
        json.Add('retention_days', f_config.upload_session_retention_days);
        json.Add('retention_seconds', maintenance.retention_seconds);
        json.Add('active_sessions', maintenance.active_sessions);
        json.Add('active_received_bytes', maintenance.active_received_bytes);
        json.Add('expired_cleaned_total', maintenance.expired_cleaned_total);
        json.Add('corrupt_cleaned_total', maintenance.corrupt_cleaned_total);
        json.Add('cancelled_total', maintenance.cancelled_total);
        json.Add('orphan_parts_cleaned_total',
            maintenance.orphan_parts_cleaned_total);
        json.Add('reclaimed_bytes_total', maintenance.reclaimed_bytes_total);
        json.Add('last_cleanup_unix', maintenance.last_cleanup_unix);

        if method = 'POST' then
        begin
            json.Add('swept_expired', swept_expired);
            json.Add('swept_orphan_parts', swept_orphans);
            json.Add('swept_reclaimed_bytes', swept_bytes);
        end;

        send_json(response, 200, json.AsJSON);
    finally
        json.Free;
    end;
end;

procedure Tnc_http_server.handle_files_list(var request : TFPHTTPConnectionRequest;
    var response : TFPHTTPConnectionResponse; request_id : string;
    const context : Tnc_auth_context);
var
    after_path : string;
    entries : Tnc_file_entries;
    file_item : TJSONObject;
    files_json : TJSONArray;
    has_more : Boolean;
    include_hash : Boolean;
    index : Integer;
    json : TJSONObject;
    limit : Integer;
    next_after : string;
    offset : Integer;
    read_roots : TStringList;
    read_roots_json : TJSONArray;
    total_count : Integer;
    use_after : Boolean;
    write_roots : TStringList;
    write_roots_json : TJSONArray;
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
    use_after := nc_listing_after_query(request, after_path);
    read_roots := TStringList.Create;
    write_roots := TStringList.Create;
    read_roots_json := TJSONArray.Create;
    write_roots_json := TJSONArray.Create;
    files_json := TJSONArray.Create;
    json := TJSONObject.Create;
    try
        nc_auth_read_roots(context, read_roots);
        nc_auth_write_roots(context, write_roots);

        if use_after then
        begin
            entries := f_library.list_file_entries_after(after_path, limit,
                f_config.max_list_entries, include_hash, read_roots,
                total_count, next_after, has_more);
        end
        else
        begin
            entries := f_library.list_file_entries_filtered(offset, limit,
                f_config.max_list_entries, include_hash, read_roots,
                total_count);
        end;

        for index := 0 to read_roots.Count - 1 do
        begin
            read_roots_json.Add(read_roots[index]);
        end;

        for index := 0 to write_roots.Count - 1 do
        begin
            write_roots_json.Add(write_roots[index]);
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

        if use_after then
        begin
            json.Add('after', after_path);
            json.Add('next_after', next_after);
            json.Add('has_more', has_more);
        end
        else
        begin
            json.Add('offset', offset);
        end;

        json.Add('limit', limit);
        json.Add('total', total_count);
        json.Add('sync_scope_version', 1);
        json.Add('read_roots', read_roots_json);
        read_roots_json := nil;
        json.Add('write_roots', write_roots_json);
        write_roots_json := nil;
        json.Add('files', files_json);
        files_json := nil;
        send_json(response, 200, json.AsJSON);
    finally
        read_roots_json.Free;
        write_roots_json.Free;
        files_json.Free;
        json.Free;
        read_roots.Free;
        write_roots.Free;
    end;
end;

procedure Tnc_http_server.handle_directories_list(
    var request : TFPHTTPConnectionRequest;
    var response : TFPHTTPConnectionResponse; request_id : string;
    const context : Tnc_auth_context);
var
    after_path : string;
    directories : Tnc_directory_entries;
    directories_json : TJSONArray;
    directory_item : TJSONObject;
    has_more : Boolean;
    index : Integer;
    json : TJSONObject;
    limit : Integer;
    next_after : string;
    offset : Integer;
    read_roots : TStringList;
    total_count : Integer;
    use_after : Boolean;
begin
    if UpperCase(request.Method) <> 'GET' then
    begin
        send_method_not_allowed(response, 'GET', request_id);
        exit;
    end;

    offset := nc_query_integer(request, 'offset', 0, 0, MaxInt);
    limit := nc_query_integer(request, 'limit', 200, 1, 1000);
    use_after := nc_listing_after_query(request, after_path);
    read_roots := TStringList.Create;
    try
        nc_auth_read_roots(context, read_roots);

        if use_after then
        begin
            directories := f_library.list_directory_entries_after(after_path,
                limit, f_config.max_list_entries, read_roots, total_count,
                next_after, has_more);
        end
        else
        begin
            directories := f_library.list_directory_entries_filtered(offset,
                limit, f_config.max_list_entries, read_roots, total_count);
        end;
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

        if use_after then
        begin
            json.Add('after', after_path);
            json.Add('next_after', next_after);
            json.Add('has_more', has_more);
        end
        else
        begin
            json.Add('offset', offset);
        end;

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

procedure Tnc_http_server.handle_directory_delete(
    var request : TFPHTTPConnectionRequest;
    var response : TFPHTTPConnectionResponse; request_id : string;
    const context : Tnc_auth_context);
var
    deleted_directories : Integer;
    deleted_files : Integer;
    guard : Tnc_request_auth_guard;
    json : TJSONObject;
    normalized_path : string;
    raw_recursive : string;
    recursive : Boolean;
begin
    if UpperCase(request.Method) <> 'DELETE' then
    begin
        send_method_not_allowed(response, 'DELETE', request_id);
        exit;
    end;

    normalized_path := normalized_request_path(request, 'path');
    require_path_access(context, normalized_path, true);
    raw_recursive := LowerCase(Trim(request.QueryFields.Values['recursive']));

    if (raw_recursive = '') or (raw_recursive = '0') or
        (raw_recursive = 'false') then
    begin
        recursive := false;
    end
    else if (raw_recursive = '1') or (raw_recursive = 'true') then
    begin
        recursive := true;
    end
    else
    begin
        nc_raise_error(nc_error_bad_request,
            'Query parameter recursive must be 0, 1, true, or false.', 400);
    end;

    deleted_files := 0;
    deleted_directories := 0;

    if recursive then
    begin
        guard := Tnc_request_auth_guard.create(context);
        try
            f_library.delete_live_directory_recursive(normalized_path,
                f_config.max_list_entries, @guard.require_write,
                deleted_files, deleted_directories);
        finally
            guard.Free;
        end;
    end
    else
    begin
        f_library.delete_live_directory(normalized_path);
    end;

    json := TJSONObject.Create;
    try
        json.Add('ok', true);
        json.Add('path', normalized_path);
        json.Add('deleted', true);

        if recursive then
        begin
            json.Add('recursive', true);
            json.Add('deleted_files', deleted_files);
            json.Add('deleted_directories', deleted_directories);
        end;

        send_json(response, 200, json.AsJSON);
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
            content_hash := f_library.stream_hash(normalized_path, stream);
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
        raw_if_match := Trim(request.GetFieldByName('If-Match'));
        raw_if_none_match := Trim(request.GetFieldByName('If-None-Match'));

        if raw_if_none_match <> '' then
        begin
            nc_raise_error(nc_error_bad_request,
                'If-None-Match is not supported for file deletion.', 400);
        end;

        current_hash := '';

        if raw_if_match <> '' then
        begin
            if (Length(raw_if_match) >= 2) and
                SameText(Copy(raw_if_match, 1, 2), 'W/') then
            begin
                nc_raise_error(nc_error_bad_request,
                    'Weak entity tags are not supported in If-Match.', 400);
            end;

            current_hash := LowerCase(nc_strip_etag(raw_if_match));

            if (current_hash <> '*') and
                (not nc_is_sha256_hex(current_hash)) then
            begin
                nc_raise_error(nc_error_bad_request,
                    'If-Match must contain a hexadecimal SHA-256 value or *.',
                    400);
            end;
        end;

        trash_id := f_library.delete_live_file_to_trash(normalized_path,
            current_hash);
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
        content_hash := f_library.stream_hash(normalized_path, stream);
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
    expected_hash : string;
    field_hash : string;
    json : TJSONObject;
    moved_file_id : string;
    moved_hash : string;
    moved_size : Int64;
    raw_if_match : string;
    raw_if_none_match : string;
    source_path : string;
    target_path : string;
begin
    if (UpperCase(request.Method) <> 'POST') then
    begin
        send_method_not_allowed(response, 'POST', request_id);
        exit;
    end;

    raw_if_match := Trim(request.GetFieldByName('If-Match'));
    raw_if_none_match := Trim(request.GetFieldByName('If-None-Match'));

    if raw_if_none_match <> '' then
    begin
        nc_raise_error(nc_error_bad_request,
            'If-None-Match is not supported for file move.', 400);
    end;

    expected_hash := '';

    if raw_if_match <> '' then
    begin
        if (Length(raw_if_match) >= 2) and
            SameText(Copy(raw_if_match, 1, 2), 'W/') then
        begin
            nc_raise_error(nc_error_bad_request,
                'Weak entity tags are not supported in If-Match.', 400);
        end;

        expected_hash := LowerCase(nc_strip_etag(raw_if_match));

        if (expected_hash <> '*') and
            (not nc_is_sha256_hex(expected_hash)) then
        begin
            nc_raise_error(nc_error_bad_request,
                'If-Match must contain a hexadecimal SHA-256 value or *.',
                400);
        end;
    end;

    field_hash := LowerCase(Trim(
        request.ContentFields.Values['expected_source_hash']));

    if field_hash = '' then
    begin
        field_hash := LowerCase(Trim(
            request.QueryFields.Values['expected_source_hash']));
    end;

    if field_hash <> '' then
    begin
        if (field_hash <> '*') and (not nc_is_sha256_hex(field_hash)) then
        begin
            nc_raise_error(nc_error_bad_request,
                'expected_source_hash must contain a hexadecimal SHA-256 value or *.',
                400);
        end;

        if (expected_hash <> '') and (expected_hash <> field_hash) then
        begin
            nc_raise_error(nc_error_bad_request,
                'If-Match and expected_source_hash do not match.', 400);
        end;

        expected_hash := field_hash;
    end;

    source_path := normalized_request_path(request, 'source_path', true);
    target_path := normalized_request_path(request, 'target_path', true);
    require_path_access(context, source_path, true);
    require_path_access(context, target_path, true);
    f_library.move_live_file_checked(source_path, target_path, expected_hash,
        moved_size, moved_hash, moved_file_id);
    json := TJSONObject.Create;
    try
        json.Add('ok', true);
        json.Add('source_path', source_path);
        json.Add('target_path', target_path);
        json.Add('size', moved_size);
        json.Add('sha256', moved_hash);

        if moved_file_id <> '' then
        begin
            json.Add('file_id', moved_file_id);
        end;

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
            client_address(request), session_token, context);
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
    deleted_directories : Integer;
    deleted_files : Integer;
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
        if request.ContentFields.Values['recursive'] = '1' then
        begin
            with Tnc_request_auth_guard.create(context) do
            try
                f_library.delete_live_directory_recursive(normalized_path,
                    f_config.max_list_entries, @require_write,
                    deleted_files, deleted_directories);
            finally
                Free;
            end;
        end
        else
        begin
            f_library.delete_live_directory(normalized_path);
        end;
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

procedure Tnc_http_server.handle_web_trash(
    var request : TFPHTTPConnectionRequest;
    var response : TFPHTTPConnectionResponse;
    const context : Tnc_auth_context);
var
    all_entries : Tnc_trash_entries;
    index : Integer;
    lang : string;
    message : string;
    raw_restored : string;
    restored_path : string;
    visible_count : Integer;
    visible_entries : Tnc_trash_entries;
begin
    lang := nc_web_lang(request, f_config);

    if UpperCase(request.Method) <> 'GET' then
    begin
        response.CustomHeaders.Values['Allow'] := 'GET';
        send_web_error(response, 405, 'Method not allowed.', lang);
        exit;
    end;

    restored_path := '';
    raw_restored := Trim(request.QueryFields.Values['restored']);

    if (raw_restored <> '') and
        (nc_check_relative_path(raw_restored, restored_path, message) =
        nc_path_ok) and
        nc_auth_path_allowed(context, restored_path, false) then
    begin
    end
    else
    begin
        restored_path := '';
    end;

    all_entries := f_library.list_trash_entries(f_config.max_list_entries);
    SetLength(visible_entries, Length(all_entries));
    visible_count := 0;

    for index := 0 to Length(all_entries) - 1 do
    begin
        if nc_auth_path_allowed(context, all_entries[index].relative_path,
            false) then
        begin
            visible_entries[visible_count] := all_entries[index];
            Inc(visible_count);
        end;
    end;

    SetLength(visible_entries, visible_count);
    send_html(response, 200, nc_render_trash_page(lang, visible_entries,
        restored_path, context));
end;

procedure Tnc_http_server.handle_web_trash_restore(
    var request : TFPHTTPConnectionRequest;
    var response : TFPHTTPConnectionResponse;
    const context : Tnc_auth_context);
var
    entry : Tnc_trash_entry;
    lang : string;
    restored_path : string;
    trash_id : string;
begin
    lang := nc_web_lang(request, f_config);

    if UpperCase(request.Method) <> 'POST' then
    begin
        response.CustomHeaders.Values['Allow'] := 'POST';
        send_web_error(response, 405, 'Method not allowed.', lang);
        exit;
    end;

    require_csrf(request, context);
    trash_id := Trim(request.ContentFields.Values['trash_id']);

    if (not f_library.get_trash_entry(trash_id, entry)) or
        (not nc_auth_path_allowed(context, entry.relative_path, false)) then
    begin
        nc_raise_error(nc_error_not_found, 'Trash item not found.', 404);
    end;

    require_path_access(context, entry.relative_path, true);
    restored_path := f_library.restore_trash_entry(trash_id);
    f_logger.info('Web trash restore by ' + context.username + ': ' +
        restored_path);
    redirect_see_other(response, '/web/trash?lang=' + HTTPEncode(lang) +
        '&restored=' + HTTPEncode(restored_path));
end;

procedure Tnc_http_server.handle_web_devices(
    var request : TFPHTTPConnectionRequest;
    var response : TFPHTTPConnectionResponse;
    const context : Tnc_auth_context);
var
    devices : Tnc_auth_device_infos;
    lang : string;
    notice_kind : string;
begin
    lang := nc_web_lang(request, f_config);

    if UpperCase(request.Method) <> 'GET' then
    begin
        response.CustomHeaders.Values['Allow'] := 'GET';
        send_web_error(response, 405, 'Method not allowed.', lang);
        exit;
    end;

    notice_kind := '';

    if request.QueryFields.Values['saved'] = '1' then
    begin
        notice_kind := 'saved';
    end
    else if request.QueryFields.Values['revoked'] = '1' then
    begin
        notice_kind := 'revoked';
    end;

    devices := f_auth.list_devices(context, context.username);
    send_html(response, 200, nc_render_devices_page(lang, devices,
        notice_kind, context));
end;

procedure Tnc_http_server.handle_web_device_rename(
    var request : TFPHTTPConnectionRequest;
    var response : TFPHTTPConnectionResponse;
    const context : Tnc_auth_context);
var
    device_id : string;
    device_name : string;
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
    device_id := LowerCase(Trim(request.ContentFields.Values['device_id']));
    device_name := Trim(request.ContentFields.Values['device_name']);
    f_auth.rename_device(context, context.username, device_id, device_name);
    f_logger.info('Web device renamed by ' + context.username + ': ' +
        device_id);
    redirect_see_other(response, '/web/devices?lang=' + HTTPEncode(lang) +
        '&saved=1');
end;

procedure Tnc_http_server.handle_web_device_revoke(
    var request : TFPHTTPConnectionRequest;
    var response : TFPHTTPConnectionResponse;
    const context : Tnc_auth_context);
var
    device_id : string;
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
    device_id := LowerCase(Trim(request.ContentFields.Values['device_id']));

    if f_auth.revoke_device_by_id(context, context.username, device_id) then
    begin
        f_logger.info('Web device revoked by ' + context.username + ': ' +
            device_id);
    end;

    if (context.device_id <> '') and SameText(device_id, context.device_id) then
    begin
        clear_session_cookie(response);
        redirect_see_other(response, '/web/login?lang=' + HTTPEncode(lang));
        exit;
    end;

    redirect_see_other(response, '/web/devices?lang=' + HTTPEncode(lang) +
        '&revoked=1');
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
    devices : Tnc_auth_device_infos;
    lang : string;
    notice_kind : string;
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
    notice_kind := '';

    if request.QueryFields.Values['revoked'] = '1' then
    begin
        notice_kind := 'revoked';
    end;

    devices := f_auth.list_devices(context, user_info.username);
    send_html(response, 200, nc_render_user_edit_page(lang, user_info,
        devices, notice_kind, context));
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

procedure Tnc_http_server.handle_web_admin_device_revoke(
    var request : TFPHTTPConnectionRequest;
    var response : TFPHTTPConnectionResponse;
    const context : Tnc_auth_context);
var
    device_id : string;
    lang : string;
    user_info : Tnc_auth_user_info;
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
    username := Trim(request.ContentFields.Values['username']);
    device_id := LowerCase(Trim(request.ContentFields.Values['device_id']));

    if not f_auth.get_user(username, user_info) then
    begin
        nc_raise_error(nc_error_not_found, 'User not found.', 404);
    end;

    require_config_admin_mutable(user_info.username);

    if f_auth.revoke_device_by_id(context, user_info.username, device_id) then
    begin
        f_logger.info('Admin ' + context.username + ' revoked device ' +
            device_id + ' of user ' + user_info.username);
    end;

    redirect_see_other(response, '/web/admin/users/edit?lang=' +
        HTTPEncode(lang) + '&username=' + HTTPEncode(user_info.username) +
        '&revoked=1');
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
        if Assigned(f_ready_notifier) and (not f_ready_notifier()) then
        begin
            raise Exception.Create('Server readiness publication failed.');
        end;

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
            else if (path = '/api/v1/auth/devices') then
            begin
                handle_devices_list(request, response, request_id, context);
            end
            else if (path = '/api/v1/auth/devices/rename') then
            begin
                handle_devices_rename(request, response, request_id, context);
            end
            else if (path = '/api/v1/auth/devices/revoke') then
            begin
                handle_devices_revoke(request, response, request_id, context);
            end
            else if (path = '/api/v1/path/validate') then
            begin
                handle_path_validate(request, response, request_id);
            end
            else if (path = '/api/v1/changes') then
            begin
                handle_changes(request, response, request_id, context);
            end
            else if (path = '/api/v1/tombstones') then
            begin
                handle_tombstones_list(request, response, request_id, context);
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
            else if (path = '/api/v1/uploads/maintenance') then
            begin
                handle_upload_maintenance(request, response, request_id,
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
            else if (path = '/api/v1/directories') then
            begin
                handle_directory_delete(request, response, request_id,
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
            else if (path = '/web/trash') then
            begin
                handle_web_trash(request, response, context);
            end
            else if (path = '/web/trash/restore') then
            begin
                handle_web_trash_restore(request, response, context);
            end
            else if (path = '/web/devices') then
            begin
                handle_web_devices(request, response, context);
            end
            else if (path = '/web/devices/rename') then
            begin
                handle_web_device_rename(request, response, context);
            end
            else if (path = '/web/devices/revoke') then
            begin
                handle_web_device_revoke(request, response, context);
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
            else if (path = '/web/admin/users/devices/revoke') then
            begin
                handle_web_admin_device_revoke(request, response, context);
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
    f_listener_error := '';
    f_ready_file := '';
    f_ready_lock := TCriticalSection.Create;
    f_stop_query := nil;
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
    f_ready_lock.Free;
    inherited Destroy;
end;

function Tnc_server_app.publish_readiness : Boolean;
var
    ready_file : string;
    ready_parent : string;
begin
    result := true;
    f_ready_lock.Acquire;
    try
        if f_listener_error <> '' then
        begin
            result := false;
            exit;
        end;

        if f_ready_file = '' then
        begin
            exit;
        end;

        ready_file := f_ready_file;
        ready_parent := ExtractFileDir(ready_file);

        try
            if ready_parent <> '' then
            begin
                nc_ensure_directory(ready_parent);
            end;

            nc_write_string_file_atomic(ready_file, ready_parent,
                RawByteString('ready' + LineEnding));
            f_ready_file := '';
        except
            on err : Exception do
            begin
                f_listener_error :=
                    'Could not publish server readiness: ' + err.Message;
                f_logger.error(f_listener_error);
                result := false;
            end;
        end;
    finally
        f_ready_lock.Release;
    end;
end;

procedure Tnc_server_app.server_accept_idle(sender : TObject);
var
    swept_bytes : Int64;
    swept_expired : Int64;
    swept_orphans : Int64;
    swept_tombstones : Int64;
    upload_maintenance : Tnc_upload_maintenance_status;
begin
    if not publish_readiness then
    begin
        f_server.Active := false;
        exit;
    end;

    if Assigned(f_stop_query) and f_stop_query() and
        Assigned(f_server) and f_server.Active then
    begin
        f_logger.info('Shutdown requested; stopping the HTTP listener.');
        f_server.Active := false;
    end;

    try
        f_library.flush_hash_index(true);
    except
        on err : Exception do
        begin
            f_logger.warn('Unable to save the file hash index: ' + err.Message);
        end;
    end;

    try
        f_library.flush_tombstones(true);
        f_library.run_tombstone_maintenance(false, swept_tombstones);

        if swept_tombstones > 0 then
        begin
            f_logger.info(Format(
                'Periodic tombstone maintenance swept %d expired tombstone(s).',
                [swept_tombstones]));
        end;
    except
        on err : Exception do
        begin
            f_logger.warn('Unable to maintain path tombstones: ' + err.Message);
        end;
    end;

    if Assigned(f_upload_manager) then
    begin
        try
            upload_maintenance := f_upload_manager.run_maintenance(false,
                swept_expired, swept_orphans, swept_bytes);

            if (swept_expired > 0) or (swept_orphans > 0) then
            begin
                f_logger.info(Format(
                    'Periodic upload maintenance reclaimed %d byte(s) (%d expired session(s), %d orphan part file(s); %d active session(s) remain).',
                    [swept_bytes, swept_expired, swept_orphans,
                    upload_maintenance.active_sessions]));
            end;
        except
            on err : Exception do
            begin
                f_logger.warn('Unable to clean expired upload sessions: ' +
                    err.Message);
            end;
        end;
    end;
end;

{$IFDEF LINUX}
function nc_server_tls_version : string;
var
    index : Integer;
begin
    { FPC 3.2.2 appends each entry to ".so" for both libssl and libcrypto. }
    for index := Low(DLLVersions) to High(DLLVersions) do
    begin
        DLLVersions[index] := '.3';
    end;

    if not InitSSLInterface then
    begin
        raise Exception.Create('Built-in HTTPS requires libssl.so.3 and libcrypto.so.3.');
    end;

    result := OpenSSLGetVersion(0);
    if Pos('OpenSSL 3.', result) <> 1 then
    begin
        raise Exception.Create('Built-in HTTPS requires OpenSSL 3; loaded: ' + result);
    end;
end;
{$ENDIF}

procedure Tnc_server_app.start(config_path : string;
    stop_query : Tnc_stop_query; ready_file : string);
var
    listener_error : string;
    upload_maintenance : Tnc_upload_maintenance_status;
    users_file_existed : Boolean;
    users_path : string;
begin
    f_stop_query := stop_query;
    f_ready_file := Trim(ready_file);

    if f_ready_file <> '' then
    begin
        f_ready_file := ExpandFileName(f_ready_file);
    end;

    f_config := Tnc_server_config.create;
    f_config.load_from_file(config_path);
    f_logger := Tnc_logger.create(f_config.log_file);
    {$IFDEF LINUX}
    if f_config.use_https then
    begin
        f_logger.info('Built-in HTTPS runtime: ' + nc_server_tls_version);
    end;
    {$ENDIF}
    f_library := Tnc_file_library.create(f_config.library_path);
    f_library.default_version_count := f_config.default_version_count;
    f_library.tombstone_retention_days := f_config.tombstone_retention_days;
    f_library.initialize;
    { Keep Web multipart temporary files private to the library and on the
      same volume; each request deletes its own files. }
    TRequest.DefaultRequestUploadDir := IncludeTrailingPathDelimiter(
        f_library.tmp_path);
    f_change_journal := Tnc_change_journal.create(f_library.meta_path,
        f_library.tmp_path);
    f_change_journal.initialize;
    f_library.on_change := @f_change_journal.library_changed;
    f_upload_manager := Tnc_upload_manager.create(f_library,
        f_config.max_file_bytes, f_config.max_chunk_bytes,
        Int64(f_config.upload_session_retention_days) * 24 * 60 * 60);
    f_upload_manager.initialize;
    upload_maintenance := f_upload_manager.get_maintenance_status;

    if (upload_maintenance.expired_cleaned_total > 0) or
        (upload_maintenance.corrupt_cleaned_total > 0) or
        (upload_maintenance.orphan_parts_cleaned_total > 0) then
    begin
        f_logger.info(Format(
            'Startup upload maintenance reclaimed %d byte(s) (%d expired, %d invalid, %d orphan part file(s); %d active session(s) restored).',
            [upload_maintenance.reclaimed_bytes_total,
            upload_maintenance.expired_cleaned_total,
            upload_maintenance.corrupt_cleaned_total,
            upload_maintenance.orphan_parts_cleaned_total,
            upload_maintenance.active_sessions]));
    end;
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
    f_server.ready_notifier := @publish_readiness;
    f_server.stop_query := f_stop_query;
    f_server.Address := f_config.address;
    f_server.Port := f_config.port;
    f_server.Threaded := true;
    f_server.AcceptIdleTimeout := 1000;
    f_server.OnAcceptIdle := @server_accept_idle;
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

    f_ready_lock.Acquire;
    try
        listener_error := f_listener_error;
    finally
        f_ready_lock.Release;
    end;

    if listener_error <> '' then
    begin
        raise Exception.Create(listener_error);
    end;

    f_logger.info('The Lazync HTTP listener has stopped.');
end;

procedure Tnc_server_app.write_example_config(config_path : string;
    library_path : string; log_file : string; reverse_proxy : Boolean);
var
    config : Tnc_server_config;
begin
    config := Tnc_server_config.create;
    try
        if Trim(library_path) <> '' then
        begin
            config.library_path := ExpandFileName(library_path);
        end;

        if Trim(log_file) <> '' then
        begin
            config.log_file := ExpandFileName(log_file);
        end;

        if reverse_proxy then
        begin
            config.address := '127.0.0.1';
            config.use_https := false;
            config.web_secure_cookie := true;
            config.trusted_proxies := '127.0.0.1';
        end;

        config.write_example(config_path);
    finally
        config.Free;
    end;
end;

end.
