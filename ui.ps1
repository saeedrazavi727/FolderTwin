#Requires -Version 5.1
<#
.SYNOPSIS
    FolderTwin  |  Graphical interface (WinForms)
.DESCRIPTION
    Main window: copy/cleanup settings, schedule (Task Scheduler),
    logs, Telegram notification, preview and real run with stop support.
    This file must be in the same folder as job.ps1 / scheduler.ps1.
#>

$ErrorActionPreference = 'Stop'

Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing

# ---- Startup diagnostic log (helps find why the window did not open) ----
$script:UiDiagFile = ''
function Write-UiDiag {
    param([string]$Message)
    try {
        if ([string]::IsNullOrEmpty($script:UiDiagFile)) { return }
        $dir = Split-Path -Parent $script:UiDiagFile
        if ($dir -and -not (Test-Path -LiteralPath $dir)) { [void](New-Item -ItemType Directory -Path $dir -Force) }
        $line = ('{0:yyyy-MM-dd HH:mm:ss}  {1}' -f (Get-Date), $Message)
        [System.IO.File]::AppendAllText($script:UiDiagFile, $line + "`r`n")
        $fi = New-Object System.IO.FileInfo($script:UiDiagFile)
        if ($fi.Exists -and $fi.Length -gt 65536) {
            $all = [System.IO.File]::ReadAllLines($script:UiDiagFile)
            if ($all.Length -gt 200) { $all = $all[($all.Length - 200)..($all.Length - 1)] }
            [System.IO.File]::WriteAllLines($script:UiDiagFile, $all)
        }
    }
    catch { }
}

# If an unexpected error occurs, show a message instead of closing silently
trap {
    $__errMsg = [string]$_.Exception.Message
    try { Write-UiDiag ("ERROR: " + $__errMsg + " | " + [string]$_) } catch { }
    try {
        [void][System.Windows.Forms.MessageBox]::Show(
            ("FolderTwin: {0}`r`n`r`n{1}" -f $__errMsg, [string]$_),
            'FolderTwin',
            [System.Windows.Forms.MessageBoxButtons]::OK,
            [System.Windows.Forms.MessageBoxIcon]::Error)
    }
    catch { }
    exit 1
}

# TLS 1.2 for the Telegram notification (PowerShell 5.1 defaults to TLS 1.0)
try {
    $__proto = [Net.ServicePointManager]::SecurityProtocol
    if (($__proto -band [Net.SecurityProtocolType]::Tls12) -eq 0) {
        [Net.ServicePointManager]::SecurityProtocol = $__proto -bor [Net.SecurityProtocolType]::Tls12
    }
}
catch { }

$__appDir = $PSScriptRoot
if ([string]::IsNullOrEmpty($__appDir)) { $__appDir = Split-Path -Parent $MyInvocation.MyCommand.Path }
$script:UiDiagFile = Join-Path (Join-Path $__appDir 'data') 'ui-diag.log'
Write-UiDiag ("START ui.ps1 | PS=" + $PSVersionTable.PSVersion.ToString() + " | ApartmentState=" + [System.Threading.Thread]::CurrentThread.GetApartmentState() + " | Dir=" + $__appDir)

# Engine hook variables (job.ps1 is loaded into this scope by dot-sourcing)
$script:JobCtx = $null
$script:JobCancel = $false
$script:JobOnLog = $null
$script:JobOnProgress = $null

foreach ($__file in @('job.ps1', 'scheduler.ps1', 'strings.ps1', 'ui-helpers.ps1', 'ui-bind.ps1', 'ui-form.ps1')) {
    $__path = Join-Path $__appDir $__file
    if (-not (Test-Path -LiteralPath $__path)) {
        throw ("Required file not found: {0}" -f $__path)
    }
    . $__path
}
Write-UiDiag "modules loaded"

#region ---- UI state ----

$script:RestartUi = $false
$script:UiLogFiles = @()
$script:UiLogLines = 0
$script:UiBusyButtonKeys = @(
    'btnSave', 'btnRun', 'btnPreview', 'btnTaskApply', 'btnTaskEnable', 'btnTaskDisable',
    'btnTaskDelete', 'btnTaskRefresh', 'btnSendTest', 'btnWebhookTest', 'btnRefresh', 'btnOpenSettings',
    'btnBrowseSrc', 'btnBrowseDest', 'cmbLang', 'btnAbout'
)

#endregion

#region ---- Small UI helpers ----

function Show-UiMessage {
    param(
        [string]$Text,
        [string]$Icon = 'Information',
        [string]$Buttons = 'OK'
    )
    $mbIcon = [System.Windows.Forms.MessageBoxIcon]::Information
    switch ($Icon) {
        'Warning' { $mbIcon = [System.Windows.Forms.MessageBoxIcon]::Warning }
        'Error' { $mbIcon = [System.Windows.Forms.MessageBoxIcon]::Error }
        'Question' { $mbIcon = [System.Windows.Forms.MessageBoxIcon]::Question }
    }
    $mbButtons = [System.Windows.Forms.MessageBoxButtons]::OK
    if ($Buttons -eq 'YesNo') { $mbButtons = [System.Windows.Forms.MessageBoxButtons]::YesNo }
    elseif ($Buttons -eq 'OKCancel') { $mbButtons = [System.Windows.Forms.MessageBoxButtons]::OKCancel }

    $title = UiT 'msgTitle'
    if (UiIsRtl) {
        $opt = [System.Windows.Forms.MessageBoxOptions]::RtlReading -bor [System.Windows.Forms.MessageBoxOptions]::RightAlign
        return [System.Windows.Forms.MessageBox]::Show($Text, $title, $mbButtons, $mbIcon, [System.Windows.Forms.MessageBoxDefaultButton]::Button1, $opt)
    }
    return [System.Windows.Forms.MessageBox]::Show($Text, $title, $mbButtons, $mbIcon)
}

function Set-UiStatus {
    param([string]$Text, $Color = $null)
    if ($null -eq $script:UiControls) { return }
    if (-not $script:UiControls.ContainsKey('lblStatus')) { return }
    $l = $script:UiControls['lblStatus']
    $l.Text = $Text
    if ($null -ne $Color) { $l.ForeColor = $Color }
}

function Set-UiBusy {
    param([bool]$Busy)
    if ($null -eq $script:UiControls) { return }
    foreach ($k in $script:UiBusyButtonKeys) {
        if ($script:UiControls.ContainsKey($k)) {
            $script:UiControls[$k].Enabled = (-not $Busy)
        }
    }
    if ($script:UiControls.ContainsKey('btnStop')) {
        $script:UiControls['btnStop'].Enabled = $Busy
    }
}

function Invoke-UiBrowseFolder {
    param([string]$TextBoxKey, [string]$TitleText = '')
    if ($null -eq $script:UiControls) { return }
    if (-not $script:UiControls.ContainsKey($TextBoxKey)) { return }
    $box = $script:UiControls[$TextBoxKey]

    $dlg = New-Object System.Windows.Forms.FolderBrowserDialog
    $dlg.ShowNewFolderButton = $true
    if (-not [string]::IsNullOrWhiteSpace($TitleText)) { $dlg.Description = $TitleText }
    $cur = ([string]$box.Text).Trim()
    if ($cur -ne '' -and (Test-Path -LiteralPath $cur)) {
        try { $dlg.SelectedPath = $cur } catch { }
    }

    $dr = $dlg.ShowDialog()
    if ($dr -eq [System.Windows.Forms.DialogResult]::OK) {
        $box.Text = $dlg.SelectedPath
        try { UiSyncAllDriveCombos } catch { }
    }
    try { $dlg.Dispose() } catch { }
}

function Show-UiAbout {
    # About window - app name, description, author and GitHub/LinkedIn links
    $dlg = New-Object System.Windows.Forms.Form
    $dlg.Text = (UiT 'aboutTitle')
    $dlg.FormBorderStyle = [System.Windows.Forms.FormBorderStyle]::FixedDialog
    $dlg.StartPosition = [System.Windows.Forms.FormStartPosition]::CenterParent
    $dlg.MaximizeBox = $false
    $dlg.MinimizeBox = $false
    $dlg.ShowInTaskbar = $false
    $dlg.Font = New-UiFont 9
    $dlg.BackColor = $script:UiColors.Background
    $dlg.ClientSize = New-Object System.Drawing.Size(580, 350)
    if (UiIsRtl) {
        $dlg.RightToLeft = [System.Windows.Forms.RightToLeft]::Yes
        $dlg.RightToLeftLayout = $true
    }
    try {
        $__ico = Join-Path $script:UiCtx.AppDir 'app.ico'
        if (Test-Path -LiteralPath $__ico) { $dlg.Icon = New-Object System.Drawing.Icon($__ico) }
    }
    catch { }

    $tbl = New-Object System.Windows.Forms.TableLayoutPanel
    $tbl.Dock = [System.Windows.Forms.DockStyle]::Fill
    $tbl.BackColor = $script:UiColors.Background
    $tbl.ColumnCount = 1
    $tbl.RowCount = 6
    $tbl.Padding = New-Object System.Windows.Forms.Padding(18, 14, 18, 12)
    [void]$tbl.ColumnStyles.Add((New-Object System.Windows.Forms.ColumnStyle([System.Windows.Forms.SizeType]::Percent, 100)))
    [void]$tbl.RowStyles.Add((New-Object System.Windows.Forms.RowStyle([System.Windows.Forms.SizeType]::AutoSize)))
    [void]$tbl.RowStyles.Add((New-Object System.Windows.Forms.RowStyle([System.Windows.Forms.SizeType]::AutoSize)))
    [void]$tbl.RowStyles.Add((New-Object System.Windows.Forms.RowStyle([System.Windows.Forms.SizeType]::AutoSize)))
    [void]$tbl.RowStyles.Add((New-Object System.Windows.Forms.RowStyle([System.Windows.Forms.SizeType]::AutoSize)))
    [void]$tbl.RowStyles.Add((New-Object System.Windows.Forms.RowStyle([System.Windows.Forms.SizeType]::AutoSize)))
    [void]$tbl.RowStyles.Add((New-Object System.Windows.Forms.RowStyle([System.Windows.Forms.SizeType]::Percent, 100)))

    $lblTitle = New-Object System.Windows.Forms.Label
    $lblTitle.Text = 'FolderTwin'
    $lblTitle.Font = New-UiFont 18 $true
    $lblTitle.ForeColor = $script:UiColors.Accent
    $lblTitle.AutoSize = $true
    $lblTitle.Margin = New-Object System.Windows.Forms.Padding(3, 0, 3, 6)
    $tbl.Controls.Add($lblTitle, 0, 0)

    $lblDesc = New-Object System.Windows.Forms.Label
    $lblDesc.Text = (UiT 'aboutDescription')
    $lblDesc.Font = New-UiFont 9.5
    $lblDesc.ForeColor = $script:UiColors.Text
    $lblDesc.AutoSize = $true
    $lblDesc.MaximumSize = New-Object System.Drawing.Size(510, 0)
    $lblDesc.Margin = New-Object System.Windows.Forms.Padding(3, 4, 3, 10)
    $tbl.Controls.Add($lblDesc, 0, 1)

    $lblAuthor = New-Object System.Windows.Forms.Label
    $lblAuthor.Text = (UiT 'lblAboutAuthor')
    $lblAuthor.Font = New-UiFont 9.5 $true
    $lblAuthor.ForeColor = $script:UiColors.Text
    $lblAuthor.AutoSize = $true
    $lblAuthor.Margin = New-Object System.Windows.Forms.Padding(3, 0, 3, 4)
    $tbl.Controls.Add($lblAuthor, 0, 2)

    $tbl.Controls.Add((New-UiLink -Key 'linkGitHub' -Url 'https://github.com/saeedrazavi727'), 0, 3)
    $tbl.Controls.Add((New-UiLink -Key 'linkLinkedIn' -Url 'https://www.linkedin.com/in/seyed-nouraddin-razavi/'), 0, 4)

    $pnl = New-Object System.Windows.Forms.FlowLayoutPanel
    $pnl.Dock = [System.Windows.Forms.DockStyle]::Fill
    $pnl.FlowDirection = [System.Windows.Forms.FlowDirection]::LeftToRight
    if (UiIsRtl) { $pnl.FlowDirection = [System.Windows.Forms.FlowDirection]::RightToLeft }
    $pnl.BackColor = $script:UiColors.Background
    $pnl.Padding = New-Object System.Windows.Forms.Padding(0, 8, 0, 0)
    $btnClose = New-Object System.Windows.Forms.Button
    $btnClose.Text = (UiT 'btnClose')
    $btnClose.Width = 100
    $btnClose.Height = 32
    $btnClose.Font = New-UiFont 9
    $btnClose.Cursor = [System.Windows.Forms.Cursors]::Hand
    $btnClose.Margin = New-Object System.Windows.Forms.Padding(0)
    Set-UiButtonStyle $btnClose 'Primary'
    $btnClose.Add_Click({ param($s, $e) try { $s.FindForm().Close() } catch { } })
    $pnl.Controls.Add($btnClose)
    $tbl.Controls.Add($pnl, 0, 5)

    $dlg.Controls.Add($tbl)
    $dlg.AcceptButton = $btnClose
    $dlg.CancelButton = $btnClose

    $owner = $null
    try { $owner = $script:UiControls['formMain'] } catch { }
    try {
        if ($null -ne $owner) { [void]$dlg.ShowDialog($owner) }
        else { [void]$dlg.ShowDialog() }
    }
    catch { }
    try { $dlg.Dispose() } catch { }
}

#endregion

#region ---- Run summary ----

function Get-UiResultTotal {
    # Total number of messages in a result (Copy.MessageCount or Messages.Count)
    param($Part)
    if ($null -eq $Part) { return 0 }
    $total = -1
    if ($Part -is [hashtable]) {
        if ($Part.ContainsKey('MessageCount')) { $total = [int]$Part['MessageCount'] }
    }
    else {
        $prop = $Part.PSObject.Properties['MessageCount']
        if ($null -ne $prop) { $total = [int]$prop.Value }
    }
    $count = 0
    if ($null -ne $Part.Messages) { $count = @($Part.Messages).Count }
    if ($total -lt 0) { return $count }
    return $total
}

function Format-UiRunSummary {
    # Text of the full-run summary. IncludeDetails=$false means summary lines only (for MessageBox)
    param($Run, [bool]$IncludeDetails = $true)
    $nl = [Environment]::NewLine
    $lines = New-Object System.Collections.ArrayList
    if ($null -eq $Run) { return '' }

    $c = $Run.Copy
    $d = $Run.CleanupDest
    $s = $Run.CleanupSource

    if ($Run.Preview) {
        [void]$lines.Add((UiT 'sumPreview'))
        if (-not $Run.Success -and -not [string]::IsNullOrWhiteSpace([string]$Run.Error)) {
            [void]$lines.Add([string]$Run.Error)
        }
        if ($null -ne $c) {
            [void]$lines.Add((UiT 'sumCopyPreview').Replace('{0}', [string]$c.FilesCopied).Replace('{1}', [string]$c.FilesSkipped))
        }
        if ($null -ne $d) {
            [void]$lines.Add((UiT 'sumCleanupPreview').Replace('{0}', (UiT 'sideDest')).Replace('{1}', [string]$d.FolderDeleted).Replace('{2}', [string]$d.FilesDeleted).Replace('{3}', (Format-Bytes ([long]$d.BytesFreed))))
        }
        if ($null -ne $s) {
            [void]$lines.Add((UiT 'sumCleanupPreview').Replace('{0}', (UiT 'sideSource')).Replace('{1}', [string]$s.FolderDeleted).Replace('{2}', [string]$s.FilesDeleted).Replace('{3}', (Format-Bytes ([long]$s.BytesFreed))))
        }
        [void]$lines.Add((UiT 'sumPreviewHint'))
    }
    else {
        if ($Run.Success) { [void]$lines.Add((UiT 'sumResultOk')) }
        else { [void]$lines.Add((UiT 'sumResultError')) }
        if ($Run.Canceled) { [void]$lines.Add((UiT 'stStopped')) }
        if (-not [string]::IsNullOrWhiteSpace([string]$Run.Error)) { [void]$lines.Add([string]$Run.Error) }
        if ($null -ne $Run.Started -and $null -ne $Run.Finished) {
            try {
                if ($Run.Finished -ge $Run.Started) {
                    [void]$lines.Add((UiT 'sumDuration').Replace('{0}', (Format-Duration ($Run.Finished - $Run.Started))))
                }
            }
            catch { }
        }
        if ($null -ne $c) {
            [void]$lines.Add((UiT 'sumCopy').Replace('{0}', [string]$c.FilesCopied).Replace('{1}', [string]$c.FilesSkipped).Replace('{2}', [string]$c.FoldersCreated).Replace('{3}', (Format-Bytes ([long]$c.BytesCopied))))
            $extra = [int]$c.DeletedFiles + [int]$c.DeletedDirs
            if ($extra -gt 0) {
                [void]$lines.Add((UiT 'sumExtraDeleted').Replace('{0}', [string]$c.DeletedFiles).Replace('{1}', [string]$c.DeletedDirs))
            }
        }
        if ($null -ne $d) {
            [void]$lines.Add((UiT 'sumCleanup').Replace('{0}', (UiT 'sideDest')).Replace('{1}', [string]$d.FolderDeleted).Replace('{2}', [string]$d.FilesDeleted).Replace('{3}', (Format-Bytes ([long]$d.BytesFreed))))
        }
        if ($null -ne $s) {
            [void]$lines.Add((UiT 'sumCleanup').Replace('{0}', (UiT 'sideSource')).Replace('{1}', [string]$s.FolderDeleted).Replace('{2}', [string]$s.FilesDeleted).Replace('{3}', (Format-Bytes ([long]$s.BytesFreed))))
        }
    }

    if ($IncludeDetails) {
        $details = New-Object System.Collections.ArrayList
        $extraCount = 0
        foreach ($part in @($c, $d, $s)) {
            if ($null -eq $part) { continue }
            $total = Get-UiResultTotal $part
            $added = 0
            if ($null -ne $part.Messages) {
                foreach ($m in $part.Messages) {
                    [void]$details.Add([string]$m)
                    $added++
                }
            }
            if ($total -gt $added) { $extraCount += ($total - $added) }
        }
        if ($details.Count -gt 0) {
            [void]$lines.Add((UiT 'sumDetails'))
            foreach ($x in $details) { [void]$lines.Add($x) }
        }
        if ($extraCount -gt 0) {
            [void]$lines.Add((UiT 'sumMoreLines').Replace('{0}', [string]$extraCount))
        }
    }

    return ($lines -join $nl)
}

function Show-UiRunSummary {
    # Adds the full summary to the output box and returns the short summary
    param($Run)
    $full = Format-UiRunSummary -Run $Run -IncludeDetails $true
    $short = Format-UiRunSummary -Run $Run -IncludeDetails $false

    try {
        if ($script:UiControls.ContainsKey('txtOutput')) {
            $box = $script:UiControls['txtOutput']
            $box.AppendText([Environment]::NewLine + $full + [Environment]::NewLine)
            $box.SelectionStart = $box.TextLength
            $box.ScrollToCaret()
        }
    }
    catch { }
    return $short
}

#endregion

#region ---- Status panels ----

function Update-UiLastRun {
    if ($null -eq $script:UiControls) { return }
    if (-not $script:UiControls.ContainsKey('lblLastRun')) { return }
    $lbl = $script:UiControls['lblLastRun']

    $state = $null
    try { $state = Read-State -Ctx $script:UiCtx } catch { $state = $null }
    $lr = $null
    if ($null -ne $state -and $null -ne $state.LastRun) { $lr = $state.LastRun }

    if ($null -eq $lr) {
        $lbl.Text = (UiT 'lastRunNone')
        $lbl.ForeColor = $script:UiColors.Info
        return
    }

    $atText = [string]$lr.At
    try {
        $dt = [datetime]::Parse($atText)
        $atText = $dt.ToString('yyyy-MM-dd HH:mm')
    }
    catch { }

    $ok = $true
    if ($null -ne $lr.PSObject.Properties['Success']) { $ok = [bool]$lr.Success }
    $isPreview = $false
    if ($null -ne $lr.PSObject.Properties['Preview']) { $isPreview = [bool]$lr.Preview }

    $okText = (UiT 'lastRunOk')
    if (-not $ok) { $okText = (UiT 'lastRunErr') }
    $text = (UiT 'lastRunFmt').Replace('{0}', $atText).Replace('{1}', $okText)
    if ($isPreview) { $text = $text + ' (' + (UiT 'lastRunPreviewTag') + ')' }

    $lbl.Text = $text
    if ($ok) { $lbl.ForeColor = $script:UiColors.Ok }
    else { $lbl.ForeColor = $script:UiColors.Err }
}

function Update-UiTaskInfo {
    if ($null -eq $script:UiControls) { return }
    $name = 'FolderTwin'
    try {
        $n = [string]$script:UiCtx.Settings['Schedule']['TaskName']
        if (-not [string]::IsNullOrWhiteSpace($n)) { $name = $n }
    }
    catch { }

    $info = $null
    try { $info = Get-JobTaskInfo -TaskName $name } catch { $info = $null }

    $c = $script:UiControls
    $keys = @('valTaskState', 'valTaskLastRun', 'valTaskNextRun', 'valTaskLastResult', 'valTaskTriggers')

    if ($null -eq $info) {
        if ($c.ContainsKey('valTaskInstalled')) {
            $c['valTaskInstalled'].Text = (UiT 'msgNoTaskInfo')
            $c['valTaskInstalled'].ForeColor = $script:UiColors.Hint
        }
        foreach ($k in $keys) { if ($c.ContainsKey($k)) { $c[$k].Text = '-' } }
        return
    }

    $exists = [bool]$info['Exists']
    if ($c.ContainsKey('valTaskInstalled')) {
        if ($exists) {
            $c['valTaskInstalled'].Text = (UiT 'taskInstalledYes')
            $c['valTaskInstalled'].ForeColor = $script:UiColors.Ok
        }
        else {
            $c['valTaskInstalled'].Text = (UiT 'taskInstalledNo')
            $c['valTaskInstalled'].ForeColor = $script:UiColors.Err
        }
    }

    if (-not $exists) {
        foreach ($k in $keys) { if ($c.ContainsKey($k)) { $c[$k].Text = '-' } }
        return
    }

    $stateText = [string]$info['State']
    if ([string]::IsNullOrWhiteSpace($stateText)) { $stateText = '-' }

    $lastRunText = [string]$info['LastRunText']
    if ([string]::IsNullOrWhiteSpace($lastRunText)) { $lastRunText = (UiT 'taskNeverRun') }

    $nextRunText = [string]$info['NextRunText']
    if ([string]::IsNullOrWhiteSpace($nextRunText)) { $nextRunText = '-' }

    $lastResultText = [string]$info['LastResultText']
    if ($lastResultText -eq 'never-run') { $lastResultText = (UiT 'taskNeverRun') }
    elseif ([string]::IsNullOrWhiteSpace($lastResultText)) { $lastResultText = (UiT 'taskNoResult') }

    $triggersText = [string]$info['Triggers']
    if ([string]::IsNullOrWhiteSpace($triggersText)) { $triggersText = '-' }

    if ($c.ContainsKey('valTaskState')) { $c['valTaskState'].Text = $stateText }
    if ($c.ContainsKey('valTaskLastRun')) { $c['valTaskLastRun'].Text = $lastRunText }
    if ($c.ContainsKey('valTaskNextRun')) { $c['valTaskNextRun'].Text = $nextRunText }
    if ($c.ContainsKey('valTaskLastResult')) { $c['valTaskLastResult'].Text = $lastResultText }
    if ($c.ContainsKey('valTaskTriggers')) { $c['valTaskTriggers'].Text = $triggersText }
}

function Show-UiLogFile {
    param([int]$Index)
    if ($null -eq $script:UiControls) { return }
    if (-not $script:UiControls.ContainsKey('txtLogView')) { return }
    if ($Index -lt 0 -or $Index -ge $script:UiLogFiles.Count) { return }
    $f = $script:UiLogFiles[$Index]
    $txt = ''
    try { $txt = [System.IO.File]::ReadAllText($f.FullName, [System.Text.Encoding]::UTF8) } catch { $txt = '' }
    $view = $script:UiControls['txtLogView']
    $view.Text = $txt
    try {
        $view.SelectionStart = $view.TextLength
        $view.ScrollToCaret()
    }
    catch { }
}

function Refresh-UiLogList {
    if ($null -eq $script:UiControls) { return }
    if (-not $script:UiControls.ContainsKey('lstLogs')) { return }
    $lst = $script:UiControls['lstLogs']

    $files = @()
    try {
        if (Test-Path -LiteralPath $script:UiCtx.LogDir) {
            $files = @(Get-ChildItem -LiteralPath $script:UiCtx.LogDir -Filter 'job-*.log' -File -ErrorAction SilentlyContinue | Sort-Object Name -Descending)
        }
    }
    catch { $files = @() }
    $script:UiLogFiles = $files

    $lst.BeginUpdate()
    try {
        $lst.Items.Clear()
        foreach ($f in $files) { [void]$lst.Items.Add($f.Name) }
    }
    finally {
        $lst.EndUpdate()
    }

    if ($script:UiControls.ContainsKey('lblLogFile')) {
        $today = ''
        try { $today = Get-LogFilePath -Ctx $script:UiCtx } catch { $today = '' }
        $script:UiControls['lblLogFile'].Text = (UiT 'lblLogFile') + ': ' + $today
    }

    if ($script:UiControls.ContainsKey('txtLogView')) {
        if ($files.Count -eq 0) {
            $script:UiControls['txtLogView'].Text = (UiT 'noLogs')
        }
        elseif ($lst.SelectedIndex -lt 0) {
            $lst.SelectedIndex = 0
        }
        else {
            Show-UiLogFile -Index $lst.SelectedIndex
        }
    }
}

#endregion

#region ---- Job run ----

function Invoke-UiJob {
    param([bool]$Preview = $false)
    if ($script:UiBusy) {
        [void](Show-UiMessage -Text (UiT 'msgRunBusy') -Icon Information)
        return
    }

    $script:JobCancel = $false
    $script:UiLogLines = 0
    $script:UiBusy = $true
    Set-UiBusy $true
    Set-UiStatus -Text (UiT 'stRunning') -Color $script:UiColors.Info

    if ($script:UiControls.ContainsKey('txtOutput')) {
        $script:UiControls['txtOutput'].Clear()
    }

    $script:UiPumpAllowed = $true
    $run = $null
    try {
        try {
            $run = Invoke-FullJob -Ctx $script:UiCtx -Preview $Preview -Force $false
        }
        catch {
            $now = Get-Date
            $run = [pscustomobject]@{
                Action        = 'FullRun'
                Started       = $now
                Finished      = $now
                Success       = $false
                Error         = $_.Exception.Message
                Preview       = $Preview
                Copy          = $null
                CleanupDest   = $null
                CleanupSource = $null
                Canceled      = $false
            }
        }
    }
    finally {
        $script:UiPumpAllowed = $false
        $script:UiBusy = $false
        Set-UiBusy $false
    }

    if (-not $Preview) {
        try { Send-RunNotification -Ctx $script:UiCtx -Run $run } catch { }
        try { [void](Remove-OldLogs -Ctx $script:UiCtx) } catch { }
    }

    [void](Show-UiRunSummary -Run $run)
    try { Update-UiLastRun } catch { }
    try { Refresh-UiLogList } catch { }

    if ($Preview) {
        if ($run.Canceled) { Set-UiStatus -Text (UiT 'stStopped') -Color $script:UiColors.Hint }
        else { Set-UiStatus -Text (UiT 'stReady') -Color $script:UiColors.Info }
    }
    elseif ($run.Canceled) {
        [void](Show-UiMessage -Text (UiT 'msgRunStopped') -Icon Information)
        Set-UiStatus -Text (UiT 'stStopped') -Color $script:UiColors.Hint
    }
    elseif ($run.Success) {
        [void](Show-UiMessage -Text (UiT 'msgRunDone') -Icon Information)
        Set-UiStatus -Text (UiT 'stReady') -Color $script:UiColors.Info
    }
    else {
        [void](Show-UiMessage -Text ((UiT 'msgRunFailed').Replace('{0}', [string]$run.Error)) -Icon Error)
        Set-UiStatus -Text ((UiT 'msgRunFailed').Replace('{0}', [string]$run.Error)) -Color $script:UiColors.Err
    }
}

#endregion

#region ---- Task Scheduler actions ----

function Invoke-UiTaskAction {
    param([string]$Op)
    if ($script:UiBusy) {
        [void](Show-UiMessage -Text (UiT 'msgRunBusy') -Icon Information)
        return
    }
    if ($Op -eq 'Apply') {
        if (-not (UiSaveToDisk)) { return }
    }

    $script:UiBusy = $true
    Set-UiBusy $true
    Set-UiStatus -Text (UiT 'stRunning') -Color $script:UiColors.Info

    $res = $null
    try {
        switch ($Op) {
            'Apply'   { $res = Save-JobSchedule -Ctx $script:UiCtx }
            'Delete'  { $res = Remove-JobSchedule -Ctx $script:UiCtx }
            'Enable'  { $res = Set-JobScheduleEnabled -Ctx $script:UiCtx -Enable $true }
            'Disable' { $res = Set-JobScheduleEnabled -Ctx $script:UiCtx -Enable $false }
        }
    }
    catch {
        $res = @{ Success = $false; Error = $_.Exception.Message; Message = '' }
    }
    finally {
        $script:UiBusy = $false
        Set-UiBusy $false
    }

    $ok = $false
    $err = ''
    if ($null -ne $res) {
        if ($res -is [hashtable]) {
            if ($res.ContainsKey('Success')) { $ok = [bool]$res['Success'] }
            if ($res.ContainsKey('Error')) { $err = [string]$res['Error'] }
        }
        else {
            if ($null -ne $res.PSObject.Properties['Success']) { $ok = [bool]$res.Success }
            if ($null -ne $res.PSObject.Properties['Error']) { $err = [string]$res.Error }
        }
    }
    else {
        $err = 'No response.'
    }

    if ($ok) {
        switch ($Op) {
            'Apply'   { [void](Show-UiMessage -Text (UiT 'msgTaskOk') -Icon Information) }
            'Delete'  { [void](Show-UiMessage -Text (UiT 'msgTaskDeleted') -Icon Information) }
            'Enable'  { [void](Show-UiMessage -Text (UiT 'msgTaskEnabled') -Icon Information) }
            'Disable' { [void](Show-UiMessage -Text (UiT 'msgTaskDisabled') -Icon Information) }
        }
    }
    elseif ($err -like '*UAC cancel*' -or $err -like '*لغو*') {
        [void](Show-UiMessage -Text (UiT 'msgUacCanceled') -Icon Warning)
    }
    else {
        $missing = $false
        if ($Op -eq 'Enable' -or $Op -eq 'Disable') {
            try {
                $tn = [string]$script:UiCtx.Settings['Schedule']['TaskName']
                if ([string]::IsNullOrWhiteSpace($tn)) { $tn = 'FolderTwin' }
                $chk = Get-JobTaskInfo -TaskName $tn
                if ($null -ne $chk -and -not [bool]$chk['Exists']) { $missing = $true }
            }
            catch { }
        }
        if ($missing) {
            [void](Show-UiMessage -Text (UiT 'msgTaskMissing') -Icon Warning)
        }
        elseif ($Op -eq 'Apply' -or $Op -eq 'Delete') {
            [void](Show-UiMessage -Text ((UiT 'msgTaskFail').Replace('{0}', $err)) -Icon Error)
        }
        else {
            [void](Show-UiMessage -Text ((UiT 'msgTaskEnableFail').Replace('{0}', $err)) -Icon Error)
        }
    }

    try { Update-UiTaskInfo } catch { }
    Set-UiStatus -Text (UiT 'stReady') -Color $script:UiColors.Info
}

#endregion

#region ---- Main loop (supports language switch restart) ----

#region ---- DPI awareness ----

# On tight displays (125% / 150%) Windows scales the window itself.
# This used to have Add-Type for SetProcessDPIAware; removed because in-memory C# compilation
# looks suspicious to antivirus products (such as Kaspersky) at startup.

#endregion

#region ---- Single instance ----

# Only one window per Windows session
$script:UiMutex = $null
try {
    $__created = $false
    $script:UiMutex = New-Object System.Threading.Mutex($false, 'Local\FolderTwin-ui', [ref]$__created)
    if (-not $__created) {
        $__owned = $false
        try { $__owned = $script:UiMutex.WaitOne(0) }
        catch [System.Threading.AbandonedMutexException] { $__owned = $true }
        if (-not $__owned) {
            # Read the message language from settings (UiCtx is not built yet)
            try {
                $__s = Read-Settings -AppDir $__appDir
                $__l = ([string]$__s.Settings['Language']).Trim().ToLowerInvariant()
                if ($LangStrings.ContainsKey($__l)) { $script:UiLang = $__l }
            }
            catch { }
            try { Write-UiDiag "single-instance: already running -> message and exit" } catch { }
            [void][System.Windows.Forms.MessageBox]::Show(
                (UiT 'msgAlreadyRunning'), (UiT 'msgTitle'),
                [System.Windows.Forms.MessageBoxButtons]::OK,
                [System.Windows.Forms.MessageBoxIcon]::Information)
            exit 0
        }
    }
}
catch { }

#endregion

[System.Windows.Forms.Application]::EnableVisualStyles()
[System.Windows.Forms.Application]::SetCompatibleTextRenderingDefault($false)

do {
    $script:RestartUi = $false
    $script:UiControls = @{}
    $script:UiDriveGuard = $false
    $script:UiTips = New-Object System.Collections.ArrayList
    $script:UiBusy = $false
    $script:UiClosing = $false
    $script:UiPumpAllowed = $false
    $script:UiLogFiles = @()
    $script:UiLogLines = 0
    $script:JobCancel = $false
    $script:JobOnLog = $null
    $script:JobOnProgress = $null

    $script:UiCtx = Read-Settings -AppDir $__appDir
    $script:UiLang = 'en'
    try {
        $lang = ([string]$script:UiCtx.Settings['Language']).Trim().ToLowerInvariant()
        if ($LangStrings.ContainsKey($lang)) { $script:UiLang = $lang }
    }
    catch { $script:UiLang = 'en' }

    Write-UiDiag "building main form"
    $form = New-UiMainForm
    try {
        $__ico = Join-Path $__appDir 'app.ico'
        if (Test-Path -LiteralPath $__ico) { $form.Icon = New-Object System.Drawing.Icon($__ico) }
    }
    catch { }
    Write-UiDiag "main form built; loading settings into controls"
    UiLoadForm
    Write-UiDiag "settings loaded; showing window"

    # ---- Engine hooks: live log, progress and stop ----
    $script:JobOnLog = {
        param($line, $level)
        try {
            if ($script:UiControls.ContainsKey('txtOutput')) {
                $box = $script:UiControls['txtOutput']
                $box.AppendText([string]$line + "`r`n")
                $script:UiLogLines = [int]$script:UiLogLines + 1
                if (($script:UiLogLines % 10) -eq 0) {
                    $box.SelectionStart = $box.TextLength
                    $box.ScrollToCaret()
                }
            }
        }
        catch { }
        if ($script:UiPumpAllowed -and $script:UiBusy -and -not $script:UiClosing) {
            try { [System.Windows.Forms.Application]::DoEvents() } catch { }
        }
    }
    $script:JobOnProgress = {
        param($msg)
        try {
            if ($script:UiControls.ContainsKey('lblStatus')) {
                $script:UiControls['lblStatus'].Text = (UiT 'stRunning') + ' ' + [string]$msg
            }
        }
        catch { }
        if ($script:UiPumpAllowed -and $script:UiBusy -and -not $script:UiClosing) {
            try { [System.Windows.Forms.Application]::DoEvents() } catch { }
        }
    }

    # ---- Window events ----
    $form.Add_FormClosing({
        param($s, $e)
        try {
            if ($script:UiBusy -and -not $script:RestartUi) {
                $e.Cancel = $true
                [void](Show-UiMessage -Text (UiT 'msgRunBusy') -Icon Information)
                return
            }
            $script:UiClosing = $true
            $script:UiPumpAllowed = $false
        }
        catch { }
    })

    # ---- Top bar buttons ----
    $script:UiControls['btnSave'].Add_Click({
        try {
            if ($script:UiBusy) { return }
            Set-UiStatus -Text (UiT 'stSaving') -Color $script:UiColors.Info
            if (UiSaveToDisk) {
                Set-UiStatus -Text (UiT 'stSaved') -Color $script:UiColors.Ok
                [void](Show-UiMessage -Text (UiT 'msgSavedText') -Icon Information)
            }
            else {
                Set-UiStatus -Text (UiT 'stReady') -Color $script:UiColors.Info
            }
            try { Update-UiLastRun } catch { }
        }
        catch { }
    })

    $script:UiControls['btnRun'].Add_Click({
        try {
            if ($script:UiBusy) { [void](Show-UiMessage -Text (UiT 'msgRunBusy') -Icon Information); return }
            if (-not (UiSaveToDisk)) { return }
            $days = '0'
            try { $days = [string]$script:UiCtx.Settings['CleanupDest']['Days'] } catch { }
            $msg = (UiT 'msgConfirmRun').Replace('%days%', $days)
            $ans = Show-UiMessage -Text $msg -Icon Question -Buttons YesNo
            if ($ans -ne [System.Windows.Forms.DialogResult]::Yes) { return }
            Invoke-UiJob -Preview $false
        }
        catch { }
    })

    $script:UiControls['btnPreview'].Add_Click({
        try {
            if ($script:UiBusy) { [void](Show-UiMessage -Text (UiT 'msgRunBusy') -Icon Information); return }
            if (-not (UiSaveToDisk)) { return }
            Invoke-UiJob -Preview $true
        }
        catch { }
    })

    $script:UiControls['btnStop'].Add_Click({
        try {
            if (-not $script:UiBusy) { return }
            $ans = Show-UiMessage -Text (UiT 'msgStopConfirm') -Icon Question -Buttons YesNo
            if ($ans -ne [System.Windows.Forms.DialogResult]::Yes) { return }
            $script:JobCancel = $true
            Set-UiStatus -Text (UiT 'stStopped') -Color $script:UiColors.Hint
            if ($script:UiControls.ContainsKey('btnStop')) { $script:UiControls['btnStop'].Enabled = $false }
        }
        catch { }
    })

    $script:UiControls['btnExit'].Add_Click({
        try {
            if ($script:UiControls.ContainsKey('formMain')) { $script:UiControls['formMain'].Close() }
        }
        catch { }
    })

    $script:UiControls['btnOpenFolder'].Add_Click({
        try { UiOpenPath $script:UiCtx.AppDir } catch { }
    })

    # ---- Language selection from the drop-down list ----
    $script:UiControls['cmbLang'].Add_SelectionChangeCommitted({
        param($s, $e)
        try {
            if ($script:UiBusy) { return }
            $newLang = (UiGetCombo 'cmbLang')
            if ([string]::IsNullOrEmpty($newLang)) { return }
            if ($newLang -eq $script:UiLang) { return }
            if (-not (UiSaveForm)) {
                UiSetCombo 'cmbLang' $script:UiLang
                return
            }
            $script:UiCtx.Settings['Language'] = $newLang
            try { Save-Settings -Ctx $script:UiCtx }
            catch {
                UiSetCombo 'cmbLang' $script:UiLang
                [void](Show-UiMessage -Text ((UiT 'msgSaveError').Replace('{0}', $_.Exception.Message)) -Icon Error)
                return
            }
            $script:RestartUi = $true
            $script:UiControls['formMain'].Close()
        }
        catch { }
    })

    # ---- About button ----
    $script:UiControls['btnAbout'].Add_Click({
        try { Show-UiAbout } catch { }
    })

    # ---- Copy tab: browse folders ----
    $script:UiControls['btnBrowseSrc'].Add_Click({
        try { Invoke-UiBrowseFolder -TextBoxKey 'txtSource' -TitleText (UiT 'lblSource') } catch { }
    })
    $script:UiControls['btnBrowseDest'].Add_Click({
        try { Invoke-UiBrowseFolder -TextBoxKey 'txtDestination' -TitleText (UiT 'lblDestination') } catch { }
    })

    # ---- Drive selection: change the drive prefix of a path (subpath is kept) ----
    foreach ($__drv in @($script:UiControls.Keys)) {
        $__nm = [string]$__drv
        if ($__nm -like 'cmbDrive*') {
            $__cmb = $script:UiControls[$__nm]
            $__cmb.Add_SelectedIndexChanged({ param($s, $e) try { UiDriveChangedFromSender -Sender $s } catch { } })
            $__cmb.Add_DropDown({ param($s, $e) try { UiDriveDropDownFromSender -Sender $s } catch { } })
        }
    }

    # ---- Schedule tab ----
    $script:UiControls['cmbDays'].Add_SelectedIndexChanged({
        try { UiUpdateDaysVisibility } catch { }
    })

    $script:UiControls['btnTaskApply'].Add_Click({
        try { Invoke-UiTaskAction -Op 'Apply' } catch { }
    })
    $script:UiControls['btnTaskEnable'].Add_Click({
        try { Invoke-UiTaskAction -Op 'Enable' } catch { }
    })
    $script:UiControls['btnTaskDisable'].Add_Click({
        try { Invoke-UiTaskAction -Op 'Disable' } catch { }
    })
    $script:UiControls['btnTaskDelete'].Add_Click({
        try {
            if ($script:UiBusy) { return }
            $ans = Show-UiMessage -Text (UiT 'msgTaskDeleteConfirm') -Icon Question -Buttons YesNo
            if ($ans -ne [System.Windows.Forms.DialogResult]::Yes) { return }
            Invoke-UiTaskAction -Op 'Delete'
        }
        catch { }
    })
    $script:UiControls['btnTaskRefresh'].Add_Click({
        try {
            if ($script:UiBusy) { return }
            Update-UiTaskInfo
        }
        catch { }
    })

    # ---- Logs tab ----
    $script:UiControls['lstLogs'].Add_SelectedIndexChanged({
        try { Show-UiLogFile -Index $script:UiControls['lstLogs'].SelectedIndex } catch { }
    })
    $script:UiControls['btnRefresh'].Add_Click({
        try {
            if ($script:UiBusy) { return }
            Refresh-UiLogList
            try { Update-UiTaskInfo } catch { }
            try { Update-UiLastRun } catch { }
        }
        catch { }
    })
    $script:UiControls['btnOpenLogs'].Add_Click({
        try {
            try { [void](Get-LogFilePath -Ctx $script:UiCtx) } catch { }
            UiOpenPath $script:UiCtx.LogDir
        }
        catch { }
    })
    $script:UiControls['btnOpenSettings'].Add_Click({
        try {
            if (-not (Test-Path -LiteralPath $script:UiCtx.SettingsFile)) {
                try { Save-Settings -Ctx $script:UiCtx } catch { }
            }
            UiOpenPath $script:UiCtx.SettingsFile
        }
        catch { }
    })

    # ---- More settings tab: Telegram ----
    $script:UiControls['btnSendTest'].Add_Click({
        try {
            if ($script:UiBusy) { return }
            if (-not (UiSaveToDisk)) { return }
            if (-not (Test-TelegramConfigured -Ctx $script:UiCtx)) {
                [void](Show-UiMessage -Text (UiT 'msgTestNeedConfig') -Icon Warning)
                return
            }
            Set-UiStatus -Text (UiT 'stRunning') -Color $script:UiColors.Info
            $form = $script:UiControls['formMain']
            try { $form.Cursor = [System.Windows.Forms.Cursors]::WaitCursor } catch { }
            $ok = $false
            try { $ok = Send-TelegramMessage -Ctx $script:UiCtx -Text 'FolderTwin: test message' } catch { $ok = $false }
            try { $form.Cursor = [System.Windows.Forms.Cursors]::Default } catch { }
            if ($ok) { [void](Show-UiMessage -Text (UiT 'msgTestSent') -Icon Information) }
            else { [void](Show-UiMessage -Text (UiT 'msgTestFail') -Icon Warning) }
            Set-UiStatus -Text (UiT 'stReady') -Color $script:UiColors.Info
        }
        catch { }
    })

    # ---- More settings tab: Webhook ----
    $script:UiControls['btnWebhookTest'].Add_Click({
        try {
            if ($script:UiBusy) { return }
            if (-not (UiSaveToDisk)) { return }
            if (-not (Test-WebhookConfigured -Ctx $script:UiCtx)) {
                [void](Show-UiMessage -Text (UiT 'msgWebhookNeedConfig') -Icon Warning)
                return
            }
            Set-UiStatus -Text (UiT 'stRunning') -Color $script:UiColors.Info
            $form = $script:UiControls['formMain']
            try { $form.Cursor = [System.Windows.Forms.Cursors]::WaitCursor } catch { }
            $ok = $false
            try { $ok = Send-WebhookTest -Ctx $script:UiCtx } catch { $ok = $false }
            try { $form.Cursor = [System.Windows.Forms.Cursors]::Default } catch { }
            if ($ok) { [void](Show-UiMessage -Text (UiT 'msgWebhookTestSent') -Icon Information) }
            else { [void](Show-UiMessage -Text (UiT 'msgWebhookTestFail') -Icon Warning) }
            Set-UiStatus -Text (UiT 'stReady') -Color $script:UiColors.Info
        }
        catch { }
    })

    # ---- Load initial state ----
    try { Update-UiLastRun } catch { }
    try { Update-UiTaskInfo } catch { }
    try { Refresh-UiLogList } catch { }

    [void][System.Windows.Forms.Application]::Run($form)
    Write-UiDiag "Application.Run returned"
    try { $form.Dispose() } catch { }
}
while ($script:RestartUi)

Write-UiDiag "exit"

try { [void](Remove-OldLogs -Ctx $script:UiCtx) } catch { }

#endregion
