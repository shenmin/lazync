unit nc_directory_watcher;

{$mode objfpc}{$H+}
{$codepage utf8}

interface

uses
    Classes,
    SyncObjs
    {$IFDEF WINDOWS},
    Windows
    {$ENDIF};

type
    Tnc_directory_change_action = (
        nc_directory_change_added,
        nc_directory_change_removed,
        nc_directory_change_modified,
        nc_directory_change_renamed_from,
        nc_directory_change_renamed_to,
        nc_directory_change_overflow
    );

    Tnc_directory_change = record
        action : Tnc_directory_change_action;
        relative_path : string;
    end;

    Tnc_directory_watcher = class(TThread)
    private
        f_change_head : Integer;
        f_changes : TList;
        f_lock : SyncObjs.TCriticalSection;
        f_started : Boolean;
        f_root_path : string;
        {$IFDEF WINDOWS}
        { Manual-reset event set by destroy. The read is overlapped and the
          thread waits on this event too, so a stop request can never be
          missed between checking Terminated and starting the next read. }
        f_stop_event : THandle;
        procedure enqueue_windows_buffer(buffer : Pointer;
            byte_count : LongWord);
        {$ENDIF}
        procedure enqueue_change(action : Tnc_directory_change_action;
            relative_path : string);
    protected
        procedure Execute; override;
    public
        constructor create(root_path : string);
        destructor destroy; override;
        function pop_change(out change : Tnc_directory_change) : Boolean;
        procedure start; reintroduce;
    end;

implementation

uses
    SysUtils;

const
    nc_directory_change_queue_limit = 65536;

type
    Tnc_directory_change_item = class
    public
        value : Tnc_directory_change;
    end;

{$IFDEF WINDOWS}
type
    Pnc_file_notify_information = ^Tnc_file_notify_information;
    Tnc_file_notify_information = record
        next_entry_offset : LongWord;
        action : LongWord;
        file_name_length : LongWord;
        file_name : array[0..0] of WideChar;
    end;

function CancelIoEx(file_handle : THandle;
    overlapped : Pointer) : LongBool; stdcall; external 'kernel32.dll';
{$ENDIF}

constructor Tnc_directory_watcher.create(root_path : string);
begin
    inherited Create(true);
    FreeOnTerminate := false;
    f_root_path := ExcludeTrailingPathDelimiter(ExpandFileName(root_path));
    f_changes := TList.Create;
    f_change_head := 0;
    f_lock := SyncObjs.TCriticalSection.Create;
    {$IFDEF WINDOWS}
    f_stop_event := CreateEvent(nil, true, false, nil);

    if f_stop_event = 0 then
    begin
        RaiseLastOSError;
    end;
    {$ENDIF}
end;

destructor Tnc_directory_watcher.destroy;
var
    index : Integer;
begin
    Terminate;
    {$IFDEF WINDOWS}
    if f_stop_event <> 0 then
    begin
        SetEvent(f_stop_event);
    end;
    {$ENDIF}

    { A thread that was never started (or whose constructor failed) is
      ended by the inherited destructor; WaitFor would block forever. }
    if f_started and (not Finished) then
    begin
        WaitFor;
    end;

    {$IFDEF WINDOWS}
    if f_stop_event <> 0 then
    begin
        CloseHandle(f_stop_event);
        f_stop_event := 0;
    end;
    {$ENDIF}

    f_lock.Acquire;
    try
        for index := f_changes.Count - 1 downto 0 do
        begin
            if Assigned(f_changes[index]) then
            begin
                TObject(f_changes[index]).Free;
            end;
        end;

        f_changes.Clear;
    finally
        f_lock.Release;
    end;

    f_lock.Free;
    f_changes.Free;
    inherited Destroy;
end;

procedure Tnc_directory_watcher.start;
begin
    f_started := true;
    inherited Start;
end;

procedure Tnc_directory_watcher.enqueue_change(
    action : Tnc_directory_change_action; relative_path : string);
var
    index : Integer;
    item : Tnc_directory_change_item;
begin
    relative_path := StringReplace(relative_path, '\', '/',
        [rfReplaceAll]);

    while (Length(relative_path) > 0) and
        (relative_path[1] = '/') do
    begin
        Delete(relative_path, 1, 1);
    end;

    f_lock.Acquire;
    try
        if f_changes.Count - f_change_head >=
            nc_directory_change_queue_limit then
        begin
            for index := f_change_head to f_changes.Count - 1 do
            begin
                TObject(f_changes[index]).Free;
            end;

            f_changes.Clear;
            f_change_head := 0;
            item := Tnc_directory_change_item.Create;
            item.value.action := nc_directory_change_overflow;
            item.value.relative_path := '';
            f_changes.Add(item);
            exit;
        end;

        if (action = nc_directory_change_modified) and
            (f_changes.Count > f_change_head) then
        begin
            item := Tnc_directory_change_item(
                f_changes[f_changes.Count - 1]);

            if (item.value.action = action) and
                (item.value.relative_path = relative_path) then
            begin
                exit;
            end;
        end;

        item := Tnc_directory_change_item.Create;
        item.value.action := action;
        item.value.relative_path := relative_path;
        f_changes.Add(item);
    finally
        f_lock.Release;
    end;
end;

function Tnc_directory_watcher.pop_change(
    out change : Tnc_directory_change) : Boolean;
var
    item : Tnc_directory_change_item;
begin
    change.action := nc_directory_change_overflow;
    change.relative_path := '';
    result := false;
    f_lock.Acquire;
    try
        if f_change_head >= f_changes.Count then
        begin
            exit;
        end;

        item := Tnc_directory_change_item(f_changes[f_change_head]);
        f_changes[f_change_head] := nil;
        Inc(f_change_head);
        change := item.value;
        item.Free;

        if f_change_head = f_changes.Count then
        begin
            f_changes.Clear;
            f_change_head := 0;
        end
        else if f_change_head >= 4096 then
        begin
            f_changes.Pack;
            f_change_head := 0;
        end;

        result := true;
    finally
        f_lock.Release;
    end;
end;

{$IFDEF WINDOWS}
procedure Tnc_directory_watcher.enqueue_windows_buffer(buffer : Pointer;
    byte_count : LongWord);
var
    action : Tnc_directory_change_action;
    entry : Pnc_file_notify_information;
    entry_offset : LongWord;
    name_length : Integer;
    relative_name : UnicodeString;
begin
    entry_offset := 0;

    while entry_offset < byte_count do
    begin
        entry := Pnc_file_notify_information(
            PByte(buffer) + entry_offset);
        name_length := entry^.file_name_length div SizeOf(WideChar);
        SetString(relative_name, PWideChar(@entry^.file_name[0]),
            name_length);

        case entry^.action of
            FILE_ACTION_ADDED:
                action := nc_directory_change_added;
            FILE_ACTION_REMOVED:
                action := nc_directory_change_removed;
            FILE_ACTION_MODIFIED:
                action := nc_directory_change_modified;
            FILE_ACTION_RENAMED_OLD_NAME:
                action := nc_directory_change_renamed_from;
            FILE_ACTION_RENAMED_NEW_NAME:
                action := nc_directory_change_renamed_to;
        else
            action := nc_directory_change_overflow;
        end;

        enqueue_change(action, UTF8Encode(relative_name));

        if entry^.next_entry_offset = 0 then
        begin
            break;
        end;

        Inc(entry_offset, entry^.next_entry_offset);
    end;
end;
{$ENDIF}

procedure Tnc_directory_watcher.Execute;
{$IFDEF WINDOWS}
const
    notify_filter = FILE_NOTIFY_CHANGE_FILE_NAME or
        FILE_NOTIFY_CHANGE_DIR_NAME or FILE_NOTIFY_CHANGE_SIZE or
        FILE_NOTIFY_CHANGE_LAST_WRITE or FILE_NOTIFY_CHANGE_CREATION;
    nc_error_notify_enum_dir = 1022;
var
    { LongWord elements keep the buffer DWORD-aligned as overlapped
      ReadDirectoryChangesW requires; 64 KiB is the limit for shares. }
    buffer : array[0..16383] of LongWord;
    bytes_returned : DWord;
    directory_handle : THandle;
    io_event : THandle;
    overlapped : TOverlapped;
    root_wide : UnicodeString;
    wait_handles : array[0..1] of THandle;
    wait_result : DWord;
begin
    io_event := CreateEvent(nil, true, false, nil);

    if io_event = 0 then
    begin
        enqueue_change(nc_directory_change_overflow, '');
        exit;
    end;

    root_wide := UTF8Decode(f_root_path);
    directory_handle := CreateFileW(PWideChar(root_wide),
        FILE_LIST_DIRECTORY, FILE_SHARE_READ or FILE_SHARE_WRITE or
        FILE_SHARE_DELETE, nil, OPEN_EXISTING,
        FILE_FLAG_BACKUP_SEMANTICS or FILE_FLAG_OVERLAPPED, 0);

    if directory_handle = INVALID_HANDLE_VALUE then
    begin
        CloseHandle(io_event);
        enqueue_change(nc_directory_change_overflow, '');
        exit;
    end;

    try
        while not Terminated do
        begin
            FillChar(overlapped, SizeOf(overlapped), 0);
            ResetEvent(io_event);
            overlapped.hEvent := io_event;

            if not ReadDirectoryChangesW(directory_handle, @buffer[0],
                SizeOf(buffer), true, notify_filter, nil, @overlapped,
                nil) then
            begin
                if not Terminated then
                begin
                    enqueue_change(nc_directory_change_overflow, '');
                end;

                break;
            end;

            wait_handles[0] := io_event;
            wait_handles[1] := f_stop_event;
            wait_result := WaitForMultipleObjects(2, @wait_handles[0], false,
                INFINITE);

            if wait_result <> WAIT_OBJECT_0 then
            begin
                { Stopping, or the wait failed: cancel the read and let it
                  finish before the buffer goes out of scope. }
                CancelIoEx(directory_handle, @overlapped);
                GetOverlappedResult(directory_handle, overlapped,
                    bytes_returned, true);
                break;
            end;

            bytes_returned := 0;

            if not GetOverlappedResult(directory_handle, overlapped,
                bytes_returned, false) then
            begin
                if GetLastError = nc_error_notify_enum_dir then
                begin
                    { Too many changes for the buffer. }
                    enqueue_change(nc_directory_change_overflow, '');
                    continue;
                end;

                if not Terminated then
                begin
                    enqueue_change(nc_directory_change_overflow, '');
                end;

                break;
            end;

            if bytes_returned = 0 then
            begin
                enqueue_change(nc_directory_change_overflow, '');
            end
            else
            begin
                enqueue_windows_buffer(@buffer[0], bytes_returned);
            end;
        end;
    finally
        CloseHandle(directory_handle);
        CloseHandle(io_event);
    end;
end;
{$ELSE}
begin
    while not Terminated do
    begin
        Sleep(250);
    end;
end;
{$ENDIF}

end.
