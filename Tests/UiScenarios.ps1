# Called only by -UiTest. Keep the synthetic inputs and log for inspection.
function Save-UiProbe($window,$name) {
    $bmp = [Drawing.Bitmap]::new($window.Width,$window.Height)
    try {
        $window.DrawToBitmap($bmp,[Drawing.Rectangle]::new(0,0,$bmp.Width,$bmp.Height))
        $bmp.Save((Join-Path $script:LogDir ($name+'.png')),[Drawing.Imaging.ImageFormat]::Png)
    } finally { $bmp.Dispose() }
}

function Test-UiScenarios {
    $folder = [IO.Directory]::CreateDirectory((Join-Path $script:LogDir '191 groups')).FullName
    for ($i=0; $i -lt 191; $i++) {
        foreach ($n in 1,2) {
            [IO.File]::WriteAllBytes("$folder\$i-$n.bin",[BitConverter]::GetBytes([int]$i))
        }
    }
    $nudDup.Minimum=0
    $nudDup.Value=0
    $txtDup.Text=$folder
    $script:bgTimer.Stop()
    $script:fxTimer.Stop()
    foreach ($count in 382,1582) {
        if ($count -gt 382) {
            for ($i=0; $i -lt 1200; $i++) {
                [IO.File]::WriteAllBytes("$folder\extra-$i.bin",[BitConverter]::GetBytes([int]0))
            }
        }
        Invoke-DupSearch
        if (-not $script:Bg.Handle.AsyncWaitHandle.WaitOne(120000)) { throw 'Duplicate scan timeout' }
        $uiClock=[Diagnostics.Stopwatch]::StartNew()
        Complete-Bg
        while ($script:DupRender) {
            if ($uiClock.Elapsed.TotalSeconds -gt 120) { throw 'Duplicate display timeout' }
            [Windows.Forms.Application]::DoEvents()
            [Threading.Thread]::Sleep(3)
        }
        $data=$script:Sync
        Write-Log "QA rows=$($lvD.Items.Count) groups=$($lvD.Groups.Count) scanMs=$($data.DupScanMs) sortMs=$($data.DupSortMs) displayMs=$($data.DupRenderMs) ticks=$($data.DupTicks) peakMs=$($data.DupPeakMs) uiMs=$($uiClock.ElapsedMilliseconds)"
        if ($lvD.Items.Count -ne $count -or $lvD.Groups.Count -ne 191 -or $data.DupTicks -lt 2) { throw 'Incomplete duplicate results' }
        $first=$lvD.Items[0]
        $uiClock.Restart()
        Set-UiLanguage 'ru'
        if ($lvD.Groups[0].Header -notlike 'Набор 1*') { throw ('Wrong header '+$lvD.Groups[0].Header) }
        Set-UiLanguage 'en'
        Write-Log "QA language roundtripMs=$($uiClock.ElapsedMilliseconds) checked=$($lvD.CheckedItems.Count)"
        if ($lvD.CheckedItems.Count -ne $count-191 -or $first -ne $lvD.Items[0] -or $first.Checked -or $lvD.Groups[0].Header -notlike 'Group 1*') { throw 'Duplicate selection lost' }
        foreach ($g in $lvD.Groups) {
            if ($g.Items.Count -lt 2 -or $g.Items[0].Group -ne $g -or $g.Items[0].Checked) { throw "Group membership lost $($g.Header) count=$($g.Items.Count) first=$($g.Items[0].Checked)" }
        }
    }
    Invoke-DupSearch
    if (-not $script:Bg.Handle.AsyncWaitHandle.WaitOne(120000)) { throw 'Cancel setup timeout' }
    Complete-Bg
    Step-DuplicateDisplay
    if (-not $script:DupRender -or -not $lvD.Items.Count) { throw 'Expected partial list' }
    $point=[Drawing.Point]::new(($btnCancel.Left+10),($btnCancel.Top+10))
    if (-not $btnCancel.Visible -or $lblStatus.Right -ge $btnCancel.Left -or $statusBar.GetChildAtPoint($point) -ne $btnCancel) {
        throw 'Cancel button obscured'
    }
    $btnCancel.PerformClick()
    Step-DuplicateDisplay
    if ($lvD.Items.Count -or $lvD.Groups.Count -or $script:dupTimer.Enabled -or $script:DupRender) { throw 'Render cancellation failed' }
    Write-Log 'QA cancel PASS'
    Set-MenuSelected 0
    if (-not $script:Bg.Handle.AsyncWaitHandle.WaitOne(60000)) { throw 'Home timeout' }
    Complete-Bg
    foreach ($zoom in 1,1.5) {
        if ($zoom -gt 1) {
            $script:Scale *= $zoom
            foreach ($panel in @($hero,$smartCard)+@($tlpActions.Controls)+@($tlpMetrics.Controls)) {
                foreach ($c in $panel.Controls) {
                    if ($c -is [Windows.Forms.Label]) { $c.Font=[Drawing.Font]::new($c.Font.FontFamily,($c.Font.Size*$zoom),$c.Font.Style) }
                }
            }
        }
        foreach ($w in 920,1180) {
            $form.Width=$w
            foreach ($lang in 'ru','en') {
                Set-UiLanguage $lang
                Update-HomeLayout
                $form.Refresh()
                if ($valDisk.Width -lt $mDiskCard.Width-$mDiskCard.Padding.Horizontal-3) { throw 'Metric width lost' }
                if ($hdrSub.Right -gt $hdr.Width -or $hdrSub.Bottom -gt $hdr.Height) { throw 'Page header clipped' }
                Save-UiProbe $homeBody "home-$lang-$zoom-$w"
                foreach ($panel in @($hero,$smartCard)+@($tlpActions.Controls)+@($tlpMetrics.Controls)) {
                    foreach ($c in $panel.Controls) {
                        if ($c -isnot [Windows.Forms.Label]) { continue }
                        if ($c.Bottom -gt $panel.Height -or $c.Height+6 -lt (Get-WrappedHeight $c $c.Width) -or $c.Text.Contains('⟦')) {
                            throw "Clipped label $lang $zoom $w $($c.Bounds) $($c.Text)"
                        }
                    }
                }
                if ($heroSub.Bottom -gt $btnHero.Top) { throw 'Home overlap' }
                if ($w -eq 920) {
                    $dlg=New-OptimizerDialog ('⟦ReviewTheSafeProfileAndCreate⟧ ' * 100) 'Question'
                    try {
                        $dlg.Show($form)
                        $dlg.Refresh()
                        Save-UiProbe $dlg "dialog-$lang-$zoom"
                        $body=$dlg.Controls[0]
                        $buttons=$dlg.Controls[2]
                        if ($body.Bottom -gt $buttons.Top -or $body.Top -lt $dlg.Controls[1].Bottom -or $body.ScrollBars -ne 'Vertical' -or
                            $buttons.Controls.Count -ne 2 -or $dlg.AcceptButton.DialogResult -ne 'No' -or $buttons.Controls[1].Left -lt 0) { throw 'Confirmation layout failed' }
                    } finally { $dlg.Dispose() }
                }
                Write-Log "QA layout $lang zoom=$zoom width=$w columns=$($tlpActions.ColumnCount) PASS"
            }
        }
    }
}
