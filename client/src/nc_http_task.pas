unit nc_http_task;

{$mode objfpc}{$H+}

interface

uses
    Classes,
    nc_http_client;

type
    Tnc_http_task_kind = (
        nc_http_task_health,
        nc_http_task_certificate_probe,
        nc_http_task_login,
        nc_http_task_device_issue,
        nc_http_task_device_refresh,
        nc_http_task_device_revoke,
        nc_http_task_device_rename,
        nc_http_task_logout,
        nc_http_task_session,
        nc_http_task_entries
    );

    Tnc_http_task = class;
    Tnc_http_task_complete = procedure(task : Tnc_http_task) of object;

    Tnc_http_task = class(TThread)
    private
        f_kind : Tnc_http_task_kind;
        f_url : string;
        f_session_token : string;
        f_username : string;
        f_password : string;
        f_device_id : string;
        f_device_name : string;
        f_device_token : string;
        f_ca_file : string;
        f_certificate_pin_sha256 : string;
        f_proxy_url : string;
        f_timeout_ms : Integer;
        f_response : Tnc_http_result;
        f_on_complete : Tnc_http_task_complete;
        f_delivered : Boolean;
        procedure deliver_result;
    protected
        procedure Execute; override;
    public
        constructor create(kind : Tnc_http_task_kind; url : string;
            session_token : string; username : string; password : string;
            ca_file : string; proxy_url : string;
            timeout_ms : Integer; on_complete : Tnc_http_task_complete;
            certificate_pin_sha256 : string = '');
        constructor create_device(kind : Tnc_http_task_kind; url : string;
            session_token : string; device_id : string;
            device_token : string; device_name : string; ca_file : string;
            proxy_url : string; timeout_ms : Integer;
            on_complete : Tnc_http_task_complete;
            certificate_pin_sha256 : string = '');

        property kind : Tnc_http_task_kind read f_kind;
        property response : Tnc_http_result read f_response;
        property delivered : Boolean read f_delivered;
    end;

implementation

uses
    fpjson,
    SysUtils;

constructor Tnc_http_task.create(kind : Tnc_http_task_kind; url : string;
    session_token : string; username : string; password : string;
    ca_file : string; proxy_url : string;
    timeout_ms : Integer; on_complete : Tnc_http_task_complete;
    certificate_pin_sha256 : string);
begin
    inherited Create(true);
    FreeOnTerminate := false;
    f_kind := kind;
    f_url := url;
    f_session_token := session_token;
    f_username := username;
    f_password := password;
    UniqueString(f_password);
    f_device_id := '';
    f_device_name := '';
    f_device_token := '';
    f_ca_file := ca_file;
    f_certificate_pin_sha256 := LowerCase(Trim(
        certificate_pin_sha256));
    f_proxy_url := proxy_url;
    f_timeout_ms := timeout_ms;
    f_on_complete := on_complete;
    f_delivered := false;
end;

constructor Tnc_http_task.create_device(kind : Tnc_http_task_kind;
    url : string; session_token : string; device_id : string;
    device_token : string; device_name : string; ca_file : string;
    proxy_url : string; timeout_ms : Integer;
    on_complete : Tnc_http_task_complete;
    certificate_pin_sha256 : string);
begin
    inherited Create(true);
    FreeOnTerminate := false;
    f_kind := kind;
    f_url := url;
    f_session_token := session_token;
    f_username := '';
    f_password := '';
    f_device_id := device_id;
    f_device_name := device_name;
    f_device_token := device_token;
    UniqueString(f_device_token);
    f_ca_file := ca_file;
    f_certificate_pin_sha256 := LowerCase(Trim(
        certificate_pin_sha256));
    f_proxy_url := proxy_url;
    f_timeout_ms := timeout_ms;
    f_on_complete := on_complete;
    f_delivered := false;
end;

procedure Tnc_http_task.Execute;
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
            if f_kind = nc_http_task_certificate_probe then
            begin
                f_response := client.probe_certificate(f_url,
                    f_timeout_ms);
            end
            else if f_kind = nc_http_task_login then
            begin
                json := TJSONObject.Create;
                try
                    json.Add('username', f_username);
                    json.Add('password', f_password);
                    f_response := client.post_json(f_url,
                        RawByteString(json.AsJSON), f_timeout_ms);
                finally
                    json.Free;
                end;
            end
            else if f_kind = nc_http_task_device_issue then
            begin
                json := TJSONObject.Create;
                try
                    json.Add('device_name', f_device_name);
                    f_response := client.post_json(f_url,
                        RawByteString(json.AsJSON), f_timeout_ms);
                finally
                    json.Free;
                end;
            end
            else if (f_kind = nc_http_task_device_refresh) or
                (f_kind = nc_http_task_device_revoke) then
            begin
                json := TJSONObject.Create;
                try
                    json.Add('device_id', f_device_id);
                    json.Add('device_token', f_device_token);
                    f_response := client.post_json(f_url,
                        RawByteString(json.AsJSON), f_timeout_ms);
                finally
                    json.Free;
                end;
            end
            else if f_kind = nc_http_task_device_rename then
            begin
                json := TJSONObject.Create;
                try
                    json.Add('device_id', f_device_id);
                    json.Add('device_name', f_device_name);
                    f_response := client.post_json(f_url,
                        RawByteString(json.AsJSON), f_timeout_ms);
                finally
                    json.Free;
                end;
            end
            else if f_kind = nc_http_task_logout then
            begin
                f_response := client.post_json(f_url, '{}', f_timeout_ms);
            end
            else
            begin
                f_response := client.get_text(f_url, f_timeout_ms);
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

    if Length(f_password) > 0 then
    begin
        UniqueString(f_password);
        FillChar(Pointer(f_password)^, Length(f_password), 0);
    end;

    if Length(f_device_token) > 0 then
    begin
        UniqueString(f_device_token);
        FillChar(Pointer(f_device_token)^, Length(f_device_token), 0);
    end;

    f_password := '';
    f_device_token := '';

    if not Terminated then
    begin
        TThread.Queue(self, @deliver_result);
    end;
end;

procedure Tnc_http_task.deliver_result;
begin
    try
        if Assigned(f_on_complete) and (not Terminated) then
        begin
            f_on_complete(self);
        end;
    finally
        f_session_token := '';
        f_username := '';
        f_password := '';
        f_device_id := '';
        f_device_name := '';
        f_device_token := '';
        f_delivered := true;
    end;
end;

end.
