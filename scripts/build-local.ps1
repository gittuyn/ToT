<#
.SYNOPSIS
    Local fallback builder for ToT Android arm64 APK when GitHub Actions is unavailable or quota-limited.
.EXAMPLE
    .\scripts\build-local.ps1
    .\scripts\build-local.ps1 -Tag v0.9.7 -FlClashDir "D:\BaiduSyncdisk\DSH\TOT\FlClash" -SigningDir "D:\BaiduSyncdisk\DSH\ToT-signing"
#>
param(
    [string]$Tag = "",
    [string]$FlClashDir = "",
    [string]$SigningDir = "D:\BaiduSyncdisk\DSH\ToT-signing",
    [string]$OutDir = "",
    [switch]$KeepWorktree
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

$RepoRoot = (Resolve-Path (Join-Path $PSScriptRoot "..")).Path
if (-not $FlClashDir) {
    $FlClashDir = Join-Path (Split-Path $RepoRoot -Parent) "FlClash"
}
if (-not $OutDir) {
    $OutDir = Join-Path $RepoRoot "dist"
}

Write-Host "=== Checking required local build tools ==="
$requiredTools = @("git", "python", "flutter", "dart", "go", "cargo", "rustup", "java")
$missing = @()
foreach ($tool in $requiredTools) {
    if (-not (Get-Command $tool -ErrorAction SilentlyContinue)) {
        $missing += $tool
    }
}
if ($missing.Count -gt 0) {
    throw "Missing required build tools on PATH: $($missing -join ', '). Install them first (see README.md)."
}

if (-not $env:ANDROID_HOME -and -not $env:ANDROID_SDK_ROOT) {
    $defaultSdk = Join-Path $env:LOCALAPPDATA "Android\Sdk"
    if (Test-Path $defaultSdk) {
        $env:ANDROID_HOME = $defaultSdk
    } else {
        throw "ANDROID_HOME is not set and default Android SDK was not found at $defaultSdk"
    }
}
$sdkRoot = if ($env:ANDROID_HOME) { $env:ANDROID_HOME } else { $env:ANDROID_SDK_ROOT }

if (-not (Test-Path (Join-Path $FlClashDir ".git"))) {
    throw "FlClash git repository not found at $FlClashDir. Clone https://github.com/gittuyn/FlClash.git there first."
}

$jksFile = Join-Path $SigningDir "tot-release.jks"
$infoFile = Join-Path $SigningDir "signing-info.txt"
if (-not (Test-Path $jksFile) -or -not (Test-Path $infoFile)) {
    throw "Signing files not found in $SigningDir (need tot-release.jks and signing-info.txt)."
}

$signMap = @{}
Get-Content $infoFile | ForEach-Object {
    if ($_ -match '^([^#=]+)=(.*)$') {
        $signMap[$Matches[1].Trim()] = $Matches[2].Trim()
    }
}

Write-Host "=== Fetching upstream tags in $FlClashDir ==="
$remotes = git -C $FlClashDir remote
$fetchRemote = if ($remotes -contains "upstream") { "upstream" } else { "origin" }
git -C $FlClashDir fetch $fetchRemote --tags --force

if (-not $Tag) {
    $Tag = (git -C $FlClashDir tag --list "v*" --sort=-v:refname | Where-Object { $_ -match '^v\d+\.\d+\.\d+$' } | Select-Object -First 1)
    if (-not $Tag) { throw "Could not detect latest stable v* tag in $FlClashDir" }
}
Write-Host "Target upstream tag: $Tag"

$worktreeDir = Join-Path $env:TEMP ("tot-build-" + ($Tag -replace '[^a-zA-Z0-9._-]', '_') + "-" + [guid]::NewGuid().ToString("N").Substring(0, 8))
Write-Host "=== Creating clean git worktree at $worktreeDir ==="
git -C $FlClashDir worktree add --detach $worktreeDir "refs/tags/$Tag"

try {
    git -C $worktreeDir -c url.https://github.com/.insteadOf=git@github.com: submodule update --init --recursive --depth 1

    Write-Host "=== Reading upstream toolchain config ==="
    $tcJson = python (Join-Path $RepoRoot "scripts\read-upstream-toolchain.py") --upstream-dir $worktreeDir --json
    $tc = $tcJson | ConvertFrom-Json
    Write-Host "Upstream expects: Flutter=$($tc.flutter_version), Go=$($tc.go_version), NDK=$($tc.ndk_version)"

    if (-not $env:ANDROID_NDK_HOME) {
        $ndkDir = Join-Path $sdkRoot "ndk"
        if (Test-Path $ndkDir) {
            $latestNdk = Get-ChildItem $ndkDir -Directory | Sort-Object Name -Descending | Select-Object -First 1
            if ($latestNdk) { $env:ANDROID_NDK_HOME = $latestNdk.FullName }
        }
    }
    if (-not $env:ANDROID_NDK_HOME) {
        throw "ANDROID_NDK_HOME is not set and no NDK found under $sdkRoot\ndk"
    }
    Write-Host "Using ANDROID_NDK_HOME=$($env:ANDROID_NDK_HOME)"

    Write-Host "=== Applying ToT branding & version ==="
    python (Join-Path $RepoRoot "scripts\apply-tot-branding.py") `
        --upstream-dir $worktreeDir `
        --overlay-dir (Join-Path $RepoRoot "overlay") `
        --tag $Tag

    Write-Host "=== Configuring Android release signing ==="
    Copy-Item -Path $jksFile -Destination (Join-Path $worktreeDir "android\app\keystore.jks") -Force
    $localProps = Join-Path $worktreeDir "android\local.properties"
    @(
        "sdk.dir=$($sdkRoot -replace '\\', '\\')"
        "keyAlias=$($signMap['KEY_ALIAS'])"
        "storePassword=$($signMap['STORE_PASSWORD'])"
        "keyPassword=$($signMap['KEY_PASSWORD'])"
    ) | Add-Content -Path $localProps -Encoding ASCII

    Write-Host "=== Ensuring Rust Android arm64 target ==="
    rustup target add aarch64-linux-android

    Write-Host "=== Fetching & verifying CA bundle ==="
    $caTarget = Join-Path $worktreeDir ($tc.ca_bundle_path -replace '/', '\')
    New-Item -ItemType Directory -Force -Path (Split-Path $caTarget -Parent) | Out-Null
    Invoke-WebRequest -Uri "https://curl.se/ca/$($tc.ca_bundle)" -OutFile $caTarget -UseBasicParsing
    $actualHash = (Get-FileHash -Path $caTarget -Algorithm SHA256).Hash.ToLower()
    if ($actualHash -ne $tc.ca_bundle_sha256.ToLower()) {
        throw "CA bundle SHA-256 mismatch! Expected $($tc.ca_bundle_sha256), got $actualHash"
    }

    Write-Host "=== Building ToT Android arm64 APK ==="
    Push-Location $worktreeDir
    try {
        flutter pub get
        dart tool/package.dart android --arch arm64 --tag $Tag --env stable -v
    } finally {
        Pop-Location
    }

    $apk = Get-ChildItem -Path (Join-Path $worktreeDir "dist") -Recurse -Filter "*.apk" | Select-Object -First 1
    if (-not $apk) { throw "No APK found in $worktreeDir\dist" }

    New-Item -ItemType Directory -Force -Path $OutDir | Out-Null
    $version = $Tag.TrimStart('v')
    $destApk = Join-Path $OutDir "ToT-$version-android-arm64-v8a.apk"
    Copy-Item -Path $apk.FullName -Destination $destApk -Force

    $apkHash = (Get-FileHash -Path $destApk -Algorithm SHA256).Hash.ToLower()
    "$apkHash  $(Split-Path $destApk -Leaf)" | Set-Content -Path (Join-Path $OutDir "SHA256SUMS.txt") -Encoding ASCII

    Write-Host "`nBuild succeeded!"
    Write-Host "APK: $destApk"
    Write-Host "SHA256: $apkHash"
} finally {
    if (-not $KeepWorktree) {
        Write-Host "=== Cleaning up temporary worktree ==="
        git -C $FlClashDir worktree remove --force $worktreeDir 2>$null
        if (Test-Path $worktreeDir) { Remove-Item -Recurse -Force $worktreeDir -ErrorAction SilentlyContinue }
    } else {
        Write-Host "Kept worktree at $worktreeDir"
    }
}
