# Called only by -UiTest. Keep the synthetic inputs and log for inspection.
function Save-UiProbe($window,$name) {
    [Windows.Forms.Application]::DoEvents()
    $bmp = [Drawing.Bitmap]::new($window.Width,$window.Height)
    try {
        $window.DrawToBitmap($bmp,[Drawing.Rectangle]::new(0,0,$bmp.Width,$bmp.Height))
        $bmp.Save((Join-Path $script:LogDir ($name+'.png')),[Drawing.Imaging.ImageFormat]::Png)
    } finally { $bmp.Dispose() }
}

function Test-UiScenarios {
    $folder = [IO.Directory]::CreateDirectory((Join-Path $script:LogDir '191 groups')).FullName
    for ($i=0; $i -lt 191; $i++) {
        if ($i % 16 -eq 0) { [Windows.Forms.Application]::DoEvents() }
        foreach ($n in 1,2) {
            [IO.File]::WriteAllBytes("$folder\$i-$n.bin",[BitConverter]::GetBytes([int]$i))
        }
    }
    $nudDup.Minimum=0
    $nudDup.Value=0
    $txtDup.Text=$folder
    foreach ($count in 382,1582) {
        if ($count -gt 382) {
            for ($i=0; $i -lt 1200; $i++) {
                if ($i % 64 -eq 0) { [Windows.Forms.Application]::DoEvents() }
                [IO.File]::WriteAllBytes("$folder\extra-$i.bin",[BitConverter]::GetBytes([int]0))
            }
        }
        Invoke-DupSearch
        if (!$hdrTitle.Enabled -or !$hdrSub.Enabled -or !$brandTitle.Enabled -or $menu.Enabled -or $pgDup.Enabled) {throw 'Busy UI state'}
        $lvD.Refresh()
        $probe=[Drawing.Bitmap]::new(1,1)
        $canvas=[Drawing.Graphics]::FromImage($probe)
        try {
            $center=$lvD.PointToScreen([Drawing.Point]::new(($lvD.Width/2),($lvD.Height/2)))
            $canvas.CopyFromScreen($center,[Drawing.Point]::Empty,$probe.Size)
            if ($probe.GetPixel(0,0).ToArgb() -ne $lvD.BackColor.ToArgb()) {throw 'Busy list background mismatch'}
            Write-Log 'QA empty list palette PASS'
        } finally { $canvas.Dispose(); $probe.Dispose() }
        if (-not (Wait-TestOperation $script:Bg.Handle 120000)) { throw 'Duplicate scan timeout' }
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
        $lvD.Refresh()
        if (!$lvD.HeadersPainted) { throw 'No custom group captions' }
        Write-Log "QA headers painted=$($lvD.HeadersPainted)"
        Save-UiProbe $lvD "groups-$count"
        $first=$lvD.Items[0]
        $first.Selected=$true
        $first.Focused=$true
        $listHandle=$lvD.Handle
        $uiClock.Restart()
        foreach ($language in 'ru','en') {
            $translationClock=[Diagnostics.Stopwatch]::StartNew()
            Set-UiLanguage $language
            $ms=$translationClock.ElapsedMilliseconds
            if ($lvD.Handle -ne $listHandle -or !$first.Selected -or !$first.Focused) { throw 'Duplicate list recreated or lost selection' }
            $prefix=if ($language -eq 'ru') {'Набор 1*'} else {'Group 1*'}
            if ($lvD.Groups[0].Header -notlike $prefix) { throw ('Wrong header '+$lvD.Groups[0].Header) }
            if ($first.SubItems[1].Text -ne (Get-UiText (Format-Size $first.Tag.Length))) { throw 'Wrong unit' }
            Write-Log "QA switch=$language groupsMs=$script:LastGroupTranslationMs totalMs=$ms"
            [Windows.Forms.Application]::DoEvents()
        }
        Write-Log "QA language roundtripMs=$($uiClock.ElapsedMilliseconds) checked=$($lvD.CheckedItems.Count)"
        if ($lvD.CheckedItems.Count -ne $count-191 -or $first -ne $lvD.Items[0] -or $first.Checked -or $lvD.Groups[0].Header -notlike 'Group 1*') { throw 'Duplicate selection lost' }
        $verified=0
        foreach ($g in $lvD.Groups) {
            if ((++$verified % 16) -eq 0) { [Windows.Forms.Application]::DoEvents() }
            if ($g.Items.Count -lt 2 -or $g.Items[0].Group -ne $g -or $g.Items[0].Checked) { throw "Group membership lost $($g.Header) count=$($g.Items.Count) first=$($g.Items[0].Checked)" }
        }
    }
    Invoke-DupSearch
    if (-not (Wait-TestOperation $script:Bg.Handle 120000)) { throw 'Cancel setup timeout' }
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
    if (-not (Wait-TestOperation $script:Bg.Handle 60000)) { throw 'Home timeout' }
    Complete-Bg
    $warning=New-OptimizerDialog 'test' 'Permanent'
    try {
        if ($warning.AcceptButton.DialogResult -ne 'Cancel' -or $warning.CancelButton -ne $warning.AcceptButton) {throw 'Expected safe default'}
    } finally { $warning.Dispose() }
    Test-ReleaseBanner
    Test-GuestFileActions
    foreach ($zoom in 1,1.5) {
        if ($zoom -gt 1) {
            $script:Scale *= $zoom
            $languageBox.Font=[Drawing.Font]::new($form.Font.FontFamily,($form.Font.Size*$zoom),$form.Font.Style)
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
                if ($hdrTitle.Bottom -ge $hdrSub.Top -or $hdrTitle.Height -lt (Get-WrappedHeight $hdrTitle $hdrTitle.Width) -or
                    $hdrSub.Height -lt (Get-WrappedHeight $hdrSub $hdrSub.Width)) { throw "Header overlap $lang $w" }
                foreach ($button in $btnLog,$btnCancel,$btnDupBrowse,$btnDupDel,$btnDupAuto,$btnDupNone,$btnDupShow,$btnDupFind) {
                    $need=[Windows.Forms.TextRenderer]::MeasureText($button.Text,$button.Font)
                    if ($need.Width -gt $button.Width -or $need.Height -gt $button.Height) { throw "Button clipped $lang $($button.Text)" }
                }
                if ($script:MenuItemH*$script:MenuLabels.Count -gt $menu.Height -or $script:MenuItemH -lt $menuFont.Height) { throw 'Menu height' }
                Write-Log "QA header=$($hdrTitle.Bottom)/$($hdrSub.Top) menu=$($menu.Width)x$script:MenuItemH"
                Save-UiProbe $homeBody "home-$lang-$zoom-$w"
                if ($zoom -eq 1 -and $w -eq 1180) {
                    $previous=@($valRam.Text,$valDisk.Text,$valUp.Text,$subUp.Text,$subRam.Text,$subDisk.Text,$mRam.Tag.Pct,$mDisk.Tag.Pct)
                    $valRam.Text=(Format-Size 6.25GB)+'⟦Of⟧'+(Format-Size 16GB)
                    $valDisk.Text=(Format-Size 94GB)+'⟦Of⟧'+(Format-Size 256GB)
                    $valUp.Text='04:15'
                    $subUp.Text='Windows 11'
                    $subRam.Text='39%'
                    $subDisk.Text='37%'
                    $mRam.Tag.Pct=39
                    $mDisk.Tag.Pct=37
                    Update-Meter $mRam
                    Update-Meter $mDisk
                    Save-UiProbe $homeBody "preview-$lang"
                    $valRam.Text,$valDisk.Text,$valUp.Text,$subUp.Text,$subRam.Text,$subDisk.Text,$mRam.Tag.Pct,$mDisk.Tag.Pct=$previous
                    Update-Meter $mRam
                    Update-Meter $mDisk
                    Update-HomeLayout
                }
                foreach ($panel in @($hero,$smartCard)+@($tlpActions.Controls)+@($tlpMetrics.Controls)) {
                    foreach ($c in $panel.Controls) {
                        if ($c -isnot [Windows.Forms.Label]) { continue }
                        if ($c.Bottom -gt $panel.Height -or $c.Height+6 -lt (Get-WrappedHeight $c $c.Width) -or $c.Text.Contains('⟦')) {
                            throw "Clipped label $lang $zoom $w $($c.Bounds) $($c.Text)"
                        }
                    }
                }
                if ($heroSub.Bottom -gt $btnHero.Top) { throw 'Home overlap' }
                Test-LanguageMenu $lang $zoom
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
function Test-ReleaseBanner {
    # Inject responses into the real worker. The UI test never contacts GitHub.
    $script:FixtureBody='[{"tag_name":"v1.2.0","draft":false,"prerelease":false,"body":"## RU\n- Быстрый поиск\n- Улучшенные диалоги\n## EN\n- Faster search\n- Improved dialogs"}]'
    function Read-ReleaseBytes { return ,[Text.Encoding]::UTF8.GetBytes('FIXTURE') }
    $body=(Get-Command Read-ReleaseBytes).Definition.Replace('FIXTURE',$script:FixtureBody)
    Set-Item Function:Read-ReleaseBytes -Value ([scriptblock]::Create($body))
    Start-UpdateRequest
    $updateTimer.Stop()
    if (-not (Wait-TestOperation $script:UpdateJob.Handle 15000)) {throw 'Update worker timeout'}
    Receive-UpdateResult
    if (-not $updateBanner.Visible -or $updateText.Text -notmatch 'Faster search') {throw 'Missing update banner'}
    Set-UiLanguage 'ru'
    if ($updateText.Text -notmatch 'Быстрый поиск' -or $downloadBtn.Right -gt $laterBtn.Left) {throw 'Banner localization'}
    Save-UiProbe $updateBanner 'update-ru'
    $fixture=$script:Offer
    $laterBtn.PerformClick()
    if ($script:Offer -or $updateBanner.Visible -or $script:UpdateJob) {throw 'Deferral failed'}
    # Exercise the actual button while intercepting browser launch and the confirmation.
    function Ask-Yes {param($message) $script:ManualPrompt=$message; return $script:AcceptManual}
    function Start-Process {param($FilePath,$ErrorAction) $script:ManualTarget=$FilePath}
    foreach ($accept in $false,$true) {
        $script:ManualPrompt=$script:ManualTarget=$null
        $script:AcceptManual=$accept
        $script:Offer=$fixture
        Show-UpdateBanner
        $downloadBtn.PerformClick()
        if ($script:ManualPrompt -notlike '*⟦UpdateManual⟧*' -or
            ($accept -and $script:ManualTarget -ne 'https://github.com/timortamm54/TweakDock/releases/tag/v1.2.0') -or
            (!$accept -and $script:ManualTarget)) {throw 'Manual update consent or URL'}
    }
    Write-Log 'QA manual URL and consent PASS (browser intercepted)'
    Set-Item Function:Read-ReleaseBytes -Value {throw 'Simulated offline'}
    Start-UpdateRequest
    $updateTimer.Stop()
    if (-not (Wait-TestOperation $script:UpdateJob.Handle 15000)) {throw 'Offline timeout'}
    Receive-UpdateResult
    if ($script:Offer -or $updateBanner.Visible -or $script:UpdateJob) {throw 'Offline UI failed'}
    $bad=[byte[]]::new(5000)
    $sha=[Security.Cryptography.SHA256]::Create()
    try { $hash=[BitConverter]::ToString($sha.ComputeHash($bad)).Replace('-','') } finally { $sha.Dispose() }
    $rejected=$false
    try { Save-OptimizerArchive @{size=$bad.Length;digest="sha256:$hash"} $bad }
    catch { $rejected=$_.Exception.InnerException -is [IO.InvalidDataException] }
    if (!$rejected) {throw 'Malformed update ZIP not rejected as expected'}
    Write-Log 'QA banner, defer, offline PASS'
    Write-Log 'QA malformed ZIP PASS'
}
function Assert-LanguageVisible {
    [Windows.Forms.Application]::DoEvents()
    $viewport=$homeBody.RectangleToScreen($homeBody.ClientRectangle)
    $picker=$fxRow.RectangleToScreen($languageBox.Bounds)
    if (!$viewport.Contains($picker)) { throw "Language switch clipped $picker in $viewport" }
}
function Test-LanguageMenu($lang,$zoom) {
    $homeBody.ScrollControlIntoView($fxRow)
    $languageBox.PerformClick()
    try {
        $languageMenu.Refresh()
        if (-not $languageMenu.Visible -or $languageBox.Right -gt $fxRow.Width -or $languageBox.Bottom -gt $fxRow.Height) {throw 'Language picker bounds'}
        $screenBounds=[Windows.Forms.Screen]::FromControl($form).WorkingArea
        if (-not $screenBounds.Contains($languageMenu.Bounds)) { throw 'Menu outside screen' }
        foreach ($b in @($languageBox)+@($languagePanel.Controls)) {
            $extent=[Windows.Forms.TextRenderer]::MeasureText($b.Text,$b.Font)
            if ($extent.Width+6 -gt $b.Width -or $extent.Height+4 -gt $b.Height -or $b.Bottom -gt $b.Parent.Height -or $b.Right -gt $b.Parent.Width) { throw "Menu clipped $($b.Text) $($b.Bounds) $($b.Parent.Size)" }
        }
        Save-UiProbe $languagePanel "languages-$lang-$zoom"
        Save-UiProbe $fxRow "effects-$lang-$zoom"
        $choice=$languagePanel.Controls[(@('ru','en').IndexOf($lang))]
        if ($choice.Tag.Kind -ne 'primary') {throw 'Active language'}
        $other=$languagePanel.Controls[1-$choice.TabIndex]
        $other.PerformClick()
        Assert-LanguageVisible
        if ($script:UiOptions.Language -eq $lang -or $languageMenu.Visible) {throw 'Language did not switch'}
        Show-LanguagePicker
        $choice.PerformClick()
        Assert-LanguageVisible
        Write-Log "QA picker viewport $lang zoom=$zoom width=$($form.Width) PASS"
        if ($languageMenu.Visible -or $script:UiOptions.Language -ne $lang) { throw 'Language click failed' }
    } finally { $languageMenu.Close(); $homeBody.AutoScrollPosition=[Drawing.Point]::Empty }
}

# Explicitly opted-in guest only. Use private fixtures, no user-selected paths.
function Test-GuestFileActions {
    if ($env:TWEAKDOCK_FIXTURES -ne '1') { return }
    if (!$UiTest -or $env:USERNAME -ne 'LabTester' -or $env:COMPUTERNAME -notin 'WOLAB10','WOLAB11' -or
        (Get-CimInstance Win32_ComputerSystem).Model -notlike '*VirtualBox*') { throw 'Expected isolated test guest' }
    $folder=Join-Path $script:LogDir ('Remove-'+[guid]::NewGuid().ToString('N'))
    [void][IO.Directory]::CreateDirectory($folder)
    if (Test-Protected $folder) {throw 'Protected fixture'}
    $data=[byte[]]::new(1MB)
    $state=@{Cancel=$false}
    foreach ($permanent in $false,$true) {
        foreach ($duplicates in $false,$true) {
            $id=[guid]::NewGuid().ToString('N')
            $path=Join-Path $folder "$id-target.bin"
            $keep=Join-Path $folder "$id-keep.bin"
            [IO.File]::WriteAllBytes($path,$data)
            if ($duplicates) { [IO.File]::WriteAllBytes($keep,$data) }
            $entries=[WinOptimizer.FileSearch]::Scan($folder,1,0,$script:ProtectedRoots,$state)
            $target=$entries | Where-Object FullName -eq $path
            $retained=$entries | Where-Object FullName -eq $keep
            if (!$target -or ($duplicates -and !$retained)) {throw 'Missing fixture'}
            $hash=$null
            if ($duplicates) {
                $hash=[WinOptimizer.FileSearch]::Hash($target,0,$script:ProtectedRoots,$state)
                $saved=$keep+'.saved'
                [IO.File]::Move($keep,$saved)
                try {
                    $denied=$false
                    try { [WinOptimizer.FileSearch]::Remove($target,$retained,$hash,$script:ProtectedRoots,$state,$permanent) } catch { $denied=$true }
                    if (!$denied -or ![IO.File]::Exists($path)) {throw 'Missing keeper accepted'}
                } finally { [IO.File]::Move($saved,$keep) }
                $data[0]=1
                [IO.File]::WriteAllBytes($keep,$data)
                [IO.File]::SetLastWriteTimeUtc($keep,$retained.LastWriteTimeUtc)
                $denied=$false
                try { [WinOptimizer.FileSearch]::Remove($target,$retained,$hash,$script:ProtectedRoots,$state,$permanent) } catch { $denied=$true }
                if (!$denied -or ![IO.File]::Exists($path)) {throw 'Changed keeper accepted'}
                $data[0]=0
                [IO.File]::WriteAllBytes($keep,$data)
                [IO.File]::SetLastWriteTimeUtc($keep,$retained.LastWriteTimeUtc)
            }
            $before=[Native.Win]::QueryBin([IO.Path]::GetPathRoot($path))
            [WinOptimizer.FileSearch]::Remove($target,$retained,$hash,$script:ProtectedRoots,$state,$permanent)
            $after=[Native.Win]::QueryBin([IO.Path]::GetPathRoot($path))
            if ([IO.File]::Exists($path) -or ($duplicates -and ![IO.File]::Exists($keep))) {throw 'File action failed'}
            if ($after.Items-$before.Items -ne [int](!$permanent)) {throw 'Recycle bin count mismatch'}
            Write-Log "QA removal permanent=$permanent duplicates=$duplicates PASS"
        }
    }
}
