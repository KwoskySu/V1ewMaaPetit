param(
    [Parameter(Mandatory = $true)]
    [uri]$Site
)

$ErrorActionPreference = 'Stop'
if ($Site.Scheme -ne 'https' -or $Site.AbsolutePath.TrimEnd('/') -ne '/fishing' -or
    $Site.Query -or $Site.Fragment -or $Site.UserInfo) {
    throw 'The destination must be an HTTPS fishing dashboard URL.'
}

$state = Join-Path $env:LOCALAPPDATA 'V1ewMaaPetitPublisher'
$configPath = Join-Path $state 'publisher.json'
$config = Get-Content -LiteralPath $configPath -Raw -Encoding UTF8 | ConvertFrom-Json
$config.site = $Site.AbsoluteUri.TrimEnd('/')
$python = (Get-Command pythonw.exe -ErrorAction Stop).Source
$publisher = Join-Path $PSScriptRoot 'sync_worker.py'
if (!(Test-Path -LiteralPath $publisher -PathType Leaf)) {
    throw 'The account-aware synchronization worker is missing.'
}
$identity = [Security.Principal.WindowsIdentity]::GetCurrent().Name
$taskName = 'V1ewMaaPetit Community Sync'
$description = 'Synchronizes MaaPetit fishing reports and runtime logs to the private fishing dashboard.'

$existing = Get-ScheduledTask -TaskName $taskName -TaskPath '\' -ErrorAction SilentlyContinue
if ($existing -and $existing.Description -ne $description) {
    throw 'A different task already uses the dashboard synchronization task name.'
}

$action = New-ScheduledTaskAction -Execute $python -Argument ('"{0}" --state "{1}"' -f $publisher, $state) -WorkingDirectory $PSScriptRoot
$trigger = New-ScheduledTaskTrigger -AtLogOn -User $identity
$principal = New-ScheduledTaskPrincipal -UserId $identity -LogonType Interactive -RunLevel Limited
$settings = New-ScheduledTaskSettingsSet -ExecutionTimeLimit ([TimeSpan]::Zero) -StartWhenAvailable `
    -MultipleInstances IgnoreNew -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries `
    -RestartCount 5 -RestartInterval (New-TimeSpan -Minutes 1)

Register-ScheduledTask -TaskName $taskName -TaskPath '\' -Action $action -Trigger $trigger `
    -Principal $principal -Settings $settings -Description $description -Force | Out-Null

$nextPath = Join-Path $state ([System.IO.Path]::GetRandomFileName())
try {
    [System.IO.File]::WriteAllText($nextPath, ($config | ConvertTo-Json -Depth 6 -Compress), [System.Text.UTF8Encoding]::new($false))
    [System.IO.File]::Move($nextPath, $configPath, $true)
} finally {
    if (Test-Path -LiteralPath $nextPath -PathType Leaf) {
        Remove-Item -LiteralPath $nextPath
    }
}

# A task removed from Task Scheduler can leave its publisher running.
if ($existing.State -eq 'Running') {
    Stop-ScheduledTask -TaskName $taskName -TaskPath '\'
}
$legacyPublisher = Join-Path $PSScriptRoot 'publisher.py'
$workers = Get-CimInstance Win32_Process -Filter "Name='pythonw.exe'"
foreach ($worker in $workers) {
    if ($worker.ExecutablePath -eq $python -and
        $worker.CommandLine -like ('*"{0}" --state "{1}"' -f $legacyPublisher, $state)) {
        Stop-Process -Id $worker.ProcessId -ErrorAction Stop
        Wait-Process -Id $worker.ProcessId -Timeout 10 -ErrorAction SilentlyContinue
    }
}
Start-ScheduledTask -TaskName $taskName -TaskPath '\'
Get-ScheduledTask -TaskName $taskName -TaskPath '\' | Select-Object TaskName, State
