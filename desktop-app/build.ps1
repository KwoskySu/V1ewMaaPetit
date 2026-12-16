# Build the application from the shared Flutter project.
$ErrorActionPreference = 'Stop'
$project = Split-Path -Parent $PSScriptRoot
& (Join-Path $project 'flutter-app\build-windows.ps1') @args
if ($LASTEXITCODE -ne 0) { throw "V1ewMaaPetit build failed ($LASTEXITCODE)" }
