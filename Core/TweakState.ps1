# Windows PowerShell 5.1. The journal lives in the administrator-owned HKLM hive.
function Get-ValueSnapshot($path, $name) {
    $missing = @()
    $parent = $path
    while (-not (Test-Path -LiteralPath $parent -ErrorAction Stop)) {
        $missing += $parent
        $parent = Split-Path -Parent $parent
        if (-not $parent) { throw "Registry hive unavailable: $path" }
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

function Restore-ValueSnapshot($entry) {
    if ($entry.Exists) {
        Set-Reg $entry.Path $entry.Name $entry.Value $entry.Kind
    } elseif (Test-Path -LiteralPath $entry.Path) {
        $key = Get-Item -LiteralPath $entry.Path -ErrorAction Stop
        try { $present = $key.GetValueNames() -contains $entry.Name } finally { $key.Close() }
        if ($present) { Remove-Reg $entry.Path $entry.Name }
        foreach ($p in $entry.Missing) {
            if (-not (Test-Path -LiteralPath $p)) { continue }
            $key = Get-Item -LiteralPath $p -ErrorAction Stop
            try { $empty = $key.SubKeyCount -eq 0 -and $key.ValueCount -eq 0 } finally { $key.Close() }
            if ($empty) { Remove-Item -LiteralPath $p -ErrorAction Stop }
        }
    }
    $read = Get-ValueSnapshot $entry.Path $entry.Name
    if ($entry.Exists -ne $read.Exists -or $entry.Kind -ne $read.Kind -or
        (ConvertTo-Json $entry.Value -Compress) -cne (ConvertTo-Json $read.Value -Compress)) {
        throw "Registry verification failed: $($entry.Path) [$($entry.Name)]"
    }
}

function Invoke-PowerCfg([string[]]$arguments) {
    $output = & powercfg.exe @arguments
    if ($LASTEXITCODE -ne 0) { throw "powercfg $arguments ($LASTEXITCODE)" }
    return ($output -join ' ')
}

function Get-TweakSnapshot($t) {
    $state = @{ Id = $t.Id }
    if ($t.Items) {
        $state.Values = @(foreach ($item in $t.Items) { Get-ValueSnapshot $item[0] $item[1] })
    } elseif ($t.Svc) {
        $service = Get-Service -Name $t.Svc -ErrorAction Stop
        if ($service.Status -notin 'Stopped','Running') { throw "Service busy: $($t.Svc)" }
        $path = 'HKLM:\SYSTEM\CurrentControlSet\Services\' + $t.Svc
        $state.Start = (Get-ValueSnapshot $path 'Start').Value
        $state.Delay = Get-ValueSnapshot $path 'DelayedAutoStart'
        $state.Running = $service.Status -eq 'Running'
    } elseif ($t.Tasks) {
        $state.Tasks = @(foreach ($task in (Get-ExistingTasks $t.Tasks)) {
            @{ Path = $task.TaskPath; Name = $task.TaskName; Enabled = $task.State -ne 'Disabled' }
        })
        if (-not $state.Tasks.Count) { throw 'Scheduled tasks unavailable' }
    } else {
        switch ($t.Id) {
            { $_ -in 'power','aspm','usbsuspend' } {
                $active = Invoke-PowerCfg @('/getactivescheme')
                if ($active -notmatch $guidRx) { throw 'Active power plan unavailable' }
                $state.Scheme = $Matches[1]
                if ($_ -ne 'power') {
                    if ($_ -eq 'aspm') { $state.Sub = '501a4d13-42af-4429-9fd1-a8218c268e20'; $state.Set = 'ee12f906-d277-404b-b6da-e5fa1a576df5' }
                    else { $state.Sub = '2a737441-1930-4402-8d77-b2bebba308a3'; $state.Set = '48e6b7a6-50f5-4782-a5d4-53bb8f07e226' }
                    $state.AC = Get-PowerAC $state.Sub $state.Set
                    if ($null -eq $state.AC) { throw 'AC power setting unavailable' }
                }
            }
            'defcpu' {
                $pref = Get-MpPreference -ErrorAction Stop
                if ($null -eq $pref.EnableLowCpuPriority) { throw 'Defender preference unavailable' }
                $state.Load = $pref.ScanAvgCPULoadFactor
                $state.Low = $pref.EnableLowCpuPriority
            }
            'memcomp' { $state.Memory = (Get-MMAgent -ErrorAction Stop).MemoryCompression }
            'hiber' {
                $state.Hibernate = (Get-ValueSnapshot 'HKLM:\SYSTEM\CurrentControlSet\Control\Power' 'HibernateEnabled').Value
                $state.FileType = (Get-ValueSnapshot 'HKLM:\SYSTEM\CurrentControlSet\Control\Power' 'HiberFileType').Value
                if ($null -eq $state.Hibernate) { throw 'Hibernation state unavailable' }
            }
            { $_ -in 'lastaccess','ntfs8dot3' } {
                $field = 'NtfsDisable8dot3NameCreation'
                if ($_ -eq 'lastaccess') { $field = 'NtfsDisableLastAccessUpdate' }
                $raw = (Get-ValueSnapshot 'HKLM:\SYSTEM\CurrentControlSet\Control\FileSystem' $field).Value
                if ($null -eq $raw) { throw "Unavailable: $field" }
                $state.Mode = $raw -band 3
            }
            default { throw "Snapshot unavailable: $($t.Id)" }
        }
    }
    return $state
}

function Restore-TweakSnapshot($t, $state) {
    $ErrorActionPreference = 'Stop'
    if ($state.Id -ne $t.Id) { throw 'Journal ID mismatch' }
    if ($t.Items) {
        for ($i = $state.Values.Count - 1; $i -ge 0; $i--) { Restore-ValueSnapshot $state.Values[$i] }
    } elseif ($t.Svc) {
        $types = @{ 2 = 'Automatic'; 3 = 'Manual'; 4 = 'Disabled' }
        Set-Service $t.Svc -StartupType $types[[int]$state.Start]
        Restore-ValueSnapshot $state.Delay
        if ($state.Running) { Start-Service $t.Svc } else { Stop-Service $t.Svc }
        $actual = Get-TweakSnapshot $t
        if ($actual.Start -ne $state.Start -or $actual.Running -ne $state.Running) { throw "Service verification failed: $($t.Svc)" }
    } elseif ($t.Tasks) {
        foreach ($task in $state.Tasks) {
            if ($task.Enabled) { Enable-ScheduledTask -TaskPath $task.Path -TaskName $task.Name | Out-Null }
            else { Disable-ScheduledTask -TaskPath $task.Path -TaskName $task.Name | Out-Null }
            $read = Get-ScheduledTask -TaskPath $task.Path -TaskName $task.Name
            if (($read.State -ne 'Disabled') -ne $task.Enabled) { throw "Task verification failed: $($task.Name)" }
        }
    } else {
        switch ($t.Id) {
            'power' { [void](Invoke-PowerCfg @('/setactive',$state.Scheme)) }
            { $_ -in 'aspm','usbsuspend' } {
                [void](Invoke-PowerCfg @('/setacvalueindex',$state.Scheme,$state.Sub,$state.Set,$state.AC))
                if ((Invoke-PowerCfg @('/getactivescheme')) -match $state.Scheme) { [void](Invoke-PowerCfg @('/setactive',$state.Scheme)) }
                $read = Invoke-PowerCfg @('/query',$state.Scheme,$state.Sub,$state.Set)
                $hex = [regex]::Matches($read,'0x[0-9a-fA-F]{8}')
                if ($hex.Count -lt 2 -or [Convert]::ToInt32($hex[$hex.Count-2].Value,16) -ne $state.AC) { throw 'AC power setting verification failed' }
                return
            }
            'defcpu' { Set-MpPreference -ScanAvgCPULoadFactor $state.Load -EnableLowCpuPriority $state.Low }
            'memcomp' { if ($state.Memory) { Enable-MMAgent -MemoryCompression } else { Disable-MMAgent -MemoryCompression } }
            'hiber' {
                if ($state.Hibernate) {
                    [void](Invoke-PowerCfg @('/h','on'))
                    if ($null -ne $state.FileType) {
                        $type = if ($state.FileType -eq 0) { 'reduced' } else { 'full' }
                        [void](Invoke-PowerCfg @('/h','/type',$type))
                    }
                } else { [void](Invoke-PowerCfg @('/h','off')) }
            }
            { $_ -in 'lastaccess','ntfs8dot3' } {
                $field = if ($_ -eq 'lastaccess') { 'disablelastaccess' } else { 'disable8dot3' }
                & fsutil.exe behavior set $field $state.Mode | Out-Null
                if ($LASTEXITCODE) { throw "fsutil ($LASTEXITCODE)" }
            }
        }
        $read = Get-TweakSnapshot $t
        foreach ($key in $state.Keys) { if ($read[$key] -ne $state[$key]) { throw "Verification failed: $($t.Id) / $key" } }
    }
}

function Read-TweakJournal {
    $sid = [Security.Principal.WindowsIdentity]::GetCurrent().User.Value
    $path = "HKLM:\SOFTWARE\WinOptimizer\Transactions\$sid"
    $value = Get-ValueSnapshot $path 'Journal'
    if ($value.Exists) { return [Management.Automation.PSSerializer]::Deserialize($value.Value) }
    return @{ Baseline = @{}; Last = @(); Pending = $false }
}
function Save-TweakJournal($journal) {
    $sid = [Security.Principal.WindowsIdentity]::GetCurrent().User.Value
    Set-Reg "HKLM:\SOFTWARE\WinOptimizer\Transactions\$sid" 'Journal' ([Management.Automation.PSSerializer]::Serialize($journal,16)) String
}
function Invoke-TweakBatch($changes, $catalog, [bool]$undo) {
    $ErrorActionPreference = 'Stop'
    $journal = Read-TweakJournal
    if ($undo) {
        for ($i = $journal.Last.Count - 1; $i -ge 0; $i--) {
            $entry = $journal.Last[$i]
            $t = $catalog | Where-Object Id -eq $entry.Before.Id | Select-Object -First 1
            if (-not $t) { throw "Tweak unavailable: $($entry.Before.Id)" }
            Restore-TweakSnapshot $t $entry.Before
            if ($entry.Baseline) { $journal.Baseline[$t.Id] = $entry.Baseline } else { $journal.Baseline.Remove($t.Id) }
            $journal.Last = @($journal.Last | Select-Object -First $i)
            Save-TweakJournal $journal
            Write-Log ('Возвращено: ' + $t.Name)
        }
        $journal.Pending = $false
        Save-TweakJournal $journal
        return
    }
    if ($journal.Pending) { throw 'Сначала отмените незавершённый набор изменений.' }
    $first = $true
    foreach ($c in $changes) {
        if ($Sync.Cancel) { break }
        $t = $c.T
        $Sync.Progress = 'Применяю: ' + $t.Name
        $before = Get-TweakSnapshot $t
        if ($t.Svc -and $c.Enable -and @( (Get-Service $t.Svc).DependentServices | Where-Object Status -ne Stopped ).Count) { throw "Active service dependencies: $($t.Svc)" }
        if ($first) { $journal.Last = @(); $first = $false }
        $old = $journal.Baseline[$t.Id]
        $journal.Last += @{ Before = $before; Baseline = $old }
        $journal.Pending = $true
        Save-TweakJournal $journal
        try {
            if (-not $c.Enable -and $old) { Restore-TweakSnapshot $t $old }
            else {
                Invoke-Tweak $t $c.Enable
                if ((Test-Tweak $t -Strict) -ne $c.Enable) { throw "Verification failed: $($t.Id)" }
            }
            if ($c.Enable) { $journal.Baseline[$t.Id] = $before } else { $journal.Baseline.Remove($t.Id) }
            $journal.Pending = $false
            Save-TweakJournal $journal
            Write-Log ('Применено: ' + $t.Name)
        } catch {
            $failure = $_
            Write-Log ("$($t.Name): " + $failure.Exception.Message)
            Restore-TweakSnapshot $t $before
            $journal.Last = @($journal.Last | Select-Object -First ($journal.Last.Count - 1))
            if ($old) { $journal.Baseline[$t.Id] = $old } else { $journal.Baseline.Remove($t.Id) }
            $journal.Pending = $false
            Save-TweakJournal $journal
            throw $failure
        }
    }
}
