<# :
@cls
@echo off
title System - Region and Language

:: 1. Check and request Administrator privileges
net session >nul 2>&1
if %errorLevel% neq 0 (
    powershell -NoProfile -ExecutionPolicy Bypass -Command "Start-Process '%~f0' -Verb RunAs"
    exit /b
)

:: 2. Initialize temporary .ps1 file path in Windows Temp directory
set "ps1_temp=%temp%\run_ps1_%random%.ps1"

:: 3. Copy the entire content of this .bat file to the temporary .ps1 file
copy /y "%~f0" "%ps1_temp%" >nul

:: 4. Invoke PowerShell to read and execute the generated .ps1 file
powershell -NoProfile -ExecutionPolicy Bypass -File "%ps1_temp%"

:: 5. Remove the temporary .ps1 file after execution
del "%ps1_temp%" >nul 2>&1

:: 6. Exit Batch
exit /b
#>

# =========================================================
# POWERSHELL CORE STARTS HERE
# =========================================================
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8

# Module     : System - Region and Language.ps1
# Description: Manage Timezone, Date/Time formats, Accounting Number formats (VN/EN), and Windows Language cleanup
# Author     : Copyright (c) 2026 Trung Nguyen (82429801+trungtdv4@users.noreply.github.com). All rights reserved.

# ------------------------------------------------------------------------------
# [FLAG: HELPER_BROADCAST_CHANGE] - Send WM_SETTINGCHANGE to immediately refresh Excel/Windows
# ------------------------------------------------------------------------------
Add-Type -TypeDefinition @"
using System;
using System.Runtime.InteropServices;
public class Win32RegionNotify {
    [DllImport("user32.dll", SetLastError = true, CharSet = CharSet.Auto)]
    public static extern IntPtr SendMessageTimeout(
        IntPtr hWnd, uint Msg, UIntPtr wParam, string lParam,
        uint fuFlags, uint uTimeout, out UIntPtr lpdwResult);
}
"@ -ErrorAction SilentlyContinue

function Notify-RegionSettingsChanged {
    try {
        $HWND_BROADCAST = [IntPtr]0xffff
        $WM_SETTINGCHANGE = 0x001A
        $result = [UIntPtr]::Zero
        [Win32RegionNotify]::SendMessageTimeout($HWND_BROADCAST, $WM_SETTINGCHANGE, [UIntPtr]::Zero, "intl", 2, 5000, [ref]$result) | Out-Null
    } catch {
        # Ignore if system does not respond to broadcast
    }
}

# ------------------------------------------------------------------------------
# [FLAG: HEADER_UI] - Display Program Banner
# ------------------------------------------------------------------------------
function Show-Header {
    Clear-Host
    Write-Host "========================================================================================================" -ForegroundColor Cyan
    Write-Host "                                      SYSTEM - REGION AND LANGUAGE                                      " -ForegroundColor Yellow
    Write-Host "  Copyright (c) 2026 Trung Nguyen (82429801+trungtdv4@users.noreply.github.com). All rights reserved.   " -ForegroundColor DarkGray
    Write-Host "                      Licensed under the GNU General Public License v3.0 (GPLv3).                       " -ForegroundColor DarkGray
    Write-Host "========================================================================================================" -ForegroundColor Cyan
    Write-Host ""
}

# ------------------------------------------------------------------------------
# [FLAG: FUNC_ADJUST_DATETIME_VN] - Set Timezone (GMT+7), Sync NTP, and Set Date Format dd/MM/yyyy
# ------------------------------------------------------------------------------
function Invoke-AdjustDateTimeVN {
    Show-Header
    Write-Host ">>> OPTION 1: ADJUST DATE AND TIME VIETNAMESE (GMT+7)" -ForegroundColor Cyan
    Write-Host ""

    # 1. Set Timezone
    Write-Host "[1/3] Setting Time Zone to (UTC+07:00) Bangkok, Hanoi, Jakarta..." -ForegroundColor Yellow
    try {
        Set-TimeZone -Id "SE Asia Standard Time" -ErrorAction Stop
        $currentTimeZone = (Get-TimeZone).DisplayName
        Write-Host "  [V] Time Zone successfully set to: $currentTimeZone" -ForegroundColor Green
    } catch {
        Write-Host "  [!] Failed to set Time Zone: $_" -ForegroundColor Red
    }
    Write-Host ""

    # 2. Resync NTP
    Write-Host "[2/3] Synchronizing system clock with Time Server (NTP)..." -ForegroundColor Yellow
    try {
        $timeService = Get-Service -Name "w32time" -ErrorAction SilentlyContinue
        if ($timeService -and $timeService.Status -ne "Running") {
            Start-Service -Name "w32time" -ErrorAction SilentlyContinue
        }

        $resyncResult = w32tm /resync /force 2>&1
        if ($LASTEXITCODE -eq 0 -or $resyncResult -match "successfully") {
            Write-Host "  [V] System time synchronized successfully!" -ForegroundColor Green
            Write-Host "      Current Local Time: $(Get-Date -Format 'dd/MM/yyyy HH:mm:ss')" -ForegroundColor White
        } else {
            Write-Host "  [!] Resync notice: $resyncResult" -ForegroundColor Yellow
        }
    } catch {
        Write-Host "  [!] Error triggering time resync: $_" -ForegroundColor Red
    }
    Write-Host ""

    # 3. Set Date Format dd/MM/yyyy
    Write-Host "[3/3] Setting Short Date Format to 'dd/MM/yyyy'..." -ForegroundColor Yellow
    try {
        $regPath = "HKCU:\Control Panel\International"
        Set-ItemProperty -Path $regPath -Name "sShortDate" -Value "dd/MM/yyyy" -ErrorAction Stop
        Set-ItemProperty -Path $regPath -Name "sLongDate" -Value "dddd, dd MMMM, yyyy" -ErrorAction Stop
        Set-ItemProperty -Path $regPath -Name "sDate" -Value "/" -ErrorAction Stop
        Notify-RegionSettingsChanged

        Write-Host "  [V] Registry updated! Short Date format set to: dd/MM/yyyy" -ForegroundColor Green
    } catch {
        Write-Host "  [!] Failed to update Regional Date format in Registry: $_" -ForegroundColor Red
    }

    Write-Host ""
    Write-Host "[V] Vietnamese Date & Time configuration completed!" -ForegroundColor Green
    Write-Host ""
    Read-Host "Press ENTER to return to main menu..." | Out-Null
}

# ------------------------------------------------------------------------------
# [FLAG: FUNC_CLEAN_LANGUAGES_KEEP_EN] - Remove all Display Languages & Keyboards, keep EN-US only
# ------------------------------------------------------------------------------
function Invoke-CleanLanguagesKeepEN {
    Show-Header
    Write-Host ">>> OPTION 2: REMOVE ALL DISPLAY LANGUAGES & KEYBOARDS (KEEP EN-US ONLY)" -ForegroundColor Cyan
    Write-Host ""
    Write-Host "[!] WARNING: This action will remove all secondary display languages and keyboard layouts," -ForegroundColor Yellow
    Write-Host "    keeping only the default English (United States) - US Keyboard." -ForegroundColor Yellow
    Write-Host ""
    $confirm = Read-Host "Are you sure you want to continue? (Enter Y to confirm, any other key to cancel)"
    if ($confirm -notmatch "^[Yy]$") {
        Write-Host "  [-] Operation canceled." -ForegroundColor Gray
        Start-Sleep -Seconds 1
        return
    }

    Write-Host ""
    # 1. Reset User Language List to en-US (US Keyboard)
    Write-Host "[1/4] Resetting input language list to keep only en-US (US Keyboard)..." -ForegroundColor Yellow
    try {
        $enList = New-WinUserLanguageList -Language "en-US"
        $enList[0].InputMethodTips.Clear()
        $enList[0].InputMethodTips.Add("0409:00000409") # Default US QWERTY Keyboard
        Set-WinUserLanguageList -LanguageList $enList -Force -ErrorAction Stop
        Set-WinUILanguageOverride -Language "en-US" -ErrorAction SilentlyContinue
        Set-WinSystemLocale -SystemLocale "en-US" -ErrorAction SilentlyContinue
        Write-Host "  [V] Removed all secondary input methods and set US Keyboard (en-US) as default." -ForegroundColor Green
    } catch {
        Write-Host "  [!] Failed to reset WinUserLanguageList: $_" -ForegroundColor Red
    }
    Write-Host ""

    # 2. Uninstall non-en-US Display Language Packs / FOD
    Write-Host "[2/4] Scanning and uninstalling non-en-US Display Language Packs..." -ForegroundColor Yellow
    try {
        if (Get-Command "Get-InstalledLanguage" -ErrorAction SilentlyContinue) {
            $installedLangs = Get-InstalledLanguage
            foreach ($lang in $installedLangs) {
                $tag = $lang.LanguageId
                if ($tag -and $tag -ne "en-US") {
                    Write-Host "  [*] Uninstalling language pack: $tag ..." -ForegroundColor Cyan
                    Uninstall-Language -Language $tag -ErrorAction SilentlyContinue
                }
            }
            Write-Host "  [V] Completed scanning and removing non-en-US language packs." -ForegroundColor Green
        } else {
            # Fallback for older Windows 10 / Server via DISM Package
            $lpPackages = Get-WindowsPackage -Online | Where-Object {
                $_.PackageName -like "*LanguagePack*" -and $_.PackageName -notlike "*en-US*" -and $_.PackageState -eq "Installed"
            }
            foreach ($pkg in $lpPackages) {
                Write-Host "  [*] Removing package: $($pkg.PackageName) ..." -ForegroundColor Cyan
                Remove-WindowsPackage -Online -PackageName $pkg.PackageName -NoRestart -ErrorAction SilentlyContinue | Out-Null
            }
            Write-Host "  [V] Completed language pack removal via DISM." -ForegroundColor Green
        }
    } catch {
        Write-Host "  [!] Notice while removing Language Packs: $_" -ForegroundColor Yellow
    }
    Write-Host ""

    # 3. Clean up redundant Keyboard Preload Registry entries
    Write-Host "[3/4] Cleaning up Keyboard Layout Registry (Keyboard Layout\Preload)..." -ForegroundColor Yellow
    try {
        $preloadPath = "HKCU:\Keyboard Layout\Preload"
        if (Test-Path $preloadPath) {
            Remove-Item -Path $preloadPath -Recurse -Force -ErrorAction SilentlyContinue
            New-Item -Path $preloadPath -Force | Out-Null
            New-ItemProperty -Path $preloadPath -Name "1" -Value "00000409" -PropertyType String -Force | Out-Null
        }
        $substPath = "HKCU:\Keyboard Layout\Substitutes"
        if (Test-Path $substPath) {
            Remove-Item -Path $substPath -Recurse -Force -ErrorAction SilentlyContinue
        }
        Write-Host "  [V] Keyboard Layout Registry cleaned successfully." -ForegroundColor Green
    } catch {
        Write-Host "  [!] Failed to clean Keyboard Layout Registry: $_" -ForegroundColor Red
    }
    Write-Host ""

    # 4. Sync settings to Welcome Screen and New User Accounts
    Write-Host "[4/4] Syncing en-US settings to Welcome Screen and New User Accounts..." -ForegroundColor Yellow
    try {
        if (Get-Command "Copy-UserInternationalSettingsToSystem" -ErrorAction SilentlyContinue) {
            Copy-UserInternationalSettingsToSystem -WelcomeScreen $true -NewUser $true -ErrorAction Stop
            Write-Host "  [V] Successfully synced settings to Welcome Screen and New Users." -ForegroundColor Green
        } else {
            Write-Host "  [-] Skipped Welcome Screen sync (not supported on this Windows build)." -ForegroundColor DarkGray
        }
    } catch {
        Write-Host "  [!] Unable to sync Welcome Screen settings: $_" -ForegroundColor Yellow
    }

    Write-Host ""
    Write-Host "================================================================================" -ForegroundColor Green
    Write-Host "[V] LANGUAGE CLEANUP COMPLETED! A SYSTEM RESTART is required to apply changes." -ForegroundColor Green
    Write-Host "================================================================================" -ForegroundColor Green
    Write-Host ""

    $reboot = Read-Host "Do you want to RESTART your computer now? (Enter Y to restart, any other key for later)"
    if ($reboot -match "^[Yy]$") {
        Write-Host "Restarting computer in 5 seconds..." -ForegroundColor Yellow
        Start-Sleep -Seconds 5
        Restart-Computer -Force
    }
}

# ------------------------------------------------------------------------------
# [FLAG: FUNC_ACCOUNTING_FORMAT_SWITCH] - Switch Number & Accounting Input Formats (VN <-> EN)
# ------------------------------------------------------------------------------
function Invoke-AccountingFormatSwitch {
    Show-Header
    Write-Host ">>> OPTION 3: SWITCH NUMBER & ACCOUNTING INPUT FORMATS (VN <-> EN)" -ForegroundColor Cyan
    Write-Host ""

    $regPath = "HKCU:\Control Panel\International"
    $curDec = (Get-ItemProperty -Path $regPath -Name "sDecimal" -ErrorAction SilentlyContinue).sDecimal
    $curTho = (Get-ItemProperty -Path $regPath -Name "sThousand" -ErrorAction SilentlyContinue).sThousand
    $curCur = (Get-ItemProperty -Path $regPath -Name "sCurrency" -ErrorAction SilentlyContinue).sCurrency
    $curList = (Get-ItemProperty -Path $regPath -Name "sList" -ErrorAction SilentlyContinue).sList

    Write-Host "Current System Regional Formats:" -ForegroundColor White
    Write-Host "  - Decimal separator (Decimal)   : '$curDec'" -ForegroundColor Gray
    Write-Host "  - Digit grouping (Thousand)     : '$curTho'" -ForegroundColor Gray
    Write-Host "  - Currency symbol (Currency)    : '$curCur'" -ForegroundColor Gray
    Write-Host "  - List separator (Excel/CSV)    : '$curList'" -ForegroundColor Gray
    Write-Host ""
    Write-Host "Select the format profile you want to apply:" -ForegroundColor Yellow
    Write-Host "  [1] VIETNAMESE Accounting Standard (1.234.567,89 VND | Decimal: ',' | Thousand: '.' | List: ';')" -ForegroundColor Green
    Write-Host "  [2] Default WIN EN-US Standard     (1,234,567.89 $   | Decimal: '.' | Thousand: ',' | List: ',')" -ForegroundColor Cyan
    Write-Host "  [0] Return to Main Menu" -ForegroundColor Gray
    Write-Host ""

    $subChoice = Read-Host "Enter your choice (0-2)"
    Write-Host ""

    switch ($subChoice) {
        "1" {
            Write-Host "[*] Applying VIETNAMESE Number & Accounting formats..." -ForegroundColor Yellow
            try {
                # Number Format
                Set-ItemProperty -Path $regPath -Name "sDecimal" -Value "," -ErrorAction Stop
                Set-ItemProperty -Path $regPath -Name "sThousand" -Value "." -ErrorAction Stop
                Set-ItemProperty -Path $regPath -Name "sGrouping" -Value "3;0" -ErrorAction Stop
                Set-ItemProperty -Path $regPath -Name "iDigits" -Value "2" -ErrorAction Stop
                Set-ItemProperty -Path $regPath -Name "iNegNumber" -Value "1" -ErrorAction Stop
                Set-ItemProperty -Path $regPath -Name "sList" -Value ";" -ErrorAction Stop

                # Currency Format (VND)
                Set-ItemProperty -Path $regPath -Name "sCurrency" -Value ([char]0x20AB).ToString() -ErrorAction Stop
                Set-ItemProperty -Path $regPath -Name "sMonDecimalSep" -Value "," -ErrorAction Stop
                Set-ItemProperty -Path $regPath -Name "sMonThousandSep" -Value "." -ErrorAction Stop
                Set-ItemProperty -Path $regPath -Name "sMonGrouping" -Value "3;0" -ErrorAction Stop
                Set-ItemProperty -Path $regPath -Name "iCurrDigits" -Value "0" -ErrorAction Stop
                Set-ItemProperty -Path $regPath -Name "iCurrency" -Value "3" -ErrorAction Stop
                Set-ItemProperty -Path $regPath -Name "iNegCurr" -Value "8" -ErrorAction Stop

                # Vietnamese Date Format
                Set-ItemProperty -Path $regPath -Name "sShortDate" -Value "dd/MM/yyyy" -ErrorAction Stop
                Set-ItemProperty -Path $regPath -Name "sDate" -Value "/" -ErrorAction Stop

                Notify-RegionSettingsChanged
                Write-Host "  [V] Successfully switched to VIETNAMESE Accounting format!" -ForegroundColor Green
                Write-Host "      Preview: Number = 1.234.567,89 | Currency = 1.234.568 VND | Excel List = ';'" -ForegroundColor White
            } catch {
                Write-Host "  [!] Failed to apply Vietnamese format: $_" -ForegroundColor Red
            }
            Write-Host ""
            Read-Host "Press ENTER to return to main menu..." | Out-Null
        }
        "2" {
            Write-Host "[*] Restoring Default WIN EN-US Number & Accounting formats..." -ForegroundColor Yellow
            try {
                # Number Format (US Standard)
                Set-ItemProperty -Path $regPath -Name "sDecimal" -Value "." -ErrorAction Stop
                Set-ItemProperty -Path $regPath -Name "sThousand" -Value "," -ErrorAction Stop
                Set-ItemProperty -Path $regPath -Name "sGrouping" -Value "3;0" -ErrorAction Stop
                Set-ItemProperty -Path $regPath -Name "iDigits" -Value "2" -ErrorAction Stop
                Set-ItemProperty -Path $regPath -Name "iNegNumber" -Value "1" -ErrorAction Stop
                Set-ItemProperty -Path $regPath -Name "sList" -Value "," -ErrorAction Stop

                # Currency Format (USD Standard)
                Set-ItemProperty -Path $regPath -Name "sCurrency" -Value "$" -ErrorAction Stop
                Set-ItemProperty -Path $regPath -Name "sMonDecimalSep" -Value "." -ErrorAction Stop
                Set-ItemProperty -Path $regPath -Name "sMonThousandSep" -Value "," -ErrorAction Stop
                Set-ItemProperty -Path $regPath -Name "sMonGrouping" -Value "3;0" -ErrorAction Stop
                Set-ItemProperty -Path $regPath -Name "iCurrDigits" -Value "2" -ErrorAction Stop
                Set-ItemProperty -Path $regPath -Name "iCurrency" -Value "0" -ErrorAction Stop
                Set-ItemProperty -Path $regPath -Name "iNegCurr" -Value "0" -ErrorAction Stop

                # Default Win EN Date Format
                Set-ItemProperty -Path $regPath -Name "sShortDate" -Value "M/d/yyyy" -ErrorAction Stop
                Set-ItemProperty -Path $regPath -Name "sDate" -Value "/" -ErrorAction Stop

                Notify-RegionSettingsChanged
                Write-Host "  [V] Successfully restored Default WIN EN (en-US) format!" -ForegroundColor Green
                Write-Host "      Preview: Number = 1,234,567.89 | Currency = `$1,234,567.89 | Excel List = ','" -ForegroundColor White
            } catch {
                Write-Host "  [!] Failed to restore Win EN format: $_" -ForegroundColor Red
            }
            Write-Host ""
            Read-Host "Press ENTER to return to main menu..." | Out-Null
        }
        "0" {
            return
        }
        default {
            Write-Host "  [!] Invalid selection!" -ForegroundColor Red
            Start-Sleep -Seconds 1
        }
    }
}

# ------------------------------------------------------------------------------
# [FLAG: MAIN_MENU_LOOP] - Main Menu Loop for System - Region and Language
# ------------------------------------------------------------------------------
while ($true) {
    Show-Header
    Write-Host "Please select an option to execute:" -ForegroundColor White
    Write-Host ""
    Write-Host "  [1] Adjust Date and Time Vietnamese (GMT+7 Timezone, NTP Sync, dd/MM/yyyy Date)" -ForegroundColor Green
    Write-Host "  [2] Remove All Display Languages & Keyboards (Keep EN-US Only - Restart Prompt)" -ForegroundColor Yellow
    Write-Host "  [3] Switch Number & Accounting Input Formats (Vietnamese <-> Default Win EN-US)" -ForegroundColor Cyan
    Write-Host "  [0] Exit" -ForegroundColor Gray
    Write-Host ""
    $choice = Read-Host "Enter your choice (0-3)"

    switch ($choice) {
        "1" { Invoke-AdjustDateTimeVN }
        "2" { Invoke-CleanLanguagesKeepEN }
        "3" { Invoke-AccountingFormatSwitch }
        "0" {
            Write-Host ""
            Write-Host "Exiting System - Region and Language..." -ForegroundColor Gray
            Start-Sleep -Milliseconds 500
            exit
        }
        default {
            Write-Host ""
            Write-Host "[!] Invalid selection. Please enter a number from 0 to 3." -ForegroundColor Red
            Start-Sleep -Seconds 1
        }
    }
}