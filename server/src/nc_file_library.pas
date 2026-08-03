unit nc_file_library;

{$mode objfpc}{$H+}

interface

uses
    Classes,
    SyncObjs;

type
    Tnc_library_change_kind = (
        nc_library_file_upsert,
        nc_library_file_delete,
        nc_library_directory_upsert,
        nc_library_directory_delete
    );

    Tnc_library_change_handler = procedure(kind : Tnc_library_change_kind;
        relative_path : string; source_path : string) of object;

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

    Tnc_file_library = class
    private
        f_root_path : string;
        f_default_version_count : Integer;
        f_directory_list_cache : TStringList;
        f_file_list_cache : TStringList;
        f_hash_cache : TStringList;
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
        function get_cached_file_hash_unlocked(relative_path : string;
            file_path : string; size : Int64; modified_unix : Int64;
            known_hash : string = '') : string;
        function live_directory_path_unlocked(relative_path : string) : string;
        function live_file_path_unlocked(relative_path : string) : string;
        function make_tmp_path_unlocked : string;
        function make_version_dir_unlocked(relative_path : string; create_mapping : Boolean) : string;
        function normalize_directory_path_unlocked(relative_path : string) : string;
        function normalize_library_path_unlocked(relative_path : string) : string;
        procedure invalidate_listing_cache_unlocked;
        procedure notify_change_unlocked(kind : Tnc_library_change_kind;
            relative_path : string; source_path : string = '');
        procedure recover_transaction_unlocked(transaction_path : string);
        procedure recover_transactions_unlocked;
        procedure remove_hash_cache_unlocked(relative_path : string);
        procedure set_default_version_count(value : Integer);
        function create_version_unlocked(relative_path : string;
            purge_versions : Boolean = true) : string;
        function list_versions_unlocked(relative_path : string) : TStringList;
        procedure purge_old_versions_unlocked(relative_path : string);
        procedure validate_expected_current_unlocked(target_path : string; expected_hash : string);
        procedure validate_file_id_unlocked(value : string);
        procedure validate_version_id(version_id : string);
        procedure write_transaction_unlocked(transaction_path : string; content : RawByteString);
        procedure write_mapping_unlocked(relative_path : string; file_id : string);
        function write_temp_stream_unlocked(source : TStream; expected_hash : string;
            out actual_hash : string) : string;
        function write_temp_content_unlocked(content : RawByteString; expected_hash : string;
            out actual_hash : string) : string;
    public
        constructor create(root_path : string);
        destructor destroy; override;
        procedure initialize;
        procedure create_live_directory(relative_path : string);
        function ensure_live_directory(relative_path : string) : Boolean;
        procedure delete_live_directory(relative_path : string);
        function directory_exists(relative_path : string) : Boolean;
        function live_file_path(relative_path : string) : string;
        procedure ensure_live_parent(relative_path : string);
        function file_exists(relative_path : string) : Boolean;
        function file_hash(relative_path : string) : string;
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
        function create_version(relative_path : string) : string;
        function list_versions(relative_path : string) : TStringList;
        procedure restore_version(relative_path : string; version_id : string);
        function delete_live_file_to_trash(relative_path : string) : string;
        procedure move_live_file(source_relative_path : string; target_relative_path : string);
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

        property root_path : string read f_root_path;
        property files_path : string read get_files_path;
        property meta_path : string read get_meta_path;
        property versions_path : string read get_versions_path;
        property trash_path : string read get_trash_path;
        property tmp_path : string read get_tmp_path;
        property locks_path : string read get_locks_path;
        property index_path : string read get_index_path;
        property default_version_count : Integer read f_default_version_count write set_default_version_count;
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
    nc_hash,
    nc_path_rules;

type
    Tnc_file_hash_cache_item = class
    public
        content_hash : string;
        modified_unix : Int64;
        size : Int64;
    end;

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
    f_hash_cache := TStringList.Create;
    f_hash_cache.CaseSensitive := true;
    f_hash_cache.Duplicates := dupError;
    f_hash_cache.Sorted := true;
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
    source_path : string);
begin
    invalidate_listing_cache_unlocked;

    if Assigned(f_on_change) then
    begin
        f_on_change(kind, relative_path, source_path);
    end;
end;

destructor Tnc_file_library.destroy;
var
    index : Integer;
begin
    f_instance_lock.Free;
    f_lock.Free;

    for index := f_hash_cache.Count - 1 downto 0 do
    begin
        f_hash_cache.Objects[index].Free;
    end;

    f_hash_cache.Free;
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
        recover_transactions_unlocked;
        cleanup_temp_files_unlocked;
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
var
    index : Integer;
    item : TObject;
begin
    index := f_hash_cache.IndexOf(relative_path);

    if index >= 0 then
    begin
        item := f_hash_cache.Objects[index];
        f_hash_cache.Delete(index);
        item.Free;
    end;
end;

function Tnc_file_library.get_cached_file_hash_unlocked(
    relative_path : string; file_path : string; size : Int64;
    modified_unix : Int64; known_hash : string) : string;
var
    cache_item : Tnc_file_hash_cache_item;
    index : Integer;
begin
    known_hash := LowerCase(Trim(known_hash));

    if (known_hash <> '') and (not nc_is_sha256_hex(known_hash)) then
    begin
        nc_raise_error(nc_error_storage_failure,
            'Known file hash is invalid.');
    end;

    index := f_hash_cache.IndexOf(relative_path);

    if index >= 0 then
    begin
        cache_item := Tnc_file_hash_cache_item(
            f_hash_cache.Objects[index]);
    end
    else
    begin
        cache_item := Tnc_file_hash_cache_item.Create;
        try
            f_hash_cache.AddObject(relative_path, cache_item);
        except
            cache_item.Free;
            raise;
        end;
    end;

    if known_hash <> '' then
    begin
        result := known_hash;
    end
    else if (cache_item.size = size) and
        (cache_item.modified_unix = modified_unix) and
        nc_is_sha256_hex(cache_item.content_hash) then
    begin
        result := cache_item.content_hash;
        exit;
    end
    else
    begin
        result := nc_sha256_file(file_path);
    end;

    cache_item.size := size;
    cache_item.modified_unix := modified_unix;
    cache_item.content_hash := result;
end;

function Tnc_file_library.file_hash(relative_path : string) : string;
var
    file_stream : TFileStream;
    modified_time : TDateTime;
    modified_unix : Int64;
    normalized_path : string;
    target_path : string;
begin
    f_lock.Acquire;
    try
        normalized_path := normalize_library_path_unlocked(relative_path);
        target_path := live_file_path_unlocked(normalized_path);

        if not SysUtils.FileExists(target_path) then
        begin
            nc_raise_error(nc_error_not_found, 'File not found.', 404);
        end;

        file_stream := TFileStream.Create(target_path,
            fmOpenRead or fmShareDenyWrite);
        try
            if FileAge(target_path, modified_time, false) then
            begin
                modified_unix := DateTimeToUnix(modified_time, false);
            end
            else
            begin
                modified_unix := 0;
            end;

            result := get_cached_file_hash_unlocked(normalized_path,
                target_path, file_stream.Size, modified_unix);
        finally
            file_stream.Free;
        end;
    finally
        f_lock.Release;
    end;
end;

function Tnc_file_library.file_matches(relative_path : string; size : Int64;
    content_hash : string) : Boolean;
var
    file_stream : TFileStream;
    modified_time : TDateTime;
    modified_unix : Int64;
    normalized_path : string;
    target_path : string;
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
        target_path := live_file_path_unlocked(normalized_path);

        if not SysUtils.FileExists(target_path) then
        begin
            exit;
        end;

        file_stream := TFileStream.Create(target_path,
            fmOpenRead or fmShareDenyWrite);
        try
            if file_stream.Size <> size then
            begin
                exit;
            end;

            if FileAge(target_path, modified_time, false) then
            begin
                modified_unix := DateTimeToUnix(modified_time, false);
            end
            else
            begin
                modified_unix := 0;
            end;

            result := get_cached_file_hash_unlocked(normalized_path,
                target_path, file_stream.Size, modified_unix) = content_hash;
        finally
            file_stream.Free;
        end;
    finally
        f_lock.Release;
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

function Tnc_file_library.file_id_mapping_path_unlocked(relative_path : string) : string;
var
    canonical_path : string;
begin
    canonical_path := LowerCase(normalize_library_path_unlocked(relative_path));
    result := nc_join_path(index_path, nc_sha256_string(canonical_path) + '.meta');
end;

procedure Tnc_file_library.write_mapping_unlocked(relative_path : string; file_id : string);
var
    content : RawByteString;
begin
    content := 'id=' + file_id + LineEnding +
        'path=' + normalize_library_path_unlocked(relative_path) + LineEnding;
    nc_write_string_file_atomic(file_id_mapping_path_unlocked(relative_path), tmp_path, content);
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

    if DirectoryExists(nc_join_path(versions_path, legacy_id)) then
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
            data_path := nc_join_path(trash_path, trash_id + '.data');
            metadata_path := nc_join_path(trash_path, trash_id + '.meta');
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
                nc_write_string_file_atomic(metadata_path, tmp_path,
                    'path=' + source_relative + LineEnding +
                    'file_id=' + current_file_id + LineEnding);

                if nc_path_exists(source_mapping) then
                begin
                    nc_delete_file_checked(source_mapping);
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
        result := nc_join_path(versions_path, current_file_id);
        nc_assert_path_has_no_links(result);
    end;
end;

function Tnc_file_library.make_tmp_path_unlocked : string;
begin
    result := nc_join_path(tmp_path, nc_make_unique_id + '.tmp');
end;

function Tnc_file_library.write_temp_stream_unlocked(source : TStream; expected_hash : string;
    out actual_hash : string) : string;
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
        source.Position := 0;
        temp_stream := TFileStream.Create(result, fmCreate);
        temp_stream.CopyFrom(source, 0);

        if not FileFlush(temp_stream.Handle) then
        begin
            nc_raise_error(nc_error_storage_failure, 'Unable to flush uploaded content.');
        end;

        FreeAndNil(temp_stream);
        actual_hash := nc_sha256_file(result);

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

function Tnc_file_library.write_temp_content_unlocked(content : RawByteString;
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
        actual_hash := nc_sha256_file(result);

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

procedure Tnc_file_library.validate_expected_current_unlocked(target_path : string;
    expected_hash : string);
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

    actual_hash := nc_sha256_file(target_path);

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
    normalized_path : string;
    target_path : string;
    temp_path : string;
begin
    f_lock.Acquire;
    temp_path := '';
    try
        normalized_path := normalize_library_path_unlocked(relative_path);
        target_path := live_file_path_unlocked(normalized_path);
        find_file_id_unlocked(normalized_path, false);
        validate_expected_current_unlocked(target_path, expected_current_hash);
        temp_path := write_temp_content_unlocked(content, expected_content_hash, actual_hash);
        result := Length(content);

        if SysUtils.FileExists(target_path) then
        begin
            create_version_unlocked(normalized_path, false);
        end;

        ensure_parent_dir_unlocked(target_path);
        nc_atomic_replace_file(temp_path, target_path);
        temp_path := '';
        remove_hash_cache_unlocked(normalized_path);
        find_file_id_unlocked(normalized_path, true);
        purge_old_versions_unlocked(normalized_path);
        notify_change_unlocked(nc_library_file_upsert, normalized_path);
    finally
        if (temp_path <> '') and nc_path_exists(temp_path) then
        begin
            SysUtils.DeleteFile(temp_path);
        end;

        f_lock.Release;
    end;
end;

function Tnc_file_library.write_live_stream(relative_path : string;
    source : TStream; expected_hash : string;
    expected_current_hash : string) : Int64;
var
    actual_hash : string;
    normalized_path : string;
    target_path : string;
    temp_path : string;
begin
    f_lock.Acquire;
    temp_path := '';
    try
        normalized_path := normalize_library_path_unlocked(relative_path);
        target_path := live_file_path_unlocked(normalized_path);
        find_file_id_unlocked(normalized_path, false);
        validate_expected_current_unlocked(target_path,
            expected_current_hash);
        temp_path := write_temp_stream_unlocked(source, expected_hash, actual_hash);

        with TFileStream.Create(temp_path, fmOpenRead or fmShareDenyWrite) do
        try
            result := Size;
        finally
            Free;
        end;

        if SysUtils.FileExists(target_path) then
        begin
            create_version_unlocked(normalized_path, false);
        end;

        ensure_parent_dir_unlocked(target_path);
        nc_atomic_replace_file(temp_path, target_path);
        temp_path := '';
        remove_hash_cache_unlocked(normalized_path);
        find_file_id_unlocked(normalized_path, true);
        purge_old_versions_unlocked(normalized_path);
        notify_change_unlocked(nc_library_file_upsert, normalized_path);
    finally
        if (temp_path <> '') and nc_path_exists(temp_path) then
        begin
            SysUtils.DeleteFile(temp_path);
        end;

        f_lock.Release;
    end;
end;

function Tnc_file_library.create_version_unlocked(relative_path : string;
    purge_versions : Boolean) : string;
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
    result := FormatDateTime('yyyymmddhhnnsszzz', LocalTimeToUniversal(Now)) +
        '-' + nc_make_unique_id;
    version_path := nc_join_path(version_dir, result);
    temp_path := make_tmp_path_unlocked;

    try
        nc_copy_file_checked(target_path, temp_path);
        nc_atomic_move_file(temp_path, version_path);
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
    normalized_path : string;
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
        find_file_id_unlocked(normalized_path, true);
        purge_old_versions_unlocked(normalized_path);
        notify_change_unlocked(nc_library_file_upsert, normalized_path);
    finally
        if (temp_path <> '') and nc_path_exists(temp_path) then
        begin
            SysUtils.DeleteFile(temp_path);
        end;

        f_lock.Release;
    end;
end;

function Tnc_file_library.delete_live_file_to_trash(relative_path : string) : string;
var
    data_path : string;
    current_file_id : string;
    file_path : string;
    mapping_path : string;
    metadata_path : string;
    normalized_path : string;
    transaction_path : string;
begin
    f_lock.Acquire;
    try
        normalized_path := normalize_library_path_unlocked(relative_path);
        file_path := live_file_path_unlocked(normalized_path);

        if not SysUtils.FileExists(file_path) then
        begin
            nc_raise_error(nc_error_not_found, 'File not found.', 404);
        end;

        current_file_id := find_file_id_unlocked(normalized_path, true);
        create_version_unlocked(normalized_path, false);
        result := FormatDateTime('yyyymmddhhnnsszzz', LocalTimeToUniversal(Now)) +
            '-' + nc_make_unique_id;
        data_path := nc_join_path(trash_path, result + '.data');
        metadata_path := nc_join_path(trash_path, result + '.meta');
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
                'file_id=' + current_file_id + LineEnding);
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

            if SysUtils.FileExists(data_path) and
                (not SysUtils.FileExists(file_path)) then
            begin
                exit;
            end;

            raise;
        end;

        notify_change_unlocked(nc_library_file_delete,
            normalized_path);
    finally
        f_lock.Release;
    end;
end;

procedure Tnc_file_library.move_live_file(source_relative_path : string;
    target_relative_path : string);
var
    current_file_id : string;
    source_mapping_path : string;
    source_path : string;
    source_relative : string;
    target_mapping_path : string;
    target_path : string;
    target_relative : string;
    transaction_path : string;
begin
    f_lock.Acquire;
    try
        source_relative := normalize_library_path_unlocked(source_relative_path);
        target_relative := normalize_library_path_unlocked(target_relative_path);
        source_path := live_file_path_unlocked(source_relative);
        target_path := live_file_path_unlocked(target_relative);

        if not SysUtils.FileExists(source_path) then
        begin
            nc_raise_error(nc_error_not_found, 'Source file not found.', 404);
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
            remove_hash_cache_unlocked(target_relative);

            if (source_mapping_path <> target_mapping_path) and
                nc_path_exists(source_mapping_path) then
            begin
                nc_delete_file_checked(source_mapping_path);
            end;

            nc_delete_file_checked(transaction_path);
        except
            recover_transaction_unlocked(transaction_path);

            if SysUtils.FileExists(target_path) and
                (not SysUtils.FileExists(source_path)) then
            begin
                exit;
            end;

            raise;
        end;

        notify_change_unlocked(nc_library_file_delete,
            source_relative);
        notify_change_unlocked(nc_library_file_upsert,
            target_relative, source_relative);
    finally
        f_lock.Release;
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
    index : Integer;
    ranges : Tnc_index_ranges;
    source_indexes : Tnc_integer_array;
begin
    result := nil;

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
        source_indexes := nc_visible_source_indexes(ranges, offset,
            limit, total_count);
        SetLength(result, Length(source_indexes));

        for index := 0 to Length(source_indexes) - 1 do
        begin
            result[index].relative_path :=
                f_directory_list_cache[source_indexes[index]];
        end;
    finally
        f_lock.Release;
    end;
end;

function Tnc_file_library.list_file_entries_filtered(offset : Integer;
    limit : Integer; max_count : Integer; include_hash : Boolean;
    allowed_roots : TStrings; out total_count : Integer) : Tnc_file_entries;
var
    file_path : string;
    file_stream : TFileStream;
    index : Integer;
    modified_time : TDateTime;
    ranges : Tnc_index_ranges;
    source_indexes : Tnc_integer_array;
begin
    result := nil;

    if (offset < 0) or (limit < 1) or (limit > 1000) then
    begin
        nc_raise_error(nc_error_bad_request,
            'Invalid listing offset or limit.', 400);
    end;

    f_lock.Acquire;
    try
        ensure_listing_cache_unlocked(max_count);
        ranges := nc_build_visible_ranges(f_file_list_cache,
            allowed_roots, false);
        source_indexes := nc_visible_source_indexes(ranges, offset,
            limit, total_count);
        SetLength(result, Length(source_indexes));

        for index := 0 to Length(source_indexes) - 1 do
        begin
            result[index].relative_path :=
                f_file_list_cache[source_indexes[index]];
            file_path := live_file_path_unlocked(result[index].relative_path);
            file_stream := TFileStream.Create(file_path,
                fmOpenRead or fmShareDenyWrite);
            try
                result[index].size := file_stream.Size;
            finally
                file_stream.Free;
            end;

            if FileAge(file_path, modified_time, false) then
            begin
                result[index].modified_unix :=
                    DateTimeToUnix(modified_time, false);
            end
            else
            begin
                result[index].modified_unix := 0;
            end;

            if include_hash then
            begin
                result[index].sha256 := get_cached_file_hash_unlocked(
                    result[index].relative_path, file_path,
                    result[index].size, result[index].modified_unix);
            end
            else
            begin
                result[index].sha256 := '';
            end;
        end;
    finally
        f_lock.Release;
    end;
end;

end.
