param(
    [ValidateNotNullOrEmpty()]
    [string]$DeviceId = 'emulator-5590',

    [ValidateRange(0, 65535)]
    [int]$Port = 8181
)

$ErrorActionPreference = 'Stop'
$projectRoot = Split-Path -Parent $PSScriptRoot
. (Join-Path $PSScriptRoot 'flutter-env.ps1')
Set-YetanFlutterEnvironment -RootDir $projectRoot

$flutter = 'E:\Program Files\flutter-sdk\flutter\bin\flutter.bat'
$arguments = @('run', '-d', $DeviceId, '--debug', "--host-vmservice-port=$Port")
& $flutter @arguments
exit $LASTEXITCODE
