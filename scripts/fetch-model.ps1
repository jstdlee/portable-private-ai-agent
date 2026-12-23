#Requires -Version 5.1
<#
.SYNOPSIS
  Downloads a model: ollama tag (models\ollama) or GGUF preset/URL (models\).

.EXAMPLE
  .\scripts\fetch-model.ps1 -List
  .\scripts\fetch-model.ps1 qwen4:35b-a3b-q4_K_M
  .\scripts\fetch-model.ps1 qwen3.5-4b
#>
param(
    [Parameter(Position = 0)][string]$Name = '',
    [switch]$List
)

$ErrorActionPreference = 'Stop'
$ScriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$Root = Split-Path -Parent $ScriptDir
$PresetsFile = Join-Path $Root 'config\models.txt'
$OllamaPresetsFile = Join-Path $Root 'config\ollama-models.txt'
$Dest = Join-Path $Root 'models'
New-Item -ItemType Directory -Force -Path $Dest | Out-Null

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

function Find-OllamaExe([string]$Bin) {
    $cands = @('ollama-dist\ollama.exe', 'ollama-dist\bin\ollama.exe', 'ollama.exe',
               'ollama-dist\ollama', 'ollama-dist\bin\ollama')
    foreach ($c in $cands) {
        $p = Join-Path $Bin $c
        if (Test-Path -LiteralPath $p) { return $p }
    }
    return $null
}

function Get-GgufPresets {
    $rows = @()
    foreach ($line in Get-Content -LiteralPath $PresetsFile) {
        $t = $line.Trim()
        if ($t -eq '' -or $t.StartsWith('#')) { continue }
        $parts = $t.Split('|')
        if ($parts.Length -lt 4) { continue }
        $rows += [pscustomobject]@{ Name = $parts[0]; Url = $parts[1]; Size = $parts[2]; Note = $parts[3] }
    }
    return $rows
}

function Get-OllamaPresets {
    $rows = @()
    foreach ($line in Get-Content -LiteralPath $OllamaPresetsFile) {
        $t = $line.Trim()
        if ($t -eq '' -or $t.StartsWith('#')) { continue }
        $parts = $t.Split('|')
        if ($parts.Length -lt 3) { continue }
        $rows += [pscustomobject]@{ Name = $parts[0]; Size = $parts[1]; Note = $parts[2] }
    }
    return $rows
}

$ggufPresets = Get-GgufPresets
$ollamaPresets = Get-OllamaPresets

if ($List -or $Name -eq '' -or $Name -eq '--list' -or $Name -eq '-l') {
    Write-Host 'GGUF presets (backend=llama):'
    foreach ($p in $ggufPresets) { '  {0,-16} {1,-8} {2}' -f $p.Name, $p.Size, $p.Note }
    Write-Host ''
    Write-Host 'Ollama tags (backend=ollama):'
    foreach ($p in $ollamaPresets) { '  {0,-22} {1,-8} {2}' -f $p.Name, $p.Size, $p.Note }
    exit 0
}
if ($Name -eq '-h' -or $Name -eq '--help') {
    Write-Host 'Usage: .\scripts\fetch-model.ps1 [-List] <ollama-tag | gguf-preset | url>'
    exit 0
}

function Invoke-OllamaPull([string]$Tag) {
    $platform = if ($env:PROCESSOR_ARCHITECTURE -eq 'ARM64') { 'windows-arm64' } else { 'windows-x64' }
    $ollamaExe = Find-OllamaExe (Join-Path $Root "bin\$platform")
    if (-not $ollamaExe) { throw 'ollama not found - run scripts\setup.ps1 first' }

    $port = (Read-EnvFile (Join-Path $Root 'config\portable.env'))['PORTABLE_AI_PORT']
    if (-not $port) { $port = '8765' }
    $state = Join-Path $Root 'state'
    New-Item -ItemType Directory -Force -Path (Join-Path $Root 'models\ollama'), (Join-Path $state 'home'), (Join-Path $state 'tmp') | Out-Null

    $env:HOME = Join-Path $state 'home'
    $env:OLLAMA_MODELS = Join-Path $Root 'models\ollama'
    $env:OLLAMA_HOST = "127.0.0.1:$port"
    $env:OLLAMA_NO_CLOUD = '1'
    $env:OLLAMA_NOHISTORY = '1'
    $env:OLLAMA_REMOTES = 'none'

    $proc = $null
    try {
        $up = $false
        try {
            $r = Invoke-WebRequest -UseBasicParsing -Uri "http://127.0.0.1:$port/api/tags" -TimeoutSec 2
            if ($r.StatusCode -eq 200) { $up = $true }
        } catch { }

        if (-not $up) {
            Write-Host "starting temporary ollama server on 127.0.0.1:$port ..."
            $errLog = Join-Path $state 'tmp\ollama-pull.err.log'
            $outLog = Join-Path $state 'tmp\ollama-pull.out.log'
            $proc = Start-Process -FilePath $ollamaExe -ArgumentList 'serve' -WindowStyle Hidden -PassThru `
                                  -RedirectStandardError $errLog -RedirectStandardOutput $outLog
            for ($i = 0; $i -lt 120; $i++) {
                if ($proc.HasExited) { throw 'ollama server exited before becoming ready' }
                try {
                    $r = Invoke-WebRequest -UseBasicParsing -Uri "http://127.0.0.1:$port/api/tags" -TimeoutSec 2
                    if ($r.StatusCode -eq 200) { $up = $true; break }
                } catch { }
                Start-Sleep -Milliseconds 500
            }
            if (-not $up) { throw 'ollama server did not become ready' }
        }

        Write-Host "pulling ollama model: $Tag"
        & $ollamaExe pull $Tag
        if ($LASTEXITCODE -ne 0) { throw "ollama pull failed: $Tag" }
        Write-Host "ollama model ready: $Tag"
    } finally {
        if ($proc -and -not $proc.HasExited) { Stop-Process -Id $proc.Id -Force -ErrorAction SilentlyContinue }
    }
}

$knownOllama = $false
foreach ($p in $ollamaPresets) { if ($p.Name -eq $Name) { $knownOllama = $true } }
if ($Name -match ':' -or $knownOllama) {
    Invoke-OllamaPull $Name
    exit 0
}

$url = $null
if ($Name -match '^https?://') {
    $url = $Name
} else {
    $hit = $ggufPresets | Where-Object { $_.Name -eq $Name } | Select-Object -First 1
    if (-not $hit) { throw "unknown preset '$Name' (try -List)" }
    $url = $hit.Url
}

$file = ($url -split '\?')[0].Split('/')[-1]
$out = Join-Path $Dest $file
if ((Test-Path -LiteralPath $out) -and ((Get-Item -LiteralPath $out).Length -gt 0)) {
    Write-Host "already have $out"
    exit 0
}

$ProgressPreference = 'SilentlyContinue'
Write-Host "downloading $file"
Invoke-WebRequest -UseBasicParsing -Uri $url -OutFile "$out.part"
Move-Item -LiteralPath "$out.part" -Destination $out -Force
Write-Host "saved $out ($([math]::Round((Get-Item -LiteralPath $out).Length / 1MB)) MB)"
