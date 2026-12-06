# Lazync Capacity And Transfer Limits

This record was verified against official vendor documentation on 2026-08-03.
Vendor limits can change; recheck the linked pages before a stable release.

## Published Product References

| Product | Published value used for comparison | Official source |
| --- | --- | --- |
| Synology Drive | At most 500,000 files synchronized by each client | [Synology Drive technical specifications](https://www.synology.com/en-global/dsm/7.4/software_spec/synology_drive) |
| Dropbox desktop | A single desktop-app file may be up to 2 TB | [Dropbox upload limits](https://help.dropbox.com/create-upload/add-files) |
| Dropbox desktop | Performance can decline above roughly 300,000 files in the Dropbox folder; this is a soft limit | [Dropbox file-count guidance](https://help.dropbox.com/storage-space/file-storage-limit?fallback=true) |
| OneDrive/SharePoint | Microsoft recommends synchronizing no more than 300,000 items for optimum performance; the normal individual-file limit is 250 GB | [OneDrive restrictions and limitations](https://support.microsoft.com/en-us/onedrive/restrictions-and-limitations-in-onedrive-and-sharepoint) |

Synology's 500,000 value is the closest public hard client-count reference for
the target self-hosted NAS use case. Dropbox's 2 TB desktop value is the largest
clearly published desktop transfer limit among the compared products. The two
independent 300,000-item recommendations are used as an earlier operational
warning rather than as a rejection threshold.

## Lazync Values

| Limit | Current value | Rationale |
| --- | ---: | --- |
| Desktop/resumable single file | 2,000,000,000,000 bytes | Matches the published Dropbox desktop limit; all offsets and sizes use `Int64` |
| Upload chunk request | 8 MiB | Bounded memory/request retry unit; this is a Lazync protocol choice, not a vendor file limit |
| Files per binding | 500,000 | Matches the published Synology Drive client maximum |
| Recommended files per binding | 300,000 | Matches Dropbox and OneDrive performance guidance |
| Directories per binding | 500,000 | Symmetric state-safety ceiling; directory-heavy trees still require workload testing |
| Explorer status badge table | 131,072 entries | Bounded shared-memory mapping; prioritizes error and active-transfer items before synced entries |
| Idle upload session retention | 7 days by default | Configurable via `upload_session_retention_days` (`1..365`); Web Trash is never auto-purged |
| Deletion tombstone retention | 30 days by default | Configurable via `tombstone_retention_days` (`1..3650`) for offline directory reconciliation; Web Trash is never auto-purged |
| Compatibility whole-file/Web request | 256 MiB by default | Separate buffered FCL-Web endpoint; configurable through `max_upload_bytes` |

These are application/protocol ceilings, not storage guarantees. Available
space, filesystem limits, quotas, reverse-proxy settings, path rules, bandwidth,
and version retention can impose lower practical limits. A server operator may
lower the configurable limits for the NAS hardware and network.
