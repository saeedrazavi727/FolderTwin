#region ---- UI helpers ----

$script:UiLang = 'en'
$script:UiCtx = $null
$script:UiControls = @{}
$script:UiTips = New-Object System.Collections.ArrayList
$script:UiWorker = $null
$script:UiScheduler = $null
$script:UiBusy = $false
$script:UiClosing = $false
$script:UiPumpAllowed = $true

function UiT {
    param([string]$Key)
    $table = $null
    if ($LangStrings.ContainsKey($script:UiLang)) { $table = $LangStrings[$script:UiLang] }
    if ($null -ne $table -and $table.ContainsKey($Key)) { return [string]$table[$Key] }
    $fallback = $null
    if ($LangStrings.ContainsKey('en')) { $fallback = $LangStrings['en'] }
    if ($null -ne $fallback -and $fallback.ContainsKey($Key)) { return [string]$fallback[$Key] }
    return $Key
}

$script:UiColors = @{
    Background  = [System.Drawing.Color]::FromArgb(245, 247, 250)
    Surface     = [System.Drawing.Color]::FromArgb(255, 255, 255)
    SurfaceAlt  = [System.Drawing.Color]::FromArgb(248, 250, 252)
    Border      = [System.Drawing.Color]::FromArgb(214, 222, 232)
    Accent      = [System.Drawing.Color]::FromArgb(37, 99, 235)
    AccentDark  = [System.Drawing.Color]::FromArgb(29, 78, 216)
    AccentSoft  = [System.Drawing.Color]::FromArgb(219, 234, 254)
    HeaderBg    = [System.Drawing.Color]::FromArgb(30, 41, 59)
    HeaderText  = [System.Drawing.Color]::FromArgb(255, 255, 255)
    HeaderSub   = [System.Drawing.Color]::FromArgb(183, 198, 220)
    TabIdle     = [System.Drawing.Color]::FromArgb(232, 236, 242)
    Text        = [System.Drawing.Color]::FromArgb(31, 41, 55)
    Hint        = [System.Drawing.Color]::FromArgb(111, 122, 138)
    Ok          = [System.Drawing.Color]::FromArgb(21, 128, 61)
    OkDark      = [System.Drawing.Color]::FromArgb(20, 100, 50)
    Err         = [System.Drawing.Color]::FromArgb(185, 28, 28)
    ErrSoft     = [System.Drawing.Color]::FromArgb(254, 226, 226)
    ErrSoft2    = [System.Drawing.Color]::FromArgb(252, 200, 200)
    ErrSoft3    = [System.Drawing.Color]::FromArgb(248, 180, 180)
    Info        = [System.Drawing.Color]::FromArgb(30, 64, 175)
}

function UiColor {
    param([int]$R, [int]$G, [int]$B)
    return [System.Drawing.Color]::FromArgb($R, $G, $B)
}

function UiIsRtl {
    return ($script:UiLang -eq 'fa')
}

function New-UiFont {
    param([single]$Size = 9, [bool]$Bold = $false)
    $style = [System.Drawing.FontStyle]::Regular
    if ($Bold) { $style = [System.Drawing.FontStyle]::Bold }
    # Persian: Tahoma (good rendering of Arabic/Persian letters)  |  English and German: Segoe UI (more modern)
    $family = 'Tahoma'
    if ($script:UiLang -ne 'fa') { $family = 'Segoe UI' }
    return (New-Object System.Drawing.Font($family, $Size, $style, [System.Drawing.GraphicsUnit]::Point))
}

function Set-UiButtonStyle {
    # Button style: Default (white with border) | Primary (blue) | Success (green) | Danger (light red) | Ghost (no border)
    param($Button, [string]$Style = 'Default')
    if ($null -eq $Button) { return }
    $c = $script:UiColors
    $fa = $Button.FlatAppearance
    $Button.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
    $Button.UseVisualStyleBackColor = $false
    $fa.BorderSize = 1
    switch ($Style) {
        'Primary' {
            $Button.BackColor = $c.Accent
            $Button.ForeColor = [System.Drawing.Color]::White
            $fa.BorderSize = 0
            $fa.MouseOverBackColor = $c.AccentDark
            $fa.MouseDownBackColor = $c.AccentDark
        }
        'Success' {
            $Button.BackColor = $c.Ok
            $Button.ForeColor = [System.Drawing.Color]::White
            $fa.BorderSize = 0
            $fa.MouseOverBackColor = $c.OkDark
            $fa.MouseDownBackColor = $c.OkDark
        }
        'Danger' {
            $Button.BackColor = $c.ErrSoft
            $Button.ForeColor = $c.Err
            $fa.BorderColor = $c.ErrSoft
            $fa.MouseOverBackColor = $c.ErrSoft2
            $fa.MouseDownBackColor = $c.ErrSoft3
        }
        'Ghost' {
            $Button.BackColor = $c.Surface
            $Button.ForeColor = $c.Accent
            $fa.BorderSize = 0
            $fa.MouseOverBackColor = $c.AccentSoft
            $fa.MouseDownBackColor = $c.AccentSoft
        }
        default {
            $Button.BackColor = $c.Surface
            $Button.ForeColor = $c.Text
            $fa.BorderColor = $c.Border
            $fa.MouseOverBackColor = $c.AccentSoft
            $fa.MouseDownBackColor = $c.AccentSoft
        }
    }
}

function New-UiTip {
    param([string]$Key)
    $tip = New-Object System.Windows.Forms.ToolTip
    $tip.AutoPopDelay = 15000
    $tip.InitialDelay = 350
    $tip.ReshowDelay = 100
    $tip.ShowAlways = $true
    [void]$script:UiTips.Add(@{ Tip = $tip; Key = $Key })
    return $tip
}

function New-UiGlyph {
    # 16x16 vector icon for buttons and tabs - built in memory with GDI+ (no image file, no Add-Type)
    param([string]$Name, [int]$Size = 16)
    $c = $script:UiColors
    $primary = $c.Accent
    if ($Name -eq 'run') { $primary = [System.Drawing.Color]::White }
    if ($Name -eq 'stop') { $primary = $c.Err }

    $bmp = New-Object System.Drawing.Bitmap($Size, $Size)
    $g = [System.Drawing.Graphics]::FromImage($bmp)
    $g.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::AntiAlias
    $g.PixelOffsetMode = [System.Drawing.Drawing2D.PixelOffsetMode]::HighQuality
    $g.Clear([System.Drawing.Color]::FromArgb(0, 0, 0, 0))
    $pen = New-Object System.Drawing.Pen($primary, 2)
    $pen.StartCap = [System.Drawing.Drawing2D.LineCap]::Round
    $pen.EndCap = [System.Drawing.Drawing2D.LineCap]::Round
    $pen.LineJoin = [System.Drawing.Drawing2D.LineJoin]::Round
    $thin = New-Object System.Drawing.Pen($primary, 1.6)
    $thin.StartCap = [System.Drawing.Drawing2D.LineCap]::Round
    $thin.EndCap = [System.Drawing.Drawing2D.LineCap]::Round
    $thin.LineJoin = [System.Drawing.Drawing2D.LineJoin]::Round
    $brush = New-Object System.Drawing.SolidBrush($primary)

    switch ($Name) {
        'save' {
            # downward arrow in a tray (save)
            $g.DrawLine($pen, 8, 2, 8, 10)
            $g.DrawLine($pen, 4, 6, 8, 10)
            $g.DrawLine($pen, 12, 6, 8, 10)
            $g.DrawLine($thin, 3, 11, 3, 14)
            $g.DrawLine($thin, 3, 14, 13, 14)
            $g.DrawLine($thin, 13, 14, 13, 11)
        }
        'run' {
            # play triangle (run)
            $g.FillPolygon($brush, [System.Drawing.Point[]]@([System.Drawing.Point]::new(5, 2), [System.Drawing.Point]::new(13, 8), [System.Drawing.Point]::new(5, 14)))
        }
        'preview' {
            # eye (preview)
            $g.DrawArc($pen, 1, 3, 14, 10, 180, 180)
            $g.DrawArc($pen, 1, 3, 14, 10, 0, 180)
            $g.FillEllipse($brush, 6, 6, 4, 4)
        }
        'stop' {
            # stop square
            $g.FillRectangle($brush, 4, 4, 8, 8)
        }
        'exit' {
            # open door + exit arrow
            $g.DrawLine($thin, 9, 2, 3, 2)
            $g.DrawLine($thin, 3, 2, 3, 14)
            $g.DrawLine($thin, 3, 14, 9, 14)
            $g.DrawLine($pen, 6, 8, 13, 8)
            $g.DrawLine($pen, 10, 5, 13, 8)
            $g.DrawLine($pen, 10, 11, 13, 8)
        }
        'folder' {
            # folder
            $g.FillPolygon($brush, [System.Drawing.PointF[]]@([System.Drawing.PointF]::new(1.5, 4), [System.Drawing.PointF]::new(5.5, 4), [System.Drawing.PointF]::new(7.5, 6), [System.Drawing.PointF]::new(14.5, 6), [System.Drawing.PointF]::new(14.5, 13), [System.Drawing.PointF]::new(1.5, 13)))
        }
        'about' {
            # info circle (i)
            $g.DrawEllipse($pen, 2, 2, 12, 12)
            $g.FillEllipse($brush, 7, 4, 2, 2)
            $g.DrawLine($pen, 8, 7, 8, 11)
        }
        'copy' {
            # two overlapping pages (Copy tab)
            $bg = New-Object System.Drawing.SolidBrush($c.Background)
            $g.DrawRectangle($thin, 6, 2, 8, 10)
            $g.FillRectangle($bg, 2, 5, 9, 9)
            $g.DrawRectangle($thin, 3, 5, 8, 10)
        }
        'cleanup' {
            # trash can (Cleanup tab)
            $g.DrawLine($pen, 2, 4, 14, 4)
            $g.DrawLine($thin, 6, 2, 10, 2)
            $g.DrawLine($thin, 4, 4, 5, 14)
            $g.DrawLine($thin, 5, 14, 11, 14)
            $g.DrawLine($thin, 11, 14, 12, 4)
            $g.DrawLine($thin, 8, 7, 8, 11)
        }
        'clock' {
            # clock (Schedule tab)
            $g.DrawEllipse($pen, 2, 2, 12, 12)
            $g.DrawLine($pen, 8, 4, 8, 8)
            $g.DrawLine($pen, 8, 8, 11, 10)
        }
        'list' {
            # list (Logs tab)
            foreach ($y in @(4, 8, 12)) {
                $g.FillEllipse($brush, 2, ($y - 1), 2, 2)
                $g.DrawLine($thin, 6, $y, 14, $y)
            }
        }
        'settings' {
            # three sliders (More settings tab)
            foreach ($a in @(@(4, 6), @(8, 11), @(12, 5))) {
                $y = [int]$a[0]
                $x = [int]$a[1]
                $g.DrawLine($thin, 2, $y, 14, $y)
                $g.FillEllipse($brush, ($x - 2), ($y - 2), 4, 4)
            }
        }
    }
    $g.Dispose()
    return $bmp
}

function New-UiButton {
    param(
        [string]$Key,
        [int]$Width = 110,
        [int]$Height = 32,
        [string]$TipKey = '',
        [string]$Style = 'Default',
        [string]$Glyph = ''
    )
    $b = New-Object System.Windows.Forms.Button
    $b.Name = $Key
    $b.Text = (UiT $Key)
    $b.Width = $Width
    $b.Height = $Height
    $b.Font = New-UiFont 9
    $b.Cursor = [System.Windows.Forms.Cursors]::Hand
    $b.Margin = New-Object System.Windows.Forms.Padding(0, 0, 8, 0)
    $b.TextAlign = [System.Drawing.ContentAlignment]::MiddleCenter
    if (-not [string]::IsNullOrEmpty($Glyph)) {
        $b.Image = (New-UiGlyph -Name $Glyph -Size 16)
        $b.TextImageRelation = [System.Windows.Forms.TextImageRelation]::ImageBeforeText
        $b.Padding = New-Object System.Windows.Forms.Padding(3, 0, 3, 0)
    }
    Set-UiButtonStyle $b $Style
    $script:UiControls[$Key] = $b
    if (-not [string]::IsNullOrEmpty($TipKey)) {
        $t = New-UiTip $TipKey
        $t.SetToolTip($b, (UiT $TipKey))
    }
    return $b
}

function New-UiLabel {
    param(
        [string]$Key = '',
        [string]$Text = '',
        [bool]$Bold = $false
    )
    $l = New-Object System.Windows.Forms.Label
    $l.AutoSize = $true
    $l.Margin = New-Object System.Windows.Forms.Padding(3, 7, 3, 3)
    if ($Bold) { $l.Font = New-UiFont 9 $true }
    if (-not [string]::IsNullOrEmpty($Key)) {
        $l.Name = $Key
        $script:UiControls[$Key] = $l
        $l.Text = (UiT $Key)
    }
    else {
        $l.Text = $Text
    }
    return $l
}

function New-UiCheck {
    param(
        [string]$Key,
        [string]$TipKey = ''
    )
    $c = New-Object System.Windows.Forms.CheckBox
    $c.Name = $Key
    $c.AutoSize = $true
    $c.Text = (UiT $Key)
    $script:UiControls[$Key] = $c
    if (-not [string]::IsNullOrEmpty($TipKey)) {
        $t = New-UiTip $TipKey
        $t.SetToolTip($c, (UiT $TipKey))
    }
    return $c
}

function New-UiText {
    param(
        [int]$Width = 300,
        [bool]$Multiline = $false,
        [string]$HintKey = ''
    )
    $t = New-Object System.Windows.Forms.TextBox
    $t.Width = $Width
    $t.BorderStyle = [System.Windows.Forms.BorderStyle]::FixedSingle
    $t.BackColor = $script:UiColors.Surface
    $t.ForeColor = $script:UiColors.Text
    if ($Multiline) {
        $t.Multiline = $true
        $t.Height = 52
        $t.ScrollBars = [System.Windows.Forms.ScrollBars]::Vertical
        $t.AcceptsReturn = $true
    }
    if (-not [string]::IsNullOrEmpty($HintKey)) {
        $hint = UiT $HintKey
        $t.Tag = @{ Hint = $hint }
        $t.Add_Enter({ param($s, $e) if ($s.Text -eq $s.Tag.Hint) { $s.Text = ''; $s.ForeColor = $script:UiColors.Text } })
        $t.Add_Leave({ param($s, $e) if ([string]::IsNullOrWhiteSpace($s.Text)) { $s.Text = $s.Tag.Hint; $s.ForeColor = $script:UiColors.Hint } })
    }
    return $t
}

function UiGetText {
    param($Box)
    if ($null -eq $Box) { return '' }
    $txt = [string]$Box.Text
    if ($null -ne $Box.Tag -and $Box.Tag -is [hashtable] -and $Box.Tag.ContainsKey('Hint')) {
        if ($txt -eq $Box.Tag.Hint) { return '' }
    }
    return $txt
}

function UiSetText {
    param($Box, [string]$Value)
    if ($null -eq $Box) { return }
    if ($null -ne $Box.Tag -and $Box.Tag -is [hashtable] -and $Box.Tag.ContainsKey('Hint')) {
        if ([string]::IsNullOrWhiteSpace($Value)) {
            $Box.Text = $Box.Tag.Hint
            $Box.ForeColor = $script:UiColors.Hint
            return
        }
    }
    $Box.Text = $Value
    $Box.ForeColor = $script:UiColors.Text
}

function New-UiGrid {
    # Two-column table: label | control (correct RTL/LTR display)
    $table = New-Object System.Windows.Forms.TableLayoutPanel
    $table.ColumnCount = 2
    $table.Dock = [System.Windows.Forms.DockStyle]::Fill
    $table.AutoSize = $true
    $table.Padding = New-Object System.Windows.Forms.Padding(2, 2, 2, 2)
    if (UiIsRtl) {
        $table.RightToLeft = [System.Windows.Forms.RightToLeft]::Yes
        [void]$table.ColumnStyles.Add((New-Object System.Windows.Forms.ColumnStyle([System.Windows.Forms.SizeType]::Absolute, 170)))
        [void]$table.ColumnStyles.Add((New-Object System.Windows.Forms.ColumnStyle([System.Windows.Forms.SizeType]::Percent, 100)))
    }
    else {
        $table.RightToLeft = [System.Windows.Forms.RightToLeft]::No
        [void]$table.ColumnStyles.Add((New-Object System.Windows.Forms.ColumnStyle([System.Windows.Forms.SizeType]::Absolute, 170)))
        [void]$table.ColumnStyles.Add((New-Object System.Windows.Forms.ColumnStyle([System.Windows.Forms.SizeType]::Percent, 100)))
    }
    return $table
}

function Add-UiRow {
    param($Table, $Control, [bool]$Span = $false)
    $row = $Table.RowCount
    $Table.RowCount = $row + 1
    [void]$Table.RowStyles.Add((New-Object System.Windows.Forms.RowStyle([System.Windows.Forms.SizeType]::AutoSize)))
    if ($Span) {
        $control.Dock = [System.Windows.Forms.DockStyle]::Fill
        $Table.Controls.Add($control, 0, $row)
        $Table.SetColumnSpan($control, 2)
    }
    else {
        $Table.Controls.Add($control, 0, $row)
    }
}

function Add-UiTipTo {
    param($Control, [string]$TipKey)
    if ($null -eq $Control -or [string]::IsNullOrEmpty($TipKey)) { return }
    $t = New-UiTip $TipKey
    $t.SetToolTip($Control, (UiT $TipKey))
}

function New-UiPage {
    # Tab page with a scrollable single-column table (the table is stored in the page's Tag)
    param([string]$TitleKey)
    $page = New-Object System.Windows.Forms.TabPage
    $page.Text = UiT $TitleKey
    $page.BackColor = $script:UiColors.Background
    $page.Padding = New-Object System.Windows.Forms.Padding(8, 8, 8, 8)
    $page.UseVisualStyleBackColor = $false
    $t = New-Object System.Windows.Forms.TableLayoutPanel
    $t.Dock = [System.Windows.Forms.DockStyle]::Fill
    $t.BackColor = $script:UiColors.Background
    $t.ColumnCount = 1
    $t.RowCount = 0
    $t.AutoScroll = $true
    $t.Padding = New-Object System.Windows.Forms.Padding(2)
    [void]$t.ColumnStyles.Add((New-Object System.Windows.Forms.ColumnStyle([System.Windows.Forms.SizeType]::Percent, 100)))
    $page.Controls.Add($t)
    $page.Tag = $t
    return $page
}

function Add-UiBlock {
    # Add a block (group box) to the single-column table of a page
    param($Table, $Control)
    $row = $Table.RowCount
    $Table.RowCount = $row + 1
    [void]$Table.RowStyles.Add((New-Object System.Windows.Forms.RowStyle([System.Windows.Forms.SizeType]::AutoSize)))
    $Control.Dock = [System.Windows.Forms.DockStyle]::Fill
    $Table.Controls.Add($Control, 0, $row)
}

function New-UiGroupBox {
    param([string]$TitleKey = '')
    $g = New-Object System.Windows.Forms.GroupBox
    if (-not [string]::IsNullOrEmpty($TitleKey)) {
        $g.Text = (UiT $TitleKey)
        $script:UiControls[$TitleKey] = $g
    }
    $g.AutoSize = $true
    $g.AutoSizeMode = [System.Windows.Forms.AutoSizeMode]::GrowAndShrink
    $g.BackColor = $script:UiColors.Surface
    $g.ForeColor = $script:UiColors.Text
    $g.Padding = New-Object System.Windows.Forms.Padding(10, 6, 10, 8)
    $g.Margin = New-Object System.Windows.Forms.Padding(4, 4, 4, 10)
    return $g
}

function New-UiTable {
    # Two-column "label | control" table
    param([int]$LabelWidth = 190)
    $t = New-Object System.Windows.Forms.TableLayoutPanel
    $t.ColumnCount = 2
    $t.RowCount = 0
    $t.Dock = [System.Windows.Forms.DockStyle]::Fill
    $t.AutoSize = $true
    $t.AutoSizeMode = [System.Windows.Forms.AutoSizeMode]::GrowAndShrink
    $t.Padding = New-Object System.Windows.Forms.Padding(2)
    [void]$t.ColumnStyles.Add((New-Object System.Windows.Forms.ColumnStyle([System.Windows.Forms.SizeType]::Absolute, $LabelWidth)))
    [void]$t.ColumnStyles.Add((New-Object System.Windows.Forms.ColumnStyle([System.Windows.Forms.SizeType]::Percent, 100)))
    return $t
}

function Add-UiField {
    # Row "label in column 1, control in column 2"
    param($Table, [string]$LabelKey, $Control, [string]$TipKey = '')
    $row = $Table.RowCount
    $Table.RowCount = $row + 1
    [void]$Table.RowStyles.Add((New-Object System.Windows.Forms.RowStyle([System.Windows.Forms.SizeType]::AutoSize)))
    $lbl = New-UiLabel $LabelKey
    $Table.Controls.Add($lbl, 0, $row)
    $Table.Controls.Add($Control, 1, $row)
    if (-not [string]::IsNullOrEmpty($TipKey)) {
        Add-UiTipTo $lbl $TipKey
        Add-UiTipTo $Control $TipKey
    }
}

function Add-UiSpan {
    # Full-width row (check box, note, message)
    param($Table, $Control)
    $row = $Table.RowCount
    $Table.RowCount = $row + 1
    [void]$Table.RowStyles.Add((New-Object System.Windows.Forms.RowStyle([System.Windows.Forms.SizeType]::AutoSize)))
    $Table.Controls.Add($Control, 0, $row)
    $Table.SetColumnSpan($Control, 2)
}

function New-UiHintLabel {
    param([string]$Key)
    $l = New-Object System.Windows.Forms.Label
    $l.Text = UiT $Key
    $l.AutoSize = $true
    $l.ForeColor = $script:UiColors.Hint
    $l.Font = New-UiFont 8
    $l.Margin = New-Object System.Windows.Forms.Padding(6, 0, 3, 4)
    $l.MaximumSize = New-Object System.Drawing.Size(760, 0)
    return $l
}

function New-UiInline {
    # Place several controls side by side in one row (e.g. path box + browse button)
    param([object[]]$Controls)
    $f = New-Object System.Windows.Forms.FlowLayoutPanel
    $f.AutoSize = $true
    $f.AutoSizeMode = [System.Windows.Forms.AutoSizeMode]::GrowAndShrink
    $f.WrapContents = $false
    $f.Margin = New-Object System.Windows.Forms.Padding(0)
    foreach ($c in $Controls) { if ($null -ne $c) { $f.Controls.Add($c) } }
    return $f
}

function New-UiLink {
    # Clickable link (LinkLabel) that opens the address in the default browser
    param([string]$Key, [string]$Url)
    $l = New-Object System.Windows.Forms.LinkLabel
    $l.AutoSize = $true
    $l.Text = (UiT $Key)
    $l.Font = New-UiFont 9
    $l.LinkColor = $script:UiColors.Accent
    $l.ActiveLinkColor = $script:UiColors.AccentDark
    $l.VisitedLinkColor = $script:UiColors.Accent
    $l.LinkBehavior = [System.Windows.Forms.LinkBehavior]::HoverUnderline
    $l.Margin = New-Object System.Windows.Forms.Padding(3, 5, 3, 3)
    $l.Tag = $Url
    $l.Add_LinkClicked({
        param($s, $e)
        try { Start-Process ([string]$s.Tag) | Out-Null } catch { }
    })
    $t = New-UiTip 'tipOpenLink'
    $t.SetToolTip($l, (UiT 'tipOpenLink'))
    return $l
}

function New-UiChoices {
    # Add the translated options to a ComboBox: each item is a two-element array [text key, value]
    param($Combo, [object[]]$Pairs)
    $Combo.DisplayMember = 'Display'
    $Combo.ValueMember = 'Value'
    foreach ($p in $Pairs) {
        [void]$Combo.Items.Add([pscustomobject]@{ Display = (UiT $p[0]); Value = $p[1] })
    }
}

function UiOpenPath {
    param([string]$Path)
    try {
        if (-not (Test-Path -LiteralPath $Path)) {
            [void][System.Windows.Forms.MessageBox]::Show((UiT 'msgFolderMissing').Replace('{0}', $Path), (UiT 'msgTitle'))
            return
        }
        Start-Process -FilePath $Path | Out-Null
    }
    catch { }
}

#endregion
