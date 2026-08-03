unit nc_errors;

{$mode objfpc}{$H+}

interface

uses
    SysUtils;

type
    Tnc_error = class(Exception)
    private
        f_code : string;
        f_http_status : Integer;
    public
        constructor create(error_code : string; error_message : string; http_status : Integer = 500);

        property code : string read f_code;
        property http_status : Integer read f_http_status;
    end;

procedure nc_raise_error(error_code : string; error_message : string; http_status : Integer = 500);

implementation

constructor Tnc_error.create(error_code : string; error_message : string; http_status : Integer);
begin
    inherited Create(error_message);
    f_code := error_code;
    f_http_status := http_status;
end;

procedure nc_raise_error(error_code : string; error_message : string; http_status : Integer);
begin
    raise Tnc_error.create(error_code, error_message, http_status);
end;

end.
