#region ---- Load / Save settings from the form ----

function ConvertTo-UiInt {
    param($Box, [int]$Default = 0)
    $txt = (UiGetText $Box).Trim()
    $n = 0
    if ([int]::TryParse($txt, [ref]$n)) { return $n }
    return $Default
}

function Test-UiNumber {
    param($Box, [int]$Min, [int]$Max, [bool]$AllowEmpty = $false)
    $txt = (UiGetText $Box).Trim()
    if ($AllowEmpty -and [string]::IsNullOrWhiteSpace($txt)) { return $true }
    $n = 0
    if (-not [int]::TryParse($txt, [ref]$n)) { return $false }
    if ($n -lt $Min -or $n -gt $Max) { return $false }
    return $true
}

function UiIsChecked {
    param([string]$Key)
    if (-not $script:UiControls.ContainsKey($Key)) { return $false }
    return [bool]$script:UiControls[$Key].Checked
}

function UiSetChecked {
    param([string]$Key, $Value)
    if ($script:UiControls.ContainsKey($Key)) { $script:UiControls[$Key].Checked = [bool]$Value }
}

function UiSetCombo {
    param([string]$Key, [string]$Value)
    if ($script:UiControls.ContainsKey($Key)) {
        $c = $script:UiControls[$Key]
        $found = -1
        for ($i = 0; $i -lt $c.Items.Count; $i++) {
            $it = $c.Items[$i]
            $v = $it
            if ($it -is [hashtable]) { $v = $it['Value'] }
            elseif ($null -ne $it.PSObject.Properties['Value']) { $v = $it.Value }
            if ([string]$v -ieq $Value) { $found = $i; break }
        }
        if ($found -ge 0) {
            if ($c.DropDownStyle -eq [System.Windows.Forms.ComboBoxStyle]::DropDownList) { $c.SelectedIndex = $found }
            else {
                if (-not $c.Items.Contains($Value)) { [void]$c.Items.Add($Value) }
                $c.SelectedIndex = $c.Items.IndexOf($Value)
            }
        }
        elseif ($c.DropDownStyle -ne [System.Windows.Forms.ComboBoxStyle]::DropDownList) {
            $c.Text = $Value
        }
    }
}

function UiGetCombo {
    param([string]$Key)
    if (-not $script:UiControls.ContainsKey($Key)) { return '' }
    $c = $script:UiControls[$Key]
    $it = $c.SelectedItem
    if ($null -ne $it) {
        if ($it -is [hashtable]) { return [string]$it['Value'] }
        if ($null -ne $it.PSObject.Properties['Value']) { return [string]$it.Value }
        return [string]$it
    }
    return ([string]$c.Text).Trim()
}

function New-UiCombo {
    param([int]$Width = 240)
    $c = New-Object System.Windows.Forms.ComboBox
    $c.DropDownStyle = [System.Windows.Forms.ComboBoxStyle]::DropDownList
    $c.Width = $Width
    return $c
}

function New-UiNum {
    param([int]$Width = 90, [int]$Min = 0, [int]$Max = 100000)
    $n = New-Object System.Windows.Forms.NumericUpDown
    $n.Width = $Width
    $n.Minimum = $Min
    $n.Maximum = $Max
    $n.Increment = 1
    $n.TextAlign = [System.Windows.Forms.HorizontalAlignment]::Left
    return $n
}

#region ---- Drive selectors ----

# Each pair: drive ComboBox <- path text box
$script:UiDriveBindings = @(
    @{ Combo = 'cmbDriveSrc'; Text = 'txtSource' },
    @{ Combo = 'cmbDriveDest'; Text = 'txtDestination' },
    @{ Combo = 'cmbDriveCleanup_Dest'; Text = 'txtCleanupRoot_Dest' },
    @{ Combo = 'cmbDriveCleanup_Source'; Text = 'txtCleanupRoot_Source' }
)
$script:UiDriveGuard = $false

function Get-UiDriveList {
    # System drive list for the ComboBox: Display = name + label + free space, Value = 'D:\'
    $list = New-Object System.Collections.ArrayList
    try {
        foreach ($dr in [System.IO.DriveInfo]::GetDrives()) {
            if ($null -eq $dr) { continue }
            $name = [string]$dr.Name
            if ([string]::IsNullOrWhiteSpace($name)) { continue }
            $disp = $name
            try {
                $label = [string]$dr.VolumeLabel
                if (-not [string]::IsNullOrWhiteSpace($label)) { $disp = $disp + '  ' + $label.Trim() }
            }
            catch { }
            $kind = ''
            try { $kind = [string]$dr.DriveType } catch { $kind = '' }
            if ($kind -eq 'Fixed' -or $kind -eq 'Removable') {
                try {
                    if ($dr.IsReady) {
                        $totGb = [math]::Round($dr.TotalSize / 1GB, 1)
                        $freeGb = [math]::Round($dr.AvailableFreeSpace / 1GB, 1)
                        $disp = $disp + '  (' + $freeGb + '/' + $totGb + ' GB)'
                    }
                }
                catch { }
            }
            elseif (-not [string]::IsNullOrEmpty($kind)) {
                $disp = $disp + '  [' + $kind + ']'
            }
            [void]$list.Add([pscustomobject]@{ Display = $disp; Value = $name })
        }
    }
    catch { }
    return $list
}

function ConvertTo-UiPathDrive {
    # Moves the path to the given drive and keeps the subpath
    param([string]$Path, [string]$Drive)
    if ([string]::IsNullOrWhiteSpace($Path)) { return $Drive }
    $p = $Path.Trim()
    $root = ''
    try { $root = [System.IO.Path]::GetPathRoot($p) } catch { $root = '' }
    $rest = ''
    if (-not [string]::IsNullOrEmpty($root) -and $p.Length -ge $root.Length) {
        $rest = $p.Substring($root.Length)
    }
    else {
        $rest = $p
    }
    $rest = $rest.TrimStart('\', '/')
    if ([string]::IsNullOrWhiteSpace($rest)) { return $Drive }
    return ($Drive.TrimEnd('\') + '\' + $rest)
}

function Fill-UiDriveCombo {
    # Refill the drive list of a ComboBox (the current selection is kept when possible)
    param([string]$Key)
    if (-not $script:UiControls.ContainsKey($Key)) { return }
    $c = $script:UiControls[$Key]
    $want = ''
    try { $want = UiGetCombo $Key } catch { }
    $was = $script:UiDriveGuard
    $script:UiDriveGuard = $true
    try {
        $c.Items.Clear()
        [void]$c.Items.Add([pscustomobject]@{ Display = (UiT 'driveNone'); Value = '' })
        foreach ($d in @(Get-UiDriveList)) { [void]$c.Items.Add($d) }
        $idx = 0
        if (-not [string]::IsNullOrEmpty($want)) {
            $found = -1
            for ($i = 0; $i -lt $c.Items.Count; $i++) {
                if ([string]$c.Items[$i].Value -ieq $want) { $found = $i; break }
            }
            if ($found -lt 0) {
                [void]$c.Items.Add([pscustomobject]@{ Display = $want; Value = $want })
                $found = $c.Items.Count - 1
            }
            $idx = $found
        }
        $c.SelectedIndex = $idx
    }
    catch { }
    finally { $script:UiDriveGuard = $was }
}

function UiSyncDriveCombo {
    # Sync the drive ComboBox selection with the drive of the path in the text box
    param([string]$ComboKey, [string]$TextKey)
    if (-not $script:UiControls.ContainsKey($ComboKey)) { return }
    if (-not $script:UiControls.ContainsKey($TextKey)) { return }
    $c = $script:UiControls[$ComboKey]
    $p = ([string]$script:UiControls[$TextKey].Text).Trim()
    $root = ''
    try { $root = [System.IO.Path]::GetPathRoot($p) } catch { $root = '' }
    if ($root.Length -eq 2 -and $root.Substring(1) -eq ':') { $root = $root + '\' }
    $was = $script:UiDriveGuard
    $script:UiDriveGuard = $true
    try {
        $idx = 0
        if (-not [string]::IsNullOrEmpty($root)) {
            $found = -1
            for ($i = 0; $i -lt $c.Items.Count; $i++) {
                if ([string]$c.Items[$i].Value -ieq $root) { $found = $i; break }
            }
            if ($found -lt 0 -and $root -match '^[A-Za-z]:\\$') {
                [void]$c.Items.Add([pscustomobject]@{ Display = $root; Value = $root })
                $found = $c.Items.Count - 1
            }
            if ($found -ge 0) { $idx = $found }
        }
        $c.SelectedIndex = $idx
    }
    catch { }
    finally { $script:UiDriveGuard = $was }
}

function UiSyncAllDriveCombos {
    foreach ($b in $script:UiDriveBindings) {
        UiSyncDriveCombo -ComboKey $b.Combo -TextKey $b.Text
    }
}

function UiDriveChanged {
    # User picks a drive: only the drive prefix of the path changes
    param([string]$ComboKey, [string]$TextKey)
    if ($script:UiDriveGuard) { return }
    if (-not $script:UiControls.ContainsKey($ComboKey)) { return }
    if (-not $script:UiControls.ContainsKey($TextKey)) { return }
    $drive = UiGetCombo $ComboKey
    if ([string]::IsNullOrWhiteSpace($drive)) {
        # "(Select drive)" option: the path does not change; the combo returns to the real drive of the path
        UiSyncDriveCombo -ComboKey $ComboKey -TextKey $TextKey
        return
    }
    $box = $script:UiControls[$TextKey]
    $old = ([string]$box.Text).Trim()
    $new = ConvertTo-UiPathDrive -Path $old -Drive $drive
    if ($new -ne $old) {
        $box.Text = $new
        if ($null -ne $box.Tag -and $box.Tag -is [hashtable] -and $box.Tag.ContainsKey('Hint')) { $box.ForeColor = $script:UiColors.Text }
    }
}

function UiDriveChangedFromSender {
    # Shared SelectedIndexChanged handler (by control Name, without capturing the loop variable)
    param($Sender)
    if ($null -eq $Sender) { return }
    $nm = [string]$Sender.Name
    foreach ($b in $script:UiDriveBindings) {
        if ($b.Combo -eq $nm) {
            UiDriveChanged -ComboKey $b.Combo -TextKey $b.Text
            return
        }
    }
}

function UiDriveDropDownFromSender {
    # Before the list opens, re-read the drives (new drive / USB stick, ...) and sync the selection with the path
    param($Sender)
    if ($null -eq $Sender) { return }
    $nm = [string]$Sender.Name
    foreach ($b in $script:UiDriveBindings) {
        if ($b.Combo -eq $nm) {
            UiSyncDriveCombo -ComboKey $b.Combo -TextKey $b.Text
            Fill-UiDriveCombo -Key $b.Combo
            return
        }
    }
}

#endregion

function UiLoadForm {
    # Fill the controls from $script:UiCtx.Settings
    $ctx = $script:UiCtx
    if ($null -eq $ctx) { return }
    $c = $ctx.Settings

    # ---- Copy ----
    $copy = $c['Copy']
    UiSetChecked 'chkCopyEnabled' $copy['Enabled']
    if ($script:UiControls.ContainsKey('txtSource')) { $script:UiControls['txtSource'].Text = [string]$copy['Source'] }
    if ($script:UiControls.ContainsKey('txtDestination')) { $script:UiControls['txtDestination'].Text = [string]$copy['Destination'] }
    UiSetCombo 'cmbMode' ([string]$copy['Mode'])
    UiSetChecked 'chkSkipUnchanged' $copy['SkipUnchanged']
    UiSetChecked 'chkSkipNewer' $copy['SkipNewer']
    UiSetChecked 'chkPreserveTimestamp' $copy['PreserveTimestamp']
    UiSetChecked 'chkDeleteExtra' $copy['DeleteExtra']
    UiSetChecked 'chkExcludeDirs' $copy['ExcludeDirs']
    UiSetChecked 'chkCopyEmptyDirs' $copy['CopyEmptyDirs']
    if ($script:UiControls.ContainsKey('numRetryCount')) { $script:UiControls['numRetryCount'].Value = [decimal][int]$copy['RetryCount'] }
    UiSetChecked 'chkSpeedLimitEnabled' $copy['SpeedLimitEnabled']
    if ($script:UiControls.ContainsKey('numSpeedLimitMBps')) { $script:UiControls['numSpeedLimitMBps'].Value = [decimal][int]$copy['SpeedLimitMBps'] }
    if ($script:UiControls.ContainsKey('txtExcludeNames')) { $script:UiControls['txtExcludeNames'].Text = [string]$copy['ExcludeNames'] }
    if ($script:UiControls.ContainsKey('txtIncludeExtensions')) { $script:UiControls['txtIncludeExtensions'].Text = [string]$copy['IncludeExtensions'] }

    # ---- Cleanup ----
    UiLoadCleanupGroup 'Dest' $c['CleanupDest']
    UiLoadCleanupGroup 'Source' $c['CleanupSource']

    # ---- Schedule ----
    $s = $c['Schedule']
    UiSetChecked 'chkSchedEnabled' $s['Enabled']
    if ($script:UiControls.ContainsKey('txtTime')) { $script:UiControls['txtTime'].Text = [string]$s['Time'] }
    if ($script:UiControls.ContainsKey('txtEndTime')) { UiSetText $script:UiControls['txtEndTime'] ([string]$s['EndTime']) }
    UiSetCombo 'cmbDays' ([string]$s['Days'])
    UiSetCombo 'cmbWeeklyDay' ([string]$s['WeeklyDay'])
    UiSetText $script:UiControls['txtTimesText'] ([string]$s['TimesText'])
    UiSetText $script:UiControls['txtOnceAt'] ([string]$s['OnceAt'])
    UiSetChecked 'chkStartWhenAvailable' $s['StartWhenAvailable']
    UiSetChecked 'chkRunOnlyWhenLoggedOn' $s['RunOnlyWhenLoggedOn']
    if ($script:UiControls.ContainsKey('txtTaskName')) { $script:UiControls['txtTaskName'].Text = [string]$s['TaskName'] }

    # ---- More ----
    $b = $c['Backup']
    UiSetChecked 'chkBackupBeforeRun' $b['BeforeRun']
    if ($script:UiControls.ContainsKey('numBackupKeepDays')) { $script:UiControls['numBackupKeepDays'].Value = [decimal][int]$b['KeepDays'] }
    if ($script:UiControls.ContainsKey('numLogKeepDays')) { $script:UiControls['numLogKeepDays'].Value = [decimal][int]$c['Logging']['KeepDays'] }
    $n = $c['Notify']
    UiSetChecked 'chkNotifyEnabled' $n['Enabled']
    UiSetCombo 'cmbNotifyEvents' ([string]$n['Events'])
    if ($script:UiControls.ContainsKey('txtBotToken')) { $script:UiControls['txtBotToken'].Text = [string]$c['Telegram']['BotToken'] }
    if ($script:UiControls.ContainsKey('txtChatId')) { $script:UiControls['txtChatId'].Text = [string]$c['Telegram']['ChatId'] }
    $w = $c['Webhook']
    UiSetChecked 'chkWebhookEnabled' $w['Enabled']
    if ($script:UiControls.ContainsKey('txtWebhookUrl')) { $script:UiControls['txtWebhookUrl'].Text = [string]$w['Url'] }
    $rep = $c['Report']
    UiSetChecked 'chkReportSummary' $rep['IncludeSummary']
    UiSetChecked 'chkReportCleanup' $rep['IncludeCleanup']
    UiSetChecked 'chkReportErrors' $rep['IncludeErrors']
    UiSetChecked 'chkReportDetails' $rep['IncludeDetails']

    UiSyncAllDriveCombos
    UiUpdateDaysVisibility
}

function UiLoadCleanupGroup {
    param([string]$Side, $cfg)
    $p = 'Dest'
    if ($Side -eq 'Source') { $p = 'Source' }
    UiSetChecked "chkCleanupEnabled_$p" $cfg['Enabled']
    if ($script:UiControls.ContainsKey("txtCleanupRoot_$p")) { $script:UiControls["txtCleanupRoot_$p"].Text = [string]$cfg['Root'] }
    if ($script:UiControls.ContainsKey("numCleanupDays_$p")) { $script:UiControls["numCleanupDays_$p"].Value = [decimal][int]$cfg['Days'] }
    UiSetChecked "chkDatedFolders_$p" $cfg['DatedFolders']
    if ($script:UiControls.ContainsKey("txtFoldersExclude_$p")) { $script:UiControls["txtFoldersExclude_$p"].Text = [string]$cfg['FoldersExclude'] }
    UiSetChecked "chkFilesSectionEnabled_$p" $cfg['FilesSectionEnabled']
    if ($script:UiControls.ContainsKey("txtFilesSubfolder_$p")) { $script:UiControls["txtFilesSubfolder_$p"].Text = [string]$cfg['FilesSubfolder'] }
    UiSetChecked "chkFilesByWriteTime_$p" $cfg['FilesByWriteTime']
    if ($script:UiControls.ContainsKey("txtFilesExclude_$p")) { $script:UiControls["txtFilesExclude_$p"].Text = [string]$cfg['FilesExclude'] }
    UiSetCombo "cmbDateFormat_$p" ([string]$cfg['DateFormat'])
}

function UiSaveForm {
    # Write the form values into the settings (without saving to disk)
    $ctx = $script:UiCtx
    if ($null -eq $ctx) { return $true }
    $c = $ctx.Settings

    if (-not (Test-UiNumber $script:UiControls['numRetryCount'] 0 100)) {
        UiWarnNumber 'numRetryCount'
        return $false
    }
    if (-not (Test-UiNumber $script:UiControls['numSpeedLimitMBps'] 0 100000)) {
        UiWarnNumber 'numSpeedLimitMBps'
        return $false
    }
    if (-not (Test-UiNumber $script:UiControls['numBackupKeepDays'] 0 3650)) {
        UiWarnNumber 'numBackupKeepDays'
        return $false
    }
    if (-not (Test-UiNumber $script:UiControls['numLogKeepDays'] 0 3650)) {
        UiWarnNumber 'numLogKeepDays'
        return $false
    }
    foreach ($p in @('Dest', 'Source')) {
        if (-not (Test-UiNumber $script:UiControls["numCleanupDays_$p"] 0 3650)) {
            UiWarnNumber "numCleanupDays_$p"
            return $false
        }
    }

    # ---- Copy ----
    $copy = $c['Copy']
    $copy['Enabled'] = (UiIsChecked 'chkCopyEnabled')
    $copy['Source'] = ([string]$script:UiControls['txtSource'].Text).Trim()
    $copy['Destination'] = ([string]$script:UiControls['txtDestination'].Text).Trim()
    $copy['Mode'] = (UiGetCombo 'cmbMode')
    $copy['SkipUnchanged'] = (UiIsChecked 'chkSkipUnchanged')
    $copy['SkipNewer'] = (UiIsChecked 'chkSkipNewer')
    $copy['PreserveTimestamp'] = (UiIsChecked 'chkPreserveTimestamp')
    $copy['DeleteExtra'] = (UiIsChecked 'chkDeleteExtra')
    $copy['ExcludeDirs'] = (UiIsChecked 'chkExcludeDirs')
    $copy['CopyEmptyDirs'] = (UiIsChecked 'chkCopyEmptyDirs')
    $copy['RetryCount'] = [int]$script:UiControls['numRetryCount'].Value
    $copy['SpeedLimitEnabled'] = (UiIsChecked 'chkSpeedLimitEnabled')
    $copy['SpeedLimitMBps'] = [int]$script:UiControls['numSpeedLimitMBps'].Value
    $copy['ExcludeNames'] = [string]$script:UiControls['txtExcludeNames'].Text
    $copy['IncludeExtensions'] = [string]$script:UiControls['txtIncludeExtensions'].Text

    # ---- Cleanup ----
    foreach ($p in @('Dest', 'Source')) {
        $node = 'CleanupDest'
        if ($p -eq 'Source') { $node = 'CleanupSource' }
        $cfg = $c[$node]
        $cfg['Enabled'] = (UiIsChecked "chkCleanupEnabled_$p")
        $cfg['Root'] = ([string]$script:UiControls["txtCleanupRoot_$p"].Text).Trim()
        $cfg['Days'] = [int]$script:UiControls["numCleanupDays_$p"].Value
        $cfg['DatedFolders'] = (UiIsChecked "chkDatedFolders_$p")
        $cfg['FoldersExclude'] = [string]$script:UiControls["txtFoldersExclude_$p"].Text
        $cfg['FilesSectionEnabled'] = (UiIsChecked "chkFilesSectionEnabled_$p")
        $cfg['FilesSubfolder'] = ([string]$script:UiControls["txtFilesSubfolder_$p"].Text).Trim()
        $cfg['FilesByWriteTime'] = (UiIsChecked "chkFilesByWriteTime_$p")
        $cfg['FilesExclude'] = [string]$script:UiControls["txtFilesExclude_$p"].Text
        $cfg['DateFormat'] = (UiGetCombo "cmbDateFormat_$p")
    }

    # ---- Schedule ----
    $s = $c['Schedule']
    $s['Enabled'] = (UiIsChecked 'chkSchedEnabled')
    $timeText = ([string]$script:UiControls['txtTime'].Text).Trim()
    if (-not [string]::IsNullOrWhiteSpace($timeText) -and $null -eq (ConvertTo-JobTimeOfDay $timeText)) {
        UiWarnTime 'txtTime'
        return $false
    }
    $s['Time'] = $timeText
    $endText = (UiGetText $script:UiControls['txtEndTime']).Trim()
    if (-not [string]::IsNullOrWhiteSpace($endText) -and $null -eq (ConvertTo-JobTimeOfDay $endText)) {
        UiWarnTime 'txtEndTime'
        return $false
    }
    $s['EndTime'] = $endText
    $s['Days'] = (UiGetCombo 'cmbDays')
    $s['WeeklyDay'] = (UiGetCombo 'cmbWeeklyDay')
    $s['TimesText'] = (UiGetText $script:UiControls['txtTimesText']).Trim()
    $s['OnceAt'] = (UiGetText $script:UiControls['txtOnceAt']).Trim()
    $s['StartWhenAvailable'] = (UiIsChecked 'chkStartWhenAvailable')
    $s['RunOnlyWhenLoggedOn'] = (UiIsChecked 'chkRunOnlyWhenLoggedOn')
    $tn = ([string]$script:UiControls['txtTaskName'].Text).Trim()
    if ([string]::IsNullOrWhiteSpace($tn)) { $tn = 'FolderTwin' }
    $s['TaskName'] = $tn

    # ---- More ----
    $c['Backup']['BeforeRun'] = (UiIsChecked 'chkBackupBeforeRun')
    $c['Backup']['KeepDays'] = [int]$script:UiControls['numBackupKeepDays'].Value
    $c['Logging']['KeepDays'] = [int]$script:UiControls['numLogKeepDays'].Value
    $c['Notify']['Enabled'] = (UiIsChecked 'chkNotifyEnabled')
    $c['Notify']['Events'] = (UiGetCombo 'cmbNotifyEvents')
    $c['Telegram']['BotToken'] = ([string]$script:UiControls['txtBotToken'].Text).Trim()
    $c['Telegram']['ChatId'] = ([string]$script:UiControls['txtChatId'].Text).Trim()
    # Telegram "Send test message" only needs the token and chat id (independent of chkNotifyEnabled)
    $c['Telegram']['Enabled'] = (-not [string]::IsNullOrWhiteSpace([string]$c['Telegram']['BotToken']) -and -not [string]::IsNullOrWhiteSpace([string]$c['Telegram']['ChatId']))

    $c['Webhook']['Enabled'] = (UiIsChecked 'chkWebhookEnabled')
    $c['Webhook']['Url'] = ([string]$script:UiControls['txtWebhookUrl'].Text).Trim()
    $c['Report']['IncludeSummary'] = (UiIsChecked 'chkReportSummary')
    $c['Report']['IncludeCleanup'] = (UiIsChecked 'chkReportCleanup')
    $c['Report']['IncludeErrors'] = (UiIsChecked 'chkReportErrors')
    $c['Report']['IncludeDetails'] = (UiIsChecked 'chkReportDetails')

    return $true
}

function UiWarnNumber {
    param([string]$Key)
    $box = $script:UiControls[$Key]
    $msg = (UiT 'msgInvalidNumber').Replace('{0}', [string]$box.Text)
    [void][System.Windows.Forms.MessageBox]::Show($msg, (UiT 'msgTitle'), [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Warning)
    $box.Focus()
}

function UiWarnTime {
    param([string]$Key)
    $box = $script:UiControls[$Key]
    $msg = (UiT 'msgInvalidTime').Replace('{0}', [string](UiGetText $box))
    [void][System.Windows.Forms.MessageBox]::Show($msg, (UiT 'msgTitle'), [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Warning)
    $box.Focus()
}

function UiSaveToDisk {
    # UiSaveForm + Save-Settings + message
    if (-not (UiSaveForm)) { return $false }
    try {
        Save-Settings -Ctx $script:UiCtx
        return $true
    }
    catch {
        $msg = (UiT 'msgSaveError').Replace('{0}', $_.Exception.Message)
        [void][System.Windows.Forms.MessageBox]::Show($msg, (UiT 'msgTitle'), [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Error)
        return $false
    }
}

function UiUpdateDaysVisibility {
    if (-not $script:UiControls.ContainsKey('cmbDays')) { return }
    $days = UiGetCombo 'cmbDays'
    $showTime = ($days -eq 'Daily' -or $days -eq 'Weekdays' -or $days -eq 'Weekly')
    $showWeek = ($days -eq 'Weekly')
    $showTimes = ($days -eq 'Multiple')
    $showOnce = ($days -eq 'Once')
    if ($script:UiControls.ContainsKey('rowTime')) { $script:UiControls['rowTime'].Visible = $showTime }
    # End time makes sense for every type (stop during a run also applies to Once/Multiple)
    if ($script:UiControls.ContainsKey('rowEndTime')) { $script:UiControls['rowEndTime'].Visible = $true }
    if ($script:UiControls.ContainsKey('rowWeeklyDay')) { $script:UiControls['rowWeeklyDay'].Visible = $showWeek }
    if ($script:UiControls.ContainsKey('rowTimesText')) { $script:UiControls['rowTimesText'].Visible = $showTimes }
    if ($script:UiControls.ContainsKey('rowOnceAt')) { $script:UiControls['rowOnceAt'].Visible = $showOnce }
}

#endregion
