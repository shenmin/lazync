unit nc_error_codes;

{$mode objfpc}{$H+}

interface

const
    nc_error_ok = 'ok';
    nc_error_not_found = 'not_found';
    nc_error_bad_request = 'bad_request';
    nc_error_unauthorized = 'unauthorized';
    nc_error_forbidden = 'forbidden';
    nc_error_conflict = 'conflict';
    nc_error_internal = 'internal_error';
    nc_error_method_not_allowed = 'method_not_allowed';
    nc_error_payload_too_large = 'payload_too_large';
    nc_error_header_too_large = 'header_too_large';
    nc_error_request_timeout = 'request_timeout';
    nc_error_service_unavailable = 'service_unavailable';
    nc_error_rate_limited = 'rate_limited';
    nc_error_hash_mismatch = 'hash_mismatch';
    nc_error_version_not_found = 'version_not_found';
    nc_error_storage_failure = 'storage_failure';
    nc_error_link_not_allowed = 'link_not_allowed';
    nc_error_listing_limit = 'listing_limit_exceeded';
    nc_error_config_invalid = 'config_invalid';
    nc_error_path_empty = 'path_empty';
    nc_error_path_absolute = 'path_absolute';
    nc_error_path_parent_ref = 'path_parent_ref';
    nc_error_path_too_long = 'path_too_long';
    nc_error_path_too_deep = 'path_too_deep';
    nc_error_path_segment_too_long = 'path_segment_too_long';
    nc_error_path_invalid_char = 'path_invalid_char';
    nc_error_path_reserved_name = 'path_reserved_name';
    nc_error_path_physical_too_long = 'path_physical_too_long';

implementation

end.
