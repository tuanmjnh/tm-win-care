# TM-WinCare — Branch Merge Review

**Review date:** 2026-12-11  
**Repository:** `tuanmjnh/tm-win-care`  
**Base:** `main` — `78d8f0504cbed96aad796006d41f46edac3dd35b`  
**Candidate:** `feat/v1.4-audit-upgrade` — `b5a819870a3d1715d05a1cb677763a228c93b3c1`  
**Status (2026-12-11, end of day):** merged into `main` as `2d60beb` and pushed to `origin/main`. The release version is now `1.4.0` (`c02bcb2`). The manual Windows 10/11 run is still open — see the outcome at the end of this file.

## 1. Decision

**Do not merge this branch into `main` yet** (this was the state at review time; the branch was merged later the same day — see the outcome at the end). The branch is structurally complete and contains meaningful coverage, but the current source has at least one reproducible Windows Update logic conflict, the Google Sheets sync path needs retry/partial-write hardening, and the manual acceptance checklist contradicts the actual Apps Script behaviour. There is also no passing CI run for this branch and the Apps Script self-test is not wired into the release workflow.

This is a source review, not proof that the application has been run successfully on real Windows 10/11 machines or against the deployed Google Apps Script endpoint.

### Fix status (2026-12-11, same branch)

All five blockers have code fixes on `feat/v1.4-audit-upgrade`; the manual Windows 10/11
run is still open.

| Item | Change | Evidence |
|---|---|---|
| B1 | TM-WinCare records the policy values it writes under `HKLM:\SOFTWARE\TM-WinCare\WindowsUpdate` and treats a policy as its own only while the value still matches that snapshot. A changed or foreign policy still blocks. The snapshot is cleared by `[7]`. | 3 new cases in `tests/Unit/UpdateManagerTests.ps1` (13/13 pass) |
| B2 | `doPost()` checks `scanId` in `ScanHistory` before writing, returns the recorded result with `duplicate = true` on a retry, repairs only missing `Licenses` rows, rejects a reused `scanId` for another device, and rolls back every row it wrote (plus the previous `Devices` row) on failure. | 8 new cases in `app-scripts/selftest.js` (38/38 pass) |
| B3 | `Licenses` is defined as per-scan history in `app-scripts/README.md`; the manual checklist now expects `Sync_Status = applied` and extra licence rows only for a new `Scan_ID`. | README and `docs/manual-smoke-checklist.md` |
| B4 | The kill switch reads `Thong_Ke!A1`, then the script property `TM_KILL_SWITCH`, and stays **closed** when neither is set. Both are documented in the deploy steps and the checklist. | Self-test kill-switch cases |
| B5 | `.github/workflows/ci.yml` runs on `pull_request` and pushes to `main` / `feat/**`: Node syntax checks, the Apps Script self-tests, the four PowerShell suites, the build, the generated-artifact diff and the Windows PowerShell 5.1 parse check. `release.yml` stays tag-only. | Workflow file |

Local run at that time: `node app-scripts/selftest.js` 38/38, PowerShell 7 + 13 + 19 + 13
cases, `scripts/build.ps1` succeeded, artifacts BOM-free and parsing under Windows PowerShell
5.1. No Windows 10/11 machine and no live Apps Script deployment were used, so merge gate
step 6 (manual checklist) and the real endpoint checks are still required.

## 2. Repository and branch state

- Default branch: `main`.
- Available branches at review time: `main` and `feat/v1.4-audit-upgrade`; no separate `fix/*` branch was present.
- Candidate branch is **31 commits ahead, 0 behind** `main`.
- No open pull request was found.
- Candidate changes include the Windows Update Manager, licensing model and inventory changes, Google Apps Script schema v2, generated `dist` outputs, tests and documentation.
- GitHub Actions showed no workflow run for `feat/v1.4-audit-upgrade`.
- The latest available workflow runs were historical failures from November 18, before this candidate branch. They do not prove that the current branch fails, but they also provide no passing evidence for it.

## 3. What is in good shape

### Application structure and packaging

- `src/Main.ps1` imports the Windows Update module and exposes it in the main menu.
- `scripts/build.ps1` includes the Windows Update module and the updated licensing files in the generated AIO and standalone License packages.
- The release workflow checks generated `dist` files against the source build and checks BOM / Windows PowerShell 5.1 parser compatibility.
- The candidate updates the generated outputs alongside the source files, rather than only modifying the distribution files.

### Licensing and inventory improvements

- Device identity prefers a valid normalized UUID, then a hardware fingerprint, then a persistent local GUID; placeholders such as `N/A` and all-zero UUIDs are rejected.
- Office candidate matching treats duplicate last-five suffixes as ambiguous instead of silently choosing the first possible full key.
- Windows key candidates preserve source provenance instead of treating every registry/firmware value as the active installed key.
- The normal sync payload masks full product keys by default.
- The standalone License menu exposes Windows and Office key removal options.

### Google Sheets schema v2

- The Apps Script writes to `Devices`, `ScanHistory`, `Licenses`, and `SyncEvents`; it leaves the legacy `Danh_Sach_May` tab alone.
- Device upsert uses `Device_ID`, not computer name.
- Duplicate device IDs cause a conflict instead of overwriting one of the duplicate rows.
- `LockService` is used for the POST and Form write paths.
- Legacy migration defaults to dry-run and contains rollback handling for migration write failures.
- The repository includes 30 offline Apps Script self-test cases.

## 4. Blockers to resolve before merge

### B1 — Windows Update Recommended mode is not idempotent

**Files:**
- `src/Modules/WindowsUpdate/WindowsUpdate.ps1`
- `tests/Unit/UpdateManagerTests.ps1`
- `docs/manual-smoke-checklist.md`

`Invoke-TMWindowsUpdatePlan` calls `Test-TMWindowsUpdateCentrallyManaged` before it builds/applies a plan. That detector reports the device as centrally managed whenever values are present under the Windows Update policy registry paths. The Recommended mode itself writes `AUOptions` and `NoAutoUpdate`, so after one successful application, a second invocation sees those values and is refused as centrally managed.

This conflicts with the manual checklist, which explicitly requires running Recommended a second time and expects it to pass idempotently.

**Required fix:** distinguish policies owned by TM-WinCare from externally-managed Group Policy / WSUS / MDM policy. Use a TM-WinCare-owned snapshot/marker and verify that the current policy values still match the tool's recorded values before treating them as self-managed. Do not simply allow all policy keys, because that could overwrite an organisation's policy. Add a test that applies or simulates Recommended twice and confirms the second run remains allowed, while a foreign policy still blocks changes.

### B2 — Google Sheets POST is not retry-idempotent and can leave partial records

**File:** `app-scripts/Windows&OfficeLicenseManagement.js`

The POST handler writes in this order:

1. Upsert `Devices`.
2. Append `ScanHistory`.
3. Append `Licenses`.
4. Append `SyncEvents`.

The script validates required tabs/headers before writing and holds a script lock, which is good. However, the POST path does not detect a previously processed `scanId` or `requestId`, and does not roll back if a later write fails after an earlier write succeeded.

For example, the server can update `Devices` and append `ScanHistory`, then fail while writing `Licenses`. The client receives an error. A retry can append another history row and another set of license rows for the same scan. This is particularly possible when the server completes writes but the HTTP response is lost or times out.

**Required fix:** make the POST write path idempotent around the stable `scanId` (and/or `requestId`). Before appending, detect whether that scan was already recorded; on a retry, return or repair the existing scan rather than duplicating it. Make each `License_Record_ID` unique and enforce the uniqueness in the writer. Add failure-injection tests for failures after the `Devices` write, after `ScanHistory`, and during `Licenses`/`SyncEvents`, then verify that a retry does not duplicate rows or leave an inconsistent state.

### B3 — Google Sheets acceptance checklist disagrees with implementation

**Files:**
- `app-scripts/Windows&OfficeLicenseManagement.js`
- `docs/manual-smoke-checklist.md`
- `app-scripts/README.md`

Two direct mismatches exist:

- `appendScanHistory_` writes `Sync_Status = "applied"`, but the manual checklist expects `Sync_Status = ok`.
- `appendLicenses_` appends one new row per Windows/Office license record on every successful scan. The manual checklist says the `Licenses` row count for the device should remain unchanged after a rescan.

The implementation currently behaves like a per-scan license history because each `License_Record_ID` includes the `scanId`. That may be the intended design, but the checklist must then expect additional license rows for a new scan and no additional rows for a retry of the same scan. Alternatively, if `Licenses` is supposed to contain only the current license state, change the writer to upsert/replace the current license set per device and update its tests.

**Required fix:** decide and document whether `Licenses` is a current-state table or a per-scan history table, then make the writer, README, self-test and manual checklist agree. Use one canonical `Sync_Status` value throughout.

### B4 — Apps Script deployment has an undocumented kill-switch prerequisite

**File:** `app-scripts/Windows&OfficeLicenseManagement.js`, `doPost()`

Before parsing/authenticating the request, `doPost()` reads `Thong_Ke!A1`. The endpoint only accepts values `MO` or `ON`; a missing `Thong_Ke` sheet or any other value returns the temporary-lock error. The deployment guide describes setting `TM_PIN`, creating schema tabs and deploying the web app, but does not list this switch as a required configuration step.

**Required fix:** document the exact `Thong_Ke!A1` requirement and include it in the deployment/diagnostic checklist, or move the switch to a documented Script Property with a safe default. Verify it on a staging spreadsheet before pointing clients to the endpoint.

### B5 — CI does not validate pull requests or run the Apps Script self-test

**File:** `.github/workflows/release.yml`

Current triggers are only tag pushes (`v*`) and `workflow_dispatch`. There is no `pull_request` or ordinary branch-push trigger. The workflow runs the PowerShell Core, Module, License and Update Manager test scripts, builds the packages and checks Windows PowerShell 5.1 parsing. It does **not** run `node app-scripts/selftest.js` or `node --check` for the Apps Script source.

The repository has 30 Apps Script self-test cases, but their presence is not evidence that they passed. No workflow run exists for the candidate branch.

**Required fix:** add a PR/branch CI workflow (or extend the current workflow) that runs on `pull_request` and relevant branch pushes. Include Node syntax validation and `node app-scripts/selftest.js`, then run the existing PowerShell suites and build/artifact checks on `windows-latest`. Keep tag-triggered release creation separate from ordinary test execution.

## 5. Additional risks / limitations

- ~~`app-scripts/README.md` explicitly notes that the public `/exec` endpoint has no brute-force throttling or lockout.~~ Resolved after the merge: the endpoint now locks itself globally for ten minutes after five wrong PINs, and the README documents the lock state properties. Because the Web App is deployed for anonymous callers, keep the PIN strong and rotate it if exposed.
- The legacy `Danh_Sach_May` tab contains full Windows and Office product keys. Keep the spreadsheet restricted; do not share the workbook or backup XLSX broadly.
- Legacy rows without UUID use a migration-only `HW:` identity built from `serial|model`, whereas the current client fingerprint includes `serial|manufacturer|model`. The documentation correctly warns that these IDs will not auto-match. Review the migration dry-run conflicts before importing.
- The Apps Script self-test uses mocked in-memory Google services. It cannot prove the deployed Apps Script version, spreadsheet headers, permissions, script properties, kill-switch value or live network behaviour are correct.
- The manual checklist requires real Windows 10 and Windows 11 runs, including Group Policy/service/task mutation and Office duplicate-suffix removal. These are not covered by the offline tests.
- This review environment did not have Windows PowerShell / PowerShell 7 available, and GitHub showed no CI result for the candidate branch. Therefore the PowerShell test scripts and build were not executed as part of this review.

## 6. Test inventory found in the branch

| Suite | Checks found | Executed in this review? |
|---|---:|---|
| `tests/Unit/CoreTests.ps1` | 7 | No |
| `tests/Unit/ModuleTests.ps1` | 13 | No |
| `tests/Unit/LicenseTests.ps1` | 19 | No |
| `tests/Unit/UpdateManagerTests.ps1` | 13 | No |
| `app-scripts/selftest.js` | 38 | Yes (local, 2026-12-11) |

The repository contains **52 PowerShell assertions and 38 Apps Script self-tests** by inspection. These are test cases present in source, not passing test results.

## 7. Recommended merge gate

Merge only after all items below are completed:

1. ~~Fix B1 and add an idempotency test for repeated Recommended mode.~~ Done.
2. ~~Fix B2 by making POST retries safe and testing partial-write recovery.~~ Done.
3. ~~Resolve B3 by choosing the intended `Licenses` semantics and aligning implementation plus acceptance docs.~~ Done.
4. ~~Document/fix the B4 kill-switch setup requirement and verify the staging Apps Script deployment.~~ Documentation done; the staging deployment was **not** verified.
5. ~~Add B5 CI triggers and run Node self-tests plus the PowerShell suites and generated-artifact checks successfully.~~ Done — CI run #1 on `main` (`2d60beb`) passed.
6. Run `docs/manual-smoke-checklist.md` on Windows 10 and Windows 11; record results, and mark any unsupported environment-specific test as N/A with a reason. **Still open.**
7. ~~Open a PR from `feat/v1.4-audit-upgrade` to `main`, review the final diff, and merge only when all checks pass.~~ Merged directly into `main` (`2d60beb`) at the owner's request; no PR was opened.

## 8. Useful source links

- [Candidate branch](https://github.com/tuanmjnh/tm-win-care/tree/feat/v1.4-audit-upgrade)
- [Windows Update Manager](https://github.com/tuanmjnh/tm-win-care/blob/main/src/Modules/WindowsUpdate/WindowsUpdate.ps1)
- [Apps Script endpoint](https://github.com/tuanmjnh/tm-win-care/blob/main/app-scripts/Windows%26OfficeLicenseManagement.js)
- [Apps Script self-test](https://github.com/tuanmjnh/tm-win-care/blob/main/app-scripts/selftest.js)
- [Apps Script deployment / schema README](https://github.com/tuanmjnh/tm-win-care/blob/main/app-scripts/README.md)
- [Release workflow](https://github.com/tuanmjnh/tm-win-care/blob/main/.github/workflows/release.yml)
- [Manual smoke checklist](https://github.com/tuanmjnh/tm-win-care/blob/main/docs/manual-smoke-checklist.md)

---

## 9. Outcome (2026-12-11)

All five blockers were fixed on `feat/v1.4-audit-upgrade` (`c9a5265`) and the branch was then
simplified (`23e9fa2`), merged into `main` (`2d60beb`) and pushed. The version was bumped to
`1.4.0` in `c02bcb2` so the artifacts match the release.

Verified locally after the merge: selftest 41/41 (three new cases cover the brute-force lockout),
CoreTests 7/7, ModuleTests 13/13, LicenseTests 19/19, UpdateManagerTests 13/13, `scripts/build.ps1`
success, artifacts free of a BOM and current against the source.

Still open:

- `docs/manual-smoke-checklist.md` on real Windows 10 and Windows 11 (step 6 above).
- A real Apps Script deployment: the idempotency, rollback and kill-switch paths are proven only
  against the mocked self-test environment.
- No tag or GitHub Release was created yet.

**Final recommendation (review time):** keep `main` unchanged for now. The candidate branch is a strong upgrade foundation, but it is not merge-ready until the Windows Update idempotency conflict, Google Sheets retry/acceptance inconsistencies and CI coverage gaps are resolved and verified.
