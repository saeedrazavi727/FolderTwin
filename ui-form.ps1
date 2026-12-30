#region ---- Main form construction ----

function New-UiCheckByName {
    # CheckBox with a unique name (for controls that are repeated in two groups)
    param(
        [string]$NameKey,
        [string]$TextKey,
        [string]$TipKey = ''
    )
    $c = New-Object System.Windows.Forms.CheckBox
    $c.Name = $NameKey
    $c.AutoSize = $true
    $c.Text = (UiT $TextKey)
    $script:UiControls[$NameKey] = $c
    if (-not [string]::IsNullOrEmpty($TipKey)) { Add-UiTipTo $c $TipKey }
    return $c
}

function New-UiTextByName {
    # Text box with a unique name, registered in UiControls
    param(
        [string]$NameKey,
        [int]$Width = 300,
        [bool]$Multiline = $false,
        [string]$HintKey = ''
    )
    $t = New-UiText -Width $Width -Multiline $Multiline -HintKey $HintKey
    $t.Name = $NameKey
    $script:UiControls[$NameKey] = $t
    return $t
}

function New-UiValueLabel {
    # Value label (value column in the task status)
    param([string]$NameKey)
    $l = New-UiLabel -Text '-'
    $l.Name = $NameKey
    $script:UiControls[$NameKey] = $l
    return $l
}

function New-UiDriveCombo {
    # Drive ComboBox with a unique name, registered in UiControls
    param([string]$NameKey, [int]$Width = 190, [string]$TipKey = 'tipDrive')
    $c = New-UiCombo $Width
    $c.Name = $NameKey
    $c.DisplayMember = 'Display'
    $c.ValueMember = 'Value'
    $script:UiControls[$NameKey] = $c
    if (-not [string]::IsNullOrEmpty($TipKey)) { Add-UiTipTo $c $TipKey }
    Fill-UiDriveCombo -Key $NameKey
    return $c
}

function Add-UiFieldText {
    # Like Add-UiField but the label text is passed directly (no translation key)
    param($Table, [string]$LabelText, $Control, [string]$TipKey = '')
    $row = $Table.RowCount
    $Table.RowCount = $row + 1
    [void]$Table.RowStyles.Add((New-Object System.Windows.Forms.RowStyle([System.Windows.Forms.SizeType]::AutoSize)))
    $lbl = New-UiLabel -Text $LabelText
    $Table.Controls.Add($lbl, 0, $row)
    $Table.Controls.Add($Control, 1, $row)
    if (-not [string]::IsNullOrEmpty($TipKey)) {
        Add-UiTipTo $lbl $TipKey
        Add-UiTipTo $Control $TipKey
    }
}

function New-UiCleanupGroupBox {
    # Build the "Cleanup" group for the Dest or Source side
    param([string]$Side, [string]$TitleKey)
    $p = $Side
    $g = New-UiGroupBox $TitleKey
    $t = New-UiTable 190
    $g.Controls.Add($t)

    Add-UiSpan $t (New-UiCheckByName "chkCleanupEnabled_$p" 'lblCleanupEnabled')

    $cmbDrive = New-UiDriveCombo -NameKey "cmbDriveCleanup_$p" -Width 180
    $txtRoot = New-UiTextByName -NameKey "txtCleanupRoot_$p" -Width 360
    Add-UiField $t 'lblCleanupRoot' (New-UiInline -Controls @($cmbDrive, $txtRoot))
    $rootHintKey = 'hintCleanupRootDest'
    if ($Side -eq 'Source') { $rootHintKey = 'hintCleanupRootSource' }
    Add-UiSpan $t (New-UiHintLabel $rootHintKey)

    $num = New-UiNum 90 0 3650
    $num.Name = "numCleanupDays_$p"
    $script:UiControls["numCleanupDays_$p"] = $num
    Add-UiField $t 'lblCleanupDays' $num 'tipCleanupDays'
    Add-UiSpan $t (New-UiHintLabel 'hintCleanupDays')

    Add-UiSpan $t (New-UiCheckByName "chkDatedFolders_$p" 'chkDatedFolders' 'tipDatedFolders')

    $txtFoldersEx = New-UiTextByName -NameKey "txtFoldersExclude_$p" -Width 420 -Multiline $true
    $txtFoldersEx.Anchor = [System.Windows.Forms.AnchorStyles]::Left -bor [System.Windows.Forms.AnchorStyles]::Right
    Add-UiField $t 'lblFoldersExclude' $txtFoldersEx 'tipFoldersExclude'

    Add-UiSpan $t (New-UiCheckByName "chkFilesSectionEnabled_$p" 'chkFilesSectionEnabled' 'tipFilesSectionEnabled')
    Add-UiSpan $t (New-UiHintLabel 'hintFilesSection')

    $txtSub = New-UiTextByName -NameKey "txtFilesSubfolder_$p" -Width 240
    Add-UiField $t 'lblFilesSubfolder' $txtSub 'tipFilesSubfolder'

    Add-UiSpan $t (New-UiCheckByName "chkFilesByWriteTime_$p" 'chkFilesByWriteTime' 'tipFilesByWriteTime')

    $txtFilesEx = New-UiTextByName -NameKey "txtFilesExclude_$p" -Width 420 -Multiline $true
    $txtFilesEx.Anchor = [System.Windows.Forms.AnchorStyles]::Left -bor [System.Windows.Forms.AnchorStyles]::Right
    Add-UiField $t 'lblFilesExclude' $txtFilesEx 'tipFilesExclude'

    $cmbFmt = New-UiCombo 200
    New-UiChoices $cmbFmt @(@('dateFmtYmd', 'yyyyMMdd'), @('dateFmtDash', 'yyyy-MM-dd'), @('dateFmtUnder', 'yyyy_MM_dd'))
    $cmbFmt.Name = "cmbDateFormat_$p"
    $script:UiControls["cmbDateFormat_$p"] = $cmbFmt
    Add-UiField $t 'lblDateFormat' $cmbFmt 'tipDateFormat'

    return $g
}

function New-UiMainForm {
    # Build the whole main window and return it. Controls are registered in $script:UiControls.
    $form = New-Object System.Windows.Forms.Form
    $form.Text = 'FolderTwin - ' + (UiT 'appSubtitle')
    $form.StartPosition = [System.Windows.Forms.FormStartPosition]::CenterScreen
    $form.Size = New-Object System.Drawing.Size(1060, 800)
    $form.MinimumSize = New-Object System.Drawing.Size(920, 640)
    $form.Font = New-UiFont 9
    $form.BackColor = $script:UiColors.Background
    $form.KeyPreview = $false
    if (UiIsRtl) {
        $form.RightToLeft = [System.Windows.Forms.RightToLeft]::Yes
        $form.RightToLeftLayout = $true
    }
    else {
        $form.RightToLeft = [System.Windows.Forms.RightToLeft]::No
        $form.RightToLeftLayout = $false
    }
    $script:UiControls['formMain'] = $form

    # ---- Root layout: header | color line | button bar | tabs | output | status ----
    $root = New-Object System.Windows.Forms.TableLayoutPanel
    $root.Dock = [System.Windows.Forms.DockStyle]::Fill
    $root.BackColor = $script:UiColors.Background
    $root.ColumnCount = 1
    $root.RowCount = 6
    [void]$root.ColumnStyles.Add((New-Object System.Windows.Forms.ColumnStyle([System.Windows.Forms.SizeType]::Percent, 100)))
    [void]$root.RowStyles.Add((New-Object System.Windows.Forms.RowStyle([System.Windows.Forms.SizeType]::Absolute, 74)))
    [void]$root.RowStyles.Add((New-Object System.Windows.Forms.RowStyle([System.Windows.Forms.SizeType]::Absolute, 3)))
    [void]$root.RowStyles.Add((New-Object System.Windows.Forms.RowStyle([System.Windows.Forms.SizeType]::AutoSize)))
    [void]$root.RowStyles.Add((New-Object System.Windows.Forms.RowStyle([System.Windows.Forms.SizeType]::Percent, 100)))
    [void]$root.RowStyles.Add((New-Object System.Windows.Forms.RowStyle([System.Windows.Forms.SizeType]::Absolute, 190)))
    [void]$root.RowStyles.Add((New-Object System.Windows.Forms.RowStyle([System.Windows.Forms.SizeType]::AutoSize)))
    $form.Controls.Add($root)

    # ---- Header: app name + short description on a dark background ----
    $hdr = New-Object System.Windows.Forms.TableLayoutPanel
    $hdr.Dock = [System.Windows.Forms.DockStyle]::Fill
    $hdr.BackColor = $script:UiColors.HeaderBg
    $hdr.Margin = New-Object System.Windows.Forms.Padding(0)
    $hdr.Padding = New-Object System.Windows.Forms.Padding(16, 8, 16, 6)
    $hdr.ColumnCount = 1
    $hdr.RowCount = 2
    [void]$hdr.ColumnStyles.Add((New-Object System.Windows.Forms.ColumnStyle([System.Windows.Forms.SizeType]::Percent, 100)))
    [void]$hdr.RowStyles.Add((New-Object System.Windows.Forms.RowStyle([System.Windows.Forms.SizeType]::AutoSize)))
    [void]$hdr.RowStyles.Add((New-Object System.Windows.Forms.RowStyle([System.Windows.Forms.SizeType]::AutoSize)))

    $hdrTitle = New-Object System.Windows.Forms.Label
    $hdrTitle.Text = 'FolderTwin'
    $hdrTitle.Font = New-UiFont 16 $true
    $hdrTitle.ForeColor = $script:UiColors.HeaderText
    $hdrTitle.BackColor = $script:UiColors.HeaderBg
    $hdrTitle.AutoSize = $true
    $hdrTitle.Margin = New-Object System.Windows.Forms.Padding(0)

    $hdrSub = New-Object System.Windows.Forms.Label
    $hdrSub.Text = (UiT 'appSubtitle')
    $hdrSub.Font = New-UiFont 9
    $hdrSub.ForeColor = $script:UiColors.HeaderSub
    $hdrSub.BackColor = $script:UiColors.HeaderBg
    $hdrSub.AutoSize = $true
    $hdrSub.Margin = New-Object System.Windows.Forms.Padding(0, 2, 0, 0)

    $hdr.Controls.Add($hdrTitle, 0, 0)
    $hdr.Controls.Add($hdrSub, 0, 1)
    $root.Controls.Add($hdr, 0, 0)

    # Thin colored line under the header
    $strip = New-Object System.Windows.Forms.Panel
    $strip.Dock = [System.Windows.Forms.DockStyle]::Fill
    $strip.BackColor = $script:UiColors.Accent
    $strip.Margin = New-Object System.Windows.Forms.Padding(0)
    $root.Controls.Add($strip, 0, 1)

    # ---- Top bar ----
    $bar = New-Object System.Windows.Forms.FlowLayoutPanel
    $bar.Dock = [System.Windows.Forms.DockStyle]::Fill
    $bar.BackColor = $script:UiColors.Surface
    $bar.AutoSize = $true
    $bar.AutoSizeMode = [System.Windows.Forms.AutoSizeMode]::GrowAndShrink
    $bar.WrapContents = $true
    $bar.Padding = New-Object System.Windows.Forms.Padding(8, 8, 8, 8)
    $bar.Margin = New-Object System.Windows.Forms.Padding(0)

    $btnSave = New-UiButton -Key 'btnSave' -Width 122 -TipKey 'tipSave' -Glyph 'save'
    $btnRun = New-UiButton -Key 'btnRun' -Width 122 -TipKey 'tipRun' -Style 'Primary' -Glyph 'run'
    $btnPreview = New-UiButton -Key 'btnPreview' -Width 116 -TipKey 'tipPreview' -Glyph 'preview'
    $btnStop = New-UiButton -Key 'btnStop' -Width 104 -TipKey 'tipStop' -Style 'Danger' -Glyph 'stop'
    $btnExit = New-UiButton -Key 'btnExit' -Width 96 -Glyph 'exit'
    $btnOpenFolder = New-UiButton -Key 'btnOpenFolder' -Width 124 -TipKey 'tipOpenFolder' -Style 'Ghost' -Glyph 'folder'
    $btnAbout = New-UiButton -Key 'btnAbout' -Width 104 -TipKey 'tipAbout' -Style 'Ghost' -Glyph 'about'
    $btnStop.Enabled = $false

    # Language selection from the drop-down list (default language: English)
    $cmbLang = New-UiCombo 130
    $cmbLang.Name = 'cmbLang'
    $cmbLang.Font = New-UiFont 9
    $cmbLang.Margin = New-Object System.Windows.Forms.Padding(0, 4, 8, 0)
    New-UiChoices $cmbLang @(@('langFa', 'fa'), @('langEn', 'en'), @('langDe', 'de'))
    $script:UiControls['cmbLang'] = $cmbLang
    UiSetCombo 'cmbLang' $script:UiLang
    $tipLang = New-UiTip 'tipLanguage'
    $tipLang.SetToolTip($cmbLang, (UiT 'tipLanguage'))

    foreach ($b in @($btnSave, $btnRun, $btnPreview, $btnStop, $btnExit, $btnOpenFolder, $btnAbout, $cmbLang)) { $bar.Controls.Add($b) }
    $root.Controls.Add($bar, 0, 2)

    # ---- Tabs ----
    $tabs = New-Object System.Windows.Forms.TabControl
    $tabs.Dock = [System.Windows.Forms.DockStyle]::Fill
    $tabs.Font = New-UiFont 9.5 $true
    $tabs.Padding = New-Object System.Drawing.Point(16, 6)
    $tabs.SizeMode = [System.Windows.Forms.TabSizeMode]::Normal
    $tabs.ItemSize = New-Object System.Drawing.Size(130, 30)
    $script:UiControls['tabs'] = $tabs

    # Vector icons for the tabs (matching the button icons)
    $tabIcons = New-Object System.Windows.Forms.ImageList
    $tabIcons.ImageSize = New-Object System.Drawing.Size(16, 16)
    $tabIcons.ColorDepth = [System.Windows.Forms.ColorDepth]::Depth32Bit
    foreach ($gn in @('copy', 'cleanup', 'clock', 'list', 'settings')) {
        [void]$tabIcons.Images.Add((New-UiGlyph -Name $gn -Size 16))
    }
    $tabs.ImageList = $tabIcons

    # ================= Copy tab =================
    $pg = New-UiPage 'tabCopy'
    $pg.ImageIndex = 0
    $pt = $pg.Tag

    $g1 = New-UiGroupBox
    $t1 = New-UiTable 190
    $g1.Controls.Add($t1)

    Add-UiSpan $t1 (New-UiCheck 'chkCopyEnabled')

    $cmbDriveSrc = New-UiDriveCombo -NameKey 'cmbDriveSrc'
    $txtSource = New-UiTextByName -NameKey 'txtSource' -Width 380
    $brSrc = New-UiButton -Key 'btnBrowse' -Width 84 -Height 26
    $script:UiControls['btnBrowseSrc'] = $brSrc
    Add-UiField $t1 'lblSource' (New-UiInline -Controls @($cmbDriveSrc, $txtSource, $brSrc))

    $cmbDriveDst = New-UiDriveCombo -NameKey 'cmbDriveDest'
    $txtDestination = New-UiTextByName -NameKey 'txtDestination' -Width 380
    $brDst = New-UiButton -Key 'btnBrowse' -Width 84 -Height 26
    $script:UiControls['btnBrowseDest'] = $brDst
    Add-UiField $t1 'lblDestination' (New-UiInline -Controls @($cmbDriveDst, $txtDestination, $brDst))

    $cmbMode = New-UiCombo 240
    New-UiChoices $cmbMode @(@('modeRelative', 'Relative'), @('modeFlat', 'Flat'), @('modeContents', 'Contents'))
    $cmbMode.Name = 'cmbMode'
    $script:UiControls['cmbMode'] = $cmbMode
    Add-UiField $t1 'lblMode' $cmbMode 'tipMode'

    Add-UiBlock $pt $g1

    $g2 = New-UiGroupBox 'grpCopyAdvanced'
    $t2 = New-UiTable 190
    $g2.Controls.Add($t2)

    Add-UiSpan $t2 (New-UiCheck 'chkSkipUnchanged' 'tipSkipUnchanged')
    Add-UiSpan $t2 (New-UiCheck 'chkSkipNewer' 'tipSkipNewer')
    Add-UiSpan $t2 (New-UiCheck 'chkPreserveTimestamp' 'tipPreserveTimestamp')
    Add-UiSpan $t2 (New-UiCheck 'chkDeleteExtra' 'tipDeleteExtra')
    Add-UiSpan $t2 (New-UiCheck 'chkExcludeDirs' 'tipExcludeDirs')
    Add-UiSpan $t2 (New-UiCheck 'chkCopyEmptyDirs' 'tipCopyEmptyDirs')

    $numRetry = New-UiNum 90 0 100
    $numRetry.Name = 'numRetryCount'
    $script:UiControls['numRetryCount'] = $numRetry
    Add-UiField $t2 'lblRetryCount' $numRetry 'tipRetryCount'

    Add-UiSpan $t2 (New-UiCheck 'chkSpeedLimitEnabled' 'tipSpeedLimitEnabled')

    $numSpeed = New-UiNum 90 0 100000
    $numSpeed.Name = 'numSpeedLimitMBps'
    $script:UiControls['numSpeedLimitMBps'] = $numSpeed
    Add-UiField $t2 'lblSpeedLimitMBps' $numSpeed 'tipSpeedLimitMBps'
    Add-UiSpan $t2 (New-UiHintLabel 'hintSpeedLimit')

    $tbEx = New-UiTextByName -NameKey 'txtExcludeNames' -Width 420 -Multiline $true
    $tbEx.Anchor = [System.Windows.Forms.AnchorStyles]::Left -bor [System.Windows.Forms.AnchorStyles]::Right
    Add-UiField $t2 'lblExcludeNames' $tbEx 'tipExcludeNames'
    Add-UiSpan $t2 (New-UiHintLabel 'hintExcludeNames')

    $tbInc = New-UiTextByName -NameKey 'txtIncludeExtensions' -Width 420 -Multiline $true
    $tbInc.Anchor = [System.Windows.Forms.AnchorStyles]::Left -bor [System.Windows.Forms.AnchorStyles]::Right
    Add-UiField $t2 'lblIncludeExtensions' $tbInc 'tipIncludeExtensions'
    Add-UiSpan $t2 (New-UiHintLabel 'hintIncludeExtensions')

    Add-UiBlock $pt $g2
    $tabs.TabPages.Add($pg)

    # ================= Cleanup tab =================
    $pg = New-UiPage 'tabCleanup'
    $pg.ImageIndex = 1
    $pt = $pg.Tag
    Add-UiBlock $pt (New-UiCleanupGroupBox -Side 'Dest' -TitleKey 'grpCleanupDest')
    Add-UiBlock $pt (New-UiCleanupGroupBox -Side 'Source' -TitleKey 'grpCleanupSource')
    $tabs.TabPages.Add($pg)

    # ================= Schedule tab =================
    $pg = New-UiPage 'tabSchedule'
    $pg.ImageIndex = 2
    $pt = $pg.Tag

    $g1 = New-UiGroupBox
    $t1 = New-UiTable 190
    $g1.Controls.Add($t1)

    Add-UiSpan $t1 (New-UiCheck 'chkSchedEnabled' 'tipSchedEnabled')

    $cmbDays = New-UiCombo 240
    New-UiChoices $cmbDays @(
        @('daysDaily', 'Daily'),
        @('daysWeekdays', 'Weekdays'),
        @('daysWeekly', 'Weekly'),
        @('daysOnce', 'Once'),
        @('daysMultiple', 'Multiple')
    )
    $cmbDays.Name = 'cmbDays'
    $script:UiControls['cmbDays'] = $cmbDays
    Add-UiField $t1 'lblRepeat' $cmbDays

    # Time row (for Daily / Weekdays / Weekly)
    $rowTime = New-UiTable 190
    $txtTime = New-UiTextByName -NameKey 'txtTime' -Width 120
    [void](Add-UiField $rowTime 'lblTime' $txtTime 'tipTime')
    $script:UiControls['rowTime'] = $rowTime
    Add-UiSpan $t1 $rowTime

    # End-time row of the backup window (empty = no limit)
    $rowEnd = New-UiTable 190
    $txtEndTime = New-UiTextByName -NameKey 'txtEndTime' -Width 200 -HintKey 'hintEndTime'
    [void](Add-UiField $rowEnd 'lblEndTime' $txtEndTime 'tipEndTime')
    $script:UiControls['rowEndTime'] = $rowEnd
    Add-UiSpan $t1 $rowEnd

    # Weekday row (for Weekly)
    $rowWeek = New-UiTable 190
    $cmbWeek = New-UiCombo 180
    New-UiChoices $cmbWeek @(
        @('wdSat', 'Saturday'),
        @('wdSun', 'Sunday'),
        @('wdMon', 'Monday'),
        @('wdTue', 'Tuesday'),
        @('wdWed', 'Wednesday'),
        @('wdThu', 'Thursday'),
        @('wdFri', 'Friday')
    )
    $cmbWeek.Name = 'cmbWeeklyDay'
    $script:UiControls['cmbWeeklyDay'] = $cmbWeek
    [void](Add-UiField $rowWeek 'lblWeeklyDay' $cmbWeek 'tipWeeklyDay')
    $script:UiControls['rowWeeklyDay'] = $rowWeek
    Add-UiSpan $t1 $rowWeek

    # Multiple-times row (for Multiple)
    $rowTimes = New-UiTable 190
    $txtTimes = New-UiTextByName -NameKey 'txtTimesText' -Width 320 -HintKey 'hintTimesText'
    [void](Add-UiField $rowTimes 'lblTimesText' $txtTimes 'tipTimesText')
    $script:UiControls['rowTimesText'] = $rowTimes
    Add-UiSpan $t1 $rowTimes

    # Run-once row (for Once)
    $rowOnce = New-UiTable 190
    $txtOnce = New-UiTextByName -NameKey 'txtOnceAt' -Width 220 -HintKey 'hintOnceAt'
    [void](Add-UiField $rowOnce 'lblOnceAt' $txtOnce 'tipOnceAt')
    $script:UiControls['rowOnceAt'] = $rowOnce
    Add-UiSpan $t1 $rowOnce

    Add-UiSpan $t1 (New-UiCheck 'chkStartWhenAvailable' 'tipStartWhenAvailable')
    Add-UiSpan $t1 (New-UiCheck 'chkRunOnlyWhenLoggedOn' 'tipRunOnlyWhenLoggedOn')

    $txtTaskName = New-UiTextByName -NameKey 'txtTaskName' -Width 280
    Add-UiField $t1 'lblTaskName' $txtTaskName 'tipTaskName'

    Add-UiBlock $pt $g1

    $g3 = New-UiGroupBox 'grpTaskStatus'
    $t3 = New-UiTable 190
    $g3.Controls.Add($t3)

    Add-UiField $t3 'lblTaskInstalled' (New-UiValueLabel 'valTaskInstalled')
    Add-UiField $t3 'lblTaskState' (New-UiValueLabel 'valTaskState')
    Add-UiField $t3 'lblTaskLastRun' (New-UiValueLabel 'valTaskLastRun')
    Add-UiField $t3 'lblTaskNextRun' (New-UiValueLabel 'valTaskNextRun')
    Add-UiField $t3 'lblTaskLastResult' (New-UiValueLabel 'valTaskLastResult')
    Add-UiField $t3 'lblTaskTriggers' (New-UiValueLabel 'valTaskTriggers')

    $btnTaskApply = New-UiButton -Key 'btnTaskApply' -Width 170 -TipKey 'tipTaskApply' -Style 'Primary'
    $btnTaskEnable = New-UiButton -Key 'btnTaskEnable' -Width 130
    $btnTaskDisable = New-UiButton -Key 'btnTaskDisable' -Width 130
    $btnTaskDelete = New-UiButton -Key 'btnTaskDelete' -Width 110 -TipKey 'tipTaskDelete' -Style 'Danger'
    $btnTaskRefresh = New-UiButton -Key 'btnTaskRefresh' -Width 130
    Add-UiSpan $t3 (New-UiInline -Controls @($btnTaskApply, $btnTaskEnable, $btnTaskDisable, $btnTaskDelete, $btnTaskRefresh))
    Add-UiSpan $t3 (New-UiHintLabel 'noteScheduleAdmin')

    Add-UiBlock $pt $g3
    $tabs.TabPages.Add($pg)

    # ================= Logs tab =================
    $pg = New-UiPage 'tabLogs'
    $pg.ImageIndex = 3
    $pt = $pg.Tag

    Add-UiBlock $pt (New-UiLabel -Key 'lblLogFile' -Bold $true)

    $lstLogs = New-Object System.Windows.Forms.ListBox
    $lstLogs.Dock = [System.Windows.Forms.DockStyle]::Fill
    $lstLogs.Height = 130
    $lstLogs.IntegralHeight = $false
    $lstLogs.HorizontalScrollbar = $true
    $lstLogs.BackColor = $script:UiColors.SurfaceAlt
    $lstLogs.ForeColor = $script:UiColors.Text
    $lstLogs.BorderStyle = [System.Windows.Forms.BorderStyle]::FixedSingle
    $lstLogs.Name = 'lstLogs'
    $script:UiControls['lstLogs'] = $lstLogs
    Add-UiBlock $pt $lstLogs

    $btnRefresh = New-UiButton -Key 'btnRefresh' -Width 120
    $btnOpenLogs = New-UiButton -Key 'btnOpenLogs' -Width 160
    $btnOpenSettings = New-UiButton -Key 'btnOpenSettings' -Width 160
    Add-UiBlock $pt (New-UiInline -Controls @($btnRefresh, $btnOpenLogs, $btnOpenSettings))

    $txtLogView = New-Object System.Windows.Forms.TextBox
    $txtLogView.Name = 'txtLogView'
    $txtLogView.Multiline = $true
    $txtLogView.ReadOnly = $true
    $txtLogView.WordWrap = $false
    $txtLogView.ScrollBars = [System.Windows.Forms.ScrollBars]::Both
    $txtLogView.Dock = [System.Windows.Forms.DockStyle]::Fill
    $txtLogView.Height = 320
    $txtLogView.Font = New-Object System.Drawing.Font('Consolas', 9)
    $txtLogView.BackColor = $script:UiColors.SurfaceAlt
    $txtLogView.ForeColor = $script:UiColors.Text
    $txtLogView.BorderStyle = [System.Windows.Forms.BorderStyle]::FixedSingle
    $txtLogView.RightToLeft = [System.Windows.Forms.RightToLeft]::No
    $script:UiControls['txtLogView'] = $txtLogView
    Add-UiBlock $pt $txtLogView

    $tabs.TabPages.Add($pg)

    # ================= More settings tab =================
    $pg = New-UiPage 'tabMore'
    $pg.ImageIndex = 4
    $pt = $pg.Tag

    $g1 = New-UiGroupBox 'grpBackup'
    $t1 = New-UiTable 190
    $g1.Controls.Add($t1)
    Add-UiSpan $t1 (New-UiCheck 'chkBackupBeforeRun' 'tipBackupBeforeRun')
    $numBackup = New-UiNum 90 0 3650
    $numBackup.Name = 'numBackupKeepDays'
    $script:UiControls['numBackupKeepDays'] = $numBackup
    Add-UiField $t1 'lblBackupKeepDays' $numBackup
    Add-UiBlock $pt $g1

    $g2 = New-UiGroupBox 'grpLogging'
    $t2 = New-UiTable 190
    $g2.Controls.Add($t2)
    $numLogs = New-UiNum 90 0 3650
    $numLogs.Name = 'numLogKeepDays'
    $script:UiControls['numLogKeepDays'] = $numLogs
    Add-UiField $t2 'lblLogKeepDays' $numLogs 'tipLogKeepDays'
    Add-UiBlock $pt $g2

    $g3 = New-UiGroupBox 'grpNotify'
    $t3 = New-UiTable 190
    $g3.Controls.Add($t3)
    Add-UiSpan $t3 (New-UiCheck 'chkNotifyEnabled' 'tipNotifyEnabled')

    $cmbEv = New-UiCombo 220
    New-UiChoices $cmbEv @(@('evError', 'Error'), @('evAlways', 'Always'), @('evSuccess', 'Success'))
    $cmbEv.Name = 'cmbNotifyEvents'
    $script:UiControls['cmbNotifyEvents'] = $cmbEv
    Add-UiField $t3 'lblNotifyEvents' $cmbEv 'tipNotifyEvents'

    $tbToken = New-UiTextByName -NameKey 'txtBotToken' -Width 420
    Add-UiField $t3 'lblBotToken' $tbToken 'tipBotToken'

    $tbChat = New-UiTextByName -NameKey 'txtChatId' -Width 240
    Add-UiField $t3 'lblChatId' $tbChat 'tipChatId'

    $btnTest = New-UiButton -Key 'btnSendTest' -Width 170
    Add-UiSpan $t3 $btnTest
    Add-UiBlock $pt $g3

    $gWh = New-UiGroupBox 'grpWebhook'
    $tWh = New-UiTable 190
    $gWh.Controls.Add($tWh)
    Add-UiSpan $tWh (New-UiCheck 'chkWebhookEnabled' 'tipWebhookEnabled')
    Add-UiSpan $tWh (New-UiHintLabel 'hintWebhook')

    $tbUrl = New-UiTextByName -NameKey 'txtWebhookUrl' -Width 420
    $tbUrl.Anchor = [System.Windows.Forms.AnchorStyles]::Left -bor [System.Windows.Forms.AnchorStyles]::Right
    Add-UiField $tWh 'lblWebhookUrl' $tbUrl 'tipWebhookUrl'

    $btnWhTest = New-UiButton -Key 'btnWebhookTest' -Width 170
    Add-UiSpan $tWh $btnWhTest

    Add-UiSpan $tWh (New-UiLabel -Key 'lblReportContent' -Bold $true)
    Add-UiSpan $tWh (New-UiCheck 'chkReportSummary' 'tipReportSummary')
    Add-UiSpan $tWh (New-UiCheck 'chkReportCleanup' 'tipReportCleanup')
    Add-UiSpan $tWh (New-UiCheck 'chkReportErrors' 'tipReportErrors')
    Add-UiSpan $tWh (New-UiCheck 'chkReportDetails' 'tipReportDetails')
    Add-UiBlock $pt $gWh

    $g4 = New-UiGroupBox 'grpAbout'
    $t4 = New-UiTable 190
    $g4.Controls.Add($t4)
    Add-UiSpan $t4 (New-UiLabel -Key 'lblAboutText')
    Add-UiSpan $t4 (New-UiLabel -Key 'lblAboutAuthor')
    Add-UiSpan $t4 (New-UiLink -Key 'linkGitHub' -Url 'https://github.com/saeedrazavi727')
    Add-UiSpan $t4 (New-UiLink -Key 'linkLinkedIn' -Url 'https://www.linkedin.com/in/seyed-nouraddin-razavi/')
    Add-UiBlock $pt $g4

    $tabs.TabPages.Add($pg)

    $root.Controls.Add($tabs, 0, 3)

    # ---- Output and report area ----
    $grpOut = New-UiGroupBox 'outTitle'
    $grpOut.AutoSize = $false
    $grpOut.AutoSizeMode = [System.Windows.Forms.AutoSizeMode]::GrowAndShrink
    $grpOut.Dock = [System.Windows.Forms.DockStyle]::Fill
    $grpOut.Margin = New-Object System.Windows.Forms.Padding(4, 2, 4, 2)
    $ot = New-Object System.Windows.Forms.TableLayoutPanel
    $ot.ColumnCount = 1
    $ot.RowCount = 2
    $ot.Dock = [System.Windows.Forms.DockStyle]::Fill
    $ot.Padding = New-Object System.Windows.Forms.Padding(4)
    [void]$ot.ColumnStyles.Add((New-Object System.Windows.Forms.ColumnStyle([System.Windows.Forms.SizeType]::Percent, 100)))
    [void]$ot.RowStyles.Add((New-Object System.Windows.Forms.RowStyle([System.Windows.Forms.SizeType]::AutoSize)))
    [void]$ot.RowStyles.Add((New-Object System.Windows.Forms.RowStyle([System.Windows.Forms.SizeType]::Percent, 100)))

    $lblLastRun = New-UiLabel -Text (UiT 'lastRunNone')
    $lblLastRun.Name = 'lblLastRun'
    $lblLastRun.ForeColor = $script:UiColors.Info
    $script:UiControls['lblLastRun'] = $lblLastRun
    $ot.Controls.Add($lblLastRun, 0, 0)

    $txtOutput = New-Object System.Windows.Forms.TextBox
    $txtOutput.Name = 'txtOutput'
    $txtOutput.Multiline = $true
    $txtOutput.ReadOnly = $true
    $txtOutput.WordWrap = $false
    $txtOutput.ScrollBars = [System.Windows.Forms.ScrollBars]::Both
    $txtOutput.Dock = [System.Windows.Forms.DockStyle]::Fill
    $txtOutput.Font = New-Object System.Drawing.Font('Consolas', 9)
    $txtOutput.BackColor = $script:UiColors.SurfaceAlt
    $txtOutput.ForeColor = $script:UiColors.Text
    $txtOutput.BorderStyle = [System.Windows.Forms.BorderStyle]::FixedSingle
    $txtOutput.RightToLeft = [System.Windows.Forms.RightToLeft]::No
    $script:UiControls['txtOutput'] = $txtOutput
    $ot.Controls.Add($txtOutput, 0, 1)

    $grpOut.Controls.Add($ot)
    $root.Controls.Add($grpOut, 0, 4)

    # ---- Status bar ----
    $lblStatus = New-UiLabel -Text (UiT 'stReady')
    $lblStatus.Name = 'lblStatus'
    $lblStatus.Font = New-UiFont 9 $true
    $lblStatus.ForeColor = $script:UiColors.Info
    $lblStatus.BackColor = $script:UiColors.SurfaceAlt
    $lblStatus.BorderStyle = [System.Windows.Forms.BorderStyle]::FixedSingle
    $lblStatus.Dock = [System.Windows.Forms.DockStyle]::Fill
    $lblStatus.Padding = New-Object System.Windows.Forms.Padding(10, 6, 10, 6)
    $script:UiControls['lblStatus'] = $lblStatus
    $root.Controls.Add($lblStatus, 0, 5)

    return $form
}

#endregion
