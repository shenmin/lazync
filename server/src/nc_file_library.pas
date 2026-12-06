unit nc_file_library;

{$mode objfpc}{$H+}

interface

uses
    Classes,
    SyncObjs,
    nc_hash,
    nc_hash_index,
    nc_tombstone_store;

type
    Tnc_path_access_check = procedure(const relative_path : string) of object;
    Tnc_library_change_kind = (
        nc_library_file_upsert,
        nc_library_file_delete,
        nc_library_directory_upsert,
        nc_library_directory_delete
    );

    Tnc_library_change_handler = procedure(kind : Tnc_library_change_kind;
        relative_path : string; source_path : string;
        file_size : Int64; content_hash : string;
        file_id : string) of object;

    Tnc_file_entry = record
        relative_path : string;
        size : Int64;
        modified_unix : Int64;
        sha256 : string;
    end;

    Tnc_file_entries = array of Tnc_file_entry;

    Tnc_directory_entry = record
        relative_path : string;
    end;

    Tnc_directory_entries = array of Tnc_directory_entry;

    Tnc_library_entry = record
        relative_path : string;
        name : string;
        is_directory : Boolean;
        size : Int64;
        modified_unix : Int64;
    end;

    Tnc_library_entries = array of Tnc_library_entry;

    Tnc_trash_entry = record
        trash_id : string;
        relative_path : string;
        file_id : string;
        size : Int64;
        deleted_unix : Int64;
    end;

    Tnc_trash_entries = array of Tnc_trash_entry;

    Tnc_file_library = class
    private
        f_root_path : string;
        f_default_version_count : Integer;
        f_directory_list_cache : TStringList;
        f_file_list_cache : TStringList;
        f_hash_index : Tnc_hash_index;
        f_tombstones : Tnc_tombstone_store;
        f_tombstone_retention_days : Integer;
        f_listing_cache_valid : Boolean;
        f_lock : TCriticalSection;
        f_instance_lock : TFileStream;
        f_on_change : Tnc_library_change_handler;
        procedure acquire_instance_lock_unlocked;
        procedure cleanup_temp_files_unlocked;
        procedure collect_listing_unlocked(current_path : string;
            relative_prefix : string; file_list : TStrings;
            directory_list : TStrings; max_count : Integer;
            var scanned_count : Integer);
        function create_live_directory_unlocked(relative_path : string;
            allow_existing : Boolean) : Boolean;
        procedure ensure_listing_cache_unlocked(max_count : Integer);
        procedure ensure_parent_dir_unlocked(file_path : string);
        function file_id_mapping_path_unlocked(relative_path : string) : string;
        function find_file_id_unlocked(relative_path : string; create_if_missing : Boolean) : string;
        function get_files_path : string;
        function get_index_path : string;
        function get_meta_path : string;
        function get_versions_path : string;
        function get_trash_path : string;
        function get_tmp_path : string;
        function get_locks_path : string;
        function legacy_file_id_unlocked(relative_path : string) : string;
        function current_hash_unlocked(relative_path : string;
            target_path : string) : string;
        procedure current_size_and_hash_unlocked(relative_path : string;
            target_path : string; out size : Int64;
            out content_hash : string);
        procedure seed_hash_unlocked(relative_path : string;
            target_path : string; content_hash : string);
        function live_directory_path_unlocked(relative_path : string) : string;
        function live_file_path_unlocked(relative_path : string) : string;
        function make_tmp_path_unlocked : string;
        function make_version_dir_unlocked(relative_path : string; create_mapping : Boolean) : string;
        function normalize_directory_path_unlocked(relative_path : string) : string;
        function normalize_library_path_unlocked(relative_path : string) : string;
        procedure invalidate_listing_cache_unlocked;
        procedure notify_change_unlocked(kind : Tnc_library_change_kind;
            relative_path : string; source_path : string = '';
            file_size : Int64 = -1; content_hash : string = '';
            file_id : string = '');
        procedure recover_transaction_unlocked(transaction_path : string);
        procedure recover_transactions_unlocked;
        procedure remove_hash_cache_unlocked(relative_path : string);
        procedure set_default_version_count(value : Integer);
        procedure set_tombstone_retention_days(value : Integer);
        function get_tombstones_purged_before_unix : Int64;
        function delete_live_file_to_trash_unlocked(normalized_path : string;
            expected_current_hash : string) : string;
        function create_version_unlocked(relative_path : string;
            purge_versions : Boolean = true;
            live_file_replaced : Boolean = false) : string;
        function list_versions_unlocked(relative_path : string) : TStringList;
        procedure purge_old_versions_unlocked(relative_path : string);
        function list_directory_page(use_after : Boolean;
            after_path : string; offset : Integer; limit : Integer;
            max_count : Integer; visible_roots : TStrings;
            out total_count : Integer; out next_after : string;
            out has_more : Boolean) : Tnc_directory_entries;
        function list_file_page(use_after : Boolean; after_path : string;
            offset : Integer; limit : Integer; max_count : Integer;
            include_hash : Boolean; allowed_roots : TStrings;
            out total_count : Integer; out next_after : string;
            out has_more : Boolean) : Tnc_file_entries;
        procedure validate_expected_current_unlocked(relative_path : string;
            target_path : string; expected_hash : string);
        procedure validate_file_id_unlocked(value : string);
        procedure validate_trash_id(trash_id : string);
        procedure validate_version_id(version_id : string);
        function read_trash_entry_unlocked(trash_id : string;
            out entry : Tnc_trash_entry) : Boolean;
        procedure write_transaction_unlocked(transaction_path : string; content : RawByteString);
        procedure write_mapping_unlocked(relative_path : string; file_id : string);
        function write_temp_stream(source : TStream; expected_hash : string;
            out actual_hash : string) : string;
        function write_temp_content(content : RawByteString; expected_hash : string;
            out actual_hash : string) : string;
        function replace_live_file_unlocked(normalized_path : string;
            prepared_path : string; content_hash : string;
            expected_current_hash : string) : Int64;
    public
        constructor create(root_path : string);
        destructor destroy; override;
        procedure initialize;
        procedure create_live_directory(relative_path : string);
        function ensure_live_directory(relative_path : string) : Boolean;
        procedure delete_live_directory(relative_path : string);
        procedure delete_live_directory_recursive(relative_path : string;
            max_count : Integer; access_check : Tnc_path_access_check;
            out deleted_files : Integer; out deleted_directories : Integer);
        function directory_exists(relative_path : string) : Boolean;
        function live_file_path(relative_path : string) : string;
        procedure ensure_live_parent(relative_path : string);
        function file_exists(relative_path : string) : Boolean;
        function file_hash(relative_path : string) : string;
        { Hash of the file behind an open live-file stream, from the persistent
          index when the file is unchanged. Never holds the library lock while
          reading content. }
        function stream_hash(relative_path : string; stream : THandleStream;
            cancel_query : Tnc_hash_cancel_query = nil) : string;
        procedure flush_hash_index(only_if_due : Boolean = true);
        function file_matches(relative_path : string; size : Int64;
            content_hash : string) : Boolean;
        function file_id(relative_path : string) : string;
        function open_live_file(relative_path : string) : TFileStream;
        function write_live_file(relative_path : string; content : RawByteString) : Int64;
        function write_live_file_checked(relative_path : string; content : RawByteString;
            expected_content_hash : string; expected_current_hash : string) : Int64;
        function write_live_stream(relative_path : string; source : TStream;
            expected_hash : string;
            expected_current_hash : string = '') : Int64;
        { Moves a fully written file on the library volume into place without
          copying it. The caller vouches for content_hash. }
        function commit_prepared_file(relative_path : string;
            prepared_path : string; content_hash : string;
            expected_current_hash : string) : Int64;
        function create_version(relative_path : string) : string;
        function list_versions(relative_path : string) : TStringList;
        procedure restore_version(relative_path : string; version_id : string);
        function delete_live_file_to_trash(relative_path : string;
            expected_current_hash : string = '') : string;
        function index_entry_path(mapping_hash : string) : string;
        function version_dir_path(current_file_id : string) : string;
        function trash_data_path(trash_id : string) : string;
        function trash_meta_path(trash_id : string) : string;
        function get_trash_entry(trash_id : string;
            out entry : Tnc_trash_entry) : Boolean;
        function list_trash_entries(
            max_count : Integer = 10000) : Tnc_trash_entries;
        function restore_trash_entry(trash_id : string) : string;
        procedure move_live_file(source_relative_path : string; target_relative_path : string);
        procedure move_live_file_checked(source_relative_path : string;
            target_relative_path : string; expected_source_hash : string;
            out moved_size : Int64; out moved_hash : string;
            out moved_file_id : string);
        procedure flush_tombstones(only_if_due : Boolean = true);
        function lookup_tombstone(relative_path : string;
            out entry : Tnc_tombstone_entry) : Boolean;
        function list_tombstones_after(after_path : string; limit : Integer;
            since_unix : Int64; filter : Tnc_tombstone_filter;
            out next_after : string;
            out has_more : Boolean) : Tnc_tombstone_entries;
        function run_tombstone_maintenance(force : Boolean;
            out swept_count : Int64) : Int64;
        procedure list_relative_files(list : TStrings; max_count : Integer = 10000);
        function list_directory(relative_path : string;
            max_count : Integer = 10000) : Tnc_library_entries;
        function list_directory_entries(offset : Integer; limit : Integer;
            max_count : Integer; out total_count : Integer) : Tnc_directory_entries;
        function list_directory_entries_filtered(offset : Integer;
            limit : Integer; max_count : Integer; visible_roots : TStrings;
            out total_count : Integer) : Tnc_directory_entries;
        function list_file_entries(offset : Integer; limit : Integer; max_count : Integer;
            include_hash : Boolean; out total_count : Integer) : Tnc_file_entries;
        function list_file_entries_filtered(offset : Integer; limit : Integer;
            max_count : Integer; include_hash : Boolean; allowed_roots : TStrings;
            out total_count : Integer) : Tnc_file_entries;
        { Key-based pages start after after_path in listing order (empty for
          the first page), so files created or deleted while a client reads
          the list cannot shift or repeat later pages. next_after is the
          cursor for the following page. }
        function list_file_entries_after(after_path : string;
            limit : Integer; max_count : Integer; include_hash : Boolean;
            allowed_roots : TStrings; out total_count : Integer;
            out next_after : string; out has_more : Boolean) : Tnc_file_entries;
        function list_directory_entries_after(after_path : string;
            limit : Integer; max_count : Integer; visible_roots : TStrings;
            out total_count : Integer; out next_after : string;
            out has_more : Boolean) : Tnc_directory_entries;

        property root_path : string read f_root_path;
        property files_path : string read get_files_path;
        property meta_path : string read get_meta_path;
        property versions_path : string read get_versions_path;
        property trash_path : string read get_trash_path;
        property tmp_path : string read get_tmp_path;
        property locks_path : string read get_locks_path;
        property index_path : string read get_index_path;
        property default_version_count : Integer read f_default_version_count write set_default_version_count;
        property tombstone_retention_days : Integer
            read f_tombstone_retention_days write set_tombstone_retention_days;
        property tombstones_purged_before_unix : Int64
            read get_tombstones_purged_before_unix;
        property on_change : Tnc_library_change_handler read f_on_change
            write f_on_change;
    end;

implementation

uses
    DateUtils,
    SysUtils,
    nc_error_codes,
    nc_errors,
    nc_file_ops,
    nc_path_rules,
    nc_storage_schema;

type
    Tnc_index_range = record
        first_index : Integer;
        last_index : Integer;
    end;

    Tnc_index_ranges = array of Tnc_index_range;

    Tnc_integer_array = array of Integer;

constructor Tnc_file_library.create(root_path : string);
begin
    inherited Create;
    f_root_path := ExpandFileName(root_path);
    f_default_version_count := 8;
    f_directory_list_cache := TStringList.Create;
    f_directory_list_cache.CaseSensitive := true;
    f_directory_list_cache.Duplicates := dupError;
    f_file_list_cache := TStringList.Create;
    f_file_list_cache.CaseSensitive := true;
    f_file_list_cache.Duplicates := dupError;
    f_hash_index := nil;
    f_tombstones := nil;
    f_tombstone_retention_days := nc_default_tombstone_retention_days;
    f_listing_cache_valid := false;
    f_lock := TCriticalSection.Create;
    f_instance_lock := nil;
    f_on_change := nil;
end;

procedure Tnc_file_library.invalidate_listing_cache_unlocked;
begin
    f_listing_cache_valid := false;
end;

procedure Tnc_file_library.notify_change_unlocked(
    kind : Tnc_library_change_kind; relative_path : string;
    source_path : string; file_size : Int64; content_hash : string;
    file_id : string);
var
    now_unix : Int64;
begin
    invalidate_listing_cache_unlocked;

    if Assigned(f_tombstones) then
    begin
        now_unix := DateTimeToUnix(Now, false);

        case kind of
            nc_library_file_upsert:
            begin
                if source_path <> '' then
                begin
                    f_tombstones.record_file_tombstone(source_path, now_unix,
                        file_size, content_hash, file_id, relative_path);
                end;

                f_tombstones.remove_tombstone_and_ancestors(relative_path);
            end;

            nc_library_file_delete:
            begin
                f_tombstones.record_file_tombstone(relative_path, now_unix,
                    file_size, content_hash, file_id, '');
            end;

            nc_library_directory_upsert:
            begin
                f_tombstones.remove_tombstone_and_ancestors(relative_path);
            end;

            nc_library_directory_delete:
            begin
                f_tombstones.record_directory_tombstone(relative_path,
                    now_unix);
            end;
        end;
    end;

    if Assigned(f_on_change) then
    begin
        f_on_change(kind, relative_path, source_path, file_size,
            content_hash, file_id);
    end;
end;

destructor Tnc_file_library.destroy;
begin
    f_tombstones.Free;
    f_hash_index.Free;
    f_instance_lock.Free;
    f_lock.Free;
    f_file_list_cache.Free;
    f_directory_list_cache.Free;
    inherited Destroy;
end;

procedure Tnc_file_library.set_default_version_count(value : Integer);
begin
    if (value < 1) or (value > 1000) then
    begin
        nc_raise_error(nc_error_config_invalid,
            'Default version count must be between 1 and 1000.', 500);
    end;

    f_default_version_count := value;
end;

procedure Tnc_file_library.set_tombstone_retention_days(value : Integer);
begin
    if (value < nc_min_tombstone_retention_days) or
        (value > nc_max_tombstone_retention_days) then
    begin
        nc_raise_error(nc_error_config_invalid,
            'Tombstone retention days must be between 1 and 3650.', 500);
    end;

    f_tombstone_retention_days := value;

    if Assigned(f_tombstones) then
    begin
        f_tombstones.retention_days := value;
    end;
end;

function Tnc_file_library.get_tombstones_purged_before_unix : Int64;
begin
    if Assigned(f_tombstones) then
    begin
        result := f_tombstones.purged_before_unix;
    end
    else
    begin
        result := 0;
    end;
end;

function Tnc_file_library.get_files_path : string;
begin
    result := nc_join_path(f_root_path, 'files');
end;

function Tnc_file_library.get_meta_path : string;
begin
    result := nc_join_path(f_root_path, '.lazync');
end;

function Tnc_file_library.get_versions_path : string;
begin
    result := nc_join_path(get_meta_path, 'versions');
end;

function Tnc_file_library.get_trash_path : string;
begin
    result := nc_join_path(get_meta_path, 'trash');
end;

function Tnc_file_library.get_tmp_path : string;
begin
    result := nc_join_path(get_meta_path, 'tmp');
end;

function Tnc_file_library.get_locks_path : string;
begin
    result := nc_join_path(get_meta_path, 'locks');
end;

function Tnc_file_library.get_index_path : string;
begin
    result := nc_join_path(get_meta_path, 'index');
end;

function Tnc_file_library.index_entry_path(mapping_hash : string) : string;
begin
    result := nc_sharded_index_file_path(index_path, LowerCase(Trim(mapping_hash)));
end;

function Tnc_file_library.version_dir_path(current_file_id : string) : string;
begin
    result := nc_sharded_version_dir_path(versions_path,
        LowerCase(Trim(current_file_id)));
end;

function Tnc_file_library.trash_data_path(trash_id : string) : string;
begin
    result := nc_sharded_trash_file_path(trash_path, Trim(trash_id), '.data');
end;

function Tnc_file_library.trash_meta_path(trash_id : string) : string;
begin
    result := nc_sharded_trash_file_path(trash_path, Trim(trash_id), '.meta');
end;

procedure Tnc_file_library.acquire_instance_lock_unlocked;
var
    create_stream : TFileStream;
    lock_path : string;
begin
    if Assigned(f_instance_lock) then
    begin
        exit;
    end;

    lock_path := nc_join_path(locks_path, 'library.lock');
    nc_assert_path_has_no_links(lock_path);

    if not FileExists(lock_path) then
    begin
        create_stream := TFileStream.Create(lock_path, fmCreate);
        create_stream.Free;
    end;

    try
        f_instance_lock := TFileStream.Create(lock_path,
            fmOpenReadWrite or fmShareExclusive);
    except
        on err : Exception do
        begin
            nc_raise_error(nc_error_storage_failure,
                'The file library is already in use by another server process.');
        end;
    end;
end;

procedure Tnc_file_library.initialize;
begin
    f_lock.Acquire;
    try
        nc_register_trusted_link_root(f_root_path);
        nc_assert_path_has_no_links(f_root_path);
        nc_ensure_directory(f_root_path);
        nc_ensure_directory(files_path);
        nc_ensure_directory(meta_path);
        nc_ensure_directory(versions_path);
        nc_ensure_directory(trash_path);
        nc_ensure_directory(tmp_path);
        nc_ensure_directory(locks_path);
        nc_ensure_directory(index_path);
        nc_assert_path_has_no_links(f_root_path);
        nc_assert_path_has_no_links(files_path);
        nc_assert_path_has_no_links(meta_path);
        nc_assert_path_has_no_links(versions_path);
        nc_assert_path_has_no_links(trash_path);
        nc_assert_path_has_no_links(tmp_path);
        nc_assert_path_has_no_links(locks_path);
        nc_assert_path_has_no_links(index_path);
        acquire_instance_lock_unlocked;
        nc_ensure_storage_schema(meta_path, tmp_path);

        if not Assigned(f_tombstones) then
        begin
            f_tombstones := Tnc_tombstone_store.create(
                nc_join_path(meta_path, 'tombstones'), tmp_path,
                f_tombstone_retention_days);
            f_tombstones.initialize;
        end
        else
        begin
            f_tombstones.retention_days := f_tombstone_retention_days;
        end;

        recover_transactions_unlocked;
        cleanup_temp_files_unlocked;

        if not Assigned(f_hash_index) then
        begin
            f_hash_index := Tnc_hash_index.create(
                nc_join_path(meta_path, 'hashes'), tmp_path);
        end;

        if Assigned(f_tombstones) then
        begin
            f_tombstones.flush(false);
        end;
    finally
        f_lock.Release;
    end;
end;

procedure Tnc_file_library.cleanup_temp_files_unlocked;
var
    item_path : string;
    search_rec : TSearchRec;
begin
    if (FindFirst(IncludeTrailingPathDelimiter(tmp_path) + '*', faAnyFile,
        search_rec) <> 0) then
    begin
        exit;
    end;

    try
        repeat
            if (search_rec.Name = '.') or (search_rec.Name = '..') then
            begin
                continue;
            end;

            item_path := nc_join_path(tmp_path, search_rec.Name);

            if ((search_rec.Attr and faSymLink) <> 0) or
                nc_path_is_link(item_path) then
            begin
                nc_raise_error(nc_error_link_not_allowed,
                    'A link was found in the managed temporary directory.');
            end;

            if ((search_rec.Attr and faDirectory) <> 0) then
            begin
                nc_raise_error(nc_error_storage_failure,
                    'An unexpected directory was found in managed temporary storage.');
            end;

            nc_delete_file_checked(item_path);
        until (FindNext(search_rec) <> 0);
    finally
        FindClose(search_rec);
    end;
end;

function Tnc_file_library.normalize_library_path_unlocked(relative_path : string) : string;
var
    message : string;
    status : Tnc_path_status;
begin
    status := nc_check_relative_path(relative_path, result, message);

    if (status <> nc_path_ok) then
    begin
        nc_raise_error(nc_path_status_to_code(status), message, 400);
    end;
end;

function Tnc_file_library.normalize_directory_path_unlocked(
    relative_path : string) : string;
begin
    relative_path := Trim(relative_path);

    if relative_path = '' then
    begin
        result := '';
    end
    else
    begin
        result := normalize_library_path_unlocked(relative_path);
    end;
end;

function Tnc_file_library.live_directory_path_unlocked(
    relative_path : string) : string;
begin
    relative_path := normalize_directory_path_unlocked(relative_path);

    if relative_path = '' then
    begin
        result := files_path;
        nc_assert_path_has_no_links(result);
    end
    else
    begin
        result := live_file_path_unlocked(relative_path);
    end;
end;

function Tnc_file_library.live_file_path_unlocked(relative_path : string) : string;
var
    files_root : string;
    local_path : string;
    normalized_path : string;
begin
    normalized_path := normalize_library_path_unlocked(relative_path);
    local_path := StringReplace(normalized_path, '/', DirectorySeparator, [rfReplaceAll]);
    files_root := IncludeTrailingPathDelimiter(ExpandFileName(files_path));
    result := ExpandFileName(nc_join_path(files_root, local_path));

    {$IFDEF WINDOWS}
    if (CompareText(Copy(result, 1, Length(files_root)), files_root) <> 0) then
    {$ELSE}
    if (Copy(result, 1, Length(files_root)) <> files_root) then
    {$ENDIF}
    begin
        nc_raise_error(nc_error_path_parent_ref, 'Resolved path escapes the file library.', 400);
    end;

    if (Length(result) > nc_max_physical_path_bytes) then
    begin
        nc_raise_error(nc_error_path_physical_too_long, 'Physical path is too long.', 400);
    end;

    nc_assert_path_has_no_links(result);
end;

function Tnc_file_library.create_live_directory_unlocked(
    relative_path : string; allow_existing : Boolean) : Boolean;
var
    directory_path : string;
    normalized_path : string;
    parent_path : string;
begin
    result := false;
    normalized_path := normalize_library_path_unlocked(relative_path);
    directory_path := live_directory_path_unlocked(normalized_path);

    if SysUtils.DirectoryExists(directory_path) then
    begin
        if allow_existing then
        begin
            exit;
        end;

        nc_raise_error(nc_error_conflict,
            'A file or directory already exists at this path.', 409);
    end;

    if nc_path_exists(directory_path) then
    begin
        nc_raise_error(nc_error_conflict,
            'A file or directory already exists at this path.', 409);
    end;

    parent_path := ExtractFileDir(directory_path);
    nc_assert_path_has_no_links(parent_path);

    if not SysUtils.DirectoryExists(parent_path) then
    begin
        nc_raise_error(nc_error_not_found,
            'Parent directory not found.', 404);
    end;

    if not CreateDir(directory_path) then
    begin
        nc_raise_error(nc_error_storage_failure,
            'Unable to create directory.');
    end;

    nc_assert_path_has_no_links(directory_path);
    result := true;
end;

procedure Tnc_file_library.create_live_directory(relative_path : string);
begin
    f_lock.Acquire;
    try
        relative_path := normalize_library_path_unlocked(relative_path);
        create_live_directory_unlocked(relative_path, false);
        notify_change_unlocked(nc_library_directory_upsert,
            relative_path);
    finally
        f_lock.Release;
    end;
end;

function Tnc_file_library.ensure_live_directory(
    relative_path : string) : Boolean;
begin
    f_lock.Acquire;
    try
        relative_path := normalize_library_path_unlocked(relative_path);
        result := create_live_directory_unlocked(relative_path, true);

        if result then
        begin
            notify_change_unlocked(nc_library_directory_upsert,
                relative_path);
        end;
    finally
        f_lock.Release;
    end;
end;

procedure Tnc_file_library.delete_live_directory(relative_path : string);
var
    directory_path : string;
    normalized_path : string;
    search_rec : TSearchRec;
begin
    f_lock.Acquire;
    try
        normalized_path := normalize_library_path_unlocked(relative_path);
        directory_path := live_directory_path_unlocked(normalized_path);

        if not SysUtils.DirectoryExists(directory_path) then
        begin
            if nc_path_exists(directory_path) then
            begin
                nc_raise_error(nc_error_conflict,
                    'A file or unsupported entry exists at the directory path.',
                    409);
            end;

            nc_raise_error(nc_error_not_found, 'Directory not found.', 404);
        end;

        nc_assert_path_has_no_links(directory_path);

        if FindFirst(IncludeTrailingPathDelimiter(directory_path) + '*',
            faAnyFile, search_rec) = 0 then
        begin
            try
                repeat
                    if (search_rec.Name <> '.') and
                        (search_rec.Name <> '..') then
                    begin
                        nc_raise_error(nc_error_conflict,
                            'Directory must be empty before it can be deleted.',
                            409);
                    end;
                until FindNext(search_rec) <> 0;
            finally
                FindClose(search_rec);
            end;
        end;

        if not RemoveDir(directory_path) then
        begin
            nc_raise_error(nc_error_storage_failure,
                'Unable to delete directory.');
        end;

        notify_change_unlocked(nc_library_directory_delete,
            normalized_path);
    finally
        f_lock.Release;
    end;
end;

function nc_compare_paths_deepest_first(list : TStringList; index1 : Integer;
    index2 : Integer) : Integer;
var
    depth1 : Integer;
    depth2 : Integer;
    pos_index : Integer;
    path1 : string;
    path2 : string;
begin
    path1 := list[index1];
    path2 := list[index2];
    depth1 := 0;
    depth2 := 0;

    for pos_index := 1 to Length(path1) do
    begin
        if path1[pos_index] = '/' then
        begin
            Inc(depth1);
        end;
    end;

    for pos_index := 1 to Length(path2) do
    begin
        if path2[pos_index] = '/' then
        begin
            Inc(depth2);
        end;
    end;

    if depth1 <> depth2 then
    begin
        result := depth2 - depth1;
    end
    else
    begin
        result := CompareStr(path2, path1);
    end;
end;

procedure Tnc_file_library.delete_live_directory_recursive(
    relative_path : string; max_count : Integer;
    access_check : Tnc_path_access_check; out deleted_files : Integer;
    out deleted_directories : Integer);
var
    dir_index : Integer;
    directory_path : string;
    file_index : Integer;
    normalized_path : string;
    scanned_count : Integer;
    sub_directories : TStringList;
    sub_files : TStringList;
    sub_path : string;
begin
    deleted_files := 0;
    deleted_directories := 0;

    if (max_count < 1) or (max_count > 1000000) then
    begin
        nc_raise_error(nc_error_bad_request, 'Listing limit is invalid.', 400);
    end;

    f_lock.Acquire;
    sub_files := TStringList.Create;
    sub_directories := TStringList.Create;
    try
        normalized_path := normalize_library_path_unlocked(relative_path);

        if Assigned(access_check) then
        begin
            access_check(normalized_path);
        end;

        directory_path := live_directory_path_unlocked(normalized_path);

        if not SysUtils.DirectoryExists(directory_path) then
        begin
            if nc_path_exists(directory_path) then
            begin
                nc_raise_error(nc_error_conflict,
                    'A file or unsupported entry exists at the directory path.',
                    409);
            end;

            nc_raise_error(nc_error_not_found, 'Directory not found.', 404);
        end;

        nc_assert_path_has_no_links(directory_path);
        sub_files.CaseSensitive := true;
        sub_directories.CaseSensitive := true;
        scanned_count := 0;
        collect_listing_unlocked(directory_path, normalized_path, sub_files,
            sub_directories, max_count, scanned_count);

        if Assigned(access_check) then
        begin
            for dir_index := 0 to sub_directories.Count - 1 do
            begin
                access_check(sub_directories[dir_index]);
            end;

            for file_index := 0 to sub_files.Count - 1 do
            begin
                access_check(sub_files[file_index]);
            end;
        end;

        sub_files.CustomSort(@nc_compare_paths_deepest_first);
        sub_directories.CustomSort(@nc_compare_paths_deepest_first);

        for file_index := 0 to sub_files.Count - 1 do
        begin
            delete_live_file_to_trash_unlocked(sub_files[file_index], '');
            Inc(deleted_files);
        end;

        for dir_index := 0 to sub_directories.Count - 1 do
        begin
            sub_path := sub_directories[dir_index];

            if not RemoveDir(live_directory_path_unlocked(sub_path)) then
            begin
                nc_raise_error(nc_error_storage_failure,
                    'Unable to delete child directory: ' + sub_path);
            end;

            notify_change_unlocked(nc_library_directory_delete, sub_path);
            Inc(deleted_directories);
        end;

        if not RemoveDir(directory_path) then
        begin
            nc_raise_error(nc_error_storage_failure,
                'Unable to delete directory.');
        end;

        notify_change_unlocked(nc_library_directory_delete, normalized_path);
        Inc(deleted_directories);

        if Assigned(f_tombstones) then
        begin
            f_tombstones.flush(true);
        end;
    finally
        sub_directories.Free;
        sub_files.Free;
        f_lock.Release;
    end;
end;

function Tnc_file_library.directory_exists(relative_path : string) : Boolean;
begin
    f_lock.Acquire;
    try
        result := SysUtils.DirectoryExists(
            live_directory_path_unlocked(relative_path));
    finally
        f_lock.Release;
    end;
end;

function Tnc_file_library.live_file_path(relative_path : string) : string;
begin
    f_lock.Acquire;
    try
        result := live_file_path_unlocked(relative_path);
    finally
        f_lock.Release;
    end;
end;

procedure Tnc_file_library.ensure_parent_dir_unlocked(file_path : string);
var
    parent_path : string;
begin
    parent_path := ExtractFileDir(file_path);

    if (parent_path <> '') then
    begin
        nc_assert_path_has_no_links(parent_path);
        nc_ensure_directory(parent_path);
        nc_assert_path_has_no_links(parent_path);
    end;
end;

procedure Tnc_file_library.ensure_live_parent(relative_path : string);
begin
    f_lock.Acquire;
    try
        ensure_parent_dir_unlocked(live_file_path_unlocked(relative_path));
    finally
        f_lock.Release;
    end;
end;

function Tnc_file_library.file_exists(relative_path : string) : Boolean;
begin
    f_lock.Acquire;
    try
        result := SysUtils.FileExists(live_file_path_unlocked(relative_path));
    finally
        f_lock.Release;
    end;
end;

procedure Tnc_file_library.remove_hash_cache_unlocked(
    relative_path : string);
begin
    if Assigned(f_hash_index) then
    begin
        f_hash_index.remove(relative_path);
    end;
end;

procedure Tnc_file_library.seed_hash_unlocked(relative_path : string;
    target_path : string; content_hash : string);
var
    fingerprint : string;
    modified_unix : Int64;
    size : Int64;
    stream : TFileStream;
begin
    remove_hash_cache_unlocked(relative_path);

    if not Assigned(f_hash_index) then
    begin
        exit;
    end;

    try
        stream := TFileStream.Create(target_path, fmOpenRead or fmShareDenyNone);
        try
            if nc_handle_fingerprint(stream.Handle, fingerprint, size,
                modified_unix) then
            begin
                f_hash_index.store(relative_path, fingerprint, content_hash);
            end;
        finally
            stream.Free;
        end;
    except
        { The index is a cache; the hash is recomputed on demand. }
    end;
end;

{ Used only while the library lock is held for a conditional write. The index
  normally answers; a miss hashes under the lock, as before. }
function Tnc_file_library.current_hash_unlocked(relative_path : string;
    target_path : string) : string;
var
    size : Int64;
begin
    current_size_and_hash_unlocked(relative_path, target_path, size, result);
end;

procedure Tnc_file_library.current_size_and_hash_unlocked(
    relative_path : string; target_path : string; out size : Int64;
    out content_hash : string);
var
    stream : TFileStream;
begin
    stream := TFileStream.Create(target_path, fmOpenRead or fmShareDenyWrite);
    try
        size := stream.Size;
        content_hash := stream_hash(relative_path, stream);
    finally
        stream.Free;
    end;
end;

function Tnc_file_library.stream_hash(relative_path : string;
    stream : THandleStream; cancel_query : Tnc_hash_cancel_query) : string;
var
    fingerprint : string;
    fingerprint_after : string;
    modified_unix : Int64;
    size : Int64;
begin
    if not nc_handle_fingerprint(stream.Handle, fingerprint, size,
        modified_unix) then
    begin
        fingerprint := '';
    end;

    if (fingerprint <> '') and Assigned(f_hash_index) and
        f_hash_index.lookup(relative_path, fingerprint, result) then
    begin
        exit;
    end;

    result := nc_sha256_stream(stream, cancel_query);

    if (fingerprint <> '') and Assigned(f_hash_index) and
        nc_handle_fingerprint(stream.Handle, fingerprint_after, size,
        modified_unix) and (fingerprint_after = fingerprint) then
    begin
        f_hash_index.store(relative_path, fingerprint, result);
    end;
end;

procedure Tnc_file_library.flush_hash_index(only_if_due : Boolean);
begin
    if Assigned(f_hash_index) then
    begin
        f_hash_index.flush(only_if_due);
    end;
end;

function Tnc_file_library.file_hash(relative_path : string) : string;
var
    normalized_path : string;
    stream : TFileStream;
begin
    f_lock.Acquire;
    try
        normalized_path := normalize_library_path_unlocked(relative_path);
    finally
        f_lock.Release;
    end;

    stream := open_live_file(normalized_path);
    try
        result := stream_hash(normalized_path, stream);
    finally
        stream.Free;
    end;
end;

function Tnc_file_library.file_matches(relative_path : string; size : Int64;
    content_hash : string) : Boolean;
var
    normalized_path : string;
    stream : TFileStream;
begin
    result := false;
    content_hash := LowerCase(Trim(content_hash));

    if (size < 0) or (not nc_is_sha256_hex(content_hash)) then
    begin
        exit;
    end;

    f_lock.Acquire;
    try
        normalized_path := normalize_library_path_unlocked(relative_path);

        if not SysUtils.FileExists(live_file_path_unlocked(normalized_path)) then
        begin
            exit;
        end;
    finally
        f_lock.Release;
    end;

    try
        stream := open_live_file(normalized_path);
    except
        on err : Tnc_error do
        begin
            if err.http_status = 404 then
            begin
                exit;
            end;

            raise;
        end;
    end;

    try
        result := (stream.Size = size) and
            (stream_hash(normalized_path, stream) = content_hash);
    finally
        stream.Free;
    end;
end;

function Tnc_file_library.open_live_file(relative_path : string) : TFileStream;
var
    target_path : string;
begin
    f_lock.Acquire;
    try
        target_path := live_file_path_unlocked(relative_path);

        if not SysUtils.FileExists(target_path) then
        begin
            nc_raise_error(nc_error_not_found, 'File not found.', 404);
        end;

        result := TFileStream.Create(target_path, fmOpenRead or fmShareDenyWrite);
    finally
        f_lock.Release;
    end;
end;

function Tnc_file_library.legacy_file_id_unlocked(relative_path : string) : string;
begin
    result := nc_sha256_string(normalize_library_path_unlocked(relative_path));
end;

{ The mapping file name is derived from the case-folded path, so two paths
  that differ only in letter case share one mapping and the second is
  rejected. Earlier releases folded only ASCII letters; such a mapping is
  moved to the Unicode-folded name the first time the path is used. }
function Tnc_file_library.file_id_mapping_path_unlocked(relative_path : string) : string;
var
    folded_hash : string;
    legacy_hash : string;
    legacy_path : string;
    normalized_path : string;
    target_dir : string;
begin
    normalized_path := normalize_library_path_unlocked(relative_path);
    folded_hash := nc_sha256_string(nc_path_case_key(normalized_path));
    result := index_entry_path(folded_hash);

    if SysUtils.FileExists(result) then
    begin
        exit;
    end;

    legacy_hash := nc_sha256_string(LowerCase(normalized_path));
    legacy_path := index_entry_path(legacy_hash);

    if (legacy_path <> result) and SysUtils.FileExists(legacy_path) then
    begin
        nc_assert_path_has_no_links(legacy_path);
        target_dir := ExtractFileDir(result);
        nc_ensure_directory(target_dir);
        nc_assert_path_has_no_links(target_dir);
        nc_atomic_move_file(legacy_path, result);
    end;
end;

procedure Tnc_file_library.write_mapping_unlocked(relative_path : string; file_id : string);
var
    content : RawByteString;
    mapping_dir : string;
    mapping_path : string;
begin
    content := 'id=' + file_id + LineEnding +
        'path=' + normalize_library_path_unlocked(relative_path) + LineEnding;
    mapping_path := file_id_mapping_path_unlocked(relative_path);
    mapping_dir := ExtractFileDir(mapping_path);
    nc_ensure_directory(mapping_dir);
    nc_assert_path_has_no_links(mapping_dir);
    nc_write_string_file_atomic(mapping_path, tmp_path, content);
end;

function Tnc_file_library.find_file_id_unlocked(relative_path : string;
    create_if_missing : Boolean) : string;
var
    legacy_id : string;
    mapping : TStringList;
    mapping_path : string;
    mapped_path : string;
begin
    relative_path := normalize_library_path_unlocked(relative_path);
    mapping_path := file_id_mapping_path_unlocked(relative_path);
    result := '';

    if SysUtils.FileExists(mapping_path) then
    begin
        nc_assert_path_has_no_links(mapping_path);
        mapping := TStringList.Create;
        try
            mapping.LoadFromFile(mapping_path);
            result := Trim(mapping.Values['id']);
            mapped_path := Trim(mapping.Values['path']);

            if (result = '') and (mapping.Count > 0) then
            begin
                result := Trim(mapping[0]);
            end;

            if (mapped_path <> '') and (mapped_path <> relative_path) then
            begin
                nc_raise_error(nc_error_conflict,
                    'The path conflicts with an existing path after case normalization.', 409);
            end;
        finally
            mapping.Free;
        end;
    end;

    if (result <> '') then
    begin
        validate_file_id_unlocked(result);
        exit;
    end;

    legacy_id := legacy_file_id_unlocked(relative_path);

    if DirectoryExists(version_dir_path(legacy_id)) then
    begin
        result := legacy_id;
    end
    else if create_if_missing then
    begin
        result := nc_make_unique_id;
    end;

    if (result <> '') and create_if_missing then
    begin
        write_mapping_unlocked(relative_path, result);
    end;
end;

procedure Tnc_file_library.validate_file_id_unlocked(value : string);
var
    index : Integer;
begin
    if (Length(value) <> 32) and (Length(value) <> 64) then
    begin
        nc_raise_error(nc_error_storage_failure, 'Stored file identity is invalid.');
    end;

    for index := 1 to Length(value) do
    begin
        if not (value[index] in ['0'..'9', 'a'..'f']) then
        begin
            nc_raise_error(nc_error_storage_failure, 'Stored file identity is invalid.');
        end;
    end;
end;

procedure Tnc_file_library.write_transaction_unlocked(transaction_path : string;
    content : RawByteString);
begin
    nc_write_string_file_atomic(transaction_path, tmp_path, content);
end;

procedure Tnc_file_library.recover_transaction_unlocked(transaction_path : string);
var
    current_file_id : string;
    data_path : string;
    live_exists : Boolean;
    live_path : string;
    metadata_path : string;
    operation : string;
    source_exists : Boolean;
    source_mapping : string;
    source_path : string;
    source_relative : string;
    target_exists : Boolean;
    target_mapping : string;
    target_path : string;
    target_relative : string;
    transaction : TStringList;
    trash_id : string;
    trash_index : Integer;
begin
    nc_assert_path_has_no_links(transaction_path);
    transaction := TStringList.Create;
    try
        transaction.LoadFromFile(transaction_path);
        operation := transaction.Values['operation'];
        current_file_id := transaction.Values['file_id'];
        validate_file_id_unlocked(current_file_id);

        if (operation = 'move') then
        begin
            source_relative := normalize_library_path_unlocked(
                transaction.Values['source_path']);
            target_relative := normalize_library_path_unlocked(
                transaction.Values['target_path']);
            source_path := live_file_path_unlocked(source_relative);
            target_path := live_file_path_unlocked(target_relative);
            source_exists := SysUtils.FileExists(source_path);
            target_exists := SysUtils.FileExists(target_path);
            source_mapping := file_id_mapping_path_unlocked(source_relative);
            target_mapping := file_id_mapping_path_unlocked(target_relative);

            if source_exists = target_exists then
            begin
                nc_raise_error(nc_error_storage_failure,
                    'Unable to recover an interrupted file move.');
            end;

            if target_exists then
            begin
                write_mapping_unlocked(target_relative, current_file_id);

                if (source_mapping <> target_mapping) and nc_path_exists(source_mapping) then
                begin
                    nc_delete_file_checked(source_mapping);
                end;

                if Assigned(f_tombstones) then
                begin
                    f_tombstones.record_file_tombstone(source_relative,
                        DateTimeToUnix(Now, false), 0, '', current_file_id,
                        target_relative);
                    f_tombstones.remove_tombstone_and_ancestors(
                        target_relative);
                end;
            end
            else
            begin
                write_mapping_unlocked(source_relative, current_file_id);

                if (source_mapping <> target_mapping) and nc_path_exists(target_mapping) then
                begin
                    nc_delete_file_checked(target_mapping);
                end;
            end;
        end
        else if (operation = 'delete') then
        begin
            source_relative := normalize_library_path_unlocked(
                transaction.Values['source_path']);
            trash_id := transaction.Values['trash_id'];

            if (trash_id = '') or (Length(trash_id) > 64) then
            begin
                nc_raise_error(nc_error_storage_failure,
                    'Interrupted delete transaction is invalid.');
            end;

            for trash_index := 1 to Length(trash_id) do
            begin
                if not (trash_id[trash_index] in ['0'..'9', 'a'..'f', '-']) then
                begin
                    nc_raise_error(nc_error_storage_failure,
                        'Interrupted delete transaction is invalid.');
                end;
            end;

            live_path := live_file_path_unlocked(source_relative);
            data_path := trash_data_path(trash_id);
            metadata_path := trash_meta_path(trash_id);
            live_exists := SysUtils.FileExists(live_path);
            target_exists := SysUtils.FileExists(data_path);
            source_mapping := file_id_mapping_path_unlocked(source_relative);

            if live_exists = target_exists then
            begin
                nc_raise_error(nc_error_storage_failure,
                    'Unable to recover an interrupted file delete.');
            end;

            if target_exists then
            begin
                nc_ensure_directory(ExtractFileDir(metadata_path));
                nc_assert_path_has_no_links(ExtractFileDir(metadata_path));
                nc_write_string_file_atomic(metadata_path, tmp_path,
                    'path=' + source_relative + LineEnding +
                    'file_id=' + current_file_id + LineEnding);

                if nc_path_exists(source_mapping) then
                begin
                    nc_delete_file_checked(source_mapping);
                end;

                if Assigned(f_tombstones) then
                begin
                    f_tombstones.record_file_tombstone(source_relative,
                        DateTimeToUnix(Now, false), 0, '', current_file_id,
                        '');
                end;
            end
            else
            begin
                write_mapping_unlocked(source_relative, current_file_id);

                if nc_path_exists(metadata_path) then
                begin
                    nc_delete_file_checked(metadata_path);
                end;
            end;
        end
        else if (operation = 'restore_trash') then
        begin
            target_relative := normalize_library_path_unlocked(
                transaction.Values['target_path']);
            trash_id := transaction.Values['trash_id'];

            if (trash_id = '') or (Length(trash_id) > 64) then
            begin
                nc_raise_error(nc_error_storage_failure,
                    'Interrupted trash restore transaction is invalid.');
            end;

            for trash_index := 1 to Length(trash_id) do
            begin
                if not (trash_id[trash_index] in ['0'..'9', 'a'..'f', '-']) then
                begin
                    nc_raise_error(nc_error_storage_failure,
                        'Interrupted trash restore transaction is invalid.');
                end;
            end;

            target_path := live_file_path_unlocked(target_relative);
            data_path := trash_data_path(trash_id);
            metadata_path := trash_meta_path(trash_id);
            live_exists := SysUtils.FileExists(target_path);
            target_exists := SysUtils.FileExists(data_path);
            target_mapping := file_id_mapping_path_unlocked(target_relative);

            if live_exists = target_exists then
            begin
                nc_raise_error(nc_error_storage_failure,
                    'Unable to recover an interrupted trash restore.');
            end;

            if live_exists then
            begin
                write_mapping_unlocked(target_relative, current_file_id);

                if nc_path_exists(metadata_path) then
                begin
                    nc_delete_file_checked(metadata_path);
                end;

                if Assigned(f_tombstones) then
                begin
                    f_tombstones.remove_tombstone_and_ancestors(
                        target_relative);
                end;
            end
            else
            begin
                nc_ensure_directory(ExtractFileDir(metadata_path));
                nc_assert_path_has_no_links(ExtractFileDir(metadata_path));
                nc_write_string_file_atomic(metadata_path, tmp_path,
                    'path=' + target_relative + LineEnding +
                    'file_id=' + current_file_id + LineEnding);

                if nc_path_exists(target_mapping) then
                begin
                    nc_delete_file_checked(target_mapping);
                end;
            end;
        end
        else
        begin
            nc_raise_error(nc_error_storage_failure,
                'Unknown interrupted storage transaction.');
        end;

        nc_delete_file_checked(transaction_path);
    finally
        transaction.Free;
    end;
end;

procedure Tnc_file_library.recover_transactions_unlocked;
var
    search_rec : TSearchRec;
    transaction_path : string;
begin
    if (FindFirst(IncludeTrailingPathDelimiter(locks_path) + '*.txn', faAnyFile,
        search_rec) <> 0) then
    begin
        exit;
    end;

    try
        repeat
            if ((search_rec.Attr and faSymLink) <> 0) then
            begin
                nc_raise_error(nc_error_link_not_allowed,
                    'A link was found in the managed transaction directory.');
            end;

            if ((search_rec.Attr and faDirectory) <> 0) then
            begin
                nc_raise_error(nc_error_storage_failure,
                    'An unexpected directory was found in managed transaction storage.');
            end;

            transaction_path := nc_join_path(locks_path, search_rec.Name);
            recover_transaction_unlocked(transaction_path);
        until (FindNext(search_rec) <> 0);
    finally
        FindClose(search_rec);
    end;
end;

function Tnc_file_library.file_id(relative_path : string) : string;
var
    target_path : string;
begin
    f_lock.Acquire;
    try
        target_path := live_file_path_unlocked(relative_path);

        if not SysUtils.FileExists(target_path) then
        begin
            nc_raise_error(nc_error_not_found, 'File not found.', 404);
        end;

        result := find_file_id_unlocked(relative_path, true);
    finally
        f_lock.Release;
    end;
end;

function Tnc_file_library.make_version_dir_unlocked(relative_path : string;
    create_mapping : Boolean) : string;
var
    current_file_id : string;
begin
    current_file_id := find_file_id_unlocked(relative_path, create_mapping);

    if (current_file_id = '') then
    begin
        result := '';
    end
    else
    begin
        result := version_dir_path(current_file_id);
        nc_assert_path_has_no_links(result);
    end;
end;

function Tnc_file_library.make_tmp_path_unlocked : string;
begin
    result := nc_join_path(tmp_path, nc_make_unique_id + '.tmp');
end;

function Tnc_file_library.write_temp_stream(source : TStream; expected_hash : string;
    out actual_hash : string) : string;
var
    buffer : PByte;
    context : Tnc_sha256_context;
    read_count : LongInt;
    temp_stream : TFileStream;
begin
    expected_hash := Trim(expected_hash);

    if (expected_hash <> '') and (not nc_is_sha256_hex(expected_hash)) then
    begin
        nc_raise_error(nc_error_bad_request,
            'Expected content hash must be a hexadecimal SHA-256 value.', 400);
    end;

    result := make_tmp_path_unlocked;
    temp_stream := nil;
    buffer := nil;

    try
        { Hash while copying instead of reading the copy back. }
        source.Position := 0;
        temp_stream := TFileStream.Create(result, fmCreate);
        GetMem(buffer, 1048576);
        nc_sha256_init(context);

        repeat
            read_count := source.Read(buffer^, 1048576);

            if read_count > 0 then
            begin
                temp_stream.WriteBuffer(buffer^, read_count);
                nc_sha256_update(context, buffer, read_count);
            end;
        until read_count <= 0;

        FreeMem(buffer);
        buffer := nil;

        if not FileFlush(temp_stream.Handle) then
        begin
            nc_raise_error(nc_error_storage_failure, 'Unable to flush uploaded content.');
        end;

        FreeAndNil(temp_stream);
        actual_hash := nc_sha256_final_hex(context);

        if (expected_hash <> '') and (LowerCase(expected_hash) <> actual_hash) then
        begin
            nc_raise_error(nc_error_hash_mismatch,
                'Uploaded content hash does not match.', 422);
        end;
    except
        if Assigned(buffer) then
        begin
            FreeMem(buffer);
        end;

        temp_stream.Free;

        if nc_path_exists(result) then
        begin
            SysUtils.DeleteFile(result);
        end;

        raise;
    end;
end;

function Tnc_file_library.write_temp_content(content : RawByteString;
    expected_hash : string; out actual_hash : string) : string;
var
    temp_stream : TFileStream;
begin
    expected_hash := Trim(expected_hash);

    if (expected_hash <> '') and (not nc_is_sha256_hex(expected_hash)) then
    begin
        nc_raise_error(nc_error_bad_request,
            'Expected content hash must be a hexadecimal SHA-256 value.', 400);
    end;

    result := make_tmp_path_unlocked;
    temp_stream := nil;

    try
        temp_stream := TFileStream.Create(result, fmCreate);

        if (Length(content) > 0) then
        begin
            temp_stream.WriteBuffer(Pointer(content)^, Length(content));
        end;

        if not FileFlush(temp_stream.Handle) then
        begin
            nc_raise_error(nc_error_storage_failure, 'Unable to flush uploaded content.');
        end;

        FreeAndNil(temp_stream);
        actual_hash := nc_sha256_string(content);

        if (expected_hash <> '') and (LowerCase(expected_hash) <> actual_hash) then
        begin
            nc_raise_error(nc_error_hash_mismatch,
                'Uploaded content hash does not match.', 422);
        end;
    except
        temp_stream.Free;

        if nc_path_exists(result) then
        begin
            SysUtils.DeleteFile(result);
        end;

        raise;
    end;
end;

procedure Tnc_file_library.validate_expected_current_unlocked(
    relative_path : string; target_path : string; expected_hash : string);
var
    actual_hash : string;
begin
    expected_hash := LowerCase(Trim(expected_hash));

    if (expected_hash = '') then
    begin
        exit;
    end;

    if (expected_hash = '!absent') then
    begin
        if SysUtils.FileExists(target_path) then
        begin
            nc_raise_error(nc_error_conflict, 'The file already exists.', 409);
        end;

        exit;
    end;

    if not SysUtils.FileExists(target_path) then
    begin
        nc_raise_error(nc_error_conflict, 'The current file does not exist.', 409);
    end;

    if (expected_hash = '*') then
    begin
        exit;
    end;

    if not nc_is_sha256_hex(expected_hash) then
    begin
        nc_raise_error(nc_error_bad_request,
            'If-Match must contain a hexadecimal SHA-256 value or *.', 400);
    end;

    actual_hash := current_hash_unlocked(relative_path, target_path);

    if (actual_hash <> expected_hash) then
    begin
        nc_raise_error(nc_error_conflict, 'The current file has changed.', 409);
    end;
end;

function Tnc_file_library.write_live_file(relative_path : string;
    content : RawByteString) : Int64;
begin
    result := write_live_file_checked(relative_path, content, '', '');
end;

function Tnc_file_library.write_live_file_checked(relative_path : string; content : RawByteString;
    expected_content_hash : string; expected_current_hash : string) : Int64;
var
    actual_hash : string;
    temp_path : string;
begin
    { The temporary copy and its hash are produced without the library lock. }
    temp_path := write_temp_content(content, expected_content_hash, actual_hash);
    try
        f_lock.Acquire;
        try
            result := replace_live_file_unlocked(
                normalize_library_path_unlocked(relative_path), temp_path,
                actual_hash, expected_current_hash);
            temp_path := '';
        finally
            f_lock.Release;
        end;
    finally
        if (temp_path <> '') and nc_path_exists(temp_path) then
        begin
            SysUtils.DeleteFile(temp_path);
        end;
    end;
end;

function Tnc_file_library.write_live_stream(relative_path : string;
    source : TStream; expected_hash : string;
    expected_current_hash : string) : Int64;
var
    actual_hash : string;
    temp_path : string;
begin
    temp_path := write_temp_stream(source, expected_hash, actual_hash);
    try
        f_lock.Acquire;
        try
            result := replace_live_file_unlocked(
                normalize_library_path_unlocked(relative_path), temp_path,
                actual_hash, expected_current_hash);
            temp_path := '';
        finally
            f_lock.Release;
        end;
    finally
        if (temp_path <> '') and nc_path_exists(temp_path) then
        begin
            SysUtils.DeleteFile(temp_path);
        end;
    end;
end;

function Tnc_file_library.commit_prepared_file(relative_path : string;
    prepared_path : string; content_hash : string;
    expected_current_hash : string) : Int64;
begin
    content_hash := LowerCase(Trim(content_hash));

    if not nc_is_sha256_hex(content_hash) then
    begin
        nc_raise_error(nc_error_bad_request,
            'Prepared content hash must be a hexadecimal SHA-256 value.', 400);
    end;

    f_lock.Acquire;
    try
        result := replace_live_file_unlocked(
            normalize_library_path_unlocked(relative_path), prepared_path,
            content_hash, expected_current_hash);
    finally
        f_lock.Release;
    end;
end;

{ Versions the current file, renames the prepared file over it, and records
  the known hash. The prepared file is consumed on success. }
function Tnc_file_library.replace_live_file_unlocked(normalized_path : string;
    prepared_path : string; content_hash : string;
    expected_current_hash : string) : Int64;
var
    current_file_id : string;
    target_path : string;
begin
    target_path := live_file_path_unlocked(normalized_path);
    find_file_id_unlocked(normalized_path, false);
    validate_expected_current_unlocked(normalized_path, target_path,
        expected_current_hash);

    with TFileStream.Create(prepared_path, fmOpenRead or fmShareDenyWrite) do
    try
        result := Size;
    finally
        Free;
    end;

    if SysUtils.FileExists(target_path) then
    begin
        create_version_unlocked(normalized_path, false, true);
    end;

    ensure_parent_dir_unlocked(target_path);
    nc_atomic_replace_file(prepared_path, target_path);
    seed_hash_unlocked(normalized_path, target_path, content_hash);
    current_file_id := find_file_id_unlocked(normalized_path, true);
    purge_old_versions_unlocked(normalized_path);
    notify_change_unlocked(nc_library_file_upsert, normalized_path, '',
        result, content_hash, current_file_id);
end;

function Tnc_file_library.create_version_unlocked(relative_path : string;
    purge_versions : Boolean; live_file_replaced : Boolean) : string;
var
    target_path : string;
    temp_path : string;
    version_dir : string;
    version_path : string;
begin
    target_path := live_file_path_unlocked(relative_path);

    if not SysUtils.FileExists(target_path) then
    begin
        result := '';
        exit;
    end;

    version_dir := make_version_dir_unlocked(relative_path, true);
    nc_ensure_directory(version_dir);
    nc_assert_path_has_no_links(version_dir);
    result := FormatDateTime('yyyymmddhhnnsszzz', LocalTimeToUniversal(Now)) +
        '-' + nc_make_unique_id;
    version_path := nc_join_path(version_dir, result);
    temp_path := make_tmp_path_unlocked;

    try
        { The live file is renamed over right after this, so its current
          inode can become the version without copying the content. }
        if live_file_replaced and
            nc_try_create_hard_link(target_path, temp_path) then
        begin
            nc_atomic_move_file(temp_path, version_path);
        end
        else
        begin
            nc_copy_file_checked(target_path, temp_path);
            nc_atomic_move_file(temp_path, version_path);
        end;

        temp_path := '';

        if purge_versions then
        begin
            purge_old_versions_unlocked(relative_path);
        end;
    finally
        if (temp_path <> '') and nc_path_exists(temp_path) then
        begin
            SysUtils.DeleteFile(temp_path);
        end;
    end;
end;

function Tnc_file_library.create_version(relative_path : string) : string;
begin
    f_lock.Acquire;
    try
        result := create_version_unlocked(relative_path);
    finally
        f_lock.Release;
    end;
end;

function Tnc_file_library.list_versions_unlocked(relative_path : string) : TStringList;
var
    search_rec : TSearchRec;
    version_dir : string;
begin
    result := TStringList.Create;
    result.Sorted := false;
    version_dir := make_version_dir_unlocked(relative_path,
        SysUtils.FileExists(live_file_path_unlocked(relative_path)));

    if (version_dir = '') or (not DirectoryExists(version_dir)) then
    begin
        exit;
    end;

    if (FindFirst(IncludeTrailingPathDelimiter(version_dir) + '*', faAnyFile, search_rec) = 0) then
    begin
        try
            repeat
                if ((search_rec.Attr and faDirectory) = 0) and
                    ((search_rec.Attr and faSymLink) = 0) then
                begin
                    result.Add(search_rec.Name);
                end;
            until (FindNext(search_rec) <> 0);
        finally
            FindClose(search_rec);
        end;
    end;

    result.Sort;
end;

function Tnc_file_library.list_versions(relative_path : string) : TStringList;
begin
    f_lock.Acquire;
    try
        result := list_versions_unlocked(relative_path);
    finally
        f_lock.Release;
    end;
end;

procedure Tnc_file_library.purge_old_versions_unlocked(relative_path : string);
var
    versions : TStringList;
    version_dir : string;
begin
    versions := list_versions_unlocked(relative_path);
    try
        version_dir := make_version_dir_unlocked(relative_path, true);

        while (versions.Count > f_default_version_count) do
        begin
            nc_delete_file_checked(nc_join_path(version_dir, versions[0]));
            versions.Delete(0);
        end;
    finally
        versions.Free;
    end;
end;

procedure Tnc_file_library.validate_trash_id(trash_id : string);
var
    index : Integer;
begin
    if (trash_id = '') or (Length(trash_id) > 64) then
    begin
        nc_raise_error(nc_error_bad_request, 'Trash id is invalid.', 400);
    end;

    for index := 1 to Length(trash_id) do
    begin
        if not (trash_id[index] in ['0'..'9', 'a'..'f', '-']) then
        begin
            nc_raise_error(nc_error_bad_request, 'Trash id is invalid.', 400);
        end;
    end;
end;

procedure Tnc_file_library.validate_version_id(version_id : string);
var
    index : Integer;
begin
    if (version_id = '') or (Length(version_id) > 64) then
    begin
        nc_raise_error(nc_error_bad_request, 'Version id is invalid.', 400);
    end;

    for index := 1 to Length(version_id) do
    begin
        if not (version_id[index] in ['0'..'9', 'a'..'f', '-']) then
        begin
            nc_raise_error(nc_error_bad_request, 'Version id is invalid.', 400);
        end;
    end;
end;

procedure Tnc_file_library.restore_version(relative_path : string; version_id : string);
var
    current_file_id : string;
    normalized_path : string;
    restored_hash : string;
    restored_size : Int64;
    target_path : string;
    temp_path : string;
    version_dir : string;
    version_path : string;
begin
    f_lock.Acquire;
    temp_path := '';
    try
        validate_version_id(version_id);
        normalized_path := normalize_library_path_unlocked(relative_path);
        target_path := live_file_path_unlocked(normalized_path);
        version_dir := make_version_dir_unlocked(normalized_path, false);

        if (version_dir = '') then
        begin
            nc_raise_error(nc_error_version_not_found, 'Version does not exist.', 404);
        end;

        version_path := nc_join_path(version_dir, version_id);
        nc_assert_path_has_no_links(version_path);

        if not SysUtils.FileExists(version_path) then
        begin
            nc_raise_error(nc_error_version_not_found, 'Version does not exist.', 404);
        end;

        temp_path := make_tmp_path_unlocked;
        nc_copy_file_checked(version_path, temp_path);

        if SysUtils.FileExists(target_path) then
        begin
            create_version_unlocked(normalized_path, false);
        end;

        ensure_parent_dir_unlocked(target_path);
        nc_atomic_replace_file(temp_path, target_path);
        temp_path := '';
        remove_hash_cache_unlocked(normalized_path);
        current_file_id := find_file_id_unlocked(normalized_path, true);
        current_size_and_hash_unlocked(normalized_path, target_path,
            restored_size, restored_hash);
        purge_old_versions_unlocked(normalized_path);
        notify_change_unlocked(nc_library_file_upsert, normalized_path, '',
            restored_size, restored_hash, current_file_id);
    finally
        if (temp_path <> '') and nc_path_exists(temp_path) then
        begin
            SysUtils.DeleteFile(temp_path);
        end;

        f_lock.Release;
    end;
end;

function Tnc_file_library.delete_live_file_to_trash_unlocked(
    normalized_path : string; expected_current_hash : string) : string;
var
    current_file_id : string;
    data_path : string;
    deleted_hash : string;
    deleted_size : Int64;
    deleted_unix : Int64;
    file_path : string;
    mapping_path : string;
    metadata_path : string;
    normalized_expected : string;
    transaction_path : string;
begin
    normalized_expected := LowerCase(Trim(expected_current_hash));
    file_path := live_file_path_unlocked(normalized_path);

    if not SysUtils.FileExists(file_path) then
    begin
        nc_raise_error(nc_error_not_found, 'File not found.', 404);
    end;

    current_size_and_hash_unlocked(normalized_path, file_path,
        deleted_size, deleted_hash);

    if (normalized_expected <> '') and (normalized_expected <> '*') and
        (deleted_hash <> normalized_expected) then
    begin
        nc_raise_error(nc_error_conflict,
            'The current file has changed.', 412);
    end;

    current_file_id := find_file_id_unlocked(normalized_path, true);
    create_version_unlocked(normalized_path, false);
    deleted_unix := DateTimeToUnix(Now, false);
    result := FormatDateTime('yyyymmddhhnnsszzz', LocalTimeToUniversal(Now)) +
        '-' + nc_make_unique_id;
    data_path := trash_data_path(result);
    metadata_path := trash_meta_path(result);
    nc_ensure_directory(ExtractFileDir(data_path));
    nc_assert_path_has_no_links(ExtractFileDir(data_path));
    mapping_path := file_id_mapping_path_unlocked(normalized_path);
    transaction_path := nc_join_path(locks_path, nc_make_unique_id + '.txn');
    write_transaction_unlocked(transaction_path,
        'operation=delete' + LineEnding +
        'source_path=' + normalized_path + LineEnding +
        'file_id=' + current_file_id + LineEnding +
        'trash_id=' + result + LineEnding);

    try
        nc_write_string_file_atomic(metadata_path, tmp_path,
            'path=' + normalized_path + LineEnding +
            'file_id=' + current_file_id + LineEnding +
            'size=' + IntToStr(deleted_size) + LineEnding +
            'deleted_unix=' + IntToStr(deleted_unix) + LineEnding);
        nc_atomic_move_file(file_path, data_path);
        remove_hash_cache_unlocked(normalized_path);
        purge_old_versions_unlocked(normalized_path);

        if nc_path_exists(mapping_path) then
        begin
            nc_delete_file_checked(mapping_path);
        end;

        nc_delete_file_checked(transaction_path);
    except
        recover_transaction_unlocked(transaction_path);

        if (not SysUtils.FileExists(data_path)) or
            SysUtils.FileExists(file_path) then
        begin
            raise;
        end;

        { The file reached the trash, so the delete counts as done and
          must still be published and drop its cached state. }
        remove_hash_cache_unlocked(normalized_path);
    end;

    notify_change_unlocked(nc_library_file_delete, normalized_path, '',
        deleted_size, deleted_hash, current_file_id);
end;

function Tnc_file_library.delete_live_file_to_trash(relative_path : string;
    expected_current_hash : string) : string;
var
    normalized_expected : string;
begin
    normalized_expected := LowerCase(Trim(expected_current_hash));

    if (normalized_expected <> '') and (normalized_expected <> '*') and
        (not nc_is_sha256_hex(normalized_expected)) then
    begin
        nc_raise_error(nc_error_bad_request,
            'If-Match must contain a hexadecimal SHA-256 value or *.', 400);
    end;

    f_lock.Acquire;
    try
        result := delete_live_file_to_trash_unlocked(
            normalize_library_path_unlocked(relative_path),
            normalized_expected);
    finally
        f_lock.Release;
    end;
end;

function nc_parse_trash_id_unix(const trash_id : string) : Int64;
var
    day_val : Integer;
    hour_val : Integer;
    minute_val : Integer;
    month_val : Integer;
    parsed_dt : TDateTime;
    second_val : Integer;
    year_val : Integer;
begin
    result := 0;

    if (Length(trash_id) < 18) or (trash_id[18] <> '-') then
    begin
        exit;
    end;

    if TryStrToInt(Copy(trash_id, 1, 4), year_val) and
        TryStrToInt(Copy(trash_id, 5, 2), month_val) and
        TryStrToInt(Copy(trash_id, 7, 2), day_val) and
        TryStrToInt(Copy(trash_id, 9, 2), hour_val) and
        TryStrToInt(Copy(trash_id, 11, 2), minute_val) and
        TryStrToInt(Copy(trash_id, 13, 2), second_val) and
        TryEncodeDateTime(year_val, month_val, day_val, hour_val, minute_val,
        second_val, 0, parsed_dt) then
    begin
        result := DateTimeToUnix(parsed_dt, true);
    end;
end;

function Tnc_file_library.read_trash_entry_unlocked(trash_id : string;
    out entry : Tnc_trash_entry) : Boolean;
var
    data_path : string;
    data_stream : TFileStream;
    metadata : TStringList;
    metadata_path : string;
    parsed_deleted : Int64;
    parsed_size : Int64;
begin
    entry.trash_id := '';
    entry.relative_path := '';
    entry.file_id := '';
    entry.size := 0;
    entry.deleted_unix := 0;
    result := false;
    data_path := trash_data_path(trash_id);
    metadata_path := trash_meta_path(trash_id);

    if (not SysUtils.FileExists(metadata_path)) or
        (not SysUtils.FileExists(data_path)) then
    begin
        exit;
    end;

    nc_assert_path_has_no_links(metadata_path);
    nc_assert_path_has_no_links(data_path);
    metadata := TStringList.Create;
    try
        metadata.LoadFromFile(metadata_path);
        entry.trash_id := trash_id;
        entry.relative_path := normalize_library_path_unlocked(
            metadata.Values['path']);
        entry.file_id := Trim(metadata.Values['file_id']);
        validate_file_id_unlocked(entry.file_id);

        if TryStrToInt64(Trim(metadata.Values['size']), parsed_size) and
            (parsed_size >= 0) then
        begin
            entry.size := parsed_size;
        end
        else
        begin
            data_stream := TFileStream.Create(data_path,
                fmOpenRead or fmShareDenyWrite);
            try
                entry.size := data_stream.Size;
            finally
                data_stream.Free;
            end;
        end;

        if TryStrToInt64(Trim(metadata.Values['deleted_unix']),
            parsed_deleted) and (parsed_deleted > 0) then
        begin
            entry.deleted_unix := parsed_deleted;
        end
        else
        begin
            entry.deleted_unix := nc_parse_trash_id_unix(trash_id);
        end;

        result := true;
    finally
        metadata.Free;
    end;
end;

function Tnc_file_library.get_trash_entry(trash_id : string;
    out entry : Tnc_trash_entry) : Boolean;
begin
    validate_trash_id(Trim(trash_id));
    f_lock.Acquire;
    try
        result := read_trash_entry_unlocked(Trim(trash_id), entry);
    finally
        f_lock.Release;
    end;
end;

function Tnc_file_library.list_trash_entries(
    max_count : Integer) : Tnc_trash_entries;
var
    entry : Tnc_trash_entry;
    ids : TStringList;
    index : Integer;
    level1_path : string;
    level1_rec : TSearchRec;
    level2_path : string;
    level2_rec : TSearchRec;
    entry_meta_path : string;
    name_without_ext : string;
    out_count : Integer;
    search_rec : TSearchRec;
begin
    result := nil;
    f_lock.Acquire;
    try
        nc_assert_path_has_no_links(trash_path);
        ids := TStringList.Create;
        try
            ids.CaseSensitive := true;
            ids.Sorted := false;

            if FindFirst(IncludeTrailingPathDelimiter(trash_path) + '*',
                faAnyFile, level1_rec) = 0 then
            begin
                try
                    repeat
                        if (level1_rec.Name = '.') or (level1_rec.Name = '..') then
                        begin
                            continue;
                        end;

                        level1_path := nc_join_path(trash_path, level1_rec.Name);

                        if nc_path_is_link(level1_path) then
                        begin
                            nc_raise_error(nc_error_link_not_allowed,
                                'A link was found in trash storage.');
                        end;

                        if ((level1_rec.Attr and faDirectory) = 0) or
                            (not nc_is_hex_shard_segment(level1_rec.Name)) then
                        begin
                            continue;
                        end;

                        if FindFirst(IncludeTrailingPathDelimiter(level1_path) + '*',
                            faAnyFile, level2_rec) = 0 then
                        begin
                            try
                                repeat
                                    if (level2_rec.Name = '.') or
                                        (level2_rec.Name = '..') then
                                    begin
                                        continue;
                                    end;

                                    level2_path := nc_join_path(level1_path,
                                        level2_rec.Name);

                                    if nc_path_is_link(level2_path) then
                                    begin
                                        nc_raise_error(nc_error_link_not_allowed,
                                            'A link was found in trash storage.');
                                    end;

                                    if ((level2_rec.Attr and faDirectory) = 0) or
                                        (not nc_is_hex_shard_segment(level2_rec.Name)) then
                                    begin
                                        continue;
                                    end;

                                    if FindFirst(IncludeTrailingPathDelimiter(
                                        level2_path) + '*.meta', faAnyFile,
                                        search_rec) = 0 then
                                    begin
                                        try
                                            repeat
                                                entry_meta_path := nc_join_path(
                                                    level2_path, search_rec.Name);

                                                if nc_path_is_link(entry_meta_path) then
                                                begin
                                                    nc_raise_error(
                                                        nc_error_link_not_allowed,
                                                        'A link was found in trash storage.');
                                                end;

                                                if ((search_rec.Attr and
                                                    faDirectory) <> 0) or
                                                    (Length(search_rec.Name) <= 5) then
                                                begin
                                                    continue;
                                                end;

                                                if ids.Count >= max_count then
                                                begin
                                                    nc_raise_error(
                                                        nc_error_listing_limit,
                                                        'Trash entry count exceeds configured limit.',
                                                        413);
                                                end;

                                                name_without_ext := Copy(
                                                    search_rec.Name, 1,
                                                    Length(search_rec.Name) - 5);
                                                ids.Add(name_without_ext);
                                            until FindNext(search_rec) <> 0;
                                        finally
                                            FindClose(search_rec);
                                        end;
                                    end;
                                until FindNext(level2_rec) <> 0;
                            finally
                                FindClose(level2_rec);
                            end;
                        end;
                    until FindNext(level1_rec) <> 0;
                finally
                    FindClose(level1_rec);
                end;
            end;

            ids.Sort;
            SetLength(result, ids.Count);
            out_count := 0;

            for index := ids.Count - 1 downto 0 do
            begin
                try
                    validate_trash_id(ids[index]);

                    if read_trash_entry_unlocked(ids[index], entry) then
                    begin
                        result[out_count] := entry;
                        Inc(out_count);
                    end;
                except
                    on err : Tnc_error do
                    begin
                        if err.code = nc_error_bad_request then
                        begin
                            continue;
                        end;

                        raise;
                    end;
                end;
            end;

            SetLength(result, out_count);
        finally
            ids.Free;
        end;
    finally
        f_lock.Release;
    end;
end;

function Tnc_file_library.restore_trash_entry(trash_id : string) : string;
var
    ancestor_physical : string;
    ancestor_relative : string;
    created_directories : TStringList;
    data_path : string;
    entry : Tnc_trash_entry;
    existing_mapping : TStringList;
    index : Integer;
    mapped_path : string;
    mapping_path : string;
    metadata_path : string;
    remaining_parent : string;
    restored_hash : string;
    restored_size : Int64;
    segment : string;
    separator_pos : Integer;
    target_path : string;
    transaction_path : string;
begin
    trash_id := Trim(trash_id);
    validate_trash_id(trash_id);
    f_lock.Acquire;
    created_directories := TStringList.Create;
    try
        if not read_trash_entry_unlocked(trash_id, entry) then
        begin
            nc_raise_error(nc_error_not_found, 'Trash item not found.', 404);
        end;

        result := entry.relative_path;
        target_path := live_file_path_unlocked(result);

        if nc_path_exists(target_path) then
        begin
            nc_raise_error(nc_error_conflict,
                'A file or directory already exists at the original path.',
                409);
        end;

        mapping_path := file_id_mapping_path_unlocked(result);

        if SysUtils.FileExists(mapping_path) then
        begin
            nc_assert_path_has_no_links(mapping_path);
            existing_mapping := TStringList.Create;
            try
                existing_mapping.LoadFromFile(mapping_path);
                mapped_path := Trim(existing_mapping.Values['path']);

                if (mapped_path <> '') and
                    nc_path_exists(live_file_path_unlocked(mapped_path)) then
                begin
                    nc_raise_error(nc_error_conflict,
                        'Destination path conflicts with an existing file.',
                        409);
                end;
            finally
                existing_mapping.Free;
            end;
        end;

        { Verify and recreate any missing parent directories cleanly before
          moving the trashed file back into place. }
        ancestor_relative := '';
        remaining_parent := result;
        separator_pos := Pos('/', remaining_parent);

        while separator_pos > 0 do
        begin
            segment := Copy(remaining_parent, 1, separator_pos - 1);
            Delete(remaining_parent, 1, separator_pos);

            if ancestor_relative = '' then
            begin
                ancestor_relative := segment;
            end
            else
            begin
                ancestor_relative := ancestor_relative + '/' + segment;
            end;

            ancestor_physical := live_directory_path_unlocked(
                ancestor_relative);

            if not SysUtils.DirectoryExists(ancestor_physical) then
            begin
                if nc_path_exists(ancestor_physical) then
                begin
                    nc_raise_error(nc_error_conflict,
                        'A file blocks an ancestor directory of the original path.',
                        409);
                end;

                if create_live_directory_unlocked(ancestor_relative, true) then
                begin
                    created_directories.Add(ancestor_relative);
                end;
            end;

            separator_pos := Pos('/', remaining_parent);
        end;

        data_path := trash_data_path(trash_id);
        metadata_path := trash_meta_path(trash_id);
        transaction_path := nc_join_path(locks_path,
            nc_make_unique_id + '.txn');
        write_transaction_unlocked(transaction_path,
            'operation=restore_trash' + LineEnding +
            'target_path=' + result + LineEnding +
            'file_id=' + entry.file_id + LineEnding +
            'trash_id=' + trash_id + LineEnding);

        try
            write_mapping_unlocked(result, entry.file_id);
            nc_atomic_move_file(data_path, target_path);
            current_size_and_hash_unlocked(result, target_path, restored_size,
                restored_hash);

            if nc_path_exists(metadata_path) then
            begin
                nc_delete_file_checked(metadata_path);
            end;

            nc_delete_file_checked(transaction_path);
            RemoveDir(ExtractFileDir(metadata_path));
            RemoveDir(ExtractFileDir(ExtractFileDir(metadata_path)));
        except
            recover_transaction_unlocked(transaction_path);

            if (not SysUtils.FileExists(target_path)) or
                SysUtils.FileExists(data_path) then
            begin
                raise;
            end;

            current_size_and_hash_unlocked(result, target_path, restored_size,
                restored_hash);
        end;

        for index := 0 to created_directories.Count - 1 do
        begin
            notify_change_unlocked(nc_library_directory_upsert,
                created_directories[index]);
        end;

        notify_change_unlocked(nc_library_file_upsert, result, '',
            restored_size, restored_hash, entry.file_id);
    finally
        created_directories.Free;
        f_lock.Release;
    end;
end;

procedure Tnc_file_library.move_live_file(source_relative_path : string;
    target_relative_path : string);
var
    moved_file_id : string;
    moved_hash : string;
    moved_size : Int64;
begin
    move_live_file_checked(source_relative_path, target_relative_path, '',
        moved_size, moved_hash, moved_file_id);
end;

procedure Tnc_file_library.move_live_file_checked(
    source_relative_path : string; target_relative_path : string;
    expected_source_hash : string; out moved_size : Int64;
    out moved_hash : string; out moved_file_id : string);
var
    current_file_id : string;
    normalized_expected : string;
    source_mapping_path : string;
    source_path : string;
    source_relative : string;
    target_hash : string;
    target_id : string;
    target_mapping_path : string;
    target_path : string;
    target_relative : string;
    target_size : Int64;
    tombstone : Tnc_tombstone_entry;
    transaction_path : string;
begin
    moved_size := 0;
    moved_hash := '';
    moved_file_id := '';
    normalized_expected := LowerCase(Trim(expected_source_hash));

    if (normalized_expected <> '') and (normalized_expected <> '*') and
        (not nc_is_sha256_hex(normalized_expected)) then
    begin
        nc_raise_error(nc_error_bad_request,
            'If-Match must contain a hexadecimal SHA-256 value or *.', 400);
    end;

    f_lock.Acquire;
    try
        source_relative := normalize_library_path_unlocked(source_relative_path);
        target_relative := normalize_library_path_unlocked(target_relative_path);
        source_path := live_file_path_unlocked(source_relative);
        target_path := live_file_path_unlocked(target_relative);

        if not SysUtils.FileExists(source_path) then
        begin
            { Idempotent retry after a lost move response: if the caller
              pinned a concrete SHA-256, the source tombstone points at this
              exact target with the same hash and file identity, and the live
              target still has that hash, succeed without duplicating events. }
            if (normalized_expected <> '') and (normalized_expected <> '*') and
                (source_relative <> target_relative) and
                SysUtils.FileExists(target_path) and Assigned(f_tombstones) and
                f_tombstones.lookup(source_relative, tombstone) and
                (tombstone.kind = nc_tombstone_file) and
                (tombstone.moved_to = target_relative) and
                (tombstone.content_hash = normalized_expected) then
            begin
                target_id := find_file_id_unlocked(target_relative, false);

                if (target_id <> '') and (target_id = tombstone.file_id) then
                begin
                    current_size_and_hash_unlocked(target_relative,
                        target_path, target_size, target_hash);

                    if target_hash = normalized_expected then
                    begin
                        moved_size := target_size;
                        moved_hash := target_hash;
                        moved_file_id := target_id;
                        exit;
                    end;
                end;
            end;

            nc_raise_error(nc_error_not_found, 'Source file not found.', 404);
        end;

        current_size_and_hash_unlocked(source_relative, source_path,
            moved_size, moved_hash);

        if (normalized_expected <> '') and (normalized_expected <> '*') and
            (moved_hash <> normalized_expected) then
        begin
            nc_raise_error(nc_error_conflict,
                'The source file has changed.', 412);
        end;

        if nc_path_exists(target_path) then
        begin
            nc_raise_error(nc_error_conflict, 'Destination file already exists.', 409);
        end;

        source_mapping_path := file_id_mapping_path_unlocked(source_relative);
        target_mapping_path := file_id_mapping_path_unlocked(target_relative);

        if (source_mapping_path <> target_mapping_path) and
            nc_path_exists(target_mapping_path) then
        begin
            nc_raise_error(nc_error_conflict,
                'Destination path conflicts with an existing file identity.', 409);
        end;

        current_file_id := find_file_id_unlocked(source_relative, true);
        moved_file_id := current_file_id;
        ensure_parent_dir_unlocked(target_path);
        transaction_path := nc_join_path(locks_path, nc_make_unique_id + '.txn');
        write_transaction_unlocked(transaction_path,
            'operation=move' + LineEnding +
            'source_path=' + source_relative + LineEnding +
            'target_path=' + target_relative + LineEnding +
            'file_id=' + current_file_id + LineEnding);

        try
            write_mapping_unlocked(target_relative, current_file_id);
            nc_atomic_move_file(source_path, target_path);
            remove_hash_cache_unlocked(source_relative);
            seed_hash_unlocked(target_relative, target_path, moved_hash);

            if (source_mapping_path <> target_mapping_path) and
                nc_path_exists(source_mapping_path) then
            begin
                nc_delete_file_checked(source_mapping_path);
            end;

            nc_delete_file_checked(transaction_path);
        except
            recover_transaction_unlocked(transaction_path);

            if (not SysUtils.FileExists(target_path)) or
                SysUtils.FileExists(source_path) then
            begin
                raise;
            end;

            { The file reached its destination, so the move counts as done
              and must still be published. }
            remove_hash_cache_unlocked(source_relative);
            seed_hash_unlocked(target_relative, target_path, moved_hash);
        end;

        notify_change_unlocked(nc_library_file_upsert, target_relative,
            source_relative, moved_size, moved_hash, current_file_id);
    finally
        f_lock.Release;
    end;
end;

procedure Tnc_file_library.flush_tombstones(only_if_due : Boolean);
begin
    if Assigned(f_tombstones) then
    begin
        f_tombstones.flush(only_if_due);
    end;
end;

function Tnc_file_library.lookup_tombstone(relative_path : string;
    out entry : Tnc_tombstone_entry) : Boolean;
var
    normalized_path : string;
begin
    f_lock.Acquire;
    try
        normalized_path := normalize_library_path_unlocked(relative_path);
    finally
        f_lock.Release;
    end;

    if Assigned(f_tombstones) then
    begin
        result := f_tombstones.lookup(normalized_path, entry);
    end
    else
    begin
        result := false;
    end;
end;

function Tnc_file_library.list_tombstones_after(after_path : string;
    limit : Integer; since_unix : Int64; filter : Tnc_tombstone_filter;
    out next_after : string;
    out has_more : Boolean) : Tnc_tombstone_entries;
var
    normalized_after : string;
begin
    if Trim(after_path) = '' then
    begin
        normalized_after := '';
    end
    else
    begin
        f_lock.Acquire;
        try
            normalized_after := normalize_library_path_unlocked(after_path);
        finally
            f_lock.Release;
        end;
    end;

    if Assigned(f_tombstones) then
    begin
        result := f_tombstones.list_after(normalized_after, limit, since_unix,
            filter, next_after, has_more);
    end
    else
    begin
        result := nil;
        next_after := normalized_after;
        has_more := false;
    end;
end;

function Tnc_file_library.run_tombstone_maintenance(force : Boolean;
    out swept_count : Int64) : Int64;
begin
    swept_count := 0;

    if Assigned(f_tombstones) then
    begin
        result := f_tombstones.run_maintenance(force, swept_count);
    end
    else
    begin
        result := 0;
    end;
end;

procedure Tnc_file_library.collect_listing_unlocked(current_path : string;
    relative_prefix : string; file_list : TStrings;
    directory_list : TStrings; max_count : Integer;
    var scanned_count : Integer);
var
    search_rec : TSearchRec;
    item_path : string;
    item_relative : string;
begin
    if (FindFirst(IncludeTrailingPathDelimiter(current_path) + '*', faAnyFile, search_rec) <> 0) then
    begin
        exit;
    end;

    try
        repeat
            if (search_rec.Name = '.') or (search_rec.Name = '..') then
            begin
                continue;
            end;

            Inc(scanned_count);

            if (scanned_count > (max_count * 4 + 1000)) then
            begin
                nc_raise_error(nc_error_listing_limit, 'File tree exceeds the configured listing limit.', 413);
            end;

            item_path := nc_join_path(current_path, search_rec.Name);

            if ((search_rec.Attr and faSymLink) <> 0) then
            begin
                nc_raise_error(nc_error_link_not_allowed,
                    'Symbolic links and reparse points are not allowed in the file library.', 400);
            end;

            if (relative_prefix = '') then
            begin
                item_relative := search_rec.Name;
            end
            else
            begin
                item_relative := relative_prefix + '/' + search_rec.Name;
            end;

            item_relative := normalize_library_path_unlocked(item_relative);

            if ((search_rec.Attr and faDirectory) <> 0) then
            begin
                if directory_list.Count >= max_count then
                begin
                    nc_raise_error(nc_error_listing_limit,
                        'Directory count exceeds the configured listing limit.',
                        413);
                end;

                directory_list.Add(item_relative);
                collect_listing_unlocked(item_path, item_relative, file_list,
                    directory_list, max_count, scanned_count);
            end
            else
            begin
                if file_list.Count >= max_count then
                begin
                    nc_raise_error(nc_error_listing_limit,
                        'File count exceeds the configured listing limit.', 413);
                end;

                file_list.Add(item_relative);
            end;
        until (FindNext(search_rec) <> 0);
    finally
        FindClose(search_rec);
    end;
end;

function nc_compare_listing_paths(list : TStringList; index1 : Integer;
    index2 : Integer) : Integer;
begin
    result := CompareStr(list[index1], list[index2]);
end;

procedure Tnc_file_library.ensure_listing_cache_unlocked(max_count : Integer);
var
    scanned_count : Integer;
begin
    if (max_count < 1) or (max_count > 1000000) then
    begin
        nc_raise_error(nc_error_bad_request,
            'Listing limit is invalid.', 400);
    end;

    if not f_listing_cache_valid then
    begin
        f_file_list_cache.Sorted := false;
        f_directory_list_cache.Sorted := false;
        f_file_list_cache.Clear;
        f_directory_list_cache.Clear;
        scanned_count := 0;
        collect_listing_unlocked(files_path, '', f_file_list_cache,
            f_directory_list_cache, max_count, scanned_count);
        f_file_list_cache.CustomSort(@nc_compare_listing_paths);
        f_directory_list_cache.CustomSort(@nc_compare_listing_paths);
        f_listing_cache_valid := true;
    end;

    if f_file_list_cache.Count > max_count then
    begin
        nc_raise_error(nc_error_listing_limit,
            'File count exceeds the configured listing limit.', 413);
    end;

    if f_directory_list_cache.Count > max_count then
    begin
        nc_raise_error(nc_error_listing_limit,
            'Directory count exceeds the configured listing limit.', 413);
    end;
end;

procedure Tnc_file_library.list_relative_files(list : TStrings; max_count : Integer);
begin
    f_lock.Acquire;
    try
        ensure_listing_cache_unlocked(max_count);
        list.Clear;
        list.AddStrings(f_file_list_cache);
    finally
        f_lock.Release;
    end;
end;

function nc_library_entry_after(const left_entry : Tnc_library_entry;
    const right_entry : Tnc_library_entry) : Boolean;
var
    comparison : Integer;
begin
    if left_entry.is_directory <> right_entry.is_directory then
    begin
        result := not left_entry.is_directory;
        exit;
    end;

    comparison := CompareText(left_entry.name, right_entry.name);

    if comparison = 0 then
    begin
        comparison := CompareStr(left_entry.name, right_entry.name);
    end;

    result := comparison > 0;
end;

procedure nc_sort_library_entries(var entries : Tnc_library_entries);
var
    current : Tnc_library_entry;
    index : Integer;
    target_index : Integer;
begin
    for index := 1 to Length(entries) - 1 do
    begin
        current := entries[index];
        target_index := index;

        while (target_index > 0) and
            nc_library_entry_after(entries[target_index - 1], current) do
        begin
            entries[target_index] := entries[target_index - 1];
            Dec(target_index);
        end;

        entries[target_index] := current;
    end;
end;

function Tnc_file_library.list_directory(relative_path : string;
    max_count : Integer) : Tnc_library_entries;
var
    directory_path : string;
    entry_count : Integer;
    item_path : string;
    item_relative : string;
    modified_time : TDateTime;
    normalized_path : string;
    search_rec : TSearchRec;
begin
    result := nil;

    if (max_count < 1) or (max_count > 1000000) then
    begin
        nc_raise_error(nc_error_bad_request,
            'Directory listing limit is invalid.', 400);
    end;

    f_lock.Acquire;
    try
        normalized_path := normalize_directory_path_unlocked(relative_path);
        directory_path := live_directory_path_unlocked(normalized_path);

        if not SysUtils.DirectoryExists(directory_path) then
        begin
            if nc_path_exists(directory_path) then
            begin
                nc_raise_error(nc_error_conflict,
                    'A file or unsupported entry exists at the directory path.',
                    409);
            end;

            nc_raise_error(nc_error_not_found, 'Directory not found.', 404);
        end;

        entry_count := 0;

        if FindFirst(IncludeTrailingPathDelimiter(directory_path) + '*',
            faAnyFile, search_rec) <> 0 then
        begin
            exit;
        end;

        try
            repeat
                if (search_rec.Name = '.') or
                    (search_rec.Name = '..') then
                begin
                    continue;
                end;

                if entry_count >= max_count then
                begin
                    nc_raise_error(nc_error_listing_limit,
                        'Directory contains too many entries.', 413);
                end;

                item_path := nc_join_path(directory_path, search_rec.Name);

                if ((search_rec.Attr and faSymLink) <> 0) or
                    nc_path_is_link(item_path) then
                begin
                    nc_raise_error(nc_error_link_not_allowed,
                        'Symbolic links and reparse points are not allowed in the file library.',
                        400);
                end;

                if normalized_path = '' then
                begin
                    item_relative := search_rec.Name;
                end
                else
                begin
                    item_relative := normalized_path + '/' + search_rec.Name;
                end;

                item_relative := normalize_library_path_unlocked(item_relative);
                entry_count := Length(result);
                SetLength(result, entry_count + 1);
                result[entry_count].relative_path := item_relative;
                result[entry_count].name := search_rec.Name;
                result[entry_count].is_directory :=
                    (search_rec.Attr and faDirectory) <> 0;

                if result[entry_count].is_directory then
                begin
                    result[entry_count].size := 0;
                end
                else
                begin
                    result[entry_count].size := search_rec.Size;
                end;

                if FileAge(item_path, modified_time, false) then
                begin
                    result[entry_count].modified_unix :=
                        DateTimeToUnix(modified_time, false);
                end
                else
                begin
                    result[entry_count].modified_unix := 0;
                end;
            until FindNext(search_rec) <> 0;
        finally
            FindClose(search_rec);
        end;
    finally
        f_lock.Release;
    end;

    nc_sort_library_entries(result);
end;

function Tnc_file_library.list_file_entries(offset : Integer; limit : Integer; max_count : Integer;
    include_hash : Boolean; out total_count : Integer) : Tnc_file_entries;
begin
    result := list_file_entries_filtered(offset, limit, max_count,
        include_hash, nil, total_count);
end;

function Tnc_file_library.list_directory_entries(offset : Integer;
    limit : Integer; max_count : Integer;
    out total_count : Integer) : Tnc_directory_entries;
begin
    result := list_directory_entries_filtered(offset, limit, max_count,
        nil, total_count);
end;

procedure nc_add_index_range(var ranges : Tnc_index_ranges;
    first_index : Integer; last_index : Integer);
var
    range_count : Integer;
begin
    if first_index >= last_index then
    begin
        exit;
    end;

    range_count := Length(ranges);
    SetLength(ranges, range_count + 1);
    ranges[range_count].first_index := first_index;
    ranges[range_count].last_index := last_index;
end;

function nc_listing_lower_bound(list : TStringList; value : string) : Integer;
var
    high_index : Integer;
    low_index : Integer;
    middle_index : Integer;
begin
    low_index := 0;
    high_index := list.Count;

    while low_index < high_index do
    begin
        middle_index := low_index + ((high_index - low_index) div 2);

        if CompareStr(list[middle_index], value) < 0 then
        begin
            low_index := middle_index + 1;
        end
        else
        begin
            high_index := middle_index;
        end;
    end;

    result := low_index;
end;

procedure nc_add_exact_path_range(list : TStringList; relative_path : string;
    var ranges : Tnc_index_ranges);
var
    path_index : Integer;
begin
    path_index := nc_listing_lower_bound(list, relative_path);

    if (path_index < list.Count) and
        (CompareStr(list[path_index], relative_path) = 0) then
    begin
        nc_add_index_range(ranges, path_index, path_index + 1);
    end;
end;

procedure nc_sort_and_merge_index_ranges(var ranges : Tnc_index_ranges);
var
    current_range : Tnc_index_range;
    index : Integer;
    merged_index : Integer;
    target_index : Integer;
begin
    for index := 1 to Length(ranges) - 1 do
    begin
        current_range := ranges[index];
        target_index := index;

        while (target_index > 0) and
            ((ranges[target_index - 1].first_index >
            current_range.first_index) or
            ((ranges[target_index - 1].first_index =
            current_range.first_index) and
            (ranges[target_index - 1].last_index >
            current_range.last_index))) do
        begin
            ranges[target_index] := ranges[target_index - 1];
            Dec(target_index);
        end;

        ranges[target_index] := current_range;
    end;

    if Length(ranges) = 0 then
    begin
        exit;
    end;

    merged_index := 0;

    for index := 1 to Length(ranges) - 1 do
    begin
        if ranges[index].first_index <= ranges[merged_index].last_index then
        begin
            if ranges[index].last_index > ranges[merged_index].last_index then
            begin
                ranges[merged_index].last_index := ranges[index].last_index;
            end;
        end
        else
        begin
            Inc(merged_index);
            ranges[merged_index] := ranges[index];
        end;
    end;

    SetLength(ranges, merged_index + 1);
end;

function nc_build_visible_ranges(list : TStringList;
    visible_roots : TStrings; include_ancestors : Boolean) : Tnc_index_ranges;
var
    ancestor : string;
    first_index : Integer;
    last_index : Integer;
    root_index : Integer;
    relative_root : string;
    separator_index : Integer;
begin
    result := nil;

    if not Assigned(visible_roots) then
    begin
        nc_add_index_range(result, 0, list.Count);
        exit;
    end;

    for root_index := 0 to visible_roots.Count - 1 do
    begin
        relative_root := visible_roots[root_index];

        if relative_root = '*' then
        begin
            SetLength(result, 0);
            nc_add_index_range(result, 0, list.Count);
            exit;
        end;

        if relative_root = '' then
        begin
            continue;
        end;

        nc_add_exact_path_range(list, relative_root, result);
        first_index := nc_listing_lower_bound(list, relative_root + '/');
        last_index := nc_listing_lower_bound(list, relative_root + '0');
        nc_add_index_range(result, first_index, last_index);

        if include_ancestors then
        begin
            ancestor := relative_root;
            separator_index := LastDelimiter('/', ancestor);

            while separator_index > 0 do
            begin
                SetLength(ancestor, separator_index - 1);
                nc_add_exact_path_range(list, ancestor, result);
                separator_index := LastDelimiter('/', ancestor);
            end;
        end;
    end;

    nc_sort_and_merge_index_ranges(result);
end;

function nc_visible_range_count(const ranges : Tnc_index_ranges) : Integer;
var
    index : Integer;
begin
    result := 0;

    for index := 0 to Length(ranges) - 1 do
    begin
        Inc(result, ranges[index].last_index - ranges[index].first_index);
    end;
end;

function nc_visible_count_before(const ranges : Tnc_index_ranges;
    source_index : Integer) : Integer;
var
    index : Integer;
    last_index : Integer;
begin
    result := 0;

    for index := 0 to Length(ranges) - 1 do
    begin
        last_index := ranges[index].last_index;

        if last_index > source_index then
        begin
            last_index := source_index;
        end;

        if last_index > ranges[index].first_index then
        begin
            Inc(result, last_index - ranges[index].first_index);
        end;
    end;
end;

{ Visible offset of the first entry that sorts after after_path. }
function nc_visible_offset_after(list : TStringList;
    const ranges : Tnc_index_ranges; after_path : string) : Integer;
var
    source_index : Integer;
begin
    if after_path = '' then
    begin
        result := 0;
        exit;
    end;

    source_index := nc_listing_lower_bound(list, after_path);

    if (source_index < list.Count) and (list[source_index] = after_path) then
    begin
        Inc(source_index);
    end;

    result := nc_visible_count_before(ranges, source_index);
end;

function nc_visible_source_indexes(const ranges : Tnc_index_ranges;
    offset : Integer; limit : Integer;
    out total_count : Integer) : Tnc_integer_array;
var
    available_count : Integer;
    index : Integer;
    range_count : Integer;
    result_index : Integer;
    skipped_count : Integer;
    source_index : Integer;
begin
    result := nil;
    total_count := nc_visible_range_count(ranges);
    available_count := total_count - offset;

    if available_count <= 0 then
    begin
        exit;
    end;

    if available_count > limit then
    begin
        available_count := limit;
    end;

    SetLength(result, available_count);
    result_index := 0;
    skipped_count := offset;

    for index := 0 to Length(ranges) - 1 do
    begin
        range_count := ranges[index].last_index -
            ranges[index].first_index;

        if skipped_count >= range_count then
        begin
            Dec(skipped_count, range_count);
            continue;
        end;

        source_index := ranges[index].first_index + skipped_count;
        skipped_count := 0;

        while (source_index < ranges[index].last_index) and
            (result_index < available_count) do
        begin
            result[result_index] := source_index;
            Inc(result_index);
            Inc(source_index);
        end;

        if result_index >= available_count then
        begin
            break;
        end;
    end;
end;

function Tnc_file_library.list_directory_entries_filtered(offset : Integer;
    limit : Integer; max_count : Integer; visible_roots : TStrings;
    out total_count : Integer) : Tnc_directory_entries;
var
    has_more : Boolean;
    next_after : string;
begin
    result := list_directory_page(false, '', offset, limit, max_count,
        visible_roots, total_count, next_after, has_more);
end;

function Tnc_file_library.list_directory_entries_after(after_path : string;
    limit : Integer; max_count : Integer; visible_roots : TStrings;
    out total_count : Integer; out next_after : string;
    out has_more : Boolean) : Tnc_directory_entries;
begin
    result := list_directory_page(true, after_path, 0, limit, max_count,
        visible_roots, total_count, next_after, has_more);
end;

function Tnc_file_library.list_directory_page(use_after : Boolean;
    after_path : string; offset : Integer; limit : Integer;
    max_count : Integer; visible_roots : TStrings;
    out total_count : Integer; out next_after : string;
    out has_more : Boolean) : Tnc_directory_entries;
var
    index : Integer;
    ranges : Tnc_index_ranges;
    source_indexes : Tnc_integer_array;
begin
    result := nil;
    next_after := '';
    has_more := false;

    if (offset < 0) or (limit < 1) or (limit > 1000) then
    begin
        nc_raise_error(nc_error_bad_request,
            'Invalid listing offset or limit.', 400);
    end;

    f_lock.Acquire;
    try
        ensure_listing_cache_unlocked(max_count);
        ranges := nc_build_visible_ranges(f_directory_list_cache,
            visible_roots, true);

        if use_after then
        begin
            offset := nc_visible_offset_after(f_directory_list_cache, ranges,
                after_path);
        end;

        source_indexes := nc_visible_source_indexes(ranges, offset,
            limit, total_count);
        SetLength(result, Length(source_indexes));

        for index := 0 to Length(source_indexes) - 1 do
        begin
            result[index].relative_path :=
                f_directory_list_cache[source_indexes[index]];
        end;

        if Length(source_indexes) > 0 then
        begin
            next_after := f_directory_list_cache[
                source_indexes[Length(source_indexes) - 1]];
        end;

        has_more := offset + Length(source_indexes) < total_count;
    finally
        f_lock.Release;
    end;
end;

function Tnc_file_library.list_file_entries_filtered(offset : Integer;
    limit : Integer; max_count : Integer; include_hash : Boolean;
    allowed_roots : TStrings; out total_count : Integer) : Tnc_file_entries;
var
    has_more : Boolean;
    next_after : string;
begin
    result := list_file_page(false, '', offset, limit, max_count,
        include_hash, allowed_roots, total_count, next_after, has_more);
end;

function Tnc_file_library.list_file_entries_after(after_path : string;
    limit : Integer; max_count : Integer; include_hash : Boolean;
    allowed_roots : TStrings; out total_count : Integer;
    out next_after : string; out has_more : Boolean) : Tnc_file_entries;
begin
    result := list_file_page(true, after_path, 0, limit, max_count,
        include_hash, allowed_roots, total_count, next_after, has_more);
end;

function Tnc_file_library.list_file_page(use_after : Boolean;
    after_path : string; offset : Integer; limit : Integer;
    max_count : Integer; include_hash : Boolean; allowed_roots : TStrings;
    out total_count : Integer; out next_after : string;
    out has_more : Boolean) : Tnc_file_entries;
var
    count : Integer;
    entries : Tnc_file_entries;
    file_paths : array of string;
    fingerprint : string;
    index : Integer;
    modified_unix : Int64;
    ranges : Tnc_index_ranges;
    size : Int64;
    source_indexes : Tnc_integer_array;
    stream : TFileStream;
begin
    result := nil;
    next_after := '';
    has_more := false;

    if (offset < 0) or (limit < 1) or (limit > 1000) then
    begin
        nc_raise_error(nc_error_bad_request,
            'Invalid listing offset or limit.', 400);
    end;

    { Resolve the page under the lock, then read sizes and hashes without it
      so one large unhashed file cannot stall every other request. }
    f_lock.Acquire;
    try
        ensure_listing_cache_unlocked(max_count);
        ranges := nc_build_visible_ranges(f_file_list_cache,
            allowed_roots, false);

        if use_after then
        begin
            offset := nc_visible_offset_after(f_file_list_cache, ranges,
                after_path);
        end;

        source_indexes := nc_visible_source_indexes(ranges, offset,
            limit, total_count);
        SetLength(entries, Length(source_indexes));
        SetLength(file_paths, Length(source_indexes));

        { The cursor covers every resolved path, including any file that
          disappears before it is read below. }
        if Length(source_indexes) > 0 then
        begin
            next_after := f_file_list_cache[
                source_indexes[Length(source_indexes) - 1]];
        end;

        has_more := offset + Length(source_indexes) < total_count;

        for index := 0 to Length(source_indexes) - 1 do
        begin
            entries[index].relative_path :=
                f_file_list_cache[source_indexes[index]];
            file_paths[index] := live_file_path_unlocked(
                entries[index].relative_path);
        end;
    finally
        f_lock.Release;
    end;

    count := 0;

    for index := 0 to Length(entries) - 1 do
    begin
        try
            stream := TFileStream.Create(file_paths[index],
                fmOpenRead or fmShareDenyWrite);
        except
            { Removed or replaced since the page was resolved; the change
              journal reports it separately. }
            continue;
        end;

        try
            if not nc_handle_fingerprint(stream.Handle, fingerprint, size,
                modified_unix) then
            begin
                size := stream.Size;
                modified_unix := 0;
            end;

            entries[index].size := size;
            entries[index].modified_unix := modified_unix;

            if include_hash then
            begin
                entries[index].sha256 := stream_hash(
                    entries[index].relative_path, stream);
            end
            else
            begin
                entries[index].sha256 := '';
            end;
        finally
            stream.Free;
        end;

        if count <> index then
        begin
            entries[count] := entries[index];
        end;

        Inc(count);
    end;

    SetLength(entries, count);
    result := entries;

    if include_hash then
    begin
        try
            flush_hash_index(true);
        except
            { The index is a cache; it is saved again later. }
        end;
    end;
end;

end.
