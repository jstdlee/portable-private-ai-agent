#Requires -Version 5.1
<#
.SYNOPSIS
  Downloads a GGUF model into models\ (preset name from config\models.txt, or a URL).

.EXAMPLE
  .\scripts\fetch-model.ps1 -List
  .\scripts\fetch-model.ps1 qwen3.5-4b
  .\scripts\fetch-model.ps1 https://example.com/model.gguf
#>
param(
    [Parameter(Position = 0)][string]$Name = '',
    [switch]$List
)

$ErrorActionPreference = 'Stop'
$ScriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$Root = Split-Path -Parent $ScriptDir
$PresetsFile = Join-Path $Root 'config\models.txt'
$Dest = Join-Path $Root 'models'
New-Item -ItemType Directory -Force -Path $Dest | Out-Null

function Get-Presets {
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

$presets = Get-Presets

if ($List -or $Name -eq '' -or $Name -eq '--list' -or $Name -eq '-l') {
    foreach ($p in $presets) { '{0,-14} {1,-8} {2}' -f $p.Name, $p.Size, $p.Note }
    exit 0
}
if ($Name -eq '-h' -or $Name -eq '--help') {
    Write-Host 'Usage: .\scripts\fetch-model.ps1 [-List] <preset|url>'
    exit 0
}

$url = $null
if ($Name -match '^https?://') {
    $url = $Name
} else {
    $hit = $presets | Where-Object { $_.Name -eq $Name } | Select-Object -First 1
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
