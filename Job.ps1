#Requires -Version 5.1
<#
.SYNOPSIS
    FolderTwin  |  Core: copy, cleanup, full run, logging
.DESCRIPTION
    This file is the engine of the application and is used both by the GUI (ui.ps1) and
    directly from the command line or Task Scheduler.
    The copy logic is implemented from scratch (no robocopy) and decides which file
    to copy by comparing file size and last-write time.
#>

Set-StrictMode -Off
$ErrorActionPreference = 'Stop'

#region ---- Helpers ----

function Get-NormalPath {
    param([string]$Path)
    if ([string]::IsNullOrWhiteSpace($Path)) { return '' }
    $p = $Path.Trim().Trim('"')
    if ($p.Length -ge 3 -and $p.EndsWith('\') -and $p.Substring($p.Length - 2, 1) -ne ':') {
        $p = $p.TrimEnd('\')
    }
    return $p
}

function Test-SubPath {
    param([string]$Parent, [string]$Child)
    if ([string]::IsNullOrWhiteSpace($Parent) -or [string]::IsNullOrWhiteSpace($Child)) { return $false }
    $p = (Get-NormalPath $Parent).TrimEnd('\') + '\'
    $c = (Get-NormalPath $Child).TrimEnd('\') + '\'
    return $c.StartsWith($p, [StringComparison]::OrdinalIgnoreCase)
}

function Test-SamePath {
    param([string]$A, [string]$B)
    if ([string]::IsNullOrWhiteSpace($A) -or [string]::IsNullOrWhiteSpace($B)) { return $false }
    return ((Get-NormalPath $A).TrimEnd('\') -ieq (Get-NormalPath $B).TrimEnd('\'))
}

function Format-Bytes {
    param([long]$Bytes)
    if ($Bytes -lt 1024) { return "$Bytes B" }
    if ($Bytes -lt 1048576) { return ('{0:N1} KB' -f ($Bytes / 1KB)) }
    if ($Bytes -lt 1073741824) { return ('{0:N1} MB' -f ($Bytes / 1MB)) }
    return ('{0:N2} GB' -f ($Bytes / 1GB))
}

function Format-Duration {
    param([TimeSpan]$Span)
    if ($Span.TotalHours -ge 1) { return ('{0}:{1:00}:{2:00}' -f [int][Math]::Floor($Span.TotalHours), $Span.Minutes, $Span.Seconds) }
    return ('{0}:{1:00}' -f $Span.Minutes, $Span.Seconds)
}

function ConvertFrom-WildcardList {
    # Split a string separated by newlines / commas / semicolons into a pattern array
    param([string]$Text)
    if ([string]::IsNullOrWhiteSpace($Text)) { return @() }
    return @($Text -split "[`r`n;,]+" | ForEach-Object { $_.Trim() } | Where-Object { $_ -ne '' })
}

function Test-NameMatch {
    # Does a name (file or folder) match one of the patterns? (supports * and ?)
    param([string]$Name, [string[]]$Patterns)
    if ($null -eq $Patterns -or $Patterns.Count -eq 0) { return $false }
    foreach ($pat in $Patterns) {
        if ([string]::IsNullOrWhiteSpace($pat)) { continue }
        $wp = New-Object System.Management.Automation.WildcardPattern($pat, [System.Management.Automation.WildcardOptions]::IgnoreCase)
        if ($wp.IsMatch($Name)) { return $true }
    }
    return $false
}

function Test-AnySegmentMatch {
    # Does any part of the relative path match one of the patterns?
    param([string]$RelativePath, [string[]]$Patterns)
    if ([string]::IsNullOrWhiteSpace($RelativePath) -or $null -eq $Patterns -or $Patterns.Count -eq 0) { return $false }
    foreach ($seg in ($RelativePath -split '[\\/]')) {
        if ([string]::IsNullOrEmpty($seg)) { continue }
        if (Test-NameMatch -Name $seg -Patterns $Patterns) { return $true }
    }
    return $false
}

function Get-RelativePathSafe {
    param([string]$Root, [string]$FullName)
    $rootN = (Get-NormalPath $Root).TrimEnd('\')
    $full = Get-NormalPath $FullName
    if ($full.StartsWith($rootN + '\', [StringComparison]::OrdinalIgnoreCase)) {
        return $full.Substring($rootN.Length + 1)
    }
    if ($full -ieq $rootN) { return '' }
    return [System.IO.Path]::GetFileName($full)
}

function ConvertTo-OrderedDict {
    # Convert the PSCustomObject produced by ConvertFrom-Json to an OrderedDictionary (recursive)
    param($InputObject)
    if ($null -eq $InputObject) { return $null }
    if ($InputObject -is [System.Collections.IDictionary]) {
        $d = [ordered]@{}
        foreach ($k in $InputObject.Keys) {
            $v = $InputObject[$k]
            if ($null -ne $v -and ($v -is [System.Collections.IDictionary] -or $v -is [pscustomobject])) { $d[[string]$k] = ConvertTo-OrderedDict $v }
            else { $d[[string]$k] = $v }
        }
        return $d
    }
    if ($InputObject -is [pscustomobject]) {
        $d = [ordered]@{}
        foreach ($p in $InputObject.PSObject.Properties) {
            $v = $p.Value
            if ($null -ne $v -and ($v -is [System.Collections.IDictionary] -or $v -is [pscustomobject])) { $d[$p.Name] = ConvertTo-OrderedDict $v }
            else { $d[$p.Name] = $v }
        }
        return $d
    }
    return $InputObject
}

#endregion

#region ---- Default settings ----

function Get-DefaultSettings {
    return [ordered]@{
        Version        = 1
        Language       = 'en'
        Copy           = [ordered]@{
            Enabled           = $true
            Source            = 'D:\BackupSource'
            Destination       = 'E:\BackupCopy'
            Mode              = 'Relative'     # Relative | Flat | Contents
            SkipUnchanged     = $true
            SkipNewer         = $true
            DeleteExtra       = $false
            ExcludeDirs       = $false
            ExcludeNames      = ''
            IncludeExtensions = ''
            PreserveTimestamp = $true
            RetryCount        = 3
            CopyEmptyDirs     = $true
            SpeedLimitEnabled = $false
            SpeedLimitMBps    = 0             # megabytes per second; 0 means no limit
        }
        CleanupDest    = [ordered]@{
            Enabled             = $true
            Root                = ''            # empty = same as the copy destination (Copy.Destination)
            Days                = 4
            DatedFolders        = $true
            FoldersExclude      = 'Archive'
            FilesSectionEnabled = $true
            FilesSubfolder      = 'Archive'
            FilesByWriteTime    = $true
            FilesExclude        = ''
            DateFormat          = 'yyyyMMdd'
        }
        CleanupSource  = [ordered]@{
            Enabled             = $true
            Root                = ''            # empty = same as the copy source (Copy.Source)
            Days                = 19
            DatedFolders        = $true
            FoldersExclude      = 'Archive'
            FilesSectionEnabled = $true
            FilesSubfolder      = 'Archive'
            FilesByWriteTime    = $true
            FilesExclude        = ''
            DateFormat          = 'yyyyMMdd'
        }
        Schedule       = [ordered]@{
            Enabled            = $false
            Time               = '02:00'
            EndTime            = ''            # end of the backup window (HH:mm); empty = no limit
            Days               = 'Daily'       # Daily | Weekdays | Weekly | Once | Multiple
            WeeklyDay          = 'Saturday'
            TimesText          = ''
            OnceAt             = ''
            StartWhenAvailable = $false
            RunOnlyWhenLoggedOn = $false
            TaskName           = 'FolderTwin'
        }
        Backup         = [ordered]@{
            BeforeRun = $true
            KeepDays  = 30
        }
        Logging        = [ordered]@{
            KeepDays = 30
        }
        Notify         = [ordered]@{
            Enabled = $false
            Events  = 'Error'       # Error | Always | Success
        }
        Telegram       = [ordered]@{
            Enabled  = $false
            BotToken = ''
            ChatId   = ''
        }
        Webhook        = [ordered]@{
            Enabled = $false
            Url     = ''
        }
        Report         = [ordered]@{
            IncludeSummary = $true
            IncludeCleanup = $true
            IncludeErrors  = $true
            IncludeDetails = $false
        }
    }
}

function New-SettingsContainer {
    param([string]$AppDir)
    return [pscustomobject]@{
        AppDir        = $AppDir
        DataDir       = (Join-Path $AppDir 'data')
        LogDir        = (Join-Path $AppDir 'logs')
        SettingsFile  = (Join-Path $AppDir 'settings.json')
        StateFile     = (Join-Path $AppDir 'state.json')
        LockFile      = (Join-Path $AppDir 'data\run.lock')
        Settings      = $null
    }
}

#endregion

#region ---- Settings IO ----

function Merge-Settings {
    # Apply the saved values on top of the defaults so any new keys are always present
    param($Default, $Loaded)

    if ($null -eq $Loaded) { return $Default }
    if ($Loaded -isnot [System.Collections.IDictionary]) { return $Default }

    foreach ($key in @($Default.Keys)) {
        if (-not $Loaded.Contains($key)) { continue }
        $dv = $Default[$key]
        $lv = $Loaded[$key]
        if ($dv -is [System.Collections.IDictionary]) {
            if ($lv -is [System.Collections.IDictionary]) {
                $Default[$key] = Merge-Settings -Default $dv -Loaded $lv
            }
        }
        else {
            if ($null -ne $lv) { $Default[$key] = $lv }
        }
    }
    return $Default
}

function Read-Settings {
    param([string]$AppDir)
    $ctx = New-SettingsContainer -AppDir $AppDir
    $defaults = Get-DefaultSettings

    if (Test-Path -LiteralPath $ctx.SettingsFile) {
        try {
            $raw = Get-Content -LiteralPath $ctx.SettingsFile -Raw -Encoding UTF8
            if (-not [string]::IsNullOrWhiteSpace($raw)) {
                $loaded = $raw | ConvertFrom-Json -ErrorAction Stop
                $loadedDict = ConvertTo-OrderedDict $loaded
                $defaults = Merge-Settings -Default $defaults -Loaded $loadedDict
            }
        }
        catch {
            Write-Warning "Could not parse settings.json: $_"
        }
    }
    $ctx.Settings = $defaults
    return $ctx
}

function Save-Settings {
    param($Ctx)
    if ($null -eq $Ctx) { throw 'Context is null' }
    if (-not (Test-Path -LiteralPath $Ctx.DataDir)) { [void](New-Item -ItemType Directory -Path $Ctx.DataDir -Force) }
    $json = $Ctx.Settings | ConvertTo-Json -Depth 8
    $tmp = $Ctx.SettingsFile + '.tmp'
    [System.IO.File]::WriteAllText($tmp, $json, (New-Object System.Text.UTF8Encoding($true)))
    if (Test-Path -LiteralPath $Ctx.SettingsFile) { Remove-Item -LiteralPath $Ctx.SettingsFile -Force -ErrorAction SilentlyContinue | Out-Null }
    Move-Item -LiteralPath $tmp -Destination $Ctx.SettingsFile -Force | Out-Null
}

function Get-SettingValue {
    param($Ctx, [string]$Path)
    $node = $Ctx.Settings
    foreach ($part in $Path.Split('.')) {
        if ($null -eq $node) { return $null }
        if ($node -is [System.Collections.IDictionary]) {
            if (-not $node.Contains($part)) { return $null }
            $node = $node[$part]
        }
        else {
            $node = $node.$part
        }
    }
    return $node
}

function Set-SettingValue {
    param($Ctx, [string]$Path, $Value)
    $parts = $Path.Split('.')
    $node = $Ctx.Settings
    for ($i = 0; $i -lt $parts.Length - 1; $i++) {
        $node = $node[$parts[$i]]
    }
    $node[$parts[$parts.Length - 1]] = $Value
}

#endregion

#region ---- Logging ----

function Get-LogFilePath {
    param($Ctx, [datetime]$When = (Get-Date))
    if (-not (Test-Path -LiteralPath $Ctx.LogDir)) { [void](New-Item -ItemType Directory -Path $Ctx.LogDir -Force) }
    return (Join-Path $Ctx.LogDir ("job-{0:yyyy-MM-dd}.log" -f $When))
}

function Write-JobLog {
    param($Ctx, [string]$Message, [string]$Level = 'INFO')
    if ($null -eq $Ctx) { $Ctx = $script:JobCtx }
    if ($null -eq $Ctx) { return }
    $line = '{0:yyyy-MM-dd HH:mm:ss} [{1}] {2}' -f (Get-Date), $Level, $Message
    try {
        $file = Get-LogFilePath -Ctx $Ctx
        [System.IO.File]::AppendAllText($file, $line + "`r`n", (New-Object System.Text.UTF8Encoding($false)))
    }
    catch { }
    if ($script:JobOnLog) {
        try { & $script:JobOnLog $line $Level } catch { }
    }
}

function Remove-OldLogs {
    param($Ctx)
    $days = [int](Get-SettingValue $Ctx 'Logging.KeepDays')
    if ($days -le 0) { return 0 }
    $removed = 0
    $cutoff = (Get-Date).AddDays(-$days)
    try {
        Get-ChildItem -LiteralPath $Ctx.LogDir -Filter 'job-*.log' -File -ErrorAction SilentlyContinue |
            Where-Object { $_.LastWriteTime -lt $cutoff } |
            ForEach-Object {
                try { Remove-Item -LiteralPath $_.FullName -Force -ErrorAction Stop; $removed++ } catch { }
            }
    }
    catch { }
    return $removed
}

#endregion

#region ---- State ----

function Read-State {
    param($Ctx)
    $state = @{ LastRun = $null }
    if (Test-Path -LiteralPath $Ctx.StateFile) {
        try {
            $raw = Get-Content -LiteralPath $Ctx.StateFile -Raw -Encoding UTF8
            if (-not [string]::IsNullOrWhiteSpace($raw)) {
                $o = $raw | ConvertFrom-Json
                if ($null -ne $o.LastRun) { $state.LastRun = $o.LastRun }
            }
        }
        catch { }
    }
    return $state
}

function Write-State {
    param($Ctx, $State)
    try {
        if (-not (Test-Path -LiteralPath $Ctx.DataDir)) { [void](New-Item -ItemType Directory -Path $Ctx.DataDir -Force) }
        $json = $State | ConvertTo-Json -Depth 6
        [System.IO.File]::WriteAllText($Ctx.StateFile, $json, (New-Object System.Text.UTF8Encoding($true)))
    }
    catch { }
}

#endregion

#region ---- Lock ----

function Enter-JobLock {
    param($Ctx)
    if (-not (Test-Path -LiteralPath $Ctx.DataDir)) { [void](New-Item -ItemType Directory -Path $Ctx.DataDir -Force) }
    try {
        $fs = [System.IO.File]::Open($Ctx.LockFile, [System.IO.FileMode]::OpenOrCreate, [System.IO.FileAccess]::ReadWrite, [System.IO.FileShare]::None)
        $info = "PID=$PID;STARTED=$(Get-Date -Format 's')"
        $bytes = [System.Text.Encoding]::UTF8.GetBytes($info)
        $fs.SetLength(0)
        $fs.Write($bytes, 0, $bytes.Length)
        $fs.Flush()
        return $fs
    }
    catch {
        return $null
    }
}

function Exit-JobLock {
    param($LockHandle, $Ctx)
    if ($null -ne $LockHandle) {
        try { $LockHandle.Dispose() } catch { }
    }
    try {
        if ($null -eq $Ctx) { $Ctx = $script:JobCtx }
        if ($null -ne $Ctx -and (Test-Path -LiteralPath $Ctx.LockFile)) {
            Remove-Item -LiteralPath $Ctx.LockFile -Force -ErrorAction SilentlyContinue
        }
    }
    catch { }
}

#endregion

#region ---- Backup window (start / end time) ----

$script:JobDeadline = $null
$script:JobDeadlineReached = $false

function ConvertTo-JobTimeOfDay {
    # Parse an HH:mm string into a TimeSpan; invalid or empty -> $null
    param([string]$Text)
    if ([string]::IsNullOrWhiteSpace($Text)) { return $null }
    $s = $Text.Trim()
    $inv = [System.Globalization.CultureInfo]::InvariantCulture
    foreach ($fmt in @('HH:mm', 'H:mm', 'HH:mm:ss', 'H:mm:ss')) {
        $d = [datetime]::MinValue
        if ([datetime]::TryParseExact($s, $fmt, $inv, [System.Globalization.DateTimeStyles]::None, [ref]$d)) { return $d.TimeOfDay }
    }
    return $null
}

function Get-JobWindowDeadline {
    # The next occurrence of the end time after "now" (if EndTime is empty: no limit)
    param($Ctx, [datetime]$Now = (Get-Date))
    $endText = [string](Get-SettingValue $Ctx 'Schedule.EndTime')
    $endTod = ConvertTo-JobTimeOfDay $endText
    if ($null -eq $endTod) { return $null }
    $d = $Now.Date.Add($endTod)
    if ($d -le $Now) { $d = $d.AddDays(1) }
    return $d
}

function Test-JobInWindow {
    # Is "now" inside the [Time, EndTime] window? (supports overnight windows: end < start)
    # If EndTime is empty -> no limit (true)
    param($Ctx, [datetime]$Now = (Get-Date))
    $endTod = ConvertTo-JobTimeOfDay ([string](Get-SettingValue $Ctx 'Schedule.EndTime'))
    if ($null -eq $endTod) { return $true }
    $startTod = ConvertTo-JobTimeOfDay ([string](Get-SettingValue $Ctx 'Schedule.Time'))
    if ($null -eq $startTod) { $startTod = [timespan]::FromHours(2) }
    if ($endTod -eq $startTod) { return $true }
    $t = $Now.TimeOfDay
    if ($endTod -gt $startTod) { return ($t -ge $startTod -and $t -lt $endTod) }
    return ($t -ge $startTod -or $t -lt $endTod)
}

function Test-JobDeadline {
    if ($null -eq $script:JobDeadline) { return $false }
    if ((Get-Date) -ge [datetime]$script:JobDeadline) {
        $script:JobDeadlineReached = $true
        return $true
    }
    return $false
}

function Test-JobStop {
    # Stop because of the Stop button or because the end time was reached
    if ($script:JobCancel) { return $true }
    return (Test-JobDeadline)
}

#endregion

#region ---- Copy engine (no robocopy) ----

function Test-FileNeedsCopy {
    <#
        Should this file be copied:
          - destination file missing -> copy
          - Force is set -> copy
          - same size and time -> skip with SkipUnchanged, otherwise copy
          - destination newer than source -> skip with SkipNewer, otherwise copy
          - anything else -> copy
    #>
    param([System.IO.FileInfo]$SrcFile, [string]$DestFile, $CopyCfg, [bool]$Force = $false)

    if ($Force) { return $true }
    if (-not [System.IO.File]::Exists($DestFile)) { return $true }

    $dst = New-Object System.IO.FileInfo($DestFile)
    $sameSize = ($SrcFile.Length -eq $dst.Length)

    $srcT = $SrcFile.LastWriteTimeUtc
    $dstT = $dst.LastWriteTimeUtc
    $diff = [Math]::Abs(($srcT - $dstT).TotalSeconds)
    $sameTime = ($diff -lt 2)   # FAT keeps timestamps with 2-second resolution

    if ($sameSize -and $sameTime) {
        if ([bool]$CopyCfg.SkipUnchanged) { return $false }
        return $true
    }

    if ($srcT -le $dstT -and -not $sameTime) {
        # the destination file is newer (or equal within timestamp resolution)
        if ([bool]$CopyCfg.SkipNewer) { return $false }
        return $true
    }

    return $true
}

function Copy-FileThrottled {
    <#
    .SYNOPSIS
        Copy a file in chunks with a speed limit (bytes per second). If the job is stopped, the partial destination file is removed.
    .OUTPUTS
        [bool] true if the copy completed; false if stopped or incomplete
    #>
    param(
        [string]$SourcePath,
        [string]$TargetPath,
        [double]$BytesPerSecond,
        [ScriptBlock]$OnChunk = $null,
        [int]$MinCallbackMs = 500
    )

    $src = New-Object System.IO.FileStream($SourcePath, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, [System.IO.FileShare]::Read)
    $dst = $null
    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    $written = [long]0
    $cancelled = $false
    $lastCbMs = [double]-100000
    try {
        $dst = New-Object System.IO.FileStream($TargetPath, [System.IO.FileMode]::Create, [System.IO.FileAccess]::Write, [System.IO.FileShare]::None)
        # Chunk size: at least 64 KB and at most 1 MB (smaller chunks react faster to a stop)
        $bufferSize = 1048576
        if ($BytesPerSecond -gt 0) {
            $bufferSize = [int][Math]::Min(1048576, [Math]::Max(65536, [Math]::Floor($BytesPerSecond / 4)))
        }
        $buffer = New-Object byte[] $bufferSize
        while ($true) {
            if (Test-JobStop) { $cancelled = $true; break }
            $read = $src.Read($buffer, 0, $bufferSize)
            if ($read -le 0) { break }
            $dst.Write($buffer, 0, $read)
            $written += $read
            if ($BytesPerSecond -gt 0) {
                $expectedMs = ($written / $BytesPerSecond) * 1000.0
                $wait = $expectedMs - $sw.Elapsed.TotalMilliseconds
                while ($wait -gt 15) {
                    Start-Sleep -Milliseconds ([int][Math]::Min(200, $wait))
                    if (Test-JobStop) { $cancelled = $true; break }
                    $wait = $expectedMs - $sw.Elapsed.TotalMilliseconds
                }
                if ($cancelled) { break }
            }
            if ($null -ne $OnChunk) {
                $nowMs = $sw.Elapsed.TotalMilliseconds
                if (($nowMs - $lastCbMs) -ge $MinCallbackMs) {
                    $lastCbMs = $nowMs
                    try { & $OnChunk ([long]$read) } catch { }
                }
            }
        }
    }
    finally {
        if ($null -ne $dst) { try { $dst.Dispose() } catch { } }
        try { $src.Dispose() } catch { }
        $sw.Stop()
    }
    if ($cancelled) {
        try { if ([System.IO.File]::Exists($TargetPath)) { [System.IO.File]::Delete($TargetPath) } } catch { }
        return $false
    }
    $srcLen = (New-Object System.IO.FileInfo($SourcePath)).Length
    return ($written -eq $srcLen)
}

function Invoke-CopyJob {
    <#
    .SYNOPSIS
        Copy files from source to destination without robocopy.
    .PARAMETER Preview
        Only calculate and preview; no file is copied or deleted.
    #>
    param(
        $Ctx,
        [bool]$Preview = $false,
        [bool]$Force = $false
    )

    $cfg = Get-SettingValue $Ctx 'Copy'
    $result = [pscustomobject]@{
        Action         = 'Copy'
        Started        = Get-Date
        Finished       = $null
        Success        = $true
        Error          = ''
        FilesCopied    = 0
        FilesSkipped   = 0
        FoldersCreated = 0
        BytesCopied    = 0
        AverageMBps    = 0
        DeletedFiles   = 0
        DeletedDirs    = 0
        TotalFiles     = 0
        TotalBytes     = 0
        DryRun         = $Preview
        Messages       = New-Object System.Collections.ArrayList
        MessageCount   = 0
        Canceled       = $false
    }

    if (-not $cfg.Enabled) {
        $result.Messages.Add('Copy task is disabled in settings.') | Out-Null
        Write-JobLog -Ctx $Ctx -Message 'Copy skipped (disabled).' -Level 'INFO'
        $result.Finished = Get-Date
        return $result
    }

    $source = Get-NormalPath $cfg.Source
    $dest   = Get-NormalPath $cfg.Destination
    $mode   = [string]$cfg.Mode
    if ([string]::IsNullOrWhiteSpace($mode)) { $mode = 'Relative' }

    if ([string]::IsNullOrWhiteSpace($source) -or [string]::IsNullOrWhiteSpace($dest)) {
        $result.Success = $false
        $result.Error = 'Source or Destination path is empty.'
        $result.Messages.Add($result.Error) | Out-Null
        Write-JobLog -Ctx $Ctx -Message $result.Error -Level 'ERROR'
        $result.Finished = Get-Date
        return $result
    }

    if (-not (Test-Path -LiteralPath $source)) {
        $result.Success = $false
        $result.Error = "Source path not found: $source"
        $result.Messages.Add($result.Error) | Out-Null
        Write-JobLog -Ctx $Ctx -Message $result.Error -Level 'ERROR'
        $result.Finished = Get-Date
        return $result
    }

    if (Test-SamePath $source $dest) {
        $result.Success = $false
        $result.Error = 'Source and Destination are the same path.'
        $result.Messages.Add($result.Error) | Out-Null
        Write-JobLog -Ctx $Ctx -Message $result.Error -Level 'ERROR'
        $result.Finished = Get-Date
        return $result
    }

    if (Test-SubPath $dest $source) {
        $result.Success = $false
        $result.Error = 'Destination cannot be inside Source folder.'
        $result.Messages.Add($result.Error) | Out-Null
        Write-JobLog -Ctx $Ctx -Message $result.Error -Level 'ERROR'
        $result.Finished = Get-Date
        return $result
    }

    $destExists = Test-Path -LiteralPath $dest
    if (-not $destExists) {
        if ($Preview) {
            $result.Messages.Add("Destination folder will be created: $dest") | Out-Null
        }
        else {
            try {
                [void](New-Item -ItemType Directory -Path $dest -Force)
                $result.Messages.Add("Created destination folder: $dest") | Out-Null
                Write-JobLog -Ctx $Ctx -Message "Created destination folder: $dest" -Level 'INFO'
            }
            catch {
                $result.Success = $false
                $result.Error = "Cannot create destination: $_"
                $result.Messages.Add($result.Error) | Out-Null
                Write-JobLog -Ctx $Ctx -Message $result.Error -Level 'ERROR'
                $result.Finished = Get-Date
                return $result
            }
        }
    }

    $excludeDirs = @()
    if ($cfg.ExcludeDirs) {
        $excludeDirs = ConvertFrom-WildcardList ([string]$cfg.ExcludeNames)
    }
    $includeExt = ConvertFrom-WildcardList ([string]$cfg.IncludeExtensions)
    if ($includeExt.Count -gt 0) {
        $includeExt = @($includeExt | ForEach-Object {
            if ($_ -match '^\*\..+$') { $_ } else { '*.' + $_.TrimStart('.') }
        })
    }

    Write-JobLog -Ctx $Ctx -Message ("Copy start: {0} -> {1} (mode={2}, preview={3})" -f $source, $dest, $mode, $Preview) -Level 'INFO'

    $srcNorm  = $source.TrimEnd('\')
    $destNorm = $dest.TrimEnd('\')
    $maxMessages = 2000
    $addMsg = {
        param($m)
        $result.MessageCount++
        if ($result.Messages.Count -lt $maxMessages) { [void]$result.Messages.Add($m) }
    }

    $stack = New-Object System.Collections.Stack
    $stack.Push($srcNorm)
    $processed = 0

    # ---- Live speed state (for showing the speed in the status bar) ----
    $useThrottle = ([bool]$cfg.SpeedLimitEnabled -and ([double]$cfg.SpeedLimitMBps -gt 0))
    $bytesPerSec = [double]$cfg.SpeedLimitMBps * 1048576.0
    $speed = @{
        Sw       = [System.Diagnostics.Stopwatch]::StartNew()
        Bytes    = [long]0
        LastMs   = [double]-100000
        Interval = 500
    }
    $reportProgress = {
        param([string]$Phase = 'Copy', [switch]$Force)
        if (-not $script:JobOnProgress) { return }
        $ms = $speed.Sw.Elapsed.TotalMilliseconds
        if (-not $Force -and (($ms - $speed.LastMs) -lt $speed.Interval)) { return }
        $speed.LastMs = $ms
        $secs = $ms / 1000.0
        $mbps = 0.0
        if ($secs -gt 0.05 -and $speed.Bytes -gt 0) { $mbps = ($speed.Bytes / 1048576.0) / $secs }
        $msg = '{0}: {1} files | {2:F1} MB/s | {3}' -f $Phase, $processed, $mbps, (Format-Bytes $speed.Bytes)
        try { & $script:JobOnProgress $msg } catch { }
    }
    if ($useThrottle -and -not $Preview) {
        Write-JobLog -Ctx $Ctx -Message ("Copy speed limit: {0} MB/s" -f $cfg.SpeedLimitMBps) -Level 'INFO'
    }

    while ($stack.Count -gt 0) {
        if (Test-JobStop) { break }
        $dir = [string]$stack.Pop()

        $subDirs = @()
        try { $subDirs = @([System.IO.Directory]::GetDirectories($dir)) }
        catch {
            $msg = "Cannot read folder: $dir ($($_.Exception.Message))"
            Write-JobLog -Ctx $Ctx -Message $msg -Level 'WARN'
            & $addMsg $msg
            continue
        }
        $files = @()
        try { $files = @([System.IO.Directory]::GetFiles($dir)) }
        catch {
            $msg = "Cannot list files in: $dir ($($_.Exception.Message))"
            Write-JobLog -Ctx $Ctx -Message $msg -Level 'WARN'
            & $addMsg $msg
        }

        # --- files ---
        foreach ($f in $files) {
            if (Test-JobStop) { break }
            try {
                $fi = New-Object System.IO.FileInfo($f)
                $rel = Get-RelativePathSafe -Root $srcNorm -FullName $f

                if ($excludeDirs.Count -gt 0 -and (Test-AnySegmentMatch -RelativePath $rel -Patterns $excludeDirs)) { continue }
                if ($includeExt.Count -gt 0 -and -not (Test-NameMatch -Name $fi.Name -Patterns $includeExt)) { continue }

                $targetRel = $rel
                if ($mode -eq 'Flat') { $targetRel = $fi.Name }

                $targetFull = Join-Path $destNorm $targetRel
                $result.TotalFiles++
                $result.TotalBytes += $fi.Length

                $need = Test-FileNeedsCopy -SrcFile $fi -DestFile $targetFull -CopyCfg $cfg -Force:$Force

                if (-not $need) {
                    $result.FilesSkipped++
                    continue
                }

                if ($Preview) {
                    $result.FilesCopied++
                    $result.BytesCopied += $fi.Length
                    & $addMsg (("COPY  {0}  ({1})" -f $targetRel, (Format-Bytes $fi.Length)))
                    continue
                }

                $targetDir = Split-Path -Parent $targetFull
                if (-not (Test-Path -LiteralPath $targetDir)) {
                    [void](New-Item -ItemType Directory -Path $targetDir -Force)
                }

                $ok = $false
                $canceledFile = $false
                $lastErr = ''
                $attempts = [Math]::Max(1, [int]$cfg.RetryCount)
                for ($attempt = 1; $attempt -le $attempts; $attempt++) {
                    try {
                        if ([System.IO.File]::Exists($targetFull)) {
                            $dstInfo = New-Object System.IO.FileInfo($targetFull)
                            if (($dstInfo.Attributes -band [System.IO.FileAttributes]::ReadOnly) -ne 0) {
                                $dstInfo.Attributes = $dstInfo.Attributes -band (-bnot [System.IO.FileAttributes]::ReadOnly)
                            }
                        }
                        if ($useThrottle) {
                            $chunkCb = {
                                param([long]$n)
                                $speed.Bytes += $n
                                & $reportProgress -Phase 'Copy'
                            }
                            $ok = [bool](Copy-FileThrottled -SourcePath $fi.FullName -TargetPath $targetFull -BytesPerSecond $bytesPerSec -OnChunk $chunkCb)
                            if (-not $ok) {
                                if (Test-JobStop) { $canceledFile = $true; break }
                                $lastErr = 'Incomplete copy'
                            }
                        }
                        else {
                            [System.IO.File]::Copy($fi.FullName, $targetFull, $true)
                            $ok = $true
                        }
                        if ($ok -and $cfg.PreserveTimestamp) {
                            try { [System.IO.File]::SetLastWriteTimeUtc($targetFull, $fi.LastWriteTimeUtc) } catch { }
                        }
                        if ($ok) { break }
                    }
                    catch {
                        $lastErr = $_.Exception.Message
                        if ($attempt -lt $attempts) { Start-Sleep -Milliseconds (300 * $attempt) }
                    }
                }
                if (-not $useThrottle -and $ok) { $speed.Bytes += $fi.Length }

                if ($canceledFile) { break }

                if ($ok) {
                    $result.FilesCopied++
                    $result.BytesCopied += $fi.Length
                    Write-JobLog -Ctx $Ctx -Message ("COPIED  {0}  ({1})" -f $targetRel, (Format-Bytes $fi.Length)) -Level 'INFO'
                }
                else {
                    $result.Success = $false
                    $msg = "FAILED  $targetRel  ($lastErr)"
                    & $addMsg $msg
                    Write-JobLog -Ctx $Ctx -Message $msg -Level 'ERROR'
                }
            }
            catch {
                $result.Success = $false
                $msg = "Error processing file: $f ($($_.Exception.Message))"
                & $addMsg $msg
                Write-JobLog -Ctx $Ctx -Message $msg -Level 'ERROR'
            }
        }

        # --- subfolders ---
        foreach ($d in $subDirs) {
            if (Test-JobStop) { break }
            try {
                $di = New-Object System.IO.DirectoryInfo($d)
                $rel = Get-RelativePathSafe -Root $srcNorm -FullName $d
                if ($excludeDirs.Count -gt 0 -and (Test-AnySegmentMatch -RelativePath $rel -Patterns $excludeDirs)) { continue }

                $targetRel = $rel
                if ($mode -eq 'Flat') { $targetRel = $di.Name }
                $targetFull = Join-Path $destNorm $targetRel

                if ($cfg.CopyEmptyDirs) {
                    if ($Preview) {
                        if (-not (Test-Path -LiteralPath $targetFull)) {
                            $result.FoldersCreated++
                            & $addMsg "MKDIR  $targetRel"
                        }
                    }
                    else {
                        if (-not (Test-Path -LiteralPath $targetFull)) {
                            [void](New-Item -ItemType Directory -Path $targetFull -Force)
                            $result.FoldersCreated++
                            Write-JobLog -Ctx $Ctx -Message "Created folder: $targetRel" -Level 'INFO'
                        }
                    }
                }
                $stack.Push($d)
            }
            catch {
                $msg = "Error processing folder: $d ($($_.Exception.Message))"
                & $addMsg $msg
                Write-JobLog -Ctx $Ctx -Message $msg -Level 'WARN'
            }
        }

        $processed++
        & $reportProgress -Phase 'Copy' -Force
    }

    if ($script:JobCancel -or $script:JobDeadlineReached) {
        $result.Canceled = $true
        $result.Success = $false
        if ([string]::IsNullOrEmpty($result.Error)) {
            if ($script:JobDeadlineReached) { $result.Error = 'Stopped: backup window end time reached.' }
            else { $result.Error = 'Canceled by user.' }
        }
        if ($script:JobDeadlineReached) { Write-JobLog -Ctx $Ctx -Message 'Copy stopped: backup window end time reached.' -Level 'WARN' }
        else { Write-JobLog -Ctx $Ctx -Message 'Copy canceled by user.' -Level 'WARN' }
    }

    # --- Delete extra files in the destination (optional) ---
    if ($cfg.DeleteExtra -and -not (Test-JobStop) -and (Test-Path -LiteralPath $destNorm)) {
        try {
            $dStack = New-Object System.Collections.Stack
            $dStack.Push($destNorm)
            while ($dStack.Count -gt 0) {
                if (Test-JobStop) { break }
                $dd = [string]$dStack.Pop()
                if (-not (Test-Path -LiteralPath $dd)) { continue }
                $dFiles = @()
                try { $dFiles = @([System.IO.Directory]::GetFiles($dd)) } catch { }
                foreach ($df in $dFiles) {
                    if (Test-JobStop) { break }
                    $relD = Get-RelativePathSafe -Root $destNorm -FullName $df
                    if ($excludeDirs.Count -gt 0 -and (Test-AnySegmentMatch -RelativePath $relD -Patterns $excludeDirs)) { continue }
                    if ($includeExt.Count -gt 0 -and -not (Test-NameMatch -Name ([System.IO.Path]::GetFileName($df)) -Patterns $includeExt)) { continue }
                    $srcRel = $relD
                    if ($mode -eq 'Flat') { $srcRel = [System.IO.Path]::GetFileName($df) }
                    $srcFull = Join-Path $srcNorm $srcRel
                    if (-not [System.IO.File]::Exists($srcFull)) {
                        if (-not $Preview) {
                            try {
                                $dInfo = New-Object System.IO.FileInfo($df)
                                if (($dInfo.Attributes -band [System.IO.FileAttributes]::ReadOnly) -ne 0) {
                                    $dInfo.Attributes = $dInfo.Attributes -band (-bnot [System.IO.FileAttributes]::ReadOnly)
                                }
                                [System.IO.File]::Delete($df)
                                $result.DeletedFiles++
                                Write-JobLog -Ctx $Ctx -Message "Deleted extra file: $relD" -Level 'INFO'
                            }
                            catch { Write-JobLog -Ctx $Ctx -Message "Cannot delete extra file: $df ($($_.Exception.Message))" -Level 'WARN' }
                        }
                        else {
                            $result.DeletedFiles++
                            & $addMsg "DELETE  $relD"
                        }
                    }
                }
                $dDirs = @()
                try { $dDirs = @([System.IO.Directory]::GetDirectories($dd)) } catch { }
                foreach ($sd in $dDirs) { $dStack.Push($sd) }
            }

            # Extra empty folders (deepest first)
            $delDirs = @([System.IO.Directory]::GetDirectories($destNorm, '*', [System.IO.SearchOption]::AllDirectories) |
                Sort-Object { $_.Length } -Descending)
            foreach ($ed in $delDirs) {
                if (Test-JobStop) { break }
                $relE = Get-RelativePathSafe -Root $destNorm -FullName $ed
                if ($excludeDirs.Count -gt 0 -and (Test-AnySegmentMatch -RelativePath $relE -Patterns $excludeDirs)) { continue }
                $srcRelE = $relE
                if ($mode -eq 'Flat') { $srcRelE = [System.IO.Path]::GetFileName($ed) }
                $srcFullE = Join-Path $srcNorm $srcRelE
                if (-not [System.IO.Directory]::Exists($srcFullE)) {
                    try {
                        if ([System.IO.Directory]::GetFileSystemEntries($ed).Length -eq 0) {
                            if (-not $Preview) {
                                [System.IO.Directory]::Delete($ed, $false)
                                $result.DeletedDirs++
                                Write-JobLog -Ctx $Ctx -Message "Deleted extra folder: $relE" -Level 'INFO'
                            }
                            else {
                                $result.DeletedDirs++
                                & $addMsg "RMDIR  $relE"
                            }
                        }
                    }
                    catch { }
                }
            }
        }
        catch {
            Write-JobLog -Ctx $Ctx -Message "Delete-extra phase error: $($_.Exception.Message)" -Level 'WARN'
        }
    }

    $speed.Sw.Stop()
    $speedSecs = $speed.Sw.Elapsed.TotalSeconds
    if ($speedSecs -gt 0.05 -and $result.BytesCopied -gt 0) {
        $result.AverageMBps = [Math]::Round((($result.BytesCopied / 1048576.0) / $speedSecs), 1)
    }

    $result.Finished = Get-Date
    $label = 'done'; if ($Preview) { $label = 'preview' }
    Write-JobLog -Ctx $Ctx -Message ("Copy {0}: files copied={1}, skipped={2}, folders created={3}, deleted={4}, bytes={5}, avg={6} MB/s, ok={7}" -f $label, $result.FilesCopied, $result.FilesSkipped, $result.FoldersCreated, $result.DeletedFiles, $result.BytesCopied, $result.AverageMBps, $result.Success) -Level 'INFO'
    return $result
}

#endregion

#region ---- Cleanup engine ----

function Invoke-CleanupJob {
    <#
    .SYNOPSIS
        Delete backups older than N days (by yyyyMMdd folder name and file LastWriteTime)
    .PARAMETER Side
        'Source' or 'Dest' - the CleanupSource or CleanupDest settings section
    #>
    param(
        $Ctx,
        [ValidateSet('Source','Dest')][string]$Side,
        [bool]$Preview = $false
    )

    $settingNode = 'CleanupSource'
    if ($Side -eq 'Dest') { $settingNode = 'CleanupDest' }
    $cfg = Get-SettingValue $Ctx $settingNode

    $result = [pscustomobject]@{
        Action         = "Cleanup-$Side"
        Started        = Get-Date
        Finished       = $null
        Success        = $true
        Error          = ''
        Days           = [int]$cfg.Days
        FolderDeleted  = 0
        FilesDeleted   = 0
        BytesFreed     = 0
        FolderList     = New-Object System.Collections.ArrayList
        FileList       = New-Object System.Collections.ArrayList
        Messages       = New-Object System.Collections.ArrayList
        DryRun         = $Preview
        Canceled       = $false
    }

    if (-not $cfg.Enabled) {
        $result.Messages.Add('Cleanup is disabled in settings.') | Out-Null
        Write-JobLog -Ctx $Ctx -Message "Cleanup-$Side skipped (disabled)." -Level 'INFO'
        $result.Finished = Get-Date
        return $result
    }

    $root = Get-NormalPath $cfg.Root
    $rootFromCopy = $false
    if ([string]::IsNullOrWhiteSpace($root)) {
        # Empty root = the copy path of this side (destination for CleanupDest, source for CleanupSource)
        $copyKey = 'Copy.Source'
        if ($Side -eq 'Dest') { $copyKey = 'Copy.Destination' }
        $root = Get-NormalPath ([string](Get-SettingValue $Ctx $copyKey))
        $rootFromCopy = $true
    }
    $days = [int]$cfg.Days
    $dateFormat = [string]$cfg.DateFormat
    if ([string]::IsNullOrWhiteSpace($dateFormat)) { $dateFormat = 'yyyyMMdd' }

    if ([string]::IsNullOrWhiteSpace($root) -or -not (Test-Path -LiteralPath $root)) {
        if ($rootFromCopy) {
            # a root derived from the copy path that does not exist (e.g. copy is disabled) is not a run failure
            $msg = "Cleanup-$Side skipped: root path not found: $root"
            $result.Messages.Add($msg) | Out-Null
            Write-JobLog -Ctx $Ctx -Message $msg -Level 'WARN'
            $result.Finished = (Get-Date)
            return $result
        }
        $result.Success = $false
        $result.Error = "Root path not found: $root"
        $result.Messages.Add($result.Error) | Out-Null
        Write-JobLog -Ctx $Ctx -Message $result.Error -Level 'ERROR'
        $result.Finished = (Get-Date)
        return $result
    }
    if ($days -lt 0) {
        $result.Success = $false
        $result.Error = 'Days cannot be negative.'
        $result.Messages.Add($result.Error) | Out-Null
        $result.Finished = (Get-Date)
        return $result
    }

    $cutoff = (Get-Date).Date.AddDays(-$days)
    $rootNorm = $root.TrimEnd('\')
    $excludeFolders = ConvertFrom-WildcardList ([string]$cfg.FoldersExclude)
    $filesSub = [string]$cfg.FilesSubfolder
    $filesExclude = ConvertFrom-WildcardList ([string]$cfg.FilesExclude)

    $fmtRegex = '^\d+'
    if ($dateFormat -eq 'yyyyMMdd') { $fmtRegex = '^\d{8}$' }
    elseif ($dateFormat -eq 'yyyy-MM-dd') { $fmtRegex = '^\d{4}-\d{2}-\d{2}$' }
    elseif ($dateFormat -eq 'yyyy_MM_dd') { $fmtRegex = '^\d{4}_\d{2}_\d{2}$' }

    Write-JobLog -Ctx $Ctx -Message ("Cleanup-$Side start: root={0}, days={1}, preview={2}" -f $root, $days, $Preview) -Level 'INFO'

    # 1) Dated folders
    if ($cfg.DatedFolders) {
        $excludeFull = New-Object System.Collections.ArrayList
        foreach ($ex in $excludeFolders) {
            $cand = Join-Path $rootNorm $ex
            [void]$excludeFull.Add($cand)
            if ([System.IO.Directory]::Exists($cand)) {
                try {
                    foreach ($sd in [System.IO.Directory]::GetDirectories($cand, '*', [System.IO.SearchOption]::AllDirectories)) {
                        [void]$excludeFull.Add($sd)
                    }
                }
                catch { }
            }
        }

        $dirs = @()
        try { $dirs = @([System.IO.Directory]::GetDirectories($rootNorm, '*', [System.IO.SearchOption]::AllDirectories)) } catch { }
        $dirs = @($dirs | Sort-Object { $_.Length } -Descending)

        foreach ($dir in $dirs) {
            if (Test-JobStop) { break }
            $skip = $false
            foreach ($ex in $excludeFull) {
                if ((Test-SamePath $dir $ex) -or (Test-SubPath $ex $dir)) { $skip = $true; break }
            }
            if ($skip) { continue }
            if (-not [System.IO.Directory]::Exists($dir)) { continue }

            $name = [System.IO.Path]::GetFileName($dir)
            if ($name -notmatch $fmtRegex) { continue }

            $folderDate = [datetime]::MinValue
            $parsed = [datetime]::TryParseExact($name, $dateFormat, [System.Globalization.CultureInfo]::InvariantCulture, [System.Globalization.DateTimeStyles]::None, [ref]$folderDate)
            if (-not $parsed) { continue }
            if ($folderDate.Date -ge $cutoff) { continue }

            if ($Preview) {
                $result.FolderDeleted++
                if ($result.FolderList.Count -lt 1000) { [void]$result.FolderList.Add($dir) }
                continue
            }

            try {
                [System.IO.Directory]::Delete($dir, $true)
                $result.FolderDeleted++
                if ($result.FolderList.Count -lt 1000) { [void]$result.FolderList.Add($dir) }
                Write-JobLog -Ctx $Ctx -Message "Deleted dated folder: $dir" -Level 'INFO'
            }
            catch {
                $err1 = $_.Exception.Message
                $ok = $false
                try {
                    Remove-Item -LiteralPath $dir -Recurse -Force -ErrorAction Stop
                    $ok = $true
                }
                catch { }
                if ($ok) {
                    $result.FolderDeleted++
                    if ($result.FolderList.Count -lt 1000) { [void]$result.FolderList.Add($dir) }
                    Write-JobLog -Ctx $Ctx -Message "Deleted dated folder: $dir" -Level 'INFO'
                }
                else {
                    $msg = "Cannot delete folder: $dir ($err1)"
                    $result.Messages.Add($msg) | Out-Null
                    Write-JobLog -Ctx $Ctx -Message $msg -Level 'WARN'
                }
            }
        }
    }

    # 2) Files in the files subfolder (e.g. Archive, or any subfolder)
    if ($cfg.FilesSectionEnabled -and -not [string]::IsNullOrWhiteSpace($filesSub)) {
        $filesRoot = Join-Path $rootNorm $filesSub
        if ([System.IO.Directory]::Exists($filesRoot)) {
            $fileList = @()
            try { $fileList = @([System.IO.Directory]::GetFiles($filesRoot, '*', [System.IO.SearchOption]::AllDirectories)) } catch { }

            foreach ($f in $fileList) {
                if (Test-JobStop) { break }
                try {
                    $fi = New-Object System.IO.FileInfo($f)
                    $relToRoot = Get-RelativePathSafe -Root $rootNorm -FullName $f
                    if ($filesExclude.Count -gt 0 -and (Test-AnySegmentMatch -RelativePath $relToRoot -Patterns $filesExclude)) { continue }

                    $refTime = $fi.LastWriteTime.Date
                    if (-not $cfg.FilesByWriteTime) { $refTime = $fi.CreationTime.Date }
                    if ($refTime -ge $cutoff) { continue }

                    if ($Preview) {
                        $result.FilesDeleted++
                        $result.BytesFreed += $fi.Length
                        if ($result.FileList.Count -lt 1000) { [void]$result.FileList.Add($f) }
                        continue
                    }

                    try {
                        if (($fi.Attributes -band [System.IO.FileAttributes]::ReadOnly) -ne 0) {
                            $fi.Attributes = $fi.Attributes -band (-bnot [System.IO.FileAttributes]::ReadOnly)
                        }
                        [System.IO.File]::Delete($f)
                        $result.FilesDeleted++
                        $result.BytesFreed += $fi.Length
                        if ($result.FileList.Count -lt 1000) { [void]$result.FileList.Add($f) }
                        Write-JobLog -Ctx $Ctx -Message "Deleted old file: $f" -Level 'INFO'
                    }
                    catch {
                        $msg = "Cannot delete file: $f ($($_.Exception.Message))"
                        $result.Messages.Add($msg) | Out-Null
                        Write-JobLog -Ctx $Ctx -Message $msg -Level 'WARN'
                    }
                }
                catch { }
            }
        }
    }

    if ($script:JobCancel -or $script:JobDeadlineReached) {
        $result.Canceled = $true
        $result.Success = $false
        if ([string]::IsNullOrEmpty($result.Error)) {
            if ($script:JobDeadlineReached) { $result.Error = 'Stopped: backup window end time reached.' }
            else { $result.Error = 'Canceled by user.' }
        }
        if ($script:JobDeadlineReached) { Write-JobLog -Ctx $Ctx -Message ("Cleanup-$Side stopped: backup window end time reached.") -Level 'WARN' }
        else { Write-JobLog -Ctx $Ctx -Message ("Cleanup-$Side canceled by user.") -Level 'WARN' }
    }

    $result.Finished = Get-Date
    $label = 'done'; if ($Preview) { $label = 'preview' }
    Write-JobLog -Ctx $Ctx -Message ("Cleanup-{0} {1}: folders={2}, files={3}, freed={4}" -f $Side, $label, $result.FolderDeleted, $result.FilesDeleted, (Format-Bytes $result.BytesFreed)) -Level 'INFO'
    return $result
}

#endregion

#region ---- Backup of settings ----

function Backup-Settings {
    param($Ctx)
    $backupCfg = Get-SettingValue $Ctx 'Backup'
    if (-not $backupCfg.BeforeRun) { return $null }
    if (-not (Test-Path -LiteralPath $Ctx.SettingsFile)) { return $null }

    $dir = Join-Path $Ctx.DataDir 'settings-backups'
    try {
        if (-not (Test-Path -LiteralPath $dir)) { [void](New-Item -ItemType Directory -Path $dir -Force) }
        $name = 'settings-{0:yyyyMMdd-HHmmss}.json' -f (Get-Date)
        $dst = Join-Path $dir $name
        Copy-Item -LiteralPath $Ctx.SettingsFile -Destination $dst -Force
        $keep = [int]$backupCfg.KeepDays
        if ($keep -gt 0) {
            $cut = (Get-Date).AddDays(-$keep)
            Get-ChildItem -LiteralPath $dir -Filter 'settings-*.json' -File -ErrorAction SilentlyContinue |
                Where-Object { $_.LastWriteTime -lt $cut } |
                ForEach-Object { try { Remove-Item -LiteralPath $_.FullName -Force } catch { } }
        }
        return $dst
    }
    catch {
        return $null
    }
}

#endregion

#region ---- Full run ----

function Invoke-FullJob {
    <#
    .SYNOPSIS
        Full run: copy -> cleanup destination -> cleanup source
    .PARAMETER Preview
        Only show in the report; no file/folder is changed.
    #>
    param(
        $Ctx,
        [bool]$Preview = $false,
        [bool]$Force = $false,
        [bool]$EnforceWindow = $false
    )

    $run = [pscustomobject]@{
        Action        = 'FullRun'
        Started       = Get-Date
        Finished      = $null
        Success       = $true
        Error         = ''
        Preview       = $Preview
        Skipped       = $false
        Copy          = $null
        CleanupDest   = $null
        CleanupSource = $null
        Canceled      = $false
    }

    $script:JobCtx = $Ctx
    $script:JobCancel = $false
    $script:JobDeadline = $null
    $script:JobDeadlineReached = $false

    # Allowed run window (start time -> end time), for scheduled runs only.
    # Checking "inside the window" only makes sense for Daily/Weekdays/Weekly; for Once and Multiple
    # the run time is explicit and only the end time (stop during the run) applies.
    if ($EnforceWindow -and -not $Preview) {
        $days = [string](Get-SettingValue $Ctx 'Schedule.Days')
        $checkStart = ([string]::IsNullOrWhiteSpace($days) -or $days -eq 'Daily' -or $days -eq 'Weekdays' -or $days -eq 'Weekly')
        if ($checkStart -and -not (Test-JobInWindow -Ctx $Ctx)) {
            $run.Skipped = $true
            $run.Success = $true
            $run.Finished = Get-Date
            $msg = 'Skipped: outside the allowed backup time window (start/end time).'
            Write-JobLog -Ctx $Ctx -Message $msg -Level 'WARN'
            return $run
        }
        $script:JobDeadline = Get-JobWindowDeadline -Ctx $Ctx
    }

    $lock = $null
    if (-not $Preview) {
        $lock = Enter-JobLock -Ctx $Ctx
        if ($null -eq $lock) {
            $run.Success = $false
            $run.Error = 'Another job is already running (lock is busy).'
            Write-JobLog -Ctx $Ctx -Message $run.Error -Level 'WARN'
            $run.Finished = Get-Date
            return $run
        }
    }

    try {
        if (-not $Preview) { [void](Backup-Settings -Ctx $Ctx) }

        $label = 'RUN'
        if ($Preview) { $label = 'PREVIEW' }
        Write-JobLog -Ctx $Ctx -Message "================ $label started ================" -Level 'INFO'

        # 1) Copy
        $copyRes = Invoke-CopyJob -Ctx $Ctx -Preview $Preview -Force:$Force
        $run.Copy = $copyRes
        if (-not $copyRes.Success) { $run.Success = $false; $run.Error = $copyRes.Error }

        # 2) Cleanup destination (dest)
        if (-not (Test-JobStop)) {
            $cleanDest = Invoke-CleanupJob -Ctx $Ctx -Side 'Dest' -Preview $Preview
            $run.CleanupDest = $cleanDest
            if (-not $cleanDest.Success -and [string]::IsNullOrEmpty($run.Error)) { $run.Success = $false; $run.Error = $cleanDest.Error }
        }

        # 3) Cleanup source (source)
        if (-not (Test-JobStop)) {
            $cleanSrc = Invoke-CleanupJob -Ctx $Ctx -Side 'Source' -Preview $Preview
            $run.CleanupSource = $cleanSrc
            if (-not $cleanSrc.Success -and [string]::IsNullOrEmpty($run.Error)) { $run.Success = $false; $run.Error = $cleanSrc.Error }
        }

        if ($script:JobCancel -or $script:JobDeadlineReached) {
            $run.Canceled = $true
            $run.Success = $false
            if ([string]::IsNullOrEmpty($run.Error)) {
                if ($script:JobDeadlineReached) { $run.Error = 'Stopped: backup window end time reached.' }
                else { $run.Error = 'Canceled by user.' }
            }
        }

        $run.Finished = Get-Date
        $dur = $run.Finished - $run.Started
        if ($run.Canceled) {
            $why = 'by user'
            if ($script:JobDeadlineReached) { $why = 'at end-time' }
            Write-JobLog -Ctx $Ctx -Message ("================ {0} STOPPED ({1}) in {2} ================" -f $label, $why, (Format-Duration $dur)) -Level 'WARN'
        }
        elseif ($run.Success) {
            Write-JobLog -Ctx $Ctx -Message ("================ {0} finished OK in {1} ================" -f $label, (Format-Duration $dur)) -Level 'INFO'
        }
        else {
            Write-JobLog -Ctx $Ctx -Message ("================ {0} finished WITH ERRORS in {1} : {2} ================" -f $label, (Format-Duration $dur), $run.Error) -Level 'ERROR'
        }

        if (-not $Preview) {
            $state = Read-State -Ctx $Ctx
            $state.LastRun = [pscustomobject]@{
                At             = $run.Started.ToString('s')
                Success        = $run.Success
                Canceled       = $run.Canceled
                Preview        = $Preview
                Duration       = (Format-Duration $dur)
                FilesCopied    = [int]$copyRes.FilesCopied
                FilesSkipped   = [int]$copyRes.FilesSkipped
                BytesCopied    = [int]$copyRes.BytesCopied
                DeletedFolders = ([int]$cleanDest.FolderDeleted + [int]$cleanSrc.FolderDeleted)
                DeletedFiles   = ([int]$cleanDest.FilesDeleted + [int]$cleanSrc.FilesDeleted)
                Error          = $run.Error
            }
            Write-State -Ctx $Ctx -State $state
        }
    }
    catch {
        $run.Success = $false
        $run.Error = $_.Exception.Message
        $run.Finished = Get-Date
        try { Write-JobLog -Ctx $Ctx -Message "FATAL: $($_.Exception.Message) at $($_.InvocationInfo.ScriptName):$($_.InvocationInfo.ScriptLineNumber)" -Level 'ERROR' } catch { }
    }
    finally {
        Exit-JobLock -LockHandle $lock -Ctx $Ctx
    }

    return $run
}

#endregion

#region ---- Telegram / Notification ----

function Test-TelegramConfigured {
    param($Ctx)
    $tg = Get-SettingValue $Ctx 'Telegram'
    return ($null -ne $tg -and $tg.Enabled -and -not [string]::IsNullOrWhiteSpace([string]$tg.BotToken) -and -not [string]::IsNullOrWhiteSpace([string]$tg.ChatId))
}

function Send-TelegramMessage {
    param($Ctx, [string]$Text)
    if (-not (Test-TelegramConfigured -Ctx $Ctx)) { return $false }
    $tg = Get-SettingValue $Ctx 'Telegram'
    $token = ([string]$tg.BotToken).Trim()
    $chat = ([string]$tg.ChatId).Trim()
    try {
        $url = "https://api.telegram.org/bot$token/sendMessage"
        $body = @{ chat_id = $chat; text = $Text; disable_web_page_preview = $true }
        $resp = Invoke-RestMethod -Method Post -Uri $url -Body $body -TimeoutSec 30 -ErrorAction Stop
        return [bool]$resp.ok
    }
    catch {
        try { Write-JobLog -Ctx $Ctx -Message "Telegram: $($_.Exception.Message)" -Level 'WARN' } catch { }
        return $false
    }
}

function Build-RunReport {
    <#
    .SYNOPSIS
        Build the run report (text + structured blocks) based on the "Report content" settings.
    #>
    param($Ctx, $Run, [switch]$Test)

    $rep = Get-SettingValue $Ctx 'Report'
    $incSummary = $true
    $incCleanup = $true
    $incErrors  = $true
    $incDetails = $false
    if ($null -ne $rep) {
        $incSummary = ($rep.IncludeSummary -ne $false)
        $incCleanup = ($rep.IncludeCleanup -ne $false)
        $incErrors  = ($rep.IncludeErrors -ne $false)
        $incDetails = ($rep.IncludeDetails -eq $true)
    }

    $now = Get-Date
    $status = 'OK'
    $success = $true
    $errorText = ''
    $duration = ''
    if ($null -ne $Run) {
        $success = [bool]$Run.Success
        $errorText = [string]$Run.Error
        if (-not $success) { $status = 'ERROR' }
        if ($null -ne $Run.Started -and $null -ne $Run.Finished) {
            $duration = Format-Duration ($Run.Finished - $Run.Started)
        }
    }
    if ($Test) { $status = 'TEST' }

    $lines = New-Object System.Collections.ArrayList
    [void]$lines.Add("FolderTwin: $status")
    [void]$lines.Add(("Time: {0:yyyy-MM-dd HH:mm:ss}" -f $now))
    if (-not [string]::IsNullOrEmpty($duration)) { [void]$lines.Add("Duration: $duration") }
    if ($Test) { [void]$lines.Add('Message: test report from FolderTwin') }

    $copyObj = $null
    $cleanupObj = $null
    $detailList = New-Object System.Collections.ArrayList

    if ($null -ne $Run) {
        $c = $Run.Copy
        $d = $Run.CleanupDest
        $s = $Run.CleanupSource

        if ($incSummary -and $null -ne $c) {
            $copyObj = [ordered]@{
                filesCopied    = [int]$c.FilesCopied
                filesSkipped   = [int]$c.FilesSkipped
                foldersCreated = [int]$c.FoldersCreated
                deletedFiles   = [int]$c.DeletedFiles
                deletedFolders = [int]$c.DeletedDirs
                bytesCopied    = [long]$c.BytesCopied
                size           = (Format-Bytes $c.BytesCopied)
                averageMBps    = [double]$c.AverageMBps
            }
            [void]$lines.Add(("Copy: copied={0}, skipped={1}, deleted={2}, size={3}, avg={4} MB/s" -f $c.FilesCopied, $c.FilesSkipped, $c.DeletedFiles, (Format-Bytes $c.BytesCopied), $c.AverageMBps))
        }

        if ($incCleanup) {
            $cleanupObj = [ordered]@{}
            if ($null -ne $d) {
                $cleanupObj['destination'] = [ordered]@{
                    folders    = [int]$d.FolderDeleted
                    files      = [int]$d.FilesDeleted
                    freedBytes = [long]$d.BytesFreed
                    freed      = (Format-Bytes $d.BytesFreed)
                }
                [void]$lines.Add(("Cleanup destination: folders={0}, files={1}, freed={2}" -f $d.FolderDeleted, $d.FilesDeleted, (Format-Bytes $d.BytesFreed)))
            }
            if ($null -ne $s) {
                $cleanupObj['source'] = [ordered]@{
                    folders    = [int]$s.FolderDeleted
                    files      = [int]$s.FilesDeleted
                    freedBytes = [long]$s.BytesFreed
                    freed      = (Format-Bytes $s.BytesFreed)
                }
                [void]$lines.Add(("Cleanup source: folders={0}, files={1}, freed={2}" -f $s.FolderDeleted, $s.FilesDeleted, (Format-Bytes $s.BytesFreed)))
            }
            if ($cleanupObj.Count -eq 0) { $cleanupObj = $null }
        }

        if ($incDetails) {
            $maxDetails = 50
            $srcMessages = New-Object System.Collections.ArrayList
            foreach ($step in @($c, $d, $s)) {
                if ($null -eq $step) { continue }
                if ($null -eq $step.Messages) { continue }
                foreach ($m in @($step.Messages)) {
                    if ($srcMessages.Count -ge $maxDetails) { break }
                    [void]$srcMessages.Add([string]$m)
                }
            }
            foreach ($m in $srcMessages) { [void]$detailList.Add($m) }
            if ($detailList.Count -gt 0) {
                [void]$lines.Add('Details:')
                foreach ($m in $detailList) { [void]$lines.Add("  $m") }
            }
        }
    }

    $errorOut = ''
    if ($incErrors -and -not [string]::IsNullOrWhiteSpace($errorText)) {
        $errorOut = $errorText
        [void]$lines.Add("Error: $errorText")
    }

    return [pscustomobject]@{
        Status   = $status
        Success  = $success
        Time     = $now.ToString('yyyy-MM-dd HH:mm:ss')
        Duration = $duration
        Error    = $errorOut
        Copy     = $copyObj
        Cleanup  = $cleanupObj
        Details  = @($detailList)
        Lines    = @($lines)
    }
}

function ConvertTo-RunReportJson {
    param($Report, [switch]$Test)
    $eventName = 'run-report'
    if ($Test) { $eventName = 'test' }
    $payload = [ordered]@{
        app      = 'FolderTwin'
        event    = $eventName
        status   = [string]$Report.Status
        success  = [bool]$Report.Success
        time     = [string]$Report.Time
        duration = [string]$Report.Duration
        error    = [string]$Report.Error
        message  = (@($Report.Lines) -join "`n")
    }
    if ($null -ne $Report.Copy) { $payload['copy'] = $Report.Copy }
    if ($null -ne $Report.Cleanup) { $payload['cleanup'] = $Report.Cleanup }
    if (@($Report.Details).Count -gt 0) { $payload['details'] = @($Report.Details) }
    return ($payload | ConvertTo-Json -Depth 8)
}

function Test-WebhookConfigured {
    param($Ctx)
    $wh = Get-SettingValue $Ctx 'Webhook'
    return ($null -ne $wh -and [bool]$wh.Enabled -and -not [string]::IsNullOrWhiteSpace([string]$wh.Url))
}

function Send-WebhookMessage {
    param($Ctx, [string]$JsonText, [string]$Kind = 'report')
    if (-not (Test-WebhookConfigured -Ctx $Ctx)) { return $false }
    $wh = Get-SettingValue $Ctx 'Webhook'
    $url = ([string]$wh.Url).Trim()
    try {
        $bytes = [System.Text.Encoding]::UTF8.GetBytes($JsonText)
        [void](Invoke-RestMethod -Method Post -Uri $url -Body $bytes -ContentType 'application/json; charset=utf-8' -TimeoutSec 30 -ErrorAction Stop)
        try { Write-JobLog -Ctx $Ctx -Message "Webhook: $Kind sent." -Level 'INFO' } catch { }
        return $true
    }
    catch {
        try { Write-JobLog -Ctx $Ctx -Message "Webhook ($Kind): $($_.Exception.Message)" -Level 'WARN' } catch { }
        return $false
    }
}

function Send-WebhookTest {
    param($Ctx)
    if (-not (Test-WebhookConfigured -Ctx $Ctx)) { return $false }
    $report = Build-RunReport -Ctx $Ctx -Run $null -Test
    $json = ConvertTo-RunReportJson -Report $report -Test
    return (Send-WebhookMessage -Ctx $Ctx -JsonText $json -Kind 'test')
}

function Send-RunNotification {
    param($Ctx, $Run)
    $notify = Get-SettingValue $Ctx 'Notify'
    if ($null -eq $notify -or -not $notify.Enabled) { return }
    $events = [string]$notify.Events
    $send = $false
    if ($events -eq 'Always') { $send = $true }
    elseif ($events -eq 'Error' -and -not $Run.Success) { $send = $true }
    elseif ($events -eq 'Success' -and $Run.Success) { $send = $true }
    if (-not $send) { return }

    $useTelegram = Test-TelegramConfigured -Ctx $Ctx
    $useWebhook = Test-WebhookConfigured -Ctx $Ctx
    if (-not $useTelegram -and -not $useWebhook) { return }

    $report = Build-RunReport -Ctx $Ctx -Run $Run
    if ($useTelegram) {
        [void](Send-TelegramMessage -Ctx $Ctx -Text (@($report.Lines) -join "`n"))
    }
    if ($useWebhook) {
        $json = ConvertTo-RunReportJson -Report $report
        [void](Send-WebhookMessage -Ctx $Ctx -JsonText $json -Kind 'run-report')
    }
}

#endregion

#region ---- Cli ----

function Invoke-CopyJobCli {
    param([string[]]$ArgsList)

    $appDir = $PSScriptRoot
    $mode = 'run'
    $preview = $false
    $step = 'full'
    $quiet = $false
    $force = $false
    $resultFile = ''
    $notify = $true
    $scheduled = $false

    $i = 0
    while ($i -lt $ArgsList.Count) {
        $a = [string]$ArgsList[$i]
        switch -Regex ($a) {
            '^(?i)--help$|^-h$|^/\?$'          { $mode = 'help' }
            '^(?i)--preview$|^-p$'              { $preview = $true }
            '^(?i)--run$'                      { $mode = 'run' }
            '^(?i)--scheduled$'                 { $scheduled = $true }
            '^(?i)--cleanup-e$|^--cleanup-dest$' { $step = 'cleanup-e' }
            '^(?i)--cleanup-d$|^--cleanup-source$' { $step = 'cleanup-d' }
            '^(?i)--copy$'                      { $step = 'copy' }
            '^(?i)--force$'                     { $force = $true }
            '^(?i)--quiet$'                     { $quiet = $true }
            '^(?i)--no-notify$'                 { $notify = $false }
            '^(?i)--result-file$'               { if ($i + 1 -lt $ArgsList.Count) { $i++; $resultFile = [string]$ArgsList[$i] } }
            default { }
        }
        $i++
    }

    if ($mode -eq 'help') {
        Write-Host ''
        Write-Host 'FolderTwin - CLI'
        Write-Host ''
        Write-Host '  powershell -NoProfile -File job.ps1 [options]'
        Write-Host ''
        Write-Host '  --run              Run the full job (default)'
        Write-Host '  --preview          Show what would be done (no changes)'
        Write-Host '  --copy             Only copy step'
        Write-Host '  --cleanup-e        Only cleanup destination'
        Write-Host '  --cleanup-d        Only cleanup source'
        Write-Host '  --force            Copy all files regardless of timestamps'
        Write-Host '  --quiet            Suppress console output'
        Write-Host '  --scheduled        Run by Task Scheduler (applies start/end time window)'
        Write-Host '  --no-notify        Do not send Telegram / Webhook notifications'
        Write-Host '  --result-file PAT  Write JSON result to PAT'
        Write-Host ''
        return 0
    }

    $ctx = Read-Settings -AppDir $appDir
    $script:JobCtx = $ctx
    [void](Remove-OldLogs -Ctx $ctx)

    if (-not $quiet) {
        Write-Host ''
        Write-Host '  FolderTwin' -ForegroundColor Cyan
        Write-Host "  App: $appDir"
        Write-Host "  $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')"
        Write-Host ''
    }

    $exitCode = 0
    $summary = $null
    try {
        if ($step -eq 'copy') {
            $r = Invoke-CopyJob -Ctx $ctx -Preview $preview -Force:$force
            $summary = [pscustomobject]@{ Action = 'Copy'; Started = $r.Started; Finished = $r.Finished; Success = $r.Success; Error = $r.Error; Preview = $preview; Copy = $r }
            if (-not $quiet) {
                Write-Host ("  Copy: copied={0} skipped={1} created={2} deleted={3} bytes={4} ok={5}" -f $r.FilesCopied, $r.FilesSkipped, $r.FoldersCreated, $r.DeletedFiles, (Format-Bytes $r.BytesCopied), $r.Success)
            }
            if (-not $r.Success) { $exitCode = 1 }
        }
        elseif ($step -eq 'cleanup-e' -or $step -eq 'cleanup-d') {
            $side = 'Dest'; if ($step -eq 'cleanup-d') { $side = 'Source' }
            $r = Invoke-CleanupJob -Ctx $ctx -Side $side -Preview $preview
            $summary = [pscustomobject]@{ Action = "Cleanup-$side"; Started = $r.Started; Finished = $r.Finished; Success = $r.Success; Error = $r.Error; Preview = $preview; Cleanup = $r }
            if (-not $quiet) {
                Write-Host ("  Cleanup {0}: folders={1} files={2} freed={3} ok={4}" -f $side, $r.FolderDeleted, $r.FilesDeleted, (Format-Bytes $r.BytesFreed), $r.Success)
            }
            if (-not $r.Success) { $exitCode = 1 }
        }
        else {
            $r = Invoke-FullJob -Ctx $ctx -Preview $preview -Force:$force -EnforceWindow:$scheduled
            $summary = $r
            if (-not $quiet) {
                if ($r.Skipped) {
                    Write-Host '  Skipped: outside the allowed backup time window.' -ForegroundColor Yellow
                }
                else {
                    $c = $r.Copy; $d = $r.CleanupDest; $s = $r.CleanupSource
                    Write-Host ("  Copy        : copied={0} skipped={1} deleted={2} bytes={3}" -f $c.FilesCopied, $c.FilesSkipped, $c.DeletedFiles, (Format-Bytes $c.BytesCopied))
                    Write-Host ("  Cleanup dest  : folders={0} files={1} freed={2}" -f $d.FolderDeleted, $d.FilesDeleted, (Format-Bytes $d.BytesFreed))
                    Write-Host ("  Cleanup source: folders={0} files={1} freed={2}" -f $s.FolderDeleted, $s.FilesDeleted, (Format-Bytes $s.BytesFreed))
                    if ($r.Preview) { Write-Host '  (preview only - nothing was changed)' -ForegroundColor Yellow }
                    if ($r.Success) { Write-Host '  Result: OK' -ForegroundColor Green } else { Write-Host ("  Result: ERROR - " + $r.Error) -ForegroundColor Red }
                }
            }
            if (-not $r.Success) { $exitCode = 1 }
            if ($notify -and -not $preview -and -not $r.Skipped) { try { Send-RunNotification -Ctx $ctx -Run $r } catch { } }
        }
    }
    catch {
        $exitCode = 2
        $msg = $_.Exception.Message
        if (-not $quiet) { Write-Host ("  FATAL: " + $msg) -ForegroundColor Red }
        $summary = [pscustomobject]@{ Action = $step; Success = $false; Error = $msg; Preview = $preview }
    }

    if (-not [string]::IsNullOrWhiteSpace($resultFile)) {
        try {
            $json = $summary | ConvertTo-Json -Depth 6
            $dir = Split-Path -Parent $resultFile
            if ($dir -and -not (Test-Path -LiteralPath $dir)) { [void](New-Item -ItemType Directory -Path $dir -Force) }
            [System.IO.File]::WriteAllText($resultFile, $json, (New-Object System.Text.UTF8Encoding($true)))
        }
        catch { }
    }

    return $exitCode
}

#endregion

#region ---- Entry guard ----

if ($MyInvocation.InvocationName -ne '.' -and $MyInvocation.MyCommand.Path -and (Split-Path -Leaf $MyInvocation.MyCommand.Path) -ieq 'job.ps1') {
    $code = Invoke-CopyJobCli -ArgsList $args
    exit $code
}

#endregion
