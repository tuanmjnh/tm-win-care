<#
.SYNOPSIS
  Quản lý các project trong D:\Applications: quét, chọn, chạy, xem PID/port đang chạy, kill.

.DESCRIPTION
  Quét thư mục gốc (mặc định D:\Applications) và tự nhận diện:
    - Node  : package.json  -> npm / pnpm / yarn / bun (theo file lock), chon script (dev, dev:local, start...)
    - Rust  : Cargo.toml    -> cargo run
    - Go    : go.mod        -> go run .
    - .NET  : *.sln/*.csproj-> dotnet run
    - Python: main.py/app.py/run.py, pyproject.toml, requirements.txt -> python <file>
    - Docker: docker-compose.yml/yaml -> docker compose up
    - Batch : start.bat/run.bat/start.cmd/run.cmd
  Nếu một thư mục gốc không phải project, nó quét thêm 1 cấp con (tên dạng "cha/con").

  Trạng thái "đang chạy" được xác định bằng 2 cách:
    1) PID mà chính manager này đã start (lưu ở project-manager-state.json bên cạnh file này)
    2) Quét tiến trình bên ngoài có dòng lệnh chứa đường dẫn project + cổng TCP đang Listen của tiến trình đó

.EXAMPLE
  .\Project-Manager.cmd                 Mở menu tương tác
  .\Project-Manager.cmd -List           Liệt kê project + trạng thái
  .\Project-Manager.cmd -Status         Giống -List (trạng thái có PID/port)
  .\Project-Manager.cmd -Run tm-lingo
  .\Project-Manager.cmd -Run tm-lingo -Script dev:local
  .\Project-Manager.cmd -Stop tm-lingo
  .\Project-Manager.cmd -KillPid 12345
  .\Project-Manager.cmd -KillAll
#>
[CmdletBinding()]
param(
    [string]$Root = 'D:\Applications',
    [switch]$List,
    [switch]$Status,
    [string]$Run = '',
    [string]$Script = '',
    [string]$Stop = '',
    [int]$KillPid = 0,
    [switch]$KillAll,
    [switch]$Force
)

$ErrorActionPreference = 'SilentlyContinue'
$ScriptDir  = Split-Path -Parent $MyInvocation.MyCommand.Path
$StateFile  = Join-Path $ScriptDir 'project-manager-state.json'
$LogDir     = Join-Path $ScriptDir 'logs'
$SkipNames  = @('node_modules','.git','.svn','.hg','dist','build','target','.next','.nuxt','.output','vendor','__pycache__','.venv','venv')

# ---------------------------------------------------------------- helpers
function Get-SortedDirs([string]$Path) {
    if (-not (Test-Path $Path)) { return @() }
    return @(Get-ChildItem -Path $Path -Directory | Where-Object { -not $_.Name.StartsWith('.') -and $SkipNames -notcontains $_.Name } | Sort-Object Name)
}

function Get-PackageManager([string]$Path) {
    if ((Test-Path (Join-Path $Path 'bun.lock')) -or (Test-Path (Join-Path $Path 'bun.lockb'))) { return 'bun' }
    if (Test-Path (Join-Path $Path 'pnpm-lock.yaml')) { return 'pnpm' }
    if (Test-Path (Join-Path $Path 'yarn.lock')) { return 'yarn' }
    if (Test-Path (Join-Path $Path 'package-lock.json')) { return 'npm' }
    return 'npm'
}

function Get-NodeScripts([string]$Path) {
    $names = @()
    $pkg = Join-Path $Path 'package.json'
    if (Test-Path $pkg) {
        try {
            $j = Get-Content $pkg -Raw -Encoding UTF8 | ConvertFrom-Json
            if ($j.scripts) { $names = @($j.scripts.PSObject.Properties.Name) }
        } catch { }
    }
    return $names
}

function Get-DefaultScript([string[]]$Names) {
    foreach ($p in @('dev','dev:local','start','serve','preview')) {
        if ($Names -contains $p) { return $p }
    }
    if ($Names.Count -gt 0) { return $Names[0] }
    return ''
}

function Get-ProjectInfo([string]$FullPath, [string]$RelName) {
    # Trả về $null nếu thư mục không phải project. Ưu tiên: node > rust > go > dotnet > python > docker > batch
    $pkg = Join-Path $FullPath 'package.json'
    if (Test-Path $pkg) {
        $scripts = Get-NodeScripts $FullPath
        if ($scripts.Count -gt 0) {
            $mgr = Get-PackageManager $FullPath
            return [PSCustomObject]@{
                Name = $RelName; FullPath = $FullPath; Type = 'node'; Manager = $mgr
                Scripts = $scripts; DefaultScript = (Get-DefaultScript $scripts); Entry = ''
                Command = "$mgr run $(Get-DefaultScript $scripts)"
            }
        }
    }
    if (Test-Path (Join-Path $FullPath 'Cargo.toml')) {
        return [PSCustomObject]@{ Name=$RelName; FullPath=$FullPath; Type='rust'; Manager='cargo'; Scripts=@(); DefaultScript=''; Entry=''; Command='cargo run' }
    }
    if (Test-Path (Join-Path $FullPath 'go.mod')) {
        return [PSCustomObject]@{ Name=$RelName; FullPath=$FullPath; Type='go'; Manager='go'; Scripts=@(); DefaultScript=''; Entry=''; Command='go run .' }
    }
    $dotnet = Get-ChildItem -Path $FullPath -Filter '*.sln' -File | Select-Object -First 1
    if (-not $dotnet) { $dotnet = Get-ChildItem -Path $FullPath -Filter '*.csproj' -File | Select-Object -First 1 }
    if ($dotnet) {
        return [PSCustomObject]@{ Name=$RelName; FullPath=$FullPath; Type='dotnet'; Manager='dotnet'; Scripts=@(); DefaultScript=''; Entry=$dotnet.Name; Command='dotnet run' }
    }
    foreach ($py in @('main.py','app.py','run.py','server.py','__main__.py')) {
        if (Test-Path (Join-Path $FullPath $py)) {
            return [PSCustomObject]@{ Name=$RelName; FullPath=$FullPath; Type='python'; Manager='python'; Scripts=@(); DefaultScript=''; Entry=$py; Command="python $py" }
        }
    }
    if ((Test-Path (Join-Path $FullPath 'pyproject.toml')) -or (Test-Path (Join-Path $FullPath 'requirements.txt'))) {
        $first = Get-ChildItem -Path $FullPath -Filter '*.py' -File | Select-Object -First 1
        if ($first) {
            return [PSCustomObject]@{ Name=$RelName; FullPath=$FullPath; Type='python'; Manager='python'; Scripts=@(); DefaultScript=''; Entry=$first.Name; Command="python $($first.Name)" }
        }
        return [PSCustomObject]@{ Name=$RelName; FullPath=$FullPath; Type='python'; Manager='python'; Scripts=@(); DefaultScript=''; Entry=''; Command='python -m http.server 8000' }
    }
    foreach ($bat in @('start.bat','run.bat','start.cmd','run.cmd','Start.bat')) {
        if (Test-Path (Join-Path $FullPath $bat)) {
            return [PSCustomObject]@{ Name=$RelName; FullPath=$FullPath; Type='batch'; Manager='cmd'; Scripts=@(); DefaultScript=''; Entry=$bat; Command="call $bat" }
        }
    }
    foreach ($dc in @('docker-compose.yml','docker-compose.yaml','compose.yml','compose.yaml')) {
        if (Test-Path (Join-Path $FullPath $dc)) {
            return [PSCustomObject]@{ Name=$RelName; FullPath=$FullPath; Type='docker'; Manager='docker'; Scripts=@(); DefaultScript=''; Entry=$dc; Command='docker compose up' }
        }
    }
    return $null
}

function Get-Projects {
    $list = @()
    foreach ($dir in (Get-SortedDirs $Root)) {
        $info = Get-ProjectInfo $dir.FullName $dir.Name
        if ($info) { $list += $info; continue }
        # Thư mục cha không phải project: quét thêm 1 cấp con
        foreach ($sub in (Get-SortedDirs $dir.FullName)) {
            $subInfo = Get-ProjectInfo $sub.FullName "$($dir.Name)/$($sub.Name)"
            if ($subInfo) { $list += $subInfo }
        }
    }
    return $list
}

# ---------------------------------------------------------------- trạng thái (PID do manager start)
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

# Xóa entry đã chết khỏi state, trả về state đã dọn
function Prune-State($State) {
    $changed = $false
    foreach ($k in @($State.Keys)) {
        $pidVal = [int]$State[$k].pid
        if (-not (Test-PidAlive $pidVal)) { $State.Remove($k); $changed = $true }
    }
    if ($changed) { Save-State $State }
    return $State
}

# Tiến trình được coi là "dev server / app đang chạy" của project.
# Tránh báo nhầm các tiến trình IDE/agent (vd Antigravity, VS Code) có --add-dir=<project>.
$RuntimeProcessNames = @('node.exe','bun.exe','deno.exe','python.exe','python3.exe','pythonw.exe','dotnet.exe','java.exe','javaw.exe','php.exe','ruby.exe','go.exe','cargo.exe','air.exe','cmd.exe','powershell.exe','pwsh.exe')

function Test-IsProjectProcess($Proc, $Project) {
    $cl  = [string]$Proc.CommandLine
    $exe = [string]$Proc.ExecutablePath
    if ($cl -like '*Project-Manager.ps1*') { return $false }
    # IDE/agent mở nhiều thư mục bằng --add-dir: không phải app đang chạy
    if ($cl -like '*--add-dir*') { return $false }
    # Mạnh nhất: file exe nằm trong thư mục project (vd target\debug\app.exe, .venv\Scripts\python.exe)
    if ($exe -and $exe.StartsWith($Project.FullPath, [System.StringComparison]::OrdinalIgnoreCase)) { return $true }
    # Yếu hơn: dòng lệnh chứa đường dẫn project VÀ là tiến trình runtime
    if ($cl -and $RuntimeProcessNames -contains ([string]$Proc.Name).ToLower() -and
        $cl.IndexOf($Project.FullPath, [System.StringComparison]::OrdinalIgnoreCase) -ge 0) { return $true }
    return $false
}

# ---------------------------------------------------------------- phát hiện tiến trình đang chạy
function Get-DetectedProcesses($Project) {
    $found = @{}
    $all = Get-CimInstance Win32_Process
    foreach ($proc in $all) {
        if ($proc.ProcessId -eq $PID) { continue }
        if (Test-IsProjectProcess $proc $Project) {
            $found[[int]$proc.ProcessId] = [PSCustomObject]@{
                Pid = [int]$proc.ProcessId; ParentPid = [int]$proc.ParentProcessId
                Name = $proc.Name; CommandLine = [string]$proc.CommandLine
            }
        }
    }
    # Thêm tiến trình con của dev server (vd node con do Nuxt/Vite spawn) có cổng đang Listen,
    # dựa trên cây cha: nếu PID cha (hoặc chính nó) đã thuộc project thì tính cả con.
    try {
        $listenPids = @(Get-NetTCPConnection -State Listen -ErrorAction Stop | Select-Object -ExpandProperty OwningProcess -Unique)
        foreach ($proc in $all) {
            $pidInt = [int]$proc.ProcessId
            if ($listenPids -contains $pidInt -and -not $found.ContainsKey($pidInt)) {
                if ($found.ContainsKey([int]$proc.ParentProcessId) -and ([string]$proc.CommandLine) -notlike '*--add-dir*') {
                    $found[$pidInt] = [PSCustomObject]@{ Pid=$pidInt; ParentPid=[int]$proc.ParentProcessId; Name=$proc.Name; CommandLine=[string]$proc.CommandLine }
                }
            }
        }
    } catch { }
    return @($found.Values | Sort-Object Pid)
}

function Get-Ports([int[]]$Pids) {
    if (-not $Pids -or $Pids.Count -eq 0) { return @() }
    try {
        $ports = @(Get-NetTCPConnection -State Listen -ErrorAction Stop |
            Where-Object { $Pids -contains [int]$_.OwningProcess } |
            Select-Object -ExpandProperty LocalPort -Unique | Sort-Object)
        return $ports
    } catch { return @() }
}

function Get-Status($Project, $State) {
    $managedPid = 0
    if ($State.ContainsKey($Project.Name)) { $managedPid = [int]$State[$Project.Name].pid }
    $detected = Get-DetectedProcesses $Project
    $pidSet = @{}
    foreach ($d in $detected) { $pidSet[$d.Pid] = $true }
    if (Test-PidAlive $managedPid) { $pidSet[$managedPid] = $true }
    $pids = @($pidSet.Keys | ForEach-Object { [int]$_ } | Sort-Object)
    $ports = Get-Ports $pids
    return [PSCustomObject]@{
        Project = $Project; ManagedPid = $managedPid; ManagedAlive = (Test-PidAlive $managedPid)
        Detected = $detected; Pids = $pids; Ports = $ports; Running = ($pids.Count -gt 0)
    }
}

# ---------------------------------------------------------------- kill
function Stop-PidTree([int]$ProcessId) {
    if ($ProcessId -le 0) { return }
    if ($ProcessId -eq $PID) { Write-Host "  [BỎ QUA] Không kill PID của chính manager ($ProcessId)." -ForegroundColor Yellow; return }
    & taskkill.exe /PID $ProcessId /T /F 2>$null | Out-Null
    Start-Sleep -Milliseconds 300
    if (Test-PidAlive $ProcessId) {
        Stop-Process -Id $ProcessId -Force -ErrorAction SilentlyContinue
    }
}

function Stop-Project($StatusObj, [switch]$NoConfirm) {
    $project = $StatusObj.Project
    $pids = @($StatusObj.Pids)
    if ($pids.Count -eq 0) { Write-Host "  [$($project.Name)] Không có tiến trình đang chạy." -ForegroundColor DarkGray; return }
    Write-Host "  sẽ kill các PID: $($pids -join ', ') (kể cả tiến trình con)" -ForegroundColor Yellow
    if (-not $NoConfirm -and -not $Force) {
        $ans = Read-Host "  Xác nhận kill? [y/N]"
        if ($ans -notin @('y','Y','yes')) { Write-Host "  Đã hủy." -ForegroundColor DarkGray; return }
    }
    # Kill từ PID cha trước (PID nhỏ hơn thường là cha), bỏ qua PID đã chết theo cây
    foreach ($p in ($pids | Sort-Object)) { Stop-PidTree $p }
    Write-Host "  [$($project.Name)] Đã kill." -ForegroundColor Green
}

# ---------------------------------------------------------------- chạy project
function Start-Project($Project, [string]$ChosenScript) {
    if (-not (Test-Path $LogDir)) { New-Item -ItemType Directory -Path $LogDir | Out-Null }
    $safeName = $Project.Name -replace '[\\/]', '_'
    $outLog = Join-Path $LogDir "$safeName.out.log"
    $errLog = Join-Path $LogDir "$safeName.err.log"

    $command = $Project.Command
    if ($Project.Type -eq 'node') {
        $s = $ChosenScript
        if (-not $s) { $s = $Project.DefaultScript }
        $command = "$($Project.Manager) run $s"
    }

    Write-Host "  Đang chạy: $command" -ForegroundColor Cyan
    Write-Host "  Thư mục : $($Project.FullPath)"
    Write-Host "  Log     : $outLog"

    $proc = Start-Process -FilePath 'cmd.exe' -ArgumentList '/c', $command `
        -WorkingDirectory $Project.FullPath `
        -RedirectStandardOutput $outLog -RedirectStandardError $errLog `
        -WindowStyle Hidden -PassThru

    Start-Sleep -Milliseconds 800
    if (-not (Test-PidAlive $proc.Id)) {
        Write-Host "  [LỖI] Tiến trình đã dừng ngay. Xem log lỗi:" -ForegroundColor Red
        if (Test-Path $errLog) { Get-Content $errLog -Tail 20 }
        if (Test-Path $outLog) { Get-Content $outLog -Tail 20 }
        return $false
    }

    $state = Load-State
    $state[$Project.Name] = [PSCustomObject]@{
        pid = $proc.Id; command = $command; script = $ChosenScript
        startedAt = (Get-Date -Format 'yyyy-MM-dd HH:mm:ss')
        outLog = $outLog; errLog = $errLog
    }
    Save-State $state
    Write-Host "  [OK] Đã chạy, PID gốc = $($proc.Id). Dùng lệnh `-Stop $($Project.Name)` để tắt." -ForegroundColor Green
    return $true
}

function Find-Project($Projects, [string]$Name) {
    $n = $Name.Trim()
    $exact = @($Projects | Where-Object { $_.Name -eq $n })
    if ($exact.Count -gt 0) { return $exact[0] }
    $leaf = @($Projects | Where-Object { ($_.Name -split '/')[-1] -eq $n })
    if ($leaf.Count -eq 1) { return $leaf[0] }
    if ($leaf.Count -gt 1) {
        Write-Host "  Tên không rõ ràng, nhiều project trùng tên cuối. Hãy dùng tên đầy đủ:" -ForegroundColor Red
        $leaf | ForEach-Object { Write-Host "    - $($_.Name)" }
    }
    return $null
}

function Show-Table($Projects, $State) {
    Write-Host ""
    Write-Host ("{0,4}  {1,-28} {2,-10} {3,-8} {4}" -f '#','PROJECT','TYPE','PORT','TRẠNG THÁI / PID')
    Write-Host ("-" * 100)
    $i = 0
    foreach ($p in $Projects) {
        $i++
        $st = Get-Status $p $State
        $type = if ($p.Type -eq 'node') { "node/$($p.Manager)" } else { $p.Type }
        $portStr = if ($st.Ports.Count) { ($st.Ports -join ',') } else { '-' }
        if ($st.Running) {
            $src = if ($st.ManagedAlive) { 'manager' } else { 'ngoài' }
            $line = "ĐANG CHẠY pid=$($st.Pids -join ',') ($src)"
            Write-Host ("{0,4}  {1,-28} {2,-10} {3,-8} {4}" -f $i, $p.Name, $type, $portStr, $line) -ForegroundColor Green
        } else {
            Write-Host ("{0,4}  {1,-28} {2,-10} {3,-8} {4}" -f $i, $p.Name, $type, $portStr, 'STOPPED') -ForegroundColor DarkGray
        }
    }
    Write-Host ""
}

# ---------------------------------------------------------------- CLI không tương tác
$allProjects = Get-Projects
$state = Prune-State (Load-State)

if ($List -or $Status) {
    Write-Host "=== Project trong $Root : $($allProjects.Count) project ==="
    Show-Table $allProjects $state
    exit 0
}

if ($Run) {
    $p = Find-Project $allProjects $Run
    if (-not $p) { Write-Host "[LỖI] Không tìm thấy project '$Run'. Dùng -List để xem danh sách." -ForegroundColor Red; exit 1 }
    $st = Get-Status $p $state
    if ($st.Running) { Write-Host "[CẢNH BÁO] '$($p.Name)' đang chạy pid=$($st.Pids -join ','). Dùng -Stop trước nếu muốn chạy lại." -ForegroundColor Yellow; exit 2 }
    if (Start-Project $p $Script) { exit 0 } else { exit 1 }
}

if ($Stop) {
    $p = Find-Project $allProjects $Stop
    if (-not $p) { Write-Host "[LỖI] Không tìm thấy project '$Stop'." -ForegroundColor Red; exit 1 }
    $st = Get-Status $p $state
    Stop-Project $st -NoConfirm:$Force
    if ($state.ContainsKey($p.Name)) { $state.Remove($p.Name); Save-State $state }
    exit 0
}

if ($KillPid -gt 0) {
    $proc = Get-Process -Id $KillPid -ErrorAction SilentlyContinue
    if (-not $proc) { Write-Host "[LỖI] PID $KillPid không tồn tại." -ForegroundColor Red; exit 1 }
    Write-Host "[CẢNH BÁO] PID $KillPid = $($proc.ProcessName) - sẽ kill cả cây tiến trình con." -ForegroundColor Yellow
    if (-not $Force) {
        $ans = Read-Host "Xác nhận kill? [y/N]"
        if ($ans -notin @('y','Y','yes')) { exit 0 }
    }
    Stop-PidTree $KillPid
    Write-Host "[OK] Đã kill PID $KillPid." -ForegroundColor Green
    exit 0
}

if ($KillAll) {
    $any = $false
    foreach ($p in $allProjects) {
        $st = Get-Status $p $state
        if ($st.Running -and $st.ManagedAlive) { $any = $true; Stop-Project $st -NoConfirm:$Force }
    }
    if (-not $any) { Write-Host "Không có project nào do manager này đang chạy." -ForegroundColor DarkGray }
    $state = @{}; Save-State $state
    exit 0
}

# ---------------------------------------------------------------- menu tương tác
while ($true) {
    Clear-Host
    $state = Prune-State (Load-State)
    Write-Host "================================================================" -ForegroundColor Cyan
    Write-Host "  PROJECT MANAGER - $Root" -ForegroundColor Cyan
    Write-Host "  Gõ số thứ tự để chọn project | [r] Quét lại | [k] Kill tất cả (manager)" -ForegroundColor Cyan
    Write-Host "================================================================" -ForegroundColor Cyan

    $allProjects = Get-Projects
    Show-Table $allProjects $state

    $choice = Read-Host "Nhập số project (1-$($allProjects.Count)), r, k hoặc 0 để thoát"
    if ($choice -eq '0' -or $choice -eq '') { break }
    if ($choice -eq 'r') { continue }
    if ($choice -eq 'k') {
        foreach ($p in $allProjects) {
            $st = Get-Status $p $state
            if ($st.Running -and $st.ManagedAlive) { Stop-Project $st }
        }
        $state = @{}; Save-State $state
        Write-Host "`nNhấn Enter để về menu..."; [void](Read-Host); continue
    }

    $idx = 0
    if (-not [int]::TryParse($choice, [ref]$idx) -or $idx -lt 1 -or $idx -gt $allProjects.Count) {
        Write-Host "[!] Lựa chọn không hợp lệ." -ForegroundColor Yellow
        Start-Sleep -Seconds 1; continue
    }

    $project = $allProjects[$idx - 1]
    $st = Get-Status $project $state

    Write-Host "`n--- $($project.Name) ---" -ForegroundColor Cyan
    Write-Host "  Đường dẫn : $($project.FullPath)"
    Write-Host "  Loại      : $($project.Type) $(if ($project.Manager) { '(' + $project.Manager + ')' })"
    Write-Host "  Lệnh mặc định: $($project.Command)"
    if ($project.Scripts.Count -gt 0) { Write-Host "  Scripts   : $($project.Scripts -join ', ')" }
    if ($st.Running) {
        Write-Host "  Trạng thái: ĐANG CHẠY pid=$($st.Pids -join ', ') port=$($st.Ports -join ',') $(if ($st.ManagedAlive) { '(do manager chạy)' } else { '(chạy ngoài manager)' })" -ForegroundColor Green
        foreach ($d in $st.Detected) { Write-Host "    - pid $($d.Pid) ($($d.Name)): $($d.CommandLine)" -ForegroundColor DarkGray }
    } else {
        Write-Host "  Trạng thái: STOPPED" -ForegroundColor DarkGray
    }
    Write-Host ""
    Write-Host "  [1] Chạy project"
    Write-Host "  [2] Dừng / Kill (theo PID)"
    Write-Host "  [3] Xem log"
    Write-Host "  [4] Mở thư mục Explorer"
    Write-Host "  [0] Quay lại menu"

    $act = Read-Host "Chọn hành động"
    switch ($act) {
        '1' {
            $chosen = ''
            if ($project.Type -eq 'node' -and $project.Scripts.Count -gt 1) {
                Write-Host "  Scripts có sẵn:" -ForegroundColor Cyan
                for ($s = 0; $s -lt $project.Scripts.Count; $s++) {
                    $mark = if ($project.Scripts[$s] -eq $project.DefaultScript) { ' <- mặc định' } else { '' }
                    Write-Host "    $($s+1). $($project.Scripts[$s])$mark"
                }
                $sel = Read-Host "Chọn số script (Enter = $($project.DefaultScript))"
                $selIdx = 0
                if ([int]::TryParse($sel, [ref]$selIdx) -and $selIdx -ge 1 -and $selIdx -le $project.Scripts.Count) {
                    $chosen = $project.Scripts[$selIdx - 1]
                } else { $chosen = $project.DefaultScript }
            }
            $st2 = Get-Status $project (Load-State)
            if ($st2.Running) {
                Write-Host "  [CẢNH BÁO] Đang chạy rồi pid=$($st2.Pids -join ',')." -ForegroundColor Yellow
            } else {
                [void](Start-Project $project $chosen)
            }
        }
        '2' { Stop-Project $st; $s2 = Load-State; if ($s2.ContainsKey($project.Name)) { $s2.Remove($project.Name); Save-State $s2 } }
        '3' {
            $safeName = $project.Name -replace '[\\/]', '_'
            $outLog = Join-Path $LogDir "$safeName.out.log"
            $errLog = Join-Path $LogDir "$safeName.err.log"
            if (Test-Path $outLog) { Write-Host "--- log out (20 dòng cuối) ---"; Get-Content $outLog -Tail 20 }
            if (Test-Path $errLog) { Write-Host "--- log err (20 dòng cuối) ---"; Get-Content $errLog -Tail 20 }
            if (-not (Test-Path $outLog) -and -not (Test-Path $errLog)) { Write-Host "  Chưa có log. Hãy chạy project trước." -ForegroundColor DarkGray }
        }
        '4' { Start-Process explorer.exe -ArgumentList $project.FullPath }
        default { }
    }
    Write-Host "`nNhấn Enter để về menu..."; [void](Read-Host)
}
