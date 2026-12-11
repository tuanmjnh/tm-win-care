# TM-WinCare – Windows Optimization & Maintenance Toolkit

[![GitHub Release](https://img.shields.io/github/v/release/tuanmjnh/tm-win-care?style=flat-square&color=blue)](https://github.com/tuanmjnh/tm-win-care/releases)
[![License: MIT](https://img.shields.io/badge/License-MIT-green.svg?style=flat-square)](LICENSE)
[![Platform](https://img.shields.io/badge/Platform-Windows%2010%20%7C%2011-0078D6?style=flat-square&logo=windows)](https://microsoft.com/windows)

> **Language / Ngôn ngữ:** **English (Default)** | [🇻🇳 Tiếng Việt (Tài liệu hướng dẫn Tiếng Việt)](docs/README.vi.md)  
> **Platform Target:** **Windows 10** and **Windows 11** (Home / Pro / Enterprise)  
> **Version:** **1.4.0** | **Safe by Default • Zero Dependencies • Offline Capable**

TM-WinCare is an open-source, zero-dependency console toolkit designed for IT administrators, power users, and developers. It streamlines Windows post-installation setup, safe performance tuning, automated system repairs, LAN networking diagnostics, printer troubleshooting, and local AI/developer cache management.

---

## ⚡ Quick Start & Execution Methods

### Method 1: PowerShell Online One-Liner ❤️ (Recommended)

Run directly from Windows PowerShell without downloading or extracting any files. Open PowerShell (as Administrator) and paste:

#### 🔹 1. Launch the Full TM-WinCare Toolkit (All 13 Modules):
```powershell
irm https://raw.githubusercontent.com/tuanmjnh/tm-win-care/main/get.ps1 | iex
```

*Direct single-file script URL:*
```powershell
irm https://raw.githubusercontent.com/tuanmjnh/tm-win-care/main/dist/TM-WinCare-AIO.ps1 | iex
```

*DNS/ISP Bypassing Fallback (using Cloudflare 1.1.1.1 DoH):*
```powershell
iex (curl.exe -s --doh-url https://1.1.1.1/dns-query https://raw.githubusercontent.com/tuanmjnh/tm-win-care/main/dist/TM-WinCare-AIO.ps1 | Out-String)
```

#### 🔹 2. Fast Launch: Windows & Office License & IT Inventory Tool:
Scans Windows and Office licence state with product keys masked by default (full keys only after an explicit `Y` + `FULL` confirmation), reads motherboard serial and UUID, and syncs to Google Sheets or Form:
```powershell
irm https://raw.githubusercontent.com/tuanmjnh/tm-win-care/main/dist/Check-License.ps1 | iex
```

*DNS/ISP Bypassing Fallback:*
```powershell
iex (curl.exe -s --doh-url https://1.1.1.1/dns-query https://raw.githubusercontent.com/tuanmjnh/tm-win-care/main/dist/Check-License.ps1 | Out-String)
```

---

### Method 2: Standalone Double-Click Executable (No Commands Needed)

Ideal for field technicians carrying tools on a USB drive:

1. Navigate to the **[Releases](https://github.com/tuanmjnh/tm-win-care/releases/latest)** page.
2. Download your preferred package:
   - **[`TM-WinCare-AIO.cmd`](https://github.com/tuanmjnh/tm-win-care/releases/latest/download/TM-WinCare-AIO.cmd)**: Single-file launcher. Automatically requests elevation and runs the full toolkit.
   - **[`Check-License.cmd`](https://github.com/tuanmjnh/tm-win-care/releases/latest/download/Check-License.cmd)**: Standalone 1-click license decoder & IT inventory synchronizer.
   - **[`TM-WinCare-v1.4.0-Portable.zip`](https://github.com/tuanmjnh/tm-win-care/releases/latest/download/TM-WinCare-v1.4.0-Portable.zip)**: Full offline portable archive with modular code and catalog data.
3. Double-click `TM-WinCare-AIO.cmd` to start.

---

### Method 3: Clone from Source (Offline & Developers)

```powershell
git clone https://github.com/tuanmjnh/tm-win-care.git
cd tm-win-care
.\Start.cmd
```

---

## 🛡️ Core Design Principles

- **Safe by Default**: Inspect and audit first before applying changes.
- **No Blind De-bloating**: Never breaks Windows Defender, Windows Firewall, Tamper Protection, or Windows Update.
- **Explain & Confirm**: Clear explanations and risk ratings before modifying system state.
- **Automatic State Backups & Rollback**: Registry modifications and service states are automatically snapshotted in `Backups/` before applying optimizations.
- **No Hardcoded Credentials**: Passwords for local accounts (e.g. Scan-to-folder accounts) are read using `-AsSecureString` and never stored in plain text or logs.
- **AI & Developer Environment Safety**: Distinguishes between disposable caches (pip, uv, npm, Docker buildkit) and critical assets (Ollama weights, Hugging Face models, WSL virtual disks, and project source code).

---

## 📋 Toolkit Modules Overview

```text
=========================================================
                 TM-WINDOWS TOOLKIT                      
      Windows Optimization & Maintenance Toolkit         
=========================================================
  Operating System: Windows 11 Build 26100 | Privilege: [ADMIN]
---------------------------------------------------------
  [ 1] Dashboard / System Information
  [ 2] Windows Post-Install & Product Activation
  [ 3] Chế Độ Auto: Tự Động Tối Ưu Toàn Bộ Hệ Thống (Auto Optimize)
  [ 4] Disk & System Maintenance
  [ 5] Windows Repair (SFC / DISM / CHKDSK)
  [ 6] Network & LAN Support
  [ 7] Printer & Spooler Support
  [ 8] AI & Developer Environment Cleanup
  [ 9] Privacy, Notifications & Copilot
  [10] Accounts & Access Management
  [11] Quick Diagnostic Commands
  [12] Backup & State Restore
  [13] Windows Update Management
  [ 0] Exit
=========================================================
```

### Module Highlights:
1. **Dashboard**: Complete hardware and OS inspection (CPU, RAM, storage, IP, Spooler, Defender).
2. **Post-Install & Activation**: Hostname renaming, File Explorer view options, missing driver diagnostics, genuine Windows & Office 25-character Product Key activation (`slmgr.vbs` & `ospp.vbs`), and IT inventory management.
3. **Auto Optimize (Full Auto Care)**: 1-Click All-In-One Full System Auto Optimization pipeline (Temp & junk cleanup, Windows Update cache purge, dev caches, visual responsiveness tuning, lockscreen tips disable, SSD ReTrim, DNS flush, WinSxS component cleanup) plus custom profiles (Balanced, Desktop Performance, Low Resource/HDD, Laptop).
4. **Disk Maintenance**: Logical volumes, SSD Re-Trim, and CHKDSK modes (`/scan`, `/f`, `/r`).
5. **System Repair**: Sequential DISM Component Store repair (`/RestoreHealth`) followed by SFC (`/scannow`).
6. **Network Support**: IP overview, DNS flushing, DHCP renew, TCP port testing (SMB 445, RAW 9100), and SMB configuration review.
7. **Printer Support**: Print Spooler restart, stuck queue clearing, network UNC diagnostics, Scan-to-folder account generator, and Local Port creation wizard.
8. **AI & Developer Cleanup**: Purge pip, uv, npm caches, prune pnpm store, inspect Ollama LLM models, Docker builder pruning, and IDE logs.
9. **Privacy & Components**: Toggle Copilot button, taskbar widgets, and disable promotional suggestions.
10. **Accounts**: Local user inventory, user management, and Credential Manager shortcuts.
11. **Quick Commands**: Fast launcher for 20+ Windows diagnostic applets (devmgmt, diskmgmt, perfmon, ncpa, etc.).
12. **Backup & Restore**: View snapshot manifests and perform 1-click state rollback.
13. **Windows Update Management**: Read-only audit of update policies, services (`wuauserv`, `BITS`, `UsoSvc`) and scheduled tasks, plus named modes: **[4] Recommended Update Configuration** (writes `AUOptions=4` / `NoAutoUpdate=0`, keeping automatic security updates on), **[5] Disable Automatic Updates (Advanced)** (policy-only: `NoAutoUpdate=1` / `AUOptions=1`), **[6] Disable Windows Update (Temporary / High Risk)** (stops and disables the three services and four update tasks) and **[7] Restore Windows Update Defaults** (rolls back the newest `WU_*` snapshot and verifies it). Pause only opens Windows Settings — TM-WinCare writes no pause values. Modes **[4]–[6]** require admin and are refused when update state is centrally managed (domain-joined, WSUS, MDM or Group Policy); **[7] Restore is the escape hatch and always runs** (admin still required), so a managed machine can still be rolled back. The update modes never delete an update component, service binary or file; the separate Auto Care Windows Update cache purge only clears downloaded update files under `SoftwareDistribution\Download` and asks for its own confirmation. **Windows Update disabling is never part of the default or safe optimization profiles.**

---

## 🔑 Fast License & IT Inventory Feature (`Check_License_Pro`)

A dedicated utility tailored for IT technicians deploying or auditing company workstations:
- Scans Windows licence state plus Motherboard UUID, Model and Serial Number via CIM, and collects Windows and Office licence records from the Registry, `DigitalProductId`, `BackupProductKey`, and the OEM key Windows exposes at `HKLM\SOFTWARE\Microsoft\Windows NT\CurrentVersion\SoftwareProtectionPlatform\OA3xOriginalProductKey` (that value is populated from the firmware MSDM table when present; the tool reads the registry value, not the firmware).
- **Full product keys are masked by default** (`*****-*****-*****-*****-XXXXX`). Printing or exporting full keys is opt-in: each flow asks for `Y` and then requires the literal word `FULL`. The Sheets payload also carries a full-key option that is off unless a caller explicitly turns it on — the shipped client never does, so synced rows stay masked.
- **Office full-key recovery is best-effort.** Office publishes only the last five characters of its keys, so a full key is attached only when exactly one recovered key matches that suffix. Two licences sharing a suffix are reported as `Ambiguous` and never auto-resolved; no full key is guessed.
- Device identity is a **device ID, not the hostname**: the system UUID, else a SHA-256 hash of board serial + manufacturer + model, else a persistent local GUID. Renaming a PC keeps the same row; two PCs sharing a hostname stay two rows.
- Exports records to **CSV** (one row per licence record), **TXT**, and **JSON**.
- **Syncs to Google Sheets with schema v2** — four tabs (`Devices`, `ScanHistory`, `Licenses`, `SyncEvents`), one device row per machine and one history row per scan — or opens prefilled **Google Forms**.

### Standalone, verified removal
Key removal is no longer a fire-and-forget `slmgr` / `ospp` call:
- **Windows**: `slmgr /upk` + `/cpky`, then the licensing store is re-read and the operation is reported as failed if a partial key or an activated licence still remains. Removal never claims that `/upk` erases an OEM firmware key or a digital entitlement — both survive it, and the UI says so. `Verify-WindowsUninstall` therefore still reports failure when a digital entitlement or OEM key keeps `LicenseStatus = 1`; that is expected, not a broken removal.
- **Office**: `ospp /unpkey` only supports the last five characters, so a suffix shared by two licences is refused instead of risking the wrong key. Success is verified against the licence store, not the command's own message.

### Google Sheets endpoint, deployment and migration
The Apps Script web app writes schema v2 into the four tabs above and keeps the legacy `Danh_Sach_May` tab read-only as a rollback copy. Deployment steps, the operator notes, the response-status table and the one-time `migrateLegacyRows` runbook live in [`app-scripts/README.md`](app-scripts/README.md).

---

## 🛠️ Project Structure

```
tm-win-care/
├── config/              # Application settings (app.json)
├── data/                # JSON catalogs (quick-commands, profiles, cleanup targets)
├── dist/                # Packaged distribution files (AIO scripts, ZIP)
├── app-scripts/         # Google Apps Script schema-v2 endpoint + migration runbook
├── docs/                # Architecture specifications & Vietnamese documentation
│   ├── README.vi.md     # Tài liệu Tiếng Việt
│   └── TM-WinCare-Architecture-v1.2.md
├── scripts/             # Build and packaging script (build.ps1)
├── src/
│   ├── Core/            # Bootstrap, Logger, Admin, Backup, Restore, Menu
│   ├── UI/              # Colors, Tables, Prompts
│   ├── Modules/         # 13 functional toolkit modules
│   └── Main.ps1         # Application entry point
├── tests/Unit/          # Automated test suite (CoreTests, ModuleTests, LicenseTests, UpdateManagerTests)
├── Start.cmd            # Offline Windows batch launcher
├── get.ps1              # Online bootstrap launcher
└── README.md            # Primary documentation (English)
```

---

## 🧪 Testing & Verification

Run the built-in automated test suites (expected 7 / 13 / 19 / 9 assertions):
```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\tests\Unit\CoreTests.ps1
powershell -NoProfile -ExecutionPolicy Bypass -File .\tests\Unit\ModuleTests.ps1
powershell -NoProfile -ExecutionPolicy Bypass -File .\tests\Unit\LicenseTests.ps1
powershell -NoProfile -ExecutionPolicy Bypass -File .\tests\Unit\UpdateManagerTests.ps1
```

### Manual verification still required
The automated suites never touch live state: they do not apply Windows Update policies, change service start modes, remove a licence, or write to a real sheet. Before a release, run [`docs/manual-smoke-checklist.md`](docs/manual-smoke-checklist.md) on a real Windows 10 and a real Windows 11 machine.

---

## 📄 License

This project is licensed under the [MIT License](LICENSE).
