# 检查指定 Android 设备后配置开发环境并启动 Flutter 调试，不重置或清理设备。
param(
    [ValidateNotNullOrEmpty()]
    [string]$DeviceId = 'emulator-5590',

    [ValidateRange(0, 65535)]
    [int]$Port = 8181
)

$ErrorActionPreference = 'Stop'
$projectRoot = Split-Path -Parent $PSScriptRoot
. (Join-Path $PSScriptRoot 'flutter-env.ps1')
Set-NyxFlutterEnvironment -RootDir $projectRoot

$adb = 'E:\Program Files\Android\Sdk\platform-tools\adb.exe'
$devices = & $adb devices
if ($LASTEXITCODE -ne 0 -or
    -not ($devices | Where-Object { $_ -match ('^' + [regex]::Escape($DeviceId) + '\s+device\s*$') })) {
    throw "Android device '$DeviceId' is not connected and ready. Open the dedicated emulator first; this script never resets or clears devices."
}

$flutter = 'E:\Program Files\flutter-sdk\flutter\bin\flutter.bat'
$arguments = @('run', '-d', $DeviceId, '--debug', "--host-vmservice-port=$Port")
Push-Location $projectRoot
try {
    & $flutter @arguments
    $code = $LASTEXITCODE
} finally {
    Pop-Location
}
exit $code
