unit nc_file_ops;

{$mode objfpc}{$H+}

interface

uses
    Classes;

procedure nc_ensure_directory(path : string);
function nc_join_path(left_path : string; right_path : string) : string;
{ Fills the buffer from the operating system CSPRNG and raises when it is
  unavailable; it never falls back to a predictable generator. }
procedure nc_random_bytes(var buffer; count : Integer);
{ 128 random bits as 32 lowercase hexadecimal characters. }
function nc_make_unique_id : string;
{ Describes the file behind an open handle: size, modification and change time,
  and file identity. Any content change through the file system changes the
  fingerprint, so a cached hash is reused only on an exact match. }
function nc_handle_fingerprint(handle : THandle; out fingerprint : string;
    out size : Int64; out modified_unix : Int64) : Boolean;
{ Adds a second name for an existing file on the same volume without copying
  it. Returns false when the file system does not support hard links. }
function nc_try_create_hard_link(existing_path : string;
    link_path : string) : Boolean;
function nc_path_exists(path : string) : Boolean;
function nc_path_is_link(path : string) : Boolean;
{ Rejects symbolic links and reparse points in a path. Components at or
  above a registered trusted root are not checked: the root is chosen by
  the administrator and may itself live on a linked volume (for example
  /share on a NAS), while links inside it could redirect writes elsewhere. }
procedure nc_assert_path_has_no_links(path : string);
procedure nc_register_trusted_link_root(path : string);
{ Opens a file for reading without getting in the way of other programs:
  they may keep writing it and, on Windows, rename, replace or delete it,
  as editors do when they save through a temporary file. Callers detect
  such changes with nc_handle_fingerprint. }
function nc_open_shared_read_stream(path : string) : THandleStream;
{ False only while another program holds the file open for writing. Other
  failures, such as a missing read permission, return true so that opening
  the file reports them instead of waiting forever. }
function nc_file_free_of_writers(path : string) : Boolean;
procedure nc_copy_file_checked(source_path : string; target_path : string);
procedure nc_atomic_move_file(source_path : string; target_path : string);
procedure nc_atomic_replace_file(source_path : string; target_path : string);
procedure nc_delete_file_checked(path : string);
procedure nc_write_string_file_atomic(target_path : string; temp_dir : string; content : RawByteString);
procedure nc_write_new_private_string_file_atomic(target_path : string;
    temp_dir : string; content : RawByteString);

implementation

uses
    SysUtils,
    nc_error_codes,
    nc_errors
    {$IFDEF WINDOWS}
    , Windows
    {$ENDIF}
    {$IFDEF UNIX}
    , BaseUnix
    {$ENDIF}
    ;

{$IFDEF WINDOWS}
const
    nc_movefile_write_through = $00000008;
    nc_bcrypt_use_system_preferred_rng = $00000002;

function BCryptGenRandom(algorithm : Pointer; buffer : PByte;
    buffer_length : ULONG; flags : ULONG) : LongInt; stdcall;
    external 'bcrypt.dll';

type
    Tnc_file_basic_info = record
        creation_time : Int64;
        last_access_time : Int64;
        last_write_time : Int64;
        change_time : Int64;
        file_attributes : DWord;
        reserved : DWord;
    end;

const
    nc_file_basic_info_class = 0;
    nc_filetime_unix_epoch = Int64(116444736000000000);

function GetFileInformationByHandleEx(file_handle : THandle;
    information_class : DWord; information : Pointer;
    buffer_size : DWord) : BOOL; stdcall; external 'kernel32.dll';
function CreateHardLinkW(file_name : PWideChar; existing_file_name : PWideChar;
    security_attributes : Pointer) : BOOL; stdcall; external 'kernel32.dll';
{$ENDIF}

procedure nc_ensure_directory(path : string);
begin
    if (path = '') then
    begin
        nc_raise_error(nc_error_storage_failure, 'Directory path is empty.');
    end;

    if not ForceDirectories(path) then
    begin
        nc_raise_error(nc_error_storage_failure, Format('Unable to create directory: %s', [path]));
    end;
end;

function nc_join_path(left_path : string; right_path : string) : string;
begin
    if (left_path = '') then
    begin
        result := right_path;
        exit;
    end;

    if (right_path = '') then
    begin
        result := left_path;
        exit;
    end;

    result := IncludeTrailingPathDelimiter(left_path) + right_path;
end;

procedure nc_random_bytes(var buffer; count : Integer);
{$IFDEF UNIX}
var
    handle : cint;
    offset : Integer;
    read_count : TSsize;
{$ENDIF}
begin
    if count <= 0 then
    begin
        exit;
    end;

    {$IFDEF WINDOWS}
    if BCryptGenRandom(nil, @buffer, ULONG(count),
        nc_bcrypt_use_system_preferred_rng) <> 0 then
    begin
        nc_raise_error(nc_error_storage_failure,
            'The system random number generator is unavailable.');
    end;
    {$ELSE}
    {$IFDEF UNIX}
    handle := FpOpen(PChar('/dev/urandom'), O_RDONLY);

    if handle < 0 then
    begin
        nc_raise_error(nc_error_storage_failure,
            'The system random number generator is unavailable.');
    end;

    try
        offset := 0;

        while offset < count do
        begin
            read_count := FpRead(handle, PByte(@buffer)[offset], count - offset);

            if read_count <= 0 then
            begin
                if (read_count < 0) and (fpgeterrno = ESysEINTR) then
                begin
                    continue;
                end;

                nc_raise_error(nc_error_storage_failure,
                    'The system random number generator failed.');
            end;

            Inc(offset, read_count);
        end;
    finally
        FpClose(handle);
    end;
    {$ELSE}
    {$ERROR nc_random_bytes needs an operating system CSPRNG.}
    {$ENDIF}
    {$ENDIF}
end;

function nc_make_unique_id : string;
const
    hex_digits : array[0..15] of Char = '0123456789abcdef';
var
    bytes : array[0..15] of Byte;
    index : Integer;
begin
    nc_random_bytes(bytes, SizeOf(bytes));
    SetLength(result, SizeOf(bytes) * 2);

    for index := 0 to High(bytes) do
    begin
        result[index * 2 + 1] := hex_digits[bytes[index] shr 4];
        result[index * 2 + 2] := hex_digits[bytes[index] and $0f];
    end;

    FillChar(bytes, SizeOf(bytes), 0);
end;

{$IFDEF WINDOWS}
type
    { A handle stream that closes its handle. }
    Tnc_owned_handle_stream = class(THandleStream)
    public
        destructor Destroy; override;
    end;

destructor Tnc_owned_handle_stream.Destroy;
begin
    if Handle <> THandle(INVALID_HANDLE_VALUE) then
    begin
        FileClose(Handle);
    end;

    inherited Destroy;
end;
{$ENDIF}

function nc_open_shared_read_stream(path : string) : THandleStream;
{$IFDEF WINDOWS}
var
    error_code : DWord;
    file_handle : THandle;
    path_wide : UnicodeString;
begin
    path_wide := UTF8Decode(path);
    file_handle := CreateFileW(PWideChar(path_wide), GENERIC_READ,
        FILE_SHARE_READ or FILE_SHARE_WRITE or FILE_SHARE_DELETE, nil,
        OPEN_EXISTING, FILE_ATTRIBUTE_NORMAL, 0);

    if file_handle = INVALID_HANDLE_VALUE then
    begin
        error_code := GetLastError;
        raise EFOpenError.CreateFmt('Unable to open file "%s": %s',
            [path, SysErrorMessage(error_code)]);
    end;

    try
        result := Tnc_owned_handle_stream.Create(file_handle);
    except
        CloseHandle(file_handle);
        raise;
    end;
end;
{$ELSE}
begin
    result := TFileStream.Create(path, fmOpenRead or fmShareDenyNone);
end;
{$ENDIF}

function nc_file_free_of_writers(path : string) : Boolean;
{$IFDEF WINDOWS}
var
    error_code : DWord;
    file_handle : THandle;
    path_wide : UnicodeString;
begin
    { Not sharing write access fails while any other handle can write. }
    path_wide := UTF8Decode(path);
    file_handle := CreateFileW(PWideChar(path_wide), GENERIC_READ,
        FILE_SHARE_READ or FILE_SHARE_DELETE, nil, OPEN_EXISTING,
        FILE_ATTRIBUTE_NORMAL, 0);

    if file_handle <> INVALID_HANDLE_VALUE then
    begin
        CloseHandle(file_handle);
        result := true;
        exit;
    end;

    error_code := GetLastError;
    result := (error_code <> ERROR_SHARING_VIOLATION) and
        (error_code <> ERROR_LOCK_VIOLATION);
end;
{$ELSE}
begin
    result := FileExists(path);
end;
{$ENDIF}

function nc_handle_fingerprint(handle : THandle; out fingerprint : string;
    out size : Int64; out modified_unix : Int64) : Boolean;
{$IFDEF WINDOWS}
var
    basic_info : Tnc_file_basic_info;
    change_time : Int64;
    file_index : QWord;
    information : BY_HANDLE_FILE_INFORMATION;
    write_time : Int64;
begin
    fingerprint := '';
    size := 0;
    modified_unix := 0;
    result := GetFileInformationByHandle(handle, @information);

    if not result then
    begin
        exit;
    end;

    size := (Int64(information.nFileSizeHigh) shl 32) or
        Int64(information.nFileSizeLow);
    write_time := (Int64(information.ftLastWriteTime.dwHighDateTime) shl 32) or
        Int64(information.ftLastWriteTime.dwLowDateTime);
    file_index := (QWord(information.nFileIndexHigh) shl 32) or
        QWord(information.nFileIndexLow);
    change_time := 0;

    if GetFileInformationByHandleEx(handle, nc_file_basic_info_class,
        @basic_info, SizeOf(basic_info)) then
    begin
        change_time := basic_info.change_time;
    end;

    modified_unix := (write_time - nc_filetime_unix_epoch) div 10000000;
    fingerprint := Format('w%d:%d:%d:%d:%d', [size, write_time, change_time,
        information.dwVolumeSerialNumber, file_index]);
end;
{$ELSE}
var
    info : Stat;
begin
    fingerprint := '';
    size := 0;
    modified_unix := 0;
    result := fpFStat(handle, info) = 0;

    if not result then
    begin
        exit;
    end;

    size := info.st_size;
    modified_unix := Int64(info.st_mtime);
    fingerprint := Format('u%d:%d.%d:%d.%d:%d:%d', [size, Int64(info.st_mtime),
        Int64(info.st_mtime_nsec), Int64(info.st_ctime),
        Int64(info.st_ctime_nsec), QWord(info.st_dev), QWord(info.st_ino)]);
end;
{$ENDIF}

function nc_try_create_hard_link(existing_path : string;
    link_path : string) : Boolean;
{$IFDEF WINDOWS}
var
    existing_wide : UnicodeString;
    link_wide : UnicodeString;
begin
    existing_wide := UTF8Decode(existing_path);
    link_wide := UTF8Decode(link_path);
    result := CreateHardLinkW(PWideChar(link_wide), PWideChar(existing_wide),
        nil);
end;
{$ELSE}
begin
    result := fpLink(PChar(existing_path), PChar(link_path)) = 0;
end;
{$ENDIF}

function nc_path_exists(path : string) : Boolean;
begin
    result := FileGetAttr(path) <> -1;
end;

function nc_path_is_link(path : string) : Boolean;
var
    attributes : LongInt;
begin
    attributes := FileGetAttr(path);
    result := (attributes <> -1) and ((attributes and faSymLink) <> 0);
end;

var
    nc_trusted_link_roots : array of string;
    nc_trusted_link_roots_lock : TRTLCriticalSection;

function nc_same_path(left_path : string; right_path : string) : Boolean;
begin
    {$IFDEF WINDOWS}
    result := SameText(left_path, right_path);
    {$ELSE}
    result := left_path = right_path;
    {$ENDIF}
end;

procedure nc_register_trusted_link_root(path : string);
var
    index : Integer;
begin
    path := ExcludeTrailingPathDelimiter(ExpandFileName(path));

    if path = '' then
    begin
        exit;
    end;

    EnterCriticalSection(nc_trusted_link_roots_lock);
    try
        for index := 0 to Length(nc_trusted_link_roots) - 1 do
        begin
            if nc_same_path(nc_trusted_link_roots[index], path) then
            begin
                exit;
            end;
        end;

        SetLength(nc_trusted_link_roots, Length(nc_trusted_link_roots) + 1);
        nc_trusted_link_roots[High(nc_trusted_link_roots)] := path;
    finally
        LeaveCriticalSection(nc_trusted_link_roots_lock);
    end;
end;

{ The longest trusted root that is the path itself or one of its parents. }
function nc_trusted_link_root_for(path : string) : string;
var
    index : Integer;
    root : string;
begin
    result := '';
    EnterCriticalSection(nc_trusted_link_roots_lock);
    try
        for index := 0 to Length(nc_trusted_link_roots) - 1 do
        begin
            root := nc_trusted_link_roots[index];

            if (Length(root) > Length(result)) and
                (nc_same_path(path, root) or nc_same_path(Copy(path, 1,
                Length(root) + 1), IncludeTrailingPathDelimiter(root))) then
            begin
                result := root;
            end;
        end;
    finally
        LeaveCriticalSection(nc_trusted_link_roots_lock);
    end;
end;

procedure nc_assert_path_has_no_links(path : string);
var
    current_path : string;
    parent_path : string;
    trusted_root : string;
begin
    current_path := ExcludeTrailingPathDelimiter(ExpandFileName(path));
    trusted_root := nc_trusted_link_root_for(current_path);

    while (current_path <> '') do
    begin
        if (trusted_root <> '') and nc_same_path(current_path, trusted_root) then
        begin
            break;
        end;

        if nc_path_is_link(current_path) then
        begin
            nc_raise_error(nc_error_link_not_allowed,
                'Symbolic links and reparse points are not allowed in managed storage.', 400);
        end;

        parent_path := ExcludeTrailingPathDelimiter(ExtractFileDir(current_path));

        if (parent_path = '') or (parent_path = current_path) then
        begin
            break;
        end;

        current_path := parent_path;
    end;
end;

procedure nc_copy_file_checked(source_path : string; target_path : string);
var
    source_stream : TFileStream;
    target_stream : TFileStream;
begin
    source_stream := TFileStream.Create(source_path, fmOpenRead or fmShareDenyWrite);
    try
        target_stream := TFileStream.Create(target_path, fmCreate);
        try
            target_stream.CopyFrom(source_stream, 0);

            if not FileFlush(target_stream.Handle) then
            begin
                nc_raise_error(nc_error_storage_failure,
                    Format('Unable to flush copied file: %s', [target_path]));
            end;
        finally
            target_stream.Free;
        end;
    finally
        source_stream.Free;
    end;
end;

procedure nc_atomic_move_file(source_path : string; target_path : string);
{$IFDEF WINDOWS}
var
    source_wide : UnicodeString;
    target_wide : UnicodeString;
{$ENDIF}
begin
    if nc_path_exists(target_path) then
    begin
        nc_raise_error(nc_error_conflict, 'The destination already exists.', 409);
    end;

    {$IFDEF WINDOWS}
    source_wide := UTF8Decode(source_path);
    target_wide := UTF8Decode(target_path);

    if not MoveFileExW(PWideChar(source_wide), PWideChar(target_wide), nc_movefile_write_through) then
    begin
        nc_raise_error(nc_error_storage_failure,
            Format('Atomic move failed: %s', [SysErrorMessage(GetLastOSError)]));
    end;
    {$ELSE}
    if fpRename(PChar(source_path), PChar(target_path)) <> 0 then
    begin
        nc_raise_error(nc_error_storage_failure,
            Format('Atomic move failed: %s', [SysErrorMessage(fpGetErrNo)]));
    end;
    {$ENDIF}
end;

procedure nc_atomic_replace_file(source_path : string; target_path : string);
{$IFDEF WINDOWS}
var
    source_wide : UnicodeString;
    target_wide : UnicodeString;
{$ENDIF}
begin
    {$IFDEF WINDOWS}
    source_wide := UTF8Decode(source_path);
    target_wide := UTF8Decode(target_path);

    if not MoveFileExW(PWideChar(source_wide), PWideChar(target_wide),
        MOVEFILE_REPLACE_EXISTING or nc_movefile_write_through) then
    begin
        nc_raise_error(nc_error_storage_failure,
            Format('Atomic replacement failed: %s', [SysErrorMessage(GetLastOSError)]));
    end;
    {$ELSE}
    if fpRename(PChar(source_path), PChar(target_path)) <> 0 then
    begin
        nc_raise_error(nc_error_storage_failure,
            Format('Atomic replacement failed: %s', [SysErrorMessage(fpGetErrNo)]));
    end;
    {$ENDIF}
end;

procedure nc_delete_file_checked(path : string);
begin
    if nc_path_exists(path) and (not SysUtils.DeleteFile(path)) then
    begin
        nc_raise_error(nc_error_storage_failure, Format('Unable to delete file: %s', [path]));
    end;
end;

procedure nc_reserve_new_file(path : string);
{$IFDEF WINDOWS}
var
    error_code : DWORD;
    file_handle : THandle;
    path_wide : UnicodeString;
begin
    path_wide := UTF8Decode(path);
    file_handle := CreateFileW(PWideChar(path_wide), GENERIC_WRITE, 0, nil,
        CREATE_NEW, FILE_ATTRIBUTE_NORMAL, 0);

    if (file_handle = INVALID_HANDLE_VALUE) then
    begin
        error_code := GetLastError;

        if (error_code = ERROR_FILE_EXISTS) or
            (error_code = ERROR_ALREADY_EXISTS) then
        begin
            nc_raise_error(nc_error_conflict,
                'The destination file already exists.', 409);
        end;

        nc_raise_error(nc_error_storage_failure,
            Format('Unable to reserve destination file: %s',
            [SysErrorMessage(error_code)]));
    end;

    if not CloseHandle(file_handle) then
    begin
        SysUtils.DeleteFile(path);
        nc_raise_error(nc_error_storage_failure,
            'Unable to close the reserved destination file.');
    end;
end;
{$ENDIF}
{$IFDEF UNIX}
var
    error_code : cint;
    file_handle : cint;
begin
    repeat
        file_handle := fpOpen(PChar(path), O_WrOnly or O_Creat or O_Excl, 384);
    until (file_handle >= 0) or (fpGetErrNo <> ESysEINTR);

    if (file_handle < 0) then
    begin
        error_code := fpGetErrNo;

        if (error_code = ESysEEXIST) then
        begin
            nc_raise_error(nc_error_conflict,
                'The destination file already exists.', 409);
        end;

        nc_raise_error(nc_error_storage_failure,
            Format('Unable to reserve destination file: %s',
            [SysErrorMessage(error_code)]));
    end;

    if fpClose(file_handle) <> 0 then
    begin
        SysUtils.DeleteFile(path);
        nc_raise_error(nc_error_storage_failure,
            'Unable to close the reserved destination file.');
    end;
end;
{$ENDIF}

procedure nc_write_string_file_atomic(target_path : string; temp_dir : string; content : RawByteString);
var
    temp_path : string;
    temp_stream : TFileStream;
begin
    nc_ensure_directory(temp_dir);
    temp_path := nc_join_path(temp_dir, nc_make_unique_id + '.tmp');
    temp_stream := nil;

    try
        temp_stream := TFileStream.Create(temp_path, fmCreate, 384);

        if (Length(content) > 0) then
        begin
            temp_stream.WriteBuffer(Pointer(content)^, Length(content));
        end;

        if not FileFlush(temp_stream.Handle) then
        begin
            nc_raise_error(nc_error_storage_failure, 'Unable to flush temporary file.');
        end;

        FreeAndNil(temp_stream);
        nc_atomic_replace_file(temp_path, target_path);
    finally
        temp_stream.Free;

        if nc_path_exists(temp_path) then
        begin
            SysUtils.DeleteFile(temp_path);
        end;
    end;
end;

procedure nc_write_new_private_string_file_atomic(target_path : string;
    temp_dir : string; content : RawByteString);
var
    parent_path : string;
    reserved : Boolean;
begin
    parent_path := ExtractFileDir(target_path);

    if (parent_path <> '') then
    begin
        nc_assert_path_has_no_links(parent_path);
        nc_ensure_directory(parent_path);
        nc_assert_path_has_no_links(parent_path);
    end;

    nc_assert_path_has_no_links(temp_dir);
    nc_ensure_directory(temp_dir);
    nc_assert_path_has_no_links(temp_dir);
    nc_assert_path_has_no_links(target_path);
    reserved := false;

    try
        nc_reserve_new_file(target_path);
        reserved := true;
        nc_write_string_file_atomic(target_path, temp_dir, content);
        reserved := false;
    except
        if reserved and nc_path_exists(target_path) then
        begin
            SysUtils.DeleteFile(target_path);
        end;

        raise;
    end;
end;

initialization
    InitCriticalSection(nc_trusted_link_roots_lock);

finalization
    DoneCriticalSection(nc_trusted_link_roots_lock);

end.
