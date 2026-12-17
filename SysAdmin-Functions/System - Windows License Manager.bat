<# :
@echo off
chcp 65001 >nul
title System - Windows License Manager

:: Auto-Elevate to Administrator
net session >nul 2>&1
if %errorlevel% neq 0 (
    echo [!] Requesting Administrator privileges...
    powershell -NoProfile -ExecutionPolicy Bypass -Command "Start-Process -FilePath '%~f0' -Verb RunAs"
    exit /b
)

:: Execute embedded PowerShell script
powershell -NoProfile -ExecutionPolicy Bypass -Command "$scriptDir = '%~dp0'.TrimEnd('\'); Invoke-Expression ([System.IO.File]::ReadAllText('%~f0', [System.Text.Encoding]::UTF8))"
exit /b
#>

[Console]::OutputEncoding = [System.Text.Encoding]::UTF8
$ErrorActionPreference = "SilentlyContinue"

# ============================================================================
# PATH CONFIGURATION & RESOURCES
# ============================================================================
$RootDir       = Split-Path -Parent $scriptDir
$ResourceDir   = Join-Path $RootDir "SysAdmin-Resources"
$KeyJsonPath   = Join-Path $ResourceDir "Windows-Key.json"
$LanJsonPath   = Join-Path $ResourceDir "Windows-License-LAN.json"
$MaskedPwdPath = Join-Path $ResourceDir "Masked-Password.ps1"
$SlmgrPath     = "$env:SystemRoot\System32\slmgr.vbs"

if (-not (Test-Path $ResourceDir)) {
    New-Item -ItemType Directory -Path $ResourceDir -Force | Out-Null
}

# ============================================================================
# HELPER FUNCTIONS
# ============================================================================
function Invoke-Slmgr {
    param(
        [string[]]$Arguments,
        [string]$RemoteHost = "",
        [string]$RemoteUser = "",
        [string]$RemotePass = ""
    )
    $cmdArgs = @("//Nologo", $SlmgrPath)
    if ($RemoteHost -ne "") {
        $cmdArgs += $RemoteHost
        if ($RemoteUser -ne "") { $cmdArgs += $RemoteUser }
        if ($RemotePass -ne "") { $cmdArgs += $RemotePass }
    }
    $cmdArgs += $Arguments

    $output = & cscript.exe $cmdArgs 2>&1 | Out-String
    return $output.Trim()
}

function Read-SafePassword {
    param([string]$Prompt = "Enter Password")
    if (Test-Path $MaskedPwdPath) {
        . $MaskedPwdPath
        if (Get-Command Read-MaskedPassword -ErrorAction SilentlyContinue) {
            return Read-MaskedPassword -Prompt $Prompt
        }
    }
    # Fallback built-in masked password reader if Masked-Password.ps1 is missing
    Write-Host -NoNewline "$Prompt`: "
    $pwd = ""
    while ($true) {
        $key = $Host.UI.RawUI.ReadKey("NoEcho,IncludeKeyDown")
        if ($key.VirtualKeyCode -eq 13) { Write-Host ""; break }
        elseif ($key.VirtualKeyCode -eq 8) {
            if ($pwd.Length -gt 0) {
                $pwd = $pwd.Substring(0, $pwd.Length - 1)
                Write-Host -NoNewline "`b `b"
            }
        } elseif ($key.Character -match '[\x20-\x7E]') {
            $pwd += $key.Character
            Write-Host -NoNewline "*"
        }
    }
    return $pwd
}

function Get-QuickLicenseStatus {
    $osInfo     = Get-CimInstance -ClassName Win32_OperatingSystem
    $sls        = Get-CimInstance -ClassName SoftwareLicensingService
    $oemKey     = $sls.OA3xOriginalProductKey
    $slpList    = Get-CimInstance -ClassName SoftwareLicensingProduct | Where-Object { $_.ApplicationId -eq "55c92734-d682-4d71-983e-d6ec3f16059f" -and $_.PartialProductKey }
    $activeSlp  = $slpList | Where-Object { $_.LicenseStatus -eq 1 } | Select-Object -First 1
    if (-not $activeSlp) { $activeSlp = $slpList | Select-Object -First 1 }

    $xprOut = Invoke-Slmgr -Arguments @("/xpr")
    $dliOut = Invoke-Slmgr -Arguments @("/dli")

    # Parse Channel & Partial Key
    $channel    = "Unknown"
    $partialKey = "None"
    if ($dliOut -match "Description:\s*(.+)") {
        $desc = $Matches[1].Trim()
        if ($desc -match "RETAIL") { $channel = "Retail" }
        elseif ($desc -match "OEM") { $channel = "OEM" }
        elseif ($desc -match "VOLUME_KMSCLIENT") { $channel = "Volume KMS" }
        elseif ($desc -match "VOLUME_MAK") { $channel = "Volume MAK" }
        else { $channel = $desc }
    }
    if ($activeSlp -and $activeSlp.PartialProductKey) {
        $partialKey = $activeSlp.PartialProductKey
    } elseif ($dliOut -match "Partial Product Key:\s*([A-Z0-9]{5})") {
        $partialKey = $Matches[1]
    }

    # Parse Activation Status
    $statusType = "Unlicensed"
    $statusText = "Unlicensed / Notification Mode"
    $statusColor = "Red"

    if ($xprOut -match "permanently activated") {
        $statusType  = "Permanent"
        $statusText  = "Permanent License ($channel)"
        $statusColor = "Green"
    } elseif ($xprOut -match "will expire\s+(.+)") {
        $expireDate  = $Matches[1].Trim()
        $statusType  = "KMS"
        $statusText  = "Volume KMS (Expires: $expireDate)"
        $statusColor = "Yellow"
    } elseif ($activeSlp -and $activeSlp.LicenseStatus -eq 1) {
        $statusType  = "Permanent"
        $statusText  = "Activated ($channel)"
        $statusColor = "Green"
    }

    # Compare OEM Key
    $hasOem      = -not [string]::IsNullOrWhiteSpace($oemKey)
    $isUsingOem  = $false
    if ($hasOem -and $partialKey.Length -eq 5) {
        $oemLast5 = $oemKey.Substring($oemKey.Length - 5)
        if ($oemLast5 -eq $partialKey) {
            $isUsingOem = $true
        }
    }

    return [PSCustomObject]@{
        OSEdition   = $osInfo.Caption
        Channel     = $channel
        PartialKey  = $partialKey
        StatusType  = $statusType
        StatusText  = $statusText
        StatusColor = $statusColor
        HasOem      = $hasOem
        OemKey      = $oemKey
        IsUsingOem  = $isUsingOem
        RawDli      = $dliOut
        RawXpr      = $xprOut
    }
}

function Pause-Screen {
    Write-Host ""
    Write-Host "Press any key to return..." -ForegroundColor DarkGray
    $null = $Host.UI.RawUI.ReadKey("NoEcho,IncludeKeyDown")
}

# ============================================================================
# FEATURE 1: DEEP AUDIT (/dlv)
# ============================================================================
function Invoke-DeepAudit {
    Clear-Host
    Write-Host "================================================================================" -ForegroundColor Cyan
    Write-Host "                        [1] DEEP LICENSE AUDIT (/dlv)" -ForegroundColor White
    Write-Host "================================================================================" -ForegroundColor Cyan
    Write-Host "[*] Querying Software Licensing Service (cscript slmgr.vbs /dlv)..." -ForegroundColor Yellow

    $dlv = Invoke-Slmgr -Arguments @("/dlv")
    $fields = [ordered]@{
        "Edition Name"            = if ($dlv -match "Name:\s*(.+)") { $Matches[1].Trim() } else { "N/A" }
        "Description"             = if ($dlv -match "Description:\s*(.+)") { $Matches[1].Trim() } else { "N/A" }
        "Product Key Channel"     = if ($dlv -match "Product Key Channel:\s*(.+)") { $Matches[1].Trim() } else { "N/A" }
        "Partial Product Key"     = if ($dlv -match "Partial Product Key:\s*(.+)") { $Matches[1].Trim() } else { "N/A" }
        "License Status"          = if ($dlv -match "License Status:\s*(.+)") { $Matches[1].Trim() } else { "N/A" }
        "Activation ID"           = if ($dlv -match "Activation ID:\s*(.+)") { $Matches[1].Trim() } else { "N/A" }
        "Application ID"          = if ($dlv -match "Application ID:\s*(.+)") { $Matches[1].Trim() } else { "N/A" }
        "Extended PID"            = if ($dlv -match "Extended PID:\s*(.+)") { $Matches[1].Trim() } else { "N/A" }
        "Installation ID"         = if ($dlv -match "Installation ID:\s*(.+)") { $Matches[1].Trim() } else { "N/A" }
        "Remaining Rearm Count"   = if ($dlv -match "Remaining Windows rearm count:\s*(.+)") { $Matches[1].Trim() } else { "N/A" }
        "KMS Client Machine ID"   = if ($dlv -match "Client Machine ID \(CMID\):\s*(.+)") { $Matches[1].Trim() } else { "N/A (Non-KMS)" }
        "KMS Server Name"         = if ($dlv -match "Registered KMS machine name:\s*(.+)") { $Matches[1].Trim() } else { "N/A" }
        "Trusted Time"            = if ($dlv -match "Trusted time:\s*(.+)") { $Matches[1].Trim() } else { "N/A" }
    }

    Write-Host ""
    foreach ($k in $fields.Keys) {
        Write-Host ("  {0,-25} : " -f $k) -NoNewline -ForegroundColor Gray
        Write-Host $fields[$k] -ForegroundColor White
    }
    Write-Host "--------------------------------------------------------------------------------" -ForegroundColor DarkGray
    Pause-Screen
}

# ============================================================================
# FEATURE 2: CLEAN & REMOVE LICENSE (/upk + /cpky)
# ============================================================================
function Invoke-CleanRemoveLicense {
    Clear-Host
    Write-Host "================================================================================" -ForegroundColor Cyan
    Write-Host "                 [2] CLEAN & REMOVE LICENSE (/upk + /cpky)" -ForegroundColor White
    Write-Host "================================================================================" -ForegroundColor Cyan
    Write-Host "[!] WARNING: This action will:" -ForegroundColor Yellow
    Write-Host "    1. Uninstall the current Product Key from Windows (/upk)." -ForegroundColor Gray
    Write-Host "    2. Wipe the cached Product Key from Windows Registry (/cpky)." -ForegroundColor Gray
    Write-Host "    Your Windows will revert to 'Unlicensed' state until a new key is installed." -ForegroundColor Gray
    Write-Host ""
    $confirm = Read-Host "Are you sure you want to completely remove the current license? (Y/N)"
    if ($confirm -notmatch "^[Yy]$") {
        Write-Host "[*] Operation cancelled." -ForegroundColor Yellow
        Pause-Screen
        return
    }

    Write-Host "`n[*] Step 1/2: Uninstalling Product Key (slmgr.vbs /upk)..." -ForegroundColor Cyan
    $resUpk = Invoke-Slmgr -Arguments @("/upk")
    Write-Host "    -> $resUpk" -ForegroundColor White

    Write-Host "[*] Step 2/2: Clearing Product Key from Registry (slmgr.vbs /cpky)..." -ForegroundColor Cyan
    $resCpky = Invoke-Slmgr -Arguments @("/cpky")
    Write-Host "    -> $resCpky" -ForegroundColor Green

    Write-Host "`n[+] License cleaned successfully." -ForegroundColor Green
    Pause-Screen
}

# ============================================================================
# FEATURE 3: INSTALL & ACTIVATE KEY (/ipk, /ato, /dti, /atp)
# ============================================================================
function Invoke-InstallActivateMenu {
    while ($true) {
        Clear-Host
        Write-Host "================================================================================" -ForegroundColor Cyan
        Write-Host "                    [3] INSTALL & ACTIVATE PRODUCT KEY" -ForegroundColor White
        Write-Host "================================================================================" -ForegroundColor Cyan
        Write-Host "  [1] Install New 25-Character Product Key (/ipk) & Auto-Activate (/ato)"
        Write-Host "  [2] Force Online Activation Only (/ato)"
        Write-Host "  [3] Offline Phone Activation - Step 1: Get Installation ID (/dti)"
        Write-Host "  [4] Offline Phone Activation - Step 2: Enter Confirmation ID (/atp)"
        Write-Host "  [0] Back to Main Menu"
        Write-Host "--------------------------------------------------------------------------------" -ForegroundColor DarkGray
        $sub = Read-Host "Select an option"

        switch ($sub) {
            "1" {
                $key = (Read-Host "`nEnter 25-character Product Key (XXXXX-XXXXX-XXXXX-XXXXX-XXXXX)").Trim().ToUpper()
                if ($key -notmatch "^[A-Z0-9]{5}-[A-Z0-9]{5}-[A-Z0-9]{5}-[A-Z0-9]{5}-[A-Z0-9]{5}$") {
                    Write-Host "[!] Invalid Product Key format! Must be 5 groups of 5 alphanumeric characters." -ForegroundColor Red
                    Pause-Screen
                    continue
                }
                Write-Host "[*] Installing Product Key..." -ForegroundColor Cyan
                $resIpk = Invoke-Slmgr -Arguments @("/ipk", $key)
                Write-Host "    -> $resIpk" -ForegroundColor White
                if ($resIpk -match "successfully") {
                    Write-Host "[*] Attempting Online Activation (/ato)..." -ForegroundColor Cyan
                    $resAto = Invoke-Slmgr -Arguments @("/ato")
                    Write-Host "    -> $resAto" -ForegroundColor Green
                }
                Pause-Screen
            }
            "2" {
                Write-Host "`n[*] Forcing Online Activation (/ato)..." -ForegroundColor Cyan
                $resAto = Invoke-Slmgr -Arguments @("/ato")
                Write-Host "    -> $resAto" -ForegroundColor Green
                Pause-Screen
            }
            "3" {
                Write-Host "`n[*] Retrieving Installation ID (/dti)..." -ForegroundColor Cyan
                $resDti = Invoke-Slmgr -Arguments @("/dti")
                Write-Host "    -> $resDti" -ForegroundColor Yellow
                if ($resDti -match "([0-9]{50,})") {
                    Set-Clipboard -Value $Matches[1]
                    Write-Host "[+] Installation ID copied to Clipboard!" -ForegroundColor Green
                }
                Pause-Screen
            }
            "4" {
                $cid = (Read-Host "`nEnter Confirmation ID (numbers only, no spaces)").Trim() -replace "\s+", ""
                if ($cid -notmatch "^\d+$") {
                    Write-Host "[!] Invalid Confirmation ID. Numbers only." -ForegroundColor Red
                    Pause-Screen
                    continue
                }
                Write-Host "[*] Applying Confirmation ID (/atp)..." -ForegroundColor Cyan
                $resAtp = Invoke-Slmgr -Arguments @("/atp", $cid)
                Write-Host "    -> $resAtp" -ForegroundColor Green
                Pause-Screen
            }
            "0" { return }
        }
    }
}

# ============================================================================
# FEATURE 4: TRIAL REARM (/rearm)
# ============================================================================
function Invoke-TrialRearm {
    Clear-Host
    Write-Host "================================================================================" -ForegroundColor Cyan
    Write-Host "                        [4] TRIAL LICENSE REARM (/rearm)" -ForegroundColor White
    Write-Host "================================================================================" -ForegroundColor Cyan
    $os = Get-CimInstance Win32_OperatingSystem
    $dlv = Invoke-Slmgr -Arguments @("/dlv")
    $rearmCount = if ($dlv -match "Remaining Windows rearm count:\s*(\d+)") { [int]$Matches[1] } else { 0 }

    Write-Host "  OS Edition             : $($os.Caption)" -ForegroundColor Gray
    Write-Host "  Remaining Rearm Count  : $rearmCount" -ForegroundColor Yellow
    Write-Host ""

    if ($os.Caption -match "Windows 10|Windows 11" -and $os.Caption -notmatch "Evaluation|EnterpriseS|LTSC") {
        Write-Host "[!] Note: Standard Windows 10/11 consumer editions generally do not support /rearm." -ForegroundColor Yellow
    }
    if ($rearmCount -le 0) {
        Write-Host "[!] Remaining rearm count is 0. Cannot reset trial timer." -ForegroundColor Red
        Pause-Screen
        return
    }

    $confirm = Read-Host "Execute 'slmgr.vbs /rearm' now? A system reboot will be required (Y/N)"
    if ($confirm -match "^[Yy]$") {
        $res = Invoke-Slmgr -Arguments @("/rearm")
        Write-Host "    -> $res" -ForegroundColor Green
        $rb = Read-Host "Restart computer now to apply changes? (Y/N)"
        if ($rb -match "^[Yy]$") { Restart-Computer -Force }
    }
    Pause-Screen
}

# ============================================================================
# FEATURE 5: REMOTE PC LICENSE MANAGER (LAN JSON)
# ============================================================================
function Invoke-RemoteLanManager {
    Clear-Host
    Write-Host "================================================================================" -ForegroundColor Cyan
    Write-Host "                   [5] REMOTE PC LICENSE MANAGER (LAN ONLY)" -ForegroundColor White
    Write-Host "================================================================================" -ForegroundColor Cyan

    # Security Check: Block if running from Cloud/GitHub without local Windows-License-LAN.json
    if (-not (Test-Path $LanJsonPath)) {
        Write-Host ""
        Write-Host "  [SECURITY NOTICE - CLOUD / GITHUB EXECUTION DETECTED]" -ForegroundColor Red
        Write-Host "  File 'Windows-License-LAN.json' was not found in local SysAdmin-Resources." -ForegroundColor Yellow
        Write-Host "  For security reasons (to prevent exposing LAN credentials on GitHub/Cloud)," -ForegroundColor White
        Write-Host "  Remote LAN Management is restricted to local execution only." -ForegroundColor White
        Write-Host "  -> Please download the full app package to your local machine to use this feature." -ForegroundColor Cyan
        Write-Host ""
        Pause-Screen
        return
    }

    while ($true) {
        Clear-Host
        Write-Host "================================================================================" -ForegroundColor Cyan
        Write-Host "                   [5] REMOTE PC LICENSE MANAGER (LAN JSON)" -ForegroundColor White
        Write-Host "================================================================================" -ForegroundColor Cyan

        $rawJson = Get-Content -Path $LanJsonPath -Raw -Encoding UTF8
        $lanList = @()
        if (-not [string]::IsNullOrWhiteSpace($rawJson)) {
            $parsed = $rawJson | ConvertFrom-Json
            if ($parsed -is [System.Array]) { $lanList = @($parsed) }
            elseif ($parsed) { $lanList = @($parsed) }
        }

        if ($lanList.Count -eq 0) {
            Write-Host "  [i] No saved hosts in Windows-License-LAN.json." -ForegroundColor Yellow
        } else {
            Write-Host ("  {0,-4} {1,-18} {2,-16} {3,-15} {4}" -f "ID", "Alias", "Host / IP", "Username", "Last Status") -ForegroundColor Gray
            Write-Host "  ------------------------------------------------------------------------------" -ForegroundColor DarkGray
            for ($i = 0; $i -lt $lanList.Count; $i++) {
                $item = $lanList[$i]
                Write-Host ("  [{0}]  {1,-18} {2,-16} {3,-15} {4}" -f ($i + 1), $item.Alias, $item.Host, $item.Username, $item.LastStatus) -ForegroundColor White
            }
        }

        Write-Host ""
        Write-Host "  [A] Add New Host to JSON      [S] Scan All Saved Hosts      [0] Back" -ForegroundColor Cyan
        Write-Host "--------------------------------------------------------------------------------" -ForegroundColor DarkGray
        $choice = Read-Host "Select Host ID to manage or Action"

        if ($choice -eq "0") { return }
        elseif ($choice -match "^[Aa]$") {
            $alias = Read-Host "Enter Alias (e.g., PC-KeToan-01)"
            $rHost = Read-Host "Enter Hostname or IP"
            $rUser = Read-Host "Enter Admin Username (e.g., Administrator)"
            $rPass = Read-SafePassword -Prompt "Enter Password"

            $newObj = [PSCustomObject]@{
                Alias      = $alias
                Host       = $rHost
                Username   = $rUser
                Password   = $rPass
                LastStatus = "Not Scanned"
            }
            $lanList += $newObj
            $lanList | ConvertTo-Json -Depth 5 | Set-Content -Path $LanJsonPath -Encoding UTF8
            Write-Host "[+] Saved to Windows-License-LAN.json!" -ForegroundColor Green
            Start-Sleep -Seconds 1
        }
        elseif ($choice -match "^[Ss]$") {
            for ($i = 0; $i -lt $lanList.Count; $i++) {
                $target = $lanList[$i]
                Write-Host "[*] Scanning $($target.Alias) ($($target.Host))..." -ForegroundColor Cyan
                $ping = Test-NetConnection -ComputerName $target.Host -Port 135 -WarningAction SilentlyContinue
                if (-not $ping.TcpTestSucceeded) {
                    $target.LastStatus = "Unreachable / RPC Blocked"
                    Write-Host "    -> Failed: Port 135 (RPC/WMI) unreachable." -ForegroundColor Red
                    continue
                }
                $xpr = Invoke-Slmgr -Arguments @("/xpr") -RemoteHost $target.Host -RemoteUser $target.Username -RemotePass $target.Password
                if ($xpr -match "permanently activated") {
                    $target.LastStatus = "Permanent License"
                    Write-Host "    -> Permanent License" -ForegroundColor Green
                } elseif ($xpr -match "will expire\s+(.+)") {
                    $target.LastStatus = "KMS (Exp: $($Matches[1].Trim()))"
                    Write-Host "    -> $($target.LastStatus)" -ForegroundColor Yellow
                } else {
                    $target.LastStatus = "Error / Unlicensed"
                    Write-Host "    -> $xpr" -ForegroundColor Red
                }
            }
            $lanList | ConvertTo-Json -Depth 5 | Set-Content -Path $LanJsonPath -Encoding UTF8
            Pause-Screen
        }
        elseif ($choice -match "^\d+$" -and [int]$choice -ge 1 -and [int]$choice -le $lanList.Count) {
            $idx = [int]$choice - 1
            $target = $lanList[$idx]
            Write-Host "`nSelected: $($target.Alias) ($($target.Host))" -ForegroundColor Yellow
            Write-Host "  [1] Check Status (/xpr & /dli)"
            Write-Host "  [2] Force Online Activation (/ato)"
            Write-Host "  [3] Install New Key (/ipk)"
            Write-Host "  [4] Remove Host from JSON"
            $act = Read-Host "Choose remote action"

            if ($act -eq "1") {
                $xpr = Invoke-Slmgr -Arguments @("/xpr") -RemoteHost $target.Host -RemoteUser $target.Username -RemotePass $target.Password
                $dli = Invoke-Slmgr -Arguments @("/dli") -RemoteHost $target.Host -RemoteUser $target.Username -RemotePass $target.Password
                Write-Host "`n$dli`n$xpr" -ForegroundColor White
                if ($xpr -match "permanently activated") { $lanList[$idx].LastStatus = "Permanent License" }
                elseif ($xpr -match "will expire\s+(.+)") { $lanList[$idx].LastStatus = "KMS (Exp: $($Matches[1].Trim()))" }
                $lanList | ConvertTo-Json -Depth 5 | Set-Content -Path $LanJsonPath -Encoding UTF8
                Pause-Screen
            } elseif ($act -eq "2") {
                $res = Invoke-Slmgr -Arguments @("/ato") -RemoteHost $target.Host -RemoteUser $target.Username -RemotePass $target.Password
                Write-Host "`n$res" -ForegroundColor Green
                Pause-Screen
            } elseif ($act -eq "3") {
                $newKey = (Read-Host "Enter 25-char Product Key").Trim().ToUpper()
                $res = Invoke-Slmgr -Arguments @("/ipk", $newKey) -RemoteHost $target.Host -RemoteUser $target.Username -RemotePass $target.Password
                Write-Host "`n$res" -ForegroundColor Green
                Pause-Screen
            } elseif ($act -eq "4") {
                $lanList = @($lanList | Where-Object { $_ -ne $target })
                $lanList | ConvertTo-Json -Depth 5 | Set-Content -Path $LanJsonPath -Encoding UTF8
                Write-Host "[+] Host removed." -ForegroundColor Yellow
                Start-Sleep -Seconds 1
            }
        }
    }
}

# ============================================================================
# FEATURE 6: RESTORE ORIGINAL BIOS/UEFI OEM KEY
# ============================================================================
function Invoke-RestoreOemKey {
    param($StatusObj)
    if (-not $StatusObj.HasOem) {
        # Disabled if no OEM key exists
        return
    }
    Clear-Host
    Write-Host "================================================================================" -ForegroundColor Cyan
    Write-Host "                   [6] RESTORE ORIGINAL BIOS/UEFI OEM KEY" -ForegroundColor White
    Write-Host "================================================================================" -ForegroundColor Cyan
    Write-Host "  Embedded BIOS OEM Key : $($StatusObj.OemKey)" -ForegroundColor Green
    Write-Host "  Current Active Key    : $($StatusObj.PartialKey) ($($StatusObj.Channel))" -ForegroundColor Yellow
    Write-Host ""
    Write-Host "[*] This will clean current key (/upk + /cpky), install the BIOS OEM key, and activate online." -ForegroundColor Gray
    $confirm = Read-Host "Proceed with restoring original OEM Key? (Y/N)"
    if ($confirm -notmatch "^[Yy]$") { return }

    Write-Host "`n[*] Step 1/3: Cleaning existing key..." -ForegroundColor Cyan
    $null = Invoke-Slmgr -Arguments @("/upk")
    $null = Invoke-Slmgr -Arguments @("/cpky")

    Write-Host "[*] Step 2/3: Installing BIOS OEM Key..." -ForegroundColor Cyan
    $resIpk = Invoke-Slmgr -Arguments @("/ipk", $StatusObj.OemKey)
    Write-Host "    -> $resIpk" -ForegroundColor White

    Write-Host "[*] Step 3/3: Activating Online (/ato)..." -ForegroundColor Cyan
    $resAto = Invoke-Slmgr -Arguments @("/ato")
    Write-Host "    -> $resAto" -ForegroundColor Green
    Pause-Screen
}

# ============================================================================
# FEATURE 7: BUILT-IN KEY & EDITION UPGRADE (JSON FIRST + ONLINE SCRAPER)
# ============================================================================
function Sync-KeysFromMicrosoftOnline {
    Write-Host "`n[*] Fetching official GVLK keys from Microsoft Learn..." -ForegroundColor Cyan
    $urls = @(
        "https://learn.microsoft.com/en-us/windows-server/get-started/kms-client-activation-keys",
        "https://learn.microsoft.com/en-us/windows/deployment/volume-activation/kms-client-setup-keys"
    )
    $addedCount = 0
    $keyDb = [ordered]@{}
    if (Test-Path $KeyJsonPath) {
        $existing = Get-Content $KeyJsonPath -Raw -Encoding UTF8 | ConvertFrom-Json
        foreach ($prop in $existing.PSObject.Properties) {
            $keyDb[$prop.Name] = @($prop.Value)
        }
    }

    foreach ($url in $urls) {
        try {
            $resp = Invoke-WebRequest -Uri $url -UseBasicParsing -TimeoutSec 15
            $html = $resp.Content
            # Extract table rows containing Edition Name and 25-char GVLK
            $rows = [regex]::Matches($html, "<tr[^>]*>(.*?)</tr>", [System.Text.RegularExpressions.RegexOptions]::Singleline)
            foreach ($row in $rows) {
                $rowHtml = $row.Groups[1].Value
                if ($rowHtml -match "([A-Z0-9]{5}-[A-Z0-9]{5}-[A-Z0-9]{5}-[A-Z0-9]{5}-[A-Z0-9]{5})") {
                    $foundKey = $Matches[1]
                    $cells = [regex]::Matches($rowHtml, "<td[^>]*>(.*?)</td>", [System.Text.RegularExpressions.RegexOptions]::Singleline)
                    if ($cells.Count -ge 2) {
                        $edName = ($cells[0].Groups[1].Value -replace "<[^>]+>", "").Trim()
                        $edName = [System.Net.WebUtility]::HtmlDecode($edName)
                        if ($edName -match "Windows" -and $edName.Length -lt 80) {
                            if (-not $keyDb.Contains($edName)) {
                                $keyDb[$edName] = @()
                            }
                            $exists = $keyDb[$edName] | Where-Object { $_.Key -eq $foundKey }
                            if (-not $exists) {
                                $keyDb[$edName] += [PSCustomObject]@{
                                    Label = "GVLK (Scraped from Microsoft Learn)"
                                    Key   = $foundKey
                                }
                                $addedCount++
                            }
                        }
                    }
                }
            }
        } catch {
            Write-Host "[!] Failed to fetch $url : $($_.Exception.Message)" -ForegroundColor Red
        }
    }

    if ($addedCount -gt 0) {
        $keyDb | ConvertTo-Json -Depth 5 | Set-Content -Path $KeyJsonPath -Encoding UTF8
        Write-Host "[+] Added $addedCount new keys from Microsoft Learn into Windows-Key.json!" -ForegroundColor Green
    } else {
        Write-Host "[i] No new keys found (or local JSON is already up to date)." -ForegroundColor Yellow
    }
    Pause-Screen
}

function Invoke-KeyRepositoryAndUpgrade {
    while ($true) {
        Clear-Host
        Write-Host "================================================================================" -ForegroundColor Cyan
        Write-Host "              [7] BUILT-IN KEY REPOSITORY & EDITION UPGRADE" -ForegroundColor White
        Write-Host "================================================================================" -ForegroundColor Cyan

        if (-not (Test-Path $KeyJsonPath)) {
            Write-Host "[!] File 'Windows-Key.json' not found at $KeyJsonPath" -ForegroundColor Red
            Write-Host "    Press [U] to scrape keys directly from Microsoft Learn online." -ForegroundColor Yellow
            $editions = @()
        } else {
            $jsonObj = Get-Content $KeyJsonPath -Raw -Encoding UTF8 | ConvertFrom-Json
            $editions = @($jsonObj.PSObject.Properties.Name)
            for ($i = 0; $i -lt $editions.Count; $i++) {
                $ed = $editions[$i]
                $cnt = @($jsonObj.$ed).Count
                Write-Host ("  [{0,2}] {1,-50} ({2} key(s))" -f ($i + 1), $ed, $cnt) -ForegroundColor White
            }
        }

        Write-Host ""
        Write-Host "  [U] Scrape / Update Keys from Microsoft Learn Online        [0] Back" -ForegroundColor Cyan
        Write-Host "--------------------------------------------------------------------------------" -ForegroundColor DarkGray
        $sel = Read-Host "Select Edition ID or Action"

        if ($sel -eq "0") { return }
        elseif ($sel -match "^[Uu]$") {
            Sync-KeysFromMicrosoftOnline
        }
        elseif ($sel -match "^\d+$" -and [int]$sel -ge 1 -and [int]$sel -le $editions.Count) {
            $chosenEd = $editions[[int]$sel - 1]
            $keysForEd = @($jsonObj.$chosenEd)

            Write-Host "`nAvailable Keys for [$chosenEd]:" -ForegroundColor Yellow
            for ($k = 0; $k -lt $keysForEd.Count; $k++) {
                Write-Host ("  [{0}] {1} -> {2}" -f ($k + 1), $keysForEd[$k].Label, $keysForEd[$k].Key) -ForegroundColor White
            }
            $kSel = Read-Host "Select Key number to apply (or 0 to cancel)"
            if ($kSel -match "^\d+$" -and [int]$kSel -ge 1 -and [int]$kSel -le $keysForEd.Count) {
                $targetKey = $keysForEd[[int]$kSel - 1].Key
                $currentOs = (Get-CimInstance Win32_OperatingSystem).Caption

                Write-Host "`n[*] Applying Key: $targetKey ..." -ForegroundColor Cyan
                # If upgrading from Home (Core) to Pro, use changepk.exe or DISM
                if ($currentOs -match "Home|Core" -and $chosenEd -match "Pro") {
                    Write-Host "[*] Windows Home detected! Initiating Edition Upgrade via changepk.exe..." -ForegroundColor Yellow
                    Start-Process -FilePath "$env:SystemRoot\System32\changepk.exe" -ArgumentList "/ProductKey", $targetKey -Wait
                    Write-Host "[+] Upgrade command sent. Please follow on-screen prompts or reboot if required." -ForegroundColor Green
                } else {
                    $resIpk = Invoke-Slmgr -Arguments @("/ipk", $targetKey)
                    Write-Host "    -> $resIpk" -ForegroundColor White
                    $resAto = Invoke-Slmgr -Arguments @("/ato")
                    Write-Host "    -> $resAto" -ForegroundColor Green
                }
                Pause-Screen
            }
        }
    }
}

# ============================================================================
# FEATURE 8: KMS SERVER CONFIGURATION (/skms & /ckms)
# ============================================================================
function Invoke-KmsServerConfig {
    while ($true) {
        Clear-Host
        Write-Host "================================================================================" -ForegroundColor Cyan
        Write-Host "                  [8] KMS SERVER CONFIGURATION (/skms & /ckms)" -ForegroundColor White
        Write-Host "================================================================================" -ForegroundColor Cyan
        Write-Host "  [1] Set Internal KMS Server Address (/skms <Host>:<Port>) & Activate (/ato)"
        Write-Host "  [2] Clear KMS Server Configuration (/ckms) - Fix 'Activated by organization'"
        Write-Host "  [0] Back to Main Menu"
        Write-Host "--------------------------------------------------------------------------------" -ForegroundColor DarkGray
        $opt = Read-Host "Select an option"

        if ($opt -eq "0") { return }
        elseif ($opt -eq "1") {
            $kmsHost = (Read-Host "`nEnter KMS Server IP or FQDN (e.g., 192.168.1.10 or kms.domain.local:1688)").Trim()
            if ([string]::IsNullOrWhiteSpace($kmsHost)) { continue }
            Write-Host "[*] Setting KMS Server to $kmsHost..." -ForegroundColor Cyan
            $resSkms = Invoke-Slmgr -Arguments @("/skms", $kmsHost)
            Write-Host "    -> $resSkms" -ForegroundColor White
            Write-Host "[*] Activating against KMS Server (/ato)..." -ForegroundColor Cyan
            $resAto = Invoke-Slmgr -Arguments @("/ato")
            Write-Host "    -> $resAto" -ForegroundColor Green
            Pause-Screen
        }
        elseif ($opt -eq "2") {
            Write-Host "`n[*] Clearing KMS Server cache (/ckms)..." -ForegroundColor Cyan
            $resCkms = Invoke-Slmgr -Arguments @("/ckms")
            Write-Host "    -> $resCkms" -ForegroundColor Green
            Pause-Screen
        }
    }
}

# ============================================================================
# FEATURE 9: EXPORT AUDIT LOG (TXT / CSV)
# ============================================================================
function Invoke-ExportAuditLog {
    param($StatusObj)
    Clear-Host
    Write-Host "================================================================================" -ForegroundColor Cyan
    Write-Host "                       [9] EXPORT LICENSE AUDIT REPORT" -ForegroundColor White
    Write-Host "================================================================================" -ForegroundColor Cyan
    $bios   = Get-CimInstance Win32_Bios
    $cs     = Get-CimInstance Win32_ComputerSystem
    $stamp  = Get-Date -Format "yyyyMMdd-HHmmss"
    $outCsv = Join-Path $env:USERPROFILE "Desktop\License-Audit-$($env:COMPUTERNAME)-$stamp.csv"
    $outTxt = Join-Path $env:USERPROFILE "Desktop\License-Audit-$($env:COMPUTERNAME)-$stamp.txt"

    $reportObj = [PSCustomObject]@{
        Timestamp     = (Get-Date -Format "yyyy-MM-dd HH:mm:ss")
        ComputerName  = $env:COMPUTERNAME
        Manufacturer  = $cs.Manufacturer
        Model         = $cs.Model
        SerialNumber  = $bios.SerialNumber
        OSEdition     = $StatusObj.OSEdition
        Channel       = $StatusObj.Channel
        PartialKey    = $StatusObj.PartialKey
        LicenseStatus = $StatusObj.StatusText
        BiosOemKey    = if ($StatusObj.HasOem) { $StatusObj.OemKey } else { "None" }
        UsingOemKey   = $StatusObj.IsUsingOem
    }

    $reportObj | Export-Csv -Path $outCsv -NoTypeInformation -Encoding UTF8
    $dlvRaw = Invoke-Slmgr -Arguments @("/dlv")
    "=== WINDOWS LICENSE AUDIT REPORT ===" | Out-File -FilePath $outTxt -Encoding UTF8
    ($reportObj | Format-List | Out-String) | Out-File -FilePath $outTxt -Append -Encoding UTF8
    "=== RAW SLMGR /DLV OUTPUT ===" | Out-File -FilePath $outTxt -Append -Encoding UTF8
    $dlvRaw | Out-File -FilePath $outTxt -Append -Encoding UTF8

    Write-Host "[+] Exported CSV Report : $outCsv" -ForegroundColor Green
    Write-Host "[+] Exported TXT Report : $outTxt" -ForegroundColor Green
    Pause-Screen
}

# ============================================================================
# MAIN MENU LOOP
# ============================================================================
while ($true) {
    Clear-Host
    Write-Host "================================================================================" -ForegroundColor Cyan
    Write-Host "                   SYSTEM - WINDOWS LICENSE MANAGER v1.0" -ForegroundColor White
    Write-Host "================================================================================" -ForegroundColor Cyan

    # Auto Quick Check Header
    $st = Get-QuickLicenseStatus
    Write-Host " [QUICK LICENSE STATUS]" -ForegroundColor Cyan
    Write-Host "  OS Edition   : " -NoNewline -ForegroundColor Gray; Write-Host $st.OSEdition -ForegroundColor White
    Write-Host "  Channel      : " -NoNewline -ForegroundColor Gray; Write-Host "$($st.Channel)  |  Partial Key: $($st.PartialKey)" -ForegroundColor White
    Write-Host "  Status       : " -NoNewline -ForegroundColor Gray; Write-Host $st.StatusText -ForegroundColor $st.StatusColor

    if ($st.HasOem) {
        Write-Host "  BIOS OEM Key : " -NoNewline -ForegroundColor Gray; Write-Host $st.OemKey -ForegroundColor White
        if ($st.IsUsingOem) {
            Write-Host "                 -> Using an OEM key" -ForegroundColor Green
        } else {
            Write-Host "                 -> The device has an OEM key, but you are not using it." -ForegroundColor Yellow
        }
    } else {
        Write-Host "  BIOS OEM Key : " -NoNewline -ForegroundColor Gray; Write-Host "Not Present on Motherboard" -ForegroundColor DarkGray
    }

    Write-Host "--------------------------------------------------------------------------------" -ForegroundColor DarkGray
    Write-Host " [DIAGNOSTIC & AUDIT]" -ForegroundColor Cyan
    Write-Host "  [1] Deep Audit (Detailed /dlv Table View)" -ForegroundColor White
    Write-Host "  [9] Export Audit Log (Save CSV & TXT Report to Desktop)" -ForegroundColor White

    Write-Host "`n [LICENSE OPERATIONS]" -ForegroundColor Cyan
    Write-Host "  [2] Clean & Remove License (Uninstall Key & Clear Registry: /upk + /cpky)" -ForegroundColor White
    Write-Host "  [3] Install & Activate Key (Enter 25-char Key / Online & Offline Phone)" -ForegroundColor White
    Write-Host "  [4] Trial Rearm (Reset Activation Timer /rearm)" -ForegroundColor White

    if ($st.HasOem) {
        Write-Host "  [6] Restore Original BIOS/UEFI OEM Key (Recover Motherboard License)" -ForegroundColor White
    } else {
        Write-Host "  [6] Restore Original BIOS/UEFI OEM Key (Unavailable - No OEM Key found)" -ForegroundColor DarkGray
    }

    Write-Host "  [7] Built-in Key Repository & Edition Upgrade (JSON + MS Learn Online)" -ForegroundColor White

    Write-Host "`n [ENTERPRISE & NETWORK]" -ForegroundColor Cyan
    Write-Host "  [5] Remote PC License Manager (Manage LAN Hosts via JSON)" -ForegroundColor White
    Write-Host "  [8] KMS Server Configuration (Set /skms & Clear /ckms)" -ForegroundColor White

    Write-Host "--------------------------------------------------------------------------------" -ForegroundColor DarkGray
    Write-Host "  [R] Refresh Status          [0] Exit" -ForegroundColor Yellow
    Write-Host "================================================================================" -ForegroundColor Cyan

    $choice = (Read-Host "Select an option").Trim().ToUpper()

    switch ($choice) {
        "1" { Invoke-DeepAudit }
        "2" { Invoke-CleanRemoveLicense }
        "3" { Invoke-InstallActivateMenu }
        "4" { Invoke-TrialRearm }
        "5" { Invoke-RemoteLanManager }
        "6" {
            if ($st.HasOem) {
                Invoke-RestoreOemKey -StatusObj $st
            }
            # If no OEM key, selection is ignored (disabled)
        }
        "7" { Invoke-KeyRepositoryAndUpgrade }
        "8" { Invoke-KmsServerConfig }
        "9" { Invoke-ExportAuditLog -StatusObj $st }
        "R" { continue }
        "0" { exit 0 }
    }
}