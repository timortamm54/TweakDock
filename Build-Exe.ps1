# Run in Windows PowerShell 5.1. A successful build has passed the UI/worker smoke test.
[CmdletBinding()]
param([string]$Out,[switch]$StageForGuest)
if (-not $Out) { $Out = Join-Path $PSScriptRoot 'WinOptimizer.exe' }

$ErrorActionPreference = 'Stop'
if ($PSVersionTable.PSEdition -ne 'Desktop' -or $PSVersionTable.PSVersion -lt [version]'5.1') {
    throw 'Use Windows PowerShell 5.1 (powershell.exe).'
}
$Out = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Out)
if ([IO.Path]::GetExtension($Out) -ine '.exe') { throw 'Output must have an .exe extension.' }
$directory = [IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($Out)).FullName
$stage = [IO.Directory]::CreateDirectory((Join-Path $directory ('Проверка EXE ' + [guid]::NewGuid()))).FullName
$inputScript = Join-Path $stage 'BuildInput.ps1'
$candidate = Join-Path $stage 'WinOptimizer.exe'
Start-Transcript -Path (Join-Path $directory 'Build-Exe.log') -Append | Out-Null
try {
    $version = '1.0.18'
    if (-not (Get-Module -ListAvailable ps2exe | Where-Object Version -eq $version)) {
        $repo = Get-PSRepository PSGallery
        if ($repo.SourceLocation.TrimEnd('/') -ne 'https://www.powershellgallery.com/api/v2') { throw 'Unexpected PSGallery source.' }
        [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
        if (-not (Get-PackageProvider -ListAvailable NuGet -ErrorAction SilentlyContinue)) {
            Install-PackageProvider NuGet -Scope CurrentUser -MinimumVersion 2.8.5.201 -Force | Out-Null
        }
        Install-Module ps2exe -RequiredVersion $version -Scope CurrentUser -Repository PSGallery -Force
    }
    Import-Module ps2exe -RequiredVersion $version -ErrorAction Stop
    $compiler = Get-Command ps2exe\Invoke-PS2EXE -ErrorAction Stop
    $source = [IO.File]::ReadAllText((Join-Path $PSScriptRoot 'WinOptimizer.ps1'))
    # Only the tracked, literal includes are compiled into the executable.
    foreach ($part in @('Core/TweakState.ps1','Core/Localization.ps1','Core/Updates.ps1','Tests/UiScenarios.ps1')) {
        $marker = ". (Join-Path " + '$PSScriptRoot' + " '$part')"
        if (-not $source.Contains($marker)) { throw "Missing include: $part" }
        $source = $source.Replace($marker, [IO.File]::ReadAllText((Join-Path $PSScriptRoot $part)))
    }
    foreach ($lang in 'ru','en') {
        $resource = "Locales/$lang.json"
        $marker = "Get-Content -Raw -Encoding UTF8 -LiteralPath (Join-Path " + '$PSScriptRoot' + " '../$resource')"
        if (-not $source.Contains($marker)) { throw "Missing resource: $resource" }
        $json = [IO.File]::ReadAllText((Join-Path $PSScriptRoot $resource))
        $payload = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($json))
        $source = $source.Replace($marker, "[Text.Encoding]::UTF8.GetString([Convert]::FromBase64String('$payload'))")
    }
    $marker = "[IO.File]::ReadAllText((Join-Path " + '$PSScriptRoot' + " 'Core/FileSearch.cs'))"
    if (-not $source.Contains($marker)) { throw 'Missing file search include.' }
    $nativeSource = [IO.File]::ReadAllText((Join-Path $PSScriptRoot 'Core/FileSearch.cs'))
    $payload = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($nativeSource))
    $source = $source.Replace($marker, "[Text.Encoding]::UTF8.GetString([Convert]::FromBase64String('$payload'))")
    $tokens = $null; $errors = $null
    [void][Management.Automation.Language.Parser]::ParseInput($source,[ref]$tokens,[ref]$errors)
    if ($errors.Count) { throw ($errors -join [Environment]::NewLine) }
    [IO.File]::WriteAllText($inputScript,$source,(New-Object Text.UTF8Encoding($true)))
    & $compiler -inputFile $inputScript -outputFile $candidate -noConsole -STA -requireAdmin -supportOS -DPIAware -title WinOptimizer -product WinOptimizer -company Timortamm -version '1.1.0.0'
    if (-not (Test-Path -LiteralPath $candidate -PathType Leaf) -or (Get-Item -LiteralPath $candidate).Length -lt 4096) { throw 'Compiler produced no usable executable.' }
    [IO.File]::Delete($inputScript)
    if ($StageForGuest) {
        # Never replace an existing build or report success before a guest test.
        if ([IO.Path]::GetFileName($Out) -cne 'WinOptimizer.unverified.exe') { throw 'Specify a new WinOptimizer.unverified.exe path.' }
        [IO.File]::Move($candidate,$Out)
        Write-Warning "Unverified candidate for guest testing only: $Out"
        return
    }
    $process = Start-Process -FilePath $candidate -ArgumentList '-SmokeTest' -WorkingDirectory $stage -PassThru -WindowStyle Hidden
    try {
        if (-not $process.WaitForExit(420000)) { $process.Kill(); throw 'Standalone UI smoke test timed out.' }
        if ($process.ExitCode -ne 17) { throw "Standalone UI smoke test failed (exit $($process.ExitCode))." }
    } finally { $process.Dispose() }
    if ([IO.File]::Exists($Out)) { [IO.File]::Replace($candidate,$Out,[System.Management.Automation.Language.NullString]::Value) } else { [IO.File]::Move($candidate,$Out) }
    Write-Host "Verified: $Out ($((Get-Item -LiteralPath $Out).Length) bytes)"
} catch {
    Write-Host ("Build failed: " + $_.Exception.Message + [Environment]::NewLine + $_.ScriptStackTrace)
    Write-Host 'Check %TEMP%\WinOptimizer-test-*\log.txt and %TEMP%\WinOptimizer-startup.log for startup errors.'
    throw
} finally {
    # Delete only the two known build artifacts in this invocation's unique directory.
    foreach ($file in @($inputScript,$candidate)) { if ([IO.File]::Exists($file)) { [IO.File]::Delete($file) } }
    if (-not [IO.Directory]::GetFileSystemEntries($stage).Length) { [IO.Directory]::Delete($stage) }
    Stop-Transcript | Out-Null
}
