param(
    [Parameter(Mandatory = $true)]
    [ValidateNotNullOrEmpty()]
    [string]$VmServiceUri
)

$ErrorActionPreference = 'Stop'
$parsedUri = $null
if (-not [System.Uri]::TryCreate($VmServiceUri, [System.UriKind]::Absolute, [ref]$parsedUri) -or
    $parsedUri.Scheme -notin @('http', 'https', 'ws', 'wss')) {
    throw 'VmServiceUri must be an absolute HTTP or WebSocket VM Service URI.'
}

$projectRoot = Split-Path -Parent $PSScriptRoot
. (Join-Path $PSScriptRoot 'flutter-env.ps1')
Set-YetanFlutterEnvironment -RootDir $projectRoot

$dart = 'E:\Program Files\flutter-sdk\flutter\bin\dart.bat'
& $dart devtools --launch-browser $VmServiceUri
exit $LASTEXITCODE
