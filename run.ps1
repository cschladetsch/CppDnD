#!/usr/bin/env pwsh
# Build (if needed) and run the simulator. PowerShell 7 on Windows, Linux or macOS (or Windows PowerShell 5.1).
#   ./run.ps1 --module ravenmoor --role player --hero elara     terminal client
#   ./run.ps1 -Server --port 8088                               HTTP server
#   ./run.ps1 --module meridian -i -Mature                      adult content (passes --mature): the model narrates and
#                                                               reads plain English; needs a model server (DND_LLM_URL,
#                                                               default http://127.0.0.1:8080), which web.ps1 -Mature
#                                                               starts for you
#   ./run.ps1 -Rebuild                                          force a clean configure
#
# The terminal client saves each module's game to saves/<module>.json when you quit, and the next run of that
# module carries on from it:
#   ./run.ps1 --module meridian -i -Mature -New                 start over (the save is replaced when you quit)
#   ./run.ps1 --module meridian -i -NoSave                      neither resume nor save
# Passing --save or --load yourself turns this off for that run.
param(
    [switch]$Server,
    [switch]$Rebuild,
    [switch]$Mature,
    [Alias('i')] [switch]$Interactive,   # -i on its own would be ambiguous with PowerShell's -InformationAction
    [switch]$New,                        # ignore this module's save and start a new game
    [switch]$NoSave,                     # don't resume or save
    [Parameter(ValueFromRemainingArguments = $true)] [string[]]$AppArgs
)
$ErrorActionPreference = 'Stop'
. (Join-Path (Join-Path $PSScriptRoot 'scripts') 'common.ps1')
$src   = PathOf $PSScriptRoot 'sim'
$build = PathOf $src 'build'

# The value after an option such as --module, or '' when it isn't there.
function Get-OptionValue([string[]]$argList, [string]$name) {
    for ($k = 0; $k -lt $argList.Count - 1; $k++) { if ($argList[$k] -eq $name) { return $argList[$k + 1] } }
    return ''
}

# True when something accepts connections at the URL's host and port (any server: llama.cpp, Ollama, a proxy).
function Test-Listening([string]$url) {
    try {
        $u = [Uri]$url
        $tcp = New-Object System.Net.Sockets.TcpClient
        try { return $tcp.ConnectAsync($u.Host, $u.Port).Wait(1000) -and $tcp.Connected } finally { $tcp.Dispose() }
    } catch { return $false }
}

if ($Rebuild -and (Test-Path $build)) { Remove-Item -Recurse -Force $build }
$rc = Invoke-Configure $src
if ($rc) { exit $rc }
cmake --build $build
if ($LASTEXITCODE) { exit $LASTEXITCODE }

$AppArgs = @($AppArgs | Where-Object { $_ -ne $null })
$exe = PathOf $build (Exe $(if ($Server) { 'dnd_server' } else { 'dnd_sim' }))
if ($Mature) { $AppArgs = @($AppArgs) + '--mature' }
if ($Interactive) { $AppArgs = @($AppArgs) + '--interactive' }

# Mature mode needs a model; without one the game can't narrate or read plain English. Say so before it starts.
$matureEnv = [bool]$env:DND_MATURE -and $env:DND_MATURE -ne '0'
if (($AppArgs -contains '--mature') -or ($AppArgs -contains '--mature-model') -or $matureEnv) {
    $llmUrl = if ($env:DND_LLM_URL) { $env:DND_LLM_URL } else { 'http://127.0.0.1:8080' }
    if (-not $Server -and -not (Test-Listening $llmUrl)) {
        Write-Host "No model server is answering at $llmUrl." -ForegroundColor Yellow
        Write-Host "  Start one with .\web.ps1 -Mature, or set DND_LLM_URL to a running one." -ForegroundColor Yellow
    }
}

# Save and resume, per module (terminal client only).
$listing = $AppArgs -contains '--list' -or $AppArgs -contains '--help' -or $AppArgs -contains '-h'
$ownSave = $AppArgs -contains '--save' -or $AppArgs -contains '--load'
if (-not $Server -and -not $NoSave -and -not $listing -and -not $ownSave) {
    $module = Get-OptionValue $AppArgs '--module'
    $name = if ($module) { $module } else { 'delve' }
    $saves = PathOf $PSScriptRoot 'saves'
    if (-not (Test-Path $saves)) { New-Item -ItemType Directory $saves | Out-Null }
    $savePath = PathOf $saves "$name.json"
    if ((Test-Path $savePath) -and -not $New) {
        Write-Host "Resuming $savePath  (-New starts over)" -ForegroundColor Cyan
        $AppArgs = @($AppArgs) + @('--load', $savePath)
    } else {
        Write-Host "New game: it is saved to $savePath when you quit" -ForegroundColor Cyan
    }
    $AppArgs = @($AppArgs) + @('--save', $savePath)
}

& $exe @AppArgs
exit $LASTEXITCODE
