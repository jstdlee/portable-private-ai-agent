#Requires -Version 5.1
<#
.SYNOPSIS
  Downloads aichat + llama.cpp binaries into bin\<platform>\ (no install, no admin).

.EXAMPLE
  .\scripts\setup.ps1
  .\scripts\setup.ps1 -AllPlatforms
  .\scripts\setup.ps1 -Model qwen3.5-4b
#>
param(
    [string]$Platform = '',
    [switch]$AllPlatforms,
    [switch]$Force,
    [string]$Model = ''
)

$ErrorActionPreference = 'Stop'
$ScriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$Root = Split-Path -Parent $ScriptDir

function Read-EnvFile([string]$Path) {
    $h = @{}
    if (Test-Path -LiteralPath $Path) {
        foreach ($line in Get-Content -LiteralPath $Path) {
            $t = $line.Trim()
            if ($t -eq '' -or $t.StartsWith('#')) { continue }
            $i = $t.IndexOf('=')
            if ($i -lt 1) { continue }
            $h[$t.Substring(0, $i).Trim()] = $t.Substring($i + 1).Trim()
        }
    }
    return $h
}

$versions = Read-EnvFile (Join-Path $Root 'versions.env')
$aichatVersion = $versions['AICHAT_VERSION']
$llamaTag = $versions['LLAMA_CPP_TAG']

$AichatTargets = @{
    'linux-x64'     = 'x86_64-unknown-linux-musl'
    'linux-arm64'   = 'aarch64-unknown-linux-musl'
    'macos-arm64'   = 'aarch64-apple-darwin'
    'macos-x64'     = 'x86_64-apple-darwin'
    'windows-x64'   = 'x86_64-pc-windows-msvc'
    'windows-arm64' = 'aarch64-pc-windows-msvc'
}

$LlamaAssets = @{
    'linux-x64'     = "llama-$llamaTag-bin-ubuntu-x64.tar.gz"
    'linux-arm64'   = "llama-$llamaTag-bin-ubuntu-arm64.tar.gz"
    'macos-arm64'   = "llama-$llamaTag-bin-macos-arm64.tar.gz"
    'windows-x64'   = "llama-$llamaTag-bin-win-cpu-x64.zip"
    'windows-arm64' = "llama-$llamaTag-bin-win-cpu-arm64.zip"
}

function Get-DefaultPlatform {
    if ($env:PROCESSOR_ARCHITECTURE -eq 'ARM64') { return 'windows-arm64' }
    return 'windows-x64'
}

function Expand-Download([string]$Archive, [string]$Dest) {
    New-Item -ItemType Directory -Force -Path $Dest | Out-Null
    if ($Archive.EndsWith('.zip')) {
        Expand-Archive -LiteralPath $Archive -DestinationPath $Dest -Force
    } elseif (Get-Command tar.exe -ErrorAction SilentlyContinue) {
        & tar.exe -xzf $Archive -C $Dest
    } else {
        throw "cannot extract $Archive (need tar.exe for .tar.gz on Windows)"
    }
}

function Install-Platform([string]$p) {
    $dest = Join-Path $Root "bin\$p"
    New-Item -ItemType Directory -Force -Path $dest | Out-Null

    $target = $AichatTargets[$p]
    if (-not $target) { throw "unknown platform: $p" }
    $isWin = $p.StartsWith('windows-')

    # ---- aichat -----------------------------------------------------------
    $aichatName = if ($isWin) { 'aichat.exe' } else { 'aichat' }
    if (-not $Force -and (Test-Path -LiteralPath (Join-Path $dest $aichatName))) {
        Write-Host "aichat: already present for $p"
    } else {
        $tmp = Join-Path ([System.IO.Path]::GetTempPath()) ("ppai-" + [guid]::NewGuid())
        New-Item -ItemType Directory -Force -Path $tmp | Out-Null
        try {
            $ext = if ($isWin) { 'zip' } else { 'tar.gz' }
            $file = "aichat-$aichatVersion-$target.$ext"
            $url = "https://github.com/sigoden/aichat/releases/download/$aichatVersion/$file"
            $dl = Join-Path $tmp $file
            Write-Host "downloading aichat $aichatVersion for $p ..."
            Invoke-WebRequest -UseBasicParsing -Uri $url -OutFile $dl
            $x = Join-Path $tmp 'x'
            Expand-Download -Archive $dl -Dest $x
            $found = Get-ChildItem -Path $x -Recurse -File -Filter $aichatName | Select-Object -First 1
            if (-not $found) { throw "aichat binary not found inside $file" }
            Copy-Item -LiteralPath $found.FullName -Destination (Join-Path $dest $aichatName) -Force
        } finally {
            Remove-Item -Recurse -Force -LiteralPath $tmp -ErrorAction SilentlyContinue
        }
    }

    # ---- llama.cpp --------------------------------------------------------
    $lasset = $LlamaAssets[$p]
    if (-not $lasset) {
        Write-Host "warn: llama.cpp has no prebuilt for $p - skipped" -ForegroundColor Yellow
        return
    }
    $srvName = if ($isWin) { 'llama-server.exe' } else { 'llama-server' }
    if (-not $Force -and (Test-Path -LiteralPath (Join-Path $dest $srvName))) {
        Write-Host "llama.cpp: already present for $p"
    } else {
        $tmp = Join-Path ([System.IO.Path]::GetTempPath()) ("ppai-" + [guid]::NewGuid())
        New-Item -ItemType Directory -Force -Path $tmp | Out-Null
        try {
            $url = "https://github.com/ggml-org/llama.cpp/releases/download/$llamaTag/$lasset"
            $dl = Join-Path $tmp $lasset
            Write-Host "downloading $lasset ..."
            Invoke-WebRequest -UseBasicParsing -Uri $url -OutFile $dl
            $x = Join-Path $tmp 'x'
            Expand-Download -Archive $dl -Dest $x
            $found = Get-ChildItem -Path $x -Recurse -File -Filter $srvName | Select-Object -First 1
            if (-not $found) { throw "llama-server not found inside $lasset" }
            $srcdir = Split-Path -Parent $found.FullName
            Copy-Item -Path (Join-Path $srcdir '*') -Destination $dest -Recurse -Force
        } finally {
            Remove-Item -Recurse -Force -LiteralPath $tmp -ErrorAction SilentlyContinue
        }
    }
    Write-Host "installed: $dest"
}

if ($AllPlatforms) {
    $platforms = @('linux-x64', 'linux-arm64', 'macos-arm64', 'windows-x64', 'windows-arm64')
} else {
    if (-not $Platform) { $Platform = Get-DefaultPlatform }
    $platforms = @($Platform)
}

foreach ($p in $platforms) { Install-Platform $p }

if ($Model) {
    & (Join-Path $ScriptDir 'fetch-model.ps1') $Model
}

Write-Host ''
Write-Host 'Next steps:'
Write-Host '  .\scripts\fetch-model.ps1 -List'
Write-Host '  .\scripts\fetch-model.ps1 qwen3.5-4b'
Write-Host '  .\scripts\start.bat'
