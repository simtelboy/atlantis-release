param(
    [string]$GitHubRepo = "simtelboy/atlantis-release",
    [string]$GiteeRepo = "simtel/atlantis-for-android"
)
# 把 GitHub android-latest 的 APK 镜像到 Gitee。
# 用法：pwsh -File scripts/mirror-gitee.ps1
# Gitee token 优先取环境变量 GITEE_TOKEN，否则读本机 git 凭据里的 gitee.com。
$ErrorActionPreference = "Stop"
$env:GIT_TERMINAL_PROMPT = "0"

$token = $env:GITEE_TOKEN
if ([string]::IsNullOrWhiteSpace($token)) {
    $cred = "protocol=https`nhost=gitee.com`n`n" | git credential fill 2>$null
    $token = ($cred | Where-Object { $_ -like "password=*" }) -replace "^password=", ""
}
if ([string]::IsNullOrWhiteSpace($token)) { throw "找不到 Gitee token（设置 GITEE_TOKEN 或登录 gitee.com）" }

$meta = gh release view android-latest -R $GitHubRepo --json body -q .body
$ver = [regex]::Match($meta, 'versionCode\s*=\s*(\d+)').Groups[1].Value
$name = [regex]::Match($meta, 'versionName\s*=\s*(\S+)').Groups[1].Value
if (-not $ver) { throw "GitHub release 缺少 versionCode: $meta" }
$bodyText = "versionCode=$ver versionName=$name built from simtelboy/atlantis-android"

$tmp = Join-Path $env:TEMP ("atlantis-gitee-" + [guid]::NewGuid().ToString("N"))
New-Item -ItemType Directory -Path $tmp | Out-Null
gh release download android-latest -R $GitHubRepo -p "*.apk" -D $tmp --clobber

$api = "https://gitee.com/api/v5/repos/$GiteeRepo"
try {
    $old = Invoke-RestMethod -Uri "$api/releases/tags/android-latest?access_token=$token" -TimeoutSec 30
    Invoke-RestMethod -Method Delete -Uri "$api/releases/$($old.id)?access_token=$token" -TimeoutSec 60 | Out-Null
    Write-Host "已删除旧 Gitee release $($old.id)"
} catch { Write-Host "没有旧 Gitee release，直接创建" }

$payload = @{ tag_name = "android-latest"; name = "Atlantis Android"; body = $bodyText
    target_commitish = "master"; prerelease = $false } | ConvertTo-Json
$new = Invoke-RestMethod -Method Post -Uri "$api/releases?access_token=$token" `
    -ContentType "application/json; charset=utf-8" `
    -Body ([Text.Encoding]::UTF8.GetBytes($payload)) -TimeoutSec 60

foreach ($f in @("atlantis-phone.apk", "atlantis-car.apk")) {
    $path = Join-Path $tmp $f
    $r = Invoke-RestMethod -Method Post -Uri "$api/releases/$($new.id)/attach_files?access_token=$token" `
        -Form @{ file = Get-Item $path } -TimeoutSec 1800
    Write-Host "已上传 $($r.name)"
}
Remove-Item -Recurse -Force $tmp
Write-Host "Gitee 镜像完成: $bodyText"
