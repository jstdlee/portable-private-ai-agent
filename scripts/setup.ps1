#Requires -Version 5.1
<#
.SYNOPSIS
  Downloads aichat + (ollama or llama.cpp) binaries into bin\<platform>\ (no install, no admin).

.EXAMPLE
  .\scripts\setup.ps1
  .\scripts\setup.ps1 -Backend llama
  .\scripts\setup.ps1 -AllPlatforms
  .\scripts\setup.ps1 -Model qwen4:35b-a3b-q4_K_M
#>
param(
    [string]$Platform = '',
    [switch]$AllPlatforms,
    [switch]$Force,
    [string]$Model = '',
    [string]$Backend = ''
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
$ollamaVersion = $versions['OLLAMA_VERSION']

if (-not $Backend) {
    $Backend = $env:PORTABLE_AI_BACKEND
    if (-not $Backend) { $Backend = (Read-EnvFile (Join-Path $Root 'config\portable.env'))['PORTABLE_AI_BACKEND'] }
    if (-not $Backend) { $Backend = 'ollama' }
}
if ($Backend -notin @('ollama', 'llama', 'both')) {
    throw "unknown backend: $Backend (use ollama | llama | both)"
}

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

$OllamaAssets = @{
    'linux-x64'     = 'ollama-linux-amd64.tar.zst'
    'linux-arm64'   = 'ollama-linux-arm64.tar.zst'
    'macos-arm64'   = 'ollama-darwin.tgz'
    'macos-x64'     = 'ollama-darwin.tgz'
    'windows-x64'   = 'ollama-windows-amd64.zip'
    'windows-arm64' = 'ollama-windows-arm64.zip'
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
        & tar.exe -xf $Archive -C $Dest
        if ($LASTEXITCODE -ne 0) { throw "tar.exe failed to extract $Archive" }
    } else {
        throw "cannot extract $Archive (need tar.exe on Windows)"
    }
}

function Install-Aichat([string]$p) {
    $dest = Join-Path $Root "bin\$p"
    New-Item -ItemType Directory -Force -Path $dest | Out-Null
    $target = $AichatTargets[$p]
    if (-not $target) { throw "unknown platform: $p" }
    $isWin = $p.StartsWith('windows-')
    $name = if ($isWin) { 'aichat.exe' } else { 'aichat' }

    if (-not $Force -and (Test-Path -LiteralPath (Join-Path $dest $name))) {
        Write-Host "aichat: already present for $p"
        return
    }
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
        $found = Get-ChildItem -Path $x -Recurse -File -Filter $name | Select-Object -First 1
        if (-not $found) { throw "aichat binary not found inside $file" }
        Copy-Item -LiteralPath $found.FullName -Destination (Join-Path $dest $name) -Force
    } finally {
        Remove-Item -Recurse -Force -LiteralPath $tmp -ErrorAction SilentlyContinue
    }
}

function Install-Llama([string]$p) {
    $dest = Join-Path $Root "bin\$p"
    New-Item -ItemType Directory -Force -Path $dest | Out-Null
    $asset = $LlamaAssets[$p]
    if (-not $asset) {
        Write-Host "warn: llama.cpp has no prebuilt for $p - skipped" -ForegroundColor Yellow
        return
    }
    $isWin = $p.StartsWith('windows-')
    $srv = if ($isWin) { 'llama-server.exe' } else { 'llama-server' }
    if (-not $Force -and (Test-Path -LiteralPath (Join-Path $dest $srv))) {
        Write-Host "llama.cpp: already present for $p"
        return
    }
    $tmp = Join-Path ([System.IO.Path]::GetTempPath()) ("ppai-" + [guid]::NewGuid())
    New-Item -ItemType Directory -Force -Path $tmp | Out-Null
    try {
        $url = "https://github.com/ggml-org/llama.cpp/releases/download/$llamaTag/$asset"
        $dl = Join-Path $tmp $asset
        Write-Host "downloading $asset ..."
        Invoke-WebRequest -UseBasicParsing -Uri $url -OutFile $dl
        $x = Join-Path $tmp 'x'
        Expand-Download -Archive $dl -Dest $x
        $found = Get-ChildItem -Path $x -Recurse -File -Filter $srv | Select-Object -First 1
        if (-not $found) { throw "llama-server not found inside $asset" }
        $srcdir = Split-Path -Parent $found.FullName
        Copy-Item -Path (Join-Path $srcdir '*') -Destination $dest -Recurse -Force
    } finally {
        Remove-Item -Recurse -Force -LiteralPath $tmp -ErrorAction SilentlyContinue
    }
    Write-Host "installed: $dest (llama.cpp)"
}

function Install-Ollama([string]$p) {
    $dest = Join-Path $Root "bin\$p"
    New-Item -ItemType Directory -Force -Path $dest | Out-Null
    $asset = $OllamaAssets[$p]
    if (-not $asset) {
        Write-Host "warn: ollama has no prebuilt for $p - skipped" -ForegroundColor Yellow
        return
    }
    $probe = @('ollama-dist\ollama.exe', 'ollama-dist\ollama', 'ollama-dist\bin\ollama.exe', 'ollama-dist\bin\ollama')
    $have = $false
    foreach ($c in $probe) { if (Test-Path -LiteralPath (Join-Path $dest $c)) { $have = $true; break } }
    if (-not $Force -and $have) {
        Write-Host "ollama: already present for $p"
        return
    }
    $tmp = Join-Path ([System.IO.Path]::GetTempPath()) ("ppai-" + [guid]::NewGuid())
    New-Item -ItemType Directory -Force -Path $tmp | Out-Null
    try {
        $url = "https://github.com/ollama/ollama/releases/download/$ollamaVersion/$asset"
        $dl = Join-Path $tmp $asset
        Write-Host "downloading ollama $ollamaVersion for $p (about 1.7 GB) ..."
        Invoke-WebRequest -UseBasicParsing -Uri $url -OutFile $dl
        $x = Join-Path $tmp 'x'
        Expand-Download -Archive $dl -Dest $x
        $exeName = if ($p.StartsWith('windows-')) { 'ollama.exe' } else { 'ollama' }
        $found = Get-ChildItem -Path $x -Recurse -File -Filter $exeName | Select-Object -First 1
        if (-not $found) { throw "ollama binary not found inside $asset" }
        $dist = Join-Path $dest 'ollama-dist'
        Remove-Item -Recurse -Force -LiteralPath $dist -ErrorAction SilentlyContinue
        New-Item -ItemType Directory -Force -Path $dist | Out-Null
        Copy-Item -Path (Join-Path $x '*') -Destination $dist -Recurse -Force
    } finally {
        Remove-Item -Recurse -Force -LiteralPath $tmp -ErrorAction SilentlyContinue
    }
    Write-Host "installed: $dest (ollama $ollamaVersion)"
}

if ($AllPlatforms) {
    $platforms = @('linux-x64', 'linux-arm64', 'macos-arm64', 'windows-x64', 'windows-arm64')
} else {
    if (-not $Platform) { $Platform = Get-DefaultPlatform }
    $platforms = @($Platform)
}

foreach ($p in $platforms) {
    Install-Aichat $p
    if ($Backend -eq 'ollama' -or $Backend -eq 'both') { Install-Ollama $p }
    if ($Backend -eq 'llama' -or $Backend -eq 'both') { Install-Llama $p }
}

if ($Model) {
    & (Join-Path $ScriptDir 'fetch-model.ps1') $Model
}

Write-Host ''
Write-Host 'Next steps:'
Write-Host '  .\scripts\fetch-model.ps1 -List'
Write-Host '  .\scripts\fetch-model.ps1 qwen4:35b-a3b-q4_K_M'
Write-Host '  .\scripts\start.bat'
