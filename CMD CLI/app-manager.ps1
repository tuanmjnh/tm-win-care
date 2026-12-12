<#
.SYNOPSIS
  App Manager: quản lý và chạy các project trong D:\Applications ở 3 mode BUILD (biên dịch), DEV và PROD (chạy bản đã build ổn định).

.DESCRIPTION
  Quét project độ sâu 1-2 cấp, nhận diện theo thứ tự:
    1) app-runner.json (name, defaultMode, port, build{cmd,args,cwd}, dev{cmd,args,cwd}, prod{cmd,args,cwd}, env, enabled, showWindow)
    2) Rust: .exe trong target\release\ (prod), cargo build --release (build), cargo run / cargo watch (dev)
    3) Node: .output\server\index.mjs -> dist\index.js -> dist\main.js -> build\index.js hoặc script "start" (prod),
             script "build" (build, biên dịch chờ xong), script "dev:local" nếu có nếu không là "dev" qua pnpm/bun/yarn/npm (dev)
  Cấu hình lưu ở apps-registry.json cùng thư mục. PID lưu ở running-pids.json.
  Log ở logs\<tên>-<mode>.log (và .err.log khi chạy ẩn).

  Chế độ cửa sổ: đặt "showWindow" = true trong registry thì app mở cửa sổ console riêng
  (output hiện trực tiếp, vẫn ghi vào log). Mặc định false = chạy ẩn như trước.
  Dùng phím "w <STT>" trong menu để bật/tắt, hoặc -ShowWindow / -HiddenWindow trên dòng lệnh.

  Ngôn ngữ giao diện: Tiếng Việt (mặc định) hoặc English. Đổi bằng phím "lang" trong menu
  (lang = đảo VI/EN, lang vi = Tiếng Việt, lang en = English), hoặc -Lang vi|en,
  hoặc biến môi trường APP_MANAGER_LANG. Lựa chọn được lưu trong registry (language: vi|en).

  Lệnh trong menu:
    <STT>      Bật/Tắt theo defaultMode        p <STT>  Chạy PROD (bản đã build, ổn định)
    b <STT>    BUILD (biên dịch, chờ xong)     d <STT>  Chạy DEV (ưu tiên dev:local)
    k <STT>    Kill app                        ka         Kill tất cả
    l <STT>    Xem log (thêm b/d/p để chọn mode)
    t <STT>    Restart                         w <STT>  Bật/Tắt cửa sổ console
    r          Quét lại (Rescan)               lang     Đổi VI/EN (lang vi | lang en)
    0 / q      Thoát (app chạy ngầm vẫn chạy tiếp)

.EXAMPLE
  .\app-manager.cmd                          Mở menu
  .\app-manager.cmd -List                    Xem bảng trạng thái
  .\app-manager.cmd -Rescan                  Quét lại từ thư mục
  .\app-manager.cmd -Start tm-hub -Mode dev
  .\app-manager.cmd -Start tm-hub -Mode prod -ShowWindow
  .\app-manager.cmd -Start tm-hub -Mode build
  .\app-manager.cmd -Stop tm-hub -Force
  .\app-manager.cmd -KillAll -Force
  .\app-manager.cmd -Lang en -List
  .\app-manager.cmd -Lang vi -List
#>
[CmdletBinding()]
param(
    [string]$Root = 'D:\Applications',
    [switch]$List,
    [switch]$Rescan,
    [string]$Start = '',
    [string]$Stop = '',
    [string]$Restart = '',
    [string]$Log = '',
    [int]$KillPid = 0,
    [switch]$KillAll,
    [string]$Mode = '',
    [switch]$Force,
    [switch]$ShowWindow,
    [switch]$HiddenWindow,
    [string]$Lang = ''
)

$ErrorActionPreference = 'SilentlyContinue'
$ScriptDir    = Split-Path -Parent $MyInvocation.MyCommand.Path
$RegistryFile = Join-Path $ScriptDir 'apps-registry.json'
$StateFile    = Join-Path $ScriptDir 'running-pids.json'
$LogDir       = Join-Path $ScriptDir 'logs'
$SkipNames    = @('tm-win-care','node_modules','.git','.svn','.hg','target','.output','.nuxt','.next','dist','build','vendor','__pycache__','.venv','venv')

# ------------------------------------------------------------------ ngôn ngữ (VI/EN)
$Script:Strings = @{
    vi = @{
        appTitle        = 'APP MANAGER'
        helpLine        = '<số>: Bật/Tắt | b <số>: Build (biên dịch) | d <số>: Dev (ưu tiên dev:local) | p <số>: Prod (chạy bản đã build) | k <số>: Kill | ka: Kill tất cả | l <số>: Xem log | t <số>: Restart | w <số>: Bật/Tắt cửa sổ | r: Quét lại | lang: Đổi VI/EN (lang vi/lang en) | 0/q: Thoát'
        colStt          = 'STT'
        colStatus       = 'TRẠNG THÁI'
        colMode         = 'MODE'
        colName         = 'TÊN PROJECT'
        colStack        = 'STACK'
        colPid          = 'PID'
        colPort         = 'PORT'
        colRam          = 'RAM (MB)'
        running         = 'RUNNING'
        stopped         = 'STOPPED'
        listTitle       = '=== App Manager - {0} : {1} app đang hiển thị ==='
        rescanTitle     = '=== Đã quét lại {0} : tìm thấy {1} app (hiển thị {2}, tắt trong registry: {3}) ==='
        rescanDone      = 'Đã quét lại: tìm thấy {0} app, đang hiển thị {1}. Giữ nguyên port/env/showWindow/defaultMode bạn đã sửa.'
        notFound        = "[LỖI] Không tìm thấy app '{0}'. Dùng -List để xem danh sách."
        ambiguous       = "Tên '{0}' trùng với nhiều app. Hãy dùng số thứ tự hoặc tên đầy đủ."
        outOfRange      = '[!] Số {0} nằm ngoài danh sách (1-{1}).'
        needIndex       = '[!] Chưa chọn đúng số app. Ví dụ: {0} 1'
        invalidCmd      = '[!] Lệnh không hợp lệ. Dùng số, b/d/p/k/l/t/w <số>, ka, r, lang hoặc 0.'
        enterCmd        = 'Nhập lệnh'
        backToMenu      = 'Nhấn Enter để quay lại menu...'
        langSet         = 'Ngôn ngữ giao diện: Tiếng Việt'
        langInvalid     = "[CẢNH BÁO] Ngôn ngữ '{0}' không hỗ trợ, giữ ngôn ngữ hiện tại."
        windowOn        = "App '{0}' sẽ MỞ cửa sổ console khi chạy."
        windowOff       = "App '{0}' sẽ chạy ẨN (hidden) khi chạy."
        windowNextRun   = 'Thay đổi có hiệu lực ở lần chạy tiếp theo (app đang chạy không bị ảnh hưởng).'
        windowFootnote  = 'Cột STACK có thêm (W) = app đó sẽ mở cửa sổ console khi chạy.'
        starting        = 'Đang chạy: {0}'
        workDir         = 'Thư mục làm việc: {0}'
        logFile         = 'Log: {0}'
        visibleNote     = 'Đang mở cửa sổ console riêng cho app. Output hiện trực tiếp trong cửa sổ đó và vẫn ghi vào log.'
        windowClosePrompt = 'Nhấn Enter để đóng cửa sổ này (app vẫn chạy ngầm, dùng manager để kill)'
        startFailed     = '[LỖI] Không chạy được tiến trình: {0}'
        langInvalidMenu = "[CẢNH BÁO] Ngôn ngữ '{0}' không hỗ trợ. Dùng 'lang vi' hoặc 'lang en'."
        startedOk       = "[OK] Đã chạy '{0}' [{1}], PID = {2}"
        startDead       = '[LỖI] Tiến trình đã dừng ngay. Xem log lỗi:'
        startDeadWindow = '[LỖI] Cửa sổ app đã đóng ngay. Kiểm tra lại lệnh chạy trong apps-registry.json.'
        noConfigMode    = "Project chưa có cấu hình cho mode {0}. Hãy sửa apps-registry.json hoặc thêm app-runner.json ở gốc project."
        alreadyRunning  = "[CẢNH BÁO] '{0}' đang chạy ở mode {1} (PID {2}). Dùng lệnh mode khác (b/d/p) để chuyển đổi, hoặc k {3} để dừng."
        switching       = "[{0} -> {1}] '{2}' đang chạy {3}, sẽ dừng sạch trước khi chạy {4}."
        noNode          = '[LỖI] Không tìm thấy node trong PATH. Cài Node.js hoặc sửa cmd trong apps-registry.json.'
        fileNotFound    = '[LỖI] Không tìm thấy file chạy: {0}'
        willKill        = 'Sẽ kill các PID: {0} (cả cây tiến trình con)'
        confirmStop     = "Xác nhận dừng app '{0}'?"
        confirmKillAll  = 'Kill tất cả {0} app đang chạy?'
        confirmKillPid  = 'Xác nhận kill PID {0}?'
        cancelled       = 'Đã hủy.'
        notRunning      = "'{0}' đang STOPPED, không có gì để dừng."
        stoppedOk       = "Đã dừng '{0}'."
        noRunning       = 'Không có app nào đang chạy (trong danh sách quản lý).'
        killPidWarn     = '[CẢNH BÁO] PID {0} = {1} sẽ bị kill cả cây tiến trình con.'
        killPidMissing  = '[LỖI] PID {0} không tồn tại.'
        killPidOk       = '[OK] Đã kill PID {0}.'
        skipSelfPid     = '[BỎ QUA] Không kill PID của chính manager.'
        noLog           = "Chưa có log cho '{0}' [{1}]. Hãy chạy app trước."
        logTail         = '--- Log ({0}) - mode {1} - {2} dòng cuối ---'
        logErrTail      = '--- Log lỗi ({0}) - mode {1} - {2} dòng cuối ---'
        logFollowHint   = 'Đang theo dõi log trực tiếp... Nhấn Ctrl+C để quay lại menu (app vẫn chạy ngầm).'
        runnerInvalid   = '[CẢNH BÁO] app-runner.json của {0} lỗi định dạng, dùng nhận diện tự động: {1}'
        building        = 'Đang build: {0}'
        buildOk         = "[OK] Build xong '{0}'."
        buildFail       = '[LỖI] Build thất bại, mã thoát {0}. Xem log: {1}'
        prodHint        = "Dùng 'p <số>' để chạy bản đã build ổn định (PROD)."
    }
    en = @{
        appTitle        = 'APP MANAGER'
        helpLine        = '<no>: Toggle | b <no>: Build (compile) | d <no>: Dev (prefers dev:local) | p <no>: Prod (run built app) | k <no>: Kill | ka: Kill all | l <no>: View log | t <no>: Restart | w <no>: Toggle console window | r: Rescan | lang: Toggle VI/EN (lang vi/lang en) | 0/q: Exit'
        colStt          = 'NO'
        colStatus       = 'STATUS'
        colMode         = 'MODE'
        colName         = 'PROJECT NAME'
        colStack        = 'STACK'
        colPid          = 'PID'
        colPort         = 'PORT'
        colRam          = 'RAM (MB)'
        running         = 'RUNNING'
        stopped         = 'STOPPED'
        listTitle       = '=== App Manager - {0} : {1} apps shown ==='
        rescanTitle     = '=== Rescanned {0} : found {1} apps (shown {2}, disabled in registry: {3}) ==='
        rescanDone      = 'Rescan done: found {0} apps, showing {1}. Your edits to port/env/showWindow/defaultMode are kept.'
        notFound        = "[ERROR] App '{0}' not found. Use -List to see the list."
        ambiguous       = "Name '{0}' matches several apps. Use the number or the full name."
        outOfRange      = '[!] Number {0} is out of range (1-{1}).'
        needIndex       = '[!] No valid app number. Example: {0} 1'
        invalidCmd      = '[!] Invalid command. Use a number, b/d/p/k/l/t/w <no>, ka, r, lang or 0.'
        enterCmd        = 'Enter command'
        backToMenu      = 'Press Enter to return to the menu...'
        langSet         = 'Interface language: English'
        langInvalid     = "[WARNING] Language '{0}' is not supported, keeping the current language."
        windowOn        = "App '{0}' will OPEN a console window when started."
        windowOff       = "App '{0}' will run HIDDEN when started."
        windowNextRun   = 'The change applies from the next start (a running app is not affected).'
        windowFootnote  = 'STACK column shows (W) = that app opens a console window when started.'
        starting        = 'Starting: {0}'
        workDir         = 'Working directory: {0}'
        logFile         = 'Log: {0}'
        visibleNote     = 'Opening a separate console window for the app. Output shows live in that window and is still written to the log.'
        windowClosePrompt = 'Press Enter to close this window (the app keeps running in the background, use the manager to kill it)'
        startFailed     = '[ERROR] Could not start the process: {0}'
        langInvalidMenu = "[WARNING] Language '{0}' is not supported. Use 'lang vi' or 'lang en'."
        startedOk       = "[OK] Started '{0}' [{1}], PID = {2}"
        startDead       = '[ERROR] The process stopped right away. See the error log:'
        startDeadWindow = '[ERROR] The app window closed right away. Check the run command in apps-registry.json.'
        noConfigMode    = 'This project has no config for mode {0}. Edit apps-registry.json or add app-runner.json in the project root.'
        alreadyRunning  = "[WARNING] '{0}' is running in mode {1} (PID {2}). Use another mode command (b/d/p) to switch, or k {3} to stop."
        switching       = "[{0} -> {1}] '{2}' is running {3}, it will be stopped cleanly before starting {4}."
        noNode          = '[ERROR] node was not found in PATH. Install Node.js or fix cmd in apps-registry.json.'
        fileNotFound    = '[ERROR] Run file not found: {0}'
        willKill        = 'will kill PIDs: {0} (the whole process tree)'
        confirmStop     = "Stop app '{0}'?"
        confirmKillAll  = 'Kill all {0} running apps?'
        confirmKillPid  = 'Kill PID {0}?'
        cancelled       = 'Cancelled.'
        notRunning      = "'{0}' is STOPPED, nothing to stop."
        stoppedOk       = "Stopped '{0}'."
        noRunning       = 'No app is running (in the managed list).'
        killPidWarn     = '[WARNING] PID {0} = {1} will be killed with its whole process tree.'
        killPidMissing  = '[ERROR] PID {0} does not exist.'
        killPidOk       = '[OK] Killed PID {0}.'
        skipSelfPid     = '[SKIP] Will not kill the manager PID itself.'
        noLog           = "No log yet for '{0}' [{1}]. Start the app first."
        logTail         = '--- Log ({0}) - mode {1} - last {2} lines ---'
        logErrTail      = '--- Error log ({0}) - mode {1} - last {2} lines ---'
        logFollowHint   = 'Following the log live... Press Ctrl+C to return to the menu (the app keeps running).'
        runnerInvalid   = '[WARNING] app-runner.json in {0} is malformed, falling back to auto-detection: {1}'
        building        = 'Building: {0}'
        buildOk         = "[OK] Build finished for '{0}'."
        buildFail       = '[ERROR] Build failed, exit code {0}. See log: {1}'
        prodHint        = "Use 'p <no>' to run the built stable app (PROD)."
    }
}

function T([string]$Key) {
    $v = $Script:Strings[$Script:Lang][$Key]
    if (-not $v) { $v = $Script:Strings['vi'][$Key] }
    return $v
}

function Resolve-RequestedLang {
    $want = ''
    # Lưu ý: biến tham số $Lang và $Script:Lang là CÙNG 1 biến trong PowerShell,
    # nên phải đọc giá trị -Lang gốc từ $Script:LangParamRaw (được chụp trước khi gán $Script:Lang).
    $raw = ''
    if ($script:LangParamRaw) { $raw = ([string]$script:LangParamRaw).Trim() }
    if ($raw) { $want = $raw }
    elseif ($env:APP_MANAGER_LANG) { $want = ([string]$env:APP_MANAGER_LANG).Trim() }
    if ($want) {
        $want = $want.ToLower()
        if ($want -in @('vi','vn','vietnamese')) { return 'vi' }
        if ($want -in @('en','english')) { return 'en' }
        Write-Host ((T 'langInvalid') -f $want) -ForegroundColor Yellow
        return $null
    }
    return $null
}

# ------------------------------------------------------------------ utils
function Get-Prop($Obj, [string]$Name, $Default) {
    if ($null -eq $Obj) { return $Default }
    $p = $Obj.PSObject.Properties[$Name]
    if ($null -eq $p -or $null -eq $p.Value) { return $Default }
    return $p.Value
}

function To-StringArray($Value) {
    $list = @()
    if ($null -eq $Value) { return $list }
    if ($Value -is [System.Array]) { foreach ($i in $Value) { $list += [string]$i } }
    else { $list += [string]$Value }
    return $list
}

function ConvertTo-EnvList($EnvObj) {
    $list = @()
    if ($null -eq $EnvObj) { return $list }
    if ($EnvObj -is [System.Array]) {
        foreach ($item in $EnvObj) {
            $text = [string]$item
            $i = $text.IndexOf('=')
            if ($i -gt 0) { $list += [PSCustomObject]@{ Name = $text.Substring(0, $i); Value = $text.Substring($i + 1) } }
            elseif ($item.Name) { $list += [PSCustomObject]@{ Name = [string]$item.Name; Value = [string]$item.Value } }
        }
    } else {
        foreach ($p in $EnvObj.PSObject.Properties) {
            $list += [PSCustomObject]@{ Name = $p.Name; Value = [string]$p.Value }
        }
    }
    return $list
}

function Get-DevPort([string]$ProjectPath) {
    # Dev port, in priority order: dev/dev:local script, dev:raw, nuxt.config devServer, tools/nuxt-dev.mjs, .env PORT
    try {
        $pkgPath2 = Join-Path $ProjectPath 'package.json'
        if (Test-Path $pkgPath2) {
            $pkg2 = Get-Content $pkgPath2 -Raw -Encoding UTF8 | ConvertFrom-Json
            foreach ($sn in @('dev:local', 'dev', 'dev:raw')) {
                $sv = $null
                if ($pkg2.scripts) { $sv = [string]$pkg2.scripts.$sn }
                if ($sv -match '--port[ =](\d+)') { return [int]$Matches[1] }
                if ($sv -match '(?:^|\s)-p\s+(\d+)') { return [int]$Matches[1] }
            }
        }
    } catch { }
    try {
        foreach ($cfgName in @('nuxt.config.ts', 'nuxt.config.js', 'nuxt.config.mjs')) {
            $cfgPath = Join-Path $ProjectPath $cfgName
            if (Test-Path $cfgPath) {
                $text = Get-Content $cfgPath -Raw -Encoding UTF8
                if ($text -match 'devServer\s*:\s*\{[^}]*?port\s*:\s*(\d+)') { return [int]$Matches[1] }
            }
        }
    } catch { }
    try {
        $devLauncher = Join-Path $ProjectPath 'tools\nuxt-dev.mjs'
        if (Test-Path $devLauncher) {
            $text = Get-Content $devLauncher -Raw -Encoding UTF8
            if ($text -match '--port[ ''" =,](\d+)') { return [int]$Matches[1] }
        }
    } catch { }
    $envFile = Join-Path $ProjectPath '.env'
    if (Test-Path $envFile) {
        foreach ($line in (Get-Content $envFile)) {
            if ($line -match '^\s*PORT\s*=\s*"?(\d+)"?\s*$') { return [int]$Matches[1] }
        }
    }
    return $null
}

function Get-ProdPort([string]$ProjectPath) {
    # Rule: prod port = dev port + 100 (e.g. dev 4000 -> prod 4100, dev 5005 -> prod 5105)
    $devPort = Get-DevPort $ProjectPath
    if ($null -eq $devPort) { return $null }
    $prodPort = $devPort + 100
    if ($prodPort -gt 65535) { return $null }
    return $prodPort
}

function Get-EnvPort([string]$ProjectPath) {
    # Kept for compatibility: now returns the prod port derived from the dev port (dev + 100)
    return (Get-ProdPort $ProjectPath)
}

function Get-SafeName([string]$Name) { return ($Name -replace '[\\/:*?"<>|]', '_') }

function Resolve-ProjectPath([string]$ProjectPath, [string]$MaybeRelative) {
    if ([string]::IsNullOrWhiteSpace($MaybeRelative)) { return $ProjectPath }
    if ([System.IO.Path]::IsPathRooted($MaybeRelative)) { return $MaybeRelative }
    return (Join-Path $ProjectPath $MaybeRelative)
}

function Test-PathUnder([string]$Path, [string]$RootPath) {
    if (-not $Path -or -not $RootPath) { return $false }
    $root = $RootPath.TrimEnd('\','/')
    if ($Path.Equals($root, [System.StringComparison]::OrdinalIgnoreCase)) { return $true }
    if ($Path.StartsWith($root, [System.StringComparison]::OrdinalIgnoreCase)) {
        $next = $Path.Substring($root.Length, 1)
        return ($next -eq '\' -or $next -eq '/')
    }
    return $false
}

function Test-ContainsPath([string]$Text, [string]$Path) {
    if (-not $Text -or -not $Path) { return $false }
    $idx = 0
    while ($true) {
        $idx = $Text.IndexOf($Path, $idx, [System.StringComparison]::OrdinalIgnoreCase)
        if ($idx -lt 0) { return $false }
        $after = $idx + $Path.Length
        if ($after -ge $Text.Length) { return $true }
        $c = $Text[$after]
        if ($c -in @('\','/','"',"'",' ', ';',':',')')) { return $true }
        $idx = $after
    }
}

function New-ModeCfg($Cmd, $ArgsArr, $Cwd, $Entry, $Source) {
    return [PSCustomObject]@{
        cmd    = [string]$Cmd
        args   = @(To-StringArray $ArgsArr)
        cwd    = [string]$Cwd
        entry  = [string]$Entry
        source = [string]$Source
    }
}

function New-App2($Key, $Name, $Stack, $ProjectPath, $DefaultMode, $Port, $Enabled, $ShowWindow, $EnvList, $BuildCfg, $DevCfg, $ProdCfg) {
    return [PSCustomObject]@{
        key         = $Key
        name        = $Name
        stack       = $Stack
        projectPath = $ProjectPath
        defaultMode = $DefaultMode
        port        = $Port
        enabled     = [bool]$Enabled
        showWindow  = [bool]$ShowWindow
        env         = @($EnvList)
        build       = $BuildCfg
        dev         = $DevCfg
        prod        = $ProdCfg
    }
}

function Normalize-ModeCfg($Cfg, [string]$ProjectPath) {
    if ($null -eq $Cfg) { return $null }
    $cmd = [string](Get-Prop $Cfg 'cmd' '')
    if (-not $cmd) { return $null }
    $cwdRaw = [string](Get-Prop $Cfg 'cwd' '')
    $cwd = Resolve-ProjectPath $ProjectPath $cwdRaw
    $entry = [string](Get-Prop $Cfg 'entry' '')
    if ($entry -and -not [System.IO.Path]::IsPathRooted($entry)) { $entry = Resolve-ProjectPath $ProjectPath $entry }
    return (New-ModeCfg $cmd (To-StringArray (Get-Prop $Cfg 'args' @())) $cwd $entry ([string](Get-Prop $Cfg 'source' '')))
}

function Test-IsCompileCfg($Cfg) {
    if ($null -eq $Cfg) { return $false }
    $cmdName = [System.IO.Path]::GetFileName([string]$Cfg.cmd).ToLower()
    $argList = @(To-StringArray $Cfg.args)
    if ($cmdName -match 'cargo' -and $argList.Count -gt 0 -and $argList[0] -eq 'build') { return $true }
    if ($cmdName -match '^(pnpm|npm|yarn|bun)(\.cmd|\.ps1|\.exe)?$' -and ($argList -contains 'build')) { return $true }
    return $false
}

function Resolve-DefaultMode([string]$Requested, $BuildCfg, $DevCfg, $ProdCfg) {
    $r = $Requested.Trim().ToLower()
    # Registry/runner cũ: defaultMode "build" nghĩa là chạy bản đã build -> prod (khi không có lệnh biên dịch riêng)
    if ($r -eq 'build' -and $ProdCfg -and -not $BuildCfg) { $r = 'prod' }
    if ($r -notin @('build','dev','prod')) {
        if ($ProdCfg) { return 'prod' }
        if ($DevCfg) { return 'dev' }
        return 'build'
    }
    if ($r -eq 'prod' -and -not $ProdCfg) { if ($DevCfg) { return 'dev' } else { return 'build' } }
    if ($r -eq 'dev' -and -not $DevCfg) { if ($ProdCfg) { return 'prod' } else { return 'build' } }
    if ($r -eq 'build' -and -not $BuildCfg) { if ($ProdCfg) { return 'prod' } else { return 'dev' } }
    return $r
}

function New-SynthesizedBuildCfg([string]$ProjectPath, [string]$Stack, $ProdCfg) {
    # Tự sinh lệnh biên dịch cho registry cũ (chưa có mode build riêng)
    $pkgPath = Join-Path $ProjectPath 'package.json'
    if (Test-Path $pkgPath) {
        try {
            $pkg = Get-Content $pkgPath -Raw -Encoding UTF8 | ConvertFrom-Json
            if ($pkg.scripts -and $pkg.scripts.PSObject.Properties.Name -contains 'build') {
                $pm = Get-PackageManager $ProjectPath
                return (New-ModeCfg $pm @('run','build') $ProjectPath '' 'package.json:scripts.build')
            }
        } catch { }
    }
    if ((Test-Path (Join-Path $ProjectPath 'Cargo.toml')) -or $Stack -eq 'Rust') {
        $bArgs = @('build','--release')
        $entry = ''
        if ($ProdCfg) {
            if ($ProdCfg.entry) { $entry = $ProdCfg.entry }
            elseif ($ProdCfg.cmd -match '\.exe$') { $entry = $ProdCfg.cmd }
            if ($entry) { $bArgs += @('--bin', [System.IO.Path]::GetFileNameWithoutExtension($entry)) }
        }
        return (New-ModeCfg 'cargo' $bArgs $ProjectPath '' 'Cargo.toml')
    }
    return $null
}

# ------------------------------------------------------------------ nhận diện project
function Test-IsProjectDir([string]$Path) {
    return ((Test-Path (Join-Path $Path 'package.json')) -or
            (Test-Path (Join-Path $Path 'Cargo.toml')) -or
            (Test-Path (Join-Path $Path 'app-runner.json')))
}

function Get-ProjectDirs {
    $dirs = @()
    foreach ($dir in (Get-ChildItem -Path $Root -Directory | Where-Object { -not $_.Name.StartsWith('.') -and $SkipNames -notcontains $_.Name } | Sort-Object Name)) {
        if (Test-IsProjectDir $dir.FullName) {
            $dirs += [PSCustomObject]@{ FullPath = $dir.FullName; RelName = $dir.Name }
            continue
        }
        foreach ($sub in (Get-ChildItem -Path $dir.FullName -Directory | Where-Object { -not $_.Name.StartsWith('.') -and $SkipNames -notcontains $_.Name } | Sort-Object Name)) {
            if (Test-IsProjectDir $sub.FullName) {
                $dirs += [PSCustomObject]@{ FullPath = $sub.FullName; RelName = "$($dir.Name)/$($sub.Name)" }
            }
        }
    }
    return $dirs
}

function Get-PackageManager([string]$Path) {
    if (Test-Path (Join-Path $Path 'pnpm-lock.yaml')) { return 'pnpm' }
    if ((Test-Path (Join-Path $Path 'bun.lock')) -or (Test-Path (Join-Path $Path 'bun.lockb'))) { return 'bun' }
    if (Test-Path (Join-Path $Path 'yarn.lock')) { return 'yarn' }
    if (Test-Path (Join-Path $Path 'package-lock.json')) { return 'npm' }
    if (Get-Command pnpm -ErrorAction SilentlyContinue) { return 'pnpm' }
    if (Get-Command bun -ErrorAction SilentlyContinue) { return 'bun' }
    return 'npm'
}

function Get-AppsFromRunner($Dir) {
    $runnerPath = Join-Path $Dir.FullPath 'app-runner.json'
    if (-not (Test-Path $runnerPath)) { return $null }
    try {
        $cfg = Get-Content $runnerPath -Raw -Encoding UTF8 | ConvertFrom-Json
    } catch {
        Write-Host ((T 'runnerInvalid') -f $Dir.RelName, $_.Exception.Message) -ForegroundColor Yellow
        return $null
    }
    $buildCfg = Normalize-ModeCfg (Get-Prop $cfg 'build' $null) $Dir.FullPath
    $devCfg   = Normalize-ModeCfg (Get-Prop $cfg 'dev' $null) $Dir.FullPath
    $prodCfg  = Normalize-ModeCfg (Get-Prop $cfg 'prod' $null) $Dir.FullPath
    # Old flat format {cmd,args,cwd,port}: treat as prod (chạy bản đã build)
    if ($null -eq $prodCfg -and (Get-Prop $cfg 'cmd' '')) {
        $flatArgs = To-StringArray (Get-Prop $cfg 'args' @())
        $entry = ''
        foreach ($a in $flatArgs) { if ($a -match '\.(mjs|js|cjs|exe)$') { $entry = Resolve-ProjectPath $Dir.FullPath $a; break } }
        $prodCfg = New-ModeCfg ([string]$cfg.cmd) $flatArgs (Resolve-ProjectPath $Dir.FullPath ([string](Get-Prop $cfg 'cwd' ''))) $entry 'app-runner.json'
    }
    # Runner cũ: "build" từng là lệnh chạy bản đã build -> chuyển sang prod nếu không phải lệnh biên dịch
    if ($null -eq $prodCfg -and $buildCfg -and -not (Test-IsCompileCfg $buildCfg)) { $prodCfg = $buildCfg; $buildCfg = $null }
    if ($null -eq $buildCfg -and $null -eq $devCfg -and $null -eq $prodCfg) { return $null }

    $name = [string](Get-Prop $cfg 'name' $Dir.RelName)
    $stack = 'Custom'
    $probe = ''
    if ($prodCfg) { $probe = $prodCfg.cmd } elseif ($devCfg) { $probe = $devCfg.cmd } elseif ($buildCfg) { $probe = $buildCfg.cmd }
    if ($probe -match 'node|bun|deno|pnpm|npm|yarn') { $stack = 'Node' }
    elseif ($probe -match 'cargo|\.exe$') { $stack = 'Rust' }

    foreach ($mc in @($buildCfg, $devCfg, $prodCfg)) {
        if ($mc -and -not $mc.entry) {
            foreach ($a in @($mc.args)) { if ($a -match '\.(mjs|js|cjs|exe)$') { $mc.entry = Resolve-ProjectPath $Dir.FullPath $a; break } }
            if ($mc.cmd -match '\.exe$') { $mc.entry = Resolve-ProjectPath $Dir.FullPath $mc.cmd }
        }
        if ($mc) { $mc.source = 'app-runner.json' }
    }

    $defaultMode = Resolve-DefaultMode ([string](Get-Prop $cfg 'defaultMode' '')) $buildCfg $devCfg $prodCfg

    $port = Get-Prop $cfg 'port' $null
    if ($null -ne $port) { $port = [int]$port } else { $port = Get-EnvPort $Dir.FullPath }
    $enabled = Get-Prop $cfg 'enabled' $true
    $showWindow = Get-Prop $cfg 'showWindow' $false

    $app = New-App2 "runner|$($Dir.FullPath.ToLower())" $name $stack $Dir.FullPath $defaultMode $port $enabled $showWindow (ConvertTo-EnvList (Get-Prop $cfg 'env' $null)) $buildCfg $devCfg $prodCfg
    return @($app)
}

function Get-AppsFromRust($Dir) {
    $projectPath = $Dir.FullPath
    $hasCargo = Test-Path (Join-Path $projectPath 'Cargo.toml')
    $releaseDir = Join-Path $projectPath 'target\release'
    $apps = @()
    $hasWatch = [bool](Get-Command cargo-watch -ErrorAction SilentlyContinue)

    $exes = @()
    if (Test-Path $releaseDir) { $exes = @(Get-ChildItem -Path $releaseDir -Filter '*.exe' -File | Sort-Object Name) }
    if ($exes.Count -eq 0) {
        if (-not $hasCargo) { return @() }
        # Chưa có bản build release: vẫn tạo 1 app chỉ có mode dev
        $devCfg = if ($hasWatch) { New-ModeCfg 'cargo' @('watch','-x','run') $projectPath '' 'cargo-watch' } else { New-ModeCfg 'cargo' @('run') $projectPath '' 'Cargo.toml' }
        $bldCfg = New-ModeCfg 'cargo' @('build','--release') $projectPath '' 'Cargo.toml'
        $apps += New-App2 "rust|$($projectPath.ToLower())|dev" $Dir.RelName 'Rust' $projectPath 'dev' (Get-EnvPort $projectPath) $true $false @() $bldCfg $devCfg $null
        return $apps
    }
    foreach ($exe in $exes) {
        $base = [System.IO.Path]::GetFileNameWithoutExtension($exe.Name)
        $prodCfg = New-ModeCfg $exe.FullName @() $projectPath $exe.FullName "target\release\$($exe.Name)"
        $devCfg = $null
        if ($hasCargo) {
            if ($hasWatch) { $devCfg = New-ModeCfg 'cargo' @('watch','-x','run','--bin',$base) $projectPath '' 'cargo-watch' }
            else { $devCfg = New-ModeCfg 'cargo' @('run','--bin',$base) $projectPath '' 'Cargo.toml' }
        }
        $bldCfg = if ($hasCargo) { New-ModeCfg 'cargo' @('build','--release','--bin',$base) $projectPath '' 'Cargo.toml' } else { $null }
        $apps += New-App2 "rust|$($exe.FullName.ToLower())" $base 'Rust' $projectPath 'prod' $null $true $false @() $bldCfg $devCfg $prodCfg
    }
    return $apps
}

function Get-AppsFromNode($Dir) {
    $projectPath = $Dir.FullPath
    $pkgPath = Join-Path $projectPath 'package.json'
    if (-not (Test-Path $pkgPath)) { return @() }
    $scripts = @()
    try {
        $pkg = Get-Content $pkgPath -Raw -Encoding UTF8 | ConvertFrom-Json
        if ($pkg.scripts) { $scripts = @($pkg.scripts.PSObject.Properties.Name) }
    } catch { }

    $pm = Get-PackageManager $projectPath
    # PROD: chạy bản đã build sẵn (entry có sẵn hoặc script start) - bản ổn định trên máy cá nhân
    $prodCfg = $null
    foreach ($rel in @('.output\server\index.mjs', 'dist\index.js', 'dist\main.js', 'build\index.js')) {
        $entryPath = Join-Path $projectPath $rel
        if (Test-Path $entryPath) {
            $prodCfg = New-ModeCfg 'node' @($entryPath) $projectPath $entryPath $rel
            break
        }
    }
    if ($null -eq $prodCfg -and ($scripts -contains 'start')) {
        $prodCfg = New-ModeCfg $pm @('run','start') $projectPath '' 'package.json:scripts.start'
    }

    # BUILD: lệnh biên dịch riêng (chạy chờ xong, không giữ tiến trình)
    $buildCfg = $null
    if ($scripts -contains 'build') {
        $buildCfg = New-ModeCfg $pm @('run','build') $projectPath '' 'package.json:scripts.build'
    }

    # DEV: ưu tiên dev:local (nhiều project đặt cổng/env riêng cho máy cá nhân) trước dev
    $devCfg = $null
    if ($scripts -contains 'dev:local') {
        $devCfg = New-ModeCfg $pm @('run','dev:local') $projectPath '' 'package.json:scripts.dev:local'
    } elseif ($scripts -contains 'dev') {
        $devCfg = New-ModeCfg $pm @('run','dev') $projectPath '' 'package.json:scripts.dev'
    }

    $defaultMode = Resolve-DefaultMode '' $buildCfg $devCfg $prodCfg
    $app = New-App2 "node|$($projectPath.ToLower())" $Dir.RelName 'Node' $projectPath $defaultMode (Get-EnvPort $projectPath) $true $false @() $buildCfg $devCfg $prodCfg
    return @($app)
}

function Scan-Apps {
    $all = @()
    $used = @{}
    foreach ($dir in (Get-ProjectDirs)) {
        $found = Get-AppsFromRunner $dir
        if ($null -eq $found) { $found = Get-AppsFromRust $dir }
        if ($null -eq $found -or $found.Count -eq 0) { $found = Get-AppsFromNode $dir }
        foreach ($app in @($found)) {
            $baseName = $app.name
            $n = 2
            while ($used.ContainsKey($app.name.ToLower())) { $app.name = "$baseName-$n"; $n++ }
            $used[$app.name.ToLower()] = $true
            $all += $app
        }
    }
    return @($all | Sort-Object @{ Expression = { $_.projectPath } }, @{ Expression = { $_.name } })
}

# ------------------------------------------------------------------ registry
function Save-Registry($Apps) {
    $data = [PSCustomObject]@{
        version   = 3
        root      = $Root
        language  = $Script:Lang
        updatedAt = (Get-Date -Format 'yyyy-MM-dd HH:mm:ss')
        apps      = @($Apps)
    }
    ($data | ConvertTo-Json -Depth 8) | Set-Content -Path $RegistryFile -Encoding UTF8
}

function Get-RegistryLanguage {
    if (-not (Test-Path $RegistryFile)) { return $null }
    try {
        $raw = Get-Content $RegistryFile -Raw -Encoding UTF8
        if (-not $raw.Trim()) { return $null }
        $data = $raw | ConvertFrom-Json
        $l = ([string](Get-Prop $data 'language' '')).Trim().ToLower()
        if ($l -in @('vi','vn','vietnamese')) { return 'vi' }
        if ($l -in @('en','english')) { return 'en' }
    } catch { }
    return $null
}

function Normalize-App($A) {
    $projectPath = [string]$A.projectPath
    $buildCfg = Normalize-ModeCfg (Get-Prop $A 'build' $null) $projectPath
    $devCfg   = Normalize-ModeCfg (Get-Prop $A 'dev' $null) $projectPath
    $prodCfg  = Normalize-ModeCfg (Get-Prop $A 'prod' $null) $projectPath
    # Registry cũ: "build" là lệnh chạy bản đã build -> chuyển sang prod (trừ khi là lệnh biên dịch thật)
    if ($null -eq $prodCfg -and $buildCfg -and -not (Test-IsCompileCfg $buildCfg)) { $prodCfg = $buildCfg; $buildCfg = $null }
    # Registry dạng 1 (bản cũ nhất): cmd/args/entry nằm ở cấp trên -> coi là prod
    if ($null -eq $prodCfg -and (Get-Prop $A 'cmd' '')) {
        $flatArgs = To-StringArray (Get-Prop $A 'args' @())
        $flatEntry = [string](Get-Prop $A 'entry' '')
        if (-not $flatEntry) { foreach ($a in $flatArgs) { if ($a -match '\.(mjs|js|cjs|exe)$') { $flatEntry = Resolve-ProjectPath $projectPath $a; break } } }
        $cwdRaw = [string](Get-Prop $A 'cwd' '')
        if (-not $cwdRaw) { $cwdRaw = $projectPath }
        $prodCfg = New-ModeCfg ([string]$A.cmd) $flatArgs $cwdRaw $flatEntry ([string](Get-Prop $A 'source' 'registry-v1'))
    }
    $defaultMode = Resolve-DefaultMode ([string](Get-Prop $A 'defaultMode' '')) $buildCfg $devCfg $prodCfg
    $port = Get-Prop $A 'port' $null
    if ($null -ne $port) { $port = [int]$port }
    $stack = [string](Get-Prop $A 'stack' '')
    if (-not $stack) { $stack = [string](Get-Prop $A 'type' 'Custom') }
    # Registry cũ chưa có lệnh build biên dịch riêng: tự sinh từ package.json/Cargo.toml (trừ app khai bằng app-runner.json)
    $fromRunner = ($prodCfg -and $prodCfg.source -eq 'app-runner.json') -or ($devCfg -and $devCfg.source -eq 'app-runner.json')
    if ($null -eq $buildCfg -and -not $fromRunner) { $buildCfg = New-SynthesizedBuildCfg $projectPath $stack $prodCfg }
    $key = [string](Get-Prop $A 'key' '')
    if (-not $key) { $key = "app|$($projectPath.ToLower())|$($A.name)" }
    return (New-App2 $key ([string]$A.name) $stack $projectPath $defaultMode $port (Get-Prop $A 'enabled' $true) (Get-Prop $A 'showWindow' $false) (ConvertTo-EnvList (Get-Prop $A 'env' $null)) $buildCfg $devCfg $prodCfg)
}

function Load-RegistryApps {
    if (-not (Test-Path $RegistryFile)) { return $null }
    try {
        $raw = Get-Content $RegistryFile -Raw -Encoding UTF8
        if (-not $raw.Trim()) { return $null }
        $data = $raw | ConvertFrom-Json
        $apps = @()
        foreach ($a in @($data.apps)) { if ($null -ne $a) { $apps += Normalize-App $a } }
        if ($apps.Count -eq 0) { return $null }
        return $apps
    } catch { return $null }
}

function Test-ModeCfgEntryAlive($Cfg) {
    if ($null -eq $Cfg) { return $false }
    if ($Cfg.entry -and (Test-Path $Cfg.entry)) { return $true }
    if ($Cfg.cmd -match '\.exe$' -and [System.IO.Path]::IsPathRooted($Cfg.cmd) -and (Test-Path $Cfg.cmd)) { return $true }
    return $false
}

function Merge-Rescan($OldApps, $NewApps) {
    $oldByKey = @{}
    foreach ($o in @($OldApps)) { if ($o.key) { $oldByKey[$o.key.ToLower()] = $o } }
    foreach ($new in $NewApps) {
        $old = $oldByKey[$new.key.ToLower()]
        if ($null -eq $old -or $old.key -eq $new.key -and $old.projectPath -ne $new.projectPath) { if ($null -eq $old) { continue } }
        if ($null -eq $old) { continue }
        # Prod port rule: dev port + 100. Recompute on rescan so the rule always applies,
        # except apps declared in app-runner.json with an explicit port.
        $computedPort = $null
        if ($new.key -notlike 'runner|*' -or $null -eq $new.port) { $computedPort = Get-ProdPort $new.projectPath }
        if ($null -ne $computedPort) { $new.port = $computedPort }
        elseif ($null -ne $old.port -and $null -eq $new.port) { $new.port = $old.port }
        $new.enabled   = $old.enabled
        $new.showWindow = $old.showWindow
        if ($old.defaultMode -in @('build','dev','prod')) { $new.defaultMode = $old.defaultMode }
        # env: giá trị người dùng sửa trong registry ghi đè lên theo tên biến
        $merged = @{}
        foreach ($kv in @($new.env)) { if ($kv.Name) { $merged[$kv.Name] = [string]$kv.Value } }
        foreach ($kv in @($old.env)) { if ($kv.Name) { $merged[$kv.Name] = [string]$kv.Value } }
        $envList = @()
        foreach ($k in $merged.Keys) { $envList += [PSCustomObject]@{ Name = $k; Value = $merged[$k] } }
        $new.env = $envList
        # build/dev/prod: giữ config người dùng đã sửa, trừ khi file cũ không còn tồn tại hoặc là runner (luôn đọc lại)
        foreach ($modeName in @('build','dev','prod')) {
            $oldCfg = $old.$modeName
            $newCfg = $new.$modeName
            if ($null -ne $oldCfg -and $null -eq $newCfg) { $new.$modeName = $oldCfg; continue }
            # Lệnh build biên dịch không có entry để kiểm tra tồn tại: giữ nguyên cấu hình cũ người dùng đã sửa
            if ($modeName -eq 'build' -and $null -ne $oldCfg -and $oldCfg.source -ne 'app-runner.json') { $new.$modeName = $oldCfg; continue }
            if ($null -ne $oldCfg -and $null -ne $newCfg -and $oldCfg.source -ne 'app-runner.json') {
                if (-not (Test-ModeCfgEntryAlive $oldCfg) -or (Test-ModeCfgEntryAlive $newCfg -and $oldCfg.entry -and -not (Test-Path $oldCfg.entry))) {
                    $new.$modeName = $newCfg
                } else {
                    $new.$modeName = $oldCfg
                }
            }
        }
    }
    return $NewApps
}

function Get-Apps {
    $loaded = Load-RegistryApps
    if ($null -ne $loaded -and $loaded.Count -gt 0) { return $loaded }
    $scanned = Scan-Apps
    Save-Registry $scanned
    return $scanned
}

function Get-VisibleApps($Apps) { return @($Apps | Where-Object { $_.enabled -ne $false }) }

# ------------------------------------------------------------------ state PID
function Load-State {
    $h = @{}
    if (Test-Path $StateFile) {
        try {
            $raw = Get-Content $StateFile -Raw -Encoding UTF8
            if ($raw.Trim()) {
                $obj = $raw | ConvertFrom-Json
                foreach ($p in $obj.PSObject.Properties) { $h[$p.Name] = $p.Value }
            }
        } catch { }
    }
    return $h
}

function Save-State($State) {
    $obj = [PSCustomObject]@{}
    foreach ($k in $State.Keys) { $obj | Add-Member -NotePropertyName $k -NotePropertyValue $State[$k] }
    ($obj | ConvertTo-Json -Depth 5) | Set-Content -Path $StateFile -Encoding UTF8
}

function Test-PidAlive([int]$ProcessId) {
    if ($ProcessId -le 0) { return $false }
    return [bool](Get-Process -Id $ProcessId -ErrorAction SilentlyContinue)
}

function Prune-State($State) {
    $changed = $false
    foreach ($k in @($State.Keys)) {
        if (-not (Test-PidAlive ([int]$State[$k].pid))) { $State.Remove($k); $changed = $true }
    }
    if ($changed) { Save-State $State }
    return $State
}

# ------------------------------------------------------------------ phát hiện tiến trình + mode
$RuntimeNames = @('node.exe','bun.exe','deno.exe','python.exe','python3.exe','pythonw.exe','dotnet.exe','java.exe','javaw.exe','php.exe','ruby.exe','go.exe','cargo.exe','cmd.exe','powershell.exe','pwsh.exe')
$DevHintRegex = 'vite|nuxt|next dev|webpack|turbo|astro dev|remix|hugo server|cargo (run|watch)|pnpm|yarn|bun run|npm run|tsx|ts-node|nodemon|dev'

function Get-Snapshot {
    $procs = @(Get-CimInstance Win32_Process)
    $byId = @{}
    $children = @{}
    foreach ($p in $procs) {
        $byId[[int]$p.ProcessId] = $p
        $pp = [int]$p.ParentProcessId
        if (-not $children.ContainsKey($pp)) { $children[$pp] = @() }
        $children[$pp] += [int]$p.ProcessId
    }
    $portsByPid = @{}
    try {
        foreach ($c in (Get-NetTCPConnection -State Listen -ErrorAction Stop)) {
            $cpid = [int]$c.OwningProcess
            if (-not $portsByPid.ContainsKey($cpid)) { $portsByPid[$cpid] = @() }
            $portsByPid[$cpid] += [int]$c.LocalPort
        }
    } catch { }
    return [PSCustomObject]@{ Procs = $procs; ById = $byId; Children = $children; PortsByPid = $portsByPid }
}

function Get-Descendants($Snapshot, [int[]]$RootPids) {
    $seen = @{}
    $queue = @($RootPids)
    while ($queue.Count -gt 0) {
        $cur = $queue[0]
        if ($queue.Count -gt 1) { $queue = $queue[1..($queue.Count - 1)] } else { $queue = @() }
        if ($Snapshot.Children.ContainsKey($cur)) {
            foreach ($child in @($Snapshot.Children[$cur])) {
                if (-not $seen.ContainsKey($child)) { $seen[$child] = $true; $queue += $child }
            }
        }
    }
    return @($seen.Keys | ForEach-Object { [int]$_ })
}

function Get-AncestorMode($Proc, $Snapshot, $App) {
    $cur = $Proc
    for ($i = 0; $i -lt 6; $i++) {
        $ppid = [int]$cur.ParentProcessId
        if (-not $Snapshot.ById.ContainsKey($ppid)) { break }
        $parent = $Snapshot.ById[$ppid]
        $pcl = [string]$parent.CommandLine
        if ($pcl -match '-(build|dev|prod)\.log') { return $Matches[1].ToUpper() }
        if ($App.prod -and $App.prod.entry -and (Test-ContainsPath $pcl $App.prod.entry)) { return 'PROD' }
        if (([string]$parent.Name).ToLower() -eq 'cargo.exe') { if ($pcl -match 'cargo\s+build') { return 'BUILD' } return 'DEV' }
        if (($RuntimeNames -contains ([string]$parent.Name).ToLower()) -and $pcl -match $DevHintRegex -and (Test-ContainsPath $pcl $App.projectPath)) { return 'DEV' }
        $cur = $parent
    }
    return $null
}

function Get-ProcessMode($Proc, $App, $Snapshot) {
    if ([int]$Proc.ProcessId -eq $PID) { return $null }
    $cl  = [string]$Proc.CommandLine
    $exe = [string]$Proc.ExecutablePath
    $pname = ([string]$Proc.Name).ToLower()
    if ($cl -like '*app-manager.ps1*') { return $null }
    if ($cl -like '*--add-dir*') { return $null }

    $inScope = $false
    if ($exe -and (Test-PathUnder $exe $App.projectPath)) { $inScope = $true }
    if (-not $inScope -and $cl -and ($RuntimeNames -contains $pname) -and (Test-ContainsPath $cl $App.projectPath)) { $inScope = $true }
    if (-not $inScope) { return $null }

    # Mode PROD: dùng exe/entry của bản đã build (bản ổn định)
    if ($App.prod) {
        if ($exe -and $App.prod.entry -and $exe.Equals($App.prod.entry, [System.StringComparison]::OrdinalIgnoreCase)) { return 'PROD' }
        if ($exe -and $App.prod.cmd -match '\.exe$' -and $exe.Equals($App.prod.cmd, [System.StringComparison]::OrdinalIgnoreCase)) { return 'PROD' }
        if ($cl -and $App.prod.entry -and (Test-ContainsPath $cl $App.prod.entry)) { return 'PROD' }
    }
    # Đang BUILD biên dịch (cargo build / pm run build / nuxt|vite|next build)
    if ($cl -and $cl -match 'cargo\s+build|run\s+build|nuxt build|vite build|next build') { return 'BUILD' }
    # Mode DEV: binary debug của Rust
    if ($exe -and ($exe -like '*\target\debug\*')) { return 'DEV' }
    if ($pname -eq 'cargo.exe') { if ($cl -match 'cargo\s+build') { return 'BUILD' } return 'DEV' }
    # Ancestor là cargo / cửa sổ log của manager -> DEV/BUILD tương ứng
    $anc = Get-AncestorMode $Proc $Snapshot $App
    if ($anc) { return $anc }
    # Dev server Node: dòng lệnh chứa project + có dấu hiệu dev
    if ($cl -and ($RuntimeNames -contains $pname) -and $cl -match $DevHintRegex) { return 'DEV' }
    # Exe nằm trong project nhưng chưa rõ mode: Rust trong target\release là PROD
    if ($exe -and (Test-PathUnder $exe $App.projectPath) -and $exe -like '*\target\release\*') { return 'PROD' }
    return $null
}

function Build-TrustedPidSet($Snapshot, $State) {
    $set = @{}
    foreach ($k in @($State.Keys)) {
        $entry = $State[$k]
        $spid = [int]$entry.pid
        if (-not $Snapshot.ById.ContainsKey($spid)) { continue }
        $proc = $Snapshot.ById[$spid]
        $created = $null
        try { $created = $proc.CreationDate } catch { }
        if ($null -eq $created) { continue }
        $started = $null
        try { $started = [datetime]::Parse([string]$entry.startedAt) } catch { }
        if ($null -eq $started) { continue }
        $delta = ($created - $started).TotalSeconds
        if ($delta -ge -10 -and $delta -le 60) { $set[$spid] = $true }
    }
    return $set
}
function Test-StatePidValid($App, $Proc, $Snapshot, [string]$StoredMode) {
    if (-not $Proc) { return $false }
    if (Get-ProcessMode $Proc $App $Snapshot) { return $true }
    $cl = [string]$Proc.CommandLine
    if ($cl -match '-(build|dev|prod)\.log') { return $true }
    foreach ($modeName in @('build','dev','prod')) {
        $cfg = $App.$modeName
        if ($cfg -and $cfg.entry -and (Test-ContainsPath $cl $cfg.entry)) { return $true }
    }
    # Root do manager start (ví dụ powershell chạy pnpm.ps1) thường không chứa đường dẫn project:
    # tin vào cây con khớp project, hoặc vào CreationDate khớp lúc vừa start (chống PID bị tái sử dụng).
    foreach ($desc in (Get-Descendants $Snapshot @([int]$Proc.ProcessId))) {
        if ($Snapshot.ById.ContainsKey($desc) -and (Get-ProcessMode $Snapshot.ById[$desc] $App $Snapshot)) { return $true }
    }
    $procPid = [int]$Proc.ProcessId
    if ($script:StateFast.containsKey($procPid)) { return $true }
    return $false
}

function Test-StatePidElements($App, $Proc, $Snapshot, [string]$StoredMode) {
    # Giữ lại để tương thích (không dùng trực tiếp)
    return (Test-StatePidValid $App $Proc $Snapshot $StoredMode)
}

function Get-AppStatus($App, $Snapshot, $State) {
    $script:StateFast = Build-TrustedPidSet $Snapshot $State
    $matched = @{}
    if ($State.ContainsKey($App.key)) {
        $spid = [int]$State[$App.key].pid
        $smode = ([string]$State[$App.key].mode).ToUpper()
        if ($Snapshot.ById.ContainsKey($spid) -and (Test-StatePidValid $App $Snapshot.ById[$spid] $Snapshot $smode)) {
            $detected = Get-ProcessMode $Snapshot.ById[$spid] $App $Snapshot
            if (-not $detected) { $detected = $smode }
            if ($detected -notin @('BUILD','DEV','PROD')) { $detected = $App.defaultMode.ToUpper() }
            $matched[$spid] = $detected
        }
    }
    foreach ($proc in $Snapshot.Procs) {
        $m = Get-ProcessMode $proc $App $Snapshot
        if ($m -and -not $matched.ContainsKey([int]$proc.ProcessId)) { $matched[[int]$proc.ProcessId] = $m }
    }

    $allMatched = @($matched.Keys | ForEach-Object { [int]$_ })
    $roots = @()
    foreach ($mp in $allMatched) {
        $parentPid = 0
        if ($Snapshot.ById.ContainsKey($mp)) { $parentPid = [int]$Snapshot.ById[$mp].ParentProcessId }
        if (-not $matched.ContainsKey($parentPid)) { $roots += $mp }
    }
    if ($roots.Count -eq 0) { $roots = $allMatched }
    $roots = @($roots | Sort-Object)

    $modes = @()
    foreach ($r in $roots) { if ($matched[$r]) { $modes += $matched[$r] } }
    $modes = @($modes | Select-Object -Unique)
    $modeStr = ''
    if ($modes.Count -eq 1) { $modeStr = $modes[0] }
    elseif ($modes.Count -gt 1) { $modeStr = ($modes -join '+') }

    $treePids = @($roots + (Get-Descendants $Snapshot $roots) | Select-Object -Unique)
    $ramMb = 0
    foreach ($pidOne in $treePids) {
        $gp = Get-Process -Id $pidOne -ErrorAction SilentlyContinue
        if ($gp) { $ramMb += $gp.WorkingSet64 }
    }
    $ramMb = [math]::Round($ramMb / 1MB)

    $ports = @()
    foreach ($pidOne in $treePids) {
        if ($Snapshot.PortsByPid.ContainsKey($pidOne)) { $ports += @($Snapshot.PortsByPid[$pidOne]) }
    }
    $ports = @($ports | Select-Object -Unique | Sort-Object)
    $displayPorts = $ports
    if ($displayPorts.Count -eq 0 -and $null -ne $App.port) { $displayPorts = @([int]$App.port) }

    return [PSCustomObject]@{
        App = $App; Roots = $roots; AllMatched = $allMatched; TreePids = $treePids
        Running = ($roots.Count -gt 0); Mode = $modeStr; Modes = $modes
        RamMb = $ramMb; Ports = $ports; DisplayPorts = $displayPorts
        StatePid = $(if ($State.ContainsKey($App.key)) { [int]$State[$App.key].pid } else { 0 })
        StateMode = $(if ($State.ContainsKey($App.key)) { ([string]$State[$App.key].mode).ToUpper() } else { '' })
    }
}

# ------------------------------------------------------------------ bảng trạng thái
function Show-Table($Apps) {
    $snapshot = Get-Snapshot
    $state = Prune-State (Load-State)
    Write-Host ""
    Write-Host ("{0,4} | {1,-10} | {2,-11} | {3,-30} | {4,-11} | {5,-16} | {6,-12} | {7}" -f (T 'colStt'), (T 'colStatus'), (T 'colMode'), (T 'colName'), (T 'colStack'), (T 'colPid'), (T 'colPort'), (T 'colRam'))
    Write-Host ("-" * 111)
    $statuses = @()
    $anyWindow = $false
    for ($i = 0; $i -lt $Apps.Count; $i++) {
        $app = $Apps[$i]
        $st = Get-AppStatus $app $snapshot $state
        $statuses += $st
        if ($app.showWindow) { $anyWindow = $true }
        $trangThai = if ($st.Running) { (T 'running') } else { (T 'stopped') }
        $modeStr = if ($st.Running -and $st.Mode) { $st.Mode } else { '-' }
        $pidStr = if ($st.Roots.Count) { ($st.Roots -join ',') } else { '-' }
        $portStr = if ($st.Running -and $st.Ports.Count) { ($st.Ports -join ',') } elseif ($null -ne $app.port) { [string]$app.port } else { '-' }
        $ramStr = if ($st.Running) { [string]$st.RamMb } else { '-' }
        $stackStr = [string]$app.stack
        if ($app.showWindow) { $stackStr = "$stackStr (W)" }
        $nameStr = [string]$app.name
        if ($nameStr.Length -gt 30) { $nameStr = $nameStr.Substring(0, 27) + '...' }

        Write-Host ("{0,4} | " -f ($i + 1)) -NoNewline
        if ($st.Running) { Write-Host ("{0,-10}" -f $trangThai) -NoNewline -ForegroundColor Green }
        else { Write-Host ("{0,-10}" -f $trangThai) -NoNewline -ForegroundColor DarkGray }
        Write-Host "| " -NoNewline
        if ($modeStr -eq 'PROD') { Write-Host ("{0,-11}" -f $modeStr) -NoNewline -ForegroundColor Cyan }
        elseif ($modeStr -eq 'DEV') { Write-Host ("{0,-11}" -f $modeStr) -NoNewline -ForegroundColor Yellow }
        elseif ($modeStr -eq 'BUILD') { Write-Host ("{0,-11}" -f $modeStr) -NoNewline -ForegroundColor Magenta }
        elseif ($modeStr -like '*+*') { Write-Host ("{0,-11}" -f $modeStr) -NoNewline -ForegroundColor Magenta }
        else { Write-Host ("{0,-11}" -f $modeStr) -NoNewline -ForegroundColor DarkGray }
        Write-Host ("| {0,-30} | {1,-11} | {2,-16} | {3,-12} | {4}" -f $nameStr, $stackStr, $pidStr, $portStr, $ramStr)
    }
    if ($anyWindow) { Write-Host (T 'windowFootnote') -ForegroundColor DarkGray }
    Write-Host ""
    return $statuses
}

function Find-App($Apps, [string]$Text) {
    $t = $Text.Trim()
    $num = 0
    if ([int]::TryParse($t, [ref]$num) -and $num -ge 1 -and $num -le $Apps.Count) { return $Apps[$num - 1] }
    foreach ($a in $Apps) { if ($a.name -eq $t) { return $a } }
    $matches = @($Apps | Where-Object { $_.projectPath -eq $t -or [System.IO.Path]::GetFileName($_.projectPath.TrimEnd('\')) -eq $t })
    if ($matches.Count -eq 1) { return $matches[0] }
    if ($matches.Count -gt 1) { Write-Host ((T 'ambiguous') -f $t) -ForegroundColor Yellow }
    return $null
}

function Get-AppIndex($Apps, $App) {
    for ($i = 0; $i -lt $Apps.Count; $i++) { if ($Apps[$i].key -eq $App.key) { return $i + 1 } }
    return 0
}

function Confirm-Action([string]$Question) {
    $ans = Read-Host "$Question [y/N]"
    return ($ans -in @('y','Y','yes'))
}

function Get-LogPaths($App, [string]$ModeName) {
    $safeName = Get-SafeName $App.name
    return [PSCustomObject]@{
        Out = (Join-Path $LogDir "$safeName-$ModeName.log")
        Err = (Join-Path $LogDir "$safeName-$ModeName.err.log")
    }
}

# ------------------------------------------------------------------ start / stop
function Stop-PidTree([int]$ProcessId) {
    if ($ProcessId -le 0) { return }
    if ($ProcessId -eq $PID) { Write-Host ((T 'skipSelfPid')) -ForegroundColor Yellow; return }
    & taskkill.exe /PID $ProcessId /T /F 2>$null | Out-Null
    Start-Sleep -Milliseconds 300
    if (Test-PidAlive $ProcessId) { Stop-Process -Id $ProcessId -Force -ErrorAction SilentlyContinue }
}

function Stop-AppStatus($StatusObj, [bool]$SkipConfirm) {
    $app = $StatusObj.App
    if (-not $StatusObj.Running) { Write-Host ((T 'notRunning') -f $app.name) -ForegroundColor DarkGray; return $false }
    Write-Host ("  " + ((T 'willKill') -f ($StatusObj.Roots -join ', '))) -ForegroundColor Yellow
    if (-not $SkipConfirm -and -not $Force) {
        if (-not (Confirm-Action ("  " + ((T 'confirmStop') -f $app.name)))) { Write-Host ("  " + (T 'cancelled')) -ForegroundColor DarkGray; return $false }
    }
    foreach ($p in $StatusObj.Roots) { Stop-PidTree $p }
    $state = Load-State
    if ($state.ContainsKey($app.key)) { $state.Remove($app.key); Save-State $state }
    Write-Host ("  " + ((T 'stoppedOk') -f $app.name)) -ForegroundColor Green
    return $true
}

function Stop-AppInternal($App) {
    $st = Get-AppStatus $App (Get-Snapshot) (Load-State)
    if ($st.Running) { [void](Stop-AppStatus $st $true) }
    return $st
}

function Quote-Arg([string]$Value) {
    if ($Value -match '[\s"]') { return '"' + ($Value -replace '"', '\"') + '"' }
    return $Value
}

function ConvertTo-SingleQuoted([string]$Value) {
    return "'" + ($Value -replace "'", "''") + "'"
}

function Resolve-CmdFile([string]$CmdName, [string]$ProjectPath) {
    $cmd = $CmdName.Trim()
    if ([System.IO.Path]::IsPathRooted($cmd)) { return $cmd }
    if ($cmd -match '[\\/]') {
        $joined = Join-Path $ProjectPath $cmd
        if (Test-Path $joined) { return $joined }
        return $cmd
    }
    $found = Get-Command $cmd -ErrorAction SilentlyContinue
    if ($found -and $found.Source) { return $found.Source }
    if ($found -and $found.Path) { return $found.Path }
    return $cmd
}

function Get-LaunchSpec($App, $Cfg) {
    # Trả về FilePath + Args để Start-Process (hidden dùng trực tiếp, visible dùng qua PowerShell console)
    $cmdPath = Resolve-CmdFile ([string]$Cfg.cmd) $App.projectPath
    $rawArgs = @(To-StringArray $Cfg.args)
    if ($cmdPath -like '*.ps1') {
        # Ưu tiên bản .cmd cùng tên (pnpm.cmd, npm.cmd...): bản .ps1 bị treo khi stdout bị redirect
        $siblingCmd = [System.IO.Path]::ChangeExtension($cmdPath, '.cmd')
        if (Test-Path $siblingCmd) {
            return [PSCustomObject]@{
                FilePath = 'cmd.exe'
                Args = @('/c', $siblingCmd) + $rawArgs
                Display = "$siblingCmd $($rawArgs -join ' ')"
            }
        }
        $siblingBat = [System.IO.Path]::ChangeExtension($cmdPath, '.bat')
        if (Test-Path $siblingBat) {
            return [PSCustomObject]@{
                FilePath = 'cmd.exe'
                Args = @('/c', $siblingBat) + $rawArgs
                Display = "$siblingBat $($rawArgs -join ' ')"
            }
        }
        return [PSCustomObject]@{
            FilePath = 'powershell.exe'
            Args = @('-NoProfile','-ExecutionPolicy','Bypass','-File', $cmdPath) + $rawArgs
            Display = "$cmdPath $($rawArgs -join ' ')"
        }
    }
    if ($cmdPath -match '\.(bat|cmd)$') {
        return [PSCustomObject]@{
            FilePath = 'cmd.exe'
            Args = @('/c', $cmdPath) + $rawArgs
            Display = "$cmdPath $($rawArgs -join ' ')"
        }
    }
    if ($cmdPath -eq 'node' -and $App.stack -eq 'Node') {
        $nodeCmd = Get-Command node -ErrorAction SilentlyContinue
        if (-not $nodeCmd) { return $null }
        $nodePath = $nodeCmd.Source
        if (-not $nodePath) { $nodePath = $nodeCmd.Path }
        return [PSCustomObject]@{ FilePath = $nodePath; Args = $rawArgs; Display = "node $($rawArgs -join ' ')" }
    }
    return [PSCustomObject]@{ FilePath = $cmdPath; Args = $rawArgs; Display = "$cmdPath $($rawArgs -join ' ')" }
}

function Get-EffectiveShowWindow($App) {
    if ($ShowWindow) { return $true }
    if ($HiddenWindow) { return $false }
    return [bool]$App.showWindow
}

function Invoke-BuildMode($App) {
    # BUILD: chạy lệnh biên dịch ở foreground, hiện output trực tiếp, chờ xong rồi báo kết quả
    $cfg = $App.build
    if ($null -eq $cfg) {
        Write-Host ("  " + ((T 'noConfigMode') -f 'build')) -ForegroundColor Red
        return $false
    }
    if (-not (Test-Path $LogDir)) { New-Item -ItemType Directory -Path $LogDir | Out-Null }
    $logs = Get-LogPaths $App 'build'
    $spec = Get-LaunchSpec $App $cfg
    if ($null -eq $spec) { Write-Host ("  " + (T 'noNode')) -ForegroundColor Red; return $false }
    if ($spec.FilePath -notmatch '^[a-zA-Z0-9_.-]+$' -and -not (Test-Path $spec.FilePath)) {
        Write-Host ("  " + ((T 'fileNotFound') -f $spec.FilePath)) -ForegroundColor Red
        return $false
    }
    # spec đã resolve sẵn .ps1 -> powershell.exe (hoặc .cmd cùng tên), .cmd/.bat -> cmd.exe /c
    $buildProcStart = $spec.FilePath
    $buildProcArgs = @($spec.Args)
    $workDir = $cfg.cwd
    if (-not $workDir -or -not (Test-Path $workDir)) { $workDir = $App.projectPath }
    $envMap = @{}
    foreach ($kv in @($App.env)) { if ($kv.Name -and $kv.Name -ne 'PORT') { $envMap[$kv.Name] = [string]$kv.Value } }

    Write-Host ("  " + ((T 'building') -f $spec.Display)) -ForegroundColor Magenta
    Write-Host ("  " + ((T 'workDir') -f $workDir))
    Write-Host ("  " + ((T 'logFile') -f $logs.Out))
    '' | Set-Content -Path $logs.Out -Encoding UTF8

    $backup = @{}
    foreach ($k in $envMap.Keys) {
        $backup[$k] = [Environment]::GetEnvironmentVariable($k, 'Process')
        [Environment]::SetEnvironmentVariable($k, $envMap[$k], 'Process')
    }
    $exitCode = 1
    $procBuild = $null
    $logWriter = $null
    try {
        $psi = New-Object System.Diagnostics.ProcessStartInfo
        $psi.FileName = $buildProcStart
        $psi.Arguments = (@($buildProcArgs) | ForEach-Object { Quote-Arg ([string]$_) }) -join ' '
        $psi.WorkingDirectory = $workDir
        $psi.UseShellExecute = $false
        $psi.RedirectStandardOutput = $true
        $psi.RedirectStandardError = $true
        $logWriter = New-Object System.IO.StreamWriter($logs.Out, $true, [System.Text.Encoding]::UTF8)
        $procBuild = New-Object System.Diagnostics.Process
        $procBuild.StartInfo = $psi
        [void]$procBuild.Start()
        # Đọc stdout/stderr theo từng dòng ngay khi có: hiện trực tiếp ra màn hình và ghi log cùng lúc.
        # Không dùng ReadToEndAsync + WaitForExit vì output chỉ xuất hiện sau khi build xong.
        $taskOut = $procBuild.StandardOutput.ReadLineAsync()
        $taskErr = $procBuild.StandardError.ReadLineAsync()
        $exitedAt = $null
        while ($true) {
            $progress = $false
            if ($null -ne $taskOut -and $taskOut.IsCompleted) {
                $lineOut = $null
                try { $lineOut = $taskOut.GetAwaiter().GetResult() } catch { $lineOut = $null }
                $taskOut = $null
                if ($null -ne $lineOut) {
                    Write-Host $lineOut
                    $logWriter.WriteLine($lineOut); $logWriter.Flush()
                    $progress = $true
                    $taskOut = $procBuild.StandardOutput.ReadLineAsync()
                }
            }
            if ($null -ne $taskErr -and $taskErr.IsCompleted) {
                $lineErr = $null
                try { $lineErr = $taskErr.GetAwaiter().GetResult() } catch { $lineErr = $null }
                $taskErr = $null
                if ($null -ne $lineErr) {
                    Write-Host $lineErr
                    $logWriter.WriteLine($lineErr); $logWriter.Flush()
                    $progress = $true
                    $taskErr = $procBuild.StandardError.ReadLineAsync()
                }
            }
            if ($procBuild.HasExited) {
                if ($null -eq $exitedAt) { $exitedAt = Get-Date }
                $noPending = (($null -eq $taskOut -or $taskOut.IsCompleted) -and ($null -eq $taskErr -or $taskErr.IsCompleted))
                $gracePassed = (((Get-Date) - $exitedAt).TotalSeconds -gt 3)
                if ($noPending -or $gracePassed) { break }
            }
            if (-not $progress) { Start-Sleep -Milliseconds 100 }
        }
        $procBuild.WaitForExit()
        $exitCode = $procBuild.ExitCode
        if ($null -eq $exitCode) { $exitCode = 0 }
    } catch {
        Write-Host ("  " + ((T 'startFailed') -f $_.Exception.Message)) -ForegroundColor Red
        $exitCode = 1
        if ($null -ne $procBuild -and -not $procBuild.HasExited) {
            try { & taskkill.exe /F /T /PID $procBuild.Id 2>$null | Out-Null } catch { }
        }
    } finally {
        if ($null -ne $logWriter) { try { $logWriter.Dispose() } catch { } }
        foreach ($k in $backup.Keys) { [Environment]::SetEnvironmentVariable($k, $backup[$k], 'Process') }
    }
    if ($exitCode -eq 0) {
        Write-Host ("  " + ((T 'buildOk') -f $App.name)) -ForegroundColor Green
        if ($App.prod) { Write-Host ("  " + (T 'prodHint')) -ForegroundColor Cyan }
        return $true
    }
    Write-Host ("  " + ((T 'buildFail') -f $exitCode, $logs.Out)) -ForegroundColor Red
    return $false
}


function Start-AppMode($App, [string]$ModeName) {
    $modeName = $ModeName.ToLower()
    if ($modeName -eq 'build') { return (Invoke-BuildMode $App) }
    $cfg = $App.$modeName
    if ($null -eq $cfg) {
        Write-Host ("  " + ((T 'noConfigMode') -f $modeName)) -ForegroundColor Red
        return $false
    }
    if (-not (Test-Path $LogDir)) { New-Item -ItemType Directory -Path $LogDir | Out-Null }
    $logs = Get-LogPaths $App $modeName
    $outLog = $logs.Out
    $errLog = $logs.Err

    $spec = Get-LaunchSpec $App $cfg
    if ($null -eq $spec) { Write-Host ("  " + (T 'noNode')) -ForegroundColor Red; return $false }
    if ($spec.FilePath -notmatch '^[a-zA-Z0-9_.-]+$' -and -not (Test-Path $spec.FilePath)) {
        Write-Host ("  " + ((T 'fileNotFound') -f $spec.FilePath)) -ForegroundColor Red
        return $false
    }
    if ($cfg.entry -and ($cfg.cmd -match 'node' -or $spec.FilePath -match 'node') -and -not (Test-Path $cfg.entry)) {
        Write-Host ("  " + ((T 'fileNotFound') -f $cfg.entry)) -ForegroundColor Red
        return $false
    }

    $workDir = $cfg.cwd
    if (-not $workDir -or -not (Test-Path $workDir)) { $workDir = $App.projectPath }

    # Biến môi trường cho tiến trình con (bao gồm PORT nếu registry có đặt port)
    $envMap = @{}
    foreach ($kv in @($App.env)) { if ($kv.Name) { $envMap[$kv.Name] = [string]$kv.Value } }
    if ($null -ne $App.port -and -not $envMap.ContainsKey('PORT')) { $envMap['PORT'] = [string]$App.port }
    # Next "start" không đọc PORT theo cách ổn định: gắn -p <port> trực tiếp nếu lệnh chưa có cổng
    $launchArgs = @($spec.Args)
    if ($modeName -eq 'prod' -and $null -ne $App.port) {
        $joinedArgs = ($launchArgs -join ' ')
        $isNextStart = ($joinedArgs -match 'next\s+start' -or (($cfg.cmd -match 'pnpm|npm|yarn|bun') -and ($launchArgs -contains 'start')))
        $hasPortArg = ($joinedArgs -match '(?:^|\s)-p\s+\d+' -or $joinedArgs -match '--port\s+\d+')
        if ($isNextStart -and -not $hasPortArg) { $launchArgs = @($launchArgs) + @('-p', [string]$App.port) }
    }
    $spec = [PSCustomObject]@{ FilePath = $spec.FilePath; Args = $launchArgs; Display = ($spec.Display + $(if ($launchArgs.Count -ne @($spec.Args).Count) { ' -p ' + [string]$App.port } else { '' })) }

    $showWin = Get-EffectiveShowWindow $App

    Write-Host ("  " + ((T 'starting') -f $spec.Display)) -ForegroundColor Cyan
    Write-Host ("  " + ((T 'workDir') -f $workDir))
    Write-Host ("  " + ((T 'logFile') -f $outLog))
    if ($showWin) { Write-Host ("  " + (T 'visibleNote')) -ForegroundColor Cyan }

    $proc = $null
    if ($showWin) {
        # Cửa sổ console riêng: ghi lệnh ra file tạm .ps1 rồi chạy -File (ổn định hơn -Command dài)
        $launchArgsText = (@($spec.Args) | ForEach-Object { Quote-Arg ([string]$_) }) -join ' '
        $lines = @()
        $lines += "`$Host.UI.RawUI.WindowTitle = " + (ConvertTo-SingleQuoted ($App.name + ' [' + $modeName.ToUpper() + ']'))
        foreach ($k in $envMap.Keys) { $lines += "`$env:" + $k + " = " + (ConvertTo-SingleQuoted $envMap[$k]) }
        $lines += ("& " + (Quote-Arg $spec.FilePath) + $(if ($launchArgsText) { " " + $launchArgsText } else { "" }) + " 2>&1 | Tee-Object -FilePath " + (ConvertTo-SingleQuoted $outLog) + " -Append")
        $lines += 'Write-Host ""'
        $lines += 'Read-Host ' + (ConvertTo-SingleQuoted (T 'windowClosePrompt'))
        $tmpScript = Join-Path $LogDir (".window-" + (Get-SafeName $App.name) + "-" + $modeName + ".ps1")
        try {
            ($lines -join "`r`n") | Set-Content -Path $tmpScript -Encoding UTF8
            # Mở cửa sổ console riêng bằng cmd /c start (đúng chuẩn Windows, ổn định hơn Start-Process trực tiếp)
            $startCmdLine = 'powershell.exe -NoProfile -ExecutionPolicy Bypass -File ' + (Quote-Arg $tmpScript)
            $starter = Start-Process -FilePath 'cmd.exe' -ArgumentList @('/c','start',"`"AppManager: $($App.name) [$($modeName.ToUpper())]`"",$startCmdLine) `
                -WorkingDirectory $workDir -WindowStyle Hidden -PassThru
            Start-Sleep -Milliseconds 1200
            # Tìm PID của cửa sổ vừa mở: powershell chứa đường dẫn file tạm
            foreach ($cand in (Get-CimInstance Win32_Process -ErrorAction SilentlyContinue)) {
                if ([string]$cand.CommandLine -like "*$tmpScript*" -and ([string]$cand.Name).ToLower() -in @('powershell.exe','pwsh.exe')) {
                    $proc = Get-Process -Id ([int]$cand.ProcessId) -ErrorAction SilentlyContinue
                    if ($proc) { break }
                }
            }
            if (-not $proc) { $proc = $starter }
        } catch {
            Write-Host ("  " + ((T 'startFailed') -f $_.Exception.Message)) -ForegroundColor Red
        }
    } else {
        $backup = @{}
        foreach ($k in $envMap.Keys) {
            $backup[$k] = [Environment]::GetEnvironmentVariable($k, 'Process')
            [Environment]::SetEnvironmentVariable($k, $envMap[$k], 'Process')
        }
        try {
            $startParams = @{
                FilePath = $spec.FilePath
                WorkingDirectory = $workDir
                RedirectStandardOutput = $outLog
                RedirectStandardError = $errLog
                WindowStyle = 'Hidden'
                PassThru = $true
            }
            if ($spec.Args -and $spec.Args.Count -gt 0) { $startParams['ArgumentList'] = $spec.Args }
            $proc = Start-Process @startParams
        } catch {
            Write-Host ("  " + ((T 'startFailed') -f $_.Exception.Message)) -ForegroundColor Red
        } finally {
            foreach ($k in $backup.Keys) { [Environment]::SetEnvironmentVariable($k, $backup[$k], 'Process') }
        }
    }
    if ($null -eq $proc) { return $false }

    Start-Sleep -Milliseconds 900
    if (-not (Test-PidAlive $proc.Id)) {
        if ($showWin) {
            Write-Host ("  " + (T 'startDeadWindow')) -ForegroundColor Red
        } else {
            Write-Host ("  " + (T 'startDead')) -ForegroundColor Red
            if (Test-Path $errLog) { Get-Content $errLog -Tail 15 }
            if (Test-Path $outLog) { Get-Content $outLog -Tail 15 }
        }
        return $false
    }

    $state = Load-State
    $state[$App.key] = [PSCustomObject]@{
        name = $App.name; pid = $proc.Id; mode = $modeName
        startedAt = (Get-Date -Format 'yyyy-MM-dd HH:mm:ss')
        command = $spec.Display; entry = $cfg.entry; cwd = $workDir
        showWindow = $showWin; outLog = $outLog; errLog = $errLog
    }
    Save-State $state
    Write-Host ("  " + ((T 'startedOk') -f $App.name, $modeName.ToUpper(), $proc.Id)) -ForegroundColor Green
    return $true
}

function Start-Or-Switch($Apps, $App, [string]$ModeName) {
    $want = $ModeName.ToLower()
    $st = Get-AppStatus $App (Get-Snapshot) (Load-State)
    if ($st.Running) {
        $current = $st.Mode
        if ($current -eq $want.ToUpper()) {
            Write-Host ("  " + ((T 'alreadyRunning') -f $App.name, $current, ($st.Roots -join ','), (Get-AppIndex $Apps $App))) -ForegroundColor Yellow
            return $false
        }
        Write-Host ("  " + ((T 'switching') -f $current, $want.ToUpper(), $App.name, $current, $want.ToUpper())) -ForegroundColor Yellow
        [void](Stop-AppStatus $st $true)
        Start-Sleep -Milliseconds 500
    }
    return (Start-AppMode $App $want)
}

function Resolve-LogMode($App, [string]$ModeOpt) {
    $m = $ModeOpt.ToLower()
    if ($m -in @('build','dev','prod','b','d','p')) {
        if ($m -eq 'b') { return 'build' }
        if ($m -eq 'd') { return 'dev' }
        if ($m -eq 'p') { return 'prod' }
        return $m
    }
    $st = Get-AppStatus $App (Get-Snapshot) (Load-State)
    if ($st.Running -and $st.Mode -in @('BUILD','DEV','PROD')) { return $st.Mode.ToLower() }
    if ($st.StateMode -in @('BUILD','DEV','PROD')) { return $st.StateMode.ToLower() }
    return $App.defaultMode
}

function Show-Log($App, [string]$ModeOpt, [bool]$Follow) {
    $modeName = Resolve-LogMode $App $ModeOpt
    $logs = Get-LogPaths $App $modeName
    $outLog = $logs.Out
    $errLog = $logs.Err
    $hasOut = Test-Path $outLog
    $hasErr = (Test-Path $errLog) -and ((Get-Item $errLog).Length -gt 0)
    if (-not $hasOut -and -not $hasErr) {
        Write-Host ("  " + ((T 'noLog') -f $App.name, $modeName.ToUpper())) -ForegroundColor DarkGray
        return
    }
    if ($hasOut) { Write-Host ((T 'logTail') -f $outLog, $modeName.ToUpper(), 40) -ForegroundColor Cyan; Get-Content $outLog -Tail 40 }
    if ($hasErr) { Write-Host ((T 'logErrTail') -f $errLog, $modeName.ToUpper(), 40) -ForegroundColor Yellow; Get-Content $errLog -Tail 40 }
    if ($Follow -and $hasOut) {
        Write-Host ""
        Write-Host (T 'logFollowHint') -ForegroundColor Cyan
        try {
            Get-Content $outLog -Tail 40 -Wait
        } catch [System.Management.Automation.PipelineStoppedException] {
        } finally {
            Write-Host ""
        }
    }
}

function Stop-AllRunning($Apps, [bool]$SkipConfirm) {
    $snapshot = Get-Snapshot
    $state = Prune-State (Load-State)
    $running = @()
    foreach ($app in $Apps) {
        $st = Get-AppStatus $app $snapshot $state
        if ($st.Running) { $running += $st }
    }
    if ($running.Count -eq 0) { Write-Host (T 'noRunning') -ForegroundColor DarkGray; return }
    if (-not $SkipConfirm -and -not $Force) {
        if (-not (Confirm-Action ((T 'confirmKillAll') -f $running.Count))) { Write-Host (T 'cancelled') -ForegroundColor DarkGray; return }
    }
    foreach ($st in $running) { [void](Stop-AppStatus $st $true) }
}

# ------------------------------------------------------------------ khởi tạo ngôn ngữ
$script:LangParamRaw = $Lang
$Script:Lang = 'vi'
$registryLang = Get-RegistryLanguage
if ($registryLang) { $Script:Lang = $registryLang }
$requestedLang = Resolve-RequestedLang
if ($requestedLang) { $Script:Lang = $requestedLang }

$modeArg = $Mode.Trim().ToLower()
if ($modeArg -in @('b','build')) { $modeArg = 'build' }
elseif ($modeArg -in @('d','dev')) { $modeArg = 'dev' }
elseif ($modeArg -in @('p','prod')) { $modeArg = 'prod' }
elseif ($modeArg) { $modeArg = '' }

$appsAll = Get-Apps
$apps = Get-VisibleApps $appsAll
if ($Script:Lang -ne $registryLang) { Save-Registry $appsAll }

# ------------------------------------------------------------------ chạy không tương tác
if ($Rescan) {
    $scanned = Scan-Apps
    $merged = Merge-Rescan $appsAll $scanned
    Save-Registry $merged
    $apps = Get-VisibleApps $merged
    Write-Host ((T 'rescanTitle') -f $Root, $merged.Count, $apps.Count, ($merged.Count - $apps.Count))
    [void](Show-Table $apps)
    exit 0
}

if ($List) {
    Write-Host ((T 'listTitle') -f $Root, $apps.Count)
    [void](Show-Table $apps)
    exit 0
}

if ($Start) {
    $app = Find-App $apps $Start
    if (-not $app) { Write-Host ((T 'notFound') -f $Start) -ForegroundColor Red; exit 1 }
    $m = $modeArg
    if (-not $m) { $m = $app.defaultMode }
    if (Start-Or-Switch $apps $app $m) { exit 0 } else { exit 2 }
}

if ($Stop) {
    $app = Find-App $apps $Stop
    if (-not $app) { Write-Host ((T 'notFound') -f $Stop) -ForegroundColor Red; exit 1 }
    $st = Get-AppStatus $app (Get-Snapshot) (Load-State)
    [void](Stop-AppStatus $st $Force.IsPresent)
    exit 0
}

if ($Restart) {
    $app = Find-App $apps $Restart
    if (-not $app) { Write-Host ((T 'notFound') -f $Restart) -ForegroundColor Red; exit 1 }
    $m = $modeArg
    if (-not $m) { $m = $app.defaultMode }
    if ($m -ne 'build') { [void](Stop-AppInternal $app) }
    if (Start-AppMode $app $m) { exit 0 } else { exit 1 }
}

if ($Log) {
    $app = Find-App $apps $Log
    if (-not $app) { Write-Host ((T 'notFound') -f $Log) -ForegroundColor Red; exit 1 }
    Show-Log $app $modeArg $false
    exit 0
}

if ($KillPid -gt 0) {
    $proc = Get-Process -Id $KillPid -ErrorAction SilentlyContinue
    if (-not $proc) { Write-Host ((T 'killPidMissing') -f $KillPid) -ForegroundColor Red; exit 1 }
    Write-Host ((T 'killPidWarn') -f $KillPid, $proc.ProcessName) -ForegroundColor Yellow
    if (-not $Force -and -not (Confirm-Action ((T 'confirmKillPid') -f $KillPid))) { exit 0 }
    Stop-PidTree $KillPid
    $state = Prune-State (Load-State)
    Write-Host ((T 'killPidOk') -f $KillPid) -ForegroundColor Green
    exit 0
}

if ($KillAll) {
    Stop-AllRunning $apps $Force.IsPresent
    exit 0
}

# ------------------------------------------------------------------ menu tương tác
while ($true) {
    Clear-Host
    $appsAll = Get-Apps
    $apps = Get-VisibleApps $appsAll
    Write-Host "================================================================" -ForegroundColor Cyan
    Write-Host ("  " + (T 'appTitle') + " - $Root" + $(if ($Script:Lang -eq 'en') { '  [EN]' } else { '  [VI]' })) -ForegroundColor Cyan
    Write-Host ("  " + (T 'helpLine')) -ForegroundColor Cyan
    Write-Host "================================================================" -ForegroundColor Cyan
    [void](Show-Table $apps)

    $inputLine = Read-Host (T 'enterCmd')
    if ($inputLine -match '^\s*(0|q|exit|quit)\s*$') { break }
    if ([string]::IsNullOrWhiteSpace($inputLine)) { continue }

    $parts = @($inputLine.Trim() -split '\s+' | Where-Object { $_ })
    $cmd = $parts[0].ToLower()
    $arg = if ($parts.Count -gt 1) { $parts[1] } else { '' }
    $arg2 = if ($parts.Count -gt 2) { $parts[2].ToLower() } else { '' }

    if ($cmd -eq 'r') {
        $scanned = Scan-Apps
        $merged = Merge-Rescan $appsAll $scanned
        Save-Registry $merged
        Write-Host ((T 'rescanDone') -f $merged.Count, (Get-VisibleApps $merged).Count) -ForegroundColor Green
        Start-Sleep -Seconds 1
        continue
    }
    if ($cmd -eq 'lang') {
        $newLang = ''
        $argLang = $arg.ToLower()
        if ($argLang -in @('vi','vn','vietnamese')) { $newLang = 'vi' }
        elseif ($argLang -in @('en','english')) { $newLang = 'en' }
        elseif ($arg) {
            Write-Host ((T 'langInvalidMenu') -f $arg) -ForegroundColor Yellow
            Start-Sleep -Seconds 1
            continue
        }
        else { $newLang = if ($Script:Lang -eq 'vi') { 'en' } else { 'vi' } }
        $Script:Lang = $newLang
        Save-Registry $appsAll
        Write-Host (T 'langSet') -ForegroundColor Green
        Start-Sleep -Seconds 1
        continue
    }
    if ($cmd -eq 'ka') {
        Stop-AllRunning $apps $false
        Write-Host ""
        Write-Host (T 'backToMenu'); [void](Read-Host); continue
    }
    if ($cmd -in @('b','d','p','k','l','t','w')) {
        $app = Find-App $apps $arg
        if (-not $app) {
            if ($arg -match '^\d+$') { Write-Host ((T 'outOfRange') -f $arg, $apps.Count) -ForegroundColor Yellow }
            else { Write-Host ((T 'needIndex') -f $cmd) -ForegroundColor Yellow }
            Start-Sleep -Seconds 1; continue
        }
        switch ($cmd) {
            'b' { [void](Start-Or-Switch $apps $app 'build') }
            'd' { [void](Start-Or-Switch $apps $app 'dev') }
            'p' { [void](Start-Or-Switch $apps $app 'prod') }
            'k' {
                $st = Get-AppStatus $app (Get-Snapshot) (Load-State)
                [void](Stop-AppStatus $st $false)
            }
            'l' { Show-Log $app $arg2 $true }
            't' {
                if ($app.defaultMode -ne 'build') { [void](Stop-AppInternal $app) }
                [void](Start-AppMode $app $app.defaultMode)
            }
            'w' {
                $app.showWindow = -not [bool]$app.showWindow
                foreach ($a in $appsAll) { if ($a.key -eq $app.key) { $a.showWindow = $app.showWindow } }
                Save-Registry $appsAll
                $msgKey = if ($app.showWindow) { 'windowOn' } else { 'windowOff' }
                Write-Host ((T $msgKey) -f $app.name) -ForegroundColor Green
                Write-Host (T 'windowNextRun') -ForegroundColor DarkGray
                $stNow = Get-AppStatus $app (Get-Snapshot) (Load-State)
                if ($stNow.Running) { Write-Host ("  PID $($stNow.Roots -join ',')") -ForegroundColor DarkGray }
            }
        }
        Write-Host ""
        Write-Host (T 'backToMenu'); [void](Read-Host); continue
    }

    $num = 0
    if ([int]::TryParse($cmd, [ref]$num)) {
        if ($num -lt 1 -or $num -gt $apps.Count) { Write-Host ((T 'outOfRange') -f $num, $apps.Count) -ForegroundColor Yellow; Start-Sleep -Seconds 1; continue }
        $app = $apps[$num - 1]
        $st = Get-AppStatus $app (Get-Snapshot) (Load-State)
        if ($st.Running) { [void](Stop-AppStatus $st $false) }
        else { [void](Start-AppMode $app $app.defaultMode) }
        Write-Host ""
        Write-Host (T 'backToMenu'); [void](Read-Host); continue
    }

    Write-Host (T 'invalidCmd') -ForegroundColor Yellow
    Start-Sleep -Seconds 1
}
