<# :
@cls
@echo off
title SYSTEM HARDWARE INFORMATION

:: 1. Kiem tra va yeu cau quyen Administrator (Xoa block nay neu tool khong can quyen Admin)
net session >nul 2>&1
if %errorLevel% neq 0 (
    powershell -NoProfile -ExecutionPolicy Bypass -Command "Start-Process '%~f0' -Verb RunAs"
    exit /b
)

:: 2. Khởi tạo đường dẫn file .ps1 tạm trong thư mục Temp của Windows
set "ps1_temp=%temp%\run_ps1_%random%.ps1"

:: 3. Copy toàn bộ nội dung của chính file .bat này thành file .ps1
copy /y "%~f0" "%ps1_temp%" >nul

:: 4. Gọi PowerShell đọc và thực thi nguyên bản file .ps1 vừa tạo
powershell -NoProfile -ExecutionPolicy Bypass -File "%ps1_temp%"

:: 5. Xóa file tạm sau khi chạy xong để dọn dẹp hệ thống
del "%ps1_temp%" >nul 2>&1

:: 6. Dừng màn hình và thoát Batch
pause
exit /b
#>

# =========================================================
# LÕI POWERSHELL CỦA BẠN BẮT ĐẦU TỪ ĐÂY
# =========================================================
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8

# Module File: SysAdmin-Functions/System Hardware Information.ps1
# Description: Fetches detailed CPU, RAM, Disk, VGA, and Active Network/Public IP specifications

Clear-Host
Write-Host "========================================================================================================" -ForegroundColor Cyan
Write-Host "                                      SYSTEM HARDWARE INFORMATION                                       " -ForegroundColor Cyan
Write-Host "  Copyright (c) 2026 Trung Nguyen (82429801+trungtdv4@users.noreply.github.com). All rights reserved.   " -ForegroundColor DarkGray
Write-Host "                      Licensed under the GNU General Public License v3.0 (GPLv3).                       " -ForegroundColor DarkGray
Write-Host "========================================================================================================" -ForegroundColor Cyan
Write-Host ""
Write-Host "[+] Fetching hardware specifications & network status, please wait..." -ForegroundColor Yellow

# ------------------------------------------------------------------------------
# [FLAG: DETECT_OS_INFO] - Phat hien He dieu hanh, Ban Build & Kien truc Chip
# ------------------------------------------------------------------------------
function Get-OSDetailedInformation {
    Write-Host " 1. Detecting Operating System Details..." -ForegroundColor Yellow
    
    try {
        $os = Get-CimInstance -ClassName Win32_OperatingSystem -ErrorAction Stop
        
        $osName = $os.Caption.Replace("Microsoft ", "").Trim()
        $osArch = $os.OSArchitecture
        if ([string]::IsNullOrWhiteSpace($osArch)) {
            $osArch = $env:PROCESSOR_ARCHITECTURE
        }

        $buildNumber = $os.BuildNumber
        $displayVersion = "N/A"
        
        $regPath = "HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion"
        if (Test-Path $regPath) {
            $regProps = Get-ItemProperty -Path $regPath -ErrorAction SilentlyContinue
            if ($regProps.DisplayVersion) {
                $displayVersion = $regProps.DisplayVersion
            } elseif ($regProps.ReleaseId) {
                $displayVersion = $regProps.ReleaseId
            }
        }

        Write-Host "  - Operating System : $osName" -ForegroundColor White
        Write-Host "  - Version / Build  : $displayVersion (Build $buildNumber)" -ForegroundColor White
        Write-Host "  - Architecture     : $osArch" -ForegroundColor White
    } catch {
        Write-Host "  [!] Unable to retrieve OS Information: $_" -ForegroundColor Red
    }
}

# ------------------------------------------------------------------------------
# [FLAG: HELPER_NETWORK_UTILS] - Cac ham ho tro lay chi tiet IP, Gateway, DNS, IPv6 & Public IP
# ------------------------------------------------------------------------------
function Convert-PrefixToMask {
    param ([int]$PrefixLength)
    if ($PrefixLength -lt 0 -or $PrefixLength -gt 32) { return "" }
    $binaryStr = ('1' * $PrefixLength).PadRight(32, '0')
    $octets = for ($i = 0; $i -lt 32; $i += 8) {
        [Convert]::ToInt32($binaryStr.Substring($i, 8), 2)
    }
    return ($octets -join '.')
}

function Get-AdapterCurrentDetails {
    param ([int]$InterfaceIndex, [string]$AdapterName)

    $ipInterface = Get-NetIPInterface -InterfaceIndex $InterfaceIndex -AddressFamily IPv4 -ErrorAction SilentlyContinue
    $dhcpMode = if ($ipInterface) { $ipInterface.Dhcp } else { "Unknown" }

    $ipv4Obj = Get-NetIPAddress -InterfaceIndex $InterfaceIndex -AddressFamily IPv4 -ErrorAction SilentlyContinue |
               Where-Object { $_.IPAddress -notlike '169.254.*' } | Select-Object -First 1

    $currentIp = if ($ipv4Obj) { $ipv4Obj.IPAddress } else { "" }
    $currentPrefix = if ($ipv4Obj) { [int]$ipv4Obj.PrefixLength } else { 24 }
    $currentMask = if ($ipv4Obj) { Convert-PrefixToMask -PrefixLength $currentPrefix } else { "255.255.255.0" }

    $routeObjs = @(Get-NetRoute -InterfaceIndex $InterfaceIndex -DestinationPrefix "0.0.0.0/0" -ErrorAction SilentlyContinue |
                   Sort-Object RouteMetric)
    $gwList = @()
    foreach ($r in $routeObjs) {
        $gwList += [PSCustomObject]@{
            NextHop     = $r.NextHop
            RouteMetric = $r.RouteMetric
        }
    }

    $dnsObj = Get-DnsClientServerAddress -InterfaceIndex $InterfaceIndex -AddressFamily IPv4 -ErrorAction SilentlyContinue
    $currentDnsList = if ($dnsObj -and $dnsObj.ServerAddresses.Count -gt 0) { @($dnsObj.ServerAddresses) } else { @() }

    $ipv6Binding = Get-NetAdapterBinding -Name $AdapterName -ComponentID ms_tcpip6 -ErrorAction SilentlyContinue
    $ipv6Enabled = if ($ipv6Binding) { $ipv6Binding.Enabled } else { $false }

    return [PSCustomObject]@{
        DhcpMode    = $dhcpMode
        IPAddress   = $currentIp
        Prefix      = $currentPrefix
        SubnetMask  = $currentMask
        GatewayList = $gwList
        DnsList     = $currentDnsList
        IPv6Enabled = $ipv6Enabled
    }
}

function Get-PublicNetworkInfo {
    # Uu tien nguon 1: ip-api.com (nhanh, tra ve day du IP + ISP + Quoc gia)
    try {
        $res = Invoke-RestMethod -Uri "http://ip-api.com/json/?fields=status,query,isp,org,city,country" -TimeoutSec 3 -ErrorAction Stop
        if ($res.status -eq "success") {
            $ispName = if ($res.isp) { $res.isp } else { $res.org }
            $loc = if ($res.city -and $res.country) { "$($res.city), $($res.country)" } else { $res.country }
            return [PSCustomObject]@{
                IsOnline = $true
                PublicIP = $res.query
                ISP      = $ispName
                Location = $loc
            }
        }
    } catch {}

    # Nguon du phong 2: ipinfo.io (neu nguon 1 bi chan hoac timeout)
    try {
        $res2 = Invoke-RestMethod -Uri "https://ipinfo.io/json" -TimeoutSec 3 -ErrorAction Stop
        if ($res2.ip) {
            return [PSCustomObject]@{
                IsOnline = $true
                PublicIP = $res2.ip
                ISP      = $res2.org
                Location = "$($res2.city), $($res2.country)"
            }
        }
    } catch {}

    return [PSCustomObject]@{
        IsOnline = $false
        PublicIP = "Offline / No Internet"
        ISP      = "N/A"
        Location = "N/A"
    }
}

# ------------------------------------------------------------------------------
# [FLAG: FETCH_HARDWARE_SPECS] - Thu thap thong tin phan cung he thong
# ------------------------------------------------------------------------------
# Model & Serial
$computerSystem = Get-CimInstance -ClassName Win32_ComputerSystem
$bios = Get-CimInstance -ClassName Win32_BIOS

# CPU Details
$cpu = Get-CimInstance -ClassName Win32_Processor
$cpuName = $cpu.Name.Trim()
$cpuCores = $cpu.NumberOfCores
$cpuThreads = $cpu.NumberOfLogicalProcessors
$cpuMaxGhz = [math]::Round($cpu.MaxClockSpeed / 1000, 2)

# RAM
$ramTotalBytes = (Get-CimInstance -ClassName Win32_PhysicalMemory | Measure-Object -Property Capacity -Sum).Sum
$ramTotalGB = [math]::Round($ramTotalBytes / 1GB, 2)

# Storage
$disks = Get-CimInstance -ClassName Win32_DiskDrive

# VGA
$gpus = Get-CimInstance -ClassName Win32_VideoController

# Network: Chi loc cac Card mang dang hoat dong (Status = Up)
$activeAdapters = @(Get-NetAdapter -ErrorAction SilentlyContinue | Where-Object { $_.Status -eq "Up" } | Sort-Object -Property Name)
$wifiInterfaces = netsh wlan show interfaces 2>$null
$publicNetInfo = Get-PublicNetworkInfo

# ------------------------------------------------------------------------------
# [FLAG: DISPLAY_HARDWARE_REPORT] - Hien thi bao cao phan cung & cau hinh mang
# ------------------------------------------------------------------------------
Write-Host "====================================================" -ForegroundColor DarkGray

# Goi ham lay thong tin OS
Get-OSDetailedInformation

Write-Host ""
Write-Host " 2. SYSTEM MODEL & SERIAL NUMBER" -ForegroundColor Yellow
Write-Host "  - Manufacturer   : $($computerSystem.Manufacturer)" -ForegroundColor White
Write-Host "  - Model Name     : $($computerSystem.Model)" -ForegroundColor White
Write-Host "  - Serial Number  : $($bios.SerialNumber)" -ForegroundColor White

Write-Host ""
Write-Host " 3. PROCESSOR (CPU)" -ForegroundColor Yellow
Write-Host "  - CPU Model      : $cpuName" -ForegroundColor White
Write-Host "  - Cores / Threads: $cpuCores Cores / $cpuThreads Threads" -ForegroundColor White
Write-Host "  - Base Clock     : $cpuMaxGhz GHz" -ForegroundColor White

Write-Host ""
Write-Host " 4. SYSTEM MEMORY (RAM)" -ForegroundColor Yellow
Write-Host "  - Capacity       : $ramTotalGB GB" -ForegroundColor White

Write-Host ""
Write-Host " 5. STORAGE DISKS" -ForegroundColor Yellow
foreach ($disk in $disks) {
    $diskSizeGB = [math]::Round($disk.Size / 1GB, 2)
    Write-Host "  - Disk Model     : $($disk.Model) ($diskSizeGB GB)" -ForegroundColor White
}

Write-Host ""
Write-Host " 6. GRAPHICS CARDS (VGA)" -ForegroundColor Yellow
foreach ($gpu in $gpus) {
    Write-Host "  - GPU Model      : $($gpu.Name)" -ForegroundColor White
}

Write-Host ""
Write-Host " 7. ACTIVE NETWORK ADAPTERS, PUBLIC IP & WI-FI SUPPORTS" -ForegroundColor Yellow

# Hien thi thong tin Public IP & ISP truoc
if ($publicNetInfo.IsOnline) {
    Write-Host "  [WAN / INTERNET CONNECTION]" -ForegroundColor Cyan
    Write-Host "  - Public IPv4    : $($publicNetInfo.PublicIP)" -ForegroundColor Green
    Write-Host "  - ISP / Provider : $($publicNetInfo.ISP)" -ForegroundColor White
    Write-Host "  - Location       : $($publicNetInfo.Location)" -ForegroundColor Gray
    Write-Host ""
} else {
    Write-Host "  [WAN / INTERNET CONNECTION]" -ForegroundColor DarkGray
    Write-Host "  - Internet Status: Offline (Khong co ket noi Internet)" -ForegroundColor Red
    Write-Host ""
}

# Hien thi chi tiet tung Card mang dang Up
if ($activeAdapters.Count -eq 0) {
    Write-Host "  [!] Khong co Card mang nao dang hoat dong (Up)!" -ForegroundColor Red
} else {
    foreach ($net in $activeAdapters) {
        $netInfo = Get-AdapterCurrentDetails -InterfaceIndex $net.ifIndex -AdapterName $net.Name
        $ipDisplay = if ($netInfo.IPAddress) { "$($netInfo.IPAddress) / $($netInfo.SubnetMask) (/$($netInfo.Prefix))" } else { "Chua cap IP (Empty)" }
        $dnsDisplay = if ($netInfo.DnsList.Count -gt 0) { $netInfo.DnsList -join ", " } else { "Auto / Empty" }
        $ipv6Display = if ($netInfo.IPv6Enabled) { "Enabled" } else { "Disabled" }

        Write-Host "  - Adapter        : $($net.Name) - $($net.InterfaceDescription)" -ForegroundColor White
        Write-Host "    Status / Speed : $($net.Status) ($($net.LinkSpeed)) | MAC: $($net.MacAddress)" -ForegroundColor Green
        Write-Host "    IP Mode        : $($netInfo.DhcpMode)" -ForegroundColor Gray
        Write-Host "    IPv4 / Subnet  : $ipDisplay" -ForegroundColor Gray

        if ($netInfo.GatewayList.Count -eq 0) {
            Write-Host "    Default GW     : Empty" -ForegroundColor Gray
        } else {
            for ($g = 0; $g -lt $netInfo.GatewayList.Count; $g++) {
                $gwObj = $netInfo.GatewayList[$g]
                $roleTag = if ($g -eq 0) { "[Primary]" } else { "[Backup]" }
                if ($g -eq 0) {
                    Write-Host ("    Default GW     : {0,-15} (Metric: {1}) {2}" -f $gwObj.NextHop, $gwObj.RouteMetric, $roleTag) -ForegroundColor Gray
                } else {
                    Write-Host ("                     {0,-15} (Metric: {1}) {2}" -f $gwObj.NextHop, $gwObj.RouteMetric, $roleTag) -ForegroundColor DarkGray
                }
            }
        }

        Write-Host "    DNS Server     : $dnsDisplay" -ForegroundColor Gray
        Write-Host "    IPv6 Status    : $ipv6Display" -ForegroundColor Gray
        Write-Host ""
    }
}

if ($wifiInterfaces -match "Radio types supported|Các loại đài phát được hỗ trợ") {
    $wifiTypes = ($wifiInterfaces | Select-String -Pattern "Radio types supported|Các loại đài phát được hỗ trợ").Line.Split(":")[-1].Trim()
    Write-Host "  - Wi-Fi Standards: $wifiTypes" -ForegroundColor Green
}
Write-Host "====================================================" -ForegroundColor DarkGray

Write-Host ""
Write-Host "Press ENTER to return to main menu..." -ForegroundColor Gray
Read-Host | Out-Null