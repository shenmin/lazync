unit nc_storage_schema;

{$mode objfpc}{$H+}
{$codepage utf8}

interface

function nc_is_hex_shard_segment(const value : string) : Boolean;
function nc_sharded_metadata_dir(base_path : string;
    const hex_prefix : string) : string;
function nc_trash_shard_prefix(const trash_id : string) : string;
function nc_sharded_index_file_path(index_root : string;
    const mapping_hash : string) : string;
function nc_sharded_version_dir_path(versions_root : string;
    const file_id : string) : string;
function nc_sharded_trash_file_path(trash_root : string;
    const trash_id : string; const extension : string) : string;
procedure nc_ensure_storage_schema(meta_path : string; temp_path : string);

implementation

uses
    Classes,
    fpjson,
    jsonparser,
    SysUtils,
    nc_error_codes,
    nc_errors,
    nc_file_ops,
    nc_hash,
    nc_version;

const
    nc_storage_schema_file_name = 'storage.json';
    nc_storage_schema_max_bytes = 65536;

function nc_is_lowercase_hex_range(const value : string; start_index : Integer;
    count : Integer) : Boolean;
var
    index : Integer;
begin
    result := (start_index >= 1) and (count >= 1) and
        (Length(value) >= start_index + count - 1);

    if not result then
    begin
        exit;
    end;

    for index := start_index to start_index + count - 1 do
    begin
        if not (value[index] in ['0'..'9', 'a'..'f']) then
        begin
            result := false;
            exit;
        end;
    end;
end;

function nc_is_hex_shard_segment(const value : string) : Boolean;
begin
    result := (Length(value) = 2) and nc_is_lowercase_hex_range(value, 1, 2);
end;

function nc_sharded_metadata_dir(base_path : string;
    const hex_prefix : string) : string;
begin
    if not nc_is_lowercase_hex_range(hex_prefix, 1, 4) then
    begin
        nc_raise_error(nc_error_storage_failure,
            'Metadata shard prefix must start with four lowercase hexadecimal characters.');
    end;

    result := nc_join_path(nc_join_path(base_path, Copy(hex_prefix, 1, 2)),
        Copy(hex_prefix, 3, 2));
end;

function nc_trash_shard_prefix(const trash_id : string) : string;
var
    dash_pos : Integer;
begin
    dash_pos := Pos('-', trash_id);

    if (dash_pos > 0) and
        nc_is_lowercase_hex_range(trash_id, dash_pos + 1, 4) then
    begin
        result := Copy(trash_id, dash_pos + 1, 4);
    end
    else
    begin
        result := Copy(nc_sha256_string(trash_id), 1, 4);
    end;
end;

function nc_sharded_index_file_path(index_root : string;
    const mapping_hash : string) : string;
begin
    result := nc_join_path(nc_sharded_metadata_dir(index_root, mapping_hash),
        mapping_hash + '.meta');
end;

function nc_sharded_version_dir_path(versions_root : string;
    const file_id : string) : string;
begin
    result := nc_join_path(nc_sharded_metadata_dir(versions_root, file_id),
        file_id);
end;

function nc_sharded_trash_file_path(trash_root : string;
    const trash_id : string; const extension : string) : string;
begin
    result := nc_join_path(nc_sharded_metadata_dir(trash_root,
        nc_trash_shard_prefix(trash_id)), trash_id + extension);
end;

function nc_read_storage_schema(schema_path : string) : Integer;
var
    content : RawByteString;
    data : TJSONData;
    file_stream : TFileStream;
    format_version : Integer;
    root_json : TJSONObject;
begin
    nc_assert_path_has_no_links(schema_path);
    file_stream := TFileStream.Create(schema_path,
        fmOpenRead or fmShareDenyWrite);
    try
        if (file_stream.Size < 1) or
            (file_stream.Size > nc_storage_schema_max_bytes) then
        begin
            nc_raise_error(nc_error_config_invalid,
                'The storage schema file has an invalid size.', 500);
        end;

        SetLength(content, file_stream.Size);
        file_stream.ReadBuffer(Pointer(content)^, file_stream.Size);
    finally
        file_stream.Free;
    end;

    data := nil;
    try
        try
            data := GetJSON(UTF8String(content));
        except
            on err : Exception do
            begin
                nc_raise_error(nc_error_config_invalid,
                    'The storage schema file is not valid JSON.', 500);
            end;
        end;

        if (not Assigned(data)) or (data.JSONType <> jtObject) then
        begin
            nc_raise_error(nc_error_config_invalid,
                'The storage schema file root must be a JSON object.', 500);
        end;

        root_json := TJSONObject(data);
        format_version := root_json.Get('format', 0);

        if format_version <> 1 then
        begin
            nc_raise_error(nc_error_config_invalid,
                'The storage schema metadata format is not supported.', 500);
        end;

        result := root_json.Get('storage_schema', 0);

        if result < 1 then
        begin
            nc_raise_error(nc_error_config_invalid,
                'The storage schema version is invalid.', 500);
        end;
    finally
        data.Free;
    end;
end;

procedure nc_write_storage_schema(schema_path : string; temp_path : string;
    create_new : Boolean; migrated_from_schema : Integer);
var
    root_json : TJSONObject;
begin
    root_json := TJSONObject.Create;
    try
        root_json.Add('format', 1);
        root_json.Add('storage_schema', nc_storage_schema_version);

        if migrated_from_schema > 0 then
        begin
            root_json.Add('migrated_from_schema', migrated_from_schema);
        end;

        root_json.Add('created_by_version', nc_version_text);
        root_json.Add('created_by_commit', nc_build_commit);

        if create_new then
        begin
            nc_write_new_private_string_file_atomic(schema_path, temp_path,
                RawByteString(root_json.AsJSON));
        end
        else
        begin
            nc_write_string_file_atomic(schema_path, temp_path,
                RawByteString(root_json.AsJSON));
        end;
    finally
        root_json.Free;
    end;
end;

function nc_valid_trash_id_chars(const value : string) : Boolean;
var
    index : Integer;
begin
    result := (value <> '') and (Length(value) <= 64);

    if not result then
    begin
        exit;
    end;

    for index := 1 to Length(value) do
    begin
        if not (value[index] in ['0'..'9', 'a'..'f', '-']) then
        begin
            result := false;
            exit;
        end;
    end;
end;

procedure nc_migrate_flat_index_to_v2(index_root : string);
var
    entry_names : TStringList;
    index : Integer;
    mapping_hash : string;
    name : string;
    search_rec : TSearchRec;
    source_path : string;
    target_dir : string;
    target_path : string;
begin
    if not DirectoryExists(index_root) then
    begin
        exit;
    end;

    nc_assert_path_has_no_links(index_root);
    entry_names := TStringList.Create;
    try
        if FindFirst(IncludeTrailingPathDelimiter(index_root) + '*',
            faAnyFile, search_rec) = 0 then
        begin
            try
                repeat
                    if (search_rec.Name = '.') or (search_rec.Name = '..') then
                    begin
                        continue;
                    end;

                    source_path := nc_join_path(index_root, search_rec.Name);

                    if nc_path_is_link(source_path) then
                    begin
                        nc_raise_error(nc_error_link_not_allowed,
                            'A link was found in the file identity index.');
                    end;

                    if (search_rec.Attr and faDirectory) <> 0 then
                    begin
                        if nc_is_hex_shard_segment(search_rec.Name) then
                        begin
                            continue;
                        end;

                        nc_raise_error(nc_error_storage_failure,
                            'Unexpected directory in file identity index during migration.');
                    end;

                    entry_names.Add(search_rec.Name);
                until FindNext(search_rec) <> 0;
            finally
                FindClose(search_rec);
            end;
        end;

        for index := 0 to entry_names.Count - 1 do
        begin
            name := entry_names[index];

            if (Length(name) <> 69) or (Copy(name, 65, 5) <> '.meta') or
                (not nc_is_lowercase_hex_range(name, 1, 64)) then
            begin
                nc_raise_error(nc_error_storage_failure,
                    'Unexpected entry in file identity index during migration.');
            end;

            mapping_hash := Copy(name, 1, 64);
            source_path := nc_join_path(index_root, name);
            target_path := nc_sharded_index_file_path(index_root, mapping_hash);
            target_dir := ExtractFileDir(target_path);
            nc_ensure_directory(target_dir);
            nc_assert_path_has_no_links(target_dir);
            nc_atomic_replace_file(source_path, target_path);
        end;
    finally
        entry_names.Free;
    end;
end;

procedure nc_merge_version_dir_into_v2(source_dir : string; target_dir : string);
var
    file_names : TStringList;
    index : Integer;
    item_path : string;
    search_rec : TSearchRec;
begin
    nc_assert_path_has_no_links(source_dir);
    nc_assert_path_has_no_links(target_dir);
    file_names := TStringList.Create;
    try
        if FindFirst(IncludeTrailingPathDelimiter(source_dir) + '*',
            faAnyFile, search_rec) = 0 then
        begin
            try
                repeat
                    if (search_rec.Name = '.') or (search_rec.Name = '..') then
                    begin
                        continue;
                    end;

                    item_path := nc_join_path(source_dir, search_rec.Name);

                    if nc_path_is_link(item_path) then
                    begin
                        nc_raise_error(nc_error_link_not_allowed,
                            'A link was found in historical version storage.');
                    end;

                    if (search_rec.Attr and faDirectory) <> 0 then
                    begin
                        nc_raise_error(nc_error_storage_failure,
                            'Unexpected directory inside a version history folder.');
                    end;

                    file_names.Add(search_rec.Name);
                until FindNext(search_rec) <> 0;
            finally
                FindClose(search_rec);
            end;
        end;

        for index := 0 to file_names.Count - 1 do
        begin
            nc_atomic_replace_file(
                nc_join_path(source_dir, file_names[index]),
                nc_join_path(target_dir, file_names[index]));
        end;

        if not RemoveDir(source_dir) then
        begin
            nc_raise_error(nc_error_storage_failure,
                'Unable to remove migrated flat version folder.');
        end;
    finally
        file_names.Free;
    end;
end;

procedure nc_migrate_flat_versions_to_v2(versions_root : string);
var
    dir_names : TStringList;
    file_id : string;
    index : Integer;
    parent_dir : string;
    search_rec : TSearchRec;
    source_dir : string;
    target_dir : string;
begin
    if not DirectoryExists(versions_root) then
    begin
        exit;
    end;

    nc_assert_path_has_no_links(versions_root);
    dir_names := TStringList.Create;
    try
        if FindFirst(IncludeTrailingPathDelimiter(versions_root) + '*',
            faAnyFile, search_rec) = 0 then
        begin
            try
                repeat
                    if (search_rec.Name = '.') or (search_rec.Name = '..') then
                    begin
                        continue;
                    end;

                    source_dir := nc_join_path(versions_root, search_rec.Name);

                    if nc_path_is_link(source_dir) then
                    begin
                        nc_raise_error(nc_error_link_not_allowed,
                            'A link was found in historical version storage.');
                    end;

                    if (search_rec.Attr and faDirectory) = 0 then
                    begin
                        nc_raise_error(nc_error_storage_failure,
                            'Unexpected file at the root of historical version storage.');
                    end;

                    if nc_is_hex_shard_segment(search_rec.Name) then
                    begin
                        continue;
                    end;

                    dir_names.Add(search_rec.Name);
                until FindNext(search_rec) <> 0;
            finally
                FindClose(search_rec);
            end;
        end;

        for index := 0 to dir_names.Count - 1 do
        begin
            file_id := dir_names[index];

            if ((Length(file_id) <> 32) and (Length(file_id) <> 64)) or
                (not nc_is_lowercase_hex_range(file_id, 1, Length(file_id))) then
            begin
                nc_raise_error(nc_error_storage_failure,
                    'Unexpected folder in historical version storage during migration.');
            end;

            source_dir := nc_join_path(versions_root, file_id);
            target_dir := nc_sharded_version_dir_path(versions_root, file_id);
            parent_dir := ExtractFileDir(target_dir);
            nc_ensure_directory(parent_dir);
            nc_assert_path_has_no_links(parent_dir);

            if DirectoryExists(target_dir) then
            begin
                nc_merge_version_dir_into_v2(source_dir, target_dir);
            end
            else if not RenameFile(source_dir, target_dir) then
            begin
                nc_ensure_directory(target_dir);
                nc_merge_version_dir_into_v2(source_dir, target_dir);
            end;
        end;
    finally
        dir_names.Free;
    end;
end;

procedure nc_migrate_flat_trash_to_v2(trash_root : string);
var
    entry_names : TStringList;
    ext : string;
    index : Integer;
    name : string;
    search_rec : TSearchRec;
    source_path : string;
    target_dir : string;
    target_path : string;
    trash_id : string;
begin
    if not DirectoryExists(trash_root) then
    begin
        exit;
    end;

    nc_assert_path_has_no_links(trash_root);
    entry_names := TStringList.Create;
    try
        if FindFirst(IncludeTrailingPathDelimiter(trash_root) + '*',
            faAnyFile, search_rec) = 0 then
        begin
            try
                repeat
                    if (search_rec.Name = '.') or (search_rec.Name = '..') then
                    begin
                        continue;
                    end;

                    source_path := nc_join_path(trash_root, search_rec.Name);

                    if nc_path_is_link(source_path) then
                    begin
                        nc_raise_error(nc_error_link_not_allowed,
                            'A link was found in trash storage.');
                    end;

                    if (search_rec.Attr and faDirectory) <> 0 then
                    begin
                        if nc_is_hex_shard_segment(search_rec.Name) then
                        begin
                            continue;
                        end;

                        nc_raise_error(nc_error_storage_failure,
                            'Unexpected directory in trash storage during migration.');
                    end;

                    entry_names.Add(search_rec.Name);
                until FindNext(search_rec) <> 0;
            finally
                FindClose(search_rec);
            end;
        end;

        for index := 0 to entry_names.Count - 1 do
        begin
            name := entry_names[index];
            ext := ExtractFileExt(name);
            trash_id := ChangeFileExt(name, '');

            if ((ext <> '.data') and (ext <> '.meta')) or
                (not nc_valid_trash_id_chars(trash_id)) then
            begin
                nc_raise_error(nc_error_storage_failure,
                    'Unexpected entry in trash storage during migration.');
            end;

            source_path := nc_join_path(trash_root, name);
            target_path := nc_sharded_trash_file_path(trash_root, trash_id,
                ext);
            target_dir := ExtractFileDir(target_path);
            nc_ensure_directory(target_dir);
            nc_assert_path_has_no_links(target_dir);
            nc_atomic_replace_file(source_path, target_path);
        end;
    finally
        entry_names.Free;
    end;
end;

procedure nc_migrate_storage_v1_to_v2(meta_path : string; schema_path : string;
    temp_path : string);
begin
    nc_migrate_flat_index_to_v2(nc_join_path(meta_path, 'index'));
    nc_migrate_flat_versions_to_v2(nc_join_path(meta_path, 'versions'));
    nc_migrate_flat_trash_to_v2(nc_join_path(meta_path, 'trash'));
    nc_write_storage_schema(schema_path, temp_path, false, 1);
    nc_assert_path_has_no_links(schema_path);
end;

procedure nc_ensure_storage_schema(meta_path : string; temp_path : string);
var
    schema_path : string;
    storage_schema : Integer;
begin
    nc_assert_path_has_no_links(meta_path);
    nc_assert_path_has_no_links(temp_path);
    schema_path := nc_join_path(meta_path, nc_storage_schema_file_name);

    if not FileExists(schema_path) then
    begin
        nc_write_storage_schema(schema_path, temp_path, true, 0);
        nc_assert_path_has_no_links(schema_path);
        exit;
    end;

    storage_schema := nc_read_storage_schema(schema_path);

    if storage_schema > nc_storage_schema_version then
    begin
        nc_raise_error(nc_error_config_invalid,
            Format('The file library requires storage schema %d, but this server supports up to %d.',
            [storage_schema, nc_storage_schema_version]), 500);
    end;

    if storage_schema = 1 then
    begin
        nc_migrate_storage_v1_to_v2(meta_path, schema_path, temp_path);
        exit;
    end;

    if storage_schema < nc_storage_schema_version then
    begin
        nc_raise_error(nc_error_config_invalid,
            Format('The file library uses storage schema %d and requires an explicit migration to %d.',
            [storage_schema, nc_storage_schema_version]), 500);
    end;
end;

end.
