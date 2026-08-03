unit nc_system_trust;

{$mode objfpc}{$H+}

interface

function nc_system_ca_file : string;

implementation

uses
    Classes,
    SysUtils
    {$IFDEF WINDOWS}
    , Base64
    , Windows
    , nc_file_ops
    , nc_hash
    {$ENDIF}
    ;

{$IFDEF WINDOWS}
type
    Tnc_certificate_context = record
        encoding_type : DWord;
        encoded_data : PByte;
        encoded_size : DWord;
        certificate_info : Pointer;
        certificate_store : Pointer;
    end;

    Pnc_certificate_context = ^Tnc_certificate_context;

    Tnc_certificate_blob = class
    public
        data : RawByteString;
    end;

const
    nc_cert_store_provider_system_w = 10;
    nc_cert_store_current_user = $00010000;
    nc_cert_store_local_machine = $00020000;
    nc_cert_store_open_existing = $00004000;
    nc_cert_store_read_only = $00008000;

function nc_cert_open_store(provider : PAnsiChar; encoding_type : DWord;
    crypt_provider : PtrUInt; flags : DWord; parameter : Pointer) : Pointer;
    stdcall; external 'crypt32.dll' name 'CertOpenStore';
function nc_cert_enum_certificates(store : Pointer;
    previous_context : Pnc_certificate_context) : Pnc_certificate_context;
    stdcall; external 'crypt32.dll' name 'CertEnumCertificatesInStore';
function nc_cert_close_store(store : Pointer; flags : DWord) : LongBool;
    stdcall; external 'crypt32.dll' name 'CertCloseStore';

var
    nc_system_ca_lock : TRTLCriticalSection;
    nc_system_ca_ready : Boolean = false;
    nc_system_ca_path : string = '';

function nc_sha256_binary(data : RawByteString) : string;
var
    stream : TMemoryStream;
begin
    stream := TMemoryStream.Create;
    try
        if Length(data) > 0 then
        begin
            stream.WriteBuffer(Pointer(data)^, Length(data));
        end;

        stream.Position := 0;
        result := nc_sha256_stream(stream);
    finally
        stream.Free;
    end;
end;

procedure nc_free_certificate_list(certificates : TStringList);
var
    index : Integer;
begin
    for index := 0 to certificates.Count - 1 do
    begin
        certificates.Objects[index].Free;
    end;

    certificates.Clear;
end;

procedure nc_enumerate_store_hashes(store_name : UnicodeString;
    store_location : DWord; hashes : TStringList);
var
    certificate_context : Pnc_certificate_context;
    certificate_data : RawByteString;
    certificate_hash : string;
    store : Pointer;
begin
    store := nc_cert_open_store(
        PAnsiChar(PtrUInt(nc_cert_store_provider_system_w)), 0, 0,
        store_location or nc_cert_store_open_existing or
        nc_cert_store_read_only, PWideChar(store_name));

    if not Assigned(store) then
    begin
        exit;
    end;

    try
        certificate_context := nil;
        repeat
            certificate_context := nc_cert_enum_certificates(store,
                certificate_context);

            if not Assigned(certificate_context) then
            begin
                break;
            end;

            if (certificate_context^.encoded_size = 0) or
                (not Assigned(certificate_context^.encoded_data)) then
            begin
                continue;
            end;

            SetLength(certificate_data,
                certificate_context^.encoded_size);
            Move(certificate_context^.encoded_data^,
                Pointer(certificate_data)^,
                certificate_context^.encoded_size);
            certificate_hash := nc_sha256_binary(certificate_data);
            hashes.Add(certificate_hash);
        until false;
    finally
        nc_cert_close_store(store, 0);
    end;
end;

procedure nc_enumerate_root_certificates(store_location : DWord;
    rejected_hashes : TStringList; certificates : TStringList);
var
    blob : Tnc_certificate_blob;
    certificate_context : Pnc_certificate_context;
    certificate_data : RawByteString;
    certificate_hash : string;
    existing_index : Integer;
    store : Pointer;
    store_name : UnicodeString;
begin
    store_name := 'ROOT';
    store := nc_cert_open_store(
        PAnsiChar(PtrUInt(nc_cert_store_provider_system_w)), 0, 0,
        store_location or nc_cert_store_open_existing or
        nc_cert_store_read_only, PWideChar(store_name));

    if not Assigned(store) then
    begin
        exit;
    end;

    try
        certificate_context := nil;
        repeat
            certificate_context := nc_cert_enum_certificates(store,
                certificate_context);

            if not Assigned(certificate_context) then
            begin
                break;
            end;

            if (certificate_context^.encoded_size = 0) or
                (not Assigned(certificate_context^.encoded_data)) then
            begin
                continue;
            end;

            SetLength(certificate_data,
                certificate_context^.encoded_size);
            Move(certificate_context^.encoded_data^,
                Pointer(certificate_data)^,
                certificate_context^.encoded_size);
            certificate_hash := nc_sha256_binary(certificate_data);

            if rejected_hashes.IndexOf(certificate_hash) >= 0 then
            begin
                continue;
            end;

            if certificates.Find(certificate_hash, existing_index) then
            begin
                continue;
            end;

            blob := Tnc_certificate_blob.Create;
            blob.data := certificate_data;
            certificates.AddObject(certificate_hash, blob);
        until false;
    finally
        nc_cert_close_store(store, 0);
    end;
end;

function nc_certificate_pem(data : RawByteString) : RawByteString;
var
    encoded : string;
    encoder : TBase64EncodingStream;
    line_start : Integer;
    output_stream : TStringStream;
begin
    output_stream := TStringStream.Create('');
    try
        encoder := TBase64EncodingStream.Create(output_stream);
        try
            if Length(data) > 0 then
            begin
                encoder.WriteBuffer(Pointer(data)^, Length(data));
            end;
        finally
            encoder.Free;
        end;

        encoded := output_stream.DataString;
    finally
        output_stream.Free;
    end;

    encoded := StringReplace(encoded, #13, '', [rfReplaceAll]);
    encoded := StringReplace(encoded, #10, '', [rfReplaceAll]);
    result := '-----BEGIN CERTIFICATE-----' + LineEnding;
    line_start := 1;

    while line_start <= Length(encoded) do
    begin
        result := result + RawByteString(Copy(encoded, line_start, 64)) +
            LineEnding;
        Inc(line_start, 64);
    end;

    result := result + '-----END CERTIFICATE-----' + LineEnding;
end;

function nc_build_system_ca_file : string;
var
    blob : Tnc_certificate_blob;
    certificate_dir : string;
    certificates : TStringList;
    content : RawByteString;
    index : Integer;
    rejected_hashes : TStringList;
    rejected_store_name : UnicodeString;
begin
    certificates := TStringList.Create;
    rejected_hashes := TStringList.Create;
    try
        certificates.Sorted := true;
        certificates.Duplicates := dupIgnore;
        rejected_hashes.Sorted := true;
        rejected_hashes.Duplicates := dupIgnore;
        rejected_store_name := 'Disallowed';
        nc_enumerate_store_hashes(rejected_store_name,
            nc_cert_store_current_user, rejected_hashes);
        nc_enumerate_store_hashes(rejected_store_name,
            nc_cert_store_local_machine, rejected_hashes);
        nc_enumerate_root_certificates(nc_cert_store_current_user,
            rejected_hashes, certificates);
        nc_enumerate_root_certificates(nc_cert_store_local_machine,
            rejected_hashes, certificates);

        if certificates.Count = 0 then
        begin
            raise Exception.Create(
                'Windows did not provide any trusted root certificates.');
        end;

        content := '';
        for index := 0 to certificates.Count - 1 do
        begin
            blob := Tnc_certificate_blob(certificates.Objects[index]);
            content := content + nc_certificate_pem(blob.data);
        end;

        certificate_dir := IncludeTrailingPathDelimiter(
            GetAppConfigDir(false)) + 'certificates';
        nc_ensure_directory(certificate_dir);
        result := IncludeTrailingPathDelimiter(certificate_dir) +
            'windows-system-roots.pem';

        if (not FileExists(result)) or
            (nc_sha256_file(result) <> nc_sha256_binary(content)) then
        begin
            nc_write_string_file_atomic(result, certificate_dir, content);
        end;
    finally
        nc_free_certificate_list(certificates);
        certificates.Free;
        rejected_hashes.Free;
    end;
end;
{$ENDIF}

function nc_system_ca_file : string;
begin
    {$IFDEF WINDOWS}
    EnterCriticalSection(nc_system_ca_lock);
    try
        if not nc_system_ca_ready then
        begin
            nc_system_ca_path := nc_build_system_ca_file;
            nc_system_ca_ready := true;
        end;

        result := nc_system_ca_path;
    finally
        LeaveCriticalSection(nc_system_ca_lock);
    end;
    {$ELSE}
    result := '';
    {$ENDIF}
end;

{$IFDEF WINDOWS}
initialization
    InitCriticalSection(nc_system_ca_lock);

finalization
    DoneCriticalSection(nc_system_ca_lock);
{$ENDIF}

end.
