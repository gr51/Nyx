# 统一设置 Flutter 测试代理和工具链，按顺序运行分析、测试及可选 APK 检查。
<#
.SYNOPSIS
Runs analysis and tests, stopping at the first failure.
.DESCRIPTION
Run flutter pub get once before using this gate. All commands run from the
repository root. Remaining arguments are passed only to flutter test.
BuildApk adds a debug APK build; ReleaseCheck adds a release APK build instead.
ReleaseCheck verifies compilation only: android/app/build.gradle.kts currently
uses the debug signing configuration for release, so this is not a signing or
store-publishing readiness check. Neither switch changes Gradle or credentials.
.EXAMPLE
powershell -ExecutionPolicy Bypass -File scripts/test.ps1
.EXAMPLE
powershell -ExecutionPolicy Bypass -File scripts/test.ps1 test/app/codebase_hygiene_audit_test.dart
.EXAMPLE
powershell -ExecutionPolicy Bypass -File scripts/test.ps1 -ReleaseCheck
#>
[CmdletBinding(PositionalBinding = $false)]
param(
    [Parameter(Position = 0, ValueFromRemainingArguments = $true)]
    [string[]] $TestArguments = @(),

    [switch] $BuildApk,

    [switch] $ReleaseCheck
)

$ErrorActionPreference = 'Stop'
# PowerShell 7 must also reach the explicit native exit-code check below.
$PSNativeCommandUseErrorActionPreference = $false
$script:FlutterFailureExitCode = 0
$locationPushed = $false
$exitCode = 0

function Invoke-Flutter {
    param(
        [Parameter(Mandatory = $true)]
        [string[]] $Arguments
    )

    & $script:FlutterPath @Arguments
    if ($LASTEXITCODE -ne 0) {
        $script:FlutterFailureExitCode = $LASTEXITCODE
        throw "flutter $($Arguments -join ' ') exited with code $LASTEXITCODE."
    }
}

try {
    $flutterCommand = Get-Command -Name flutter -CommandType Application -ErrorAction SilentlyContinue |
        Select-Object -First 1

    if ($null -eq $flutterCommand) {
        $flutterRoots = @(
            $env:FLUTTER_ROOT
            'E:\Program Files\flutter-sdk\flutter'
            if ($env:LOCALAPPDATA) { Join-Path $env:LOCALAPPDATA 'Programs\flutter' }
            if ($env:USERPROFILE) { Join-Path $env:USERPROFILE 'development\flutter' }
            'C:\src\flutter'
            'C:\flutter'
        ) | Where-Object { -not [string]::IsNullOrWhiteSpace($_) }

        foreach ($flutterRoot in $flutterRoots) {
            $flutterBin = Join-Path $flutterRoot 'bin'
            if (Test-Path -LiteralPath (Join-Path $flutterBin 'flutter.bat') -PathType Leaf) {
                $currentPathEntries = @($env:PATH -split ';' | Where-Object { $_ })
                # Replace an existing, possibly quoted entry instead of duplicating it.
                $currentPathEntries = @($currentPathEntries | Where-Object {
                    $_.Trim().Trim('"').TrimEnd('\', '/') -ine $flutterBin.TrimEnd('\', '/')
                })
                $env:PATH = (@($flutterBin) + $currentPathEntries) -join ';'
                break
            }
        }

        $flutterCommand = Get-Command -Name flutter -CommandType Application -ErrorAction SilentlyContinue |
            Select-Object -First 1
    }

    if ($null -eq $flutterCommand) {
        throw 'Flutter was not found on PATH or in the common Flutter SDK locations.'
    }

    $script:FlutterPath = $flutterCommand.Source
    if ([string]::IsNullOrWhiteSpace($script:FlutterPath)) {
        $script:FlutterPath = $flutterCommand.Definition
    }

    foreach ($proxyVariable in @(
        'HTTP_PROXY', 'HTTPS_PROXY', 'ALL_PROXY',
        'http_proxy', 'https_proxy', 'all_proxy'
    )) {
        Remove-Item -LiteralPath "Env:$proxyVariable" -ErrorAction SilentlyContinue
    }
    $env:NO_PROXY = '127.0.0.1,localhost'
    $env:no_proxy = $env:NO_PROXY

    Push-Location -LiteralPath (Split-Path -Parent $PSScriptRoot)
    $locationPushed = $true
    Invoke-Flutter -Arguments @('analyze', '--no-pub')
    Invoke-Flutter -Arguments (@('test', '--no-pub') + $TestArguments)

    if ($BuildApk -or $ReleaseCheck) {
        $buildType = if ($ReleaseCheck) { '--release' } else { '--debug' }
        Invoke-Flutter -Arguments @('build', 'apk', $buildType, '--no-pub')
    }
}
catch {
    [Console]::Error.WriteLine("Test gate failed: {0}", $_.Exception.Message)
    if ($script:FlutterFailureExitCode -ne 0) {
        $exitCode = $script:FlutterFailureExitCode
    } else {
        $exitCode = 1
    }
}
finally {
    if ($locationPushed) {
        Pop-Location
    }
}

exit $exitCode
