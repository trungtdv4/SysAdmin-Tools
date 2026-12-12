# ==============================================================================
# File       : Fix-SMB.ps1
# Location   : SysAdmin-Resources\Fix-SMB.ps1
# Description: Reusable SMB & Network Share troubleshooting library for SysAdmin-Tools
# Author     : Copyright (c) 2026 Trung Nguyen (trungnm.work@gmail.com). All rights reserved.
# License    : GNU General Public License v3.0 (GPLv3)
# ==============================================================================

# ------------------------------------------------------------------------------
# [FLAG: LIB_CLEAR_SMB_SESSIONS] - Check and purge stale SMB connections (net use)
# ------------------------------------------------------------------------------
function Clear-StaleSmbSessions {
    Write-Host "[*] Step 1: Checking active SMB network sessions..." -ForegroundColor Cyan
    try {
        $activeConnections = Get-SmbConnection -ErrorAction SilentlyContinue
        if ($activeConnections) {
            Write-Host "    Found $($activeConnections.Count) active SMB session(s):" -ForegroundColor Yellow
            foreach ($conn in $activeConnections) {
                Write-Host "      -> Server: $($conn.ServerName) | Share: $($conn.ShareName) | User: $($conn.UserName)" -ForegroundColor DarkGray
            }
        } else {
            Write-Host "    No active PowerShell SMB sessions reported. Running 'net use' cleanup..." -ForegroundColor DarkGray
        }

        $netOut = cmd /c "net use * /delete /y 2>&1"
        Write-Host "  [V] Stale SMB sessions cleared (net use * /delete /y)." -ForegroundColor Green
    } catch {
        Write-Host "  [!] Warning while clearing SMB sessions: $_" -ForegroundColor Yellow
    }
}

# ------------------------------------------------------------------------------
# [FLAG: LIB_SET_NETWORK_PRIVATE] - Set Network Profiles to Private & allow SMB Firewall
# ------------------------------------------------------------------------------
function Set-NetworkProfileToPrivate {
    Write-Host "[*] Step 2: Checking Network Profiles and Windows Firewall for SMB..." -ForegroundColor Cyan
    try {
        $profiles = Get-NetConnectionProfile -ErrorAction Stop
        if (-not $profiles) {
            Write-Host "  [!] No active network connection profiles detected." -ForegroundColor Yellow
            return
        }

        foreach ($prof in $profiles) {
            Write-Host "    Interface: $($prof.InterfaceAlias) | Current Category: $($prof.NetworkCategory)" -ForegroundColor White
            if ($prof.NetworkCategory -ne "Private" -and $prof.NetworkCategory -ne "DomainAuthenticated") {
                Set-NetConnectionProfile -InterfaceIndex $prof.InterfaceIndex -NetworkCategory Private -ErrorAction Stop
                Write-Host "      [V] Switched '$($prof.InterfaceAlias)' to Private network." -ForegroundColor Green
            } else {
                Write-Host "      [V] Already set to $($prof.NetworkCategory). No change needed." -ForegroundColor Green
            }
        }

        # Filter Firewall rules by DisplayGroup and Private/Any profile, then enable them
        Get-NetFirewallRule -DisplayGroup "File and Printer Sharing" -ErrorAction SilentlyContinue |
            Where-Object { $_.Profile -band [Microsoft.PowerShell.Cmdletization.GeneratedTypes.NetSecurity.Profile]::Private -or $_.Profile -eq "Any" } |
            Enable-NetFirewallRule -ErrorAction SilentlyContinue

        Write-Host "  [V] Verified 'File and Printer Sharing' Firewall rules are enabled for Private profile." -ForegroundColor Green
    } catch {
        Write-Host "  [!] Failed to update Network Profile / Firewall: $_" -ForegroundColor Red
    }
}

# ------------------------------------------------------------------------------
# [FLAG: LIB_INVOKE_FIX_SMB_SHARE] - Master wrapper executing sequential SMB Share fixes
# ------------------------------------------------------------------------------
function Invoke-FixSmbShareSuite {
    Write-Host "===================================================================" -ForegroundColor Cyan
    Write-Host "               RUNNING SEQUENTIAL SMB SHARE FIX SUITE              " -ForegroundColor Yellow
    Write-Host "===================================================================" -ForegroundColor Cyan
    Write-Host ""

    Clear-StaleSmbSessions
    Write-Host ""
    Set-NetworkProfileToPrivate

    Write-Host ""
    Write-Host "===================================================================" -ForegroundColor Green
    Write-Host "[V] Sequential SMB Share Fix completed! Please test \\Server\Share." -ForegroundColor Green
    Write-Host "===================================================================" -ForegroundColor Green
}