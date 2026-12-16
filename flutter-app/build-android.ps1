param(
    [string]$FlutterRoot = $env:FLUTTER_ROOT,
    [string]$Sdk = $env:ANDROID_HOME,
    [string]$JavaHome = $env:JAVA_HOME,
    [string]$Gradle = "",
    [switch]$Offline,
    [switch]$TestPackage,
    [string]$Site=""
)
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
if (-not $Sdk) { $Sdk = $env:ANDROID_SDK_ROOT }
if (-not $Sdk) { $Sdk = Join-Path $env:LOCALAPPDATA 'Android\Sdk' }
if (-not $FlutterRoot) { $FlutterRoot = Split-Path -Parent (Split-Path -Parent (Get-Command flutter.bat).Source) }
if (-not $JavaHome) { $JavaHome = Split-Path -Parent (Split-Path -Parent (Get-Command java.exe).Source) }
$env:JAVA_HOME=$JavaHome
$env:FLUTTER_ROOT=$FlutterRoot
$env:ANDROID_HOME=$Sdk
$env:ANDROID_SDK_ROOT=$Sdk
$flutter=Join-Path $FlutterRoot 'bin\flutter.bat'
if(-not $Gradle){$Gradle=Join-Path $PSScriptRoot 'android\gradlew.bat'}
$signer=Join-Path $Sdk 'build-tools\36.0.0\apksigner.bat'
if(-not (Test-Path -LiteralPath $signer)){throw 'Install Android build tools 36.0.0'}
function Format-LocalProperty([string]$value) {
    return $value.Replace('\','\\').Replace(':','\:')
}
Push-Location -LiteralPath $PSScriptRoot
try {
    $options=@('--no-version-check','pub','get')
    if ($Offline) { $options+='--offline' }
    & $flutter @options
    if ($LASTEXITCODE -ne 0) { throw 'Flutter dependencies not ready' }
    $file=Join-Path $PSScriptRoot 'android\local.properties'
    $paths=@(('sdk.dir='+(Format-LocalProperty $Sdk)), ('flutter.sdk='+(Format-LocalProperty $FlutterRoot)))
    [IO.File]::WriteAllLines($file,$paths,[Text.UTF8Encoding]::new($false))
    $options=@('-p','android','--no-daemon','-Ptarget=lib/main.dart','-Ptarget-platform=android-arm,android-arm64,android-x64',':app:assembleRelease',':app:lintRelease')
    if ($Site) {
        if ($Site -notmatch '^https://[a-zA-Z0-9.-]+(:[0-9]+)?$') {throw 'Specify an HTTPS origin without a path'}
        $encoded=[Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes("VMP_SITE=$Site"))
        $options+="-Pdart-defines=$encoded"
    }
    if ($Offline) { $options+='--offline' }
    if ($TestPackage) { $options+=':app:assembleReleaseAndroidTest' }
    & $Gradle @options
    if ($LASTEXITCODE -ne 0) { throw 'Gradle build or lint failed' }
    $apk=Join-Path $PSScriptRoot 'build\app\outputs\apk\release\app-release.apk'
    & $signer verify --verbose $apk
    if ($LASTEXITCODE -ne 0) { throw 'APK signature verification failed' }
    $dist=Join-Path $root 'mobile-app\dist'
    [IO.Directory]::CreateDirectory($dist) | Out-Null
    $aapt=Join-Path $Sdk 'build-tools\36.0.0\aapt2.exe'
    $metadata=& $aapt dump badging $apk
    if ($LASTEXITCODE -ne 0 -or -not ($metadata -like "package: name='org.v1ewmaapetit.community' *")) { throw 'Unexpected Android package ID' }
    $dest=Join-Path $dist 'V1ewMaaPetit.apk'
    Copy-Item -LiteralPath $apk -Destination $dest -Force
    Get-FileHash -LiteralPath $dest -Algorithm SHA256
} finally {
    Pop-Location
}
