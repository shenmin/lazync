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
    nc_string_map,
    nc_sync_state,
    nc_work_queue;

const
    nc_sync_retry_delay_ms = 30000;
    nc_sync_missing_file_ms = 3000;
    nc_sync_mass_delete_file_limit = 1000;
    nc_sync_mass_delete_percent_limit = 20;
    nc_sync_mass_delete_min_percent_files = 10;

type
    Tnc_sync_engine = class;

    Tnc_mass_delete_choice = (
        nc_mass_delete_undecided,
        nc_mass_delete_approve,
        nc_mass_delete_restore_local,
        nc_mass_delete_keep_paused
    );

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
        nc_sync_stopped,
        { A local entry that cannot be synchronized, such as a name the
          server's path rules reject. It is reported once per run. }
        nc_sync_skipped,
        nc_sync_remote_deleted,
        nc_sync_remote_kept,
        nc_sync_mass_delete_prompt,
        nc_sync_conflict_copy
    );

    Tnc_sync_event = record
        kind : Tnc_sync_event_kind;
        relative_path : string;
        message : string;
        status_code : Integer;
        connection_failure : Boolean;
        item_count : Integer;
        total_count : Integer;
    end;

    Tnc_sync_engine = class(TThread)
    private
        f_account_id : string;
        f_binding_id : string;
        f_session_token : string;
        f_ca_file : string;
        f_certificate_pin_sha256 : string;
        f_active_transfers : Tnc_string_map;
        { Remote file changes that arrived while the same path was being
          transferred; they are rechecked once the transfer has finished. }
        f_deferred_remote_changes : Tnc_string_map;
        { Known remote and synchronized paths keyed by their case-folded form.
          Windows treats paths that differ only in letter case as one file, so
          local names are mapped onto these spellings. }
        f_case_paths : Tnc_string_map;
        f_reported_skipped_paths : Tnc_string_map;
        { Hashes of local files that differ from the server, keyed by path
          and valid while size and modification time are unchanged, so an
          unresolved conflict is not rehashed on every full scan. }
        f_local_hash_cache : Tnc_string_map;
        f_scan_failures : Integer;
        f_scan_retry_at : QWord;
        { Set when the change log could not continue from the saved cursor
          (it was restarted, expired, or is unhealthy). A snapshot follows,
          at most once a minute. }
        f_reset_scan_pending : Boolean;
        f_directory_state : Tnc_string_map;
        f_download_job_head : Integer;
        f_download_jobs : TList;
        f_download_worker : Tnc_transfer_worker;
        f_event_lock : TCriticalSection;
        f_events : TList;
        f_failures : Tnc_string_map;
        f_filters : TStringList;
        f_folder_lock : TFileStream;
        f_folder_path : string;
        f_root_prefix : string;
        f_verified_link_free_dirs : Tnc_string_map;
        f_scan_touch_counter : Cardinal;
        f_last_full_scan : QWord;
        f_last_missing_added_at : QWord;
        f_last_remote_poll : QWord;
        f_local_dirty : Tnc_string_map;
        f_capabilities_checked : Boolean;
        f_can_propagate_file_delete : Boolean;
        f_can_move_file : Boolean;
        f_can_delete_empty_directory : Boolean;
        f_has_tombstones : Boolean;
        f_last_renamed_from : string;
        f_rename_hints : Tnc_string_map;
        f_remote_move_targets : Tnc_string_map;
        f_deferred_remote_dir_deletes : Tnc_string_map;
        f_mass_delete_choice : Tnc_mass_delete_choice;
        f_mass_delete_file_limit : Integer;
        f_mass_delete_min_percent_files : Integer;
        f_mass_delete_percent_limit : Integer;
        f_mass_delete_prompted : Boolean;
        f_missing_directories : Tnc_string_map;
        f_missing_file_ms : Cardinal;
        f_missing_files : Tnc_string_map;
        f_pending : Tnc_string_map;
        f_proxy_url : string;
        f_read_roots : TStringList;
        f_sync_scope_known : Boolean;
        f_write_roots : TStringList;
        f_write_roots_known : Boolean;
        f_scan_interval_ms : Integer;
        f_fallback_scan_interval_ms : Cardinal;
        f_retry_delay_ms : Cardinal;
        f_scan_requested : LongInt;
        f_completed_scans : LongInt;
        f_server_url : string;
        f_instance_id : string;
        f_binding_json_state_file : string;
        f_legacy_state_file : string;
        f_shell_status : Tnc_shell_status_publisher;
        f_started : Boolean;
        f_state : Tnc_string_map;
        f_state_dirty : Boolean;
        f_state_file : string;
        f_queue_file : string;
        f_state_store : Tnc_sync_state_store;
        f_last_state_save : QWord;
        f_remote_cursor : string;
        f_active_download_job : TObject;
        f_active_upload_job : TObject;
        f_transfer_lock : TCriticalSection;
        f_transfer_results : TList;
        f_upload_job_head : Integer;
        f_upload_jobs : TList;
        f_upload_worker : Tnc_transfer_worker;
        f_wake_requested : LongInt;
        f_watcher : Tnc_directory_watcher;
        f_work_queue : Tnc_work_queue;
        procedure acquire_folder_lock;
        procedure assert_local_path_has_no_links(const full_path : string);
        function add_directory_state(relative_path : string) : Boolean;
        procedure add_event(kind : Tnc_sync_event_kind;
            relative_path : string; message : string; status_code : Integer = 0;
            connection_failure : Boolean = false;
            item_count : Integer = 0; total_count : Integer = 0);
        procedure cancel_transfer_job_by_path(const relative_path : string);
        procedure collect_files(current_path : string; relative_prefix : string;
            files : Tnc_string_map; directories : Tnc_string_map);
        procedure cleanup_obsolete_download_partials(
            downloads_path : string; relative_path : string;
            current_part_path : string);
        procedure cleanup_stale_download_partials;
        procedure clear_transfer_list(list : TList);
        function create_configured_http_client : Tnc_http_client;
        procedure drain_directory_changes;
        procedure enqueue_download(remote_item : TObject;
            local_item : TObject);
        procedure enqueue_upload(file_item : TObject;
            expected_hash : string);
        procedure execute_download_job(job_object : TObject;
            result_object : TObject; http_client : Tnc_http_client);
        procedure execute_upload_job(job_object : TObject;
            result_object : TObject; http_client : Tnc_http_client);
        function file_is_filtered(relative_path : string;
            is_dir : Boolean) : Boolean;
        function file_signature(size : Int64; modified : Int64) : string;
        function failure_is_waiting(relative_path : string;
            signature : string; remote_hash : string = '') : Boolean;
        function failure_pending(relative_path : string) : Boolean;
        function fetch_remote_files(http_client : Tnc_http_client;
            read_roots : TStrings;
            out sync_scope_known : Boolean) : Tnc_string_map;
        function fetch_remote_directories(
            http_client : Tnc_http_client) : Tnc_string_map;
        function get_current_file_info(file_path : string; out size : Int64;
            out modified : Int64) : Boolean;
        function local_file_path(relative_path : string) : string;
        procedure flush_state(force : Boolean);
        procedure load_state;
        function local_path_is_current(relative_path : string) : Boolean;
        function pop_transfer_job(kind : Tnc_transfer_kind) : TObject;
        function transfer_cancelled : Boolean;
        procedure run_scheduled_scan(http_client : Tnc_http_client);
        procedure remember_case_path(relative_path : string);
        procedure forget_case_path(relative_path : string);
        procedure report_skipped_path(raw_path : string; message : string);
        function cached_local_hash(relative_path : string; file_path : string;
            size : Int64; modified : Int64) : string;
        procedure rebuild_case_paths(remote_files : Tnc_string_map;
            remote_directories : Tnc_string_map;
            skipped_remote : Tnc_string_map);
        function canonical_path(relative_path : string) : string;
        procedure canonicalize_local_lists(files : Tnc_string_map;
            directories : Tnc_string_map);
        function apply_remote_change_file(relative_path : string;
            action : string; http_client : Tnc_http_client;
            has_event_metadata : Boolean = false;
            event_size : Int64 = -1;
            event_hash : string = '') : Boolean;
        procedure process_deferred_remote_changes(
            http_client : Tnc_http_client);
        procedure reset_baseline_for_server_rollback;
        procedure verify_saved_cursor_not_ahead(http_client : Tnc_http_client);
        procedure poll_remote_changes(http_client : Tnc_http_client);
        procedure ensure_server_capabilities(http_client : Tnc_http_client);
        function local_case_variant_exists(relative_path : string) : Boolean;
        function local_delete_scope_status(
            relative_path : string) : Integer;
        function local_directory_delete_scope_status(
            relative_path : string) : Integer;
        procedure observe_missing_local_file(relative_path : string;
            const current_remote_hash : string = '');
        procedure clear_missing_local_file(relative_path : string);
        procedure observe_missing_local_directory(relative_path : string);
        procedure clear_missing_local_directory(relative_path : string);
        procedure clear_missing_local_directory_and_ancestors(
            relative_path : string);
        procedure expand_missing_local_prefixes(prefixes : Tnc_string_map;
            http_client : Tnc_http_client; var state_changed : Boolean);
        function directory_has_pending_descendants(
            relative_path : string) : Boolean;
        procedure forget_baseline_file(relative_path : string);
        procedure restore_missing_local_file(relative_path : string;
            http_client : Tnc_http_client; var state_changed : Boolean);
        procedure restore_missing_local_directory(relative_path : string;
            http_client : Tnc_http_client; var state_changed : Boolean);
        procedure propagate_single_file_delete(relative_path : string;
            http_client : Tnc_http_client; var state_changed : Boolean);
        procedure propagate_single_directory_delete(relative_path : string;
            http_client : Tnc_http_client; blocked_dirs : Tnc_string_map;
            dir_child_counts : Tnc_string_map; var state_changed : Boolean);
        procedure process_missing_local_files(http_client : Tnc_http_client);
        procedure process_missing_local_directories(
            http_client : Tnc_http_client);
        procedure process_local_changes(http_client : Tnc_http_client);
        procedure process_remote_change_file(relative_path : string;
            action : string; http_client : Tnc_http_client;
            has_event_metadata : Boolean = false;
            event_size : Int64 = -1;
            event_hash : string = '');
        procedure process_remote_change_directory(relative_path : string;
            action : string);
        procedure process_transfer_results;
        procedure process_work_commands;
        procedure push_transfer_result(result_object : TObject);
        procedure set_active_transfer_job(kind : Tnc_transfer_kind;
            job_object : TObject);
        procedure process_remote_file(remote_object : TObject;
            local_files : Tnc_string_map; from_full_scan : Boolean = false);
        procedure process_remote_deletions(remote_files : Tnc_string_map;
            local_files : Tnc_string_map; read_roots : TStrings;
            sync_scope_known : Boolean; http_client : Tnc_http_client;
            var state_changed : Boolean);
        procedure process_remote_directory(relative_path : string;
            local_files : Tnc_string_map; local_directories : Tnc_string_map;
            var state_changed : Boolean);
        procedure process_directory(relative_path : string;
            remote_files : Tnc_string_map; remote_directories : Tnc_string_map;
            http_client : Tnc_http_client; var state_changed : Boolean);
        procedure process_file(file_item : TObject;
            http_client : Tnc_http_client = nil;
            remote_directories : Tnc_string_map = nil);
        function remote_path_is_writable(
            const relative_path : string) : Boolean;
        function resolve_rename_hint(
            const target_relative_path : string) : string;
        function download_partial_path(const relative_path : string;
            const content_hash : string) : string;
        function stage_deleted_file_for_remote_move(
            const source_relative_path : string;
            const local_source_path : string;
            const content_hash : string) : Boolean;
        procedure prepare_remote_move_targets_for_changes(changes : TObject);
        procedure prepare_remote_move_targets_for_scan(
            remote_files : Tnc_string_map; local_files : Tnc_string_map;
            read_roots : TStrings; sync_scope_known : Boolean);
        procedure ensure_remote_parent_directories(
            const relative_path : string;
            remote_directories : Tnc_string_map;
            http_client : Tnc_http_client; var state_changed : Boolean;
            force_check : Boolean = false);
        function has_pending_remote_work_under_prefix(
            const dir_prefix : string) : Boolean;
        procedure fetch_remote_directory_tombstones(
            http_client : Tnc_http_client; tombstones : Tnc_string_map);
        procedure process_remote_directory_deletions(
            remote_directories : Tnc_string_map;
            local_directories : Tnc_string_map; read_roots : TStrings;
            sync_scope_known : Boolean; http_client : Tnc_http_client;
            var state_changed : Boolean);
        function execute_remote_file_move(
            const source_relative_path : string; target_item : TObject;
            const verified_hash : string; http_client : Tnc_http_client;
            remote_files : Tnc_string_map;
            remote_directories : Tnc_string_map;
            var state_changed : Boolean) : Boolean;
        procedure pair_local_moves_in_scan(local_files : Tnc_string_map;
            remote_files : Tnc_string_map;
            remote_directories : Tnc_string_map;
            http_client : Tnc_http_client; var state_changed : Boolean);
        function try_pair_local_move_from_missing(target_item : TObject;
            http_client : Tnc_http_client;
            remote_directories : Tnc_string_map;
            var state_changed : Boolean) : Boolean;
        function has_pending_move_partner_for_missing : Boolean;
        function preserve_local_conflict_copy(remote_object : TObject;
            local_object : TObject; const local_hash : string;
            local_files : Tnc_string_map; from_full_scan : Boolean;
            out retry_shortly : Boolean) : Boolean;
        procedure register_failure(relative_path : string; signature : string;
            retry_delay_ms : QWord; remote_hash : string = '';
            work_kind : Tnc_work_item_kind = nc_work_upload;
            total_bytes : Int64 = -1; is_conflict : Boolean = false;
            error_message : string = '');
        function remote_path_is_readable(relative_path : string;
            read_roots : TStrings) : Boolean;
        procedure run_scan(http_client : Tnc_http_client);
        procedure save_state;
        procedure start_transfer_workers;
        procedure stop_transfer_workers;
        procedure publish_shell_status(files : Tnc_string_map);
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
            certificate_pin_sha256 : string = '';
            retry_delay_ms : Cardinal = nc_sync_retry_delay_ms;
            fallback_scan_interval_ms : Cardinal = 0);
        destructor destroy; override;
        function pop_event(out sync_event : Tnc_sync_event) : Boolean;
        procedure resolve_mass_delete(choice : Tnc_mass_delete_choice);
        procedure request_scan;
        procedure start; reintroduce;
        procedure touch_shell_status;
        function completed_scans : LongInt;
        function snapshot_work_queue(max_items : Integer;
            out total_count : Integer) : Tnc_work_item_snapshots;
        function find_work_item(const id_or_path : string;
            out item : Tnc_work_item_snapshot) : Boolean;
        function work_queue_revision : QWord;
        function retry_work_item(const id_or_path : string) : Boolean;
        function cancel_work_item(const id_or_path : string) : Boolean;
        function ignore_work_item(const id_or_path : string) : Boolean;

        property can_propagate_file_delete : Boolean
            read f_can_propagate_file_delete;
        property can_move_file : Boolean read f_can_move_file;
        property can_delete_empty_directory : Boolean
            read f_can_delete_empty_directory;
        property has_tombstones : Boolean read f_has_tombstones;
        property missing_file_ms : Cardinal read f_missing_file_ms
            write f_missing_file_ms;
        property mass_delete_file_limit : Integer
            read f_mass_delete_file_limit write f_mass_delete_file_limit;
        property mass_delete_percent_limit : Integer
            read f_mass_delete_percent_limit
            write f_mass_delete_percent_limit;
        property mass_delete_min_percent_files : Integer
            read f_mass_delete_min_percent_files
            write f_mass_delete_min_percent_files;
    end;

implementation

uses
    DateUtils,
    fpjson,
    jsonparser,
    SysUtils,
    synacode,
    nc_error_codes,
    nc_errors,
    nc_file_ops,
    nc_filter_rules,
    nc_hash,
    nc_managed_folder,
    nc_path_rules,
    nc_sync_decision;

const
    nc_max_sync_file_bytes = Int64(2000000000000);
    nc_sync_conflict_retry_delay_ms = 300000;
    nc_sync_full_reconcile_interval_ms = 900000;
    nc_sync_reset_scan_interval_ms = 60000;
    nc_sync_loop_interval_ms = 100;
    { A changed file is uploaded only after its size and modification time
      have stayed the same for this long and no other program has it open
      for writing. }
    nc_sync_stable_file_ms = 2000;
    nc_sync_state_save_interval_ms = 30000;
    nc_sync_download_partial_retention_days = 7;
    {$IFDEF WINDOWS}
    nc_win_attr_directory = DWord($00000010);
    nc_win_attr_device = DWord($00000040);
    nc_win_attr_reparse_point = DWord($00000400);
    {$ENDIF}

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

    Tnc_local_hash_item = class
    public
        size : Int64;
        modified : Int64;
        content_hash : string;
    end;

    Tnc_sync_pending_item = class
    public
        signature : string;
        changed_at : QWord;
    end;

    Tnc_sync_missing_item = class
    public
        missing_since : QWord;
        approved : Boolean;
        restore_local : Boolean;
    end;

    Tnc_sync_remote_item = class
    public
        content_hash : string;
        relative_path : string;
        size : Int64;
    end;

    Tnc_sync_failure_item = class
    public
        { Consecutive failures of the same version; each doubles the delay
          up to the full reconciliation interval. }
        attempts : Integer;
        { Local checks know only the local signature. Downloads know both versions. }
        remote_hash : string;
        retry_at : QWord;
        signature : string;
    end;

    Tnc_transfer_job = class
    private
        f_cancelled : LongInt;
        f_owner : Tnc_sync_engine;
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
        constructor create(owner : Tnc_sync_engine);
        procedure request_cancel;
        function is_cancelled : Boolean;
        function should_abort : Boolean;
    end;

    Tnc_transfer_result_item = class
    public
        job : Tnc_transfer_job;
        success : Boolean;
        transferred : Boolean;
        conflict : Boolean;
        user_cancelled : Boolean;
        status_code : Integer;
        connection_failure : Boolean;
        error_message : string;
        final_hash : string;
        final_size : Int64;
        final_modified : Int64;
        { The local file was written while it was being uploaded; it is
          queued again once stable instead of being reported. }
        local_changed : Boolean;
        { The remote file was replaced while it was being downloaded; its
          new version is fetched instead of reporting a conflict. }
        remote_changed : Boolean;
        destructor destroy; override;
    end;

function nc_sync_error_connection_failure(err : Tnc_error) : Boolean;
    forward;

{ True when the path still names the file with this fingerprint. An upload
  handle allows other programs to replace the file under its name. }
function nc_path_has_fingerprint(file_path : string;
    fingerprint : string) : Boolean;
var
    current_fingerprint : string;
    current_modified : Int64;
    current_size : Int64;
    current_stream : THandleStream;
begin
    result := false;

    try
        current_stream := nc_open_shared_read_stream(file_path);
    except
        exit;
    end;

    try
        result := nc_handle_fingerprint(current_stream.Handle,
            current_fingerprint, current_size, current_modified) and
            (current_fingerprint = fingerprint);
    finally
        current_stream.Free;
    end;
end;

{ Advances a remote listing. Current servers page by path (after=), which
  stays consistent while other devices add or remove files. An older server
  ignores after= and pages by offset; its total must then stay unchanged.
  Returns true when another page must be fetched. }
function nc_listing_next_page(page : TJSONObject; page_count : Integer;
    first_page : Boolean; list_name : string; var use_after : Boolean;
    var after_path : string; var offset : Integer;
    var total_count : Integer; page_total : Integer) : Boolean;
var
    message : string;
    next_after : string;
    normalized_path : string;
begin
    if first_page and use_after and (page.Find('next_after') = nil) then
    begin
        use_after := false;
    end;

    if use_after then
    begin
        next_after := page.Get('next_after', '');
        result := page.Get('has_more', false);

        if result and ((next_after = '') or
            (nc_check_relative_path(next_after, normalized_path, message) <>
            nc_path_ok) or (normalized_path <> next_after) or
            (CompareStr(next_after, after_path) <= 0)) then
        begin
            raise Exception.Create('Remote ' + list_name +
                ' list did not advance.');
        end;

        after_path := next_after;
        exit;
    end;

    if total_count < 0 then
    begin
        total_count := page_total;
    end
    else if page_total <> total_count then
    begin
        raise Exception.Create('Remote ' + list_name +
            ' list changed while it was being read.');
    end;

    if (page_count = 0) and (offset < total_count) then
    begin
        raise Exception.Create('Remote ' + list_name +
            ' list ended before the reported total.');
    end;

    Inc(offset, page_count);
    result := offset < total_count;
end;

const
    { Each request asks for a bounded range, so a cancelled or failed
      transfer loses at most one chunk and progress is checked between
      requests. }
    nc_download_chunk_bytes = 33554432;

type
    { Appends downloaded bytes to the part file and to the running hash, and
      stops the transfer as soon as the engine shuts down or the item is
      cancelled. }
    Tnc_download_sink = class(TStream)
    private
        f_cancel_query : Tnc_hash_cancel_query;
        f_last_reported_bytes : Int64;
        f_relative_path : string;
        f_target : TStream;
        f_total_bytes : Int64;
        f_work_queue : Tnc_work_queue;
    protected
        function GetSize : Int64; override;
        procedure SetSize(const new_size : Int64); override;
    public
        context : Tnc_sha256_context;
        constructor create(target : TStream;
            cancel_query : Tnc_hash_cancel_query;
            work_queue : Tnc_work_queue = nil;
            const relative_path : string = '';
            total_bytes : Int64 = 0);
        function Read(var buffer; count : LongInt) : LongInt; override;
        function Seek(const offset : Int64;
            origin : TSeekOrigin) : Int64; override;
        function Write(const buffer; count : LongInt) : LongInt; override;
    end;

constructor Tnc_transfer_job.create(owner : Tnc_sync_engine);
begin
    inherited Create;
    f_owner := owner;
    f_cancelled := 0;
end;

procedure Tnc_transfer_job.request_cancel;
begin
    InterlockedExchange(f_cancelled, 1);
end;

function Tnc_transfer_job.is_cancelled : Boolean;
begin
    result := InterlockedCompareExchange(f_cancelled, 0, 0) <> 0;
end;

function Tnc_transfer_job.should_abort : Boolean;
begin
    result := is_cancelled or (Assigned(f_owner) and f_owner.Terminated);
end;

constructor Tnc_download_sink.create(target : TStream;
    cancel_query : Tnc_hash_cancel_query;
    work_queue : Tnc_work_queue; const relative_path : string;
    total_bytes : Int64);
begin
    inherited Create;
    f_target := target;
    f_cancel_query := cancel_query;
    f_work_queue := work_queue;
    f_relative_path := relative_path;
    f_total_bytes := total_bytes;
    f_last_reported_bytes := 0;
    nc_sha256_init(context);
end;

function Tnc_download_sink.GetSize : Int64;
begin
    result := f_target.Size;
end;

procedure Tnc_download_sink.SetSize(const new_size : Int64);
begin
    f_target.Size := new_size;
end;

function Tnc_download_sink.Read(var buffer; count : LongInt) : LongInt;
begin
    result := f_target.Read(buffer, count);
end;

function Tnc_download_sink.Seek(const offset : Int64;
    origin : TSeekOrigin) : Int64;
begin
    result := f_target.Seek(offset, origin);
end;

function Tnc_download_sink.Write(const buffer; count : LongInt) : LongInt;
begin
    if Assigned(f_cancel_query) and f_cancel_query() then
    begin
        raise EAbort.Create('The download was cancelled.');
    end;

    if (f_target.Position <> Int64(context.total_len)) or
        (f_target.Position <> f_target.Size) then
    begin
        raise EStreamError.Create('Download data must be appended in order.');
    end;

    result := f_target.Write(buffer, count);

    if result > 0 then
    begin
        nc_sha256_update(context, PByte(@buffer), result);

        if Assigned(f_work_queue) and
            ((Int64(context.total_len) - f_last_reported_bytes >= 262144) or
            ((f_total_bytes > 0) and
            (Int64(context.total_len) >= f_total_bytes))) then
        begin
            f_last_reported_bytes := Int64(context.total_len);
            f_work_queue.update_progress(f_relative_path,
                f_last_reported_bytes, f_total_bytes);
        end;
    end;
end;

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
    http_client : Tnc_http_client;
    job : TObject;
    result_item : Tnc_transfer_result_item;
begin
    http_client := f_owner.create_configured_http_client;
    try
        while (not Terminated) and (not f_owner.Terminated) do
        begin
            job := f_owner.pop_transfer_job(f_kind);

            if not Assigned(job) then
            begin
                http_client.close_connection;
                Sleep(25);
                continue;
            end;

            result_item := Tnc_transfer_result_item.Create;
            result_item.job := Tnc_transfer_job(job);
            result_item.success := false;
            result_item.transferred := false;
            result_item.conflict := false;
            result_item.user_cancelled := false;
            result_item.status_code := 0;
            result_item.connection_failure := false;
            result_item.error_message := '';
            result_item.final_hash := '';
            result_item.final_size := 0;
            result_item.final_modified := 0;
            result_item.local_changed := false;
            result_item.remote_changed := false;
            try
                if Tnc_transfer_job(job).is_cancelled then
                begin
                    result_item.user_cancelled := true;
                end
                else
                begin
                    try
                        if f_kind = nc_transfer_upload then
                        begin
                            f_owner.execute_upload_job(job, result_item,
                                http_client);
                        end
                        else
                        begin
                            f_owner.execute_download_job(job, result_item,
                                http_client);
                        end;
                    except
                        on sync_err : Tnc_error do
                        begin
                            result_item.user_cancelled :=
                                Tnc_transfer_job(job).is_cancelled;
                            result_item.error_message := sync_err.Message;
                            result_item.status_code := sync_err.http_status;
                            result_item.local_changed :=
                                sync_err.code = 'local_changed';
                            { Re-reconcile against live server metadata when a
                              download target changed locally, or when an upload
                              collided with a concurrent remote file update. }
                            result_item.remote_changed :=
                                (sync_err.code = 'remote_changed') or
                                ((f_kind = nc_transfer_download) and
                                ((sync_err.http_status = 404) or
                                (sync_err.http_status = 412) or
                                (sync_err.code = 'sync_conflict')));
                            result_item.conflict :=
                                (not result_item.local_changed) and
                                (not result_item.remote_changed) and
                                ((sync_err.http_status = 409) or
                                (sync_err.http_status = 412));
                            result_item.connection_failure :=
                                nc_sync_error_connection_failure(sync_err);
                        end;

                        on err : Exception do
                        begin
                            result_item.user_cancelled :=
                                Tnc_transfer_job(job).is_cancelled;
                            result_item.error_message := err.Message;
                        end;
                    end;
                end;

                f_owner.push_transfer_result(result_item);
                result_item := nil;
            finally
                f_owner.set_active_transfer_job(f_kind, nil);
                result_item.Free;
            end;
        end;
    finally
        http_client.Free;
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

{ Stopping, going offline and an expired session concern the whole engine;
  any other error while applying one change belongs to that path. }
function nc_sync_error_stops_engine(err : Exception) : Boolean;
begin
    result := (err is EAbort) or ((err is Tnc_error) and
        (nc_sync_error_connection_failure(Tnc_error(err)) or
        (Tnc_error(err).http_status = 401) or
        (Copy(Tnc_error(err).code, 1, 7) = 'folder_')));
end;

function nc_search_record_modified(const search_rec : TSearchRec) : Int64;
var
    timestamp : TTimeStamp;
begin
    timestamp := DateTimeToTimeStamp(search_rec.TimeStamp);
    result := Int64(timestamp.Date) * MSecsPerDay + timestamp.Time;
end;

{ Paths are identities, so lists compare them byte by byte. The default
  locale-aware comparison can order or even equate different UTF-8 names
  depending on the Windows code page. }
procedure nc_initialize_path_list(list : TStringList);
begin
    list.CaseSensitive := true;
    list.UseLocale := false;
    list.Duplicates := dupError;
    list.Sorted := true;
end;

constructor Tnc_sync_engine.create(server_url : string; session_token : string;
    ca_file : string; proxy_url : string; folder_path : string;
    filters : TStrings; scan_interval_ms : Integer;
    shell_mapping_name : UnicodeString; instance_id : string;
    account_id : string; binding_id : string;
    certificate_pin_sha256 : string; retry_delay_ms : Cardinal;
    fallback_scan_interval_ms : Cardinal);
var
    queue_name : string;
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
    f_root_prefix := IncludeTrailingPathDelimiter(
        ExcludeTrailingPathDelimiter(f_folder_path));
    f_verified_link_free_dirs := Tnc_string_map.create(false);
    f_scan_touch_counter := 0;
    f_scan_interval_ms := scan_interval_ms;
    f_retry_delay_ms := retry_delay_ms;
    f_fallback_scan_interval_ms := fallback_scan_interval_ms;
    if f_fallback_scan_interval_ms = 0 then
    begin
        f_fallback_scan_interval_ms := scan_interval_ms;
    end;
    f_scan_requested := 0;
    f_completed_scans := 0;
    f_wake_requested := 0;
    f_started := false;
    f_last_full_scan := 0;
    f_last_missing_added_at := 0;
    f_last_remote_poll := 0;
    f_last_state_save := 0;
    f_capabilities_checked := false;
    f_can_propagate_file_delete := false;
    f_can_move_file := false;
    f_can_delete_empty_directory := false;
    f_has_tombstones := false;
    f_last_renamed_from := '';
    f_mass_delete_choice := nc_mass_delete_undecided;
    f_mass_delete_prompted := false;
    f_missing_file_ms := nc_sync_missing_file_ms;
    f_mass_delete_file_limit := nc_sync_mass_delete_file_limit;
    f_mass_delete_percent_limit := nc_sync_mass_delete_percent_limit;
    f_mass_delete_min_percent_files := nc_sync_mass_delete_min_percent_files;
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
    f_active_upload_job := nil;
    f_active_download_job := nil;
    f_active_transfers := Tnc_string_map.create(false);
    f_deferred_remote_changes := Tnc_string_map.create(false);
    f_case_paths := Tnc_string_map.create(false);
    f_reported_skipped_paths := Tnc_string_map.create(false);
    f_local_hash_cache := Tnc_string_map.create(true);
    f_scan_failures := 0;
    f_scan_retry_at := 0;
    f_reset_scan_pending := false;
    f_directory_state := Tnc_string_map.create(false);
    f_failures := Tnc_string_map.create(true);
    f_filters := TStringList.Create;
    f_missing_directories := Tnc_string_map.create(true);
    f_missing_files := Tnc_string_map.create(true);
    f_rename_hints := Tnc_string_map.create(false);
    f_remote_move_targets := Tnc_string_map.create(true);
    f_deferred_remote_dir_deletes := Tnc_string_map.create(false);
    f_pending := Tnc_string_map.create(true);
    f_local_dirty := Tnc_string_map.create(false);
    f_read_roots := TStringList.Create;
    f_write_roots := TStringList.Create;
    f_sync_scope_known := false;
    f_write_roots_known := false;
    f_state := Tnc_string_map.create(true);
    f_state_store := Tnc_sync_state_store.create(f_server_url,
        f_instance_id, f_account_id, f_binding_id);
    f_work_queue := Tnc_work_queue.create(f_server_url,
        f_instance_id, f_account_id, f_binding_id);
    f_upload_worker := nil;
    f_download_worker := nil;
    f_watcher := nil;
    f_shell_status := Tnc_shell_status_publisher.create(f_folder_path,
        shell_mapping_name);
    nc_initialize_path_list(f_read_roots);
    f_read_roots.Duplicates := dupIgnore;
    nc_initialize_path_list(f_write_roots);
    f_write_roots.Duplicates := dupIgnore;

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
        queue_name := 'queue-' + f_binding_id + '.state';
    end
    else
    begin
        f_binding_json_state_file := '';
        state_name := 'state-' + Copy(nc_sha256_string(
            LowerCase(f_server_url)), 1, 32) + '.state';
        queue_name := 'queue-' + Copy(nc_sha256_string(
            LowerCase(f_server_url)), 1, 32) + '.state';
    end;
    f_state_file := nc_join_path(nc_join_path(f_folder_path,
        '.lazync-client'), state_name);
    f_queue_file := nc_join_path(nc_join_path(f_folder_path,
        '.lazync-client'), queue_name);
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

    clear_transfer_list(f_upload_jobs);
    clear_transfer_list(f_download_jobs);
    clear_transfer_list(f_transfer_results);
    f_upload_job_head := 0;
    f_download_job_head := 0;
    f_folder_lock.Free;
    f_shell_status.Free;
    f_work_queue.Free;
    f_state_store.Free;
    f_state.Free;
    f_write_roots.Free;
    f_read_roots.Free;
    f_missing_directories.Free;
    f_missing_files.Free;
    f_remote_move_targets.Free;
    f_deferred_remote_dir_deletes.Free;
    f_rename_hints.Free;
    f_pending.Free;
    f_local_dirty.Free;
    f_filters.Free;
    f_failures.Free;
    f_directory_state.Free;
    f_active_transfers.Free;
    f_deferred_remote_changes.Free;
    f_case_paths.Free;
    f_reported_skipped_paths.Free;
    f_local_hash_cache.Free;
    f_verified_link_free_dirs.Free;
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
    clear_missing_local_directory_and_ancestors(relative_path);
    f_work_queue.complete_path(relative_path);
    result := f_directory_state.add_if_absent(relative_path);

    if result then
    begin
        remember_case_path(relative_path);
    end;
end;

procedure Tnc_sync_engine.touch_shell_status;
begin
    if Assigned(f_shell_status) then
    begin
        f_shell_status.touch;
    end;
end;

function Tnc_sync_engine.completed_scans : LongInt;
begin
    result := InterlockedCompareExchange(f_completed_scans, 0, 0);
end;

function Tnc_sync_engine.snapshot_work_queue(max_items : Integer;
    out total_count : Integer) : Tnc_work_item_snapshots;
begin
    result := f_work_queue.snapshot(max_items, total_count);
end;

function Tnc_sync_engine.find_work_item(const id_or_path : string;
    out item : Tnc_work_item_snapshot) : Boolean;
begin
    result := f_work_queue.find_snapshot(id_or_path, item);
end;

function Tnc_sync_engine.work_queue_revision : QWord;
begin
    result := f_work_queue.revision;
end;

function Tnc_sync_engine.retry_work_item(const id_or_path : string) : Boolean;
var
    target_path : string;
begin
    result := f_work_queue.request_retry(id_or_path, target_path);

    if result then
    begin
        InterlockedExchange(f_wake_requested, 1);
    end;
end;

function Tnc_sync_engine.cancel_work_item(const id_or_path : string) : Boolean;
var
    target_path : string;
begin
    result := f_work_queue.request_cancel(id_or_path, target_path);

    if result then
    begin
        cancel_transfer_job_by_path(target_path);
        InterlockedExchange(f_wake_requested, 1);
    end;
end;

function Tnc_sync_engine.ignore_work_item(const id_or_path : string) : Boolean;
var
    target_path : string;
begin
    result := f_work_queue.request_ignore(id_or_path, target_path);

    if result then
    begin
        cancel_transfer_job_by_path(target_path);
        InterlockedExchange(f_wake_requested, 1);
    end;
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

function Tnc_sync_engine.create_configured_http_client : Tnc_http_client;
begin
    result := Tnc_http_client.create;
    result.session_token := f_session_token;
    result.ca_file := f_ca_file;
    result.certificate_pin_sha256 := f_certificate_pin_sha256;
    result.proxy_url := f_proxy_url;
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
            f_active_upload_job := result;
        end
        else
        begin
            f_download_job_head := head_index;
            f_active_download_job := result;
        end;
    finally
        f_transfer_lock.Release;
    end;
end;

procedure Tnc_sync_engine.set_active_transfer_job(kind : Tnc_transfer_kind;
    job_object : TObject);
begin
    f_transfer_lock.Acquire;
    try
        if kind = nc_transfer_upload then
        begin
            f_active_upload_job := job_object;
        end
        else
        begin
            f_active_download_job := job_object;
        end;
    finally
        f_transfer_lock.Release;
    end;
end;

procedure Tnc_sync_engine.cancel_transfer_job_by_path(
    const relative_path : string);
var
    index : Integer;
    job : Tnc_transfer_job;
begin
    if relative_path = '' then
    begin
        exit;
    end;

    f_transfer_lock.Acquire;
    try
        for index := f_upload_job_head to f_upload_jobs.Count - 1 do
        begin
            job := Tnc_transfer_job(f_upload_jobs[index]);

            if Assigned(job) and (job.relative_path = relative_path) then
            begin
                job.request_cancel;
            end;
        end;

        for index := f_download_job_head to f_download_jobs.Count - 1 do
        begin
            job := Tnc_transfer_job(f_download_jobs[index]);

            if Assigned(job) and (job.relative_path = relative_path) then
            begin
                job.request_cancel;
            end;
        end;

        if Assigned(f_active_upload_job) and
            (Tnc_transfer_job(f_active_upload_job).relative_path =
            relative_path) then
        begin
            Tnc_transfer_job(f_active_upload_job).request_cancel;
        end;

        if Assigned(f_active_download_job) and
            (Tnc_transfer_job(f_active_download_job).relative_path =
            relative_path) then
        begin
            Tnc_transfer_job(f_active_download_job).request_cancel;
        end;
    finally
        f_transfer_lock.Release;
    end;
end;

procedure Tnc_sync_engine.push_transfer_result(result_object : TObject);
var
    result_item : Tnc_transfer_result_item;
begin
    result_item := Tnc_transfer_result_item(result_object);
    f_transfer_lock.Acquire;
    try
        if Assigned(result_item) and Assigned(result_item.job) then
        begin
            if (result_item.job.kind = nc_transfer_upload) and
                (f_active_upload_job = result_item.job) then
            begin
                f_active_upload_job := nil;
            end
            else if (result_item.job.kind = nc_transfer_download) and
                (f_active_download_job = result_item.job) then
            begin
                f_active_download_job := nil;
            end;
        end;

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

    { Freeing waits for the thread; unlike WaitFor it also ends a worker
      that was created but never started. }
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

    if f_active_transfers.contains(item.relative_path) then
    begin
        exit;
    end;

    job := Tnc_transfer_job.create(self);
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
    f_work_queue.mark_queued(item.relative_path, nc_work_upload, item.size,
        file_signature(item.size, item.modified), expected_hash);
    f_active_transfers.put(item.relative_path);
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
    queue_signature : string;
    remote_file : Tnc_sync_remote_item;
begin
    remote_file := Tnc_sync_remote_item(remote_item);

    if f_active_transfers.contains(remote_file.relative_path) then
    begin
        exit;
    end;

    job := Tnc_transfer_job.create(self);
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
        queue_signature := file_signature(local_file.size,
            local_file.modified);
    end
    else
    begin
        job.local_size := 0;
        job.local_modified := 0;
        queue_signature := 'remote:' + remote_file.content_hash;
    end;

    f_work_queue.mark_queued(remote_file.relative_path, nc_work_download,
        remote_file.size, queue_signature, remote_file.content_hash);
    f_active_transfers.put(remote_file.relative_path);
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

procedure nc_check_upload_remote_changed(const response : Tnc_http_result);
var
    body_text : RawByteString;
    err_data : TJSONData;
    msg_lower : string;
    server_msg : string;
begin
    if response.status_code = 412 then
    begin
        raise Tnc_error.create('remote_changed', response.error_message, 412);
    end;

    if (response.status_code <> 409) or (Length(response.body) = 0) then
    begin
        exit;
    end;

    err_data := nil;
    try
        body_text := response.body;
        SetCodePage(body_text, CP_UTF8, false);
        try
            err_data := GetJSON(UTF8String(body_text));
        except
            err_data := nil;
        end;

        if err_data is TJSONObject then
        begin
            server_msg := TJSONObject(err_data).Get('message', '');
            msg_lower := LowerCase(server_msg);

            if (Pos('current file has changed', msg_lower) > 0) or
                (Pos('file already exists', msg_lower) > 0) or
                (Pos('current file does not exist', msg_lower) > 0) then
            begin
                raise Tnc_error.create('remote_changed', server_msg, 409);
            end;
        end;
    finally
        err_data.Free;
    end;
end;

procedure Tnc_sync_engine.execute_upload_job(job_object : TObject;
    result_object : TObject; http_client : Tnc_http_client);
var
    chunk : RawByteString;
    chunk_hash : string;
    chunk_size : Int64;
    chunk_stream : TMemoryStream;
    content_hash : string;
    data : TJSONData;
    file_stream : THandleStream;
    fingerprint_after : string;
    fingerprint_before : string;
    fingerprint_modified : Int64;
    fingerprint_size : Int64;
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
    chunk_stream := nil;
    data := nil;
    upload_id := '';
    try
        try
            nc_assert_path_has_no_links(job.file_path);
            { Other programs may keep writing, or save over the file, while a
              long upload runs; a change is detected below and the file is
              uploaded again once stable. }
            file_stream := nc_open_shared_read_stream(job.file_path);

            if (not nc_handle_fingerprint(file_stream.Handle, fingerprint_before,
                fingerprint_size, fingerprint_modified)) then
            begin
                fingerprint_before := '';
            end;

            if file_stream.Size <> job.size then
            begin
                raise Tnc_error.create('local_changed',
                    'The local file changed before upload started.', 0);
            end;

            f_work_queue.mark_transferring(job.relative_path, nc_work_upload,
                job.size, 0, file_signature(job.size, job.modified),
                job.expected_hash);
            content_hash := nc_sha256_stream(file_stream, @job.should_abort);

            if job.should_abort then
            begin
                raise EAbort.Create('Upload was cancelled.');
            end;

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
                nc_check_upload_remote_changed(response);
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
            f_work_queue.update_progress(job.relative_path, received_bytes,
                job.size);
            file_stream.Position := received_bytes;

            while received_bytes < job.size do
            begin
                if job.should_abort then
                begin
                    raise EAbort.Create('Upload was cancelled.');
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
                    raise Tnc_error.create('local_changed',
                        'The local file changed while it was uploading.', 0);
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
                f_work_queue.update_progress(job.relative_path,
                    received_bytes, job.size);
                FreeAndNil(data);
            end;

            if job.should_abort then
            begin
                raise EAbort.Create('Upload was cancelled.');
            end;

            { Commit only the snapshot that was hashed: the file must not have
              been written since it was opened, and no writer may hold it now.
              The server also rejects content that differs from the hash. }
            if (fingerprint_before <> '') and ((not nc_handle_fingerprint(
                file_stream.Handle, fingerprint_after, fingerprint_size,
                fingerprint_modified)) or
                (fingerprint_after <> fingerprint_before) or
                (not nc_path_has_fingerprint(job.file_path,
                fingerprint_before))) then
            begin
                raise Tnc_error.create('local_changed',
                    'The local file changed while it was uploading.', 0);
            end;

            if not nc_file_free_of_writers(job.file_path) then
            begin
                raise Tnc_error.create('local_changed',
                    'The local file is still being written.', 0);
            end;

            response := http_client.post_json(f_server_url +
                '/api/v1/uploads/commit?id=' + EncodeURLElement(upload_id),
                '{}', 120000);

            if not response.ok then
            begin
                nc_check_upload_remote_changed(response);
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
        except
            on sync_err : Tnc_error do
            begin
                { The session holds a snapshot that will never be committed;
                  release it instead of leaving it to expire on the server. }
                if ((sync_err.code = 'local_changed') or
                    (sync_err.code = 'remote_changed') or job.is_cancelled) and
                    (upload_id <> '') and Assigned(http_client) and
                    (not Terminated) then
                begin
                    try
                        http_client.post_json(f_server_url +
                            '/api/v1/uploads/cancel?id=' +
                            EncodeURLElement(upload_id), '{}', 10000);
                    except
                    end;
                end;

                raise;
            end;

            on Exception do
            begin
                if job.is_cancelled and (upload_id <> '') and
                    Assigned(http_client) and (not Terminated) then
                begin
                    try
                        http_client.post_json(f_server_url +
                            '/api/v1/uploads/cancel?id=' +
                            EncodeURLElement(upload_id), '{}', 10000);
                    except
                    end;
                end;

                raise;
            end;
        end;
    finally
        data.Free;
        chunk_stream.Free;
        file_stream.Free;
    end;
end;

function Tnc_sync_engine.transfer_cancelled : Boolean;
begin
    result := Terminated;
end;

procedure Tnc_sync_engine.execute_download_job(job_object : TObject;
    result_object : TObject; http_client : Tnc_http_client);
var
    checkpoint : Tnc_sha256_context;
    checkpoint_size : Int64;
    chunk_length : Int64;
    current_modified : Int64;
    current_size : Int64;
    delete_partial : Boolean;
    downloaded_hash : string;
    file_stream : TFileStream;
    job_signature : string;
    sink : Tnc_download_sink;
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
    if job.local_existed then
    begin
        job_signature := file_signature(job.local_size, job.local_modified);
    end
    else
    begin
        job_signature := 'remote:' + job.content_hash;
    end;
    temp_directory := nc_join_path(nc_join_path(f_folder_path,
        '.lazync-client'), 'downloads');
    temp_path := nc_join_path(temp_directory,
        Copy(nc_sha256_string(job.relative_path), 1, 32) + '-' +
        job.content_hash + '.part');
    file_stream := nil;
    sink := nil;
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

        f_work_queue.mark_transferring(job.relative_path, nc_work_download,
            job.size, file_stream.Size, job_signature, job.content_hash);
        sink := Tnc_download_sink.create(file_stream, @job.should_abort,
            f_work_queue, job.relative_path, job.size);

        { A resumed part file is hashed once; new bytes are hashed as they
          arrive, so the finished file is never read back. }
        if file_stream.Size > 0 then
        begin
            file_stream.Position := 0;

            if nc_sha256_update_stream(sink.context, file_stream,
                file_stream.Size, @job.should_abort) <> file_stream.Size then
            begin
                raise Exception.Create('Unable to read the partial download.');
            end;
        end;

        file_stream.Position := file_stream.Size;
        url := f_server_url + '/api/v1/files/content?path=' +
            EncodeURLElement(job.relative_path);
        response.ok := true;
        response.status_code := 200;

        while file_stream.Size < job.size do
        begin
            if job.should_abort then
            begin
                delete_partial := job.is_cancelled;
                raise EAbort.Create('The download was cancelled.');
            end;

            chunk_length := job.size - file_stream.Size;

            if chunk_length > nc_download_chunk_bytes then
            begin
                chunk_length := nc_download_chunk_bytes;
            end;

            checkpoint := sink.context;
            checkpoint_size := file_stream.Size;
            try
                response := http_client.get_stream_range(url, sink,
                    checkpoint_size, chunk_length, job.content_hash, 120000);
            except
                on EAbort do
                begin
                    delete_partial := job.is_cancelled;
                    raise;
                end;
            end;

            { A rejected range is truncated back; the hash follows. }
            if file_stream.Size = checkpoint_size then
            begin
                sink.context := checkpoint;
            end;

            if job.should_abort then
            begin
                delete_partial := job.is_cancelled;
                raise EAbort.Create('The download was cancelled.');
            end;

            if not response.ok then
            begin
                delete_partial := (file_stream.Size = 0) or
                    (response.status_code = 404) or
                    (response.status_code = 412);
                raise Tnc_sync_http_error.create(response);
            end;

            if file_stream.Size <> checkpoint_size + chunk_length then
            begin
                delete_partial := true;
                raise Exception.Create(
                    'Downloaded range size does not match the request.');
            end;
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

        downloaded_hash := nc_sha256_final_hex(sink.context);
        FreeAndNil(sink);
        FreeAndNil(file_stream);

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
        sink.Free;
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
    state_item : Tnc_sync_state_item;
    state_obj : TObject;
begin
    result := false;

    if not f_state.try_get_object(relative_path, state_obj) then
    begin
        exit;
    end;

    state_item := Tnc_sync_state_item(state_obj);

    if get_current_file_info(local_file_path(relative_path), size,
        modified) then
    begin
        result := (size = state_item.size) and
            (modified = state_item.modified);
    end;
end;

procedure Tnc_sync_engine.process_transfer_results;
var
    current_modified : Int64;
    current_size : Int64;
    queue_item : Tnc_work_item_snapshot;
    remote_hash_for_failure : string;
    result_item : Tnc_transfer_result_item;
    signature : string;
    state_changed : Boolean;
    work_kind : Tnc_work_item_kind;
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
            f_active_transfers.remove(result_item.job.relative_path);

            { The signature a later check of this path compares with:
                process_file for uploads, process_remote_file for
                downloads. }
            if result_item.job.kind = nc_transfer_download then
            begin
                work_kind := nc_work_download;
                remote_hash_for_failure := result_item.job.content_hash;

                if result_item.job.local_existed then
                begin
                    signature := file_signature(result_item.job.local_size,
                        result_item.job.local_modified);
                end
                else
                begin
                    signature := 'remote:' + result_item.job.content_hash;
                end;
            end
            else
            begin
                work_kind := nc_work_upload;
                remote_hash_for_failure := result_item.job.expected_hash;
                signature := file_signature(result_item.job.size,
                    result_item.job.modified);
            end;

            if result_item.success then
            begin
                set_state(result_item.job.relative_path,
                    result_item.final_size, result_item.final_modified,
                    result_item.final_hash);
                state_changed := true;
                f_pending.remove(result_item.job.relative_path);
                f_failures.remove(result_item.job.relative_path);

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
                        { The uploaded snapshot is recorded; the newer
                          content follows once the file is stable. }
                        set_shell_status(result_item.job.file_path,
                            nc_shell_status_uploading);
                        f_local_dirty.put(result_item.job.relative_path);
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

                if f_local_dirty.contains(result_item.job.relative_path) and
                    local_path_is_current(result_item.job.relative_path) then
                begin
                    f_local_dirty.remove(result_item.job.relative_path);
                end;
            end
            else if result_item.user_cancelled then
            begin
                if f_work_queue.find_snapshot(result_item.job.relative_path,
                    queue_item) and (queue_item.state = nc_work_queued) then
                begin
                    if result_item.job.kind = nc_transfer_upload then
                    begin
                        f_local_dirty.put(result_item.job.relative_path);
                    end
                    else
                    begin
                        f_deferred_remote_changes.put(
                            result_item.job.relative_path);
                    end;
                end
                else
                begin
                    f_local_dirty.remove(result_item.job.relative_path);
                    f_deferred_remote_changes.remove(
                        result_item.job.relative_path);
                    set_shell_status(result_item.job.file_path,
                        nc_shell_status_none);
                end;
            end
            else if Terminated and (not result_item.conflict) then
            begin
                f_work_queue.mark_queued(result_item.job.relative_path,
                    work_kind, result_item.job.size, signature,
                    remote_hash_for_failure);
            end
            else if result_item.local_changed then
            begin
                f_work_queue.mark_queued(result_item.job.relative_path,
                    nc_work_upload, result_item.job.size, signature,
                    remote_hash_for_failure);
                set_shell_status(result_item.job.file_path,
                    nc_shell_status_uploading);
                f_local_dirty.put(result_item.job.relative_path);
            end
            else if result_item.remote_changed then
            begin
                f_work_queue.complete_path(result_item.job.relative_path);
                f_deferred_remote_changes.put(result_item.job.relative_path);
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
                        signature, nc_sync_conflict_retry_delay_ms,
                        remote_hash_for_failure, work_kind,
                        result_item.job.size, true,
                        result_item.error_message);
                end
                else
                begin
                    add_event(nc_sync_error,
                        result_item.job.relative_path,
                        result_item.error_message,
                        result_item.status_code,
                        result_item.connection_failure);
                    register_failure(result_item.job.relative_path,
                        signature, f_retry_delay_ms,
                        remote_hash_for_failure, work_kind,
                        result_item.job.size, false,
                        result_item.error_message);

                    { Retry once the delay has passed instead of at the next
                      full scan. }
                    if result_item.job.kind = nc_transfer_upload then
                    begin
                        f_local_dirty.put(result_item.job.relative_path);
                    end
                    else
                    begin
                        f_deferred_remote_changes.put(
                            result_item.job.relative_path);
                    end;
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

procedure Tnc_sync_engine.process_work_commands;
var
    command : Tnc_work_command;
    had_cancel_or_ignore : Boolean;
    missing_item : Tnc_sync_missing_item;
    missing_obj : TObject;
    modified : Int64;
    pending_item : Tnc_sync_pending_item;
    pending_obj : TObject;
    size : Int64;
    target_path : string;
begin
    had_cancel_or_ignore := false;

    while f_work_queue.pop_command(command) do
    begin
        if command.relative_path = '' then
        begin
            continue;
        end;

        case command.kind of
            nc_work_cmd_retry:
            begin
                f_failures.remove(command.relative_path);
                try
                    target_path := local_file_path(command.relative_path);

                    if get_current_file_info(target_path, size, modified) then
                    begin
                        if f_pending.try_get_object(command.relative_path,
                            pending_obj) then
                        begin
                            pending_item := Tnc_sync_pending_item(pending_obj);
                        end
                        else
                        begin
                            pending_item := Tnc_sync_pending_item.Create;
                            f_pending.put(command.relative_path, pending_item);
                        end;

                        pending_item.signature := file_signature(size,
                            modified);
                        pending_item.changed_at := 0;
                        f_local_dirty.put(command.relative_path);
                    end
                    else if DirectoryExists(target_path) then
                    begin
                        f_local_dirty.put(command.relative_path);
                    end
                    else if (not nc_path_exists(target_path)) and
                        f_state.contains(command.relative_path) then
                    begin
                        if f_missing_files.try_get_object(command.relative_path,
                            missing_obj) then
                        begin
                            missing_item := Tnc_sync_missing_item(missing_obj);
                        end
                        else
                        begin
                            missing_item := Tnc_sync_missing_item.Create;
                            missing_item.approved := false;
                            missing_item.restore_local := false;
                            f_missing_files.put(command.relative_path,
                                missing_item);
                        end;

                        missing_item.missing_since := 0;
                        f_local_dirty.put(command.relative_path);
                    end;
                except
                end;

                f_deferred_remote_changes.put(command.relative_path);
                f_last_remote_poll := 0;
            end;

            nc_work_cmd_cancel,
            nc_work_cmd_ignore:
            begin
                cancel_transfer_job_by_path(command.relative_path);
                f_pending.remove(command.relative_path);
                f_failures.remove(command.relative_path);
                clear_missing_local_file(command.relative_path);
                clear_missing_local_directory(command.relative_path);
                f_local_dirty.remove(command.relative_path);
                f_deferred_remote_changes.remove(command.relative_path);
                try
                    target_path := local_file_path(command.relative_path);
                    set_shell_status(target_path, nc_shell_status_none);
                except
                end;
                had_cancel_or_ignore := true;
            end;
        end;
    end;

    if had_cancel_or_ignore then
    begin
        f_work_queue.flush(f_queue_file, true);
    end;
end;

procedure Tnc_sync_engine.add_event(kind : Tnc_sync_event_kind;
    relative_path : string; message : string; status_code : Integer;
    connection_failure : Boolean; item_count : Integer;
    total_count : Integer);
var
    event_item : Tnc_sync_event_item;
begin
    event_item := Tnc_sync_event_item.Create;
    event_item.value.kind := kind;
    event_item.value.relative_path := relative_path;
    event_item.value.message := message;
    event_item.value.status_code := status_code;
    event_item.value.connection_failure := connection_failure;
    event_item.value.item_count := item_count;
    event_item.value.total_count := total_count;
    f_event_lock.Acquire;
    try
        f_events.Add(event_item);
    finally
        f_event_lock.Release;
    end;
end;

procedure Tnc_sync_engine.resolve_mass_delete(choice : Tnc_mass_delete_choice);
begin
    f_event_lock.Acquire;
    try
        f_mass_delete_choice := choice;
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
    relative_prefix : string; files : Tnc_string_map;
    directories : Tnc_string_map);
var
    file_item : Tnc_sync_file_item;
    full_path : string;
    is_dir : Boolean;
    is_regular_file : Boolean;
    message : string;
    raw_relative_path : string;
    relative_path : string;
    search_rec : TSearchRec;
    status : Tnc_path_status;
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

    try
        repeat
            if Terminated then
            begin
                exit;
            end;

            Inc(f_scan_touch_counter);

            if (f_scan_touch_counter and $3ff) = 0 then
            begin
                touch_shell_status;
            end;

            if (search_rec.Name = '.') or (search_rec.Name = '..') then
            begin
                continue;
            end;

            full_path := nc_join_path(current_path, search_rec.Name);
            {$IFDEF WINDOWS}
            if (search_rec.FindData.dwFileAttributes and
                nc_win_attr_reparse_point) <> 0 then
            begin
                continue;
            end;

            is_dir := (search_rec.FindData.dwFileAttributes and
                nc_win_attr_directory) <> 0;
            is_regular_file := (not is_dir) and
                ((search_rec.FindData.dwFileAttributes and
                nc_win_attr_device) = 0);
            {$ELSE}
            if nc_path_is_link(full_path) then
            begin
                continue;
            end;

            is_dir := (search_rec.Attr and faDirectory) <> 0;
            is_regular_file := not is_dir;
            {$ENDIF}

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
                report_skipped_path(raw_relative_path, message);
                continue;
            end;

            if is_dir then
            begin
                if not file_is_filtered(relative_path, true) then
                begin
                    if directories.count >= nc_sync_max_directory_count then
                    begin
                        raise Exception.Create(
                            'Managed folder contains too many directories.');
                    end;

                    if not directories.add_if_absent(relative_path) then
                    begin
                        raise Exception.Create(
                            'Managed folder contains duplicate directory path.');
                    end;

                    f_verified_link_free_dirs.put(
                        ExcludeTrailingPathDelimiter(full_path));
                    collect_files(full_path, relative_path, files,
                        directories);
                end;

                continue;
            end;

            if (not is_regular_file) or
                file_is_filtered(relative_path, false) then
            begin
                continue;
            end;

            {$IFNDEF WINDOWS}
            if not FileExists(full_path) then
            begin
                continue;
            end;
            {$ENDIF}

            if (files.count >= nc_sync_max_file_count) then
            begin
                raise Exception.Create('Managed folder contains too many files.');
            end;

            file_item := Tnc_sync_file_item.Create;
            file_item.file_path := full_path;
            file_item.modified := nc_search_record_modified(search_rec);
            file_item.relative_path := relative_path;
            file_item.size := search_rec.Size;
            try
                if not files.add_if_absent(relative_path, file_item) then
                begin
                    raise Exception.Create(
                        'Managed folder contains duplicate file path.');
                end;

                file_item := nil;
            finally
                file_item.Free;
            end;
        until FindNext(search_rec) <> 0;
    finally
        FindClose(search_rec);
    end;
end;

function Tnc_sync_engine.fetch_remote_directories(
    http_client : Tnc_http_client) : Tnc_string_map;
var
    after_path : string;
    data : TJSONData;
    first_page : Boolean;
    more_pages : Boolean;
    use_after : Boolean;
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
    result := Tnc_string_map.create(false);
    offset := 0;
    total_count := -1;
    after_path := '';
    use_after := true;
    first_page := true;

    try
        repeat
            touch_shell_status;

            if use_after then
            begin
                url := f_server_url + '/api/v1/directories/list?after=' +
                    EncodeURLElement(after_path) + '&limit=1000';
            end
            else
            begin
                url := f_server_url + '/api/v1/directories/list?offset=' +
                    IntToStr(offset) + '&limit=1000';
            end;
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

                if first_page and (page_total > 0) then
                begin
                    result.reserve(page_total);
                end;

                directory_array := TJSONArray(
                    TJSONObject(data).Find('directories'));
                page_count := directory_array.Count;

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
                        if not result.add_if_absent(normalized_path) then
                        begin
                            raise Exception.Create(
                                'Remote directory list contains duplicate path.');
                        end;
                    end;
                end;

                if result.count > nc_sync_max_directory_count then
                begin
                    raise Exception.Create(
                        'Remote directory count is out of range.');
                end;

                more_pages := nc_listing_next_page(TJSONObject(data),
                    page_count, first_page, 'directory', use_after,
                    after_path, offset, total_count, page_total);
                first_page := false;
            finally
                data.Free;
            end;
        until not more_pages;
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
    signature : string; remote_hash : string) : Boolean;
var
    failure_index : Integer;
    failure_item : Tnc_sync_failure_item;
begin
    if f_work_queue.should_skip_version(relative_path, signature,
        remote_hash) then
    begin
        result := true;
        exit;
    end;

    result := false;
    failure_index := f_failures.index_of(relative_path);

    if failure_index < 0 then
    begin
        exit;
    end;

    failure_item := Tnc_sync_failure_item(f_failures.object_at(failure_index));

    { An expired entry for the same version is kept: it counts attempts. }
    if (failure_item.signature = signature) and ((remote_hash = '') or
        (failure_item.remote_hash = '') or
        (failure_item.remote_hash = remote_hash)) then
    begin
        result := GetTickCount64 < failure_item.retry_at;
    end
    else
    begin
        f_failures.delete_at(failure_index);
    end;
end;

function Tnc_sync_engine.failure_pending(relative_path : string) : Boolean;
var
    failure_obj : TObject;
begin
    result := f_failures.try_get_object(relative_path, failure_obj) and
        (GetTickCount64 < Tnc_sync_failure_item(failure_obj).retry_at);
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

procedure Tnc_sync_engine.assert_local_path_has_no_links(
    const full_path : string);
var
    current_dir : string;
    parent_dir : string;
begin
    if nc_path_is_link(full_path) then
    begin
        nc_raise_error(nc_error_link_not_allowed,
            'Symbolic links and reparse points are not allowed in managed storage.',
            400);
    end;

    parent_dir := ExcludeTrailingPathDelimiter(ExtractFileDir(full_path));

    if (parent_dir = '') or f_verified_link_free_dirs.contains(parent_dir) then
    begin
        exit;
    end;

    nc_assert_path_has_no_links(parent_dir);
    current_dir := parent_dir;

    while current_dir <> '' do
    begin
        f_verified_link_free_dirs.put(current_dir);

        {$IFDEF WINDOWS}
        if SameText(current_dir, f_folder_path) then
        {$ELSE}
        if current_dir = f_folder_path then
        {$ENDIF}
        begin
            break;
        end;

        parent_dir := ExcludeTrailingPathDelimiter(ExtractFileDir(current_dir));

        if (parent_dir = '') or (parent_dir = current_dir) then
        begin
            break;
        end;

        current_dir := parent_dir;
    end;
end;

function Tnc_sync_engine.local_file_path(relative_path : string) : string;
var
    local_relative : string;
begin
    local_relative := StringReplace(relative_path, '/', DirectorySeparator,
        [rfReplaceAll]);

    if (relative_path = '') or (local_relative[1] = DirectorySeparator) or
        (Pos('..', relative_path) > 0) or (Pos(':', local_relative) > 0) then
    begin
        result := ExpandFileName(nc_join_path(f_root_prefix, local_relative));
    end
    else
    begin
        result := f_root_prefix + local_relative;
    end;

    {$IFDEF WINDOWS}
    if CompareText(Copy(result, 1, Length(f_root_prefix)),
        f_root_prefix) <> 0 then
    {$ELSE}
    if Copy(result, 1, Length(f_root_prefix)) <> f_root_prefix then
    {$ENDIF}
    begin
        raise Exception.Create('Remote path escapes the managed folder.');
    end;

    if Length(result) > nc_max_physical_path_bytes then
    begin
        raise Exception.Create('Remote file path is too long for local storage.');
    end;

    assert_local_path_has_no_links(result);
end;

function Tnc_sync_engine.fetch_remote_files(http_client : Tnc_http_client;
    read_roots : TStrings; out sync_scope_known : Boolean) : Tnc_string_map;
var
    after_path : string;
    data : TJSONData;
    first_page : Boolean;
    first_write_roots : TStringList;
    more_pages : Boolean;
    use_after : Boolean;
    file_array : TJSONArray;
    file_data : TJSONObject;
    index : Integer;
    message : string;
    normalized_path : string;
    offset : Integer;
    page_count : Integer;
    page_has_write_roots : Boolean;
    page_roots : TStringList;
    page_scope_version : Integer;
    page_total : Integer;
    page_write_roots : TStringList;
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
    write_roots_known : Boolean;
begin
    result := Tnc_string_map.create(true);
    page_roots := TStringList.Create;
    nc_initialize_path_list(page_roots);
    page_roots.Duplicates := dupIgnore;
    page_write_roots := TStringList.Create;
    nc_initialize_path_list(page_write_roots);
    page_write_roots.Duplicates := dupIgnore;
    first_write_roots := TStringList.Create;
    nc_initialize_path_list(first_write_roots);
    first_write_roots.Duplicates := dupIgnore;
    read_roots.Clear;
    sync_scope_known := false;
    write_roots_known := false;
    offset := 0;
    scope_version := -1;
    total_count := -1;
    after_path := '';
    use_after := true;
    first_page := true;

    try
        try
            repeat
                touch_shell_status;

                if use_after then
                begin
                    url := f_server_url + '/api/v1/files/list?after=' +
                        EncodeURLElement(after_path) +
                        '&limit=1000&include_hash=1';
                end
                else
                begin
                    url := f_server_url + '/api/v1/files/list?offset=' +
                        IntToStr(offset) + '&limit=1000&include_hash=1';
                end;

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
                    page_write_roots.Clear;
                    page_has_write_roots := false;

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

                        root_data := TJSONObject(data).Find('write_roots');

                        if Assigned(root_data) then
                        begin
                            if not (root_data is TJSONArray) then
                            begin
                                raise Exception.Create(
                                    'Remote sync scope write roots are invalid.');
                            end;

                            page_has_write_roots := true;
                            root_array := TJSONArray(root_data);

                            for index := 0 to root_array.Count - 1 do
                            begin
                                if root_array[index].JSONType <> jtString then
                                begin
                                    raise Exception.Create(
                                        'Remote sync scope write root is invalid.');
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
                                            'Remote sync scope write root is invalid: ' +
                                            message);
                                    end;
                                end;

                                page_write_roots.Add(raw_path);
                            end;
                        end;
                    end;

                    if scope_version < 0 then
                    begin
                        scope_version := page_scope_version;
                        sync_scope_known := scope_version = 1;
                        write_roots_known := sync_scope_known and
                            page_has_write_roots;

                        if sync_scope_known then
                        begin
                            read_roots.Assign(page_roots);
                        end;

                        if write_roots_known then
                        begin
                            first_write_roots.Assign(page_write_roots);
                        end;
                    end
                    else if (page_scope_version <> scope_version) or
                        (sync_scope_known and
                        (read_roots.Text <> page_roots.Text)) or
                        ((sync_scope_known and page_has_write_roots) <>
                        write_roots_known) or
                        (write_roots_known and
                        (first_write_roots.Text <> page_write_roots.Text)) then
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

                    if first_page and (page_total > 0) then
                    begin
                        result.reserve(page_total);
                    end;

                    file_array := TJSONArray(TJSONObject(data).Find('files'));
                    page_count := file_array.Count;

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
                            if not result.add_if_absent(normalized_path,
                                remote_item) then
                            begin
                                raise Exception.Create(
                                    'Remote file list contains duplicate path.');
                            end;

                            remote_item := nil;
                        finally
                            remote_item.Free;
                        end;
                    end;

                    if result.count > nc_sync_max_file_count then
                    begin
                        raise Exception.Create(
                            'Remote file count is out of range.');
                    end;

                    more_pages := nc_listing_next_page(TJSONObject(data),
                        page_count, first_page, 'file', use_after,
                        after_path, offset, total_count, page_total);
                    first_page := false;
                finally
                    data.Free;
                end;
            until not more_pages;

            f_sync_scope_known := sync_scope_known;
            f_read_roots.Clear;

            if sync_scope_known then
            begin
                f_read_roots.Assign(read_roots);
            end;

            f_write_roots_known := write_roots_known;
            f_write_roots.Clear;

            if write_roots_known then
            begin
                f_write_roots.Assign(first_write_roots);
            end;
        except
            result.Free;
            raise;
        end;
    finally
        first_write_roots.Free;
        page_write_roots.Free;
        page_roots.Free;
    end;
end;

procedure Tnc_sync_engine.load_state;
var
    failure_item : Tnc_sync_failure_item;
    index : Integer;
    now_tick : QWord;
    now_unix : Int64;
    queue_items : Tnc_work_item_snapshots;
    remaining_ms : QWord;
    total_queue_items : Integer;
begin
    f_state.clear;
    f_directory_state.clear;
    f_remote_cursor := '';
    f_state_store.load_map(f_state_file, f_binding_json_state_file,
        f_legacy_state_file, f_state, f_directory_state,
        f_remote_cursor);
    f_state_dirty := false;
    rebuild_case_paths(nil, nil, nil);
    f_work_queue.load(f_queue_file, f_local_dirty, f_deferred_remote_changes);
    queue_items := f_work_queue.snapshot(nc_work_queue_max_persisted_items,
        total_queue_items);
    now_unix := DateTimeToUnix(Now, false);
    now_tick := GetTickCount64;

    for index := 0 to Length(queue_items) - 1 do
    begin
        if (queue_items[index].state in [nc_work_backoff, nc_work_conflict]) and
            (queue_items[index].retry_at_unix > now_unix) then
        begin
            remaining_ms := QWord(queue_items[index].retry_at_unix - now_unix) *
                QWord(1000);

            if remaining_ms > nc_sync_full_reconcile_interval_ms then
            begin
                remaining_ms := nc_sync_full_reconcile_interval_ms;
            end;

            failure_item := Tnc_sync_failure_item.Create;

            if queue_items[index].attempts > 0 then
            begin
                failure_item.attempts := queue_items[index].attempts;
            end
            else
            begin
                failure_item.attempts := 1;
            end;

            failure_item.signature := queue_items[index].signature;
            failure_item.remote_hash := queue_items[index].remote_hash;
            failure_item.retry_at := now_tick + remaining_ms;
            f_failures.put(queue_items[index].relative_path, failure_item);
        end;
    end;

    if FileExists(f_state_file) then
    begin
        f_last_state_save := GetTickCount64;
    end;
end;

procedure Tnc_sync_engine.flush_state(force : Boolean);
var
    now_tick : QWord;
begin
    f_work_queue.flush(f_queue_file, force);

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

    f_state_store.save_map(f_state_file, f_state, f_directory_state,
        f_remote_cursor);
    f_state_dirty := false;
    f_last_state_save := GetTickCount64;
end;

procedure Tnc_sync_engine.save_state;
begin
    f_state_dirty := true;
    flush_state(false);
end;

procedure Tnc_sync_engine.publish_shell_status(files : Tnc_string_map);
var
    failure_item : Tnc_sync_failure_item;
    failure_obj : TObject;
    file_item : Tnc_sync_file_item;
    has_queue_items : Boolean;
    index : Integer;
    now_tick : QWord;
    paths : Tnc_shell_status_paths;
    signature : string;
    state_item : Tnc_sync_state_item;
    state_obj : TObject;
begin
    if not Assigned(f_shell_status) then
    begin
        exit;
    end;

    SetLength(paths, files.count);
    now_tick := GetTickCount64;
    has_queue_items := f_work_queue.count > 0;

    for index := 0 to files.count - 1 do
    begin
        file_item := Tnc_sync_file_item(files.object_at(index));
        paths[index].file_path := file_item.file_path;
        paths[index].status := nc_shell_status_uploading;

        if f_active_transfers.contains(file_item.relative_path) then
        begin
            continue;
        end;

        if f_state.try_get_object(file_item.relative_path, state_obj) then
        begin
            state_item := Tnc_sync_state_item(state_obj);

            if (state_item.size = file_item.size) and
                (state_item.modified = file_item.modified) then
            begin
                paths[index].status := nc_shell_status_synced;
                continue;
            end;
        end;

        if has_queue_items and f_work_queue.should_skip_version(
            file_item.relative_path,
            file_signature(file_item.size, file_item.modified)) then
        begin
            paths[index].status := nc_shell_status_none;
            continue;
        end;

        if f_failures.try_get_object(file_item.relative_path, failure_obj) then
        begin
            failure_item := Tnc_sync_failure_item(failure_obj);
            signature := file_signature(file_item.size, file_item.modified);

            if (failure_item.signature = signature) and
                (now_tick < failure_item.retry_at) then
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
    ancestor : string;
    slash_pos : Integer;
    state_item : Tnc_sync_state_item;
    state_obj : TObject;
begin
    if f_state.try_get_object(relative_path, state_obj) then
    begin
        state_item := Tnc_sync_state_item(state_obj);
    end
    else
    begin
        state_item := Tnc_sync_state_item.Create;
        state_item.relative_path := relative_path;
        f_state.put(relative_path, state_item);
        remember_case_path(relative_path);
    end;

    state_item.size := size;
    state_item.modified := modified;
    state_item.content_hash := content_hash;
    clear_missing_local_file(relative_path);
    clear_missing_local_directory_and_ancestors(relative_path);
    f_work_queue.complete_path(relative_path);
    ancestor := relative_path;
    slash_pos := LastDelimiter('/', ancestor);

    while slash_pos > 0 do
    begin
        ancestor := Copy(ancestor, 1, slash_pos - 1);

        if not file_is_filtered(ancestor, true) then
        begin
            add_directory_state(ancestor);
        end;

        slash_pos := LastDelimiter('/', ancestor);
    end;
end;

procedure Tnc_sync_engine.register_failure(relative_path : string;
    signature : string; retry_delay_ms : QWord; remote_hash : string;
    work_kind : Tnc_work_item_kind; total_bytes : Int64;
    is_conflict : Boolean; error_message : string);
var
    base_delay_ms : QWord;
    failure_item : Tnc_sync_failure_item;
    failure_obj : TObject;
    shift : Integer;
begin
    base_delay_ms := retry_delay_ms;

    if f_failures.try_get_object(relative_path, failure_obj) then
    begin
        failure_item := Tnc_sync_failure_item(failure_obj);

        if (failure_item.signature = signature) and
            (failure_item.remote_hash = remote_hash) then
        begin
            Inc(failure_item.attempts);
        end
        else
        begin
            failure_item.attempts := 1;
        end;
    end
    else
    begin
        failure_item := Tnc_sync_failure_item.Create;
        failure_item.attempts := 1;
        f_failures.put(relative_path, failure_item);
    end;

    shift := failure_item.attempts - 1;

    if shift > 5 then
    begin
        shift := 5;
    end;

    retry_delay_ms := retry_delay_ms shl shift;

    if retry_delay_ms > nc_sync_full_reconcile_interval_ms then
    begin
        retry_delay_ms := nc_sync_full_reconcile_interval_ms;
    end;

    failure_item.signature := signature;
    failure_item.remote_hash := remote_hash;
    failure_item.retry_at := GetTickCount64 + retry_delay_ms;
    f_work_queue.mark_backoff(relative_path, work_kind, total_bytes,
        failure_item.attempts, retry_delay_ms,
        is_conflict or (base_delay_ms >= nc_sync_conflict_retry_delay_ms),
        error_message, signature, remote_hash);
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
    local_files : Tnc_string_map; local_directories : Tnc_string_map;
    var state_changed : Boolean);
var
    dir_scope : Integer;
    failure_signature : string;
    file_item : Tnc_sync_file_item;
    local_obj : TObject;
    parent_path : string;
    target_path : string;
begin
    if local_directories.contains(relative_path) then
    begin
        clear_missing_local_directory_and_ancestors(relative_path);
        state_changed := add_directory_state(relative_path) or
            state_changed;
        exit;
    end;

    local_files.try_get_object(relative_path, local_obj);
    target_path := local_file_path(relative_path);

    if (not Assigned(local_obj)) and DirectoryExists(target_path) and
        (not nc_path_is_link(target_path)) then
    begin
        f_verified_link_free_dirs.put(
            ExcludeTrailingPathDelimiter(target_path));
        local_directories.put(relative_path);
        clear_missing_local_directory_and_ancestors(relative_path);
        state_changed := add_directory_state(relative_path) or
            state_changed;
        exit;
    end;

    if f_directory_state.contains(relative_path) and
        (not Assigned(local_obj)) and (not nc_path_exists(target_path)) then
    begin
        dir_scope := local_directory_delete_scope_status(relative_path);

        if dir_scope = 0 then
        begin
            clear_missing_local_directory(relative_path);
            exit;
        end;

        if dir_scope = 2 then
        begin
            observe_missing_local_directory(relative_path);
            exit;
        end;
    end;

    if Assigned(local_obj) then
    begin
        file_item := Tnc_sync_file_item(local_obj);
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

    if Assigned(local_obj) or nc_path_exists(target_path) then
    begin
        add_event(nc_sync_conflict, relative_path,
            'A local file or unsupported entry blocks the remote directory.',
            409);
        register_failure(relative_path, failure_signature,
            nc_sync_conflict_retry_delay_ms, '', nc_work_download, 0, true,
            'A local file or unsupported entry blocks the remote directory.');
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
        f_verified_link_free_dirs.put(
            ExcludeTrailingPathDelimiter(target_path));
        local_directories.put(relative_path);
        state_changed := add_directory_state(relative_path) or
            state_changed;
        f_failures.remove(relative_path);
        add_event(nc_sync_directory_downloaded, relative_path, '', 201);
    except
        on err : Exception do
        begin
            add_event(nc_sync_error, relative_path, err.Message);
            register_failure(relative_path, failure_signature,
                f_retry_delay_ms, '', nc_work_download, 0, false,
                err.Message);
        end;
    end;
end;

procedure Tnc_sync_engine.process_directory(relative_path : string;
    remote_files : Tnc_string_map; remote_directories : Tnc_string_map;
    http_client : Tnc_http_client; var state_changed : Boolean);
var
    data : TJSONData;
    response : Tnc_http_result;
    response_content : RawByteString;
    response_path : string;
    target_path : string;
    url : string;
begin
    if remote_directories.contains(relative_path) then
    begin
        state_changed := add_directory_state(relative_path) or
            state_changed;
        exit;
    end;

    if f_directory_state.contains(relative_path) then
    begin
        exit;
    end;

    if remote_files.contains(relative_path) then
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

    if (not response.ok) and (response.status_code = 404) and
        (Pos('/', relative_path) > 0) then
    begin
        ensure_remote_parent_directories(relative_path, remote_directories,
            http_client, state_changed, true);
        response := http_client.post_json(url, '{}', 30000);
    end;

    if not response.ok then
    begin
        if response.status_code = 409 then
        begin
            add_event(nc_sync_conflict, relative_path,
                response.error_message, response.status_code);
            register_failure(relative_path, 'local-directory',
                nc_sync_conflict_retry_delay_ms, '', nc_work_upload, 0, true,
                response.error_message);
        end
        else
        begin
            add_event(nc_sync_error, relative_path,
                response.error_message, response.status_code,
                response.connection_failure);
            register_failure(relative_path, 'local-directory',
                f_retry_delay_ms, '', nc_work_upload, 0, false,
                response.error_message);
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

        remote_directories.put(relative_path);
        state_changed := add_directory_state(relative_path) or
            state_changed;
        f_failures.remove(relative_path);
        add_event(nc_sync_directory_uploaded, relative_path, '',
            response.status_code);
    except
        on err : Exception do
        begin
            add_event(nc_sync_error, relative_path, err.Message);
            register_failure(relative_path, 'local-directory',
                f_retry_delay_ms, '', nc_work_upload, 0, false, err.Message);
        end;
    end;
end;

function Tnc_sync_engine.preserve_local_conflict_copy(remote_object : TObject;
    local_object : TObject; const local_hash : string;
    local_files : Tnc_string_map; from_full_scan : Boolean;
    out retry_shortly : Boolean) : Boolean;
var
    attempt : Integer;
    conflict_file_item : Tnc_sync_file_item;
    conflict_local_path : string;
    conflict_rel_path : string;
    copy_modified : Int64;
    copy_size : Int64;
    cur_modified : Int64;
    cur_size : Int64;
    local_item : Tnc_sync_file_item;
    parent_path : string;
    remote_item : Tnc_sync_remote_item;
    target_path : string;
    utc_stamp : string;
begin
    result := false;
    retry_shortly := false;

    if (not Assigned(remote_object)) or (not Assigned(local_object)) then
    begin
        exit;
    end;

    remote_item := Tnc_sync_remote_item(remote_object);
    local_item := Tnc_sync_file_item(local_object);

    if from_full_scan then
    begin
        target_path := local_item.file_path;
    end
    else
    begin
        target_path := local_file_path(remote_item.relative_path);
    end;

    if (not FileExists(target_path)) or nc_path_is_link(target_path) then
    begin
        exit;
    end;

    if (not nc_file_free_of_writers(target_path)) or
        (not get_current_file_info(target_path, cur_size, cur_modified)) or
        (cur_size <> local_item.size) or
        (cur_modified <> local_item.modified) then
    begin
        retry_shortly := true;
        exit;
    end;

    utc_stamp := FormatDateTime('yyyymmdd-hhnnss',
        UnixToDateTime(DateTimeToUnix(Now, false)));
    conflict_rel_path := '';

    for attempt := 0 to 99 do
    begin
        if not nc_build_conflict_copy_path(remote_item.relative_path,
            utc_stamp, Copy(local_hash, 1, 8), attempt,
            conflict_rel_path) then
        begin
            exit;
        end;

        if file_is_filtered(conflict_rel_path, false) then
        begin
            exit;
        end;

        conflict_local_path := local_file_path(conflict_rel_path);

        if not nc_path_exists(conflict_local_path) then
        begin
            break;
        end;

        conflict_rel_path := '';
    end;

    if conflict_rel_path = '' then
    begin
        exit;
    end;

    parent_path := ExtractFileDir(conflict_local_path);
    nc_assert_path_has_no_links(parent_path);
    nc_ensure_directory(parent_path);
    nc_assert_path_has_no_links(parent_path);
    nc_assert_path_has_no_links(target_path);
    nc_assert_path_has_no_links(conflict_local_path);
    nc_atomic_move_file(target_path, conflict_local_path);

    forget_baseline_file(remote_item.relative_path);
    f_local_dirty.remove(remote_item.relative_path);
    set_shell_status(target_path, nc_shell_status_uploading);
    save_state;

    if Assigned(local_files) and from_full_scan then
    begin
        local_files.remove(remote_item.relative_path);
    end;

    if get_current_file_info(conflict_local_path, copy_size, copy_modified) then
    begin
        remember_case_path(conflict_rel_path);

        if remote_path_is_writable(conflict_rel_path) then
        begin
            set_shell_status(conflict_local_path, nc_shell_status_uploading);
            f_local_dirty.put(conflict_rel_path);

            if Assigned(local_files) and from_full_scan and
                (not local_files.contains(conflict_rel_path)) then
            begin
                conflict_file_item := Tnc_sync_file_item.Create;
                conflict_file_item.file_path := conflict_local_path;
                conflict_file_item.relative_path := conflict_rel_path;
                conflict_file_item.size := copy_size;
                conflict_file_item.modified := copy_modified;
                local_files.put(conflict_rel_path, conflict_file_item);
            end;
        end
        else
        begin
            set_shell_status(conflict_local_path, nc_shell_status_none);
            f_work_queue.mark_ignored(conflict_rel_path, nc_work_upload,
                copy_size,
                'Local conflict copy preserved in read-only folder.',
                file_signature(copy_size, copy_modified));
        end;
    end;

    add_event(nc_sync_conflict_copy, remote_item.relative_path,
        conflict_rel_path, 200);
    enqueue_download(remote_item, nil);
    result := true;
end;

procedure Tnc_sync_engine.process_remote_file(remote_object : TObject;
    local_files : Tnc_string_map; from_full_scan : Boolean);
var
    baseline : Tnc_baseline_file_state;
    decision : Tnc_sync_decision;
    failure_signature : string;
    live_modified : Int64;
    live_size : Int64;
    local_hash : string;
    local_item : Tnc_sync_file_item;
    local_obj : TObject;
    local_state : Tnc_local_file_state;
    options : Tnc_sync_decision_options;
    remote_item : Tnc_sync_remote_item;
    remote_state : Tnc_remote_file_state;
    retry_shortly : Boolean;
    scope_status : Integer;
    state_item : Tnc_sync_state_item;
    state_obj : TObject;
    target_path : string;
begin
    remote_item := Tnc_sync_remote_item(remote_object);

    if f_active_transfers.contains(remote_item.relative_path) then
    begin
        exit;
    end;

    local_item := nil;

    if local_files.try_get_object(remote_item.relative_path, local_obj) then
    begin
        local_item := Tnc_sync_file_item(local_obj);

        if from_full_scan then
        begin
            target_path := local_item.file_path;
        end
        else
        begin
            target_path := local_file_path(remote_item.relative_path);
        end;

        failure_signature := file_signature(local_item.size,
            local_item.modified);
        local_state := nc_make_local_file(local_item.size,
            local_item.modified);
    end
    else
    begin
        target_path := local_file_path(remote_item.relative_path);

        if get_current_file_info(target_path, live_size, live_modified) then
        begin
            local_item := Tnc_sync_file_item.Create;
            local_item.file_path := target_path;
            local_item.relative_path := remote_item.relative_path;
            local_item.size := live_size;
            local_item.modified := live_modified;
            local_files.put(remote_item.relative_path, local_item);
            failure_signature := file_signature(live_size, live_modified);
            local_state := nc_make_local_file(live_size, live_modified);
        end
        else
        begin
            failure_signature := 'remote:' + remote_item.content_hash;

            if nc_path_exists(target_path) then
            begin
                local_state := nc_make_local_other;
            end
            else
            begin
                local_state := nc_make_local_missing;
            end;
        end;
    end;

    if local_state.kind <> nc_local_entry_missing then
    begin
        clear_missing_local_file(remote_item.relative_path);
    end;

    if failure_is_waiting(remote_item.relative_path,
        failure_signature, remote_item.content_hash) then
    begin
        exit;
    end;

    if f_state.try_get_object(remote_item.relative_path, state_obj) then
    begin
        state_item := Tnc_sync_state_item(state_obj);
        baseline := nc_make_baseline_file(state_item.size, state_item.modified,
            state_item.content_hash);
    end
    else
    begin
        baseline := nc_make_baseline_missing;
    end;

    if baseline.present and (local_state.kind = nc_local_entry_missing) then
    begin
        scope_status := local_delete_scope_status(remote_item.relative_path);

        if scope_status = 0 then
        begin
            clear_missing_local_file(remote_item.relative_path);
            exit;
        end;

        if scope_status = 2 then
        begin
            observe_missing_local_file(remote_item.relative_path,
                remote_item.content_hash);
            exit;
        end;
    end;

    remote_state := nc_make_remote_file(remote_item.size,
        remote_item.content_hash, true);
    options := nc_make_sync_options(false, false);
    decision := nc_decide_file_sync(baseline, local_state, remote_state,
        options);

    if decision.action = nc_sync_action_need_local_hash then
    begin
        nc_assert_path_has_no_links(local_item.file_path);
        local_hash := cached_local_hash(remote_item.relative_path,
            local_item.file_path, local_item.size, local_item.modified);
        local_state := nc_make_local_hashed_file(local_item.size,
            local_item.modified, local_hash);
        decision := nc_decide_file_sync(baseline, local_state, remote_state,
            options);
    end;

    case decision.action of
        nc_sync_action_none:
        begin
            exit;
        end;

        nc_sync_action_adopt_synced:
        begin
            set_state(remote_item.relative_path, local_item.size,
                local_item.modified, local_state.content_hash);
            save_state;
            set_shell_status(local_item.file_path, nc_shell_status_synced);

            if decision.clear_pending then
            begin
                f_pending.remove(remote_item.relative_path);
            end;
        end;

        nc_sync_action_conflict:
        begin
            if decision.conflict_reason in
                [nc_conflict_both_added_different,
                nc_conflict_both_changed_different] then
            begin
                if preserve_local_conflict_copy(remote_item, local_item,
                    local_state.content_hash, local_files, from_full_scan,
                    retry_shortly) then
                begin
                    exit;
                end;

                if retry_shortly then
                begin
                    register_failure(remote_item.relative_path,
                        failure_signature, f_retry_delay_ms,
                        remote_item.content_hash, nc_work_download,
                        remote_item.size, false,
                        'Waiting for local file writes to settle before saving conflict copy.');
                    f_deferred_remote_changes.put(remote_item.relative_path);
                    exit;
                end;
            end;

            if Assigned(local_item) then
            begin
                set_shell_status(local_item.file_path, nc_shell_status_error);
            end;

            add_event(nc_sync_conflict, remote_item.relative_path,
                nc_sync_conflict_message(decision.conflict_reason, false), 409);
            register_failure(remote_item.relative_path,
                failure_signature, nc_sync_conflict_retry_delay_ms,
                remote_item.content_hash, nc_work_download, remote_item.size,
                true,
                nc_sync_conflict_message(decision.conflict_reason, false));
        end;

        nc_sync_action_download:
        begin
            enqueue_download(remote_item, local_item);
        end;
    end;
end;

procedure Tnc_sync_engine.process_remote_deletions(
    remote_files : Tnc_string_map; local_files : Tnc_string_map;
    read_roots : TStrings; sync_scope_known : Boolean;
    http_client : Tnc_http_client; var state_changed : Boolean);
var
    baseline : Tnc_baseline_file_state;
    content_hash : string;
    current_modified : Int64;
    current_size : Int64;
    data : TJSONData;
    decision : Tnc_sync_decision;
    local_state : Tnc_local_file_state;
    options : Tnc_sync_decision_options;
    relative_path : string;
    remote_item : Tnc_sync_remote_item;
    remote_state : Tnc_remote_file_state;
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

    options := nc_make_sync_options(false, false);

    for state_index := f_state.count - 1 downto 0 do
    begin
        if Terminated then
        begin
            exit;
        end;

        if (state_index and $3ff) = 0 then
        begin
            touch_shell_status;
        end;

        state_item := Tnc_sync_state_item(f_state.object_at(state_index));
        relative_path := state_item.relative_path;

        if not nc_should_confirm_remote_deletion(sync_scope_known,
            file_is_filtered(relative_path, false),
            remote_files.contains(relative_path),
            remote_path_is_readable(relative_path, read_roots)) then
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

                remote_files.put(relative_path, remote_item);
                remote_item := nil;
                f_failures.remove(relative_path);
            except
                on err : Exception do
                begin
                    set_shell_status(target_path, nc_shell_status_error);
                    add_event(nc_sync_error, relative_path,
                        err.Message);
                    register_failure(relative_path, signature,
                        f_retry_delay_ms, '', nc_work_delete,
                        state_item.size, false, err.Message);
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
                f_retry_delay_ms, '', nc_work_delete, state_item.size,
                false, response.error_message);
            continue;
        end;

        try
            baseline := nc_make_baseline_file(state_item.size,
                state_item.modified, state_item.content_hash);
            remote_state := nc_make_remote_missing(true);

            if get_current_file_info(target_path, current_size,
                current_modified) then
            begin
                local_state := nc_make_local_file(current_size,
                    current_modified);
            end
            else if nc_path_exists(target_path) then
            begin
                local_state := nc_make_local_other;
            end
            else
            begin
                local_state := nc_make_local_missing;
            end;

            decision := nc_decide_file_sync(baseline, local_state,
                remote_state, options);

            if decision.action = nc_sync_action_need_local_hash then
            begin
                signature := file_signature(current_size, current_modified);
                nc_assert_path_has_no_links(target_path);
                content_hash := nc_sha256_file(target_path,
                    @transfer_cancelled);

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
                        nc_sync_conflict_retry_delay_ms, '', nc_work_delete,
                        state_item.size, true,
                        'The local file changed while its remote deletion was being confirmed.');
                    continue;
                end;

                local_state := nc_make_local_hashed_file(current_size,
                    current_modified, content_hash);
                decision := nc_decide_file_sync(baseline, local_state,
                    remote_state, options);
            end;

            case decision.action of
                nc_sync_action_conflict:
                begin
                    set_shell_status(target_path, nc_shell_status_error);
                    add_event(nc_sync_conflict, relative_path,
                        nc_sync_conflict_message(decision.conflict_reason,
                        false), 409);
                    register_failure(relative_path, signature,
                        nc_sync_conflict_retry_delay_ms, '', nc_work_delete,
                        state_item.size, true,
                        nc_sync_conflict_message(decision.conflict_reason,
                        false));
                    continue;
                end;

                nc_sync_action_forget_state:
                begin
                    if Assigned(local_files) then
                    begin
                        local_files.remove(relative_path);
                    end;

                    clear_missing_local_file(relative_path);
                    f_work_queue.complete_path(relative_path);
                    f_state.delete_at(state_index);
                    forget_case_path(relative_path);
                    f_pending.remove(relative_path);
                    f_failures.remove(relative_path);
                    state_changed := true;
                    continue;
                end;

                nc_sync_action_delete_local:
                begin
                    if not stage_deleted_file_for_remote_move(relative_path,
                        target_path, state_item.content_hash) then
                    begin
                        if not SysUtils.DeleteFile(target_path) then
                        begin
                            raise Exception.Create(
                                'Unable to delete the local file after remote deletion.');
                        end;
                    end;

                    if Assigned(local_files) then
                    begin
                        local_files.remove(relative_path);
                    end;

                    clear_missing_local_file(relative_path);
                    f_work_queue.complete_path(relative_path);
                    f_state.delete_at(state_index);
                    forget_case_path(relative_path);
                    f_pending.remove(relative_path);
                    f_failures.remove(relative_path);
                    state_changed := true;
                    set_shell_status(target_path, nc_shell_status_none);
                    add_event(nc_sync_deleted, relative_path, '', 200);
                end;
            end;
        except
            on err : Exception do
            begin
                set_shell_status(target_path, nc_shell_status_error);
                add_event(nc_sync_error, relative_path,
                    err.Message);
                register_failure(relative_path, signature,
                    f_retry_delay_ms, '', nc_work_delete, state_item.size,
                    false, err.Message);
            end;
        end;
    end;
end;

procedure Tnc_sync_engine.process_file(file_item : TObject;
    http_client : Tnc_http_client; remote_directories : Tnc_string_map);
var
    baseline : Tnc_baseline_file_state;
    decision : Tnc_sync_decision;
    failure_index : Integer;
    failure_item : Tnc_sync_failure_item;
    item : Tnc_sync_file_item;
    local_state : Tnc_local_file_state;
    move_state_changed : Boolean;
    pending_index : Integer;
    pending_item : Tnc_sync_pending_item;
    signature : string;
    stability_ms : Cardinal;
    state_item : Tnc_sync_state_item;
    state_obj : TObject;
begin
    item := Tnc_sync_file_item(file_item);
    clear_missing_local_file(item.relative_path);
    clear_missing_local_directory_and_ancestors(item.relative_path);
    signature := file_signature(item.size, item.modified);

    if f_state.try_get_object(item.relative_path, state_obj) then
    begin
        state_item := Tnc_sync_state_item(state_obj);
        baseline := nc_make_baseline_file(state_item.size, state_item.modified,
            state_item.content_hash);
    end
    else
    begin
        baseline := nc_make_baseline_missing;
    end;

    local_state := nc_make_local_file(item.size, item.modified);
    decision := nc_decide_file_sync(baseline, local_state,
        nc_make_remote_unknown, nc_make_sync_options(false, false));

    if decision.action <> nc_sync_action_upload then
    begin
        exit;
    end;

    if f_work_queue.should_skip_version(item.relative_path, signature) then
    begin
        f_pending.remove(item.relative_path);
        f_local_dirty.remove(item.relative_path);
        exit;
    end;

    failure_index := f_failures.index_of(item.relative_path);

    if (failure_index >= 0) then
    begin
        failure_item := Tnc_sync_failure_item(
            f_failures.object_at(failure_index));

        if failure_item.signature = signature then
        begin
            if GetTickCount64 < failure_item.retry_at then
            begin
                exit;
            end;
        end
        else
        begin
            f_failures.delete_at(failure_index);
        end;
    end;

    pending_index := f_pending.index_of(item.relative_path);

    { Pending files are rechecked on every loop pass, including files a full
      scan found, so they do not wait for the next scan. }
    f_local_dirty.put(item.relative_path);

    if (pending_index < 0) then
    begin
        pending_item := Tnc_sync_pending_item.Create;
        pending_item.signature := signature;
        pending_item.changed_at := GetTickCount64;
        f_pending.put(item.relative_path, pending_item);
        exit;
    end;

    pending_item := Tnc_sync_pending_item(f_pending.object_at(pending_index));

    if (pending_item.signature <> signature) then
    begin
        pending_item.signature := signature;
        pending_item.changed_at := GetTickCount64;
        exit;
    end;

    stability_ms := nc_sync_stable_file_ms;

    if (not baseline.present) and f_can_move_file and
        (f_missing_files.count > 0) and
        (f_missing_file_ms < stability_ms) then
    begin
        stability_ms := f_missing_file_ms div 2;

        if stability_ms < 100 then
        begin
            stability_ms := 100;
        end;
    end;

    if (pending_item.changed_at <> 0) and
        (GetTickCount64 - pending_item.changed_at < stability_ms) then
    begin
        exit;
    end;

    { A program that still holds the file open for writing may not have
      updated its size or time yet; check again after another interval. }
    if not nc_file_free_of_writers(item.file_path) then
    begin
        pending_item.changed_at := GetTickCount64;
        exit;
    end;

    f_pending.delete_at(pending_index);

    if (not baseline.present) and Assigned(http_client) and f_can_move_file and
        (f_missing_files.count > 0) then
    begin
        move_state_changed := false;

        if try_pair_local_move_from_missing(item, http_client,
            remote_directories, move_state_changed) then
        begin
            if move_state_changed then
            begin
                save_state;
            end;

            exit;
        end;
    end;

    enqueue_upload(item, decision.expected_remote_hash);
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
            f_last_renamed_from := '';
            request_scan;
            continue;
        end;

        if (change.relative_path = '.lazync-client') or
            (Copy(change.relative_path, 1,
            Length('.lazync-client/')) = '.lazync-client/') then
        begin
            f_last_renamed_from := '';
            continue;
        end;

        status := nc_check_relative_path(change.relative_path,
            normalized_path, message);

        if status = nc_path_ok then
        begin
            normalized_path := canonical_path(normalized_path);
        end
        else if nc_path_exists(nc_join_path(f_folder_path, StringReplace(
            change.relative_path, '/', DirectorySeparator,
            [rfReplaceAll]))) then
        begin
            report_skipped_path(change.relative_path, message);
        end;

        if status = nc_path_ok then
        begin
            if change.action = nc_directory_change_renamed_from then
            begin
                f_last_renamed_from := normalized_path;
            end
            else if change.action = nc_directory_change_renamed_to then
            begin
                if (f_last_renamed_from <> '') and
                    (f_last_renamed_from <> normalized_path) and
                    (nc_path_case_key(f_last_renamed_from) <>
                    nc_path_case_key(normalized_path)) then
                begin
                    if f_rename_hints.count >= 50000 then
                    begin
                        f_rename_hints.clear;
                    end;

                    f_rename_hints.put(normalized_path, nil,
                        f_last_renamed_from);
                end;

                f_last_renamed_from := '';
            end
            else
            begin
                f_last_renamed_from := '';
            end;

            f_local_dirty.put(normalized_path);
        end
        else
        begin
            f_last_renamed_from := '';
        end;
    end;
end;

procedure Tnc_sync_engine.ensure_server_capabilities(
    http_client : Tnc_http_client);
var
    cap_array : TJSONArray;
    cap_data : TJSONData;
    cap_name : string;
    data : TJSONData;
    has_conditional_delete : Boolean;
    has_conditional_move : Boolean;
    has_empty_dir_delete : Boolean;
    cap_tombstones : Boolean;
    has_trash_restore : Boolean;
    index : Integer;
    response : Tnc_http_result;
    response_content : RawByteString;
begin
    response := http_client.get_text(f_server_url + '/api/v1/session', 30000);

    if not response.ok then
    begin
        raise Tnc_sync_http_error.create(response);
    end;

    has_conditional_delete := false;
    has_conditional_move := false;
    has_empty_dir_delete := false;
    cap_tombstones := false;
    has_trash_restore := false;
    response_content := response.body;
    SetCodePage(response_content, CP_UTF8, false);
    data := GetJSON(UTF8String(response_content));
    try
        if (not (data is TJSONObject)) or
            (not TJSONObject(data).Get('ok', false)) then
        begin
            raise Exception.Create(
                'Server returned an invalid session capability response.');
        end;

        cap_data := TJSONObject(data).Find('capabilities');

        if cap_data is TJSONArray then
        begin
            cap_array := TJSONArray(cap_data);

            for index := 0 to cap_array.Count - 1 do
            begin
                if cap_array[index].JSONType = jtString then
                begin
                    cap_name := cap_array.Strings[index];

                    if cap_name = 'conditional_file_delete' then
                    begin
                        has_conditional_delete := true;
                    end
                    else if cap_name = 'conditional_file_move' then
                    begin
                        has_conditional_move := true;
                    end
                    else if cap_name = 'empty_directory_delete' then
                    begin
                        has_empty_dir_delete := true;
                    end
                    else if cap_name = 'trash_restore' then
                    begin
                        has_trash_restore := true;
                    end
                    else if cap_name = 'tombstones' then
                    begin
                        cap_tombstones := true;
                    end;
                end;
            end;
        end;
    finally
        data.Free;
    end;

    f_can_propagate_file_delete := has_conditional_delete and
        has_trash_restore;
    f_can_move_file := f_can_propagate_file_delete and has_conditional_move;
    f_can_delete_empty_directory := f_can_propagate_file_delete and
        has_empty_dir_delete;
    f_has_tombstones := cap_tombstones;
    f_capabilities_checked := true;
end;

function Tnc_sync_engine.remote_path_is_writable(
    const relative_path : string) : Boolean;
begin
    result := (not f_write_roots_known) or
        remote_path_is_readable(relative_path, f_write_roots);
end;

function Tnc_sync_engine.resolve_rename_hint(
    const target_relative_path : string) : string;
var
    old_prefix : string;
    prefix : string;
    slash_pos : Integer;
begin
    result := '';

    if (target_relative_path = '') or (f_rename_hints.count = 0) then
    begin
        exit;
    end;

    if f_rename_hints.try_get_value(target_relative_path, result) then
    begin
        exit;
    end;

    prefix := target_relative_path;
    slash_pos := LastDelimiter('/', prefix);

    while slash_pos > 0 do
    begin
        prefix := Copy(prefix, 1, slash_pos - 1);

        if f_rename_hints.try_get_value(prefix, old_prefix) and
            (old_prefix <> '') then
        begin
            result := old_prefix + Copy(target_relative_path,
                Length(prefix) + 1, MaxInt);
            exit;
        end;

        slash_pos := LastDelimiter('/', prefix);
    end;
end;

function Tnc_sync_engine.download_partial_path(const relative_path : string;
    const content_hash : string) : string;
begin
    result := nc_join_path(nc_join_path(nc_join_path(f_folder_path,
        '.lazync-client'), 'downloads'),
        Copy(nc_sha256_string(relative_path), 1, 32) + '-' +
        LowerCase(content_hash) + '.part');
end;

function Tnc_sync_engine.stage_deleted_file_for_remote_move(
    const source_relative_path : string; const local_source_path : string;
    const content_hash : string) : Boolean;
var
    downloads_dir : string;
    index : Integer;
    part_path : string;
    staged_any : Boolean;
    target_list : TStringList;
    target_obj : TObject;
    target_rel : string;
    temp_copy : string;
begin
    result := false;

    if not f_remote_move_targets.try_get_object(source_relative_path,
        target_obj) then
    begin
        exit;
    end;

    target_list := TStringList(target_obj);

    if (not Assigned(target_list)) or (target_list.Count = 0) or
        (not FileExists(local_source_path)) then
    begin
        f_remote_move_targets.remove(source_relative_path);
        exit;
    end;

    downloads_dir := nc_join_path(nc_join_path(f_folder_path,
        '.lazync-client'), 'downloads');
    staged_any := false;
    try
        nc_assert_path_has_no_links(downloads_dir);
        nc_ensure_directory(downloads_dir);
        nc_assert_path_has_no_links(downloads_dir);

        for index := 0 to target_list.Count - 1 do
        begin
            target_rel := target_list[index];
            part_path := download_partial_path(target_rel, content_hash);

            if FileExists(part_path) then
            begin
                continue;
            end;

            if index = target_list.Count - 1 then
            begin
                nc_atomic_move_file(local_source_path, part_path);
                result := true;
                staged_any := true;
            end
            else
            begin
                temp_copy := nc_join_path(downloads_dir,
                    nc_make_unique_id + '.stage');
                try
                    nc_copy_file_checked(local_source_path, temp_copy);
                    nc_atomic_move_file(temp_copy, part_path);
                    staged_any := true;
                except
                    if nc_path_exists(temp_copy) then
                    begin
                        SysUtils.DeleteFile(temp_copy);
                    end;
                end;
            end;
        end;

        if staged_any and (not result) and FileExists(local_source_path) then
        begin
            result := SysUtils.DeleteFile(local_source_path);
        end;
    except
        result := false;
    end;

    f_remote_move_targets.remove(source_relative_path);
end;

procedure Tnc_sync_engine.prepare_remote_move_targets_for_changes(
    changes : TObject);
var
    action : string;
    arr : TJSONArray;
    change_obj : TJSONObject;
    delete_by_hash : Tnc_string_map;
    entry_type : string;
    ev_hash : string;
    ev_size : Int64;
    ev_src : string;
    index : Integer;
    later_index : Integer;
    later_msg : string;
    later_path : string;
    msg : string;
    norm_path : string;
    norm_src : string;
    src_rel : string;
    state_item : Tnc_sync_state_item;
    state_obj : TObject;
    superseded : Boolean;
    target_list : TStringList;
    target_obj : TObject;
begin
    f_remote_move_targets.clear;

    if not (changes is TJSONArray) then
    begin
        exit;
    end;

    arr := TJSONArray(changes);
    delete_by_hash := Tnc_string_map.create(false);
    try
        for index := 0 to arr.Count - 1 do
        begin
            if not (arr[index] is TJSONObject) then
            begin
                continue;
            end;

            change_obj := TJSONObject(arr[index]);

            if (change_obj.Get('entry_type', '') = 'file') and
                (change_obj.Get('action', '') = 'delete') and
                (nc_check_relative_path(change_obj.Get('path', ''),
                norm_path, msg) = nc_path_ok) and
                f_state.try_get_object(norm_path, state_obj) then
            begin
                state_item := Tnc_sync_state_item(state_obj);
                delete_by_hash.put(state_item.content_hash, nil, norm_path);
            end;
        end;

        for index := 0 to arr.Count - 1 do
        begin
            if not (arr[index] is TJSONObject) then
            begin
                continue;
            end;

            change_obj := TJSONObject(arr[index]);
            entry_type := change_obj.Get('entry_type', '');
            action := change_obj.Get('action', '');

            if (entry_type <> 'file') or (action <> 'upsert') then
            begin
                continue;
            end;

            if (nc_check_relative_path(change_obj.Get('path', ''),
                norm_path, msg) <> nc_path_ok) or
                file_is_filtered(norm_path, false) or
                f_active_transfers.contains(norm_path) then
            begin
                continue;
            end;

            ev_size := change_obj.Get('size', Int64(-1));
            ev_hash := LowerCase(change_obj.Get('sha256', ''));

            if (ev_size < 0) or (not nc_is_sha256_hex(ev_hash)) then
            begin
                continue;
            end;

            if f_state.try_get_object(norm_path, state_obj) and
                (Tnc_sync_state_item(state_obj).content_hash = ev_hash) then
            begin
                continue;
            end;

            superseded := false;

            for later_index := index + 1 to arr.Count - 1 do
            begin
                if (arr[later_index] is TJSONObject) and
                    (nc_check_relative_path(
                    TJSONObject(arr[later_index]).Get('path', ''),
                    later_path, later_msg) = nc_path_ok) and
                    (later_path = norm_path) then
                begin
                    superseded := true;
                    break;
                end;
            end;

            if superseded then
            begin
                continue;
            end;

            src_rel := '';
            ev_src := change_obj.Get('source_path', '');

            if (ev_src <> '') and
                (nc_check_relative_path(ev_src, norm_src, msg) = nc_path_ok) and
                f_state.try_get_object(norm_src, state_obj) then
            begin
                state_item := Tnc_sync_state_item(state_obj);

                if (state_item.size = ev_size) and
                    (state_item.content_hash = ev_hash) then
                begin
                    src_rel := norm_src;
                end;
            end;

            if src_rel = '' then
            begin
                delete_by_hash.try_get_value(ev_hash, src_rel);
            end;

            if (src_rel <> '') and (src_rel <> norm_path) then
            begin
                if f_remote_move_targets.try_get_object(src_rel, target_obj) then
                begin
                    target_list := TStringList(target_obj);
                end
                else
                begin
                    target_list := TStringList.Create;
                    target_list.CaseSensitive := true;
                    f_remote_move_targets.put(src_rel, target_list);
                end;

                if target_list.IndexOf(norm_path) < 0 then
                begin
                    target_list.Add(norm_path);
                end;
            end;
        end;
    finally
        delete_by_hash.Free;
    end;
end;

procedure Tnc_sync_engine.prepare_remote_move_targets_for_scan(
    remote_files : Tnc_string_map; local_files : Tnc_string_map;
    read_roots : TStrings; sync_scope_known : Boolean);
var
    deleted_by_hash : Tnc_string_map;
    index : Integer;
    rel_path : string;
    remote_item : Tnc_sync_remote_item;
    src_rel : string;
    state_item : Tnc_sync_state_item;
    state_obj : TObject;
    target_list : TStringList;
    target_obj : TObject;
begin
    f_remote_move_targets.clear;

    if not sync_scope_known then
    begin
        exit;
    end;

    deleted_by_hash := Tnc_string_map.create(false);
    try
        for index := 0 to f_state.count - 1 do
        begin
            state_item := Tnc_sync_state_item(f_state.object_at(index));
            rel_path := state_item.relative_path;

            if nc_should_confirm_remote_deletion(sync_scope_known,
                file_is_filtered(rel_path, false),
                remote_files.contains(rel_path),
                remote_path_is_readable(rel_path, read_roots)) and
                local_files.contains(rel_path) then
            begin
                deleted_by_hash.put(state_item.content_hash, nil, rel_path);
            end;
        end;

        if deleted_by_hash.count = 0 then
        begin
            exit;
        end;

        for index := 0 to remote_files.count - 1 do
        begin
            remote_item := Tnc_sync_remote_item(remote_files.object_at(index));
            rel_path := remote_item.relative_path;

            if f_active_transfers.contains(rel_path) or
                local_files.contains(rel_path) then
            begin
                continue;
            end;

            if f_state.try_get_object(rel_path, state_obj) and
                (Tnc_sync_state_item(state_obj).content_hash =
                remote_item.content_hash) then
            begin
                continue;
            end;

            if deleted_by_hash.try_get_value(remote_item.content_hash,
                src_rel) and (src_rel <> '') and (src_rel <> rel_path) then
            begin
                if f_remote_move_targets.try_get_object(src_rel, target_obj) then
                begin
                    target_list := TStringList(target_obj);
                end
                else
                begin
                    target_list := TStringList.Create;
                    target_list.CaseSensitive := true;
                    f_remote_move_targets.put(src_rel, target_list);
                end;

                if target_list.IndexOf(rel_path) < 0 then
                begin
                    target_list.Add(rel_path);
                end;
            end;
        end;
    finally
        deleted_by_hash.Free;
    end;
end;

procedure Tnc_sync_engine.ensure_remote_parent_directories(
    const relative_path : string; remote_directories : Tnc_string_map;
    http_client : Tnc_http_client; var state_changed : Boolean;
    force_check : Boolean);
var
    ancestor : string;
    index : Integer;
    response : Tnc_http_result;
begin
    for index := 1 to Length(relative_path) do
    begin
        if (relative_path[index] <> '/') or (index <= 1) then
        begin
            continue;
        end;

        ancestor := Copy(relative_path, 1, index - 1);

        if ((not force_check) and f_directory_state.contains(ancestor)) or
            (Assigned(remote_directories) and
            remote_directories.contains(ancestor)) then
        begin
            state_changed := add_directory_state(ancestor) or state_changed;
            continue;
        end;

        response := http_client.post_json(f_server_url +
            '/api/v1/directories/create?path=' + EncodeURLElement(ancestor),
            '{}', 30000);

        if (not response.ok) and (response.status_code = 404) and
            (not force_check) and (Pos('/', ancestor) > 0) then
        begin
            ensure_remote_parent_directories(ancestor, remote_directories,
                http_client, state_changed, true);
            response := http_client.post_json(f_server_url +
                '/api/v1/directories/create?path=' + EncodeURLElement(ancestor),
                '{}', 30000);
        end;

        if not response.ok then
        begin
            if (response.status_code = 401) or response.connection_failure then
            begin
                raise Tnc_sync_http_error.create(response);
            end;

            exit;
        end;

        if Assigned(remote_directories) then
        begin
            remote_directories.put(ancestor);
        end;

        state_changed := add_directory_state(ancestor) or state_changed;
        f_failures.remove(ancestor);

        if response.status_code = 201 then
        begin
            add_event(nc_sync_directory_uploaded, ancestor, '', 201);
        end;
    end;
end;

function Tnc_sync_engine.execute_remote_file_move(
    const source_relative_path : string; target_item : TObject;
    const verified_hash : string; http_client : Tnc_http_client;
    remote_files : Tnc_string_map; remote_directories : Tnc_string_map;
    var state_changed : Boolean) : Boolean;
var
    body : RawByteString;
    current_modified : Int64;
    current_size : Int64;
    data : TJSONData;
    item : Tnc_sync_file_item;
    moved_remote : Tnc_sync_remote_item;
    response : Tnc_http_result;
    response_content : RawByteString;
    response_hash : string;
begin
    result := false;
    item := Tnc_sync_file_item(target_item);

    if Terminated or (source_relative_path = '') or
        (source_relative_path = item.relative_path) or
        (local_delete_scope_status(source_relative_path) <> 2) or
        (not remote_path_is_writable(item.relative_path)) or
        file_is_filtered(item.relative_path, false) or
        nc_path_exists(local_file_path(source_relative_path)) then
    begin
        exit;
    end;

    ensure_remote_parent_directories(item.relative_path, remote_directories,
        http_client, state_changed);
    body := RawByteString('source_path=' +
        EncodeURLElement(source_relative_path) + '&target_path=' +
        EncodeURLElement(item.relative_path));
    response := http_client.post_form(f_server_url + '/api/v1/files/move',
        body, verified_hash, 30000);

    if not response.ok then
    begin
        if (response.status_code = 401) or response.connection_failure then
        begin
            raise Tnc_sync_http_error.create(response);
        end;

        exit;
    end;

    data := nil;
    try
        response_content := response.body;
        SetCodePage(response_content, CP_UTF8, false);
        data := GetJSON(UTF8String(response_content));

        if (not (data is TJSONObject)) or
            (not TJSONObject(data).Get('ok', false)) then
        begin
            raise Exception.Create(
                'Server returned an invalid file move response.');
        end;

        response_hash := LowerCase(TJSONObject(data).Get('sha256', ''));

        if response_hash <> LowerCase(verified_hash) then
        begin
            raise Exception.Create(
                'Server returned an unexpected hash after moving file.');
        end;
    finally
        data.Free;
    end;

    forget_baseline_file(source_relative_path);
    set_shell_status(local_file_path(source_relative_path),
        nc_shell_status_none);
    f_rename_hints.remove(item.relative_path);

    if get_current_file_info(item.file_path, current_size, current_modified) and
        (current_size = item.size) and
        (current_modified = item.modified) then
    begin
        set_state(item.relative_path, current_size, current_modified,
            verified_hash);
        set_shell_status(item.file_path, nc_shell_status_synced);
        f_pending.remove(item.relative_path);
        f_failures.remove(item.relative_path);
        f_local_dirty.remove(item.relative_path);
    end
    else
    begin
        set_state(item.relative_path, item.size, item.modified,
            verified_hash);
        set_shell_status(item.file_path, nc_shell_status_uploading);
        f_local_dirty.put(item.relative_path);
    end;

    if Assigned(remote_files) then
    begin
        remote_files.remove(source_relative_path);
        moved_remote := Tnc_sync_remote_item.Create;
        moved_remote.relative_path := item.relative_path;
        moved_remote.size := item.size;
        moved_remote.content_hash := verified_hash;
        remote_files.put(item.relative_path, moved_remote);
    end;

    state_changed := true;
    add_event(nc_sync_uploaded, item.relative_path,
        'Moved from ' + source_relative_path, 200);
    result := true;
end;

function nc_extract_rel_basename(const relative_path : string) : string;
var
    slash_pos : Integer;
begin
    slash_pos := LastDelimiter('/', relative_path);

    if slash_pos > 0 then
    begin
        result := Copy(relative_path, slash_pos + 1, MaxInt);
    end
    else
    begin
        result := relative_path;
    end;
end;

procedure Tnc_sync_engine.pair_local_moves_in_scan(local_files : Tnc_string_map;
    remote_files : Tnc_string_map; remote_directories : Tnc_string_map;
    http_client : Tnc_http_client; var state_changed : Boolean);
var
    best_index : Integer;
    best_rank : Integer;
    bucket : TStringList;
    bucket_obj : TObject;
    cand_index : Integer;
    cand_path : string;
    cand_rank : Integer;
    cand_state : Tnc_sync_state_item;
    dst_basename : string;
    dst_hash : string;
    dst_item : Tnc_sync_file_item;
    hint_src : string;
    index : Integer;
    remote_obj : TObject;
    size_buckets : Tnc_string_map;
    size_key : string;
    state_item : Tnc_sync_state_item;
    state_obj : TObject;
begin
    if (not f_can_move_file) or (f_state.count = 0) or
        (local_files.count = 0) then
    begin
        exit;
    end;

    size_buckets := Tnc_string_map.create(true);
    try
        for index := 0 to f_state.count - 1 do
        begin
            state_item := Tnc_sync_state_item(f_state.object_at(index));
            cand_path := state_item.relative_path;

            if local_files.contains(cand_path) or
                f_active_transfers.contains(cand_path) or
                (local_delete_scope_status(cand_path) <> 2) or
                (not remote_files.try_get_object(cand_path, remote_obj)) or
                (Tnc_sync_remote_item(remote_obj).content_hash <>
                state_item.content_hash) then
            begin
                continue;
            end;

            size_key := IntToStr(state_item.size);

            if size_buckets.try_get_object(size_key, bucket_obj) then
            begin
                bucket := TStringList(bucket_obj);
            end
            else
            begin
                bucket := TStringList.Create;
                bucket.CaseSensitive := true;
                size_buckets.put(size_key, bucket);
            end;

            bucket.Add(cand_path);
        end;

        if size_buckets.count = 0 then
        begin
            exit;
        end;

        for index := 0 to local_files.count - 1 do
        begin
            if Terminated then
            begin
                exit;
            end;

            dst_item := Tnc_sync_file_item(local_files.object_at(index));

            if f_state.contains(dst_item.relative_path) or
                remote_files.contains(dst_item.relative_path) or
                f_active_transfers.contains(dst_item.relative_path) or
                (not remote_path_is_writable(dst_item.relative_path)) then
            begin
                continue;
            end;

            size_key := IntToStr(dst_item.size);

            if (not size_buckets.try_get_object(size_key, bucket_obj)) or
                (TStringList(bucket_obj).Count = 0) then
            begin
                continue;
            end;

            if not nc_file_free_of_writers(dst_item.file_path) then
            begin
                continue;
            end;

            dst_hash := cached_local_hash(dst_item.relative_path,
                dst_item.file_path, dst_item.size, dst_item.modified);
            bucket := TStringList(bucket_obj);
            hint_src := resolve_rename_hint(dst_item.relative_path);
            dst_basename := nc_extract_rel_basename(dst_item.relative_path);
            best_index := -1;
            best_rank := 0;

            for cand_index := 0 to bucket.Count - 1 do
            begin
                cand_path := bucket[cand_index];

                if not f_state.try_get_object(cand_path, state_obj) then
                begin
                    continue;
                end;

                cand_state := Tnc_sync_state_item(state_obj);

                if cand_state.content_hash <> dst_hash then
                begin
                    continue;
                end;

                if (hint_src <> '') and (cand_path = hint_src) then
                begin
                    cand_rank := 3;
                end
                else if nc_extract_rel_basename(cand_path) = dst_basename then
                begin
                    cand_rank := 2;
                end
                else
                begin
                    cand_rank := 1;
                end;

                if cand_rank > best_rank then
                begin
                    best_rank := cand_rank;
                    best_index := cand_index;

                    if best_rank = 3 then
                    begin
                        break;
                    end;
                end;
            end;

            if best_index >= 0 then
            begin
                cand_path := bucket[best_index];

                if execute_remote_file_move(cand_path, dst_item, dst_hash,
                    http_client, remote_files, remote_directories,
                    state_changed) then
                begin
                    bucket.Delete(best_index);
                end;
            end;
        end;
    finally
        f_rename_hints.clear;
        size_buckets.Free;
    end;
end;

function Tnc_sync_engine.try_pair_local_move_from_missing(target_item : TObject;
    http_client : Tnc_http_client; remote_directories : Tnc_string_map;
    var state_changed : Boolean) : Boolean;
var
    best_path : string;
    best_rank : Integer;
    cand_path : string;
    cand_rank : Integer;
    cand_state : Tnc_sync_state_item;
    dst_basename : string;
    dst_hash : string;
    has_size_match : Boolean;
    hint_src : string;
    index : Integer;
    item : Tnc_sync_file_item;
    missing_item : Tnc_sync_missing_item;
    state_obj : TObject;
begin
    result := false;
    item := Tnc_sync_file_item(target_item);

    if (not f_can_move_file) or (f_missing_files.count = 0) or
        f_state.contains(item.relative_path) or
        (not remote_path_is_writable(item.relative_path)) then
    begin
        exit;
    end;

    has_size_match := false;

    for index := 0 to f_missing_files.count - 1 do
    begin
        cand_path := f_missing_files.key_at(index);
        missing_item := Tnc_sync_missing_item(f_missing_files.object_at(index));

        if missing_item.restore_local or
            (not f_state.try_get_object(cand_path, state_obj)) then
        begin
            continue;
        end;

        if Tnc_sync_state_item(state_obj).size = item.size then
        begin
            has_size_match := true;
            break;
        end;
    end;

    if not has_size_match then
    begin
        exit;
    end;

    dst_hash := cached_local_hash(item.relative_path, item.file_path,
        item.size, item.modified);
    hint_src := resolve_rename_hint(item.relative_path);
    dst_basename := nc_extract_rel_basename(item.relative_path);
    best_path := '';
    best_rank := 0;

    for index := 0 to f_missing_files.count - 1 do
    begin
        cand_path := f_missing_files.key_at(index);
        missing_item := Tnc_sync_missing_item(f_missing_files.object_at(index));

        if missing_item.restore_local or
            (not f_state.try_get_object(cand_path, state_obj)) then
        begin
            continue;
        end;

        cand_state := Tnc_sync_state_item(state_obj);

        if (cand_state.size <> item.size) or
            (cand_state.content_hash <> dst_hash) or
            (local_delete_scope_status(cand_path) <> 2) then
        begin
            continue;
        end;

        if (hint_src <> '') and (cand_path = hint_src) then
        begin
            cand_rank := 3;
        end
        else if nc_extract_rel_basename(cand_path) = dst_basename then
        begin
            cand_rank := 2;
        end
        else
        begin
            cand_rank := 1;
        end;

        if cand_rank > best_rank then
        begin
            best_rank := cand_rank;
            best_path := cand_path;

            if best_rank = 3 then
            begin
                break;
            end;
        end;
    end;

    if best_path <> '' then
    begin
        result := execute_remote_file_move(best_path, item, dst_hash,
            http_client, nil, remote_directories, state_changed);
    end;
end;

function Tnc_sync_engine.has_pending_move_partner_for_missing : Boolean;
var
    colon_pos : Integer;
    index : Integer;
    missing_sizes : Tnc_string_map;
    now_tick : QWord;
    pending_item : Tnc_sync_pending_item;
    pending_path : string;
    size_part : string;
    state_obj : TObject;
begin
    result := false;

    if (not f_can_move_file) or (f_missing_files.count = 0) or
        (f_pending.count = 0) then
    begin
        exit;
    end;

    now_tick := GetTickCount64;
    missing_sizes := Tnc_string_map.create(false);
    try
        for index := 0 to f_missing_files.count - 1 do
        begin
            if f_state.try_get_object(f_missing_files.key_at(index),
                state_obj) then
            begin
                missing_sizes.put(
                    IntToStr(Tnc_sync_state_item(state_obj).size));
            end;
        end;

        if missing_sizes.count = 0 then
        begin
            exit;
        end;

        for index := 0 to f_pending.count - 1 do
        begin
            pending_path := f_pending.key_at(index);

            if f_state.contains(pending_path) then
            begin
                continue;
            end;

            pending_item := Tnc_sync_pending_item(f_pending.object_at(index));

            if (pending_item.changed_at <> 0) and
                (now_tick - pending_item.changed_at > 10000) then
            begin
                continue;
            end;

            colon_pos := Pos(':', pending_item.signature);

            if colon_pos > 1 then
            begin
                size_part := Copy(pending_item.signature, 1, colon_pos - 1);

                if missing_sizes.contains(size_part) then
                begin
                    result := true;
                    exit;
                end;
            end;
        end;
    finally
        missing_sizes.Free;
    end;
end;

function Tnc_sync_engine.local_case_variant_exists(
    relative_path : string) : Boolean;
var
    candidate : string;
    current_dir : string;
    found_dir : Boolean;
    index : Integer;
    is_last : Boolean;
    matched_dir : string;
    search_rec : TSearchRec;
    segment : string;
    segment_key : string;
    segment_start : Integer;
begin
    result := false;

    if relative_path = '' then
    begin
        exit;
    end;

    current_dir := f_folder_path;

    if (not DirectoryExists(current_dir)) or nc_path_is_link(current_dir) then
    begin
        exit;
    end;

    segment_start := 1;

    for index := 1 to Length(relative_path) + 1 do
    begin
        if (index <= Length(relative_path)) and
            (relative_path[index] <> '/') then
        begin
            continue;
        end;

        segment := Copy(relative_path, segment_start, index - segment_start);
        segment_start := index + 1;
        is_last := index > Length(relative_path);

        if segment = '' then
        begin
            exit;
        end;

        if not is_last then
        begin
            candidate := nc_join_path(current_dir, segment);

            if DirectoryExists(candidate) and
                (not nc_path_is_link(candidate)) then
            begin
                current_dir := candidate;
                continue;
            end;

            segment_key := nc_path_case_key(segment);
            found_dir := false;
            matched_dir := '';

            if FindFirst(IncludeTrailingPathDelimiter(current_dir) + '*',
                faAnyFile, search_rec) = 0 then
            begin
                try
                    repeat
                        if (search_rec.Name = '.') or
                            (search_rec.Name = '..') or
                            ((search_rec.Attr and faDirectory) = 0) then
                        begin
                            continue;
                        end;

                        candidate := nc_join_path(current_dir,
                            search_rec.Name);

                        if (not nc_path_is_link(candidate)) and
                            (nc_path_case_key(search_rec.Name) =
                            segment_key) then
                        begin
                            matched_dir := candidate;
                            found_dir := true;
                            break;
                        end;
                    until FindNext(search_rec) <> 0;
                finally
                    FindClose(search_rec);
                end;
            end;

            if not found_dir then
            begin
                exit;
            end;

            current_dir := matched_dir;
        end
        else
        begin
            segment_key := nc_path_case_key(segment);

            if FindFirst(IncludeTrailingPathDelimiter(current_dir) + '*',
                faAnyFile, search_rec) = 0 then
            begin
                try
                    repeat
                        if (search_rec.Name = '.') or
                            (search_rec.Name = '..') then
                        begin
                            continue;
                        end;

                        candidate := nc_join_path(current_dir,
                            search_rec.Name);

                        if (not nc_path_is_link(candidate)) and
                            (nc_path_case_key(search_rec.Name) =
                            segment_key) then
                        begin
                            result := true;
                            exit;
                        end;
                    until FindNext(search_rec) <> 0;
                finally
                    FindClose(search_rec);
                end;
            end;
        end;
    end;
end;

function Tnc_sync_engine.local_delete_scope_status(
    relative_path : string) : Integer;
begin
    if file_is_filtered(relative_path, false) or
        (f_sync_scope_known and
        (not remote_path_is_readable(relative_path, f_read_roots))) or
        local_case_variant_exists(relative_path) then
    begin
        result := 0;
        exit;
    end;

    if (not f_can_propagate_file_delete) or
        (f_write_roots_known and
        (not remote_path_is_readable(relative_path, f_write_roots))) then
    begin
        result := 1;
        exit;
    end;

    result := 2;
end;

function nc_path_slash_count(const relative_path : string) : Integer;
var
    index : Integer;
begin
    result := 0;

    for index := 1 to Length(relative_path) do
    begin
        if relative_path[index] = '/' then
        begin
            Inc(result);
        end;
    end;
end;

function nc_compare_paths_deepest_first(list : TStringList;
    index_a : Integer; index_b : Integer) : Integer;
var
    depth_a : Integer;
    depth_b : Integer;
    path_a : string;
    path_b : string;
begin
    path_a := list[index_a];
    path_b := list[index_b];
    depth_a := nc_path_slash_count(path_a);
    depth_b := nc_path_slash_count(path_b);

    if depth_a <> depth_b then
    begin
        result := depth_b - depth_a;
        exit;
    end;

    if Length(path_a) <> Length(path_b) then
    begin
        result := Length(path_b) - Length(path_a);
        exit;
    end;

    result := CompareStr(path_b, path_a);
end;

function Tnc_sync_engine.local_directory_delete_scope_status(
    relative_path : string) : Integer;
begin
    if file_is_filtered(relative_path, true) or
        (f_sync_scope_known and
        (not remote_path_is_readable(relative_path, f_read_roots))) or
        local_case_variant_exists(relative_path) then
    begin
        result := 0;
        exit;
    end;

    if (not f_can_delete_empty_directory) or
        (f_write_roots_known and
        (not remote_path_is_readable(relative_path, f_write_roots))) then
    begin
        result := 1;
        exit;
    end;

    result := 2;
end;

procedure Tnc_sync_engine.observe_missing_local_file(relative_path : string;
    const current_remote_hash : string);
var
    check_hash : string;
    delete_signature : string;
    missing_item : Tnc_sync_missing_item;
    state_item : Tnc_sync_state_item;
    state_obj : TObject;
begin
    if (not f_state.try_get_object(relative_path, state_obj)) or
        f_active_transfers.contains(relative_path) then
    begin
        exit;
    end;

    state_item := Tnc_sync_state_item(state_obj);
    delete_signature := 'local-delete:' + state_item.content_hash;

    if current_remote_hash <> '' then
    begin
        check_hash := current_remote_hash;
    end
    else
    begin
        check_hash := state_item.content_hash;
    end;

    if f_work_queue.should_skip_version(relative_path, delete_signature,
        check_hash) then
    begin
        exit;
    end;

    f_pending.remove(relative_path);

    if f_missing_files.contains(relative_path) then
    begin
        exit;
    end;

    missing_item := Tnc_sync_missing_item.Create;
    missing_item.missing_since := GetTickCount64;
    missing_item.approved := false;
    missing_item.restore_local := false;
    f_missing_files.put(relative_path, missing_item);
    f_last_missing_added_at := missing_item.missing_since;
    f_work_queue.mark_queued(relative_path, nc_work_delete, state_item.size,
        delete_signature, state_item.content_hash);
end;

procedure Tnc_sync_engine.clear_missing_local_file(relative_path : string);
begin
    if f_missing_files.remove(relative_path) then
    begin
        f_work_queue.clear_if_queued_delete(relative_path);
    end;
end;

procedure Tnc_sync_engine.observe_missing_local_directory(
    relative_path : string);
var
    missing_item : Tnc_sync_missing_item;
begin
    if (not f_directory_state.contains(relative_path)) or
        f_missing_directories.contains(relative_path) then
    begin
        exit;
    end;

    missing_item := Tnc_sync_missing_item.Create;
    missing_item.missing_since := GetTickCount64;
    missing_item.approved := false;
    missing_item.restore_local := false;
    f_missing_directories.put(relative_path, missing_item);
end;

procedure Tnc_sync_engine.clear_missing_local_directory(
    relative_path : string);
begin
    f_missing_directories.remove(relative_path);
end;

procedure Tnc_sync_engine.clear_missing_local_directory_and_ancestors(
    relative_path : string);
var
    current : string;
    slash_index : Integer;
begin
    current := relative_path;

    while current <> '' do
    begin
        clear_missing_local_directory(current);
        slash_index := LastDelimiter('/', current);

        if slash_index <= 1 then
        begin
            break;
        end;

        current := Copy(current, 1, slash_index - 1);
    end;
end;

function nc_map_has_prefix(map : Tnc_string_map;
    const prefix : string) : Boolean;
var
    index : Integer;
begin
    result := false;

    for index := 0 to map.count - 1 do
    begin
        if Copy(map.key_at(index), 1, Length(prefix)) = prefix then
        begin
            result := true;
            exit;
        end;
    end;
end;

function nc_path_has_ancestor_in(const path : string;
    prefixes : Tnc_string_map) : Boolean;
var
    index : Integer;
begin
    result := false;

    if prefixes.count = 0 then
    begin
        exit;
    end;

    for index := 1 to Length(path) do
    begin
        if (path[index] = '/') and (index > 1) and
            prefixes.contains(Copy(path, 1, index - 1)) then
        begin
            result := true;
            exit;
        end;
    end;
end;

procedure nc_mark_matching_ancestors(source_map : Tnc_string_map;
    candidate_dirs : Tnc_string_map; target : Tnc_string_map);
var
    ancestor : string;
    char_index : Integer;
    item_index : Integer;
    path : string;
begin
    if (source_map.count = 0) or (candidate_dirs.count = 0) then
    begin
        exit;
    end;

    for item_index := 0 to source_map.count - 1 do
    begin
        path := source_map.key_at(item_index);

        for char_index := 1 to Length(path) do
        begin
            if (path[char_index] = '/') and (char_index > 1) then
            begin
                ancestor := Copy(path, 1, char_index - 1);

                if candidate_dirs.contains(ancestor) then
                begin
                    target.put(ancestor);
                end;
            end;
        end;
    end;
end;

procedure nc_count_matching_ancestors(source_map : Tnc_string_map;
    candidate_dirs : Tnc_string_map; counts : Tnc_string_map);
var
    ancestor : string;
    char_index : Integer;
    current_count : PtrInt;
    item_index : Integer;
    path : string;
begin
    if (source_map.count = 0) or (candidate_dirs.count = 0) then
    begin
        exit;
    end;

    for item_index := 0 to source_map.count - 1 do
    begin
        path := source_map.key_at(item_index);

        for char_index := 1 to Length(path) do
        begin
            if (path[char_index] = '/') and (char_index > 1) then
            begin
                ancestor := Copy(path, 1, char_index - 1);

                if candidate_dirs.contains(ancestor) then
                begin
                    current_count := PtrInt(
                        counts.get_object_or_nil(ancestor));
                    counts.put(ancestor, TObject(current_count + 1));
                end;
            end;
        end;
    end;
end;

procedure nc_decrement_ancestor_counts(const path : string;
    counts : Tnc_string_map);
var
    ancestor : string;
    char_index : Integer;
    count_obj : TObject;
begin
    if (not Assigned(counts)) or (counts.count = 0) then
    begin
        exit;
    end;

    for char_index := 1 to Length(path) do
    begin
        if (path[char_index] = '/') and (char_index > 1) then
        begin
            ancestor := Copy(path, 1, char_index - 1);

            if counts.try_get_object(ancestor, count_obj) and
                (PtrInt(count_obj) > 0) then
            begin
                counts.put(ancestor, TObject(PtrInt(count_obj) - 1));
            end;
        end;
    end;
end;

function Tnc_sync_engine.directory_has_pending_descendants(
    relative_path : string) : Boolean;
var
    prefix : string;
begin
    prefix := relative_path + '/';
    result := nc_map_has_prefix(f_state, prefix) or
        nc_map_has_prefix(f_missing_files, prefix) or
        nc_map_has_prefix(f_active_transfers, prefix);
end;

procedure Tnc_sync_engine.expand_missing_local_prefixes(
    prefixes : Tnc_string_map; http_client : Tnc_http_client;
    var state_changed : Boolean);
var
    child_path : string;
    descendant_dirs : TStringList;
    descendant_files : TStringList;
    dir_scope : Integer;
    index : Integer;
    prefix_path : string;
    scope_status : Integer;
begin
    if (not Assigned(prefixes)) or (prefixes.count = 0) then
    begin
        exit;
    end;

    for index := 0 to prefixes.count - 1 do
    begin
        prefix_path := prefixes.key_at(index);

        if f_directory_state.contains(prefix_path) then
        begin
            if (not f_capabilities_checked) or (f_last_full_scan = 0) then
            begin
                observe_missing_local_directory(prefix_path);
            end
            else
            begin
                dir_scope := local_directory_delete_scope_status(prefix_path);

                if dir_scope = 0 then
                begin
                    clear_missing_local_directory(prefix_path);
                end
                else if dir_scope = 1 then
                begin
                    restore_missing_local_directory(prefix_path, http_client,
                        state_changed);
                end
                else
                begin
                    observe_missing_local_directory(prefix_path);
                end;
            end;
        end;
    end;

    descendant_files := TStringList.Create;
    descendant_dirs := TStringList.Create;
    try
        for index := 0 to f_state.count - 1 do
        begin
            child_path := f_state.key_at(index);

            if nc_path_has_ancestor_in(child_path, prefixes) then
            begin
                descendant_files.Add(child_path);
            end;
        end;

        for index := 0 to f_directory_state.count - 1 do
        begin
            child_path := f_directory_state.key_at(index);

            if nc_path_has_ancestor_in(child_path, prefixes) then
            begin
                descendant_dirs.Add(child_path);
            end;
        end;

        for index := 0 to descendant_files.Count - 1 do
        begin
            child_path := descendant_files[index];

            if nc_path_exists(local_file_path(child_path)) then
            begin
                continue;
            end;

            if (not f_capabilities_checked) or (f_last_full_scan = 0) then
            begin
                observe_missing_local_file(child_path);
            end
            else
            begin
                scope_status := local_delete_scope_status(child_path);

                if scope_status = 0 then
                begin
                    clear_missing_local_file(child_path);
                end
                else if scope_status = 1 then
                begin
                    restore_missing_local_file(child_path, http_client,
                        state_changed);
                end
                else
                begin
                    observe_missing_local_file(child_path);
                end;
            end;
        end;

        for index := 0 to descendant_dirs.Count - 1 do
        begin
            child_path := descendant_dirs[index];

            if nc_path_exists(local_file_path(child_path)) then
            begin
                continue;
            end;

            if (not f_capabilities_checked) or (f_last_full_scan = 0) then
            begin
                observe_missing_local_directory(child_path);
            end
            else
            begin
                dir_scope := local_directory_delete_scope_status(child_path);

                if dir_scope = 0 then
                begin
                    clear_missing_local_directory(child_path);
                end
                else if dir_scope = 1 then
                begin
                    restore_missing_local_directory(child_path, http_client,
                        state_changed);
                end
                else
                begin
                    observe_missing_local_directory(child_path);
                end;
            end;
        end;
    finally
        descendant_dirs.Free;
        descendant_files.Free;
    end;
end;

procedure Tnc_sync_engine.restore_missing_local_directory(
    relative_path : string; http_client : Tnc_http_client;
    var state_changed : Boolean);
var
    missing_item : Tnc_sync_missing_item;
    missing_obj : TObject;
    parent_path : string;
    response : Tnc_http_result;
    target_path : string;
begin
    if not f_directory_state.contains(relative_path) then
    begin
        clear_missing_local_directory(relative_path);
        exit;
    end;

    target_path := local_file_path(relative_path);

    if DirectoryExists(target_path) and (not nc_path_is_link(target_path)) then
    begin
        clear_missing_local_directory_and_ancestors(relative_path);
        exit;
    end;

    if nc_path_exists(target_path) then
    begin
        clear_missing_local_directory(relative_path);
        exit;
    end;

    if failure_is_waiting(relative_path, 'local-dir-restore') then
    begin
        exit;
    end;

    response := http_client.get_text(f_server_url +
        '/api/v1/directories/entries?path=' +
        EncodeURLElement(relative_path) + '&limit=1', 30000);

    if not response.ok then
    begin
        if response.status_code = 404 then
        begin
            clear_missing_local_directory(relative_path);
            f_work_queue.complete_path(relative_path);
            f_directory_state.remove(relative_path);
            forget_case_path(relative_path);
            state_changed := true;
            exit;
        end;

        if (response.status_code = 401) or response.connection_failure then
        begin
            raise Tnc_sync_http_error.create(response);
        end;

        if not f_missing_directories.try_get_object(relative_path,
            missing_obj) then
        begin
            missing_item := Tnc_sync_missing_item.Create;
            missing_item.missing_since := GetTickCount64;
            missing_item.approved := false;
            missing_item.restore_local := true;
            f_missing_directories.put(relative_path, missing_item);
        end
        else
        begin
            Tnc_sync_missing_item(missing_obj).restore_local := true;
        end;

        add_event(nc_sync_error, relative_path, response.error_message,
            response.status_code);
        register_failure(relative_path, 'local-dir-restore', f_retry_delay_ms,
            '', nc_work_download, 0, false, response.error_message);
        exit;
    end;

    parent_path := ExtractFileDir(target_path);
    nc_assert_path_has_no_links(parent_path);
    nc_ensure_directory(parent_path);
    nc_assert_path_has_no_links(parent_path);

    if (not CreateDir(target_path)) and (not DirectoryExists(target_path)) then
    begin
        raise Exception.Create('Unable to create the local directory.');
    end;

    nc_assert_path_has_no_links(target_path);
    f_verified_link_free_dirs.put(ExcludeTrailingPathDelimiter(target_path));
    clear_missing_local_directory_and_ancestors(relative_path);
    f_work_queue.complete_path(relative_path);
    f_failures.remove(relative_path);
    add_event(nc_sync_directory_downloaded, relative_path, '', 201);
end;

procedure Tnc_sync_engine.propagate_single_directory_delete(
    relative_path : string; http_client : Tnc_http_client;
    blocked_dirs : Tnc_string_map; dir_child_counts : Tnc_string_map;
    var state_changed : Boolean);
var
    dir_scope : Integer;
    has_children : Boolean;
    meta_response : Tnc_http_result;
    parent_path : string;
    prefix : string;
    response : Tnc_http_result;
    target_path : string;
begin
    if not f_directory_state.contains(relative_path) then
    begin
        clear_missing_local_directory(relative_path);
        exit;
    end;

    target_path := local_file_path(relative_path);

    if DirectoryExists(target_path) and (not nc_path_is_link(target_path)) then
    begin
        clear_missing_local_directory_and_ancestors(relative_path);
        exit;
    end;

    if nc_path_exists(target_path) then
    begin
        clear_missing_local_directory(relative_path);
        exit;
    end;

    dir_scope := local_directory_delete_scope_status(relative_path);

    if dir_scope = 0 then
    begin
        clear_missing_local_directory(relative_path);
        exit;
    end;

    if dir_scope = 1 then
    begin
        restore_missing_local_directory(relative_path, http_client,
            state_changed);
        exit;
    end;

    if Assigned(blocked_dirs) and Assigned(dir_child_counts) then
    begin
        has_children := blocked_dirs.contains(relative_path) or
            (PtrInt(dir_child_counts.get_object_or_nil(relative_path)) > 0);
    end
    else
    begin
        prefix := relative_path + '/';
        has_children := directory_has_pending_descendants(relative_path) or
            nc_map_has_prefix(f_directory_state, prefix);
    end;

    if has_children then
    begin
        exit;
    end;

    if failure_is_waiting(relative_path, 'local-dir-delete') then
    begin
        exit;
    end;

    response := http_client.delete_text(f_server_url +
        '/api/v1/directories?path=' + EncodeURLElement(relative_path), '',
        30000);

    if response.ok or (response.status_code = 404) then
    begin
        clear_missing_local_directory(relative_path);
        f_work_queue.complete_path(relative_path);

        if f_directory_state.remove(relative_path) then
        begin
            nc_decrement_ancestor_counts(relative_path, dir_child_counts);
        end;

        forget_case_path(relative_path);
        f_failures.remove(relative_path);
        state_changed := true;

        if response.ok then
        begin
            add_event(nc_sync_remote_deleted, relative_path, '',
                response.status_code);
        end;

        exit;
    end;

    if response.status_code = 409 then
    begin
        meta_response := http_client.get_text(f_server_url +
            '/api/v1/files/metadata?path=' + EncodeURLElement(relative_path),
            30000);

        if meta_response.ok then
        begin
            clear_missing_local_directory(relative_path);

            if f_directory_state.remove(relative_path) then
            begin
                nc_decrement_ancestor_counts(relative_path, dir_child_counts);
            end;

            forget_case_path(relative_path);
            state_changed := true;
            f_last_remote_poll := 0;
            request_scan;
            exit;
        end;

        if (meta_response.status_code = 401) or
            meta_response.connection_failure then
        begin
            raise Tnc_sync_http_error.create(meta_response);
        end;

        clear_missing_local_directory_and_ancestors(relative_path);

        if nc_path_exists(target_path) and
            (not DirectoryExists(target_path)) then
        begin
            add_event(nc_sync_conflict, relative_path,
                'A local file blocks the non-empty remote directory.', 409);
            exit;
        end;

        parent_path := ExtractFileDir(target_path);
        nc_assert_path_has_no_links(parent_path);
        nc_ensure_directory(parent_path);
        nc_assert_path_has_no_links(parent_path);
        nc_ensure_directory(target_path);
        nc_assert_path_has_no_links(target_path);
        f_verified_link_free_dirs.put(ExcludeTrailingPathDelimiter(target_path));
        state_changed := add_directory_state(relative_path) or state_changed;
        f_failures.remove(relative_path);
        add_event(nc_sync_remote_kept, relative_path,
            'The folder on the server contains new items; recreated locally to download them.',
            409);
        f_last_remote_poll := 0;
        request_scan;
        exit;
    end;

    if response.status_code = 403 then
    begin
        request_scan;
        restore_missing_local_directory(relative_path, http_client,
            state_changed);
        exit;
    end;

    if (response.status_code = 401) or response.connection_failure then
    begin
        raise Tnc_sync_http_error.create(response);
    end;

    add_event(nc_sync_error, relative_path, response.error_message,
        response.status_code);
    register_failure(relative_path, 'local-dir-delete', f_retry_delay_ms,
        '', nc_work_delete, 0, false, response.error_message);
end;

procedure Tnc_sync_engine.process_missing_local_directories(
    http_client : Tnc_http_client);
var
    batch_dirs : TStringList;
    blocked_dirs : Tnc_string_map;
    candidate_dirs : Tnc_string_map;
    dir_child_counts : Tnc_string_map;
    dir_scope : Integer;
    index : Integer;
    missing_item : Tnc_sync_missing_item;
    now_tick : QWord;
    relative_path : string;
    restore_dirs : TStringList;
    state_changed : Boolean;
    target_path : string;
begin
    if (not f_capabilities_checked) or (f_last_full_scan = 0) or
        f_mass_delete_prompted or (f_missing_directories.count = 0) then
    begin
        exit;
    end;

    nc_verify_managed_binding(f_folder_path, f_instance_id, f_account_id,
        f_binding_id);

    state_changed := false;
    restore_dirs := TStringList.Create;
    batch_dirs := TStringList.Create;
    candidate_dirs := Tnc_string_map.create(false);
    blocked_dirs := Tnc_string_map.create(false);
    dir_child_counts := Tnc_string_map.create(false);
    try
        now_tick := GetTickCount64;

        for index := f_missing_directories.count - 1 downto 0 do
        begin
            relative_path := f_missing_directories.key_at(index);
            missing_item := Tnc_sync_missing_item(
                f_missing_directories.object_at(index));

            if not f_directory_state.contains(relative_path) then
            begin
                f_missing_directories.delete_at(index);
                continue;
            end;

            target_path := local_file_path(relative_path);

            if DirectoryExists(target_path) and
                (not nc_path_is_link(target_path)) then
            begin
                f_missing_directories.delete_at(index);
                continue;
            end;

            if nc_path_exists(target_path) then
            begin
                f_missing_directories.delete_at(index);
                continue;
            end;

            if not missing_item.restore_local then
            begin
                dir_scope := local_directory_delete_scope_status(
                    relative_path);

                if dir_scope = 0 then
                begin
                    f_missing_directories.delete_at(index);
                    continue;
                end;

                if dir_scope = 1 then
                begin
                    missing_item.restore_local := true;
                    missing_item.approved := false;
                end;
            end;

            if missing_item.restore_local then
            begin
                restore_dirs.Add(relative_path);
            end
            else if now_tick - missing_item.missing_since >=
                QWord(f_missing_file_ms) then
            begin
                candidate_dirs.put(relative_path);
            end;
        end;

        for index := restore_dirs.Count - 1 downto 0 do
        begin
            if Terminated then
            begin
                break;
            end;

            restore_missing_local_directory(restore_dirs[index], http_client,
                state_changed);
        end;

        if candidate_dirs.count > 0 then
        begin
            nc_mark_matching_ancestors(f_state, candidate_dirs, blocked_dirs);
            nc_mark_matching_ancestors(f_missing_files, candidate_dirs,
                blocked_dirs);
            nc_mark_matching_ancestors(f_active_transfers, candidate_dirs,
                blocked_dirs);
            nc_count_matching_ancestors(f_directory_state, candidate_dirs,
                dir_child_counts);

            for index := 0 to candidate_dirs.count - 1 do
            begin
                relative_path := candidate_dirs.key_at(index);

                if not blocked_dirs.contains(relative_path) then
                begin
                    batch_dirs.Add(relative_path);
                end;
            end;
        end;

        if batch_dirs.Count > 0 then
        begin
            batch_dirs.CustomSort(@nc_compare_paths_deepest_first);
            nc_verify_managed_binding(f_folder_path, f_instance_id,
                f_account_id, f_binding_id);

            for index := 0 to batch_dirs.Count - 1 do
            begin
                if Terminated then
                begin
                    break;
                end;

                propagate_single_directory_delete(batch_dirs[index],
                    http_client, blocked_dirs, dir_child_counts,
                    state_changed);
            end;
        end;

        if state_changed then
        begin
            save_state;
        end;
    finally
        dir_child_counts.Free;
        blocked_dirs.Free;
        candidate_dirs.Free;
        batch_dirs.Free;
        restore_dirs.Free;
    end;
end;

procedure Tnc_sync_engine.forget_baseline_file(relative_path : string);
begin
    clear_missing_local_file(relative_path);
    f_work_queue.complete_path(relative_path);
    f_state.remove(relative_path);
    forget_case_path(relative_path);
    f_pending.remove(relative_path);
    f_failures.remove(relative_path);
    f_local_hash_cache.remove(relative_path);
    f_local_dirty.remove(relative_path);
end;

procedure Tnc_sync_engine.restore_missing_local_file(relative_path : string;
    http_client : Tnc_http_client; var state_changed : Boolean);
var
    data : TJSONData;
    missing_item : Tnc_sync_missing_item;
    missing_obj : TObject;
    remote_item : Tnc_sync_remote_item;
    response : Tnc_http_result;
    response_content : RawByteString;
    target_path : string;
begin
    if not f_state.contains(relative_path) then
    begin
        clear_missing_local_file(relative_path);
        exit;
    end;

    if f_active_transfers.contains(relative_path) then
    begin
        clear_missing_local_file(relative_path);
        exit;
    end;

    target_path := local_file_path(relative_path);

    if nc_path_exists(target_path) then
    begin
        clear_missing_local_file(relative_path);
        f_local_dirty.put(relative_path);
        exit;
    end;

    if failure_is_waiting(relative_path, 'local-restore') then
    begin
        exit;
    end;

    response := http_client.get_text(f_server_url +
        '/api/v1/files/metadata?path=' + EncodeURLElement(relative_path),
        30000);

    if not response.ok then
    begin
        if response.status_code = 404 then
        begin
            forget_baseline_file(relative_path);
            set_shell_status(target_path, nc_shell_status_none);
            state_changed := true;
            exit;
        end;

        if (response.status_code = 401) or response.connection_failure then
        begin
            raise Tnc_sync_http_error.create(response);
        end;

        if not f_missing_files.try_get_object(relative_path, missing_obj) then
        begin
            missing_item := Tnc_sync_missing_item.Create;
            missing_item.missing_since := GetTickCount64;
            missing_item.approved := false;
            missing_item.restore_local := true;
            f_missing_files.put(relative_path, missing_item);
        end
        else
        begin
            Tnc_sync_missing_item(missing_obj).restore_local := true;
        end;

        add_event(nc_sync_error, relative_path, response.error_message,
            response.status_code);
        register_failure(relative_path, 'local-restore', f_retry_delay_ms,
            '', nc_work_download, 0, false, response.error_message);
        exit;
    end;

    data := nil;
    remote_item := nil;
    try
        response_content := response.body;
        SetCodePage(response_content, CP_UTF8, false);
        data := GetJSON(UTF8String(response_content));

        if (not (data is TJSONObject)) or
            (not TJSONObject(data).Get('ok', false)) or
            (TJSONObject(data).Get('path', '') <> relative_path) then
        begin
            raise Exception.Create('Server returned invalid file metadata.');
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
            raise Exception.Create('Server returned invalid file metadata.');
        end;

        clear_missing_local_file(relative_path);
        enqueue_download(remote_item, nil);
    finally
        remote_item.Free;
        data.Free;
    end;
end;

procedure Tnc_sync_engine.propagate_single_file_delete(relative_path : string;
    http_client : Tnc_http_client; var state_changed : Boolean);
var
    baseline : Tnc_baseline_file_state;
    data : TJSONData;
    decision : Tnc_sync_decision;
    failure_signature : string;
    meta_response : Tnc_http_result;
    remote_item : Tnc_sync_remote_item;
    response : Tnc_http_result;
    response_content : RawByteString;
    scope_status : Integer;
    state_item : Tnc_sync_state_item;
    state_obj : TObject;
    target_path : string;
begin
    if not f_state.try_get_object(relative_path, state_obj) then
    begin
        clear_missing_local_file(relative_path);
        exit;
    end;

    if f_active_transfers.contains(relative_path) then
    begin
        clear_missing_local_file(relative_path);
        exit;
    end;

    target_path := local_file_path(relative_path);

    if nc_path_exists(target_path) then
    begin
        clear_missing_local_file(relative_path);
        f_local_dirty.put(relative_path);
        exit;
    end;

    scope_status := local_delete_scope_status(relative_path);

    if scope_status = 0 then
    begin
        clear_missing_local_file(relative_path);
        exit;
    end;

    if scope_status = 1 then
    begin
        restore_missing_local_file(relative_path, http_client, state_changed);
        exit;
    end;

    state_item := Tnc_sync_state_item(state_obj);
    baseline := nc_make_baseline_file(state_item.size, state_item.modified,
        state_item.content_hash);
    failure_signature := 'local-delete:' + state_item.content_hash;

    if failure_is_waiting(relative_path, failure_signature) then
    begin
        exit;
    end;

    response := http_client.delete_text(f_server_url +
        '/api/v1/files/content?path=' + EncodeURLElement(relative_path),
        state_item.content_hash, 30000);

    if response.ok then
    begin
        forget_baseline_file(relative_path);
        set_shell_status(target_path, nc_shell_status_none);
        state_changed := true;
        add_event(nc_sync_remote_deleted, relative_path, '',
            response.status_code);
        exit;
    end;

    if response.status_code = 404 then
    begin
        decision := nc_decide_file_sync(baseline, nc_make_local_missing,
            nc_make_remote_missing(true), nc_make_sync_options(false, true));

        if decision.action = nc_sync_action_forget_state then
        begin
            forget_baseline_file(relative_path);
            set_shell_status(target_path, nc_shell_status_none);
            state_changed := true;
        end;

        exit;
    end;

    if response.status_code = 412 then
    begin
        meta_response := http_client.get_text(f_server_url +
            '/api/v1/files/metadata?path=' + EncodeURLElement(relative_path),
            30000);

        if not meta_response.ok then
        begin
            if meta_response.status_code = 404 then
            begin
                forget_baseline_file(relative_path);
                set_shell_status(target_path, nc_shell_status_none);
                state_changed := true;
                exit;
            end;

            if (meta_response.status_code = 401) or
                meta_response.connection_failure then
            begin
                raise Tnc_sync_http_error.create(meta_response);
            end;

            add_event(nc_sync_error, relative_path,
                meta_response.error_message, meta_response.status_code);
            register_failure(relative_path, failure_signature,
                f_retry_delay_ms, state_item.content_hash, nc_work_delete,
                state_item.size, false, meta_response.error_message);
            exit;
        end;

        data := nil;
        remote_item := nil;
        try
            response_content := meta_response.body;
            SetCodePage(response_content, CP_UTF8, false);
            data := GetJSON(UTF8String(response_content));

            if (not (data is TJSONObject)) or
                (not TJSONObject(data).Get('ok', false)) or
                (TJSONObject(data).Get('path', '') <> relative_path) then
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

            decision := nc_decide_file_sync(baseline, nc_make_local_missing,
                nc_make_remote_file(remote_item.size,
                remote_item.content_hash, true),
                nc_make_sync_options(false, true));
            clear_missing_local_file(relative_path);

            if decision.action = nc_sync_action_download then
            begin
                enqueue_download(remote_item, nil);

                if decision.remote_modified_after_local_delete then
                begin
                    add_event(nc_sync_remote_kept, relative_path,
                        'The file was modified on the server after local deletion; downloading the newer server version.',
                        412);
                end;
            end;
        finally
            remote_item.Free;
            data.Free;
        end;

        exit;
    end;

    if response.status_code = 403 then
    begin
        request_scan;
        restore_missing_local_file(relative_path, http_client, state_changed);
        exit;
    end;

    if (response.status_code = 401) or response.connection_failure then
    begin
        raise Tnc_sync_http_error.create(response);
    end;

    add_event(nc_sync_error, relative_path, response.error_message,
        response.status_code);
    register_failure(relative_path, failure_signature, f_retry_delay_ms,
        state_item.content_hash, nc_work_delete, state_item.size, false,
        response.error_message);
end;

procedure Tnc_sync_engine.process_missing_local_files(
    http_client : Tnc_http_client);
var
    approved_mature : Integer;
    baseline_count : Integer;
    batch_paths : TStringList;
    choice : Tnc_mass_delete_choice;
    index : Integer;
    missing_item : Tnc_sync_missing_item;
    now_tick : QWord;
    relative_path : string;
    restore_paths : TStringList;
    scope_status : Integer;
    state_changed : Boolean;
    target_path : string;
    unapproved_mature : Integer;
    unapproved_total : Integer;
begin
    if (not f_capabilities_checked) or (f_last_full_scan = 0) then
    begin
        exit;
    end;

    if f_missing_files.count = 0 then
    begin
        f_mass_delete_prompted := false;
        exit;
    end;

    if f_mass_delete_prompted then
    begin
        f_event_lock.Acquire;
        try
            choice := f_mass_delete_choice;
        finally
            f_event_lock.Release;
        end;

        if choice = nc_mass_delete_undecided then
        begin
            exit;
        end;

        f_event_lock.Acquire;
        try
            f_mass_delete_choice := nc_mass_delete_undecided;
        finally
            f_event_lock.Release;
        end;

        f_mass_delete_prompted := false;

        if choice = nc_mass_delete_keep_paused then
        begin
            Terminate;
            exit;
        end;

        for index := 0 to f_missing_files.count - 1 do
        begin
            missing_item := Tnc_sync_missing_item(
                f_missing_files.object_at(index));

            if choice = nc_mass_delete_approve then
            begin
                missing_item.approved := true;
                missing_item.restore_local := false;
            end
            else if choice = nc_mass_delete_restore_local then
            begin
                missing_item.restore_local := true;
                missing_item.approved := false;
            end;
        end;

        for index := 0 to f_missing_directories.count - 1 do
        begin
            missing_item := Tnc_sync_missing_item(
                f_missing_directories.object_at(index));

            if choice = nc_mass_delete_approve then
            begin
                missing_item.approved := true;
                missing_item.restore_local := false;
            end
            else if choice = nc_mass_delete_restore_local then
            begin
                missing_item.restore_local := true;
                missing_item.approved := false;
            end;
        end;
    end;

    nc_verify_managed_binding(f_folder_path, f_instance_id, f_account_id,
        f_binding_id);

    state_changed := false;
    restore_paths := TStringList.Create;
    batch_paths := TStringList.Create;
    try
        for index := f_missing_files.count - 1 downto 0 do
        begin
            relative_path := f_missing_files.key_at(index);
            missing_item := Tnc_sync_missing_item(
                f_missing_files.object_at(index));

            if (not f_state.contains(relative_path)) or
                f_active_transfers.contains(relative_path) then
            begin
                f_missing_files.delete_at(index);
                continue;
            end;

            target_path := local_file_path(relative_path);

            if nc_path_exists(target_path) then
            begin
                f_missing_files.delete_at(index);
                f_local_dirty.put(relative_path);
                continue;
            end;

            if not missing_item.restore_local then
            begin
                scope_status := local_delete_scope_status(relative_path);

                if scope_status = 0 then
                begin
                    f_missing_files.delete_at(index);
                    continue;
                end;

                if scope_status = 1 then
                begin
                    missing_item.restore_local := true;
                    missing_item.approved := false;
                end;
            end;

            if missing_item.restore_local then
            begin
                restore_paths.Add(relative_path);
            end;
        end;

        for index := 0 to restore_paths.Count - 1 do
        begin
            if Terminated then
            begin
                break;
            end;

            restore_missing_local_file(restore_paths[index], http_client,
                state_changed);
        end;

        now_tick := GetTickCount64;
        unapproved_total := 0;
        unapproved_mature := 0;
        approved_mature := 0;

        for index := 0 to f_missing_files.count - 1 do
        begin
            missing_item := Tnc_sync_missing_item(
                f_missing_files.object_at(index));

            if missing_item.restore_local then
            begin
                continue;
            end;

            if missing_item.approved then
            begin
                if (missing_item.missing_since = 0) or
                    (now_tick - missing_item.missing_since >=
                    QWord(f_missing_file_ms)) then
                begin
                    Inc(approved_mature);
                    batch_paths.Add(f_missing_files.key_at(index));
                end;
            end
            else
            begin
                Inc(unapproved_total);

                if (missing_item.missing_since = 0) or
                    (now_tick - missing_item.missing_since >=
                    QWord(f_missing_file_ms)) then
                begin
                    Inc(unapproved_mature);
                    batch_paths.Add(f_missing_files.key_at(index));
                end;
            end;
        end;

        if (unapproved_mature = 0) and (approved_mature = 0) then
        begin
            if state_changed then
            begin
                save_state;
            end;

            exit;
        end;

        if ((unapproved_total > unapproved_mature) and
            (now_tick - f_last_missing_added_at <
            QWord(f_missing_file_ms))) or
            has_pending_move_partner_for_missing then
        begin
            if state_changed then
            begin
                save_state;
            end;

            exit;
        end;

        if unapproved_mature > 0 then
        begin
            baseline_count := f_state.count;

            if (unapproved_total > f_mass_delete_file_limit) or
                ((unapproved_total >= f_mass_delete_min_percent_files) and
                (baseline_count > 0) and
                (Int64(unapproved_total) * 100 >
                Int64(baseline_count) *
                Int64(f_mass_delete_percent_limit))) then
            begin
                f_event_lock.Acquire;
                try
                    f_mass_delete_choice := nc_mass_delete_undecided;
                finally
                    f_event_lock.Release;
                end;

                f_mass_delete_prompted := true;
                add_event(nc_sync_mass_delete_prompt, '', '', 0, false,
                    unapproved_total, baseline_count);

                if state_changed then
                begin
                    save_state;
                end;

                exit;
            end;
        end;

        nc_verify_managed_binding(f_folder_path, f_instance_id, f_account_id,
            f_binding_id);

        for index := 0 to batch_paths.Count - 1 do
        begin
            if Terminated then
            begin
                break;
            end;

            propagate_single_file_delete(batch_paths[index], http_client,
                state_changed);
        end;

        if state_changed then
        begin
            save_state;
        end;
    finally
        batch_paths.Free;
        restore_paths.Free;
    end;
end;

procedure nc_sort_paths_shallow_first(list : TStringList);
var
    i : Integer;
    j : Integer;
    tmp : string;
begin
    for i := 0 to list.Count - 2 do
    begin
        for j := i + 1 to list.Count - 1 do
        begin
            if (nc_path_slash_count(list[j]) < nc_path_slash_count(list[i])) or
                ((nc_path_slash_count(list[j]) =
                nc_path_slash_count(list[i])) and
                (CompareStr(list[j], list[i]) < 0)) then
            begin
                tmp := list[i];
                list[i] := list[j];
                list[j] := tmp;
            end;
        end;
    end;
end;

procedure Tnc_sync_engine.process_local_changes(
    http_client : Tnc_http_client);
var
    child_dirs : Tnc_string_map;
    child_files : Tnc_string_map;
    child_index : Integer;
    child_rel : string;
    dir_list : TStringList;
    dirty_paths : array of string;
    file_item : Tnc_sync_file_item;
    file_paths : TStringList;
    index : Integer;
    missing_prefixes : Tnc_string_map;
    modified : Int64;
    relative_path : string;
    remote_directories : Tnc_string_map;
    remote_files : Tnc_string_map;
    scope_status : Integer;
    seen_dirs : Tnc_string_map;
    seen_files : Tnc_string_map;
    size : Int64;
    state_changed : Boolean;
    target_path : string;
begin
    if f_local_dirty.count = 0 then
    begin
        exit;
    end;

    remote_files := Tnc_string_map.create(true);
    remote_directories := Tnc_string_map.create(false);
    missing_prefixes := Tnc_string_map.create(false);
    seen_dirs := Tnc_string_map.create(false);
    seen_files := Tnc_string_map.create(false);
    dir_list := TStringList.Create;
    file_paths := TStringList.Create;
    dirty_paths := nil;
    SetLength(dirty_paths, f_local_dirty.count);

    for index := 0 to f_local_dirty.count - 1 do
    begin
        dirty_paths[index] := f_local_dirty.key_at(index);
    end;

    state_changed := false;
    try
        { Pass 1: record missing files/prefixes and expand newly-appeared
          directories before processing files so folder renames see both old
          missing paths and all nested new files in the same pass. }
        for index := 0 to Length(dirty_paths) - 1 do
        begin
            relative_path := dirty_paths[index];

            if file_is_filtered(relative_path, false) then
            begin
                clear_missing_local_file(relative_path);
                f_local_dirty.remove(relative_path);
                continue;
            end;

            if f_active_transfers.contains(relative_path) then
            begin
                continue;
            end;

            target_path := local_file_path(relative_path);

            if get_current_file_info(target_path, size, modified) then
            begin
                if seen_files.add_if_absent(relative_path) then
                begin
                    file_paths.Add(relative_path);
                end;
            end
            else if DirectoryExists(target_path) and
                (not nc_path_is_link(target_path)) then
            begin
                clear_missing_local_file(relative_path);
                clear_missing_local_directory_and_ancestors(relative_path);

                if not file_is_filtered(relative_path, true) then
                begin
                    if seen_dirs.add_if_absent(relative_path) then
                    begin
                        dir_list.Add(relative_path);
                    end;

                    if not f_directory_state.contains(relative_path) then
                    begin
                        child_files := Tnc_string_map.create(true);
                        child_dirs := Tnc_string_map.create(false);
                        try
                            collect_files(target_path, relative_path,
                                child_files, child_dirs);

                            for child_index := 0 to child_dirs.count - 1 do
                            begin
                                child_rel := canonical_path(
                                    child_dirs.key_at(child_index));

                                if seen_dirs.add_if_absent(child_rel) then
                                begin
                                    dir_list.Add(child_rel);
                                end;
                            end;

                            for child_index := 0 to child_files.count - 1 do
                            begin
                                child_rel := canonical_path(
                                    child_files.key_at(child_index));
                                f_local_dirty.put(child_rel);

                                if seen_files.add_if_absent(child_rel) then
                                begin
                                    file_paths.Add(child_rel);
                                end;
                            end;
                        finally
                            child_dirs.Free;
                            child_files.Free;
                        end;
                    end;
                end;

                f_local_dirty.remove(relative_path);
            end
            else
            begin
                if not nc_path_exists(target_path) then
                begin
                    if f_state.contains(relative_path) then
                    begin
                        if (not f_capabilities_checked) or
                            (f_last_full_scan = 0) then
                        begin
                            observe_missing_local_file(relative_path);
                        end
                        else
                        begin
                            scope_status := local_delete_scope_status(
                                relative_path);

                            if scope_status = 0 then
                            begin
                                clear_missing_local_file(relative_path);
                            end
                            else if scope_status = 1 then
                            begin
                                restore_missing_local_file(relative_path,
                                    http_client, state_changed);
                            end
                            else
                            begin
                                observe_missing_local_file(relative_path);
                            end;
                        end;
                    end;

                    if (not f_state.contains(relative_path)) or
                        f_directory_state.contains(relative_path) then
                    begin
                        missing_prefixes.put(relative_path);
                    end;
                end;

                f_local_dirty.remove(relative_path);
            end;
        end;

        if missing_prefixes.count > 0 then
        begin
            expand_missing_local_prefixes(missing_prefixes, http_client,
                state_changed);
        end;

        if dir_list.Count > 1 then
        begin
            nc_sort_paths_shallow_first(dir_list);
        end;

        for index := 0 to dir_list.Count - 1 do
        begin
            if Terminated then
            begin
                break;
            end;

            process_directory(dir_list[index], remote_files,
                remote_directories, http_client, state_changed);
        end;

        for index := 0 to file_paths.Count - 1 do
        begin
            if Terminated then
            begin
                break;
            end;

            relative_path := file_paths[index];

            if file_is_filtered(relative_path, false) or
                f_active_transfers.contains(relative_path) then
            begin
                continue;
            end;

            target_path := local_file_path(relative_path);

            if get_current_file_info(target_path, size, modified) then
            begin
                clear_missing_local_file(relative_path);
                file_item := Tnc_sync_file_item.Create;
                file_item.file_path := target_path;
                file_item.relative_path := relative_path;
                file_item.size := size;
                file_item.modified := modified;
                try
                    process_file(file_item, http_client, remote_directories);
                finally
                    file_item.Free;
                end;

                if f_active_transfers.contains(relative_path) or
                    local_path_is_current(relative_path) then
                begin
                    f_local_dirty.remove(relative_path);
                end;
            end;
        end;

        if state_changed then
        begin
            save_state;
        end;
    finally
        file_paths.Free;
        dir_list.Free;
        seen_files.Free;
        seen_dirs.Free;
        missing_prefixes.Free;
        remote_directories.Free;
        remote_files.Free;
    end;
end;

function nc_local_directory_is_empty(const dir_path : string) : Boolean;
var
    search_rec : TSearchRec;
begin
    result := true;

    if FindFirst(IncludeTrailingPathDelimiter(dir_path) + '*',
        faAnyFile, search_rec) = 0 then
    begin
        try
            repeat
                if (search_rec.Name <> '.') and (search_rec.Name <> '..') then
                begin
                    result := false;
                    break;
                end;
            until FindNext(search_rec) <> 0;
        finally
            FindClose(search_rec);
        end;
    end;
end;

function Tnc_sync_engine.has_pending_remote_work_under_prefix(
    const dir_prefix : string) : Boolean;
var
    index : Integer;
    prefix_slash : string;
begin
    result := false;
    prefix_slash := dir_prefix + '/';

    for index := 0 to f_active_transfers.count - 1 do
    begin
        if Copy(f_active_transfers.key_at(index), 1, Length(prefix_slash)) =
            prefix_slash then
        begin
            result := true;
            exit;
        end;
    end;

    for index := 0 to f_deferred_remote_changes.count - 1 do
    begin
        if Copy(f_deferred_remote_changes.key_at(index), 1,
            Length(prefix_slash)) = prefix_slash then
        begin
            result := true;
            exit;
        end;
    end;

    for index := 0 to f_deferred_remote_dir_deletes.count - 1 do
    begin
        if Copy(f_deferred_remote_dir_deletes.key_at(index), 1,
            Length(prefix_slash)) = prefix_slash then
        begin
            result := true;
            exit;
        end;
    end;
end;

procedure Tnc_sync_engine.fetch_remote_directory_tombstones(
    http_client : Tnc_http_client; tombstones : Tnc_string_map);
var
    after_cursor : string;
    arr : TJSONArray;
    data : TJSONData;
    entry_obj : TJSONObject;
    has_more : Boolean;
    index : Integer;
    msg : string;
    norm_path : string;
    page_guard : Integer;
    response : Tnc_http_result;
    response_content : RawByteString;
    url : string;
begin
    tombstones.clear;

    if not f_has_tombstones then
    begin
        exit;
    end;

    after_cursor := '';
    page_guard := 0;

    repeat
        Inc(page_guard);
        url := f_server_url + '/api/v1/tombstones?limit=1000';

        if after_cursor <> '' then
        begin
            url := url + '&after=' + EncodeURLElement(after_cursor);
        end;

        response := http_client.get_text(url, 30000);

        if not response.ok then
        begin
            if (response.status_code = 401) or response.connection_failure then
            begin
                raise Tnc_sync_http_error.create(response);
            end;

            exit;
        end;

        data := nil;
        has_more := false;
        try
            response_content := response.body;
            SetCodePage(response_content, CP_UTF8, false);
            data := GetJSON(UTF8String(response_content));

            if not (data is TJSONObject) or
                (not TJSONObject(data).Get('ok', false)) or
                (not (TJSONObject(data).Find('tombstones') is TJSONArray)) then
            begin
                exit;
            end;

            arr := TJSONArray(TJSONObject(data).Find('tombstones'));

            for index := 0 to arr.Count - 1 do
            begin
                if arr[index] is TJSONObject then
                begin
                    entry_obj := TJSONObject(arr[index]);

                    if (entry_obj.Get('entry_type', '') = 'directory') and
                        (nc_check_relative_path(entry_obj.Get('path', ''),
                        norm_path, msg) = nc_path_ok) then
                    begin
                        tombstones.put(norm_path);
                    end;
                end;
            end;

            has_more := TJSONObject(data).Get('has_more', false);
            after_cursor := TJSONObject(data).Get('next_after', '');

            if has_more and ((after_cursor = '') or (arr.Count = 0)) then
            begin
                has_more := false;
            end;
        finally
            data.Free;
        end;
    until (not has_more) or (page_guard >= 500);
end;

procedure Tnc_sync_engine.process_remote_directory_deletions(
    remote_directories : Tnc_string_map; local_directories : Tnc_string_map;
    read_roots : TStrings; sync_scope_known : Boolean;
    http_client : Tnc_http_client; var state_changed : Boolean);
var
    candidates : TStringList;
    confirmed_deleted : Boolean;
    dir_path : string;
    dir_tombstones : Tnc_string_map;
    index : Integer;
    local_exists : Boolean;
    response : Tnc_http_result;
    target_path : string;
begin
    if (not sync_scope_known) or (f_directory_state.count = 0) then
    begin
        exit;
    end;

    candidates := TStringList.Create;
    dir_tombstones := Tnc_string_map.create(false);
    try
        candidates.CaseSensitive := true;

        for index := 0 to f_directory_state.count - 1 do
        begin
            dir_path := f_directory_state.key_at(index);

            if (not file_is_filtered(dir_path, true)) and
                (not remote_directories.contains(dir_path)) and
                remote_path_is_readable(dir_path, read_roots) then
            begin
                candidates.Add(dir_path);
            end;
        end;

        if candidates.Count = 0 then
        begin
            exit;
        end;

        if candidates.Count > 1 then
        begin
            candidates.CustomSort(@nc_compare_paths_deepest_first);
        end;

        if f_has_tombstones and (candidates.Count >= 2) then
        begin
            fetch_remote_directory_tombstones(http_client, dir_tombstones);
        end;

        for index := 0 to candidates.Count - 1 do
        begin
            if Terminated then
            begin
                exit;
            end;

            if (index and $3ff) = 0 then
            begin
                touch_shell_status;
            end;

            dir_path := candidates[index];
            target_path := local_file_path(dir_path);
            local_exists := DirectoryExists(target_path) and
                (not nc_path_is_link(target_path));

            if local_exists and (not nc_local_directory_is_empty(target_path)) then
            begin
                continue;
            end;

            confirmed_deleted := dir_tombstones.contains(dir_path);

            if not confirmed_deleted then
            begin
                response := http_client.get_text(f_server_url +
                    '/api/v1/directories/entries?path=' +
                    EncodeURLElement(dir_path) + '&limit=1', 30000);

                if response.ok then
                begin
                    remote_directories.put(dir_path);
                    continue;
                end;

                if response.status_code <> 404 then
                begin
                    if (response.status_code = 401) or
                        response.connection_failure then
                    begin
                        raise Tnc_sync_http_error.create(response);
                    end;

                    add_event(nc_sync_error, dir_path,
                        'Unable to confirm remote directory deletion: ' +
                        response.error_message, response.status_code);
                    continue;
                end;
            end;

            if local_exists then
            begin
                if not RemoveDir(target_path) then
                begin
                    continue;
                end;

                f_verified_link_free_dirs.remove(
                    ExcludeTrailingPathDelimiter(target_path));
                add_event(nc_sync_deleted, dir_path, '', 200);
            end;

            f_deferred_remote_dir_deletes.remove(dir_path);
            clear_missing_local_directory(dir_path);
            f_directory_state.remove(dir_path);
            forget_case_path(dir_path);
            local_directories.remove(dir_path);
            state_changed := true;
        end;
    finally
        dir_tombstones.Free;
        candidates.Free;
    end;
end;

procedure Tnc_sync_engine.process_remote_change_directory(
    relative_path : string; action : string);
var
    ancestor : string;
    in_state : Boolean;
    slash_pos : Integer;
    target_path : string;
begin
    if file_is_filtered(relative_path, true) then
    begin
        exit;
    end;

    target_path := local_file_path(relative_path);
    in_state := f_directory_state.contains(relative_path);

    if action = 'upsert' then
    begin
        f_deferred_remote_dir_deletes.remove(relative_path);
        ancestor := relative_path;
        slash_pos := LastDelimiter('/', ancestor);

        while slash_pos > 0 do
        begin
            ancestor := Copy(ancestor, 1, slash_pos - 1);
            f_deferred_remote_dir_deletes.remove(ancestor);
            slash_pos := LastDelimiter('/', ancestor);
        end;

        if in_state and (not nc_path_exists(target_path)) and
            (local_directory_delete_scope_status(relative_path) = 2) then
        begin
            observe_missing_local_directory(relative_path);
            exit;
        end;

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
        f_verified_link_free_dirs.put(ExcludeTrailingPathDelimiter(target_path));
        clear_missing_local_directory_and_ancestors(relative_path);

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

    if in_state then
    begin
        if has_pending_remote_work_under_prefix(relative_path) then
        begin
            f_deferred_remote_dir_deletes.put(relative_path);
            exit;
        end;

        if DirectoryExists(target_path) then
        begin
            if (not nc_local_directory_is_empty(target_path)) or
                (not RemoveDir(target_path)) then
            begin
                exit;
            end;

            f_verified_link_free_dirs.remove(
                ExcludeTrailingPathDelimiter(target_path));
        end;

        f_deferred_remote_dir_deletes.remove(relative_path);
        clear_missing_local_directory(relative_path);
        f_directory_state.remove(relative_path);
        forget_case_path(relative_path);
        save_state;
        add_event(nc_sync_deleted, relative_path, '', 200);
    end;
end;

procedure Tnc_sync_engine.process_remote_change_file(
    relative_path : string; action : string;
    http_client : Tnc_http_client; has_event_metadata : Boolean;
    event_size : Int64; event_hash : string);
var
    current_hash : string;
    current_modified : Int64;
    current_size : Int64;
    data : TJSONData;
    decision : Tnc_sync_decision;
    local_files : Tnc_string_map;
    local_item : Tnc_sync_file_item;
    local_state : Tnc_local_file_state;
    remote_item : Tnc_sync_remote_item;
    response : Tnc_http_result;
    response_content : RawByteString;
    signature : string;
    state_item : Tnc_sync_state_item;
    state_obj : TObject;
    target_path : string;
begin
    if file_is_filtered(relative_path, false) then
    begin
        exit;
    end;

    if f_active_transfers.contains(relative_path) then
    begin
        exit;
    end;

    target_path := local_file_path(relative_path);

    if action = 'delete' then
    begin
        if not f_state.try_get_object(relative_path, state_obj) then
        begin
            exit;
        end;

        state_item := Tnc_sync_state_item(state_obj);

        if get_current_file_info(target_path, current_size,
            current_modified) then
        begin
            local_state := nc_make_local_file(current_size, current_modified);
            signature := file_signature(current_size, current_modified);
        end
        else if nc_path_exists(target_path) then
        begin
            local_state := nc_make_local_other;
            signature := 'local-directory';
        end
        else
        begin
            local_state := nc_make_local_missing;
            signature := 'remote-delete-missing';
        end;

        if failure_is_waiting(relative_path, signature) then
        begin
            exit;
        end;

        decision := nc_decide_file_sync(
            nc_make_baseline_file(state_item.size, state_item.modified,
                state_item.content_hash),
            local_state, nc_make_remote_missing(true),
            nc_make_sync_options(false, false));

        if decision.action = nc_sync_action_need_local_hash then
        begin
            current_hash := nc_sha256_file(target_path,
                @transfer_cancelled);
            local_state := nc_make_local_hashed_file(current_size,
                current_modified, current_hash);
            decision := nc_decide_file_sync(
                nc_make_baseline_file(state_item.size, state_item.modified,
                    state_item.content_hash),
                local_state, nc_make_remote_missing(true),
                nc_make_sync_options(false, false));
        end;

        case decision.action of
            nc_sync_action_conflict:
            begin
                if local_state.kind = nc_local_entry_file then
                begin
                    set_shell_status(target_path, nc_shell_status_error);
                end;

                add_event(nc_sync_conflict, relative_path,
                    nc_sync_conflict_message(decision.conflict_reason, true),
                    409);
                register_failure(relative_path, signature,
                    nc_sync_conflict_retry_delay_ms, '', nc_work_delete,
                    state_item.size, true,
                    nc_sync_conflict_message(decision.conflict_reason, true));
                exit;
            end;

            nc_sync_action_delete_local:
            begin
                if not stage_deleted_file_for_remote_move(relative_path,
                    target_path, state_item.content_hash) then
                begin
                    if not SysUtils.DeleteFile(target_path) then
                    begin
                        raise Exception.Create(
                            'Unable to delete the local file after remote deletion.');
                    end;
                end;
            end;

            nc_sync_action_forget_state:
            begin
            end;
        else
            exit;
        end;

        clear_missing_local_file(relative_path);
        f_work_queue.complete_path(relative_path);
        f_state.remove(relative_path);
        forget_case_path(relative_path);
        save_state;
        set_shell_status(target_path, nc_shell_status_none);
        add_event(nc_sync_deleted, relative_path, '', 200);
        exit;
    end;

    if action <> 'upsert' then
    begin
        raise Exception.Create('Server returned an unknown file change.');
    end;

    data := nil;
    remote_item := nil;
    local_item := nil;
    local_files := Tnc_string_map.create(true, 1);
    try
        if has_event_metadata then
        begin
            remote_item := Tnc_sync_remote_item.Create;
            remote_item.relative_path := relative_path;
            remote_item.size := event_size;
            remote_item.content_hash := LowerCase(event_hash);
        end
        else
        begin
            response := http_client.get_text(f_server_url +
                '/api/v1/files/metadata?path=' +
                EncodeURLElement(relative_path), 30000);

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

            response_content := response.body;
            SetCodePage(response_content, CP_UTF8, false);
            data := GetJSON(UTF8String(response_content));

            if not (data is TJSONObject) or
                (not TJSONObject(data).Get('ok', false)) or
                (TJSONObject(data).Get('path', '') <> relative_path) then
            begin
                raise Exception.Create(
                    'Server returned invalid file metadata.');
            end;

            remote_item := Tnc_sync_remote_item.Create;
            remote_item.relative_path := relative_path;
            remote_item.size := TJSONObject(data).Get('size', Int64(-1));
            remote_item.content_hash := LowerCase(TJSONObject(data).Get(
                'sha256', ''));
        end;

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
            local_files.put(relative_path, local_item);
            local_item := nil;
        end;

        process_remote_file(remote_item, local_files, false);
    finally
        local_item.Free;
        remote_item.Free;
        data.Free;
        local_files.Free;
    end;
end;

{ Applies one remote file change. A failure that belongs to this path is
  reported and registered for a delayed retry, and false is returned so the
  caller keeps the change; one unreadable or unwritable path must not stop
  the change poll for everything else. }
function Tnc_sync_engine.apply_remote_change_file(relative_path : string;
    action : string; http_client : Tnc_http_client;
    has_event_metadata : Boolean; event_size : Int64;
    event_hash : string) : Boolean;
var
    failure_item : Tnc_sync_failure_item;
    failure_obj : TObject;
    remote_hash : string;
    signature : string;
    status_code : Integer;
begin
    result := false;

    try
        process_remote_change_file(relative_path, action, http_client,
            has_event_metadata, event_size, event_hash);
        result := true;
    except
        on err : Exception do
        begin
            if nc_sync_error_stops_engine(err) then
            begin
                raise;
            end;

            status_code := 0;

            if err is Tnc_error then
            begin
                status_code := Tnc_error(err).http_status;
            end;

            { Keep the signature of an earlier failure so the delay keeps
              growing. }
            remote_hash := '';

            if f_failures.try_get_object(relative_path, failure_obj) then
            begin
                failure_item := Tnc_sync_failure_item(failure_obj);
                signature := failure_item.signature;
                remote_hash := failure_item.remote_hash;
            end
            else
            begin
                signature := 'remote-change';
            end;

            add_event(nc_sync_error, relative_path, err.Message, status_code);
            register_failure(relative_path, signature,
                f_retry_delay_ms, remote_hash, nc_work_download, -1,
                (status_code = 409) or (status_code = 412), err.Message);
        end;
    end;
end;

procedure Tnc_sync_engine.process_deferred_remote_changes(
    http_client : Tnc_http_client);
var
    dir_list : TStringList;
    dir_path : string;
    index : Integer;
    relative_path : string;
    response : Tnc_http_result;
begin
    for index := f_deferred_remote_changes.count - 1 downto 0 do
    begin
        relative_path := f_deferred_remote_changes.key_at(index);

        { A failed path keeps its deferred change until the retry delay
          has passed; processing it now would skip and drop it. }
        if f_active_transfers.contains(relative_path) or
            failure_pending(relative_path) then
        begin
            continue;
        end;

        { The server metadata decides between update and deletion. }
        if apply_remote_change_file(relative_path, 'upsert',
            http_client) then
        begin
            f_deferred_remote_changes.delete_at(index);
        end;
    end;

    if f_deferred_remote_dir_deletes.count > 0 then
    begin
        dir_list := TStringList.Create;
        try
            dir_list.CaseSensitive := true;

            for index := 0 to f_deferred_remote_dir_deletes.count - 1 do
            begin
                dir_list.Add(f_deferred_remote_dir_deletes.key_at(index));
            end;

            if dir_list.Count > 1 then
            begin
                dir_list.CustomSort(@nc_compare_paths_deepest_first);
            end;

            for index := 0 to dir_list.Count - 1 do
            begin
                dir_path := dir_list[index];

                if has_pending_remote_work_under_prefix(dir_path) then
                begin
                    continue;
                end;

                f_deferred_remote_dir_deletes.remove(dir_path);

                if f_directory_state.contains(dir_path) then
                begin
                    response := http_client.get_text(f_server_url +
                        '/api/v1/directories/entries?path=' +
                        EncodeURLElement(dir_path) + '&limit=1', 30000);

                    if response.status_code = 404 then
                    begin
                        process_remote_change_directory(dir_path, 'delete');
                    end;
                end;
            end;
        finally
            dir_list.Free;
        end;
    end;
end;

function nc_try_parse_change_cursor_sequence(const cursor_text : string;
    out sequence : Int64) : Boolean;
var
    colon_pos : Integer;
    index : Integer;
begin
    result := false;
    sequence := 0;
    colon_pos := Pos(':', cursor_text);

    if (colon_pos <> 33) or (Length(cursor_text) < 34) then
    begin
        exit;
    end;

    for index := 1 to 32 do
    begin
        if not (cursor_text[index] in ['0'..'9', 'a'..'f', 'A'..'F']) then
        begin
            exit;
        end;
    end;

    result := TryStrToInt64(Copy(cursor_text, 34, MaxInt), sequence) and
        (sequence >= 0);
end;

function nc_cursor_rolled_back(const previous_cursor : string;
    const next_cursor : string) : Boolean;
var
    next_seq : Int64;
    prev_seq : Int64;
begin
    result := nc_try_parse_change_cursor_sequence(previous_cursor, prev_seq) and
        nc_try_parse_change_cursor_sequence(next_cursor, next_seq) and
        (prev_seq > next_seq);
end;

procedure Tnc_sync_engine.reset_baseline_for_server_rollback;
var
    index : Integer;
begin
    for index := f_missing_files.count - 1 downto 0 do
    begin
        clear_missing_local_file(f_missing_files.key_at(index));
    end;

    f_missing_directories.clear;
    f_deferred_remote_changes.clear;
    f_deferred_remote_dir_deletes.clear;
    f_remote_move_targets.clear;
    f_pending.clear;
    f_failures.clear;
    f_state.clear;
    f_directory_state.clear;
    rebuild_case_paths(nil, nil, nil);
end;

procedure Tnc_sync_engine.verify_saved_cursor_not_ahead(
    http_client : Tnc_http_client);
var
    cursor : string;
    data : TJSONData;
    reset_required : Boolean;
    response : Tnc_http_result;
    response_content : RawByteString;
begin
    if f_remote_cursor = '' then
    begin
        exit;
    end;

    response := http_client.get_text(f_server_url +
        '/api/v1/changes?limit=1&cursor=' +
        EncodeURLElement(f_remote_cursor), 30000);

    if not response.ok then
    begin
        raise Tnc_sync_http_error.create(response);
    end;

    response_content := response.body;
    SetCodePage(response_content, CP_UTF8, false);
    data := GetJSON(UTF8String(response_content));
    try
        if (data is TJSONObject) and TJSONObject(data).Get('ok', false) then
        begin
            cursor := TJSONObject(data).Get('cursor', '');
            reset_required := TJSONObject(data).Get('reset_required', false);

            if reset_required and (Length(cursor) <= 96) and
                nc_cursor_rolled_back(f_remote_cursor, cursor) then
            begin
                reset_baseline_for_server_rollback;
                f_remote_cursor := cursor;
                save_state;
            end;
        end;
    finally
        data.Free;
    end;
end;

{ Runs a full reconciliation. A failed scan is retried after 2, 4, 8 ...
  seconds, at most five minutes apart, instead of on every loop pass. }
procedure Tnc_sync_engine.run_scheduled_scan(http_client : Tnc_http_client);
var
    delay_ms : QWord;
begin
    { Without a cursor the next change poll takes one and requests the
      scan, so nothing changed during the scan can be missed. }
    if (f_remote_cursor = '') or (GetTickCount64 < f_scan_retry_at) then
    begin
        InterlockedExchange(f_scan_requested, 1);
        exit;
    end;

    try
        if (f_last_full_scan = 0) and (f_remote_cursor <> '') then
        begin
            verify_saved_cursor_not_ahead(http_client);
        end;

        run_scan(http_client);
        f_last_full_scan := GetTickCount64;
        f_scan_failures := 0;
        f_scan_retry_at := 0;
        InterlockedIncrement(f_completed_scans);
    except
        if f_scan_failures < 8 then
        begin
            Inc(f_scan_failures);
        end;

        delay_ms := QWord(1000) shl f_scan_failures;

        if delay_ms > 300000 then
        begin
            delay_ms := 300000;
        end;

        f_scan_retry_at := GetTickCount64 + delay_ms;
        InterlockedExchange(f_scan_requested, 1);
        raise;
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
    event_hash : string;
    event_sequence : Int64;
    event_size : Int64;
    has_event_metadata : Boolean;
    has_more : Boolean;
    index : Integer;
    later_index : Integer;
    later_message : string;
    later_path : string;
    message : string;
    normalized_path : string;
    previous_cursor : string;
    reset_required : Boolean;
    response : Tnc_http_result;
    response_content : RawByteString;
    status : Tnc_path_status;
begin
    process_deferred_remote_changes(http_client);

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
                { The new cursor is taken before the reconciliation scan, so
                  nothing that changes during the scan is missed. Changes
                  since the last snapshot are not in the log, so a snapshot
                  always follows, rate-limited by the main loop. An
                  unhealthy journal answers every poll this way. }
                if nc_cursor_rolled_back(previous_cursor, cursor) then
                begin
                    reset_baseline_for_server_rollback;
                    f_last_full_scan := 0;
                end;

                f_remote_move_targets.clear;
                f_remote_cursor := cursor;
                f_reset_scan_pending := true;
                save_state;

                exit;
            end;

            changes := TJSONArray(TJSONObject(data).Find('changes'));
            prepare_remote_move_targets_for_changes(changes);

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
                    has_event_metadata := (action = 'upsert') and
                        (change_data.Find('size') <> nil) and
                        (change_data.Find('sha256') <> nil);
                    event_size := -1;
                    event_hash := '';

                    if has_event_metadata then
                    begin
                        event_size := change_data.Get('size', Int64(-1));
                        event_hash := LowerCase(
                            change_data.Get('sha256', ''));

                        if (event_size < 0) or
                            (event_size > nc_max_sync_file_bytes) or
                            (not nc_is_sha256_hex(event_hash)) then
                        begin
                            raise Exception.Create(
                                'Server returned invalid file metadata.');
                        end;

                        for later_index := index + 1 to changes.Count - 1 do
                        begin
                            if (changes[later_index] is TJSONObject) and
                                (nc_check_relative_path(
                                TJSONObject(changes[later_index]).Get(
                                'path', ''), later_path, later_message) =
                                nc_path_ok) and
                                (later_path = normalized_path) then
                            begin
                                has_event_metadata := false;
                                break;
                            end;
                        end;
                    end;

                    { Only this path waits for its transfer; later events
                      keep flowing. A restart rescans everything, so a
                      deferred path is never lost. }
                    if f_active_transfers.contains(normalized_path) then
                    begin
                        f_deferred_remote_changes.put(normalized_path);
                        continue;
                    end;

                    { A path that fails is retried from the deferred list;
                      the cursor still moves past its event. }
                    if not apply_remote_change_file(normalized_path, action,
                        http_client, has_event_metadata, event_size,
                        event_hash) then
                    begin
                        f_deferred_remote_changes.put(normalized_path);
                    end;
                end
                else if entry_type = 'directory' then
                begin
                    try
                        process_remote_change_directory(normalized_path,
                            action);
                    except
                        on err : Exception do
                        begin
                            if nc_sync_error_stops_engine(err) then
                            begin
                                raise;
                            end;

                            { The next full scan, which backs off when it
                              fails, reconciles the folder. }
                            add_event(nc_sync_error, normalized_path,
                                err.Message);
                            InterlockedExchange(f_scan_requested, 1);
                        end;
                    end;
                end
                else
                begin
                    raise Exception.Create(
                        'Server returned an invalid change entry type.');
                end;
            end;

            f_remote_move_targets.clear;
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
    dir_path : string;
    directories : Tnc_string_map;
    file_item : Tnc_sync_file_item;
    files : Tnc_string_map;
    index : Integer;
    read_roots : TStringList;
    remote_directories : Tnc_string_map;
    remote_files : Tnc_string_map;
    skipped_remote : Tnc_string_map;
    state_changed : Boolean;
    sync_scope_known : Boolean;
begin
    f_verified_link_free_dirs.clear;
    nc_assert_path_has_no_links(f_folder_path);
    f_verified_link_free_dirs.put(f_folder_path);
    directories := Tnc_string_map.create(false, f_directory_state.count);
    files := Tnc_string_map.create(true, f_state.count);
    read_roots := TStringList.Create;
    nc_initialize_path_list(read_roots);
    skipped_remote := Tnc_string_map.create(false);
    remote_directories := nil;
    remote_files := nil;
    state_changed := false;
    sync_scope_known := false;
    try
        collect_files(f_folder_path, '', files, directories);
        remote_directories := fetch_remote_directories(http_client);
        remote_files := fetch_remote_files(http_client, read_roots,
            sync_scope_known);
        rebuild_case_paths(remote_files, remote_directories, skipped_remote);
        canonicalize_local_lists(files, directories);
        pair_local_moves_in_scan(files, remote_files, remote_directories,
            http_client, state_changed);
        prepare_remote_move_targets_for_scan(remote_files, files, read_roots,
            sync_scope_known);
        process_remote_deletions(remote_files, files, read_roots,
            sync_scope_known, http_client, state_changed);
        f_remote_move_targets.clear;
        process_remote_directory_deletions(remote_directories, directories,
            read_roots, sync_scope_known, http_client, state_changed);

        for index := 0 to remote_directories.count - 1 do
        begin
            if Terminated then
            begin
                exit;
            end;

            if (index and $3ff) = 0 then
            begin
                touch_shell_status;
            end;

            process_remote_directory(remote_directories.key_at(index), files,
                directories, state_changed);
        end;

        for index := 0 to remote_files.count - 1 do
        begin
            if Terminated then
            begin
                exit;
            end;

            if (index and $3ff) = 0 then
            begin
                touch_shell_status;
            end;

            if skipped_remote.contains(remote_files.key_at(index)) then
            begin
                continue;
            end;

            process_remote_file(remote_files.object_at(index), files, true);
        end;

        publish_shell_status(files);

        for index := 0 to directories.count - 1 do
        begin
            if Terminated then
            begin
                exit;
            end;

            if (index and $3ff) = 0 then
            begin
                touch_shell_status;
            end;

            dir_path := directories.key_at(index);

            if (not sync_scope_known) or remote_path_is_readable(
                dir_path, read_roots) then
            begin
                process_directory(dir_path, remote_files,
                    remote_directories, http_client, state_changed);
            end;
        end;

        for index := 0 to files.count - 1 do
        begin
            if Terminated then
            begin
                exit;
            end;

            if (index and $3ff) = 0 then
            begin
                touch_shell_status;
            end;

            file_item := Tnc_sync_file_item(files.object_at(index));

            if (not sync_scope_known) or remote_path_is_readable(
                file_item.relative_path, read_roots) then
            begin
                process_file(file_item);
            end;
        end;

        for index := f_pending.count - 1 downto 0 do
        begin
            if not files.contains(f_pending.key_at(index)) then
            begin
                f_pending.delete_at(index);
            end;
        end;

        for index := f_directory_state.count - 1 downto 0 do
        begin
            dir_path := f_directory_state.key_at(index);

            if (not directories.contains(dir_path)) and
                (not remote_directories.contains(dir_path)) then
            begin
                clear_missing_local_directory(dir_path);
                forget_case_path(dir_path);
                f_directory_state.delete_at(index);
                state_changed := true;
            end;
        end;

        if state_changed then
        begin
            save_state;
        end;
    finally
        remote_files.Free;
        remote_directories.Free;
        files.Free;
        directories.Free;
        read_roots.Free;
        skipped_remote.Free;
    end;
end;

{ Records the path and each of its parent folders. Folding works per code
  point, so the key of a path is the folded segments joined with '/'. }
function Tnc_sync_engine.cached_local_hash(relative_path : string;
    file_path : string; size : Int64; modified : Int64) : string;
var
    cache_obj : TObject;
    current_modified : Int64;
    current_size : Int64;
    item : Tnc_local_hash_item;
begin
    item := nil;

    if f_local_hash_cache.try_get_object(relative_path, cache_obj) then
    begin
        item := Tnc_local_hash_item(cache_obj);

        if (item.size = size) and (item.modified = modified) then
        begin
            result := item.content_hash;
            exit;
        end;
    end;

    result := nc_sha256_file(file_path, @transfer_cancelled);

    { Keep the hash only if the file is still the version that was listed. }
    if (not get_current_file_info(file_path, current_size,
        current_modified)) or (current_size <> size) or
        (current_modified <> modified) then
    begin
        exit;
    end;

    if not Assigned(item) then
    begin
        if f_local_hash_cache.count >= 50000 then
        begin
            f_local_hash_cache.clear;
        end;

        item := Tnc_local_hash_item.Create;
        f_local_hash_cache.put(relative_path, item);
    end;

    item.size := size;
    item.modified := modified;
    item.content_hash := result;
end;

procedure Tnc_sync_engine.report_skipped_path(raw_path : string;
    message : string);
begin
    if (raw_path = '') or f_reported_skipped_paths.contains(raw_path) then
    begin
        exit;
    end;

    { Bounded so a folder full of unsupported names cannot grow memory. }
    if f_reported_skipped_paths.count < 10000 then
    begin
        f_reported_skipped_paths.put(raw_path);
    end;

    add_event(nc_sync_skipped, raw_path,
        'This item is not synchronized: ' + message, 422);
end;

function nc_case_bucket_contains(const bucket_value : string;
    const spelling : string) : Boolean;
var
    part : string;
    start_pos : Integer;
    stop_pos : Integer;
begin
    if Pos(#1, bucket_value) = 0 then
    begin
        result := bucket_value = spelling;
        exit;
    end;

    result := false;
    start_pos := 1;

    while start_pos <= Length(bucket_value) do
    begin
        stop_pos := start_pos;

        while (stop_pos <= Length(bucket_value)) and
            (bucket_value[stop_pos] <> #1) do
        begin
            Inc(stop_pos);
        end;

        part := Copy(bucket_value, start_pos, stop_pos - start_pos);

        if part = spelling then
        begin
            result := true;
            exit;
        end;

        start_pos := stop_pos + 1;
    end;
end;

function nc_case_bucket_remove(const bucket_value : string;
    const spelling : string) : string;
var
    part : string;
    start_pos : Integer;
    stop_pos : Integer;
begin
    if Pos(#1, bucket_value) = 0 then
    begin
        if bucket_value = spelling then
        begin
            result := '';
        end
        else
        begin
            result := bucket_value;
        end;

        exit;
    end;

    result := '';
    start_pos := 1;

    while start_pos <= Length(bucket_value) do
    begin
        stop_pos := start_pos;

        while (stop_pos <= Length(bucket_value)) and
            (bucket_value[stop_pos] <> #1) do
        begin
            Inc(stop_pos);
        end;

        part := Copy(bucket_value, start_pos, stop_pos - start_pos);

        if part <> spelling then
        begin
            if result <> '' then
            begin
                result := result + #1;
            end;

            result := result + part;
        end;

        start_pos := stop_pos + 1;
    end;
end;

function nc_case_bucket_resolve(const bucket_value : string;
    const relative_path : string) : string;
var
    best_match : string;
    part : string;
    start_pos : Integer;
    stop_pos : Integer;
begin
    if Pos(#1, bucket_value) = 0 then
    begin
        result := bucket_value;
        exit;
    end;

    best_match := '';
    start_pos := 1;

    while start_pos <= Length(bucket_value) do
    begin
        stop_pos := start_pos;

        while (stop_pos <= Length(bucket_value)) and
            (bucket_value[stop_pos] <> #1) do
        begin
            Inc(stop_pos);
        end;

        part := Copy(bucket_value, start_pos, stop_pos - start_pos);

        if part = relative_path then
        begin
            result := relative_path;
            exit;
        end;

        if (best_match = '') or
            (nc_compare_byte_strings(part, best_match) < 0) then
        begin
            best_match := part;
        end;

        start_pos := stop_pos + 1;
    end;

    result := best_match;
end;

procedure Tnc_sync_engine.remember_case_path(relative_path : string);
var
    existing : string;
    index : Integer;
    key : string;
    map_index : Integer;
    prefix_spelling : string;
    segment_start : Integer;
begin
    key := '';
    segment_start := 1;

    for index := 1 to Length(relative_path) + 1 do
    begin
        if (index > Length(relative_path)) or (relative_path[index] = '/') then
        begin
            if key <> '' then
            begin
                key := key + '/';
            end;

            key := key + nc_path_case_key(Copy(relative_path, segment_start,
                index - segment_start));
            prefix_spelling := Copy(relative_path, 1, index - 1);
            map_index := f_case_paths.index_of(key);

            if map_index < 0 then
            begin
                f_case_paths.put(key, nil, prefix_spelling);
            end
            else
            begin
                existing := f_case_paths.value_at(map_index);

                if not nc_case_bucket_contains(existing, prefix_spelling) then
                begin
                    f_case_paths.set_value_at(map_index,
                        existing + #1 + prefix_spelling);
                end;
            end;

            segment_start := index + 1;
        end;
    end;
end;

{ Removes the entry of a path that is no longer synchronized, so a new
  local file is not given the spelling of a deleted one. Entries of its
  parent folders stay; other items may still use them. }
procedure Tnc_sync_engine.forget_case_path(relative_path : string);
var
    entry_index : Integer;
    index : Integer;
    key : string;
    segment_start : Integer;
    updated : string;
begin
    key := '';
    segment_start := 1;

    for index := 1 to Length(relative_path) + 1 do
    begin
        if (index > Length(relative_path)) or (relative_path[index] = '/') then
        begin
            if key <> '' then
            begin
                key := key + '/';
            end;

            key := key + nc_path_case_key(Copy(relative_path, segment_start,
                index - segment_start));
            segment_start := index + 1;
        end;
    end;

    entry_index := f_case_paths.index_of(key);

    if entry_index >= 0 then
    begin
        updated := nc_case_bucket_remove(f_case_paths.value_at(entry_index),
            relative_path);

        if updated = '' then
        begin
            f_case_paths.delete_at(entry_index);
        end
        else
        begin
            f_case_paths.set_value_at(entry_index, updated);
        end;
    end;
end;

{ Rebuilds the case map from the synchronized state and, during a scan, the
  remote lists. On Windows a remote file whose path differs from another
  remote file only in letter case cannot be stored next to it; it is added to
  skipped_remote and reported instead of looping on conflicts. }
procedure Tnc_sync_engine.rebuild_case_paths(remote_files : Tnc_string_map;
    remote_directories : Tnc_string_map; skipped_remote : Tnc_string_map);
var
    first_paths : Tnc_string_map;
    first_spelling : string;
    index : Integer;
    key : string;
    remote_path : string;
begin
    f_case_paths.clear;

    if Assigned(remote_files) then
    begin
        first_paths := Tnc_string_map.create(false, remote_files.count);
        try
            for index := 0 to remote_files.count - 1 do
            begin
                remote_path := remote_files.key_at(index);
                key := nc_path_case_key(remote_path);

                if first_paths.try_get_value(key, first_spelling) then
                begin
                    {$IFDEF WINDOWS}
                    if Assigned(skipped_remote) then
                    begin
                        skipped_remote.put(remote_path);
                        add_event(nc_sync_conflict, remote_path,
                            'The server has both "' + first_spelling +
                            '" and "' + remote_path +
                            '", which differ only in letter case. Windows can keep only one of them; rename one on the server.',
                            409);
                        continue;
                    end;
                    {$ENDIF}
                end
                else
                begin
                    first_paths.put(key, nil, remote_path);
                end;

                remember_case_path(remote_path);
            end;
        finally
            first_paths.Free;
        end;
    end;

    if Assigned(remote_directories) then
    begin
        for index := 0 to remote_directories.count - 1 do
        begin
            remember_case_path(remote_directories.key_at(index));
        end;
    end;

    for index := 0 to f_state.count - 1 do
    begin
        remote_path := f_state.key_at(index);

        if (not Assigned(skipped_remote)) or
            (not skipped_remote.contains(remote_path)) then
        begin
            remember_case_path(remote_path);
        end;
    end;

    for index := 0 to f_directory_state.count - 1 do
    begin
        remember_case_path(f_directory_state.key_at(index));
    end;
end;

{ Returns the known spelling of a local path. Only Windows folds case; a
  path whose own entry is unknown keeps its name but takes the known
  spelling of its parent folders, so new files land in the existing remote
  folder instead of creating a second folder that differs only in case. }
function Tnc_sync_engine.canonical_path(relative_path : string) : string;
{$IFDEF WINDOWS}
var
    bucket_value : string;
    key : string;
    separator_index : Integer;
begin
    result := relative_path;

    if (relative_path = '') or f_state.contains(relative_path) or
        f_directory_state.contains(relative_path) then
    begin
        exit;
    end;

    key := nc_path_case_key(relative_path);

    if f_case_paths.try_get_value(key, bucket_value) then
    begin
        result := nc_case_bucket_resolve(bucket_value, relative_path);
        exit;
    end;

    separator_index := LastDelimiter('/', relative_path);

    if separator_index > 1 then
    begin
        result := canonical_path(Copy(relative_path, 1,
            separator_index - 1)) + Copy(relative_path, separator_index,
            MaxInt);
    end;
end;
{$ELSE}
begin
    result := relative_path;
end;
{$ENDIF}

procedure Tnc_sync_engine.canonicalize_local_lists(files : Tnc_string_map;
    directories : Tnc_string_map);
{$IFDEF WINDOWS}
var
    changed : Boolean;
    dir_paths : array of string;
    file_item : Tnc_sync_file_item;
    index : Integer;
    items : TList;
    path : string;
begin
    changed := false;

    for index := 0 to files.count - 1 do
    begin
        file_item := Tnc_sync_file_item(files.object_at(index));
        path := canonical_path(file_item.relative_path);

        if path <> file_item.relative_path then
        begin
            file_item.relative_path := path;
            changed := true;
        end;
    end;

    if changed then
    begin
        items := TList.Create;
        try
            items.Capacity := files.count;

            for index := 0 to files.count - 1 do
            begin
                items.Add(files.object_at(index));
            end;

            files.owns_objects := false;
            files.clear;
            files.owns_objects := true;
            files.reserve(items.Count);

            for index := 0 to items.Count - 1 do
            begin
                file_item := Tnc_sync_file_item(items[index]);

                if not files.add_if_absent(file_item.relative_path,
                    file_item) then
                begin
                    { Only possible in a folder with per-directory case
                      sensitivity; such an entry keeps no mapped name. }
                    file_item.Free;
                end;
            end;
        finally
            items.Free;
        end;
    end;

    dir_paths := nil;
    changed := false;

    for index := 0 to directories.count - 1 do
    begin
        path := canonical_path(directories.key_at(index));

        if path <> directories.key_at(index) then
        begin
            changed := true;
            break;
        end;
    end;

    if changed then
    begin
        SetLength(dir_paths, directories.count);

        for index := 0 to directories.count - 1 do
        begin
            dir_paths[index] := canonical_path(directories.key_at(index));
        end;

        directories.clear;
        directories.reserve(Length(dir_paths));

        for index := 0 to Length(dir_paths) - 1 do
        begin
            directories.add_if_absent(dir_paths[index]);
        end;
    end;
end;
{$ELSE}
begin
end;
{$ENDIF}

procedure Tnc_sync_engine.sleep_interruptible(delay_ms : Integer);
var
    remaining : Integer;
    step : Integer;
begin
    remaining := delay_ms;

    while (remaining > 0) and (not Terminated) do
    begin
        if (InterlockedCompareExchange(f_scan_requested, 0, 0) <> 0) or
            (InterlockedExchange(f_wake_requested, 0) <> 0) then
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

            http_client := create_configured_http_client;
            f_watcher := Tnc_directory_watcher.create(f_folder_path);
            f_watcher.Start;
            start_transfer_workers;
            add_event(nc_sync_started, '', '');

            { The first loop pass reconciles: with a saved cursor it scans at
              once; without one the change poll takes a cursor first. A
              failure there is reported and retried with backoff instead of
              stopping the engine. }
            f_last_full_scan := 0;
            f_last_remote_poll := 0;

            if f_remote_cursor <> '' then
            begin
                InterlockedExchange(f_scan_requested, 1);
            end;

            while not Terminated do
            begin
                try
                    f_verified_link_free_dirs.clear;
                    touch_shell_status;

                    if not f_capabilities_checked then
                    begin
                        ensure_server_capabilities(http_client);
                    end;

                    process_transfer_results;
                    process_work_commands;
                    drain_directory_changes;
                    process_local_changes(http_client);
                    process_missing_local_files(http_client);
                    process_missing_local_directories(http_client);

                    if not f_mass_delete_prompted then
                    begin
                        now_tick := GetTickCount64;
                        full_scan_requested :=
                            InterlockedExchange(f_scan_requested, 0) <> 0;

                        if f_reset_scan_pending and ((f_last_full_scan = 0) or
                            (now_tick - f_last_full_scan >=
                            nc_sync_reset_scan_interval_ms)) then
                        begin
                            f_reset_scan_pending := false;
                            full_scan_requested := true;
                        end;

                        {$IFNDEF WINDOWS}
                        if now_tick - f_last_full_scan >=
                            f_fallback_scan_interval_ms then
                        begin
                            full_scan_requested := true;
                        end;
                        {$ENDIF}

                        if full_scan_requested or
                            (now_tick - f_last_full_scan >=
                            nc_sync_full_reconcile_interval_ms) then
                        begin
                            run_scheduled_scan(http_client);
                        end;

                        if (f_deferred_remote_changes.count > 0) or
                            (f_deferred_remote_dir_deletes.count > 0) then
                        begin
                            process_deferred_remote_changes(http_client);
                        end;

                        if (f_last_remote_poll = 0) or
                            (now_tick - f_last_remote_poll >=
                            QWord(f_scan_interval_ms)) then
                        begin
                            { A failed poll also waits for the next interval. }
                            f_last_remote_poll := GetTickCount64;
                            poll_remote_changes(http_client);
                            f_last_remote_poll := GetTickCount64;
                        end;

                        process_missing_local_files(http_client);
                        process_missing_local_directories(http_client);
                    end;

                    process_transfer_results;
                    flush_state(false);
                except
                    on err : Tnc_error do
                    begin
                        f_shell_status.clear;

                        if Copy(err.code, 1, 7) = 'folder_' then
                        begin
                            raise;
                        end;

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
