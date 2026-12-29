#Requires -Version 5.1
<#
.SYNOPSIS
  Portable private AI launcher (Windows).
  Redirects every writable location to the USB root, starts a local model
  server (ollama by default, or llama.cpp), and runs aichat.
#>

$ErrorActionPreference = 'Stop'
$ScriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$Root = Split-Path -Parent $ScriptDir
$PassThruArgs = @($args)

function Read-EnvFile([string]$Path) {
    $h = @{}
    if (Test-Path -LiteralPath $Path) {
        foreach ($line in Get-Content -LiteralPath $Path) {
            $t = $line.Trim()
            if ($t -eq '' -or $t.StartsWith('#')) { continue }
            $i = $t.IndexOf('=')
            if ($i -lt 1) { continue }
            $k = $t.Substring(0, $i).Trim()
            $v = $t.Substring($i + 1).Trim()
            if (($v.StartsWith('"') -and $v.EndsWith('"')) -or ($v.StartsWith("'") -and $v.EndsWith("'"))) {
                $v = $v.Substring(1, $v.Length - 2)
            }
            $h[$k] = $v
        }
    }
    return $h
}

function Quote-Arg([string]$a) {
    if ($a -match '[\s"]') { return '"' + ($a -replace '"', '\"') + '"' }
    return $a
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

# ---- user configuration -----------------------------------------------------
$defaults = @{
    'PORTABLE_AI_BACKEND'      = 'ollama'
    'PORTABLE_AI_OLLAMA_MODEL' = 'qwen4:35b-a3b-q4_K_M'
    'PORTABLE_AI_PORT'         = '8765'
    'PORTABLE_AI_CTX'          = '8192'
    'PORTABLE_AI_MODEL_NAME'   = 'local-model'
    'PORTABLE_AI_LLAMA_ARGS'   = ''
    'PORTABLE_AI_API_BASE'     = ''
    'PORTABLE_AI_API_KEY'      = 'local'
    'PORTABLE_AI_DEBUG'        = '0'
    'PORTABLE_AI_EPHEMERAL'    = '0'
}
$cfg = Read-EnvFile (Join-Path $Root 'config\portable.env')
# environment wins over the file
Get-ChildItem Env: | Where-Object { $_.Name -like 'PORTABLE_AI_*' } | ForEach-Object { $cfg[$_.Name] = $_.Value }
foreach ($k in $defaults.Keys) {
    if (-not $cfg.ContainsKey($k)) { $cfg[$k] = $defaults[$k] }
    elseif ([string]::IsNullOrEmpty($cfg[$k]) -and $defaults[$k] -ne '') { $cfg[$k] = $defaults[$k] }
}

$Port = [string]$cfg['PORTABLE_AI_PORT']
$Ctx = [string]$cfg['PORTABLE_AI_CTX']
$ModelName = [string]$cfg['PORTABLE_AI_MODEL_NAME']
$ApiKey = [string]$cfg['PORTABLE_AI_API_KEY']
$OllamaModel = [string]$cfg['PORTABLE_AI_OLLAMA_MODEL']

if ($env:PORTABLE_AI_PLATFORM) {
    $Platform = $env:PORTABLE_AI_PLATFORM
} elseif ($env:PROCESSOR_ARCHITECTURE -eq 'ARM64') {
    $Platform = 'windows-arm64'
} else {
    $Platform = 'windows-x64'
}
$Bin = Join-Path $Root "bin\$Platform"
$aichat = Join-Path $Bin 'aichat.exe'
if (-not (Test-Path -LiteralPath $aichat)) {
    Write-Error "aichat.exe not found at $aichat - run scripts\setup.ps1 first"
    exit 1
}

$Backend = [string]$cfg['PORTABLE_AI_BACKEND']
if ([string]::IsNullOrEmpty($Backend)) {
    if (Find-OllamaExe $Bin) { $Backend = 'ollama' } else { $Backend = 'llama' }
}

# ---- state dirs + hermetic environment --------------------------------------
$State = Join-Path $Root 'state'
foreach ($d in @('aichat', 'tmp', 'home', 'xdg\config', 'xdg\data', 'xdg\cache', 'xdg\state')) {
    New-Item -ItemType Directory -Force -Path (Join-Path $State $d) | Out-Null
}

$env:HOME = Join-Path $State 'home'
$env:USERPROFILE = $env:HOME
$env:APPDATA = Join-Path $State 'home\AppData\Roaming'
$env:LOCALAPPDATA = Join-Path $State 'home\AppData\Local'
$env:TEMP = Join-Path $State 'tmp'
$env:TMP = $env:TEMP
$env:XDG_CONFIG_HOME = Join-Path $State 'xdg\config'
$env:XDG_DATA_HOME = Join-Path $State 'xdg\data'
$env:XDG_CACHE_HOME = Join-Path $State 'xdg\cache'
$env:XDG_STATE_HOME = Join-Path $State 'xdg\state'
$env:AICHAT_CONFIG_DIR = Join-Path $State 'aichat'
$env:AICHAT_ROLES_DIR = Join-Path $Root 'skills'
if (-not $env:AICHAT_SAVE_SESSION) { $env:AICHAT_SAVE_SESSION = 'false' }
$env:AICHAT_SAVE_SHELL_HISTORY = 'false'
$env:AICHAT_LOG_LEVEL = 'off'

# ---- decide: local model or private endpoint --------------------------------
$ApiBase = [string]$cfg['PORTABLE_AI_API_BASE']
$UseLocal = ''
$ModelPath = $env:PORTABLE_AI_MODEL

if ([string]::IsNullOrEmpty($ApiBase)) {
    if ($Backend -eq 'ollama') {
        $ollamaStore = Join-Path $Root 'models\ollama'
        $ollamaKv = Join-Path $State 'ollama\kv'
        New-Item -ItemType Directory -Force -Path $ollamaStore, $ollamaKv | Out-Null
        $env:OLLAMA_HOST = "127.0.0.1:$Port"
        $env:OLLAMA_MODELS = $ollamaStore
        $env:OLLAMA_NO_CLOUD = '1'
        $env:OLLAMA_NOHISTORY = '1'
        $env:OLLAMA_REMOTES = 'none'
        $env:OLLAMA_CONTEXT_LENGTH = $Ctx
        $env:OLLAMA_KV_CACHE_DIR = $ollamaKv
        if ([string]$cfg['PORTABLE_AI_DEBUG'] -eq '1') { $env:OLLAMA_DEBUG = '1' }
        $ModelName = $OllamaModel
        $UseLocal = 'ollama'
        $ApiBase = "http://127.0.0.1:$Port/v1"
    } else {
        if (-not $ModelPath) {
            $m = Get-ChildItem -LiteralPath (Join-Path $Root 'models') -Filter '*.gguf' -ErrorAction SilentlyContinue | Select-Object -First 1
            if ($m) { $ModelPath = $m.FullName }
        }
        if (-not $ModelPath) {
            Write-Error 'no model in models\*.gguf and PORTABLE_AI_API_BASE is empty - run scripts\fetch-model.ps1'
            exit 1
        }
        $UseLocal = 'llama'
        $ApiBase = "http://127.0.0.1:$Port/v1"
    }
}

# ---- render aichat config ---------------------------------------------------
$tpl = [System.IO.File]::ReadAllText((Join-Path $Root 'config\aichat.yaml'))
$rendered = $tpl.Replace('@API_BASE@', $ApiBase).Replace('@API_KEY@', $ApiKey).Replace('@MODEL_NAME@', $ModelName).Replace('@CTX@', $Ctx)
$cfgOut = Join-Path $State 'aichat\config.yaml'
[System.IO.File]::WriteAllText($cfgOut, $rendered, (New-Object System.Text.UTF8Encoding($false)))

# ---- start the local model server (optional) --------------------------------
$proc = $null
if ($UseLocal -ne '') {
    $errLog = Join-Path $State 'tmp\server.err.log'
    $outLog = Join-Path $State 'tmp\server.out.log'

    if ($UseLocal -eq 'ollama') {
        $ollama = Find-OllamaExe $Bin
        if (-not $ollama) {
            Write-Error "ollama not found in $Bin - run scripts\setup.ps1 first"
            exit 1
        }
        Write-Host "starting ollama on 127.0.0.1:$Port (model: $OllamaModel) ..."
        $proc = Start-Process -FilePath $ollama -ArgumentList 'serve' -WindowStyle Hidden -PassThru `
                              -RedirectStandardError $errLog -RedirectStandardOutput $outLog

        $ready = $false
        $tags = ''
        for ($i = 0; $i -lt 240; $i++) {
            if ($proc.HasExited) { Write-Error 'ollama exited before becoming ready'; exit 1 }
            try {
                $r = Invoke-WebRequest -UseBasicParsing -Uri "http://127.0.0.1:$Port/api/tags" -TimeoutSec 2
                if ($r.StatusCode -eq 200) { $tags = $r.Content; $ready = $true; break }
            } catch { }
            Start-Sleep -Milliseconds 500
        }
        if (-not $ready) {
            if (-not $proc.HasExited) { Stop-Process -Id $proc.Id -Force -ErrorAction SilentlyContinue }
            Write-Error 'ollama did not become ready within 120 s'
            exit 1
        }
        if ($tags -notlike "*`"$OllamaModel`"*") {
            if (-not $proc.HasExited) { Stop-Process -Id $proc.Id -Force -ErrorAction SilentlyContinue }
            Write-Error "ollama model '$OllamaModel' is not in the store - run scripts\fetch-model.ps1 $OllamaModel"
            exit 1
        }
    } else {
        $llama = Join-Path $Bin 'llama-server.exe'
        if (-not (Test-Path -LiteralPath $llama)) {
            Write-Error "llama-server.exe not found at $llama - run scripts\setup.ps1 -Backend llama"
            exit 1
        }
        $argList = @('-m', $ModelPath, '--alias', $ModelName, '--host', '127.0.0.1',
                     '--port', $Port, '--ctx-size', $Ctx, '--no-webui')
        $extra = [string]$cfg['PORTABLE_AI_LLAMA_ARGS']
        if ($extra) { $argList += ($extra -split '\s+' | Where-Object { $_ -ne '' }) }
        $argString = ($argList | ForEach-Object { Quote-Arg $_ }) -join ' '

        Write-Host "starting llama-server on 127.0.0.1:$Port (model: $(Split-Path -Leaf $ModelPath)) ..."
        $proc = Start-Process -FilePath $llama -ArgumentList $argString -WindowStyle Hidden -PassThru `
                              -RedirectStandardError $errLog -RedirectStandardOutput $outLog

        $ready = $false
        for ($i = 0; $i -lt 240; $i++) {
            if ($proc.HasExited) { Write-Error 'llama-server exited before becoming ready'; exit 1 }
            try {
                $r = Invoke-WebRequest -UseBasicParsing -Uri "http://127.0.0.1:$Port/health" -TimeoutSec 2
                if ($r.StatusCode -eq 200) { $ready = $true; break }
            } catch { }
            Start-Sleep -Milliseconds 500
        }
        if (-not $ready) {
            if (-not $proc.HasExited) { Stop-Process -Id $proc.Id -Force -ErrorAction SilentlyContinue }
            Write-Error 'llama-server did not become ready within 120 s'
            exit 1
        }
    }
}

if ($UseLocal -eq 'ollama') {
    Write-Host ''
    Write-Host "  portable-ai  |  ollama  |  127.0.0.1:$Port  |  model $OllamaModel"
} elseif ($UseLocal -eq 'llama') {
    Write-Host ''
    Write-Host "  portable-ai  |  llama.cpp  |  127.0.0.1:$Port  |  ctx $Ctx"
} else {
    Write-Host ''
    Write-Host "  portable-ai  |  private endpoint  |  $ApiBase"
}
Write-Host "  state: $State  (no sessions, no logs)"
Write-Host ''

# ---- run aichat -------------------------------------------------------------
$rc = 0
try {
    if ($PassThruArgs.Count -gt 0) { & $aichat @PassThruArgs } else { & $aichat }
    $rc = $LASTEXITCODE
} finally {
    if ($proc -and -not $proc.HasExited) {
        Stop-Process -Id $proc.Id -Force -ErrorAction SilentlyContinue
    }
    Get-ChildItem -LiteralPath (Join-Path $State 'tmp') -ErrorAction SilentlyContinue |
        Remove-Item -Recurse -Force -ErrorAction SilentlyContinue
    if ([string]$cfg['PORTABLE_AI_EPHEMERAL'] -eq '1') {
        foreach ($d in @('aichat', 'xdg', 'home')) {
            Remove-Item -Recurse -Force -LiteralPath (Join-Path $State $d) -ErrorAction SilentlyContinue
        }
    }
}
exit $rc
