# TweakDock 1.1

**Настройка и диагностика Windows** · Windows settings and diagnostics

Кандидат проходит тесты. Предыдущий выпуск WinOptimizer RC1 обновляется вручную. / Candidate under test. Upgrade from WinOptimizer RC1 manually.

**[Скачать с GitHub Releases · Download from GitHub Releases](https://github.com/timortamm54/WinOptimizer/releases)** · [English](#english) · [MIT](LICENSE)

TweakDock помогает найти, чем занят диск, проверить состояние Windows 10 и 11 и выбрать системные настройки. Перед применением вы видите описание и риск каждого изменения.

![Главная страница TweakDock с демонстрационными показателями и переключателем языка](docs/images/preview-ru.png)

## Запуск

1. Откройте [Releases](https://github.com/timortamm54/WinOptimizer/releases). Выберите ZIP с программой для нужной версии. Пометка **Pre-release** означает тестовую версию.
2. Распакуйте ZIP в отдельную папку, запустите **TweakDock.exe** и подтвердите запрос Windows. При вводе данных другого администратора программа работает с его профилем.
3. Начните с диагностики. Перед изменениями проверьте список, создайте точку восстановления и сохраните важные данные.

Для запуска из исходников распакуйте весь архив и откройте **Run_Optimizer.bat**. Требуется Windows PowerShell 5.1. Язык меняется на главной странице в строке «Эффекты» и сохраняется между запусками.

![Меню с выбранным русским языком](docs/images/languages-ru-1.png)

## Возможности и ограничения

- Диагностика, анализ ПК, профили настроек и управление автозагрузкой. В разделе оптимизации можно отменить последний набор твиков.
- Поиск показывает до 500 крупных файлов и до 400 групп дубликатов. Содержимое проверяется с помощью SHA‑256 и побайтового сравнения. Отмена вывода очищает список. Оставьте хотя бы одну копию. Если сохраняемая копия исчезла или изменилась, группа пропускается.
- **Переместить в корзину** освобождает место только после её очистки. **Удалить навсегда…** требует отдельного подтверждения списка и размера. Восстановление через программу невозможно.
- Поддерживаются локальные пути с буквой диска. Системные файлы и ссылки пропускаются. Для перемещения в Корзину нужен фиксированный диск.
- Отмена твиков не восстанавливает очищенные кэши, Корзину, автозагрузку и удалённые приложения. Удаление приложений затрагивает все учётные записи и новые профили.
- При запуске программа проверяет GitHub Releases. Стабильная версия предлагает только более новые стабильные выпуски. «Отложить» скрывает уведомление до следующего запуска. «Скачать» сохраняет подходящий ZIP во временной папке после проверки SHA‑256. Подпись издателя не проверяется, установка выполняется вручную.
- Настройки, звуки и журнал хранятся в `%ProgramData%\WinOptimizer`. В журнал могут попасть пути к файлам. Проверьте его перед отправкой.

[Подробная инструкция](USAGE.md) · [Сборка](BUILD.md) · [Изменения](CHANGELOG.md) · [Проверки](TESTING.md)

## English

**[Download TweakDock](https://github.com/timortamm54/WinOptimizer/releases)** for Windows 10 and 11. Inspect disk usage, review system settings and choose which changes to apply.

![TweakDock dashboard with sample data](docs/images/preview-en.png)

1. Choose the application ZIP on the release page. **Pre-release** builds are for testing.
2. Extract it to a new folder, open **TweakDock.exe** and approve the Windows prompt. Using another administrator’s credentials selects that user’s profile.
3. On the home page, scroll to the effects row and select **English**. Your choice is saved. Review the selected changes, back up important data and create a restore point before applying them.

![Language menu with English selected](docs/images/languages-en-1.5.png)

To run from source, keep the full archive contents together and open **Run_Optimizer.bat**. Windows PowerShell 5.1 is required.

- Review diagnostics, optimization profiles and startup entries. **Undo last batch** restores the last set of system tweaks. It does not undo startup edits, cleanup or app removal. Removing apps affects all users and new profiles.
- Search local drives for up to 500 large files and 400 groups of duplicates. Files are checked using SHA‑256 and byte comparisons. System files and links are skipped. Keep one copy per group. Recycling requires a fixed drive. Empty the Recycle Bin to free space. **Delete permanently…** requires a separate confirmation and cannot be undone. Missing or changed retained copies block removal.
- At launch, TweakDock checks GitHub Releases in the background. Stable builds skip previews. **Later** dismisses the notice until the next launch. **Download** saves a compatible ZIP to the temporary folder after a checksum check. Installation is manual because the publisher’s signature is not verified.
- Settings, sounds and logs are stored in `%ProgramData%\WinOptimizer`. Logs may include local paths. Review them before sharing.
