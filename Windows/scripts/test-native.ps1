# Builds and runs Windows/Tests/native: the Win32 helpers that need no CEF and no XAML, against the CraPluginHost.exe
# that build.ps1 has put together. build.ps1 runs it last.
param([string]$HostExe = (Join-Path $PSScriptRoot '..\build\Cra\CraPluginHost.exe'))
$ErrorActionPreference = 'Stop'
$hostPath = (Resolve-Path $HostExe).Path
$source = Join-Path $PSScriptRoot '..\Tests\native'
$build = Join-Path $PSScriptRoot '..\build\native-tests'
cmake -S $source -B $build -G 'Visual Studio 17 2022' -A x64 | Out-Host
if ($LASTEXITCODE) { throw 'cmake could not configure the native tests' }
cmake --build $build --config Release | Out-Host
if ($LASTEXITCODE) { throw 'the native tests did not build' }
$tests = Join-Path $build 'Release\CraNativeTests.exe'

$said = & $tests fill
if ($LASTEXITCODE) { throw "window fill: $said" }
$said = & $tests canvas
if ($LASTEXITCODE) { throw "page canvas: $said" }
$said = & $tests edge
if ($LASTEXITCODE) { throw "window edge: $said" }
$said = & $tests menu
if ($LASTEXITCODE) { throw "native menu: $said" }
$said = & $tests call $hostPath
if ($LASTEXITCODE) { throw "plugin host call: $said" }

# Cra can end the moment it has started the host: the host must go with it. (One stayed for 53 minutes on a PC.)
$id = & $tests die $hostPath
if ("$id" -notmatch '^\d+$') { throw "plugin host left alone: $id" }
$left = $null
foreach ($try in 1..50) {
    $left = Get-Process -Id ([int]"$id") -ErrorAction SilentlyContinue | Where-Object ProcessName -EQ 'CraPluginHost'
    if (-not $left) { break }
    Start-Sleep -Milliseconds 100
}
if ($left) {
    Stop-Process -InputObject $left -Force
    throw 'CraPluginHost.exe outlived the process that started it'
}
Write-Host 'Native checks passed: window fill, page canvas, window edge, native menu, plugin host call, plugin host ends with Cra'
