# Windows PowerShell 5.1. The journal lives in the administrator-owned HKLM hive.
function Get-ValueSnapshot($path, $name) {
    $missing = @()
    $parent = $path
    while (-not (Test-Path -LiteralPath $parent -ErrorAction Stop)) {
        $missing += $parent
        $parent = Split-Path -Parent $parent
        if (-not $parent) { throw "⟦UnsupportedSetting⟧$path" }
    }
    $entry = @{ Path = $path; Name = $name; Missing = $missing; Exists = $false }
    if ($missing.Count) { return $entry }
    $key = Get-Item -LiteralPath $path -ErrorAction Stop
    try {
        if ($key.GetValueNames() -contains $name) {
            $entry.Exists = $true
            $entry.Kind = [string]$key.GetValueKind($name)
            $entry.Value = $key.GetValue($name, $null, 'DoNotExpandEnvironmentNames')
        }
    } finally { $key.Close() }
    return $entry
}

function Test-RegistrySnapshot($expected, $actual) {
    if ($expected.Exists -ne $actual.Exists -or $expected.Kind -ne $actual.Kind) { return $false }
    return (ConvertTo-Json $expected.Value -Compress) -ceq (ConvertTo-Json $actual.Value -Compress)
}

function Restore-ValueSnapshot($entry) {
    $current = Get-ValueSnapshot $entry.Path $entry.Name
    if ($entry.Exists) {
        # A policy may have rejected the initial write. Do not retry an unnecessary write on undo.
        if (Test-RegistrySnapshot $entry $current) { return }
        Set-Reg $entry.Path $entry.Name $entry.Value $entry.Kind
    } elseif (Test-Path -LiteralPath $entry.Path) {
        if ($current.Exists) { Remove-Reg $entry.Path $entry.Name }
        foreach ($p in $entry.Missing) {
            if (-not (Test-Path -LiteralPath $p)) { continue }
            $key = Get-Item -LiteralPath $p -ErrorAction Stop
            try { $empty = $key.SubKeyCount -eq 0 -and $key.ValueCount -eq 0 } finally { $key.Close() }
            if ($empty) { Remove-Item -LiteralPath $p -ErrorAction Stop }
        }
    }
    $read = Get-ValueSnapshot $entry.Path $entry.Name
    if (-not (Test-RegistrySnapshot $entry $read)) {
        throw "⟦VerifyFailed⟧$($entry.Path) [$($entry.Name)]"
    }
}

function Invoke-PowerCfg([string[]]$arguments) {
    $output = & (Join-Path ([Environment]::SystemDirectory) 'powercfg.exe') @arguments
    if ($LASTEXITCODE -ne 0) { throw "powercfg $arguments ($LASTEXITCODE)" }
    return ($output -join ' ')
}

function Get-TweakSnapshot($t) {
    $state = @{ Id = $t.Id }
    if ($t.Items) {
        $state.Values = @(foreach ($item in $t.Items) { Get-ValueSnapshot $item[0] $item[1] })
    } elseif ($t.Svc) {
        $service = Get-Service -Name $t.Svc -ErrorAction Stop
        if ($service.Status -notin 'Stopped','Running') { throw "⟦VolatileState⟧$($t.Svc)" }
        $path = 'HKLM:\SYSTEM\CurrentControlSet\Services\' + $t.Svc
        $state.Start = (Get-ValueSnapshot $path 'Start').Value
        if ($state.Start -notin 2,3,4) { throw ('⟦UnsupportedSetting⟧' + $t.Svc) }
        $state.Delay = Get-ValueSnapshot $path 'DelayedAutoStart'
        $state.Running = $service.Status -eq 'Running'
    } elseif ($t.Tasks) {
        $state.Tasks = @(foreach ($task in (Get-ExistingTasks $t.Tasks)) {
            @{ Path = $task.TaskPath; Name = $task.TaskName; Enabled = $task.State -ne 'Disabled' }
        })
        if (-not $state.Tasks.Count) { throw '⟦UnsupportedSetting⟧ (Task Scheduler)' }
    } else {
        switch ($t.Id) {
            { $_ -in 'power','aspm','usbsuspend' } {
                $active = Invoke-PowerCfg @('/getactivescheme')
                if ($active -notmatch $guidRx) { throw '⟦UnsupportedSetting⟧ (powercfg)' }
                $state.Scheme = $Matches[1]
                if ($_ -ne 'power') {
                    if ($_ -eq 'aspm') { $state.Sub = '501a4d13-42af-4429-9fd1-a8218c268e20'; $state.Set = 'ee12f906-d277-404b-b6da-e5fa1a576df5' }
                    else { $state.Sub = '2a737441-1930-4402-8d77-b2bebba308a3'; $state.Set = '48e6b7a6-50f5-4782-a5d4-53bb8f07e226' }
                    $state.AC = Get-PowerAC $state.Sub $state.Set
                    if ($null -eq $state.AC) { throw '⟦UnsupportedSetting⟧ (AC)' }
                }
            }
            'defcpu' {
                $pref = Get-MpPreference -ErrorAction Stop
                if ($null -eq $pref.EnableLowCpuPriority) { throw '⟦UnsupportedSetting⟧ (Defender)' }
                $state.Load = $pref.ScanAvgCPULoadFactor
                $state.Low = $pref.EnableLowCpuPriority
            }
            'memcomp' { $state.Memory = (Get-MMAgent -ErrorAction Stop).MemoryCompression }
            'hiber' {
                $state.Hibernate = (Get-ValueSnapshot 'HKLM:\SYSTEM\CurrentControlSet\Control\Power' 'HibernateEnabled').Value
                $state.FileType = [Native.Win]::HibernationFileType()
                $state.SizeSetting = Get-ValueSnapshot 'HKLM:\SYSTEM\CurrentControlSet\Control\Power' 'HiberFileSizePercent'
                $state.FastStart = Get-ValueSnapshot 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Power' 'HiberbootEnabled'
                if ($null -eq $state.Hibernate) { throw '⟦UnsupportedSetting⟧ (powercfg /h)' }
            }
            { $_ -in 'lastaccess','ntfs8dot3' } {
                $field = 'NtfsDisable8dot3NameCreation'
                if ($_ -eq 'lastaccess') { $field = 'NtfsDisableLastAccessUpdate' }
                $raw = (Get-ValueSnapshot 'HKLM:\SYSTEM\CurrentControlSet\Control\FileSystem' $field).Value
                if ($null -eq $raw) { throw "⟦UnsupportedSetting⟧$field" }
                $state.Mode = $raw -band 3
            }
            default { throw "⟦UnsupportedSetting⟧$($t.Id)" }
        }
    }
    return $state
}

function Assert-SnapshotBinding($saved, [string]$path, [string]$name) {
    if ($saved -isnot [Collections.IDictionary] -or $saved.Exists -isnot [bool] -or
        $saved.Path -isnot [string] -or $saved.Path -ne $path -or
        $saved.Name -isnot [string] -or $saved.Name -ne $name -or
        ($saved.Exists -and (!$saved.Kind -or $null -eq $saved.Value -or $saved.Missing.Count))) {
        throw '⟦JournalMismatch⟧'
    }
    $ancestor=$saved.Path
    foreach ($missing in $saved.Missing) {
        if ($missing -isnot [string] -or $missing -ne $ancestor -or $ancestor -notmatch '\\[^\\]+$') {
            throw '⟦JournalMismatch⟧'
        }
        $ancestor=Split-Path -Parent $ancestor
    }
}

function Restore-TweakSnapshot($t, $state) {
    $ErrorActionPreference = 'Stop'
    if ($state.Id -ne $t.Id) { throw '⟦JournalMismatch⟧' }
    if ($t.Items) {
        # Reject incomplete or stale snapshots before the first registry change.
        if ($state.Values.Count -ne $t.Items.Count) { throw '⟦JournalMismatch⟧' }
        for ($i=0; $i -lt $t.Items.Count; $i++) {
            $saved = $state.Values[$i]
            $item = $t.Items[$i]
            Assert-SnapshotBinding $saved $item[0] $item[1]
        }
        $failures = @()
        for ($i = $state.Values.Count - 1; $i -ge 0; $i--) {
            try { Restore-ValueSnapshot $state.Values[$i] }
            catch { $failures += $_.Exception.Message }
        }
        if ($failures.Count) { throw ($failures -join [Environment]::NewLine) }
    } elseif ($t.Svc) {
        if ($state.Start -notin 2,3,4 -or $state.Running -isnot [bool]) { throw '⟦JournalMismatch⟧' }
        Assert-SnapshotBinding $state.Delay ('HKLM:\SYSTEM\CurrentControlSet\Services\' + $t.Svc) 'DelayedAutoStart'
        $types = @{ 2 = 'Automatic'; 3 = 'Manual'; 4 = 'Disabled' }
        Set-Service $t.Svc -StartupType $types[[int]$state.Start]
        Restore-ValueSnapshot $state.Delay
        if ($state.Running) { Start-Service $t.Svc } else { Stop-Service $t.Svc }
        $actual = Get-TweakSnapshot $t
        if ($actual.Start -ne $state.Start -or $actual.Running -ne $state.Running) { throw "⟦VerifyFailed⟧$($t.Svc)" }
    } elseif ($t.Tasks) {
        if (!$state.Tasks.Count) { throw '⟦JournalMismatch⟧' }
        $seen=@{}
        foreach ($task in $state.Tasks) {
            $full=$task.Path + $task.Name
            if ($task.Enabled -isnot [bool] -or $task.Path -isnot [string] -or !$task.Path.EndsWith('\') -or
                $task.Name -isnot [string] -or !$task.Name -or $task.Name.Contains('\') -or
                $full -notin $t.Tasks -or $seen.ContainsKey($full)) { throw '⟦JournalMismatch⟧' }
            $seen[$full]=$true
        }
        $failures = @()
        foreach ($task in $state.Tasks) {
            try {
                $read = Get-ScheduledTask -TaskPath $task.Path -TaskName $task.Name -ErrorAction Stop
                if ($read -and ($read.State -ne 'Disabled') -eq $task.Enabled) { continue }
                if ($task.Enabled) { Enable-ScheduledTask -TaskPath $task.Path -TaskName $task.Name | Out-Null }
                else { Disable-ScheduledTask -TaskPath $task.Path -TaskName $task.Name | Out-Null }
                $read = Get-ScheduledTask -TaskPath $task.Path -TaskName $task.Name -ErrorAction Stop
                if (-not $read -or ($read.State -ne 'Disabled') -ne $task.Enabled) { throw "⟦VerifyFailed⟧$($task.Name)" }
            } catch { $failures += $_.Exception.Message }
        }
        if ($failures.Count) { throw ($failures -join [Environment]::NewLine) }
    } else {
        switch ($t.Id) {
            'power' { [void](Invoke-PowerCfg @('/setactive',$state.Scheme)) }
            { $_ -in 'aspm','usbsuspend' } {
                [void](Invoke-PowerCfg @('/setacvalueindex',$state.Scheme,$state.Sub,$state.Set,$state.AC))
                if ((Invoke-PowerCfg @('/getactivescheme')) -match $state.Scheme) { [void](Invoke-PowerCfg @('/setactive',$state.Scheme)) }
                $read = Invoke-PowerCfg @('/query',$state.Scheme,$state.Sub,$state.Set)
                $hex = [regex]::Matches($read,'0x[0-9a-fA-F]{8}')
                if ($hex.Count -lt 2 -or [Convert]::ToInt32($hex[$hex.Count-2].Value,16) -ne $state.AC) { throw '⟦VerifyFailed⟧ (AC)' }
                return
            }
            'defcpu' { Set-MpPreference -ScanAvgCPULoadFactor $state.Load -EnableLowCpuPriority $state.Low }
            'memcomp' { if ($state.Memory) { Enable-MMAgent -MemoryCompression } else { Disable-MMAgent -MemoryCompression } }
            'hiber' {
                Assert-SnapshotBinding $state.SizeSetting 'HKLM:\SYSTEM\CurrentControlSet\Control\Power' 'HiberFileSizePercent'
                Assert-SnapshotBinding $state.FastStart 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Power' 'HiberbootEnabled'
                if ($state.Hibernate) {
                    [void](Invoke-PowerCfg @('/h','on'))
                    if ($state.FileType -in 1,2) {
                        $type = if ($state.FileType -eq 1) { 'reduced' } else { 'full' }
                        [void](Invoke-PowerCfg @('/h','/size','0'))
                        [void](Invoke-PowerCfg @('/h','/type',$type))
                        if ($type -eq 'full' -and $state.SizeSetting.Value -gt 0) { [void](Invoke-PowerCfg @('/h','/size',$state.SizeSetting.Value)) }
                    }
                } else { [void](Invoke-PowerCfg @('/h','off')) }
                Restore-ValueSnapshot $state.SizeSetting
                Restore-ValueSnapshot $state.FastStart
            }
            { $_ -in 'lastaccess','ntfs8dot3' } {
                $field = if ($_ -eq 'lastaccess') { 'disablelastaccess' } else { 'disable8dot3' }
                & (Join-Path ([Environment]::SystemDirectory) 'fsutil.exe') behavior set $field $state.Mode | Out-Null
                if ($LASTEXITCODE) { throw "fsutil ($LASTEXITCODE)" }
            }
        }
        $read = Get-TweakSnapshot $t
        foreach ($key in $state.Keys) { if ($key -in 'SizeSetting','FastStart') { continue }; if ($read[$key] -ne $state[$key]) { throw "⟦VerifyFailed⟧$($t.Id) / $key" } }
    }
}

function Read-TweakJournal {
    $sid = [Security.Principal.WindowsIdentity]::GetCurrent().User.Value
    $path = "HKLM:\SOFTWARE\WinOptimizer\Transactions\$sid"
    $value = Get-ValueSnapshot $path 'Journal'
    if ($value.Exists) {
        if ($value.Kind -ne 'String') { throw '⟦JournalMismatch⟧' }
        $journal=[Management.Automation.PSSerializer]::Deserialize($value.Value)
        if ($journal -isnot [Collections.IDictionary] -or $journal.Baseline -isnot [Collections.IDictionary] -or
            $journal.Last -isnot [Collections.IList] -or $journal.Pending -isnot [bool]) { throw '⟦JournalMismatch⟧' }
        # PSSerializer may restore a list as ArrayList. Keep append and slice semantics consistent.
        $journal.Last=@($journal.Last)
        return $journal
    }
    return @{ Baseline = @{}; Last = @(); Pending = $false }
}
function Save-TweakJournal($journal) {
    $sid = [Security.Principal.WindowsIdentity]::GetCurrent().User.Value
    $path="HKLM:\SOFTWARE\WinOptimizer\Transactions\$sid"
    $xml=[Management.Automation.PSSerializer]::Serialize($journal,16)
    Set-Reg $path 'Journal' $xml String
    $saved=Get-ValueSnapshot $path 'Journal'
    if (!$saved.Exists -or $saved.Kind -ne 'String' -or $saved.Value -cne $xml) { throw '⟦JournalMismatch⟧' }
}
function Assert-TweakCompatible($change) {
    $t = $change.T
    if (-not $change.Enable) { return }
    if ($t.Svc -in 'Spooler','WSearch','LanmanServer') { throw ('⟦NoDependents⟧' + $t.Svc) }
    if ($t.Svc -and (Get-Service $t.Svc -ErrorAction Stop).DependentServices.Count) { throw ('⟦Dependency⟧' + $t.Svc) }
    if ($t.Id -eq 'hags' -and -not [Native.Win]::SupportsGpuScheduling()) { throw '⟦UnsupportedSetting⟧ HAGS' }
    if ($t.Id -eq 'hvci' -and (Get-Service -Name vgk -ErrorAction SilentlyContinue)) { throw '⟦Conflict⟧ Vanguard / HVCI' }
    if ($t.Id -in 'gamesprof','sysresp','nagle') {
        foreach ($i in $t.Items) {
            if (-not (Test-Path -LiteralPath $i[0] -ErrorAction Stop)) { throw ('⟦UnsupportedSetting⟧' + $t.Id) }
        }
    }
}

function Assert-TweakTarget($t,[bool]$enabled,$before) {
    if ($t.Items) {
        foreach ($i in $t.Items) {
            $expected = if ($enabled) { $i[2] } else { $i[3] }
            $actual = Get-ValueSnapshot $i[0] $i[1]
            if ($null -eq $expected) {
                if ($actual.Exists) { throw ('⟦VerifyFailed⟧' + $i[1]) }
            } elseif (-not $actual.Exists -or $actual.Kind -ne $i[4] -or [string]$actual.Value -cne [string]$expected) {
                throw ('⟦VerifyFailed⟧' + $i[1])
            }
        }
    } elseif ($t.Tasks) {
        foreach ($task in $before.Tasks) {
            $read = Get-ScheduledTask -TaskPath $task.Path -TaskName $task.Name -ErrorAction Stop
            if (-not $read -or ($read.State -ne 'Disabled') -eq $enabled) { throw ('⟦VerifyFailed⟧' + $task.Name) }
        }
    } elseif ((Test-Tweak $t -Strict) -ne $enabled) { throw ('⟦VerifyFailed⟧' + $t.Id) }
    if ($t.Svc -and $enabled -and (Get-Service $t.Svc).Status -ne 'Stopped') { throw ('⟦VerifyFailed⟧' + $t.Svc) }
}

function Invoke-TweakBatch($changes, $catalog, [bool]$undo) {
    $ErrorActionPreference = 'Stop'
    $journal = Read-TweakJournal
    if ($undo) {
        if (-not $journal.Last.Count) { throw '⟦NoBatch⟧' }
        if ($Sync.Cancel) { return }
        $journal.Pending = $true
        Save-TweakJournal $journal
        for ($i = $journal.Last.Count - 1; $i -ge 0; $i--) {
            # Stop only between fully restored and persisted entries.
            if ($Sync.Cancel) { return }
            $entry = $journal.Last[$i]
            $t = $catalog | Where-Object Id -eq $entry.Before.Id | Select-Object -First 1
            if (-not $t) { throw "⟦UnsupportedSetting⟧$($entry.Before.Id)" }
            Restore-TweakSnapshot $t $entry.Before
            if ($entry.Baseline) { $journal.Baseline[$t.Id] = $entry.Baseline } else { $journal.Baseline.Remove($t.Id) }
            $journal.Last = @($journal.Last | Select-Object -First $i)
            $journal.Pending = $journal.Last.Count -gt 0
            Save-TweakJournal $journal
            Write-Log ('⟦Restored⟧' + $t.Name)
        }
        return
    }
    if ($journal.Pending) { throw '⟦UndoPending⟧' }
    foreach ($change in $changes) {
        if ($Sync.Cancel) { return }
        Assert-TweakCompatible $change
        if ($change.T.Svc -and -not $change.Enable -and -not $journal.Baseline[$change.T.Id] -and
            (Get-SvcBackup $change.T.Svc) -notmatch '^[234]\|[01]$') {
            throw ('⟦TheOriginalServiceStartupTypeIs⟧' + ' ' + $change.T.Svc)
        }
    }
    $ids = @($changes | ForEach-Object { $_.T.Id })
    if ($ids -contains 'hiber' -and $ids -contains 'faststart') { throw '⟦Conflict⟧ Fast Startup / Hibernate' }
    # Switch power plans before applying plan-specific AC preferences.
    $changes = @($changes | Where-Object { $_.T.Id -eq 'power' }) + @($changes | Where-Object { $_.T.Id -ne 'power' })
    $first = $true
    foreach ($c in $changes) {
        if ($Sync.Cancel) { break }
        $t = $c.T
        $Sync.Progress = '⟦Applying⟧' + $t.Name
        $before = Get-TweakSnapshot $t
        if ($t.Svc -and $c.Enable -and @( (Get-Service $t.Svc).DependentServices | Where-Object Status -ne Stopped ).Count) { throw "⟦Dependency⟧$($t.Svc)" }
        if ($Sync.Cancel) { return }
        $priorBatch = $null
        if ($first) { $priorBatch = $journal.Last; $journal.Last = @(); $first = $false }
        $old = $journal.Baseline[$t.Id]
        $journal.Last += @{ Before = $before; Baseline = $old }
        $journal.Pending = $true
        Save-TweakJournal $journal
        try {
            if (-not $c.Enable -and $old) { Restore-TweakSnapshot $t $old }
            else {
                Invoke-Tweak $t $c.Enable $before
                Assert-TweakTarget $t $c.Enable $before
            }
            if ($c.Enable) { if (-not $old) { $journal.Baseline[$t.Id] = $before } } else { $journal.Baseline.Remove($t.Id) }
            $journal.Pending = $false
            Save-TweakJournal $journal
            Write-Log ('⟦Applied⟧' + $t.Name)
        } catch {
            $failure = $_
            Write-Log ("$($t.Name): " + $failure.Exception.Message)
            try { Restore-TweakSnapshot $t $before } catch { throw ("⟦PartialRollback⟧" + $failure.Exception.Message + " / " + $_.Exception.Message) }
            $journal.Last = @($journal.Last | Select-Object -First ($journal.Last.Count - 1))
            if ($priorBatch) { $journal.Last = $priorBatch }
            if ($old) { $journal.Baseline[$t.Id] = $old } else { $journal.Baseline.Remove($t.Id) }
            $journal.Pending = $false
            Save-TweakJournal $journal
            throw $failure
        }
    }
}
