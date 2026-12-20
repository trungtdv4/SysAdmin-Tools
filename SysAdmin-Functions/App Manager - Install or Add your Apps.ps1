# Module: Install your App.ps1
# Description: Smart Package Installer with Sub-Folder Roman Numeral Sub-Menus
# Author     : Copyright (c) 2026 Trung Nguyen (82429801+trungtdv4@users.noreply.github.com). All rights reserved.

# Fix Working Directory Context to script's own directory
$currentScriptDir = $PSScriptRoot
if ([string]::IsNullOrWhiteSpace($currentScriptDir)) {
    $currentScriptDir = Join-Path $env:LOCALAPPDATA "SysAdmin-Tools\SysAdmin-Functions"
}

# Absolute Path to WinGet directory
$wingetDir = Join-Path $currentScriptDir "WinGet"

# Set current location context
if (Test-Path $currentScriptDir) {
    Set-Location $currentScriptDir
}

# Auto-create WinGet folder if it does not exist
if (-not (Test-Path $wingetDir)) {
    New-Item -Path $wingetDir -ItemType Directory -Force | Out-Null
}

# ------------------------------------------------------------------------------
# HELPER 0: ROMAN NUMERAL CONVERTER FOR SUB-FOLDERS
# ------------------------------------------------------------------------------
function ConvertTo-RomanNumeral {
    param (
        [Parameter(Mandatory = $true)]
        [int]$Number
    )

    if ($Number -le 0) { return "" }

    $map = @(
        @{ Value = 1000; Symbol = "M" },
        @{ Value = 900;  Symbol = "CM" },
        @{ Value = 500;  Symbol = "D" },
        @{ Value = 400;  Symbol = "CD" },
        @{ Value = 100;  Symbol = "C" },
        @{ Value = 90;   Symbol = "XC" },
        @{ Value = 50;   Symbol = "L" },
        @{ Value = 40;   Symbol = "XL" },
        @{ Value = 10;   Symbol = "X" },
        @{ Value = 9;    Symbol = "IX" },
        @{ Value = 5;    Symbol = "V" },
        @{ Value = 4;    Symbol = "IV" },
        @{ Value = 1;    Symbol = "I" }
    )

    $result = ""
    $remaining = $Number
    foreach ($entry in $map) {
        while ($remaining -ge $entry.Value) {
            $result += $entry.Symbol
            $remaining -= $entry.Value
        }
    }
    return $result
}

# ------------------------------------------------------------------------------
# HELPER 1: EXECUTE DIRECT WINGET INSTALL BY MANUAL ID (OPTION N2)
# ------------------------------------------------------------------------------
function Invoke-WinGetManualIdInstall {
    Clear-Host
    Write-Host "========================================================================================================" -ForegroundColor Cyan
    Write-Host "                               INSTALL APPLICATION VIA MANUAL WINGET ID                                 " -ForegroundColor Cyan
    Write-Host "  Copyright (c) 2026 Trung Nguyen (82429801+trungtdv4@users.noreply.github.com). All rights reserved.   " -ForegroundColor DarkGray
    Write-Host "                      Licensed under the GNU General Public License v3.0 (GPLv3).                       " -ForegroundColor DarkGray
    Write-Host "========================================================================================================" -ForegroundColor Cyan
    Write-Host ""
    Write-Host "Tips: Enter exact WinGet App ID (e.g., Google.Chrome, 9N4S39MXHM1T)" -ForegroundColor Gray
    
    $manualId = Read-Host "Enter App ID to install (or ENTER to cancel)"
    if ([string]::IsNullOrWhiteSpace($manualId)) { return }

    $cleanId = $manualId.Trim()

    Write-Host ""
    Write-Host "====================================================" -ForegroundColor Cyan
    Write-Host ">>> Processing Manual App ID: $cleanId <<<" -ForegroundColor Cyan
    Write-Host "====================================================" -ForegroundColor Cyan

    Write-Host "[+] Checking if ID '$cleanId' is already installed..." -ForegroundColor Yellow
    if (Test-WinGetExactInstalledId -AppId $cleanId) {
        Write-Host "[!] WARNING: App ID '$cleanId' is ALREADY INSTALLED on this system!" -ForegroundColor Yellow
        Write-Host "    Skipping installation." -ForegroundColor DarkGray
    } else {
        Write-Host "[+] Executing WinGet installation for ID: $cleanId..." -ForegroundColor Green
        $wingetArgs = @("install", "--id", $cleanId, "-e", "--accept-package-agreements", "--accept-source-agreements", "--disable-interactivity")
        Write-Host "    Command: winget $($wingetArgs -join ' ')" -ForegroundColor Gray
        Write-Host ""

        & winget @wingetArgs
        
        if ($LASTEXITCODE -eq 0) {
            Write-Host ""
            Write-Host "[V] Successfully installed package with ID: $cleanId" -ForegroundColor Green
            $script:needCacheRefresh = $true
        } else {
            Write-Host ""
            Write-Host "[!] Installation failed or exited with error code: $LASTEXITCODE" -ForegroundColor Red
            Write-Host "    Please double-check the exact ID using 'winget search' CLI." -ForegroundColor Yellow
        }
    }

    Write-Host ""
    Write-Host "Press ENTER to return to menu..." -ForegroundColor Gray
    Read-Host | Out-Null
}

# ------------------------------------------------------------------------------
# HELPER 2: ONLINE SEARCH & INSTALL (OPTION N3)
# ------------------------------------------------------------------------------
function Invoke-WinGetOnlineSearch {
    Clear-Host
    Write-Host "========================================================================================================" -ForegroundColor Cyan
    Write-Host "                              WINGET ONLINE REPOSITORY SEARCH & INSTALL                                 " -ForegroundColor Cyan
    Write-Host "  Copyright (c) 2026 Trung Nguyen (82429801+trungtdv4@users.noreply.github.com). All rights reserved.   " -ForegroundColor DarkGray
    Write-Host "                      Licensed under the GNU General Public License v3.0 (GPLv3).                       " -ForegroundColor DarkGray
    Write-Host "========================================================================================================" -ForegroundColor Cyan
    Write-Host ""

    $query = Read-Host "Enter software name to search online (or ENTER to cancel)"
    if ([string]::IsNullOrWhiteSpace($query)) { return }

    Write-Host ""
    Write-Host "[+] Searching WinGet Online Repository for '$query'..." -ForegroundColor Yellow

    $searchRaw = winget search $query --accept-source-agreements 2>$null
    $results = @()
    $startParsing = $false

    foreach ($line in $searchRaw) {
        if ($line -match '^-{10,}') {
            $startParsing = $true
            continue
        }
        if (-not $startParsing -or [string]::IsNullOrWhiteSpace($line)) {
            continue
        }

        $rem = $line.Trim()

        # 1. Tách Source ở cuối dòng (winget, msstore...)
        $source = ""
        if ($rem -match '\s+([A-Za-z0-9_\-\.]+)$') {
            $source = $matches[1]
            $rem = $rem.Substring(0, $rem.Length - $matches[0].Length).TrimEnd()
        } else {
            continue
        }

        # 2. Tách Match tag nếu có (Tag: ..., Moniker: ..., Command: ...)
        if ($rem -match '\s+(?:Tag|Moniker|Command):\s+.*$') {
            $rem = $rem.Substring(0, $rem.Length - $matches[0].Length).TrimEnd()
        }

        # 3. Tách Version (từ cuối cùng còn lại)
        $version = ""
        if ($rem -match '\s+(\S+)$') {
            $version = $matches[1]
            $rem = $rem.Substring(0, $rem.Length - $matches[0].Length).TrimEnd()
        } else {
            continue
        }

        # 4. Tách ID (từ cuối cùng còn lại, ID trong WinGet không bao giờ có khoảng trắng)
        $id = ""
        if ($rem -match '\s+(\S+)$') {
            $id = $matches[1]
            $rem = $rem.Substring(0, $rem.Length - $matches[0].Length).TrimEnd()
        } else {
            continue
        }

        # 5. Phần chuỗi còn lại ở đầu dòng chính là Name (tên app đầy đủ)
        $name = $rem.Trim()
        if (-not [string]::IsNullOrWhiteSpace($name) -and -not [string]::IsNullOrWhiteSpace($id)) {
            $results += [PSCustomObject]@{
                Name    = $name
                Id      = $id
                Version = $version
                Source  = $source
            }
        }
    }

    if (-not $results -or $results.Count -eq 0) {
        Write-Host "[!] No software matching '$query' found on WinGet Repository." -ForegroundColor Red
        Write-Host ""
        Write-Host "Press ENTER to return..." -ForegroundColor Gray
        Read-Host | Out-Null
        return
    }

    Clear-Host
    Write-Host "====================================================" -ForegroundColor Cyan
    Write-Host "SEARCH RESULTS FOR: '$query'" -ForegroundColor Yellow
    Write-Host "====================================================" -ForegroundColor Cyan

    $maxCount = [math]::Min($results.Count, 15)
    for ($i = 0; $i -lt $maxCount; $i++) {
        $sourceTag = if ($results[$i].Source) { " ($($results[$i].Source))" } else { "" }
        Write-Host "  $($i + 1). $($results[$i].Name) " -NoNewline -ForegroundColor White
        Write-Host "[$($results[$i].Id)]" -NoNewline -ForegroundColor Cyan
        Write-Host "$sourceTag" -ForegroundColor DarkGray
    }
    Write-Host "  0. Back to Local Menu" -ForegroundColor Gray
    Write-Host "----------------------------------------------------" -ForegroundColor Cyan
    Write-Host "Tips: Enter numbers separated by commas to install multiple (e.g., 1,3)" -ForegroundColor Gray
    Write-Host ""

    $selectionInput = Read-Host "Select application number(s) to install"
    if ($selectionInput.Trim() -eq '0' -or [string]::IsNullOrWhiteSpace($selectionInput)) { return }

    $selectedIndices = $selectionInput -split ',' | ForEach-Object { $_.Trim() } | Where-Object { $_ -match '^\d+$' }

    foreach ($indexStr in $selectedIndices) {
        $index = [int]$indexStr
        if ($index -gt 0 -and $index -le $maxCount) {
            $app = $results[$index - 1]
            $appName = $app.Name
            $appId   = $app.Id

            Write-Host ""
            Write-Host "====================================================" -ForegroundColor Cyan
            Write-Host ">>> Processing Package: $appName [$appId] <<<" -ForegroundColor Cyan
            Write-Host "====================================================" -ForegroundColor Cyan

            Write-Host "[+] Checking if '$appName' is already installed..." -ForegroundColor Yellow
            if (Test-WinGetExactInstalledId -AppId $appId) {
                Write-Host "[!] WARNING: '$appName' is ALREADY INSTALLED on this system!" -ForegroundColor Yellow
                Write-Host "    Skipping installation." -ForegroundColor DarkGray
            } else {
                Write-Host "[+] Executing WinGet online installation..." -ForegroundColor Green
                
                $wingetArgs = @("install", "--id", $appId, "-e")
                if ($app.Source) {
                    $wingetArgs += @("--source", $app.Source)
                }
                $wingetArgs += @("--accept-package-agreements", "--accept-source-agreements", "--disable-interactivity")
                
                Write-Host "    Command: winget $($wingetArgs -join ' ')" -ForegroundColor Gray
                Write-Host ""
                
                & winget @wingetArgs
                
                if ($LASTEXITCODE -eq 0) {
                    Write-Host ""
                    Write-Host "[V] Finished installation task for: $appName" -ForegroundColor Green
                    $script:needCacheRefresh = $true
                } else {
                    Write-Host ""
                    Write-Host "[!] ERROR: Failed to install '$appName' automatically (Exit Code: $LASTEXITCODE)." -ForegroundColor Red
                    Write-Host "    [GUIDE]: Please note down ID [$appId], return to Menu, and choose Option N2 to input manually!" -ForegroundColor Yellow
                }
                Start-Sleep -Seconds 2
            }
        } else {
            Write-Host "[!] Index '$indexStr' out of range. Skipped." -ForegroundColor Red
        }
    }

    Write-Host ""
    Write-Host "Press ENTER to return..." -ForegroundColor Gray
    Read-Host | Out-Null
}

# ------------------------------------------------------------------------------
# INSTALLED-APP DETECTION: WinGet JSON inventory + Windows uninstall registry
# ------------------------------------------------------------------------------
function Get-WinGetInstalledIdHashSet {
    Write-Host "[+] Loading installed WinGet package IDs..." -ForegroundColor Yellow

    $installedIds = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
    $tempExportPath = Join-Path $env:TEMP ("SysAdminTools-WinGetExport-{0}.json" -f ([guid]::NewGuid().ToString('N')))

    try {
        $wingetCommand = Get-Command winget.exe -ErrorAction SilentlyContinue
        if ($wingetCommand) {
            & $wingetCommand.Source export --output $tempExportPath --accept-source-agreements --disable-interactivity 2>$null | Out-Null

            if (Test-Path -LiteralPath $tempExportPath) {
                $exportData = Get-Content -LiteralPath $tempExportPath -Raw -ErrorAction Stop |
                    ConvertFrom-Json -ErrorAction Stop

                foreach ($source in @($exportData.Sources)) {
                    foreach ($package in @($source.Packages)) {
                        $packageId = [string]$package.PackageIdentifier
                        if (-not [string]::IsNullOrWhiteSpace($packageId)) {
                            [void]$installedIds.Add($packageId.Trim())
                        }
                    }
                }
            }
        }
    } catch {
        Write-Host "[!] WinGet JSON inventory unavailable; checking registered app names where possible." -ForegroundColor DarkYellow
    } finally {
        if (Test-Path -LiteralPath $tempExportPath) {
            Remove-Item -LiteralPath $tempExportPath -Force -ErrorAction SilentlyContinue
        }
    }

    return ,$installedIds
}

function Get-InstalledApplicationRegistryInventory {
    $uninstallPaths = @(
        'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*',
        'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*',
        'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*',
        'HKCU:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*'
    )

    $installedEntries = @(
        foreach ($registryPath in $uninstallPaths) {
            Get-ItemProperty -Path $registryPath -ErrorAction SilentlyContinue |
                Where-Object { -not [string]::IsNullOrWhiteSpace([string]$_.DisplayName) } |
                Select-Object DisplayName, DisplayVersion, Publisher
        }
    )

    $officeConfigurationPaths = @(
        'HKLM:\SOFTWARE\Microsoft\Office\ClickToRun\Configuration',
        'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Office\ClickToRun\Configuration'
    )
    $officeProductReleaseIds = @(
        foreach ($registryPath in $officeConfigurationPaths) {
            $configuration = Get-ItemProperty -Path $registryPath -ErrorAction SilentlyContinue
            if ($configuration -and -not [string]::IsNullOrWhiteSpace([string]$configuration.ProductReleaseIds)) {
                [string]$configuration.ProductReleaseIds
            }
        }
    )

    return [PSCustomObject]@{
        Entries = $installedEntries
        OfficeProductReleaseIds = $officeProductReleaseIds
    }
}

function Test-WinGetExactInstalledId {
    param (
        [Parameter(Mandatory = $true)]
        [string]$AppId
    )

    if ([string]::IsNullOrWhiteSpace($AppId)) { return $false }

    try {
        $listOutput = & winget list --id $AppId --exact --accept-source-agreements --disable-interactivity 2>$null
        $idPattern = '(?i)(?<![A-Za-z0-9._+-])' + [regex]::Escape($AppId.Trim()) + '(?![A-Za-z0-9._+-])'

        foreach ($line in @($listOutput)) {
            if ([string]$line -match $idPattern) { return $true }
        }
    } catch {
        return $false
    }

    return $false
}

function ConvertTo-AppNameKey {
    param ([string]$Name)

    if ([string]::IsNullOrWhiteSpace($Name)) { return "" }

    $cleanName = $Name -replace '\s*\([^)]*\)\s*$', ''
    $cleanName = $cleanName -replace '[®™©]', ''
    return ($cleanName -replace '[^A-Za-z0-9]', '').ToLowerInvariant()
}

function Test-AppIsInstalledWinGetArray {
    param (
        [System.IO.FileInfo]$packageFile,
        [System.Collections.Generic.HashSet[string]]$installedIdsSet,
        [PSCustomObject]$installedAppInventory
    )

    if ($packageFile.Extension -eq ".ps1") { return $false }

    $rawContent = Get-Content -LiteralPath $packageFile.FullName -Raw -ErrorAction SilentlyContinue
    if ([string]::IsNullOrWhiteSpace($rawContent)) { return $false }
    $cmdString = $rawContent.Trim()

    # 1. Windows Optional Features (DISM)
    if ($cmdString -match 'Enable-WindowsOptionalFeature|DISM') {
        if ($cmdString -match '-FeatureName\s+["'']?([^"''\s]+)["'']?') {
            $featureName = $matches[1]
            $featureStatus = Get-WindowsOptionalFeature -Online -FeatureName $featureName -ErrorAction SilentlyContinue
            if ($featureStatus -and $featureStatus.State -eq "Enabled") { return $true }
        }
        return $false
    }

    # 2. Extract the package ID from the local install definition.
    $appId = ""
    if ($cmdString -match '(?i)--id\s+["'']?([^"''\s]+)["'']?') {
        $appId = $matches[1].Trim()
    }

    $packageName = [string]$packageFile.BaseName
    $officeProductIds = (@($installedAppInventory.OfficeProductReleaseIds) -join ';')

    if ($appId -ieq 'Microsoft.Office' -and $packageName -match '(?i)^Microsoft\s+Office\s+2024\b') {
        if ($officeProductIds -match '(?i)2024') { return $true }

        foreach ($entry in @($installedAppInventory.Entries)) {
            if ([string]$entry.DisplayName -match '(?i)^Microsoft\s+Office.*\b2024\b') { return $true }
        }
        return $false
    }

    if ($appId -ieq 'Microsoft.Office' -and $packageName -match '(?i)^Microsoft\s+365\b') {
        if ($officeProductIds -match '(?i)(O365|M365|Microsoft365)') { return $true }

        foreach ($entry in @($installedAppInventory.Entries)) {
            if ([string]$entry.DisplayName -match '(?i)^(Microsoft\s+365|Microsoft\s+Office\s+365|Microsoft\s+365\s+Apps)\b') {
                return $true
            }
        }
        return $false
    }

    # 3. Exact package ID from WinGet's JSON export.
    if (-not [string]::IsNullOrWhiteSpace($appId) -and
        $installedIdsSet -and $installedIdsSet.Contains($appId)) {
        return $true
    }

    # 4. Query WinGet directly if export could not map this package.
    if (-not [string]::IsNullOrWhiteSpace($appId) -and
        (Test-WinGetExactInstalledId -AppId $appId)) {
        return $true
    }

    # 5. Display-name fallback
    if ($appId -ieq 'Intel.IntelDriverAndSupportAssistant') {
        foreach ($entry in @($installedAppInventory.Entries)) {
            if ([string]$entry.DisplayName -match '(?i)\bIntel\b.*(?:Driver\s*(?:&|and)\s*Support\s*Assistant|\bDSA\b)') {
                return $true
            }
        }
    }

    $packageNameKey = ConvertTo-AppNameKey -Name $packageName
    if ($packageNameKey.Length -ge 4) {
        foreach ($entry in @($installedAppInventory.Entries)) {
            $installedNameKey = ConvertTo-AppNameKey -Name ([string]$entry.DisplayName)
            if ([string]::IsNullOrWhiteSpace($installedNameKey)) { continue }

            if ($installedNameKey -eq $packageNameKey) { return $true }

            if ($installedNameKey.StartsWith($packageNameKey, [StringComparison]::OrdinalIgnoreCase)) {
                $suffix = $installedNameKey.Substring($packageNameKey.Length)
                if ($suffix -match '^(?:\d|x64|x86|32bit|64bit|enus|eng|update|version)') {
                    return $true
                }
            }
        }
    }

    return $false
}

# ------------------------------------------------------------------------------
# HELPER 3: EXECUTE SELECTED LOCAL PACKAGE (.ps1 OR .txt)
# ------------------------------------------------------------------------------
function Invoke-PackageItemExecution {
    param (
        [Parameter(Mandatory = $true)]
        [System.IO.FileInfo]$SelectedPackage,
        [Parameter(Mandatory = $true)]
        [int]$Index
    )

    $appName = $SelectedPackage.BaseName

    Write-Host ""
    Write-Host "====================================================" -ForegroundColor Cyan
    Write-Host ">>> Processing Item [$Index]: $appName <<<" -ForegroundColor Cyan
    Write-Host "====================================================" -ForegroundColor Cyan

    # --- BRANCH 1: CUSTOM POWERSHELL SCRIPT (.ps1) ---
    if ($SelectedPackage.Extension -eq ".ps1") {
        Write-Host "[+] Executing Custom Script Installer: $($SelectedPackage.Name)" -ForegroundColor Green
        Write-Host ""
        & $SelectedPackage.FullName
        Write-Host ""
        Write-Host "[V] Finished Custom Script execution for: $appName" -ForegroundColor Green
        $script:needCacheRefresh = $true
    }
    # --- BRANCH 2: TEXT DEFINITION FILES (.txt) ---
    else {
        $rawContent = Get-Content -LiteralPath $SelectedPackage.FullName -Raw -ErrorAction SilentlyContinue
        if ([string]::IsNullOrWhiteSpace($rawContent)) {
            Write-Host "[!] Error: File '$($SelectedPackage.Name)' is empty!" -ForegroundColor Red
            return
        }
        $cmdString = $rawContent.Trim()

        # Windows Feature Check
        if ($cmdString -match 'Enable-WindowsOptionalFeature|DISM') {
            $featureName = ""
            if ($cmdString -match '-FeatureName\s+["'']?([^"''\s]+)["'']?') {
                $featureName = $matches[1]
            }

            $isInstalled = $false
            if (-not [string]::IsNullOrWhiteSpace($featureName)) {
                Write-Host "[+] Checking Windows Feature status for '$featureName'..." -ForegroundColor Yellow
                $featureStatus = Get-WindowsOptionalFeature -Online -FeatureName $featureName -ErrorAction SilentlyContinue
                if ($featureStatus -and $featureStatus.State -eq "Enabled") {
                    $isInstalled = $true
                }
            }

            if ($isInstalled) {
                Write-Host "[!] WARNING: Windows Feature '$featureName' is ALREADY ENABLED!" -ForegroundColor Yellow
                Write-Host "    Skipping installation." -ForegroundColor DarkGray
            } else {
                Write-Host "[+] Enabling Windows Feature..." -ForegroundColor Green
                Write-Host "    Command: $cmdString" -ForegroundColor Gray
                Write-Host ""
                Invoke-Expression $cmdString
                Write-Host ""
                Write-Host "[V] Feature activation completed: $appName" -ForegroundColor Green
            }
        } 
        # WinGet Command Check
        else {
            if ($cmdString -notmatch '--accept-package-agreements') { $cmdString += " --accept-package-agreements" }
            if ($cmdString -notmatch '--accept-source-agreements') { $cmdString += " --accept-source-agreements" }
            if ($cmdString -notmatch '--disable-interactivity') { $cmdString += " --disable-interactivity" }

            $appId = ""
            if ($cmdString -match '--id\s+["'']?([^"''\s]+)["'']?') { $appId = $matches[1] }

            $isInstalled = $false
            if (-not [string]::IsNullOrWhiteSpace($appId)) {
                Write-Host "[+] Checking if '$appName' (ID: $appId) is installed..." -ForegroundColor Yellow
                if (Test-WinGetExactInstalledId -AppId $appId) { $isInstalled = $true }
            }

            if ($isInstalled) {
                Write-Host "[!] WARNING: '$appName' is ALREADY INSTALLED on this system!" -ForegroundColor Yellow
                Write-Host "    Skipping installation." -ForegroundColor DarkGray
            } else {
                Write-Host "[+] Executing WinGet installation command..." -ForegroundColor Green
                Write-Host "    Command: $cmdString" -ForegroundColor Gray
                Write-Host ""
                
                Invoke-Expression $cmdString
                Start-Sleep -Seconds 2
                
                Write-Host ""
                Write-Host "[V] Finished installation task for: $appName" -ForegroundColor Green
                $script:needCacheRefresh = $true
            }
        }
    }
}

# ------------------------------------------------------------------------------
# HELPER 4: RECURSIVE DIRECTORY MENU LOOP (ROOT + SUB-FOLDERS)
# ------------------------------------------------------------------------------
function Show-PackageDirectoryMenu {
    param (
        [Parameter(Mandatory = $true)]
        [string]$TargetDir,
        [Parameter(Mandatory = $false)]
        [string]$Breadcrumb = "WinGet",
        [Parameter(Mandatory = $false)]
        [bool]$IsRoot = $true
    )

    while ($true) {
        Clear-Host
        Write-Host "========================================================================================================" -ForegroundColor Cyan
        Write-Host "                                  SMART PACKAGE & FEATURE INSTALLER                                     " -ForegroundColor Cyan
        Write-Host "  Copyright (c) 2026 Trung Nguyen (82429801+trungtdv4@users.noreply.github.com). All rights reserved.   " -ForegroundColor DarkGray
        Write-Host "                      Licensed under the GNU General Public License v3.0 (GPLv3).                       " -ForegroundColor DarkGray
        Write-Host "========================================================================================================" -ForegroundColor Cyan
        Write-Host ""

        # Load/Refresh WinGet ID cache & registry inventory only when Check Installed is ON
        if ($script:checkInstalled) {
            if ($null -eq $script:installedIdsSet -or $script:needCacheRefresh) {
                $script:installedIdsSet = Get-WinGetInstalledIdHashSet
                $script:installedAppInventory = Get-InstalledApplicationRegistryInventory
                $script:needCacheRefresh = $false
                Write-Host ""
            }
        } else {
            $script:installedIdsSet = $null
            $script:installedAppInventory = $null
        }

        # 1. Quet danh sach thu muc con (Sub-folders) -> Danh so La Ma (I, II, III... X...)
        $subFolders = @(Get-ChildItem -Path $TargetDir -Directory -ErrorAction SilentlyContinue | Sort-Object Name)
        $romanLookup = @{}

        if ($subFolders.Count -gt 0) {
            Write-Host "CATEGORY SUB-MENUS [$Breadcrumb]:" -ForegroundColor Magenta
            for ($f = 0; $f -lt $subFolders.Count; $f++) {
                $romanKey = ConvertTo-RomanNumeral -Number ($f + 1)
                $romanLookup[$romanKey] = $subFolders[$f]

                $itemCount = @(Get-ChildItem -Path $subFolders[$f].FullName -File -ErrorAction SilentlyContinue |
                    Where-Object { $_.Extension -eq ".txt" -or $_.Extension -eq ".ps1" }).Count

                Write-Host ("  {0,4}. {1} " -f $romanKey, $subFolders[$f].Name) -NoNewline -ForegroundColor Yellow
                Write-Host "($itemCount items)" -ForegroundColor DarkGray
            }
            Write-Host ""
        }

        # 2. Quet danh sach file .txt va .ps1 trong thu muc hien tai -> Danh so thu tu 1, 2, 3...
        $packageFiles = @(Get-ChildItem -Path $TargetDir -File -ErrorAction SilentlyContinue |
            Where-Object { $_.Extension -eq ".txt" -or $_.Extension -eq ".ps1" } |
            Sort-Object Name)

        Write-Host "AVAILABLE PACKAGES & CUSTOM INSTALLERS [$Breadcrumb]:" -ForegroundColor Yellow

        if ($packageFiles.Count -gt 0) {
            for ($i = 0; $i -lt $packageFiles.Count; $i++) {
                $file = $packageFiles[$i]
                $extTag = if ($file.Extension -eq ".ps1") { " [Custom Script]" } else { "" }
                
                if ($script:checkInstalled) {
                    $isInstalled = Test-AppIsInstalledWinGetArray -packageFile $file -installedIdsSet $script:installedIdsSet -installedAppInventory $script:installedAppInventory

                    if ($isInstalled) {
                        Write-Host "  $($i + 1). $($file.BaseName)$extTag " -NoNewline -ForegroundColor Green
                        Write-Host "[Installed]" -ForegroundColor DarkGreen
                    } else {
                        Write-Host "  $($i + 1). $($file.BaseName)$extTag" -ForegroundColor White
                    }
                } else {
                    Write-Host "  $($i + 1). $($file.BaseName)$extTag" -ForegroundColor White
                }
            }
        } else {
            Write-Host "  (No standalone package files in this folder)" -ForegroundColor DarkGray
        }

        Write-Host ""
        $statusDisplay = if ($script:checkInstalled) { "[ON - Scanned]" } else { "[OFF - Fast Mode]" }
        $statusColor   = if ($script:checkInstalled) { "Green" } else { "DarkGray" }
        Write-Host "  N1. Check Installed Status: " -NoNewline -ForegroundColor Cyan
        Write-Host "$statusDisplay" -ForegroundColor $statusColor
        Write-Host "  N2. Input App ID Manually (Fallback for special apps)" -ForegroundColor Yellow
        Write-Host "  N3. Other? (Search online repository)" -ForegroundColor Blue

        if ($IsRoot) {
            Write-Host "   0. Return to Main Menu" -ForegroundColor Gray
        } else {
            Write-Host "   0. Back to Previous Menu" -ForegroundColor Gray
        }

        Write-Host "--------------------------------------------------------------------------------------------------------" -ForegroundColor Cyan
        if ($subFolders.Count -gt 0) {
            Write-Host "Tips: Enter Roman numerals (I, II... X) to open Category folders, or numbers (1,3) to install apps." -ForegroundColor Gray
        } else {
            Write-Host "Tips: Enter numbers separated by commas to install multiple items (e.g., 1,3)" -ForegroundColor Gray
        }

        $selectionInput = Read-Host "Select an option, category, or package number(s)"
        if ([string]::IsNullOrWhiteSpace($selectionInput)) { continue }

        $trimmedInput = $selectionInput.Trim()

        # Exit / Back
        if ($trimmedInput -eq '0') { break }

        # Option N1: Toggle Check Installed Status
        if ($trimmedInput -ieq 'N1') {
            $script:checkInstalled = -not $script:checkInstalled
            if ($script:checkInstalled) { $script:needCacheRefresh = $true }
            continue
        }

        # Option N2: Manual App ID Input
        if ($trimmedInput -ieq 'N2') {
            Invoke-WinGetManualIdInstall
            continue
        }

        # Option N3: Online Search
        if ($trimmedInput -ieq 'N3') {
            Invoke-WinGetOnlineSearch
            continue
        }

        # Option Roman Numerals (I, II, III... X...): Open Sub-Folder Menu
        $upperInput = $trimmedInput.ToUpperInvariant()
        if ($romanLookup.ContainsKey($upperInput)) {
            $selectedFolder = $romanLookup[$upperInput]
            Show-PackageDirectoryMenu -TargetDir $selectedFolder.FullName -Breadcrumb "$Breadcrumb > $($selectedFolder.Name)" -IsRoot $false
            continue
        }

        # Option Numbers (1, 2, 3... or 1,3): Install Packages
        $selectedIndices = $trimmedInput -split ',' | ForEach-Object { $_.Trim() } | Where-Object { $_ -match '^\d+$' }

        if (-not $selectedIndices -or $selectedIndices.Count -eq 0) {
            Write-Host "[!] Invalid selection. Please enter a valid number, Roman numeral (I, II... X), N1-Nn, or 0!" -ForegroundColor Red
            Start-Sleep -Seconds 1
            continue
        }

        foreach ($indexStr in $selectedIndices) {
            $index = [int]$indexStr
            if ($packageFiles.Count -gt 0 -and $index -gt 0 -and $index -le $packageFiles.Count) {
                Invoke-PackageItemExecution -SelectedPackage $packageFiles[$index - 1] -Index $index
            } else {
                Write-Host "[!] Option '$indexStr' is out of range. Skipped." -ForegroundColor Red
            }
        }

        Write-Host ""
        Write-Host "====================================================" -ForegroundColor Green
        Write-Host "[V] All selected tasks completed!" -ForegroundColor Green
        Write-Host "====================================================" -ForegroundColor Green
        Write-Host ""
        Write-Host "Press ENTER to return..." -ForegroundColor Gray
        Read-Host | Out-Null
    }
}

# ------------------------------------------------------------------------------
# MAIN ENTRY POINT
# ------------------------------------------------------------------------------
$script:checkInstalled = $false
$script:installedIdsSet = $null
$script:installedAppInventory = $null
$script:needCacheRefresh = $false

Show-PackageDirectoryMenu -TargetDir $wingetDir -Breadcrumb "WinGet" -IsRoot $true

# ------------------------------------------------------------------------------
# [FLAG: GLOBAL_ERROR_TRAP] - Giu man hinh dung lai neu co loi bat ngo
# ------------------------------------------------------------------------------
trap {
    Write-Host ""
    Write-Host "====================================================" -ForegroundColor Red
    Write-Host "[!] CRITICAL ERROR DETECTED:" -ForegroundColor Red
    Write-Host $_.Exception.Message -ForegroundColor Yellow
    Write-Host "Script Location: $($_.InvocationInfo.PositionMessage)" -ForegroundColor Gray
    Write-Host "====================================================" -ForegroundColor Red
    Write-Host ""
    Write-Host "Press ENTER to exit..." -ForegroundColor White
    Read-Host | Out-Null
    continue
}