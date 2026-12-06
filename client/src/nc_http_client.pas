unit nc_http_client;

{$mode objfpc}{$H+}

interface

uses
    Classes;

type
    Tnc_http_result = record
        ok : Boolean;
        status_code : Integer;
        body : RawByteString;
        error_code : string;
        error_message : string;
        connection_failure : Boolean;
        etag : string;
        content_range : string;
        content_length : Int64;
        reused_connection : Boolean;
        certificate_sha256 : string;
        certificate_subject : string;
        certificate_issuer : string;
        certificate_info : string;
    end;

    Tnc_http_client = class
    private
        f_session_token : string;
        f_ca_file : string;
        f_certificate_pin_sha256 : string;
        f_connect_count : Integer;
        f_connection_key : string;
        f_http : TObject;
        f_max_response_bytes : Int64;
        f_proxy_url : string;
        f_user_agent : string;
        function ensure_http_session(connection_key : string) : TObject;
        function execute_request(method : string; url : string;
            input_stream : TStream; expected_current_hash : string;
            timeout_ms : Integer; contains_credentials : Boolean = false;
            response_target : TStream = nil;
            response_limit : Int64 = -1; range_start : Int64 = -1;
            expected_response_hash : string = '';
            range_length : Int64 = -1;
            mime_type : string = '') : Tnc_http_result;
        function find_ca_file : string;
        procedure apply_socket_timeouts(sender : TObject);
    public
        constructor create;
        destructor destroy; override;
        procedure close_connection;
        function get_text(url : string; timeout_ms : Integer) : Tnc_http_result;
        function delete_text(url : string; expected_current_hash : string;
            timeout_ms : Integer) : Tnc_http_result;
        function probe_certificate(url : string;
            timeout_ms : Integer) : Tnc_http_result;
        function get_stream(url : string; output_stream : TStream;
            max_response_bytes : Int64;
            timeout_ms : Integer) : Tnc_http_result;
        { Requests exactly range_length bytes starting at range_start of the
          file version named by expected_content_hash and appends them to
          output_stream. On a connection failure after a matching 206
          response, the bytes already received are kept. }
        function get_stream_range(url : string; output_stream : TStream;
            range_start : Int64; range_length : Int64;
            expected_content_hash : string;
            timeout_ms : Integer) : Tnc_http_result;
        function post_json(url : string; content : RawByteString;
            timeout_ms : Integer) : Tnc_http_result;
        function post_form(url : string; content : RawByteString;
            expected_current_hash : string;
            timeout_ms : Integer) : Tnc_http_result;
        function put_stream(url : string; input_stream : TStream;
            content_hash : string; expected_current_hash : string;
            timeout_ms : Integer) : Tnc_http_result;
        function put_chunk(url : string; input_stream : TStream;
            content_hash : string; timeout_ms : Integer) : Tnc_http_result;

        property session_token : string read f_session_token
            write f_session_token;
        property ca_file : string read f_ca_file write f_ca_file;
        property certificate_pin_sha256 : string
            read f_certificate_pin_sha256 write f_certificate_pin_sha256;
        property max_response_bytes : Int64 read f_max_response_bytes
            write f_max_response_bytes;
        property proxy_url : string read f_proxy_url write f_proxy_url;
        property user_agent : string read f_user_agent write f_user_agent;
        property connect_count : Integer read f_connect_count;
    end;

function nc_url_allows_credentials(url : string) : Boolean;
function nc_http_status_is_connection_failure(status_code : Integer) : Boolean;
function nc_http_result_needs_certificate_probe(
    const value : Tnc_http_result) : Boolean;

implementation

uses
    SysUtils,
    blcksock,
    synautil,
    synsock,
    httpsend,
    nc_hash,
    nc_system_trust,
    ssl_openssl3,
    ssl_openssl3_lib;

const
    { Bounds TCP connect and each TLS handshake step; without it a server
      that accepts the connection but never answers blocks indefinitely. }
    nc_http_connect_timeout_ms = 15000;
    nc_max_http_text_response_bytes = 8388608;
    nc_max_http_file_response_bytes = Int64(2000000000000);

type
    Tnc_http_response_limit_error = class(Exception);

    Tnc_limited_memory_stream = class(TMemoryStream)
    private
        f_http : THTTPSend;
        f_max_size : Int64;
    public
        constructor create(max_size : Int64);
        function Write(const buffer; count : LongInt) : LongInt; override;
        property http : THTTPSend read f_http write f_http;
    end;

    Tnc_limited_output_stream = class(TStream)
    private
        f_http : THTTPSend;
        f_max_size : Int64;
        f_stream : TStream;
        f_written : Int64;
    protected
        function GetSize : Int64; override;
    public
        constructor create(stream : TStream; max_size : Int64);
        procedure reset_written;
        function Read(var buffer; count : LongInt) : LongInt; override;
        function Seek(const offset : Int64;
            origin : TSeekOrigin) : Int64; override;
        function Write(const buffer; count : LongInt) : LongInt; override;
        property http : THTTPSend read f_http write f_http;
    end;

function nc_http_status_line_received(http : THTTPSend) : Boolean;
begin
    result := Assigned(http) and (http.Headers.Count > 0) and
        (Copy(UpperCase(http.Headers[0]), 1, 5) = 'HTTP/');
end;

procedure nc_reset_http_result(out value : Tnc_http_result);
begin
    value.ok := false;
    value.status_code := 0;
    value.body := '';
    value.error_code := '';
    value.error_message := '';
    value.connection_failure := false;
    value.etag := '';
    value.content_range := '';
    value.content_length := -1;
    value.reused_connection := false;
    value.certificate_sha256 := '';
    value.certificate_subject := '';
    value.certificate_issuer := '';
    value.certificate_info := '';
end;

function nc_http_header_value(headers : TStrings; name : string) : string;
var
    index : Integer;
    prefix : string;
begin
    result := '';
    prefix := LowerCase(name) + ':';

    for index := 0 to headers.Count - 1 do
    begin
        if Copy(LowerCase(headers[index]), 1, Length(prefix)) = prefix then
        begin
            result := Trim(Copy(headers[index], Length(prefix) + 1,
                MaxInt));
            exit;
        end;
    end;
end;

function nc_normalize_http_etag(value : string) : string;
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

    result := LowerCase(result);
end;

function nc_http_status_is_connection_failure(status_code : Integer) : Boolean;
begin
    result := (status_code >= 500) and (status_code <= 599);
end;

function nc_http_result_needs_certificate_probe(
    const value : Tnc_http_result) : Boolean;
begin
    result := value.connection_failure and (value.status_code = 0) and
        ((value.error_code = 'tls_ca_missing') or
        (value.error_code = 'tls_ca_not_found') or
        (value.error_code = 'tls_trust_store_error') or
        (value.error_code = 'tls_certificate_untrusted') or
        (value.error_code = 'tls_certificate_changed'));
end;

constructor Tnc_limited_memory_stream.create(max_size : Int64);
begin
    inherited Create;
    f_http := nil;
    f_max_size := max_size;
end;

function Tnc_limited_memory_stream.Write(const buffer; count : LongInt) : LongInt;
begin
    if Assigned(f_http) and (not nc_http_status_line_received(f_http)) then
    begin
        result := count;
        exit;
    end;

    if (count < 0) or (count > f_max_size) or
        (Position > f_max_size - count) then
    begin
        raise Tnc_http_response_limit_error.Create(
            'HTTP response exceeds the allowed size.');
    end;

    result := inherited Write(buffer, count);
end;

constructor Tnc_limited_output_stream.create(stream : TStream;
    max_size : Int64);
begin
    inherited Create;
    f_http := nil;
    f_stream := stream;
    f_max_size := max_size;
    f_written := 0;
end;

procedure Tnc_limited_output_stream.reset_written;
begin
    f_written := 0;
end;

function Tnc_limited_output_stream.GetSize : Int64;
begin
    result := f_stream.Size;
end;

function Tnc_limited_output_stream.Read(var buffer;
    count : LongInt) : LongInt;
begin
    result := f_stream.Read(buffer, count);
end;

function Tnc_limited_output_stream.Seek(const offset : Int64;
    origin : TSeekOrigin) : Int64;
begin
    result := f_stream.Seek(offset, origin);
end;

function Tnc_limited_output_stream.Write(const buffer;
    count : LongInt) : LongInt;
begin
    if Assigned(f_http) and (not nc_http_status_line_received(f_http)) then
    begin
        result := count;
        exit;
    end;

    if (count < 0) or (count > f_max_size) or
        (f_written > f_max_size - count) then
    begin
        raise Tnc_http_response_limit_error.Create(
            'HTTP response exceeds the allowed size.');
    end;

    result := f_stream.Write(buffer, count);
    Inc(f_written, result);
end;

function nc_is_loopback_host(host : string) : Boolean;
begin
    host := LowerCase(Trim(host));

    if (Length(host) >= 2) and (host[1] = '[') and
        (host[Length(host)] = ']') then
    begin
        host := Copy(host, 2, Length(host) - 2);
    end;

    result := (host = 'localhost') or (host = '::1') or
        (host = '127.0.0.1');
end;

function nc_http_url_syntax_valid(url : string) : Boolean;
var
    authority : string;
    authority_end : Integer;
    authority_start : Integer;
    close_bracket : Integer;
    index : Integer;
    scheme_end : Integer;
begin
    url := Trim(url);
    result := false;

    if (url = '') or (Length(url) > 16384) then
    begin
        exit;
    end;

    for index := 1 to Length(url) do
    begin
        if (Ord(url[index]) <= 32) or (Ord(url[index]) = 127) or
            (url[index] = '\') then
        begin
            exit;
        end;
    end;

    if Pos('#', url) > 0 then
    begin
        exit;
    end;

    scheme_end := Pos('://', url);

    if (scheme_end <= 1) then
    begin
        exit;
    end;

    authority_start := scheme_end + 3;
    authority_end := Length(url) + 1;

    for index := authority_start to Length(url) do
    begin
        if url[index] in ['/', '?', '#'] then
        begin
            authority_end := index;
            break;
        end;
    end;

    authority := Copy(url, authority_start,
        authority_end - authority_start);

    if (authority = '') or (Pos('@', authority) > 0) then
    begin
        exit;
    end;

    if (authority[1] = '[') then
    begin
        close_bracket := Pos(']', authority);

        if (close_bracket <= 2) or
            ((close_bracket < Length(authority)) and
            (authority[close_bracket + 1] <> ':')) then
        begin
            exit;
        end;
    end
    else
    begin
        close_bracket := Pos(':', authority);

        if (close_bracket = 1) or
            ((close_bracket > 0) and
            (Pos(':', Copy(authority, close_bracket + 1, MaxInt)) > 0)) then
        begin
            exit;
        end;
    end;

    result := true;
end;

function nc_parsed_http_url_valid(url : string; protocol : string;
    user : string; password : string; host : string; port : string;
    uri : string) : Boolean;
var
    index : Integer;
    port_number : Integer;
begin
    result := false;
    protocol := LowerCase(protocol);

    if (not nc_http_url_syntax_valid(url)) or
        ((protocol <> 'http') and (protocol <> 'https')) or
        (host = '') or (Length(host) > 253) or (uri = '') or
        (user <> '') or (password <> '') or
        (not TryStrToInt(port, port_number)) or
        (port_number < 1) or (port_number > 65535) then
    begin
        exit;
    end;

    for index := 1 to Length(host) do
    begin
        if (Ord(host[index]) <= 32) or
            (Pos(host[index], '/\?#@[]') > 0) then
        begin
            exit;
        end;
    end;

    result := true;
end;

function nc_url_allows_credentials(url : string) : Boolean;
var
    host : string;
    parameter : string;
    password : string;
    path : string;
    port : string;
    protocol : string;
    uri : string;
    user : string;
begin
    protocol := '';
    user := '';
    password := '';
    host := '';
    port := '';
    path := '';
    parameter := '';
    uri := ParseURL(Trim(url), protocol, user, password, host, port, path,
        parameter);
    protocol := LowerCase(protocol);
    result := nc_parsed_http_url_valid(url, protocol, user, password, host,
        port, uri) and ((protocol = 'https') or
        ((protocol = 'http') and nc_is_loopback_host(host)));
end;

constructor Tnc_http_client.create;
begin
    inherited Create;
    f_session_token := '';
    f_ca_file := '';
    f_certificate_pin_sha256 := '';
    f_connect_count := 0;
    f_connection_key := '';
    f_http := nil;
    f_max_response_bytes := nc_max_http_text_response_bytes;
    f_proxy_url := '';
    f_user_agent := 'Lazync Client';
end;

destructor Tnc_http_client.destroy;
begin
    close_connection;
    f_session_token := '';
    inherited Destroy;
end;

procedure Tnc_http_client.close_connection;
var
    http : THTTPSend;
begin
    if Assigned(f_http) then
    begin
        http := THTTPSend(f_http);
        f_http := nil;
        http.InputStream := nil;
        http.OutputStream := nil;
        http.Free;
    end;

    f_connection_key := '';
end;

function Tnc_http_client.ensure_http_session(
    connection_key : string) : TObject;
var
    http : THTTPSend;
begin
    if Assigned(f_http) and (f_connection_key <> connection_key) then
    begin
        close_connection;
    end;

    if not Assigned(f_http) then
    begin
        http := THTTPSend.Create;
        http.Protocol := '1.1';
        http.KeepAlive := true;
        http.Status100 := false;
        http.Sock.OnAfterConnect := @apply_socket_timeouts;
        f_http := http;
        f_connection_key := connection_key;
    end;

    result := f_http;
end;

function Tnc_http_client.find_ca_file : string;
const
    common_ca_files : array[0..2] of string = (
        '/etc/ssl/certs/ca-certificates.crt',
        '/etc/pki/tls/certs/ca-bundle.crt',
        '/etc/ssl/cert.pem'
    );
var
    candidate : string;
    index : Integer;
begin
    result := Trim(f_ca_file);

    if (result <> '') then
    begin
        result := ExpandFileName(result);
        exit;
    end;

    candidate := Trim(GetEnvironmentVariable('SSL_CERT_FILE'));

    if (candidate <> '') and FileExists(candidate) then
    begin
        result := ExpandFileName(candidate);
        exit;
    end;

    candidate := IncludeTrailingPathDelimiter(ExtractFileDir(ParamStr(0))) + 'cacert.pem';

    if FileExists(candidate) then
    begin
        result := ExpandFileName(candidate);
        exit;
    end;

    candidate := nc_system_ca_file;

    if (candidate <> '') and FileExists(candidate) then
    begin
        result := ExpandFileName(candidate);
        exit;
    end;

    for index := Low(common_ca_files) to High(common_ca_files) do
    begin
        if FileExists(common_ca_files[index]) then
        begin
            result := common_ca_files[index];
            exit;
        end;
    end;

    result := '';
end;

function Tnc_http_client.execute_request(method : string; url : string;
    input_stream : TStream; expected_current_hash : string;
    timeout_ms : Integer; contains_credentials : Boolean;
    response_target : TStream; response_limit : Int64;
    range_start : Int64; expected_response_hash : string;
    range_length : Int64; mime_type : string) : Tnc_http_result;
var
    attempt : Integer;
    attempt_timed_out : Boolean;
    ca_path : string;
    connection_header : string;
    connection_key : string;
    connects_before : Integer;
    had_open_socket : Boolean;
    host : string;
    input_start_pos : Int64;
    must_close_after : Boolean;
    parameter : string;
    password : string;
    path : string;
    port : string;
    protocol : string;
    proxy_host : string;
    proxy_parameter : string;
    proxy_password : string;
    proxy_path : string;
    proxy_port : string;
    proxy_protocol : string;
    proxy_uri : string;
    proxy_user : string;
    http_output : TStream;
    limited_response : Tnc_limited_output_stream;
    memory_response : Tnc_limited_memory_stream;
    response_framed : Boolean;
    response_has_body : Boolean;
    status_line_received : Boolean;
    transfer_encoding : string;
    uri : string;
    user : string;
    http : THTTPSend;
    method_succeeded : Boolean;
    token_index : Integer;
begin
    nc_reset_http_result(result);
    protocol := '';
    user := '';
    password := '';
    host := '';
    port := '';
    path := '';
    parameter := '';
    proxy_protocol := '';
    proxy_user := '';
    proxy_password := '';
    proxy_host := '';
    proxy_port := '';
    proxy_path := '';
    proxy_parameter := '';
    proxy_uri := '';
    method := UpperCase(Trim(method));
    expected_response_hash := LowerCase(Trim(expected_response_hash));
    f_certificate_pin_sha256 := LowerCase(Trim(
        f_certificate_pin_sha256));

    if (method <> 'GET') and (method <> 'PUT') and (method <> 'POST') and
        (method <> 'DELETE') then
    begin
        result.error_code := 'invalid_method';
        result.error_message := 'Unsupported HTTP method.';
        exit;
    end;

    if (f_certificate_pin_sha256 <> '') and
        (not nc_is_sha256_hex(f_certificate_pin_sha256)) then
    begin
        result.error_code := 'invalid_certificate_pin';
        result.error_message :=
            'The saved certificate fingerprint is not a SHA-256 value.';
        exit;
    end;

    if (range_start < -1) or
        ((range_start >= 0) and (method <> 'GET')) or
        ((range_length >= 0) and ((range_start < 0) or (range_length < 1) or
        (range_start > High(Int64) - range_length))) then
    begin
        result.error_code := 'invalid_range';
        result.error_message := 'A byte range is only valid for GET requests.';
        exit;
    end;

    if (expected_response_hash <> '') and
        (not nc_is_sha256_hex(expected_response_hash)) then
    begin
        result.error_code := 'invalid_content_hash';
        result.error_message :=
            'Expected response hash must be a SHA-256 value.';
        exit;
    end;

    if (((method = 'PUT') or (method = 'POST')) and
        (not Assigned(input_stream))) or
        (((method = 'GET') or (method = 'DELETE')) and
        Assigned(input_stream)) then
    begin
        result.error_code := 'invalid_request_body';
        result.error_message := 'HTTP request body does not match the method.';
        exit;
    end;

    if (timeout_ms < 100) or (timeout_ms > 120000) then
    begin
        result.error_code := 'invalid_timeout';
        result.error_message := 'HTTP timeout must be between 100 and 120000 milliseconds.';
        exit;
    end;

    if (not Assigned(response_target)) and
        ((f_max_response_bytes < 1) or
        (f_max_response_bytes > nc_max_http_text_response_bytes)) then
    begin
        result.error_code := 'invalid_response_limit';
        result.error_message := 'HTTP response limit is out of range.';
        exit;
    end;

    if Assigned(response_target) and
        ((response_limit < 0) or
        (response_limit > nc_max_http_file_response_bytes)) then
    begin
        result.error_code := 'invalid_response_limit';
        result.error_message := 'File response limit is out of range.';
        exit;
    end;

    uri := ParseURL(Trim(url), protocol, user, password, host, port, path, parameter);
    protocol := LowerCase(protocol);

    if not nc_parsed_http_url_valid(url, protocol, user, password, host,
        port, uri) then
    begin
        result.error_code := 'invalid_url';
        result.error_message := 'Server URL must be an HTTP or HTTPS URL without embedded credentials.';
        exit;
    end;

    if ((f_session_token <> '') or contains_credentials) and
        (not nc_url_allows_credentials(url)) then
    begin
        result.error_code := 'insecure_transport';
        result.error_message :=
            'Credentials require HTTPS, except for direct loopback connections.';
        exit;
    end;

    if (f_session_token <> '') and ((Length(f_session_token) < 16) or
        (Length(f_session_token) > 512)) then
    begin
        result.error_code := 'invalid_session_token';
        result.error_message :=
            'Session token must contain between 16 and 512 characters.';
        exit;
    end;

    for token_index := 1 to Length(f_session_token) do
    begin
        if (Ord(f_session_token[token_index]) < 33) or
            (Ord(f_session_token[token_index]) > 126) then
        begin
            result.error_code := 'invalid_session_token';
            result.error_message :=
                'Session token contains an invalid character.';
            exit;
        end;
    end;

    if (Trim(f_proxy_url) <> '') then
    begin
        proxy_uri := ParseURL(Trim(f_proxy_url), proxy_protocol, proxy_user,
            proxy_password, proxy_host, proxy_port, proxy_path, proxy_parameter);

        if (not nc_parsed_http_url_valid(f_proxy_url, proxy_protocol,
            proxy_user, proxy_password, proxy_host, proxy_port, proxy_uri)) or
            (LowerCase(proxy_protocol) <> 'http') or (proxy_path <> '/') or
            (proxy_parameter <> '') then
        begin
            result.error_code := 'invalid_proxy';
            result.error_message :=
                'Proxy URL must be a valid HTTP URL without embedded credentials.';
            exit;
        end;

        if ((f_session_token <> '') or contains_credentials) and
            (protocol = 'http') then
        begin
            result.error_code := 'insecure_transport';
            result.error_message :=
                'Credentials cannot be sent over HTTP through a proxy.';
            exit;
        end;
    end;

    ca_path := '';

    if (protocol = 'https') then
    begin
        if f_certificate_pin_sha256 = '' then
        begin
            try
                ca_path := find_ca_file;
            except
                on err : Exception do
                begin
                    result.error_code := 'tls_trust_store_error';
                    result.error_message := err.Message;
                    result.connection_failure := true;
                    exit;
                end;
            end;

            if (ca_path = '') then
            begin
                result.error_code := 'tls_ca_missing';
                result.error_message :=
                    'HTTPS requires a trusted CA bundle.';
                result.connection_failure := true;
                exit;
            end;

            if not FileExists(ca_path) then
            begin
                result.error_code := 'tls_ca_not_found';
                result.error_message :=
                    'The configured CA bundle does not exist.';
                result.connection_failure := true;
                exit;
            end;
        end;

        if not IsSSLloaded then
        begin
            result.error_code := 'tls_runtime_missing';
            result.error_message :=
                'OpenSSL 3 is unavailable. Install the required client runtime files.';
            exit;
        end;
    end;

    memory_response := nil;
    limited_response := nil;
    input_start_pos := 0;

    if Assigned(input_stream) then
    begin
        input_start_pos := input_stream.Position;
    end;

    if Assigned(response_target) then
    begin
        limited_response := Tnc_limited_output_stream.create(
            response_target, response_limit);
        http_output := limited_response;
    end
    else
    begin
        memory_response := Tnc_limited_memory_stream.create(
            f_max_response_bytes);
        http_output := memory_response;
    end;

    connection_key := protocol + '|' + LowerCase(host) + ':' + port + '|' +
        LowerCase(proxy_host) + ':' + proxy_port + '|' + ca_path + '|' +
        f_certificate_pin_sha256;

    try
        try
            for attempt := 0 to 1 do
            begin
                nc_reset_http_result(result);
                http := THTTPSend(ensure_http_session(connection_key));
                http.InputStream := nil;
                http.OutputStream := nil;
                http.Clear;
                http.Cookies.Clear;
                http.Protocol := '1.1';
                http.KeepAlive := true;
                http.Status100 := false;
                http.Timeout := timeout_ms;
                http.Sock.ConnectionTimeout := nc_http_connect_timeout_ms;

                if timeout_ms < nc_http_connect_timeout_ms then
                begin
                    http.Sock.ConnectionTimeout := timeout_ms;
                end;

                { Also bound blocking TLS reads and writes, which a select
                  on the socket alone cannot interrupt. Synapse drops socket
                  options set before the socket exists, so they are applied
                  after each connect and refreshed when reusing a socket. }
                http.Sock.Tag := timeout_ms;
                http.Sock.OnAfterConnect := @apply_socket_timeouts;
                had_open_socket := http.Sock.Socket <> INVALID_SOCKET;

                if had_open_socket then
                begin
                    http.Sock.SetTimeout(timeout_ms);
                end;

                if Assigned(memory_response) then
                begin
                    memory_response.Clear;
                    memory_response.http := http;
                end;

                if Assigned(limited_response) then
                begin
                    limited_response.reset_written;
                    limited_response.http := http;
                end;

                http.UserAgent := f_user_agent;
                http.OutputStream := http_output;

                if Assigned(input_stream) then
                begin
                    input_stream.Position := input_start_pos;
                    http.InputStream := input_stream;

                    if mime_type <> '' then
                    begin
                        http.MimeType := mime_type;
                    end
                    else if method = 'POST' then
                    begin
                        http.MimeType := 'application/json; charset=utf-8';
                    end
                    else
                    begin
                        http.MimeType := 'application/octet-stream';
                    end;

                    if (method = 'PUT') and
                        (expected_current_hash = '!absent') then
                    begin
                        http.Headers.Add('If-None-Match: *');
                    end
                    else if ((method = 'PUT') or (method = 'POST')) and
                        (expected_current_hash <> '') then
                    begin
                        http.Headers.Add('If-Match: "' +
                            expected_current_hash + '"');
                    end;
                end;

                if (method = 'DELETE') and (expected_current_hash <> '') then
                begin
                    http.Headers.Add('If-Match: "' +
                        expected_current_hash + '"');
                end;

                if range_start >= 0 then
                begin
                    if range_length > 0 then
                    begin
                        http.Headers.Add('Range: bytes=' +
                            IntToStr(range_start) + '-' +
                            IntToStr(range_start + range_length - 1));
                    end
                    else
                    begin
                        http.Headers.Add('Range: bytes=' +
                            IntToStr(range_start) + '-');
                    end;
                end;

                if expected_response_hash <> '' then
                begin
                    http.Headers.Add('If-Match: "' +
                        expected_response_hash + '"');
                end;

                if f_session_token <> '' then
                begin
                    http.Headers.Add('Authorization: Bearer ' +
                        f_session_token);
                end;

                if (Trim(f_proxy_url) <> '') then
                begin
                    http.ProxyHost := proxy_host;
                    http.ProxyPort := proxy_port;
                end
                else
                begin
                    http.ProxyHost := '';
                    http.ProxyPort := '8080';
                end;

                if (protocol = 'https') then
                begin
                    if f_certificate_pin_sha256 <> '' then
                    begin
                        http.Sock.SSL.VerifyCert := false;
                        http.Sock.SSL.CertCAFile := '';
                        http.Sock.SSL.PinnedCertificateSha256 :=
                            f_certificate_pin_sha256;
                    end
                    else
                    begin
                        http.Sock.SSL.VerifyCert := true;
                        http.Sock.SSL.PinnedCertificateSha256 := '';
                        http.Sock.SSL.CertCAFile := ca_path;
                    end;

                    http.Sock.SSL.SNIHost := host;
                end;

                connects_before := f_connect_count;
                must_close_after := false;

                try
                    method_succeeded := http.HTTPMethod(method, url);
                except
                    on Tnc_http_response_limit_error do
                    begin
                        { A JSON error can exceed the last requested range.
                          Keep its HTTP status; get_stream_range rolls back
                          any error bytes already written. }
                        if (range_start < 0) or
                            (not nc_http_status_line_received(http)) or
                            (http.ResultCode < 400) or
                            (http.ResultCode > 599) then
                        begin
                            raise;
                        end;
                        method_succeeded := true;
                        must_close_after := true;
                    end;
                end;

                status_line_received := nc_http_status_line_received(http);

                if method_succeeded and (not status_line_received) then
                begin
                    method_succeeded := false;
                    must_close_after := true;
                end;

                attempt_timed_out := (http.Sock.LastError = WSAETIMEDOUT) or
                    (Pos('timed out', LowerCase(http.Sock.LastErrorDesc)) > 0);

                if (attempt = 0) and had_open_socket and
                    (f_connect_count = connects_before) and
                    (not method_succeeded) and (not status_line_received) and
                    (not attempt_timed_out) then
                begin
                    if Assigned(memory_response) then
                    begin
                        memory_response.http := nil;
                    end;

                    if Assigned(limited_response) then
                    begin
                        limited_response.http := nil;
                    end;

                    close_connection;
                    continue;
                end;

                if method_succeeded then
                begin
                    result.status_code := http.ResultCode;
                    result.etag := nc_http_header_value(http.Headers,
                        'ETag');
                    result.content_range := nc_http_header_value(
                        http.Headers, 'Content-Range');
                    TryStrToInt64(nc_http_header_value(http.Headers,
                        'Content-Length'), result.content_length);
                    result.reused_connection := had_open_socket and
                        (f_connect_count = connects_before);

                    if Assigned(memory_response) then
                    begin
                        SetLength(result.body, memory_response.Size);

                        if memory_response.Size > 0 then
                        begin
                            memory_response.Position := 0;
                            memory_response.ReadBuffer(Pointer(result.body)^,
                                memory_response.Size);
                        end;
                    end;

                    result.ok := (result.status_code >= 200) and
                        (result.status_code < 300);
                    result.connection_failure :=
                        nc_http_status_is_connection_failure(
                        result.status_code);

                    if not result.ok then
                    begin
                        result.error_code := 'http_error';
                        result.error_message := Format('HTTP %d %s',
                            [http.ResultCode, http.ResultString]);
                    end;

                    connection_header := LowerCase(nc_http_header_value(
                        http.Headers, 'Connection'));
                    transfer_encoding := LowerCase(nc_http_header_value(
                        http.Headers, 'Transfer-Encoding'));
                    response_has_body := (method <> 'HEAD') and
                        (result.status_code <> 204) and
                        (result.status_code <> 304) and
                        ((result.status_code < 100) or
                        (result.status_code >= 200));
                    response_framed := (not response_has_body) or
                        (result.content_length >= 0) or
                        (Pos('chunked', transfer_encoding) > 0);

                    if must_close_after or (not response_framed) or
                        (Pos('close', connection_header) > 0) or
                        ((http.Headers.Count > 0) and
                        (Pos('HTTP/1.0', UpperCase(Trim(http.Headers[0]))) = 1) and
                        (Pos('keep-alive', connection_header) = 0)) or
                        (http.Sock.Socket = INVALID_SOCKET) then
                    begin
                        close_connection;
                    end;
                end
                else
                begin
                    result.status_code := 0;
                    if status_line_received then
                    begin
                        result.etag := nc_http_header_value(http.Headers,
                            'ETag');
                        result.content_range := nc_http_header_value(
                            http.Headers, 'Content-Range');
                        TryStrToInt64(nc_http_header_value(http.Headers,
                            'Content-Length'), result.content_length);
                    end;
                    result.error_code := 'transport_error';
                    result.error_message := Trim(http.Sock.LastErrorDesc);
                    result.connection_failure := true;

                    if (result.error_message = '') then
                    begin
                        result.error_message := Trim(http.ResultString);
                    end;

                    if (result.error_message = '') then
                    begin
                        result.error_message := 'HTTP transport failed.';
                    end;

                    if Pos('fingerprint does not match', LowerCase(
                        result.error_message)) > 0 then
                    begin
                        result.error_code := 'tls_certificate_changed';
                    end
                    else if Pos('certificate verify failed', LowerCase(
                        result.error_message)) > 0 then
                    begin
                        result.error_code := 'tls_certificate_untrusted';
                    end;

                    close_connection;
                end;

                break;
            end;
        except
            on err : Tnc_http_response_limit_error do
            begin
                close_connection;
                result.ok := false;
                result.status_code := 0;
                result.body := '';
                result.error_code := 'response_too_large';
                result.error_message := err.Message;
                result.connection_failure := false;
            end;

            on err : Exception do
            begin
                close_connection;
                result.ok := false;
                result.error_code := 'transport_error';
                result.error_message := err.Message;
                result.connection_failure := true;
            end;
        end;
    finally
        if Assigned(f_http) then
        begin
            THTTPSend(f_http).InputStream := nil;
            THTTPSend(f_http).OutputStream := nil;
        end;

        limited_response.Free;
        memory_response.Free;
    end;
end;

function Tnc_http_client.get_text(url : string;
    timeout_ms : Integer) : Tnc_http_result;
begin
    result := execute_request('GET', url, nil, '', timeout_ms);
end;

function Tnc_http_client.delete_text(url : string;
    expected_current_hash : string;
    timeout_ms : Integer) : Tnc_http_result;
var
    normalized_expected : string;
begin
    normalized_expected := LowerCase(Trim(expected_current_hash));

    if (normalized_expected <> '') and (normalized_expected <> '*') and
        (not nc_is_sha256_hex(normalized_expected)) then
    begin
        nc_reset_http_result(result);
        result.error_code := 'invalid_expected_hash';
        result.error_message :=
            'Expected current hash must be a hexadecimal SHA-256 value.';
        exit;
    end;

    result := execute_request('DELETE', url, nil, normalized_expected,
        timeout_ms);
end;

procedure Tnc_http_client.apply_socket_timeouts(sender : TObject);
begin
    Inc(f_connect_count);
    TTCPBlockSocket(sender).SetTimeout(TTCPBlockSocket(sender).Tag);
end;

function Tnc_http_client.probe_certificate(url : string;
    timeout_ms : Integer) : Tnc_http_result;
var
    host : string;
    parameter : string;
    password : string;
    path : string;
    port : string;
    protocol : string;
    proxy_host : string;
    proxy_parameter : string;
    proxy_password : string;
    proxy_path : string;
    proxy_port : string;
    proxy_protocol : string;
    proxy_uri : string;
    proxy_user : string;
    socket : TTCPBlockSocket;
    uri : string;
    user : string;
begin
    nc_reset_http_result(result);

    if (timeout_ms < 100) or (timeout_ms > 120000) then
    begin
        result.error_code := 'invalid_timeout';
        result.error_message :=
            'HTTP timeout must be between 100 and 120000 milliseconds.';
        exit;
    end;

    protocol := '';
    user := '';
    password := '';
    host := '';
    port := '';
    path := '';
    parameter := '';
    uri := ParseURL(Trim(url), protocol, user, password, host, port, path,
        parameter);
    protocol := LowerCase(protocol);

    if not nc_parsed_http_url_valid(url, protocol, user, password, host,
        port, uri) then
    begin
        result.error_code := 'invalid_url';
        result.error_message :=
            'Server URL must be an HTTPS URL without embedded credentials.';
        exit;
    end;

    if protocol <> 'https' then
    begin
        result.error_code := 'certificate_probe_requires_https';
        result.error_message :=
            'A server certificate is available only for HTTPS endpoints.';
        exit;
    end;

    proxy_host := '';
    proxy_parameter := '';
    proxy_password := '';
    proxy_path := '';
    proxy_port := '';
    proxy_protocol := '';
    proxy_uri := '';
    proxy_user := '';

    if Trim(f_proxy_url) <> '' then
    begin
        proxy_uri := ParseURL(Trim(f_proxy_url), proxy_protocol, proxy_user,
            proxy_password, proxy_host, proxy_port, proxy_path,
            proxy_parameter);

        if (not nc_parsed_http_url_valid(f_proxy_url, proxy_protocol,
            proxy_user, proxy_password, proxy_host, proxy_port,
            proxy_uri)) or (LowerCase(proxy_protocol) <> 'http') or
            (proxy_path <> '/') or (proxy_parameter <> '') then
        begin
            result.error_code := 'invalid_proxy';
            result.error_message :=
                'Proxy URL must be a valid HTTP URL without embedded credentials.';
            exit;
        end;
    end;

    if not IsSSLloaded then
    begin
        result.error_code := 'tls_runtime_missing';
        result.error_message :=
            'OpenSSL 3 is unavailable. Install the required client runtime files.';
        exit;
    end;

    socket := TTCPBlockSocket.Create;
    try
        socket.ConnectionTimeout := timeout_ms;
        socket.HTTPTunnelTimeout := timeout_ms;

        if proxy_host <> '' then
        begin
            socket.HTTPTunnelIP := proxy_host;
            socket.HTTPTunnelPort := proxy_port;
        end;

        socket.Connect(host, port);

        if socket.LastError <> 0 then
        begin
            result.error_code := 'transport_error';
            result.error_message := socket.LastErrorDesc;
            result.connection_failure := true;
            exit;
        end;

        socket.SetTimeout(timeout_ms);
        socket.SSL.VerifyCert := false;
        socket.SSL.SNIHost := host;
        socket.SSLDoConnect;

        if socket.LastError <> 0 then
        begin
            result.error_code := 'transport_error';
            result.error_message := socket.LastErrorDesc;
            result.connection_failure := true;
            exit;
        end;

        result.certificate_sha256 := LowerCase(
            socket.SSL.GetPeerCertificateSha256);
        result.certificate_subject := Copy(socket.SSL.GetPeerSubject,
            1, 4096);
        result.certificate_issuer := Copy(socket.SSL.GetPeerIssuer,
            1, 4096);
        result.certificate_info := Copy(socket.SSL.GetCertInfo, 1, 32768);
        result.ok := nc_is_sha256_hex(result.certificate_sha256);

        if not result.ok then
        begin
            result.error_code := 'certificate_probe_failed';
            result.error_message :=
                'The server did not provide a readable certificate.';
            result.connection_failure := true;
        end;
    finally
        socket.Free;
    end;
end;

function Tnc_http_client.get_stream(url : string; output_stream : TStream;
    max_response_bytes : Int64; timeout_ms : Integer) : Tnc_http_result;
begin
    nc_reset_http_result(result);

    if not Assigned(output_stream) then
    begin
        result.error_code := 'invalid_response_stream';
        result.error_message := 'Download output stream is required.';
        exit;
    end;

    if (output_stream.Position <> 0) or (output_stream.Size <> 0) then
    begin
        result.error_code := 'invalid_response_stream';
        result.error_message := 'Download output stream must be empty.';
        exit;
    end;

    result := execute_request('GET', url, nil, '', timeout_ms, false,
        output_stream, max_response_bytes);
end;

function Tnc_http_client.get_stream_range(url : string;
    output_stream : TStream; range_start : Int64;
    range_length : Int64; expected_content_hash : string;
    timeout_ms : Integer) : Tnc_http_result;
var
    expected_range : string;
    original_size : Int64;
    response_is_expected_range : Boolean;
begin
    nc_reset_http_result(result);
    expected_content_hash := LowerCase(Trim(expected_content_hash));

    if not Assigned(output_stream) then
    begin
        result.error_code := 'invalid_response_stream';
        result.error_message := 'Download output stream is required.';
        exit;
    end;

    if (range_start < 0) or (output_stream.Size <> range_start) or
        (output_stream.Position <> range_start) or (range_length < 1) or
        (range_length > nc_max_http_file_response_bytes) or
        (range_start > High(Int64) - range_length) then
    begin
        result.error_code := 'invalid_range';
        result.error_message :=
            'Resume range must match the output stream size and position.';
        exit;
    end;

    if not nc_is_sha256_hex(expected_content_hash) then
    begin
        result.error_code := 'invalid_content_hash';
        result.error_message :=
            'Resume download requires a SHA-256 content hash.';
        exit;
    end;

    original_size := output_stream.Size;
    expected_range := 'bytes ' + IntToStr(range_start) + '-' +
        IntToStr(range_start + range_length - 1) + '/';
    result := execute_request('GET', url, nil, '', timeout_ms, false,
        output_stream, range_length, range_start,
        expected_content_hash, range_length);

    response_is_expected_range := (result.status_code = 206) and
        (Copy(LowerCase(Trim(result.content_range)), 1,
        Length(expected_range)) = expected_range) and
        (nc_normalize_http_etag(result.etag) =
        expected_content_hash);

    if result.ok and (not response_is_expected_range) then
    begin
        result.ok := false;
        result.error_code := 'range_not_honored';
        result.error_message :=
            'Server did not honor the requested file version and byte range.';
        result.connection_failure := false;
    end;

    if (not result.ok) and
        (not (result.connection_failure and
        response_is_expected_range and
        (output_stream.Size > original_size))) then
    begin
        output_stream.Size := original_size;
        output_stream.Position := original_size;
    end
    else
    begin
        output_stream.Position := output_stream.Size;
    end;
end;

function Tnc_http_client.post_json(url : string; content : RawByteString;
    timeout_ms : Integer) : Tnc_http_result;
var
    input_stream : TStringStream;
begin
    nc_reset_http_result(result);

    if Length(content) > 65536 then
    begin
        result.error_code := 'request_too_large';
        result.error_message := 'JSON request exceeds the allowed size.';
        exit;
    end;

    input_stream := TStringStream.Create(string(content));
    try
        result := execute_request('POST', url, input_stream, '', timeout_ms,
            true);
    finally
        input_stream.Free;
    end;
end;

function Tnc_http_client.post_form(url : string; content : RawByteString;
    expected_current_hash : string; timeout_ms : Integer) : Tnc_http_result;
var
    input_stream : TStringStream;
    normalized_expected : string;
begin
    nc_reset_http_result(result);
    normalized_expected := LowerCase(Trim(expected_current_hash));

    if Length(content) > 65536 then
    begin
        result.error_code := 'request_too_large';
        result.error_message := 'Form request exceeds the allowed size.';
        exit;
    end;

    if (normalized_expected <> '') and (normalized_expected <> '*') and
        (not nc_is_sha256_hex(normalized_expected)) then
    begin
        result.error_code := 'invalid_expected_hash';
        result.error_message :=
            'Expected current hash must be a hexadecimal SHA-256 value.';
        exit;
    end;

    input_stream := TStringStream.Create(string(content));
    try
        result := execute_request('POST', url, input_stream,
            normalized_expected, timeout_ms, false, nil, -1, -1, '', -1,
            'application/x-www-form-urlencoded');
    finally
        input_stream.Free;
    end;
end;

function Tnc_http_client.put_stream(url : string; input_stream : TStream;
    content_hash : string; expected_current_hash : string;
    timeout_ms : Integer) : Tnc_http_result;
begin
    nc_reset_http_result(result);
    content_hash := LowerCase(Trim(content_hash));
    expected_current_hash := LowerCase(Trim(expected_current_hash));

    if not Assigned(input_stream) then
    begin
        result.error_code := 'invalid_request_body';
        result.error_message := 'Upload stream is required.';
        exit;
    end;

    if not nc_is_sha256_hex(content_hash) then
    begin
        result.error_code := 'invalid_content_hash';
        result.error_message := 'Upload content hash must be a SHA-256 value.';
        exit;
    end;

    if (expected_current_hash <> '') and
        (expected_current_hash <> '!absent') and
        (not nc_is_sha256_hex(expected_current_hash)) then
    begin
        result.error_code := 'invalid_current_hash';
        result.error_message :=
            'Expected current hash must be a SHA-256 value or !absent.';
        exit;
    end;

    if Pos('?', url) > 0 then
    begin
        url := url + '&hash=' + content_hash;
    end
    else
    begin
        url := url + '?hash=' + content_hash;
    end;

    input_stream.Position := 0;
    result := execute_request('PUT', url, input_stream,
        expected_current_hash, timeout_ms);
end;

function Tnc_http_client.put_chunk(url : string; input_stream : TStream;
    content_hash : string; timeout_ms : Integer) : Tnc_http_result;
begin
    nc_reset_http_result(result);
    content_hash := LowerCase(Trim(content_hash));

    if not Assigned(input_stream) then
    begin
        result.error_code := 'invalid_request_body';
        result.error_message := 'Upload chunk stream is required.';
        exit;
    end;

    if not nc_is_sha256_hex(content_hash) then
    begin
        result.error_code := 'invalid_content_hash';
        result.error_message := 'Upload chunk hash must be a SHA-256 value.';
        exit;
    end;

    if Pos('?', url) > 0 then
    begin
        url := url + '&hash=' + content_hash;
    end
    else
    begin
        url := url + '?hash=' + content_hash;
    end;

    input_stream.Position := 0;
    result := execute_request('PUT', url, input_stream, '', timeout_ms);
end;

end.
