# Run with Windows PowerShell 5.1. Uses synthetic files, test doubles and a private HKCU key.
[CmdletBinding()]
param([switch]$RecycleFixture)
$ErrorActionPreference = 'Stop'
if ($PSVersionTable.PSEdition -ne 'Desktop') { throw 'Use Windows PowerShell 5.1.' }
$project = Split-Path $PSScriptRoot -Parent
$main = Join-Path $project 'WinOptimizer.ps1'
function Assert($condition,[string]$message) {
    if (-not $condition) { throw "FAIL: $message" }
    Write-Host "PASS: $message"
}
function Assert-Throws($action,[string]$message) {
    $caught = $false
    try { & $action } catch { $caught = $true }
    Assert $caught $message
}
foreach ($file in (Get-ChildItem -LiteralPath $project -Filter '*.ps1' -Recurse)) {
    # Windows PowerShell 5.1 otherwise decodes UTF-8 literals with the system code page.
    if ([BitConverter]::ToString([IO.File]::ReadAllBytes($file.FullName),0,3) -ne 'EF-BB-BF') {
        throw "Missing UTF-8 BOM: $($file.Name)"
    }
    $tokens=$null; $errors=$null
    $ast=[Management.Automation.Language.Parser]::ParseFile($file.FullName,[ref]$tokens,[ref]$errors)
    if ($errors.Count) { throw ($errors -join [Environment]::NewLine) }
    if ($file.FullName -eq $main) { $mainAst=$ast }
}
Write-Host 'PASS: UTF-8 BOM in Windows PowerShell scripts'
Write-Host 'PASS: Windows PowerShell 5.1 parser'
. (Join-Path $project 'Core/Localization.ps1')
. (Join-Path $project 'Core/TweakState.ps1')
# Load the actual functions without invoking the optimizer or elevating the test process.
$functions=$mainAst.FindAll({param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst]},$false)
foreach ($function in $functions) { . ([scriptblock]::Create($function.Extent.Text)) }
Add-Type -TypeDefinition ([IO.File]::ReadAllText((Join-Path $project 'Core/FileSearch.cs')))
$ru=@($script:Resources.ru.PSObject.Properties.Name | Sort-Object)
$en=@($script:Resources.en.PSObject.Properties.Name | Sort-Object)
Assert (-not (Compare-Object $ru $en)) 'Both languages expose the same keys'
foreach ($file in @($main,(Join-Path $project 'Core/TweakState.ps1'),(Join-Path $project 'Core/FileSearch.cs'))) {
    foreach ($match in [regex]::Matches([IO.File]::ReadAllText($file),'⟦([A-Za-z0-9]+)⟧')) {
        if (-not $script:Resources.en.PSObject.Properties[$match.Groups[1].Value]) { throw "Missing $($match.Value) in $file" }
    }
}
$script:Sync=[hashtable]::Synchronized(@{Cancel=$false;Progress=''})
$id=[guid]::NewGuid().ToString()
$testParent=[IO.Path]::GetFullPath([IO.Path]::GetTempPath()).TrimEnd('\')
$root=[IO.Directory]::CreateDirectory((Join-Path $testParent ("WinOptimizer fixture " + $id))).FullName
$script:LogFile=Join-Path $root 'run.log'
$script:ProtectedRoots=@((Join-Path $root 'protected'))
$key='HKCU:\Software\WinOptimizerTest-'+$id
try {
    $filesDir=[IO.Directory]::CreateDirectory((Join-Path $root 'файлы')).FullName
    $bytes=New-Object byte[] 70000
    foreach ($name in 'a','b','c') { [IO.File]::WriteAllBytes((Join-Path $filesDir $name),$bytes) }
    $bytes[69999]=1
    [IO.File]::WriteAllBytes((Join-Path $filesDir 'different-tail'),$bytes)
    [IO.File]::WriteAllText((Join-Path $filesDir 'small'),'x')
    Add-Type -Namespace Fixture -Name Paths -MemberDefinition @"
[DllImport("kernel32.dll",CharSet=CharSet.Unicode,SetLastError=true)]
public static extern bool CopyFileW(string from, string to, bool failIfExists);
[DllImport("kernel32.dll",CharSet=CharSet.Unicode,SetLastError=true)]
public static extern bool DeleteFileW(string path);
[DllImport("kernel32.dll",CharSet=CharSet.Unicode,SetLastError=true)]
public static extern bool CreateHardLinkW(string path, string existingFile, IntPtr reserved);
"@
    $nativePath='\\?\'+$filesDir+'\'+('z'*220)+'.bin'
    $sample=Join-Path $filesDir 'a'
    Assert ([Fixture.Paths]::CopyFileW($sample,$nativePath,$true)) 'Created a long-path test file'
    try {
        $longFile=Find-Files $filesDir 1 | ForEach-Object { $_ } | Where-Object { $_.FullName.Length -gt 260 } | Select-Object -First 1
        Assert ($longFile.FullName.Length -gt 260 -and (Get-HashOf $longFile 0).Length -eq 95) 'Hash and enumerate paths beyond MAX_PATH'
    } finally { [void][Fixture.Paths]::DeleteFileW($nativePath) }
    $link=Join-Path $filesDir 'alias'
    Assert ([Fixture.Paths]::CreateHardLinkW($link,$sample,[IntPtr]::Zero)) 'Created a hard-link test file'
    try {
        $linked=@(Find-DuplicateGroups $filesDir 1)
        Assert ($linked.Count -eq 1 -and $linked[0].Files.Count -eq 2) 'Hard links are not counted as separate copies'
    } finally { [IO.File]::Delete($link) }
    $files=Find-Files $filesDir 100
    Assert ($files.Count -eq 4 -and $files[0].Length -eq 70000) '64-bit file length and inclusive size filter'
    $list=Find-Files $filesDir 0 2
    Assert ($list.Count -eq 2 -and $Sync.Matched -eq 5) 'Bounded results retain total match count'
    $groups=@(Find-DuplicateGroups $filesDir 1)
    Assert ($groups.Count -eq 1 -and $groups[0].Files.Count -eq 3) 'Identical prefixes with different tails are separated'
    $first=$groups[0].Files[0]
    $second=$groups[0].Files[1]
    $locked=[IO.File]::Open($first.FullName,'Open','ReadWrite','None')
    try {
        Assert ($null -eq (Get-HashOf $first 0)) 'Read errors cannot produce a duplicate hash'
        Assert (@(Find-DuplicateGroups $filesDir 1)[0].Files.Count -eq 2) 'Locked files are excluded'
    } finally { $locked.Dispose() }
    [IO.File]::AppendAllText($second.FullName,'changed')
    Assert ($null -eq (Get-HashOf $second 0)) 'File changed since enumeration is rejected'
    Assert-Throws { [WinOptimizer.FileSearch]::Recycle($first,$second,$groups[0].Hash,$script:ProtectedRoots,$Sync) } 'Changed keeper prevents recycling'
    Assert ([IO.File]::Exists($first.FullName)) 'Original remains after rejected removal'
    $guard=New-Object WinOptimizer.RecycleProgress
    Assert-Throws { $guard.PreDeleteItem(0,[IntPtr]::Zero) } 'Shell requests for permanent deletion are refused'
    if ($RecycleFixture) {
        # This leaves one uniquely named synthetic fixture in the current user's Recycle Bin.
        $fixture=Join-Path $filesDir ("WinOptimizer-$id.bin")
        [IO.File]::WriteAllBytes($fixture,$bytes)
        $entry=(Find-Files $filesDir 1) | Where-Object FullName -eq $fixture
        [WinOptimizer.FileSearch]::Recycle($entry,$null,$null,$script:ProtectedRoots,$Sync)
        Assert (-not [IO.File]::Exists($fixture)) 'Shell acknowledged recycling the synthetic file'
    }
    $Sync.Cancel=$true
    Assert ((Find-Files $filesDir 0).Count -eq 0) 'Canceled enumeration yields no scan results'
    Assert ($null -eq (Get-HashOf $first 0)) 'Canceled hash yields no digest'
    $Sync.Cancel=$false
    [void][IO.Directory]::CreateDirectory($script:ProtectedRoots[0])
    Assert (Test-Protected $script:ProtectedRoots[0]) 'Protected root blocked'
    Assert (Test-Protected ($filesDir+'\..\protected')) 'Traversal never bypasses protection'
    $target=@{ Type='Temp'; Paths=@($filesDir) }
    Assert ((Get-CleanSize $target) -gt 0) 'Synthetic cleanup target size measured'
    Clear-Target $target
    Assert ((Get-CleanSize $target) -eq 0 -and [IO.Directory]::Exists($filesDir)) 'Only contents of synthetic cleanup root removed'

    $script:JournalText=$null
    function Read-TweakJournal {
        if ($script:JournalText) { return [Management.Automation.PSSerializer]::Deserialize($script:JournalText) }
        return @{Baseline=@{}; Last=@(); Pending=$false}
    }
    function Save-TweakJournal($journal) { $script:JournalText=[Management.Automation.PSSerializer]::Serialize($journal,16) }
    Set-Reg $key 'Original' '%TEMP%' ExpandString
    $shellKey=$key+'\Shell\InprocServer32'
    $shellItem=@{Id='ctxmenu';Name='test';Items=,(R1 $shellKey '' '' $null 'String')}
    Set-Reg $shellKey 'Other' 'keep' String
    Set-Reg $shellKey '(default)' 'literal' String
    Invoke-TweakBatch @(@{T=$shellItem;Enable=$true}) $null $false
    Assert ((Get-ValueSnapshot $shellKey '').Exists) 'Empty unnamed shell value applied'
    Invoke-TweakBatch $null @($shellItem) $true
    Assert (-not (Get-ValueSnapshot $shellKey '').Exists -and (Get-ValueSnapshot $shellKey Other).Value -ceq 'keep') 'Undo removes only the unnamed shell value'
    Assert ((Get-ValueSnapshot $shellKey '(default)').Value -ceq 'literal') 'Literal (default) remains distinct from unnamed value'
    Set-Reg $shellKey '' 'previous' String
    Invoke-TweakBatch @(@{T=$shellItem;Enable=$true}) $null $false
    Invoke-TweakBatch $null @($shellItem) $true
    Assert ((Get-ValueSnapshot $shellKey '').Value -ceq 'previous') 'Undo preserves existing shell registration'
    $single=@{Id='single'; Name='single'; Items=,(R1 $key 'Single' 1 0)}
    Invoke-TweakBatch @(@{T=$single;Enable=$true}) $null $false
    Invoke-TweakBatch @(@{T=$single;Enable=$false}) $null $false
    Assert (-not (Get-ValueSnapshot $key Single).Exists) 'Unchecking restores the original missing value'
    Invoke-TweakBatch $null @($single) $true
    Assert ((Get-ValueSnapshot $key Single).Value -eq 1) 'Undo of unchecking restores both value and baseline'
    Invoke-TweakBatch @(@{T=$single;Enable=$false}) $null $false
    $item=@{Id='test'; Name='test'; Items=@((R1 $key 'Original' 1 0),(R1 ($key+'\Child') 'NewValue' 1 0))}
    Invoke-TweakBatch @(@{T=$item;Enable=$true}) $null $false
    Assert (Test-Tweak $item -Strict) 'Registry batch applied and verified'
    Invoke-TweakBatch $null @($item) $true
    $original=Get-ValueSnapshot $key Original
    Assert ($original.Kind -eq 'ExpandString' -and $original.Value -ceq '%TEMP%') 'Undo restores raw expandable value and type'
    Assert (-not (Test-Path -LiteralPath ($key+'\Child'))) 'Undo restores missing key and value'
    Set-Reg $key 'Managed' 91
    & {
        $script:RealSet = ${function:Set-Reg}
        $script:DeniedWrites = 0
        function Set-Reg($Path,$Name,$Value,$Type) {
            if ($Name -eq 'Managed') { $script:DeniedWrites++; throw 'simulated access denied' }
            & $script:RealSet $Path $Name $Value $Type
        }
        $managed=@{Id='mixed';Name='mixed';Items=@((R1 $key 'BeforeManaged' 1 0),(R1 $key 'Managed' 1 0))}
        Assert-Throws { Invoke-TweakBatch @(@{T=$managed;Enable=$true}) $null $false } 'Managed parameter rejects write'
        Assert (-not (Get-ValueSnapshot $key BeforeManaged).Exists) 'Access denial does not leave earlier values changed'
        Assert ($script:DeniedWrites -eq 1 -and -not (Read-TweakJournal).Pending) 'Rollback does not rewrite an unchanged managed value'
    }
    $invalid=@{Id='invalid'; Name='invalid'; Items=@((R1 $key 'Partial' 1 0),(R1 $key 'Broken' 'not a number' 0))}
    Assert-Throws { Invoke-TweakBatch @(@{T=$invalid;Enable=$true},@{T=$item;Enable=$true}) $null $false } 'A failing operation stops the batch'
    Assert (-not (Get-ValueSnapshot $key Partial).Exists -and (Get-ValueSnapshot $key Original).Kind -eq 'ExpandString') 'Failed partial write rolled back, following operation skipped'

    $pair = @(@{T=$single;Enable=$true},@{T=$item;Enable=$true})
    Invoke-TweakBatch $pair $null $false
    Assert-Throws { Invoke-TweakBatch $null @($item) $true } 'Incomplete undo fails when the catalog is missing a setting'
    $partial = Read-TweakJournal
    Assert ($partial.Pending -and $partial.Last.Count -eq 1 -and $partial.Last[0].Before.Id -eq 'single') 'Undo works backwards and journals remaining operations'
    Assert-Throws { Invoke-TweakBatch $pair $null $false } 'Interrupted undo blocks further changes'
    Invoke-TweakBatch $null @($single,$item) $true
    $complete=Read-TweakJournal
    Assert (-not $complete.Pending -and -not $complete.Last.Count -and -not (Get-ValueSnapshot $key Single).Exists) 'Undo can resume without repeating completed steps'
    & {
        function Get-SvcBackup { return $null }
        $restore=@{T=@{Id='diagtrack';Svc='DiagTrack'};Enable=$false}
        Assert-Throws { Invoke-TweakBatch @($pair[0],$restore) $null $false } 'Unknown legacy service startup type blocks the batch'
        Assert (-not (Get-ValueSnapshot $key Single).Exists) 'Service preflight ran before the first write'
    }
    & {
        $script:Reads=0
        function Get-ScheduledTask {
            $script:Reads++
            @{TaskPath='\Other\';TaskName='One';State='Ready'}
            @{TaskPath='\Fixture\';TaskName='Two';State='Disabled'}
            @{TaskPath='\Fixture\';TaskName='One';State='Ready'}
        }
        $tasks=@(Get-ExistingTasks @('\Fixture\One','\Fixture\Absent','\Fixture\Two'))
        Assert ($script:Reads -eq 1 -and $tasks.Count -eq 2) 'Read scheduled task inventory once'
        Assert ($tasks[0].TaskPath -eq '\Fixture\' -and $tasks[0].TaskName -eq 'One' -and $tasks[1].TaskName -eq 'Two') 'Match tasks by full path in catalog order'
    }
    & {
        $script:TestTask='Ready'
        function Get-ExistingTasks { @{TaskPath='\Fixture\';TaskName='One';State=$script:TestTask} }
        function Get-ScheduledTask($TaskPath,$TaskName) {
            if ($TaskName -ne 'One' -or $TaskPath -ne '\Fixture\') { throw 'Unexpected task' }
            return @{State=$script:TestTask}
        }
        function Disable-ScheduledTask($TaskPath,$TaskName) { $script:TestTask='Disabled' }
        function Enable-ScheduledTask($TaskPath,$TaskName) { $script:TestTask='Ready' }
        $taskTweak=@{Id='fixturetask';Name='fixture';Tasks=@('\Fixture\One','\Fixture\Absent')}
        Invoke-TweakBatch @(@{T=$taskTweak;Enable=$true}) $null $false
        Assert ($script:TestTask -eq 'Disabled') 'Only snapshotted tasks are modified (test double)'
        Invoke-TweakBatch $null @($taskTweak) $true
        Assert ($script:TestTask -eq 'Ready') 'Task enabled state restored (test double)'
    }
    & {
        $script:RestoredFrequency=$null
        function Get-ValueSnapshot { return @{Exists=$true; Value=48; Kind='DWord'} }
        function Set-Reg { }
        function Restore-ValueSnapshot($snapshot) { $script:RestoredFrequency=$snapshot }
        function Get-CimInstance {
            if ($script:RestoredFrequency) { return @{Description='test';SequenceNumber=$script:sequence} }
            @{Description='test';SequenceNumber=5}
        }
        function Invoke-CimMethod($OperationTimeoutSec,$Arguments,$MethodName) {
            $script:deadline=$OperationTimeoutSec
            if ($script:mode -eq 'timeout') { throw 'simulated timeout' }
            if ($script:mode -eq 'refused') { return @{ReturnValue=1} }
            @{ReturnValue=0}
        }
        $script:mode='timeout'
        Assert (-not (New-RestorePoint 'test')) 'Restore point failure reported'
        Assert ($script:deadline -eq 120 -and $script:RestoredFrequency.Value -eq 48 -and $script:RestoredFrequency.Exists) 'Bounded request restores frequency after exception'
        $script:mode='refused'
        $script:RestoredFrequency=$null
        Assert (-not (New-RestorePoint 'test') -and $script:RestoredFrequency.Value -eq 48) 'Nonzero provider status refused'
        $script:mode='created'
        $script:RestoredFrequency=$null
        $script:sequence=6
        Assert (New-RestorePoint 'test') 'New sequence verified after restoring frequency'
        $script:RestoredFrequency=$null
        $script:sequence=5
        $script:Sync.Cancel=$true
        try { Assert (-not (New-RestorePoint 'test')) 'Matching old point is insufficient' }
        finally { $script:Sync.Cancel=$false }
    }
    & {
        $script:SvcMode='Disabled'; $script:SvcRunning=$true; $script:Delay=$null
        function Set-Service($Name,$StartupType) { $script:SvcMode=$StartupType }
        function Stop-Service($Name) { $script:SvcRunning=$false }
        function Start-Service($Name) { $script:SvcRunning=$true }
        function Restore-ValueSnapshot($value) { $script:Delay=$value }
        function Get-TweakSnapshot { @{Start=3;Running=$script:SvcRunning} }
        $t=@{Id='diagtrack';Svc='DiagTrack'}
        Restore-TweakSnapshot $t @{Id='diagtrack';Start=3;Running=$false;Delay=@{Path='HKLM:\SYSTEM\CurrentControlSet\Services\DiagTrack';Name='DelayedAutoStart';Exists=$true;Kind='DWord';Value=0;Missing=@()}}
        Assert ($script:SvcMode -eq 'Manual' -and -not $script:SvcRunning -and $script:Delay.Exists) 'DiagTrack restores manual, stopped and delayed-start metadata (test double)'
    }
    & powershell.exe -STA -NoProfile -ExecutionPolicy Bypass -File $main -SmokeTest
    Assert ($LASTEXITCODE -eq 17) 'PS1 opens the form, changes both languages, persists settings and runs a worker'
} finally {
    # Fixed, generated fixture names only. Check the actual parent before recursive cleanup.
    if ([IO.Path]::GetDirectoryName($root) -eq $testParent -and [IO.Path]::GetFileName($root) -eq ('WinOptimizer fixture '+$id)) {
        Remove-Item -LiteralPath $root -Recurse -Force
    }
    if ($key -ceq ('HKCU:\Software\WinOptimizerTest-'+$id) -and (Test-Path -LiteralPath $key)) {
        Remove-Item -LiteralPath $key -Recurse -Force
    }
}
