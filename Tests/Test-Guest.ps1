# Windows PowerShell 5.1. Run only on a fresh snapshot of the isolated VirtualBox guest.
[CmdletBinding()]
param([switch]$RunOnDisposableGuest,[switch]$IncludeSystemProfile,[switch]$ReleaseCheck,[switch]$OnlyUI,[switch]$SafeProfileCycle,
    [ValidateSet('Normal','Prepare','Restore')][string]$RebootStage='Normal',
    [ValidatePattern('^[0-9a-fA-F]{64}$')][string]$ExpectedExeSha256)
$ErrorActionPreference = 'Stop'
if (-not $RunOnDisposableGuest -or $env:COMPUTERNAME -notin 'WOLAB10','WOLAB11' -or
    $env:USERNAME -ne 'LabTester' -or (Get-CimInstance Win32_ComputerSystem).Model -notlike '*VirtualBox*' -or
    -not ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    throw 'Only run on the disposable WOLAB10 or WOLAB11 VirtualBox test guest as LabTester.'
}
if ($PSVersionTable.PSEdition -ne 'Desktop' -or -not [Environment]::Is64BitProcess) { throw 'Requires Windows PowerShell x64' }
if (Get-NetAdapter -Physical -ErrorAction SilentlyContinue) { throw 'Disconnect network adapters before the test' }

if ($SafeProfileCycle -and ($RebootStage -eq 'Normal' -or !$ReleaseCheck -or $IncludeSystemProfile -or $OnlyUI)) {
    throw 'Use SafeProfileCycle with ReleaseCheck and Prepare or Restore only'
}
$project = Split-Path $PSScriptRoot -Parent
$runFolder = [IO.Directory]::CreateDirectory((Join-Path $env:USERPROFILE ('Проверка EXE ' + [guid]::NewGuid().ToString('N')))).FullName
$script:LogFile = Join-Path $runFolder 'tweaks.log'
$script:LogDir = $runFolder
$script:SvcBackup = Join-Path $runFolder 'services-backup.txt'
$script:Sync = [hashtable]::Synchronized(@{Cancel=$false;Progress=''})
$script:LogQ = New-Object 'System.Collections.Concurrent.ConcurrentQueue[string]'
# Guest clock corrections can put installation events hours in the future.
# Scope by record ID and fail if the starting record is lost during the run.
function Get-ApplicationCursor {
    $record=Get-WinEvent -LogName Application -MaxEvents 1 -ErrorAction Stop
    try { return [long]$record.RecordId } finally { $record.Dispose() }
}
$firstRecord=Get-ApplicationCursor
function Report-Guest([string]$text) {
    Add-Content -LiteralPath (Join-Path $runFolder 'guest.log') -Value $text -Encoding UTF8
    if (Get-Command Write-LabStatus -CommandType Function -ErrorAction SilentlyContinue) { Write-LabStatus $text }
    else { Write-Host $text }
}
function Assert-Guest($result,[string]$name) {
    if (-not $result) { throw "Guest assertion failed: $name" }
    Report-Guest "PASS $name"
}
$osInfo = Get-CimInstance Win32_OperatingSystem
Report-Guest "Application log baseline #$firstRecord"
Report-Guest "$($osInfo.Caption) $($osInfo.Version) PowerShell $($PSVersionTable.PSVersion)"
$exe = Join-Path $runFolder 'TweakDock.exe'
Copy-Item -LiteralPath (Join-Path $project 'TweakDock.exe') -Destination $exe
Report-Guest ("EXE SHA256 " + (Get-FileHash $exe).Hash)
Add-Type -TypeDefinition @"
using System;
using System.Runtime.InteropServices;
public static class LabDpiProbe {
 [DllImport("user32.dll")] public static extern uint GetDpiForWindow(IntPtr hwnd);
 [DllImport("user32.dll")] public static extern IntPtr SendMessageTimeout(IntPtr h, uint msg, IntPtr w, IntPtr l, uint flags, uint timeout, out IntPtr answer);
}
"@
if ($ReleaseCheck -and !$ExpectedExeSha256) {throw 'ExpectedExeSha256 is required for a release check'}
if (($ExpectedExeSha256 -and (Get-FileHash $exe).Hash -ne $ExpectedExeSha256) -or @(Get-ChildItem $runFolder -Filter '*.ps1').Count) {throw 'Expected standalone candidate'}
if ($RebootStage -eq 'Normal') {
$env:TWEAKDOCK_FIXTURES='1'
$check = Start-Process -FilePath $exe -WorkingDirectory $runFolder -ArgumentList $(if ($ReleaseCheck) {'-UiTest'} else {'-SmokeTest'}) -PassThru
$env:TWEAKDOCK_FIXTURES=$null
try {
    $clock=[Diagnostics.Stopwatch]::StartNew()
    $samples=0
    $peak=0
    $stalls=0
    $dpi=0
    $maxAt=0
    while(!$check.WaitForExit(250)) {
        if ($clock.Elapsed.TotalSeconds -ge 480) { throw 'Standalone EXE timed out' }
        $check.Refresh()
        if ($check.HasExited) {break}
        $h=$check.MainWindowHandle
        if (!$h.ToInt64()) {continue}
        if (!$dpi) {
            $dpi=[LabDpiProbe]::GetDpiForWindow($h)
            Report-Guest "Window DPI $dpi"
        }
        $answer=[IntPtr]::Zero
        $start=$clock.ElapsedMilliseconds
        $result=[LabDpiProbe]::SendMessageTimeout($h,0,[IntPtr]::Zero,[IntPtr]::Zero,2,4500,[ref]$answer)
        $elapsed=$clock.ElapsedMilliseconds-$start
        if (!$result.ToInt64() -and !$check.HasExited) {$stalls++; Report-Guest "No response at ms=$start duration=$elapsed"}
        if ($elapsed -gt $peak) { $peak=$elapsed; $maxAt=$start }
        $samples++
    }
    Report-Guest "UI samples=$samples peakMs=$peak peakAtMs=$maxAt timeouts=$stalls dpi=$dpi"

    if ($check.ExitCode -ne 17) {
        Report-Guest ('EXE exit='+$check.ExitCode)
        $errorDir = Get-ChildItem -LiteralPath $env:TEMP -Directory -Filter 'WinOptimizer-test-*' | Sort-Object LastWriteTime -Descending | Select-Object -First 1
        if ($errorDir) {
            Get-Content (Join-Path $errorDir.FullName 'log.txt') | Where-Object {$_ -match ' QA '} | ForEach-Object {Report-Guest $_}
            Report-Guest ((Get-Content (Join-Path $errorDir.FullName 'log.txt') -Tail 10) -join ' ') }
    }
    if ($ReleaseCheck) {
        $uiDir=Get-ChildItem $env:TEMP -Directory -Filter 'WinOptimizer-test-*' | Sort-Object LastWriteTime -Descending | Select-Object -First 1
        $qa=@(Get-Content (Join-Path $uiDir.FullName 'log.txt') | Where-Object {$_ -match ' QA '})
        foreach ($line in $qa) {Report-Guest $line}
        Assert-Guest ($qa.Count -ge 14) 'UI evidence'
        Assert-Guest (@($qa -match 'QA removal .* PASS').Count -eq 4) 'File actions'
        # Stress the replacement primitive only on disposable copies. No installer is shipped.
        $copy=Join-Path $runFolder 'test-copy.bin'
        $incoming=Join-Path $runFolder 'test-incoming.bin'
        $backup=Join-Path $runFolder 'test-backup.bin'
        $rejected=Join-Path $runFolder 'test-rejected.bin'
        [IO.File]::WriteAllText($copy,'original')
        Copy-Item -LiteralPath $exe -Destination $incoming
        # A DVD source can propagate ReadOnly. Only the disposable replacement must be writable.
        $fixture=Get-Item -LiteralPath $incoming
        if ($fixture.IsReadOnly) {
            Report-Guest 'Temporary replacement inherited ReadOnly from source'
            $fixture.IsReadOnly=$false
        }
        $beforeHash=(Get-FileHash $copy).Hash
        [IO.File]::Replace($incoming,$copy,$backup)
        try { Assert-Guest ((Get-FileHash $copy).Hash -eq (Get-FileHash $exe).Hash) 'Temporary replacement' }
        finally { [IO.File]::Replace($backup,$copy,$rejected) }
        Assert-Guest ((Get-FileHash $copy).Hash -eq $beforeHash) 'Temporary rollback'
    }
    if ($ReleaseCheck) { Assert-Guest ($samples -gt 0 -and $dpi -in 96,144 -and !$stalls) 'Window DPI and responsiveness' }
    Assert-Guest ($check.ExitCode -eq 17) "Standalone EXE exit=$($check.ExitCode)"
} finally { $check.Dispose() }
}


. (Join-Path $project 'Core/Localization.ps1')
. (Join-Path $project 'Core/TweakState.ps1')
$main = Join-Path $project 'WinOptimizer.ps1'
$errors=$null; $tokens=$null
$ast = [Management.Automation.Language.Parser]::ParseFile($main,[ref]$tokens,[ref]$errors)
if ($errors.Count) { throw ($errors -join [Environment]::NewLine) }
# Use the tracked catalog, functions and worker initialization without starting another UI.
$source = $ast.Extent.Text
foreach ($node in $ast.FindAll({param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst]},$false)) {
    . ([scriptblock]::Create($node.Extent.Text))
}
$begin=$source.IndexOf('$script:WindowsBuild = ')
$end=$source.IndexOf('#  ОЧИСТКА', $begin)
if ($begin -lt 0 -or $end -le $begin) { throw 'Could not load catalog' }
. ([scriptblock]::Create($source.Substring($begin,$end-$begin)))
$workerList=$ast.Find({param($node) $node -is [Management.Automation.Language.AssignmentStatementAst] -and $node.Left.Extent.Text -eq '$script:BgFuncNames'},$false)
. ([scriptblock]::Create($workerList.Extent.Text))
$script:ProtectedRoots=@($env:windir,$env:ProgramFiles,$env:ProgramData)
$journal = Read-TweakJournal
if ($RebootStage -ne 'Restore' -and ($journal.Pending -or $journal.Last.Count -or $journal.Baseline.Count)) { throw 'Expected an empty tweak journal. Restore the VM snapshot.' }
$catalog = @(foreach ($t in $script:Tweaks) { ConvertTo-PlainTweak $t })
$byId=@{}
foreach ($t in $catalog) { $byId[$t.Id]=$t }
Initialize-BgRunspace
function Invoke-GuestBatch($changes,[bool]$undo) {
    $ps=[PowerShell]::Create()
    try {
        $ps.Runspace=$script:BgRs
        [void]$ps.AddCommand('Invoke-TweakBatch').AddArgument($changes).AddArgument($catalog).AddArgument($undo)
        [void]$ps.Invoke()
        if ($ps.HadErrors) { throw ($ps.Streams.Error -join [Environment]::NewLine) }
    } finally { $ps.Dispose() }
}
if (-not ('WinOptimizer.GuestWindows' -as [type])) {
    Add-Type -Namespace WinOptimizer -Name GuestWindows -MemberDefinition @"
[DllImport("user32.dll")] public static extern IntPtr GetShellWindow();
[DllImport("user32.dll",CharSet=CharSet.Unicode)] public static extern IntPtr FindWindow(string cls,string title);
[DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(IntPtr handle,out uint pid);
[DllImport("user32.dll",SetLastError=true)] public static extern IntPtr SendMessageTimeout(IntPtr handle,uint msg,IntPtr wp,IntPtr lp,uint flags,uint timeout,out IntPtr output);
"@
}
function Get-ResponsiveWindowOwner([IntPtr]$handle) {
    [uint32]$owner=0
    $value=[IntPtr]::Zero
    if ($handle -eq [IntPtr]::Zero -or [WinOptimizer.GuestWindows]::SendMessageTimeout($handle,0,[IntPtr]::Zero,[IntPtr]::Zero,2,5000,[ref]$value) -eq [IntPtr]::Zero) {
        throw 'Missing or hung window'
    }
    [void][WinOptimizer.GuestWindows]::GetWindowThreadProcessId($handle,[ref]$owner)
    return $owner
}
function Wait-GuestWindow($name) {
    for ($i=0; $i -lt 720; $i++) {
        $p=Get-Process -Name $name -ErrorAction SilentlyContinue | Where-Object { $_.Id -notin $existingIds -and $_.SessionId -eq $session -and $_.MainWindowHandle -ne [IntPtr]::Zero } | Select-Object -First 1
        if ($p -and $p.Responding) { return $p }
        Start-Sleep -Milliseconds 500
    }
    throw "Timeout waiting for $name window"
}
$session=[Diagnostics.Process]::GetCurrentProcess().SessionId
$explorerOwnerId=Get-ResponsiveWindowOwner ([WinOptimizer.GuestWindows]::GetShellWindow())
$apps=@()
$existingIds=@(Get-Process | ForEach-Object Id)
$sessionShell=New-Object -ComObject Shell.Application
$priorFolders=@($sessionShell.Windows() | ForEach-Object HWND)
function Test-GuestHealth($stage) {
    $shell=Get-ResponsiveWindowOwner ([WinOptimizer.GuestWindows]::GetShellWindow())
    if ($shell -ne $explorerOwnerId -or (Get-Process -Id $shell).ProcessName -ne 'explorer') { throw "Explorer changed: $explorerOwnerId -> $shell" }
    foreach ($class in 'Shell_TrayWnd','CabinetWClass') {
        $window=[WinOptimizer.GuestWindows]::FindWindow($class,$null)
        if ($window -eq [IntPtr]::Zero) { $window=[WinOptimizer.GuestWindows]::FindWindow($class,[Management.Automation.Language.NullString]::Value) }
        try { [void](Get-ResponsiveWindowOwner $window) } catch { throw "$stage - $class missing or hung" }
    }
    foreach ($p in $apps) {
        $p.Refresh()
        if ($p.HasExited -or $p.MainWindowHandle -eq [IntPtr]::Zero -or -not $p.Responding) { throw "$stage - app exited or unresponsive (PID $($p.Id))" }
    }
    $service=Get-Service -Name NcbService -ErrorAction Stop
    try {
        if ($service.Status -notin 'Stopped','Running') { throw "$stage - NcbService $($service.Status)" }
        Report-Guest "$stage NcbService=$($service.Status)"
    } finally { $service.Dispose() }
    Report-Guest "PASS $stage Explorer=$shell, taskbar, folder, applications"
}
function Get-GuestFingerprint($t) {
    $s = Get-TweakSnapshot $t
    if ($t.Items) {
        return (@(foreach ($value in $s.Values) {
            @($value.Path,$value.Name,$value.Exists,$value.Kind,$value.Value) | ConvertTo-Json -Compress
        }) -join '|')
    }
    if ($t.Svc) {
        $read=Get-Service -Name $t.Svc
        try {
            return "$($s.Start)/$($s.Delay.Exists)/$($s.Delay.Kind)/$($s.Delay.Value)/$($s.Running)/$($read.StartType)/$($read.Status)"
        } finally { $read.Dispose() }
    }
    if ($t.Tasks) { return (@(foreach ($task in $s.Tasks) { "$($task.Path)$($task.Name)=$($task.Enabled)" }) -join '|') }
    if ($t.Id -eq 'power') { return $s.Scheme }
    throw "Unsupported test setting $($t.Id)"
}
# Keep the profile and manually added optional services in one undo transaction.
function Get-GuestSafeSelection {
    Add-Type -AssemblyName System.Windows.Forms
    $lvT=New-Object System.Windows.Forms.ListView
    try {
        $lvT.CheckBoxes=$true
        foreach ($t in $script:Tweaks) {
            $row=$lvT.Items.Add($t.Id)
            $row.Tag=$t
        }
        Select-Profile 1
        $allowed='dopt','edge','faststart','menudelay','tele','ads','adid','websearch','copilot','widgets','endtask','fileext','launchto','noautoreboot','activity'
        foreach ($row in $lvT.Items) {
            $t=$row.Tag
            if ($row.Checked -ne ($t.Level -eq 1)) { throw "Profile mismatch $($t.Id)" }
            if (!$row.Checked) { continue }
            if ($t.Id -notin $allowed -or $t.Risk -ne '⟦Low⟧' -or !$t.Items -or $t.Svc -or $t.Tasks) {
                throw "Review profile entry $($t.Id)"
            }
            $t.Id
        }
    } finally { $lvT.Dispose() }
}
function Get-GuestOptionalServices {
    foreach ($name in 'MapsBroker','AJRouter','Fax') {
        $id='svc_'+$name
        $t=$byId[$id]
        if (!$t) {Report-Guest "Excluded $name absent"; continue}
        if ($t.Svc -ne $name -or $t.SvcTarget -ne 4 -or $t.Items -or $t.Tasks) {throw "Unexpected service $id"}
        $svc=Get-Service -Name $name
        try {
            if ($svc.DependentServices.Count -or $svc.Status -notin 'Running','Stopped' -or
                $svc.StartType -notin 'Manual','Automatic' -or ($svc.Status -eq 'Running' -and !$svc.CanStop)) {
                Report-Guest "Excluded $name dependencies or unsuitable state $($svc.StartType)/$($svc.Status)"
                continue
            }
            Assert-TweakCompatible @{T=$t;Enable=$true}
            $id
        } finally { $svc.Dispose() }
    }
}
function Test-GuestProfileState($stage,$ids) {
    $wrong=@()
    foreach ($id in $ids) {
        $t=$byId[$id]
        $ok=Test-Tweak $t -Strict
        if ($t.Svc) {
            $svc=Get-Service -Name $t.Svc
            try {
                $ok=$ok -and $svc.StartType -eq 'Disabled' -and $svc.Status -eq 'Stopped'
                Report-Guest "$stage $id SCM=$($svc.StartType)/$($svc.Status)"
            } finally { $svc.Dispose() }
        }
        if (!$ok) { $wrong+=$id }
    }
    if ($wrong.Count) { throw "$stage target mismatch $wrong" }
    Report-Guest "PASS $stage verified $($ids.Count) targets"
}
function Get-GuestGuardState {
    $keys='HKLM:\SYSTEM\CurrentControlSet\Services'
    $state=foreach ($name in 'WinDefend','wuauserv','BITS','NcbService','Spooler','WSearch','LanmanServer','mpssvc') {
        $value=Get-ValueSnapshot "$keys\$name" 'Start'
        "$name=$($value.Exists)/$($value.Kind)/$($value.Value)"
    }
    $uac=Get-ValueSnapshot 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System' 'EnableLUA'
    return ($state -join ',')+",UAC=$($uac.Exists)/$($uac.Kind)/$($uac.Value)"
}
function Invoke-GuestProfileCycle {
    $profile=@(Get-GuestSafeSelection)
    if (!$profile.Count) {throw 'Empty profile'}
    Report-Guest "Profile level 1 ($($profile.Count)) $profile"
    $file=Join-Path $env:LOCALAPPDATA ("TweakDock-profile-$ExpectedExeSha256.json")
    if ($RebootStage -eq 'Prepare') {
        $services=@(Get-GuestOptionalServices)
        if (!$services.Count) {throw 'No eligible services'}
        $ids=@($profile)+$services
        $saved=@{Boot=$osInfo.LastBootUpTime.Ticks;First=$firstRecord;Before=@{};Guards=Get-GuestGuardState;Ids=$ids}
        Report-Guest "Before boot=$($saved.Boot) $($saved.Guards)"
        $changes=@(foreach ($id in $ids) {
            $t=$byId[$id]
            $saved.Before[$id]=Get-GuestFingerprint $t
            Report-Guest "Before $id $($saved.Before[$id])"
            if (Test-Tweak $t -Strict) {Report-Guest "Already active $id"; continue}
            @{T=$t;Enable=$true}
        })
        $saved.Changed=@($changes.T.Id)
        $saved | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath $file -Encoding UTF8
        Report-Guest "Applying $($saved.Changed.Count) settings $($saved.Changed)"
        try {
            Invoke-GuestBatch $changes $false
            $current=Read-TweakJournal
            if ($current.Pending -or ($current.Last.Before.Id -join ',') -ne ($saved.Changed -join ',')) {throw 'Incomplete journal'}
            Test-GuestProfileState 'Applied' $ids
            if ((Get-GuestGuardState) -cne $saved.Guards) {throw 'Protected state mismatch'}
            Start-Sleep 5
            Test-GuestHealth 'Before restart'
            Report-Guest 'Ready for manual guest restart'
        } catch {
            if ((Read-TweakJournal).Last.Count) {Invoke-GuestBatch $null $true}
            throw
        }
        return
    }
    $saved=Get-Content -LiteralPath $file -Raw | ConvertFrom-Json
    $script:firstRecord=[long]$saved.First
    $allowed=$profile+@('svc_MapsBroker','svc_AJRouter','svc_Fax')
    if (!$journal.Last.Count -or ($journal.Last.Before.Id -join ',') -ne ($saved.Changed -join ',') -or
        @($saved.Ids | Where-Object {$_ -notin $allowed}).Count -or
        @($saved.Changed | Where-Object {$_ -notin $saved.Ids}).Count) {throw 'Unexpected profile journal'}
    $failure=$null
    try {
        Report-Guest "Boot $($saved.Boot) -> $($osInfo.LastBootUpTime.Ticks)"
        if ($osInfo.LastBootUpTime.Ticks -eq $saved.Boot) {throw 'No restart'}
        Test-GuestProfileState 'Restarted' $saved.Ids
        Test-GuestHealth 'After restart'
    } catch { $failure=$_ }
    finally { Invoke-GuestBatch $null $true }
    $changed=@()
    foreach ($id in $saved.Ids) {
        $value=Get-GuestFingerprint $byId[$id]
        if ($saved.Before.$id -cne $value) { $changed+=$id; Report-Guest "Mismatch $id $value" }
        if ($byId[$id].Svc) { Report-Guest "Restored $id $value" }
    }
    if ($changed.Count) {throw "Restore mismatch $changed"}
    $after=Read-TweakJournal
    Assert-Guest (!$after.Pending -and !$after.Last.Count -and !$after.Baseline.Count) "Restored $($saved.Changed.Count) after restart, all original values verified, journal empty"
    Assert-Guest ((Get-GuestGuardState) -ceq $saved.Guards) 'Protected startup types and UAC unchanged'
    Test-GuestHealth 'After undo'
    if ($failure) {throw $failure}
}
function Test-GuestRoundTrip([string]$name,[string[]]$ids) {
    $before=@{}
    $changes=@(foreach ($id in $ids) {
        $t = $byId[$id]
        if (-not $t) {throw "Missing setting $id"}
        if (Test-Tweak $t -Strict) { Report-Guest "SKIP $id already active"; continue }
        if (-not $IncludeSystemProfile -and (-not $t.Items -or @($t.Items | Where-Object { $_[0] -notlike 'HKCU:\*' }).Count)) {
            throw "User scope expected for $id"
        }
        $before[$id]=Get-GuestFingerprint $t
        @{T=$t;Enable=$true}
    })
    if (-not $changes.Count) { Report-Guest "SKIP $name (no changes)"; return }
    Report-Guest "Applying $name $($changes.T.Id -join ' ')"
    try {
        Invoke-GuestBatch $changes $false
        $after=Read-TweakJournal
        if ($after.Pending -or $after.Last.Count -ne $changes.Count) {throw 'Unexpected journal size'}
        foreach ($change in $changes) {
            $t=$change.T
            if (-not (Test-Tweak $t -Strict) -or $before[$t.Id] -ceq (Get-GuestFingerprint $t)) { throw "Read-back failed $($t.Id)" }
        }
        Start-Sleep 5
        Test-GuestHealth "$name applied"
        Start-Process "$env:windir\System32\winver.exe"
        $probe=Wait-GuestWindow 'winver'
        try { [void](Get-ResponsiveWindowOwner $probe.MainWindowHandle); [void]$probe.CloseMainWindow() } finally { $probe.Dispose() }
    } finally {
        if ((Read-TweakJournal).Last.Count) { Invoke-GuestBatch $null $true }
    }
    $after=Read-TweakJournal
    if ($after.Pending -or $after.Last.Count -or $after.Baseline.Count) { throw 'Undo left a nonempty journal' }
    foreach ($change in $changes) {
        $t=$change.T
        $read=Get-GuestFingerprint $t
        if ($before[$t.Id] -cne $read) {throw "State mismatch after undo $($t.Id) $($before[$t.Id]) -> $read"}
    }
    Assert-Guest $true "$name restored $($changes.Count) settings"
    Start-Sleep 3
    Test-GuestHealth "$name undone"
}
try {
    Start-Process "$env:windir\explorer.exe" -ArgumentList $env:windir
    Start-Process "$env:windir\System32\Taskmgr.exe"
    $apps+=Wait-GuestWindow 'Taskmgr'
    Start-Process "$env:windir\System32\notepad.exe"
    $apps+=Wait-GuestWindow 'Notepad'
    Start-Process -FilePath $exe -WorkingDirectory $runFolder
    $apps+=Wait-GuestWindow 'TweakDock'
    Start-Sleep 10
    Report-Guest ('Running: '+(($apps | ForEach-Object {"$($_.ProcessName)=$($_.Id)"}) -join ', '))
    $normalDpi=[LabDpiProbe]::GetDpiForWindow($apps[-1].MainWindowHandle)
    Assert-Guest ($RebootStage -ne 'Normal' -or $normalDpi -eq $dpi) "Normal startup DPI $normalDpi"
    Test-GuestHealth 'Baseline'
    if ($OnlyUI) {Start-Sleep 15; Test-GuestHealth 'UI final'; return}
    for ($i=0; $i -lt 90; $i++) {
        $waves=@(Get-ChildItem "$env:ProgramData\WinOptimizer\sounds-v2\*.wav" -ErrorAction SilentlyContinue)
        if ($waves.Count -eq 8) {break}
        Start-Sleep 2
    }
    Assert-Guest ($waves.Count -eq 8) 'ProgramData sound files'
    if ($IncludeSystemProfile) {
        $freq='HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\SystemRestore'
        $orig=Get-ValueSnapshot $freq 'SystemRestorePointCreationFrequency'
        $point=New-RestorePoint ('WinOptimizer QA ' + [guid]::NewGuid().ToString('N').Substring(0,8))
        $read=Get-ValueSnapshot $freq 'SystemRestorePointCreationFrequency'
        Assert-Guest ($orig.Exists -eq $read.Exists -and $orig.Kind -eq $read.Kind -and $orig.Value -eq $read.Value) "Restore point frequency unchanged, point created=$point"
    }
    foreach ($svc in 'Spooler','WSearch','LanmanServer') {
        $t=$byId["svc_$svc"]
        if (-not $t) {Report-Guest "SKIP $svc absent";continue}
        $blocked=$false
        try { Assert-TweakCompatible @{T=$t;Enable=$true} } catch { $blocked=$_.Exception.Message.Contains('⟦NoDependents⟧') }
        Assert-Guest $blocked "$svc protected"
    }
    if ($SafeProfileCycle) {
        Invoke-GuestProfileCycle
        if ($RebootStage -eq 'Prepare') { return }
    } elseif ($RebootStage -eq 'Normal') {
        Test-GuestRoundTrip 'Explorer' @('fileext','launchto','menudelay','taskview','searchbox')
        if ($script:WindowsBuild -ge 22000) {
            Test-GuestRoundTrip 'Windows11' @('taskleft','compact','endtask')
            Test-GuestRoundTrip 'ContextMenu' @('ctxmenu')
        }
        if ($IncludeSystemProfile) {
            $safe=@($script:Tweaks | Where-Object Level -eq 1 | ForEach-Object Id)
            Test-GuestRoundTrip 'SafeProfile' $safe
            Test-GuestRoundTrip 'DiagTrack' @('diagtrack')
            Test-GuestRoundTrip 'TelemetryTasks' @('teltasks')
            Test-GuestRoundTrip 'PowerPlan' @('power')
        }
    } else {
        $ids=@('fileext','launchto','menudelay','taskview','searchbox')
        if ($script:WindowsBuild -ge 22000) { $ids+=@('taskleft','compact','endtask','ctxmenu') }
        $record=Join-Path $env:LOCALAPPDATA ('TweakDock-boot-'+$ExpectedExeSha256+'.json')
        if ($RebootStage -eq 'Prepare') {
            $saved=@{Boot=$osInfo.LastBootUpTime.Ticks;First=$firstRecord;Before=@{}}
            $changes=@(foreach($id in $ids) {
                $t=$byId[$id]
                if (!$t.Items -or @($t.Items | Where-Object { $_[0] -notlike 'HKCU:\*' }).Count -or (Test-Tweak $t -Strict)) {throw "Unexpected baseline $id"}
                $saved.Before[$id]=Get-GuestFingerprint $t
                @{T=$t;Enable=$true}
            })
            $saved | ConvertTo-Json -Depth 4 | Set-Content -LiteralPath $record -Encoding UTF8
            try {
                Invoke-GuestBatch $changes $false
                foreach ($id in $ids) {if (!(Test-Tweak $byId[$id] -Strict)) {throw "Apply failed $id"}}
                Test-GuestHealth 'Before restart'
                Report-Guest "Ready for manual guest restart $($ids.Count) settings"
            } catch {
                if ((Read-TweakJournal).Last.Count) { Invoke-GuestBatch $null $true }
                throw
            }
            return
        }
        $saved=Get-Content -LiteralPath $record -Raw | ConvertFrom-Json
        $firstRecord=[long]$saved.First
        if (($journal.Last.Before.Id -join ',') -ne ($ids -join ',')) {throw 'Unexpected undo journal'}
        $missed=@()
        try {
            if ($osInfo.LastBootUpTime.Ticks -eq $saved.Boot) { $missed+='no restart' }
            foreach ($id in $ids) {if (!(Test-Tweak $byId[$id] -Strict)) { $missed+=$id }}
            Test-GuestHealth 'After restart'
        } finally { Invoke-GuestBatch $null $true }
        foreach ($id in $ids) {
            if ($saved.Before.$id -cne (Get-GuestFingerprint $byId[$id])) { throw "Restore mismatch $id" }
        }
        $restored=Read-TweakJournal
        Assert-Guest (!$restored.Pending -and !$restored.Last.Count -and !$restored.Baseline.Count) "Restored $($ids.Count) after restart"
        Test-GuestHealth 'After undo'
        if ($missed.Count) {Report-Guest "FAIL reboot persistence $missed"}
    }
    Start-Sleep 15
    Test-GuestHealth 'Final'
    $lastRecord=Get-ApplicationCursor
    Report-Guest "Application log end #$lastRecord"
    # Include the baseline itself so a successful read never requires an empty query.
    $window=@(Get-WinEvent -LogName Application -FilterXPath "*[System[(EventRecordID >= $firstRecord) and (EventRecordID <= $lastRecord)]]" -ErrorAction Stop)
    if ($window[-1].RecordId -ne $firstRecord -or $window[0].RecordId -ne $lastRecord) {
        throw 'Application log changed or rolled over during the test'
    }
    $events=@($window | Where-Object {
        $_.RecordId -gt $firstRecord -and $_.Id -in 1000,1001,1002,1026 -and
        $_.ProviderName -in 'Application Error','Windows Error Reporting','Application Hang','.NET Runtime'
    })
    # An offline Windows guest can requeue the very same WER report at
    # every boot. Only classify a repeat if its GUID and full queue path
    # were already logged before the test. Unknown formats still fail.
    $newEvents=0
    foreach ($event in $events) {
        $replay=$false
        if ($event.Id -eq 1001 -and $event.ProviderName -eq 'Windows Error Reporting' -and
            $event.Message -match '(?im)^[^\r\n]*\\ReportQueue\\[a-z0-9._-]+_([0-9a-f-]{36})\s*$') {
            $queuePath=$Matches[0].Trim()
            $reportId=$Matches[1]
            $guid=[guid]::Empty
            if ([guid]::TryParseExact($reportId,'D',[ref]$guid) -and $guid -ne [guid]::Empty -and
                $event.Message.Contains("Report Id: $reportId")) {
                $prior=Get-WinEvent -LogName Application -MaxEvents 64 -FilterXPath "*[System[(EventID=1001) and (EventRecordID <= $firstRecord)]]" -ErrorAction Stop
                foreach ($old in $prior) {
                    if ($old.ProviderName -eq $event.ProviderName -and $old.Message.Contains($queuePath) -and
                        $old.Message.Contains("Report Id: $reportId")) {
                        Report-Guest "Repeated WER $reportId #$($event.RecordId) also present before baseline #$($old.RecordId)"
                        $replay=$true
                        break
                    }
                }
            }
        }
        if (!$replay) { $newEvents++ }
        $summary=($event.Message -split '\r?\n' | Where-Object { $_ } | Select-Object -First 8) -join ' '
        Report-Guest ("EVENT {0:s} #{1} {2} {3} {4}" -f $event.TimeCreated,$event.RecordId,$event.ProviderName,$event.Id,$summary)
    }
    Assert-Guest ($newEvents -eq 0) 'No new Application Error, Hang, WER or .NET crash events'
} finally {
    if ($script:BgRs) { $script:BgRs.Dispose() }
    if (Test-Path -LiteralPath $script:LogFile) {Report-Guest ('Last actions: ' + ((Get-Content $script:LogFile -Tail 4) -join ' '))}
    foreach ($p in $apps) {
        try {
            if ($p.Id -notin $existingIds -and -not $p.HasExited) { [void]$p.CloseMainWindow() }
        } finally { $p.Dispose() }
    }
    foreach ($folder in @($sessionShell.Windows())) {
        if ($folder.HWND -notin $priorFolders -and $folder.Document.Folder.Self.Path -eq $env:windir) { $folder.Quit() }
    }
}
