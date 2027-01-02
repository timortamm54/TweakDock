# Windows PowerShell 5.1. Only public GitHub endpoints, no credentials or installer.
$script:AppVersion = '1.1.1'
function Convert-ReleaseVersion([string]$tag) {
    if ($tag -cnotmatch '\Av?(0|[1-9]\d{0,7})\.(0|[1-9]\d{0,7})\.(0|[1-9]\d{0,7})(?:-[rR][cC]\.?([1-9]\d{0,7}))?\z') { return }
    $revision = if ($Matches[4]) { [int]$Matches[4] } else { [int]::MaxValue }
    return [version]::new([int]$Matches[1],[int]$Matches[2],[int]$Matches[3],$revision)
}
function Select-OptimizerRelease($releases,[string]$current) {
    $installed = Convert-ReleaseVersion $current
    if (-not $installed) { return }
    $best = $installed
    $base = 'https://github.com/timortamm54/'
    $result = $null
    foreach ($r in $releases) {
        if ($r.draft -isnot [bool] -or $r.draft -or $r.prerelease -isnot [bool]) { continue }
        $tag = [string]$r.tag_name
        $candidate = Convert-ReleaseVersion $tag
        if (-not $candidate -or $candidate -le $best) { continue }
        $rc = $candidate.Revision -ne [int]::MaxValue
        if ($rc -ne $r.prerelease -or ($rc -and $installed.Revision -eq [int]::MaxValue)) { continue }
        # The numeric releases endpoint identifies the same repository across a rename.
        $repo=$base+'TweakDock/releases'
        if ($r.html_url -ceq ($base+"WinOptimizer/releases/tag/$tag")) { $repo=$base+'WinOptimizer/releases' }
        elseif ($r.html_url -and $r.html_url -cne "$repo/tag/$tag") { continue }
        $asset = $null
        foreach ($a in $r.assets) {
            if ($a.name -isnot [string] -or $a.name -cnotmatch '\A(?:TweakDock|WinOptimizer)-v?([0-9.]+(?:-[rR][cC][.0-9]*)?)(?:-x64)?\.zip\z') { continue }
            $label=$Matches[1]
            # The first published RC used a short name without the patch or RC number.
            $legacyRC=$a.name -ceq 'WinOptimizer-1.1-RC.zip' -and $tag -ceq 'v1.1.0-rc.1'
            if (!$legacyRC -and (Convert-ReleaseVersion $label) -ne $candidate) { continue }
            if ($a.browser_download_url -isnot [string] -or $a.digest -isnot [string] -or
                ($a.size -isnot [int] -and $a.size -isnot [long])) { continue }
            if ($a.browser_download_url -cne "$repo/download/$tag/$($a.name)" -or $a.state -ne 'uploaded') { continue }
            if ($a.size -lt 4096 -or $a.size -gt 64MB -or $a.digest -cnotmatch '\Asha256:[a-f0-9]{64}\z') { continue }
            $asset=$a
            break
        }
        $best = $candidate
        $result = @{Tag=$tag; Page="$repo/tag/$tag"; Asset=$asset; Body=[string]$r.body}
    }
    return $result
}
function Read-ReleaseBytes([uri]$uri,[int]$limit) {
    Add-Type -AssemblyName System.Net.Http
    $handler=[Net.Http.HttpClientHandler]::new()
    $handler.AllowAutoRedirect=$false
    $handler.UseCookies=$false
    if ($handler.PSObject.Properties['SslProtocols']) { $handler.SslProtocols=[Security.Authentication.SslProtocols]::Tls12 }
    $client=[Net.Http.HttpClient]::new($handler)
    $client.DefaultRequestHeaders.UserAgent.ParseAdd("TweakDock/$script:AppVersion")
    $client.MaxResponseContentBufferSize=$limit
    $timeout=[Threading.CancellationTokenSource]::new()
    $timeout.CancelAfter($(if ($uri.Host -eq 'api.github.com') {10000} else {60000}))
    try {
        for ($i=0;$i -lt 4;$i++) {
            if ($uri.Scheme -ne 'https' -or $uri.Port -ne 443 -or $uri.UserInfo -or
                $uri.Host -notin 'api.github.com','github.com','release-assets.githubusercontent.com','objects.githubusercontent.com') { throw 'Unexpected endpoint' }
            $response=$client.GetAsync($uri,$timeout.Token).GetAwaiter().GetResult()
            try {
                if ([int]$response.StatusCode -in 301,302,303,307,308) {
                    $uri=[uri]::new($uri,$response.Headers.Location)
                    continue
                }
                if ([int]$response.StatusCode -ne 200) { throw "HTTP $([int]$response.StatusCode)" }
                return ,$response.Content.ReadAsByteArrayAsync().GetAwaiter().GetResult()
            } finally { $response.Dispose() }
        }
        throw 'Redirect limit'
    } finally { $client.Dispose(); $timeout.Dispose() }
}
function Save-OptimizerArchive($asset,[byte[]]$bytes) {
    if ($bytes.Length -lt 4096 -or $bytes.Length -ne $asset.size -or $bytes.Length -gt 64MB) { throw 'Invalid size' }
    $sha=[Security.Cryptography.SHA256]::Create()
    try { $digest=[BitConverter]::ToString($sha.ComputeHash($bytes)).Replace('-','') } finally { $sha.Dispose() }
    if ($asset.digest -ne "sha256:$digest") { throw 'Invalid digest' }
    Add-Type -AssemblyName System.IO.Compression
    $memory=[IO.MemoryStream]::new($bytes,$false)
    try {
        $zip=[IO.Compression.ZipArchive]::new($memory)
        try {
            $count=0
            $total=0L
            $seen=@{}
            if ($zip.Entries.Count -gt 128) { throw 'Unexpected content' }
            foreach ($entry in $zip.Entries) {
                $name=$entry.FullName
                if ($name -cnotmatch '\A(?:(?:TweakDock|WinOptimizer)\.exe|(?:[A-Za-z0-9_-]+/)*[A-Za-z0-9_.-]+\.(?:md|txt)|LICENSE)\z' -or $seen[$name]) { throw 'Unexpected content' }
                $seen[$name]=$true
                if ($entry.Length -gt 128MB) { throw 'Archive too large' }
                $total+=$entry.Length
                if ($total -gt 128MB) { throw 'Archive too large' }
                # Read every entry to its declared length, including any documentation.
                $stream=$entry.Open()
                try {
                    $buffer=New-Object byte[] 65536
                    $length=0L
                    $isExe=$name -cin 'WinOptimizer.exe','TweakDock.exe'
                    if ($isExe) { $count++; $header=[IO.MemoryStream]::new() }
                    try {
                        while (($n=$stream.Read($buffer,0,$buffer.Length)) -gt 0) {
                            $length+=$n
                            if ($length -gt $entry.Length) { throw 'Invalid size' }
                            if ($isExe -and $header.Length -lt 65536) {
                                $header.Write($buffer,0,[Math]::Min($n,65536-[int]$header.Length))
                            }
                        }
                        if ($length -ne $entry.Length) { throw 'Invalid size' }
                        if ($isExe) {
                            $data=$header.ToArray()
                            if ($length -lt 4096 -or [BitConverter]::ToUInt16($data,0) -ne 0x5a4d) { throw 'Invalid executable' }
                            $pe=[BitConverter]::ToInt32($data,60)
                            if ($pe -lt 64 -or $pe -gt $data.Length-26 -or [BitConverter]::ToUInt32($data,$pe) -ne 0x4550 -or
                                [BitConverter]::ToUInt16($data,$pe+24) -notin 0x10b,0x20b) { throw 'Invalid executable' }
                        }
                    } finally { if ($isExe) { $header.Dispose() } }
                } finally { $stream.Dispose() }
            }
            if ($count -ne 1) { throw 'Missing executable' }
        } finally { $zip.Dispose() }
    } finally { $memory.Dispose() }
    # Keep the archive inert. Never extract, launch or replace anything.
    $path=Join-Path ([IO.Path]::GetTempPath()) ('TweakDock-'+[guid]::NewGuid().ToString('N')+'.zip')
    $out=[IO.File]::Open($path,'CreateNew','Write','None')
    try { $out.Write($bytes,0,$bytes.Length) } finally { $out.Dispose() }
    return $path
}
function Invoke-UpdateRequest($current,$asset) {
    if ($asset) {
        $bytes=Read-ReleaseBytes $asset.browser_download_url ([int]$asset.size)
        return Save-OptimizerArchive $asset $bytes
    }
    $raw=Read-ReleaseBytes 'https://api.github.com/repositories/1457599682/releases?per_page=100' 4MB
    $list=ConvertFrom-Json -InputObject ([Text.Encoding]::UTF8.GetString($raw))
    return Select-OptimizerRelease $list $current
}
function Start-UpdateRequest($asset=$null) {
    if ($script:UpdateJob) { return }
    $ps=[PowerShell]::Create()
    try {
        foreach ($name in 'Convert-ReleaseVersion','Select-OptimizerRelease','Read-ReleaseBytes','Save-OptimizerArchive','Invoke-UpdateRequest') {
            [void]$ps.AddScript("function $name {"+(Get-Command $name -CommandType Function).Definition+"}")
        }
        [void]$ps.AddScript('param($v,$a) $script:AppVersion=$v; $ErrorActionPreference="Stop"; Invoke-UpdateRequest $v $a').AddArgument($script:AppVersion).AddArgument($asset)
        $script:UpdateJob=@{PS=$ps; Handle=$ps.BeginInvoke(); Download=[bool]$asset}
        $updateTimer.Start()
    } catch { $ps.Dispose(); Write-Log '⟦UpdateUnavailable⟧'; if ($asset) { Show-ManualUpdate '⟦UpdateRejected⟧' } }
}
function Get-ReleaseSummary([string]$body) {
    $parts=@()
    $section=''
    foreach ($line in ($body -split '\r?\n')) {
        if ($line -match '^#+\s*(RU|EN)\b') { $section=$Matches[1]; continue }
        if ($section -and $section -ne $script:UiOptions.Language) { continue }
        if ($line -match '^\s*[-*+]\s+(.+)') {
            $item=($Matches[1] -replace '\[([^\]]+)\]\([^)]+\)','$1' -replace '[\p{C}*⟦⟧]','').Trim()
            if ($item) { $parts+=$item.Substring(0,[Math]::Min(82,$item.Length)) }
            if ($parts.Count -eq 2) { break }
        }
    }
    if ($parts.Count) { return '• '+($parts -join '   • ') }
    return Get-UiText '⟦UpdateDetails⟧'
}
function Show-UpdateBanner {
    if (-not $script:Offer) { return }
    $updateText.Text=(Get-UiText '⟦UpdateAvailable⟧')+$script:Offer.Tag+[Environment]::NewLine+(Get-ReleaseSummary $script:Offer.Body)
    $updateBanner.Visible=$true
    $updateBanner.PerformLayout()
}
function Show-ManualUpdate([string]$message) {
    $page=$script:Offer.Page
    $updateBanner.Visible=$false
    $script:Offer=$null
    if (Ask-Yes ($message+[Environment]::NewLine+[Environment]::NewLine+'⟦UpdateManual⟧')) {
        try { Start-Process -FilePath $page -ErrorAction Stop } catch { Show-Msg $page 'Warning' }
    }
}
function Receive-UpdateResult {
    $job=$script:UpdateJob
    if (-not $job -or -not $job.Handle.IsCompleted) { return }
    $updateTimer.Stop()
    $script:UpdateJob=$null
    $failed=$false
    try {
        $items=@($job.PS.EndInvoke($job.Handle))
        if ($job.PS.HadErrors) { $failed=$true }
    } catch { $failed=$true } finally { $job.PS.Dispose() }
    if ($job.Download) {
        $downloadBtn.Enabled=$laterBtn.Enabled=$true
        $downloadBtn.Text='⟦DownloadRelease⟧'
        if ($failed -or $items.Count -ne 1) { Show-ManualUpdate '⟦UpdateRejected⟧' }
        else { Show-ManualUpdate ('⟦UpdateSaved⟧'+[Environment]::NewLine+$items[0]) }
    } elseif ($failed) { if (-not $SmokeTest) { Write-Log '⟦UpdateUnavailable⟧' } }
    elseif ($items.Count) { $script:Offer=$items[0]; Show-UpdateBanner }
}
function Stop-UpdateRequest {
    $updateTimer.Dispose()
    if ($script:UpdateJob) {
        $ps=$script:UpdateJob.PS
        $script:UpdateJob=$null
        [void]$ps.BeginStop($null,$null)
        $ps.Dispose()
    }
}
