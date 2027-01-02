<#
.SYNOPSIS
    TweakDock: очистка, настройка и обслуживание Windows 10/11.

.DESCRIPTION
    Графическая программа на PowerShell 5.1 (Windows Forms) без внешних зависимостей:
    очистка мусора, настройка системы с журналом отката, удаление встроенных приложений,
    автозагрузка, поиск крупных файлов и дубликатов, диагностика, светлая и тёмная тема.

    Версия : 1.1.1
    Автор  : Timortamm
    Лицензия: MIT (см. файл LICENSE). Исходный код открыт: читайте, изменяйте, распространяйте.
    Запуск : двойной щелчок по «Run_Optimizer.bat» (права администратора запрашиваются сами)
             либо: powershell -NoProfile -ExecutionPolicy Bypass -File WinOptimizer.ps1
    Данные : C:\ProgramData\WinOptimizer (журнал, резервная копия служб, настройки, звуки)

    ВНИМАНИЕ: программа изменяет системные настройки. Перед применением проверяется создание точки восстановления.
    Отменить можно последний набор системных настроек. Удаление приложений и очистка требуют отдельного подтверждения.
#>
# ==========================================================================
#  Оптимизатор Windows  (Windows 10 / 11, PowerShell 5.1)
#  Очистка мусора, твики системы, удаление лишних приложений,
#  автозагрузка, обслуживание. Перед изменением сохраняется исходное состояние.
# ==========================================================================
param([switch]$SmokeTest,[switch]$UiTest)
if ($UiTest) { $SmokeTest = $true }
$ErrorActionPreference = 'Stop'
trap {
    $message = $_.ToString() + [Environment]::NewLine + $_.ScriptStackTrace
    $log = if ($script:LogFile) { $script:LogFile } else { Join-Path ([IO.Path]::GetTempPath()) 'WinOptimizer-startup.log' }
    try { [IO.File]::AppendAllText($log, $message + [Environment]::NewLine) } catch {}
    if (-not $SmokeTest) {
        if ($script:Resources) { $message = Get-UiText $message }
        [System.Windows.Forms.MessageBox]::Show($message, 'TweakDock') | Out-Null
    }
    exit 1
}
. (Join-Path $PSScriptRoot 'Core/Localization.ps1')
. (Join-Path $PSScriptRoot 'Core/Updates.ps1')
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
Add-Type -AssemblyName Microsoft.VisualBasic
Add-Type -Name Win -Namespace Native -MemberDefinition @'
[DllImport("kernel32.dll")] public static extern IntPtr GetConsoleWindow();
[DllImport("kernel32.dll")] public static extern ulong GetTickCount64();
// SHQUERYRBINFO aligns both 64-bit counters on 8-byte boundaries.
[StructLayout(LayoutKind.Sequential, Pack=8)]
public struct BinInfo { public uint Size; public long Bytes, Items; }
[DllImport("shell32.dll", CharSet=CharSet.Unicode, PreserveSig=false)]
private static extern void SHQueryRecycleBinW(string drive, ref BinInfo info);
public static BinInfo QueryBin(string drive) {
    BinInfo info = new BinInfo(); info.Size = (uint)Marshal.SizeOf(typeof(BinInfo));
    SHQueryRecycleBinW(drive, ref info); return info;
}

[DllImport("powrprof.dll")] [return: MarshalAs(UnmanagedType.U1)]
private static extern bool GetPwrCapabilities([Out] byte[] caps);
public static byte HibernationFileType() {
    byte[] caps = new byte[128];
    if (!GetPwrCapabilities(caps)) throw new System.ComponentModel.Win32Exception();
    return caps[21]; // SYSTEM_POWER_CAPABILITIES.HiberFileType
}
[StructLayout(LayoutKind.Sequential)] private struct OpenDisplay { public IntPtr dc; public uint adapter, luidLow, luidHigh, source; }
[StructLayout(LayoutKind.Sequential)] private struct AdapterQuery { public uint adapter, kind; public IntPtr buffer; public uint size; }
[DllImport("user32.dll")] private static extern IntPtr GetDC(IntPtr window);
[DllImport("user32.dll")] private static extern int ReleaseDC(IntPtr window, IntPtr dc);
[DllImport("gdi32.dll")] private static extern int D3DKMTOpenAdapterFromHdc(ref OpenDisplay display);
[DllImport("gdi32.dll")] private static extern int D3DKMTQueryAdapterInfo(ref AdapterQuery query);
[DllImport("gdi32.dll")] private static extern int D3DKMTCloseAdapter(ref uint adapter);
public static bool SupportsGpuScheduling() {
    OpenDisplay display = new OpenDisplay();
    display.dc = GetDC(IntPtr.Zero);
    try {
        if (display.dc == IntPtr.Zero || D3DKMTOpenAdapterFromHdc(ref display) != 0) return false;
        try {
            AdapterQuery query = new AdapterQuery();
            query.adapter = display.adapter; query.kind = 70; query.size = 4;
            query.buffer = Marshal.AllocHGlobal(4);
            try { return D3DKMTQueryAdapterInfo(ref query) == 0 && (Marshal.ReadInt32(query.buffer) & 1) != 0; }
            finally { Marshal.FreeHGlobal(query.buffer); }
        } finally { D3DKMTCloseAdapter(ref display.adapter); }
    } finally { if (display.dc != IntPtr.Zero) ReleaseDC(IntPtr.Zero,display.dc); }
}

[DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr h, int n);
[DllImport("user32.dll")] public static extern bool SetProcessDPIAware();
[DllImport("uxtheme.dll", CharSet = CharSet.Unicode)] public static extern int SetWindowTheme(IntPtr hWnd, string subApp, string subIdList);
[DllImport("dwmapi.dll")] public static extern int DwmSetWindowAttribute(IntPtr hwnd, int attr, ref int value, int size);
[DllImport("user32.dll")] public static extern IntPtr SendMessage(IntPtr h, int msg, IntPtr w, IntPtr l);
[DllImport("winmm.dll")] public static extern uint timeBeginPeriod(uint ms);
[DllImport("winmm.dll")] public static extern uint timeEndPeriod(uint ms);
[DllImport("user32.dll", EntryPoint = "GetWindowLongW")] public static extern int GetWindowLong(IntPtr h, int index);
[DllImport("user32.dll", EntryPoint = "SetWindowLongW")] public static extern int SetWindowLong(IntPtr h, int index, int value);
'@
# чёткое отображение на экранах с масштабом 125-200%
try { [void][Native.Win]::SetProcessDPIAware() } catch {}
[System.Windows.Forms.Application]::EnableVisualStyles()
try { [System.Windows.Forms.Application]::SetCompatibleTextRenderingDefault($false) } catch {}
$script:Scale = 1.0
try { $g0 = [System.Drawing.Graphics]::FromHwnd([IntPtr]::Zero); $script:Scale = [double]($g0.DpiX / 96.0); $g0.Dispose() } catch {}
$script:DisplayScale = $script:Scale

# ---------- 0. Права администратора ----------
$script:LogDir  = Join-Path ([Environment]::GetFolderPath('CommonApplicationData')) 'WinOptimizer'
if ($SmokeTest) { $script:LogDir = Join-Path ([IO.Path]::GetTempPath()) ('WinOptimizer-test-' + [guid]::NewGuid().ToString('N')) }
$script:LogFile = Join-Path $script:LogDir 'log.txt'
$script:SettingsFile = Join-Path $script:LogDir 'settings.txt'
function Get-Setting([string]$key, [string]$default = '') {
    try {
        if (Test-Path -LiteralPath $script:SettingsFile) {
            foreach ($l in (Get-Content -LiteralPath $script:SettingsFile)) {
                $p = $l -split '=', 2
                if ($p.Count -eq 2 -and $p[0].Trim() -eq $key) { return $p[1].Trim() }
            }
        }
    } catch { [Diagnostics.Trace]::TraceWarning($_.Exception.Message) }
    return $default
}
$savedLanguage = Get-Setting 'language' 'ru'
if ($savedLanguage -in 'ru','en') { $script:UiOptions.Language = $savedLanguage }
$principal = [Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()
if (-not $SmokeTest -and -not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    try {
        Start-Process -FilePath (Join-Path ([Environment]::SystemDirectory) 'WindowsPowerShell\v1.0\powershell.exe') -Verb RunAs -ArgumentList ('-NoProfile -ExecutionPolicy Bypass -File "{0}"' -f $PSCommandPath)
    } catch {
        [System.Windows.Forms.MessageBox]::Show((Get-UiText '⟦AdministratorPrivilegesAreRequired⟧'), 'TweakDock') | Out-Null
    }
    exit
}

# ---------- 1. Журнал ----------
if (-not (Test-Path $script:LogDir)) { New-Item -ItemType Directory -Path $script:LogDir -Force | Out-Null }
$script:txtLog = $null
$script:InstanceLock = New-Object Threading.Mutex($false, 'Global\WinOptimizer.SystemChanges.1')
if (-not $SmokeTest) {
    try { $owned = $script:InstanceLock.WaitOne(0) } catch [Threading.AbandonedMutexException] { $owned = $true }
    if (-not $owned) { [System.Windows.Forms.MessageBox]::Show((Get-UiText '⟦WinoptimizerIsAlreadyRunning⟧')) | Out-Null; exit 1 }
}
. (Join-Path $PSScriptRoot 'Core/TweakState.ps1')
Add-Type -TypeDefinition ([IO.File]::ReadAllText((Join-Path $PSScriptRoot 'Core/FileSearch.cs'))) -Language CSharp
# общее состояние между окном и фоновыми потоками
$script:LogQ = New-Object 'System.Collections.Concurrent.ConcurrentQueue[string]'
$script:Sync = [hashtable]::Synchronized(@{ Cancel = $false; Progress = ''; Result = $null; Error = $null })

function Write-Log([string]$msg) {
    $line = '{0}  {1}' -f (Get-Date -Format 'HH:mm:ss'), $msg
    try {
        $message = Get-UiText $msg
        [Threading.Monitor]::Enter($script:Sync)
        try { Add-Content -LiteralPath $script:LogFile -Value ((Get-Date -Format 's') + '  ' + $message) -Encoding UTF8 -ErrorAction Stop }
        finally { [Threading.Monitor]::Exit($script:Sync) }
    } catch { $line += ' ⟦LogWriteFailed⟧' + $_.Exception.Message }
    if ($null -ne $script:LogQ) { $script:LogQ.Enqueue($line) }
}
function Show-Msg([string]$text, [string]$icon = 'Information') {
    if ($SmokeTest) { throw (Get-UiText $text) }
    if ($icon -eq 'Warning' -or $icon -eq 'Error') { Play-Sound 'error' }
    [void](Show-OptimizerDialog $text $icon)
}
function New-OptimizerDialog([string]$text, [string]$kind) {
    $dialog = [Windows.Forms.Form]::new()
    $dialog.Text = Get-UiText '⟦Winoptimizer⟧'
    $dialog.StartPosition = 'CenterParent'
    $dialog.ShowInTaskbar = $false
    $dialog.MinimizeBox = $false
    $dialog.MaximizeBox = $false
    $dialog.BackColor = $script:Pal.Card
    $dialog.Font = $form.Font
    $scaleFactor = $script:Scale
    $pad = [int](22*$scaleFactor)
    $dialog.Padding = [Windows.Forms.Padding]::new($pad)
    $limit = [Windows.Forms.Screen]::FromControl($form).WorkingArea
    $width = [Math]::Min([int](570*$scaleFactor),$limit.Width-40)
    $title = [Windows.Forms.Label]::new()
    $title.Text = Get-UiText ('⟦Dialog' + $kind + '⟧')
    $title.Font = [Drawing.Font]::new('Segoe UI Semibold',15)
    $title.ForeColor = switch ($kind) {
        'Permanent' { $script:Pal.Bad }
        'Error' { $script:Pal.Bad }
        'Warning' { $script:Pal.Warn }
        default { $script:Pal.Text }
    }
    $title.Dock = 'Top'
    $title.Height = $title.Font.Height + [int](16*$scaleFactor)
    $body = [Windows.Forms.TextBox]::new()
    $body.Multiline = $true
    $body.ReadOnly = $true
    $body.WordWrap = $true
    $body.TabStop = $false
    $body.ScrollBars = 'Vertical'
    $body.Dock = 'Fill'
    $body.BorderStyle = 'None'
    $body.BackColor = $dialog.BackColor
    $body.ForeColor = $script:Pal.Text
    $body.Font = $dialog.Font
    $message=if ($kind -eq 'Permanent') { $text } else { Get-UiText $text }
    $body.MaxLength=0
    $body.Text = $message -replace '(?<!\r)\n', [Environment]::NewLine
    $buttons = [Windows.Forms.FlowLayoutPanel]::new()
    $buttons.Dock = 'Bottom'
    $buttons.Height = [int](56*$scaleFactor)
    $buttons.FlowDirection = 'RightToLeft'
    $buttons.WrapContents = $false
    $choices = if ($kind -eq 'Permanent') { 'Cancel','DeleteNow' } elseif ($kind -eq 'Question') { 'Decline','Confirm' } else { 'DialogClose' }
    foreach ($choice in $choices) {
        $style = if ($choice -eq 'DeleteNow') { 'danger' } elseif ($choice -in 'Decline','Cancel') { 'default' } else { 'primary' }
        $button = New-Btn (Get-UiText ('⟦' + $choice + '⟧')) ([int](116*$scaleFactor)) $style
        $button.Height = [int](38*$scaleFactor)
        $button.Margin = [Windows.Forms.Padding]::new(10,($buttons.Height-$button.Height),0,0)
        $button.DialogResult = switch ($choice) { 'Cancel' { 'Cancel' } 'DeleteNow' { 'Yes' } 'Decline' { 'No' } 'Confirm' { 'Yes' } default { 'OK' } }
        $buttons.Controls.Add($button)
        if ($choice -notin 'Confirm','DeleteNow') {
            $dialog.CancelButton = $button
            $dialog.AcceptButton = $button
            $dialog.ActiveControl = $null
        }
    }
    $available = $width - 2*$pad - [Windows.Forms.SystemInformation]::VerticalScrollBarWidth - 10
    $measure = [Windows.Forms.TextRenderer]::MeasureText($body.Text,$body.Font,[Drawing.Size]::new($available,0x7fffff),[Windows.Forms.TextFormatFlags]'WordBreak,NoPrefix,TextBoxControl')
    $fixed = 2*$pad + $title.Height + $buttons.Height
    $height = $fixed + [Math]::Max($body.Font.Height*3, $measure.Height + $body.Font.Height)
    $dialog.ClientSize = [Drawing.Size]::new($width,[Math]::Min([int]$height,[int]($limit.Height*0.8)))
    $dialog.MinimumSize = [Drawing.Size]::new([Math]::Min($width,[int](350*$scaleFactor)),[int]($fixed+5*$body.Font.Height))
    $dialog.Controls.AddRange(@($body,$title,$buttons))
    $dialog.ActiveControl = $buttons.Controls[0]
    $dialog.Add_Disposed({param($sender,$eventArgs) $sender.Tag.Dispose()})
    $dialog.Tag = $title.Font
    return $dialog
}
function Show-OptimizerDialog([string]$text, [string]$kind) {
    $dialog = New-OptimizerDialog $text $kind
    try { return $dialog.ShowDialog($form) } finally { $dialog.Dispose() }
}
function Ask-Yes([string]$text) {
    $r = (Show-OptimizerDialog $text 'Question') -eq 'Yes'
    if ($r) { Play-Sound 'select' } else { Play-Sound 'back' }
    return $r
}
# ---------- 2. Реестр ----------
function Open-TweakRegistryKey([string]$Path, [switch]$Create) {
    if ($Path -notmatch '^HK(CU|LM):\\(.+)$') { throw '⟦UnsupportedRegistry⟧' }
    $subkey = $Matches[2]
    $hive = if ($Matches[1] -eq 'CU') { [Microsoft.Win32.Registry]::CurrentUser } else { [Microsoft.Win32.Registry]::LocalMachine }
    if ($Create) { return $hive.CreateSubKey($subkey) }
    return $hive.OpenSubKey($subkey, $true)
}
function Set-Reg($Path, $Name, $Value, $Type = 'DWord') {
    $target = Open-TweakRegistryKey $Path -Create
    try { $target.SetValue($Name, $Value, [Microsoft.Win32.RegistryValueKind]$Type) }
    finally { if ($target) { $target.Dispose() } }
}
function Get-Reg($Path, $Name) {
    try { return (Get-ItemProperty -LiteralPath $Path -Name $Name -ErrorAction Stop).$Name } catch { return $null }
}
function Remove-Reg($Path, [string]$Name) {
    # The unnamed value is an empty string in the registry API. "(default)" may itself be a real value.
    $target = Open-TweakRegistryKey $Path
    if ($null -eq $target) { return }
    try { $target.DeleteValue($Name, $false) }
    finally { $target.Dispose() }
}

function Format-Size([double]$b) {
    if ($b -ge 1GB) { return ('{0:N2}⟦0N2GbPart2⟧' -f ($b / 1GB)) }
    if ($b -ge 1MB) { return ('{0:N1}⟦0N1MbPart2⟧' -f ($b / 1MB)) }
    if ($b -ge 1KB) { return ('{0:N0}⟦0N0KbPart2⟧' -f ($b / 1KB)) }
    return ('{0}⟦0BPart2⟧' -f [long]$b)
}

# ---------- 3. Точка восстановления ----------
function New-RestorePoint([string]$desc) {
    $desc = Get-UiText $desc
    $path = 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\SystemRestore'
    $name = 'SystemRestorePointCreationFrequency'
    $restoreFailed = $false
    try {
        $snapshot = Get-ValueSnapshot $path $name
        # Checkpoint-Computer can keep polling long after VSS has failed. Use
        # the same local provider with a deadline and verify the actual list.
        $provider = @{ Namespace='root/default'; ClassName='SystemRestore'; ErrorAction='Stop' }
        $previous = @(Get-CimInstance @provider -OperationTimeoutSec 10 | ForEach-Object SequenceNumber)
        try {
            Set-Reg $path $name 0
            $argsForPoint = @{ Description=$desc; RestorePointType=[uint32]12; EventType=[uint32]100 }
            $result = Invoke-CimMethod @provider -MethodName CreateRestorePoint -Arguments $argsForPoint -OperationTimeoutSec 120
            if ($null -eq $result.ReturnValue -or $result.ReturnValue -ne 0) {
                throw ("⟦WindowsDidNotConfirmCreationOf⟧ (SystemRestore: $($result.ReturnValue))")
            }
        } finally {
            try { Restore-ValueSnapshot $snapshot }
            catch { $restoreFailed = $true; throw }
        }
        # Success from the provider alone can also mean Windows skipped the point.
        $timer = [Diagnostics.Stopwatch]::StartNew()
        do {
            $created = @(Get-CimInstance @provider -OperationTimeoutSec 10 | Where-Object {
                $_.Description -ceq $desc -and $null -ne $_.SequenceNumber -and $_.SequenceNumber -notin $previous
            })
            if ($created.Count) { break }
            if ($Sync.Cancel -or $timer.Elapsed.TotalSeconds -ge 20) { throw '⟦WindowsDidNotConfirmCreationOf⟧' }
            Start-Sleep -Milliseconds 500
        } while ($true)
        Write-Log "⟦RestorePointCreatedDescPart1⟧$desc"
        return $true
    } catch {
        if ($restoreFailed) { throw ('⟦NoVerifiedPoint⟧' + $_.Exception.Message) }
        Write-Log ('⟦CouldNotCreateARestorePoint⟧' + $_.Exception.Message)
        return $false
    }
}

# ==========================================================================
#  ТВИКИ
# ==========================================================================
$script:WindowsBuild = [int](Get-Reg 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion' 'CurrentBuildNumber')
$script:Tweaks = New-Object System.Collections.Generic.List[object]
$CatOrder = @('⟦Performance⟧', '⟦GamingAndLatency⟧', '⟦Privacy⟧', '⟦ServicesAndTasks⟧', '⟦Appearance⟧', '⟦FileExplorer⟧')

function R1($path, $name, $on, $off, $type = 'DWord') { return , @($path, $name, $on, $off, $type) }

# Level: 0 = только вручную, 1 = «безопасный» профиль, 2 = «игровой», 3 = «максимум»
function Add-Tweak {
    param(
        [string]$Id, [string]$Cat, [string]$Name, [string]$Desc, [string]$Risk = '⟦Low⟧',
        $Items = $null, [scriptblock]$Check = $null, [scriptblock]$On = $null, [scriptblock]$Off = $null,
        [int]$SvcTarget = 0, [string]$Svc = '', $Tasks = $null, [int]$Level = 0,
        [switch]$Explorer, [switch]$Rec, [switch]$Reboot
    )
    # @((R1 ...)) с одним элементом PowerShell «разворачивает» в плоский массив - возвращаем вложенность
    if ($Items -and ($Items[0] -is [string])) { $Items = , $Items }
    if ($Rec) { $Level = 1 }
    $build = $script:WindowsBuild
    $minimum = @{ hags=19041; widgets=22000; taskleft=22000; compact=22000; ctxmenu=22000; recommended=22621; navhome=22621; navgallery=22621; endtask=22621; timerres=22000; recall=26100; clicktodo=26100; copilot=22621 }
    if ($minimum.ContainsKey($Id) -and $build -lt $minimum[$Id]) { return }
    $script:Tweaks.Add([pscustomobject]@{
        Id = $Id; Cat = $Cat; Name = $Name; Desc = $Desc; Risk = $Risk
        Items = $Items; Check = $Check; On = $On; Off = $Off
        Svc = $Svc; SvcTarget = $SvcTarget; Tasks = $Tasks; Level = $Level
        Explorer = [bool]$Explorer; Rec = [bool]$Rec; Reboot = [bool]$Reboot
    })
}

# ---- резервная копия начального состояния служб (для возврата) ----
$script:SvcBackup = Join-Path $script:LogDir 'services-backup.txt'
function Get-SvcBackup([string]$name) {
    if (Test-Path -LiteralPath $script:SvcBackup) {
        foreach ($l in (Get-Content -LiteralPath $script:SvcBackup)) {
            $p = $l -split '=', 2
            if ($p[0] -eq $name) { return $p[1] }
        }
    }
    return $null
}
function Restore-SvcStart([string]$name) {
    # Import the v1.0 numeric backup only for this known service.
    $backup = Get-SvcBackup $name
    if ($backup -notmatch '^([234])\|([01])$') { throw ('⟦UnknownService⟧' + $name) }
    $mode = [int]$Matches[1]
    $delayed = [int]$Matches[2]
    $types = @{2='Automatic';3='Manual';4='Disabled'}
    Set-Service $name -StartupType $types[$mode] -ErrorAction Stop
    $path = 'HKLM:\SYSTEM\CurrentControlSet\Services\' + $name
    Set-Reg $path 'DelayedAutoStart' $delayed
    if ((Get-Reg $path Start) -ne $mode) { throw ('⟦VerifyFailed⟧' + $name) }
}

function Get-ExistingTasks($list) {
    # Query the scheduler once. A task name alone is not unique across folders.
    $wanted = @{}
    foreach ($path in $list) { $wanted[$path] = $true }
    if (-not $wanted.Count) { return }
    $found = @{}
    foreach ($task in (Get-ScheduledTask -ErrorAction Stop)) {
        $path = $task.TaskPath + $task.TaskName
        if ($wanted.ContainsKey($path)) { $found[$path] = $task }
    }
    foreach ($path in $list) { if ($found.ContainsKey($path)) { $found[$path] } }
}

# ---- параметры электропитания (только «от сети», текущая схема) ----
function Get-PowerAC([string]$sub, [string]$set) {
    $o = (Invoke-PowerCfg @('/query','SCHEME_CURRENT',$sub,$set)) -join "`n"
    $m = [regex]::Matches($o, '0x[0-9a-fA-F]{8}')
    if ($m.Count -ge 2) { return [Convert]::ToInt32($m[$m.Count - 2].Value, 16) }
    return $null
}
function Set-PowerAC([string]$sub, [string]$set, [int]$val) {
    [void](Invoke-PowerCfg @('/setacvalueindex','SCHEME_CURRENT',$sub,$set,$val))
    [void](Invoke-PowerCfg @('/setactive','SCHEME_CURRENT'))
}

function Get-TweakBlock($x) {
    if ($x -is [scriptblock]) { return $x }
    return [scriptblock]::Create([string]$x)
}

function Test-Tweak($t, [switch]$Strict) {
    try {
        if ($t.Items) {
            foreach ($i in $t.Items) {
                $entry = Get-ValueSnapshot $i[0] $i[1]
                if ($entry.Kind -ne $i[4]) { return $false }
                $v = $entry.Value
                if ($null -eq $v -or ("$v" -ne "$($i[2])")) { return $false }
            }
            return $true
        }
        if ($t.Svc) {
            $v = Get-Reg ('HKLM:\SYSTEM\CurrentControlSet\Services\' + $t.Svc) 'Start'
            return ($null -ne $v -and [int]$v -eq $t.SvcTarget)
        }
        if ($t.Tasks) {
            $ex = @(Get-ExistingTasks $t.Tasks)
            if ($ex.Count -eq 0) { return $false }
            foreach ($x in $ex) { if ($x.State -ne 'Disabled') { return $false } }
            return $true
        }
        return [bool](& (Get-TweakBlock $t.Check))
    } catch {
        if ($Strict) { throw }
        Write-Log ('⟦ReadStateFailed⟧' + $t.Name + ' / ' + $_.Exception.Message)
        return $false
    }
}

function Invoke-Tweak($t, [bool]$enable, $before) {
    if ($t.Items) {
        foreach ($i in $t.Items) {
            if ($enable) { Set-Reg $i[0] $i[1] $i[2] $i[4] }
            elseif ($null -eq $i[3]) { Remove-Reg $i[0] $i[1] }
            else { Set-Reg $i[0] $i[1] $i[3] $i[4] }
        }
    } elseif ($t.Svc) {
        if ($enable) {
            Set-Service -Name $t.Svc -StartupType Disabled -ErrorAction Stop
            Stop-Service -Name $t.Svc -ErrorAction Stop
        } else {
            if (-not (Get-SvcBackup $t.Svc)) { throw '⟦TheOriginalServiceStartupTypeIs⟧' }
            Restore-SvcStart $t.Svc
        }
    } elseif ($t.Tasks) {
        foreach ($task in $before.Tasks) {
            if ($task.Enabled -ne $enable) { continue }
            if ($enable) { Disable-ScheduledTask -TaskPath $task.Path -TaskName $task.Name -ErrorAction Stop | Out-Null }
            else { Enable-ScheduledTask -TaskPath $task.Path -TaskName $task.Name -ErrorAction Stop | Out-Null }
        }
    } else {
        if ($enable) { & (Get-TweakBlock $t.On) } else { & (Get-TweakBlock $t.Off) }
    }
}

$adv  = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced'
$expl = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer'
$cdm  = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\ContentDeliveryManager'
$guidRx = '([0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12})'

# ----- Производительность -----
$C = '⟦Performance⟧'
Add-Tweak -Id 'power' -Cat $C -Name '⟦HighPerformancePowerPlan⟧' -Risk '⟦DesktopOnly⟧' `
    -Desc '⟦ReducesPowerSavingDelaysOnDesktops⟧' `
    -Check { ((Invoke-PowerCfg @('/getactivescheme')) -join ' ') -match 'e9a42b02-d5df-448d-aa00-03f14749eb61|8c5e7fda-e8bf-4a96-9a85-a6e23a8c635c|Ultimate|High performance|Максимальная|Высокая' } `
    -On { [void](Invoke-PowerCfg @('/setactive','8c5e7fda-e8bf-4a96-9a85-a6e23a8c635c')) } `
    -Off { [void](Invoke-PowerCfg @('/setactive','381b4222-f694-41f0-9685-ff5bb260df2e')) }

Add-Tweak -Id 'bgapps' -Cat $C -Name '⟦BlockBackgroundActivityForStoreApps⟧' -Rec `
    -Desc '⟦MayInterruptNotificationsAndOtherBackground⟧' `
    -Items @(
        (R1 'HKCU:\Software\Microsoft\Windows\CurrentVersion\BackgroundAccessApplications' 'GlobalUserDisabled' 1 0),
        (R1 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Search' 'BackgroundAppGlobalToggle' 0 1))

Add-Tweak -Id 'dopt' -Cat $C -Name '⟦TurnOffPeerToPeerUpdate⟧' -Rec `
    -Desc '⟦DownloadUpdatesWithoutSharingThemWith⟧' `
    -Items @((R1 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\DeliveryOptimization' 'DODownloadMode' 0 $null))

Add-Tweak -Id 'edge' -Cat $C -Name '⟦TurnOffEdgeStartupBoostAnd⟧' -Rec `
    -Desc '⟦PreventsEdgeFromPreloadingAtSign⟧' `
    -Items @(
        (R1 'HKLM:\SOFTWARE\Policies\Microsoft\Edge' 'StartupBoostEnabled' 0 $null),
        (R1 'HKLM:\SOFTWARE\Policies\Microsoft\Edge' 'BackgroundModeEnabled' 0 $null))

Add-Tweak -Id 'faststart' -Cat $C -Name '⟦TurnOffFastStartup⟧' -Rec `
    -Desc '⟦UsesAFullShutdownThisCan⟧' `
    -Items @((R1 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Power' 'HiberbootEnabled' 0 1))

Add-Tweak -Id 'hiber' -Cat $C -Name '⟦TurnOffHibernationAndRemoveHiberfil⟧' -Risk '⟦Moderate⟧' `
    -Desc '⟦FreesDiskSpaceHibernationAndSaved⟧' `
    -Check { (Get-Reg 'HKLM:\SYSTEM\CurrentControlSet\Control\Power' 'HibernateEnabled') -eq 0 } `
    -On { [void](Invoke-PowerCfg @('/h','off')) } -Off { [void](Invoke-PowerCfg @('/h','on')) }

Add-Tweak -Id 'vfx' -Cat $C -Name '⟦ReduceInterfaceAnimations⟧' -Explorer `
    -Desc '⟦TurnsOffTaskbarAndWindowAnimations⟧' `
    -Items @(
        (R1 $adv 'TaskbarAnimations' 0 1),
        (R1 $adv 'ListviewShadow' 0 1),
        (R1 'HKCU:\Control Panel\Desktop\WindowMetrics' 'MinAnimate' '0' '1' 'String'))

Add-Tweak -Id 'storsense' -Cat $C -Name '⟦EnableStorageSense⟧' -Rec `
    -Desc '⟦LetsWindowsCleanTemporaryFilesAnd⟧' `
    -Items @((R1 'HKCU:\Software\Microsoft\Windows\CurrentVersion\StorageSense\Parameters\StoragePolicy' '01' 1 0))

Add-Tweak -Id 'menudelay' -Cat $C -Name '⟦OpenMenusFaster50MsDelay⟧' -Rec `
    -Desc '⟦ShortensTheDelayBeforeSubmenusAppear⟧' `
    -Items @((R1 'HKCU:\Control Panel\Desktop' 'MenuShowDelay' '50' '400' 'String'))

Add-Tweak -Id 'jpeg' -Cat $C -Name '⟦UseFullQualityDesktopWallpaper⟧' `
    -Desc '⟦SetsJpegWallpaperQualityTo100⟧' `
    -Items @((R1 'HKCU:\Control Panel\Desktop' 'JPEGImportQuality' 100 $null))

Add-Tweak -Id 'mouse' -Cat $C -Name '⟦TurnOffMouseAcceleration⟧' `
    -Desc '⟦UsesUnacceleratedPointerMovementAfterYou⟧' `
    -Items @(
        (R1 'HKCU:\Control Panel\Mouse' 'MouseSpeed' '0' '1' 'String'),
        (R1 'HKCU:\Control Panel\Mouse' 'MouseThreshold1' '0' '6' 'String'),
        (R1 'HKCU:\Control Panel\Mouse' 'MouseThreshold2' '0' '10' 'String'))

# ----- Приватность -----
$C = '⟦Privacy⟧'
Add-Tweak -Id 'tele' -Cat $C -Name '⟦LimitOptionalDiagnosticDataAndCeip⟧' -Rec `
    -Desc '⟦RestrictsDiagnosticCollectionAndTheCustomer⟧' `
    -Items @(
        (R1 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\DataCollection' 'AllowTelemetry' 0 $null),
        (R1 'HKLM:\SOFTWARE\Policies\Microsoft\SQMClient\Windows' 'CEIPEnable' 0 $null),
        (R1 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\AppCompat' 'AITEnable' 0 $null))

Add-Tweak -Id 'diagtrack' -Cat $C -Name '⟦StopTheDiagtrackService⟧' `
    -Desc '⟦ControlsTheConnectedUserExperiencesAnd⟧' `
    -Svc DiagTrack -SvcTarget 4

Add-Tweak -Id 'ads' -Cat $C -Name '⟦HideWindowsAdsAndSuggestions⟧' -Rec `
    -Desc '⟦SuppressesSuggestionsInStartSettingsAnd⟧' `
    -Items @(
        (R1 $cdm 'SubscribedContent-338389Enabled' 0 $null),
        (R1 $cdm 'SubscribedContent-338387Enabled' 0 $null),
        (R1 $cdm 'SubscribedContent-338393Enabled' 0 $null),
        (R1 $cdm 'SubscribedContent-353694Enabled' 0 $null),
        (R1 $cdm 'SubscribedContent-353696Enabled' 0 $null),
        (R1 $cdm 'SubscribedContent-310093Enabled' 0 $null),
        (R1 $cdm 'SystemPaneSuggestionsEnabled' 0 $null),
        (R1 $cdm 'SilentInstalledAppsEnabled' 0 $null))

Add-Tweak -Id 'adid' -Cat $C -Name '⟦TurnOffTheAdvertisingId⟧' -Rec `
    -Desc '⟦PreventsAppsFromUsingThisId⟧' `
    -Items @(
        (R1 'HKCU:\Software\Microsoft\Windows\CurrentVersion\AdvertisingInfo' 'Enabled' 0 $null),
        (R1 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Privacy' 'TailoredExperiencesWithDiagnosticDataEnabled' 0 $null))

Add-Tweak -Id 'websearch' -Cat $C -Name '⟦HideBingWebResultsInStart⟧' -Explorer -Rec `
    -Desc '⟦ShowsLocalAppsFilesAndSettings⟧' `
    -Items @((R1 'HKCU:\Software\Policies\Microsoft\Windows\Explorer' 'DisableSearchBoxSuggestions' 1 $null))

Add-Tweak -Id 'copilot' -Cat $C -Name '⟦TurnOffWindowsCopilotAndHide⟧' -Explorer -Rec `
    -Desc '⟦SetsCopilotPolicyAndHidesThe⟧' `
    -Items @(
        (R1 'HKCU:\Software\Policies\Microsoft\Windows\WindowsCopilot' 'TurnOffWindowsCopilot' 1 $null),
        (R1 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsCopilot' 'TurnOffWindowsCopilot' 1 $null),
        (R1 $adv 'ShowCopilotButton' 0 1))

Add-Tweak -Id 'recall' -Cat $C -Name '⟦TurnOffRecallSnapshots⟧' `
    -Desc '⟦SetsTheDisableaidataanalysisPolicyOnCompatible⟧' `
    -Items @(
        (R1 'HKCU:\Software\Policies\Microsoft\Windows\WindowsAI' 'DisableAIDataAnalysis' 1 $null),
        (R1 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsAI' 'DisableAIDataAnalysis' 1 $null))

Add-Tweak -Id 'widgets' -Cat $C -Name '⟦TurnOffTaskbarWidgets⟧' -Explorer -Rec `
    -Desc '⟦ControlsWidgetsThroughWindowsPolicy⟧' `
    -Items @((R1 'HKLM:\SOFTWARE\Policies\Microsoft\Dsh' 'AllowNewsAndInterests' 0 $null))

Add-Tweak -Id 'wer' -Cat $C -Name '⟦TurnOffErrorReporting⟧' `
    -Desc '⟦PreventsWindowsFromSendingCrashReports⟧' `
    -Items @((R1 'HKLM:\SOFTWARE\Microsoft\Windows\Windows Error Reporting' 'Disabled' 1 $null))

Add-Tweak -Id 'inking' -Cat $C -Name '⟦LimitHandwritingDataCollectionAndFeedback⟧' `
    -Desc '⟦DisablesTypingAndHandwritingFeedbackAnd⟧' `
    -Items @(
        (R1 'HKCU:\Software\Microsoft\Input\TIPC' 'Enabled' 0 $null),
        (R1 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\TabletPC' 'PreventHandwritingDataSharing' 1 $null),
        (R1 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\HandwritingErrorReports' 'PreventHandwritingErrorReports' 1 $null),
        (R1 'HKCU:\Software\Microsoft\Siuf\Rules' 'NumberOfSIUFInPeriod' 0 $null))

Add-Tweak -Id 'location' -Cat $C -Name '⟦BlockAppAccessToLocation⟧' -Risk '⟦Moderate⟧' `
    -Desc '⟦WeatherMapsAndOtherLocationDependent⟧' `
    -Items @((R1 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\CapabilityAccessManager\ConsentStore\location' 'Value' 'Deny' $null 'String'))

# ----- Интерфейс -----
$C = '⟦Appearance⟧'
Add-Tweak -Id 'taskleft' -Cat $C -Name '⟦AlignStartToTheLeftWindows⟧' -Explorer `
    -Desc '⟦AlignsTaskbarIconsToTheLeft⟧' `
    -Items @((R1 $adv 'TaskbarAl' 0 1))

Add-Tweak -Id 'searchbox' -Cat $C -Name '⟦HideTaskbarSearch⟧' -Explorer `
    -Desc '⟦SearchRemainsAvailableFromStartAnd⟧' `
    -Items @((R1 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Search' 'SearchboxTaskbarMode' 0 2))

Add-Tweak -Id 'taskview' -Cat $C -Name '⟦HideTheTaskViewButton⟧' -Explorer `
    -Desc '⟦WinTabStillOpensTaskView⟧' `
    -Items @((R1 $adv 'ShowTaskViewButton' 0 1))

Add-Tweak -Id 'endtask' -Cat $C -Name '⟦ShowEndTaskOnTheTaskbar⟧' -Explorer -Rec `
    -Desc '⟦RightClickAnAppIconTo⟧' `
    -Items @((R1 ($adv + '\TaskbarDeveloperSettings') 'TaskbarEndTask' 1 0))

Add-Tweak -Id 'fileext' -Cat $C -Name '⟦ShowFileNameExtensions⟧' -Explorer -Rec `
    -Desc '⟦MakesDisguisedExtensionsSuchAsPdf⟧' `
    -Items @((R1 $adv 'HideFileExt' 0 1))

Add-Tweak -Id 'sticky' -Cat $C -Name '⟦TurnOffAccessibilityShortcutPrompts⟧' -Rec `
    -Desc '⟦SuppressesTheStickyKeysFilterKeys⟧' `
    -Items @(
        (R1 'HKCU:\Control Panel\Accessibility\StickyKeys' 'Flags' '506' '510' 'String'),
        (R1 'HKCU:\Control Panel\Accessibility\Keyboard Response' 'Flags' '122' '126' 'String'),
        (R1 'HKCU:\Control Panel\Accessibility\ToggleKeys' 'Flags' '58' '62' 'String'))

Add-Tweak -Id 'recommended' -Cat $C -Name '⟦HideRecommendedInStart⟧' -Explorer `
    -Desc '⟦HidesRecentFilesAndSuggestionsOn⟧' `
    -Items @(
        (R1 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\Explorer' 'HideRecommendedSection' 1 $null),
        (R1 $adv 'Start_IrisRecommendations' 0 1))

Add-Tweak -Id 'ctxmenu' -Cat $C -Name '⟦UseTheClassicContextMenuWindows⟧' -Explorer `
    -Desc '⟦ChangesTheShellContextMenuRegistration⟧' `
    -Items @((R1 'HKCU:\Software\Classes\CLSID\{86ca1aa0-34aa-4e8b-a509-50c905bae2a2}\InprocServer32' '' '' $null 'String'))

$C = '⟦FileExplorer⟧'
$clsHome = 'HKCU:\Software\Classes\CLSID\{f874310e-b6b7-47dc-bc84-b9e6b38f5903}'
$clsGal  = 'HKCU:\Software\Classes\CLSID\{e88865ea-0e1c-4e20-9aa6-edcd0212c87c}'
$clsNet  = 'HKCU:\Software\Classes\CLSID\{F02C1A0D-BE21-4350-88B0-7367FC96EF3C}'
$clsBin  = 'HKCU:\Software\Classes\CLSID\{645FF040-5081-101B-9F08-00AA002F954E}'

Add-Tweak -Id 'launchto' -Cat $C -Name '⟦OpenFileExplorerToThisPc⟧' -Explorer -Rec `
    -Desc '⟦OpensThisPcInsteadOfHome⟧' `
    -Items @((R1 $adv 'LaunchTo' 1 2))

Add-Tweak -Id 'navhome' -Cat $C -Name '⟦HideHomeInTheNavigationPane⟧' -Explorer `
    -Desc '⟦RemovesHomeFromTheLeftPane⟧' `
    -Items @((R1 $clsHome 'System.IsPinnedToNameSpaceTree' 0 1))

Add-Tweak -Id 'navgallery' -Cat $C -Name '⟦HideGalleryInTheNavigationPane⟧' -Explorer `
    -Desc '⟦RemovesGalleryFromTheLeftPane⟧' `
    -Items @((R1 $clsGal 'System.IsPinnedToNameSpaceTree' 0 1))

Add-Tweak -Id 'navnet' -Cat $C -Name '⟦HideNetworkInTheNavigationPane⟧' -Explorer `
    -Desc '⟦RemovesNetworkFromTheLeftPane⟧' `
    -Items @((R1 $clsNet 'System.IsPinnedToNameSpaceTree' 0 1))

Add-Tweak -Id 'navbin' -Cat $C -Name '⟦ShowRecycleBinInTheNavigation⟧' -Explorer `
    -Desc '⟦MakesTheRecycleBinAccessibleFrom⟧' `
    -Items @((R1 $clsBin 'System.IsPinnedToNameSpaceTree' 1 0))

Add-Tweak -Id 'deskbin' -Cat $C -Name '⟦HideTheDesktopRecycleBinIcon⟧' -Explorer `
    -Desc '⟦YouCanStillOpenTheRecycle⟧' `
    -Items @((R1 ($expl + '\HideDesktopIcons\NewStartPanel') '{645FF040-5081-101B-9F08-00AA002F954E}' 1 $null))

Add-Tweak -Id 'compact' -Cat $C -Name '⟦EnableCompactView⟧' -Explorer `
    -Desc '⟦ReducesVerticalSpacingInFileLists⟧' `
    -Items @((R1 $adv 'UseCompactMode' 1 0))

Add-Tweak -Id 'recent' -Cat $C -Name '⟦TurnOffRecentFileAndFrequent⟧' -Explorer `
    -Desc '⟦LimitsTheHistoryShownInFile⟧' `
    -Items @(
        (R1 $expl 'ShowRecent' 0 1),
        (R1 $expl 'ShowFrequent' 0 1),
        (R1 $expl 'ShowCloudFilesInQuickAccess' 0 1),
        (R1 $adv 'Start_TrackDocs' 0 1))

# ==========================================================================
#  ДОПОЛНИТЕЛЬНЫЕ НАСТРОЙКИ (результат расширенного исследования)
# ==========================================================================
$sysProf = 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Multimedia\SystemProfile'

# ----- Производительность (дополнительно) -----
$C = '⟦Performance⟧'
Add-Tweak -Id 'startdelay' -Cat $C -Name '⟦RemoveTheStartupAppDelay⟧' -Rec `
    -Desc '⟦LetsStartupProgramsRunImmediatelyAfter⟧' `
    -Items @(
        (R1 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Serialize' 'StartupDelayInMSec' 0 $null),
        (R1 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Serialize' 'WaitForIdleState' 0 $null))

Add-Tweak -Id 'noautoreboot' -Cat $C -Name '⟦DeferUpdateRestartsWhileSignedIn⟧' -Rec `
    -Desc '⟦RequestsThatWindowsDeferAutomaticRestarts⟧' `
    -Items @((R1 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate\AU' 'NoAutoRebootWithLoggedOnUsers' 1 $null))

Add-Tweak -Id 'transparency' -Cat $C -Name '⟦TurnOffTransparencyEffects⟧' -Explorer -Level 2 `
    -Desc '⟦UsesOpaqueSurfacesInPlaceOf⟧' `
    -Items @((R1 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize' 'EnableTransparency' 0 1))

Add-Tweak -Id 'lastaccess' -Cat $C -Name '⟦NtfsDisableLastAccessTimestampUpdates⟧' -Level 2 `
    -Desc '⟦ReducesTimestampWritesWhenReadingFiles⟧' `
    -Check { ((Get-Reg 'HKLM:\SYSTEM\CurrentControlSet\Control\FileSystem' 'NtfsDisableLastAccessUpdate') -band 1) -eq 1 } `
    -On { & (Join-Path ([Environment]::SystemDirectory) 'fsutil.exe') behavior set disablelastaccess 1 | Out-Null; if ($LASTEXITCODE) { throw "fsutil ($LASTEXITCODE)" } } `
    -Off { & (Join-Path ([Environment]::SystemDirectory) 'fsutil.exe') behavior set disablelastaccess 2 | Out-Null; if ($LASTEXITCODE) { throw "fsutil ($LASTEXITCODE)" } }

Add-Tweak -Id 'ntfs8dot3' -Cat $C -Name '⟦NtfsDisableCreationOfShort8⟧' -Risk '⟦Moderate⟧' -Level 3 -Reboot `
    -Desc '⟦AffectsNewFilesLegacyInstallersMay⟧' `
    -Check { (Get-Reg 'HKLM:\SYSTEM\CurrentControlSet\Control\FileSystem' 'NtfsDisable8dot3NameCreation') -eq 1 } `
    -On { & (Join-Path ([Environment]::SystemDirectory) 'fsutil.exe') behavior set disable8dot3 1 | Out-Null; if ($LASTEXITCODE) { throw "fsutil ($LASTEXITCODE)" } } `
    -Off { & (Join-Path ([Environment]::SystemDirectory) 'fsutil.exe') behavior set disable8dot3 2 | Out-Null; if ($LASTEXITCODE) { throw "fsutil ($LASTEXITCODE)" } }

Add-Tweak -Id 'memcomp' -Cat $C -Name '⟦TurnOffMemoryCompression⟧' -Risk '⟦Moderate⟧' -Reboot `
    -Desc '⟦MayIncreasePagingUnderMemoryPressure⟧' `
    -Check { -not (Get-MMAgent).MemoryCompression } `
    -On { Disable-MMAgent -MemoryCompression } `
    -Off { Enable-MMAgent -MemoryCompression }

Add-Tweak -Id 'defcpu' -Cat $C -Name '⟦LimitDefenderScanCpuUsageTo⟧' -Level 2 `
    -Desc '⟦AdjustsScheduledScanPriorityAndCpu⟧' `
    -Check { $p = Get-MpPreference; ($p.ScanAvgCPULoadFactor -le 20) -and $p.EnableLowCpuPriority } `
    -On { Set-MpPreference -ScanAvgCPULoadFactor 20 -EnableLowCpuPriority $true } `
    -Off { Set-MpPreference -ScanAvgCPULoadFactor 50 -EnableLowCpuPriority $false }

Add-Tweak -Id 'fastshutdown' -Cat $C -Name '⟦ShortenShutdownTimeoutsForUnresponsiveApps⟧' -Risk '⟦Moderate⟧' -Level 3 `
    -Desc '⟦ReducesWaitTimesUnresponsiveAppsMay⟧' `
    -Items @(
        (R1 'HKCU:\Control Panel\Desktop' 'WaitToKillAppTimeout' '5000' '20000' 'String'),
        (R1 'HKCU:\Control Panel\Desktop' 'HungAppTimeout' '3000' '5000' 'String'))

Add-Tweak -Id 'usbsuspend' -Cat $C -Name '⟦DisableUsbSelectiveSuspendOnAc⟧' -Risk '⟦DesktopOnly⟧' -Level 3 `
    -Desc '⟦AppliesToUsbDevicesInThe⟧' `
    -Check { (Get-PowerAC '2a737441-1930-4402-8d77-b2bebba308a3' '48e6b7a6-50f5-4782-a5d4-53bb8f07e226') -eq 0 } `
    -On { Set-PowerAC '2a737441-1930-4402-8d77-b2bebba308a3' '48e6b7a6-50f5-4782-a5d4-53bb8f07e226' 0 } `
    -Off { Set-PowerAC '2a737441-1930-4402-8d77-b2bebba308a3' '48e6b7a6-50f5-4782-a5d4-53bb8f07e226' 1 }

Add-Tweak -Id 'aspm' -Cat $C -Name '⟦DisablePcieLinkPowerSavingOn⟧' -Risk '⟦DesktopOnly⟧' -Level 3 `
    -Desc '⟦MayReduceLatencyAndIncreasePower⟧' `
    -Check { (Get-PowerAC '501a4d13-42af-4429-9fd1-a8218c268e20' 'ee12f906-d277-404b-b6da-e5fa1a576df5') -eq 0 } `
    -On { Set-PowerAC '501a4d13-42af-4429-9fd1-a8218c268e20' 'ee12f906-d277-404b-b6da-e5fa1a576df5' 0 } `
    -Off { Set-PowerAC '501a4d13-42af-4429-9fd1-a8218c268e20' 'ee12f906-d277-404b-b6da-e5fa1a576df5' 1 }

Add-Tweak -Id 'onedrive' -Cat $C -Name '⟦DisableOnedriveSynchronization⟧' -Risk '⟦Moderate⟧' `
    -Desc '⟦BlocksOnedriveThroughPolicySyncedFiles⟧' `
    -Items @((R1 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\OneDrive' 'DisableFileSyncNGSC' 1 $null))

# ----- Игры и задержки -----
$C = '⟦GamingAndLatency⟧'
Add-Tweak -Id 'gamemode' -Cat $C -Name '⟦EnableWindowsGameMode⟧' -Level 2 `
    -Desc '⟦LetsWindowsPrioritizeGamesAndLimit⟧' `
    -Items @(
        (R1 'HKCU:\Software\Microsoft\GameBar' 'AutoGameModeEnabled' 1 0),
        (R1 'HKCU:\Software\Microsoft\GameBar' 'AllowAutoGameMode' 1 0))

Add-Tweak -Id 'gamedvr' -Cat $C -Name '⟦TurnOffGameDvrBackgroundRecording⟧' -Level 2 `
    -Desc '⟦DisablesRecordingAndCaptureFeaturesThat⟧' `
    -Items @(
        (R1 'HKCU:\System\GameConfigStore' 'GameDVR_Enabled' 0 1),
        (R1 'HKCU:\Software\Microsoft\Windows\CurrentVersion\GameDVR' 'AppCaptureEnabled' 0 1),
        (R1 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\GameDVR' 'AllowGameDVR' 0 $null))

Add-Tweak -Id 'gamebar' -Cat $C -Name '⟦TurnOffXboxGameBarShortcuts⟧' -Level 2 `
    -Desc '⟦ChangesGameBarStartupAndController⟧' `
    -Items @(
        (R1 'HKCU:\Software\Microsoft\GameBar' 'UseNexusForGameBarEnabled' 0 1),
        (R1 'HKCU:\Software\Microsoft\GameBar' 'ShowStartupPanel' 0 1))

Add-Tweak -Id 'hags' -Cat $C -Name '⟦HardwareAcceleratedGpuSchedulingHags⟧' -Risk '⟦Moderate⟧' -Reboot `
    -Desc '⟦RequiresCompatibleHardwareAndDriversTest⟧' `
    -Items @((R1 'HKLM:\SYSTEM\CurrentControlSet\Control\GraphicsDrivers' 'HwSchMode' 2 $null))

Add-Tweak -Id 'sysresp' -Cat $C -Name '⟦MmcssReserve10OfCpuTime⟧' -Level 2 -Reboot `
    -Desc '⟦ChangesTheCpuReservationForMultimedia⟧' `
    -Items @((R1 $sysProf 'SystemResponsiveness' 10 20))

Add-Tweak -Id 'gamesprof' -Cat $C -Name '⟦RaiseTheMmcssGamesSchedulingPriority⟧' -Level 3 -Reboot `
    -Desc '⟦SetsPriority6AndTheHigh⟧' `
    -Items @(
        (R1 ($sysProf + '\Tasks\Games') 'Priority' 6 2),
        (R1 ($sysProf + '\Tasks\Games') 'Scheduling Category' 'High' 'Medium' 'String'))

Add-Tweak -Id 'nettrottle' -Cat $C -Name '⟦DisableMultimediaNetworkThrottling⟧' -Risk '⟦UncertainBenefit⟧' -Level 3 -Reboot `
    -Desc '⟦ChangesNetworkthrottlingindexLatencyImprovementsDependOn⟧' `
    -Items @((R1 $sysProf 'NetworkThrottlingIndex' -1 10))

Add-Tweak -Id 'timerres' -Cat $C -Name '⟦UseGlobalTimerResolutionRequestsWindows⟧' -Risk '⟦UncertainBenefit⟧' -Level 3 -Reboot `
    -Desc '⟦LetsTimerRequestsAffectTheWhole⟧' `
    -Items @((R1 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\kernel' 'GlobalTimerResolutionRequests' 1 $null))

Add-Tweak -Id 'powerthrottle' -Cat $C -Name '⟦TurnOffPowerThrottling⟧' -Risk '⟦DesktopOnly⟧' -Level 3 -Reboot `
    -Desc '⟦AllowsBackgroundProcessesToUseMore⟧' `
    -Items @((R1 'HKLM:\SYSTEM\CurrentControlSet\Control\Power\PowerThrottling' 'PowerThrottlingOff' 1 $null))

$nagleItems = @()
$ifRoot = 'HKLM:\SYSTEM\CurrentControlSet\Services\Tcpip\Parameters\Interfaces'
if (Test-Path -LiteralPath $ifRoot) {
    foreach ($k in (Get-ChildItem -LiteralPath $ifRoot -ErrorAction SilentlyContinue)) {
        $kp = $ifRoot + '\' + $k.PSChildName
        $nagleItems += , (R1 $kp 'TcpAckFrequency' 1 $null)
        $nagleItems += , (R1 $kp 'TCPNoDelay' 1 $null)
    }
}
if ($nagleItems.Count -gt 0) {
    Add-Tweak -Id 'nagle' -Cat $C -Name '⟦DisableNagleAndDelayedTcpAcknowledgments⟧' -Risk '⟦UncertainBenefit⟧' -Level 3 -Reboot `
        -Desc '⟦ChangesTcpSettingsOnTheListed⟧' `
        -Items $nagleItems
}

Add-Tweak -Id 'hvci' -Cat $C -Name '⟦TurnOffMemoryIntegrityHvci⟧' -Risk '⟦High⟧' -Reboot `
    -Desc '⟦ReducesWindowsKernelProtectionAntiCheat⟧' `
    -Items @((R1 'HKLM:\SYSTEM\CurrentControlSet\Control\DeviceGuard\Scenarios\HypervisorEnforcedCodeIntegrity' 'Enabled' 0 1))

# ----- Приватность (дополнительно) -----
$C = '⟦Privacy⟧'
Add-Tweak -Id 'activity' -Cat $C -Name '⟦TurnOffActivityHistory⟧' -Rec `
    -Desc '⟦LimitsCollectionAndSubmissionOfActivity⟧' `
    -Items @(
        (R1 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\System' 'EnableActivityFeed' 0 $null),
        (R1 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\System' 'PublishUserActivities' 0 $null),
        (R1 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\System' 'UploadUserActivities' 0 $null))

Add-Tweak -Id 'trackprogs' -Cat $C -Name '⟦StopTrackingAppLaunchesForStart⟧' -Explorer -Level 2 `
    -Desc '⟦StopsStartFromTrackingYourMost⟧' `
    -Items @((R1 $adv 'Start_TrackProgs' 0 1))

Add-Tweak -Id 'clicktodo' -Cat $C -Name '⟦TurnOffClickToDo⟧' -Level 2 -Reboot `
    -Desc '⟦SetsTheDisableclicktodoPolicyForThe⟧' `
    -Items @(
        (R1 'HKCU:\Software\Policies\Microsoft\Windows\WindowsAI' 'DisableClickToDo' 1 $null),
        (R1 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsAI' 'DisableClickToDo' 1 $null))

Add-Tweak -Id 'edgeads' -Cat $C -Name '⟦LimitAdsAndDiagnosticDataIn⟧' -Level 2 `
    -Desc '⟦DisablesShoppingSuggestionsPersonalizationReportsAnd⟧' `
    -Items @(
        (R1 'HKLM:\SOFTWARE\Policies\Microsoft\Edge' 'ShowRecommendationsEnabled' 0 $null),
        (R1 'HKLM:\SOFTWARE\Policies\Microsoft\Edge' 'EdgeShoppingAssistantEnabled' 0 $null),
        (R1 'HKLM:\SOFTWARE\Policies\Microsoft\Edge' 'PersonalizationReportingEnabled' 0 $null),
        (R1 'HKLM:\SOFTWARE\Policies\Microsoft\Edge' 'MetricsReportingEnabled' 0 $null),
        (R1 'HKLM:\SOFTWARE\Policies\Microsoft\Edge' 'UserFeedbackAllowed' 0 $null),
        (R1 'HKLM:\SOFTWARE\Policies\Microsoft\Edge' 'DefaultBrowserSettingsCampaignEnabled' 0 $null))

Add-Tweak -Id 'spotlight' -Cat $C -Name '⟦TurnOffWindowsSpotlightAndLock⟧' -Level 2 `
    -Desc '⟦HidesSpotlightContentAdsAndSuggestions⟧' `
    -Items @(
        (R1 'HKCU:\Software\Policies\Microsoft\Windows\CloudContent' 'DisableWindowsSpotlightFeatures' 1 $null),
        (R1 'HKCU:\Software\Policies\Microsoft\Windows\CloudContent' 'DisableSpotlightCollectionOnDesktop' 1 $null),
        (R1 $cdm 'RotatingLockScreenEnabled' 0 $null),
        (R1 $cdm 'RotatingLockScreenOverlayEnabled' 0 $null))

Add-Tweak -Id 'searchhl' -Cat $C -Name '⟦TurnOffSearchHighlights⟧' -Explorer -Level 2 `
    -Desc '⟦RemovesDailyIllustrationsAndNewsFrom⟧' `
    -Items @((R1 'HKCU:\Software\Microsoft\Windows\CurrentVersion\SearchSettings' 'IsDynamicSearchBoxEnabled' 0 1))

# ----- Службы и задачи -----
$C = '⟦ServicesAndTasks⟧'
$telTasks = @(
    '\Microsoft\Windows\Application Experience\Microsoft Compatibility Appraiser',
    '\Microsoft\Windows\Application Experience\ProgramDataUpdater',
    '\Microsoft\Windows\Application Experience\StartupAppTask',
    '\Microsoft\Windows\Application Experience\PcaPatchDbTask',
    '\Microsoft\Windows\Customer Experience Improvement Program\Consolidator',
    '\Microsoft\Windows\Customer Experience Improvement Program\UsbCeip',
    '\Microsoft\Windows\Customer Experience Improvement Program\KernelCeipTask',
    '\Microsoft\Windows\Feedback\Siuf\DmClient',
    '\Microsoft\Windows\Feedback\Siuf\DmClientOnScenarioDownload',
    '\Microsoft\Windows\Windows Error Reporting\QueueReporting',
    '\Microsoft\Windows\Autochk\Proxy')
Add-Tweak -Id 'teltasks' -Cat $C -Name '⟦DisableScheduledTelemetryTasks⟧' -Level 2 -Tasks $telTasks `
    -Desc '⟦ChangesExistingCompatibilityFeedbackAndReporting⟧'

$svcList = @(
    @('MapsBroker', '⟦DownloadedMapsManager⟧', 4, '⟦SupportsDownloadedMapsForOfflineUse⟧', '⟦Low⟧', 2),
    @('Fax', '⟦Fax⟧', 4, '⟦RequiredForFaxModemSupport⟧', '⟦Low⟧', 2),
    @('AJRouter', '⟦AlljoynRouter⟧', 4, '⟦SupportsDevicesAndAppsUsingAlljoyn⟧', '⟦Low⟧', 2),
    @('WMPNetworkSvc', '⟦WindowsMediaPlayerNetworkSharing⟧', 4, '⟦SharesYourMediaLibraryOverDlna⟧', '⟦Low⟧', 2),
    @('wisvc', '⟦WindowsInsiderService⟧', 4, '⟦SupportsWindowsInsiderBuilds⟧', '⟦Low⟧', 2),
    @('RemoteRegistry', '⟦RemoteRegistry⟧', 4, '⟦AllowsRemoteRegistryAccessOftenAlready⟧', '⟦Low⟧', 3),
    @('LanmanServer', '⟦ServerFileAndPrinterSharing⟧', 4, '⟦DisablingThisServiceCanInterruptNetwork⟧', '⟦Moderate⟧', 0),
    @('Spooler', '⟦PrintSpooler⟧', 4, '⟦RequiredForPrintersIncludingMicrosoftPrint⟧', '⟦Moderate⟧', 0),
    @('SysMain', 'SysMain (Superfetch)', 4, '⟦MayAffectApplicationLaunchTimesTest⟧', '⟦UncertainBenefit⟧', 0),
    @('WSearch', '⟦WindowsSearchIndexing⟧', 4, '⟦DisablingIndexingMayReduceDiskActivity⟧', '⟦UncertainBenefit⟧', 0)
)
foreach ($sv in $svcList) {
    if (Test-Path -LiteralPath ('HKLM:\SYSTEM\CurrentControlSet\Services\' + $sv[0])) {
        Add-Tweak -Id ('svc_' + $sv[0]) -Cat $C -Name ('⟦Service⟧' + $sv[1] + ' (' + $sv[0] + '⟦Disabled⟧') -Risk $sv[4] -Level $sv[5] -Svc $sv[0] -SvcTarget $sv[2] -Desc $sv[3]
    }
}

# ----- Профили: какие настройки отмечать (0 = только вручную) -----
$LevelMap = @{
    'power' = 2; 'vfx' = 2; 'mouse' = 0; 'jpeg' = 0
    'diagtrack' = 3; 'recall' = 3; 'wer' = 3; 'inking' = 3
    'hiber' = 0; 'location' = 0
}
foreach ($t in $script:Tweaks) {
    if ($LevelMap.ContainsKey($t.Id)) { $t.Level = $LevelMap[$t.Id] }
    if ($t.Risk -eq '⟦Low⟧' -and ($t.Svc -or $t.Id -in 'sticky','storsense','bgapps','teltasks','gamesprof','sysresp','defcpu','ctxmenu','lastaccess','startdelay','wer')) { $t.Risk = '⟦Moderate⟧' }
    if ($t.Svc -in 'Spooler','WSearch','LanmanServer') { $t.Desc += ' ⟦RequiredServiceRestoreOnly⟧' }
    if ($t.Risk -ne '⟦Low⟧') { $t.Level = 0; $t.Rec = $false }
}

# ==========================================================================
#  ОЧИСТКА
# ==========================================================================
$L = [Environment]::GetFolderPath('LocalApplicationData')
$roaming = [Environment]::GetFolderPath('ApplicationData')
$userTemp = Join-Path $L 'Temp'
$CleanTargets = @(
    @{ Id = 'tmpuser'; Name = '⟦UserTemporaryFiles⟧'; Desc = '⟦TempFolder⟧'; Checked = $true; Paths = @($userTemp) },
    @{ Id = 'tmpwin'; Name = '⟦WindowsTemporaryFiles⟧'; Desc = 'C:\Windows\Temp'; Checked = $false; Paths = @((Join-Path ([Environment]::GetFolderPath('Windows')) 'Temp')) },
    @{ Id = 'wu'; Type = 'WU'; Name = '⟦WindowsUpdateDownloadCache⟧'; Desc = '⟦DownloadedUpdatesInSoftwaredistributionDownload⟧'; Checked = $false; Paths = @((Join-Path ([Environment]::GetFolderPath('Windows')) 'SoftwareDistribution\Download')) },
    @{ Id = 'do'; Name = '⟦DeliveryOptimizationCache⟧'; Desc = '⟦DownloadedDeliveryData⟧'; Checked = $false; Paths = @((Join-Path ([Environment]::GetFolderPath('Windows')) 'ServiceProfiles\NetworkService\AppData\Local\Microsoft\Windows\DeliveryOptimization\Cache')) },
    @{ Id = 'shader'; Name = '⟦ShaderCachesDirectxNvidiaAmd⟧'; Desc = '⟦GamesRebuildTheseCachesAndMay⟧'; Checked = $true; Paths = @("$L\D3DSCache", "$L\NVIDIA\DXCache", "$L\NVIDIA\GLCache", "$L\AMD\DxCache", "$L\AMD\GLCache") },
    @{ Id = 'thumb'; Name = '⟦ThumbnailCache⟧'; Desc = '⟦ThumbnailAndIconDatabasesFilesIn⟧'; Checked = $true; Paths = @("$L\Microsoft\Windows\Explorer\thumbcache_*.db", "$L\Microsoft\Windows\Explorer\iconcache_*.db") },
    @{ Id = 'inet'; Name = '⟦InternetCacheInetcache⟧'; Desc = '⟦CachedContentFromWindowsWebComponents⟧'; Checked = $true; Paths = @("$L\Microsoft\Windows\INetCache") },
    @{ Id = 'store'; Name = '⟦MicrosoftStoreCache⟧'; Desc = '⟦LocalStoreCacheFiles⟧'; Checked = $true; Paths = @("$L\Packages\Microsoft.WindowsStore_8wekyb3d8bbwe\LocalCache") },
    @{ Id = 'winlogs'; Name = '⟦WindowsServicingLogs⟧'; Desc = '⟦CbsDismAndWindowsUpdateLogs⟧'; Checked = $false; Paths = @((Join-Path ([Environment]::GetFolderPath('Windows')) 'Logs\CBS'), (Join-Path ([Environment]::GetFolderPath('Windows')) 'Logs\DISM'), (Join-Path ([Environment]::GetFolderPath('Windows')) 'Logs\WindowsUpdate'), (Join-Path ([Environment]::GetFolderPath('CommonApplicationData')) 'USOShared\Logs')) },
    @{ Id = 'appcache'; Name = '⟦ApplicationCaches⟧'; Desc = '⟦CloseDiscordSlackVsCodeSpotify⟧'; Checked = $true; Paths = @("$roaming\discord\Cache", "$roaming\discord\Code Cache", "$roaming\discord\GPUCache", "$roaming\Slack\Cache", "$roaming\Slack\Code Cache", "$roaming\Slack\GPUCache", "$roaming\Code\Cache", "$roaming\Code\CachedData", "$roaming\Code\Code Cache", "$roaming\Code\GPUCache", "$L\Spotify\Storage", "$L\Steam\htmlcache", "$L\EpicGamesLauncher\Saved\webcache*") },
    @{ Id = 'devcache'; Name = '⟦DeveloperCaches⟧'; Desc = '⟦NpmPipAndNugetMayDownload⟧'; Checked = $false; Paths = @("$L\npm-cache", "$L\pip\Cache", "$L\NuGet\v3-cache") },
    @{ Id = 'wer'; Name = '⟦WindowsErrorReportingFiles⟧'; Desc = 'ProgramData\Microsoft\Windows\WER'; Checked = $false; Paths = @((Join-Path ([Environment]::GetFolderPath('CommonApplicationData')) 'Microsoft\Windows\WER\ReportArchive'), (Join-Path ([Environment]::GetFolderPath('CommonApplicationData')) 'Microsoft\Windows\WER\ReportQueue'), (Join-Path ([Environment]::GetFolderPath('CommonApplicationData')) 'Microsoft\Windows\WER\Temp')) },
    @{ Id = 'dumps'; Name = '⟦MemoryAndCrashDumps⟧'; Desc = 'CrashDumps, Minidump, MEMORY.DMP'; Checked = $false; Paths = @("$L\CrashDumps", (Join-Path ([Environment]::GetFolderPath('Windows')) 'Minidump'), (Join-Path ([Environment]::GetFolderPath('Windows')) 'MEMORY.DMP'), (Join-Path ([Environment]::GetFolderPath('Windows')) 'LiveKernelReports')) },
    @{ Id = 'chrome'; Name = '⟦GoogleChromeCache⟧'; Desc = '⟦CloseChromeFirstPasswordsAndBookmarks⟧'; Checked = $true; Paths = @("$L\Google\Chrome\User Data\*\Cache", "$L\Google\Chrome\User Data\*\Code Cache", "$L\Google\Chrome\User Data\*\GPUCache") },
    @{ Id = 'edge'; Name = '⟦MicrosoftEdgeCache⟧'; Desc = '⟦CloseTheBrowserBeforeCleaning⟧'; Checked = $true; Paths = @("$L\Microsoft\Edge\User Data\*\Cache", "$L\Microsoft\Edge\User Data\*\Code Cache", "$L\Microsoft\Edge\User Data\*\GPUCache") },
    @{ Id = 'brave'; Name = '⟦BraveCache⟧'; Desc = '⟦CloseTheBrowserBeforeCleaning⟧'; Checked = $true; Paths = @("$L\BraveSoftware\Brave-Browser\User Data\*\Cache", "$L\BraveSoftware\Brave-Browser\User Data\*\Code Cache", "$L\BraveSoftware\Brave-Browser\User Data\*\GPUCache") },
    @{ Id = 'firefox'; Name = '⟦FirefoxCache⟧'; Desc = '⟦CloseTheBrowserBeforeCleaning⟧'; Checked = $true; Paths = @("$L\Mozilla\Firefox\Profiles\*\cache2") },
    @{ Id = 'recycle'; Type = 'Recycle'; Name = '⟦RecycleBin⟧'; Desc = '⟦PermanentlyEmptiesTheCurrentUserS⟧'; Checked = $false; Paths = @() },
    @{ Id = 'recent'; Name = '⟦RecentDocuments⟧'; Desc = '⟦RecentItemsFolder⟧'; Checked = $false; Paths = @((Join-Path $env:APPDATA 'Microsoft\Windows\Recent')) },
    @{ Id = 'events'; Type = 'Events'; Name = '⟦WindowsEventLogs⟧'; Desc = '⟦ClearsDiagnosticHistoryUsuallyUnnecessary⟧'; Checked = $false; Paths = @() },
    @{ Id = 'winold'; Type = 'WinOld'; Name = '⟦PreviousWindowsInstallationAndUpgradeFiles⟧'; Desc = '⟦DeletingThePreviousInstallationPreventsRolling⟧'; Checked = $false; Paths = @((Join-Path $env:SystemDrive 'Windows.old'), (Join-Path $env:SystemDrive '$WINDOWS.~BT'), (Join-Path $env:SystemDrive '$WINDOWS.~WS')) }
)

function Test-LinkPath([string]$path) {
    $p = [IO.Path]::GetFullPath($path)
    while ($p) {
        if ([IO.File]::GetAttributes($p) -band [IO.FileAttributes]::ReparsePoint) { return $true }
        $parent = [IO.Directory]::GetParent($p)
        if (-not $parent) { break }
        $p = $parent.FullName
    }
    return $false
}

function Get-Targets($paths) {
    foreach ($p in $paths) {
        if ($p -notmatch '^[A-Za-z]:\\.+') { continue }
        $escaped = [Management.Automation.WildcardPattern]::Escape($p).Replace(([char]96 + '*'), '*')
        foreach ($item in (Get-Item -Path $escaped -Force -ErrorAction SilentlyContinue)) {
            if ($item.FullName.TrimEnd('\') -eq [IO.Path]::GetPathRoot($item.FullName).TrimEnd('\')) { continue }
            if ($script:Sync.Cancel) { return }
            if ($item.Attributes -band [IO.FileAttributes]::System) { continue }
            if (-not (Test-LinkPath $item.FullName)) { $item }
        }
    }
}

function Get-RecycleVolumes {
    foreach ($drive in [IO.DriveInfo]::GetDrives()) {
        if (-not $drive.IsReady -or $drive.DriveType -notin 'Fixed','Removable') { continue }
        try {
            $bin = [Native.Win]::QueryBin($drive.Name)
            [pscustomobject]@{ Drive=$drive.Name.Substring(0,1); Bytes=$bin.Bytes; Items=$bin.Items }
        } catch { Write-Log ($drive.Name + ': ' + $_.Exception.GetBaseException().Message) }
    }
}
function Get-RecycleBytes {
    $sum = [long]0
    foreach ($bin in (Get-RecycleVolumes)) { $sum += $bin.Bytes }
    return $sum
}
function Get-DirSize([string]$root) {
    $sum = [long]0
    $stack = New-Object System.Collections.Generic.Stack[string]
    $stack.Push($root)
    while ($stack.Count -gt 0) {
        if ($script:Sync.Cancel) { break }
        $dir = $stack.Pop()
        try {
            if (Test-LinkPath $dir) { continue }
            $di = New-Object System.IO.DirectoryInfo($dir)
            foreach ($f in $di.EnumerateFiles()) {
                if ($script:Sync.Cancel) { break }
                if (-not ($f.Attributes -band ([IO.FileAttributes]::System -bor [IO.FileAttributes]::ReparsePoint))) { $sum += $f.Length }
            }
            foreach ($d in $di.EnumerateDirectories()) {
                if ($script:Sync.Cancel) { break }
                if ($d.Attributes -band ([IO.FileAttributes]::ReparsePoint -bor [IO.FileAttributes]::System)) { continue }
                $stack.Push($d.FullName)
            }
        } catch { Write-Log ($dir + ': ' + $_.Exception.Message) }
    }
    return $sum
}

# Не переходим по ссылкам и не удаляем их.
function Remove-TreeSafe([string]$path, [bool]$removeSelf) {
    if ($script:Sync.Cancel -or (Test-LinkPath $path)) { return }
    try {
        $di = New-Object System.IO.DirectoryInfo($path)
        foreach ($f in $di.EnumerateFiles()) {
            if ($script:Sync.Cancel) { return }
            if ($f.Attributes -band ([IO.FileAttributes]::ReparsePoint -bor [IO.FileAttributes]::System)) { continue }
            try { $f.Delete() } catch { Write-Log ($f.FullName + ': ' + $_.Exception.Message) }
        }
        foreach ($d in $di.EnumerateDirectories()) {
            if ($script:Sync.Cancel) { break }
            if ($d.Attributes -band ([IO.FileAttributes]::ReparsePoint -bor [IO.FileAttributes]::System)) {
                continue
            } else {
                Remove-TreeSafe $d.FullName $true
            }
        }
        if ($removeSelf -and -not $script:Sync.Cancel) { try { $di.Delete() } catch { Write-Log $_.Exception.Message } }
    } catch { Write-Log $_.Exception.Message }
}

function Get-ItemSize($item) {
    if ($item.Attributes -band ([IO.FileAttributes]::System -bor [IO.FileAttributes]::ReparsePoint)) { return 0L }
    if ($item.PSIsContainer) { return (Get-DirSize $item.FullName) }
    return [long]$item.Length
}
function Get-CleanSize($t) {
    $sum = [long]0
    switch ($t.Type) {
        'Recycle' {
            $sum = Get-RecycleBytes
        }
        'Events' {
            $d = Join-Path ([Environment]::GetFolderPath('Windows')) 'System32\winevt\Logs'
            $m = Get-ChildItem -LiteralPath $d -Force -File -ErrorAction SilentlyContinue | Measure-Object -Property Length -Sum
            $sum = [long]$m.Sum
        }
        default {
            foreach ($i in (Get-Targets $t.Paths)) { $sum += (Get-ItemSize $i) }
        }
    }
    return $sum
}

function Clear-Target($t) {
    switch ($t.Type) {
        'Recycle' {
            foreach ($bin in (Get-RecycleVolumes)) {
                if ($script:Sync.Cancel) { break }
                if ($bin.Items -gt 0) { Clear-RecycleBin -DriveLetter $bin.Drive -Force -ErrorAction Stop }
            }
        }
        'Events' {
            $wevtutil=Join-Path ([Environment]::SystemDirectory) 'wevtutil.exe'
            $logs=& $wevtutil el
            if ($LASTEXITCODE) { throw "wevtutil ($LASTEXITCODE)" }
            foreach ($log in $logs) {
                if ($script:Sync.Cancel) { break }
                $output = & $wevtutil cl "$log" 2>&1
                if ($LASTEXITCODE) { throw ("wevtutil [$log] $output") }
            }
        }
        'WinOld' {
            Start-Process -FilePath (Join-Path ([Environment]::SystemDirectory) 'cleanmgr.exe') -Wait -ErrorAction Stop
        }
        'WU' {
            # Skip locked downloads. Windows Update and BITS keep their service state.
            foreach ($i in (Get-Targets $t.Paths)) {
                if ($script:Sync.Cancel) { break }
                if ($i.PSIsContainer) { Remove-TreeSafe $i.FullName $false }
            }
        }
        default {
            foreach ($i in (Get-Targets $t.Paths)) {
                if ($script:Sync.Cancel) { break }
                if ($i.PSIsContainer) {
                    Remove-TreeSafe $i.FullName $false
                } else {
                    try {
                        if (Test-LinkPath $i.FullName) { continue }
                        if ([IO.File]::GetAttributes($i.FullName) -band [IO.FileAttributes]::System) { continue }
                        if ($script:Sync.Cancel) { break }
                        $i.Delete()
                    } catch { Write-Log ($i.FullName + ': ' + $_.Exception.Message) }
                }
            }
        }
    }
}

# ==========================================================================
#  УДАЛЕНИЕ ПРИЛОЖЕНИЙ
# ==========================================================================
$AppList = @(
    @('Microsoft.WindowsCamera', '⟦Camera⟧'),
    @('Microsoft.Windows.DevHome', 'Dev Home'),
    @('Microsoft.WindowsFeedbackHub', '⟦FeedbackHub⟧'),
    @('Microsoft.Copilot', 'Copilot'),
    @('Microsoft.MicrosoftOfficeHub', 'Microsoft 365 (Office hub / Copilot)'),
    @('Microsoft.BingSearch', 'Bing Search'),
    @('Clipchamp.Clipchamp', 'Clipchamp'),
    @('Microsoft.BingNews', '⟦MicrosoftNews⟧'),
    @('Microsoft.BingWeather', '⟦MsnWeather⟧'),
    @('MSTeams', 'Microsoft Teams'),
    @('MicrosoftTeams', '⟦MicrosoftTeamsLegacyChat⟧'),
    @('Microsoft.Todos', 'Microsoft To Do'),
    @('Microsoft.OutlookForWindows', '⟦OutlookNew⟧'),
    @('Microsoft.PowerAutomateDesktop', 'Power Automate'),
    @('MicrosoftCorporationII.QuickAssist', '⟦QuickAssist⟧'),
    @('Microsoft.MicrosoftSolitaireCollection', 'Solitaire Collection'),
    @('Microsoft.WindowsSoundRecorder', '⟦SoundRecorder⟧'),
    @('Microsoft.MicrosoftStickyNotes', 'Sticky Notes'),
    @('Microsoft.GetHelp', '⟦GetHelp⟧'),
    @('Microsoft.Getstarted', '⟦Tips⟧'),
    @('Microsoft.WindowsMaps', '⟦Maps⟧'),
    @('Microsoft.YourPhone', '⟦PhoneLink⟧'),
    @('Microsoft.ZuneVideo', '⟦MoviesTv⟧'),
    @('Microsoft.People', '⟦People⟧'),
    @('Microsoft.549981C3F5F10', 'Cortana')

)

function Get-InstalledAppNames {
    Get-AppxPackage -AllUsers -ErrorAction Stop | Where-Object { -not $_.NonRemovable -and -not $_.IsFramework } | Select-Object -ExpandProperty Name -Unique
}

function Remove-AppByName([string]$name) {
    Get-AppxPackage -AllUsers -Name $name -ErrorAction Stop | ForEach-Object {
        if ($_.NonRemovable -or $_.IsFramework -or $_.SignatureKind -eq "System") { throw "⟦ProtectedPackage⟧$name" }
        Remove-AppxPackage -Package $_.PackageFullName -AllUsers -ErrorAction Stop
    }
    Get-AppxProvisionedPackage -Online -ErrorAction Stop | Where-Object { $_.DisplayName -eq $name } | ForEach-Object {
        Remove-AppxProvisionedPackage -Online -PackageName $_.PackageName -ErrorAction Stop | Out-Null
    }
    if ((Get-AppxPackage -AllUsers -Name $name -ErrorAction Stop) -or
        (Get-AppxProvisionedPackage -Online -ErrorAction Stop | Where-Object DisplayName -eq $name)) { throw "⟦PackageRemaining⟧$name" }
}

# ==========================================================================
#  АВТОЗАГРУЗКА
# ==========================================================================
function Get-StartupEntries {
    $list = @()
    $skip = 'PSPath', 'PSParentPath', 'PSChildName', 'PSDrive', 'PSProvider'
    $runKeys = @(
        @{ Path = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run'; Appr = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\Run'; Src = '⟦RegistryCurrentUser⟧' },
        @{ Path = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Run'; Appr = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\Run'; Src = '⟦RegistryAllUsers⟧' },
        @{ Path = 'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Run'; Appr = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\Run32'; Src = '⟦Registry32Bit⟧' }
    )
    foreach ($k in $runKeys) {
        if (-not (Test-Path -LiteralPath $k.Path)) { continue }
        $props = Get-ItemProperty -LiteralPath $k.Path
        foreach ($p in $props.PSObject.Properties) {
            if ($p.MemberType -ne 'NoteProperty' -or $skip -contains $p.Name) { continue }
            $b = Get-Reg $k.Appr $p.Name
            $en = (-not $b) -or (($b[0] % 2) -eq 0)
            $list += [pscustomobject]@{ Name = $p.Name; Cmd = [string]$p.Value; Src = $k.Src; Appr = $k.Appr; Key = $p.Name; Enabled = $en }
        }
    }
    $folders = @(
        @{ Path = (Join-Path $env:APPDATA 'Microsoft\Windows\Start Menu\Programs\Startup'); Appr = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\StartupFolder'; Src = '⟦StartupFolderCurrentUser⟧' },
        @{ Path = (Join-Path ([Environment]::GetFolderPath('CommonApplicationData')) 'Microsoft\Windows\Start Menu\Programs\StartUp'); Appr = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\StartupFolder'; Src = '⟦StartupFolderAllUsers⟧' }
    )
    foreach ($f in $folders) {
        if (-not (Test-Path -LiteralPath $f.Path)) { continue }
        foreach ($file in (Get-ChildItem -LiteralPath $f.Path -File -Force -ErrorAction SilentlyContinue | Where-Object { $_.Name -ne 'desktop.ini' })) {
            $b = Get-Reg $f.Appr $file.Name
            $en = (-not $b) -or (($b[0] % 2) -eq 0)
            $list += [pscustomobject]@{ Name = $file.Name; Cmd = $file.FullName; Src = $f.Src; Appr = $f.Appr; Key = $file.Name; Enabled = $en }
        }
    }
    return $list
}

function Set-StartupState($entry, [bool]$enable) {
    if ($enable) { $bytes = [byte[]](2, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0) }
    else         { $bytes = [byte[]](3, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0) }
    $snapshot = Get-ValueSnapshot $entry.Appr $entry.Key
    try {
        Set-Reg $entry.Appr $entry.Key $bytes 'Binary'
        $check = Get-ValueSnapshot $entry.Appr $entry.Key
        if ($check.Kind -ne 'Binary' -or $check.Value[0] -ne $bytes[0]) { throw ('⟦VerifyFailed⟧' + $entry.Name) }
    } catch { Restore-ValueSnapshot $snapshot; throw }
}

# ==========================================================================
#  ГРАФИЧЕСКИЙ ИНТЕРФЕЙС
# ==========================================================================
$script:Themes = @{
    light = @{
        Accent = [System.Drawing.Color]::FromArgb(14, 165, 140); AccentHover = [System.Drawing.Color]::FromArgb(10, 138, 117); AccentDown = [System.Drawing.Color]::FromArgb(8, 112, 95); AccentFore = [System.Drawing.Color]::FromArgb(255, 255, 255)
        Back = [System.Drawing.Color]::FromArgb(244, 247, 251); Card = [System.Drawing.Color]::FromArgb(255, 255, 255); Line = [System.Drawing.Color]::FromArgb(226, 232, 240); Text = [System.Drawing.Color]::FromArgb(23, 33, 45)
        Muted = [System.Drawing.Color]::FromArgb(100, 116, 139); Ok = [System.Drawing.Color]::FromArgb(22, 163, 74); Warn = [System.Drawing.Color]::FromArgb(217, 119, 6); Bad = [System.Drawing.Color]::FromArgb(220, 38, 38)
        SwitchOff = [System.Drawing.Color]::FromArgb(188, 198, 214); Track = [System.Drawing.Color]::FromArgb(232, 237, 244); LogBack = [System.Drawing.Color]::FromArgb(250, 252, 254); Input = [System.Drawing.Color]::FromArgb(255, 255, 255)
        SideBack = [System.Drawing.Color]::FromArgb(255, 255, 255); SideSel = [System.Drawing.Color]::FromArgb(221, 246, 239); SideHover = [System.Drawing.Color]::FromArgb(240, 244, 249); SideFore = [System.Drawing.Color]::FromArgb(71, 85, 105)
        BtnBack = [System.Drawing.Color]::FromArgb(255, 255, 255); BtnHover = [System.Drawing.Color]::FromArgb(238, 243, 249); BtnDown = [System.Drawing.Color]::FromArgb(226, 234, 244); DangerFore = [System.Drawing.Color]::FromArgb(220, 38, 38)
        DangerBorder = [System.Drawing.Color]::FromArgb(244, 180, 180); DangerHover = [System.Drawing.Color]::FromArgb(254, 242, 242); DangerDown = [System.Drawing.Color]::FromArgb(254, 226, 226); Sel = [System.Drawing.Color]::FromArgb(221, 246, 239)
        HeaderBack = [System.Drawing.Color]::FromArgb(246, 249, 252); BoxBorder = [System.Drawing.Color]::FromArgb(148, 163, 184); HeroA = [System.Drawing.Color]::FromArgb(217, 243, 236); HeroB = [System.Drawing.Color]::FromArgb(255, 255, 255)
    }
    dark = @{
        Accent = [System.Drawing.Color]::FromArgb(41, 211, 176); AccentHover = [System.Drawing.Color]::FromArgb(72, 224, 192); AccentDown = [System.Drawing.Color]::FromArgb(28, 170, 141); AccentFore = [System.Drawing.Color]::FromArgb(6, 36, 31)
        Back = [System.Drawing.Color]::FromArgb(12, 16, 22); Card = [System.Drawing.Color]::FromArgb(17, 23, 32); Line = [System.Drawing.Color]::FromArgb(32, 43, 56); Text = [System.Drawing.Color]::FromArgb(234, 240, 247)
        Muted = [System.Drawing.Color]::FromArgb(143, 158, 175); Ok = [System.Drawing.Color]::FromArgb(52, 211, 153); Warn = [System.Drawing.Color]::FromArgb(245, 181, 68); Bad = [System.Drawing.Color]::FromArgb(241, 110, 120)
        SwitchOff = [System.Drawing.Color]::FromArgb(58, 70, 88); Track = [System.Drawing.Color]::FromArgb(38, 51, 66); LogBack = [System.Drawing.Color]::FromArgb(8, 11, 15); Input = [System.Drawing.Color]::FromArgb(13, 18, 25)
        SideBack = [System.Drawing.Color]::FromArgb(10, 13, 18); SideSel = [System.Drawing.Color]::FromArgb(18, 49, 43); SideHover = [System.Drawing.Color]::FromArgb(23, 33, 43); SideFore = [System.Drawing.Color]::FromArgb(143, 158, 175)
        BtnBack = [System.Drawing.Color]::FromArgb(21, 30, 41); BtnHover = [System.Drawing.Color]::FromArgb(32, 43, 56); BtnDown = [System.Drawing.Color]::FromArgb(38, 51, 66); DangerFore = [System.Drawing.Color]::FromArgb(241, 110, 120)
        DangerBorder = [System.Drawing.Color]::FromArgb(106, 68, 69); DangerHover = [System.Drawing.Color]::FromArgb(58, 32, 39); DangerDown = [System.Drawing.Color]::FromArgb(75, 37, 45); Sel = [System.Drawing.Color]::FromArgb(18, 49, 43)
        HeaderBack = [System.Drawing.Color]::FromArgb(13, 18, 25); BoxBorder = [System.Drawing.Color]::FromArgb(74, 88, 108); HeroA = [System.Drawing.Color]::FromArgb(18, 49, 43); HeroB = [System.Drawing.Color]::FromArgb(17, 23, 32)
    }
}
# тема при запуске: сохранённая в настройках, иначе тёмная
$script:ThemeName = Get-Setting 'theme' 'dark'
if (-not $script:Themes.ContainsKey($script:ThemeName)) { $script:ThemeName = 'dark' }
$script:Pal = @{}
foreach ($k in $script:Themes[$script:ThemeName].Keys) { $script:Pal[$k] = $script:Themes[$script:ThemeName][$k] }

# ==========================================================================
#  ЭФФЕКТЫ: плавные анимации, переходы и звуки
# ==========================================================================
$script:FxAnim = $true
$script:FxSound = $true
$script:UiReady = $false
$script:AnimBtns = New-Object System.Collections.ArrayList
$script:Cards = New-Object System.Collections.ArrayList
$script:Meters = New-Object System.Collections.ArrayList
$script:HeroAcc = 0.0
$script:Switches = New-Object System.Collections.ArrayList
$script:Fade = $null
$script:MenuHov = $null
$script:MenuSel = $null
$script:MenuHoverIdx = -1

function Blend-Color($a, $b, [double]$t) {
    if ($t -le 0.0) { return $a }
    if ($t -ge 1.0) { return $b }
    return [System.Drawing.Color]::FromArgb(
        [int]($a.R + ($b.R - $a.R) * $t),
        [int]($a.G + ($b.G - $a.G) * $t),
        [int]($a.B + ($b.B - $a.B) * $t))
}

# приближение значения к цели с замедлением в конце (ease-out)
# плавное приближение значения к цели: скорость зависит от времени (dt, мс), а не от частоты кадров
function Ease([double]$cur, [double]$target, [double]$dt, [double]$tau) {
    $d = $target - $cur
    if ([Math]::Abs($d) -lt 0.012) { return $target }
    return ($cur + $d * (1.0 - [Math]::Exp(-$dt / $tau)))
}

function New-RoundPath([double]$x, [double]$y, [double]$w, [double]$h, [double]$r) {
    $p = New-Object System.Drawing.Drawing2D.GraphicsPath
    $d = [single]($r * 2)
    $p.AddArc([single]$x, [single]$y, $d, $d, 180, 90)
    $p.AddArc([single]($x + $w - $d), [single]$y, $d, $d, 270, 90)
    $p.AddArc([single]($x + $w - $d), [single]($y + $h - $d), $d, $d, 0, 90)
    $p.AddArc([single]$x, [single]($y + $h - $d), $d, $d, 90, 90)
    $p.CloseFigure()
    return $p
}

$script:FxClock = [System.Diagnostics.Stopwatch]::StartNew()
$script:FxLast = 0.0
$script:LastCursor = [System.Drawing.Point]::Empty
$script:CardsBusy = $true
# ---------- звуки (собственные, синтезируются при первом запуске) ----------
$script:SoundDir = Join-Path $script:LogDir 'sounds-v2'
$script:SoundsReady = $false
$script:SoundGen = $null
$script:SoundPlayers = @{}
$script:LastSound = @{}
$script:SoundCs = @'
using System;
using System.IO;

public static class SoundGen {
    const int SR = 44100;
    static Random rng = new Random(20260);

    static double[][] Buf(double sec) {
        int n = (int)(sec * SR);
        return new double[][] { new double[n], new double[n] };
    }

    // нота: набор обертонов (ratios/amps) задаёт тембр, pan от -1 (лево) до +1 (право), vib - глубина вибрато (Гц)
    static void Note(double[][] b, double start, double f0, double f1, double dur, double amp,
                     double atk, double tau, double[] ratios, double[] amps, double pan, double vib) {
        int s0 = (int)(start * SR);
        int n = (int)(dur * SR);
        double gl = Math.Cos((pan + 1.0) * Math.PI / 4.0);
        double gr = Math.Sin((pan + 1.0) * Math.PI / 4.0);
        double[] ph = new double[ratios.Length];
        for (int i = 0; i < n; i++) {
            int idx = s0 + i;
            if (idx >= b[0].Length) break;
            double t = (double)i / SR;
            double u = t / dur;
            double f = f0 + (f1 - f0) * u;
            if (vib > 0.0) f *= 1.0 + 0.004 * Math.Sin(2.0 * Math.PI * vib * t);
            double env = (1.0 - Math.Exp(-t / atk)) * Math.Exp(-t / tau);
            double v = 0.0;
            for (int k = 0; k < ratios.Length; k++) {
                ph[k] += 2.0 * Math.PI * f * ratios[k] / SR;
                v += amps[k] * Math.Sin(ph[k]);
            }
            v *= amp * env;
            b[0][idx] += v * gl;
            b[1][idx] += v * gr;
        }
    }

    // шумовой «вздох»: фильтрованный шум, частота среза плавно меняется
    static void Sweep(double[][] b, double start, double dur, double amp, double fromHz, double toHz, double pan) {
        int s0 = (int)(start * SR);
        int n = (int)(dur * SR);
        double gl = Math.Cos((pan + 1.0) * Math.PI / 4.0);
        double gr = Math.Sin((pan + 1.0) * Math.PI / 4.0);
        double y = 0.0;
        for (int i = 0; i < n; i++) {
            int idx = s0 + i;
            if (idx >= b[0].Length) break;
            double t = (double)i / n;
            double fc = fromHz + (toHz - fromHz) * t;
            double a = 1.0 - Math.Exp(-2.0 * Math.PI * fc / SR);
            double x = rng.NextDouble() * 2.0 - 1.0;
            y += a * (x - y);
            double v = y * amp * Math.Sin(Math.PI * t);
            b[0][idx] += v * gl;
            b[1][idx] += v * gr;
        }
    }

    class Comb {
        double[] buf; int idx; double fb; double damp; double last;
        public Comb(int len, double feedback, double damping) { buf = new double[len]; fb = feedback; damp = damping; }
        public double Process(double x) {
            double o = buf[idx];
            last = o * (1.0 - damp) + last * damp;
            buf[idx] = x + last * fb;
            idx++;
            if (idx >= buf.Length) idx = 0;
            return o;
        }
    }

    class Allpass {
        double[] buf; int idx;
        public Allpass(int len) { buf = new double[len]; }
        public double Process(double x) {
            double b0 = buf[idx];
            double o = -x + b0;
            buf[idx] = x + b0 * 0.5;
            idx++;
            if (idx >= buf.Length) idx = 0;
            return o;
        }
    }

    // объёмная реверберация (стерео, по схеме Schroeder/Freeverb)
    static void Reverb(double[][] b, double wet, double room, double damp) {
        int n = b[0].Length;
        int[] cl = new int[] { 1116, 1188, 1277, 1356, 1422, 1491 };
        int[] al = new int[] { 556, 441, 341 };
        double fb = 0.70 + room * 0.28;
        Comb[][] c = new Comb[2][];
        Allpass[][] a = new Allpass[2][];
        for (int ch = 0; ch < 2; ch++) {
            c[ch] = new Comb[cl.Length];
            a[ch] = new Allpass[al.Length];
            for (int i = 0; i < cl.Length; i++) c[ch][i] = new Comb(cl[i] + ch * 23, fb, damp);
            for (int i = 0; i < al.Length; i++) a[ch][i] = new Allpass(al[i] + ch * 11);
        }
        for (int i = 0; i < n; i++) {
            double inp = (b[0][i] + b[1][i]) * 0.5 * 0.3;
            for (int ch = 0; ch < 2; ch++) {
                double sum = 0.0;
                for (int k = 0; k < cl.Length; k++) sum += c[ch][k].Process(inp);
                for (int k = 0; k < al.Length; k++) sum = a[ch][k].Process(sum);
                b[ch][i] += sum * wet;
            }
        }
    }

    static void Save(string path, double[][] b, double peak) {
        int n = b[0].Length;
        double mx = 0.0;
        for (int ch = 0; ch < 2; ch++)
            for (int i = 0; i < n; i++) { double a = Math.Abs(b[ch][i]); if (a > mx) mx = a; }
        double g = mx > 0.0 ? peak / mx : 1.0;
        int fade = (int)(0.04 * SR);
        using (MemoryStream ms = new MemoryStream())
        using (BinaryWriter bw = new BinaryWriter(ms)) {
            int dataLen = n * 4;
            bw.Write(new byte[] { 0x52, 0x49, 0x46, 0x46 });
            bw.Write(36 + dataLen);
            bw.Write(new byte[] { 0x57, 0x41, 0x56, 0x45 });
            bw.Write(new byte[] { 0x66, 0x6d, 0x74, 0x20 });
            bw.Write(16);
            bw.Write((short)1);
            bw.Write((short)2);
            bw.Write(SR);
            bw.Write(SR * 4);
            bw.Write((short)4);
            bw.Write((short)16);
            bw.Write(new byte[] { 0x64, 0x61, 0x74, 0x61 });
            bw.Write(dataLen);
            for (int i = 0; i < n; i++) {
                int fromEnd = n - 1 - i;
                for (int ch = 0; ch < 2; ch++) {
                    double v = b[ch][i] * g;
                    if (fromEnd < fade) v *= (double)fromEnd / fade;
                    if (i < 48) v *= (double)i / 48.0;
                    if (v > 1.0) v = 1.0;
                    if (v < -1.0) v = -1.0;
                    bw.Write((short)(v * 32000.0));
                }
            }
            bw.Flush();
            File.WriteAllBytes(path, ms.ToArray());
        }
    }

    public static void Build(string dir) {
        Directory.CreateDirectory(dir);
        double[] bellR = new double[] { 1.0, 2.76, 5.40, 8.93 };
        double[] bellA = new double[] { 1.0, 0.42, 0.20, 0.07 };
        double[] glassR = new double[] { 1.0, 2.0, 3.0 };
        double[] glassA = new double[] { 1.0, 0.25, 0.08 };
        double[] sineR = new double[] { 1.0 };
        double[] sineA = new double[] { 1.0 };
        double[] padR = new double[] { 1.0, 2.0, 3.0 };
        double[] padA = new double[] { 1.0, 0.18, 0.06 };
        double[] triR = new double[] { 1.0, 3.0, 5.0 };
        double[] triA = new double[] { 1.0, 0.11, 0.04 };
        double[][] b;

        // наведение: лёгкий воздушный «тик»
        b = Buf(0.42);
        Sweep(b, 0.0, 0.05, 0.30, 9000, 3000, 0.0);
        Note(b, 0.0, 2093, 2093, 0.18, 0.5, 0.001, 0.035, bellR, bellA, -0.25, 0.0);
        Reverb(b, 0.30, 0.55, 0.35);
        Save(Path.Combine(dir, "hover.wav"), b, 0.18);

        // нажатие: мягкий низкий «толчок» и стеклянный отзвук
        b = Buf(0.7);
        Note(b, 0.0, 95, 52, 0.22, 0.9, 0.002, 0.07, sineR, sineA, 0.0, 0.0);
        Note(b, 0.0, 880, 880, 0.35, 0.35, 0.001, 0.07, bellR, bellA, 0.15, 0.0);
        Reverb(b, 0.35, 0.6, 0.3);
        Save(Path.Combine(dir, "click.wav"), b, 0.34);

        // выбор: толчок и восходящие «стеклянные» ноты
        b = Buf(1.3);
        Note(b, 0.0, 110, 60, 0.25, 0.8, 0.002, 0.08, sineR, sineA, 0.0, 0.0);
        Note(b, 0.0, 784, 784, 0.9, 0.5, 0.003, 0.16, bellR, bellA, -0.2, 0.0);
        Note(b, 0.07, 1175, 1175, 0.9, 0.45, 0.003, 0.18, bellR, bellA, 0.2, 0.0);
        Note(b, 0.14, 1568, 1568, 0.7, 0.25, 0.003, 0.14, bellR, bellA, 0.0, 0.0);
        Reverb(b, 0.60, 0.75, 0.30);
        Save(Path.Combine(dir, "select.wav"), b, 0.40);

        // назад: нисходящие ноты
        b = Buf(1.2);
        Note(b, 0.0, 988, 988, 0.8, 0.45, 0.003, 0.14, bellR, bellA, 0.2, 0.0);
        Note(b, 0.08, 740, 740, 0.9, 0.45, 0.003, 0.15, bellR, bellA, -0.2, 0.0);
        Note(b, 0.16, 554, 554, 0.9, 0.35, 0.003, 0.15, bellR, bellA, 0.0, 0.0);
        Note(b, 0.0, 90, 55, 0.2, 0.4, 0.002, 0.06, sineR, sineA, 0.0, 0.0);
        Reverb(b, 0.55, 0.7, 0.3);
        Save(Path.Combine(dir, "back.wav"), b, 0.36);

        // переключатель: скольжение вверх и искры
        b = Buf(0.9);
        Note(b, 0.0, 520, 1040, 0.18, 0.6, 0.004, 0.09, glassR, glassA, 0.0, 0.0);
        Note(b, 0.10, 2637, 2637, 0.45, 0.28, 0.001, 0.10, bellR, bellA, 0.3, 0.0);
        Sweep(b, 0.0, 0.2, 0.12, 2000, 8000, 0.0);
        Reverb(b, 0.50, 0.65, 0.3);
        Save(Path.Combine(dir, "toggle.wav"), b, 0.34);

        // готово: мерцающее арпеджио на мягкой подложке
        b = Buf(2.6);
        double[] arp = new double[] { 523.25, 659.25, 783.99, 1046.5, 1318.5 };
        for (int i = 0; i < arp.Length; i++)
            Note(b, i * 0.09, arp[i], arp[i], 1.6, 0.5 - 0.04 * i, 0.003, 0.30 + 0.05 * i, bellR, bellA, -0.4 + 0.2 * i, 0.0);
        Note(b, 0.0, 261.63, 261.63, 1.8, 0.28, 0.15, 0.7, padR, padA, -0.3, 0.3);
        Note(b, 0.0, 392.0, 392.0, 1.8, 0.22, 0.15, 0.7, padR, padA, 0.3, 0.3);
        Reverb(b, 0.75, 0.85, 0.25);
        Save(Path.Combine(dir, "done.wav"), b, 0.46);

        // ошибка: два приглушённых низких тона
        b = Buf(1.1);
        Note(b, 0.0, 233, 233, 0.45, 0.7, 0.003, 0.16, triR, triA, -0.15, 5.0);
        Note(b, 0.16, 175, 175, 0.6, 0.7, 0.003, 0.20, triR, triA, 0.15, 5.0);
        Reverb(b, 0.25, 0.5, 0.45);
        Save(Path.Combine(dir, "error.wav"), b, 0.40);

        // запуск: кинематографичный «вдох», тёплая подложка и блеск
        b = Buf(5.4);
        Sweep(b, 0.0, 1.3, 0.35, 300, 3500, -0.3);
        Sweep(b, 0.1, 1.3, 0.30, 400, 4200, 0.3);
        double[] fr = new double[] { 65.41, 130.81, 196.0, 261.63, 329.63, 392.0, 523.25 };
        double[] fa = new double[] { 0.55, 0.70, 0.60, 0.55, 0.40, 0.35, 0.28 };
        for (int i = 0; i < fr.Length; i++) {
            Note(b, 0.10 + 0.05 * i, fr[i], fr[i], 3.8, fa[i] * 0.35, 0.7, 1.5, padR, padA, -0.5, 0.3);
            Note(b, 0.10 + 0.05 * i, fr[i] * 1.003, fr[i] * 1.003, 3.8, fa[i] * 0.30, 0.8, 1.5, padR, padA, 0.5, 0.4);
        }
        Note(b, 0.90, 1568, 1568, 2.6, 0.28, 0.003, 0.80, bellR, bellA, -0.3, 0.0);
        Note(b, 1.05, 2093, 2093, 2.4, 0.22, 0.003, 0.70, bellR, bellA, 0.3, 0.0);
        Note(b, 1.20, 2637, 2637, 2.2, 0.18, 0.003, 0.60, bellR, bellA, -0.1, 0.0);
        Note(b, 1.50, 3136, 3136, 1.8, 0.12, 0.003, 0.50, bellR, bellA, 0.2, 0.0);
        Reverb(b, 0.90, 0.92, 0.20);
        Save(Path.Combine(dir, "start.wav"), b, 0.55);
    }
}
'@

function Test-SoundFiles {
    foreach ($n in 'hover', 'click', 'select', 'back', 'toggle', 'done', 'error', 'start') {
        if (-not (Test-Path -LiteralPath (Join-Path $script:SoundDir ($n + '.wav')))) { return $false }
    }
    return $true
}

# синтез звуков идёт в отдельном потоке и один раз: файлы кэшируются в ProgramData
function Start-SoundGen {
    if (Test-SoundFiles) { $script:SoundsReady = $true; return }
    try {
        $rs = [System.Management.Automation.Runspaces.RunspaceFactory]::CreateRunspace()
        $rs.Open()
        $ps = [System.Management.Automation.PowerShell]::Create()
        $ps.Runspace = $rs
        [void]$ps.AddScript('param($cs, $dir) Add-Type -TypeDefinition $cs -Language CSharp; [SoundGen]::Build($dir)')
        [void]$ps.AddArgument($script:SoundCs)
        [void]$ps.AddArgument($script:SoundDir)
        $script:SoundGen = @{ PS = $ps; RS = $rs; Handle = $ps.BeginInvoke() }
    } catch { Write-Log ('⟦SoundUnavailable⟧' + $_.Exception.Message) }
}

function Check-SoundGen {
    if (-not $script:SoundGen) { return }
    if (-not $script:SoundGen.Handle.IsCompleted) { return }
    $g = $script:SoundGen
    $script:SoundGen = $null
    try { [void]$g.PS.EndInvoke($g.Handle); if ($g.PS.HadErrors) { throw ($g.PS.Streams.Error -join ' ') } } catch { Write-Log $_.Exception.Message }
    try { $g.PS.Dispose(); $g.RS.Close(); $g.RS.Dispose() } catch {}
    if (Test-SoundFiles) {
        $script:SoundsReady = $true
        Play-Sound 'start'
    } else {
        Write-Log '⟦CouldNotGenerateTheSoundFiles⟧'
    }
}

function Play-Sound([string]$name) {
    if (-not $script:FxSound -or -not $script:SoundsReady) { return }
    try {
        $now = [Environment]::TickCount
        if ($name -eq 'hover' -and ([Math]::Abs($now - [int]$script:LastSound['hover']) -lt 70)) { return }
        $script:LastSound[$name] = $now
        $p = $script:SoundPlayers[$name]
        if (-not $p) {
            $path = Join-Path $script:SoundDir ($name + '.wav')
            if (-not (Test-Path -LiteralPath $path)) { return }
            $p = New-Object System.Media.SoundPlayer($path)
            $p.Load()
            $script:SoundPlayers[$name] = $p
        }
        $p.Play()
    } catch {}
}

# ---------- анимация кнопок ----------
function Update-BtnVisual($b) { $b.Invalidate() }
function Set-BtnTarget($b, [string]$key, [double]$value) {
    $t = $b.Tag
    if (-not $t) { return }
    $t['T' + $key] = $value
    if ($script:FxAnim) {
        if (-not $script:AnimBtns.Contains($b)) { [void]$script:AnimBtns.Add($b) }
    } else {
        $t[$key] = $value
        Update-BtnVisual $b
    }
}

# ---------- переключатель (с плавным движением бегунка) ----------
function Set-SwitchState($sw, [bool]$on, [bool]$instant = $false) {
    $t = $sw.Tag
    $t.On = $on
    if ($on) { $t.Target = 1.0 } else { $t.Target = 0.0 }
    if ($instant -or -not $script:FxAnim) { $t.Pos = $t.Target }
    $sw.Invalidate()
}

function New-Switch([bool]$on, [scriptblock]$handler) {
    $sw = New-Object System.Windows.Forms.Panel
    $sw.Size = New-Object System.Drawing.Size(48, 24)
    $sw.Cursor = [System.Windows.Forms.Cursors]::Hand
    $sw.BackColor = $script:Pal.Back
    try { $sw.GetType().GetProperty('DoubleBuffered', [System.Reflection.BindingFlags]'Instance,NonPublic').SetValue($sw, $true, $null) } catch {}
    if ($on) { $p0 = 1.0 } else { $p0 = 0.0 }
    $sw.Tag = @{ On = $on; Pos = $p0; Target = $p0; Handler = $handler }
    $sw.Add_Paint({
        param($sender, $e)
        $g = $e.Graphics
        $g.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::AntiAlias
        $w = $sender.Width - 1
        $h = $sender.Height - 1
        $pos = [double]$sender.Tag.Pos
        $tc = Blend-Color $script:Pal.SwitchOff $script:Pal.Accent $pos
        $br = New-Object System.Drawing.SolidBrush($tc)
        $g.FillEllipse($br, 0, 0, $h, $h)
        $g.FillEllipse($br, ($w - $h), 0, $h, $h)
        $g.FillRectangle($br, [int]($h / 2), 0, ($w - $h), $h)
        $br.Dispose()
        $pad = 3
        $d = $h - 2 * $pad
        $x = [int]($pad + $pos * ($w - $h))
        $g.FillEllipse([System.Drawing.Brushes]::White, $x, $pad, $d, $d)
    })
    $sw.Add_Click({
        param($sender, $e)
        $new = -not [bool]$sender.Tag.On
        Set-SwitchState $sender $new
        Play-Sound 'toggle'
        if ($sender.Tag.Handler) { & $sender.Tag.Handler $new }
    })
    [void]$script:Switches.Add($sw)
    return $sw
}

# ---------- плавные переходы (снимок экрана затухает поверх нового вида) ----------
function New-ScreenSnap($ctl) {
    try {
        if (-not $script:form.Visible -or $script:form.WindowState -eq 'Minimized' -or -not $ctl.IsHandleCreated) { return $null }
        $w = $ctl.ClientSize.Width
        $h = $ctl.ClientSize.Height
        if ($w -lt 2 -or $h -lt 2) { return $null }
        $bmp = New-Object System.Drawing.Bitmap($w, $h)
        $g = [System.Drawing.Graphics]::FromImage($bmp)
        $pt = $ctl.PointToScreen([System.Drawing.Point]::Empty)
        $g.CopyFromScreen($pt, [System.Drawing.Point]::Empty, (New-Object System.Drawing.Size($w, $h)))
        $g.Dispose()
        return $bmp
    } catch { return $null }
}

function Stop-Fade {
    if (-not $script:Fade) { return }
    $f = $script:Fade
    $script:Fade = $null
    try { $f.Form.Hide(); $f.Form.Close(); $f.Form.Dispose() } catch {}
    try { $f.Bmp.Dispose() } catch {}
}
# Окно-наложение: отдельное безрамочное окно со снимком старого вида, его прозрачность плавно уменьшается,
# и под ним проявляется новый интерфейс. Оно не берёт фокус и не перехватывает мышь.
function Start-Fade($regionCtl, $snap, [double]$durMs, [bool]$hold = $false, [int]$slide = 0) {
    Stop-Fade
    if (-not $snap) { return }
    try {
        $pt = $regionCtl.PointToScreen([System.Drawing.Point]::Empty)
        $ov = New-Object System.Windows.Forms.Form
        $ov.FormBorderStyle = 'None'
        $ov.ShowInTaskbar = $false
        $ov.StartPosition = 'Manual'
        $ov.BackgroundImage = $snap
        $ov.BackgroundImageLayout = 'None'
        $ov.ClientSize = $snap.Size
        $ov.Owner = $script:form
        try { $ov.GetType().GetProperty('DoubleBuffered', [System.Reflection.BindingFlags]'Instance,NonPublic').SetValue($ov, $true, $null) } catch {}
        $hnd = $ov.Handle
        $ex = [Native.Win]::GetWindowLong($hnd, -20)
        [void][Native.Win]::SetWindowLong($hnd, -20, ($ex -bor 0x08000000 -bor 0x80 -bor 0x20))   # NOACTIVATE | TOOLWINDOW | TRANSPARENT (клики проходят насквозь)
        $ov.Location = $pt
        $ov.Opacity = 0.999   # включает «слоистое» окно, чтобы клики проходили сквозь него
        [void][Native.Win]::ShowWindow($hnd, 4)   # SW_SHOWNOACTIVATE
        $script:Fade = @{ Form = $ov; Bmp = $snap; Alpha = 1.0; Dur = $durMs; Hold = $hold; Slide = $slide; X0 = [int]$pt.X; Y0 = [int]$pt.Y }
    } catch {
        try { $snap.Dispose() } catch {}
        $script:Fade = $null
    }
}
# ---------- один шаг всех анимаций (вызывается таймером ~60 раз в секунду) ----------
function Step-Anims {
    $now = $script:FxClock.Elapsed.TotalMilliseconds
    $dt = $now - $script:FxLast
    if ($dt -lt 1.0) { return }
    if ($dt -gt 50.0) { $dt = 50.0 }
    $script:FxLast = $now
    # кнопки
    for ($i = $script:AnimBtns.Count - 1; $i -ge 0; $i--) {
        $b = $script:AnimBtns[$i]
        $t = $b.Tag
        $t.H = Ease ([double]$t.H) ([double]$t.TH) $dt 55.0
        $t.P = Ease ([double]$t.P) ([double]$t.TP) $dt 30.0
        $b.Invalidate()
        if ([double]$t.H -eq [double]$t.TH -and [double]$t.P -eq [double]$t.TP) { $script:AnimBtns.RemoveAt($i) }
    }
    # карточки: подсветка рамки при наведении (курсор проверяется по координатам, дочерние элементы не мешают)
    $pos = [System.Windows.Forms.Cursor]::Position
    if ($pos.X -ne $script:LastCursor.X -or $pos.Y -ne $script:LastCursor.Y -or $script:CardsBusy) {
        $script:LastCursor = $pos
        $busy = $false
        foreach ($c in $script:Cards) {
            if (-not $c.Visible) { continue }
            if ($c.RectangleToScreen($c.ClientRectangle).Contains($pos)) { $tgt = 1.0 } else { $tgt = 0.0 }
            $cur = [double]$c.Tag.H
            if ($script:FxAnim) { $new = Ease $cur $tgt $dt 90.0 } else { $new = $tgt }
            if ($new -ne $cur) {
                $c.Tag.H = $new
                $c.Invalidate()
                foreach ($ch in $c.Controls) { if ($ch -is [System.Windows.Forms.Button]) { $ch.Invalidate() } }
            }
            if ($new -ne $tgt) { $busy = $true }
        }
        $script:CardsBusy = $busy
    }
    # индикаторы заполнения (плавный рост до значения)
    foreach ($m in $script:Meters) {
        $mt = $m.Tag
        if ([double]$mt.Pct -ne [double]$mt.Target) {
            $mt.Pct = Ease ([double]$mt.Pct) ([double]$mt.Target) $dt 260.0
            Update-Meter $m
        }
    }
    # полоса прогресса фоновой операции и мерцающий блик баннера на главной
    if ($script:prog -and $script:prog.Visible) { $script:prog.Invalidate() }
    if ($script:FxAnim -and $script:hero -and $script:hero.Visible) {
        $script:HeroAcc = $script:HeroAcc + $dt
        if ($script:HeroAcc -ge 33.0) { $script:HeroAcc = 0.0; $script:hero.Invalidate() }
    }
    # переключатели
    foreach ($sw in $script:Switches) {
        $t = $sw.Tag
        if ([double]$t.Pos -ne [double]$t.Target) {
            $t.Pos = Ease ([double]$t.Pos) ([double]$t.Target) $dt 60.0
            $sw.Invalidate()
        }
    }
    # боковое меню: наведение и выбор
    if ($script:MenuHov -and $script:menu) {
        $sel = $script:MenuSelected
        for ($i = 0; $i -lt $script:MenuHov.Length; $i++) {
            if ($i -eq $script:MenuHoverIdx -and $i -ne $sel) { $th = 1.0 } else { $th = 0.0 }
            if ($i -eq $sel) { $ts = 1.0 } else { $ts = 0.0 }
            if ($script:FxAnim) {
                $nh = Ease $script:MenuHov[$i] $th $dt 70.0
                $ns = Ease $script:MenuSel[$i] $ts $dt 90.0
            } else { $nh = $th; $ns = $ts }
            if ($nh -ne $script:MenuHov[$i] -or $ns -ne $script:MenuSel[$i]) {
                $script:MenuHov[$i] = $nh
                $script:MenuSel[$i] = $ns
                $script:menu.Invalidate((Get-MenuItemRect $i))
            }
        }
    }
    # растворение снимка при переходе между разделами / темами (по времени)
    if ($script:Fade -and -not $script:Fade.Hold) {
        $script:Fade.Alpha = [double]$script:Fade.Alpha - $dt / [double]$script:Fade.Dur
        if ($script:Fade.Alpha -le 0.0) { Stop-Fade }
        else {
            try {
                $al = [Math]::Max(0.0, [Math]::Min(1.0, [double]$script:Fade.Alpha))
                $script:Fade.Form.Opacity = $al
                if ([int]$script:Fade.Slide -ne 0) {
                    $dx = [int]([double]$script:Fade.Slide * (1.0 - $al) * (1.0 - $al))
                    $script:Fade.Form.Location = New-Object System.Drawing.Point(([int]$script:Fade.X0 - $dx), [int]$script:Fade.Y0)
                }
            } catch {}
        }
    }
}
# цвет поверхности под кнопкой: нужен, чтобы углы скруглённой кнопки сливались с карточкой или баннером
function Get-SurfaceColor($ctl) {
    $p = $ctl.Parent
    while ($p) {
        if ($script:hero -and $p -eq $script:hero -and $p.Width -gt 0) {
            $tt = [Math]::Min(1.0, [Math]::Max(0.0, ($ctl.Left + $ctl.Width / 2.0) / [double]$p.Width))
            return (Blend-Color $script:Pal.HeroA $script:Pal.HeroB $tt)
        }
        if ($p.Tag -is [hashtable] -and $p.Tag.ContainsKey('H') -and $script:Cards.Contains($p)) {
            return (Blend-Color $script:Pal.Card $script:Pal.BtnHover (0.45 * [double]$p.Tag.H))
        }
        if ($p.BackColor.A -eq 255) { return $p.BackColor }
        $p = $p.Parent
    }
    return $script:Pal.Back
}

function Set-BtnTheme($b) {
    $t = $b.Tag
    if (-not ($t -is [hashtable])) {
        $t = @{ Kind = [string]$b.Tag; H = 0.0; TH = 0.0; P = 0.0; TP = 0.0 }
        $b.Tag = $t
    }
    $P = $script:Pal
    switch ($t.Kind) {
        'primary' {
            $t.Colors = @{ Base = $P.Accent; Hover = $P.AccentHover; Down = $P.AccentDown; Border = $P.Accent; BorderHover = $P.AccentHover; Fore = $P.AccentFore }
        }
        'danger' {
            $t.Colors = @{ Base = $P.BtnBack; Hover = $P.DangerHover; Down = $P.DangerDown; Border = $P.DangerBorder; BorderHover = $P.DangerFore; Fore = $P.DangerFore }
        }
        default {
            $t.Colors = @{ Base = $P.BtnBack; Hover = $P.BtnHover; Down = $P.BtnDown; Border = $P.Line; BorderHover = $P.Accent; Fore = $P.Text }
        }
    }
    $b.ForeColor = $t.Colors.Fore
    $b.Invalidate()
}

function New-Btn([string]$text, [int]$w = 170, [string]$kind = 'default') {
    $b = New-Object System.Windows.Forms.Button
    $b.Text = $text
    $b.Tag = @{ Kind = $kind; H = 0.0; TH = 0.0; P = 0.0; TP = 0.0 }
    $b.Size = New-Object System.Drawing.Size($w, 34)
    $b.Margin = New-Object System.Windows.Forms.Padding(0, 4, 8, 4)
    $b.FlatStyle = 'Flat'
    $b.UseVisualStyleBackColor = $false
    $b.Cursor = [System.Windows.Forms.Cursors]::Hand
    $b.FlatAppearance.BorderSize = 0
    try { $b.GetType().GetProperty('DoubleBuffered', [System.Reflection.BindingFlags]'Instance,NonPublic').SetValue($b, $true, $null) } catch {}
    Set-BtnTheme $b
    $b.Add_Paint({
        param($sender, $e)
        $t = $sender.Tag
        if (-not $t -or -not $t.Colors) { return }
        $c = $t.Colors
        $g = $e.Graphics
        $g.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::AntiAlias
        $pb = Get-SurfaceColor $sender
        $g.Clear($pb)
        $bg = Blend-Color (Blend-Color $c.Base $c.Hover ([double]$t.H)) $c.Down ([double]$t.P)
        $bd = Blend-Color $c.Border $c.BorderHover ([double]$t.H)
        $fore = $c.Fore
        if (-not $sender.Enabled) {
            $bg = Blend-Color $bg $pb 0.6
            $bd = Blend-Color $bd $pb 0.6
            $fore = Blend-Color $fore $pb 0.55
        }
        $hh = [double]$t.H
        $pp = [double]$t.P
        if ($hh -gt 0.03 -and $sender.Enabled) {
            $gp = New-RoundPath 1.0 1.0 ($sender.Width - 3) ($sender.Height - 3) 10
            $gpen = New-Object System.Drawing.Pen([System.Drawing.Color]::FromArgb([int](80 * $hh * (1.0 - $pp)), $c.BorderHover), 2)
            $g.DrawPath($gpen, $gp)
            $gpen.Dispose()
            $gp.Dispose()
        }
        $ins = 2.0 + 1.2 * $pp
        $path = New-RoundPath $ins $ins ($sender.Width - 2 * $ins - 1) ($sender.Height - 2 * $ins - 1) 8
        $br = New-Object System.Drawing.SolidBrush($bg)
        $g.FillPath($br, $path)
        $br.Dispose()
        if ($t.Language -and $sender.Focused) { $pen=[Drawing.Pen]::new($script:Pal.Text,2) }
        else { $pen = New-Object System.Drawing.Pen($bd, 1) }
        $g.DrawPath($pen, $path)
        $pen.Dispose()
        $path.Dispose()
        $flags = if ($sender.Tag.Wrap) { 'HorizontalCenter, VerticalCenter, WordBreak, NoPrefix' } else { 'HorizontalCenter, VerticalCenter, EndEllipsis, NoPrefix, SingleLine' }
        [System.Windows.Forms.TextRenderer]::DrawText($g, $sender.Text, $sender.Font, $sender.ClientRectangle, $fore, $bg, [System.Windows.Forms.TextFormatFlags]$flags)
    })
    $b.Add_MouseEnter({ param($sender, $e) if ($sender.Enabled) { Set-BtnTarget $sender 'H' 1.0; Play-Sound 'hover' } })
    $b.Add_MouseLeave({ param($sender, $e) Set-BtnTarget $sender 'H' 0.0; Set-BtnTarget $sender 'P' 0.0 })
    $b.Add_MouseDown({ param($sender, $e) if ($sender.Enabled) { Set-BtnTarget $sender 'P' 1.0; Play-Sound 'click' } })
    $b.Add_MouseUp({ param($sender, $e) Set-BtnTarget $sender 'P' 0.0 })
    return $b
}

function New-TopBar {
    $p = New-Object System.Windows.Forms.FlowLayoutPanel
    $p.Dock = 'Top'
    $p.Height = 46
    $p.WrapContents = $true
    $p.AutoSize = $true
    $p.AutoSizeMode = 'GrowAndShrink'
    $p.Padding = New-Object System.Windows.Forms.Padding(0, 4, 0, 4)
    return $p
}
function Add-Col($lv, [string]$text, [int]$w) {
    [void]$lv.Columns.Add($text, [int]($w * $script:Scale))
}
$script:HeaderFont = New-Object System.Drawing.Font('Segoe UI Semibold', 9)

# последняя колонка занимает всё оставшееся место (иначе справа остаётся светлый «хвост» заголовка)
function Fit-LastColumn($lv) {
    try {
        $n = $lv.Columns.Count
        if ($n -lt 1) { return }
        $sum = 0
        for ($i = 0; $i -lt ($n - 1); $i++) { $sum += $lv.Columns[$i].Width }
        $w = $lv.ClientSize.Width - $sum
        $min = [int](160 * $script:Scale)
        if ($w -lt $min) { $w = $min }
        if ($lv.Columns[$n - 1].Width -ne $w) { $lv.Columns[$n - 1].Width = $w }
    } catch {}
}

# Windows renders group text in black even with DarkMode_Explorer on some builds.
# Paint only the group headers. Leave row drawing and selection to the normal controls.
Add-Type -ReferencedAssemblies System.Windows.Forms,System.Drawing -TypeDefinition @"
using System;
using System.Runtime.InteropServices;
using System.Drawing;
using System.Windows.Forms;
namespace TweakDock {
    public sealed class FileList : ListView {
        [StructLayout(LayoutKind.Sequential)]
        struct Rect { public int left,top,right,bottom; }
        [StructLayout(LayoutKind.Sequential)]
        struct Group {
            public int size, mask;
            public IntPtr header;
            public int count;
            public IntPtr footer;
            public int footerLen, id, maskState, state, align;
            public IntPtr subtitle;
            public uint subLen;
            public IntPtr task;
            public uint taskLen;
            public IntPtr descriptionTop;
            public uint topLen;
            public IntPtr descriptionBottom;
            public uint bottomLen, image, extended, first, items;
            public IntPtr subset;
            public int subsetLen;
        }
        [DllImport("user32.dll",CharSet=CharSet.Unicode)]
        static extern IntPtr SendMessage(IntPtr h,int msg,IntPtr id,ref Group group);
        public int HeadersPainted {get; private set;}
        [DllImport("user32.dll",CharSet=CharSet.Unicode)]
        static extern IntPtr SendMessage(IntPtr h,int msg,IntPtr id,ref Rect rect);
        protected override void WndProc(ref Message m) {
            base.WndProc(ref m);
            // WM_PAINT or WM_PRINTCLIENT. Only paint visible native group rectangles.
            if ((m.Msg!=15 && m.Msg!=0x318) || !IsHandleCreated) return;
            // Windows paints disabled empty list views with COLOR_BTNFACE. Keep
            // the list disabled, but use the current palette below its header.
            bool emptyBusy=!Enabled && Items.Count==0;
            if (!emptyBusy && (!ShowGroups || Groups.Count==0)) return;
            using(var gr=m.WParam==IntPtr.Zero ? CreateGraphics() : Graphics.FromHdc(m.WParam))
            using(var brush=new SolidBrush(BackColor)) {
                int top=Font.Height+4;
                gr.SetClip(new Rectangle(0,top,ClientSize.Width,Math.Max(0,ClientSize.Height-top)));
                if (emptyBusy) {
                    gr.FillRectangle(brush,ClientRectangle);
                    return;
                }
                // The native control may prepend a default group. Read the actual
                // caption by native index rather than pairing it with Groups[i].
                IntPtr buffer=Marshal.AllocHGlobal(1024);
                try {
                var group=new Group {size=Marshal.SizeOf(typeof(Group)),mask=17};
                for(int i=0;i<=Groups.Count;i++) {
                    group.header=buffer;
                    group.count=512;
                    Marshal.WriteInt16(buffer,0);
                    if(SendMessage(Handle,0x1099,(IntPtr)i,ref group)==IntPtr.Zero) continue;
                    var bounds=new Rect {top=1};
                    if(SendMessage(Handle,0x1062,(IntPtr)group.id,ref bounds)==IntPtr.Zero) continue;
                    if(bounds.top>=ClientSize.Height) break;
                    if(bounds.bottom<=top || bounds.bottom<=bounds.top) continue;
                    string caption=Marshal.PtrToStringUni(group.header);
                    if(String.IsNullOrEmpty(caption)) continue;
                    var rect=Rectangle.FromLTRB(0,bounds.top,ClientSize.Width,bounds.bottom);
                    gr.FillRectangle(brush,rect);
                    rect.Inflate(-10,0);
                    TextRenderer.DrawText(gr,caption,Font,rect,ForeColor,TextFormatFlags.VerticalCenter|TextFormatFlags.SingleLine|TextFormatFlags.NoPrefix|TextFormatFlags.EndEllipsis|TextFormatFlags.PreserveGraphicsClipping);
                    HeadersPainted++;
                }
                } finally { Marshal.FreeHGlobal(buffer); }
            }
        }
    }
}
"@
function New-List([bool]$checks) {
    $lv = New-Object TweakDock.FileList
    $lv.Dock = 'Fill'
    $lv.View = 'Details'
    $lv.FullRowSelect = $true
    $lv.GridLines = $false
    $lv.CheckBoxes = $checks
    $lv.HideSelection = $false
    $lv.BorderStyle = 'None'
    $lv.HeaderStyle = 'Nonclickable'
    $lv.BackColor = $script:Pal.Card
    $lv.ForeColor = $script:Pal.Text
    $il = New-Object System.Windows.Forms.ImageList
    $il.ImageSize = New-Object System.Drawing.Size(1, [int](38 * $script:Scale))
    $lv.SmallImageList = $il
    try {
        $lv.GetType().GetProperty('DoubleBuffered', [System.Reflection.BindingFlags]'Instance,NonPublic').SetValue($lv, $true, $null)
    } catch {}
    $lv.OwnerDraw = $true
    $lv.Add_DrawColumnHeader({
        param($sender, $e)
        $g = $e.Graphics
        $br = New-Object System.Drawing.SolidBrush($script:Pal.HeaderBack)
        $g.FillRectangle($br, $e.Bounds)
        $br.Dispose()
        $pen = New-Object System.Drawing.Pen($script:Pal.Line)
        $g.DrawLine($pen, $e.Bounds.Left, ($e.Bounds.Bottom - 1), $e.Bounds.Right, ($e.Bounds.Bottom - 1))
        $pen.Dispose()
        $rect = New-Object System.Drawing.Rectangle(($e.Bounds.X + 12), $e.Bounds.Y, ($e.Bounds.Width - 14), $e.Bounds.Height)
        [System.Windows.Forms.TextRenderer]::DrawText($g, [string]$e.Header.Text, $script:HeaderFont, $rect, $script:Pal.Muted, $script:Pal.HeaderBack, [System.Windows.Forms.TextFormatFlags]'VerticalCenter, Left, EndEllipsis, NoPrefix')
    })
    $lv.Add_DrawSubItem({
        param($sender, $e)
        $g = $e.Graphics
        $g.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::AntiAlias
        $b = $e.Bounds
        if ($e.ColumnIndex -eq 0) { $b = New-Object System.Drawing.Rectangle($b.X, $b.Y, $sender.Columns[0].Width, $b.Height) }
        if ($e.Item.Selected) { $bg = $script:Pal.Sel }
        elseif ([int]$sender.Tag.Hover -eq $e.ItemIndex) { $bg = Blend-Color $script:Pal.Card $script:Pal.BtnHover 0.55 }
        else { $bg = $script:Pal.Card }
        $br = New-Object System.Drawing.SolidBrush($bg)
        $g.FillRectangle($br, $b)
        $br.Dispose()
        $pen = New-Object System.Drawing.Pen($script:Pal.Line)
        $g.DrawLine($pen, $b.Left, ($b.Bottom - 1), $b.Right, ($b.Bottom - 1))
        $pen.Dispose()
        $x = $b.X + [int](12 * $script:Scale)
        if ($e.ColumnIndex -eq 0 -and $sender.CheckBoxes) {
            $sz = [int](18 * $script:Scale)
            $y = $b.Y + [int](($b.Height - $sz) / 2)
            $x = $b.X + [int](6 * $script:Scale)
            $path = New-RoundPath $x $y $sz $sz 5
            if ($e.Item.Checked) {
                $fb = New-Object System.Drawing.SolidBrush($script:Pal.Accent)
                $g.FillPath($fb, $path)
                $fb.Dispose()
                $cp = New-Object System.Drawing.Pen($script:Pal.AccentFore, ([single](2.0 * $script:Scale)))
                $cp.StartCap = [System.Drawing.Drawing2D.LineCap]::Round
                $cp.EndCap = [System.Drawing.Drawing2D.LineCap]::Round
                $cp.LineJoin = [System.Drawing.Drawing2D.LineJoin]::Round
                $p1 = New-Object System.Drawing.PointF([single]($x + 0.24 * $sz), [single]($y + 0.52 * $sz))
                $p2 = New-Object System.Drawing.PointF([single]($x + 0.44 * $sz), [single]($y + 0.72 * $sz))
                $p3 = New-Object System.Drawing.PointF([single]($x + 0.78 * $sz), [single]($y + 0.30 * $sz))
                $g.DrawLines($cp, [System.Drawing.PointF[]]@($p1, $p2, $p3))
                $cp.Dispose()
            } else {
                $bp = New-Object System.Drawing.Pen($script:Pal.BoxBorder, 1.5)
                $g.DrawPath($bp, $path)
                $bp.Dispose()
            }
            $path.Dispose()
            $x = $x + $sz + [int](10 * $script:Scale)
        }
        $fore = $e.SubItem.ForeColor
        $rect = New-Object System.Drawing.Rectangle($x, $b.Y, ($b.Right - $x - 6), $b.Height)
        [System.Windows.Forms.TextRenderer]::DrawText($g, [string]$e.SubItem.Text, $sender.Font, $rect, $fore, $bg, [System.Windows.Forms.TextFormatFlags]'VerticalCenter, Left, EndEllipsis, NoPrefix')
    })
    $lv.Tag = @{ Hover = -1 }
    $lv.Add_MouseMove({
        param($sender, $e)
        $it = $sender.GetItemAt($e.X, $e.Y)
        if ($it) { $ni = $it.Index } else { $ni = -1 }
        $old = [int]$sender.Tag.Hover
        if ($ni -ne $old) {
            $sender.Tag.Hover = $ni
            $cnt = $sender.Items.Count
            if ($old -ge 0 -and $old -lt $cnt) { $sender.RedrawItems($old, $old, $false) }
            if ($ni -ge 0 -and $ni -lt $cnt) { $sender.RedrawItems($ni, $ni, $false) }
        }
    })
    $lv.Add_MouseLeave({
        param($sender, $e)
        $old = [int]$sender.Tag.Hover
        $sender.Tag.Hover = -1
        if ($old -ge 0 -and $old -lt $sender.Items.Count) { $sender.RedrawItems($old, $old, $false) }
    })
    $lv.Add_Resize({ param($sender, $e) Fit-LastColumn $sender })
    $lv.Add_VisibleChanged({ param($sender, $e) if ($sender.Visible) { Fit-LastColumn $sender } })
    return $lv
}
function New-Page([string]$title, [string]$subtitle = '') {
    $p = New-Object System.Windows.Forms.Panel
    $p.Dock = 'Fill'
    $p.Visible = $false
    $p.BackColor = $script:Pal.Back
    $p.Padding = New-Object System.Windows.Forms.Padding(16, 10, 16, 12)
    $p.Tag = @{ Title = $title; Subtitle = $subtitle }
    return $p
}

# ==========================================================================
#  ФОНОВЫЕ ОПЕРАЦИИ: тяжёлая работа идёт в отдельном потоке, окно не «зависает»
# ==========================================================================
$script:Bg = $null
$script:BgQueue = New-Object System.Collections.Queue
$script:BgPrelude = $null
$script:BgFuncNames = @(
    'Get-UiText','Get-ValueSnapshot','Test-RegistrySnapshot','Assert-SnapshotBinding','Restore-ValueSnapshot','Invoke-PowerCfg','Get-TweakSnapshot','Restore-TweakSnapshot',
    'Assert-TweakTarget','Assert-TweakCompatible','Read-TweakJournal','Save-TweakJournal','Invoke-TweakBatch',
    'Write-Log', 'Open-TweakRegistryKey', 'Set-Reg', 'Get-Reg', 'Remove-Reg', 'Format-Size', 'Get-TweakBlock',
    'Get-SvcBackup', 'Restore-SvcStart', 'Get-ExistingTasks',
    'Get-PowerAC', 'Set-PowerAC', 'Test-Tweak', 'Invoke-Tweak', 'New-RestorePoint',
    'Get-RecycleVolumes','Test-LinkPath','Get-RecycleBytes','Get-Targets', 'Remove-TreeSafe', 'Get-DirSize', 'Get-ItemSize', 'Get-CleanSize', 'Clear-Target',
    'Get-InstalledAppNames', 'Remove-AppByName', 'Get-StartupEntries',
    'Find-DuplicateGroups','Test-Protected', 'Find-Files', 'Get-HashOf', 'Send-ToRecycle', 'Get-DiagRows',
    'Get-HwProfile', 'Test-DiskWrite', 'Invoke-LoadSample', 'Get-WinSatScores', 'Invoke-WinSat'
)

function Set-BusyUi([bool]$on, [string]$title = '') {
    # Keep headings and branding legible while Windows disables the interactive surfaces.
    foreach ($page in $script:Pages) { $page.Enabled = -not $on }
    $script:menu.Enabled = -not $on
    $script:prog.Visible = $on
    $script:btnCancel.Visible = $on
    $script:btnCancel.Enabled = $on
    $script:lblStatus.Text = $title
}

# исходный текст нужных функций берётся из самого скрипта и переносится в фоновый поток
# исходный текст нужных функций берётся из работающей сессии (не зависит от пути к файлу, работает и в собранном .exe)
function Get-FuncText([string]$name) {
    $cmd = Get-Command -Name $name -CommandType Function -ErrorAction SilentlyContinue | Select-Object -First 1
    if (-not $cmd) { return $null }
    $ast = $cmd.ScriptBlock.Ast
    if ($ast -and $ast.Parent -is [System.Management.Automation.Language.FunctionDefinitionAst]) { return $ast.Parent.Extent.Text }
    return ('function ' + $name + " {`n" + $cmd.ScriptBlock.ToString() + "`n}")
}

function Get-BgPrelude {
    if ($script:BgPrelude) { return $script:BgPrelude }
    $sb = New-Object System.Text.StringBuilder
    [void]$sb.AppendLine('$ErrorActionPreference = "Stop"')
    foreach ($n in $script:BgFuncNames) {
        $txt = Get-FuncText $n
        if ($txt) { [void]$sb.AppendLine($txt) }
        else { throw ('⟦WorkerFunctionNotFound⟧' + $n) }
    }
    $script:BgPrelude = $sb.ToString()
    return $script:BgPrelude
}
function ConvertTo-PlainTweak($t) {
    $c = $null; $o1 = $null; $o2 = $null
    if ($t.Check) { $c = $t.Check.ToString() }
    if ($t.On) { $o1 = $t.On.ToString() }
    if ($t.Off) { $o2 = $t.Off.ToString() }
    return [pscustomobject]@{
        Id = $t.Id; Name = $t.Name; Items = $t.Items; Svc = $t.Svc; SvcTarget = $t.SvcTarget
        Tasks = $t.Tasks; Check = $c; On = $o1; Off = $o2
    }
}

# один постоянный фоновый поток: функции загружаются в него один раз, поэтому операции стартуют мгновенно
$script:BgRs = $null
function Initialize-BgRunspace {
    if ($script:BgRs -and $script:BgRs.RunspaceStateInfo.State -eq 'Opened') { return }
    $rs = [System.Management.Automation.Runspaces.RunspaceFactory]::CreateRunspace()
    $rs.ApartmentState = [System.Threading.ApartmentState]::STA
    $rs.ThreadOptions = [System.Management.Automation.Runspaces.PSThreadOptions]::ReuseThread
    $rs.Open()
    $rs.SessionStateProxy.SetVariable('Resources', $script:Resources)
    $rs.SessionStateProxy.SetVariable('UiOptions', $script:UiOptions)
    $rs.SessionStateProxy.SetVariable('Sync', $script:Sync)
    $rs.SessionStateProxy.SetVariable('LogQ', $script:LogQ)
    $rs.SessionStateProxy.SetVariable('LogDir', $script:LogDir)
    $rs.SessionStateProxy.SetVariable('LogFile', $script:LogFile)
    $rs.SessionStateProxy.SetVariable('SvcBackup', $script:SvcBackup)
    $rs.SessionStateProxy.SetVariable('guidRx', $guidRx)
    $rs.SessionStateProxy.SetVariable('ProtectedRoots', $script:ProtectedRoots)
    $ps0 = [System.Management.Automation.PowerShell]::Create()
    $ps0.Runspace = $rs
    [void]$ps0.AddScript((Get-BgPrelude))
    try {
        [void]$ps0.Invoke()
        if ($ps0.HadErrors) { throw ($ps0.Streams.Error -join [Environment]::NewLine) }
    } catch { $rs.Dispose(); throw } finally { $ps0.Dispose() }
    $script:BgRs = $rs
}

function Start-Bg {
    param([string]$Title, [scriptblock]$Work, $Data = $null, [scriptblock]$OnDone = $null, [switch]$Silent)
    if ($script:Bg -or $script:DupRender) {
        $script:BgQueue.Enqueue(@($Title, $Work, $Data, $OnDone, [bool]$Silent))
        if (-not $Silent) { Set-BusyUi $true $Title }
        return
    }
    $script:Sync.Cancel = $false
    $script:Sync.Progress = ''
    $script:Sync.Result = $null
    $script:Sync.Error = $null
    try {
        Initialize-BgRunspace
        $ps = [System.Management.Automation.PowerShell]::Create()
        $ps.Runspace = $script:BgRs
        [void]$ps.AddScript('$__w = [scriptblock]::Create($args[0]); try { $ErrorActionPreference = "Stop"; & $__w $args[1] } catch { $Sync.Error = $_.Exception.Message }')
        [void]$ps.AddArgument($Work.ToString())
        [void]$ps.AddArgument($Data)
        $handle = $ps.BeginInvoke()
    } catch {
        if ($ps) { $ps.Dispose() }
        Write-Log ('⟦CouldNotStartBackgroundOperation⟧' + $_.Exception.Message)
        Show-Msg $_.Exception.Message 'Error'
        return
    }
    $script:Bg = @{ PS = $ps; Handle = $handle; OnDone = $OnDone; Silent = [bool]$Silent; Title = $Title }
    if ($Silent) { $script:lblStatus.Text = $Title } else { Set-BusyUi $true $Title }
}
function Complete-Bg {
    $bg = $script:Bg
    $script:Bg = $null
    try {
        [void]$bg.PS.EndInvoke($bg.Handle)
        if ($bg.PS.HadErrors -and -not $script:Sync.Error) { $script:Sync.Error = $bg.PS.Streams.Error -join [Environment]::NewLine }
    } catch { $script:Sync.Error = $_.Exception.Message }
    try { $bg.PS.Dispose() } catch {}
    Set-BusyUi $false ''
    if ($script:Sync.Error) {
        $script:ProfileRequest=$null
        if ($SmokeTest) { throw $script:Sync.Error }
        Write-Log ('⟦Error⟧' + $script:Sync.Error)
        $script:ScanThenClean = $false
        Show-Msg $script:Sync.Error 'Error'
        Play-Sound 'error'
        try { $script:txtLog.Visible = $true; $script:btnLog.Text = '⟦Log⟧' } catch {}
    }
    elseif (-not $bg.Silent -and -not $script:Sync.Cancel -and $bg.Title -ne '⟦SearchingForDuplicates⟧') { Play-Sound 'done' }
    if ($script:Sync.Cancel) { Write-Log '⟦Cancelled⟧' }
    if (($script:Sync.Error -or $script:Sync.Cancel) -and -not $script:CloseWhenIdle) {
        if ($bg.Title -in '⟦ApplyingSettings⟧','⟦RestoringSettings⟧') { $script:RefreshAfterFailure = $true }
    }
    if ($bg.OnDone -and -not $script:Sync.Error -and (-not $script:Sync.Cancel -or $bg.Title -in '⟦MovingFilesToTheRecycleBin⟧','⟦DeletingFiles⟧')) {
        try { & $bg.OnDone } catch {
            if ($SmokeTest) { throw }
            Write-Log ('⟦CouldNotProcessTheResult⟧' + $_.Exception.Message)
            Show-Msg $_.Exception.Message 'Error'
        }
    }
    if (-not $script:DupRender) { Complete-UiQueue }
}
function Complete-UiQueue {
    if ($script:RefreshAfterFailure) { $script:RefreshAfterFailure = $false; Refresh-Tweaks }
    Update-LocalizedControls $form
    if (-not $script:Bg -and $script:BgQueue.Count -gt 0) {
        $n = $script:BgQueue.Dequeue()
        Start-Bg -Title $n[0] -Work $n[1] -Data $n[2] -OnDone $n[3] -Silent:([bool]$n[4])
    }
}

function Stop-BgNow {
    $script:Sync.Cancel = $true
    $script:btnCancel.Enabled = $false
    $script:ProfileRequest=$null
    $script:BgQueue.Clear()
    $script:ScanThenClean = $false
}
$form = New-Object System.Windows.Forms.Form
$form.Text = '⟦Winoptimizer⟧'
$form.Size = New-Object System.Drawing.Size(1180, 820)
$form.StartPosition = 'CenterScreen'
$form.Font = New-Object System.Drawing.Font('Segoe UI', 9.5)
$form.AutoScaleDimensions = New-Object System.Drawing.SizeF(96, 96)
$form.AutoScaleMode = 'Dpi'
$form.BackColor = $script:Pal.Back

$txtLog = New-Object System.Windows.Forms.TextBox
$txtLog.Multiline = $true
$txtLog.ReadOnly = $true
$txtLog.ScrollBars = 'Vertical'
$txtLog.Dock = 'Bottom'
$txtLog.Height = 80
$txtLog.BorderStyle = 'None'
$txtLog.Font = New-Object System.Drawing.Font('Consolas', 9)
$txtLog.BackColor = $script:Pal.LogBack
$txtLog.ForeColor = $script:Pal.Text
$script:txtLog = $txtLog
$script:LogHistory = New-Object 'Collections.Generic.Queue[string]'
$script:MaintenanceHistory = New-Object 'Collections.Generic.Queue[string]'

# ---------- Вкладка: Очистка ----------
$tabClean = New-Page '⟦DiskCleanup⟧' '⟦ScanToEstimateRecoverableSpaceClose⟧'
$lvC = New-List $true
Add-Col $lvC '⟦Category⟧' 300
Add-Col $lvC '⟦Size⟧' 110
Add-Col $lvC '⟦Description⟧' 560
foreach ($t in $CleanTargets) {
    $it = New-Object System.Windows.Forms.ListViewItem($t.Name)
    [void]$it.SubItems.Add('—')
    [void]$it.SubItems.Add($t.Desc)
    $it.Tag = $t
    $it.Checked = [bool]$t.Checked
    [void]$lvC.Items.Add($it)
}
$barC = New-TopBar
$btnScan = New-Btn '⟦Scan⟧' 150 'primary'
$btnClean = New-Btn '⟦CleanSelected⟧' 190 'danger'
$lblTotal = New-Object System.Windows.Forms.Label
$lblTotal.AutoSize = $true
$lblTotal.Margin = New-Object System.Windows.Forms.Padding(8, 11, 0, 0)
$lblTotal.ForeColor = $script:Pal.Muted
$lblTotal.Text = '⟦SelectScanToEstimateRecoverableSpace⟧'
$barC.Controls.AddRange(@($btnScan, $btnClean, $lblTotal))
$tabClean.Controls.Add($lvC)
$tabClean.Controls.Add($barC)

$btnScan.Add_Click({ Invoke-Scan })
$btnClean.Add_Click({ Invoke-Clean })

# ---------- Вкладка: Оптимизация ----------
$tabOpt = New-Page '⟦SystemSettings⟧' '⟦CheckedSettingsAreActiveReviewYour⟧'
$lvT = New-List $true
$lvT.ShowGroups = $true
Add-Col $lvT '⟦Setting⟧' 400
Add-Col $lvT '⟦Risk⟧' 80
Add-Col $lvT '⟦Description253⟧' 560
$groups = @{}
foreach ($c in $CatOrder) {
    $g = New-Object System.Windows.Forms.ListViewGroup($c, $c)
    [void]$lvT.Groups.Add($g)
    $groups[$c] = $g
}
$script:origState = @{}

$barT = New-TopBar
$btnApply = New-Btn '⟦ApplyChanges⟧' 180 'primary'
$btnP1 = New-Btn '⟦SafeProfile⟧' 150
$btnP2 = New-Btn '⟦GamingProfile⟧' 140
$btnP3 = New-Btn '⟦MaximumProfile⟧' 150
$btnNone = New-Btn '⟦ClearAll⟧' 90
$btnUndo = New-Btn '⟦UndoLastBatch⟧' 130
$btnUndo.Add_Click({
    if (-not (Ask-Yes '⟦RestoreTheStateRecordedBeforeThe⟧')) { return }
    $catalog = @(foreach ($t in $script:Tweaks) { ConvertTo-PlainTweak $t })
    Start-Bg -Title '⟦RestoringSettings⟧' -Data @{ Catalog=$catalog } -Work {
        param($Req)
        Invoke-TweakBatch $null $Req.Catalog $true
    } -OnDone { Refresh-Tweaks; Show-Msg '⟦RollbackComplete⟧' }
})
$btnReload = New-Btn '⟦Refresh⟧' 90
$barT.WrapContents = $true
$barT.Height = 94
$barT.Controls.AddRange(@($btnApply, $btnP1, $btnP2, $btnP3, $btnNone, $btnReload, $btnUndo))
$tabOpt.Controls.Add($lvT)
$tabOpt.Controls.Add($barT)

function Select-Profile([int]$level) {
    # отмечает настройки профиля; уже применённые и ручные отметки не снимает
    foreach ($it in $lvT.Items) {
        $lv = [int]$it.Tag.Level
        if ($lv -gt 0 -and $lv -le $level) { $it.Checked = $true }
    }
}

function Restart-Explorer([switch]$ClearIconCache) {
    $sessionId = [Diagnostics.Process]::GetCurrentProcess().SessionId
    $explorerPath = Join-Path ([Environment]::GetFolderPath('Windows')) 'explorer.exe'
    function Get-SessionExplorer {
        Get-Process -Name explorer -ErrorAction SilentlyContinue | Where-Object { $_.SessionId -eq $sessionId -and $_.Path -eq $explorerPath }
    }
    Write-Log '⟦RestartingFileExplorer⟧'
    try {
        try {
            Get-SessionExplorer | Stop-Process -ErrorAction Stop
            if ($ClearIconCache) {
                $count = 0
                $dir = Join-Path ([Environment]::GetFolderPath('LocalApplicationData')) 'Microsoft\Windows\Explorer'
                if (Test-LinkPath $dir) { throw '⟦ProtectedOrMissing⟧' }
                foreach ($file in (Get-ChildItem -LiteralPath $dir -File -Force -ErrorAction Stop)) {
                    if ($file.Name -notmatch '^(iconcache|thumbcache)_[a-z0-9_]+\.db$' -or
                        ($file.Attributes -band ([IO.FileAttributes]::System -bor [IO.FileAttributes]::ReparsePoint))) { continue }
                    try { Remove-Item -LiteralPath $file.FullName -ErrorAction Stop; $count++ }
                    catch { Write-Log $_.Exception.Message }
                }
                Write-Log ('⟦CacheFilesDeleted⟧' + $count)
            }
        } finally {
            # Give Windows time to restart the shell in this user's session.
            for ($i = 0; $i -lt 25 -and -not (Get-SessionExplorer); $i++) { Start-Sleep -Milliseconds 200 }
            if (-not (Get-SessionExplorer)) {
                Start-Process -FilePath $explorerPath -ErrorAction Stop
                for ($i = 0; $i -lt 25 -and -not (Get-SessionExplorer); $i++) { Start-Sleep -Milliseconds 200 }
            }
        }
        if (-not (Get-SessionExplorer)) { throw '⟦VerifyFailed⟧explorer.exe' }
        Write-Log '⟦FileExplorerRestarted⟧'
    } catch { Write-Log $_.Exception.Message; Show-Msg $_.Exception.Message 'Error' }
}
$btnApply.Add_Click({ Apply-Tweaks })
$btnP1.Add_Click({ Select-Profile 1 })
$btnP2.Add_Click({ Select-Profile 2 })
$btnP3.Add_Click({
    Select-Profile 3
    Show-Msg '⟦MaximumProfileSelectedReviewTheSettings⟧'
})
$btnNone.Add_Click({ foreach ($it in $lvT.Items) { $it.Checked = $false } })
$btnReload.Add_Click({ Refresh-Tweaks })

# ---------- Вкладка: Удаление приложений ----------
$tabApps = New-Page '⟦RemoveApps⟧' '⟦SelectOptionalAppsToRemoveFrom⟧'
$lvA = New-List $true
Add-Col $lvA '⟦App⟧' 400
Add-Col $lvA '⟦Status⟧' 130
Add-Col $lvA '⟦PackageName⟧' 400
$barA = New-TopBar
$btnAScan = New-Btn '⟦Scan⟧' 150 'primary'
$btnARem = New-Btn '⟦RemoveSelected⟧' 190 'danger'
$barA.Controls.AddRange(@($btnAScan, $btnARem))
$tabApps.Controls.Add($lvA)
$tabApps.Controls.Add($barA)

$btnAScan.Add_Click({ Scan-Apps })
$btnARem.Add_Click({ Remove-Apps })

# ---------- Вкладка: Автозагрузка ----------
$tabStart = New-Page '⟦Startup⟧' '⟦ControlWhichAppsRunAtSign⟧'
$lvS = New-List $false
Add-Col $lvS '⟦Program⟧' 240
Add-Col $lvS '⟦State⟧' 110
Add-Col $lvS '⟦Source⟧' 200
Add-Col $lvS '⟦Command⟧' 460
$barS = New-TopBar
$btnSOff = New-Btn '⟦DisableSelected⟧' 180
$btnSOn = New-Btn '⟦EnableSelected⟧' 180
$btnSRef = New-Btn '⟦Refresh⟧' 120
$barS.Controls.AddRange(@($btnSOff, $btnSOn, $btnSRef))
$tabStart.Controls.Add($lvS)
$tabStart.Controls.Add($barS)

function Refresh-Startup {
    $lvS.Items.Clear()
    foreach ($e in (Get-StartupEntries)) {
        $it = New-Object System.Windows.Forms.ListViewItem($e.Name)
        [void]$it.SubItems.Add($(if ($e.Enabled) { '⟦Enabled⟧' } else { '⟦Disabled280⟧' }))
        [void]$it.SubItems.Add($e.Src)
        [void]$it.SubItems.Add($e.Cmd)
        $it.Tag = $e
        if (-not $e.Enabled) { $it.ForeColor = $script:Pal.Muted }
        [void]$lvS.Items.Add($it)
    }
    Update-LocalizedControls $lvS
}
function Toggle-Startup([bool]$enable) {
    if ($lvS.SelectedItems.Count -eq 0) { Show-Msg '⟦SelectOneOrMoreRows⟧'; return }
    foreach ($it in @($lvS.SelectedItems)) {
        try {
            Set-StartupState $it.Tag $enable
            Write-Log (($(if ($enable) { '⟦StartupEntryEnabled⟧' } else { '⟦StartupEntryDisabled⟧' })) + $it.Tag.Name)
        } catch { Write-Log ('⟦Error284⟧' + $_.Exception.Message) }
    }
    Refresh-Startup
}
$btnSOff.Add_Click({ Toggle-Startup $false })
$btnSOn.Add_Click({ Toggle-Startup $true })
$btnSRef.Add_Click({ Refresh-Startup })

# ---------- Вкладка: Обслуживание ----------
$tabMaint = New-Page '⟦Maintenance⟧' '⟦RunWindowsMaintenanceToolsResultsAppear⟧'
$script:MaintCapture = $false
$flow = New-Object System.Windows.Forms.FlowLayoutPanel
$flow.Dock = 'Fill'
$flow.Padding = New-Object System.Windows.Forms.Padding(4, 4, 12, 12)
$flow.FlowDirection = 'TopDown'
$flow.WrapContents = $false
$flow.AutoScroll = $true
$lblMaintOut = New-Object System.Windows.Forms.Label
$lblMaintOut.Dock = 'Bottom'
$lblMaintOut.Height = 22
$lblMaintOut.Text = '⟦LastOperationResult⟧'
$lblMaintOut.TextAlign = 'MiddleLeft'
$lblMaintOut.Font = New-Object System.Drawing.Font('Segoe UI Semibold', 10)
$lblMaintOut.ForeColor = $script:Pal.Text
$txtMaintOut = New-Object System.Windows.Forms.TextBox
$txtMaintOut.Dock = 'Bottom'
$txtMaintOut.Height = 88
$txtMaintOut.Multiline = $true
$txtMaintOut.ReadOnly = $true
$txtMaintOut.ScrollBars = 'Vertical'
$txtMaintOut.Font = New-Object System.Drawing.Font('Consolas', 9)
$txtMaintOut.BorderStyle = 'FixedSingle'
$tabMaint.Controls.Add($flow)
$tabMaint.Controls.Add($lblMaintOut)
$tabMaint.Controls.Add($txtMaintOut)

function Add-MaintHeader([string]$text) {
    $l = New-Object System.Windows.Forms.Label
    $l.AutoSize = $true
    $l.Text = $text
    $l.Font = New-Object System.Drawing.Font('Segoe UI Semibold', 11)
    $l.ForeColor = $script:Pal.Text
    $l.Margin = New-Object System.Windows.Forms.Padding(0, 12, 0, 4)
    $flow.Controls.Add($l)
}

# запуск действия: очищает поле результата, включает перехват журнала, ловит исключения
function Invoke-MaintAction($action, [string]$title) {
    $script:MaintCapture = $true
    $script:txtMaintOut.Clear()
    $script:MaintenanceHistory.Clear()
    Write-Log ('▶ ' + $title)
    try { & $action }
    catch {
        Write-Log ('⟦Error⟧' + $_.Exception.Message)
    }
}

function Add-MaintButton([string]$text, [string]$hint, [scriptblock]$action) {
    $p = New-Object System.Windows.Forms.FlowLayoutPanel
    $p.AutoSize = $true
    $p.FlowDirection = 'LeftToRight'
    $p.Margin = New-Object System.Windows.Forms.Padding(0)
    $b = New-Btn $text 400 'default'
    $b.Tag['Action'] = $action
    $l = New-Object System.Windows.Forms.Label
    $l.AutoSize = $true
    $l.ForeColor = $script:Pal.Muted
    $l.Margin = New-Object System.Windows.Forms.Padding(6, 12, 0, 0)
    $l.Text = $hint
    $b.Add_Click({ param($sender, $e) Invoke-MaintAction $sender.Tag.Action $sender.Text })
    $p.Controls.AddRange(@($b, $l))
    $flow.Controls.Add($p)
}

# запуск внешней программы в отдельном окне с проверкой результата запуска
function Start-Tool([string]$title, [string]$file, [string]$argLine = '') {
    try {
        if ($file -notin 'cmd.exe','powershell.exe','cleanmgr.exe','mdsched.exe','wsreset.exe') {
            throw ('⟦UnsupportedSetting⟧' + $file)
        }
        $system = [Environment]::SystemDirectory
        if ($file -eq 'powershell.exe') { $file = 'WindowsPowerShell\v1.0\powershell.exe' }
        if ($file -eq 'cmd.exe') { $argLine = '/d ' + $argLine }
        $file = Join-Path $system $file
        if ($argLine) { Start-Process -FilePath $file -WorkingDirectory $system -ArgumentList $argLine -ErrorAction Stop }
        else { Start-Process -FilePath $file -WorkingDirectory $system -ErrorAction Stop }
        Write-Log ($title + '⟦OpenedInASeparateWindow⟧')
    } catch {
        Write-Log ('⟦CouldNotStart⟧' + $file + ': ' + $_.Exception.Message)
    }
}

$sysDrive = [IO.Path]::GetPathRoot([Environment]::SystemDirectory).TrimEnd('\')
if ($sysDrive -notmatch '\A[A-Za-z]:\z') { throw '⟦UnsupportedFolder⟧' }
$script:LastDnsLabel = ''
function Set-DnsServers($servers, [string]$label) {
    if (-not (Ask-Yes '⟦DnsConfirm⟧')) { return }
    $script:LastDnsLabel = $label
    Start-Bg -Title '⟦ChangingDnsServers⟧' -Data @{ Servers = $servers; Label = $label } -Work {
        param($Req)
        $res = @{ Ok = 0; Fail = 0; None = $false }
        try {
            $all = @(Get-NetAdapter -ErrorAction Stop | Where-Object { $_.Status -eq 'Up' })
            $ad = @($all | Where-Object { $_.HardwareInterface })
            if ($ad.Count -eq 0) { $ad = $all }
            if ($ad.Count -eq 0) { $res.None = $true; Write-Log '⟦NoActiveNetworkAdaptersFound⟧' }
            foreach ($a in $ad) {
                try {
                    if ($Req.Servers) { Set-DnsClientServerAddress -InterfaceIndex $a.ifIndex -ServerAddresses $Req.Servers -ErrorAction Stop }
                    else { Set-DnsClientServerAddress -InterfaceIndex $a.ifIndex -ResetServerAddresses -ErrorAction Stop }
                    $now = ((Get-DnsClientServerAddress -InterfaceIndex $a.ifIndex -AddressFamily IPv4 -ErrorAction SilentlyContinue).ServerAddresses) -join ', '
                    if ($Req.Servers -and $now -ne ($Req.Servers -join ', ')) { throw ('⟦VerifyFailed⟧' + $a.Name) }
                    if (-not $now) { $now = '⟦AutomaticFromRouter⟧' }
                    Write-Log ('  ' + $a.Name + ': DNS = ' + $now)
                    $res.Ok++
                } catch {
                    Write-Log ('  ' + $a.Name + '⟦Error293⟧' + $_.Exception.Message)
                    $res.Fail++
                }
            }
            try { Clear-DnsClientCache -ErrorAction Stop } catch { & ipconfig.exe /flushdns | Out-Null }
        } catch {
            Write-Log ('⟦DnsError⟧' + $_.Exception.Message)
            $res.Fail++
        }
        $Sync.Result = $res
    } -OnDone {
        $r = $script:Sync.Result
        if ($r -and $r.Ok -gt 0 -and $r.Fail -eq 0) { Write-Log ('⟦DnsSetTo⟧' + $script:LastDnsLabel + '⟦Adapters⟧' + $r.Ok) }
        elseif ($r -and $r.Ok -gt 0) { Write-Log ('⟦DnsChangeIncomplete⟧' + $r.Ok + '⟦Of⟧' + ($r.Ok + $r.Fail)) }
        elseif ($r -and $r.None) { Write-Log '⟦DnsUnchangedNoActiveAdapters⟧' }
        else { Write-Log '⟦DnsUpdateFailedSeeTheLog⟧' }
    }
}

Add-MaintHeader '⟦ProtectionAndMaintenance⟧'
Add-MaintButton '⟦CreateARestorePoint⟧' '⟦CreateARestorePointBeforeMaking⟧' {
    Start-RestorePointBg ('⟦WinoptimizerManual⟧' + (Get-Date -Format 'yyyy-MM-dd HH:mm'))
}
Add-MaintButton '⟦RepairSystemFilesDismAndSfc⟧' '⟦OpensAProgressWindowAllow10⟧' {
    Start-Tool 'DISM + SFC' 'cmd.exe' '/k title DISM and SFC & DISM /Online /Cleanup-Image /RestoreHealth & sfc /scannow'
}
Add-MaintButton '⟦CleanTheComponentStoreWinsxs⟧' '⟦RemovesSupersededComponentVersionsAfterUpdates⟧' {
    if (-not (Ask-Yes '⟦ScopeWarning⟧')) { return }
    Start-Tool '⟦ComponentStoreCleanup⟧' 'cmd.exe' '/k title WinSxS cleanup & DISM /Online /Cleanup-Image /StartComponentCleanup'
}
Add-MaintButton '⟦WindowsDiskCleanup⟧' '⟦UseCleanUpSystemFilesIn⟧' {
    Start-Tool '⟦DiskCleanup312⟧' 'cleanmgr.exe' ('/d ' + $sysDrive.Substring(0, 1))
}
Add-MaintHeader '⟦DisksAndMemory⟧'
Add-MaintButton '⟦CheckTheSystemDriveChkdsk⟧' '⟦RunsAnOnlineFileSystemCheck⟧' {
    Start-Tool '⟦DiskCheck⟧' 'cmd.exe' ('/k title chkdsk & chkdsk ' + $sysDrive + ' /scan')
}
Add-MaintButton '⟦OptimizeDriveTrimOrDefragment⟧' '⟦WindowsSelectsTheAppropriateOperationFor⟧' {
    $letter = $sysDrive.Substring(0, 1)
    Start-Tool '⟦DriveOptimization⟧' 'powershell.exe' ('-NoProfile -NoExit -Command "Optimize-Volume -DriveLetter ' + $letter + ' -Verbose"')
}
Add-MaintButton '⟦ShowDriveHealthSmart⟧' '⟦ReportsPhysicalDriveHealthAndStatus⟧' {
    Start-Bg -Title '⟦ReadingDriveStatus⟧' -Work {
        param($Req)
        Write-Log '⟦DriveStatus⟧'
        try {
            $n = 0
            foreach ($d in @(Get-PhysicalDisk -ErrorAction Stop)) {
                $n++
                Write-Log ('  {0}: {1}, {2}⟦012Health3StatusPart4⟧{3}⟦012Health3StatusPart5⟧{4}' -f $d.FriendlyName, $d.MediaType, (Format-Size $d.Size), $d.HealthStatus, $d.OperationalStatus)
            }
            if ($n -eq 0) { Write-Log '⟦NoPhysicalDrivesFound⟧' }
        } catch { Write-Log ('⟦CouldNotRead⟧' + $_.Exception.Message) }
    }
}
Add-MaintButton '⟦TestMemoryMdsched⟧' '⟦WindowsMemoryDiagnosticRunsAfterA⟧' {
    Start-Tool '⟦WindowsMemoryDiagnostic⟧' 'mdsched.exe'
}
Add-MaintHeader '⟦FileExplorerAndDesktop⟧'
Add-MaintButton '⟦RestartFileExplorer⟧' '⟦UseIfTheTaskbarOrShell⟧' {
    if (-not (Ask-Yes '⟦RestartShellConfirm⟧')) { return }
    Restart-Explorer
}
Add-MaintButton '⟦ResetIconAndThumbnailCaches⟧' '⟦RebuildsDamagedIconsAndRestartsFile⟧' {
    if (-not (Ask-Yes '⟦RestartShellConfirm⟧')) { return }
    Restart-Explorer -ClearIconCache
}
Add-MaintButton '⟦ResetMicrosoftStoreCache⟧' '⟦UseIfTheStoreWillNot⟧' {
    Start-Tool '⟦ResetStoreCacheOpensMicrosoftStore⟧' 'wsreset.exe'
}
Add-MaintHeader '⟦Network⟧'
Add-MaintButton '⟦FlushDnsCache⟧' '⟦CanResolveNameLookupIssuesAfter⟧' {
    $ok = $false
    $out = ''
    try {
        $out = (& ipconfig.exe /flushdns 2>&1 | Out-String).Trim()
        $ok = ($LASTEXITCODE -eq 0)
    } catch { $out = $_.Exception.Message }
    if (-not $ok) {
        try { Clear-DnsClientCache -ErrorAction Stop; $ok = $true; $out = '⟦CompletedUsingClearDnsclientcache⟧' }
        catch { if (-not $out) { $out = $_.Exception.Message } }
    }
    foreach ($ln in ($out -split "`r?`n")) { if ($ln.Trim()) { Write-Log ('  ' + $ln.Trim()) } }
    if ($ok) {
        Write-Log '⟦DnsCacheFlushed⟧'
    } else {
        Write-Log '⟦CouldNotFlushTheDnsCache⟧'
    }
}
Add-MaintButton 'DNS: Cloudflare (1.1.1.1)' '⟦ApplyCloudflareDnsToActiveAdapters⟧' { Set-DnsServers @('1.1.1.1', '1.0.0.1') 'Cloudflare' }
Add-MaintButton 'DNS: Google (8.8.8.8)' '⟦ApplyGooglePublicDnsToActive⟧' { Set-DnsServers @('8.8.8.8', '8.8.4.4') 'Google' }
Add-MaintButton '⟦DnsAutomatic⟧' '⟦RestoreDnsSettingsSuppliedByThe⟧' { Set-DnsServers $null '⟦Automatic⟧' }
Add-MaintButton '⟦ResetWinsockAndTcpIp⟧' '⟦UseToTroubleshootNetworkingRequiresA⟧' {
    if (Ask-Yes '⟦ResetWinsockAndTcpIpSettings⟧') {
        Start-Bg -Title '⟦ResettingNetworkSettings⟧' -Work {
            param($Req)
            $ok = $true
            foreach ($cmd in @(@('winsock', 'reset'), @('int', 'ip', 'reset'))) {
                $o = ''
                try { $o = (& (Join-Path ([Environment]::SystemDirectory) 'netsh.exe') @cmd 2>&1 | Out-String).Trim() } catch { $ok = $false; $o = $_.Exception.Message }
                if ($LASTEXITCODE -ne 0) { $ok = $false }
                foreach ($ln in ($o -split "`r?`n")) { if ($ln.Trim()) { Write-Log ('  ' + $ln.Trim()) } }
            }
            try { Clear-DnsClientCache -ErrorAction Stop } catch { & ipconfig.exe /flushdns | Out-Null }
            if ($ok) { Write-Log '⟦NetworkSettingsResetRestartYourComputer⟧' }
            else { Write-Log '⟦SomeCommandsFailedSeeTheLog⟧' }
            $Sync.Result = $ok
        }
    }
}
Add-MaintHeader '⟦SystemInformation⟧'
Add-MaintButton '⟦SystemSummary⟧' '⟦MemoryFreeDiskSpaceAndUptime⟧' {
    Start-Bg -Title '⟦CollectingSystemInformation⟧' -Work {
        param($Req)
        try {
            $os = Get-CimInstance Win32_OperatingSystem
            Write-Log ('⟦System⟧' + $os.Caption + '⟦Build⟧' + $os.BuildNumber + ')')
            Write-Log ('⟦FreeMemory⟧' + (Format-Size ($os.FreePhysicalMemory * 1KB)) + '⟦Of⟧' + (Format-Size ($os.TotalVisibleMemorySize * 1KB)))
            foreach ($dk in @(Get-CimInstance Win32_LogicalDisk -Filter 'DriveType=3')) {
                Write-Log ('⟦Drive01FreeOf2Part1⟧{0}⟦Drive01FreeOf2Part2⟧{1}⟦Drive01FreeOf2Part3⟧{2}' -f $dk.DeviceID, (Format-Size $dk.FreeSpace), (Format-Size $dk.Size))
            }
            $up = (Get-Date) - $os.LastBootUpTime
            Write-Log ('⟦Uptime0D1H2Part1⟧{0}⟦Uptime0D1H2Part2⟧{1}⟦Uptime0D1H2Part3⟧{2}⟦Uptime0D1H2Part4⟧' -f $up.Days, $up.Hours, $up.Minutes)
        } catch { Write-Log ('⟦Error⟧' + $_.Exception.Message) }
    }
}
Add-MaintButton '⟦RecentWindowsBootTimes⟧' '⟦ReadsTheDiagnosticsPerformanceEventLog⟧' {
    Start-Bg -Title '⟦ReadingBootEvents⟧' -Work {
        param($Req)
        $n = 0
        try {
            $evs = @(Get-WinEvent -FilterHashtable @{ LogName = 'Microsoft-Windows-Diagnostics-Performance/Operational'; Id = 100 } -MaxEvents 5 -ErrorAction Stop)
            foreach ($ev in $evs) {
                $x = [xml]$ev.ToXml()
                $bt = ($x.Event.EventData.Data | Where-Object { $_.Name -eq 'BootTime' }).'#text'
                if ($bt) {
                    Write-Log ('⟦Boot01N1SPart1⟧{0}: {1:N1}⟦Boot01N1SPart3⟧' -f $ev.TimeCreated.ToString('yyyy-MM-dd HH:mm'), ([double]$bt / 1000))
                    $n++
                }
            }
        } catch {}
        if ($n -eq 0) { Write-Log '⟦NoBootTimesAvailableTheLog⟧' }
        $Sync.Result = $n
    }
}
Add-MaintButton '⟦PowerEfficiencyReport⟧' '⟦RunsA15SecondAnalysisAnd⟧' {
    $script:EnergyFile = Join-Path ([Environment]::GetFolderPath('Desktop')) ('energy-report-' + [guid]::NewGuid().ToString('N') + '.html')
    Start-Bg -Title '⟦AnalyzingPowerUse15Seconds⟧' -Data @{ File = $script:EnergyFile } -Work {
        param($Req)
        try {
            $o = (& (Join-Path ([Environment]::SystemDirectory) 'powercfg.exe') /energy /output $Req.File /duration 15 2>&1 | Out-String).Trim()
            foreach ($ln in ($o -split "`r?`n")) { if ($ln.Trim()) { Write-Log ('  ' + $ln.Trim()) } }
        } catch { Write-Log ('⟦Error⟧' + $_.Exception.Message) }
    } -OnDone {
        if (Test-Path -LiteralPath $script:EnergyFile) {
            Write-Log ('⟦ReportSavedToTheDesktop⟧' + $script:EnergyFile)
            Start-Process -FilePath $script:EnergyFile
        } else { Write-Log '⟦ReportCreationFailedSeeTheLog⟧' }
    }
}

# ---------- Вкладка: Советы ----------
$tabTips = New-Page '⟦TipsAndSafety⟧' '⟦ReviewPotentialBenefitsTradeOffsAnd⟧'
$tips = New-Object System.Windows.Forms.TextBox
$tips.Multiline = $true
$tips.ReadOnly = $true
$tips.ScrollBars = 'Vertical'
$tips.Dock = 'Fill'
$tips.BackColor = $script:Pal.Card
$tips.BorderStyle = 'FixedSingle'
$tips.Font = New-Object System.Drawing.Font('Segoe UI', 10)
$tips.Text = '⟦WorkingSafelyCreateARestorePoint⟧'
$tabTips.Controls.Add($tips)

# ==========================================================================
#  НОВОЕ: поиск файлов (крупные файлы, дубликаты)
# ==========================================================================
$script:ProtectedRoots = @(([Environment]::GetFolderPath('CommonApplicationData')), ([Environment]::GetFolderPath('Windows')), $env:ProgramW6432, $env:ProgramFiles, ${env:ProgramFiles(x86)}, (Join-Path ($sysDrive + '\') '$Recycle.Bin'), (Join-Path ($sysDrive + '\') 'System Volume Information')) | Where-Object { $_ }

function Test-Protected([string]$path) {
    return [WinOptimizer.FileSearch]::IsProtected($path,$script:ProtectedRoots)
}
function Find-Files([string]$root,[long]$minBytes,[int]$maximum = 0) {
    return ,([WinOptimizer.FileSearch]::Scan($root,$minBytes,$maximum,$script:ProtectedRoots,$script:Sync))
}
function Get-HashOf($entry,[long]$limit) {
    try { return [WinOptimizer.FileSearch]::Hash($entry,$limit,$script:ProtectedRoots,$script:Sync) }
    catch {
        if (-not $script:Sync.Cancel) { Write-Log ($entry.FullName + ': ' + $_.Exception.GetBaseException().Message) }
        return $null
    }
}
function Send-ToRecycle($row) {
    [WinOptimizer.FileSearch]::Recycle($row.Entry,$row.Retained,$row.Hash,$script:ProtectedRoots,$script:Sync)
}

function Find-DuplicateGroups([string]$root,[long]$minBytes) {
    $scanClock = [Diagnostics.Stopwatch]::StartNew()
    $files = Find-Files $root $minBytes
    $sizes = @{}
    foreach ($file in $files) {
        if ($Sync.Cancel) { return }
        if (-not $sizes.ContainsKey($file.Length)) { $sizes[$file.Length] = New-Object 'Collections.Generic.List[object]' }
        $sizes[$file.Length].Add($file)
    }
    $sizeGroups = @($sizes.Values | Where-Object Count -gt 1)
    $total = 0
    foreach ($sg in $sizeGroups) { $total += $sg.Count }
    $done = 0
    $dups = New-Object System.Collections.Generic.List[object]
    foreach ($sg in $sizeGroups) {
        if ($Sync.Cancel) { break }
        $partial = @{}
        foreach ($f in $sg) {
            if ($Sync.Cancel) { break }
            $done++
            $Sync.Progress = '⟦ComparingFiles⟧' + $done + '⟦Of⟧' + $total
            $h = Get-HashOf $f 65536
            if (-not $h) { continue }
            if (-not $partial.ContainsKey($h)) { $partial[$h] = New-Object System.Collections.Generic.List[object] }
            $partial[$h].Add($f)
        }
        foreach ($pk in @($partial.Keys)) {
            $cand = $partial[$pk]
            if ($cand.Count -lt 2) { continue }
            $full = @{}
            foreach ($f in $cand) {
                if ($Sync.Cancel) { break }
                if ($f.Length -le 65536) { $h = $pk } else { $Sync.Progress = '⟦Checking⟧' + $f.Name; $h = Get-HashOf $f 0 }
                if (-not $h) { continue }
                if (-not $full.ContainsKey($h)) { $full[$h] = New-Object System.Collections.Generic.List[object] }
                $full[$h].Add($f)
            }
            foreach ($fk in @($full.Keys)) {
                $sets = New-Object 'Collections.Generic.List[object]'
                foreach ($candidate in $full[$fk]) {
                    if ($Sync.Cancel) { break }
                    $match = $null
                    try {
                        foreach ($set in $sets) {
                            if ([WinOptimizer.FileSearch]::Equal($set[0],$candidate,$script:ProtectedRoots,$Sync)) { $match = $set; break }
                        }
                        if ($null -eq $match) { $match = New-Object 'Collections.Generic.List[object]'; $sets.Add($match) }
                        $match.Add($candidate)
                    } catch { Write-Log ($candidate.FullName + ': ' + $_.Exception.GetBaseException().Message) }
                }
                foreach ($set in $sets) {
                    if ($set.Count -gt 1) { $dups.Add(@{ Hash=$fk; Files=@($set | Sort-Object LastWriteTimeUtc,FullName) }) }
                }
            }
        }
    }
    $Sync.DupScanMs = $scanClock.ElapsedMilliseconds
    $scanClock.Restart()
    $sorted = @($dups | Sort-Object -Property { $_.Files[0].Length * ($_.Files.Count - 1) } -Descending | Select-Object -First 400)
    $Sync.DupSortMs = $scanClock.ElapsedMilliseconds
    return $sorted
}

function Pick-Folder($textBox) {
    $dlg = New-Object System.Windows.Forms.FolderBrowserDialog
    $dlg.SelectedPath = $textBox.Text
    try { if ($dlg.ShowDialog() -eq 'OK') { $textBox.Text = $dlg.SelectedPath } } finally { $dlg.Dispose() }
}

function New-Lbl([string]$text) {
    $l = New-Object System.Windows.Forms.Label
    $l.AutoSize = $true
    $l.Text = $text
    $l.ForeColor = $script:Pal.Muted
    $l.Margin = New-Object System.Windows.Forms.Padding(2, 11, 8, 0)
    return $l
}
# ---------- Страница: Крупные файлы ----------
$pgLarge = New-Page '⟦LargeFiles⟧' '⟦FindTheLargestFilesInA⟧'
$lvL = New-List $true
Add-Col $lvL '⟦Size⟧' 100
Add-Col $lvL '⟦Modified⟧' 130
Add-Col $lvL '⟦Path⟧' 600
$lvL.HeaderStyle = 'Clickable'
$lvL.Add_ColumnClick({
    param($sender,$eventArgs)
    $column = $eventArgs.Column
    if ($sender.Tag.SortColumn -eq $column) { $sender.Tag.Descending = -not $sender.Tag.Descending }
    else { $sender.Tag.SortColumn = $column; $sender.Tag.Descending = $column -ne 2 }
    $rows = @($sender.Items | Sort-Object -Descending:($sender.Tag.Descending) -Property {
        switch ($column) { 0 { $_.Tag.Length }; 1 { $_.Tag.Entry.LastWriteTimeUtc }; 2 { $_.Tag.Path } }
    })
    $sender.BeginUpdate()
    try { $sender.Items.Clear(); $sender.Items.AddRange([Windows.Forms.ListViewItem[]]$rows) } finally { $sender.EndUpdate() }
})
$barL2 = New-TopBar
$barL1 = New-TopBar
$txtLf = New-Object System.Windows.Forms.TextBox
$txtLf.Width = 250
$txtLf.Margin = New-Object System.Windows.Forms.Padding(4, 8, 4, 0)
$txtLf.Text = $env:USERPROFILE
$btnLfBrowse = New-Btn '⟦Browse⟧' 80
$nudLf = New-Object System.Windows.Forms.NumericUpDown
$nudLf.Minimum = 1; $nudLf.Maximum = 1000000; $nudLf.Value = 500; $nudLf.Width = 70
$nudLf.Margin = New-Object System.Windows.Forms.Padding(4, 8, 4, 0)
$btnLfFind = New-Btn '⟦Find⟧' 90 'primary'
$barL1.Controls.AddRange(@((New-Lbl '⟦Folder⟧'), $txtLf, $btnLfBrowse, (New-Lbl '⟦MinimumSizeMb⟧'), $nudLf, $btnLfFind))
$btnLfShow = New-Btn '⟦ShowInFolder⟧' 150
$btnLfDel = New-Btn '⟦RecycleCheckedFiles⟧' 190
$btnLfPermanent = New-Btn '⟦DeletePermanent⟧' 165 'danger'
$lblLfStat = New-Lbl ''
$barL2.Controls.AddRange(@($btnLfShow, $btnLfDel,$btnLfPermanent, $lblLfStat))
$pgLarge.Controls.Add($lvL)
$pgLarge.Controls.Add($barL2)
$pgLarge.Controls.Add($barL1)

$btnLfBrowse.Add_Click({ Pick-Folder $txtLf })
$btnLfFind.Add_Click({ Invoke-LargeSearch })
$btnLfPermanent.Add_Click({ Remove-LargeSelected -Permanent })
$btnLfDel.Add_Click({ Remove-LargeSelected })
$btnLfShow.Add_Click({
    if ($lvL.SelectedItems.Count -gt 0) {
        Start-Process -FilePath (Join-Path ([Environment]::GetFolderPath('Windows')) 'explorer.exe') -ArgumentList ('/select,"' + $lvL.SelectedItems[0].Tag.Path + '"')
    }
})

# ---------- Страница: Дубликаты ----------
$pgDup = New-Page '⟦DuplicateFiles⟧' '⟦GroupsFilesBySizeAndSha⟧'
$lvD = New-List $true
$lvD.ShowGroups = $true
$lvD.Add_ItemCheck({
    param($sender,$eventArgs)
    if ($script:FillingDuplicates -or $eventArgs.NewValue -ne 'Checked' -or $eventArgs.Index -lt 0) { return }
    $item = $sender.Items[$eventArgs.Index]
    if (-not $item.Group) { return }
    foreach ($other in $item.Group.Items) {
        if ($other -ne $item -and -not $other.Checked) { return }
    }
    $eventArgs.NewValue = 'Unchecked'
})
Add-Col $lvD '⟦Name⟧' 230
Add-Col $lvD '⟦Size⟧' 90
Add-Col $lvD '⟦Modified⟧' 130
Add-Col $lvD '⟦Folder395⟧' 420
$barD2 = New-TopBar
$barD1 = New-TopBar
$txtDup = New-Object System.Windows.Forms.TextBox
$txtDup.Width = 250
$txtDup.Margin = New-Object System.Windows.Forms.Padding(4, 8, 4, 0)
$txtDup.Text = $env:USERPROFILE
$btnDupBrowse = New-Btn '⟦Browse⟧' 80
$nudDup = New-Object System.Windows.Forms.NumericUpDown
$nudDup.Minimum = 1; $nudDup.Maximum = 100000; $nudDup.Value = 1; $nudDup.Width = 70
$nudDup.Margin = New-Object System.Windows.Forms.Padding(4, 8, 4, 0)
$btnDupFind = New-Btn '⟦Find⟧' 90 'primary'
$barD1.Controls.AddRange(@((New-Lbl '⟦Folder⟧'), $txtDup, $btnDupBrowse, (New-Lbl '⟦MinimumSizeMb⟧'), $nudDup, $btnDupFind))
$btnDupAuto = New-Btn '⟦KeepOldestCopies⟧' 170
$btnDupNone = New-Btn '⟦ClearSelection⟧' 120
$btnDupDel = New-Btn '⟦RecycleCheckedFiles⟧' 190
$btnDupPermanent = New-Btn '⟦DeletePermanent⟧' 165 'danger'
$btnDupShow = New-Btn '⟦ShowInFolder⟧' 140
$lblDupStat = New-Lbl ''
$barD2.Controls.AddRange(@($btnDupAuto, $btnDupNone, $btnDupDel,$btnDupPermanent, $btnDupShow))
$barD3 = New-TopBar
$barD3.Height = 38
$barD3.Controls.Add($lblDupStat)
$pgDup.Controls.Add($lvD)
$pgDup.Controls.Add($barD3)
$pgDup.Controls.Add($barD2)
$pgDup.Controls.Add($barD1)

$btnDupBrowse.Add_Click({ Pick-Folder $txtDup })
$btnDupFind.Add_Click({ Invoke-DupSearch })
$btnDupAuto.Add_Click({ foreach ($it in $lvD.Items) { $it.Checked = (-not $it.Tag.Keep) } })
$btnDupNone.Add_Click({ foreach ($it in $lvD.Items) { $it.Checked = $false } })
$btnDupPermanent.Add_Click({ Remove-DupSelected -Permanent })
$btnDupDel.Add_Click({ Remove-DupSelected })
$btnDupShow.Add_Click({
    if ($lvD.SelectedItems.Count -gt 0) {
        Start-Process -FilePath (Join-Path ([Environment]::GetFolderPath('Windows')) 'explorer.exe') -ArgumentList ('/select,"' + $lvD.SelectedItems[0].Tag.Path + '"')
    }
})

# ---------- Страница: Главная ----------
$pgHome = New-Page '⟦Home⟧' '⟦ReviewSystemStatusRunDiagnosticsOr⟧'

function New-Card {
    $p = New-Object System.Windows.Forms.Panel
    $p.Dock = 'Fill'
    $p.BackColor = $script:Pal.Back
    $p.Margin = New-Object System.Windows.Forms.Padding(0, 0, 14, 0)
    $p.Padding = New-Object System.Windows.Forms.Padding(18, 14, 18, 14)
    try { $p.GetType().GetProperty('DoubleBuffered', [System.Reflection.BindingFlags]'Instance,NonPublic').SetValue($p, $true, $null) } catch {}
    $p.Tag = @{ H = 0.0 }
    [void]$script:Cards.Add($p)
    $p.Add_Paint({
        param($sender, $e)
        $g = $e.Graphics
        $g.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::AntiAlias
        $path = New-RoundPath 0.5 0.5 ($sender.Width - 2) ($sender.Height - 2) 12
        $br = New-Object System.Drawing.SolidBrush((Blend-Color $script:Pal.Card $script:Pal.BtnHover (0.45 * [double]$sender.Tag.H)))
        $g.FillPath($br, $path)
        $br.Dispose()
        $pen = New-Object System.Drawing.Pen((Blend-Color $script:Pal.Line $script:Pal.Accent ([double]$sender.Tag.H)), 1)
        $g.DrawPath($pen, $path)
        $pen.Dispose()
        $path.Dispose()
    })
    return $p
}
# Fit dashboard values after resizing, updating the metrics or switching languages.
$script:MetricFonts = @(foreach ($pt in 17,16,15,14,13,12,11,10,9,8) {
    New-Object Drawing.Font('Segoe UI Semibold', [single]$pt)
})
function Set-MetricFont($label,[int]$available = ($label.ClientSize.Width-6)) {
    if ($label.Width -lt 1 -or $label.Text.Contains('⟦')) { return }
    foreach ($font in $script:MetricFonts) {
        if ([Windows.Forms.TextRenderer]::MeasureText($label.Text, $font).Width -le $available) { break }
    }
    if ($label.Font -ne $font) { $label.Font = $font }
}
function New-CardLabel([string]$text, [string]$kind) {
    $l = New-Object System.Windows.Forms.Label
    $l.Dock = 'Top'
    $l.Text = $text
    $l.AutoSize = $false
    $l.BackColor = [System.Drawing.Color]::Transparent
    switch ($kind) {
        'title' { $l.Height = 22; $l.ForeColor = $script:Pal.Muted; $l.Font = New-Object System.Drawing.Font('Segoe UI', 9.5) }
        'value' {
            $l.Height = 40
            $l.ForeColor = $script:Pal.Text
            $l.Font = $script:MetricFonts[0]
            $l.AutoEllipsis = $true
            $l.TextAlign = 'MiddleLeft'
            $l.Add_TextChanged({ param($sender,$eventArgs) Set-MetricFont $sender })
        }
        'sub'   { $l.AutoEllipsis = $true; $l.Height = 24; $l.ForeColor = $script:Pal.Muted; $l.Font = New-Object System.Drawing.Font('Segoe UI', 9) }
        'head'  { $l.Height = 30; $l.ForeColor = $script:Pal.Text; $l.Font = New-Object System.Drawing.Font('Segoe UI Semibold', 11) }
        'desc'  { $l.Height = 48; $l.ForeColor = $script:Pal.Muted; $l.Font = New-Object System.Drawing.Font('Segoe UI', 9.5) }
    }
    return $l
}
function Update-Meter($m) {
    $pct = [Math]::Min(100.0, [Math]::Max(0.0, [double]$m.Tag.Pct))
    $m.Tag.Fill.Width = [int]($m.Width * $pct / 100.0)
}
function Set-Meter($m, [double]$pct) {
    $m.Tag.Target = $pct
    if ($pct -ge 90) { $m.Tag.Fill.BackColor = $script:Pal.Bad }
    elseif ($pct -ge 75) { $m.Tag.Fill.BackColor = $script:Pal.Warn }
    else { $m.Tag.Fill.BackColor = $script:Pal.Ok }
    if (-not $script:FxAnim) { $m.Tag.Pct = $pct; Update-Meter $m }
}
function New-Meter {
    $m = New-Object System.Windows.Forms.Panel
    $m.Dock = 'Top'
    $m.Height = 10
    $m.BackColor = $script:Pal.Track
    $fill = New-Object System.Windows.Forms.Panel
    $fill.Dock = 'Left'
    $fill.Width = 0
    $fill.BackColor = $script:Pal.Ok
    $m.Controls.Add($fill)
    $m.Tag = @{ Fill = $fill; Pct = 0.0; Target = 0.0 }
    [void]$script:Meters.Add($m)
    $m.Add_Resize({ param($sender, $e) Update-Meter $sender })
    return $m
}
function New-ThreeColumns([int]$height) {
    $t = New-Object System.Windows.Forms.TableLayoutPanel
    $t.Dock = 'Top'
    $t.Height = $height
    $t.ColumnCount = 3
    $t.RowCount = 1
    for ($i = 0; $i -lt 3; $i++) { [void]$t.ColumnStyles.Add((New-Object System.Windows.Forms.ColumnStyle('Percent', 33.333))) }
    [void]$t.RowStyles.Add((New-Object System.Windows.Forms.RowStyle('Percent', 100)))
    return $t
}

# --- метрики ---
$mRamCard = New-Card
$mRam = New-Meter
$subRam = New-CardLabel '' 'sub'
$valRam = New-CardLabel '—' 'value'
$ttlRam = New-CardLabel '⟦Memory⟧' 'title'
$mRamCard.Controls.AddRange(@($mRam, $subRam, $valRam, $ttlRam))

$mDiskCard = New-Card
$mDisk = New-Meter
$subDisk = New-CardLabel '' 'sub'
$valDisk = New-CardLabel '—' 'value'
$ttlDisk = New-CardLabel ('⟦SystemDrive⟧' + $env:SystemDrive) 'title'
$mDiskCard.Controls.AddRange(@($mDisk, $subDisk, $valDisk, $ttlDisk))

$mUpCard = New-Card
$mUpCard.Margin = New-Object System.Windows.Forms.Padding(0)
$subUp = New-CardLabel '' 'sub'
$valUp = New-CardLabel '—' 'value'
$ttlUp = New-CardLabel '⟦Uptime⟧' 'title'
$mUpCard.Controls.AddRange(@($subUp, $valUp, $ttlUp))

$tlpMetrics = New-ThreeColumns 132
$tlpMetrics.Controls.Add($mRamCard, 0, 0)
$tlpMetrics.Controls.Add($mDiskCard, 1, 0)
$tlpMetrics.Controls.Add($mUpCard, 2, 0)

# --- быстрые действия ---
function New-ActionCard([string]$title, [string]$desc, $button) {
    $c = New-Card
    $button.Tag.Wrap = $true
    $button.Dock = 'Bottom'
    $button.Height = 36
    $button.Margin = New-Object System.Windows.Forms.Padding(0)
    $c.Controls.Add($button)
    $c.Controls.Add((New-CardLabel $desc 'desc'))
    $c.Controls.Add((New-CardLabel $title 'head'))
    return $c
}
$btnQClean = New-Btn '⟦QuickCleanup⟧' 200 'primary'
$btnQOpt = New-Btn '⟦SafeProfile404⟧' 200 'default'
$btnQRP = New-Btn '⟦CreateARestorePoint⟧' 200 'default'
$cardA1 = New-ActionCard '⟦DiskCleanup⟧' '⟦ScanTemporaryFilesAndCachesThen⟧' $btnQClean
$cardA2 = New-ActionCard '⟦Optimization⟧' '⟦SelectTheSafeSettingsAndReview⟧' $btnQOpt
$cardA3 = New-ActionCard '⟦Recovery⟧' '⟦CreateAWindowsRestorePointBefore⟧' $btnQRP
$cardA3.Margin = New-Object System.Windows.Forms.Padding(0)
$tlpActions = New-ThreeColumns 150
$tlpActions.Controls.Add($cardA1, 0, 0)
$tlpActions.Controls.Add($cardA2, 1, 0)
$tlpActions.Controls.Add($cardA3, 2, 0)

$homeBody = New-Object System.Windows.Forms.Panel
$homeBody.Dock = 'Fill'
$homeBody.AutoScroll = $true
$homeBody.AutoScrollMinSize = New-Object System.Drawing.Size(0, 792)
$headActions = New-CardLabel '⟦QuickActions⟧' 'head'
$headMetrics = New-CardLabel '⟦SystemStatus⟧' 'head'
$spacer = New-Object System.Windows.Forms.Panel
$spacer.Dock = 'Top'
$spacer.Height = 14

# --- переключатели: тема, анимации, звуки ---
function New-RowLabel([string]$text, [int]$x, [int]$y, [bool]$strong) {
    $l = New-Object System.Windows.Forms.Label
    $l.AutoSize = $true
    $l.Text = $text
    $l.Location = New-Object System.Drawing.Point($x, $y)
    if ($strong) {
        $l.Font = New-Object System.Drawing.Font('Segoe UI Semibold', 11)
        $l.ForeColor = $script:Pal.Text
    } else {
        $l.ForeColor = $script:Pal.Muted
        $l.Cursor = [System.Windows.Forms.Cursors]::Hand
    }
    return $l
}
$themeRow = New-Object System.Windows.Forms.Panel
$themeRow.Dock = 'Top'
$themeRow.Height = 44
$lblTheme = New-RowLabel '⟦Theme⟧' 0 10 $true
$lblThLight = New-RowLabel '⟦Light⟧' 170 12 $false
$themeSwitch = New-Switch $false { param($on) if ($on) { Set-ThemeMode 'dark' } else { Set-ThemeMode 'light' } }
$themeSwitch.Location = New-Object System.Drawing.Point(262, 10)
$lblThDark = New-RowLabel '⟦Dark⟧' 322 12 $false
$lblThLight.Add_Click({ if ($script:ThemeName -ne 'light') { Play-Sound 'toggle' }; Set-ThemeMode 'light' })
$lblThDark.Add_Click({ if ($script:ThemeName -ne 'dark') { Play-Sound 'toggle' }; Set-ThemeMode 'dark' })
$themeRow.Controls.AddRange(@($lblTheme, $lblThLight, $themeSwitch, $lblThDark))

$fxRow = New-Object System.Windows.Forms.Panel
$fxRow.Dock = 'Top'
$fxRow.Height = 44
$lblFx = New-RowLabel '⟦Effects⟧' 0 10 $true
$lblAnim = New-RowLabel '⟦Animations⟧' 170 12 $false
$swAnim = New-Switch $true { param($on) Set-FxAnim $on }
$swAnim.Location = New-Object System.Drawing.Point(262, 10)
$lblSnd = New-RowLabel '⟦Sounds⟧' 338 12 $false
$swSnd = New-Switch $true { param($on) Set-FxSound $on }
$swSnd.Location = New-Object System.Drawing.Point(400, 10)
$lblAnim.Add_Click({ Play-Sound 'toggle'; Set-SwitchState $script:swAnim (-not $script:swAnim.Tag.On); Set-FxAnim ([bool]$script:swAnim.Tag.On) })
$lblSnd.Add_Click({ Play-Sound 'toggle'; Set-SwitchState $script:swSnd (-not $script:swSnd.Tag.On); Set-FxSound ([bool]$script:swSnd.Tag.On) })
$languageBox=New-Btn '' 150
$languageBox.Tag.Language=$true
$languageBox.Location=[Drawing.Point]::new(480,8)
$languageMenu=[Windows.Forms.ToolStripDropDown]::new()
$languageMenu.Padding=[Windows.Forms.Padding]::new(1)
$languagePanel=[Windows.Forms.Panel]::new()
$languageHost=[Windows.Forms.ToolStripControlHost]::new($languagePanel)
$languageHost.AutoSize=$false
$languageHost.Margin=[Windows.Forms.Padding]::Empty
[void]$languageMenu.Items.Add($languageHost)
foreach ($code in 'ru','en') {
    $choice=New-Btn '' 150
    $choice.Tag.Code=$code
    $choice.Tag.Language=$true
    $choice.Add_Click({
        param($sender,$eventArgs)
        $languageMenu.Close()
        Set-UiLanguage $sender.Tag.Code
        [void]$languageBox.Focus()
        # The translated cards above this row may now be taller.
        $homeBody.ScrollControlIntoView($fxRow)
    })
    $choice.Add_PreviewKeyDown({
        param($sender,$e)
        if ($e.KeyCode -eq 'Enter') { $e.IsInputKey=$true }
    })
    $choice.Add_KeyDown({
        param($sender,$e)
        if ($e.KeyCode -eq 'Enter') { $e.SuppressKeyPress=$true; $sender.PerformClick(); return }
        if ($e.KeyCode -in 'Up','Down') {
            [void]$languagePanel.Controls[1-$sender.TabIndex].Focus()
            $e.SuppressKeyPress=$true
        }
        if ($e.KeyCode -eq 'Escape') { $languageMenu.Close(); [void]$languageBox.Focus() }
    })
    $choice.TabIndex=$languagePanel.Controls.Count
    $languagePanel.Controls.Add($choice)
}
function Update-LanguagePicker {
    $languageMenu.BackColor=$script:Pal.Line
    $languagePanel.BackColor=$script:Pal.Card
    $w=[int](154*$script:Scale)
    $h=[int](36*$script:Scale)
    $pad=[int](5*$script:Scale)
    $languageBox.Size=[Drawing.Size]::new($w,$h)
    $languageHost.Size=[Drawing.Size]::new(($w+2*$pad),(2*$h+2*$pad))
    foreach ($button in $languagePanel.Controls) {
        $key=$button.Tag.Code
        $active=$script:UiOptions.Language -eq $key
        $caption=$key.ToUpperInvariant()+'   '+$script:Resources[$key].LanguageName
        $button.Text=$caption
        $button.Font=$languageBox.Font
        $button.Tag.Kind=if ($active) {'primary'} else {'default'}
        $button.SetBounds($pad,($pad+$button.TabIndex*$h),$w,$h)
        Set-BtnTheme $button
        if ($active) { $languageBox.Text=$caption+'   ▾' }
    }
    $languageBox.AccessibleName=Get-UiText '⟦LanguageSetting⟧'
}
function Show-LanguagePicker {
    $homeBody.ScrollControlIntoView($fxRow)
    Update-LanguagePicker
    $languageMenu.Show($languageBox,[Drawing.Point]::new(0,$languageBox.Height),'BelowRight')
    [void]$languagePanel.Controls[(@('ru','en').IndexOf($script:UiOptions.Language))].Focus()
}
$languageBox.Add_Click({Show-LanguagePicker})
$languageBox.Add_KeyDown({
    param($sender,$e)
    if (!$e.Alt -and $e.KeyCode -in 'F4','Down') { Show-LanguagePicker; $e.SuppressKeyPress=$true }
})
$fxRow.Controls.Add($languageBox)
$fxRow.Controls.AddRange(@($lblFx, $lblAnim, $swAnim, $lblSnd, $swSnd))
# --- баннер-призыв (в стиле программы-образца) ---
function New-Spacer([int]$h) {
    $sp = New-Object System.Windows.Forms.Panel
    $sp.Dock = 'Top'
    $sp.Height = $h
    return $sp
}
$hero = New-Object System.Windows.Forms.Panel
$hero.Dock = 'Top'
$hero.Height = 158
$hero.BackColor = $script:Pal.Back
try { $hero.GetType().GetProperty('DoubleBuffered', [System.Reflection.BindingFlags]'Instance,NonPublic').SetValue($hero, $true, $null) } catch {}
$hero.Add_Paint({
    param($sender, $e)
    $g = $e.Graphics
    $g.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::AntiAlias
    $path = New-RoundPath 0.5 0.5 ($sender.Width - 2) ($sender.Height - 2) 16
    $lg = New-Object System.Drawing.Drawing2D.LinearGradientBrush($sender.ClientRectangle, $script:Pal.HeroA, $script:Pal.HeroB, 0.0)
    $g.FillPath($lg, $path)
    $lg.Dispose()
    if ($script:FxAnim) {
        # медленный блик, плывущий слева направо
        $ph = ($script:FxClock.Elapsed.TotalSeconds / 11.0) % 1.0
        $cx = [double]$sender.Width * (0.10 + 0.80 * (0.5 - 0.5 * [Math]::Cos(2.0 * [Math]::PI * $ph)))
        $cy = [double]$sender.Height * 0.50
        $rw = [double]$sender.Width * 0.34
        $rh = [double]$sender.Height * 0.95
        $gp2 = New-Object System.Drawing.Drawing2D.GraphicsPath
        $gp2.AddEllipse([single]($cx - $rw), [single]($cy - $rh), [single](2.0 * $rw), [single](2.0 * $rh))
        $pg = New-Object System.Drawing.Drawing2D.PathGradientBrush($gp2)
        $pg.CenterColor = [System.Drawing.Color]::FromArgb(40, $script:Pal.Accent)
        $pg.SurroundColors = [System.Drawing.Color[]]@([System.Drawing.Color]::FromArgb(0, $script:Pal.Accent))
        $g.SetClip($path)
        $g.FillPath($pg, $gp2)
        $g.ResetClip()
        $pg.Dispose()
        $gp2.Dispose()
    }
    $pen = New-Object System.Drawing.Pen($script:Pal.Line, 1)
    $g.DrawPath($pen, $path)
    $pen.Dispose()
    $path.Dispose()
})
$heroTitle = New-Object System.Windows.Forms.Label
$heroTitle.AutoSize = $true
$heroTitle.BackColor = [System.Drawing.Color]::Transparent
$heroTitle.Text = '⟦OptimizeWindows⟧'
$heroTitle.Font = New-Object System.Drawing.Font('Segoe UI Semibold', 18)
$heroTitle.ForeColor = $script:Pal.Text
$heroTitle.Location = New-Object System.Drawing.Point(28, 20)
$heroSub = New-Object System.Windows.Forms.Label
$heroSub.AutoSize = $false
$heroSub.BackColor = [System.Drawing.Color]::Transparent
$heroSub.Text = '⟦ReviewTheSafeProfileAndCreate⟧'
$heroSub.ForeColor = $script:Pal.Muted
$heroSub.Location = New-Object System.Drawing.Point(30, 62)
$heroSub.Size = New-Object System.Drawing.Size(640, 44)
$btnHero = New-Btn '⟦ReviewSafeSettings⟧' 300 'primary'
$btnHero.Size = New-Object System.Drawing.Size(300, 40)
$btnHero.Location = New-Object System.Drawing.Point(30, 110)
$hero.Controls.AddRange(@($heroTitle, $heroSub, $btnHero))
$headSettings = New-CardLabel '⟦AppearanceAndEffects⟧' 'head'

# --- карточка «Умный анализ ПК» ---
$smartCard = New-Card
$smartCard.Dock = 'Top'
$smartCard.Height = 110
$smartCard.Margin = New-Object System.Windows.Forms.Padding(0)
$btnSmart = New-Btn '⟦AnalyzeComputer⟧' 250 'primary'
$btnSmart.Size = New-Object System.Drawing.Size(250, 40)
$btnSmart.Location = New-Object System.Drawing.Point(12, 30)
$smartWrap = New-Object System.Windows.Forms.Panel
$smartWrap.Dock = 'Right'
$smartWrap.Width = 280
$smartWrap.BackColor = [System.Drawing.Color]::Transparent
$smartWrap.Controls.Add($btnSmart)
$smartCard.Controls.Add((New-CardLabel '⟦InspectHardwareAndWorkloadThenReview⟧' 'desc'))
$smartCard.Controls.Add((New-CardLabel '⟦HardwareAnalysisAndRecommendations⟧' 'head'))
$smartCard.Controls.Add($smartWrap)
# порядок сверху вниз (последний добавленный элемент оказывается сверху)
$homeBody.Controls.Add($fxRow)
$homeBody.Controls.Add($themeRow)
$homeBody.Controls.Add($headSettings)
$homeBody.Controls.Add((New-Spacer 10))
$homeBody.Controls.Add($tlpActions)
$homeBody.Controls.Add($headActions)
$homeBody.Controls.Add((New-Spacer 10))
$homeBody.Controls.Add($tlpMetrics)
$homeBody.Controls.Add($headMetrics)
$homeBody.Controls.Add((New-Spacer 12))
$homeBody.Controls.Add($smartCard)
$homeBody.Controls.Add((New-Spacer 14))
$homeBody.Controls.Add($hero)
$pgHome.Controls.Add($homeBody)
function Get-WrappedHeight($control,[int]$width) {
    $bounds = [Drawing.Size]::new([Math]::Max(20,$width-6),10000)
    $flags = [Windows.Forms.TextFormatFlags]'WordBreak,NoPrefix,TextBoxControl'
    return [Windows.Forms.TextRenderer]::MeasureText($control.Text,$control.Font,$bounds,$flags).Height + 6
}
function Resize-HomeGrid($table,[int]$available,[double]$factor) {
    $columns = if ($available -lt 650*$factor) { 1 } else { 3 }
    $rows = 3 / $columns
    $gap = [int](12*$factor)
    $table.SuspendLayout()
    try {
        if ($table.ColumnCount -ne $columns) {
            $table.RowCount = 3
            foreach ($i in 0,1,2) {
                $table.SetCellPosition($table.Controls[$i],[Windows.Forms.TableLayoutPanelCellPosition]::new(($i % $columns),[int][Math]::Floor($i/$columns)))
            }
            $table.ColumnCount=$columns
            $table.RowCount=$rows
            $table.ColumnStyles.Clear()
            $table.RowStyles.Clear()
            for ($n=0;$n -lt $columns;$n++) { [void]$table.ColumnStyles.Add([Windows.Forms.ColumnStyle]::new('Percent',[single](100/$columns))) }
            for ($n=0;$n -lt $rows;$n++) { [void]$table.RowStyles.Add([Windows.Forms.RowStyle]::new('Percent',[single](100/$rows))) }
        }
        $rowHeight=0
        foreach ($card in $table.Controls) {
            $card.Margin=if ($columns -eq 1) { [Windows.Forms.Padding]::new(0,0,0,$gap) } else { [Windows.Forms.Padding]::new(0,0,$gap,0) }
            $width=[int][Math]::Floor($available/$columns)-$card.Padding.Horizontal-$card.Margin.Horizontal
            $height=$card.Padding.Vertical+$card.Margin.Vertical+6
            foreach ($part in $card.Controls) {
                if ($part -is [Windows.Forms.Label]) {
                    $part.AutoEllipsis=$false
                    if ($part -eq $valRam -or $part -eq $valDisk -or $part -eq $valUp) {
                        Set-MetricFont $part ($width-6)
                        $part.Width=$width
                        $part.Height=[Math]::Max([int](38*$factor),(Get-WrappedHeight $part $width))
                    } else { $part.Height=Get-WrappedHeight $part $width }
                } elseif ($part -is [Windows.Forms.Button]) {
                    $part.Height=[Math]::Max([int](38*$factor),((Get-WrappedHeight $part ($width-16))+10))
                    $height+=$gap
                }
                $height+=$part.Height
            }
            $rowHeight=[Math]::Max([int]$rowHeight,[int]$height)
        }
        $table.Height=($rowHeight+2)*$rows
    } finally { $table.ResumeLayout($true) }
}
function Update-HomeLayout {
    if ($script:Reflowing -or -not $homeBody.Visible -or $homeBody.ClientSize.Width -lt 150) { return }
    $script:Reflowing=$true
    $homeBody.SuspendLayout()
    try {
        $factor=$script:Scale
        $gap=[int](12*$factor)
        $width=$homeBody.ClientSize.Width
        $inner=$width-4*$gap
        $y=2*$gap
        foreach ($label in $heroTitle,$heroSub) {
            $label.AutoSize=$false
            $label.SetBounds(2*$gap,$y,$inner,(Get-WrappedHeight $label $inner))
            $y=$label.Bottom+$gap
        }
        $btnHero.SetBounds(2*$gap,$y,[Math]::Min([int](320*$factor),$inner),[int](44*$factor))
        $hero.Height=$btnHero.Bottom+2*$gap
        $narrow=$width -lt 650*$factor
        $smartWrap.Dock=if ($narrow) {'Bottom'} else {'Right'}
        $smartWrap.Width=[int](255*$factor)
        $smartWrap.Height=[int](54*$factor)
        $btnSmart.SetBounds(0,$gap,[Math]::Min([int](245*$factor),($width-$smartCard.Padding.Horizontal)),[int](40*$factor))
        $space=$width-$smartCard.Padding.Horizontal
        $h=$smartCard.Padding.Vertical
        if ($narrow) { $h+=$smartWrap.Height } else { $space-=$smartWrap.Width+$gap }
        foreach ($label in $smartCard.Controls) {
            if ($label -is [Windows.Forms.Label]) {
                $label.Height=Get-WrappedHeight $label $space
                $h+=$label.Height
            }
        }
        $smartCard.Height=[Math]::Max([int](102*$factor),[int]($h+$gap))
        if (-not $narrow) { $btnSmart.Top=[int](($smartCard.Height-$smartCard.Padding.Vertical-$btnSmart.Height)/2) }
        Resize-HomeGrid $tlpMetrics $width $factor
        Resize-HomeGrid $tlpActions $width $factor
        Update-LanguagePicker
        foreach ($row in $themeRow,$fxRow) {
            $x=0; $y=$gap; $line=[int](38*$factor)
            $parts = if ($row -eq $fxRow) { $lblFx,$lblAnim,$swAnim,$lblSnd,$swSnd,$languageBox } else { $lblTheme,$lblThLight,$themeSwitch,$lblThDark }
            foreach ($part in $parts) {
                if ($x+$part.Width -gt $width) { $x=0; $y+=$line+$gap }
                $part.Left=$x
                $part.Top=$y+[int](($line-$part.Height)/2)
                $x=$part.Right+$gap
            }
            $row.Height=$y+$line+$gap
        }
        $total=0
        foreach ($child in $homeBody.Controls) { $total+=$child.Height }
        $homeBody.AutoScrollMinSize=[Drawing.Size]::new(0,$total+$gap)
        Update-PageHeader
    } finally {
        $homeBody.ResumeLayout($true)
        $script:Reflowing=$false
    }
}
$homeBody.Add_SizeChanged({Update-HomeLayout})
$homeBody.Add_VisibleChanged({Update-HomeLayout})


function Open-TweakProfile([ValidateSet('Review','Quick')]$action) {
    $script:ProfileRequest=$action
    Go-Page '⟦SystemSettings⟧'
    if ($lvT.Items.Count) { Complete-ProfileRequest }
}
function Complete-ProfileRequest {
    $action=$script:ProfileRequest
    $script:ProfileRequest=$null
    if (!$action) { return }
    if ($action -eq 'Review') {
        Select-Profile 1
        Show-Msg '⟦SafeProfileSelectedReviewTheList⟧'
        return
    }
    Select-Profile 1
    $changes = @()
    foreach ($t in $script:Tweaks) {
        if ($t.Level -eq 1 -and -not $script:origState[$t.Id]) { $changes += , @($t, $true) }
    }
    Invoke-ApplyChanges $changes
}
$btnHero.Add_Click({ Open-TweakProfile 'Quick' })
$btnSmart.Add_Click({ Go-Page '⟦PcAnalysis⟧'; Start-Analysis })
$btnQClean.Add_Click({
    Go-Page '⟦DiskCleanup⟧'
    $script:ScanThenClean = $true
    Invoke-Scan
})
$btnQOpt.Add_Click({ Open-TweakProfile 'Review' })
$btnQRP.Add_Click({
    Start-RestorePointBg ('⟦WinoptimizerManual⟧' + (Get-Date -Format 'yyyy-MM-dd HH:mm'))
})

# ---------- Страница: Диагностика ----------
$pgDiag = New-Page '⟦Diagnostics⟧' '⟦CheckDiskSpaceMemoryStartupPrograms⟧'
$lvG = New-List $false
Add-Col $lvG '⟦Check⟧' 230
Add-Col $lvG '⟦Result⟧' 300
Add-Col $lvG '⟦Action⟧' 400
$barG = New-TopBar
$btnDiag = New-Btn '⟦CheckComputer⟧' 200 'primary'
$lblDiag = New-Lbl ''
$barG.Controls.AddRange(@($btnDiag, $lblDiag))
$pgDiag.Controls.Add($lvG)
$pgDiag.Controls.Add($barG)


function Get-DiagRows {
    $rows = New-Object System.Collections.ArrayList
    function Add-Diag([string]$name, [string]$state, [string]$result, [string]$advice) {
        [void]$rows.Add([pscustomobject]@{ Name = $name; State = $state; Result = $result; Advice = $advice })
    }
    $letter = $env:SystemDrive.Substring(0, 1)

    # 1. Свободное место
    try {
        $dk = Get-CimInstance Win32_LogicalDisk -OperationTimeoutSec 5 -Filter ("DeviceID='" + $env:SystemDrive + "'")
        $pct = 100 * [double]$dk.FreeSpace / [double]$dk.Size
        $txt = ('⟦Free0Of12N0Part1⟧{0}⟦Free0Of12N0Part2⟧{1} ({2:N0}%)' -f (Format-Size $dk.FreeSpace), (Format-Size $dk.Size), $pct)
        if ($pct -lt 8) { Add-Diag '⟦FreeSpaceOnSystemDrive⟧' 'bad' $txt '⟦CriticallyLowSpaceReviewTemporaryFiles⟧' }
        elseif ($pct -lt 15) { Add-Diag '⟦FreeSpaceOnSystemDrive⟧' 'warn' $txt '⟦WindowsNeedsRoomForPagingAnd⟧' }
        else { Add-Diag '⟦FreeSpaceOnSystemDrive⟧' 'ok' $txt '' }
    } catch { Add-Diag '⟦FreeSpaceOnSystemDrive⟧' 'info' '⟦Unavailable⟧' '' }

    # 2. Тип и здоровье диска
    try {
        $disk = Get-Partition -DriveLetter $letter -ErrorAction Stop | Get-Disk -ErrorAction Stop
        $pd = Get-PhysicalDisk -ErrorAction Stop | Where-Object { $_.DeviceId -eq [string]$disk.Number } | Select-Object -First 1
        if ($pd) {
            $media = [string]$pd.MediaType
            $txt = $pd.FriendlyName + ', ' + $media + ', ' + (Format-Size $pd.Size)
            if ($media -eq 'HDD') { Add-Diag '⟦SystemDrive439⟧' 'bad' $txt '⟦AMechanicalDriveCanLimitResponsiveness⟧' }
            else { Add-Diag '⟦SystemDrive439⟧' 'ok' $txt '' }
            if ([string]$pd.HealthStatus -ne 'Healthy') { Add-Diag '⟦DriveHealth⟧' 'bad' ([string]$pd.HealthStatus) '⟦BackUpYourDataAndCheck⟧' }
            else { Add-Diag '⟦DriveHealth⟧' 'ok' 'Healthy' '' }
        }
    } catch { Add-Diag '⟦SystemDrive439⟧' 'info' '⟦UnknownDriveType⟧' '' }

    # 3. Оперативная память
    try {
        $os = Get-CimInstance Win32_OperatingSystem
        $tot = [double]$os.TotalVisibleMemorySize * 1KB
        $used = $tot - ([double]$os.FreePhysicalMemory * 1KB)
        $pc = 100 * $used / $tot
        $txt = ('⟦Used0Of12N0Part1⟧{0}⟦Used0Of12N0Part2⟧{1} ({2:N0}%)' -f (Format-Size $used), (Format-Size $tot), $pc)
        if ($tot -lt 7.5GB) { Add-Diag '⟦Memory⟧' 'warn' $txt '⟦LessThan8GbCanLimit⟧' }
        elseif ($pc -gt 85) { Add-Diag '⟦Memory⟧' 'warn' $txt '⟦MemoryIsAlmostFullCloseUnused⟧' }
        else { Add-Diag '⟦Memory⟧' 'ok' $txt '' }
        $top = Get-Process -ErrorAction SilentlyContinue | Sort-Object -Property WorkingSet64 -Descending | Select-Object -First 5
        $tl = ($top | ForEach-Object { $_.ProcessName + ' ' + (Format-Size $_.WorkingSet64) }) -join ', '
        Add-Diag '⟦HighestMemoryUsage⟧' 'info' $tl ''
        $up = (Get-Date) - $os.LastBootUpTime
        if ($up.TotalDays -gt 14) { Add-Diag '⟦TimeSinceLastRestart⟧' 'warn' ('{0:N0}⟦0N0DaysPart2⟧' -f $up.TotalDays) '⟦RestartToReleaseMemoryAndFinish⟧' }
        else { Add-Diag '⟦TimeSinceLastRestart⟧' 'ok' ('{0}⟦0D1HPart2⟧{1}⟦0D1HPart3⟧' -f $up.Days, $up.Hours) '' }
        if ([int]$os.BuildNumber -lt 22000) { Add-Diag '⟦WindowsVersion⟧' 'warn' ($os.Caption + '⟦Build⟧' + $os.BuildNumber + ')') '⟦CheckTheSupportAndSecurityUpdate⟧' }
        else { Add-Diag '⟦WindowsVersion⟧' 'ok' ($os.Caption + '⟦Build⟧' + $os.BuildNumber + ')') '' }
    } catch { Add-Diag '⟦Memory⟧' 'info' '⟦Unavailable⟧' '' }

    # 4. Профиль памяти (XMP / EXPO)
    try {
        $mods = @(Get-CimInstance Win32_PhysicalMemory)
        if ($mods.Count -gt 0) {
            $rated = ($mods | Measure-Object -Property Speed -Maximum).Maximum
            $conf = ($mods | Measure-Object -Property ConfiguredClockSpeed -Maximum).Maximum
            $txt = ('⟦Modules0RatedSpeed1MtPart1⟧{0}⟦Modules0RatedSpeed1MtPart2⟧{1}⟦Modules0RatedSpeed1MtPart3⟧{2}⟦Modules0RatedSpeed1MtPart4⟧' -f $mods.Count, $rated, $conf)
            if ($conf -and $rated -and ($conf + 100) -lt $rated) {
                Add-Diag '⟦MemorySpeed⟧' 'warn' $txt '⟦MemoryIsRunningBelowItsRated⟧'
            } else { Add-Diag '⟦MemorySpeed⟧' 'ok' $txt '' }
        }
    } catch {}

    # 5. Автозагрузка
    try {
        $en = @(Get-StartupEntries | Where-Object { $_.Enabled })
        $txt = '⟦EnabledPrograms⟧' + $en.Count
        if ($en.Count -gt 12) { Add-Diag '⟦Startup⟧' 'warn' $txt '⟦ReviewStartupAppsAndDisableEntries⟧' }
        elseif ($en.Count -gt 7) { Add-Diag '⟦Startup⟧' 'warn' $txt '⟦ReviewStartupEntriesForUnusedPrograms⟧' }
        else { Add-Diag '⟦Startup⟧' 'ok' $txt '' }
    } catch {}

    # 6. Питание
    try {
        $plan = ((Invoke-PowerCfg @('/getactivescheme')) -join ' ')
        $hasBattery = [bool](Get-CimInstance Win32_Battery -ErrorAction SilentlyContinue)
        $name = if ($plan -match '\(([^)]+)\)') { $Matches[1] } else { $plan }
        if ($plan -match '(?i)saver|Экономи') { Add-Diag '⟦PowerPlan⟧' 'bad' $name '⟦PowerSaverLimitsCpuFrequencyConsider⟧' }
        elseif (-not $hasBattery -and $plan -match '(?i)balanced|Сбаланс') { Add-Diag '⟦PowerPlan⟧' 'info' $name '⟦DesktopUsersCanReviewTheHigh⟧' }
        else { Add-Diag '⟦PowerPlan⟧' 'ok' $name '' }
    } catch {}

    # 7. Антивирус
    try {
        $av = @(Get-CimInstance -Namespace 'root/SecurityCenter2' -ClassName AntiVirusProduct -ErrorAction Stop)
        if ($av.Count -eq 0) { Add-Diag '⟦Antivirus⟧' 'bad' '⟦NoneDetected⟧' '⟦EnableMicrosoftDefenderOrInstallA⟧' }
        else {
            $names = ($av | ForEach-Object { $_.displayName }) -join ', '
            $nonMs = @($av | Where-Object { $_.displayName -notmatch 'Windows Defender|Microsoft Defender' })
            if ($av.Count -gt 1 -and $nonMs.Count -gt 1) { Add-Diag '⟦Antivirus⟧' 'warn' $names '⟦MultipleThirdPartyAntivirusProductsCan⟧' }
            else { Add-Diag '⟦Antivirus⟧' 'ok' $names '' }
        }
    } catch { Add-Diag '⟦Antivirus⟧' 'info' '⟦Unavailable⟧' '' }

    # 8. Ожидающая перезагрузка
    try {
        $pend = (Test-Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Component Based Servicing\RebootPending') -or
                (Test-Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\WindowsUpdate\Auto Update\RebootRequired')
        if ($pend) { Add-Diag '⟦RestartPending⟧' 'warn' '⟦Yes⟧' '⟦RestartToFinishApplyingUpdates⟧' }
        else { Add-Diag '⟦RestartPending⟧' 'ok' '⟦No⟧' '' }
    } catch {}

    # 9. Драйвер видеокарты
    try {
        $gpus = @(Get-CimInstance Win32_VideoController | Where-Object { $_.Name -notmatch 'Basic|Remote|Mirror' })
        foreach ($g in $gpus) {
            $dd = $g.DriverDate
            $age = if ($dd) { [int]((Get-Date) - $dd).TotalDays } else { 0 }
            $txt = $g.Name + '⟦DriverDated⟧' + $(if ($dd) { $dd.ToString('yyyy-MM-dd') } else { '?' })
            if ($age -gt 540) { Add-Diag '⟦GraphicsDriver⟧' 'warn' $txt '⟦CheckTheGpuManufacturerSWebsite⟧' }
            else { Add-Diag '⟦GraphicsDriver⟧' 'ok' $txt '' }
        }
    } catch {}

    # 10. Целостность памяти (HVCI)
    try {
        $hv = Get-Reg 'HKLM:\SYSTEM\CurrentControlSet\Control\DeviceGuard\Scenarios\HypervisorEnforcedCodeIntegrity' 'Enabled'
        if ($hv -eq 1) { Add-Diag '⟦MemoryIntegrityHvci⟧' 'info' '⟦Enabled477⟧' '⟦ProtectsTheWindowsKernelSomeApplications⟧' }
        else { Add-Diag '⟦MemoryIntegrityHvci⟧' 'info' '⟦OffOrManagedByWindows⟧' '' }
    } catch {}

    # 11. Температура (если доступна)
    try {
        $tz = @(Get-CimInstance -Namespace 'root/wmi' -ClassName MSAcpi_ThermalZoneTemperature -ErrorAction Stop)
        if ($tz.Count -gt 0) {
            $mx = ($tz | Measure-Object -Property CurrentTemperature -Maximum).Maximum
            $c = [Math]::Round(($mx / 10) - 273.15, 1)
            if ($c -gt 85) { Add-Diag '⟦TemperatureAcpiThermalZone⟧' 'bad' ("$c °C") '⟦HighTemperatureCanCauseThrottlingCheck⟧' }
            elseif ($c -gt 75) { Add-Diag '⟦TemperatureAcpiThermalZone⟧' 'warn' ("$c °C") '⟦CheckCoolingUnderARepresentativeWorkload⟧' }
            else { Add-Diag '⟦TemperatureAcpiThermalZone⟧' 'ok' ("$c °C") '' }
        }
    } catch {
        Add-Diag '⟦Temperature⟧' 'info' '⟦SensorDataUnavailable⟧' '⟦UseAHardwareMonitoringUtilityTo⟧'
    }

    return , $rows
}

# ==========================================================================
#  АНАЛИЗ ПК: характеристики, замер нагрузки, WinSAT (выполняется в фоновом потоке)
# ==========================================================================
function Get-HwProfile {
    $hw = @{ Launchers = @(); Gpus = @() }
    $mobile = $false
    $desktopChassis = $false
    try {
        $cpu = Get-CimInstance Win32_Processor | Select-Object -First 1
        $hw.CpuName = (([string]$cpu.Name) -replace '\s+', ' ').Trim()
        $hw.Cores = [int]$cpu.NumberOfCores
        $hw.Threads = [int]$cpu.NumberOfLogicalProcessors
        $hw.MaxMHz = [int]$cpu.MaxClockSpeed
    } catch {}
    try {
        $cs = Get-CimInstance Win32_ComputerSystem
        $hw.RamGB = [Math]::Round(([double]$cs.TotalPhysicalMemory) / 1GB, 1)
        $hw.Model = (([string]$cs.Manufacturer) + ' ' + ([string]$cs.Model)).Trim()
        if ([int]$cs.PCSystemType -eq 2) { $mobile = $true }
    } catch {}
    try {
        $enc = Get-CimInstance Win32_SystemEnclosure
        foreach ($ct in @($enc.ChassisTypes)) {
            if (@(8, 9, 10, 14, 30, 31, 32) -contains [int]$ct) { $mobile = $true }
            if (@(3, 4, 5, 6, 7, 13, 15, 16, 23, 24, 35, 36) -contains [int]$ct) { $desktopChassis = $true }
        }
    } catch {}
    if (-not $mobile -and -not $desktopChassis) {
        try { if (Get-CimInstance Win32_Battery -ErrorAction SilentlyContinue) { $mobile = $true } } catch {}
    }
    $hw.IsLaptop = $mobile

    try {
        $mods = @(Get-CimInstance Win32_PhysicalMemory)
        if ($mods.Count -gt 0) {
            $hw.RamModules = $mods.Count
            $hw.RamRated = [int](($mods | Measure-Object -Property Speed -Maximum).Maximum)
            $hw.RamConf = [int](($mods | Measure-Object -Property ConfiguredClockSpeed -Maximum).Maximum)
        }
    } catch {}

    # видеопамять берём из реестра (AdapterRAM в WMI обрезается на 4 ГБ)
    $vram = @{}
    try {
        $classKey = 'HKLM:\SYSTEM\CurrentControlSet\Control\Class\{4d36e968-e325-11ce-bfc1-08002be10318}'
        foreach ($k in @(Get-ChildItem -LiteralPath $classKey -ErrorAction SilentlyContinue)) {
            if ($k.PSChildName -notmatch '^\d{4}$') { continue }
            $pr = Get-ItemProperty -LiteralPath $k.PSPath -ErrorAction SilentlyContinue
            if ($pr -and $pr.DriverDesc) {
                $mem = $pr.'HardwareInformation.qwMemorySize'
                if ($mem -is [byte[]]) { $mem = [BitConverter]::ToUInt64($mem, 0) }
                if ($mem) { $vram[[string]$pr.DriverDesc] = [double]$mem }
            }
        }
    } catch {}
    $gpus = New-Object System.Collections.ArrayList
    try {
        foreach ($v in @(Get-CimInstance Win32_VideoController -ErrorAction SilentlyContinue)) {
            $n = [string]$v.Name
            if ($n -match 'Basic|Remote|Mirror|Virtual|Parsec|Citrix|DisplayLink|Meta ') { continue }
            $mem = 0.0
            if ($vram.ContainsKey($n)) { $mem = $vram[$n] } elseif ($v.AdapterRAM) { $mem = [double]$v.AdapterRAM }
            $yr = 0
            if ($v.DriverDate) { $yr = [int]$v.DriverDate.Year }
            [void]$gpus.Add(@{ Name = $n; VramGB = [Math]::Round($mem / 1GB, 1); DriverYear = $yr; Driver = [string]$v.DriverVersion })
        }
    } catch {}
    $hw.Gpus = @($gpus)
    $hasD = $false
    $modern = $false
    foreach ($g in $hw.Gpus) {
        $n = [string]$g.Name
        if ($n -match 'NVIDIA|GeForce|Radeon RX|Radeon Pro|Radeon\(TM\) RX|Arc') { $hasD = $true }
        if ($n -match 'RTX\s*(20|30|40|50)\d{2}|RTX\s*A\d|RX\s*(6|7|9)\d{3}|Arc.*[AB]\d{3}') { $modern = $true }
    }
    $hw.HasDGpu = $hasD
    $hw.GpuModern = $modern

    try {
        $letter = $env:SystemDrive.Substring(0, 1)
        $disk = Get-Partition -DriveLetter $letter -ErrorAction Stop | Get-Disk -ErrorAction Stop
        $pd = Get-PhysicalDisk -ErrorAction Stop | Where-Object { $_.DeviceId -eq [string]$disk.Number } | Select-Object -First 1
        if ($pd) {
            $hw.DiskModel = [string]$pd.FriendlyName
            $hw.DiskType = [string]$pd.MediaType
            $hw.DiskBus = [string]$pd.BusType
            $hw.DiskSizeGB = [int][Math]::Round([double]$pd.Size / 1GB, 0)
        }
    } catch {}
    if ($hw.DiskBus -eq 'NVMe') { $hw.DiskKind = 'NVMe SSD' }
    elseif ($hw.DiskType -eq 'SSD') { $hw.DiskKind = 'SSD' }
    elseif ($hw.DiskType -eq 'HDD') { $hw.DiskKind = 'HDD' }
    else { $hw.DiskKind = '⟦Unknown⟧' }

    try {
        $os = Get-CimInstance Win32_OperatingSystem
        $hw.OsName = [string]$os.Caption
        $hw.OsBuild = [int]$os.BuildNumber
    } catch {}
    try { $hw.PowerPlan = ((Invoke-PowerCfg @('/getactivescheme')) -join ' ') } catch {}

    $l = New-Object System.Collections.ArrayList
    $pf86 = ${env:ProgramFiles(x86)}
    $probe = @(
        @('Steam', (Join-Path $pf86 'Steam\steam.exe')),
        @('Epic Games', (Join-Path $pf86 'Epic Games\Launcher')),
        @('Battle.net', (Join-Path $pf86 'Battle.net')),
        @('Riot Games', (Join-Path $env:SystemDrive 'Riot Games')),
        @('GOG Galaxy', (Join-Path $pf86 'GOG Galaxy')),
        @('EA app', (Join-Path $env:ProgramFiles 'Electronic Arts\EA Desktop')),
        @('Ubisoft Connect', (Join-Path $pf86 'Ubisoft\Ubisoft Game Launcher')))
    foreach ($pr in $probe) { if ($pr[1] -and (Test-Path -LiteralPath $pr[1])) { [void]$l.Add($pr[0]) } }
    $hw.Launchers = @($l)
    $hw.Vanguard = [bool](Get-Service -Name vgc -ErrorAction SilentlyContinue)
    $hv = Get-Reg 'HKLM:\SYSTEM\CurrentControlSet\Control\DeviceGuard\Scenarios\HypervisorEnforcedCodeIntegrity' 'Enabled'
    $hw.Hvci = ($hv -eq 1)
    return $hw
}

# скорость записи на системный диск (МБ/с): файл в TEMP, удаляется сразу
function Test-DiskWrite([int]$mb = 192) {
    $path = Join-Path ([IO.Path]::GetTempPath()) ('wo_disktest_' + [guid]::NewGuid().ToString('N') + '.tmp')
    $speed = 0
    try {
        $buf = New-Object byte[] 1048576
        (New-Object System.Random).NextBytes($buf)
        $fs = New-Object System.IO.FileStream($path, [System.IO.FileMode]::Create, [System.IO.FileAccess]::Write, [System.IO.FileShare]::None, 1048576, [System.IO.FileOptions]::WriteThrough)
        $sw = [System.Diagnostics.Stopwatch]::StartNew()
        $done = 0
        for ($i = 0; $i -lt $mb; $i++) {
            if ($script:Sync.Cancel) { break }
            $fs.Write($buf, 0, $buf.Length)
            $done++
        }
        $fs.Flush($true)
        $sw.Stop()
        if ($done -gt 0) { $speed = [int][Math]::Round($done / [Math]::Max(0.001, $sw.Elapsed.TotalSeconds), 0) }
    } catch { Write-Log $_.Exception.Message } finally {
        if ($fs) { $fs.Dispose() }
        if ([IO.File]::Exists($path)) { [IO.File]::Delete($path) }
    }
    return $speed
}

# наблюдение за работой компьютера (например, во время игры): процессор, видеокарта, память, диск, процессы
# используются классы WMI Win32_PerfFormattedData_*: они не зависят от языка Windows
function Invoke-LoadSample([int]$sec) {
    $logical = 1
    try { $logical = [Math]::Max(1, [int]((Get-CimInstance Win32_Processor | Measure-Object -Property NumberOfLogicalProcessors -Sum).Sum)) } catch {}
    $cpu = New-Object System.Collections.Generic.List[double]
    $hot = New-Object System.Collections.Generic.List[double]
    $gpu = New-Object System.Collections.Generic.List[double]
    $ram = New-Object System.Collections.Generic.List[double]
    $dsk = New-Object System.Collections.Generic.List[double]
    $dq = New-Object System.Collections.Generic.List[double]
    $vramMax = 0.0
    $procCpu = @{}
    $procMem = @{}
    $gpuProc = @{}
    $pidName = @{}
    $gpuOk = $true
    $samples = 0
    # прогрев счётчиков: первые значения WMI часто нулевые
    for ($w = 0; $w -lt 2; $w++) {
        try { [void](Get-CimInstance Win32_PerfFormattedData_PerfProc_Process -ErrorAction Stop | Select-Object -First 1) } catch {}
        Start-Sleep -Milliseconds 500
    }
    for ($i = 1; $i -le $sec; $i++) {
        if ($script:Sync.Cancel) { break }
        $script:Sync.Progress = '⟦Monitoring⟧' + $i + '⟦Of⟧' + $sec + '⟦SUseYourComputerOrPlay⟧'
        $t0 = [System.Diagnostics.Stopwatch]::StartNew()
        try {
            $pi = @(Get-CimInstance Win32_PerfFormattedData_Counters_ProcessorInformation -ErrorAction Stop)
            $tot = $pi | Where-Object { $_.Name -eq '_Total' } | Select-Object -First 1
            if ($tot) { $cpu.Add([Math]::Min(100.0, [double]$tot.PercentProcessorUtility)) }
            $cores = @($pi | Where-Object { $_.Name -notmatch '_Total' })
            if ($cores.Count -gt 0) { $hot.Add([Math]::Min(100.0, [double](($cores | Measure-Object -Property PercentProcessorUtility -Maximum).Maximum))) }
        } catch {
            try { $lp = (Get-CimInstance Win32_Processor | Measure-Object -Property LoadPercentage -Average).Average; $cpu.Add([double]$lp) } catch {}
        }
        try {
            $os = Get-CimInstance Win32_OperatingSystem
            $ram.Add(100.0 * (1.0 - ([double]$os.FreePhysicalMemory / [double]$os.TotalVisibleMemorySize)))
        } catch {}
        if ($gpuOk) {
            try {
                $ge = @(Get-CimInstance Win32_PerfFormattedData_GPUPerformanceCounters_GPUEngine -ErrorAction Stop)
                $byEng = @{}
                foreach ($e in $ge) {
                    $nm = [string]$e.Name
                    if ($nm -notmatch 'engtype_3D') { continue }
                    $u = [double]$e.UtilizationPercentage
                    $key = 'x'
                    if ($nm -match 'luid_(0x[0-9A-Fa-f]+_0x[0-9A-Fa-f]+)_phys_\d+_eng_(\d+)_engtype') { $key = $Matches[1] + '|' + $Matches[2] }
                    $byEng[$key] = [double]$byEng[$key] + $u
                    if ($nm -match 'pid_(\d+)_') { $gp = [int]$Matches[1]; $gpuProc[$gp] = [double]$gpuProc[$gp] + $u }
                }
                $mx = 0.0
                foreach ($v in $byEng.Values) { if ([double]$v -gt $mx) { $mx = [double]$v } }
                $gpu.Add([Math]::Min(100.0, $mx))
                try {
                    $gm = @(Get-CimInstance Win32_PerfFormattedData_GPUPerformanceCounters_GPUAdapterMemory -ErrorAction Stop)
                    foreach ($m in $gm) { $du = [double]$m.DedicatedUsage / 1GB; if ($du -gt $vramMax) { $vramMax = $du } }
                } catch {}
            } catch { $gpuOk = $false }
        }
        try {
            $pd = Get-CimInstance Win32_PerfFormattedData_PerfDisk_PhysicalDisk -Filter "Name='_Total'" -ErrorAction Stop | Select-Object -First 1
            if ($pd) { $dsk.Add([Math]::Min(100.0, [double]$pd.PercentDiskTime)); $dq.Add([double]$pd.AvgDiskQueueLength) }
        } catch {}
        try {
            $curMem = @{}
            foreach ($p in @(Get-CimInstance Win32_PerfFormattedData_PerfProc_Process -ErrorAction Stop)) {
                $nm = [string]$p.Name
                if ($nm -eq '_Total' -or $nm -eq 'Idle') { continue }
                $base = $nm -replace '#\d+$', ''
                $procCpu[$base] = [double]$procCpu[$base] + ([double]$p.PercentProcessorTime / $logical)
                $curMem[$base] = [double]$curMem[$base] + [double]$p.WorkingSet
                $pidName[[int]$p.IDProcess] = $base
            }
            foreach ($k in $curMem.Keys) { if ([double]$curMem[$k] -gt [double]$procMem[$k]) { $procMem[$k] = [double]$curMem[$k] } }
        } catch {}
        $samples++
        $el = $t0.ElapsedMilliseconds
        if ($el -lt 1000) { Start-Sleep -Milliseconds (1000 - $el) }
    }
    $avg = { param($l) if ($l.Count -gt 0) { [Math]::Round((($l | Measure-Object -Average).Average), 1) } else { 0.0 } }
    $peak = { param($l) if ($l.Count -gt 0) { [Math]::Round((($l | Measure-Object -Maximum).Maximum), 1) } else { 0.0 } }
    $res = @{ Seconds = $samples; Logical = $logical; GpuAvailable = ($gpuOk -and $gpu.Count -gt 0) }
    $res.CpuAvg = & $avg $cpu
    $res.CpuPeak = & $peak $cpu
    $res.HotAvg = & $avg $hot
    $res.GpuAvg = & $avg $gpu
    $res.GpuPeak = & $peak $gpu
    $res.VramGB = [Math]::Round($vramMax, 1)
    $res.RamAvg = & $avg $ram
    $res.DiskAvg = & $avg $dsk
    $res.DiskQ = & $avg $dq
    $div = [Math]::Max(1, $samples)
    $topCpu = @()
    foreach ($k in ($procCpu.Keys | Sort-Object { -[double]$procCpu[$_] } | Select-Object -First 6)) {
        $topCpu += @{ Name = [string]$k; Pct = [Math]::Round([double]$procCpu[$k] / $div, 1) }
    }
    $res.TopCpu = $topCpu
    $topMem = @()
    foreach ($k in ($procMem.Keys | Sort-Object { -[double]$procMem[$_] } | Select-Object -First 5)) {
        $topMem += @{ Name = [string]$k; MB = [int]([double]$procMem[$k] / 1MB) }
    }
    $res.TopMem = $topMem
    $res.TopGpuName = ''
    $res.TopGpuPct = 0.0
    $best = 0.0
    foreach ($k in $gpuProc.Keys) {
        if ([double]$gpuProc[$k] -gt $best) {
            $best = [double]$gpuProc[$k]
            $res.TopGpuName = [string]$pidName[[int]$k]
        }
    }
    $res.TopGpuPct = [Math]::Round($best / $div, 1)
    return $res
}

function Get-WinSatScores {
    try {
        $w = Get-CimInstance Win32_WinSAT -ErrorAction Stop
        return @{
            Ok = ([int]$w.WinSATAssessmentState -eq 1)
            Cpu = [double]$w.CPUScore; Mem = [double]$w.MemoryScore; Gfx = [double]$w.GraphicsScore
            D3D = [double]$w.D3DScore; Disk = [double]$w.DiskScore; Level = [double]$w.WinSPRLevel
        }
    } catch { return @{ Ok = $false } }
}

function Invoke-WinSat {
    $res = @{ Cancelled = $false; Error = '' }
    try {
        $p = Start-Process -FilePath (Join-Path ([Environment]::SystemDirectory) 'winsat.exe') -ArgumentList 'formal' -WindowStyle Hidden -PassThru
        $sw = [System.Diagnostics.Stopwatch]::StartNew()
        while (-not $p.HasExited) {
            if ($script:Sync.Cancel) {
                try { $p.Kill() } catch {}
                $res.Cancelled = $true
                return $res
            }
            $script:Sync.Progress = '⟦WinsatElapsed⟧' + [int]$sw.Elapsed.TotalSeconds + '⟦SUsually24MinutesConnect⟧'
            Start-Sleep -Milliseconds 700
        }
    } catch { $res.Error = $_.Exception.Message }
    $res.Scores = Get-WinSatScores
    return $res
}

function Show-DiagRows($rows) {
    $lvG.Items.Clear()
    $cnt = @{ ok = 0; warn = 0; bad = 0; info = 0 }
    foreach ($r in @($rows)) {
        $it = New-Object System.Windows.Forms.ListViewItem([string]$r.Name)
        [void]$it.SubItems.Add([string]$r.Result)
        [void]$it.SubItems.Add([string]$r.Advice)
        switch ($r.State) {
            'ok'   { $it.ForeColor = $script:Pal.Ok }
            'warn' { $it.ForeColor = $script:Pal.Warn }
            'bad'  { $it.ForeColor = $script:Pal.Bad }
            default { $it.ForeColor = $script:Pal.Muted }
        }
        $cnt[[string]$r.State] = 1 + [int]$cnt[[string]$r.State]
        [void]$lvG.Items.Add($it)
    }
    $lblDiag.Text = '⟦Ok⟧' + $cnt['ok'] + '⟦Warnings⟧' + $cnt['warn'] + '⟦Issues⟧' + $cnt['bad']
    Write-Log ('⟦DiagnosticsFinished⟧' + $lblDiag.Text)
}

function Invoke-Diagnostics {
    Write-Log '⟦Diagnostics495⟧'
    Start-Bg -Title '⟦CheckingYourComputer⟧' -Work {
        param($Req)
        $Sync.Result = Get-DiagRows
    } -OnDone { Show-DiagRows $script:Sync.Result }
}
$btnDiag.Add_Click({ Invoke-Diagnostics })

# ==========================================================================
#  ДЕЙСТВИЯ ИНТЕРФЕЙСА (тяжёлое выполняется в фоне)
# ==========================================================================
function Invoke-Scan {
    $targets = @()
    foreach ($it in $lvC.Items) { $targets += $it.Tag; $it.SubItems[1].Text = '...' }
    Write-Log '⟦ScanningCleanupTargets⟧'
    Start-Bg -Title '⟦ScanningCleanupTargets498⟧' -Data @{ Targets = $targets } -Work {
        param($Req)
        $res = @{}
        foreach ($t in $Req.Targets) {
            if ($Sync.Cancel) { break }
            $Sync.Progress = '⟦Scanning⟧' + $t.Name
            $res[$t.Id] = [long](Get-CleanSize $t)
        }
        $Sync.Result = $res
    } -OnDone {
        $res = $script:Sync.Result
        $total = [long]0
        foreach ($it in $lvC.Items) {
            if ($res -and $res.ContainsKey($it.Tag.Id)) {
                $sz = [long]$res[$it.Tag.Id]
                $it.SubItems[1].Text = Format-Size $sz
                $it.Tag.Size = $sz
                if ($it.Checked) { $total += $sz }
            } else { $it.SubItems[1].Text = '—' }
        }
        $lblTotal.Text = '⟦SelectedSpaceToReclaim⟧' + (Format-Size $total)
        Write-Log ('⟦ScanFinishedSelectedForCleanup⟧' + (Format-Size $total))
        if ($script:ScanThenClean) {
            $script:ScanThenClean = $false
            if ($res) { Invoke-Clean }
        }
    }
}

function Invoke-Clean {
    $sel = @($lvC.Items | Where-Object { $_.Checked })
    if ($sel.Count -eq 0) { Show-Msg '⟦NothingSelected⟧'; return }
    $names = ($sel | ForEach-Object { '  • ' + $_.Text }) -join "`n"
    if (-not (Ask-Yes ("⟦TheFollowingItemsWillBePermanentlyPart1⟧$names⟦TheFollowingItemsWillBePermanentlyPart2⟧"))) { return }
    if (($sel | Where-Object { $_.Tag.Type -in 'Recycle','Events' }) -and -not (Ask-Yes '⟦ScopeWarning⟧')) { return }
    if (($sel | Where-Object { $_.Tag.Type -eq 'WinOld' }) -and -not (Ask-Yes '⟦DeletingWindowsOldPermanentlyRemovesThe⟧')) {
        foreach ($i in ($sel | Where-Object { $_.Tag.Type -eq 'WinOld' })) { $i.Checked = $false }
        $sel = @($sel | Where-Object { $_.Tag.Type -ne 'WinOld' })
    }
    if ($sel.Count -eq 0) { return }
    $targets = @()
    foreach ($it in $sel) { $targets += $it.Tag }
    Start-Bg -Title '⟦Cleaning⟧' -Data @{ Targets = $targets } -Work {
        param($Req)
        $after = @{}
        $freed = [long]0
        foreach ($t in $Req.Targets) {
            if ($Sync.Cancel) { break }
            $Sync.Progress = '⟦Cleaning506⟧' + $t.Name
            Write-Log ('⟦Cleanup⟧' + $t.Name)
            $before = [long](Get-CleanSize $t)
            if ($Sync.Cancel) { break }
            Clear-Target $t
            if ($Sync.Cancel) { break }
            $now = [long](Get-CleanSize $t)
            $d = [Math]::Max([long]0, [long]($before - $now))
            $freed += $d
            $after[$t.Id] = $now
            Write-Log ('⟦Reclaimed⟧' + (Format-Size $d))
        }
        $Sync.Result = @{ After = $after; Freed = $freed }
    } -OnDone {
        $r = $script:Sync.Result
        if (-not $r) { return }
        foreach ($it in $lvC.Items) {
            if ($r.After.ContainsKey($it.Tag.Id)) {
                $it.SubItems[1].Text = Format-Size $r.After[$it.Tag.Id]
                $it.Tag.Size = [long]$r.After[$it.Tag.Id]
            }
        }
        $lblTotal.Text = '⟦Reclaimed509⟧' + (Format-Size $r.Freed)
        Write-Log ('⟦TotalReclaimed⟧' + (Format-Size $r.Freed))
        Show-Msg ('⟦CleanupFinishedReclaimed⟧' + (Format-Size $r.Freed) + '.')
    }
}

function Refresh-Tweaks {
    $plain = @()
    foreach ($t in $script:Tweaks) { $plain += (ConvertTo-PlainTweak $t) }
    Start-Bg -Title '⟦ReadingCurrentSettings⟧' -Data @{ Tweaks = $plain } -Work {
        param($Req)
        $res = @{}
        $n = 0
        foreach ($t in $Req.Tweaks) {
            if ($Sync.Cancel) { break }
            $n++
            $Sync.Progress = '⟦CheckingSettings⟧' + $n + '⟦Of⟧' + $Req.Tweaks.Count
            $res[$t.Id] = [bool](Test-Tweak $t)
        }
        $Sync.Result = $res
    } -OnDone { Fill-Tweaks $script:Sync.Result; Complete-ProfileRequest }
}

function Fill-Tweaks($states) {
    $lvT.BeginUpdate()
    $lvT.Items.Clear()
    $script:origState = @{}
    foreach ($t in $script:Tweaks) {
        $st = $false
        if ($states -and $states.ContainsKey($t.Id)) { $st = [bool]$states[$t.Id] }
        $script:origState[$t.Id] = $st
        $it = New-Object System.Windows.Forms.ListViewItem($t.Name)
        [void]$it.SubItems.Add($t.Risk)
        [void]$it.SubItems.Add($t.Desc)
        $it.Tag = $t
        $it.Group = $groups[$t.Cat]
        $it.UseItemStyleForSubItems = $false
        if ($t.Risk -eq '⟦High⟧') { $it.SubItems[1].ForeColor = $script:Pal.Bad }
        elseif ($t.Risk -ne '⟦Low⟧') { $it.SubItems[1].ForeColor = $script:Pal.Warn }
        $it.Checked = $st
        [void]$lvT.Items.Add($it)
    }
    $lvT.EndUpdate()
    if ($script:HwProfile -or $script:MonProfile) { Update-Recommendations }
}

function Apply-Tweaks {
    $changes = @()
    foreach ($it in $lvT.Items) {
        if ($it.Checked -ne $script:origState[$it.Tag.Id]) { $changes += , @($it.Tag, $it.Checked) }
    }
    Invoke-ApplyChanges $changes
}

function Invoke-ApplyChanges($changes) {
    if ($changes.Count -eq 0) { Show-Msg '⟦NoChangesSelected⟧'; return }
    $shown = @($changes | ForEach-Object { $(if ($_[1]) { '  + ' } else { '⟦Restore⟧' }) + $_[0].Name })
    $lines = $shown -join "`n"
    if (-not (Ask-Yes ("⟦ChangesChangesCountNNLinesPart1⟧$($changes.Count)`n`n$lines⟦ChangesChangesCountNNLinesPart3⟧"))) { return }
    if (@($changes | Where-Object { $_[1] -and $_[0].Id -eq 'hiber' }).Count -and -not (Ask-Yes '⟦ConfirmHibernation⟧')) { return }
    try { $journal = Read-TweakJournal }
    catch {
        Write-Log ('⟦Error⟧' + $_.Exception.Message)
        Show-Msg '⟦JournalMismatch⟧' 'Error'
        return
    }
    if ($journal.Pending) { Show-Msg '⟦UndoPending⟧' 'Warning'; return }
    if (@($changes | Where-Object { -not $_[1] -and -not $journal.Baseline.ContainsKey($_[0].Id) }).Count -and -not (Ask-Yes '⟦ConfirmLegacy⟧')) { return }
    $risky = @($changes | Where-Object { $_[1] -and $_[0].Risk -eq '⟦High⟧' })
    if ($risky.Count -gt 0) {
        $rn = ($risky | ForEach-Object { '  • ' + $_[0].Name }) -join "`n"
        if (-not (Ask-Yes ("⟦TheseHighRiskSettingsReduceSystemPart1⟧$rn⟦TheseHighRiskSettingsReduceSystemPart2⟧"))) { return }
    }
    $list = @()
    foreach ($c in $changes) {
        $list += @{ T = (ConvertTo-PlainTweak $c[0]); Enable = [bool]$c[1]; Name = [string]$c[0].Name; Explorer = [bool]$c[0].Explorer; Reboot = [bool]$c[0].Reboot }
    }
    # этап 1: точка восстановления (в фоне, с проверкой результата)
    Start-Bg -Title '⟦CreatingARestorePoint⟧' -Data @{ Changes=$list; Desc = ('⟦Winoptimizer520⟧' + (Get-Date -Format 'yyyy-MM-dd HH:mm')) } -Work {
        param($Req)
        $Sync.Result = @{ Ready = [bool](New-RestorePoint $Req.Desc); Changes = $Req.Changes }
    } -OnDone {
        $ok = $script:Sync.Result.Ready
        if (-not $ok) {
            if (-not (Ask-Yes '⟦CouldNotCreateARestorePoint521⟧')) { return }
        }
        Start-ApplyStage2 $script:Sync.Result.Changes
    }
}

function Start-ApplyStage2($changes) {
    Start-Bg -Title '⟦ApplyingSettings⟧' -Data @{ Changes = $changes } -Work {
        param($Req)
        Invoke-TweakBatch $Req.Changes $null $false
        $Sync.Result = @{ Reboot = @($Req.Changes | Where-Object Reboot | ForEach-Object Name) }
    } -OnDone {
        $r = $script:Sync.Result
        Refresh-Tweaks
        $msg = '⟦ChangesAppliedSeeTheLogFor⟧'
        if ($r.Reboot.Count -gt 0) { $msg += "⟦NNrestartToFinishApplyingN⟧" + (($r.Reboot | ForEach-Object { '  • ' + $_ }) -join "`n") }
        else { $msg += '⟦SomeChangesTakeEffectAfterSigning⟧' }
        Show-Msg $msg
    }
}

function Scan-Apps {
    Write-Log '⟦LookingForInstalledApps⟧'
    Start-Bg -Title '⟦ScanningInstalledApps⟧' -Work {
        param($Req)
        $Sync.Result = @(Get-InstalledAppNames)
    } -OnDone {
        $names = @($script:Sync.Result | Where-Object { $null -ne $_ })
        $lvA.Items.Clear()
        foreach ($a in $AppList) {
            $inst = ($names -contains $a[0])
            $it = New-Object System.Windows.Forms.ListViewItem($a[1])
            [void]$it.SubItems.Add($(if ($inst) { '⟦Installed⟧' } else { '⟦Absent⟧' }))
            [void]$it.SubItems.Add($a[0])
            $it.Tag = [pscustomobject]@{ Pkg = $a[0]; Installed = $inst }
            $it.Checked = $false
            if (-not $inst) { $it.ForeColor = $script:Pal.Muted }
            [void]$lvA.Items.Add($it)
        }
        Write-Log ('⟦MatchingAppsInstalled⟧' + @($lvA.Items | Where-Object { $_.Tag.Installed }).Count)
    }
}

function Remove-Apps {
    $sel = @($lvA.Items | Where-Object { $_.Checked -and $_.Tag.Installed })
    if ($sel.Count -eq 0) { Show-Msg '⟦SelectInstalledAppsAfterScanning⟧'; return }
    $names = ($sel | ForEach-Object { '  • ' + $_.Text }) -join "`n"
    if (-not (Ask-Yes ("⟦RemoveTheseAppsForAllUsersPart1⟧$names⟦RemoveTheseAppsForAllUsersPart2⟧"))) { return }
    if (-not (Ask-Yes '⟦DataLossApps⟧')) { return }
    $pk = @()
    foreach ($it in $sel) { $pk += , @($it.Tag.Pkg, $it.Text) }
    Start-Bg -Title '⟦RemovingApps⟧' -Data @{ Apps = $pk } -Work {
        param($Req)
        $Sync.Progress = '⟦CreatingARestorePoint⟧'
        if (-not (New-RestorePoint '⟦WinoptimizerRemoveApps⟧')) { throw '⟦RemovalCanceledBecauseNoRestorePoint⟧' }
        foreach ($a in $Req.Apps) {
            if ($Sync.Cancel) { break }
            $Sync.Progress = '⟦Removing⟧' + $a[1]
            Write-Log ('⟦Removing⟧' + $a[1])
            Remove-AppByName $a[0]
            Write-Log ('⟦Removed⟧' + $a[1])
        }
    } -OnDone {
        Scan-Apps
        Show-Msg '⟦AppRemovalFinished⟧'
    }
}

function Invoke-LargeSearch {
    $root = $txtLf.Text.Trim()
    if (-not [WinOptimizer.FileSearch]::CanScan($root,$script:ProtectedRoots)) { Show-Msg '⟦UnsupportedFolder⟧' 'Warning'; return }
    $lvL.Items.Clear()
    $lblLfStat.Text = ''
    Write-Log ('⟦LargeFileSearch⟧' + $root)
    Start-Bg -Title '⟦SearchingForLargeFiles⟧' -Data @{ Root = $root; Min = [long]($nudLf.Value * 1MB) } -Work {
        param($Req)
        $Sync.Result = Find-Files $Req.Root $Req.Min 500
    } -OnDone {
        $top = @($script:Sync.Result | Where-Object { $null -ne $_ })
        $lvL.BeginUpdate()
        foreach ($f in $top) {
            $it = New-Object System.Windows.Forms.ListViewItem((Format-Size $f.Length))
            [void]$it.SubItems.Add($f.LastWriteTime.ToString('yyyy-MM-dd HH:mm'))
            [void]$it.SubItems.Add($f.FullName)
            $it.Tag = @{ Path = $f.FullName; Length = $f.Length; Entry = $f }
            [void]$lvL.Items.Add($it)
        }
        $lvL.EndUpdate()
        $lblLfStat.Text = '⟦FilesShown⟧' + $top.Count + ' / ' + $script:Sync.Matched + '⟦SkippedFolders⟧' + $script:Sync.Skipped
        Write-Log ('⟦LargeFilesShown⟧' + $top.Count)
    }
}

function Remove-LargeSelected([switch]$Permanent) {
    $sel = @($lvL.Items | Where-Object { $_.Checked })
    if ($sel.Count -eq 0) { Show-Msg '⟦CheckTheFilesToInclude⟧'; return }
    $bad = @($sel | Where-Object { Test-Protected $_.Tag.Path })
    $sel = @($sel | Where-Object { -not (Test-Protected $_.Tag.Path) })
    if ($bad.Count -gt 0) { Write-Log ('⟦ProtectedFilesSkipped⟧' + $bad.Count) }
    if ($sel.Count -eq 0) { return }
    Start-FileRemoval $sel $false $Permanent.IsPresent
}

function Clear-DuplicateResults {
    $clock=[Diagnostics.Stopwatch]::StartNew()
    $script:FillingDuplicates=$true
    $lvD.BeginUpdate()
    try {
        $lvD.Items.Clear()
        $lvD.Groups.Clear()
    } finally {
        try { $lvD.EndUpdate() } finally { $script:FillingDuplicates=$false }
    }
    if ($UiTest) { Write-Log "QA clearMs=$($clock.ElapsedMilliseconds)" }
}

function Invoke-DupSearch {
    $root = $txtDup.Text.Trim()
    if (-not [WinOptimizer.FileSearch]::CanScan($root,$script:ProtectedRoots)) { Show-Msg '⟦UnsupportedFolder⟧' 'Warning'; return }
    Clear-DuplicateResults
    $lblDupStat.Text = ''
    Write-Log ('⟦DuplicateSearch⟧' + $root)
    Start-Bg -Title '⟦SearchingForDuplicates⟧' -Data @{ Root = $root; Min = [long]($nudDup.Value * 1MB) } -Work {
        param($Req)
        $Sync.Result = @(Find-DuplicateGroups $Req.Root $Req.Min)
    } -OnDone {
        $script:DupRender = @{
            Groups=$script:Sync.Result; Index=0; Row=0; Wasted=0L
            Clock=[Diagnostics.Stopwatch]::StartNew(); Peak=0L; Ticks=0
        }
        Set-BusyUi $true '⟦DisplayGroups⟧'
        $script:dupTimer.Start()
    }
}

# Updating attached group headers recreates the native ListView on .NET
# Framework. Detach just the groups. Their rows stay in the same list with
# the same check states, selection, tags and group membership.
function Update-DuplicateCaptions($list) {
    $pattern=Get-UiText '⟦Group01Copies2EachPart1⟧{0}: {1}⟦Group01Copies2EachPart3⟧{2}⟦Group01Copies2EachPart4⟧'
    $sizes=@{}
    $groups = [Windows.Forms.ListViewGroup[]]@($list.Groups)
    if (-not $groups.Length) { return }
    $clock = [Diagnostics.Stopwatch]::StartNew()
    $list.BeginUpdate()
    try {
        $list.Groups.Clear()
        $number = 0
        foreach ($group in $groups) {
            $number++
            $length=$group.Items[0].Tag.Length
            if (!$sizes.ContainsKey($length)) { $sizes[$length]=Get-UiText (Format-Size $length) }
            $sizeText=$sizes[$length]
            foreach ($member in $group.Items) {
                if ($member.SubItems[1].Text -cne $sizeText) { $member.SubItems[1].Text = $sizeText }
            }
            $group.Header = $pattern -f $number,$group.Items.Count,$sizeText
        }
    } finally {
        try { $list.Groups.AddRange($groups) } finally { $list.EndUpdate() }
    }
    if ($UiTest) { $script:LastGroupTranslationMs=$clock.ElapsedMilliseconds }
}

function Step-DuplicateDisplay {
    $state = $script:DupRender
    if (-not $state) { return }
    $slice = [Diagnostics.Stopwatch]::StartNew()
    $state.Ticks++
    $script:FillingDuplicates = $true
    $lvD.BeginUpdate()
    try {
        $added = 0
        while (-not $script:Sync.Cancel -and $state.Index -lt $state.Groups.Count) {
            $d = $state.Groups[$state.Index]
            $gid = $state.Index + 1
            if ($state.Row -eq 0) {
                $size = [long]$d.Files[0].Length
                $state.Wasted += $size * ($d.Files.Count - 1)
                $state.Size = Format-Size $size
                $state.SizeText = Get-UiText $state.Size
                $hdr = '⟦Group01Copies2EachPart1⟧{0}: {1}⟦Group01Copies2EachPart3⟧{2}⟦Group01Copies2EachPart4⟧' -f $gid,$d.Files.Count,$state.Size
                $state.Group = [Windows.Forms.ListViewGroup]::new(('g' + $gid),$hdr)
                Update-Caption $state.Group Header
                [void]$lvD.Groups.Add($state.Group)
            }
            $f = $d.Files[$state.Row]
            $it = [Windows.Forms.ListViewItem]::new($f.Name)
            [void]$it.SubItems.Add($state.SizeText)
            [void]$it.SubItems.Add($f.LastWriteTime.ToString('yyyy-MM-dd HH:mm'))
            [void]$it.SubItems.Add($f.DirectoryName)
            $it.Tag = @{ Path=$f.FullName; Length=$f.Length; GroupId=$gid; Entry=$f; Hash=$d.Hash; Keep=($state.Row -eq 0) }
            $it.Group = $state.Group
            $it.Checked = $state.Row -gt 0
            [void]$lvD.Items.Add($it)
            $state.Row++
            if ($state.Row -eq $d.Files.Count) { $state.Index++; $state.Row=0 }
            $added++
            if ($added -ge 48 -or $slice.ElapsedMilliseconds -ge 16) { break }
        }
    } finally {
        try { $lvD.EndUpdate() } finally { $script:FillingDuplicates = $false }
    }
    $state.Peak = [Math]::Max([long]$state.Peak,$slice.ElapsedMilliseconds)
    $script:lblStatus.Text = '⟦DisplayGroups⟧' + $state.Index + '⟦Of⟧' + $state.Groups.Count
    if (-not $script:Sync.Cancel -and $state.Index -lt $state.Groups.Count) { return }
    $script:dupTimer.Stop()
    $script:DupRender = $null
    if ($script:Sync.Cancel) {
        Clear-DuplicateResults
        Write-Log '⟦Cancelled⟧'
    } else {
        $script:Sync.DupRenderMs = $state.Clock.ElapsedMilliseconds
        $script:Sync.DupPeakMs = $state.Peak
        $script:Sync.DupTicks = $state.Ticks
        $lblDupStat.Text = '⟦DuplicateGroups⟧' + $state.Index + '⟦Reclaimable⟧' + (Format-Size $state.Wasted)
        Write-Log ('⟦Duplicates⟧' + $lblDupStat.Text)
        Play-Sound 'done'
    }
    Set-BusyUi $false ''
    Complete-UiQueue
}

function Remove-DupSelected([switch]$Permanent) {
    $items = @($lvD.Items)
    if ($items.Count -eq 0) { return }
    $todo = New-Object System.Collections.Generic.List[object]
    $skipped = 0
    foreach ($grp in ($items | Group-Object -Property { $_.Tag.GroupId })) {
        $checked = @($grp.Group | Where-Object { $_.Checked })
        if ($checked.Count -eq 0) { continue }
        if ($checked.Count -eq $grp.Count) { $skipped++; continue }   # нельзя удалять все копии
        $retained = $grp.Group | Where-Object { -not $_.Checked } | Select-Object -First 1
        if (-not $retained -or (Test-Protected $retained.Tag.Path)) { $skipped++; continue }
        foreach ($c in $checked) {
            $c.Tag.Retained = $retained.Tag.Entry
            if (Test-Protected $c.Tag.Path) { continue }
            $todo.Add($c)
        }
    }
    if ($skipped -gt 0) { Write-Log ('⟦GroupsSkippedBecauseEveryCopyWas⟧' + $skipped + '⟦KeepAtLeastOneCopy⟧') }
    if ($todo.Count -eq 0) { Show-Msg '⟦NothingToRemoveLeaveAtLeast⟧'; return }
    Start-FileRemoval $todo $true $Permanent.IsPresent
}

function Start-FileRemoval($selection, [bool]$duplicates, [bool]$permanent) {
    $sum = [long]0
    $rows = foreach ($item in $selection) {
        $sum += [long]$item.Tag.Length
        $item.Tag
    }
    $summary = [string]$selection.Count + ' (' + (Get-UiText (Format-Size $sum)) + ')'
    if ($permanent) {
        $message=(Get-UiText '⟦DeleteWarning⟧')+$summary+"`r`n`r`n"+(@($rows | ForEach-Object Path) -join "`r`n")
        if ((Show-OptimizerDialog $message 'Permanent') -ne 'Yes') { return }
        $title='⟦DeletingFiles⟧'
    } else {
        if (-not (Ask-Yes ('⟦SendFilesToTheRecycleBin⟧'+$summary+"?`r`n`r`n"+'⟦SpaceAfterEmptying⟧'))) { return }
        $title='⟦MovingFilesToTheRecycleBin⟧'
    }
    Start-Bg -Title $title -Data @{ Rows = @($rows); Duplicates = $duplicates; Permanent=$permanent } -Work {
        param($Req)
        $blocked=@{}
        $done = @{}
        $failed = 0
        foreach ($row in $Req.Rows) {
            if ($Sync.Cancel) { break }
            if ($Req.Duplicates -and $blocked[$row.GroupId]) { $failed++; continue }
            $Sync.Progress = $(if ($Req.Permanent) {'⟦DeletingFiles⟧'} else {'⟦Recycling⟧'}) + $row.Path
            try {
                if ($Req.Duplicates -and (!$row.Retained -or !$row.Hash)) { throw '⟦CopiesChanged⟧' }
                [WinOptimizer.FileSearch]::Remove($row.Entry,$row.Retained,$row.Hash,$script:ProtectedRoots,$Sync,$Req.Permanent)
                $done[$row.Path] = $true
            } catch {
                if ($Sync.Cancel -and $_.Exception.GetBaseException() -is [OperationCanceledException]) { break }
                $failed++
                if ($Req.Duplicates) { $blocked[$row.GroupId]=$true }
                Write-Log ($(if ($Req.Permanent) {'⟦DeleteFailed⟧'} else {'⟦CouldNotRecycle⟧'}) + $row.Path + ': ' + $_.Exception.GetBaseException().Message)
            }
        }
        $Sync.Result = @{ Done = $done; Failed = $failed; Duplicates = $Req.Duplicates; Permanent=$Req.Permanent }
    } -OnDone {
        $result = $script:Sync.Result
        $list = if ($result.Duplicates) { $lvD } else { $lvL }
        $list.BeginUpdate()
        try {
            foreach ($item in @($list.Items)) {
                if ($result.Done.ContainsKey($item.Tag.Path)) { $list.Items.Remove($item) }
            }
            if ($result.Duplicates) {
                $remaining = [long]0
                $number = 0
                foreach ($group in @($lvD.Groups)) {
                    if ($group.Items.Count -lt 2) {
                        if ($group.Items.Count) { $lvD.Items.Remove($group.Items[0]) }
                        $lvD.Groups.Remove($group)
                        continue
                    }
                    $number++
                    $group.Items[0].Tag.Keep = $true
                    $size = $group.Items[0].Tag.Length
                    $remaining += $size * ($group.Items.Count - 1)
                }
                Update-DuplicateCaptions $lvD
                $lblDupStat.Text = '⟦DuplicateGroups⟧' + $number + '⟦Reclaimable⟧' + (Format-Size $remaining)
            } else { $lblLfStat.Text = '⟦FilesShown⟧' + $lvL.Items.Count }
        } finally { $list.EndUpdate() }
        Write-Log ($(if ($result.Permanent) {'⟦DeletedPermanently⟧'} else {'⟦FilesRecycled⟧'}) + $result.Done.Count)
        if ($result.Failed) { Show-Msg ('⟦SkippedFiles⟧' + $result.Failed) 'Warning' }
    }
}

function Refresh-Home {
    Start-Bg -Silent -Title '⟦RefreshingOverview⟧' -Work {
        param($Req)
        $r = @{}
        try {
            $memory=[Microsoft.VisualBasic.Devices.ComputerInfo]::new()
            $r.TotalKB=$memory.TotalPhysicalMemory/1KB
            $r.FreeKB=$memory.AvailablePhysicalMemory/1KB
            $r.Boot=(Get-Date).AddMilliseconds(-[double][Native.Win]::GetTickCount64())
            $info=Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion'
            $r.Build=$info.CurrentBuildNumber
            $r.OS=$info.ProductName
            if ([int]$r.Build -ge 22000) { $r.OS=$r.OS -replace 'Windows 10','Windows 11' }
            $dk=[IO.DriveInfo]::new($env:SystemDrive)
            $r.DSize=$dk.TotalSize
            $r.DFree=$dk.AvailableFreeSpace
        } catch { $r.Error = $_.Exception.Message }
        $Sync.Result = $r
    } -OnDone {
        $r = $script:Sync.Result
        if (-not $r -or $r.Error -or -not $r.TotalKB -or -not $r.DSize) { return }
        $tot = $r.TotalKB * 1KB
        $used = $tot - ($r.FreeKB * 1KB)
        $pRam = 100 * $used / $tot
        $valRam.Text = (Format-Size $used) + '⟦Of⟧' + (Format-Size $tot)
        $subRam.Text = ('{0:N0}⟦0N0Used1FreePart2⟧{1}⟦0N0Used1FreePart3⟧' -f $pRam, (Format-Size ($r.FreeKB * 1KB)))
        Set-Meter $mRam $pRam
        $dUsed = $r.DSize - $r.DFree
        $pDisk = 100 * $dUsed / $r.DSize
        $valDisk.Text = (Format-Size $dUsed) + '⟦Of⟧' + (Format-Size $r.DSize)
        $subDisk.Text = ('{0:N0}⟦0N0Used1FreePart2⟧{1}⟦0N0Used1FreePart3⟧' -f $pDisk, (Format-Size $r.DFree))
        Set-Meter $mDisk $pDisk
        $up = (Get-Date) - $r.Boot
        $valUp.Text = ('{0}⟦0D1H2MPart2⟧{1}⟦0D1H2MPart3⟧{2}⟦0D1H2MPart4⟧' -f $up.Days, $up.Hours, $up.Minutes)
        $subUp.Text = $r.OS + '⟦Build567⟧' + $r.Build
        Update-HomeLayout
    }
}
function Start-RestorePointBg([string]$desc) {
    Start-Bg -Title '⟦CreatingARestorePoint⟧' -Data @{ Desc = $desc } -Work {
        param($Req)
        $Sync.Result = [bool](New-RestorePoint $Req.Desc)
    } -OnDone {
        if ([bool]$script:Sync.Result) { Show-Msg '⟦RestorePointCreated⟧' }
        else { Show-Msg '⟦CouldNotCreateARestorePoint569⟧' 'Warning' }
    }
}

# ==========================================================================
#  ТЕМЫ ОФОРМЛЕНИЯ (светлая / тёмная) и настройки программы
# ==========================================================================
function Set-Setting([string]$key, [string]$value) {
    try {
        $lines = @()
        if (Test-Path -LiteralPath $script:SettingsFile) {
            foreach ($l in (Get-Content -LiteralPath $script:SettingsFile)) {
                if (($l -split '=', 2)[0].Trim() -ne $key) { $lines += $l }
            }
        }
        $lines += ($key + '=' + $value)
        $temporary = $script:SettingsFile + '.' + [guid]::NewGuid().ToString('N')
        try {
            [IO.File]::WriteAllLines($temporary,[string[]]$lines,[Text.Encoding]::UTF8)
            if ([IO.File]::Exists($script:SettingsFile)) {
                [IO.File]::Replace($temporary,$script:SettingsFile,[System.Management.Automation.Language.NullString]::Value)
            } else { [IO.File]::Move($temporary,$script:SettingsFile) }
        } finally { if ([IO.File]::Exists($temporary)) { [IO.File]::Delete($temporary) } }
    } catch { Write-Log $_.Exception.Message; throw }
}
function Get-SystemTheme {
    $v = Get-Reg 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize' 'AppsUseLightTheme'
    if ($null -ne $v -and [int]$v -eq 0) { return 'dark' }
    return 'light'
}

function Convert-One($c, $map) {
    if ($c -is [System.Windows.Forms.Button]) { Set-BtnTheme $c; return }
    if ($c -is [System.Windows.Forms.TextBox]) {
        if ($c -eq $script:txtLog) { $c.BackColor = $script:Pal.LogBack }
        elseif ($c -eq $script:tips) { $c.BackColor = $script:Pal.Card }
        else { $c.BackColor = $script:Pal.Input }
        $c.ForeColor = $script:Pal.Text
        return
    }
    if ($c -is [System.Windows.Forms.NumericUpDown]) {
        $c.BackColor = $script:Pal.Input
        $c.ForeColor = $script:Pal.Text
        return
    }
    if ($c -is [System.Windows.Forms.ProgressBar]) { return }
    $k = [int]$c.BackColor.ToArgb()
    if ($map.ContainsKey($k)) { $c.BackColor = $map[$k] }
    $k = [int]$c.ForeColor.ToArgb()
    if ($map.ContainsKey($k)) { $c.ForeColor = $map[$k] }
    if ($c -is [System.Windows.Forms.ListView] -and $c.Items.Count -le 3000) {
        foreach ($it in $c.Items) {
            $k = [int]$it.ForeColor.ToArgb()
            if ($map.ContainsKey($k)) { $it.ForeColor = $map[$k] }
            if (-not $it.UseItemStyleForSubItems) {
                foreach ($si in $it.SubItems) {
                    $k = [int]$si.ForeColor.ToArgb()
                    if ($map.ContainsKey($k)) { $si.ForeColor = $map[$k] }
                }
            }
        }
    }
    $c.Invalidate()
}

function Convert-Tree($parent, $map) {
    foreach ($c in $parent.Controls) {
        if ($c -eq $script:side) { continue }
        Convert-One $c $map
        if ($c.Controls.Count -gt 0) { Convert-Tree $c $map }
    }
}

# тёмные заголовки списков, полосы прокрутки и заголовок окна (Windows 10 1809+ / Windows 11)
function Set-NativeTheme {
    try {
        $dark = ($script:ThemeName -eq 'dark')
        foreach ($ctl in @($script:lvC, $script:lvT, $script:lvA, $script:lvS, $script:lvL, $script:lvD, $script:lvG, $script:txtLog, $script:tips)) {
            if ($ctl -and $ctl.IsHandleCreated) {
                # тёмные заголовки/полосы прокрутки; для светлой темы возвращаем стандартный вид (null, null)
                if ($dark) { [void][Native.Win]::SetWindowTheme($ctl.Handle, 'DarkMode_Explorer', $null) }
                else { [void][Native.Win]::SetWindowTheme($ctl.Handle, $null, $null) }
            }
        }
        if ($script:form.IsHandleCreated) {
            if ($dark) { $v = 1 } else { $v = 0 }
            $rc = [Native.Win]::DwmSetWindowAttribute($script:form.Handle, 20, [ref]$v, 4)
            if ($rc -ne 0) { [void][Native.Win]::DwmSetWindowAttribute($script:form.Handle, 19, [ref]$v, 4) }
        }
    } catch {}
}
function Apply-Theme([string]$name) {
    if (-not $script:Themes.ContainsKey($name)) { return }
    $keys = @('Back', 'Card', 'Line', 'Text', 'Muted', 'Track', 'LogBack', 'Ok', 'Warn', 'Bad', 'Accent')
    $old = @{}
    foreach ($k in $keys) { $old[$k] = $script:Pal[$k] }
    foreach ($k in $script:Themes[$name].Keys) { $script:Pal[$k] = $script:Themes[$name][$k] }
    $script:ThemeName = $name
    $map = @{}
    foreach ($k in $keys) { $map[[int]$old[$k].ToArgb()] = $script:Pal[$k] }
    $map[[int][System.Drawing.SystemColors]::ControlText.ToArgb()] = $script:Pal.Text
    $hasH = $script:form.IsHandleCreated
    if ($hasH) { [void][Native.Win]::SendMessage($script:form.Handle, 11, [IntPtr]0, [IntPtr]::Zero) }   # заморозить перерисовку
    try {
        $script:form.SuspendLayout()
        $script:form.BackColor = $script:Pal.Back
        Convert-Tree $script:form $map
        # боковое меню всегда тёмное, но подстраивается под тему
        foreach ($c in @($script:side, $script:menu, $script:brand, $script:brandPic, $script:brandTitle, $script:brandSub, $script:verBar, $script:verLbl, $script:byLbl)) {
            $c.BackColor = $script:Pal.SideBack
        }
        $script:brandTitle.ForeColor = $script:Pal.Text
        $script:brandSub.ForeColor = $script:Pal.Muted
        $script:verLbl.ForeColor = $script:Pal.Muted
        $script:byLbl.ForeColor = (Blend-Color $script:Pal.Muted $script:Pal.Accent 0.55)
        $script:hdr.BackColor = $script:Pal.Back
        $script:form.ResumeLayout($true)
    } finally {
        if ($hasH) { [void][Native.Win]::SendMessage($script:form.Handle, 11, [IntPtr]1, [IntPtr]::Zero) }
    }
    Set-NativeTheme
    $script:form.Invalidate($true)
    $script:menu.Invalidate()
}
# смена темы: снимок окна плавно растворяется поверх нового оформления
function Set-ThemeMode([string]$name) {
    if (-not $script:Themes.ContainsKey($name)) { return }
    if ($name -eq $script:ThemeName) { Set-SwitchState $script:themeSwitch ($name -eq 'dark'); return }
    $snap = $null
    if ($script:FxAnim -and $script:UiReady) { $snap = New-ScreenSnap $script:form }
    if ($snap) { Start-Fade $script:form $snap 230 $true }
    Apply-Theme $name
    Set-SwitchState $script:themeSwitch ($name -eq 'dark')
    Set-Setting 'theme' $name
    $script:form.Update()
    if ($script:Fade) { $script:Fade.Hold = $false }
    if ($name -eq 'dark') { Write-Log '⟦ThemeDark⟧' } else { Write-Log '⟦ThemeLight⟧' }
}

function Set-FxAnim([bool]$on) {
    $script:FxAnim = $on
    if ($on) { Set-Setting 'anim' '1'; Write-Log '⟦AnimationsEnabled⟧' } else { Set-Setting 'anim' '0'; Write-Log '⟦AnimationsDisabled⟧' }
}

function Set-FxSound([bool]$on) {
    $script:FxSound = $on
    if ($on) { Set-Setting 'sound' '1'; Write-Log '⟦SoundEnabled⟧'; Play-Sound 'select' } else { Set-Setting 'sound' '0'; Write-Log '⟦SoundDisabled⟧' }
}
# ==========================================================================
#  СТРАНИЦА «АНАЛИЗ ПК»: характеристики, замеры, подбор настроек
# ==========================================================================
$script:HwProfile = $null
$script:MonProfile = $null
$script:SatScores = $null

$pgAn = New-Page '⟦PcAnalysis⟧' '⟦InspectHardwareMeasureSystemUsageDuring⟧'
$lvH = New-List $false
Add-Col $lvH '⟦Metric⟧' 240
Add-Col $lvH '⟦Value⟧' 430
Add-Col $lvH '⟦Assessment⟧' 420
$lvR = New-List $true
Add-Col $lvR '⟦RecommendedSetting⟧' 470
Add-Col $lvR '⟦Reason⟧' 560

$barAn1 = New-TopBar
$barAn2 = New-TopBar
$btnAnRun = New-Btn '⟦AnalyzePc⟧' 190 'primary'
$btnAnMon = New-Btn '⟦MonitorGame⟧' 180 'default'
$lblAnSec = New-Lbl '⟦Seconds⟧'
$nudAn = New-Object System.Windows.Forms.NumericUpDown
$nudAn.Minimum = 15
$nudAn.Maximum = 600
$nudAn.Value = 60
$nudAn.Width = 70
$nudAn.Margin = New-Object System.Windows.Forms.Padding(2, 9, 12, 0)
$btnAnSat = New-Btn '⟦RunWinsat24Min⟧' 210 'default'
$btnAnApply = New-Btn '⟦ApplyRecommendations⟧' 230 'primary'
$lblAnHint = New-Lbl '⟦StartYourGameSwitchHereSelect⟧'
$barAn1.Controls.AddRange(@($btnAnRun, $btnAnMon, $lblAnSec, $nudAn, $btnAnSat))
$barAn2.Controls.AddRange(@($btnAnApply, $lblAnHint))

function New-AnLabel([string]$text) {
    $l = New-Object System.Windows.Forms.Label
    $l.Dock = 'Fill'
    $l.Text = $text
    $l.TextAlign = 'MiddleLeft'
    $l.BackColor = [System.Drawing.Color]::Transparent
    $l.ForeColor = $script:Pal.Text
    $l.Font = New-Object System.Drawing.Font('Segoe UI Semibold', 10.5)
    return $l
}
$lblAn1 = New-AnLabel '⟦HardwareAndMeasurements⟧'
$lblAn2 = New-AnLabel '⟦RecommendedSettingsClearAnyYouDo⟧'
$tlpAn = New-Object System.Windows.Forms.TableLayoutPanel
$tlpAn.Dock = 'Fill'
$tlpAn.ColumnCount = 1
$tlpAn.RowCount = 4
[void]$tlpAn.ColumnStyles.Add((New-Object System.Windows.Forms.ColumnStyle('Percent', 100)))
[void]$tlpAn.RowStyles.Add((New-Object System.Windows.Forms.RowStyle('Absolute', 30)))
[void]$tlpAn.RowStyles.Add((New-Object System.Windows.Forms.RowStyle('Percent', 52)))
[void]$tlpAn.RowStyles.Add((New-Object System.Windows.Forms.RowStyle('Absolute', 36)))
[void]$tlpAn.RowStyles.Add((New-Object System.Windows.Forms.RowStyle('Percent', 48)))
$tlpAn.Controls.Add($lblAn1, 0, 0)
$tlpAn.Controls.Add($lvH, 0, 1)
$tlpAn.Controls.Add($lblAn2, 0, 2)
$tlpAn.Controls.Add($lvR, 0, 3)
$pgAn.Controls.Add($tlpAn)
$pgAn.Controls.Add($barAn2)
$pgAn.Controls.Add($barAn1)

function Add-HwRow([string]$name, [string]$value, [string]$note, [string]$state) {
    $it = New-Object System.Windows.Forms.ListViewItem($name)
    [void]$it.SubItems.Add($value)
    [void]$it.SubItems.Add($note)
    $it.UseItemStyleForSubItems = $false
    switch ($state) {
        'ok'   { $c = $script:Pal.Ok }
        'warn' { $c = $script:Pal.Warn }
        'bad'  { $c = $script:Pal.Bad }
        'head' { $c = $script:Pal.Accent }
        default { $c = $script:Pal.Muted }
    }
    if ($state -eq 'head') {
        foreach ($si in $it.SubItems) { $si.ForeColor = $c }
    } else {
        $it.SubItems[0].ForeColor = $script:Pal.Text
        $it.SubItems[1].ForeColor = $script:Pal.Text
        $it.SubItems[2].ForeColor = $c
    }
    [void]$lvH.Items.Add($it)
}

function Get-Bottleneck($m) {
    $cpuBusy = ([double]$m.CpuAvg -ge 80) -or ([double]$m.HotAvg -ge 92)
    $gpuBusy = ($m.GpuAvailable -and ([double]$m.GpuAvg -ge 85))
    $out = @{ State = 'info'; Text = '' }
    if (-not $m.GpuAvailable) {
        $out.Text = '⟦GpuUsageUnavailableCheckYourWindows⟧'
        if ($cpuBusy) { $out.State = 'warn'; $out.Text += '⟦HighCpuUsageMayLimitPerformance⟧' }
    } elseif ($gpuBusy -and -not $cpuBusy) {
        $out.State = 'ok'
        $out.Text = '⟦GpuUsageIsNearCapacityLower⟧'
    } elseif ($cpuBusy -and -not $gpuBusy) {
        $out.State = 'bad'
        $out.Text = '⟦CpuOrBackgroundTasksMayLimit⟧'
    } elseif ($cpuBusy -and $gpuBusy) {
        $out.State = 'warn'
        $out.Text = '⟦BothCpuAndGpuUsageAre⟧'
    } else {
        $out.State = 'ok'
        $out.Text = '⟦HardwareUsageIsLowCheckWhether⟧'
    }
    if ([double]$m.RamAvg -ge 90) { $out.State = 'bad'; $out.Text += '⟦MemoryIsNearlyFullCloseUnused⟧' }
    if ([double]$m.DiskAvg -ge 90) { $out.State = 'bad'; $out.Text += '⟦DiskActivityIsNearCapacityAnd⟧' }
    # фоновые процессы: всё, кроме самого нагруженного для GPU приложения
    $bg = 0.0
    foreach ($p in @($m.TopCpu)) { if ($p.Name -ne $m.TopGpuName) { $bg += [double]$p.Pct } }
    if ($bg -ge 12.0) { $out.Text += ('⟦BackgroundProcessesUseAbout⟧' + [int]$bg + '⟦Cpu⟧'); if ($out.State -eq 'ok') { $out.State = 'warn' } }
    return $out
}

function Render-Analysis {
    $hw = $script:HwProfile
    $m = $script:MonProfile
    $sat = $script:SatScores
    $lvH.BeginUpdate()
    $lvH.Items.Clear()
    if ($hw) {
        Add-HwRow '⟦Computer⟧' '' '' 'head'
        if ($hw.IsLaptop) { $t = '⟦Laptop⟧' } else { $t = '⟦Desktop⟧' }
        if ($hw.Model) { $t = $t + ', ' + $hw.Model }
        if ($hw.IsLaptop) { Add-HwRow '⟦ComputerType⟧' $t '⟦PerformancePowerPlansAndDisablingPower⟧' 'info' }
        else { Add-HwRow '⟦ComputerType⟧' $t '' 'info' }
        $cores = [int]$hw.Cores
        $cv = ([string]$hw.CpuName) + ', ' + $cores + '⟦Cores⟧' + [int]$hw.Threads + '⟦ThreadsUpTo⟧' + ([Math]::Round([double]$hw.MaxMHz / 1000.0, 1)) + '⟦Ghz⟧'
        if ($cores -ge 6) { Add-HwRow '⟦Processor⟧' $cv '⟦AdequateForManyCurrentGames⟧' 'ok' }
        elseif ($cores -ge 4) { Add-HwRow '⟦Processor⟧' $cv '⟦EntryLevelCpuReduceBackgroundActivity⟧' 'warn' }
        else { Add-HwRow '⟦Processor⟧' $cv '⟦CpuPerformanceMayLimitDemandingGames⟧' 'bad' }
        $ram = [double]$hw.RamGB
        $rv = ([string]$ram) + '⟦Gb⟧'
        if ($hw.RamConf -gt 0) { $rv += '⟦RunningAt⟧' + [int]$hw.RamConf + '⟦MtS⟧' }
        if ($ram -ge 15.5) { $rs = 'ok'; $rn = '⟦Adequate⟧' } elseif ($ram -ge 7.5) { $rs = 'warn'; $rn = '⟦Consider16GbForGaming⟧' } else { $rs = 'bad'; $rn = '⟦LimitedMemoryForWindows11And⟧' }
        if ($hw.RamRated -gt 0 -and $hw.RamConf -gt 0 -and ([int]$hw.RamConf + 100) -lt [int]$hw.RamRated) { $rn += '⟦MemoryRunsBelowItsRatedSpeed⟧' + [int]$hw.RamRated + '⟦CheckFirmwareMemorySettings⟧'; if ($rs -eq 'ok') { $rs = 'warn' } }
        Add-HwRow '⟦Memory⟧' $rv $rn $rs
        foreach ($g in @($hw.Gpus)) {
            $gv = [string]$g.Name
            if ([double]$g.VramGB -gt 0) { $gv += ', ' + $g.VramGB + '⟦Gb⟧' }
            if ([int]$g.DriverYear -gt 0) { $gv += '⟦Driver⟧' + $g.DriverYear + '⟦Year⟧' }
            $isD = ([string]$g.Name) -match 'NVIDIA|GeForce|Radeon RX|Radeon Pro|Arc'
            $isMod = ([string]$g.Name) -match 'RTX\s*(20|30|40|50)\d{2}|RTX\s*A\d|RX\s*(6|7|9)\d{3}|Arc.*[AB]\d{3}'
            if ($isMod) { $gs = 'ok'; $gn = '⟦RecentDiscreteGpu⟧' }
            elseif ($isD) { $gs = 'info'; $gn = '⟦DiscreteGpuReviewGamingSettings⟧' }
            else { $gs = 'warn'; $gn = '⟦IntegratedGraphicsTryLowerGraphicsSettings⟧' }
            if ([int]$g.DriverYear -gt 0 -and ((Get-Date).Year - [int]$g.DriverYear) -ge 2) { $gn += '⟦CheckTheManufacturerForADriver⟧'; $gs = 'warn' }
            Add-HwRow '⟦GraphicsAdapter⟧' $gv $gn $gs
        }
        $dv = [string]$hw.DiskModel
        if ($hw.DiskKind) { $dv += ', ' + $hw.DiskKind }
        if ([int]$hw.DiskSizeGB -gt 0) { $dv += ', ' + [int]$hw.DiskSizeGB + '⟦Gb⟧' }
        if ([int]$hw.DiskWriteMBs -gt 0) { $dv += '⟦WriteSpeed⟧' + [int]$hw.DiskWriteMBs + '⟦MbS⟧' }
        if ($hw.DiskKind -eq 'HDD') { Add-HwRow '⟦SystemDrive439⟧' $dv '⟦AMechanicalDriveCanLimitResponsiveness629⟧' 'bad' }
        elseif ([int]$hw.DiskWriteMBs -gt 0 -and [int]$hw.DiskWriteMBs -lt 150) { Add-HwRow '⟦SystemDrive439⟧' $dv '⟦LowSsdWriteSpeedCheckFree⟧' 'warn' }
        else { Add-HwRow '⟦SystemDrive439⟧' $dv '' 'ok' }
        $ow = [string]$hw.OsName
        if ([int]$hw.OsBuild -gt 0) { $ow += '⟦Build⟧' + [int]$hw.OsBuild + ')' }
        if ([int]$hw.OsBuild -gt 0 -and [int]$hw.OsBuild -lt 22000) { Add-HwRow 'Windows' $ow '⟦CheckYourWindows10EditionS⟧' 'warn' } else { Add-HwRow 'Windows' $ow '' 'ok' }
        $pn = [string]$hw.PowerPlan
        if ($pn -match '\(([^)]+)\)') { $pn = $Matches[1] }
        Add-HwRow '⟦PowerPlan⟧' $pn '' 'info'
        if (@($hw.Launchers).Count -gt 0) { Add-HwRow '⟦GameClients⟧' ((@($hw.Launchers)) -join ', ') '⟦DetectedGamingOptionsAreAvailableFor⟧' 'info' }
        else { Add-HwRow '⟦GameClients⟧' '⟦NoneDetected634⟧' '' 'info' }
        if ($hw.Vanguard) { Add-HwRow '⟦VanguardAntiCheat⟧' '⟦Installed636⟧' '⟦KeepMemoryIntegrityEnabledIfRequired⟧' 'warn' }
    }
    if ($m) {
        Add-HwRow ('⟦Monitoring638⟧' + [int]$m.Seconds + '⟦S⟧') '' '' 'head'
        $cs = 'ok'
        if ([double]$m.CpuAvg -ge 85) { $cs = 'bad' } elseif ([double]$m.CpuAvg -ge 70) { $cs = 'warn' }
        Add-HwRow '⟦Processor⟧' ('⟦Average⟧' + $m.CpuAvg + '⟦Peak⟧' + $m.CpuPeak + '⟦BusiestCore⟧' + $m.HotAvg + '%') '' $cs
        if ($m.GpuAvailable) { Add-HwRow '⟦Gpu3D⟧' ('⟦Average⟧' + $m.GpuAvg + '⟦Peak⟧' + $m.GpuPeak + '⟦VideoMemoryUpTo⟧' + $m.VramGB + '⟦Gb⟧') '' 'info' }
        else { Add-HwRow '⟦Gpu3D⟧' '⟦NotMeasured⟧' '⟦RequiresWindows10Version1709Or⟧' 'info' }
        $ms = 'ok'
        if ([double]$m.RamAvg -ge 90) { $ms = 'bad' } elseif ([double]$m.RamAvg -ge 80) { $ms = 'warn' }
        Add-HwRow '⟦Memory⟧' ('⟦AverageUsage⟧' + $m.RamAvg + '%') '' $ms
        $ds = 'ok'
        if ([double]$m.DiskAvg -ge 90) { $ds = 'bad' } elseif ([double]$m.DiskAvg -ge 70) { $ds = 'warn' }
        Add-HwRow '⟦Disk⟧' ('⟦Activity⟧' + $m.DiskAvg + '⟦Queue⟧' + $m.DiskQ) '' $ds
        if ($m.TopGpuName) { Add-HwRow '⟦HighestGpuUsage⟧' ($m.TopGpuName + ' (' + $m.TopGpuPct + '%)') '⟦ThisMayBeYourGame⟧' 'info' }
        $tc = (@($m.TopCpu) | ForEach-Object { $_.Name + ' ' + $_.Pct + '%' }) -join ', '
        if ($tc) { Add-HwRow '⟦HighestCpuUsage⟧' $tc '' 'info' }
        $tm = (@($m.TopMem) | ForEach-Object { $_.Name + ' ' + $_.MB + '⟦Mb⟧' }) -join ', '
        if ($tm) { Add-HwRow '⟦HighestMemoryUsage655⟧' $tm '' 'info' }
        $bn = Get-Bottleneck $m
        Add-HwRow '⟦Assessment656⟧' '⟦PerformanceLimits⟧' $bn.Text $bn.State
    }
    if ($sat) {
        Add-HwRow '⟦WinsatScaleUpTo99⟧' '' '' 'head'
        foreach ($row in @(
                @('⟦Processor⟧', $sat.Cpu), @('⟦Memory659⟧', $sat.Mem), @('⟦DesktopGraphics⟧', $sat.Gfx),
                @('⟦GamingGraphics3D⟧', $sat.D3D), @('⟦Disk⟧', $sat.Disk), @('⟦OverallScore⟧', $sat.Level))) {
            $v = [double]$row[1]
            if ($v -ge 7.0) { $st = 'ok'; $nt = '⟦HighScore⟧' } elseif ($v -ge 5.5) { $st = 'info'; $nt = '⟦ModerateScore⟧' } else { $st = 'warn'; $nt = '⟦PotentialBottleneck⟧' }
            Add-HwRow $row[0] ([string]$v) $nt $st
        }
    }
    if (-not $hw -and -not $m -and -not $sat) {
        Add-HwRow '⟦NoData⟧' '⟦SelectAnalyzePc⟧' '' 'info'
    }
    $lvH.EndUpdate()
}

# ---------- подбор настроек под компьютер ----------
function Get-Recommendations($hw, $mon) {
    $byId = @{}
    foreach ($t in $script:Tweaks) { $byId[$t.Id] = $t }
    $ids = New-Object System.Collections.ArrayList
    $why = @{}
    function Add-Rec([string]$id, [string]$reason) {
        if ($byId.ContainsKey($id) -and -not $why.ContainsKey($id)) { $why[$id] = $reason; [void]$ids.Add($id) }
    }
    $win11 = $true
    $laptop = $false
    $ram = 0.0
    $cores = 0
    $gaming = $false
    $hdd = $false
    $ssd = $false
    if ($hw) {
        $win11 = ([int]$hw.OsBuild -ge 22000)
        $laptop = [bool]$hw.IsLaptop
        $ram = [double]$hw.RamGB
        $cores = [int]$hw.Cores
        $gaming = (@($hw.Launchers).Count -gt 0) -or [bool]$hw.HasDGpu
        $hdd = ($hw.DiskKind -eq 'HDD')
        $ssd = ($hw.DiskKind -eq 'SSD' -or $hw.DiskKind -eq 'NVMe SSD')
    }
    $win11Only = @('widgets', 'copilot', 'endtask', 'recall', 'clicktodo', 'taskleft', 'ctxmenu', 'recommended', 'navhome', 'navgallery')
    # основа: безопасный профиль
    foreach ($t in $script:Tweaks) {
        if ([int]$t.Level -eq 1) {
            if ($hw -and -not $win11 -and ($win11Only -contains $t.Id)) { continue }
            Add-Rec $t.Id $t.Desc
        }
    }
    foreach ($sv in @('svc_MapsBroker', 'svc_Fax', 'svc_AJRouter', 'svc_WMPNetworkSvc', 'svc_wisvc')) {
        Add-Rec $sv '⟦ReviewWhetherAnyApplicationsNeedThis⟧'
    }
    if ($hw) {
        if ($gaming) {
            Add-Rec 'gamemode' '⟦GameModePrioritizesGamesAndReduces⟧'
            Add-Rec 'gamedvr' '⟦BackgroundRecordingUsesTheVideoEncoder⟧'
            Add-Rec 'gamebar' '⟦GameBarCanConflictWithOther⟧'
            Add-Rec 'sysresp' '⟦AdjustsTheMmcssCpuReservationFor⟧'
            if ($cores -gt 0 -and $cores -le 8) { Add-Rec 'defcpu' ('⟦CpuWith⟧' + $cores + '⟦CoresReduceTheImpactOfDefender⟧') }
            if (-not $laptop) {
                Add-Rec 'power' '⟦DesktopConsiderAPerformancePowerPlan⟧'
                Add-Rec 'usbsuspend' '⟦KeepUsbDevicesActiveWhilePlugged⟧'
            }
            if ($hw.GpuModern -and $win11) { Add-Rec 'hags' '⟦TestGpuSchedulingWithYourGraphics⟧' }
        }
        if ($ram -gt 0 -and $ram -le 8.5) {
            foreach ($id in @('bgapps', 'edge', 'vfx', 'transparency', 'startdelay', 'storsense')) { Add-Rec $id ('⟦LimitedRam⟧' + $ram + '⟦GbReduceBackgroundActivityAndVisual⟧') }
        }
        if ($hdd) {
            foreach ($id in @('lastaccess', 'startdelay', 'vfx', 'bgapps')) { Add-Rec $id '⟦MechanicalDriveReduceUnnecessaryDiskActivity⟧' }
        }
        if ($ssd) { Add-Rec 'lastaccess' '⟦SsdReduceTimestampWritesWhenReading⟧' }
        if ($cores -gt 0 -and $cores -le 4) {
            foreach ($id in @('defcpu', 'vfx', 'transparency', 'teltasks', 'diagtrack', 'bgapps', 'edge')) { Add-Rec $id ('⟦CpuWith⟧' + $cores + '⟦CoresReduceBackgroundCpuUse⟧') }
        }
        if ($win11) {
            Add-Rec 'clicktodo' '⟦ReviewWindows11AiFeaturesThat⟧'
            Add-Rec 'recall' '⟦ReviewWindows11AiFeaturesThat684⟧'
        }
    }
    if ($mon) {
        $cpuBusy = ([double]$mon.CpuAvg -ge 80) -or ([double]$mon.HotAvg -ge 92)
        $gpuBusy = ($mon.GpuAvailable -and ([double]$mon.GpuAvg -ge 85))
        if ($cpuBusy -and -not $gpuBusy) {
            foreach ($id in @('teltasks', 'diagtrack', 'startdelay', 'bgapps', 'edge', 'defcpu')) { Add-Rec $id '⟦HighCpuUsageWithAnUnderused⟧' }
            if ($hw -and -not $laptop) {
                Add-Rec 'power' '⟦HighCpuUsageReviewTheCurrent⟧'
                Add-Rec 'powerthrottle' '⟦HighCpuUsageReviewBackgroundPower⟧'
            }
        }
        if ($gpuBusy) {
            foreach ($id in @('gamemode', 'gamedvr', 'gamebar')) { Add-Rec $id '⟦GpuUsageIsNearCapacityReview⟧' }
        }
        if ([double]$mon.RamAvg -ge 85) {
            foreach ($id in @('bgapps', 'edge', 'startdelay', 'vfx', 'transparency')) { Add-Rec $id '⟦MemoryIsNearlyFullReviewBackground⟧' }
        }
    }
    $res = @()
    foreach ($id in $ids) {
        $st = $false
        if ($script:origState.ContainsKey($id)) { $st = [bool]$script:origState[$id] }
        if (-not $st -and $byId[$id].Level -gt 0) { $res += @{ Tweak = $byId[$id]; Reason = [string]$why[$id] } }
    }
    return $res
}

function Update-Recommendations {
    $recs = @(Get-Recommendations $script:HwProfile $script:MonProfile)
    $lvR.BeginUpdate()
    $lvR.Items.Clear()
    foreach ($r in $recs) {
        $it = New-Object System.Windows.Forms.ListViewItem($r.Tweak.Name)
        [void]$it.SubItems.Add($r.Reason)
        $it.Tag = $r.Tweak
        $it.Checked = $true
        [void]$lvR.Items.Add($it)
    }
    if ($recs.Count -eq 0) {
        $it = New-Object System.Windows.Forms.ListViewItem('⟦AllMatchingSettingsAreAlreadyActive⟧')
        [void]$it.SubItems.Add('⟦NoFurtherSettingsMatchThisComputer⟧')
        $it.Tag = $null
        [void]$lvR.Items.Add($it)
    }
    $lvR.EndUpdate()
}

function Apply-Recommended {
    $sel = @($lvR.Items | Where-Object { $_.Checked -and $_.Tag })
    if ($sel.Count -eq 0) { Show-Msg '⟦RunAnalyzePcAndSelectRecommendations⟧'; return }
    $changes = @()
    foreach ($it in $sel) { $changes += , @($it.Tag, $true) }
    Invoke-ApplyChanges $changes
}

function Start-Analysis {
    Write-Log '⟦AnalyzingPc⟧'
    Start-Bg -Title '⟦ReadingHardwareInformationAndCheckingDisk⟧' -Work {
        param($Req)
        $Sync.Progress = '⟦ReadingHardwareInformation⟧'
        $hw = Get-HwProfile
        $Sync.Progress = '⟦TestingSystemDriveWriteSpeed⟧'
        $hw.DiskWriteMBs = Test-DiskWrite 192
        $Sync.Result = $hw
    } -OnDone {
        $r = $script:Sync.Result
        if ($r) {
            $script:HwProfile = $r
            Render-Analysis
            Update-Recommendations
            Write-Log '⟦AnalysisCompleteRecommendationsUpdated⟧'
        }
    }
}

function Start-Monitor {
    $sec = [int]$nudAn.Value
    Write-Log ('⟦Monitoring698⟧' + $sec + '⟦S699⟧')
    Start-Bg -Title ('⟦Monitoring698⟧' + $sec + '⟦S699⟧') -Data @{ Sec = $sec } -Work {
        param($Req)
        $Sync.Result = Invoke-LoadSample $Req.Sec
    } -OnDone {
        $r = $script:Sync.Result
        if ($r -and [int]$r.Seconds -gt 0) {
            $script:MonProfile = $r
            Render-Analysis
            Update-Recommendations
            Write-Log '⟦MonitoringFinished⟧'
        } else { Show-Msg '⟦NoSampleAvailableMonitoringWasCanceled⟧' 'Warning' }
    }
}

function Start-WinSat {
    if (-not (Ask-Yes '⟦RunWinsatItLoadsTheComputer⟧')) { return }
    Write-Log '⟦StartingWinsat⟧'
    Start-Bg -Title '⟦WinsatMeasuringPerformance⟧' -Work {
        param($Req)
        $Sync.Result = Invoke-WinSat
    } -OnDone {
        $r = $script:Sync.Result
        if ($r -and $r.Scores -and $r.Scores.Ok) {
            $script:SatScores = $r.Scores
            Render-Analysis
            Write-Log '⟦WinsatFinished⟧'
        } elseif ($r -and $r.Cancelled) { Write-Log '⟦WinsatCanceled⟧' }
        else { Show-Msg '⟦WinsatReturnedNoResultsConnectAc⟧' 'Warning' }
    }
}

$btnAnRun.Add_Click({ Start-Analysis })
$btnAnMon.Add_Click({ Start-Monitor })
$btnAnSat.Add_Click({ Start-WinSat })
$btnAnApply.Add_Click({ Apply-Recommended })
Render-Analysis

# ==========================================================================
#  МЕНЮ СЛЕВА И СБОРКА ОКНА
# ==========================================================================
function New-AppBitmap([int]$size = 64) {
    $bmp = New-Object System.Drawing.Bitmap($size, $size)
    $g = [System.Drawing.Graphics]::FromImage($bmp)
    $g.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::AntiAlias
    $g.Clear([System.Drawing.Color]::Transparent)
    $k = $size / 64.0
    $d = 28.0 * $k
    $path = New-Object System.Drawing.Drawing2D.GraphicsPath
    $path.AddArc([single](2 * $k), [single](2 * $k), [single]$d, [single]$d, 180, 90)
    $path.AddArc([single](62 * $k - $d), [single](2 * $k), [single]$d, [single]$d, 270, 90)
    $path.AddArc([single](62 * $k - $d), [single](62 * $k - $d), [single]$d, [single]$d, 0, 90)
    $path.AddArc([single](2 * $k), [single](62 * $k - $d), [single]$d, [single]$d, 90, 90)
    $path.CloseFigure()
    $b1 = New-Object System.Drawing.SolidBrush($script:Pal.Accent)
    $g.FillPath($b1, $path)
    $pts = [System.Drawing.PointF[]]@(
        (New-Object System.Drawing.PointF([single](36 * $k), [single](8 * $k))),
        (New-Object System.Drawing.PointF([single](16 * $k), [single](36 * $k))),
        (New-Object System.Drawing.PointF([single](29 * $k), [single](36 * $k))),
        (New-Object System.Drawing.PointF([single](24 * $k), [single](56 * $k))),
        (New-Object System.Drawing.PointF([single](48 * $k), [single](26 * $k))),
        (New-Object System.Drawing.PointF([single](34 * $k), [single](26 * $k))))
    $bb = New-Object System.Drawing.SolidBrush($script:Pal.AccentFore)
    $g.FillPolygon($bb, $pts)
    $bb.Dispose()
    $b1.Dispose(); $path.Dispose(); $g.Dispose()
    return $bmp
}

$menuFont = New-Object System.Drawing.Font('Segoe UI', 10.5)
$script:HasIcons = $false
try { $script:HasIcons = [bool]((New-Object System.Drawing.Text.InstalledFontCollection).Families | Where-Object { $_.Name -eq 'Segoe MDL2 Assets' }) } catch {}
$script:IconFont = $null
if ($script:HasIcons) { $script:IconFont = New-Object System.Drawing.Font('Segoe MDL2 Assets', 12) }
$script:MenuGlyphs = @(0xE80F, 0xE9D9, 0xE721, 0xE713, 0xE74D, 0xE8B7, 0xE8C8, 0xE71D, 0xE7E8, 0xE90F, 0xE897)
$menuAliases = @{
    '⟦SystemSettings⟧' = '⟦Optimization⟧'; '⟦RemoveApps⟧' = '⟦OptionalApps⟧'
    '⟦TipsAndSafety⟧' = '⟦Tips709⟧'; '⟦DuplicateFiles⟧' = '⟦Duplicates710⟧'
}

$script:Pages = @($pgHome, $pgDiag, $pgAn, $tabOpt, $tabClean, $pgLarge, $pgDup, $tabApps, $tabStart, $tabMaint, $tabTips)

$content = New-Object System.Windows.Forms.Panel
$content.Dock = 'Fill'
$content.BackColor = $script:Pal.Back
foreach ($pg in $script:Pages) { $content.Controls.Add($pg) }

# общий заголовок раздела (один на все страницы)
$hdr = New-Object System.Windows.Forms.Panel
$hdr.Dock = 'Top'
$hdr.Height = 88
$hdr.BackColor = $script:Pal.Back
$hdrLine = New-Object System.Windows.Forms.Panel
$hdrLine.Dock = 'Bottom'
$hdrLine.Height = 1
$hdrLine.BackColor = $script:Pal.Line
$hdrTitle = New-Object System.Windows.Forms.Label
$hdrTitle.AutoSize = $false
$hdrTitle.Font = New-Object System.Drawing.Font('Segoe UI Semibold', 19)
$hdrTitle.ForeColor = $script:Pal.Text
$hdrTitle.Location = New-Object System.Drawing.Point(24, 12)
$hdrSub = New-Object System.Windows.Forms.Label
$hdrSub.AutoSize = $false
$hdrSub.ForeColor = $script:Pal.Muted
$hdrSub.Location = New-Object System.Drawing.Point(26, 52)
$hdrSub.Size = New-Object System.Drawing.Size(900, 32)
function Update-PageHeader {
    if ($script:HeaderLayout -or $hdr.ClientSize.Width -lt 100) { return }
    $script:HeaderLayout=$true
    try {
        $gap=[int](12*$script:DisplayScale)
        $width=[Math]::Max(80,$hdr.ClientSize.Width-4*$gap)
        $hdrTitle.SetBounds(2*$gap,$gap,$width,(Get-WrappedHeight $hdrTitle $width))
        $hdrSub.SetBounds(2*$gap,($hdrTitle.Bottom+2),$width,(Get-WrappedHeight $hdrSub $width))
        $hdr.Height=$hdrSub.Bottom+$gap
    } finally { $script:HeaderLayout=$false }
}
$hdrTitle.Add_TextChanged({Update-PageHeader})
$hdr.Add_SizeChanged({Update-PageHeader})
$hdrSub.Add_TextChanged({Update-PageHeader})
$hdr.Controls.AddRange(@($hdrLine, $hdrTitle, $hdrSub))
$content.Controls.Add($hdr)

# строка состояния фоновой операции: журнал, прогресс, текст и кнопка «Отмена»
$statusBar = New-Object System.Windows.Forms.Panel
$statusBar.Dock = 'Bottom'
$statusBar.Height = 34
$statusBar.BackColor = $script:Pal.Card
$sbLine = New-Object System.Windows.Forms.Panel
$sbLine.Dock = 'Top'
$sbLine.Height = 1
$sbLine.BackColor = $script:Pal.Line
$btnLog = New-Btn '⟦Log711⟧' 100 'default'
$btnLog.Size = New-Object System.Drawing.Size(96, 24)
$btnLog.Location = New-Object System.Drawing.Point(10, 5)
$prog = New-Object System.Windows.Forms.Panel
$prog.Size = New-Object System.Drawing.Size(120, 6)
$prog.Location = New-Object System.Drawing.Point(120, 14)
$prog.BackColor = $script:Pal.Card
$prog.Visible = $false
try { $prog.GetType().GetProperty('DoubleBuffered', [System.Reflection.BindingFlags]'Instance,NonPublic').SetValue($prog, $true, $null) } catch {}
$prog.Add_Paint({
    param($sender, $e)
    $g = $e.Graphics
    $g.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::AntiAlias
    $w = $sender.Width - 1
    $h = $sender.Height - 1
    $track = New-RoundPath 0 0 $w $h ($h / 2.0)
    $tb = New-Object System.Drawing.SolidBrush($script:Pal.Track)
    $g.FillPath($tb, $track)
    $tb.Dispose()
    # бегущий сегмент с плавным разгоном и торможением
    $ph = ($script:FxClock.Elapsed.TotalMilliseconds / 1200.0) % 1.0
    $eased = 0.5 - 0.5 * [Math]::Cos([Math]::PI * $ph)
    $segW = [double]$w * 0.38
    $x = -$segW + $eased * ($w + $segW)
    $g.SetClip($track)
    $sb = New-Object System.Drawing.SolidBrush($script:Pal.Accent)
    $g.FillRectangle($sb, [single]$x, 0, [single]$segW, $sender.Height)
    $sb.Dispose()
    $g.ResetClip()
    $track.Dispose()
})
$lblStatus = New-Object System.Windows.Forms.Label
$lblStatus.AutoSize = $false
$lblStatus.ForeColor = $script:Pal.Muted
$lblStatus.Location = New-Object System.Drawing.Point(250, 9)
$lblStatus.Height = 20
$lblStatus.AutoEllipsis = $true
$btnCancel = New-Btn '⟦Cancel⟧' 90 'danger'
$btnCancel.Size = New-Object System.Drawing.Size(84, 24)
$btnCancel.Location = New-Object System.Drawing.Point(($statusBar.Width - 94), 5)
$btnCancel.Anchor = 'Top, Right'
$btnCancel.Visible = $false
$btnCancel.Add_Click({ Play-Sound 'back'; Write-Log '⟦CancelingOperation⟧'; Stop-BgNow })
$btnLog.Add_Click({
    $script:txtLog.Visible = -not $script:txtLog.Visible
    if ($script:txtLog.Visible) { $script:btnLog.Text = '⟦Log⟧' } else { $script:btnLog.Text = '⟦Log711⟧' }
})
$statusBar.Controls.AddRange(@($sbLine, $btnLog, $prog, $btnCancel, $lblStatus))
function Update-StatusLayout {
    if ($script:StatusLayout -or $statusBar.ClientSize.Width -lt 200) { return }
    $script:StatusLayout=$true
    try {
        $gap=[int](8*$script:DisplayScale)
        $h=[Math]::Max(24,$btnLog.Font.Height+8)
        $statusBar.Height=$h+10
        $logWidth=[Windows.Forms.TextRenderer]::MeasureText($btnLog.Text,$btnLog.Font).Width+2*$gap
        $cancelWidth=[Windows.Forms.TextRenderer]::MeasureText($btnCancel.Text,$btnCancel.Font).Width+2*$gap
        $btnLog.SetBounds($gap,5,$logWidth,$h)
        $btnCancel.SetBounds(($statusBar.ClientSize.Width-$gap-$cancelWidth),5,$cancelWidth,$h)
        $prog.SetBounds(($btnLog.Right+$gap),[int](2+$h/2),[Math]::Min(120,[int]($statusBar.Width/7)),6)
        $x=$prog.Right+$gap
        $lblStatus.SetBounds($x,5,[Math]::Max(0,$btnCancel.Left-$gap-$x),$h)
    } finally { $script:StatusLayout=$false }
}
$lblStatus.TextAlign='MiddleLeft'
$statusBar.Add_SizeChanged({Update-StatusLayout})
$btnLog.Add_TextChanged({Update-StatusLayout})
$btnCancel.Add_TextChanged({Update-StatusLayout})

$right = New-Object System.Windows.Forms.Panel
$right.Dock = 'Fill'
$right.Controls.Add($content)
$updateTimer=[Windows.Forms.Timer]::new()
$updateTimer.Interval=350
$updateTimer.Add_Tick({Receive-UpdateResult})
$updateBanner=[Windows.Forms.Panel]::new()
$updateBanner.Dock='Bottom'
$updateBanner.Visible=$false
$updateBanner.BackColor=$script:Pal.Card
$updateText=[Windows.Forms.Label]::new()
$updateText.ForeColor=$script:Pal.Text
$updateText.UseMnemonic=$false
$updateText.AutoEllipsis=$true
$downloadBtn=New-Btn '⟦DownloadRelease⟧' 114 'primary'
$laterBtn=New-Btn '⟦LaterRelease⟧' 108
$updateBanner.Controls.AddRange(@($updateText,$downloadBtn,$laterBtn))
$updateBanner.Add_Layout({
    $pad=[int](10*$script:Scale)
    $bw=[int](116*$script:Scale)
    $bh=[int](36*$script:Scale)
    $cw=$updateBanner.ClientSize.Width
    $stack=$cw -lt 650*$script:Scale
    $tw=if ($stack) {$cw-2*$pad} else {$cw-4*$pad-2*$bw}
    $th=[Math]::Max($bh,(Get-WrappedHeight $updateText $tw))
    $y=if ($stack) {$th+$pad} else {$pad+[int](($th-$bh)/2)}
    $updateText.SetBounds($pad,$pad,$tw,$th)
    $laterBtn.SetBounds(($cw-$pad-$bw),$y,$bw,$bh)
    $downloadBtn.SetBounds(($cw-2*$pad-2*$bw),$y,$bw,$bh)
    $updateBanner.Height=[Math]::Max($updateText.Bottom,$laterBtn.Bottom)+$pad
})
$laterBtn.Add_Click({$script:Offer=$null; $updateBanner.Visible=$false})
$downloadBtn.Add_Click({
    if (-not $script:Offer.Asset) { Show-ManualUpdate '⟦UpdateNoAsset⟧'; return }
    $downloadBtn.Enabled=$laterBtn.Enabled=$false
    $downloadBtn.Text='⟦UpdateProgress⟧'
    Start-UpdateRequest $script:Offer.Asset
})
$right.Controls.Add($updateBanner)
$right.Controls.Add($statusBar)
$txtLog.Visible = $false
$right.Controls.Add($txtLog)

# боковое меню: собственный элемент с двойной буферизацией (стандартный ListBox мерцал при наведении)
$script:MenuLabels = @()
foreach ($pg in $script:Pages) {
    $t = [string]$pg.Tag.Title
    if ($menuAliases.ContainsKey($t)) { $t = $menuAliases[$t] }
    $script:MenuLabels += $t
}
$script:MenuItemH = [int](46 * $script:Scale)
$script:MenuSelected = -1
$script:MenuHov = New-Object 'double[]' $script:Pages.Count
$script:MenuSel = New-Object 'double[]' $script:Pages.Count

$menu = New-Object System.Windows.Forms.Panel
$menu.Dock = 'Fill'
$menu.BackColor = $script:Pal.SideBack
$menu.Cursor = [System.Windows.Forms.Cursors]::Hand
try {
    $bfl = [System.Reflection.BindingFlags]'Instance,NonPublic'
    $menu.GetType().GetProperty('DoubleBuffered', $bfl).SetValue($menu, $true, $null)
    [void]$menu.GetType().GetMethod('SetStyle', $bfl).Invoke($menu, @([System.Windows.Forms.ControlStyles]::ResizeRedraw, $true))
} catch {}

function Get-MenuItemRect([int]$i) {
    return (New-Object System.Drawing.Rectangle(0, ($i * $script:MenuItemH), $script:menu.ClientSize.Width, $script:MenuItemH))
}
function Get-MenuIndexAt([int]$y) {
    $i = [int][Math]::Floor($y / [double]$script:MenuItemH)
    if ($i -lt 0 -or $i -ge $script:MenuLabels.Count) { return -1 }
    return $i
}
function Draw-MenuItem($g, [int]$i, $bnd) {
    $hov = [double]$script:MenuHov[$i]
    $selp = [double]$script:MenuSel[$i]
    $pillCol = Blend-Color (Blend-Color $script:Pal.SideBack $script:Pal.SideHover $hov) $script:Pal.SideSel $selp
    $mx = [int](10 * $script:DisplayScale)
    $my = [int](3 * $script:DisplayScale)
    $path = New-RoundPath ($bnd.X + $mx) ($bnd.Y + $my) ($bnd.Width - 2 * $mx) ($bnd.Height - 2 * $my) 10
    $pb = New-Object System.Drawing.SolidBrush($pillCol)
    $g.FillPath($pb, $path)
    $pb.Dispose()
    $path.Dispose()
    if ($selp -gt 0.02) {
        $ab = New-Object System.Drawing.SolidBrush($script:Pal.Accent)
        $bh = [int](($bnd.Height - 2 * $my - 14 * $script:DisplayScale) * $selp)
        $bh = [Math]::Max(1,$bh)
        $bw = [int]([Math]::Max(1, 3 * $script:DisplayScale))
        $by = $bnd.Y + [int](($bnd.Height - $bh) / 2)
        $g.FillRectangle($ab, ($bnd.X + $mx), $by, $bw, $bh)
        $ab.Dispose()
    }
    $fore = Blend-Color (Blend-Color $script:Pal.SideFore $script:Pal.Text $hov) $script:Pal.Accent $selp
    $x0 = $bnd.X + $mx + [int](16 * $script:DisplayScale) + [int](3 * $script:DisplayScale * $hov)
    if ($script:HasIcons -and $i -lt $script:MenuGlyphs.Count) {
        $ir = New-Object System.Drawing.Rectangle($x0, $bnd.Y, [int](30 * $script:DisplayScale), $bnd.Height)
        $glyph = [string][char][int]$script:MenuGlyphs[$i]
        [System.Windows.Forms.TextRenderer]::DrawText($g, $glyph, $script:IconFont, $ir, $fore, $pillCol, [System.Windows.Forms.TextFormatFlags]'VerticalCenter, Left, NoPadding')
        $x0 += [int](36 * $script:DisplayScale)
    }
    $rect = New-Object System.Drawing.Rectangle($x0, $bnd.Y, ($bnd.Right - $x0 - $mx - 4), $bnd.Height)
    [System.Windows.Forms.TextRenderer]::DrawText($g, (Get-UiText $script:MenuLabels[$i]), $menuFont, $rect, $fore, $pillCol, [System.Windows.Forms.TextFormatFlags]'VerticalCenter, Left, EndEllipsis, NoPadding')
}
$menu.Add_SizeChanged({
    $script:MenuItemH = [Math]::Max(1,[Math]::Min([int](46*$script:DisplayScale),[int][Math]::Floor($menu.ClientSize.Height/$script:MenuLabels.Count)))
})
$menu.Add_Paint({
    param($sender, $e)
    $g = $e.Graphics
    $g.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::AntiAlias
    $g.Clear($script:Pal.SideBack)
    for ($i = 0; $i -lt $script:MenuLabels.Count; $i++) {
        $r = Get-MenuItemRect $i
        if ($e.ClipRectangle.IntersectsWith($r)) { Draw-MenuItem $g $i $r }
    }
})
$menu.Add_MouseMove({
    param($sender, $e)
    $i = Get-MenuIndexAt $e.Y
    if ($i -ne $script:MenuHoverIdx) {
        $script:MenuHoverIdx = $i
        if ($i -ge 0 -and $i -ne $script:MenuSelected) { Play-Sound 'hover' }
    }
})
$menu.Add_MouseLeave({ $script:MenuHoverIdx = -1 })
$menu.Add_MouseDown({
    param($sender, $e)
    if ($e.Button -eq [System.Windows.Forms.MouseButtons]::Left) {
        $i = Get-MenuIndexAt $e.Y
        if ($i -ge 0) { Set-MenuSelected $i }
    }
})

$brand = New-Object System.Windows.Forms.Panel
$brand.Dock = 'Top'
$brand.Height = 88
$brand.BackColor = $script:Pal.SideBack
$brandPic = New-Object System.Windows.Forms.PictureBox
$brandPic.Image = New-AppBitmap 96
$brandPic.SizeMode = 'Zoom'
$brandPic.Size = New-Object System.Drawing.Size(40, 40)
$brandPic.Location = New-Object System.Drawing.Point(20, 24)
$brandPic.BackColor = $script:Pal.SideBack
$brandTitle = New-Object System.Windows.Forms.Label
$brandTitle.AutoSize = $true
$brandTitle.Text = '⟦Winoptimizer714⟧'
$brandTitle.ForeColor = $script:Pal.Text
$brandTitle.BackColor = $script:Pal.SideBack
$brandTitle.Font = New-Object System.Drawing.Font('Segoe UI Semibold', 13)
$brandTitle.Location = New-Object System.Drawing.Point(68, 22)
$brandSub = New-Object System.Windows.Forms.Label
$brandSub.AutoSize = $true
$brandSub.Text = '⟦ProductSubtitle⟧'
$brandSub.ForeColor = $script:Pal.Muted
$brandSub.BackColor = $script:Pal.SideBack
$brandSub.Font = New-Object System.Drawing.Font('Segoe UI', 9)
$brandSub.Location = New-Object System.Drawing.Point(70, 48)
$brand.Controls.AddRange(@($brandPic, $brandTitle, $brandSub))

$verBar = New-Object System.Windows.Forms.Panel
$verBar.Dock = 'Bottom'
$verBar.Height = 30
$verBar.BackColor = $script:Pal.SideBack
$verLbl = New-Object System.Windows.Forms.Label
$verLbl.Dock = 'Fill'
$verLbl.Text = '⟦Version11⟧'
$verLbl.TextAlign = 'MiddleLeft'
$verLbl.ForeColor = $script:Pal.Muted
$verLbl.BackColor = $script:Pal.SideBack
$verLbl.Font = New-Object System.Drawing.Font('Segoe UI', 8.5)
# водяной знак автора рядом с версией
$byLbl = New-Object System.Windows.Forms.Label
$byLbl.Dock = 'Right'
$byLbl.AutoSize = $false
$byLbl.Width = 118
$byLbl.Text = '⟦Author⟧'
$byLbl.TextAlign = 'MiddleRight'
$byLbl.Padding = New-Object System.Windows.Forms.Padding(0, 0, 14, 0)
$byLbl.ForeColor = (Blend-Color $script:Pal.Muted $script:Pal.Accent 0.55)
$byLbl.BackColor = $script:Pal.SideBack
$byLbl.Font = New-Object System.Drawing.Font('Segoe UI', 8.5, [System.Drawing.FontStyle]::Italic)
$verBar.Controls.Add($verLbl)
$verBar.Controls.Add($byLbl)

$side = New-Object System.Windows.Forms.Panel
$side.Dock = 'Left'
$side.Width = 240
$side.BackColor = $script:Pal.SideBack
$side.Controls.Add($menu)
$side.Controls.Add($verBar)
$side.Controls.Add($brand)

function Go-Page([string]$title) {
    for ($k = 0; $k -lt $script:Pages.Count; $k++) {
        if ($script:Pages[$k].Tag.Title -eq $title) { Set-MenuSelected $k; return }
    }
}
function Show-Page([int]$i) {
    if ($i -lt 0 -or $i -ge $script:Pages.Count) { return }
    $snap = $null
    if ($script:UiReady -and $script:FxAnim) { $snap = New-ScreenSnap $script:content }
    for ($k = 0; $k -lt $script:Pages.Count; $k++) { $script:Pages[$k].Visible = ($k -eq $i) }
    if ([string]$script:Pages[$i].Tag.Title -ne '⟦Maintenance⟧') { $script:MaintCapture = $false }
    Set-NativeTheme
    $script:hdrTitle.Text = [string]$script:Pages[$i].Tag.Title
    $script:hdrSub.Text = [string]$script:Pages[$i].Tag.Subtitle
    Update-PageHeader
    if ($i -eq 0) { Update-HomeLayout }
    if ($snap) { Start-Fade $script:content $snap 170 $false ([int](18 * $script:Scale)) }
    switch ($script:Pages[$i].Tag.Title) {
        '⟦Home⟧' { Refresh-Home }
        '⟦SystemSettings⟧' { if (!$lvT.Items.Count) { Refresh-Tweaks } }
        '⟦RemoveApps⟧' { if ($lvA.Items.Count -eq 0) { Scan-Apps } }
        '⟦Startup⟧' { Refresh-Startup }
    }
}
function Set-MenuSelected([int]$i) {
    if ($i -lt 0 -or $i -ge $script:Pages.Count) { return }
    if ($i -eq $script:MenuSelected) { return }
    $script:MenuSelected = $i
    if ($script:UiReady) { Play-Sound 'select' }
    Show-Page $i
}

$form.MinimumSize = New-Object System.Drawing.Size(900, 600)
$form.Controls.Add($right)
$form.Controls.Add($side)
try { $form.Icon = [System.Drawing.Icon]::FromHandle((New-AppBitmap 64).GetHicon()) } catch {}
$form.Add_FormClosing({
    param($sender,$eventArgs)
    if ($script:Bg -and -not $script:Bg.Handle.IsCompleted) {
        Stop-BgNow
        $eventArgs.Cancel = $true
        $script:CloseWhenIdle = $true
        return
    }
    $script:dupTimer.Stop()
    $script:DupRender = $null
    try { $script:bgTimer.Stop() } catch {}
    try { $script:fxTimer.Stop() } catch {}
    try { [void][Native.Win]::timeEndPeriod(1) } catch {}
    Stop-Fade
    if ($script:Bg) { $script:Bg.PS.Dispose(); $script:Bg = $null }
    if ($script:BgRs) { $script:BgRs.Dispose() }
    foreach ($player in $script:SoundPlayers.Values) { $player.Dispose() }
    if ($script:SoundGen) { $script:SoundGen.PS.Dispose(); $script:SoundGen.RS.Dispose() }   # без ожидания, чтобы окно закрывалось сразу
})

# таймер окна: выводит журнал из фоновых потоков и забирает результат завершённых операций
$script:dupTimer = [Windows.Forms.Timer]::new()
$script:dupTimer.Interval = 15
$script:dupTimer.Add_Tick({
    try { Step-DuplicateDisplay } catch {
        $script:dupTimer.Stop()
        $script:DupRender = $null
        $lvD.Items.Clear()
        $lvD.Groups.Clear()
        Set-BusyUi $false ''
        Write-Log ('⟦CouldNotProcessTheResult⟧' + $_.Exception.Message)
        Show-Msg $_.Exception.Message 'Error'
        Complete-UiQueue
    }
})
$script:bgTimer = New-Object System.Windows.Forms.Timer
$script:bgTimer.Interval = 150
$script:bgTimer.Add_Tick({
    try {
        $line = $null
        $n = 0
        while ($n -lt 200 -and $script:LogQ.TryDequeue([ref]$line)) {
            $script:LogHistory.Enqueue($line)
            $rendered = (Get-UiText $line) + [Environment]::NewLine
            if ($script:LogHistory.Count -gt 2000) {
                for ($i=0; $i -lt 200; $i++) { [void]$script:LogHistory.Dequeue() }
                $script:txtLog.Text = Get-UiText ($script:LogHistory -join [Environment]::NewLine)
                $script:txtLog.AppendText([Environment]::NewLine)
            } else { $script:txtLog.AppendText($rendered) }
            if ($script:MaintCapture -and $script:txtMaintOut) {
                $script:MaintenanceHistory.Enqueue($line)
                $script:txtMaintOut.AppendText($rendered)
            }
            $n++
        }
        if ($script:Bg) {
            if (-not $script:Bg.Silent -and $script:Sync.Progress) { $script:lblStatus.Text = [string]$script:Sync.Progress }
            if ($script:Bg.Handle.IsCompleted) { Complete-Bg; if ($script:CloseWhenIdle -and -not $script:Bg) { $form.Close() } }
        }
    } catch { Write-Log ('⟦Error⟧' + $_.Exception.Message) }
})
$script:bgTimer.Start()

# таймер анимаций (~60 кадров в секунду) и проверка готовности звуков
$script:fxTimer = New-Object System.Windows.Forms.Timer
[void][Native.Win]::timeBeginPeriod(1)
$script:fxTimer.Interval = 8
$script:fxTimer.Add_Tick({ try { Step-Anims; Check-SoundGen } catch {} })
$script:fxTimer.Start()

$script:FxAnim = ((Get-Setting 'anim' '1') -ne '0')
$script:FxSound = ((Get-Setting 'sound' '1') -ne '0')
Set-SwitchState $swAnim $script:FxAnim $true
Set-SwitchState $swSnd $script:FxSound $true
Set-SwitchState $themeSwitch ($script:ThemeName -eq 'dark') $true
# цвета по умолчанию у полей ввода и подписей приводим к текущей теме
$m0 = @{}
$m0[[int][System.Drawing.SystemColors]::ControlText.ToArgb()] = $script:Pal.Text
Convert-Tree $form $m0

function Update-WindowLayout {
    $factor=$script:DisplayScale
    $width=[int](240*$factor)
    foreach ($caption in $script:MenuLabels) {
        $textWidth=[Windows.Forms.TextRenderer]::MeasureText((Get-UiText $caption),$menuFont).Width
        $width=[Math]::Max($width,$textWidth+[int](75*$factor)+4)
    }
    $side.Width=$width
    $brandSub.AutoSize=$false
    $brandSub.Left=16
    $brandSub.Width=$side.Width-32
    $brandSub.Height=Get-WrappedHeight $brandSub $brandSub.Width
    $brandSub.Top=[Math]::Max($brandPic.Bottom,$brandTitle.Bottom)+4
    $brand.Height=[Math]::Max(88,$brandSub.Bottom+8)
    $verBar.Height=[int](30*$factor)
    $byLbl.Width=[int](118*$factor)
    foreach ($bar in $barL1,$barL2,$barD1,$barD2,$barAn1,$barAn2,$barC,$barT,$barS,$barA,$barG) {
        $bar.SuspendLayout()
        try {
            foreach ($item in $bar.Controls) {
                if ($item -is [Windows.Forms.Button]) {
                    $measure=[Windows.Forms.TextRenderer]::MeasureText($item.Text,$item.Font)
                    $item.MinimumSize=[Drawing.Size]::new(($measure.Width+[int](16*$factor)),[Math]::Max(34,$measure.Height+12))
                } elseif ($item -is [Windows.Forms.NumericUpDown]) {
                    $item.Width=[Math]::Max($item.Width,[int](76*$factor))
                }
            }
        } finally { $bar.ResumeLayout($true) }
    }
    Update-StatusLayout
    Update-PageHeader
}
Update-LanguagePicker
Update-LocalizedControls $form -Initialize
Update-WindowLayout

# Only used by the self-test, which manually consumes completed operations.
function Wait-TestOperation($handle,[int]$timeout) {
    $clock=[Diagnostics.Stopwatch]::StartNew()
    while (-not $handle.AsyncWaitHandle.WaitOne(30)) {
        if ($clock.ElapsedMilliseconds -gt $timeout) { return $false }
        [Windows.Forms.Application]::DoEvents()
    }
    return $true
}
$form.Add_Shown({
    Update-WindowLayout
    Set-NativeTheme
    # консоль остаётся видимой при запуске (чтобы были видны ошибки), после старта окна прячем её
    if (-not $SmokeTest -and $PSCommandPath) { try { [void][Native.Win]::ShowWindow([Native.Win]::GetConsoleWindow(), 0) } catch { Write-Log $_.Exception.Message } }
    # окно не больше рабочей области экрана
    try {
        $wa = [System.Windows.Forms.Screen]::PrimaryScreen.WorkingArea
        $form.MinimumSize = [Drawing.Size]::new([Math]::Min(900,$wa.Width-20),[Math]::Min(600,$wa.Height-20))
        if ($form.Width -gt $wa.Width) { $form.Width = $wa.Width - 20 }
        if ($form.Height -gt $wa.Height) { $form.Height = $wa.Height - 20 }
        $form.Left = $wa.Left + [int](($wa.Width - $form.Width) / 2)
        $form.Top = $wa.Top + [int](($wa.Height - $form.Height) / 2)
    } catch {}
    Write-Log '⟦WinoptimizerStartedSelectAPageFrom⟧'
    Initialize-BgRunspace
    if ($SmokeTest) {
        $script:bgTimer.Stop()
        $script:fxTimer.Stop()
        try {
            Refresh-Tweaks
            if (-not (Wait-TestOperation $script:Bg.Handle 180000)) { throw ('Tweak inspection timed out: ' + $script:Sync.Progress) }
            Complete-Bg
            if ($lvT.Items.Count -ne $script:Tweaks.Count) { throw 'Tweak inventory failed' }
            if ($script:UiOptions.Language -ne 'ru') { throw 'Default language must be Russian' }
            foreach ($tweak in $script:Tweaks) {
                if (-not $tweak.Desc -or -not $tweak.Risk) { throw ('Missing description or risk: ' + $tweak.Id) }
                if ($tweak.Level -gt 0 -and ($tweak.Risk -ne '⟦Low⟧' -or $tweak.Svc)) { throw ('Unsafe profile: ' + $tweak.Id) }
            }
            $metric = New-CardLabel '' 'value'
            try {
                $metric.Width = 178
                $metric.Text = Get-UiText ((Format-Size 17GB) + '⟦Of⟧' + (Format-Size 80GB))
                if ([Windows.Forms.TextRenderer]::MeasureText($metric.Text,$metric.Font).Width -gt $metric.Width) { throw 'Clipped disk metric' }
            } finally { $metric.Dispose() }
            $firstRow = $lvT.Items[0]
            $firstRow.Checked = $true
            $typedPath = $txtLf.Text
            [Windows.Forms.Application]::DoEvents()
            Set-UiLanguage 'en'
            [Windows.Forms.Application]::DoEvents()
            if (-not $firstRow.Checked -or $txtLf.Text -cne $typedPath -or $lvT.Items[0] -ne $firstRow) { throw 'Language change lost UI state' }
            if ($btnApply.Text -ne 'Apply changes' -or (Get-Setting 'language') -ne 'en') { throw 'English UI smoke test failed' }
            Set-UiLanguage 'ru'
            if ($btnApply.Text -ne (Get-UiText '⟦ApplyChanges⟧')) { throw 'Russian UI smoke test failed' }
            $probe = [PowerShell]::Create()
            try {
                $probe.Runspace = $script:BgRs
                [void]$probe.AddScript('Get-UiText (Format-Size 1024)')
                $reply = @($probe.Invoke())
                if ($reply.Count -ne 1 -or $reply[0] -ne (Get-UiText (Format-Size 1024)) -or $probe.HadErrors) { throw 'Worker smoke test failed' }
            } finally { $probe.Dispose() }
            $script:FxSound = $false
            Start-SoundGen
            if ($script:SoundGen -and -not (Wait-TestOperation $script:SoundGen.Handle 60000)) { throw 'Sound worker timed out' }
            Check-SoundGen
            if (-not (Test-SoundFiles)) { throw 'Sound generation failed' }
            $testFolder = [IO.Directory]::CreateDirectory((Join-Path $script:LogDir 'Тест файлов')).FullName
            $bytes = New-Object byte[] 1048576
            [IO.File]::WriteAllBytes((Join-Path $testFolder 'first.bin'),$bytes)
            [IO.File]::WriteAllBytes((Join-Path $testFolder 'copy.bin'),$bytes)
            $txtLf.Text = $testFolder
            $nudLf.Value = 1
            Invoke-LargeSearch
            if (-not (Wait-TestOperation $script:Bg.Handle 30000)) { throw 'Large search timed out' }
            Complete-Bg
            if ($lvL.Items.Count -ne 2) { throw 'Large search UI smoke test failed' }
            Set-MenuSelected 6
            [void]$lvD.Handle
            $txtDup.Text = $testFolder
            Invoke-DupSearch
            if (-not (Wait-TestOperation $script:Bg.Handle 30000)) { throw 'Duplicate search timed out' }
            Complete-Bg
            $script:dupTimer.Stop()
            while ($script:DupRender) { Step-DuplicateDisplay }
            if ($lvD.Items.Count -ne 2 -or $lvD.Groups.Count -ne 1) { throw 'Duplicate search UI smoke test failed' }
            $lvD.Items[0].Checked = $true
            if ($lvD.CheckedItems.Count -ne 1) { throw ("Duplicate selection guard failed. Checked=" + $lvD.CheckedItems.Count + ', members=' + $lvD.Groups[0].Items.Count) }
            Set-UiLanguage 'en'
            if ($lvD.CheckedItems.Count -ne 1 -or $lvD.Groups[0].Header -notlike 'Group 1*') { throw ("Duplicate localization failed: checked=" + $lvD.CheckedItems.Count + " groups=" + $lvD.Groups.Count + " header=" + $lvD.Groups[0].Header + " members=" + $lvD.Groups[0].Items.Count) }
            if ($UiTest) {
                . (Join-Path $PSScriptRoot 'Tests/UiScenarios.ps1')
                Test-UiScenarios
            }
            $script:SmokePassed = $true
        } catch { Write-Log ($_.Exception.Message + [Environment]::NewLine + $_.ScriptStackTrace) }
        $form.Close()
        return
    }
    # File tools must not wait for service and scheduled-task discovery.
    Start-SoundGen
    Set-MenuSelected 0
    $script:UiReady = $true
    Start-UpdateRequest
    if ($script:SoundsReady) { Play-Sound 'start' }
})

try {
    [void]$form.ShowDialog()
} catch {
    throw
}

Stop-UpdateRequest
$languageMenu.Dispose()
$script:dupTimer.Dispose()
$script:bgTimer.Dispose()
$script:fxTimer.Dispose()
$form.Dispose()
foreach ($font in $script:MetricFonts) { $font.Dispose() }
$script:InstanceLock.Dispose()
if ($SmokeTest) {
    if (-not $script:SmokePassed) { exit 1 }
    if ($UiTest) { exit 17 }
    $testDirectory = Get-Item -LiteralPath $script:LogDir
    if ($testDirectory.Parent.FullName -eq [IO.Path]::GetTempPath().TrimEnd('\') -and
        $testDirectory.Name -match '^WinOptimizer-test-[0-9a-f]{32}$' -and -not (Test-LinkPath $testDirectory.FullName)) {
        Remove-TreeSafe $testDirectory.FullName $true
    }
    exit 17
}
