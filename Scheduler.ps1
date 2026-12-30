#Requires -Version 5.1
<#
.SYNOPSIS
    FolderTwin  |  Scheduling module (Windows Task Scheduler)
.DESCRIPTION
    Create / update / enable / disable / delete a Windows task with the configured name
    (default: FolderTwin). If the app is not running as administrator,
    the registration is done with a UAC prompt (RunAs) in a separate process.
#>

Set-StrictMode -Off
$ErrorActionPreference = 'Stop'

#region ---- Helpers ----

function Test-IsAdmin {
    try {
        $id = [System.Security.Principal.WindowsIdentity]::GetCurrent()
        $pr = New-Object System.Security.Principal.WindowsPrincipal($id)
        return $pr.IsInRole([System.Security.Principal.WindowsBuiltInRole]::Administrator)
    }
    catch { return $false }
}

function Get-PowerShellExe {
    $p = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
    if (Test-Path -LiteralPath $p) { return $p }
    return 'powershell.exe'
}

function Get-DayName {
    # Convert the weekday name to the value expected by Task Scheduler
    param([string]$Day)
    $valid = @('Sunday','Monday','Tuesday','Wednesday','Thursday','Friday','Saturday')
    foreach ($v in $valid) {
        if ($v -ieq $Day) { return $v }
    }
    if ($Day -match '^\d+$') {
        $n = [int]$Day
        if ($n -ge 0 -and $n -le 6) { return $valid[$n] }
    }
    return 'Saturday'
}

function ConvertTo-ScheduleTime {
    # Parse an HH:mm string into a DateTime - independent of the system locale, so a Persian calendar causes no problems
    param([string]$Text)
    if ([string]::IsNullOrWhiteSpace($Text)) { return $null }
    $s = $Text.Trim()
    $inv = [System.Globalization.CultureInfo]::InvariantCulture
    foreach ($fmt in @('HH:mm', 'H:mm', 'HH:mm:ss', 'H:mm:ss')) {
        $d = [datetime]::MinValue
        if ([datetime]::TryParseExact($s, $fmt, $inv, [System.Globalization.DateTimeStyles]::None, [ref]$d)) { return $d }
    }
    $d = [datetime]::MinValue
    if ([datetime]::TryParse($s, $inv, [System.Globalization.DateTimeStyles]::None, [ref]$d)) { return $d }
    return $null
}

function ConvertTo-ScheduleDateTime {
    # Parse a date-time string into a DateTime with a fixed format (e.g. 2026-12-30 02:00)
    param([string]$Text)
    if ([string]::IsNullOrWhiteSpace($Text)) { return $null }
    $s = $Text.Trim()
    $inv = [System.Globalization.CultureInfo]::InvariantCulture
    foreach ($fmt in @('yyyy-MM-dd HH:mm', 'yyyy-MM-dd HH:mm:ss', 'yyyy/MM/dd HH:mm', 'yyyy-MM-ddTHH:mm', 'yyyy-MM-dd')) {
        $d = [datetime]::MinValue
        if ([datetime]::TryParseExact($s, $fmt, $inv, [System.Globalization.DateTimeStyles]::AssumeLocal, [ref]$d)) { return $d }
    }
    $d = [datetime]::MinValue
    if ([datetime]::TryParse($s, $inv, [System.Globalization.DateTimeStyles]::AssumeLocal, [ref]$d)) { return $d }
    return $null
}

function Get-DayOfWeekNumber {
    # Weekday number (Sunday=0 ... Saturday=6) based on the English name
    param([string]$Day)
    $map = @{ Sunday = 0; Monday = 1; Tuesday = 2; Wednesday = 3; Thursday = 4; Friday = 5; Saturday = 6 }
    $name = Get-DayName $Day
    if ($map.ContainsKey($name)) { return [int]$map[$name] }
    return 6
}

function Get-NextScheduleDateTime {
    <#
    .SYNOPSIS
        First future time for the task's -At trigger (so the task does not run at the moment it is registered).
    .DESCRIPTION
        If $DayOfWeek is empty: every day at that time. If it is a number 0..6: that day of the week.
    #>
    param(
        [datetime]$Time,
        [datetime]$Now = (Get-Date),
        [int]$DayOfWeek = -1
    )
    $tod = $Time.TimeOfDay
    $d = $Now.Date.Add($tod)
    if ($DayOfWeek -lt 0 -or $DayOfWeek -gt 6) {
        if ($d -le $Now) { $d = $d.AddDays(1) }
        return $d
    }
    $delta = ($DayOfWeek - [int]$Now.DayOfWeek + 7) % 7
    $d = $Now.Date.AddDays($delta).Add($tod)
    if ($d -le $Now) { $d = $d.AddDays(7) }
    return $d
}

function Get-NextWeekdayScheduleDateTime {
    # Next future time on weekdays (Monday to Friday; no Sunday or Saturday)
    param([datetime]$Time, [datetime]$Now = (Get-Date))
    $tod = $Time.TimeOfDay
    $d = $Now.Date.Add($tod)
    while (($d -le $Now) -or ([int]$d.DayOfWeek -eq 0) -or ([int]$d.DayOfWeek -eq 6)) { $d = $d.AddDays(1) }
    return $d
}

#endregion

#region ---- Query ----

function Get-JobTaskInfo {
    <#
    .SYNOPSIS
        Returns information about the scheduled task (no admin needed).
    #>
    param([string]$TaskName = 'FolderTwin')

    $res = @{
        Exists         = $false
        TaskName       = $TaskName
        State          = ''
        LastRunTime    = $null
        LastTaskResult = $null
        NextRunTime    = $null
        NextRunText    = ''
        LastRunText    = ''
        LastResultText = ''
        Triggers       = ''
        Error          = ''
    }

    try {
        $task = Get-ScheduledTask -TaskName $TaskName -ErrorAction SilentlyContinue
        if ($null -eq $task) { return $res }

        $res.Exists = $true
        $res.State = [string]$task.State

        try {
            $info = Get-ScheduledTaskInfo -TaskName $TaskName -ErrorAction Stop
            if ($null -ne $info) {
                $res.LastRunTime = $info.LastRunTime
                $res.LastTaskResult = $info.LastTaskResult
                $res.NextRunTime = $info.NextRunTime
            }
        }
        catch { }

        $res.LastRunText = ''
        $res.NextRunText = ''
        $res.LastResultText = ''
        try {
            if ($null -ne $res.LastRunTime -and ([datetime]$res.LastRunTime).Year -gt 1900) {
                $res.LastRunText = ([datetime]$res.LastRunTime).ToString('yyyy-MM-dd HH:mm')
            }
        }
        catch { }
        try {
            if ($null -ne $res.NextRunTime -and ([datetime]$res.NextRunTime).Year -gt 1900) {
                $res.NextRunText = ([datetime]$res.NextRunTime).ToString('yyyy-MM-dd HH:mm')
            }
        }
        catch { }
        try {
            if ($null -ne $res.LastTaskResult) {
                $code = [int64]$res.LastTaskResult
                if ($code -eq 267011) { $res.LastResultText = 'never-run' }
                elseif ($code -eq 0) { $res.LastResultText = 'OK (0)' }
                elseif ($code -eq 267009) { $res.LastResultText = 'running (267009)' }
                else { $res.LastResultText = "0x{0:X} ({1})" -f $code, $code }
            }
        }
        catch { }

        try {
            $names = @()
            if ($task.Triggers) {
                foreach ($tr in $task.Triggers) {
                    if ($tr.StartBoundary) {
                        try { $names += ([datetime]$tr.StartBoundary).ToString('HH:mm') } catch { }
                    }
                }
            }
            $res.Triggers = ($names -join ', ')
        }
        catch { }
    }
    catch {
        $res.Error = $_.Exception.Message
    }

    return $res
}

#endregion

#region ---- Apply (elevated or in-process) ----

function Invoke-ScheduleRequest {
    <#
    .SYNOPSIS
        The actual operation on Task Scheduler: Apply / Delete / Enable / Disable
    .DESCRIPTION
        Input is a Hashtable; output is a Hashtable with keys Success, Error, TaskName, LogonType
    #>
    param($Request)

    $op = [string]$Request.Operation
    $taskName = [string]$Request.TaskName
    if ([string]::IsNullOrWhiteSpace($taskName)) { $taskName = 'FolderTwin' }

    $out = @{ Success = $false; Error = ''; TaskName = $taskName; LogonType = '' ; Message = '' }

    try {
        if ($op -eq 'Delete') {
            $t = Get-ScheduledTask -TaskName $taskName -ErrorAction SilentlyContinue
            if ($null -ne $t) {
                Unregister-ScheduledTask -TaskName $taskName -Confirm:$false -ErrorAction Stop
            }
            $out.Success = $true
            $out.Message = 'deleted'
            return $out
        }

        if ($op -eq 'Enable' -or $op -eq 'Disable') {
            $t = Get-ScheduledTask -TaskName $taskName -ErrorAction Stop
            if ($op -eq 'Enable') { Enable-ScheduledTask -TaskName $taskName -ErrorAction Stop | Out-Null }
            else { Disable-ScheduledTask -TaskName $taskName -ErrorAction Stop | Out-Null }
            $out.Success = $true
            $out.Message = $op.ToLower()
            return $out
        }

        # ---- Apply (register or update) ----
        $appDir = [string]$Request.AppDir
        $jobScript = [string]$Request.JobScript
        if ([string]::IsNullOrWhiteSpace($jobScript)) { $jobScript = (Join-Path $appDir 'job.ps1') }
        if (-not (Test-Path -LiteralPath $jobScript)) {
            $out.Error = "Job script not found: $jobScript"
            return $out
        }

        $timeText = [string]$Request.Time
        if ([string]::IsNullOrWhiteSpace($timeText)) { $timeText = '02:00' }
        $timeDate = ConvertTo-ScheduleTime -Text $timeText
        if ($null -eq $timeDate) {
            $out.Error = "Invalid time: $timeText"
            return $out
        }

        $days = [string]$Request.Days
        if ([string]::IsNullOrWhiteSpace($days)) { $days = 'Daily' }

        # The next future occurrence is calculated so StartBoundary is not in the past and the task
        # does not run at the moment it is registered/enabled.
        $now = Get-Date
        $triggers = @()
        switch ($days) {
            'Daily' {
                $at = Get-NextScheduleDateTime -Time $timeDate -Now $now
                $triggers = @(New-ScheduledTaskTrigger -Daily -At $at)
            }
            'Weekdays' {
                $at = Get-NextWeekdayScheduleDateTime -Time $timeDate -Now $now
                $triggers = @(New-ScheduledTaskTrigger -Weekly -DaysOfWeek 'Monday','Tuesday','Wednesday','Thursday','Friday' -At $at)
            }
            'Weekly' {
                $wd = Get-DayName ([string]$Request.WeeklyDay)
                $at = Get-NextScheduleDateTime -Time $timeDate -Now $now -DayOfWeek (Get-DayOfWeekNumber $wd)
                $triggers = @(New-ScheduledTaskTrigger -Weekly -DaysOfWeek $wd -At $at)
            }
            'Multiple' {
                $listText = [string]$Request.TimesText
                $parts = @($listText -split "[`,;\s]+" | Where-Object { $_ -ne '' })
                $list = New-Object System.Collections.ArrayList
                foreach ($p in $parts) {
                    $t = ConvertTo-ScheduleTime -Text $p
                    if ($null -ne $t) { [void]$list.Add($t) }
                }
                if ($list.Count -eq 0) {
                    $out.Error = "No valid times for Multiple mode: $listText"
                    return $out
                }
                foreach ($t in $list) {
                    $at = Get-NextScheduleDateTime -Time $t -Now $now
                    $triggers += (New-ScheduledTaskTrigger -Daily -At $at)
                }
            }
            'Once' {
                $onceText = [string]$Request.OnceAt
                $onceDate = ConvertTo-ScheduleDateTime -Text $onceText
                if ($null -eq $onceDate) {
                    $out.Error = "Invalid Once date/time: $onceText"
                    return $out
                }
                if ($onceDate -le $now) {
                    $out.Error = ("Once date/time must be in the future: {0}" -f $onceText)
                    return $out
                }
                $triggers = @(New-ScheduledTaskTrigger -Once -At $onceDate)
            }
            default {
                $at = Get-NextScheduleDateTime -Time $timeDate -Now $now
                $triggers = @(New-ScheduledTaskTrigger -Daily -At $at)
            }
        }

        $psExe = Get-PowerShellExe
        $argString = '-NoProfile -NonInteractive -WindowStyle Minimized -File "{0}" --run --scheduled --quiet' -f $jobScript

        $action = New-ScheduledTaskAction -Execute $psExe -Argument $argString -WorkingDirectory $appDir

        $setParams = @{
            AllowStartIfOnBatteries     = $true
            DontStopIfGoingOnBatteries  = $true
            MultipleInstances           = 'IgnoreNew'
            ExecutionTimeLimit          = (New-TimeSpan -Hours 12)
        }
        # StartWhenAvailable is set explicitly so the Task Scheduler default (true) does not leak in;
        # otherwise a missed schedule would make the task run at the moment it is registered.
        $setParams.StartWhenAvailable = [bool]$Request.StartWhenAvailable
        $settings = New-ScheduledTaskSettingsSet @setParams

        $userId = [string]$Request.UserId
        if ([string]::IsNullOrWhiteSpace($userId)) { $userId = "$env:USERDOMAIN\$env:USERNAME" }

        $logonPreferred = 'Interactive'
        if (-not [bool]$Request.RunOnlyWhenLoggedOn) { $logonPreferred = 'S4U' }

        $registered = $false
        $firstError = ''
        foreach ($logon in @($logonPreferred, 'Interactive')) {
            try {
                $principal = New-ScheduledTaskPrincipal -UserId $userId -LogonType $logon -RunLevel Limited
                $regParams = @{
                    TaskName    = $taskName
                    Action      = $action
                    Trigger     = $triggers
                    Settings    = $settings
                    Principal   = $principal
                    Description = 'FolderTwin - scheduled backup copy and cleanup'
                    Force       = $true
                }
                Register-ScheduledTask @regParams -ErrorAction Stop | Out-Null
                $registered = $true
                $out.LogonType = $logon
                break
            }
            catch {
                if ([string]::IsNullOrEmpty($firstError)) { $firstError = $_.Exception.Message }
            }
        }

        if (-not $registered) {
            $out.Error = $firstError
            return $out
        }

        if ([bool]$Request.Enabled -eq $false) {
            try { Disable-ScheduledTask -TaskName $taskName -ErrorAction Stop | Out-Null } catch { }
        }
        else {
            try { Enable-ScheduledTask -TaskName $taskName -ErrorAction Stop | Out-Null } catch { }
        }

        $out.Success = $true
        $out.Message = 'registered'
        return $out
    }
    catch {
        $out.Error = $_.Exception.Message
        return $out
    }
}

#endregion

#region ---- Elevated bridge ----

function Invoke-ScheduleRequestElevated {
    <#
    .SYNOPSIS
        Runs the request in an admin process (with UAC) and returns the result.
        If this process is already admin, it runs directly.
    #>
    param($Request, [string]$AppDir)

    if (Test-IsAdmin) {
        return (Invoke-ScheduleRequest -Request $Request)
    }

    $dataDir = Join-Path $AppDir 'data'
    if (-not (Test-Path -LiteralPath $dataDir)) { [void](New-Item -ItemType Directory -Path $dataDir -Force) }

    $reqFile = Join-Path $dataDir 'schedule-request.json'
    $respFile = Join-Path $dataDir 'schedule-response.json'

    try {
        $json = $Request | ConvertTo-Json -Depth 5
        [System.IO.File]::WriteAllText($reqFile, $json, (New-Object System.Text.UTF8Encoding($true)))
        if (Test-Path -LiteralPath $respFile) { Remove-Item -LiteralPath $respFile -Force -ErrorAction SilentlyContinue }
    }
    catch {
        return @{ Success = $false; Error = "Cannot write request: $($_.Exception.Message)" }
    }

    $schedScript = Join-Path $AppDir 'scheduler.ps1'
    $psExe = Get-PowerShellExe
    $argString = '-NoProfile -NonInteractive -WindowStyle Minimized -File "{0}" -ApplyRequest "{1}" -ResponseFile "{2}"' -f $schedScript, $reqFile, $respFile

    $errText = ''
    try {
        $p = Start-Process -FilePath $psExe -ArgumentList $argString -Verb RunAs -Wait -PassThru -WindowStyle Minimized -ErrorAction Stop
    }
    catch {
        $errText = $_.Exception.Message
        if ($errText -match 'cancel|canceled|cancelled|لغو') {
            return @{ Success = $false; Error = 'UAC canceled by user.' }
        }
        return @{ Success = $false; Error = $errText }
    }

    if (Test-Path -LiteralPath $respFile) {
        try {
            $raw = Get-Content -LiteralPath $respFile -Raw -Encoding UTF8
            $obj = ConvertFrom-OrderedDictSafe ($raw | ConvertFrom-Json)
            if ($obj -is [System.Collections.IDictionary]) {
                return @{ Success = [bool]$obj['Success']; Error = [string]$obj['Error']; TaskName = [string]$obj['TaskName']; LogonType = [string]$obj['LogonType']; Message = [string]$obj['Message'] }
            }
        }
        catch { }
    }

    return @{ Success = $false; Error = 'No response from elevated process.' }
}

function ConvertFrom-OrderedDictSafe {
    param($Obj)
    if ($null -eq $Obj) { return $null }
    $d = @{}
    if ($Obj -is [System.Collections.IDictionary]) {
        foreach ($k in $Obj.Keys) { $d[[string]$k] = $Obj[$k] }
        return $d
    }
    foreach ($p in $Obj.PSObject.Properties) { $d[$p.Name] = $p.Value }
    return $d
}

#endregion

#region ---- High level API for UI ----

function Save-JobSchedule {
    <#
    .SYNOPSIS
        Registers or updates the task based on the Schedule settings in Ctx.
    #>
    param($Ctx)

    $s = Get-SettingValue $Ctx 'Schedule'
    $req = @{
        Operation          = 'Apply'
        TaskName           = [string]$s.TaskName
        AppDir             = $Ctx.AppDir
        JobScript          = (Join-Path $Ctx.AppDir 'job.ps1')
        Time               = [string]$s.Time
        Days               = [string]$s.Days
        WeeklyDay          = [string]$s.WeeklyDay
        TimesText          = [string]$s.TimesText
        OnceAt             = [string]$s.OnceAt
        StartWhenAvailable = [bool]$s.StartWhenAvailable
        RunOnlyWhenLoggedOn = [bool]$s.RunOnlyWhenLoggedOn
        Enabled            = [bool]$s.Enabled
    }
    return (Invoke-ScheduleRequestElevated -Request $req -AppDir $Ctx.AppDir)
}

function Remove-JobSchedule {
    param($Ctx)
    $s = Get-SettingValue $Ctx 'Schedule'
    $req = @{ Operation = 'Delete'; TaskName = [string]$s.TaskName; AppDir = $Ctx.AppDir }
    return (Invoke-ScheduleRequestElevated -Request $req -AppDir $Ctx.AppDir)
}

function Set-JobScheduleEnabled {
    param($Ctx, [bool]$Enable)
    $s = Get-SettingValue $Ctx 'Schedule'
    $op = 'Disable'
    if ($Enable) { $op = 'Enable' }
    $req = @{ Operation = $op; TaskName = [string]$s.TaskName; AppDir = $Ctx.AppDir }
    return (Invoke-ScheduleRequestElevated -Request $req -AppDir $Ctx.AppDir)
}

#endregion

#region ---- Entry (elevated apply) ----

if ($MyInvocation.InvocationName -ne '.' -and $MyInvocation.MyCommand.Path -and (Split-Path -Leaf $MyInvocation.MyCommand.Path) -ieq 'scheduler.ps1') {
    $reqPath = ''
    $respPath = ''
    for ($i = 0; $i -lt $args.Count; $i++) {
        if ($args[$i] -ieq '-ApplyRequest' -and ($i + 1) -lt $args.Count) { $reqPath = [string]$args[$i + 1] }
        elseif ($args[$i] -ieq '-ResponseFile' -and ($i + 1) -lt $args.Count) { $respPath = [string]$args[$i + 1] }
    }

    if ([string]::IsNullOrWhiteSpace($reqPath)) {
        Write-Host 'scheduler.ps1 -ApplyRequest <json> [-ResponseFile <json>]'
        exit 0
    }

    $result = @{ Success = $false; Error = 'unknown'; TaskName = '' }
    try {
        $raw = Get-Content -LiteralPath $reqPath -Raw -Encoding UTF8
        $reqObj = $raw | ConvertFrom-Json
        $reqHash = @{}
        foreach ($p in $reqObj.PSObject.Properties) { $reqHash[$p.Name] = $p.Value }
        $result = Invoke-ScheduleRequest -Request $reqHash
    }
    catch {
        $result = @{ Success = $false; Error = $_.Exception.Message; TaskName = '' }
    }

    if (-not [string]::IsNullOrWhiteSpace($respPath)) {
        try {
            $json = $result | ConvertTo-Json -Depth 4
            [System.IO.File]::WriteAllText($respPath, $json, (New-Object System.Text.UTF8Encoding($true)))
        }
        catch { }
    }
    exit 0
}

#endregion
