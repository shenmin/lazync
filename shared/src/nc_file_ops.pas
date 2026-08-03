unit nc_file_ops;

{$mode objfpc}{$H+}

interface

procedure nc_ensure_directory(path : string);
function nc_join_path(left_path : string; right_path : string) : string;
function nc_make_unique_id : string;
function nc_path_exists(path : string) : Boolean;
function nc_path_is_link(path : string) : Boolean;
procedure nc_assert_path_has_no_links(path : string);
procedure nc_copy_file_checked(source_path : string; target_path : string);
procedure nc_atomic_move_file(source_path : string; target_path : string);
procedure nc_atomic_replace_file(source_path : string; target_path : string);
procedure nc_delete_file_checked(path : string);
procedure nc_write_string_file_atomic(target_path : string; temp_dir : string; content : RawByteString);
procedure nc_write_new_private_string_file_atomic(target_path : string;
    temp_dir : string; content : RawByteString);

implementation

uses
    Classes,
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

function nc_make_unique_id : string;
var
    guid : TGUID;
begin
    if (CreateGUID(guid) <> 0) then
    begin
        nc_raise_error(nc_error_storage_failure, 'Unable to generate a unique identifier.');
    end;

    result := LowerCase(GUIDToString(guid));
    result := StringReplace(result, '{', '', [rfReplaceAll]);
    result := StringReplace(result, '}', '', [rfReplaceAll]);
    result := StringReplace(result, '-', '', [rfReplaceAll]);
end;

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

procedure nc_assert_path_has_no_links(path : string);
var
    current_path : string;
    parent_path : string;
begin
    current_path := ExcludeTrailingPathDelimiter(ExpandFileName(path));

    while (current_path <> '') do
    begin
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

end.
