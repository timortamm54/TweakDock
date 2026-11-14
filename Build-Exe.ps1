# Сборка WinOptimizer.exe из исходного кода (необязательно).
# Нужен модуль ps2exe: https://github.com/MScholtes/PS2EXE (устанавливается автоматически).
# Запуск:  powershell -NoProfile -ExecutionPolicy Bypass -File .\Build-Exe.ps1
param([string]$Out = (Join-Path $PSScriptRoot 'WinOptimizer.exe'))

$src = Join-Path $PSScriptRoot 'WinOptimizer.ps1'
if (-not (Test-Path -LiteralPath $src)) { throw "Не найден файл $src" }
if (-not (Get-Module -ListAvailable -Name ps2exe)) {
    Install-Module ps2exe -Scope CurrentUser -Force
}
Import-Module ps2exe
Invoke-PS2EXE -inputFile $src -outputFile $Out -noConsole -requireAdmin -title 'Оптимизатор Windows' -version '1.0.0.0'
Write-Host "Готово: $Out"
