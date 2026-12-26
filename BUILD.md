# Сборка WinOptimizer 1.1

Запускайте сборку из доверенной папки проекта в интерактивном сеансе Windows с доступом к рабочему столу. Используйте 64-разрядный Windows PowerShell 5.1 (`powershell.exe`), Windows Forms, .NET Framework и [PS2EXE](https://github.com/MScholtes/PS2EXE) 1.0.18. PowerShell 7 не используется. Закройте прошлый EXE, если собираете поверх него.

## Подготовка

В корне должны находиться `Build-Exe.ps1`, `WinOptimizer.ps1`, `Core\TweakState.ps1`, `Core\Localization.ps1`, `Core\Updates.ps1`, `Tests\UiScenarios.ps1`, `Core\FileSearch.cs`, `Locales\ru.json` и `Locales\en.json`. Сохраните кодировку UTF-8 с BOM для PS1.

```powershell
$PSVersionTable.PSVersion
Get-Module -ListAvailable ps2exe | Select-Object Name,Version,Path
powershell.exe -STA -NoProfile -ExecutionPolicy Bypass -File ".\Tests\Test-WinOptimizer.ps1"
```

При отсутствии требуемой версии скрипт проверяет адрес PSGallery, включает TLS 1.2 для процесса и при необходимости устанавливает провайдер NuGet и модуль для текущего пользователя. Потребуются PowerShellGet, PackageManagement и доступ к сети. Для сборки без сети заранее подготовьте проверенную копию модуля 1.0.18 в каталоге из `$env:PSModulePath`. На компьютере, где будет запускаться готовый EXE, PS2EXE не нужен.

## Команда сборки

```powershell
powershell.exe -STA -NoProfile -ExecutionPolicy Bypass -File ".\Build-Exe.ps1"
```

По умолчанию результат записывается рядом с `Build-Exe.ps1`. Для другого расположения используйте отдельное имя файла.

```powershell
powershell.exe -STA -NoProfile -ExecutionPolicy Bypass -File ".\Build-Exe.ps1" -Out ".\Моя сборка\WinOptimizer.exe"
```

Скрипт встраивает модули исходного кода и сценарий интерфейса, оба словаря и C# в промежуточный PS1. После синтаксической проверки компилятор создаёт оконный EXE с параметрами `-STA -noConsole -requireAdmin -supportOS -DPIAware`. Временная папка содержит пробел и кириллицу.

После компиляции проверяются наличие и размер файла. Промежуточный PS1 удаляется до запуска EXE с `-SmokeTest`. При появлении UAC подтвердите запуск своего тестового файла. Тест открывает и закрывает форму, читает список параметров, проверяет интерфейс, фоновые операции, поиск и создание звуков на искусственных данных. Он не применяет настройки системы.

Успех требует выхода тестового процесса с кодом **17** в пределах 420 секунд. Это специальный код самопроверки. Сама сборка должна завершиться с кодом **0** и строкой `Verified`. Только после самопроверки заменяется предыдущий EXE. Проверьте размер, версию и контрольную сумму нового файла.

```powershell
Get-Item .\WinOptimizer.exe | Select-Object Length,VersionInfo
Get-FileHash .\WinOptimizer.exe -Algorithm SHA256
```

## Проверка окна и поиска без изменения системы

В тестовой ВМ запустите в Windows PowerShell из каталога сборки

```powershell
$exe = Join-Path $PWD 'WinOptimizer.exe'
$run = Start-Process -FilePath $exe -ArgumentList '-UiTest' -PassThru -Wait
$run.ExitCode
$dir = Get-ChildItem -LiteralPath $env:TEMP -Directory -Filter 'WinOptimizer-test-*' |
    Sort-Object LastWriteTime -Descending | Select-Object -First 1
Get-Content -LiteralPath (Join-Path $dir.FullName 'log.txt') -Encoding UTF8
```

Подтвердите UAC под той же учётной записью. Дождитесь закрытия окна. Код 17 и строки `QA` в журнале этого запуска означают успешную расширенную проверку. Для исходной версии запустите `powershell.exe -STA -NoProfile -ExecutionPolicy Bypass -File .\WinOptimizer.ps1 -UiTest` из корня проекта.

Сценарий читает состояние настроек, создаёт собственные образцы, выполняет поиск, проверяет смену языка, отмену вывода, размеры элементов и диалоги. Временная папка со снимками PNG, звуками, журналом и файлами остаётся на диске. Обычный запуск выполняется без параметров.

## Если сборка остановилась

- Посмотрите `Build-Exe.log` в папке результата, включая конец последнего сеанса. До начала записи журнала ошибки пути или неподходящей версии PowerShell видны в консоли.
- При отказе самопроверки проверьте `%TEMP%\WinOptimizer-test-*\log.txt` и `%TEMP%\WinOptimizer-startup.log`. Не считайте старый EXE свидетельством успешной пересборки.
- Если недоступен PSGallery, проверьте регистрацию доверенного источника и доступ через прокси. Не отключайте защитные механизмы Windows.
- Отмена UAC, отсутствие интерактивного рабочего стола и запрет динамической компиляции C# могут препятствовать проверке. До выпуска повторите [проверки на чистых системах](TESTING.md). Скрипт не подписывает EXE и не публикует релиз.

## Сборка для испытаний в ВМ

Параметр `-StageForGuest -Out .\staging\WinOptimizer.unverified.exe` создаёт новый непроверенный файл для отдельной ВМ. Он не запускает программу на основном ПК, не заменяет прошлую сборку и не выдаёт отметку Verified. Для испытания скопируйте этот файл под именем WinOptimizer.exe в тестовый ZIP, проверьте хеш при переносе и выполните `-UiTest` и обычный запуск в гостевой Windows. Сохраните результаты вместе с хешем EXE. Встроенный запрос прав администратора действует и в этой сборке.
