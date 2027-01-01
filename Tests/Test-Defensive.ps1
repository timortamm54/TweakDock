# Windows PowerShell 5.1. Offline regression tests. No OS changes. Only the temporary fixture is removed.
$ErrorActionPreference='Stop'
$root=Split-Path $PSScriptRoot -Parent
. "$root\Core\Updates.ps1"
. "$root\Core\TweakState.ps1"
$errors=$null
$ast=[Management.Automation.Language.Parser]::ParseFile("$root\WinOptimizer.ps1",[ref]$null,[ref]$errors)
if ($errors.Count) { throw $errors[0] }
foreach ($f in $ast.FindAll({param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst]},$false)) {
    if ($f.Name -in 'Clear-Target','Test-LinkPath','Get-ItemSize','Start-Tool') {
        . ([scriptblock]::Create($f.Extent.Text))
    }
}
Add-Type -TypeDefinition ([IO.File]::ReadAllText("$root\Core\FileSearch.cs"))
$script:failures=0
function Check($condition,$name) {
    if ($condition) { Write-Output "PASS $name" }
    else { $script:failures++; Write-Output "FAIL $name" }
}
function Write-Log($message) { $script:lastLog=$message }
$script:Sync=@{Cancel=$false}
$script:deletes=0
function Get-Targets {
    foreach ($n in 1,2) {
        $fake=[pscustomobject]@{FullName=$PSCommandPath;Attributes=[IO.FileAttributes]::Normal;PSIsContainer=$false}
        $fake | Add-Member ScriptMethod Delete { $script:deletes++; $script:Sync.Cancel=$true }
        $fake
    }
}
$script:Sync.Cancel=$true
Clear-Target @{Type='Files'}
Check ($script:deletes -eq 0) 'No single-file cleanup after cancellation'
$script:deletes=0
$script:Sync.Cancel=$false
Clear-Target @{Type='Files'}
Check ($script:deletes -eq 1) 'Stop before the next cleanup item'
$script:Sync.Cancel=$false
Check ((Get-ItemSize ([pscustomobject]@{Attributes=[IO.FileAttributes]::System;Length=72})) -eq 0) 'Protected files excluded from cleanup estimates'
$rejected=$false
try { [void][WinOptimizer.FileSearch]::Scan($PSCommandPath,0,10,@(),$script:Sync) }
catch { $rejected=$_.Exception.GetBaseException().Message -eq '⟦ProtectedFoldersCannotBeScanned⟧' }
Check $rejected 'File rejected as scan directory'
Check (![WinOptimizer.FileSearch]::CanScan('relative',@())) 'Reject relative directory'
Check (![WinOptimizer.FileSearch]::CanScan(($root+'\..\'),@())) 'Reject traversal'
Check (![WinOptimizer.FileSearch]::CanScan($root,@($root))) 'Respect configured protected roots'
$script:restores=0
function Restore-ValueSnapshot($entry) { $script:restores++ }
$t=@{Id='fixture';Items=@(@('HKCU:\TestOnly','one',1,0,'DWord'),@('HKCU:\TestOnly','two',1,0,'DWord'))}
$one=@{Path='HKCU:\TestOnly';Name='one';Missing=@();Exists=$false}
$two=@{Path='HKCU:\TestOnly';Name='two';Missing=@();Exists=$false}
function Check-Undo($values,$expected,$label) {
    $script:restores=0
    $denied=$false
    try { Restore-TweakSnapshot $t @{Id='fixture';Values=$values} }
    catch { if ($_.Exception.Message -ne '⟦JournalMismatch⟧') { throw }; $denied=$true }
    Check ($script:restores -eq $expected -and ($denied -eq ($expected -eq 0))) $label
}
Check-Undo @($one,$two) 2 'Complete undo snapshot accepted'
Check-Undo @($one) 0 'Incomplete undo rejected before any write'
Check-Undo @($two,$one) 0 'Wrong snapshot names rejected'
$wrong=$two.Clone()
$wrong.Missing=@('HKCU:\OtherFixture')
Check-Undo @($one,$wrong) 0 'Unrelated missing-key path rejected'
$script:launch=$null
function Start-Process { param($FilePath,$ArgumentList) $script:launch=$FilePath }
Start-Tool 'test' 'cleanmgr.exe'
Check ($script:launch -eq (Join-Path ([Environment]::SystemDirectory) 'cleanmgr.exe')) 'Maintenance resolves Windows tool by absolute path'
$base='https://github.com/timortamm54/TweakDock/releases'
function Check-ArchiveChoice($tag,$name,$expected) {
    $a=@{name=$name;browser_download_url="$base/download/$tag/$name";state='uploaded';size=9999;digest='sha256:'+('a'*64)}
    $r=@{tag_name=$tag;draft=$false;prerelease=($tag -like '*-rc*');html_url="$base/tag/$tag";assets=@($a)}
    $offer=Select-OptimizerRelease @($r) '1.0.0-rc.1'
    Check ($offer.Tag -eq $tag -and [bool]$offer.Asset -eq $expected) "Asset $name on $tag (download=$expected)"
}
Check-ArchiveChoice 'v1.1.0' 'TweakDock-1.1.0.zip' $true
Check-ArchiveChoice 'v1.1.0' 'TweakDock-1.0.0.zip' $false
Check-ArchiveChoice 'v1.1.0' 'TweakDock-1.1.0-rc.1.zip' $false
Check-ArchiveChoice 'v1.1.0-rc.1' 'WinOptimizer-1.1-RC.zip' $true


# All service and scheduler cmdlets are replaced in this scope.
& {
    $script:mode='Disabled'
    $script:running=$true
    $script:serviceWrites=0
    function Set-Service($Name,$StartupType) { $script:serviceWrites++; $script:mode=$StartupType }
    function Start-Service($Name) { $script:running=$true }
    function Stop-Service($Name) { $script:running=$false }
    function Get-TweakSnapshot { @{Start=3;Running=$script:running} }
    $svc=@{Id='diagtrack';Svc='DiagTrack'}
    $delay=@{Path='HKLM:\SYSTEM\CurrentControlSet\Services\DiagTrack';Name='DelayedAutoStart';Exists=$true;Kind='DWord';Value=0;Missing=@()}
    $before=@{Id='diagtrack';Start=3;Running=$false;Delay=$delay}
    Restore-TweakSnapshot $svc $before
    Check ($script:serviceWrites -eq 1 -and $script:mode -eq 'Manual' -and !$script:running) 'Restore manual and stopped service (test double)'
    $delay.Path='HKLM:\TestOnly'
    $denied=$false
    try { Restore-TweakSnapshot $svc $before } catch { $denied=$_.Exception.Message -eq '⟦JournalMismatch⟧' }
    Check ($denied -and $script:serviceWrites -eq 1) 'Reject unrelated service metadata before mutation'
    $script:taskWrites=0
    $script:taskState='Disabled'
    function Get-ScheduledTask { @{State=$script:taskState} }
    function Enable-ScheduledTask { $script:taskWrites++; $script:taskState='Ready' }
    function Disable-ScheduledTask { $script:taskWrites++; $script:taskState='Disabled' }
    $task=@{Id='scheduler';Tasks=@('\TestOnly\One')}
    $original=@{Name='One';Path='\TestOnly\';Enabled=$true}
    $unexpected=@{Name='Two';Path='\TestOnly\';Enabled=$true}
    $denied=$false
    try { Restore-TweakSnapshot $task @{Id='scheduler';Tasks=@($original,$unexpected)} }
    catch { $denied=$_.Exception.Message -eq '⟦JournalMismatch⟧' }
    Check ($denied -and !$script:taskWrites) 'Reject unrelated task before mutation'
    Restore-TweakSnapshot $task @{Id='scheduler';Tasks=@($original)}
    Check ($script:taskWrites -eq 1 -and $script:taskState -eq 'Ready') 'Restore only the recorded task (test double)'
}


# Cancellation is cooperative. Finish one operation and keep the rest resumable.
& {
    $script:journal=@{Last=@();Pending=$false;Baseline=@{}}
    $script:writes=0
    function Read-TweakJournal { $script:journal }
    function Save-TweakJournal($j) { $script:journal=$j }
    function Get-TweakSnapshot($t) { $script:Sync.Cancel=$true; @{Id=$t.Id} }
    function Invoke-Tweak { $script:writes++ }
    function Assert-TweakTarget {}
    function Restore-TweakSnapshot { $script:writes++; $script:Sync.Cancel=$true }
    $item=@{Id='test';Name='test'}
    Invoke-TweakBatch @(@{T=$item;Enable=$true}) $null $false
    Check (!$script:writes -and !$script:journal.Last.Count) 'Cancel during snapshot prevents applying the change'
    $script:Sync.Cancel=$false
    $script:writes=0
    $script:journal.Last=@(@{Before=@{Id='test'}},@{Before=@{Id='other'}})
    $catalog=@($item,@{Id='other';Name='other'})
    Invoke-TweakBatch $null $catalog $true
    Check ($script:writes -eq 1 -and $script:journal.Pending -and $script:journal.Last.Count -eq 1) 'Cancel undo between entries retains pending journal'
    $script:Sync.Cancel=$false
    if ($script:journal.Pending) { Invoke-TweakBatch $null $catalog $true }
    Check ($script:writes -eq 2 -and !$script:journal.Pending -and !$script:journal.Last.Count) 'Resume undo only for remaining entries'
    $script:Sync.Cancel=$false
}

# Round-trip the journal through the same serializer without touching any registry key.
$script:memoryJournal=@{Exists=$false}
function Set-Reg($path,$name,$value,$kind) { $script:memoryJournal=@{Exists=$true;Kind=$kind;Value=$value} }
function Get-ValueSnapshot { return $script:memoryJournal }
$journal=Read-TweakJournal
Save-TweakJournal $journal
$journal=Read-TweakJournal
Check ($journal.Last.Count -eq 0 -and !$journal.Pending) 'Empty journal survives serialization'
$journal.Last+=@{Before=@{Id='fixture';Values=@($one,$two)}}
$journal.Pending=$true
Save-TweakJournal $journal
$loaded=Read-TweakJournal
Check ($loaded.Last.Count -eq 1 -and $loaded.Pending) 'Pending undo survives serialization'
Check-Undo $loaded.Last[0].Before.Values 2 'Serialized snapshot can be restored'
$script:memoryJournal.Value=[Management.Automation.PSSerializer]::Serialize(@{Last=@();Pending=$false})
$denied=$false
try { $null=Read-TweakJournal } catch { $denied=$_.Exception.Message -eq '⟦JournalMismatch⟧' }
Check $denied 'Malformed journal does not silently reset baseline'
function Set-Reg {}
$denied=$false
try { Save-TweakJournal $journal } catch { $denied=$_.Exception.Message -eq '⟦JournalMismatch⟧' }
Check $denied 'A lost journal write fails verification'

# A canceled hash must not produce a digest even for an empty stream.
$testDir=[IO.Directory]::CreateDirectory((Join-Path ([IO.Path]::GetTempPath()) ('TweakDock-check-'+[guid]::NewGuid().ToString('N')))).FullName
$empty=Join-Path $testDir 'empty.txt'
$previousTemp=$env:TEMP
try {
    $env:TEMP=$testDir
    [IO.File]::WriteAllBytes($empty,[byte[]]@())
    $files=[WinOptimizer.FileSearch]::Scan($testDir,0,10,@(),$script:Sync)
    Check ($files.Count -eq 1) 'Local test directory accepted'
    $script:Sync.Cancel=$true
    $denied=$false
    try { $null=[WinOptimizer.FileSearch]::Hash($files[0],0,@(),$script:Sync) }
    catch { $denied=$_.Exception.GetBaseException() -is [OperationCanceledException] }
    Check $denied 'Canceled empty file returns no digest'
    $script:Sync.Cancel=$false
    Add-Type -AssemblyName System.IO.Compression
    $mem=[IO.MemoryStream]::new()
    try {
        $zip=[IO.Compression.ZipArchive]::new($mem,[IO.Compression.ZipArchiveMode]::Create,$true)
        try {
            $entry=$zip.CreateEntry('TweakDock.exe',[IO.Compression.CompressionLevel]::NoCompression)
            $stream=$entry.Open()
            try {
                $dummy=[byte[]]::new(8192)
                $dummy[0]=77; $dummy[1]=90
                $stream.Write($dummy,0,$dummy.Length)
            } finally { $stream.Dispose() }
        } finally { $zip.Dispose() }
        $bytes=$mem.ToArray()
    } finally { $mem.Dispose() }
    $sha=[Security.Cryptography.SHA256]::Create()
    try { $digest=[BitConverter]::ToString($sha.ComputeHash($bytes)).Replace('-','') } finally { $sha.Dispose() }
    $denied=$false
    try { $null=Save-OptimizerArchive @{size=$bytes.Length;digest="sha256:$digest"} $bytes }
    catch { $denied=$_.Exception.Message -eq 'Invalid executable' }
    Check ($denied -and ![IO.Directory]::GetFiles($testDir,'*.zip').Length) 'Matching digest alone cannot validate a malformed EXE'
} finally {
    $env:TEMP=$previousTemp
    [IO.File]::Delete($empty)
    [IO.Directory]::Delete($testDir,$false)
}
if ($script:failures) { throw "$script:failures regression checks failed" }
