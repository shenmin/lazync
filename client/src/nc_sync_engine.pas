unit nc_sync_engine;

{$mode objfpc}{$H+}
{$codepage utf8}

interface

uses
    Classes,
    SyncObjs,
    nc_directory_watcher,
    nc_http_client,
    nc_shell_status,
    nc_sync_state;

type
    Tnc_sync_engine = class;

    Tnc_transfer_kind = (
        nc_transfer_upload,
        nc_transfer_download
    );

    Tnc_transfer_worker = class(TThread)
    private
        f_kind : Tnc_transfer_kind;
        f_owner : Tnc_sync_engine;
    protected
        procedure Execute; override;
    public
        constructor create(owner : Tnc_sync_engine;
            kind : Tnc_transfer_kind);
    end;

    Tnc_sync_event_kind = (
        nc_sync_started,
        nc_sync_uploaded,
        nc_sync_downloaded,
        nc_sync_deleted,
        nc_sync_directory_uploaded,
        nc_sync_directory_downloaded,
        nc_sync_conflict,
        nc_sync_error,
        nc_sync_stopped
    );

    Tnc_sync_event = record
        kind : Tnc_sync_event_kind;
        relative_path : string;
        message : string;
        status_code : Integer;
        connection_failure : Boolean;
    end;

    Tnc_sync_engine = class(TThread)
    private
        f_account_id : string;
        f_binding_id : string;
        f_session_token : string;
        f_ca_file : string;
        f_certificate_pin_sha256 : string;
        f_active_transfers : TStringList;
        f_directory_state : TStringList;
        f_download_job_head : Integer;
        f_download_jobs : TList;
        f_download_worker : Tnc_transfer_worker;
        f_event_lock : TCriticalSection;
        f_events : TList;
        f_failures : TStringList;
        f_filters : TStringList;
        f_folder_lock : TFileStream;
        f_folder_path : string;
        f_last_full_scan : QWord;
        f_last_remote_poll : QWord;
        f_local_dirty : TStringList;
        f_pending : TStringList;
        f_proxy_url : string;
        f_scan_interval_ms : Integer;
        f_scan_requested : LongInt;
        f_server_url : string;
        f_instance_id : string;
        f_binding_json_state_file : string;
        f_legacy_state_file : string;
        f_shell_status : Tnc_shell_status_publisher;
        f_started : Boolean;
        f_state : TStringList;
        f_state_dirty : Boolean;
        f_state_file : string;
        f_state_store : Tnc_sync_state_store;
        f_last_state_save : QWord;
        f_remote_cursor : string;
        f_transfer_lock : TCriticalSection;
        f_transfer_results : TList;
        f_upload_job_head : Integer;
        f_upload_jobs : TList;
        f_upload_worker : Tnc_transfer_worker;
        f_watcher : Tnc_directory_watcher;
        procedure acquire_folder_lock;
        function add_directory_state(relative_path : string) : Boolean;
        procedure add_event(kind : Tnc_sync_event_kind;
            relative_path : string; message : string; status_code : Integer = 0;
            connection_failure : Boolean = false);
        procedure collect_files(current_path : string; relative_prefix : string;
            files : TStringList; directories : TStringList);
        procedure cleanup_obsolete_download_partials(
            downloads_path : string; relative_path : string;
            current_part_path : string);
        procedure cleanup_stale_download_partials;
        procedure clear_object_list(list : TStringList);
        procedure clear_transfer_list(list : TList);
        procedure drain_directory_changes;
        procedure enqueue_download(remote_item : TObject;
            local_item : TObject);
        procedure enqueue_upload(file_item : TObject;
            expected_hash : string);
        procedure execute_download_job(job_object : TObject;
            result_object : TObject);
        procedure execute_upload_job(job_object : TObject;
            result_object : TObject);
        function file_is_filtered(relative_path : string;
            is_dir : Boolean) : Boolean;
        function file_signature(size : Int64; modified : Int64) : string;
        function failure_is_waiting(relative_path : string;
            signature : string) : Boolean;
        function fetch_remote_files(http_client : Tnc_http_client;
            read_roots : TStrings;
            out sync_scope_known : Boolean) : TStringList;
        function fetch_remote_directories(
            http_client : Tnc_http_client) : TStringList;
        function get_current_file_info(file_path : string; out size : Int64;
            out modified : Int64) : Boolean;
        function local_file_path(relative_path : string) : string;
        procedure flush_state(force : Boolean);
        procedure load_state;
        function local_path_is_current(relative_path : string) : Boolean;
        function pop_transfer_job(kind : Tnc_transfer_kind) : TObject;
        procedure poll_remote_changes(http_client : Tnc_http_client);
        procedure process_local_changes(http_client : Tnc_http_client);
        procedure process_remote_change_file(relative_path : string;
            action : string; http_client : Tnc_http_client);
        procedure process_remote_change_directory(relative_path : string;
            action : string);
        procedure process_transfer_results;
        procedure push_transfer_result(result_object : TObject);
        procedure process_remote_file(remote_object : TObject;
            local_files : TStringList);
        procedure process_remote_deletions(remote_files : TStringList;
            read_roots : TStrings;
            sync_scope_known : Boolean; http_client : Tnc_http_client;
            var state_changed : Boolean);
        procedure process_remote_directory(relative_path : string;
            local_files : TStringList; local_directories : TStringList;
            var state_changed : Boolean);
        procedure process_directory(relative_path : string;
            remote_files : TStringList; remote_directories : TStringList;
            http_client : Tnc_http_client; var state_changed : Boolean);
        procedure process_file(file_item : TObject);
        procedure register_failure(relative_path : string; signature : string;
            retry_delay_ms : QWord);
        function remote_path_is_readable(relative_path : string;
            read_roots : TStrings) : Boolean;
        procedure remove_list_item(list : TStringList; index : Integer);
        procedure run_scan(http_client : Tnc_http_client);
        procedure save_state;
        procedure start_transfer_workers;
        procedure stop_transfer_workers;
        procedure publish_shell_status(files : TStringList);
        procedure set_shell_status(file_path : string;
            status : Tnc_shell_file_status);
        procedure set_state(relative_path : string; size : Int64;
            modified : Int64; content_hash : string);
        procedure sleep_interruptible(delay_ms : Integer);
    protected
        procedure Execute; override;
    public
        constructor create(server_url : string; session_token : string;
            ca_file : string; proxy_url : string; folder_path : string;
            filters : TStrings; scan_interval_ms : Integer = 2000;
            shell_mapping_name : UnicodeString = '';
            instance_id : string = ''; account_id : string = '';
            binding_id : string = '';
            certificate_pin_sha256 : string = '');
        destructor destroy; override;
        function pop_event(out sync_event : Tnc_sync_event) : Boolean;
        procedure request_scan;
        procedure start; reintroduce;
        procedure touch_shell_status;
    end;

implementation

uses
    fpjson,
    jsonparser,
    SysUtils,
    synacode,
    nc_errors,
    nc_file_ops,
    nc_filter_rules,
    nc_hash,
    nc_managed_folder,
    nc_path_rules;

const
    nc_max_sync_file_bytes = Int64(2000000000000);
    nc_sync_retry_delay_ms = 30000;
    nc_sync_conflict_retry_delay_ms = 300000;
    nc_sync_full_reconcile_interval_ms = 900000;
    nc_sync_loop_interval_ms = 100;
    nc_sync_state_save_interval_ms = 30000;
    nc_sync_download_partial_retention_days = 7;

type
    Tnc_sync_http_error = class(Tnc_error)
    private
        f_connection_failure : Boolean;
    public
        constructor create(const response : Tnc_http_result); reintroduce;

        property connection_failure : Boolean read f_connection_failure;
    end;

    Tnc_sync_event_item = class
    public
        value : Tnc_sync_event;
    end;

    Tnc_sync_file_item = class
    public
        file_path : string;
        modified : Int64;
        relative_path : string;
        size : Int64;
    end;

    Tnc_sync_pending_item = class
    public
        signature : string;
    end;

    Tnc_sync_remote_item = class
    public
        content_hash : string;
        relative_path : string;
        size : Int64;
    end;

    Tnc_sync_failure_item = class
    public
        retry_at : QWord;
        signature : string;
    end;

    Tnc_transfer_job = class
    public
        kind : Tnc_transfer_kind;
        relative_path : string;
        file_path : string;
        size : Int64;
        modified : Int64;
        content_hash : string;
        expected_hash : string;
        local_existed : Boolean;
        local_size : Int64;
        local_modified : Int64;
    end;

    Tnc_transfer_result_item = class
    public
        job : Tnc_transfer_job;
        success : Boolean;
        transferred : Boolean;
        conflict : Boolean;
        status_code : Integer;
        connection_failure : Boolean;
        error_message : string;
        final_hash : string;
        final_size : Int64;
        final_modified : Int64;
        destructor destroy; override;
    end;

function nc_sync_error_connection_failure(err : Tnc_error) : Boolean;
    forward;

destructor Tnc_transfer_result_item.destroy;
begin
    job.Free;
    inherited Destroy;
end;

constructor Tnc_transfer_worker.create(owner : Tnc_sync_engine;
    kind : Tnc_transfer_kind);
begin
    inherited Create(true);
    FreeOnTerminate := false;
    f_owner := owner;
    f_kind := kind;
end;

procedure Tnc_transfer_worker.Execute;
var
    job : TObject;
    result_item : Tnc_transfer_result_item;
begin
    while (not Terminated) and (not f_owner.Terminated) do
    begin
        job := f_owner.pop_transfer_job(f_kind);

        if not Assigned(job) then
        begin
            Sleep(25);
            continue;
        end;

        result_item := Tnc_transfer_result_item.Create;
        result_item.job := Tnc_transfer_job(job);
        result_item.success := false;
        result_item.transferred := false;
        result_item.conflict := false;
        result_item.status_code := 0;
        result_item.connection_failure := false;
        result_item.error_message := '';
        result_item.final_hash := '';
        result_item.final_size := 0;
        result_item.final_modified := 0;
        try
            try
                if f_kind = nc_transfer_upload then
                begin
                    f_owner.execute_upload_job(job, result_item);
                end
                else
                begin
                    f_owner.execute_download_job(job, result_item);
                end;
            except
                on sync_err : Tnc_error do
                begin
                    result_item.error_message := sync_err.Message;
                    result_item.status_code := sync_err.http_status;
                    result_item.conflict :=
                        (sync_err.http_status = 409) or
                        (sync_err.http_status = 412);
                    result_item.connection_failure :=
                        nc_sync_error_connection_failure(sync_err);
                end;

                on err : Exception do
                begin
                    result_item.error_message := err.Message;
                end;
            end;

            f_owner.push_transfer_result(result_item);
            result_item := nil;
        finally
            result_item.Free;
        end;
    end;
end;

constructor Tnc_sync_http_error.create(const response : Tnc_http_result);
begin
    inherited create(response.error_code, response.error_message,
        response.status_code);
    f_connection_failure := response.connection_failure;
end;

function nc_sync_error_connection_failure(err : Tnc_error) : Boolean;
begin
    result := (err is Tnc_sync_http_error) and
        Tnc_sync_http_error(err).connection_failure;
end;

function nc_search_record_modified(const search_rec : TSearchRec) : Int64;
var
    timestamp : TTimeStamp;
begin
    timestamp := DateTimeToTimeStamp(search_rec.TimeStamp);
    result := Int64(timestamp.Date) * MSecsPerDay + timestamp.Time;
end;

procedure nc_initialize_path_list(list : TStringList);
begin
    list.CaseSensitive := true;
    list.Duplicates := dupError;
    list.Sorted := true;
end;

constructor Tnc_sync_engine.create(server_url : string; session_token : string;
    ca_file : string; proxy_url : string; folder_path : string;
    filters : TStrings; scan_interval_ms : Integer;
    shell_mapping_name : UnicodeString; instance_id : string;
    account_id : string; binding_id : string;
    certificate_pin_sha256 : string);
var
    state_name : string;
begin
    inherited Create(true);
    FreeOnTerminate := false;

    if (scan_interval_ms < 200) or (scan_interval_ms > 60000) then
    begin
        raise Exception.Create('Sync scan interval is out of range.');
    end;

    f_server_url := Trim(server_url);

    while (Length(f_server_url) > 0) and
        (f_server_url[Length(f_server_url)] = '/') do
    begin
        Delete(f_server_url, Length(f_server_url), 1);
    end;

    f_session_token := session_token;
    f_instance_id := LowerCase(Trim(instance_id));
    f_account_id := LowerCase(Trim(account_id));
    f_binding_id := LowerCase(Trim(binding_id));
    f_ca_file := Trim(ca_file);
    f_certificate_pin_sha256 := LowerCase(Trim(
        certificate_pin_sha256));
    f_proxy_url := Trim(proxy_url);
    f_folder_path := ExpandFileName(Trim(folder_path));
    f_scan_interval_ms := scan_interval_ms;
    f_scan_requested := 0;
    f_started := false;
    f_last_full_scan := 0;
    f_last_remote_poll := 0;
    f_last_state_save := 0;
    f_remote_cursor := '';
    f_state_dirty := false;
    f_event_lock := TCriticalSection.Create;
    f_transfer_lock := TCriticalSection.Create;
    f_events := TList.Create;
    f_transfer_results := TList.Create;
    f_upload_jobs := TList.Create;
    f_download_jobs := TList.Create;
    f_upload_job_head := 0;
    f_download_job_head := 0;
    f_active_transfers := TStringList.Create;
    f_directory_state := TStringList.Create;
    f_failures := TStringList.Create;
    f_filters := TStringList.Create;
    f_pending := TStringList.Create;
    f_local_dirty := TStringList.Create;
    f_state := TStringList.Create;
    f_state_store := Tnc_sync_state_store.create(f_server_url,
        f_instance_id, f_account_id, f_binding_id);
    f_upload_worker := nil;
    f_download_worker := nil;
    f_watcher := nil;
    f_shell_status := Tnc_shell_status_publisher.create(f_folder_path,
        shell_mapping_name);
    nc_initialize_path_list(f_directory_state);
    nc_initialize_path_list(f_active_transfers);
    nc_initialize_path_list(f_failures);
    nc_initialize_path_list(f_local_dirty);
    nc_initialize_path_list(f_pending);
    nc_initialize_path_list(f_state);

    if Assigned(filters) then
    begin
        f_filters.Assign(filters);
    end;

    f_legacy_state_file := nc_join_path(nc_join_path(f_folder_path,
        '.lazync-client'), 'state-' + Copy(nc_sha256_string(
        LowerCase(f_server_url)), 1, 32) + '.json');

    if f_binding_id <> '' then
    begin
        f_binding_json_state_file := nc_join_path(nc_join_path(
            f_folder_path, '.lazync-client'), 'state-' +
            f_binding_id + '.json');
        state_name := 'state-' + f_binding_id + '.state';
    end
    else
    begin
        f_binding_json_state_file := '';
        state_name := 'state-' + Copy(nc_sha256_string(
            LowerCase(f_server_url)), 1, 32) + '.state';
    end;
    f_state_file := nc_join_path(nc_join_path(f_folder_path,
        '.lazync-client'), state_name);
end;

destructor Tnc_sync_engine.destroy;
var
    event_item : Tnc_sync_event_item;
begin
    Terminate;

    if f_started then
    begin
        WaitFor;
    end;

    while Assigned(f_events) and (f_events.Count > 0) do
    begin
        event_item := Tnc_sync_event_item(f_events[f_events.Count - 1]);
        f_events.Delete(f_events.Count - 1);
        event_item.Free;
    end;

    if Assigned(f_failures) then
    begin
        clear_object_list(f_failures);
    end;

    if Assigned(f_pending) then
    begin
        clear_object_list(f_pending);
    end;

    if Assigned(f_state) then
    begin
        clear_object_list(f_state);
    end;
    clear_transfer_list(f_upload_jobs);
    clear_transfer_list(f_download_jobs);
    clear_transfer_list(f_transfer_results);
    f_upload_job_head := 0;
    f_download_job_head := 0;
    f_folder_lock.Free;
    f_shell_status.Free;
    f_state_store.Free;
    f_state.Free;
    f_pending.Free;
    f_local_dirty.Free;
    f_filters.Free;
    f_failures.Free;
    f_directory_state.Free;
    f_active_transfers.Free;
    f_upload_jobs.Free;
    f_download_jobs.Free;
    f_transfer_results.Free;
    f_transfer_lock.Free;
    f_events.Free;
    f_event_lock.Free;
    f_session_token := '';
    inherited Destroy;
end;

procedure Tnc_sync_engine.start;
begin
    if f_started then
    begin
        raise Exception.Create('Sync engine has already been started.');
    end;

    inherited Start;
    f_started := true;
end;

procedure Tnc_sync_engine.request_scan;
begin
    InterlockedExchange(f_scan_requested, 1);
end;

function Tnc_sync_engine.add_directory_state(
    relative_path : string) : Boolean;
begin
    result := f_directory_state.IndexOf(relative_path) < 0;

    if result then
    begin
        f_directory_state.Add(relative_path);
    end;
end;

procedure Tnc_sync_engine.touch_shell_status;
begin
    f_shell_status.touch;
end;

procedure Tnc_sync_engine.clear_object_list(list : TStringList);
var
    index : Integer;
begin
    for index := list.Count - 1 downto 0 do
    begin
        list.Objects[index].Free;
    end;

    list.Clear;
end;

procedure Tnc_sync_engine.clear_transfer_list(list : TList);
var
    index : Integer;
begin
    if not Assigned(list) then
    begin
        exit;
    end;

    for index := list.Count - 1 downto 0 do
    begin
        TObject(list[index]).Free;
    end;

    list.Clear;
end;

procedure Tnc_sync_engine.cleanup_obsolete_download_partials(
    downloads_path : string; relative_path : string;
    current_part_path : string);
var
    candidate_path : string;
    part_prefix : string;
    search_rec : TSearchRec;
begin
    part_prefix := Copy(nc_sha256_string(relative_path), 1, 32) + '-';

    if FindFirst(IncludeTrailingPathDelimiter(downloads_path) +
        part_prefix + '*.part', faAnyFile, search_rec) <> 0 then
    begin
        exit;
    end;

    try
        repeat
            candidate_path := nc_join_path(downloads_path, search_rec.Name);

            if ((search_rec.Attr and faDirectory) = 0) and
                (not SameFileName(candidate_path, current_part_path)) and
                (not nc_path_is_link(candidate_path)) then
            begin
                SysUtils.DeleteFile(candidate_path);
            end;
        until FindNext(search_rec) <> 0;
    finally
        FindClose(search_rec);
    end;
end;

procedure Tnc_sync_engine.cleanup_stale_download_partials;
var
    candidate_path : string;
    downloads_path : string;
    modified_time : TDateTime;
    search_rec : TSearchRec;
begin
    downloads_path := nc_join_path(nc_join_path(f_folder_path,
        '.lazync-client'), 'downloads');

    if not DirectoryExists(downloads_path) then
    begin
        exit;
    end;

    nc_assert_path_has_no_links(downloads_path);

    if FindFirst(IncludeTrailingPathDelimiter(downloads_path) + '*.part',
        faAnyFile, search_rec) <> 0 then
    begin
        exit;
    end;

    try
        repeat
            candidate_path := nc_join_path(downloads_path, search_rec.Name);

            if ((search_rec.Attr and faDirectory) = 0) and
                (not nc_path_is_link(candidate_path)) and
                FileAge(candidate_path, modified_time, false) and
                (Now - modified_time >=
                nc_sync_download_partial_retention_days) then
            begin
                SysUtils.DeleteFile(candidate_path);
            end;
        until FindNext(search_rec) <> 0;
    finally
        FindClose(search_rec);
    end;
end;

function Tnc_sync_engine.pop_transfer_job(
    kind : Tnc_transfer_kind) : TObject;
var
    head_index : Integer;
    jobs : TList;
begin
    result := nil;
    f_transfer_lock.Acquire;
    try
        if kind = nc_transfer_upload then
        begin
            jobs := f_upload_jobs;
            head_index := f_upload_job_head;
        end
        else
        begin
            jobs := f_download_jobs;
            head_index := f_download_job_head;
        end;

        if head_index < jobs.Count then
        begin
            result := TObject(jobs[head_index]);
            jobs[head_index] := nil;
            Inc(head_index);

            if head_index >= jobs.Count then
            begin
                jobs.Clear;
                head_index := 0;
            end
            else if head_index >= 4096 then
            begin
                jobs.Pack;
                head_index := 0;
            end;
        end;

        if kind = nc_transfer_upload then
        begin
            f_upload_job_head := head_index;
        end
        else
        begin
            f_download_job_head := head_index;
        end;
    finally
        f_transfer_lock.Release;
    end;
end;

procedure Tnc_sync_engine.push_transfer_result(result_object : TObject);
begin
    f_transfer_lock.Acquire;
    try
        f_transfer_results.Add(result_object);
    finally
        f_transfer_lock.Release;
    end;
end;

procedure Tnc_sync_engine.start_transfer_workers;
begin
    if Assigned(f_upload_worker) or Assigned(f_download_worker) then
    begin
        raise Exception.Create('Transfer workers are already running.');
    end;

    f_upload_worker := Tnc_transfer_worker.create(self,
        nc_transfer_upload);
    f_download_worker := Tnc_transfer_worker.create(self,
        nc_transfer_download);
    f_upload_worker.Start;
    f_download_worker.Start;
end;

procedure Tnc_sync_engine.stop_transfer_workers;
begin
    if Assigned(f_upload_worker) then
    begin
        f_upload_worker.Terminate;
    end;

    if Assigned(f_download_worker) then
    begin
        f_download_worker.Terminate;
    end;

    if Assigned(f_upload_worker) then
    begin
        f_upload_worker.WaitFor;
    end;

    if Assigned(f_download_worker) then
    begin
        f_download_worker.WaitFor;
    end;

    FreeAndNil(f_upload_worker);
    FreeAndNil(f_download_worker);
end;

procedure Tnc_sync_engine.enqueue_upload(file_item : TObject;
    expected_hash : string);
var
    item : Tnc_sync_file_item;
    job : Tnc_transfer_job;
begin
    item := Tnc_sync_file_item(file_item);

    if f_active_transfers.IndexOf(item.relative_path) >= 0 then
    begin
        exit;
    end;

    job := Tnc_transfer_job.Create;
    job.kind := nc_transfer_upload;
    job.relative_path := item.relative_path;
    job.file_path := item.file_path;
    job.size := item.size;
    job.modified := item.modified;
    job.content_hash := '';
    job.expected_hash := expected_hash;
    job.local_existed := true;
    job.local_size := item.size;
    job.local_modified := item.modified;
    f_active_transfers.Add(item.relative_path);
    set_shell_status(item.file_path, nc_shell_status_uploading);
    f_transfer_lock.Acquire;
    try
        f_upload_jobs.Add(job);
        job := nil;
    finally
        f_transfer_lock.Release;
        job.Free;
    end;
end;

procedure Tnc_sync_engine.enqueue_download(remote_item : TObject;
    local_item : TObject);
var
    job : Tnc_transfer_job;
    local_file : Tnc_sync_file_item;
    remote_file : Tnc_sync_remote_item;
begin
    remote_file := Tnc_sync_remote_item(remote_item);

    if f_active_transfers.IndexOf(remote_file.relative_path) >= 0 then
    begin
        exit;
    end;

    job := Tnc_transfer_job.Create;
    job.kind := nc_transfer_download;
    job.relative_path := remote_file.relative_path;
    job.file_path := local_file_path(remote_file.relative_path);
    job.size := remote_file.size;
    job.modified := 0;
    job.content_hash := remote_file.content_hash;
    job.expected_hash := '';
    job.local_existed := Assigned(local_item);

    if Assigned(local_item) then
    begin
        local_file := Tnc_sync_file_item(local_item);
        job.local_size := local_file.size;
        job.local_modified := local_file.modified;
    end
    else
    begin
        job.local_size := 0;
        job.local_modified := 0;
    end;

    f_active_transfers.Add(remote_file.relative_path);
    set_shell_status(job.file_path, nc_shell_status_uploading);
    f_transfer_lock.Acquire;
    try
        f_download_jobs.Add(job);
        job := nil;
    finally
        f_transfer_lock.Release;
        job.Free;
    end;
end;

procedure Tnc_sync_engine.execute_upload_job(job_object : TObject;
    result_object : TObject);
var
    chunk : RawByteString;
    chunk_hash : string;
    chunk_size : Int64;
    chunk_stream : TMemoryStream;
    content_hash : string;
    data : TJSONData;
    file_stream : TFileStream;
    http_client : Tnc_http_client;
    job : Tnc_transfer_job;
    json : TJSONObject;
    read_count : LongInt;
    received_bytes : Int64;
    response : Tnc_http_result;
    response_content : RawByteString;
    response_hash : string;
    result_item : Tnc_transfer_result_item;
    upload_id : string;
    url : string;
begin
    job := Tnc_transfer_job(job_object);
    result_item := Tnc_transfer_result_item(result_object);
    file_stream := nil;
    http_client := nil;
    chunk_stream := nil;
    data := nil;
    try
        nc_assert_path_has_no_links(job.file_path);
        file_stream := TFileStream.Create(job.file_path,
            fmOpenRead or fmShareDenyWrite);

        if file_stream.Size <> job.size then
        begin
            raise Tnc_error.create('sync_conflict',
                'The local file changed before upload started.', 409);
        end;

        content_hash := nc_sha256_stream(file_stream);

        if (job.expected_hash <> '!absent') and
            (job.expected_hash = content_hash) then
        begin
            result_item.success := true;
            result_item.transferred := false;
            result_item.final_hash := content_hash;
            result_item.final_size := job.size;
            result_item.final_modified := job.modified;
            exit;
        end;

        http_client := Tnc_http_client.create;
        http_client.session_token := f_session_token;
        http_client.ca_file := f_ca_file;
        http_client.certificate_pin_sha256 :=
            f_certificate_pin_sha256;
        http_client.proxy_url := f_proxy_url;
        json := TJSONObject.Create;
        try
            json.Add('path', job.relative_path);
            json.Add('size', job.size);
            json.Add('sha256', content_hash);
            json.Add('expected_current_hash', job.expected_hash);
            response := http_client.post_json(f_server_url +
                '/api/v1/uploads/start', RawByteString(json.AsJSON),
                30000);
        finally
            json.Free;
        end;

        if not response.ok then
        begin
            raise Tnc_sync_http_error.create(response);
        end;

        response_content := response.body;
        SetCodePage(response_content, CP_UTF8, false);
        data := GetJSON(UTF8String(response_content));

        if not (data is TJSONObject) then
        begin
            raise Exception.Create(
                'Server returned an invalid upload session.');
        end;

        upload_id := LowerCase(TJSONObject(data).Get('upload_id', ''));
        chunk_size := TJSONObject(data).Get('chunk_size', Int64(0));
        received_bytes := TJSONObject(data).Get('received_bytes',
            Int64(-1));

        if (Length(upload_id) <> 32) or (chunk_size < 1) or
            (chunk_size > 67108864) or (received_bytes < 0) or
            (received_bytes > job.size) then
        begin
            raise Exception.Create(
                'Server returned invalid resumable upload state.');
        end;

        FreeAndNil(data);
        file_stream.Position := received_bytes;

        while received_bytes < job.size do
        begin
            if Terminated then
            begin
                raise Exception.Create('Upload was stopped.');
            end;

            if chunk_size > job.size - received_bytes then
            begin
                SetLength(chunk, job.size - received_bytes);
            end
            else
            begin
                SetLength(chunk, chunk_size);
            end;

            read_count := file_stream.Read(Pointer(chunk)^, Length(chunk));

            if read_count <> Length(chunk) then
            begin
                raise Tnc_error.create('sync_conflict',
                    'The local file changed while it was uploading.', 409);
            end;

            chunk_stream := TMemoryStream.Create;
            chunk_stream.WriteBuffer(Pointer(chunk)^, Length(chunk));
            chunk_stream.Position := 0;
            chunk_hash := nc_sha256_stream(chunk_stream);
            chunk_stream.Position := 0;
            url := f_server_url + '/api/v1/uploads/chunk?id=' +
                EncodeURLElement(upload_id) + '&offset=' +
                IntToStr(received_bytes);
            response := http_client.put_chunk(url, chunk_stream,
                chunk_hash, 120000);
            FreeAndNil(chunk_stream);

            if not response.ok then
            begin
                raise Tnc_sync_http_error.create(response);
            end;

            response_content := response.body;
            SetCodePage(response_content, CP_UTF8, false);
            data := GetJSON(UTF8String(response_content));

            if not (data is TJSONObject) or
                (TJSONObject(data).Get('upload_id', '') <> upload_id) or
                (TJSONObject(data).Get('received_bytes', Int64(-1)) <>
                received_bytes + Length(chunk)) then
            begin
                raise Exception.Create(
                    'Server returned an invalid chunk acknowledgement.');
            end;

            Inc(received_bytes, Length(chunk));
            FreeAndNil(data);
        end;

        response := http_client.post_json(f_server_url +
            '/api/v1/uploads/commit?id=' + EncodeURLElement(upload_id),
            '{}', 120000);

        if not response.ok then
        begin
            raise Tnc_sync_http_error.create(response);
        end;

        response_content := response.body;
        SetCodePage(response_content, CP_UTF8, false);
        data := GetJSON(UTF8String(response_content));

        if not (data is TJSONObject) then
        begin
            raise Exception.Create(
                'Server returned an invalid upload commit response.');
        end;

        response_hash := LowerCase(TJSONObject(data).Get('sha256', ''));

        if (response_hash <> content_hash) or
            (TJSONObject(data).Get('size', Int64(-1)) <> job.size) then
        begin
            raise Exception.Create(
                'Server returned unexpected committed file metadata.');
        end;

        result_item.success := true;
        result_item.transferred := true;
        result_item.status_code := response.status_code;
        result_item.final_hash := content_hash;
        result_item.final_size := job.size;
        result_item.final_modified := job.modified;
    finally
        data.Free;
        chunk_stream.Free;
        http_client.Free;
        file_stream.Free;
    end;
end;

procedure Tnc_sync_engine.execute_download_job(job_object : TObject;
    result_object : TObject);
var
    current_modified : Int64;
    current_size : Int64;
    delete_partial : Boolean;
    downloaded_hash : string;
    file_stream : TFileStream;
    http_client : Tnc_http_client;
    job : Tnc_transfer_job;
    parent_path : string;
    response : Tnc_http_result;
    result_item : Tnc_transfer_result_item;
    temp_directory : string;
    temp_path : string;
    url : string;
begin
    job := Tnc_transfer_job(job_object);
    result_item := Tnc_transfer_result_item(result_object);
    temp_directory := nc_join_path(nc_join_path(f_folder_path,
        '.lazync-client'), 'downloads');
    temp_path := nc_join_path(temp_directory,
        Copy(nc_sha256_string(job.relative_path), 1, 32) + '-' +
        job.content_hash + '.part');
    file_stream := nil;
    http_client := nil;
    delete_partial := false;
    try
        nc_assert_path_has_no_links(temp_directory);
        nc_ensure_directory(temp_directory);
        nc_assert_path_has_no_links(temp_directory);
        cleanup_obsolete_download_partials(temp_directory,
            job.relative_path, temp_path);

        if FileExists(temp_path) then
        begin
            file_stream := TFileStream.Create(temp_path,
                fmOpenReadWrite or fmShareDenyWrite);

            if file_stream.Size > job.size then
            begin
                file_stream.Size := 0;
            end;
        end
        else
        begin
            file_stream := TFileStream.Create(temp_path, fmCreate);
        end;

        file_stream.Position := file_stream.Size;
        http_client := Tnc_http_client.create;
        http_client.session_token := f_session_token;
        http_client.ca_file := f_ca_file;
        http_client.certificate_pin_sha256 :=
            f_certificate_pin_sha256;
        http_client.proxy_url := f_proxy_url;
        url := f_server_url + '/api/v1/files/content?path=' +
            EncodeURLElement(job.relative_path);

        if file_stream.Size < job.size then
        begin
            response := http_client.get_stream_range(url, file_stream,
                file_stream.Size, job.size - file_stream.Size,
                job.content_hash, 120000);
        end
        else
        begin
            response.ok := true;
            response.status_code := 200;
        end;

        if not response.ok then
        begin
            delete_partial := file_stream.Size = 0;
            raise Tnc_sync_http_error.create(response);
        end;

        if file_stream.Size <> job.size then
        begin
            delete_partial := true;
            raise Exception.Create(
                'Downloaded file size does not match remote metadata.');
        end;

        if not FileFlush(file_stream.Handle) then
        begin
            raise Exception.Create('Unable to flush downloaded content.');
        end;

        FreeAndNil(file_stream);
        downloaded_hash := nc_sha256_file(temp_path);

        if downloaded_hash <> job.content_hash then
        begin
            delete_partial := true;
            raise Exception.Create(
                'Downloaded file hash does not match remote metadata.');
        end;

        if job.local_existed then
        begin
            if (not get_current_file_info(job.file_path, current_size,
                current_modified)) or (current_size <> job.local_size) or
                (current_modified <> job.local_modified) then
            begin
                raise Tnc_error.create('sync_conflict',
                    'The local file changed while the remote file was downloading.',
                    409);
            end;
        end
        else if nc_path_exists(job.file_path) then
        begin
            raise Tnc_error.create('sync_conflict',
                'A local entry appeared while the remote file was downloading.',
                409);
        end;

        parent_path := ExtractFileDir(job.file_path);
        nc_assert_path_has_no_links(parent_path);
        nc_ensure_directory(parent_path);
        nc_assert_path_has_no_links(parent_path);
        nc_assert_path_has_no_links(job.file_path);
        nc_atomic_replace_file(temp_path, job.file_path);
        temp_path := '';

        if not get_current_file_info(job.file_path, current_size,
            current_modified) then
        begin
            raise Exception.Create(
                'Downloaded file disappeared after installation.');
        end;

        result_item.success := true;
        result_item.transferred := true;
        result_item.status_code := response.status_code;
        result_item.final_hash := downloaded_hash;
        result_item.final_size := current_size;
        result_item.final_modified := current_modified;
    finally
        http_client.Free;
        file_stream.Free;

        if delete_partial and (temp_path <> '') and
            nc_path_exists(temp_path) then
        begin
            SysUtils.DeleteFile(temp_path);
        end;
    end;
end;

function Tnc_sync_engine.local_path_is_current(
    relative_path : string) : Boolean;
var
    modified : Int64;
    size : Int64;
    state_index : Integer;
    state_item : Tnc_sync_state_item;
begin
    result := false;
    state_index := f_state.IndexOf(relative_path);

    if state_index < 0 then
    begin
        exit;
    end;

    state_item := Tnc_sync_state_item(f_state.Objects[state_index]);

    if get_current_file_info(local_file_path(relative_path), size,
        modified) then
    begin
        result := (size = state_item.size) and
            (modified = state_item.modified);
    end;
end;

procedure Tnc_sync_engine.process_transfer_results;
var
    active_index : Integer;
    current_modified : Int64;
    current_size : Int64;
    failure_index : Integer;
    local_dirty_index : Integer;
    pending_index : Integer;
    result_item : Tnc_transfer_result_item;
    signature : string;
    state_changed : Boolean;
begin
    state_changed := false;

    while true do
    begin
        result_item := nil;
        f_transfer_lock.Acquire;
        try
            if f_transfer_results.Count > 0 then
            begin
                result_item := Tnc_transfer_result_item(
                    f_transfer_results[0]);
                f_transfer_results.Delete(0);
            end;
        finally
            f_transfer_lock.Release;
        end;

        if not Assigned(result_item) then
        begin
            break;
        end;

        try
            active_index := f_active_transfers.IndexOf(
                result_item.job.relative_path);

            if active_index >= 0 then
            begin
                f_active_transfers.Delete(active_index);
            end;

            signature := file_signature(result_item.job.size,
                result_item.job.modified);

            if result_item.success then
            begin
                set_state(result_item.job.relative_path,
                    result_item.final_size, result_item.final_modified,
                    result_item.final_hash);
                state_changed := true;
                pending_index := f_pending.IndexOf(
                    result_item.job.relative_path);

                if pending_index >= 0 then
                begin
                    remove_list_item(f_pending, pending_index);
                end;

                failure_index := f_failures.IndexOf(
                    result_item.job.relative_path);

                if failure_index >= 0 then
                begin
                    remove_list_item(f_failures, failure_index);
                end;

                if result_item.job.kind = nc_transfer_upload then
                begin
                    if result_item.transferred then
                    begin
                        add_event(nc_sync_uploaded,
                            result_item.job.relative_path, '',
                            result_item.status_code);
                    end;

                    if (not get_current_file_info(
                        result_item.job.file_path, current_size,
                        current_modified)) or
                        (current_size <> result_item.job.size) or
                        (current_modified <> result_item.job.modified) then
                    begin
                        set_shell_status(result_item.job.file_path,
                            nc_shell_status_uploading);
                        add_event(nc_sync_error,
                            result_item.job.relative_path,
                            'The file changed after its uploaded snapshot and will be retried.');

                        if f_local_dirty.IndexOf(
                            result_item.job.relative_path) < 0 then
                        begin
                            f_local_dirty.Add(
                                result_item.job.relative_path);
                        end;
                    end
                    else
                    begin
                        set_shell_status(result_item.job.file_path,
                            nc_shell_status_synced);
                    end;
                end
                else
                begin
                    set_shell_status(result_item.job.file_path,
                        nc_shell_status_synced);
                    add_event(nc_sync_downloaded,
                        result_item.job.relative_path, '',
                        result_item.status_code);
                end;

                local_dirty_index := f_local_dirty.IndexOf(
                    result_item.job.relative_path);

                if (local_dirty_index >= 0) and
                    local_path_is_current(result_item.job.relative_path) then
                begin
                    f_local_dirty.Delete(local_dirty_index);
                end;
            end
            else
            begin
                set_shell_status(result_item.job.file_path,
                    nc_shell_status_error);

                if result_item.conflict then
                begin
                    add_event(nc_sync_conflict,
                        result_item.job.relative_path,
                        result_item.error_message,
                        result_item.status_code);
                    register_failure(result_item.job.relative_path,
                        signature, nc_sync_conflict_retry_delay_ms);
                end
                else
                begin
                    add_event(nc_sync_error,
                        result_item.job.relative_path,
                        result_item.error_message,
                        result_item.status_code,
                        result_item.connection_failure);
                    register_failure(result_item.job.relative_path,
                        signature, nc_sync_retry_delay_ms);
                end;
            end;
        finally
            result_item.Free;
        end;
    end;

    if state_changed then
    begin
        save_state;
    end;
end;

procedure Tnc_sync_engine.remove_list_item(list : TStringList; index : Integer);
var
    item : TObject;
begin
    item := list.Objects[index];
    list.Delete(index);
    item.Free;
end;

procedure Tnc_sync_engine.add_event(kind : Tnc_sync_event_kind;
    relative_path : string; message : string; status_code : Integer;
    connection_failure : Boolean);
var
    event_item : Tnc_sync_event_item;
begin
    event_item := Tnc_sync_event_item.Create;
    event_item.value.kind := kind;
    event_item.value.relative_path := relative_path;
    event_item.value.message := message;
    event_item.value.status_code := status_code;
    event_item.value.connection_failure := connection_failure;
    f_event_lock.Acquire;
    try
        f_events.Add(event_item);
    finally
        f_event_lock.Release;
    end;
end;

function Tnc_sync_engine.pop_event(out sync_event : Tnc_sync_event) : Boolean;
var
    event_item : Tnc_sync_event_item;
begin
    result := false;
    f_event_lock.Acquire;
    try
        if (f_events.Count = 0) then
        begin
            exit;
        end;

        event_item := Tnc_sync_event_item(f_events[0]);
        f_events.Delete(0);
        sync_event := event_item.value;
        event_item.Free;
        result := true;
    finally
        f_event_lock.Release;
    end;
end;

procedure Tnc_sync_engine.acquire_folder_lock;
var
    create_stream : TFileStream;
    lock_path : string;
begin
    lock_path := nc_join_path(nc_join_path(f_folder_path,
        '.lazync-client'), 'sync.lock');
    nc_assert_path_has_no_links(lock_path);

    if not FileExists(lock_path) then
    begin
        create_stream := TFileStream.Create(lock_path, fmCreate);
        create_stream.Free;
    end;

    try
        f_folder_lock := TFileStream.Create(lock_path,
            fmOpenReadWrite or fmShareExclusive);
    except
        on err : Exception do
        begin
            raise Tnc_error.create('sync_folder_in_use',
                'The managed folder is already used by another Lazync process.',
                409);
        end;
    end;
end;

function Tnc_sync_engine.file_is_filtered(relative_path : string;
    is_dir : Boolean) : Boolean;
var
    index : Integer;
    kind_text : string;
    pattern : string;
    rule : Tnc_filter_rule;
    separator_pos : Integer;
begin
    result := SameText(relative_path, '.lazync-client') or
        (Pos('.lazync-client/', LowerCase(relative_path)) = 1) or
        SameText(relative_path, 'desktop.ini');

    if result then
    begin
        exit;
    end;

    for index := 0 to f_filters.Count - 1 do
    begin
        separator_pos := Pos(': ', f_filters[index]);

        if (separator_pos <= 0) then
        begin
            continue;
        end;

        kind_text := Copy(f_filters[index], 1, separator_pos - 1);
        pattern := Copy(f_filters[index], separator_pos + 2, MaxInt);

        if (kind_text = 'file') then
        begin
            rule := nc_make_filter_rule(nc_filter_exact_file, pattern, true);
        end
        else if (kind_text = 'directory') then
        begin
            rule := nc_make_filter_rule(nc_filter_exact_dir, pattern, true);
        end
        else if (kind_text = 'extension') then
        begin
            rule := nc_make_filter_rule(nc_filter_extension, pattern, true);
        end
        else
        begin
            rule := nc_make_filter_rule(nc_filter_glob, pattern, true);
        end;

        if nc_filter_match_path(rule, relative_path, is_dir) then
        begin
            result := true;
            exit;
        end;
    end;
end;

procedure Tnc_sync_engine.collect_files(current_path : string;
    relative_prefix : string; files : TStringList;
    directories : TStringList);
var
    file_item : Tnc_sync_file_item;
    full_path : string;
    message : string;
    raw_relative_path : string;
    relative_path : string;
    search_rec : TSearchRec;
    status : Tnc_path_status;
    top_level : Boolean;
begin
    if Terminated then
    begin
        exit;
    end;

    if FindFirst(IncludeTrailingPathDelimiter(current_path) + '*', faAnyFile,
        search_rec) <> 0 then
    begin
        raise Exception.Create('Unable to scan managed folder: ' + current_path);
    end;

    top_level := relative_prefix = '';

    if top_level then
    begin
        files.Sorted := false;
        directories.Sorted := false;
    end;

    try
        repeat
            if Terminated then
            begin
                exit;
            end;

            if (search_rec.Name = '.') or (search_rec.Name = '..') then
            begin
                continue;
            end;

            full_path := nc_join_path(current_path, search_rec.Name);

            if nc_path_is_link(full_path) then
            begin
                continue;
            end;

            if (relative_prefix = '') then
            begin
                raw_relative_path := search_rec.Name;
            end
            else
            begin
                raw_relative_path := relative_prefix + '/' + search_rec.Name;
            end;

            status := nc_check_relative_path(raw_relative_path, relative_path,
                message);

            if (status <> nc_path_ok) then
            begin
                continue;
            end;

            if (search_rec.Attr and faDirectory) <> 0 then
            begin
                if not file_is_filtered(relative_path, true) then
                begin
                    if directories.Count >= nc_sync_max_directory_count then
                    begin
                        raise Exception.Create(
                            'Managed folder contains too many directories.');
                    end;

                    directories.Add(relative_path);
                    collect_files(full_path, relative_path, files,
                        directories);
                end;

                continue;
            end;

            if (not FileExists(full_path)) or
                file_is_filtered(relative_path, false) then
            begin
                continue;
            end;

            if (files.Count >= nc_sync_max_file_count) then
            begin
                raise Exception.Create('Managed folder contains too many files.');
            end;

            file_item := Tnc_sync_file_item.Create;
            file_item.file_path := full_path;
            file_item.modified := nc_search_record_modified(search_rec);
            file_item.relative_path := relative_path;
            file_item.size := search_rec.Size;
            try
                files.AddObject(relative_path, file_item);
            except
                file_item.Free;
                raise;
            end;
        until FindNext(search_rec) <> 0;
    finally
        FindClose(search_rec);

        if top_level then
        begin
            files.Sorted := true;
            directories.Sorted := true;
        end;
    end;
end;

function Tnc_sync_engine.fetch_remote_directories(
    http_client : Tnc_http_client) : TStringList;
var
    data : TJSONData;
    directory_array : TJSONArray;
    directory_data : TJSONObject;
    index : Integer;
    message : string;
    normalized_path : string;
    offset : Integer;
    page_count : Integer;
    page_total : Integer;
    raw_path : string;
    response : Tnc_http_result;
    response_content : RawByteString;
    status : Tnc_path_status;
    total_count : Integer;
    url : string;
begin
    result := TStringList.Create;
    nc_initialize_path_list(result);
    offset := 0;
    total_count := -1;

    try
        repeat
            url := f_server_url + '/api/v1/directories/list?offset=' +
                IntToStr(offset) + '&limit=1000';
            response := http_client.get_text(url, 30000);

            if not response.ok then
            begin
                raise Tnc_sync_http_error.create(response);
            end;

            response_content := response.body;
            SetCodePage(response_content, CP_UTF8, false);
            data := GetJSON(UTF8String(response_content));
            try
                if not (data is TJSONObject) or
                    (not TJSONObject(data).Get('ok', false)) or
                    (not (TJSONObject(data).Find('directories') is
                    TJSONArray)) then
                begin
                    raise Exception.Create(
                        'Server returned an invalid remote directory list.');
                end;

                page_total := TJSONObject(data).Get('total', -1);

                if (page_total < 0) or
                    (page_total > nc_sync_max_directory_count) then
                begin
                    raise Exception.Create(
                        'Remote directory count is out of range.');
                end;

                if total_count < 0 then
                begin
                    total_count := page_total;
                end
                else if page_total <> total_count then
                begin
                    raise Exception.Create(
                        'Remote directory list changed while it was being read.');
                end;

                directory_array := TJSONArray(
                    TJSONObject(data).Find('directories'));
                page_count := directory_array.Count;

                if (page_count = 0) and (offset < total_count) then
                begin
                    raise Exception.Create(
                        'Remote directory list ended before the reported total.');
                end;

                for index := 0 to page_count - 1 do
                begin
                    if not (directory_array[index] is TJSONObject) then
                    begin
                        raise Exception.Create(
                            'Remote directory list entry is invalid.');
                    end;

                    directory_data := TJSONObject(directory_array[index]);
                    raw_path := directory_data.Get('path', '');
                    status := nc_check_relative_path(raw_path,
                        normalized_path, message);

                    if (status <> nc_path_ok) or
                        (normalized_path <> raw_path) then
                    begin
                        raise Exception.Create(
                            'Remote directory path is invalid: ' + message);
                    end;

                    if not file_is_filtered(normalized_path, true) then
                    begin
                        result.Add(normalized_path);
                    end;
                end;

                Inc(offset, page_count);
            finally
                data.Free;
            end;
        until offset >= total_count;
    except
        result.Free;
        raise;
    end;
end;

function Tnc_sync_engine.file_signature(size : Int64;
    modified : Int64) : string;
begin
    result := IntToStr(size) + ':' + IntToStr(modified);
end;

function Tnc_sync_engine.failure_is_waiting(relative_path : string;
    signature : string) : Boolean;
var
    failure_index : Integer;
    failure_item : Tnc_sync_failure_item;
begin
    result := false;
    failure_index := f_failures.IndexOf(relative_path);

    if failure_index < 0 then
    begin
        exit;
    end;

    failure_item := Tnc_sync_failure_item(
        f_failures.Objects[failure_index]);

    if (failure_item.signature = signature) and
        (GetTickCount64 < failure_item.retry_at) then
    begin
        result := true;
    end
    else
    begin
        remove_list_item(f_failures, failure_index);
    end;
end;

function Tnc_sync_engine.get_current_file_info(file_path : string;
    out size : Int64; out modified : Int64) : Boolean;
var
    search_rec : TSearchRec;
begin
    result := false;
    size := 0;
    modified := 0;

    if FindFirst(file_path, faAnyFile, search_rec) <> 0 then
    begin
        exit;
    end;

    try
        if ((search_rec.Attr and faDirectory) <> 0) or
            nc_path_is_link(file_path) then
        begin
            exit;
        end;

        size := search_rec.Size;
        modified := nc_search_record_modified(search_rec);
        result := true;
    finally
        FindClose(search_rec);
    end;
end;

function Tnc_sync_engine.local_file_path(relative_path : string) : string;
var
    local_relative : string;
    root_prefix : string;
begin
    local_relative := StringReplace(relative_path, '/', DirectorySeparator,
        [rfReplaceAll]);
    root_prefix := IncludeTrailingPathDelimiter(ExpandFileName(f_folder_path));
    result := ExpandFileName(nc_join_path(root_prefix, local_relative));

    {$IFDEF WINDOWS}
    if CompareText(Copy(result, 1, Length(root_prefix)), root_prefix) <> 0 then
    {$ELSE}
    if Copy(result, 1, Length(root_prefix)) <> root_prefix then
    {$ENDIF}
    begin
        raise Exception.Create('Remote path escapes the managed folder.');
    end;

    if Length(result) > nc_max_physical_path_bytes then
    begin
        raise Exception.Create('Remote file path is too long for local storage.');
    end;

    nc_assert_path_has_no_links(result);
end;

function Tnc_sync_engine.fetch_remote_files(http_client : Tnc_http_client;
    read_roots : TStrings; out sync_scope_known : Boolean) : TStringList;
var
    data : TJSONData;
    file_array : TJSONArray;
    file_data : TJSONObject;
    index : Integer;
    message : string;
    normalized_path : string;
    offset : Integer;
    page_count : Integer;
    page_roots : TStringList;
    page_scope_version : Integer;
    page_total : Integer;
    raw_path : string;
    root_array : TJSONArray;
    root_data : TJSONData;
    remote_item : Tnc_sync_remote_item;
    response : Tnc_http_result;
    response_content : RawByteString;
    scope_version : Integer;
    status : Tnc_path_status;
    total_count : Integer;
    url : string;
begin
    result := TStringList.Create;
    nc_initialize_path_list(result);
    page_roots := TStringList.Create;
    nc_initialize_path_list(page_roots);
    read_roots.Clear;
    sync_scope_known := false;
    offset := 0;
    scope_version := -1;
    total_count := -1;

    try
        try
            repeat
                url := f_server_url + '/api/v1/files/list?offset=' +
                    IntToStr(offset) + '&limit=1000&include_hash=1';
                response := http_client.get_text(url, 30000);

                if not response.ok then
                begin
                    raise Tnc_sync_http_error.create(response);
                end;

                response_content := response.body;
                SetCodePage(response_content, CP_UTF8, false);
                data := GetJSON(UTF8String(response_content));
                try
                    if not (data is TJSONObject) or
                        (not TJSONObject(data).Get('ok', false)) or
                        (not (TJSONObject(data).Find('files') is TJSONArray)) then
                    begin
                        raise Exception.Create(
                            'Server returned an invalid remote file list.');
                    end;

                    page_scope_version := TJSONObject(data).Get(
                        'sync_scope_version', 0);

                    if page_scope_version < 0 then
                    begin
                        raise Exception.Create(
                            'Remote sync scope version is invalid.');
                    end;

                    page_roots.Clear;

                    if page_scope_version = 1 then
                    begin
                        root_data := TJSONObject(data).Find('read_roots');

                        if not (root_data is TJSONArray) then
                        begin
                            raise Exception.Create(
                                'Remote sync scope is missing read roots.');
                        end;

                        root_array := TJSONArray(root_data);

                        for index := 0 to root_array.Count - 1 do
                        begin
                            if root_array[index].JSONType <> jtString then
                            begin
                                raise Exception.Create(
                                    'Remote sync scope root is invalid.');
                            end;

                            raw_path := root_array.Strings[index];

                            if raw_path <> '*' then
                            begin
                                status := nc_check_relative_path(raw_path,
                                    normalized_path, message);

                                if (status <> nc_path_ok) or
                                    (normalized_path <> raw_path) then
                                begin
                                    raise Exception.Create(
                                        'Remote sync scope root is invalid: ' +
                                        message);
                                end;
                            end;

                            page_roots.Add(raw_path);
                        end;
                    end;

                    if scope_version < 0 then
                    begin
                        scope_version := page_scope_version;
                        sync_scope_known := scope_version = 1;

                        if sync_scope_known then
                        begin
                            read_roots.Assign(page_roots);
                        end;
                    end
                    else if (page_scope_version <> scope_version) or
                        (sync_scope_known and
                        (read_roots.Text <> page_roots.Text)) then
                    begin
                        raise Exception.Create(
                            'Remote sync scope changed while it was being read.');
                    end;

                    page_total := TJSONObject(data).Get('total', -1);

                    if (page_total < 0) or
                        (page_total > nc_sync_max_file_count) then
                    begin
                        raise Exception.Create(
                            'Remote file count is out of range.');
                    end;

                    if total_count < 0 then
                    begin
                        total_count := page_total;
                    end
                    else if page_total <> total_count then
                    begin
                        raise Exception.Create(
                            'Remote file list changed while it was being read.');
                    end;

                    file_array := TJSONArray(TJSONObject(data).Find('files'));
                    page_count := file_array.Count;

                    if (page_count = 0) and (offset < total_count) then
                    begin
                        raise Exception.Create(
                            'Remote file list ended before the reported total.');
                    end;

                    for index := 0 to page_count - 1 do
                    begin
                        if not (file_array[index] is TJSONObject) then
                        begin
                            raise Exception.Create(
                                'Remote file list entry is invalid.');
                        end;

                        file_data := TJSONObject(file_array[index]);
                        raw_path := file_data.Get('path', '');
                        status := nc_check_relative_path(raw_path,
                            normalized_path, message);

                        if (status <> nc_path_ok) or
                            (normalized_path <> raw_path) then
                        begin
                            raise Exception.Create(
                                'Remote file path is invalid: ' + message);
                        end;

                        remote_item := Tnc_sync_remote_item.Create;
                        remote_item.relative_path := normalized_path;
                        remote_item.size := file_data.Get('size', Int64(-1));
                        remote_item.content_hash := LowerCase(
                            file_data.Get('sha256', ''));

                        if (remote_item.size < 0) or
                            (remote_item.size > nc_max_sync_file_bytes) or
                            (not nc_is_sha256_hex(
                            remote_item.content_hash)) then
                        begin
                            remote_item.Free;
                            raise Exception.Create(
                                'Remote file metadata is invalid.');
                        end;

                        if file_is_filtered(normalized_path, false) then
                        begin
                            remote_item.Free;
                            continue;
                        end;

                        try
                            result.AddObject(normalized_path, remote_item);
                        except
                            remote_item.Free;
                            raise;
                        end;
                    end;

                    Inc(offset, page_count);
                finally
                    data.Free;
                end;
            until offset >= total_count;
        except
            clear_object_list(result);
            result.Free;
            raise;
        end;
    finally
        page_roots.Free;
    end;
end;

procedure Tnc_sync_engine.load_state;
begin
    clear_object_list(f_state);
    f_directory_state.Clear;
    f_remote_cursor := '';
    f_state_store.load(f_state_file, f_binding_json_state_file,
        f_legacy_state_file, f_state, f_directory_state,
        f_remote_cursor);
    f_state_dirty := false;

    if FileExists(f_state_file) then
    begin
        f_last_state_save := GetTickCount64;
    end;
end;

procedure Tnc_sync_engine.flush_state(force : Boolean);
var
    now_tick : QWord;
begin
    if not f_state_dirty then
    begin
        exit;
    end;

    now_tick := GetTickCount64;

    if (not force) and (f_last_state_save <> 0) and
        (now_tick - f_last_state_save < nc_sync_state_save_interval_ms) then
    begin
        exit;
    end;

    f_state_store.save(f_state_file, f_state, f_directory_state,
        f_remote_cursor);
    f_state_dirty := false;
    f_last_state_save := GetTickCount64;
end;

procedure Tnc_sync_engine.save_state;
begin
    f_state_dirty := true;
    flush_state(false);
end;

procedure Tnc_sync_engine.publish_shell_status(files : TStringList);
var
    failure_index : Integer;
    failure_item : Tnc_sync_failure_item;
    file_item : Tnc_sync_file_item;
    index : Integer;
    paths : Tnc_shell_status_paths;
    signature : string;
    state_index : Integer;
    state_item : Tnc_sync_state_item;
begin
    if not Assigned(f_shell_status) then
    begin
        exit;
    end;

    SetLength(paths, files.Count);

    for index := 0 to files.Count - 1 do
    begin
        file_item := Tnc_sync_file_item(files.Objects[index]);
        paths[index].file_path := file_item.file_path;
        paths[index].status := nc_shell_status_uploading;
        state_index := f_state.IndexOf(file_item.relative_path);

        if state_index >= 0 then
        begin
            state_item := Tnc_sync_state_item(f_state.Objects[state_index]);

            if (state_item.size = file_item.size) and
                (state_item.modified = file_item.modified) then
            begin
                paths[index].status := nc_shell_status_synced;
                continue;
            end;
        end;

        failure_index := f_failures.IndexOf(file_item.relative_path);

        if failure_index >= 0 then
        begin
            failure_item := Tnc_sync_failure_item(
                f_failures.Objects[failure_index]);
            signature := file_signature(file_item.size, file_item.modified);

            if (failure_item.signature = signature) and
                (GetTickCount64 < failure_item.retry_at) then
            begin
                paths[index].status := nc_shell_status_error;
            end;
        end;
    end;

    f_shell_status.publish(paths);
end;

procedure Tnc_sync_engine.set_shell_status(file_path : string;
    status : Tnc_shell_file_status);
begin
    if Assigned(f_shell_status) then
    begin
        f_shell_status.set_status(file_path, status);
    end;
end;

procedure Tnc_sync_engine.set_state(relative_path : string; size : Int64;
    modified : Int64; content_hash : string);
var
    index : Integer;
    state_item : Tnc_sync_state_item;
begin
    index := f_state.IndexOf(relative_path);

    if (index >= 0) then
    begin
        state_item := Tnc_sync_state_item(f_state.Objects[index]);
    end
    else
    begin
        state_item := Tnc_sync_state_item.Create;
        state_item.relative_path := relative_path;
        try
            f_state.AddObject(relative_path, state_item);
        except
            state_item.Free;
            raise;
        end;
    end;

    state_item.size := size;
    state_item.modified := modified;
    state_item.content_hash := content_hash;
end;

procedure Tnc_sync_engine.register_failure(relative_path : string;
    signature : string; retry_delay_ms : QWord);
var
    failure_item : Tnc_sync_failure_item;
    index : Integer;
begin
    index := f_failures.IndexOf(relative_path);

    if (index >= 0) then
    begin
        failure_item := Tnc_sync_failure_item(f_failures.Objects[index]);
    end
    else
    begin
        failure_item := Tnc_sync_failure_item.Create;
        try
            f_failures.AddObject(relative_path, failure_item);
        except
            failure_item.Free;
            raise;
        end;
    end;

    failure_item.signature := signature;
    failure_item.retry_at := GetTickCount64 + retry_delay_ms;
end;

function Tnc_sync_engine.remote_path_is_readable(relative_path : string;
    read_roots : TStrings) : Boolean;
var
    index : Integer;
    root_path : string;
begin
    result := false;

    for index := 0 to read_roots.Count - 1 do
    begin
        root_path := read_roots[index];

        if (root_path = '*') or (relative_path = root_path) or
            (Copy(relative_path, 1, Length(root_path) + 1) =
            root_path + '/') then
        begin
            result := true;
            exit;
        end;
    end;
end;

procedure Tnc_sync_engine.process_remote_directory(relative_path : string;
    local_files : TStringList; local_directories : TStringList;
    var state_changed : Boolean);
var
    failure_index : Integer;
    failure_signature : string;
    file_item : Tnc_sync_file_item;
    local_index : Integer;
    parent_path : string;
    target_path : string;
begin
    local_index := local_directories.IndexOf(relative_path);

    if local_index >= 0 then
    begin
        state_changed := add_directory_state(relative_path) or
            state_changed;
        exit;
    end;

    local_index := local_files.IndexOf(relative_path);

    if local_index >= 0 then
    begin
        file_item := Tnc_sync_file_item(local_files.Objects[local_index]);
        failure_signature := file_signature(file_item.size,
            file_item.modified);
    end
    else
    begin
        failure_signature := 'remote-directory';
    end;

    if failure_is_waiting(relative_path, failure_signature) then
    begin
        exit;
    end;

    target_path := local_file_path(relative_path);

    if (local_index >= 0) or nc_path_exists(target_path) then
    begin
        add_event(nc_sync_conflict, relative_path,
            'A local file or unsupported entry blocks the remote directory.',
            409);
        register_failure(relative_path, failure_signature,
            nc_sync_conflict_retry_delay_ms);
        exit;
    end;

    try
        parent_path := ExtractFileDir(target_path);
        nc_assert_path_has_no_links(parent_path);
        nc_ensure_directory(parent_path);
        nc_assert_path_has_no_links(parent_path);

        if (not CreateDir(target_path)) and
            (not DirectoryExists(target_path)) then
        begin
            raise Exception.Create('Unable to create the local directory.');
        end;

        nc_assert_path_has_no_links(target_path);
        local_directories.Add(relative_path);
        state_changed := add_directory_state(relative_path) or
            state_changed;
        failure_index := f_failures.IndexOf(relative_path);

        if failure_index >= 0 then
        begin
            remove_list_item(f_failures, failure_index);
        end;

        add_event(nc_sync_directory_downloaded, relative_path, '', 201);
    except
        on err : Exception do
        begin
            add_event(nc_sync_error, relative_path, err.Message);
            register_failure(relative_path, failure_signature,
                nc_sync_retry_delay_ms);
        end;
    end;
end;

procedure Tnc_sync_engine.process_directory(relative_path : string;
    remote_files : TStringList; remote_directories : TStringList;
    http_client : Tnc_http_client; var state_changed : Boolean);
var
    data : TJSONData;
    failure_index : Integer;
    response : Tnc_http_result;
    response_content : RawByteString;
    response_path : string;
    target_path : string;
    url : string;
begin
    if remote_directories.IndexOf(relative_path) >= 0 then
    begin
        state_changed := add_directory_state(relative_path) or
            state_changed;
        exit;
    end;

    if f_directory_state.IndexOf(relative_path) >= 0 then
    begin
        exit;
    end;

    if remote_files.IndexOf(relative_path) >= 0 then
    begin
        exit;
    end;

    if failure_is_waiting(relative_path, 'local-directory') then
    begin
        exit;
    end;

    target_path := local_file_path(relative_path);

    if (not DirectoryExists(target_path)) or
        nc_path_is_link(target_path) then
    begin
        exit;
    end;

    url := f_server_url + '/api/v1/directories/create?path=' +
        EncodeURLElement(relative_path);
    response := http_client.post_json(url, '{}', 30000);

    if not response.ok then
    begin
        if response.status_code = 409 then
        begin
            add_event(nc_sync_conflict, relative_path,
                response.error_message, response.status_code);
            register_failure(relative_path, 'local-directory',
                nc_sync_conflict_retry_delay_ms);
        end
        else
        begin
            add_event(nc_sync_error, relative_path,
                response.error_message, response.status_code,
                response.connection_failure);
            register_failure(relative_path, 'local-directory',
                nc_sync_retry_delay_ms);
        end;

        exit;
    end;

    try
        response_content := response.body;
        SetCodePage(response_content, CP_UTF8, false);
        data := GetJSON(UTF8String(response_content));
        try
            if not (data is TJSONObject) or
                (not TJSONObject(data).Get('ok', false)) then
            begin
                raise Exception.Create(
                    'Server returned an invalid directory response.');
            end;

            response_path := TJSONObject(data).Get('path', '');

            if response_path <> relative_path then
            begin
                raise Exception.Create(
                    'Server returned an unexpected directory path.');
            end;
        finally
            data.Free;
        end;

        remote_directories.Add(relative_path);
        state_changed := add_directory_state(relative_path) or
            state_changed;
        failure_index := f_failures.IndexOf(relative_path);

        if failure_index >= 0 then
        begin
            remove_list_item(f_failures, failure_index);
        end;

        add_event(nc_sync_directory_uploaded, relative_path, '',
            response.status_code);
    except
        on err : Exception do
        begin
            add_event(nc_sync_error, relative_path, err.Message);
            register_failure(relative_path, 'local-directory',
                nc_sync_retry_delay_ms);
        end;
    end;
end;

procedure Tnc_sync_engine.process_remote_file(remote_object : TObject;
    local_files : TStringList);
var
    failure_signature : string;
    local_hash : string;
    local_index : Integer;
    local_item : Tnc_sync_file_item;
    pending_index : Integer;
    remote_item : Tnc_sync_remote_item;
    state_index : Integer;
    state_item : Tnc_sync_state_item;
    target_path : string;
begin
    remote_item := Tnc_sync_remote_item(remote_object);

    if f_active_transfers.IndexOf(remote_item.relative_path) >= 0 then
    begin
        exit;
    end;

    target_path := local_file_path(remote_item.relative_path);
    local_index := local_files.IndexOf(remote_item.relative_path);
    local_item := nil;
    state_item := nil;

    if local_index >= 0 then
    begin
        local_item := Tnc_sync_file_item(local_files.Objects[local_index]);
        failure_signature := file_signature(local_item.size,
            local_item.modified);
    end
    else
    begin
        failure_signature := 'remote:' + remote_item.content_hash;
    end;

    if failure_is_waiting(remote_item.relative_path,
        failure_signature) then
    begin
        exit;
    end;

    state_index := f_state.IndexOf(remote_item.relative_path);

    if state_index >= 0 then
    begin
        state_item := Tnc_sync_state_item(f_state.Objects[state_index]);
    end;

    if Assigned(local_item) then
    begin
        if Assigned(state_item) and
            (remote_item.content_hash = state_item.content_hash) then
        begin
            exit;
        end;

        nc_assert_path_has_no_links(local_item.file_path);
        local_hash := nc_sha256_file(local_item.file_path);

        if not Assigned(state_item) then
        begin
            if local_hash = remote_item.content_hash then
            begin
                set_state(remote_item.relative_path, local_item.size,
                    local_item.modified, local_hash);
                save_state;
                set_shell_status(local_item.file_path,
                    nc_shell_status_synced);
            end
            else
            begin
                set_shell_status(local_item.file_path,
                    nc_shell_status_error);
                add_event(nc_sync_conflict, remote_item.relative_path,
                    'A different local and remote file already exist.', 409);
                register_failure(remote_item.relative_path,
                    failure_signature, nc_sync_conflict_retry_delay_ms);
            end;

            exit;
        end;

        if local_hash = remote_item.content_hash then
        begin
            set_state(remote_item.relative_path, local_item.size,
                local_item.modified, local_hash);
            save_state;
            set_shell_status(local_item.file_path, nc_shell_status_synced);
            pending_index := f_pending.IndexOf(remote_item.relative_path);

            if pending_index >= 0 then
            begin
                remove_list_item(f_pending, pending_index);
            end;

            exit;
        end;

        if local_hash <> state_item.content_hash then
        begin
            set_shell_status(local_item.file_path, nc_shell_status_error);
            add_event(nc_sync_conflict, remote_item.relative_path,
                'The local and remote file changed independently.', 409);
            register_failure(remote_item.relative_path,
                failure_signature, nc_sync_conflict_retry_delay_ms);
            exit;
        end;
    end
    else if nc_path_exists(target_path) then
    begin
        add_event(nc_sync_conflict, remote_item.relative_path,
            'A local directory or unsupported entry blocks the remote file.',
            409);
        register_failure(remote_item.relative_path,
            failure_signature, nc_sync_conflict_retry_delay_ms);
        exit;
    end;

    enqueue_download(remote_item, local_item);
end;

procedure Tnc_sync_engine.process_remote_deletions(
    remote_files : TStringList; read_roots : TStrings;
    sync_scope_known : Boolean; http_client : Tnc_http_client;
    var state_changed : Boolean);
var
    content_hash : string;
    current_modified : Int64;
    current_size : Int64;
    data : TJSONData;
    failure_index : Integer;
    pending_index : Integer;
    relative_path : string;
    remote_item : Tnc_sync_remote_item;
    response : Tnc_http_result;
    response_content : RawByteString;
    signature : string;
    state_index : Integer;
    state_item : Tnc_sync_state_item;
    target_path : string;
    url : string;
    verified_modified : Int64;
    verified_size : Int64;
begin
    if not sync_scope_known then
    begin
        exit;
    end;

    for state_index := f_state.Count - 1 downto 0 do
    begin
        if Terminated then
        begin
            exit;
        end;

        state_item := Tnc_sync_state_item(f_state.Objects[state_index]);
        relative_path := state_item.relative_path;

        if file_is_filtered(relative_path, false) or
            (remote_files.IndexOf(relative_path) >= 0) or
            (not remote_path_is_readable(relative_path,
            read_roots)) then
        begin
            continue;
        end;

        target_path := local_file_path(relative_path);

        if get_current_file_info(target_path, current_size,
            current_modified) then
        begin
            signature := file_signature(current_size, current_modified);
        end
        else if DirectoryExists(target_path) then
        begin
            signature := 'local-directory';
        end
        else
        begin
            signature := 'remote-delete-missing';
        end;

        if failure_is_waiting(relative_path, signature) then
        begin
            continue;
        end;

        url := f_server_url + '/api/v1/files/metadata?path=' +
            EncodeURLElement(relative_path);
        response := http_client.get_text(url, 30000);

        if response.ok then
        begin
            remote_item := nil;
            data := nil;
            try
                response_content := response.body;
                SetCodePage(response_content, CP_UTF8, false);
                data := GetJSON(UTF8String(response_content));

                if not (data is TJSONObject) or
                    (not TJSONObject(data).Get('ok', false)) or
                    (TJSONObject(data).Get('path', '') <>
                    relative_path) then
                begin
                    raise Exception.Create(
                        'Server returned invalid file metadata.');
                end;

                remote_item := Tnc_sync_remote_item.Create;
                remote_item.relative_path := relative_path;
                remote_item.size := TJSONObject(data).Get('size', Int64(-1));
                remote_item.content_hash := LowerCase(
                    TJSONObject(data).Get('sha256', ''));

                if (remote_item.size < 0) or
                    (remote_item.size > nc_max_sync_file_bytes) or
                    (not nc_is_sha256_hex(remote_item.content_hash)) then
                begin
                    raise Exception.Create(
                        'Server returned invalid file metadata.');
                end;

                remote_files.AddObject(relative_path,
                    remote_item);
                remote_item := nil;
                failure_index := f_failures.IndexOf(
                    relative_path);

                if failure_index >= 0 then
                begin
                    remove_list_item(f_failures, failure_index);
                end;
            except
                on err : Exception do
                begin
                    set_shell_status(target_path, nc_shell_status_error);
                    add_event(nc_sync_error, relative_path,
                        err.Message);
                    register_failure(relative_path, signature,
                        nc_sync_retry_delay_ms);
                end;
            end;
            remote_item.Free;
            data.Free;
            continue;
        end;

        if response.status_code <> 404 then
        begin
            set_shell_status(target_path, nc_shell_status_error);
            add_event(nc_sync_error, relative_path,
                'Unable to confirm the remote file deletion: ' +
                response.error_message, response.status_code,
                response.connection_failure);
            register_failure(relative_path, signature,
                nc_sync_retry_delay_ms);
            continue;
        end;

        try
            if not get_current_file_info(target_path, current_size,
                current_modified) then
            begin
                if nc_path_exists(target_path) then
                begin
                    set_shell_status(target_path, nc_shell_status_error);
                    add_event(nc_sync_conflict, relative_path,
                        'A local directory or unsupported entry replaced the remotely deleted file.',
                        409);
                    register_failure(relative_path, signature,
                        nc_sync_conflict_retry_delay_ms);
                    continue;
                end;

                remove_list_item(f_state, state_index);
                pending_index := f_pending.IndexOf(relative_path);

                if pending_index >= 0 then
                begin
                    remove_list_item(f_pending, pending_index);
                end;

                failure_index := f_failures.IndexOf(relative_path);

                if failure_index >= 0 then
                begin
                    remove_list_item(f_failures, failure_index);
                end;

                state_changed := true;
                continue;
            end;

            signature := file_signature(current_size, current_modified);
            nc_assert_path_has_no_links(target_path);
            content_hash := nc_sha256_file(target_path);

            if (not get_current_file_info(target_path, verified_size,
                verified_modified)) or (verified_size <> current_size) or
                (verified_modified <> current_modified) then
            begin
                if get_current_file_info(target_path, verified_size,
                    verified_modified) then
                begin
                    signature := file_signature(verified_size,
                        verified_modified);
                end;

                set_shell_status(target_path, nc_shell_status_error);
                add_event(nc_sync_conflict, relative_path,
                    'The local file changed while its remote deletion was being confirmed.',
                    409);
                register_failure(relative_path, signature,
                    nc_sync_conflict_retry_delay_ms);
                continue;
            end;

            if content_hash <> state_item.content_hash then
            begin
                set_shell_status(target_path, nc_shell_status_error);
                add_event(nc_sync_conflict, relative_path,
                    'The remote file was deleted, but the local file has unsynchronized changes.',
                    409);
                register_failure(relative_path, signature,
                    nc_sync_conflict_retry_delay_ms);
                continue;
            end;

            if not SysUtils.DeleteFile(target_path) then
            begin
                raise Exception.Create(
                    'Unable to delete the local file after remote deletion.');
            end;

            remove_list_item(f_state, state_index);
            pending_index := f_pending.IndexOf(relative_path);

            if pending_index >= 0 then
            begin
                remove_list_item(f_pending, pending_index);
            end;

            failure_index := f_failures.IndexOf(relative_path);

            if failure_index >= 0 then
            begin
                remove_list_item(f_failures, failure_index);
            end;

            state_changed := true;
            set_shell_status(target_path, nc_shell_status_none);
            add_event(nc_sync_deleted, relative_path, '', 200);
        except
            on err : Exception do
            begin
                set_shell_status(target_path, nc_shell_status_error);
                add_event(nc_sync_error, relative_path,
                    err.Message);
                register_failure(relative_path, signature,
                    nc_sync_retry_delay_ms);
            end;
        end;
    end;
end;

procedure Tnc_sync_engine.process_file(file_item : TObject);
var
    expected_hash : string;
    failure_index : Integer;
    failure_item : Tnc_sync_failure_item;
    item : Tnc_sync_file_item;
    pending_index : Integer;
    pending_item : Tnc_sync_pending_item;
    signature : string;
    state_index : Integer;
    state_item : Tnc_sync_state_item;
begin
    item := Tnc_sync_file_item(file_item);
    signature := file_signature(item.size, item.modified);
    state_index := f_state.IndexOf(item.relative_path);
    state_item := nil;

    if (state_index >= 0) then
    begin
        state_item := Tnc_sync_state_item(f_state.Objects[state_index]);

        if (state_item.size = item.size) and
            (state_item.modified = item.modified) then
        begin
            exit;
        end;
    end;

    failure_index := f_failures.IndexOf(item.relative_path);

    if (failure_index >= 0) then
    begin
        failure_item := Tnc_sync_failure_item(f_failures.Objects[failure_index]);

        if (failure_item.signature = signature) and
            (GetTickCount64 < failure_item.retry_at) then
        begin
            exit;
        end;

        remove_list_item(f_failures, failure_index);
    end;

    pending_index := f_pending.IndexOf(item.relative_path);

    if (pending_index < 0) then
    begin
        pending_item := Tnc_sync_pending_item.Create;
        pending_item.signature := signature;
        try
            f_pending.AddObject(item.relative_path, pending_item);
        except
            pending_item.Free;
            raise;
        end;

        exit;
    end;

    pending_item := Tnc_sync_pending_item(f_pending.Objects[pending_index]);

    if (pending_item.signature <> signature) then
    begin
        pending_item.signature := signature;
        exit;
    end;

    remove_list_item(f_pending, pending_index);

    if Assigned(state_item) then
    begin
        expected_hash := state_item.content_hash;
    end
    else
    begin
        expected_hash := '!absent';
    end;

    enqueue_upload(item, expected_hash);
end;

procedure Tnc_sync_engine.drain_directory_changes;
var
    change : Tnc_directory_change;
    change_count : Integer;
    message : string;
    normalized_path : string;
    status : Tnc_path_status;
begin
    if not Assigned(f_watcher) then
    begin
        exit;
    end;

    change_count := 0;

    while (change_count < 4096) and f_watcher.pop_change(change) do
    begin
        Inc(change_count);

        if change.action = nc_directory_change_overflow then
        begin
            request_scan;
            continue;
        end;

        if (change.relative_path = '.lazync-client') or
            (Copy(change.relative_path, 1,
            Length('.lazync-client/')) = '.lazync-client/') then
        begin
            continue;
        end;

        status := nc_check_relative_path(change.relative_path,
            normalized_path, message);

        if (status = nc_path_ok) and
            (f_local_dirty.IndexOf(normalized_path) < 0) then
        begin
            f_local_dirty.Add(normalized_path);
        end;
    end;
end;

procedure Tnc_sync_engine.process_local_changes(
    http_client : Tnc_http_client);
var
    directories : TStringList;
    file_item : Tnc_sync_file_item;
    files : TStringList;
    index : Integer;
    modified : Int64;
    relative_path : string;
    remote_directories : TStringList;
    remote_files : TStringList;
    size : Int64;
    state_changed : Boolean;
    target_path : string;
begin
    files := TStringList.Create;
    directories := TStringList.Create;
    remote_files := TStringList.Create;
    remote_directories := TStringList.Create;
    nc_initialize_path_list(files);
    nc_initialize_path_list(directories);
    nc_initialize_path_list(remote_files);
    nc_initialize_path_list(remote_directories);
    state_changed := false;
    try
        for index := f_local_dirty.Count - 1 downto 0 do
        begin
            relative_path := f_local_dirty[index];

            if file_is_filtered(relative_path, false) or
                (f_active_transfers.IndexOf(relative_path) >= 0) then
            begin
                if file_is_filtered(relative_path, false) then
                begin
                    f_local_dirty.Delete(index);
                end;

                continue;
            end;

            target_path := local_file_path(relative_path);

            if get_current_file_info(target_path, size, modified) then
            begin
                file_item := Tnc_sync_file_item.Create;
                file_item.file_path := target_path;
                file_item.relative_path := relative_path;
                file_item.size := size;
                file_item.modified := modified;
                try
                    process_file(file_item);
                finally
                    file_item.Free;
                end;

                if (f_active_transfers.IndexOf(relative_path) >= 0) or
                    local_path_is_current(relative_path) then
                begin
                    f_local_dirty.Delete(index);
                end;
            end
            else if DirectoryExists(target_path) and
                (not nc_path_is_link(target_path)) then
            begin
                if not file_is_filtered(relative_path, true) then
                begin
                    process_directory(relative_path, remote_files,
                        remote_directories, http_client, state_changed);
                end;

                f_local_dirty.Delete(index);
            end
            else
            begin
                if f_state.IndexOf(relative_path) >= 0 then
                begin
                    process_remote_change_file(relative_path, 'upsert',
                        http_client);
                end;

                f_local_dirty.Delete(index);
            end;
        end;

        if state_changed then
        begin
            save_state;
        end;
    finally
        remote_directories.Free;
        remote_files.Free;
        directories.Free;
        files.Free;
    end;
end;

procedure Tnc_sync_engine.process_remote_change_directory(
    relative_path : string; action : string);
var
    directory_index : Integer;
    search_rec : TSearchRec;
    target_path : string;
begin
    if file_is_filtered(relative_path, true) then
    begin
        exit;
    end;

    target_path := local_file_path(relative_path);
    directory_index := f_directory_state.IndexOf(relative_path);

    if action = 'upsert' then
    begin
        if nc_path_exists(target_path) and
            (not DirectoryExists(target_path)) then
        begin
            set_shell_status(target_path, nc_shell_status_error);
            add_event(nc_sync_conflict, relative_path,
                'A local file blocks the remote directory.', 409);
            exit;
        end;

        nc_assert_path_has_no_links(ExtractFileDir(target_path));
        nc_ensure_directory(target_path);
        nc_assert_path_has_no_links(target_path);

        if add_directory_state(relative_path) then
        begin
            save_state;
        end;

        add_event(nc_sync_directory_downloaded, relative_path, '', 200);
        exit;
    end;

    if action <> 'delete' then
    begin
        raise Exception.Create('Server returned an unknown directory change.');
    end;

    if directory_index >= 0 then
    begin
        if DirectoryExists(target_path) then
        begin
            if FindFirst(IncludeTrailingPathDelimiter(target_path) + '*',
                faAnyFile, search_rec) = 0 then
            begin
                try
                    repeat
                        if (search_rec.Name <> '.') and
                            (search_rec.Name <> '..') then
                        begin
                            exit;
                        end;
                    until FindNext(search_rec) <> 0;
                finally
                    FindClose(search_rec);
                end;
            end;

            if not RemoveDir(target_path) then
            begin
                exit;
            end;
        end;

        f_directory_state.Delete(directory_index);
        save_state;
        add_event(nc_sync_deleted, relative_path, '', 200);
    end;
end;

procedure Tnc_sync_engine.process_remote_change_file(
    relative_path : string; action : string;
    http_client : Tnc_http_client);
var
    current_hash : string;
    current_modified : Int64;
    current_size : Int64;
    data : TJSONData;
    local_files : TStringList;
    local_item : Tnc_sync_file_item;
    remote_item : Tnc_sync_remote_item;
    response : Tnc_http_result;
    response_content : RawByteString;
    signature : string;
    state_index : Integer;
    state_item : Tnc_sync_state_item;
    target_path : string;
begin
    if file_is_filtered(relative_path, false) then
    begin
        exit;
    end;

    if f_active_transfers.IndexOf(relative_path) >= 0 then
    begin
        exit;
    end;

    target_path := local_file_path(relative_path);

    if action = 'delete' then
    begin
        state_index := f_state.IndexOf(relative_path);

        if state_index < 0 then
        begin
            exit;
        end;

        state_item := Tnc_sync_state_item(f_state.Objects[state_index]);

        if get_current_file_info(target_path, current_size,
            current_modified) then
        begin
            signature := file_signature(current_size, current_modified);

            if failure_is_waiting(relative_path, signature) then
            begin
                exit;
            end;

            current_hash := nc_sha256_file(target_path);

            if current_hash <> state_item.content_hash then
            begin
                set_shell_status(target_path, nc_shell_status_error);
                add_event(nc_sync_conflict, relative_path,
                    'The remote file was deleted, but the local file has unsynchronized changes.',
                    409);
                register_failure(relative_path, signature,
                    nc_sync_conflict_retry_delay_ms);
                exit;
            end;

            if not SysUtils.DeleteFile(target_path) then
            begin
                raise Exception.Create(
                    'Unable to delete the local file after remote deletion.');
            end;
        end
        else if nc_path_exists(target_path) then
        begin
            add_event(nc_sync_conflict, relative_path,
                'A local directory blocks the remote file deletion.', 409);
            register_failure(relative_path, 'local-directory',
                nc_sync_conflict_retry_delay_ms);
            exit;
        end;

        remove_list_item(f_state, state_index);
        save_state;
        set_shell_status(target_path, nc_shell_status_none);
        add_event(nc_sync_deleted, relative_path, '', 200);
        exit;
    end;

    if action <> 'upsert' then
    begin
        raise Exception.Create('Server returned an unknown file change.');
    end;

    response := http_client.get_text(f_server_url +
        '/api/v1/files/metadata?path=' + EncodeURLElement(relative_path),
        30000);

    if not response.ok then
    begin
        if response.status_code = 404 then
        begin
            process_remote_change_file(relative_path, 'delete',
                http_client);
            exit;
        end;

        raise Tnc_sync_http_error.create(response);
    end;

    data := nil;
    remote_item := nil;
    local_item := nil;
    local_files := TStringList.Create;
    nc_initialize_path_list(local_files);
    try
        response_content := response.body;
        SetCodePage(response_content, CP_UTF8, false);
        data := GetJSON(UTF8String(response_content));

        if not (data is TJSONObject) or
            (not TJSONObject(data).Get('ok', false)) or
            (TJSONObject(data).Get('path', '') <> relative_path) then
        begin
            raise Exception.Create('Server returned invalid file metadata.');
        end;

        remote_item := Tnc_sync_remote_item.Create;
        remote_item.relative_path := relative_path;
        remote_item.size := TJSONObject(data).Get('size', Int64(-1));
        remote_item.content_hash := LowerCase(TJSONObject(data).Get(
            'sha256', ''));

        if (remote_item.size < 0) or
            (remote_item.size > nc_max_sync_file_bytes) or
            (not nc_is_sha256_hex(remote_item.content_hash)) then
        begin
            raise Exception.Create('Server returned invalid file metadata.');
        end;

        if get_current_file_info(target_path, current_size,
            current_modified) then
        begin
            local_item := Tnc_sync_file_item.Create;
            local_item.file_path := target_path;
            local_item.relative_path := relative_path;
            local_item.size := current_size;
            local_item.modified := current_modified;
            local_files.AddObject(relative_path, local_item);
            local_item := nil;
        end;

        process_remote_file(remote_item, local_files);
    finally
        local_item.Free;
        remote_item.Free;
        data.Free;
        clear_object_list(local_files);
        local_files.Free;
    end;
end;

procedure Tnc_sync_engine.poll_remote_changes(
    http_client : Tnc_http_client);
var
    action : string;
    change_data : TJSONObject;
    changes : TJSONArray;
    cursor : string;
    data : TJSONData;
    entry_type : string;
    event_sequence : Int64;
    has_more : Boolean;
    index : Integer;
    message : string;
    normalized_path : string;
    previous_cursor : string;
    reset_required : Boolean;
    response : Tnc_http_result;
    response_content : RawByteString;
    status : Tnc_path_status;
begin
    repeat
        previous_cursor := f_remote_cursor;
        response := http_client.get_text(f_server_url +
            '/api/v1/changes?limit=500&cursor=' +
            EncodeURLElement(f_remote_cursor), 30000);

        if not response.ok then
        begin
            raise Tnc_sync_http_error.create(response);
        end;

        response_content := response.body;
        SetCodePage(response_content, CP_UTF8, false);
        data := GetJSON(UTF8String(response_content));
        try
            if not (data is TJSONObject) or
                (not TJSONObject(data).Get('ok', false)) or
                (not (TJSONObject(data).Find('changes') is TJSONArray)) then
            begin
                raise Exception.Create(
                    'Server returned an invalid change log response.');
            end;

            cursor := TJSONObject(data).Get('cursor', '');
            has_more := TJSONObject(data).Get('has_more', false);
            reset_required := TJSONObject(data).Get('reset_required',
                false);
            if Length(cursor) > 96 then
            begin
                raise Exception.Create('Server returned an invalid cursor.');
            end;

            if reset_required then
            begin
                f_remote_cursor := cursor;

                if (f_last_full_scan = 0) or
                    (GetTickCount64 - f_last_full_scan >=
                    nc_sync_full_reconcile_interval_ms) then
                begin
                    run_scan(http_client);
                    f_last_full_scan := GetTickCount64;
                end;

                save_state;

                exit;
            end;

            changes := TJSONArray(TJSONObject(data).Find('changes'));

            for index := 0 to changes.Count - 1 do
            begin
                if not (changes[index] is TJSONObject) then
                begin
                    raise Exception.Create(
                        'Server returned an invalid change event.');
                end;

                change_data := TJSONObject(changes[index]);
                event_sequence := change_data.Get('sequence', Int64(0));
                status := nc_check_relative_path(change_data.Get('path', ''),
                    normalized_path, message);
                entry_type := change_data.Get('entry_type', '');
                action := change_data.Get('action', '');

                if (status <> nc_path_ok) or (event_sequence < 1) then
                begin
                    raise Exception.Create(
                        'Server returned an invalid changed path.');
                end;

                if entry_type = 'file' then
                begin
                    if f_active_transfers.IndexOf(normalized_path) >= 0 then
                    begin
                        if (Length(cursor) < 34) or
                            (cursor[33] <> ':') then
                        begin
                            raise Exception.Create(
                                'Server returned an invalid change cursor.');
                        end;

                        f_remote_cursor := Copy(cursor, 1, 33) +
                            IntToStr(event_sequence - 1);
                        save_state;
                        exit;
                    end;

                    process_remote_change_file(normalized_path, action,
                        http_client);
                end
                else if entry_type = 'directory' then
                begin
                    process_remote_change_directory(normalized_path,
                        action);
                end
                else
                begin
                    raise Exception.Create(
                        'Server returned an invalid change entry type.');
                end;
            end;

            f_remote_cursor := cursor;

            if f_remote_cursor <> previous_cursor then
            begin
                save_state;
            end;
        finally
            data.Free;
        end;
    until not has_more;
end;

procedure Tnc_sync_engine.run_scan(http_client : Tnc_http_client);
var
    directories : TStringList;
    files : TStringList;
    index : Integer;
    read_roots : TStringList;
    remote_directories : TStringList;
    remote_files : TStringList;
    state_changed : Boolean;
    sync_scope_known : Boolean;
begin
    directories := TStringList.Create;
    nc_initialize_path_list(directories);
    files := TStringList.Create;
    nc_initialize_path_list(files);
    read_roots := TStringList.Create;
    nc_initialize_path_list(read_roots);
    remote_directories := nil;
    remote_files := nil;
    state_changed := false;
    sync_scope_known := false;
    try
        collect_files(f_folder_path, '', files, directories);
        remote_directories := fetch_remote_directories(http_client);
        remote_files := fetch_remote_files(http_client, read_roots,
            sync_scope_known);
        process_remote_deletions(remote_files, read_roots,
            sync_scope_known, http_client, state_changed);

        for index := 0 to remote_directories.Count - 1 do
        begin
            if Terminated then
            begin
                exit;
            end;

            process_remote_directory(remote_directories[index], files,
                directories, state_changed);
        end;

        for index := 0 to remote_files.Count - 1 do
        begin
            if Terminated then
            begin
                exit;
            end;

            process_remote_file(remote_files.Objects[index], files);
        end;

        clear_object_list(files);
        directories.Clear;
        collect_files(f_folder_path, '', files, directories);
        publish_shell_status(files);

        for index := 0 to directories.Count - 1 do
        begin
            if Terminated then
            begin
                exit;
            end;

            if (not sync_scope_known) or remote_path_is_readable(
                directories[index], read_roots) then
            begin
                process_directory(directories[index], remote_files,
                    remote_directories, http_client, state_changed);
            end;
        end;

        for index := 0 to files.Count - 1 do
        begin
            if Terminated then
            begin
                exit;
            end;

            if (not sync_scope_known) or remote_path_is_readable(
                Tnc_sync_file_item(files.Objects[index]).relative_path,
                read_roots) then
            begin
                process_file(files.Objects[index]);
            end;
        end;

        for index := f_pending.Count - 1 downto 0 do
        begin
            if (files.IndexOf(f_pending[index]) < 0) then
            begin
                remove_list_item(f_pending, index);
            end;
        end;

        for index := f_directory_state.Count - 1 downto 0 do
        begin
            if (directories.IndexOf(f_directory_state[index]) < 0) and
                (remote_directories.IndexOf(
                f_directory_state[index]) < 0) then
            begin
                f_directory_state.Delete(index);
                state_changed := true;
            end;
        end;

        if state_changed then
        begin
            save_state;
        end;
    finally
        if Assigned(remote_files) then
        begin
            clear_object_list(remote_files);
        end;

        remote_files.Free;
        remote_directories.Free;
        clear_object_list(files);
        files.Free;
        directories.Free;
        read_roots.Free;
    end;
end;

procedure Tnc_sync_engine.sleep_interruptible(delay_ms : Integer);
var
    remaining : Integer;
    step : Integer;
begin
    remaining := delay_ms;

    while (remaining > 0) and (not Terminated) do
    begin
        if InterlockedCompareExchange(f_scan_requested, 0, 0) <> 0 then
        begin
            exit;
        end;

        step := remaining;

        if (step > 100) then
        begin
            step := 100;
        end;

        Sleep(step);
        f_shell_status.touch;
        Dec(remaining, step);
    end;
end;

procedure Tnc_sync_engine.Execute;
var
    full_scan_requested : Boolean;
    http_client : Tnc_http_client;
    now_tick : QWord;
begin
    http_client := nil;
    try
        try
            if f_binding_id <> '' then
            begin
                nc_require_managed_binding(f_folder_path, f_instance_id,
                    f_account_id, f_binding_id);
            end
            else
            begin
                nc_prepare_managed_folder(f_folder_path);
            end;
            acquire_folder_lock;
            load_state;
            cleanup_stale_download_partials;

            if not FileExists(f_state_file) then
            begin
                f_state_dirty := true;
                flush_state(true);
            end;

            http_client := Tnc_http_client.create;
            http_client.session_token := f_session_token;
            http_client.ca_file := f_ca_file;
            http_client.certificate_pin_sha256 :=
                f_certificate_pin_sha256;
            http_client.proxy_url := f_proxy_url;
            f_watcher := Tnc_directory_watcher.create(f_folder_path);
            f_watcher.Start;
            start_transfer_workers;
            add_event(nc_sync_started, '', '');

            if f_remote_cursor = '' then
            begin
                poll_remote_changes(http_client);
            end
            else
            begin
                run_scan(http_client);
            end;

            f_last_full_scan := GetTickCount64;
            f_last_remote_poll := 0;

            while not Terminated do
            begin
                try
                    process_transfer_results;
                    drain_directory_changes;
                    process_local_changes(http_client);
                    now_tick := GetTickCount64;
                    full_scan_requested :=
                        InterlockedExchange(f_scan_requested, 0) <> 0;

                    {$IFNDEF WINDOWS}
                    if now_tick - f_last_full_scan >=
                        QWord(f_scan_interval_ms) then
                    begin
                        full_scan_requested := true;
                    end;
                    {$ENDIF}

                    if full_scan_requested or
                        (now_tick - f_last_full_scan >=
                        nc_sync_full_reconcile_interval_ms) then
                    begin
                        run_scan(http_client);
                        f_last_full_scan := GetTickCount64;
                    end;

                    if (f_last_remote_poll = 0) or
                        (now_tick - f_last_remote_poll >=
                        QWord(f_scan_interval_ms)) then
                    begin
                        poll_remote_changes(http_client);
                        f_last_remote_poll := GetTickCount64;
                    end;

                    process_transfer_results;
                    flush_state(false);
                except
                    on err : Tnc_error do
                    begin
                        f_shell_status.clear;
                        add_event(nc_sync_error, '', err.Message,
                            err.http_status,
                            nc_sync_error_connection_failure(err));
                    end;

                    on err : Exception do
                    begin
                        f_shell_status.clear;
                        add_event(nc_sync_error, '', err.Message);
                    end;
                end;

                sleep_interruptible(nc_sync_loop_interval_ms);
            end;
        except
            on err : Tnc_error do
            begin
                add_event(nc_sync_error, '', err.Message,
                    err.http_status,
                    nc_sync_error_connection_failure(err));
            end;

            on err : Exception do
            begin
                add_event(nc_sync_error, '', err.Message);
            end;
        end;
    finally
        FreeAndNil(f_watcher);
        stop_transfer_workers;
        try
            process_transfer_results;
            flush_state(true);
        except
            on err : Exception do
            begin
                add_event(nc_sync_error, '',
                    'Unable to save sync state: ' + err.Message);
            end;
        end;
        http_client.Free;
        f_session_token := '';
        f_shell_status.clear;
        add_event(nc_sync_stopped, '', '');
    end;
end;

end.
