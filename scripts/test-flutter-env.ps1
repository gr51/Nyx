# 离线验证 Flutter 环境脚本的 NO_PROXY 合并和工具链校验失败原子性。
$ErrorActionPreference = 'Stop'
$script:MissingPath = $null

function Get-Item {
    param([string]$LiteralPath)
    return [pscustomobject]@{ FullName = 'C:\nyx-test'; PSIsContainer = $true }
}

function Test-Path {
    param(
        [string]$LiteralPath,
        [string]$PathType
    )
    return $LiteralPath -ne $script:MissingPath
}

function Get-Content {
    param(
        [string]$LiteralPath,
        [switch]$Raw
    )
    if ($LiteralPath -like '*flutter.version.json') {
        return '{"channel":"stable","flutterVersion":"3.50.1","dartSdkVersion":"3.14.0"}'
    }
    if ($LiteralPath -like '*dart-sdk\version') {
        return '3.14.0'
    }
    if ($LiteralPath -like '*\release') {
        return 'JAVA_VERSION="21.0.1"'
    }
    throw "Unexpected mocked file read: $LiteralPath"
}

. (Join-Path $PSScriptRoot 'flutter-env.ps1')

function Assert-Equal {
    param(
        [string]$Name,
        [AllowNull()][string]$Expected,
        [AllowNull()][string]$Actual
    )
    if ($Expected -cne $Actual) {
        throw "$Name failed. Expected '$Expected'; got '$Actual'."
    }
}

function Assert-LoopbackEntries {
    param([string]$Name)
    $actualEntries = @($env:NO_PROXY -split ',')
    foreach ($address in @('localhost', '127.0.0.1', '::1')) {
        if ($actualEntries -notcontains $address) {
            throw "$Name failed. Missing loopback entry '$address' in '$env:NO_PROXY'."
        }
    }
}

$originalEnvironment = @{
    NO_PROXY = $env:NO_PROXY
    HTTP_PROXY = $env:HTTP_PROXY
    HTTPS_PROXY = $env:HTTPS_PROXY
    JAVA_HOME = $env:JAVA_HOME
    ANDROID_HOME = $env:ANDROID_HOME
    ANDROID_SDK_ROOT = $env:ANDROID_SDK_ROOT
    PATH = $env:PATH
}

try {
    $env:NO_PROXY = ''
    Set-NyxFlutterEnvironment -RootDir 'C:\nyx-test'
    Assert-Equal -Name 'empty NO_PROXY' -Expected 'localhost,127.0.0.1,::1' -Actual $env:NO_PROXY

    $env:NO_PROXY = 'api.example.test,localhost'
    Set-NyxFlutterEnvironment -RootDir 'C:\nyx-test'
    Assert-Equal -Name 'custom domain preservation' -Expected 'api.example.test,localhost,127.0.0.1,::1' -Actual $env:NO_PROXY

    $env:NO_PROXY = 'localhost,127.0.0.1,::1,service.example.test'
    Set-NyxFlutterEnvironment -RootDir 'C:\nyx-test'
    Assert-Equal -Name 'existing loopback preservation' -Expected 'localhost,127.0.0.1,::1,service.example.test' -Actual $env:NO_PROXY

    $env:NO_PROXY = 'LOCALHOST,Api.Example.test,api.example.test'
    $env:HTTP_PROXY = 'http://proxy.example.test:8080'
    $env:HTTPS_PROXY = 'http://secure-proxy.example.test:8080'
    Set-NyxFlutterEnvironment -RootDir 'C:\nyx-test'
    Assert-Equal -Name 'case-insensitive deduplication' -Expected 'LOCALHOST,Api.Example.test,127.0.0.1,::1' -Actual $env:NO_PROXY
    Assert-Equal -Name 'HTTP_PROXY preservation' -Expected 'http://proxy.example.test:8080' -Actual $env:HTTP_PROXY
    Assert-Equal -Name 'HTTPS_PROXY preservation' -Expected 'http://secure-proxy.example.test:8080' -Actual $env:HTTPS_PROXY
    $firstCallValue = $env:NO_PROXY
    Set-NyxFlutterEnvironment -RootDir 'C:\nyx-test'
    Assert-Equal -Name 'repeat invocation' -Expected $firstCallValue -Actual $env:NO_PROXY
    Assert-LoopbackEntries -Name 'repeat invocation'

    $env:NO_PROXY = 'proxy.example.test'
    $env:JAVA_HOME = 'before-java'
    $env:ANDROID_HOME = 'before-android'
    $env:ANDROID_SDK_ROOT = 'before-android-root'
    $env:PATH = 'before-path'
    $script:MissingPath = 'E:\Program Files\Android\Sdk\platform-tools\adb.exe'
    $threw = $false
    try {
        Set-NyxFlutterEnvironment -RootDir 'C:\nyx-test'
    } catch {
        $threw = $true
    }
    if (-not $threw) {
        throw 'Validation failure case did not throw.'
    }
    Assert-Equal -Name 'failure NO_PROXY atomicity' -Expected 'proxy.example.test' -Actual $env:NO_PROXY
    Assert-Equal -Name 'failure HTTP_PROXY preservation' -Expected 'http://proxy.example.test:8080' -Actual $env:HTTP_PROXY
    Assert-Equal -Name 'failure HTTPS_PROXY preservation' -Expected 'http://secure-proxy.example.test:8080' -Actual $env:HTTPS_PROXY
    Assert-Equal -Name 'failure JAVA_HOME atomicity' -Expected 'before-java' -Actual $env:JAVA_HOME
    Assert-Equal -Name 'failure ANDROID_HOME atomicity' -Expected 'before-android' -Actual $env:ANDROID_HOME
    Assert-Equal -Name 'failure ANDROID_SDK_ROOT atomicity' -Expected 'before-android-root' -Actual $env:ANDROID_SDK_ROOT
    Assert-Equal -Name 'failure PATH atomicity' -Expected 'before-path' -Actual $env:PATH
} finally {
    $env:NO_PROXY = $originalEnvironment.NO_PROXY
    $env:HTTP_PROXY = $originalEnvironment.HTTP_PROXY
    $env:HTTPS_PROXY = $originalEnvironment.HTTPS_PROXY
    $env:JAVA_HOME = $originalEnvironment.JAVA_HOME
    $env:ANDROID_HOME = $originalEnvironment.ANDROID_HOME
    $env:ANDROID_SDK_ROOT = $originalEnvironment.ANDROID_SDK_ROOT
    $env:PATH = $originalEnvironment.PATH
}
