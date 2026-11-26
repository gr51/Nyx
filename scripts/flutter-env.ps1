# 提供经工具链版本校验后配置当前进程 Flutter、Android 与 Java 开发环境的函数。
# Dot-source this file, then call Set-NyxFlutterEnvironment in the same shell.
# Loading the file does not change the environment or start any tools.
function Set-NyxFlutterEnvironment {
    [CmdletBinding()]
    param(
        [Parameter(Position = 0)]
        [ValidateNotNullOrEmpty()]
        [string]$RootDir = (Split-Path -Parent $PSScriptRoot)
    )

    $ErrorActionPreference = 'Stop'
    $projectRoot = Get-Item -LiteralPath $RootDir
    if (-not $projectRoot.PSIsContainer -or
        -not (Test-Path -LiteralPath (Join-Path $projectRoot.FullName 'pubspec.yaml') -PathType Leaf)) {
        throw "Flutter project root must contain pubspec.yaml: $RootDir"
    }

    $flutterRoot = 'E:\Program Files\flutter-sdk\flutter'
    $androidRoot = 'E:\Program Files\Android\Sdk'
    $javaRoot = 'E:\Program Files\Java\jdk-21'
    $gitBin = 'E:\Program Files\Git\cmd'
    $flutterVersionFile = Join-Path $flutterRoot 'bin\cache\flutter.version.json'
    $dartVersionFile = Join-Path $flutterRoot 'bin\cache\dart-sdk\version'
    $javaReleaseFile = Join-Path $javaRoot 'release'

    # Validate every prerequisite before changing any process environment value.
    $requiredFiles = @(
        (Join-Path $flutterRoot 'bin\flutter.bat')
        (Join-Path $flutterRoot 'bin\dart.bat')
        (Join-Path $flutterRoot 'bin\cache\dart-sdk\bin\dart.exe')
        $flutterVersionFile
        $dartVersionFile
        (Join-Path $javaRoot 'bin\java.exe')
        (Join-Path $javaRoot 'bin\javac.exe')
        $javaReleaseFile
        (Join-Path $gitBin 'git.exe')
        (Join-Path $androidRoot 'platform-tools\adb.exe')
        (Join-Path $androidRoot 'emulator\emulator.exe')
        (Join-Path $androidRoot 'cmdline-tools\latest\bin\sdkmanager.bat')
    )
    foreach ($file in $requiredFiles) {
        if (-not (Test-Path -LiteralPath $file -PathType Leaf)) {
            throw "Required local toolchain file is missing: $file"
        }
    }

    $flutterVersion = Get-Content -LiteralPath $flutterVersionFile -Raw | ConvertFrom-Json
    $dartVersion = (Get-Content -LiteralPath $dartVersionFile -Raw).Trim()
    $javaRelease = Get-Content -LiteralPath $javaReleaseFile
    if ($flutterVersion.channel -ne 'stable' -or $flutterVersion.flutterVersion -ne '3.50.1') {
        throw "Expected Flutter 3.50.1 stable; found $($flutterVersion.flutterVersion) ($($flutterVersion.channel))."
    }
    if ($flutterVersion.dartSdkVersion -ne '3.14.0' -or $dartVersion -ne '3.14.0') {
        throw "Expected Dart 3.14.0; found SDK metadata $($flutterVersion.dartSdkVersion), Dart SDK $dartVersion."
    }
    if (-not ($javaRelease -match '^JAVA_VERSION="21(?:\.|\+)')) {
        throw 'Expected the local Java installation to be JDK 21.'
    }

    $noProxyEntries = @()
    if (-not [string]::IsNullOrWhiteSpace($env:NO_PROXY)) {
        foreach ($entry in $env:NO_PROXY.Split(',')) {
            $normalizedEntry = $entry.Trim()
            if ($normalizedEntry -and $noProxyEntries -notcontains $normalizedEntry) {
                $noProxyEntries += $normalizedEntry
            }
        }
    }
    foreach ($loopback in @('localhost', '127.0.0.1', '::1')) {
        if ($noProxyEntries -notcontains $loopback) {
            $noProxyEntries += $loopback
        }
    }

    $env:JAVA_HOME = $javaRoot
    $env:ANDROID_HOME = $androidRoot
    $env:ANDROID_SDK_ROOT = $androidRoot
    $env:PATH = (@(
        (Join-Path $flutterRoot 'bin')
        (Join-Path $javaRoot 'bin')
        $gitBin
        (Join-Path $androidRoot 'platform-tools')
        (Join-Path $androidRoot 'emulator')
        (Join-Path $androidRoot 'cmdline-tools\latest\bin')
        (Join-Path $androidRoot 'build-tools\37.0.0')
        $env:PATH.TrimEnd(';')
    ) | Where-Object { $_ }) -join ';'
    $env:NO_PROXY = $noProxyEntries -join ','

    Write-Verbose "Flutter 3.50.1 / Dart 3.14.0 environment set for $($projectRoot.FullName)."
}
