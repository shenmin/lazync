unit nc_sync_decision;

{$mode objfpc}{$H+}
{$codepage utf8}

interface

type
    Tnc_local_entry_kind = (
        nc_local_entry_missing,
        nc_local_entry_file,
        nc_local_entry_other
    );

    Tnc_remote_entry_kind = (
        nc_remote_entry_unknown,
        nc_remote_entry_missing,
        nc_remote_entry_file
    );

    Tnc_sync_conflict_reason = (
        nc_conflict_none,
        nc_conflict_both_added_different,
        nc_conflict_both_changed_different,
        nc_conflict_local_blocked_remote_file,
        nc_conflict_local_blocked_remote_delete,
        nc_conflict_remote_deleted_local_modified
    );

    Tnc_sync_action_kind = (
        nc_sync_action_none,
        nc_sync_action_need_local_hash,
        nc_sync_action_need_remote_state,
        nc_sync_action_adopt_synced,
        nc_sync_action_upload,
        nc_sync_action_download,
        nc_sync_action_delete_local,
        nc_sync_action_delete_remote,
        nc_sync_action_forget_state,
        nc_sync_action_conflict
    );

    Tnc_baseline_file_state = record
        present : Boolean;
        size : Int64;
        modified : Int64;
        content_hash : string;
    end;

    Tnc_local_file_state = record
        kind : Tnc_local_entry_kind;
        size : Int64;
        modified : Int64;
        hash_known : Boolean;
        content_hash : string;
    end;

    Tnc_remote_file_state = record
        kind : Tnc_remote_entry_kind;
        in_read_scope : Boolean;
        size : Int64;
        content_hash : string;
    end;

    Tnc_sync_decision_options = record
        is_filtered : Boolean;
        propagate_local_delete : Boolean;
    end;

    Tnc_sync_decision = record
        action : Tnc_sync_action_kind;
        conflict_reason : Tnc_sync_conflict_reason;
        expected_remote_hash : string;
        clear_pending : Boolean;
        remote_modified_after_local_delete : Boolean;
    end;

function nc_make_baseline_missing : Tnc_baseline_file_state;
function nc_make_baseline_file(size : Int64; modified : Int64;
    const content_hash : string) : Tnc_baseline_file_state;

function nc_make_local_missing : Tnc_local_file_state;
function nc_make_local_other : Tnc_local_file_state;
function nc_make_local_file(size : Int64;
    modified : Int64) : Tnc_local_file_state;
function nc_make_local_hashed_file(size : Int64; modified : Int64;
    const content_hash : string) : Tnc_local_file_state;

function nc_make_remote_unknown : Tnc_remote_file_state;
function nc_make_remote_missing(
    in_read_scope : Boolean = true) : Tnc_remote_file_state;
function nc_make_remote_file(size : Int64; const content_hash : string;
    in_read_scope : Boolean = true) : Tnc_remote_file_state;

function nc_make_sync_options(is_filtered : Boolean = false;
    propagate_local_delete : Boolean = false) : Tnc_sync_decision_options;

function nc_should_confirm_remote_deletion(sync_scope_known : Boolean;
    is_filtered : Boolean; remote_listed : Boolean;
    in_read_scope : Boolean) : Boolean;

function nc_decide_file_sync(const baseline : Tnc_baseline_file_state;
    const local : Tnc_local_file_state;
    const remote : Tnc_remote_file_state;
    const options : Tnc_sync_decision_options) : Tnc_sync_decision;

function nc_sync_conflict_message(reason : Tnc_sync_conflict_reason;
    from_change_event : Boolean = false) : string;

implementation

function nc_empty_decision(action : Tnc_sync_action_kind) : Tnc_sync_decision;
begin
    result.action := action;
    result.conflict_reason := nc_conflict_none;
    result.expected_remote_hash := '';
    result.clear_pending := false;
    result.remote_modified_after_local_delete := false;
end;

function nc_conflict_decision(
    reason : Tnc_sync_conflict_reason) : Tnc_sync_decision;
begin
    result := nc_empty_decision(nc_sync_action_conflict);
    result.conflict_reason := reason;
end;

function nc_make_baseline_missing : Tnc_baseline_file_state;
begin
    result.present := false;
    result.size := 0;
    result.modified := 0;
    result.content_hash := '';
end;

function nc_make_baseline_file(size : Int64; modified : Int64;
    const content_hash : string) : Tnc_baseline_file_state;
begin
    result.present := true;
    result.size := size;
    result.modified := modified;
    result.content_hash := content_hash;
end;

function nc_make_local_missing : Tnc_local_file_state;
begin
    result.kind := nc_local_entry_missing;
    result.size := 0;
    result.modified := 0;
    result.hash_known := false;
    result.content_hash := '';
end;

function nc_make_local_other : Tnc_local_file_state;
begin
    result.kind := nc_local_entry_other;
    result.size := 0;
    result.modified := 0;
    result.hash_known := false;
    result.content_hash := '';
end;

function nc_make_local_file(size : Int64;
    modified : Int64) : Tnc_local_file_state;
begin
    result.kind := nc_local_entry_file;
    result.size := size;
    result.modified := modified;
    result.hash_known := false;
    result.content_hash := '';
end;

function nc_make_local_hashed_file(size : Int64; modified : Int64;
    const content_hash : string) : Tnc_local_file_state;
begin
    result.kind := nc_local_entry_file;
    result.size := size;
    result.modified := modified;
    result.hash_known := true;
    result.content_hash := content_hash;
end;

function nc_make_remote_unknown : Tnc_remote_file_state;
begin
    result.kind := nc_remote_entry_unknown;
    result.in_read_scope := true;
    result.size := 0;
    result.content_hash := '';
end;

function nc_make_remote_missing(
    in_read_scope : Boolean = true) : Tnc_remote_file_state;
begin
    result.kind := nc_remote_entry_missing;
    result.in_read_scope := in_read_scope;
    result.size := 0;
    result.content_hash := '';
end;

function nc_make_remote_file(size : Int64; const content_hash : string;
    in_read_scope : Boolean = true) : Tnc_remote_file_state;
begin
    result.kind := nc_remote_entry_file;
    result.in_read_scope := in_read_scope;
    result.size := size;
    result.content_hash := content_hash;
end;

function nc_make_sync_options(is_filtered : Boolean = false;
    propagate_local_delete : Boolean = false) : Tnc_sync_decision_options;
begin
    result.is_filtered := is_filtered;
    result.propagate_local_delete := propagate_local_delete;
end;

function nc_should_confirm_remote_deletion(sync_scope_known : Boolean;
    is_filtered : Boolean; remote_listed : Boolean;
    in_read_scope : Boolean) : Boolean;
begin
    result := sync_scope_known and (not is_filtered) and
        (not remote_listed) and in_read_scope;
end;

function nc_decide_when_remote_file(const baseline : Tnc_baseline_file_state;
    const local : Tnc_local_file_state;
    const remote : Tnc_remote_file_state;
    const options : Tnc_sync_decision_options) : Tnc_sync_decision;
begin
    if not remote.in_read_scope then
    begin
        result := nc_empty_decision(nc_sync_action_none);
        exit;
    end;

    case local.kind of
        nc_local_entry_file:
        begin
            if baseline.present and
                (remote.content_hash = baseline.content_hash) then
            begin
                { Remote matches the synchronized baseline; local upload
                  planning evaluates local edits separately without hashing
                  every unchanged file during a remote scan. }
                result := nc_empty_decision(nc_sync_action_none);
                exit;
            end;

            if not local.hash_known then
            begin
                result := nc_empty_decision(nc_sync_action_need_local_hash);
                exit;
            end;

            if local.content_hash = remote.content_hash then
            begin
                result := nc_empty_decision(nc_sync_action_adopt_synced);
                result.clear_pending := baseline.present;
                exit;
            end;

            if not baseline.present then
            begin
                result := nc_conflict_decision(
                    nc_conflict_both_added_different);
                exit;
            end;

            if local.content_hash <> baseline.content_hash then
            begin
                result := nc_conflict_decision(
                    nc_conflict_both_changed_different);
                exit;
            end;

            result := nc_empty_decision(nc_sync_action_download);
        end;

        nc_local_entry_other:
        begin
            result := nc_conflict_decision(
                nc_conflict_local_blocked_remote_file);
        end;

        nc_local_entry_missing:
        begin
            if (not baseline.present) or
                (not options.propagate_local_delete) then
            begin
                result := nc_empty_decision(nc_sync_action_download);
                exit;
            end;

            if remote.content_hash = baseline.content_hash then
            begin
                result := nc_empty_decision(nc_sync_action_delete_remote);
                result.expected_remote_hash := baseline.content_hash;
                result.clear_pending := true;
                exit;
            end;

            result := nc_empty_decision(nc_sync_action_download);
            result.remote_modified_after_local_delete := true;
        end;
    end;
end;

function nc_decide_when_remote_missing(const baseline : Tnc_baseline_file_state;
    const local : Tnc_local_file_state;
    const remote : Tnc_remote_file_state) : Tnc_sync_decision;
begin
    if (not remote.in_read_scope) or (not baseline.present) then
    begin
        result := nc_empty_decision(nc_sync_action_none);
        exit;
    end;

    case local.kind of
        nc_local_entry_missing:
        begin
            result := nc_empty_decision(nc_sync_action_forget_state);
            result.clear_pending := true;
        end;

        nc_local_entry_other:
        begin
            result := nc_conflict_decision(
                nc_conflict_local_blocked_remote_delete);
        end;

        nc_local_entry_file:
        begin
            if not local.hash_known then
            begin
                result := nc_empty_decision(nc_sync_action_need_local_hash);
                exit;
            end;

            if local.content_hash = baseline.content_hash then
            begin
                result := nc_empty_decision(nc_sync_action_delete_local);
                result.clear_pending := true;
            end
            else
            begin
                result := nc_conflict_decision(
                    nc_conflict_remote_deleted_local_modified);
            end;
        end;
    end;
end;

function nc_decide_when_remote_unknown(const baseline : Tnc_baseline_file_state;
    const local : Tnc_local_file_state) : Tnc_sync_decision;
begin
    case local.kind of
        nc_local_entry_file:
        begin
            if baseline.present and (local.size = baseline.size) and
                (local.modified = baseline.modified) then
            begin
                result := nc_empty_decision(nc_sync_action_none);
                exit;
            end;

            result := nc_empty_decision(nc_sync_action_upload);

            if baseline.present then
            begin
                result.expected_remote_hash := baseline.content_hash;
            end
            else
            begin
                result.expected_remote_hash := '!absent';
            end;
        end;

        nc_local_entry_missing:
        begin
            if baseline.present then
            begin
                result := nc_empty_decision(nc_sync_action_need_remote_state);
            end
            else
            begin
                result := nc_empty_decision(nc_sync_action_none);
            end;
        end;

        nc_local_entry_other:
        begin
            result := nc_empty_decision(nc_sync_action_none);
        end;
    end;
end;

function nc_decide_file_sync(const baseline : Tnc_baseline_file_state;
    const local : Tnc_local_file_state;
    const remote : Tnc_remote_file_state;
    const options : Tnc_sync_decision_options) : Tnc_sync_decision;
begin
    if options.is_filtered then
    begin
        result := nc_empty_decision(nc_sync_action_none);
        exit;
    end;

    case remote.kind of
        nc_remote_entry_file:
        begin
            result := nc_decide_when_remote_file(baseline, local, remote,
                options);
        end;

        nc_remote_entry_missing:
        begin
            result := nc_decide_when_remote_missing(baseline, local, remote);
        end;

        nc_remote_entry_unknown:
        begin
            result := nc_decide_when_remote_unknown(baseline, local);
        end;
    end;
end;

function nc_sync_conflict_message(reason : Tnc_sync_conflict_reason;
    from_change_event : Boolean = false) : string;
begin
    case reason of
        nc_conflict_both_added_different:
        begin
            result := 'A different local and remote file already exist.';
        end;

        nc_conflict_both_changed_different:
        begin
            result := 'The local and remote file changed independently.';
        end;

        nc_conflict_local_blocked_remote_file:
        begin
            result :=
                'A local directory or unsupported entry blocks the remote file.';
        end;

        nc_conflict_local_blocked_remote_delete:
        begin
            if from_change_event then
            begin
                result :=
                    'A local directory blocks the remote file deletion.';
            end
            else
            begin
                result :=
                    'A local directory or unsupported entry replaced the remotely deleted file.';
            end;
        end;

        nc_conflict_remote_deleted_local_modified:
        begin
            result :=
                'The remote file was deleted, but the local file has unsynchronized changes.';
        end;
    else
        result := '';
    end;
end;

end.
