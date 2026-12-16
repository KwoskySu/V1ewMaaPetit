param([string]$Flutter="flutter",[string]$MakeNSIS="",[string]$Redist="",[switch]$Offline,[switch]$SkipBuild,[string]$Site="")
$ErrorActionPreference='Stop'
$root=Split-Path -Parent $PSScriptRoot
if (-not $MakeNSIS) {
    $binary=Get-Command makensis.exe -ErrorAction SilentlyContinue
    if ($binary) { $MakeNSIS=$binary.Source }
    else { $MakeNSIS=Join-Path ${env:ProgramFiles(x86)} 'NSIS\makensis.exe' }
}
if(-not (Test-Path -LiteralPath $MakeNSIS)){throw 'Supply -MakeNSIS with the path to NSIS 3 makensis.exe'}
if (-not $Redist) {
    $where=Join-Path ${env:ProgramFiles(x86)} 'Microsoft Visual Studio\Installer\vswhere.exe'
    $vs=& $where -latest -products '*' -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath
    $Redist=Get-ChildItem -Path (Join-Path $vs 'VC\Redist\MSVC\14.*\x64\Microsoft.VC*.CRT') -Directory | Sort-Object FullName -Descending | Select-Object -First 1 -ExpandProperty FullName
}
if (-not $Redist -or -not (Test-Path -LiteralPath (Join-Path $Redist 'vcruntime140.dll'))) { throw 'MSVC x64 redistributable not found' }
Push-Location -LiteralPath $PSScriptRoot
try {
    if (-not $SkipBuild) {
        $options=@('pub','get')
        if ($Offline) { $options+='--offline' }
        & $Flutter @options
        if($LASTEXITCODE -ne 0){throw 'pub get failed'}
        $buildArgs = @('--no-version-check','build','windows','--release','--no-pub')
        if ($Site) {
            if ($Site -notmatch '^https://[a-zA-Z0-9.-]+(:[0-9]+)?$') {throw 'Specify an HTTPS origin without a path'}
            $buildArgs += "--dart-define=VMP_SITE=$Site"
        }
        & $Flutter @buildArgs
        if($LASTEXITCODE -ne 0){throw 'Windows build failed'}
    }
    $runner=Join-Path $PSScriptRoot 'build\windows\x64\runner\Release'
    $dist=Join-Path $root 'desktop-app\dist'
    $stage=Join-Path $PSScriptRoot ('build\portable-' + [guid]::NewGuid().ToString('N'))
    [IO.Directory]::CreateDirectory($stage) | Out-Null
    [IO.Directory]::CreateDirectory($dist) | Out-Null
    foreach($file in @('V1ewMaaPetit.exe','flutter_windows.dll','data')) {
        Copy-Item -LiteralPath (Join-Path $runner $file) -Destination $stage -Recurse
    }
    foreach($file in @('msvcp140.dll','vcruntime140.dll','vcruntime140_1.dll','msvcp140_1.dll','msvcp140_2.dll')) {
        Copy-Item -LiteralPath (Join-Path $Redist $file) -Destination $stage
    }
    $package=Join-Path $dist 'V1ewMaaPetit.exe'
    & $MakeNSIS /V2 /INPUTCHARSET UTF8 "/DSTAGE=$stage" "/DOUTPUT=$package" (Join-Path $PSScriptRoot 'tool\portable.nsi')
    if ($LASTEXITCODE -ne 0) { throw "NSIS failed ($LASTEXITCODE)" }
    Get-FileHash -LiteralPath $package -Algorithm SHA256
} finally { Pop-Location }
