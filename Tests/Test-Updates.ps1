param([switch]$Online,[switch]$DownloadRC)
$ErrorActionPreference='Stop'
. (Join-Path $PSScriptRoot '../Core/Updates.ps1')
function New-TestRelease($tag,$rc=$false,$draft=$false) {
    return @{tag_name=$tag;prerelease=$rc;draft=$draft;assets=@();body='- Fix'}
}
$patch=New-TestRelease 'v1.1.1'
if ((Select-OptimizerRelease $patch '1.1.0').Tag -ne 'v1.1.1' -or
    (Select-OptimizerRelease $patch $script:AppVersion)) {throw 'Patch version selection'}
$repo=Split-Path $PSScriptRoot -Parent
$build=[IO.File]::ReadAllText((Join-Path $repo 'Build-Exe.ps1'))
if (!$build.Contains("-version '$script:AppVersion.0'")) {throw 'Build version mismatch'}
foreach ($lang in 'ru','en') {
    $caption=(Get-Content (Join-Path $repo "Locales/$lang.json") -Raw -Encoding UTF8 | ConvertFrom-Json).Version11
    if (!$caption.EndsWith(" $script:AppVersion")) {throw "UI version mismatch $lang"}
}
Write-Output 'PASS patch upgrade and version consistency'
$versions=@((New-TestRelease 'v1.1.0'),(New-TestRelease 'v1.1.0-rc.2' $true),(New-TestRelease 'v2.0.0' $false $true),(New-TestRelease 'v1.2.0-rc.1' $true),(New-TestRelease 'v1.2.3' $true),(New-TestRelease 'v1.0.1'))
foreach ($case in @(
    @('1.0.0','v1.1.0'),@('1.1.0',$null),@('1.1.1',$null),@('1.1.0-rc.1','v1.2.0-rc.1')
)) {
    if ((Select-OptimizerRelease $versions $case[0]).Tag -ne $case[1]) { throw "Channel $case" }
}
if ((Select-OptimizerRelease $versions[0] '1.1.0-rc.10').Tag -ne 'v1.1.0') {throw 'RC to stable'}
if ((Select-OptimizerRelease (New-TestRelease 'v1.1.0-rc.10' $true) '1.1.0-rc.2').Tag -ne 'v1.1.0-rc.10') {throw 'RC order'}
$invalid=New-TestRelease 'v1.2.0'
$invalid.assets=@(@{name='WinOptimizer-1.2.0.zip';browser_download_url='https://invalid.example/bad';state='uploaded';size=9999;digest='sha256:'+('a'*64)})
if ((Select-OptimizerRelease $invalid '1.1.0').Asset) { throw 'Spoofed URL' }
$bad=[byte[]]::new(5000)
$sha=[Security.Cryptography.SHA256]::Create()
try { $matching=[BitConverter]::ToString($sha.ComputeHash($bad)).Replace('-','') } finally { $sha.Dispose() }
foreach ($hash in ('b'*64),$matching) {
    $rejected=$false
    try { Save-OptimizerArchive @{size=5000;digest="sha256:$hash"} $bad } catch { $rejected=$_.Exception.Message -in 'Invalid digest','Invalid executable','Missing executable' -or $_.Exception.InnerException -is [IO.InvalidDataException] }
    if (-not $rejected) {throw 'Invalid package accepted or unexpected error'}
}
Write-Output 'PASS current, old, new, draft, RC ordering, stable, spoofed asset, bad digest and invalid archive'
foreach ($name in 'WinOptimizer','TweakDock') {
    $candidate=New-TestRelease 'v1.2.0'
    $base="https://github.com/timortamm54/$name/releases"
    $candidate.html_url="$base/tag/v1.2.0"
    $candidate.assets=@(@{name="$name-1.2.0.zip";browser_download_url="$base/download/v1.2.0/$name-1.2.0.zip";state='uploaded';size=9999;digest='sha256:'+('a'*64)})
    $selected=Select-OptimizerRelease $candidate '1.1.0'
    if ($selected.Page -cne $candidate.html_url -or !$selected.Asset) {throw "Rename $name"}
    $candidate.html_url='https://invalid.example/tag/v1.2.0'
    if (Select-OptimizerRelease $candidate '1.1.0') {throw 'Foreign release page'}
}
Write-Output 'PASS both repository names, page and asset validation'
if ($Online) {
    $offer=Invoke-UpdateRequest '1.0.0-rc.1' $null
    if (-not $offer.Asset) {throw 'Expected RC archive'}
    $offer.Page
    if ($DownloadRC) {
        $path=Invoke-UpdateRequest $null $offer.Asset
        Get-FileHash $path | Format-List Hash,Path
    }
}
function Read-ReleaseBytes {throw 'Offline'}
$offline=$false
try {Invoke-UpdateRequest '1.1.0' $null} catch {$offline=$_.Exception.Message -eq 'Offline'}
if (-not $offline) {throw 'Network failure not propagated'}
Write-Output 'PASS offline transport'
