# TM-WinCare Audit & Upgrade Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Implement the v1.4 audit spec: structured license inventory with honest key provenance, Office collision-safe removal, a safe Windows Update manager, and a versioned Google Sheets sync.

**Architecture:** Keep one canonical `src/` tree and generate every `dist/` artifact with `scripts/build.ps1`. Add one pure license-model file, one Windows Update module, and extend the existing backup/restore engine for scheduled tasks. Rewrite the Apps Script source around `Devices` + `ScanHistory` + `Licenses` with `LockService`.

**Tech Stack:** Windows PowerShell 5.1 / PowerShell 7, CIM, `slmgr.vbs`, `ospp.vbs`, Google Apps Script, existing zero-dependency test harness (`tests/Unit/*.ps1`).

**Spec:** `docs/TM-WinCare-Repository-Audit-and-Upgrade-Spec-v1.4.md`

**Scope note:** The spec covers two independent tracks: Toolkit/Licensing (Tasks 1–8) and Google Sheets (Tasks 9–10). Execute in order; if only one track is wanted, Tasks 9–10 can run as their own plan after Task 8 ships.

## Global Constraints

- Stable entry point must keep working: `irm https://raw.githubusercontent.com/tuanmjnh/tm-win-care/main/dist/Check-License.ps1 | iex`
- `src/` is canonical. Never hand-edit `dist/` or `get.ps1`; regenerate them with `scripts/build.ps1`.
- No new dependencies. Use the existing assert-style test harness, not Pester.
- Never place real product keys, PINs, or access tokens in the repository, tests, fixtures, logs, or shell history. Only dummy keys from the allowed alphabet (`BCDFGHJKMPQRTVWXY2346789`).
- Full product keys are sensitive: masked in display, excluded from default export, excluded from Sheets by default.
- Never disable Defender, Firewall, SmartScreen, or Tamper Protection.
- Never include Windows Update disabling in Safe Quick Optimize, Balanced, Low Resource/HDD, Laptop, or any default profile.
- Keep SoftwareDistribution cache cleanup separate from persistent update disable/restore; never delete update components in the disable workflow.
- Do not claim OEM firmware keys or digital entitlements are erased by `/upk`.
- Do not promise full-key recovery for every Office/M365 installation.
- Do not rename, reorder, or delete `Danh_Sach_May` columns. Migrate to versioned tabs first.

## Review Focus

1. Two Office licenses share the same last-five suffix → both records exported, match marked `Ambiguous`, never auto-picked.
2. UUID missing, blank, `N/A`, or all-zero → must not collide in the Sheet; persistent local GUID must be stable across runs.
3. Same hostname on different PCs, or a PC renamed → `Device_ID` decides identity, hostname never overwrites another device.
4. Running via `irm | iex` (`$PSScriptRoot` empty) or without admin → generated artifacts still load, and no privileged mutation happens without elevation.
5. Windows Home edition or domain/GP/WSUS/MDM-managed update policy → warn and refuse to silently override.

---

### Task 1: License model — key decoding, masking, identity

**Files:**
- Create: `src/Modules/Licensing/LicenseModel.ps1`
- Create: `tests/Unit/LicenseTests.ps1`

**Interfaces:**
- Consumes: nothing.
- Produces:
  - `ConvertFrom-DigitalProductId -DigitalProductId [byte[]] -> [string]` (formatted `XXXXX-XXXXX-XXXXX-XXXXX-XXXXX`, `$null` when unreadable)
  - `Mask-ProductKey -Key [string] -> [string]` (`*****-*****-*****-*****-ABCDE`)
  - `Test-PlaceholderIdentifier -Value [string] -> [bool]`
  - `Get-TMDeviceIdentity -SystemUuid [string] -BaseboardSerial [string] -Manufacturer [string] -Model [string] [-StatePath [string]] -> [PSCustomObject]` with `DeviceId`, `Source` (`UUID`/`Hardware`/`Local`)

- [ ] **Step 1: Write the failing tests**

Create `tests/Unit/LicenseTests.ps1` using the same header/`Assert-Test`/summary/`exit` pattern as `tests/Unit/CoreTests.ps1`, then:

```powershell
$srcRoot = Join-Path $PSScriptRoot "../../src"
. (Join-Path $srcRoot "Modules/Licensing/LicenseModel.ps1")

Assert-Test -Name "All-zero DigitalProductId decodes to 25 B characters" -TestBlock {
    $bin = New-Object byte[] 164
    $key = ConvertFrom-DigitalProductId -DigitalProductId $bin
    return ($key -eq "BBBBB-BBBBB-BBBBB-BBBBB-BBBBB" -and $bin[52] -eq 0)
}

Assert-Test -Name "Short or null DigitalProductId returns null" -TestBlock {
    return ($null -eq (ConvertFrom-DigitalProductId -DigitalProductId ([byte[]](1,2,3))) -and
            $null -eq (ConvertFrom-DigitalProductId -DigitalProductId $null))
}

Assert-Test -Name "Mask keeps only the last five characters" -TestBlock {
    return ((Mask-ProductKey -Key "BBBBB-CCCCC-DDDDD-FFFFF-GGGGG") -eq "*****-*****-*****-*****-GGGGG")
}

Assert-Test -Name "Placeholder identifiers are rejected" -TestBlock {
    return (Test-PlaceholderIdentifier "N/A") -and
           (Test-PlaceholderIdentifier "00000000-0000-0000-0000-000000000000") -and
           (Test-PlaceholderIdentifier "Default string") -and
           (-not (Test-PlaceholderIdentifier "4C4C4544-0038-3010-8052-B4C04F4D3332"))
}

Assert-Test -Name "Valid UUID becomes a normalized UUID device ID" -TestBlock {
    $id = Get-TMDeviceIdentity -SystemUuid "4C4C4544-0038-3010-8052-B4C04F4D3332" -BaseboardSerial "SER" -Manufacturer "Dell" -Model "OptiPlex"
    return ($id.DeviceId -eq "UUID:4c4c4544-0038-3010-8052-b4c04f4d3332" -and $id.Source -eq "UUID")
}

Assert-Test -Name "Missing hardware produces one stable local GUID" -TestBlock {
    $state = Join-Path ([System.IO.Path]::GetTempPath()) ("tm-device-" + [guid]::NewGuid() + ".json")
    $a = Get-TMDeviceIdentity -SystemUuid "N/A" -BaseboardSerial "N/A" -Manufacturer "N/A" -Model "N/A" -StatePath $state
    $b = Get-TMDeviceIdentity -SystemUuid "N/A" -BaseboardSerial "N/A" -Manufacturer "N/A" -Model "N/A" -StatePath $state
    $ok = ($a.DeviceId -eq $b.DeviceId) -and $a.DeviceId.StartsWith("LOCAL:") -and (Test-Path $state)
    Remove-Item $state -Force -ErrorAction SilentlyContinue
    return $ok
}

Assert-Test -Name "Hardware fingerprint is deterministic when only serial exists" -TestBlock {
    $a = Get-TMDeviceIdentity -SystemUuid "" -BaseboardSerial "ABC123" -Manufacturer "Dell" -Model "X"
    $b = Get-TMDeviceIdentity -SystemUuid "" -BaseboardSerial "abc123 " -Manufacturer "Dell" -Model "x"
    return ($a.DeviceId -eq $b.DeviceId -and $a.DeviceId.StartsWith("HW:") -and $a.DeviceId.Length -eq 67)
}
```

- [ ] **Step 2: Run the tests and confirm they fail**

Run: `powershell -NoProfile -ExecutionPolicy Bypass -File tests/Unit/LicenseTests.ps1`
Expected: every test FAILs with "not recognized" because the functions do not exist; exit code 1.

- [ ] **Step 3: Implement `src/Modules/Licensing/LicenseModel.ps1`**

Move the existing decoder body from `Get-RegistryProductKeyLocal` in `CheckLicense.ps1` into `ConvertFrom-DigitalProductId`, operating on `$DigitalProductId.Clone()` so the caller's array is untouched. Keep the exact base-24 loop and the Windows 8 `N` insertion from the existing code. `Mask-ProductKey` returns `*****` for the first four groups and the real last five. `Test-PlaceholderIdentifier` treats empty/whitespace, `N/A`, `NA`, `UNKNOWN`, `NONE`, `DEFAULT STRING`, `TO BE FILLED BY O.E.M.`, and an all-zero GUID as invalid. `Get-TMDeviceIdentity` uses, in order: valid UUID (`UUID:<lowercased>`), hardware hash (`HW:<lowercase sha256 hex of "serial|manufacturer|model">`), then `LOCAL:<guid>` stored at `$StatePath` or `%ProgramData%\TM-WinCare\device-id.json`, falling back to `%LOCALAPPDATA%\TM-WinCare\device-id.json` when ProgramData is not writable (`shortcut: ProgramData fallback to LOCALAPPDATA, upgrade if per-machine identity is required`).

- [ ] **Step 4: Run the tests and confirm they pass**

Run: `powershell -NoProfile -ExecutionPolicy Bypass -File tests/Unit/LicenseTests.ps1`
Expected: all tests PASS, exit code 0.

- [ ] **Step 5: Commit**

```bash
git add src/Modules/Licensing/LicenseModel.ps1 tests/Unit/LicenseTests.ps1
git commit -m "feat(licensing): add product-key decode, masking and device identity model"
```

---

### Task 2: Office license records and collision-safe suffix matching

**Files:**
- Modify: `src/Modules/Licensing/LicenseModel.ps1`
- Create: `tests/Fixtures/ospp-dstatusall.txt`
- Modify: `tests/Unit/LicenseTests.ps1`

**Interfaces:**
- Consumes: nothing from earlier tasks.
- Produces:
  - `ConvertFrom-OsppStatus -Text [string[]] -> [PSCustomObject[]]` with `OfficeLicenseName`, `OfficeLicenseDescription`, `OfficeLicenseStatus`, `OfficeErrorCode`, `OfficePartialProductKey`, `OfficeSkuId`
  - `Resolve-OfficeKeyMatch -PartialKey [string] -Candidates [string[]] -> [PSCustomObject]` with `Status` (`Exact`/`Ambiguous`/`NoCandidate`/`Unavailable`), `Matches` (all matching full keys), `FullKey` (only when `Exact`)
  - `Get-TMOfficeLicenseRecords -OsppPath [string] -> [PSCustomObject[]]` adding `OfficeProductName`, `OfficeProductId`, `FullKeyCandidate`, `FullKeySource`, `FullKeyMatchStatus`, `OfficeInstallType`, `OfficeVersion`, `OsppPath`

- [ ] **Step 1: Create the dummy `/dstatusall` fixture**

Create `tests/Fixtures/ospp-dstatusall.txt` with two blocks that share suffix `ABCDE` and use dummy SKU GUIDs:

```text
LICENSE NAME: Office 21, Office21ProPlus2021VL_KMS_Client edition
LICENSE DESCRIPTION: Office 21, VOLUME_KMSCLIENT channel
LICENSE STATUS:  ---LICENSED---
ERROR CODE: 0x00000000 (0)
Last 5 characters of installed product key: ABCDE
SKU ID: 11111111-2222-3333-4444-555555555555

LICENSE NAME: Office 21, Office21VisioPro2021VL_KMS_Client edition
LICENSE DESCRIPTION: Office 21, VOLUME_KMSCLIENT channel
LICENSE STATUS:  ---OOB_GRACE---
ERROR CODE: 0x00000000 (0)
Last 5 characters of installed product key: ABCDE
SKU ID: 66666666-7777-8888-9999-AAAAAAAAAAAA
```

- [ ] **Step 2: Write the failing tests**

Append to `tests/Unit/LicenseTests.ps1`:

```powershell
$osppFixture = Get-Content (Join-Path $PSScriptRoot "../Fixtures/ospp-dstatusall.txt") -Raw

Assert-Test -Name "Ospp text parses into one record per license block" -TestBlock {
    $recs = @(ConvertFrom-OsppStatus -Text $osppFixture)
    return ($recs.Count -eq 2 -and
            $recs[0].OfficeSkuId -eq "11111111-2222-3333-4444-555555555555" -and
            $recs[1].OfficeLicenseStatus -match "OOB_GRACE" -and
            $recs[1].OfficePartialProductKey -eq "ABCDE")
}

Assert-Test -Name "One suffix match is Exact" -TestBlock {
    $m = Resolve-OfficeKeyMatch -PartialKey "ABCDE" -Candidates @("BBBBB-CCCCC-DDDDD-FFFFF-ABCDE")
    return ($m.Status -eq "Exact" -and $m.FullKey -eq "BBBBB-CCCCC-DDDDD-FFFFF-ABCDE")
}

Assert-Test -Name "Two suffix matches are Ambiguous and return both" -TestBlock {
    $m = Resolve-OfficeKeyMatch -PartialKey "ABCDE" -Candidates @(
        "BBBBB-CCCCC-DDDDD-FFFFF-ABCDE",
        "GGGGG-HHHHH-JJJJJ-KKKKK-ABCDE")
    return ($m.Status -eq "Ambiguous" -and $m.Matches.Count -eq 2 -and $null -eq $m.FullKey)
}

Assert-Test -Name "No match and unavailable source are distinct" -TestBlock {
    $none = Resolve-OfficeKeyMatch -PartialKey "ABCDE" -Candidates @("BBBBB-CCCCC-DDDDD-FFFFF-ZZZZZ")
    $unavailable = Resolve-OfficeKeyMatch -PartialKey "ABCDE" -Candidates $null
    return ($none.Status -eq "NoCandidate" -and $unavailable.Status -eq "Unavailable")
}
```

- [ ] **Step 3: Run the tests and confirm they fail**

Run: `powershell -NoProfile -ExecutionPolicy Bypass -File tests/Unit/LicenseTests.ps1`
Expected: the four new tests FAIL because the functions do not exist.

- [ ] **Step 4: Implement the parsers and matcher**

`ConvertFrom-OsppStatus` splits blocks on `LICENSE NAME:` and maps `LICENSE NAME`, `LICENSE DESCRIPTION`, `LICENSE STATUS`, `ERROR CODE`, `Last 5 characters of installed product key`, `SKU ID`. Trim values; keep the status token (for example `---LICENSED---`) in `OfficeLicenseStatus`. `Resolve-OfficeKeyMatch` filters candidates with `-like "*$PartialKey"` after uppercasing; `$null` candidates return `Unavailable`, zero matches `NoCandidate`, one `Exact`, more than one `Ambiguous` with every candidate listed. `Get-TMOfficeLicenseRecords` runs `cscript.exe //nologo $OsppPath /dstatusall`, falls back to `/dstatus` when the output has no `LICENSE NAME:`, sets `OfficeInstallType` from the path (`ClickToRun` when it contains `\root\Office`, otherwise `MSI`) and `OfficeVersion` from `HKLM:\SOFTWARE\Microsoft\Office\ClickToRun\Configuration\VersionToReport` when present. It must never use `Select-Object -First 1` on suffix matches.

- [ ] **Step 5: Run the tests and confirm they pass**

Run: `powershell -NoProfile -ExecutionPolicy Bypass -File tests/Unit/LicenseTests.ps1`
Expected: all tests PASS.

- [ ] **Step 6: Commit**

```bash
git add src/Modules/Licensing/LicenseModel.ps1 tests/Unit/LicenseTests.ps1 tests/Fixtures/ospp-dstatusall.txt
git commit -m "feat(licensing): parse Office licenses and mark duplicate suffixes ambiguous"
```

---

### Task 3: Inventory snapshot, masked export, and sync payload

**Files:**
- Modify: `src/Modules/Licensing/LicenseModel.ps1`
- Create: `tests/Fixtures/dummy-inventory.json`
- Modify: `tests/Unit/LicenseTests.ps1`

**Interfaces:**
- Consumes: `Mask-ProductKey`, `Get-TMDeviceIdentity`, `Resolve-OfficeKeyMatch`.
- Produces:
  - `New-TMWindowsKeyCandidates -InstalledKey [string] -BackupKey [string] -OemKey [string] -Licenses [object[]] -> [PSCustomObject[]]` with `KeySource`, `ProductName`, `Description`, `LicenseStatus`, `PartialProductKey`, `FullKeyAvailable`, `FullKey`, `IsCurrentInstalledKey`, `MatchConfidence`, `DetectionNotes`
  - `Get-TMInventorySnapshot [-StatePath [string]] -> [PSCustomObject]` with `ScanId`, `ScannedAt` (ISO-8601), `DeviceIdentity`, `Hardware`, `Os`, `Windows`, `WindowsKeys`, `OfficeLicenses`
  - `New-TMSyncPayload -Snapshot [object] -RequestId [string] [-IncludeFullKeys] -> [ordered]` (schema v2)
  - `Export-TMInventorySnapshot -Snapshot [object] -Format CSV|JSON|TXT -Path [string] [-IncludeFullKeys] -> [string]`

- [ ] **Step 1: Create a dummy snapshot fixture**

Create `tests/Fixtures/dummy-inventory.json` with fake values only (for example `"Computer_Name": "PC-TEST-01"`, `"System_UUID": "N/A"`, and keys built only from `B` characters). Include one Windows candidate and two Office license records sharing suffix `ABCDE`.

- [ ] **Step 2: Write the failing tests**

Append to `tests/Unit/LicenseTests.ps1`:

```powershell
$dummy = Get-Content (Join-Path $PSScriptRoot "../Fixtures/dummy-inventory.json") -Raw | ConvertFrom-Json

Assert-Test -Name "Windows candidates keep separate provenance and no false Active label" -TestBlock {
    $lic = @([pscustomobject]@{ ProductName = "Windows 11 Pro"; Description = "Retail"; LicenseStatus = 1; PartialProductKey = "GGGGG" })
    $c = @(New-TMWindowsKeyCandidates -InstalledKey "BBBBB-CCCCC-DDDDD-FFFFF-GGGGG" -BackupKey "HHHHH-JJJJJ-KKKKK-MMMMM-NNNNN" -OemKey "PPPPP-QQQQQ-RRRRR-TTTTT-VVVVV" -Licenses $lic)
    return ($c.Count -eq 3 -and
            ($c | Where-Object KeySource -eq "InstalledRegistry").IsCurrentInstalledKey -eq $true -and
            ($c | Where-Object KeySource -eq "BackupProductKeyDefault").IsCurrentInstalledKey -eq $false -and
            ($c | Where-Object KeySource -eq "FirmwareOA3").IsCurrentInstalledKey -eq $false)
}

Assert-Test -Name "Sync payload is schema v2 and omits full keys by default" -TestBlock {
    $snap = $dummy | ConvertTo-Json -Depth 8 | ConvertFrom-Json
    $p = New-TMSyncPayload -Snapshot $snap -RequestId "req-1"
    $json = $p | ConvertTo-Json -Depth 8 -Compress
    return ($p.schemaVersion -eq 2 -and
            $p.requestId -eq "req-1" -and
            $p.options.includeFullKeys -eq $false -and
            $p.device.deviceId -eq $snap.DeviceIdentity.DeviceId -and
            $json -notmatch "BBBBB-CCCCC")
}

Assert-Test -Name "Default export never contains a full key" -TestBlock {
    $snap = $dummy | ConvertTo-Json -Depth 8 | ConvertFrom-Json
    $path = Join-Path ([System.IO.Path]::GetTempPath()) ("tm-export-" + [guid]::NewGuid() + ".json")
    Export-TMInventorySnapshot -Snapshot $snap -Format JSON -Path $path | Out-Null
    $text = Get-Content $path -Raw
    Remove-Item $path -Force -ErrorAction SilentlyContinue
    return ($text -notmatch "BBBBB-CCCCC")
}

Assert-Test -Name "Opt-in export contains the full key" -TestBlock {
    $snap = $dummy | ConvertTo-Json -Depth 8 | ConvertFrom-Json
    $path = Join-Path ([System.IO.Path]::GetTempPath()) ("tm-export-" + [guid]::NewGuid() + ".json")
    Export-TMInventorySnapshot -Snapshot $snap -Format JSON -Path $path -IncludeFullKeys | Out-Null
    $text = Get-Content $path -Raw
    Remove-Item $path -Force -ErrorAction SilentlyContinue
    return ($text -match "BBBBB-CCCCC")
}
```

- [ ] **Step 3: Run the tests and confirm they fail**

Run: `powershell -NoProfile -ExecutionPolicy Bypass -File tests/Unit/LicenseTests.ps1`
Expected: the four new tests FAIL.

- [ ] **Step 4: Implement the snapshot, payload, and export**

`New-TMWindowsKeyCandidates` marks `IsCurrentInstalledKey` only when the candidate's suffix equals exactly one active license `PartialProductKey`; `MatchConfidence` is `Exact`, `Ambiguous`, `NoMatch`, or `Unknown`. `DetectionNotes` must state that a firmware OEM key survives `/upk` and that the registry key is not proof of the active license. `Get-TMInventorySnapshot` gathers CIM data the same way `CheckLicense.ps1` does today, uses `Get-TMDeviceIdentity`, builds candidates, and calls `Get-TMOfficeLicenseRecords` when `ospp.vbs` is found. `New-TMSyncPayload` emits exactly the section 6.5 shape:

```powershell
[ordered]@{
    schemaVersion = 2
    requestId     = $RequestId
    clientVersion = $(if ($global:TM_CONFIG) { $global:TM_CONFIG.version } else { "1.3.0" })  # TM_CONFIG exists only in the AIO bundle, not in dist/Check-License.ps1
    secretPin     = $env:TM_WINCARE_PIN
    device        = [ordered]@{ deviceId = $Snapshot.DeviceIdentity.DeviceId; computerName = $Snapshot.Hardware.ComputerName }
    scan          = [ordered]@{ scanId = $Snapshot.ScanId; scannedAt = $Snapshot.ScannedAt }
    inventory     = [ordered]@{ windows = $Snapshot.Windows; officeLicenses = @($Snapshot.OfficeLicenses) }
    options       = [ordered]@{ updateDeviceRow = $true; appendScanHistory = $true; includeFullKeys = [bool]$IncludeFullKeys }
}
```

Full keys are included only when `-IncludeFullKeys` is set, and `secretPin` comes from the `TM_WINCARE_PIN` environment variable, never from a literal in the script. `Export-TMInventorySnapshot` writes CSV/JSON/TXT; in the default path every key is replaced by `Mask-ProductKey` output.

- [ ] **Step 5: Run the tests and confirm they pass**

Run: `powershell -NoProfile -ExecutionPolicy Bypass -File tests/Unit/LicenseTests.ps1`
Expected: all tests PASS.

- [ ] **Step 6: Commit**

```bash
git add src/Modules/Licensing/LicenseModel.ps1 tests/Unit/LicenseTests.ps1 tests/Fixtures/dummy-inventory.json
git commit -m "feat(licensing): add inventory snapshot, masked export and schema v2 payload"
```

---

### Task 4: Standalone license tool menu and display

**Files:**
- Modify: `src/Modules/PostInstall/CheckLicense.ps1`
- Modify: `src/Modules/PostInstall/PostInstall.ps1:4-5`
- Modify: `scripts/build.ps1:154-160`

**Interfaces:**
- Consumes: `Get-TMInventorySnapshot`, `New-TMSyncPayload`, `Export-TMInventorySnapshot`, `Show-TerminalInfoLocal` replacement.
- Produces: `Invoke-LicenseInventoryCheck` keeps its name; menu items exactly as section 5.3 plus `[11]` legacy Google Form.

- [ ] **Step 1: Rewrite `Invoke-LicenseInventoryCheck`'s data and display**

Delete the embedded `Get-RegistryProductKeyLocal` and the `$winFullList` summary. Build `$snap = Get-TMInventorySnapshot` once at entry. Replace `Show-TerminalInfoLocal` so it prints: device ID and source, Windows edition/status/partial key, each Windows candidate with `KeySource` and `IsCurrentInstalledKey`, and each Office record with product, status, SKU and suffix. Print full keys only after the operator chooses "show full keys" and confirms; default output is masked. The "Windows Status: Active" label may only be printed from the matching `SoftwareLicensingProduct` record.

- [ ] **Step 2: Replace the menu with the required layout**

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
[11] Open Google Form (legacy)
[0] Exit
```

`[4]` and `[5]` call `Invoke-WindowsKeyActivation` / `Invoke-OfficeKeyActivation` directly (they are present in the standalone bundle) instead of the current `Get-Command` guard. `[6]` and `[7]` call `Invoke-UninstallWindowsKey` / `Invoke-UninstallOfficeKey`. `[8]` asks for format, then asks "Include full product keys? (Y/N)" and defaults to No. `[9]` builds the v2 payload `New-TMSyncPayload -Snapshot $snap -RequestId ([guid]::NewGuid().ToString())`, prompts for the PIN into `$env:TM_WINCARE_PIN` (do not echo it), posts it, and treats any response whose `requestId` differs or whose `status` is not `inserted`/`updated` as a failure.

- [ ] **Step 3: Wire the model into source mode and the standalone build**

In `PostInstall.ps1`, dot-source `../Licensing/LicenseModel.ps1` before `CheckLicense.ps1`.

In `scripts/build.ps1`, replace line 158 so the model is prepended to the standalone bundle (neither `CheckLicense.ps1` nor `Activation.ps1` contains a dot-source line today, so no filtering is needed):

```powershell
$licModelSrc = Get-Content (Join-Path $rootDir "src/Modules/Licensing/LicenseModel.ps1") -Raw -Encoding UTF8
$checkLicPs1Content = "# TM-WinCare - License and IT Inventory Tool`r`n" + $licModelSrc + "`r`n" + $actSrc + "`r`n" + $checkLicSrc + "`r`nInvoke-LicenseInventoryCheck`r`n"
```

`shortcut: standalone bundle assumes the three fragments stay dot-source-free, re-add the strip loop from line 90 if one gains a dot-source`

- [ ] **Step 4: Verify syntax and menu loading**

Run: `powershell -NoProfile -ExecutionPolicy Bypass -Command "$e=$null; [void][System.Management.Automation.Language.Parser]::ParseFile('src/Modules/PostInstall/CheckLicense.ps1',[ref]$null,[ref]$e); if($e){$e|Out-String; exit 1} else {'OK'}"`
Expected: `OK`.
Run: `powershell -NoProfile -ExecutionPolicy Bypass -File tests/Unit/ModuleTests.ps1`
Expected: all existing module tests still PASS.

- [ ] **Step 5: Commit**

```bash
git add src/Modules/PostInstall/CheckLicense.ps1 src/Modules/PostInstall/PostInstall.ps1 scripts/build.ps1
git commit -m "feat(inventory): expose license records, removal and masked export in standalone tool"
```

---

### Task 5: Removal preview, duplicate-suffix guard, and verification

**Files:**
- Modify: `src/Modules/PostInstall/Activation.ps1:366-444`
- Modify: `tests/Unit/ModuleTests.ps1`

**Interfaces:**
- Consumes: `Get-TMOfficeLicenseRecords`, `Resolve-OfficeKeyMatch`, `Mask-ProductKey`.
- Produces: `Invoke-UninstallOfficeKey`, `Invoke-UninstallWindowsKey` keep their names and return `$true` only when verification passes.

- [ ] **Step 1: Add failing availability/behaviour tests**

In `ModuleTests.ps1`, add `. (Join-Path $srcRoot "Modules/Licensing/LicenseModel.ps1")` to the dot-source block so the ambiguity test can call the matcher, then add after the activation availability test:

```powershell
Assert-ModuleTest -Name "Office removal refuses ambiguous suffix" -TestBlock {
    $m = Resolve-OfficeKeyMatch -PartialKey "ABCDE" -Candidates @("BBBBB-CCCCC-DDDDD-FFFFF-ABCDE","GGGGG-HHHHH-JJJJJ-KKKKK-ABCDE")
    return ($m.Status -eq "Ambiguous" -and (Get-Command "Invoke-UninstallOfficeKey" -ErrorAction SilentlyContinue))
}

Assert-ModuleTest -Name "Windows removal performs post-command verification" -TestBlock {
    $body = Get-Content (Join-Path $srcRoot "Modules/PostInstall/Activation.ps1") -Raw
    return ($body -match "Verify-WindowsUninstall" -and (Get-Command "Verify-WindowsUninstall" -ErrorAction SilentlyContinue))
}
```

- [ ] **Step 2: Run the tests and confirm they fail**

Run: `powershell -NoProfile -ExecutionPolicy Bypass -File tests/Unit/ModuleTests.ps1`
Expected: the ambiguity test PASSes on parsing but the verification test FAILs because `Verify-WindowsUninstall` does not exist.

- [ ] **Step 3: Rewrite both removal functions**

`Invoke-UninstallOfficeKey`:
- Load records with `Get-TMOfficeLicenseRecords` and show a numbered table of name, SKU, status, suffix.
- Build a suffix frequency map; when a suffix appears more than once, mark it `[AMBIGUOUS]` and refuse to remove it: explain that `/unpkey` targets a suffix, so Windows cannot identify the exact key.
- Accept a record index, show the exact suffix, then `Confirm-Action -RiskLevel "high"`.
- Run `cscript.exe //nologo $ospp /unpkey:<suffix>`; require output matching `<Product key uninstallation successful>` (case-insensitive) before reporting success.
- Re-run `Get-TMOfficeLicenseRecords` and require the selected suffix to be absent; if it is still present, report failure. Never claim a specific full key was removed when the suffix was shared.

`Invoke-UninstallWindowsKey`:
- Before confirmation, display edition, Windows license status, partial key, and every candidate source with the note that a firmware OEM key and a digital entitlement survive `/upk`.
- Run `/upk` then `/cpky`; capture both outputs.
- Call new `Verify-WindowsUninstall` which reads `SoftwareLicensingProduct` for the Windows Application ID and confirms no partial key/`LicenseStatus` remains; return `$true` only on that evidence. On success print a restart notice; never claim OEM/digital licensing was erased.

- [ ] **Step 4: Run the tests and confirm they pass**

Run: `powershell -NoProfile -ExecutionPolicy Bypass -File tests/Unit/ModuleTests.ps1`
Expected: all tests PASS.

- [ ] **Step 5: Commit**

```bash
git add src/Modules/PostInstall/Activation.ps1 tests/Unit/ModuleTests.ps1
git commit -m "fix(activation): verify key removal and block duplicate Office suffix removal"
```

---

### Task 6: Windows Update manager — read-only state and policy plans

**Files:**
- Create: `src/Modules/WindowsUpdate/WindowsUpdate.ps1`
- Create: `tests/Unit/UpdateManagerTests.ps1`
- Modify: `src/Core/Backup.ps1:20-29,78-96`
- Modify: `src/Core/Restore.ps1:63-83`

**Interfaces:**
- Consumes: `New-TMBackupSession`, `Backup-RegistryValue`, `Backup-ServiceState`, `Save-TMBackupSession`, `Invoke-TMRollback`.
- Produces:
  - `Get-TMWindowsUpdateState -> [PSCustomObject]` with `Edition`, `Build`, `PartOfDomain`, `WsusServer`, `MdmManaged`, `NoAutoUpdate`, `AUOptions`, `PauseStartTime`, `PauseExpiryTime`, `PoliciesPresent`, `Services`, `Tasks`
  - `Test-TMWindowsUpdateCentrallyManaged -State [object] -> [PSCustomObject]` with `Managed`, `Reason`
  - `Get-TMWindowsUpdatePlan -Mode Recommended|DisableAutomatic|Advanced -> [PSCustomObject]` with `Registry`, `Services`, `Tasks`
  - `Backup-ScheduledTaskState -Session [object] -TaskPath [string] -TaskName [string] -> [bool]`

- [ ] **Step 1: Write the failing tests**

Create `tests/Unit/UpdateManagerTests.ps1` in the harness style, then:

```powershell
$srcRoot = Join-Path $PSScriptRoot "../../src"
. (Join-Path $srcRoot "Modules/WindowsUpdate/WindowsUpdate.ps1")

Assert-Test -Name "Recommended mode preserves automatic security updates" -TestBlock {
    $p = Get-TMWindowsUpdatePlan -Mode Recommended
    $au = $p.Registry | Where-Object Name -eq "AUOptions"
    $no = $p.Registry | Where-Object Name -eq "NoAutoUpdate"
    return ($au.Value -eq 4 -and $no.Value -eq 0 -and $p.Services.Count -eq 0 -and $p.Tasks.Count -eq 0)
}

Assert-Test -Name "Disable automatic mode is policy-only" -TestBlock {
    $p = Get-TMWindowsUpdatePlan -Mode DisableAutomatic
    return (($p.Registry | Where-Object Name -eq "NoAutoUpdate").Value -eq 1 -and
            ($p.Registry | Where-Object Name -eq "AUOptions").Value -eq 1 -and
            $p.Services.Count -eq 0)
}

Assert-Test -Name "Advanced mode disables only the three update services and named tasks" -TestBlock {
    $p = Get-TMWindowsUpdatePlan -Mode Advanced
    $names = ($p.Services | ForEach-Object Name | Sort-Object) -join ","
    return ($names -eq "BITS,UsoSvc,wuauserv" -and $p.Tasks.Count -eq 4)
}

Assert-Test -Name "Domain, WSUS, MDM and foreign policy are centrally managed" -TestBlock {
    $cases = @(
        @{ PartOfDomain = $true; WsusServer = ""; MdmManaged = $false; PoliciesPresent = @() },
        @{ PartOfDomain = $false; WsusServer = "http://wsus"; MdmManaged = $false; PoliciesPresent = @() },
        @{ PartOfDomain = $false; WsusServer = ""; MdmManaged = $true; PoliciesPresent = @() },
        @{ PartOfDomain = $false; WsusServer = ""; MdmManaged = $false; PoliciesPresent = @("NoAutoUpdate") }
    )
    foreach ($c in $cases) {
        if (-not (Test-TMWindowsUpdateCentrallyManaged -State ([pscustomobject]$c)).Managed) { return $false }
    }
    $clean = Test-TMWindowsUpdateCentrallyManaged -State ([pscustomobject]@{ PartOfDomain = $false; WsusServer = ""; MdmManaged = $false; PoliciesPresent = @() })
    return ($clean.Managed -eq $false)
}

Assert-Test -Name "Plan verification reports missing values" -TestBlock {
    $p = Get-TMWindowsUpdatePlan -Mode Recommended
    $state = [pscustomobject]@{ NoAutoUpdate = 0; AUOptions = 3; Services = @(); Tasks = @() }
    $r = Test-TMWindowsUpdatePlanApplied -Plan $p -State $state
    return ($r.Applied -eq $false -and $r.Mismatches -match "AUOptions")
}
```

- [ ] **Step 2: Run the tests and confirm they fail**

Run: `powershell -NoProfile -ExecutionPolicy Bypass -File tests/Unit/UpdateManagerTests.ps1`
Expected: all tests FAIL because the module does not exist.

- [ ] **Step 3: Implement state, central-management check, and plans**

Registry paths: `HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate` and `...\AU`. Services to inspect: `wuauserv`, `BITS`, `UsoSvc` (name match is case-insensitive; the advanced plan lists them as `wuauserv`, `BITS`, `UsoSvc`). Tasks to inspect and plan: `\Microsoft\Windows\WindowsUpdate\Scheduled Start`, `\Microsoft\Windows\UpdateOrchestrator\Schedule Scan`, `\Microsoft\Windows\UpdateOrchestrator\Schedule Scan Static Task`, `\Microsoft\Windows\UpdateOrchestrator\USO_UxBroker`. Pause state comes from `HKLM:\SOFTWARE\Microsoft\WindowsUpdate\UX\Settings` values `PauseUpdatesStartTime` and `PauseUpdatesExpiryTime`. `Test-TMWindowsUpdateCentrallyManaged` returns `Managed=$true` with a reason when `PartOfDomain`, a non-empty `WsusServer`, `MdmManaged`, or any existing policy value is present. `Test-TMWindowsUpdatePlanApplied` compares each planned registry value to the state and each planned task/service to the observed state.

- [ ] **Step 4: Extend backup/restore for scheduled tasks**

Add `tasks = @()` to the session manifest in `New-TMBackupSession`. `Backup-ScheduledTaskState` records `path`, `name`, `enabled` (from `Get-ScheduledTask`) and appends to `$Session.Manifest.tasks`. In `Invoke-TMRollback`, after services, restore each task to its recorded enabled state with `Enable-ScheduledTask` / `Disable-ScheduledTask`.

- [ ] **Step 5: Run the tests and confirm they pass**

Run: `powershell -NoProfile -ExecutionPolicy Bypass -File tests/Unit/UpdateManagerTests.ps1`
Expected: all tests PASS.

- [ ] **Step 6: Commit**

```bash
git add src/Modules/WindowsUpdate/WindowsUpdate.ps1 tests/Unit/UpdateManagerTests.ps1 src/Core/Backup.ps1 src/Core/Restore.ps1
git commit -m "feat(update): add Windows Update state model, policy plans and task snapshots"
```

---

### Task 7: Windows Update manager — menu, apply, verify, restore

**Files:**
- Modify: `src/Modules/WindowsUpdate/WindowsUpdate.ps1`
- Modify: `tests/Unit/UpdateManagerTests.ps1`

**Interfaces:**
- Consumes: Task 6 functions and existing backup/restore functions.
- Produces: `Show-TMWindowsUpdateMenu`, `Show-TMWindowsUpdateAudit`, `Invoke-TMWindowsUpdatePause`, `Invoke-TMWindowsUpdateRecommended`, `Disable-TMWindowsAutomaticUpdates`, `Disable-TMWindowsUpdateAdvanced`, `Restore-TMWindowsUpdateDefaults`, `Get-TMWindowsUpdateBackup`.

- [ ] **Step 1: Add the failing restore-selection test**

```powershell
Assert-Test -Name "Restore selects only TM-WinCare update snapshots" -TestBlock {
    $backups = @(
        [pscustomobject]@{ Id = "2026-01-01_000000"; TaskId = "AUTO_OPT_FULL" },
        [pscustomobject]@{ Id = "2026-01-02_000000"; TaskId = "WU_RECOMMENDED" },
        [pscustomobject]@{ Id = "2026-01-03_000000"; TaskId = "WU_DISABLE_ADVANCED" })
    $pick = Get-TMWindowsUpdateBackup -Backups $backups
    return ($pick.Id -eq "2026-01-03_000000")
}

Assert-Test -Name "Safe optimization profiles never disable updates" -TestBlock {
    $profiles = Get-Content (Join-Path $PSScriptRoot "../../data/optimization-profiles/profiles.json") -Raw | ConvertFrom-Json
    $bad = $profiles | Where-Object { ($_ | ConvertTo-Json -Depth 8) -match "NoAutoUpdate|wuauserv|Disable.*Update" }
    return ($null -eq $bad)
}
```

- [ ] **Step 2: Run the tests and confirm they fail**

Run: `powershell -NoProfile -ExecutionPolicy Bypass -File tests/Unit/UpdateManagerTests.ps1`
Expected: the restore-selection test FAILs; the profile test PASSes and stays as a regression gate.

- [ ] **Step 3: Implement the menu and read-only actions**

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

`Show-TMWindowsUpdateAudit` prints edition/build, domain/WSUS/MDM status, policies, pause start/expiry, service startup+running state, and task enabled state, and says explicitly "No changes made." `Invoke-TMWindowsUpdatePause` prints current pause state and expiry, opens `ms-settings:windowsupdate`, and instructs the operator to use the supported Windows control; it must not write pause registry values. `[2]` also opens the settings page.

- [ ] **Step 4: Implement apply and restore**

Every mutating action: `Assert-Admin`, `Test-TMWindowsUpdateCentrallyManaged` (abort with the reason when managed, except restore), `Confirm-Action` with the spec risk level, create a backup session, call `Backup-RegistryValue` for every planned registry value, `Backup-ServiceState` / `Backup-ScheduledTaskState` for every planned service/task, `Save-TMBackupSession` with task IDs `WU_RECOMMENDED`, `WU_DISABLE_AUTO`, `WU_DISABLE_ADVANCED`, then apply the plan, then `Get-TMWindowsUpdateState` and `Test-TMWindowsUpdatePlanApplied`; print `[+] verified` only when every value matches, otherwise print each mismatch and return `$false`. Advanced mode stops then disables the three services and disables the four tasks; it must not touch `SoftwareDistribution`, Defender, Firewall, SmartScreen, or Tamper Protection. `Get-TMWindowsUpdateBackup -Backups $list` returns the newest backup whose `TaskId -like "WU_*"` (default `$list = Get-TMBackupList`). `Restore-TMWindowsUpdateDefaults` confirms, calls `Invoke-TMRollback` for that ID, re-reads state, and reports the verified post-restore values.

- [ ] **Step 5: Run the tests and confirm they pass**

Run: `powershell -NoProfile -ExecutionPolicy Bypass -File tests/Unit/UpdateManagerTests.ps1`
Expected: all tests PASS.

- [ ] **Step 6: Commit**

```bash
git add src/Modules/WindowsUpdate/WindowsUpdate.ps1 tests/Unit/UpdateManagerTests.ps1
git commit -m "feat(update): add audited apply, verification and restore modes"
```

---

### Task 8: Wire build, main menu, CI, and smoke checks

**Files:**
- Modify: `src/Main.ps1`
- Modify: `scripts/build.ps1:33-62`
- Modify: `tests/Unit/CoreTests.ps1:38`
- Modify: `tests/Unit/ModuleTests.ps1`
- Modify: `.github/workflows/release.yml`
- Modify: `config/app.json`

**Interfaces:**
- Consumes: `Show-TMWindowsUpdateMenu`, `src/Modules/Licensing/LicenseModel.ps1`.
- Produces: AIO artifact containing the new module; main menu item `[13]`.

- [ ] **Step 1: Wire source mode and bundling**

In `Main.ps1`, dot-source `Modules/WindowsUpdate/WindowsUpdate.ps1` and add `[13] Windows Update Management`, bump the prompt max to 13, and route `13` to `Show-TMWindowsUpdateMenu`. In `scripts/build.ps1`, add `src/Modules/Licensing/LicenseModel.ps1` before `Activation.ps1` and `src/Modules/WindowsUpdate/WindowsUpdate.ps1` after `Maintenance.ps1`. Add `"windowsUpdate": true` to `config/app.json` features and bump `version` to `1.3.0`; update the version assertion in `CoreTests.ps1` to `1.3.0`.

- [ ] **Step 2: Add module presence tests**

In `ModuleTests.ps1`, source the update module and the license model, then add:

```powershell
Assert-ModuleTest -Name "Verify Windows Update Manager menu handler" -TestBlock {
    return [bool](Get-Command "Show-TMWindowsUpdateMenu" -ErrorAction SilentlyContinue)
}
Assert-ModuleTest -Name "Verify LicenseModel handlers are loaded" -TestBlock {
    return [bool](Get-Command "Get-TMInventorySnapshot" -ErrorAction SilentlyContinue)
}
```

- [ ] **Step 3: Add the stale-artifact CI gate**

Add to `.github/workflows/release.yml` after the build step:

```yaml
      - name: Verify generated artifacts are current
        shell: pwsh
        run: |
          git diff --exit-code -- dist get.ps1 "Windows & Office License Management (IT Inventory)"
```

Also add the two new test files to the workflow test steps and to the README test command.

- [ ] **Step 4: Build and run all tests**

Run: `powershell -NoProfile -ExecutionPolicy Bypass -File scripts/build.ps1`
Expected: build succeeds; `dist/Check-License.ps1` begins with the model functions and contains `Invoke-LicenseInventoryCheck`; `dist/TM-WinCare-AIO.ps1` contains `Show-TMWindowsUpdateMenu`.
Run: `powershell -NoProfile -ExecutionPolicy Bypass -Command "& { & .\tests\Unit\CoreTests.ps1; & .\tests\Unit\ModuleTests.ps1; & .\tests\Unit\LicenseTests.ps1; & .\tests\Unit\UpdateManagerTests.ps1 }"`
Expected: all suites PASS.

- [ ] **Step 5: Smoke the standalone artifact without `$PSScriptRoot`**

Run: `powershell -NoProfile -ExecutionPolicy Bypass -Command "$c=Get-Content .\dist\Check-License.ps1 -Raw; $f=[scriptblock]::Create($c); try { & $f 2>&1 | Select-Object -First 5 } catch { 'PARSE_OR_LOAD_ERROR: ' + $_.Exception.Message }"`
Expected: no parse error; the tool reaches its scan/menu (Ctrl+C is fine). This proves the `irm | iex` path has no dependency on repository-relative files.

- [ ] **Step 6: Commit**

```bash
git add src/Main.ps1 scripts/build.ps1 tests/Unit/CoreTests.ps1 tests/Unit/ModuleTests.ps1 .github/workflows/release.yml config/app.json README.md
git commit -m "feat: wire Windows Update module and add generated-artifact CI gate"
```

---

### Task 9: Google Apps Script schema v2

**Files:**
- Modify: `app-scripts/Windows&OfficeLicenseManagement`
- Create: `app-scripts/README.md`

**Interfaces:**
- Consumes: client payload from Task 3 (`schemaVersion`, `requestId`, `secretPin`, `device.deviceId`, `scan.scanId`, `inventory`, `options`).
- Produces: `doPost(e)`, `setupSchemaV2()`, `getHeaderMap_(sheet)`, `sanitizeCell_(value)`, `upsertDevice_(ss, payload)`, `appendScanHistory_(ss, payload, deviceAction, deviceRow)`, `appendLicenses_(ss, payload)`.

- [ ] **Step 1: Write the schema and helpers**

`setupSchemaV2()` creates `Devices`, `ScanHistory`, `Licenses`, `SyncEvents` if absent and writes header row 1 exactly:

- Devices: `Device_ID, First_Seen_At, Last_Seen_At, Computer_Name, Domain, Manufacturer, Computer_Model, System_UUID, Baseboard_Manufacturer, Baseboard_Model, Baseboard_Serial, Windows_Product_Name, Windows_Version, Windows_Build, Windows_Architecture, Windows_License_Status, Windows_License_Channel, Windows_Partial_Key, Office_Installed, Office_Product_Summary, Office_License_Summary, Inventory_Source, Last_Scan_ID, Notes, Schema_Version`
- ScanHistory: `Scan_ID, Device_ID, Scanned_At, Computer_Name, Windows_License_Status, Windows_Partial_Key, Office_License_Count, Office_License_Summary, Hardware_Summary, Sync_Status, Client_Version, Schema_Version`
- Licenses: `License_Record_ID, Scan_ID, Device_ID, Platform, Product_Name, Product_ID, SKU_ID, License_Name, License_Description, License_Status, Error_Code, Partial_Product_Key, Full_Key_Available, Full_Key_Source, Full_Key_Match_Status, Key_Export_Consent, Detected_At`
- SyncEvents: `Request_ID, Device_ID, Received_At, Decision, Row_Ref, Error_Code, Schema_Version`

`getHeaderMap_` returns a name→0-based index map from row 1; any write target missing a required header throws `Missing header: <name>`. `sanitizeCell_` prefixes `'` to strings starting with `=`, `+`, `-`, or `@`.

- [ ] **Step 2: Rewrite `doPost(e)`**

Order: parse JSON → validate `schemaVersion === 2`, non-blank `device.computerName`, non-blank `device.deviceId`, non-blank `scan.scanId` → check `secretPin` against `PropertiesService.getScriptProperties().getProperty('TM_PIN')` → `LockService.getScriptLock().waitLock(30000)` → resolve headers → find `Devices` rows by exact `Device_ID` → 0 = append, 1 = update that row, >1 = return `conflict` without writing → append `ScanHistory` always → append one `Licenses` row per `inventory.officeLicenses` entry and one per Windows candidate → append `SyncEvents` → `SpreadsheetApp.flush()` → release lock in `finally`. Return `{ requestId, deviceId, deviceAction, deviceRow, historyRow, licenseRowsWritten, schemaVersion, status }`. Never write to `Danh_Sach_May`, never log full keys or the PIN.

- [ ] **Step 3: Rewrite `onFormSubmitHandler`**

Form submissions append a `ScanHistory` row with `Device_ID = "UNRESOLVED:FORM"`, `Sync_Status = "unresolved"`, and the submitted values; they never call `upsertDevice_` and never touch `Devices`. Wrap the append in the same lock.

- [ ] **Step 4: Document deployment**

`app-scripts/README.md` lists: create `TM_PIN` script property, run `setupSchemaV2`, deploy as Web App, keep `Danh_Sach_May` read-only, rotate any previously exposed PIN, and run the 10-case acceptance matrix from spec §6.7, including "two PCs share hostname" and "two scans arrive concurrently".

- [ ] **Step 5: Verify statically**

Run: `node --check app-scripts/Windows&OfficeLicenseManagement`
Expected: no syntax error. If Node is unavailable, open the file in the Apps Script editor and confirm it saves without errors.

- [ ] **Step 6: Commit**

```bash
git add "app-scripts/Windows&OfficeLicenseManagement" app-scripts/README.md
git commit -m "feat(sheets): add schema v2 upsert, history and license tabs with locking"
```

---

### Task 10: Legacy Sheet migration (dry-run)

**Files:**
- Modify: `app-scripts/Windows&OfficeLicenseManagement`
- Modify: `app-scripts/README.md`

**Interfaces:**
- Consumes: `setupSchemaV2`, `getHeaderMap_`, `sanitizeCell_`.
- Produces: `migrateLegacyRows(dryRun)` returning `{ scanned, mapped, skipped, duplicateDeviceIds, conflicts }`.

- [ ] **Step 1: Implement the migration**

Read `Danh_Sach_May` headers by name (never by fixed index), map to the v2 shapes, and derive `Device_ID` from `UUID_Mainboard` when valid, else from `Serial_Mainboard|Model_Mainboard` (`HW:` hash with `Utilities.computeDigest`), else `LEGACY:<row-number>` flagged unresolved. `dryRun = true` (default) writes nothing and returns the report; `dryRun = false` writes `Devices` and `ScanHistory` only after the report shows zero duplicate `Device_ID` conflicts. Never modify, rename, reorder, or clear `Danh_Sach_May`.

- [ ] **Step 2: Document and dry-run**

Add to `app-scripts/README.md`: make a spreadsheet copy and XLSX export first, run `migrateLegacyRows(true)`, review `duplicateDeviceIds` and `conflicts`, then run `migrateLegacyRows(false)`, then switch the client to schema v2, keep the old tab read-only for rollback.

Run `migrateLegacyRows(true)` in the Apps Script editor against the spreadsheet copy and confirm it reports counts with no writes.

- [ ] **Step 3: Commit**

```bash
git add "app-scripts/Windows&OfficeLicenseManagement" app-scripts/README.md
git commit -m "feat(sheets): add dry-run migration from legacy inventory tab"
```

---

### Task 11: Docs, version, and release verification

**Files:**
- Modify: `README.md`
- Modify: `docs/README.vi.md`
- Modify: `docs/TM-WinCare-Architecture-v1.2.md` (add a v1.3 section pointer only)

**Interfaces:**
- Consumes: all previous tasks.
- Produces: user-facing docs matching the shipped behaviour.

- [ ] **Step 1: Update feature documentation**

README: add module `[13] Windows Update Management` with the mode list and the "never in default profiles" warning; state that full keys are masked by default and full-key export/Sheets sync is opt-in; state that Office full-key recovery is best-effort; state that standalone removal is now exposed. Mirror the same points in `docs/README.vi.md`. Do not include real keys, PINs, or the deployed Web App URL.

- [ ] **Step 2: Verify the stable entry point text is unchanged**

Run: `Select-String -Path README.md -Pattern "dist/Check-License.ps1 \| iex"`
Expected: the documented command is still exactly `irm https://raw.githubusercontent.com/tuanmjnh/tm-win-care/main/dist/Check-License.ps1 | iex`.

- [ ] **Step 3: Final build and full test run**

Run: `powershell -NoProfile -ExecutionPolicy Bypass -File scripts/build.ps1`
Run: `powershell -NoProfile -ExecutionPolicy Bypass -File tests/Unit/CoreTests.ps1`
Run: `powershell -NoProfile -ExecutionPolicy Bypass -File tests/Unit/ModuleTests.ps1`
Run: `powershell -NoProfile -ExecutionPolicy Bypass -File tests/Unit/LicenseTests.ps1`
Run: `powershell -NoProfile -ExecutionPolicy Bypass -File tests/Unit/UpdateManagerTests.ps1`
Expected: build succeeds and every suite exits 0.

- [ ] **Step 4: Manual Windows 10/11 smoke checklist**

On both editions: audit shows read-only values; recommended mode applies and verifies; restore returns the exact pre-change values; advanced disable is refused without admin and on a domain-joined machine; Office removal refuses a duplicate suffix; a second scan of the same PC updates one device row and adds one history row.

- [ ] **Step 5: Commit**

```bash
git add README.md docs/README.vi.md docs/TM-WinCare-Architecture-v1.2.md
git commit -m "docs: document update manager, license privacy and schema v2"
```

---

## Self-Review

- **Spec coverage:** §3 update manager → Tasks 6–8; §4 license model/privacy → Tasks 1–4; §5 removal/standalone menu → Tasks 4–5; §6 Sheets v2/migration/tests → Tasks 9–10; §7 P0–P2 → Tasks 1–5, 8–10; §8 roadmap → task order; §9 decisions → encoded in constraints; §10 Apps Script review → Tasks 9–10.
- **Type consistency:** `DeviceId`/`deviceId`, `PartialProductKey`/`OfficePartialProductKey`, `FullKeyMatchStatus`, `NoAutoUpdate`/`AUOptions`, `WU_*` task IDs are used consistently across tasks.
- **Review Focus mapping:** ambiguity → Task 2; placeholder identity → Tasks 1, 9; hostname/rename → Tasks 3, 9, 10; irm/non-admin → Tasks 4, 8; managed update policy → Tasks 6–7.
- **Known limits:** GAS has no local runtime test; Task 9/10 rely on editor syntax check plus the manual matrix, which is stated in the plan.
