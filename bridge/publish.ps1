# YNA Lab Bridge: build, install to %USERPROFILE%\YnaLab\bridge, start with Windows and open the pairing page.
$ErrorActionPreference = 'Stop'

$dest = Join-Path $env:USERPROFILE 'YnaLab\bridge'
$exe = Join-Path $dest 'YnaLab.Bridge.exe'

Write-Host 'Stopping the bridge if it is running...'
Get-Process YnaLab.Bridge -ErrorAction SilentlyContinue | Stop-Process -Force
Start-Sleep -Seconds 1

Write-Host 'Building...'
dotnet publish (Join-Path $PSScriptRoot 'src\YnaLab.Bridge') -c Release -r win-x64 --self-contained false -o $dest --nologo -v quiet
if ($LASTEXITCODE -ne 0) { throw 'Build failed.' }

Write-Host 'Registering start at Windows sign-in...'
$p = Start-Process $exe -ArgumentList '--install-startup' -Wait -PassThru -WindowStyle Hidden
if ($p.ExitCode -ne 0) { throw "Could not register automatic start (exit code $($p.ExitCode))." }

Write-Host 'Starting the bridge...'
Start-Process $exe
Start-Sleep -Seconds 3
Start-Process 'http://localhost:8765/pairing'
Write-Host "Done. The bridge is in $dest and starts automatically at every sign-in."
