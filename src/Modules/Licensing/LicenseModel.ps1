# TM-WinCare - Licensing Data Model
# Pure-data helpers for product-key decoding, masking, device identity and Office licenses.
# No UI, no external module dependencies: safe to concatenate into a single-file bundle.

function ConvertFrom-DigitalProductId {
    param (
        [byte[]]$DigitalProductId
    )
    if ($null -eq $DigitalProductId -or $DigitalProductId.Length -lt 67) { return $null }
    try {
        $bin = $DigitalProductId.Clone()
        $chars = "BCDFGHJKMPQRTVWXY2346789"
        $isWin8OrNewer = ([math]::Truncate($bin[66] / 6) -band 1)
        $bin[66] = ($bin[66] -band 0xF7) -bor (($isWin8OrNewer -band 2) * 4)

        $keyOutput = ""
        $last = 0
        for ($i = 24; $i -ge 0; $i--) {
            $cur = 0
            for ($j = 14; $j -ge 0; $j--) {
                $cur = $cur * 256
                $cur = $bin[$j + 52] + $cur
                $bin[$j + 52] = [math]::Truncate($cur / 24)
                $cur = $cur % 24
            }
            $keyOutput = $chars[$cur] + $keyOutput
            $last = $cur
        }

        if ($isWin8OrNewer -eq 1) {
            $keypart1 = $keyOutput.Substring(1, $last)
            $keypart2 = $keyOutput.Substring($last + 1, $keyOutput.Length - ($last + 1))
            $keyOutput = $keypart1 + "N" + $keypart2
        }

        return ($keyOutput -replace '(.{5})', '$1-').TrimEnd('-')
    } catch {
        return $null
    }
}

function Mask-ProductKey {
    param (
        [string]$Key
    )
    if ([string]::IsNullOrWhiteSpace($Key)) { return "" }
    $trimmed = $Key.Trim()
    $tail = if ($trimmed.Length -ge 5) { $trimmed.Substring($trimmed.Length - 5) } else { $trimmed }
    return "*****-*****-*****-*****-$tail"
}

function Test-PlaceholderIdentifier {
    param (
        [string]$Value
    )
    if ([string]::IsNullOrWhiteSpace($Value)) { return $true }
    $normalized = $Value.Trim().ToUpperInvariant()
    $placeholders = @("N/A", "NA", "UNKNOWN", "NONE", "DEFAULT STRING", "TO BE FILLED BY O.E.M.")
    if ($placeholders -contains $normalized) { return $true }
    # All-zero GUID or all-zero string, with or without separators.
    if ($normalized -match '^0{8}-0{4}-0{4}-0{4}-0{12}$' -or $normalized -match '^0+$') { return $true }
    return $false
}

function Get-TMDeviceIdentity {
    param (
        [string]$SystemUuid,
        [string]$BaseboardSerial,
        [string]$Manufacturer,
        [string]$Model,
        [string]$StatePath
    )

    $parsedUuid = [guid]::Empty
    if (-not (Test-PlaceholderIdentifier $SystemUuid) -and [guid]::TryParse($SystemUuid.Trim(), [ref]$parsedUuid) -and $parsedUuid -ne [guid]::Empty) {
        return [PSCustomObject]@{
            DeviceId = "UUID:" + $parsedUuid.ToString()
            Source   = "UUID"
        }
    }

    # The serial is the only hardware field unique per machine.
    if (-not (Test-PlaceholderIdentifier $BaseboardSerial)) {
        $fingerprint = @($BaseboardSerial, $Manufacturer, $Model) | ForEach-Object {
            if ($null -ne $_) { $_.Trim().ToLowerInvariant() } else { "" }
        }
        $sha = [System.Security.Cryptography.SHA256]::Create()
        try {
            $hashBytes = $sha.ComputeHash([System.Text.Encoding]::UTF8.GetBytes(($fingerprint -join "|")))
        } finally {
            $sha.Dispose()
        }
        $hex = [System.BitConverter]::ToString($hashBytes).Replace("-", "").ToLowerInvariant()
        return [PSCustomObject]@{
            DeviceId = "HW:$hex"
            Source   = "Hardware"
        }
    }

    $candidates = if ($StatePath) {
        @($StatePath)
    } else {
        @(
            (Join-Path $env:ProgramData "TM-WinCare\device-id.json"),
            # shortcut: ProgramData fallback to LOCALAPPDATA, upgrade if per-machine identity is required
            (Join-Path $env:LOCALAPPDATA "TM-WinCare\device-id.json")
        )
    }

    $deviceId = $null
    foreach ($path in $candidates) {
        if (Test-Path -LiteralPath $path) {
            try {
                $stored = (Get-Content -LiteralPath $path -Raw -ErrorAction Stop | ConvertFrom-Json).DeviceId
                if ($stored -is [string] -and $stored -match '^LOCAL:[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$') {
                    $deviceId = $stored.ToLowerInvariant()
                }
            } catch {
                $deviceId = $null
            }
        }
        if (-not $deviceId) {
            $deviceId = "LOCAL:" + [guid]::NewGuid().ToString()
            try {
                $dir = Split-Path -Parent $path
                if (-not (Test-Path -LiteralPath $dir)) {
                    New-Item -ItemType Directory -Path $dir -Force -ErrorAction Stop | Out-Null
                }
                @{ DeviceId = $deviceId } | ConvertTo-Json -Compress | Set-Content -LiteralPath $path -Encoding ASCII -ErrorAction Stop
            } catch {
                $deviceId = $null
            }
        }
        if ($deviceId) { break }
    }

    return [PSCustomObject]@{
        DeviceId = $deviceId
        Source   = "Local"
    }
}

function ConvertFrom-OsppStatus {
    param (
        [string[]]$Text
    )

    $fieldMap = [ordered]@{
        'LICENSE NAME'                               = 'OfficeLicenseName'
        'LICENSE DESCRIPTION'                        = 'OfficeLicenseDescription'
        'LICENSE STATUS'                             = 'OfficeLicenseStatus'
        'ERROR CODE'                                 = 'OfficeErrorCode'
        'LAST 5 CHARACTERS OF INSTALLED PRODUCT KEY' = 'OfficePartialProductKey'
        'SKU ID'                                     = 'OfficeSkuId'
    }

    $records = @()
    $current = $null

    foreach ($chunk in $Text) {
        if ($null -eq $chunk) { continue }
        foreach ($line in ($chunk -split "`r?`n")) {
            $colon = $line.IndexOf(':')
            if ($colon -lt 1) { continue }
            $label = $line.Substring(0, $colon).Trim().ToUpperInvariant()
            if (-not $fieldMap.Contains($label)) { continue }
            $value = $line.Substring($colon + 1).Trim()

            if ($label -eq 'LICENSE NAME') {
                $current = [PSCustomObject][ordered]@{
                    OfficeLicenseName        = ''
                    OfficeLicenseDescription = ''
                    OfficeLicenseStatus      = ''
                    OfficeErrorCode          = ''
                    OfficePartialProductKey  = ''
                    OfficeSkuId              = ''
                }
                $records += $current
            }
            if ($null -eq $current) { continue }
            $current.($fieldMap[$label]) = $value
        }
    }

    return $records
}

function Resolve-OfficeKeyMatch {
    param (
        [string]$PartialKey,
        [string[]]$Candidates
    )

    $suffix = if ($null -eq $PartialKey) { '' } else { $PartialKey.Trim().ToUpperInvariant() }
    # Only the last five characters of a product key are ever published by ospp.
    if ($suffix.Length -gt 5) { $suffix = $suffix.Substring($suffix.Length - 5) }

    if ($null -eq $Candidates -or $Candidates.Count -eq 0 -or [string]::IsNullOrEmpty($suffix)) {
        return [PSCustomObject]@{
            Status  = 'Unavailable'
            Matches = @()
            FullKey = $null
        }
    }

    # Compare the candidate's own tail, never -like "*suffix": a malformed candidate must not match.
    # $keyMatches, not $matches: $Matches is the automatic variable -match writes into.
    $keyMatches = @($Candidates | Where-Object {
        $candidate = if ($null -eq $_) { '' } else { $_.Trim().ToUpperInvariant() }
        $candidate.Length -ge $suffix.Length -and $candidate.Substring($candidate.Length - $suffix.Length) -eq $suffix
    })

    if ($keyMatches.Count -eq 0) {
        return [PSCustomObject]@{
            Status  = 'NoCandidate'
            Matches = @()
            FullKey = $null
        }
    }
    if ($keyMatches.Count -eq 1) {
        return [PSCustomObject]@{
            Status  = 'Exact'
            Matches = $keyMatches
            FullKey = $keyMatches[0]
        }
    }

    return [PSCustomObject]@{
        Status  = 'Ambiguous'
        Matches = $keyMatches
        FullKey = $null
    }
}

function Get-TMOfficeLicenseRecords {
    param (
        [string]$OsppPath
    )

    $records = @()
    if ([string]::IsNullOrWhiteSpace($OsppPath) -or -not (Test-Path -LiteralPath $OsppPath)) {
        return ,$records
    }

    $output = $null
    try {
        $output = @(& cscript.exe //nologo $OsppPath /dstatusall 2>$null)
    } catch {
        $output = $null
    }

    # /dstatusall is unavailable on some builds; /dstatus still lists the installed keys.
    if (-not ($output -and (($output -join "`n") -match 'LICENSE NAME:'))) {
        try {
            $output = @(& cscript.exe //nologo $OsppPath /dstatus 2>$null)
        } catch {
            $output = $null
        }
    }
    if (-not $output) { return ,$records }

    $parsed = @(ConvertFrom-OsppStatus -Text $output)
    if ($parsed.Count -eq 0) { return ,$records }

    # Best-effort full keys: Office Registration stores the same DigitalProductId blob as Windows.
    $candidates = @()
    try {
        $registrationPaths = @(
            "HKLM:\SOFTWARE\Microsoft\Office\*\Registration\*",
            "HKLM:\SOFTWARE\Wow6432Node\Microsoft\Office\*\Registration\*"
        )
        foreach ($path in $registrationPaths) {
            foreach ($item in @(Get-ItemProperty -Path $path -ErrorAction SilentlyContinue)) {
                if (-not $item.DigitalProductId) { continue }
                $key = ConvertFrom-DigitalProductId -DigitalProductId $item.DigitalProductId
                if ($key -and ($candidates -notcontains $key)) { $candidates += $key }
            }
        }
    } catch {
        $candidates = @()
    }

    $installType = if ($OsppPath -match '\\root\\Office') { 'ClickToRun' } else { 'MSI' }

    $version = ''
    try {
        $version = [string](Get-ItemProperty -Path 'HKLM:\SOFTWARE\Microsoft\Office\ClickToRun\Configuration' -Name 'VersionToReport' -ErrorAction Stop).VersionToReport
    } catch {
        $version = ''
    }

    foreach ($record in $parsed) {
        $match = Resolve-OfficeKeyMatch -PartialKey $record.OfficePartialProductKey -Candidates $candidates
        $productName = ($record.OfficeLicenseName -replace 'Office \d+, ', '' -replace ' edition', '' -replace 'Microsoft ', '').Trim()
        $records += [PSCustomObject][ordered]@{
            OfficeLicenseName        = $record.OfficeLicenseName
            OfficeLicenseDescription = $record.OfficeLicenseDescription
            OfficeLicenseStatus      = $record.OfficeLicenseStatus
            OfficeErrorCode          = $record.OfficeErrorCode
            OfficePartialProductKey  = $record.OfficePartialProductKey
            OfficeSkuId              = $record.OfficeSkuId
            OfficeProductName        = $productName
            OfficeProductId          = ''
            FullKeyCandidate         = if ($match.FullKey) { $match.FullKey } else { '' }
            FullKeySource            = if ($match.Status -eq 'Exact') { 'OfficeRegistration' } else { '' }
            FullKeyMatchStatus       = $match.Status
            OfficeInstallType        = $installType
            OfficeVersion            = $version
            OsppPath                 = $OsppPath
        }
    }

    return ,$records
}
