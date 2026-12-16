param(
    [string]$Sdk = $env:ANDROID_HOME,
    [string]$JavaHome = $env:JAVA_HOME,
    [string]$Gradle = "",
    [switch]$Offline
)
$ErrorActionPreference = 'Stop'
if (-not $Sdk) { $Sdk = $env:ANDROID_SDK_ROOT }
if (-not $Sdk) { $Sdk = Join-Path $env:LOCALAPPDATA 'Android\Sdk' }
if (-not (Test-Path -LiteralPath (Join-Path $Sdk 'platforms\android-36\android.jar'))) {
    throw "Android SDK platform 36 is required. Pass -Sdk with your SDK path."
}
if (-not (Test-Path -LiteralPath (Join-Path $Sdk 'build-tools\35.0.0\apksigner.bat'))) {
    throw "Install Android SDK Build Tools 35.0.0."
}
if ($JavaHome) { $env:JAVA_HOME = $JavaHome }
$env:ANDROID_HOME = $Sdk
$env:ANDROID_SDK_ROOT = $Sdk
if (-not $Gradle) { $Gradle = Join-Path $PSScriptRoot 'gradlew.bat' }
Push-Location -LiteralPath $PSScriptRoot
try {
    $options = @('--no-daemon', ':app:assembleDebug')
    if ($Offline) { $options += '--offline' }
    & $Gradle @options
    if ($LASTEXITCODE -ne 0) { throw "Gradle build failed ($LASTEXITCODE)" }
    $apk = Join-Path $PSScriptRoot 'app\build\outputs\apk\debug\app-debug.apk'
    & (Join-Path $Sdk 'build-tools\35.0.0\apksigner.bat') verify --verbose $apk
    if ($LASTEXITCODE -ne 0) { throw "APK signature verification failed" }
    $out = Join-Path $PSScriptRoot 'dist'
    [System.IO.Directory]::CreateDirectory($out) | Out-Null
    $target = Join-Path $out 'PetitFishing-debug.apk'
    Copy-Item -LiteralPath $apk -Destination $target -Force
    Get-FileHash -LiteralPath $target -Algorithm SHA256
} finally {
    Pop-Location
}
