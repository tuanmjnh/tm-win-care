# TM-WinCare - Windows Update Manager
# Read-only state inspection, central-management detection and policy plans.
# Plans only disable services/tasks or write policy values; they never delete files.

function Get-TMWindowsUpdateState {
    $state = [PSCustomObject]@{
        Edition = ""
        Build = 0
        PartOfDomain = $false
        WsusServer = ""
        MdmManaged = $false
        NoAutoUpdate = 0
        AUOptions = 0
        PauseStartTime = ""
        PauseExpiryTime = ""
        PoliciesPresent = @()
        Services = @()
        Tasks = @()
    }

    $wuPath = "HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate"
    $auPath = "$wuPath\AU"

    try {
        $cv = Get-ItemProperty -Path "HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion" -ErrorAction SilentlyContinue
        if ($cv) {
            $state.Edition = "$($cv.EditionID)"
            if ($cv.CurrentBuild) { $state.Build = [int]$cv.CurrentBuild }
        }
    } catch {}

    try {
        $cs = Get-CimInstance -ClassName Win32_ComputerSystem -ErrorAction SilentlyContinue
        if ($cs) { $state.PartOfDomain = [bool]$cs.PartOfDomain }
    } catch {}

    try {
        $wu = Get-ItemProperty -Path $wuPath -ErrorAction SilentlyContinue
        if ($wu -and $wu.WUServer) { $state.WsusServer = "$($wu.WUServer)" }
    } catch {}

    try {
        if (Test-Path "HKLM:\SOFTWARE\Microsoft\Enrollments") {
            $enrollments = Get-ChildItem -Path "HKLM:\SOFTWARE\Microsoft\Enrollments" -ErrorAction SilentlyContinue
            foreach ($e in $enrollments) {
                $props = Get-ItemProperty -Path $e.PSPath -ErrorAction SilentlyContinue
                # ProviderID/UPN separates real MDM enrolment from stale provisioning keys.
                if ($props -and $props.EnrollmentState -eq 1 -and ($props.ProviderID -or $props.UPN)) {
                    $state.MdmManaged = $true
                    break
                }
            }
        }
    } catch {}

    try {
        $au = Get-ItemProperty -Path $auPath -ErrorAction SilentlyContinue
        if ($au) {
            if ($null -ne $au.NoAutoUpdate) { $state.NoAutoUpdate = [int]$au.NoAutoUpdate }
            if ($null -ne $au.AUOptions) { $state.AUOptions = [int]$au.AUOptions }
        }
    } catch {}

    try {
        $ux = Get-ItemProperty -Path "HKLM:\SOFTWARE\Microsoft\WindowsUpdate\UX\Settings" -ErrorAction SilentlyContinue
        if ($ux) {
            if ($ux.PauseUpdatesStartTime) { $state.PauseStartTime = "$($ux.PauseUpdatesStartTime)" }
            if ($ux.PauseUpdatesExpiryTime) { $state.PauseExpiryTime = "$($ux.PauseUpdatesExpiryTime)" }
        }
    } catch {}

    $policies = @()
    foreach ($path in @($wuPath, $auPath)) {
        try {
            $props = Get-ItemProperty -Path $path -ErrorAction SilentlyContinue
            if ($props) {
                $policies += @($props.PSObject.Properties | Where-Object { $_.Name -notlike "PS*" } | ForEach-Object { $_.Name })
            }
        } catch {}
    }
    $state.PoliciesPresent = @($policies | Select-Object -Unique)

    $services = @()
    foreach ($name in @("wuauserv", "BITS", "UsoSvc")) {
        try {
            $svc = Get-Service -Name $name -ErrorAction Stop
            $startMode = ""
            try {
                $cim = Get-CimInstance -ClassName Win32_Service -Filter "Name='$name'" -ErrorAction SilentlyContinue
                if ($cim) { $startMode = "$($cim.StartMode)" }
            } catch {}
            $services += [PSCustomObject]@{
                Name = $svc.Name
                StartMode = $startMode
                Status = "$($svc.Status)"
            }
        } catch {}
    }
    $state.Services = @($services)

    $tasks = @()
    $taskPaths = @(
        "\Microsoft\Windows\WindowsUpdate\Scheduled Start",
        "\Microsoft\Windows\UpdateOrchestrator\Schedule Scan",
        "\Microsoft\Windows\UpdateOrchestrator\Schedule Scan Static Task",
        "\Microsoft\Windows\UpdateOrchestrator\USO_UxBroker"
    )
    foreach ($fullPath in $taskPaths) {
        $taskName = Split-Path -Path $fullPath -Leaf
        $taskFolder = Split-Path -Path $fullPath -Parent
        if (-not $taskFolder.EndsWith("\")) { $taskFolder = "$taskFolder\" }
        try {
            $task = Get-ScheduledTask -TaskPath $taskFolder -TaskName $taskName -ErrorAction Stop
            $tasks += [PSCustomObject]@{
                Path = $taskFolder
                Name = $taskName
                Enabled = [bool]$task.Settings.Enabled
            }
        } catch {}
    }
    $state.Tasks = @($tasks)

    return $state
}

function Test-TMWindowsUpdateCentrallyManaged {
    param (
        [object]$State
    )
    $reason = ""
    if ($State.PartOfDomain) {
        $reason = "Computer is domain-joined"
    } elseif ($State.WsusServer) {
        $reason = "WSUS server configured: $($State.WsusServer)"
    } elseif ($State.MdmManaged) {
        $reason = "Device is MDM managed"
    } elseif ($State.PoliciesPresent -and @($State.PoliciesPresent).Count -gt 0) {
        $reason = "Windows Update policies present: $(@($State.PoliciesPresent) -join ', ')"
    }

    return [PSCustomObject]@{
        Managed = [bool]($reason -ne "")
        Reason = $reason
    }
}

function Get-TMWindowsUpdatePlan {
    param (
        [ValidateSet("Recommended", "DisableAutomatic", "Advanced")]
        [string]$Mode = "Recommended"
    )

    $wuPath = "HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate"
    $auPath = "$wuPath\AU"

    $registry = @()
    $services = @()
    $tasks = @()

    switch ($Mode) {
        "Recommended" {
            # Keep automatic security updates ON: prompt for download and install.
            $registry = @(
                [PSCustomObject]@{ Path = $auPath; Name = "AUOptions"; Value = 4 },
                [PSCustomObject]@{ Path = $auPath; Name = "NoAutoUpdate"; Value = 0 }
            )
        }
        "DisableAutomatic" {
            $registry = @(
                [PSCustomObject]@{ Path = $auPath; Name = "NoAutoUpdate"; Value = 1 },
                [PSCustomObject]@{ Path = $auPath; Name = "AUOptions"; Value = 1 }
            )
        }
        "Advanced" {
            $registry = @(
                [PSCustomObject]@{ Path = $auPath; Name = "NoAutoUpdate"; Value = 1 },
                [PSCustomObject]@{ Path = $auPath; Name = "AUOptions"; Value = 1 }
            )
            $services = @(
                [PSCustomObject]@{ Name = "wuauserv"; StartMode = "Disabled" },
                [PSCustomObject]@{ Name = "BITS"; StartMode = "Disabled" },
                [PSCustomObject]@{ Name = "UsoSvc"; StartMode = "Disabled" }
            )
            $tasks = @(
                [PSCustomObject]@{ Path = "\Microsoft\Windows\WindowsUpdate\"; Name = "Scheduled Start"; Enabled = $false },
                [PSCustomObject]@{ Path = "\Microsoft\Windows\UpdateOrchestrator\"; Name = "Schedule Scan"; Enabled = $false },
                [PSCustomObject]@{ Path = "\Microsoft\Windows\UpdateOrchestrator\"; Name = "Schedule Scan Static Task"; Enabled = $false },
                [PSCustomObject]@{ Path = "\Microsoft\Windows\UpdateOrchestrator\"; Name = "USO_UxBroker"; Enabled = $false }
            )
        }
    }

    return [PSCustomObject]@{
        Mode = $Mode
        Registry = @($registry)
        Services = @($services)
        Tasks = @($tasks)
    }
}

function Test-TMWindowsUpdatePlanApplied {
    param (
        [object]$Plan,
        [object]$State
    )

    $mismatches = @()

    foreach ($item in @($Plan.Registry)) {
        $current = $null
        if ($State.PSObject.Properties[$item.Name]) { $current = $State.$($item.Name) }
        if ($null -eq $current -or "$current" -ne "$($item.Value)") {
            $mismatches += $item.Name
        }
    }

    foreach ($item in @($Plan.Services)) {
        $observed = @($State.Services | Where-Object { $_.Name -eq $item.Name })
        $svc = $observed | Select-Object -First 1
        if (-not $svc -or "$($svc.StartMode)" -ne "$($item.StartMode)") {
            $mismatches += $item.Name
        }
    }

    foreach ($item in @($Plan.Tasks)) {
        $observed = @($State.Tasks | Where-Object { $_.Path -eq $item.Path -and $_.Name -eq $item.Name })
        $task = $observed | Select-Object -First 1
        if (-not $task -or [bool]$task.Enabled -ne [bool]$item.Enabled) {
            $mismatches += $item.Name
        }
    }

    return [PSCustomObject]@{
        Applied = ($mismatches.Count -eq 0)
        Mismatches = ($mismatches -join ", ")
    }
}
