# Google Apps Script endpoint (schema v2)

`Windows&OfficeLicenseManagement` is the web app that receives the licence
inventory from TM-WinCare client v1.3.0+ (`schemaVersion: 2`). It writes to
four tabs: `Devices`, `ScanHistory`, `Licenses`, `SyncEvents`. The legacy
`Danh_Sach_May` tab is read-only from this script's point of view and must not
be renamed, reordered, or written to.

## Deploy

1. Open the spreadsheet, then **Extensions > Apps Script**.
2. Paste `Windows&OfficeLicenseManagement` into `Code.gs` (replace the old
   version using the legacy `Danh_Sach_May` column layout).
3. **Project Settings > Script properties**, add `TM_PIN` with the shared
   operator PIN. The endpoint fails closed while `TM_PIN` is missing. Do not
   commit the PIN to the repository.
4. In the editor run `setupSchemaV2` once. It creates/repairs the four tabs with
   the canonical header rows and is safe to re-run (headers are rewritten in
   place, never appended).
5. **Deploy > New deployment > Web app**, execute as *Me*, access *Anyone* (the
   client posts from Windows PowerShell without a Google session), then copy
   the `/exec` URL into the client configuration.
6. Rotate any PIN that was ever embedded in a public script, log, or chat: the
   static PIN is a shared secret, not strong authentication.

Keep `Danh_Sach_May` as a read-only rollback copy. `setupFormAndTrigger` and
`getFormConfigForBat` remain for Google Form operators; form responses now land
in `ScanHistory` as `Device_ID = UNRESOLVED:FORM`, `Sync_Status = unresolved`,
and never touch `Devices`.

## Operator notes

- `Devices` is machine-owned: apart from `Notes`, values in columns to the right
  of `Schema_Version` that an operator adds by hand are overwritten by the next
  scan's row rewrite. Keep operator notes in `Notes`.
- A form submission that cannot get the script lock within 30 s is dropped (the
  Google Form keeps the response, so it is recoverable by re-entry).

## Response statuses

| status | meaning |
|---|---|
| `inserted` / `updated` | scan applied; device row and history row written |
| `conflict` | more than one `Devices` row has this `Device_ID`; scan recorded in `ScanHistory` (`Sync_Status = conflict`) and `SyncEvents` only |
| `invalid` | payload failed schema/field validation (`field` names the first problem) |
| `locked` | another sync held the script lock; retry |
| `error` | kill switch off, wrong/missing PIN, unsupported `schemaVersion`, missing sheet/header, or unexpected failure |

Old 1.2.0 clients send the legacy shape and are rejected with a message to
update to client v1.3.0.

## Acceptance matrix (spec §6.7)

Run these against the deployed web app before switching production clients.
`node app-scripts/selftest.js` covers the tab-level behaviour offline; the
matrix below must still be run on the real sheet.

| # | Test | Expected result | Check |
|---|---|---|---|
| 1 | First scan PC-A | 1 `Devices` row, 1 `ScanHistory` row | `Schema_Version = 2`, `SyncEvents.Decision = inserted` |
| 2 | Second scan PC-A | Still 1 `Devices` row, 2 `ScanHistory` rows | `First_Seen_At` unchanged, `Last_Seen_At` advanced, `Notes` preserved |
| 3 | First scan PC-B | 2 `Devices` rows, 3 `ScanHistory` rows | distinct `Device_ID` values |
| 4 | Second scan PC-B | Still 2 `Devices` rows, 4 `ScanHistory` rows | `Decision = updated` |
| 5 | PC-A hostname changes | Same `Device_ID`; same `Devices` row updated | `Computer_Name` changes, row count does not |
| 6 | Two PCs share hostname | Two `Device_ID` rows | hostname is never the lookup key |
| 7 | UUID and serial missing | Persistent local GUID, no `N/A` collision | each machine keeps its own `Device_ID` |
| 8 | Two Office products share suffix | Both license rows retained, match marked `Ambiguous` | `Licenses` has one row per Office record |
| 9 | Apps Script returns an error | Client reports failure, not success | `status` not `inserted`/`updated` in the client output |
| 10 | Two scans arrive concurrently | No duplicate device rows | `LockService` serialises them; one may return `locked` and be retried |

After any manual correction of duplicate `Device_ID` rows, re-send the scan so
the conflict is resolved and recorded in `SyncEvents`.

## Local checks

```powershell
Copy-Item "app-scripts\Windows&OfficeLicenseManagement" "$env:TEMP\tm-sheets.js"
node --check "$env:TEMP\tm-sheets.js"
node app-scripts/selftest.js
```

`selftest.js` is dependency-free: it stubs `SpreadsheetApp`, `ContentService`,
`PropertiesService`, `LockService`, `Utilities`, `Session`, and `Logger` with
in-memory fakes, loads the Apps Script file, and exits non-zero on failure.
