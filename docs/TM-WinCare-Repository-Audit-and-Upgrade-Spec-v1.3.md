# TM-WinCare — Repository Audit & Upgrade Specification

**Version:** 1.3  
**Date:** 2026-12-10  
**Repository:** https://github.com/tuanmjnh/tm-win-care  
**Reference:** https://github.com/ChrisTitusTech/winutil  
**Scope:** TM-WinCare Toolkit, Windows Update management, Windows & Office License & IT Inventory, Google Sheets synchronization.

> This is an audit and implementation specification, not a claim that repository code has already been changed. The Google Apps Script backend and live spreadsheet are not included in the GitHub repository; the exact row-write bug cannot be proven without them.

## 1. Executive summary

| Area | Current state found in `main` | Assessment |
|---|---|---|
| Windows Update disable | No dedicated persistent disable/restore mode found in the AIO toolkit. | **Not implemented** |
| Update cache cleanup | AIO temporarily stops `wuauserv`, deletes `SoftwareDistribution\\Download`, then attempts to start the service. | Implemented; this is **not** disabling Windows Update. |
| Standalone license tool | `dist/Check-License.ps1` and `.cmd` exist; README documents the `irm` command. | Keep this entry point stable. |
| Windows key removal | `/upk` + `/cpky` function exists. | Not exposed in the standalone inventory menu. |
| Office key removal | `/unpkey:<last5>` function exists. | Standalone menu does not expose it; suffix collisions are not handled. |
| Office full-key discovery | Decodes available Office Registration `DigitalProductId` values and matches by suffix. | Best-effort only; cannot recover every Office/M365 key. |
| Duplicate Office suffix | Uses `Select-Object -First 1` to choose a matching full key. | **Incorrect when multiple candidates share the same suffix.** |
| Google Sheets | Client posts JSON to an external Apps Script endpoint and accepts `inserted` / `updated`. | Client exists; server-side matching logic is not in this repository. |

**Recommended direction:** keep two clearly separated tools inside the same repository:

1. **TM-WinCare Toolkit** — optimization, repair, maintenance, network, printer and Windows Update management.
2. **Windows & Office License & IT Inventory Tool** — independent scanner, activation/removal menu, local export and Google Sheets integration.

Keep this exact standalone command working after refactors and releases:

```powershell
irm https://raw.githubusercontent.com/tuanmjnh/tm-win-care/main/dist/Check-License.ps1 | iex
```

## 2. Repository snapshot and source-of-truth

Relevant files reviewed:

- `README.md`
- `docs/TM-WinCare-Architecture-v1.2.md`
- `dist/TM-WinCare-AIO.ps1` / `.cmd`
- `dist/Check-License.ps1` / `.cmd`
- `Windows & Office License Management (IT Inventory)/Check_License_Pro.cmd`
- `src/` and `scripts/build.ps1`

The standalone PowerShell file, CMD wrapper and older combined CMD artifact must not become independent sources of truth. Establish one canonical implementation (existing `src` module or a dedicated standalone source), then generate the `dist` artifacts from it. Add a build check that fails when generated release files are stale.

Suggested logical modules:

```text
src/Modules/WindowsUpdate/
src/Modules/Licensing/
src/Modules/Inventory/
src/Modules/GoogleSheets/
src/Modules/Export/
```

Preserve the current build architecture if it already has a canonical source; the requirement is to avoid fixing one copy while publishing another.

## 3. Windows Update management

### 3.1 Current TM-WinCare behavior

The inspected AIO script has an entry to open `ms-settings:windowsupdate`, plus a Windows Update download-cache cleanup operation. The cleanup pauses `wuauserv`, removes files under `%WINDIR%\\SoftwareDistribution\\Download`, then attempts to restart the service. The AIO report explicitly says Windows Update remains intact and functional.

There is no dedicated persistent disable/restore feature equivalent to WinUtil's update modes.

### 3.2 WinUtil comparison

The current WinUtil implementation provides **Recommended**, **Windows Default**, and **Disable Updates** modes. Its disable routine writes `NoAutoUpdate=1` and `AUOptions=1`, changes Delivery Optimization configuration, stops/disables `BITS`, `wuauserv` and `UsoSvc`, disables selected update scheduled tasks, clears SoftwareDistribution, and warns that security updates will not arrive while disabled. Its default/restore routine removes WinUtil-managed policies, restores selected services and re-enables update tasks.

Reference source files:

- [WinUtil Disable Updates](https://github.com/ChrisTitusTech/winutil/blob/main/functions/public/Invoke-WPFUpdatesdisable.ps1)
- [WinUtil Windows Default](https://github.com/ChrisTitusTech/winutil/blob/main/functions/public/Invoke-WPFUpdatesdefault.ps1)
- [WinUtil Recommended](https://github.com/ChrisTitusTech/winutil/blob/main/functions/public/Invoke-WPFUpdatessecurity.ps1)
- [WinUtil update guide](https://github.com/ChrisTitusTech/winutil/blob/main/docs/src/content/docs/guides/updates.mdx)

### 3.3 Proposed TM-WinCare menu

```text
[1] Audit Windows Update Status
[2] Open Windows Update Settings
[3] Pause Updates / Manage Pause Period
[4] Recommended Update Configuration
[5] Disable Automatic Updates (Advanced)
[6] Disable Windows Update (Temporary / High Risk)
[7] Restore Windows Update Defaults
[8] View Policies, Services & Scheduled Tasks
[0] Back
```

| Mode | Behavior | Risk |
|---|---|---|
| Audit | Read policies, services, tasks, pause state, WSUS/MDM indicators. No changes. | Read-only |
| Open Settings | Open supported Windows Settings page. | Low |
| Pause | Prefer supported Windows controls; show current pause state and expiry. | Low–Medium |
| Recommended | Apply only documented, edition-supported policy values; preserve security updates. | Medium |
| Disable Automatic Updates | Reversible policy mode; explain that manual update checks will be needed. | High |
| Disable Windows Update | Optional WinUtil-like advanced mode after explicit high-risk confirmation. | Very high |
| Restore Defaults | Restore only TM-WinCare-managed changes from the snapshot. | High |

### 3.4 Safety requirements

- Detect Windows edition/build and domain, Group Policy, MDM and WSUS management before changes. Do not silently override centrally managed policies.
- Snapshot registry path/value/existence/type/original value, service startup/running state, scheduled-task enabled state, timestamp, OS build and action ID.
- Restore only the exact values and tasks changed by TM-WinCare. Do not indiscriminately enable every update task or overwrite existing enterprise policies.
- Verify every change; a successful command exit alone is insufficient.
- Keep SoftwareDistribution cleanup separate from persistent update disabling. Do not delete update components as part of the disable workflow.
- Never disable Defender, Firewall, SmartScreen or Tamper Protection as part of update management.
- Show a persistent warning that disabled updates stop normal security and quality patch delivery.
- **Never include update disabling in Safe Quick Optimize, Balanced, Low RAM or any default profile.**

## 4. Windows & Office License & IT Inventory

### 4.1 Windows key discovery

Current code reads `DigitalProductId`, `BackupProductKeyDefault`, firmware `OA3xOriginalProductKey`, and `SoftwareLicensingProduct` records/partial keys. It combines candidates into one summary and labels the decoded registry value as `Active`. That label is not proven: registry, backup and firmware keys are distinct sources and do not automatically identify the currently installed licensed key.

Change the output to separate candidate records with:

- `KeySource` (`InstalledRegistry`, `BackupProductKeyDefault`, `FirmwareOA3`, `SoftwareLicensingProductPartial`, etc.)
- `ProductName`, `Description`, `LicenseStatus`, `PartialProductKey`
- `FullKeyAvailable`, `FullKey`, `IsCurrentInstalledKey`, `MatchConfidence`, `DetectionNotes`

Only label a candidate as the current installed key when its suffix matches the corresponding licensing product unambiguously. A firmware OEM key is not removed by uninstalling the currently installed Windows key.

### 4.2 Office key discovery and full export

Current code queries Office `SoftwareLicensingProduct` (fallback `OfficeSoftwareProtectionProduct`), scans Office Registration registry paths for `DigitalProductId`, then matches each Office license to a decoded candidate by last-five suffix. It uses `Select-Object -First 1` on the suffix match. This can associate the wrong full key when two candidates share the same suffix.

**Can Office export all full 25-character keys? Not reliably.** The tool should export every license record it can enumerate, and any full key that is genuinely recoverable from a supported local registry source. But modern Click-to-Run and Microsoft 365 subscription licensing often expose license metadata and partial key rather than a recoverable full retail key. Do not promise full-key recovery for every Office installation.

Use `ospp.vbs /dstatusall` when available, with `/dstatus` fallback, and parse each license block into its own object. Suggested fields:

- `OfficeProductName`, `OfficeProductId`, `OfficeSkuId`
- `OfficeLicenseName`, `OfficeLicenseDescription`, `OfficeLicenseStatus`, `OfficeErrorCode`
- `OfficePartialProductKey`, `FullKeyCandidate`, `FullKeySource`
- `FullKeyMatchStatus`: `Exact`, `Ambiguous`, `NoCandidate`, `Unavailable`
- `OfficeInstallType`, `OfficeVersion`, `OsppPath`

If multiple full-key candidates share a suffix, mark the match `Ambiguous`, list candidates separately and never choose the first one automatically. Export all installed license records, not one pipe-separated summary string.

### 4.3 Product-key privacy

Full product keys are sensitive licensing credentials. Recommended defaults:

- Mask full keys in the general inventory display.
- Export suffix and license metadata by default; full-key export requires explicit opt-in.
- Warn before any cloud sync of full keys.
- Never write full keys or PINs to logs, error messages, shell history or diagnostic bundles.
- Do not send full keys to Google Forms by default.
- Restrict spreadsheet access to intended technicians.

If a technician explicitly needs local full-key export, make it a separate protected export option. Do not make cloud sync of full keys the default.

## 5. Product-key removal and trial/default keys

### 5.1 Windows

The code contains `Invoke-UninstallWindowsKey`, which runs:

```cmd
slmgr.vbs /upk
slmgr.vbs /cpky
```

This is the general mechanism to uninstall the currently installed Windows product key and clear the key from the registry. Microsoft documents `/upk` as uninstalling the current edition's product key; after restart Windows is unlicensed unless a new key is installed. `/cpky` removes the key from the registry.

It does **not** erase an OEM key stored in firmware, remove a digital entitlement from Microsoft's activation systems/account, or guarantee that Windows will not reactivate automatically from a digital license.

Keep the existing high-risk confirmation, and add a pre-removal display of edition/status/partial key, source distinctions, post-command verification and a restart notice. Do not claim that firmware or digital licensing has been erased.

### 5.2 Office

The code contains `Invoke-UninstallOfficeKey`, which reads `ospp.vbs /dstatus` and executes:

```cmd
cscript ospp.vbs /unpkey:XXXXX
```

This is Microsoft's documented removal mechanism for an installed Office key identified by its last five characters. The current function, however, asks only for a suffix and does not detect duplicate suffixes before proceeding.

There is also a menu gap: `dist/Check-License.ps1` defines both uninstall functions and `Show-TMActivationMenu`, but its entry point invokes `Invoke-LicenseInventoryCheck` directly. The standalone inventory menu exposes scan, export, Sheets, Form and activation options, but does not expose uninstall. The AIO activation submenu does expose the uninstall actions. Thus the standalone `irm` launch does not currently expose the removal functions.

### 5.3 Required standalone menu

```text
[1] Scan Windows, Office & Hardware Inventory
[2] View Detailed Windows License Records
[3] View All Office License Records
[4] Activate / Change Windows Product Key
[5] Activate / Change Office Product Key
[6] Remove Installed Windows Product Key
[7] Remove Selected Office Product Key
[8] Export Inventory (CSV / JSON / TXT)
[9] Sync Inventory to Google Sheets
[10] Open Google Sheets
[0] Exit
```

For Office removal:

- Parse `/dstatusall` into individual license records.
- Display index, product name, SKU ID, status and last-five suffix.
- Detect repeated suffixes before enabling removal.
- Explain that `/unpkey` targets a suffix, not a unique full-key ID.
- Require selection and confirmation of the exact suffix.
- Run `/unpkey:<suffix>`, parse output and require the documented success message.
- Re-run `/dstatusall` and verify the selected record is no longer present.
- Never claim that a specific full key was removed if Windows identifies it only by a shared suffix.

## 6. Google Sheets synchronization

### 6.1 What the repository proves

The PowerShell client posts JSON to a Google Apps Script Web App URL. The payload includes computer name, UUID, motherboard details, Windows/Office status and key summary. It also includes `Cap_Nhat_Trung = $true`. The client expects `inserted`, `updated` or `error` and prints a row-updated message when the server returns `updated`.

The repository does **not** contain the Apps Script `doPost(e)` source. The live Sheet headers and rows are not part of the repository either. Therefore the precise cause of “only two rows, then later sync overwrites an existing row” cannot be confirmed from this client code alone.

### 6.2 Two behaviors that must be separated

- **Device upsert:** repeated scans of the same physical PC update its current inventory row. This is usually correct for a `Devices` sheet.
- **Scan history append:** every scan creates a new historical row. This is correct for an audit/history sheet.

Because the payload explicitly sets `Cap_Nhat_Trung = $true`, the server may intentionally update a matching device. If different PCs are being overwritten, inspect the server's match key and write range. Possible causes to test (not confirmed): hostname-only matching, blank/`N/A` UUIDs treated as equal, wrong header/column index, a fixed row range, wrong tab, faulty `getLastRow()` use, or concurrent requests racing during upsert.

### 6.3 Recommended Sheet layout

Do not keep all data in one wide row. Create versioned tabs:

**`Devices` — one current row per physical PC**

```text
Device_ID, First_Seen_At, Last_Seen_At, Computer_Name, Domain,
Manufacturer, Computer_Model, System_UUID, Baseboard_Manufacturer,
Baseboard_Model, Baseboard_Serial, Windows_Product_Name, Windows_Version,
Windows_Build, Windows_Architecture, Windows_License_Status,
Windows_License_Channel, Windows_Partial_Key, Office_Installed,
Office_Product_Summary, Office_License_Summary, Inventory_Source,
Last_Scan_ID, Notes, Schema_Version
```

**`ScanHistory` — append one row for every scan; never overwrite**

```text
Scan_ID, Device_ID, Scanned_At, Computer_Name, Windows_License_Status,
Windows_Partial_Key, Office_License_Count, Office_License_Summary,
Hardware_Summary, Sync_Status, Client_Version, Schema_Version
```

**`Licenses` — one row per detected Windows/Office licensing product**

```text
License_Record_ID, Scan_ID, Device_ID, Platform, Product_Name, Product_ID,
SKU_ID, License_Name, License_Description, License_Status, Error_Code,
Partial_Product_Key, Full_Key_Available, Full_Key_Source,
Full_Key_Match_Status, Key_Export_Consent, Detected_At
```

**Optional `SyncEvents`** for request IDs, server response, errors and duplicate decisions. Never store full keys or PINs there.

### 6.4 Device identity

Do not use `Computer_Name` as the only unique key. Recommended strategy:

1. Use a valid non-empty system UUID, excluding all-zero/placeholder values.
2. Cross-check with baseboard serial, manufacturer and model.
3. If UUID is invalid, use a normalized fingerprint from available stable hardware identifiers.
4. If all hardware identifiers are unavailable, create one persistent local GUID in a TM-WinCare-owned location such as `%ProgramData%\\TM-WinCare\\device-id.json`. Do not generate a new ID every run.
5. Never use `N/A`, empty values or hostname alone as a global identity.

Suggested ID formats:

```text
UUID:<normalized-system-uuid>
HW:<sha256(normalized-baseboard-serial|manufacturer|model)>
LOCAL:<persistent-guid>
```

Use an opaque stable ID in the Sheet where possible; avoid uploading unnecessary raw hardware fingerprints.

### 6.5 Apps Script request/response contract

Version the client payload. Example:

```json
{
  "schemaVersion": 2,
  "requestId": "unique-request-id",
  "device": { "deviceId": "stable-device-id", "computerName": "PC-NAME" },
  "scan": { "scanId": "unique-scan-id", "scannedAt": "ISO-8601" },
  "inventory": { "windows": {}, "officeLicenses": [] },
  "options": {
    "updateDeviceRow": true,
    "appendScanHistory": true,
    "includeFullKeys": false
  }
}
```

Apps Script should:

1. Validate schema and request fields.
2. Acquire `LockService` before upsert to avoid concurrent row races.
3. Find `Devices` by exact `Device_ID`, not hostname or a blank field.
4. Update that exact row if found; otherwise append a new device row.
5. Append a `ScanHistory` row for every scan.
6. Append each detected license as a separate `Licenses` row.
7. Build column positions from header names, not hard-coded column numbers.
8. Return `requestId`, `deviceId`, `deviceAction`, `deviceRow`, `historyRow`, `licenseRowsWritten` and `schemaVersion`.
9. Return a clear error if a required tab/header is missing; never silently write into another range.
10. Validate all tabs/payload before writing so malformed data cannot partially update the workbook.

Google Apps Script `appendRow()` appends to the bottom of the current data region. For device upserts, use exact-match lookup and write to the matched row; do not mix append-only history with device-row updates.

### 6.6 Safe migration of the existing Sheet

Do **not** delete or rename current headers first.

1. Make a copy of the current spreadsheet and export the old sheet to XLSX/CSV.
2. Create `Devices_v2`, `ScanHistory`, `Licenses` and `SyncEvents` tabs.
3. Map current Vietnamese headers to the new stable schema.
4. Preserve old rows/notes; flag uncertain identities for manual review.
5. Dry-run migration and report duplicate device IDs.
6. Switch the new client to schema version 2.
7. Test with at least three different PCs and repeat scans of each.
8. Only after validation, make the new tabs primary; keep the old tab read-only for rollback.

### 6.7 Required sync acceptance tests

| Test | Expected result |
|---|---|
| First scan PC-A | 1 Devices row, 1 ScanHistory row |
| Second scan PC-A | Still 1 Devices row, 2 ScanHistory rows |
| First scan PC-B | 2 Devices rows, 3 ScanHistory rows |
| Second scan PC-B | Still 2 Devices rows, 4 ScanHistory rows |
| PC-A hostname changes | Same Device_ID; update same Devices row |
| Two PCs share hostname | Two Device_ID rows |
| UUID and serial missing | Persistent local GUID; no collision on `N/A` |
| Two Office products share suffix | Both license rows retained; match marked Ambiguous |
| Apps Script returns error | Client reports failure, not success |
| Two scans arrive concurrently | No duplicate device rows due to race |

## 7. Additional issues and priorities

### P0 — correctness

- Remove Office `Select-Object -First 1` suffix matching when multiple candidates exist.
- Parse `/dstatusall` into separate Office license records.
- Expose Windows/Office uninstall in the standalone menu.
- Verify `slmgr` and `ospp.vbs` output before reporting success.
- Distinguish installed, backup and firmware Windows keys.
- Do not label a registry-decoded key `Active` without matching the active license record.

### P1 — synchronization and security

- Obtain and version the external Apps Script source.
- Use `Device_ID`; separate device upsert from append-only scan history.
- Use header-name mapping, `LockService`, request IDs and structured responses.
- Add schema versioning and a dry-run migration.
- Avoid sending full keys to Sheets by default.
- Do not treat a static PIN embedded in a public client script as strong authentication. Validate server-side, add rate limiting/lockout and rotate any exposed secret.
- Validate user-controlled text against spreadsheet formula injection (`=`, `+`, `-`, `@`).
- Restrict Sheet sharing; do not put reusable secrets in the public repository.

### P2 — maintainability

- One canonical source for PS1, CMD and AIO release artifacts.
- Pester tests for key parsing, suffix collisions, identity generation, payload schema and server response handling.
- Mock Apps Script endpoint for sync tests.
- Use dummy keys only in CI; never place real product keys in test fixtures or logs.

## 8. Implementation roadmap

### Phase 0 — Baseline

- Map all license sources and build outputs.
- Identify the canonical source for standalone PS1/CMD and AIO artifacts.
- Obtain Apps Script `Code.gs` and current Sheet headers before changing server-side sync.
- Add dummy inventory fixtures.

**Acceptance:** source map exists; standalone `irm` command still launches.

### Phase 1 — Windows Update Manager

- Implement read-only audit.
- Add policy/service/task snapshot and rollback manifest.
- Add Settings launcher and supported pause controls.
- Add Recommended mode.
- Add advanced disable only after restore exists.
- Verify exact post-restore state on Windows 10 and Windows 11.

**Acceptance:** Safe Quick Optimize never disables updates; managed/WSUS/MDM policy is not silently overwritten.

### Phase 2 — License inventory model

- Create structured Windows and Office license records.
- Parse `/dstatusall` with `/dstatus` fallback.
- Add key provenance and match confidence.
- Mark duplicate suffixes ambiguous.

**Acceptance:** two Office products with the same suffix are both exported and neither receives a false full-key association.

### Phase 3 — Removal and activation

- Expose removal in standalone menu.
- Add pre-removal preview, confirmation and post-removal verification.
- Explain OEM firmware key and digital entitlement separately from installed-key removal.

**Acceptance:** standalone and AIO expose the same license-management capabilities; no false success messages.

### Phase 4 — Google Sheets schema v2

- Build `Devices`, `ScanHistory`, `Licenses` and `SyncEvents` tabs.
- Use exact `Device_ID` upsert and append-only history.
- Add `LockService`, request IDs/idempotency and header-name mapping.
- Add response validation and a dry-run migration.

**Acceptance:** the test matrix in section 6.7 passes.

### Phase 5 — Release

- Regenerate PS1/CMD/AIO artifacts.
- Verify the stable standalone `irm` URL.
- Run Pester and Windows 10/11 smoke tests.
- Publish Sheet schema migration notes.

## 9. Decisions recommended

1. Keep the independent license tool and its exact `irm .../dist/Check-License.ps1 | iex` entry point.
2. Add Windows Update Manager as a separate Toolkit module; it is not currently implemented as persistent disable/restore.
3. Do not copy WinUtil's disable routine wholesale. Reuse its mode concept, but implement exact state snapshots and rollback; make disabling high-risk and opt-in.
4. Fix Office suffix matching before trusting full-key exports.
5. Support export of all Office license records, but do not promise full-key recovery for every Office/Microsoft 365 installation.
6. Expose key removal in the standalone utility; the functions exist but the standalone menu does not currently expose them.
7. Redesign Sheets around `Devices` + `ScanHistory` + `Licenses`.
8. Do not change current Sheet headers until the Apps Script source and header map have been inspected; migrate to versioned tabs first.

## 10. Inputs needed to prove the Google Sheets root cause

Please provide these when ready:

- Apps Script source (`Code.gs`, including `doPost(e)` and helpers). Remove the PIN/secret before sharing.
- Current Google Sheet first-row headers.
- A small sample of rows with sensitive key values masked.
- Exact server responses for a new PC insert and for a later PC that unexpectedly overwrites an existing row.

With these items, the matching condition and write range can be traced precisely instead of guessed.

---

## Source references

- TM-WinCare repository: https://github.com/tuanmjnh/tm-win-care
- TM-WinCare standalone script: https://github.com/tuanmjnh/tm-win-care/blob/main/dist/Check-License.ps1
- TM-WinCare AIO script: https://github.com/tuanmjnh/tm-win-care/blob/main/dist/TM-WinCare-AIO.ps1
- WinUtil update disable: https://github.com/ChrisTitusTech/winutil/blob/main/functions/public/Invoke-WPFUpdatesdisable.ps1
- WinUtil update restore: https://github.com/ChrisTitusTech/winutil/blob/main/functions/public/Invoke-WPFUpdatesdefault.ps1
- Microsoft `slmgr.vbs` options: https://learn.microsoft.com/en-us/windows-server/get-started/activation-slmgr-vbs-options
- Microsoft Office `ospp.vbs` options: https://learn.microsoft.com/en-us/office/volume-license-activation/tools-to-manage-volume-activation-of-office
- Microsoft Office key removal instructions: https://support.microsoft.com/en-us/microsoft-365-activation-licensing/office-install/change-your-office-product-key
- Google Apps Script Spreadsheet API (`appendRow`): https://developers.google.com/apps-script/reference/spreadsheet/sheet
