<p align="center">
  <img src="docs/images/header.svg" width="100%" alt="TweakDock — настройка и диагностика Windows 10 и 11">
</p>

<p align="center">
  <a href="https://github.com/timortamm54/TweakDock/releases/latest"><img src="docs/images/download.svg" width="348" alt="Скачать последнюю версию TweakDock"></a>
</p>

<p align="center">
  <a href="https://timortamm54.github.io/TweakDock/"><strong>Официальный сайт TweakDock</strong></a> &nbsp; · &nbsp;
  <a href="https://github.com/timortamm54/TweakDock/releases/download/v1.1.0/TweakDock-1.1.0.zip"><strong>Скачать ZIP · v1.1.0</strong></a> &nbsp; · &nbsp;
  <a href="https://github.com/timortamm54/TweakDock/releases/latest">Последний релиз</a> &nbsp; · &nbsp;
  <a href="https://github.com/timortamm54/TweakDock/releases/tag/v1.1.0#:~:text=%D0%A7%D1%82%D0%BE%20%D0%BF%D1%80%D0%BE%D0%B2%D0%B5%D1%80%D0%B5%D0%BD%D0%BE"><strong>Что проверено и ограничения</strong></a> &nbsp; · &nbsp;
  <a href="#english">English</a> &nbsp; · &nbsp;
  <a href="LICENSE">MIT</a>
</p>

**TweakDock** (ранее WinOptimizer) помогает узнать, чем занят диск, проверить состояние Windows и настроить систему. Для каждой системной настройки указаны её назначение и уровень риска.

![Главная страница TweakDock 1.1.0 в Windows 11 с показателями памяти, диска и времени работы](docs/images/home.png)

## Быстрый старт

1. Откройте **[последний выпуск](https://github.com/timortamm54/TweakDock/releases/latest)**. В разделе **Assets** скачайте ZIP с программой, без `-source` в имени.
2. Распакуйте архив в отдельную папку и запустите **`TweakDock.exe`**. Программа запрашивает права администратора. У версии 1.1.0 нет цифровой подписи. Сверить SHA-256 можно на [странице выпуска](https://github.com/timortamm54/TweakDock/releases/tag/v1.1.0).
3. Начните с **«Диагностики»** или **«Анализа ПК»**. Перед изменением настроек просмотрите выбранные пункты, сохраните важные данные и создайте точку восстановления.

> **Переход с WinOptimizer.** Закройте старую программу и запустите TweakDock из новой папки. Установка выполняется вручную. Настройки, журнал и данные отката остаются в `%ProgramData%\WinOptimizer`.

## Возможности

| Задача | Что можно сделать |
| --- | --- |
| Проверить ПК | Посмотреть загрузку памяти, свободное место и время работы Windows. Получить рекомендации по настройке. |
| Освободить место | Найти крупные файлы, открыть их папки и выбрать временные файлы для очистки. |
| Найти дубликаты | Сравнить содержимое файлов с помощью SHA-256 и побайтовой проверки. Перед удалением программа повторно проверяет сохраняемую копию. |
| Настроить Windows | Выбрать профиль или отдельные параметры, проверить уровень риска и при необходимости отменить последний набор настроек. |
| Управлять запуском | Просмотреть автозагрузку и отключить ненужные записи. |
| Настроить интерфейс | Выбрать русский или английский язык, светлую или тёмную тему, включить звуки и анимации. |

### Поиск дубликатов

На скриншоте показана проверка 382 тестовых файлов в Windows 10. Найдена 191 группа. В каждой паре одна копия остаётся на диске.

![Дубликаты в TweakDock 1.1.0 — группы файлов, размеры и отдельные кнопки для корзины и удаления навсегда](docs/images/duplicates.png)

> [!IMPORTANT]
> После перемещения в Корзину место освободится только при её очистке. **«Удалить навсегда…»** требует отдельного подтверждения. Откат системных настроек не восстанавливает удалённые файлы и приложения.

<details>
<summary><strong>Ограничения и обновления</strong></summary>

- В списке результатов отображается до 500 крупных файлов и до 400 групп дубликатов. Поиск работает на локальных дисках с назначенной буквой. Системные файлы и ссылки пропускаются.
- Если сохраняемая копия изменилась или исчезла, программа пропускает группу. Перемещение в Корзину доступно на несъёмных дисках.
- Удаление приложений затрагивает все учётные записи и новые профили. Изменения автозагрузки и очистка не входят в откат настроек.
- При запуске стабильная версия проверяет GitHub Releases в фоне и предлагает только новые стабильные выпуски. Загрузка начинается по вашему выбору. Установка ручная.

</details>

## Исходники и документация

Для версии **1.1.0** используйте [исходники по тегу](https://github.com/timortamm54/TweakDock/tree/v1.1.0) или [архив исходников](https://github.com/timortamm54/TweakDock/releases/download/v1.1.0/TweakDock-1.1.0-source.zip).

Для запуска из исходников распакуйте весь архив и откройте `Run_Optimizer.bat`. Требуется Windows PowerShell 5.1.

[Руководство](https://github.com/timortamm54/TweakDock/blob/v1.1.0/USAGE.md) · [Сборка EXE](https://github.com/timortamm54/TweakDock/blob/v1.1.0/BUILD.md) · [История изменений](https://github.com/timortamm54/TweakDock/blob/v1.1.0/CHANGELOG.md) · [Сообщить об ошибке](https://github.com/timortamm54/TweakDock/issues)

## English

**TweakDock**, formerly WinOptimizer, helps you check Windows 10 and 11, find large and duplicate files, manage startup apps and review system tweaks before applying them.

**[Download the latest release](https://github.com/timortamm54/TweakDock/releases/latest)** · [Download v1.1.0 ZIP](https://github.com/timortamm54/TweakDock/releases/download/v1.1.0/TweakDock-1.1.0.zip) · [Source code for v1.1.0](https://github.com/timortamm54/TweakDock/tree/v1.1.0)

1. Close WinOptimizer if it is running. Extract the application ZIP to a new folder and run **`TweakDock.exe`** as administrator. Version 1.1.0 is unsigned. The release page lists SHA-256 checksums.
2. Scroll down on the home page and select **English** next to the sound toggle. Your choice is saved.
3. Review the selected changes, back up important files and create a restore point. Undo applies to the last batch of tweaks. It cannot recover deleted files, removed apps or startup changes.

![TweakDock 1.1.0 in English with quick actions, theme controls and the language selector](docs/images/english.png)

Stable builds check GitHub for newer stable releases. Downloads require your approval. Install updates manually, including the first upgrade from WinOptimizer.

---

[Timortamm](https://github.com/timortamm54) · [MIT License](LICENSE)
