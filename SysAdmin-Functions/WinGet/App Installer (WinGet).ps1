# ==============================================================================
# Script Name: App Installer (WinGet).ps1
# Description: Installs / Repairs Microsoft App Installer (WinGet) on
#              Windows Server 2022 and Windows 10 22H2 (x64 / x86 / arm64).
# Author     : Copyright (c) 2026 Trung Nguyen (82429801+trungtdv4@users.noreply.github.com). All rights reserved.
# ==============================================================================

function Test-IsAdministrator {
    $currentPrincipal = New-Object Security.Principal.WindowsPrincipal([Security.Principal.WindowsIdentity]::GetCurrent())
    return $currentPrincipal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

function Get-SystemArchitectureTag {
    $arch = $env:PROCESSOR_ARCHITEW6432
    if ([string]::IsNullOrWhiteSpace($arch)) {
        $arch = $env:PROCESSOR_ARCHITECTURE
    }

    switch ($arch.ToUpperInvariant()) {
        "AMD64" { return "x64" }
        "ARM64" { return "arm64" }
        "X86"   { return "x86" }
        default {
            if ([Environment]::Is64BitOperatingSystem) { return "x64" }
            return "x86"
        }
    }
}

function Update-SessionPathForWinGet {
    $machinePath = [System.Environment]::GetEnvironmentVariable("Path", "Machine")
    $userPath    = [System.Environment]::GetEnvironmentVariable("Path", "User")
    $env:Path    = ($machinePath, $userPath | Where-Object { -not [string]::IsNullOrWhiteSpace($_) }) -join ";"

    $windowsAppsDir = Join-Path $env:LOCALAPPDATA "Microsoft\WindowsApps"
    if ((Test-Path -LiteralPath $windowsAppsDir) -and ($env:Path -notlike "*$windowsAppsDir*")) {
        $env:Path = "$env:Path;$windowsAppsDir"
    }
}

function Get-WorkingWinGetCommand {
    Update-SessionPathForWinGet

    $candidates = @()
    $cmd = Get-Command winget.exe -ErrorAction SilentlyContinue
    if ($cmd) {
        $candidates += $cmd.Source
    }

    $aliasPath = Join-Path $env:LOCALAPPDATA "Microsoft\WindowsApps\winget.exe"
    if (Test-Path -LiteralPath $aliasPath) {
        $candidates += $aliasPath
    }

    $progFilesPkg = Get-ChildItem -Path (Join-Path $env:ProgramFiles "WindowsApps") -Filter "Microsoft.DesktopAppInstaller_*" -Directory -ErrorAction SilentlyContinue |
        Sort-Object Name -Descending |
        Select-Object -First 1
    if ($progFilesPkg) {
        $directExe = Join-Path $progFilesPkg.FullName "winget.exe"
        if (Test-Path -LiteralPath $directExe) {
            $candidates += $directExe
        }
    }

    foreach ($exePath in ($candidates | Select-Object -Unique)) {
        try {
            $versionOutput = (& $exePath --version 2>$null | Out-String).Trim()
            if ($LASTEXITCODE -eq 0 -and -not [string]::IsNullOrWhiteSpace($versionOutput)) {
                return [PSCustomObject]@{
                    Path    = $exePath
                    Version = $versionOutput
                }
            }
        } catch {
            continue
        }
    }

    return $null
}

function Install-AppxDependencySafe {
    param (
        [Parameter(Mandatory = $true)]
        [string]$PackagePath
    )

    $fileName = [System.IO.Path]::GetFileName($PackagePath)
    try {
        Add-AppxPackage -Path $PackagePath -ErrorAction Stop
        Write-Host "    [V] Installed dependency: $fileName" -ForegroundColor Green
        return $true
    } catch {
        $msg = $_.Exception.Message
        if ($msg -match '0x80073D06|higher version|already installed') {
            Write-Host "    [i] Dependency already satisfied (newer/same version): $fileName" -ForegroundColor DarkGray
            return $true
        }
        Write-Host "    [!] Warning installing dependency '$fileName': $msg" -ForegroundColor DarkYellow
        return $false
    }
}

function Save-FileFastWithTimeout {
    param (
        [Parameter(Mandatory = $true)]
        [string]$Url,
        [Parameter(Mandatory = $true)]
        [string]$OutFile
    )

    $curlCmd = Get-Command curl.exe -ErrorAction SilentlyContinue
    if ($curlCmd) {
        & $curlCmd.Source -L --fail --connect-timeout 20 --max-time 180 --progress-bar -o $OutFile $Url
        if ($LASTEXITCODE -ne 0 -or -not (Test-Path -LiteralPath $OutFile)) {
            throw "curl.exe failed to download '$Url' (exit code: $LASTEXITCODE)."
        }
        return
    }

    $webClient = New-Object System.Net.WebClient
    try {
        $webClient.Headers.Add("User-Agent", "SysAdmin-Tools-AppInstaller")
        $webClient.DownloadFile($Url, $OutFile)
    } finally {
        $webClient.Dispose()
    }
}

function Install-WinGetFromGitHubRelease {
    param (
        [Parameter(Mandatory = $true)]
        [string]$ArchTag,
        [Parameter(Mandatory = $true)]
        [string]$TempDir
    )

    Write-Host ""
    Write-Host "[+] Method 2 (Fallback): Fetching latest App Installer (WinGet) release from GitHub..." -ForegroundColor Yellow

    $releaseApi = "https://api.github.com/repos/microsoft/winget-cli/releases/latest"
    $release = Invoke-RestMethod -Uri $releaseApi -Headers @{ "User-Agent" = "SysAdmin-Tools-AppInstaller" } -TimeoutSec 30 -UseBasicParsing -ErrorAction Stop

    $msixBundle = $release.assets | Where-Object { $_.name -eq "Microsoft.DesktopAppInstaller_8wekyb3d8bbwe.msixbundle" } | Select-Object -First 1
    $depsZip    = $release.assets | Where-Object { $_.name -eq "DesktopAppInstaller_Dependencies.zip" } | Select-Object -First 1
    $licenseXml = $release.assets | Where-Object { $_.name -like "*_License1.xml" } | Select-Object -First 1

    if (-not $msixBundle -or -not $depsZip) {
        throw "Required WinGet release assets were not found in the latest GitHub release ($($release.tag_name))."
    }

    Write-Host "    Found release: $($release.tag_name)" -ForegroundColor Cyan

    $bundlePath  = Join-Path $TempDir $msixBundle.name
    $depsZipPath = Join-Path $TempDir $depsZip.name
    $depsDir     = Join-Path $TempDir "Dependencies"
    $licensePath = if ($licenseXml) { Join-Path $TempDir $licenseXml.name } else { $null }

    Write-Host "[+] Downloading $($msixBundle.name)..." -ForegroundColor Yellow
    Save-FileFastWithTimeout -Url $msixBundle.browser_download_url -OutFile $bundlePath

    Write-Host "[+] Downloading $($depsZip.name)..." -ForegroundColor Yellow
    Save-FileFastWithTimeout -Url $depsZip.browser_download_url -OutFile $depsZipPath

    if ($licenseXml) {
        Write-Host "[+] Downloading $($licenseXml.name)..." -ForegroundColor Yellow
        Save-FileFastWithTimeout -Url $licenseXml.browser_download_url -OutFile $licensePath
    }

    Write-Host "[+] Extracting dependencies for architecture [$ArchTag]..." -ForegroundColor Yellow
    Expand-Archive -Path $depsZipPath -DestinationPath $depsDir -Force -ErrorAction Stop

    $archSubDir = Join-Path $depsDir $ArchTag
    if (Test-Path -LiteralPath $archSubDir) {
        $depFiles = @(Get-ChildItem -Path $archSubDir -File | Where-Object { $_.Extension -in ".appx", ".msix" } | Sort-Object Name)
    } else {
        $depFiles = @(Get-ChildItem -Path $depsDir -Recurse -File | Where-Object {
            ($_.Extension -in ".appx", ".msix") -and ($_.FullName -match "(?i)[\\/_]$ArchTag[\\/_.]")
        } | Sort-Object Name)
    }

    $depPaths = @($depFiles | ForEach-Object { $_.FullName })

    if ($depPaths.Count -gt 0) {
        Write-Host "[+] Installing framework dependencies ($($depPaths.Count) package(s))..." -ForegroundColor Yellow
        foreach ($depPath in $depPaths) {
            Install-AppxDependencySafe -PackagePath $depPath | Out-Null
        }
    } else {
        Write-Host "[!] No matching architecture dependencies found in archive; continuing..." -ForegroundColor DarkYellow
    }

    Write-Host "[+] Installing Microsoft.DesktopAppInstaller (.msixbundle)..." -ForegroundColor Yellow
    $appxInstalled = $false
    try {
        if ($depPaths.Count -gt 0) {
            Add-AppxPackage -Path $bundlePath -DependencyPath $depPaths -ForceApplicationShutdown -ForceUpdateFromAnyVersion -ErrorAction Stop
        } else {
            Add-AppxPackage -Path $bundlePath -ForceApplicationShutdown -ForceUpdateFromAnyVersion -ErrorAction Stop
        }
        $appxInstalled = $true
    } catch {
        Write-Host "    [!] Retrying Add-AppxPackage without -DependencyPath..." -ForegroundColor DarkYellow
        Add-AppxPackage -Path $bundlePath -ForceApplicationShutdown -ForceUpdateFromAnyVersion -ErrorAction Stop
        $appxInstalled = $true
    }

    if ($appxInstalled) {
        Write-Host "    [V] AppX package registered for current user." -ForegroundColor Green
    }

    Write-Host "[+] Provisioning App Installer system-wide (for Windows Server / all users)..." -ForegroundColor Yellow
    try {
        if ($licensePath -and (Test-Path -LiteralPath $licensePath)) {
            if ($depPaths.Count -gt 0) {
                try {
                    Add-AppxProvisionedPackage -Online -PackagePath $bundlePath -DependencyPackagePath $depPaths -LicensePath $licensePath -ErrorAction Stop | Out-Null
                } catch {
                    Add-AppxProvisionedPackage -Online -PackagePath $bundlePath -LicensePath $licensePath -ErrorAction Stop | Out-Null
                }
            } else {
                Add-AppxProvisionedPackage -Online -PackagePath $bundlePath -LicensePath $licensePath -ErrorAction Stop | Out-Null
            }
        } else {
            Add-AppxProvisionedPackage -Online -PackagePath $bundlePath -SkipLicense -ErrorAction Stop | Out-Null
        }
        Write-Host "    [V] Provisioned package installed successfully." -ForegroundColor Green
    } catch {
        Write-Host "    [i] System-wide provisioning skipped/warning: $($_.Exception.Message)" -ForegroundColor DarkYellow
    }
}

function Install-WinGetViaPowerShellModule {
    Write-Host "[+] Method 1: Installing via Microsoft.WinGet.Client module..." -ForegroundColor Yellow

    if (-not (Get-PackageProvider -Name NuGet -ListAvailable -ErrorAction SilentlyContinue)) {
        Write-Host "    Installing NuGet PackageProvider..." -ForegroundColor Gray
        Install-PackageProvider -Name NuGet -MinimumVersion 2.8.5.201 -Force -Confirm:$false -ErrorAction Stop | Out-Null
    }

    if (-not (Get-Module -ListAvailable -Name Microsoft.WinGet.Client)) {
        Write-Host "    Installing Microsoft.WinGet.Client from PSGallery..." -ForegroundColor Gray
        Install-Module -Name Microsoft.WinGet.Client -Force -Confirm:$false -Repository PSGallery -AllowClobber -Scope AllUsers -ErrorAction Stop | Out-Null
    }

    Import-Module Microsoft.WinGet.Client -Force -ErrorAction Stop

    Write-Host "    Running Repair-WinGetPackageManager -AllUsers -Latest..." -ForegroundColor Gray
    try {
        Repair-WinGetPackageManager -AllUsers -Latest -ErrorAction Stop
    } catch {
        Write-Host "    Retrying Repair-WinGetPackageManager -AllUsers..." -ForegroundColor DarkYellow
        Repair-WinGetPackageManager -AllUsers -ErrorAction Stop
    }
}

function Invoke-AppInstallerSetup {
    $prevProgress = $ProgressPreference
    $tempDir = Join-Path $env:TEMP ("SysAdminTools-AppInstaller-{0}" -f ([guid]::NewGuid().ToString("N")))

    try {
        [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
        $ProgressPreference = 'SilentlyContinue'

        Write-Host "========================================================================================================" -ForegroundColor Cyan
        Write-Host "                        MICROSOFT APP INSTALLER (WINGET) AUTOMATED INSTALLER                            " -ForegroundColor Cyan
        Write-Host "  Copyright (c) 2026 Trung Nguyen (82429801+trungtdv4@users.noreply.github.com). All rights reserved.   " -ForegroundColor DarkGray
        Write-Host "                      Licensed under the GNU General Public License v3.0 (GPLv3).                       " -ForegroundColor DarkGray
        Write-Host "========================================================================================================" -ForegroundColor Cyan
        Write-Host ""

        if (-not (Test-IsAdministrator)) {
            Write-Host "[!] Error: Administrator privileges are required to install and provision App Installer!" -ForegroundColor Red
            Write-Host "    Please run SysAdmin-Tools as Administrator and try again." -ForegroundColor Yellow
            return
        }

        $osCaption = (Get-CimInstance -ClassName Win32_OperatingSystem -ErrorAction SilentlyContinue).Caption
        if ([string]::IsNullOrWhiteSpace($osCaption)) {
            $osCaption = [System.Environment]::OSVersion.VersionString
        }
        $archTag = Get-SystemArchitectureTag

        Write-Host "[+] Detected OS           : $osCaption" -ForegroundColor Gray
        Write-Host "[+] Detected Architecture : $archTag" -ForegroundColor Gray
        Write-Host ""

        # Check current WinGet state
        $existingWinGet = Get-WorkingWinGetCommand
        if ($existingWinGet) {
            Write-Host "[i] WinGet is already installed and working: $($existingWinGet.Version)" -ForegroundColor Green
            Write-Host "    Path: $($existingWinGet.Path)" -ForegroundColor DarkGray
            Write-Host ""
            $confirm = Read-Host "Do you want to reinstall / update App Installer to the latest version? (Y/N)"
            if ($confirm.Trim() -notmatch '^(?i)y(es)?$') {
                Write-Host "[i] Keeping existing App Installer installation." -ForegroundColor Gray
                return
            }
            Write-Host ""
        } else {
            Write-Host "[i] WinGet is not currently available on this system. Starting installation..." -ForegroundColor Yellow
            Write-Host ""
        }

        New-Item -Path $tempDir -ItemType Directory -Force | Out-Null

        $installSucceeded = $false
        try {
            Install-WinGetViaPowerShellModule
            $installSucceeded = $true
        } catch {
            Write-Host "[!] Method 1 (Microsoft.WinGet.Client) failed: $($_.Exception.Message)" -ForegroundColor Red
        }

        $verifiedWinGet = Get-WorkingWinGetCommand
        if (-not $verifiedWinGet) {
            try {
                Install-WinGetFromGitHubRelease -ArchTag $archTag -TempDir $tempDir
                $installSucceeded = $true
            } catch {
                Write-Host "[!] Method 2 (GitHub direct install) failed: $($_.Exception.Message)" -ForegroundColor Red
            }
            $verifiedWinGet = Get-WorkingWinGetCommand
        }

        Write-Host ""
        if ($verifiedWinGet) {
            Write-Host "[+] Initializing WinGet source agreements and local index..." -ForegroundColor Yellow
            & $verifiedWinGet.Path list --id Microsoft.DesktopAppInstaller --exact --accept-source-agreements --disable-interactivity 2>$null | Out-Null

            Write-Host ""
            Write-Host "====================================================" -ForegroundColor Green
            Write-Host "[V] App Installer (WinGet) installed successfully!" -ForegroundColor Green
            Write-Host "    Version : $($verifiedWinGet.Version)" -ForegroundColor Cyan
            Write-Host "    Path    : $($verifiedWinGet.Path)" -ForegroundColor DarkGray
            Write-Host "====================================================" -ForegroundColor Green
        } elseif ($installSucceeded) {
            Write-Host "[!] Packages were deployed, but 'winget.exe' was not detected in the current session PATH." -ForegroundColor Yellow
            Write-Host "    Please restart SysAdmin-Tools or sign out and back in, then verify with 'winget --version'." -ForegroundColor Gray
        } else {
            Write-Host "[!] Failed to install App Installer (WinGet). Please check internet access and system policies." -ForegroundColor Red
        }
    } finally {
        $ProgressPreference = $prevProgress
        if (Test-Path -LiteralPath $tempDir) {
            Remove-Item -LiteralPath $tempDir -Recurse -Force -ErrorAction SilentlyContinue
        }
    }
}

Invoke-AppInstallerSetup
