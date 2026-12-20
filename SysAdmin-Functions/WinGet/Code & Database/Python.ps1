#Requires -Version 5.1
<#
  Install-Python.ps1
  Dùng:  .\Install-Python.ps1              # cài bản mới nhất
         .\Install-Python.ps1 -Version 3.14  # ép cài nhánh cụ thể
#>
[CmdletBinding()]
param(
    [string]$Version   # ví dụ: 3.14 (bỏ trống = tự chọn bản mới nhất)
)

$ErrorActionPreference = 'Stop'

# 1. Kiểm tra winget
if (-not (Get-Command winget -ErrorAction SilentlyContinue)) {
    throw 'Không tìm thấy winget. Hãy cập nhật "App Installer" từ Microsoft Store.'
}

# 2. Tự dò nhánh Python 3.x mới nhất trên winget
if (-not $Version) {
    $out = winget search 'Python.Python' --source winget --accept-source-agreements | Out-String
    $minors = [regex]::Matches($out, 'Python\.Python\.3\.(\d+)') |
              ForEach-Object { [int]$_.Groups[1].Value } |
              Sort-Object -Unique
    if (-not $minors) { throw 'Không tìm thấy gói Python.Python.3.x trên winget.' }
    $Version = "3.$($minors[-1])"
}

$id = "Python.Python.$Version"
Write-Host "==> Đang cài $id ..." -ForegroundColor Cyan

# 3. Cài đặt
winget install -e --id $id --source winget --silent `
    --accept-package-agreements --accept-source-agreements

# -1978335189 = đã cài sẵn / không có bản cập nhật, không phải lỗi
if ($LASTEXITCODE -ne 0 -and $LASTEXITCODE -ne -1978335189) {
    throw "winget cài thất bại (mã lỗi: $LASTEXITCODE)"
}

# 4. Nạp lại PATH cho phiên PowerShell hiện tại
$env:Path = [Environment]::GetEnvironmentVariable('Path', 'Machine') + ';' +
            [Environment]::GetEnvironmentVariable('Path', 'User')

# 5. Kiểm tra
python --version
python -m pip --version
Write-Host '==> Xong. Hãy mở lại terminal/IDE để nhận PATH mới.' -ForegroundColor Green