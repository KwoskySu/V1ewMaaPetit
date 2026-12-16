$ErrorActionPreference = 'Stop'
Push-Location -LiteralPath $PSScriptRoot
try {
    $root = Split-Path -Parent $PSScriptRoot
    $rod = Join-Path $root 'web\rod.webp'
    # The client only uses Pillow for the WebP emblem. Skip optional scientific and AVIF codecs.
    $options = @(
        '--noconfirm', '--clean', '--onefile', '--windowed', '--name', 'PetitFishing',
        '--paths', $root, '--icon', $rod, '--add-data', "$rod;web", '--hidden-import', 'win32timezone',
        '--exclude-module', 'numpy', '--exclude-module', 'PIL.AvifImagePlugin', '--exclude-module', 'PIL._avif',
        '--specpath', 'build', '--distpath', 'dist', '--workpath', 'build\work', 'client.py'
    )
    python -m PyInstaller @options
    if ($LASTEXITCODE -ne 0) { throw "PyInstaller failed ($LASTEXITCODE)" }
} finally {
    Pop-Location
}
