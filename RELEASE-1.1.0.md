# WinOptimizer 1.1

## RU · Что изменилось

- Список дубликатов заполняется порциями. Вывод можно отменить.
- Язык можно сменить без перезапуска. Меню выделяет текущий язык.
- В узком окне карточки переносятся, а в диалогах длинный текст можно прокручивать.
- При запуске фоновая проверка ищет новые выпуски на GitHub. Загрузка начинается по кнопке «Скачать». «Отложить» скрывает предложение до следующего запуска.
- Для системных твиков сохраняется исходное состояние. Программа проверяет результат и позволяет отменить последний набор.

## Как скачать и запустить

1. В разделе **Assets** выберите **WinOptimizer-1.1.0.zip** с программой. Архив **WinOptimizer-1.1.0-source.zip** предназначен для сборки из исходников.
2. Распакуйте программу в новую папку. Закройте предыдущую версию и запустите **WinOptimizer.exe**. Проверьте путь в запросе Windows.
3. Начните с диагностики. Перед изменениями создайте точку восстановления. Настройки и журнал сохраняются в `%ProgramData%\WinOptimizer`.

## Что проверено

На предыдущем кандидате в Windows 10 LTSC 19044 проверены запуск EXE без исходников, поиск крупных файлов и дубликатов, отмена, интерфейс RU/EN, предложение обновления и работа без сети. Пять настроек оболочки применены и возвращены к исходным значениям. В итоговом прогоне Проводник сохранил тот же процесс, приложения отвечали. В раннем прогоне до применения настроек зарегистрированы два события ServiceHang службы NcbService. В двух следующих прогонах они не повторились.

На промежуточной сборке `e636f85` в Windows 11 при 150% проверены запуск, дубликаты, отмена и возврат девяти настроек. Стабильный выпуск отложен до повторных проверок окончательного EXE на обеих системах.

## Известные ограничения

- ZIP и EXE не подписаны издателем. Контрольная сумма из GitHub позволяет проверить целостность архива. Установка выполняется вручную.
- Вывод ограничен 500 крупными файлами и 400 группами дубликатов. На больших списках переключение языка может занимать несколько секунд.
- Для отдельных изменений оболочки может потребоваться выход из системы. Отмена набора не возвращает удалённые приложения, очищенные кэши или содержимое Корзины.
- Охват тестов ограничен указанными сборками Windows. Программное увеличение шрифта и реальный масштаб Windows проверяются отдельно.

## EN · What changed

- Duplicate results appear in batches. Canceling keeps the files in place.
- Switch languages without restarting. The menu highlights the active language.
- The dashboard adapts to narrow windows and long messages scroll.
- Update checks run in the background. Downloads require your approval. Install manually after reviewing the release.

### Download and run

Extract **WinOptimizer-1.1.0.zip** to a new folder and run **WinOptimizer.exe**. Select **English** in the effects row. Back up your data and review changes first.

### Tests

On an earlier candidate running Windows 10 LTSC build 19044, the standalone EXE passed RU/EN layout, file search, cancellation, update notice and offline tests. All five shell settings were restored. Explorer kept its process ID. Two NcbService hang reports occurred before settings changed in an earlier run. Neither recurred in two subsequent tests. Windows 11 at 150% passed startup, duplicate search, cancellation and rollback of nine settings on interim build `e636f85`. Stable release is on hold pending verification of the final EXE on both systems.

### Limitations

The application is unsigned. Installation is manual. Undo covers the last batch of tweaks only. File search shows up to 500 large files and 400 groups of duplicates. Language changes can take several seconds with large lists. Some shell changes require signing out. Font simulation and actual Windows scaling are separate tests.
