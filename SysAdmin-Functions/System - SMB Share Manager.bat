<# :
@cls
@echo off
title System - SMB Share Manager

:: 1. Check and request Administrator privileges
net session >nul 2>&1
if %errorLevel% neq 0 (
    powershell -NoProfile -ExecutionPolicy Bypass -Command "Start-Process '%~f0' -Verb RunAs"
    exit /b
)

:: 2. Capture original script directory before copying to Temp
set "ORIGIN_DIR=%~dp0"

:: 3. Initialize temporary .ps1 file path in Windows Temp directory
set "ps1_temp=%temp%\run_ps1_%random%.ps1"

:: 4. Copy content of this .bat file into temporary .ps1
copy /y "%~f0" "%ps1_temp%" >nul

:: 5. Invoke PowerShell to execute the temporary .ps1 script
powershell -NoProfile -ExecutionPolicy Bypass -File "%ps1_temp%"

:: 6. Clean up temporary file
del "%ps1_temp%" >nul 2>&1

:: 7. Exit Batch
exit /b
#>

# =========================================================
# POWERSHELL CORE STARTS HERE
# =========================================================
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8

try {
    Import-Module SmbShare -ErrorAction SilentlyContinue
} catch {}

# ------------------------------------------------------------------------------
# [FLAG: LOAD_EXTERNAL_RESOURCE] - Auto-resolve Fix-SMB.ps1 (Local & irm/Bootstrapper)
# ------------------------------------------------------------------------------
$OriginDir  = if ($env:ORIGIN_DIR) { $env:ORIGIN_DIR.TrimEnd('\') } else { $PSScriptRoot }
$ParentRoot = Split-Path -Parent $OriginDir

$CandidatePaths = @(
    (Join-Path $ParentRoot "SysAdmin-Resources\Fix-SMB.ps1"),                     # 1. Chay truc tiep trong SysAdmin-Tools\SysAdmin-Functions\
    (Join-Path $ParentRoot "SysAdmin-Tools\SysAdmin-Resources\Fix-SMB.ps1"),       # 2. Chay qua irm / Bootstrapper o thu muc cha ngoai
    (Join-Path $env:LOCALAPPDATA "SysAdmin-Tools\SysAdmin-Resources\Fix-SMB.ps1"), # 3. Du phong duong dan AppData Local
    (Join-Path $OriginDir  "SysAdmin-Resources\Fix-SMB.ps1")                       # 4. Du phong neu dat cung cap thu muc goc
)

$ResourceLib = $CandidatePaths | Where-Object { Test-Path $_ } | Select-Object -First 1
$LibLoaded   = $false

if ($ResourceLib) {
    . $ResourceLib
    $LibLoaded = $true
} else {
    $ResourceLib = $CandidatePaths[0]
}

# ------------------------------------------------------------------------------
# [FLAG: HEADER_UI] - Display Application Banner
# ------------------------------------------------------------------------------
function Show-ASTSmbHeader {
    Clear-Host
    Write-Host "===================================================================================" -ForegroundColor Cyan
    Write-Host "                             System - SMB Share Manager   " -ForegroundColor Yellow
    Write-Host "   Copyright (c) 2026 Trung Nguyen (trungnm.work@gmail.com). All rights reserved.   " -ForegroundColor Yellow
    Write-Host "             Licensed under the GNU General Public License v3.0 (GPLv3).   " -ForegroundColor Yellow
    Write-Host "===================================================================================" -ForegroundColor Cyan
    Write-Host ""
}

# ------------------------------------------------------------------------------
# [FLAG: STATUS_CHECK] - Display Current SMB Client & Server Protocol Status
# ------------------------------------------------------------------------------
function Get-ASTSmbStatus {
    Write-Host "[*] Checking current SMB configuration..." -ForegroundColor Cyan
    try {
        $smbClient = Get-SmbClientConfiguration -ErrorAction Stop
        $smbServer = Get-SmbServerConfiguration -ErrorAction SilentlyContinue
        $smb1Feature = Get-WindowsOptionalFeature -Online -FeatureName "SMB1Protocol" -ErrorAction SilentlyContinue

        Write-Host "---------------------------------------------------------------------------" -ForegroundColor Gray
        Write-Host "  - RequireSecuritySignature (Mandatory Signing) : " -NoNewline
        if ($smbClient.RequireSecuritySignature) { Write-Host "ENABLED (True)" -ForegroundColor Green } else { Write-Host "DISABLED (False)" -ForegroundColor Red }

        Write-Host "  - EnableSecuritySignature  (Allow Signing)     : " -NoNewline
        if ($smbClient.EnableSecuritySignature) { Write-Host "ENABLED (True)" -ForegroundColor Green } else { Write-Host "DISABLED (False)" -ForegroundColor Red }

        Write-Host "  - EnableInsecureGuestLogons (Guest Access)     : " -NoNewline
        if ($smbClient.EnableInsecureGuestLogons) { Write-Host "ENABLED (True) [UNSAFE]" -ForegroundColor Yellow } else { Write-Host "DISABLED (False) [SECURE]" -ForegroundColor Green }

        if ($smbServer) {
            Write-Host "  - Server SMBv2/SMBv3 Protocol Support          : " -NoNewline
            if ($smbServer.EnableSMB2Protocol) { Write-Host "ENABLED (SMBv2 + SMBv3 Active)" -ForegroundColor Green } else { Write-Host "DISABLED" -ForegroundColor Red }
        }

        if ($smb1Feature) {
            Write-Host "  - Legacy SMBv1 Windows Feature                 : " -NoNewline
            if ($smb1Feature.State -eq "Enabled") { Write-Host "ENABLED (Vulnerable)" -ForegroundColor Red } else { Write-Host "REMOVED / DISABLED" -ForegroundColor Green }
        }
        Write-Host "---------------------------------------------------------------------------" -ForegroundColor Gray
    }
    catch {
        Write-Host "[!] Unable to retrieve SMB configuration (WinRM/CIM service not ready): $_" -ForegroundColor Red
    }
}

# ------------------------------------------------------------------------------
# [FLAG: FUNC_SMB_SIGNING] - Enable or Disable SMB Signing
# ------------------------------------------------------------------------------
function Set-ASTSmbState {
    param([bool]$Enable)
    try {
        if ($Enable) {
            Write-Host "[*] Enabling SMB Signing (RequireSecuritySignature = True)..." -ForegroundColor Yellow
            Set-SmbClientConfiguration -RequireSecuritySignature $True -Force -ErrorAction Stop
            Write-Host "[V] SMB Signing successfully ENABLED." -ForegroundColor Green
        } else {
            Write-Host "[*] Disabling SMB Signing (RequireSecuritySignature = False)..." -ForegroundColor Yellow
            Set-SmbClientConfiguration -RequireSecuritySignature $False -Force -ErrorAction Stop
            Write-Host "[V] SMB Signing successfully DISABLED." -ForegroundColor Green
            Write-Host "[i] Fixes error 0xc05d0003 when accessing legacy NAS / File Servers." -ForegroundColor Cyan
        }
    }
    catch {
        Write-Host "[!] Failed to update SMB Signing state: $_" -ForegroundColor Red
    }
}

# ------------------------------------------------------------------------------
# [FLAG: FUNC_BLOCK_GUEST_LOGON] - Block Unauthenticated Guest Access with Yellow Warning
# ------------------------------------------------------------------------------
function Block-ASTInsecureGuestLogon {
    Write-Host "===========================================================================" -ForegroundColor Yellow
    Write-Host " [!] SECURITY & COMPATIBILITY WARNING (YELLOW ALERT)                       " -ForegroundColor Yellow
    Write-Host "     Blocking unauthenticated Guest logons enhances system security against" -ForegroundColor Yellow
    Write-Host "     Man-in-the-Middle (MitM) and spoofing attacks.                        " -ForegroundColor Yellow
    Write-Host "     HOWEVER, this WILL BLOCK access to legacy NAS devices, shared printers" -ForegroundColor Yellow
    Write-Host "     or network folders that use 'Everyone / Guest' without a password!    " -ForegroundColor Yellow
    Write-Host "===========================================================================" -ForegroundColor Yellow
    Write-Host ""

    $confirm = Read-Host " Do you want to proceed with BLOCKING Guest logons? (Y/N)"
    if ($confirm -notmatch "^[Yy]$") {
        Write-Host "[-] Operation canceled by user." -ForegroundColor Gray
        return
    }

    Write-Host ""
    Write-Host "[*] Blocking unauthenticated SMB Guest logons..." -ForegroundColor Yellow
    try {
        # 1. Update SMB Client Configuration
        Set-SmbClientConfiguration -EnableInsecureGuestLogons $False -Force -ErrorAction Stop

        # 2. Enforce Registry Policy for LanmanWorkstation
        $lanmanKey = "HKLM:\SYSTEM\CurrentControlSet\Services\LanmanWorkstation\Parameters"
        if (Test-Path $lanmanKey) {
            Set-ItemProperty -Path $lanmanKey -Name "AllowInsecureGuestAuth" -Value 0 -Type DWord -Force -ErrorAction SilentlyContinue
        }

        # 3. Post-execution verification
        Write-Host "[*] Verifying configuration after update..." -ForegroundColor Cyan
        $verifyClient = Get-SmbClientConfiguration -ErrorAction Stop
        $verifyReg    = (Get-ItemProperty -Path $lanmanKey -Name "AllowInsecureGuestAuth" -ErrorAction SilentlyContinue).AllowInsecureGuestAuth

        if ($verifyClient.EnableInsecureGuestLogons -eq $False -and ($null -eq $verifyReg -or $verifyReg -eq 0)) {
            Write-Host "[V] VERIFIED: Unauthenticated Guest logons are now STRICTLY BLOCKED (False)." -ForegroundColor Green
        } else {
            Write-Host "[!] Verification warning: Policy value did not reflect False immediately." -ForegroundColor Yellow
        }
    }
    catch {
        Write-Host "[!] Error while blocking Guest logons: $_" -ForegroundColor Red
    }
}

# ------------------------------------------------------------------------------
# [FLAG: FUNC_UPGRADE_SMBV2_V3] - Check SMB Versions, Remove SMBv1, Enable SMBv2 & SMBv3
# ------------------------------------------------------------------------------
function Optimize-ASTSmbProtocols {
    Write-Host "===========================================================================" -ForegroundColor Cyan
    Write-Host "            SMBv2 / SMBv3 UPGRADE & LEGACY SMBv1 REMOVAL                   " -ForegroundColor Yellow
    Write-Host "===========================================================================" -ForegroundColor Cyan
    Write-Host ""

    # 1. Pre-check current SMB versions and active dialects
    Write-Host "[1/4] Checking current SMB protocol versions..." -ForegroundColor Yellow
    try {
        $srvCfg = Get-SmbServerConfiguration -ErrorAction Stop
        $smb1State = (Get-WindowsOptionalFeature -Online -FeatureName "SMB1Protocol" -ErrorAction SilentlyContinue).State
        Write-Host "  - Legacy SMBv1 Feature State : $smb1State" -ForegroundColor White
        Write-Host "  - Server SMBv2/SMBv3 Enabled : $($srvCfg.EnableSMB2Protocol)" -ForegroundColor White

        $conns = Get-SmbConnection -ErrorAction SilentlyContinue
        if ($conns) {
            Write-Host "  - Active Connection Dialects :" -ForegroundColor White
            $conns | Select-Object ServerName, Dialect | ForEach-Object {
                Write-Host "      * $($_.ServerName) -> SMB Dialect $($_.Dialect)" -ForegroundColor DarkGray
            }
        }
    } catch {
        Write-Host "  [!] Could not query full pre-check status: $_" -ForegroundColor Yellow
    }
    Write-Host ""

    # 2. Remove / Disable legacy SMBv1
    Write-Host "[2/4] Disabling and removing legacy SMBv1 protocol..." -ForegroundColor Yellow
    $rebootNeeded = $false
    try {
        Set-SmbServerConfiguration -EnableSMB1Protocol $False -Force -ErrorAction SilentlyContinue
        $smb1Feature = Get-WindowsOptionalFeature -Online -FeatureName "SMB1Protocol" -ErrorAction SilentlyContinue
        if ($smb1Feature -and $smb1Feature.State -eq "Enabled") {
            $res1 = Disable-WindowsOptionalFeature -Online -FeatureName "SMB1Protocol" -NoRestart -WarningAction SilentlyContinue
            if ($res1.RestartNeeded) { $rebootNeeded = $true }
            Write-Host "  [V] SMBv1 Windows Feature has been disabled/removed." -ForegroundColor Green
        } else {
            Write-Host "  [V] SMBv1 is already disabled or removed." -ForegroundColor Green
        }
    } catch {
        Write-Host "  [!] Notice while disabling SMBv1: $_" -ForegroundColor Yellow
    }
    Write-Host ""

    # 3. Enable SMBv2 and latest SMBv3 running side-by-side
    Write-Host "[3/4] Enabling SMBv2 and latest SMBv3 protocols side-by-side..." -ForegroundColor Yellow
    try {
        # Enabling SMB2Protocol automatically activates both SMBv2 (2.02/2.1) and SMBv3 (3.0/3.02/3.1.1)
        Set-SmbServerConfiguration -EnableSMB2Protocol $True -Force -ErrorAction Stop

        # Ensure mrxsmb20 driver service is set to Automatic start
        sc.exe config lanmanworkstation depend= bowser/mrxsmb20/nsi | Out-Null
        sc.exe config mrxsmb20 start= auto | Out-Null

        Write-Host "  [V] SMBv2 and SMBv3 side-by-side support enabled successfully." -ForegroundColor Green
    } catch {
        Write-Host "  [!] Failed to enable SMBv2/SMBv3: $_" -ForegroundColor Red
    }
    Write-Host ""

    # 4. Post-installation verification
    Write-Host "[4/4] Verifying final SMB protocol configuration..." -ForegroundColor Cyan
    try {
        $postSrv = Get-SmbServerConfiguration -ErrorAction Stop
        $postSmb1 = (Get-WindowsOptionalFeature -Online -FeatureName "SMB1Protocol" -ErrorAction SilentlyContinue).State

        Write-Host "  [V] Post-Check SMBv1 State          : $postSmb1" -ForegroundColor Green
        Write-Host "  [V] Post-Check SMBv2/SMBv3 Enabled  : $($postSrv.EnableSMB2Protocol) (Negotiates highest SMB 3.1.1 / 3.0 / 2.x)" -ForegroundColor Green
        Write-Host "  [V] Post-Check Encryption Supported : $($postSrv.EncryptData) (SMBv3 Encryption Ready)" -ForegroundColor Green

        if ($rebootNeeded) {
            Write-Host ""
            Write-Host "  [!] NOTICE: A system restart is recommended to finalize SMBv1 removal." -ForegroundColor Yellow
        }
    } catch {
        Write-Host "  [!] Post-check failed: $_" -ForegroundColor Red
    }
}

# ------------------------------------------------------------------------------
# [FLAG: MAIN_MENU_LOOP] - Master Menu for System - SMB Share Manager
# ------------------------------------------------------------------------------
function Start-ASTSmbMenu {
    while ($true) {
        Show-ASTSmbHeader
        Write-Host ">>> SYSTEM - SMB SHARE MANAGER MENU <<<" -ForegroundColor Green
        Write-Host ""

        Get-ASTSmbStatus
        Write-Host ""

        Write-Host " Please select an operation:" -ForegroundColor White
        Write-Host "   [1] Enable SMB Signing          (Require digital signature - High Security)" -ForegroundColor Cyan
        Write-Host "   [2] Disable SMB Signing         (Bypass signature check - Fix error 0xc05d0003)" -ForegroundColor Yellow
        Write-Host "   [3] Block Guest Logons          (Deny passwordless Guest access - Security Hardening)" -ForegroundColor Yellow
        Write-Host "   [4] Enable SMBv2 / SMBv3        (Remove SMBv1 & enable latest SMBv3 + SMBv2 side-by-side)" -ForegroundColor Green
        Write-Host "   [5] Fix SMB Share Suite         (Clear 'net use' sessions + Set Network Profile to Private)" -ForegroundColor Magenta
        Write-Host "   [0] Exit / Return to Main Menu" -ForegroundColor Gray
        Write-Host ""

        $choice = Read-Host " Enter your choice [0-5]"
        switch ($choice) {
            "1" {
                Write-Host ""
                Set-ASTSmbState -Enable $true
                Write-Host ""
                Read-Host "Press Enter to continue..."
            }
            "2" {
                Write-Host ""
                Set-ASTSmbState -Enable $false
                Write-Host ""
                Read-Host "Press Enter to continue..."
            }
            "3" {
                Write-Host ""
                Block-ASTInsecureGuestLogon
                Write-Host ""
                Read-Host "Press Enter to continue..."
            }
            "4" {
                Write-Host ""
                Optimize-ASTSmbProtocols
                Write-Host ""
                Read-Host "Press Enter to continue..."
            }
            "5" {
                Write-Host ""
                if ($LibLoaded -and (Get-Command "Invoke-FixSmbShareSuite" -ErrorAction SilentlyContinue)) {
                    Invoke-FixSmbShareSuite
                } else {
                    Write-Host "[!] Error: Resource library not found at '$ResourceLib'." -ForegroundColor Red
                    Write-Host "    Please ensure 'SysAdmin-Tools\SysAdmin-Resources\Fix-SMB.ps1' exists in the parent directory." -ForegroundColor Yellow
                }
                Write-Host ""
                Read-Host "Press Enter to continue..."
            }
            "0" {
                Write-Host ""
                Write-Host "[*] Closing SMB Share Manager..." -ForegroundColor Cyan
                Start-Sleep -Milliseconds 500
                return
            }
            default {
                Write-Host "[!] Invalid selection. Please choose a number between 0 and 5." -ForegroundColor Red
                Start-Sleep -Seconds 1
            }
        }
    }
}

# Start Menu
Start-ASTSmbMenu