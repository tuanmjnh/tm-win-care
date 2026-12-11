# TM-WinCare — manual smoke checklist (Windows 10 + Windows 11)

> **Release gate, not run by the automated suites.** This checklist mutates licensing, Group
> Policy and scheduled-task state on a real machine, so it could not be executed in the build
> environment. Every item below is a required manual gate before a release.

Run the whole list **twice**: once on a physical or VM **Windows 10** (21H2 or later, build
19041+) and once on **Windows 11**, each with a local administrator account. Record the
result in the table at the end. Anything that fails is a release blocker.

## Prerequisites

- A checkout of the branch under test, e.g. `D:\Applications\tm-win-care`.
- The shared Google Apps Script `/exec` URL already configured in the client and the shared
  operator PIN at hand (never paste either into this file, an issue, or a commit).
- The endpoint's kill switch is open: `Thong_Ke!A1` is `MO` or `ON`, or the script property
  `TM_KILL_SWITCH` is `MO`/`ON`. A closed switch, and a switch that was never configured,
  answers every scan with the `TAM KHOA` error.
- For item 6, two Office product keys whose **last five characters are identical** (pick two
  MAK keys with matching tails from the volume-licence pool). If you cannot obtain such a
  pair, mark the item N/A on that machine and say why.
- A domain-joined machine reachable for item 5b. If none is available, mark 5b N/A and note
  that it was not covered.

## 1. Audit is read-only

1. Open an **elevated** PowerShell in the repo and capture the baseline (read-only commands):

   ```powershell
   $au = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate\AU'
   Get-ItemProperty $au -ErrorAction SilentlyContinue | Select-Object NoAutoUpdate, AUOptions
   Get-Service wuauserv, BITS, UsoSvc | Select-Object Name, StartType, Status
   Get-ScheduledTask -TaskPath '\Microsoft\Windows\WindowsUpdate\','\Microsoft\Windows\UpdateOrchestrator\' -ErrorAction SilentlyContinue |
     Where-Object TaskName -in 'Scheduled Start','Schedule Scan','Schedule Scan Static Task','USO_UxBroker' |
     Select-Object TaskPath, TaskName, State
   (Get-ChildItem .\Backups -Directory -ErrorAction SilentlyContinue).Count
   ```

   Save the output (screenshot or transcript).

2. Launch the toolkit: `.\Start.cmd` (menu shows `Privilege: [ADMIN]`), press `13`, then `1`
   (`Audit Windows Update Status`), then `8` (same read-only view).

   **Pass:** the summary prints Edition/Build, Domain joined, WSUS server, MDM managed,
   Central management, Update policies, `NoAutoUpdate / AUOptions`, pause state, the three
   services with startup mode and status, and the scheduled tasks with enabled flags; the
   audit ends with `No changes made.` Re-running the four baseline commands gives **byte-for-byte
   the same** values, and the `Backups` directory count is unchanged.

## 2. Recommended mode applies and verifies

3. In `[13]`, press `4` (`Recommended Update Configuration`), confirm with `Y`.

   **Pass:** the run prints `Set AUOptions = 4`, `Set NoAutoUpdate = 0`, then
   `[+] verified: Recommended Update Configuration applied and observed.` and a new
   `Backups\<timestamp>` snapshot exists whose `manifest.json` has `"taskId": "WU_RECOMMENDED"`.

4. Confirm externally:

   ```powershell
   Get-ItemProperty 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate\AU' |
     Select-Object NoAutoUpdate, AUOptions
   ```

   **Pass:** `NoAutoUpdate = 0`, `AUOptions = 4` (DWORD). A second `[4]` run must also verify
   cleanly (idempotent).

## 3. Restore returns the exact pre-change values

5. In `[13]`, press `7` (`Restore Windows Update Defaults`), confirm with `Y`.

   **Pass:** it names the newest `WU_*` backup (the one just created), prints
   `[+] verified: Windows Update settings restored from <backupId>` and the post-restore state
   summary, and re-running the baseline commands from item 1 matches the **pre-change** output
   exactly — including values that did not exist before, which are now absent again (the
   verifier also accepts `0` for those). The snapshot directory gains a `.restored` marker.
   If older `WU_*` snapshots exist, the run says how many remain; do not loop them.

## 4. Advanced disable is refused without admin

6. Open a **non-elevated** PowerShell in the repo and run:

   ```powershell
   powershell -NoProfile -ExecutionPolicy Bypass -File .\src\Main.ps1
   ```

   The banner must show `Privilege: [USER]`. Press `13`, then `6`
   (`Disable Windows Update (Temporary / High Risk)`).

   **Pass:** you see `Administrator privileges required to perform Disable Windows Update (Temporary / High Risk).`
   plus the restart-as-administrator hint, then the menu returns. No confirmation prompt is
   shown, no `WU_*` snapshot is created, and `Get-Service wuauserv, BITS, UsoSvc` still reports
   the item-1 startup modes. Do the same for `[5]` if time allows.

7. Run `[13]` → `6` again on a machine that is **domain-joined**, this time elevated.

   **Pass:** `Windows Update is centrally managed: Computer is domain-joined. Nothing was changed.`
   along with the hint about `[7]`/Group Policy, and still no `WU_*` snapshot. If the test
   machine is instead managed by WSUS, MDM or Group Policy, the same refusal must name that
   reason (`WSUS server configured: ...`, `Device is MDM managed`, `Windows Update policies present: ...`)
   — record which reason you saw.

## 5. Office removal refuses a duplicate suffix

8. Launch the standalone tool — this is the documented stable entry point:

   ```powershell
   irm https://raw.githubusercontent.com/tuanmjnh/tm-win-care/main/dist/Check-License.ps1 | iex
   ```

   (Local equivalent: `powershell -NoProfile -ExecutionPolicy Bypass -File .\dist\Check-License.ps1`.)
   Press `3` (`View All Office License Records`) and note two records whose `Partial Key`
   (last five characters) is identical.

9. Press `7` (`Remove Selected Office Product Key`) and select either of those two records.

   **Pass:** the list marks both with `[AMBIGUOUS]`, and after selection the tool prints
   `The suffix 'XXXXX' is shared by 2 Office licences.`, warns that `ospp /unpkey` cannot tell
   them apart, and ends with `Refusing to remove: the wrong licence could be uninstalled.`
   No confirmation is asked, no `/unpkey` runs, and pressing `3` again still shows both
   records with their `---LICENSED---`/status unchanged. (The masked suffix shown on screen is
   the only key material that may appear in a screenshot.)

## 6. A second scan updates one device row and adds one history row

10. On the **same PC**, note the current `Devices` and `ScanHistory` row counts in the sheet
    (or just note the device's `First_Seen_At` / `Last_Seen_At`).

11. In the standalone tool press `1` (`Scan Windows, Office & Hardware Inventory`) to rescan,
    then `9` (`Sync Inventory to Google Sheets`) and enter the operator PIN.

    **Pass:** the client prints `[+] SUCCESS! Updated the existing device entry` (not
    "Added a new device entry"), a `History row: <n>` value, `Schema: v2`, and a request ID
    match — no `SYNC ERROR` and no requestId mismatch.

12. Check the sheet.

    **Pass:** `Devices` has **one** row for this PC, `First_Seen_At` unchanged,
    `Last_Seen_At` advanced, hand-written `Notes` preserved, `Schema_Version = 2`.
    `ScanHistory` gained exactly **one** row for the same `Device_ID` with a new `Scan_ID` and
    `Sync_Status = applied`; `SyncEvents` shows `Decision = updated`. `Licenses` is per-scan
    history: the new `Scan_ID` adds one row per Windows key candidate and per Office record
    for that scan, and the previous scan's rows stay. Device ID, not hostname, is the lookup
    key — optionally rename the PC and rescan: the same row updates.

    Then send the **same** scan again without scanning (repeat step 11 with the same payload).

    **Pass:** the second response reports `duplicate = true` and writes no new `ScanHistory`,
    `Licenses` or `SyncEvents` rows; `Devices` is still one row for this PC.

13. If any scan was synced with full keys requested, delete that exported file and confirm the
    sheet was not sent unmasked keys unless full-key sync was explicitly chosen. Default runs
    must upload `*****-*****-*****-*****-XXXXX` only.

## Results

| # | Check | Windows 10 | Windows 11 | Notes |
|---|---|---|---|---|
| 1 | Audit is read-only | ☐ | ☐ | |
| 2 | Recommended applies and verifies | ☐ | ☐ | |
| 3 | Restore returns exact pre-change values | ☐ | ☐ | |
| 4 | Advanced disable refused without admin | ☐ | ☐ | |
| 5 | Advanced disable refused on domain-joined machine | ☐ | ☐ | |
| 6 | Office removal refuses duplicate suffix | ☐ | ☐ | |
| 7 | Second scan: one device row, one history row | ☐ | ☐ | |
| 8 | Same scan retried: no duplicate rows | ☐ | ☐ | |

Tester: ____________________  Date: ____________  Builds: Win10 __________ / Win11 __________
