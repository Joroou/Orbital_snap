@echo off
chcp 65001 >nul
cd /d "%~dp0"

git rev-parse --is-inside-work-tree >nul 2>&1
if errorlevel 1 (
    echo [Ошибка] Эта папка не является Git-репозиторием.
    pause
    exit /b 1
)

echo ========================================
echo  Текущая ветка:
git branch --show-current
echo ========================================
echo  Изменения в файлах:
echo ========================================
git status --short
echo.

git status --porcelain | findstr . >nul
if errorlevel 1 (
    echo Локальных изменений нет.
    echo.
    set /p "PUSH_ONLY=Отправить уже сделанные коммиты (git push)? [Y/N]: "
    if /i "%PUSH_ONLY%"=="Y" goto do_push
    pause
    exit /b 0
)

echo --- Статистика изменений ---
git diff --stat
echo.

set "COMMIT_MSG="
set /p "COMMIT_MSG=Введите сообщение коммита (пусто = отмена): "
if "%COMMIT_MSG%"=="" (
    echo Отменено.
    pause
    exit /b 0
)

echo.
echo Коммит: "%COMMIT_MSG%"
set /p "CONFIRM=Добавить все изменения и отправить на Git? [Y/N]: "
if /i not "%CONFIRM%"=="Y" (
    echo Отправка отменена.
    pause
    exit /b 0
)

echo.
echo [1/3] Добавляем файлы (git add -A)...
git add -A
if errorlevel 1 goto error

echo [2/3] Создаем коммит...
git commit -m "%COMMIT_MSG%"
if errorlevel 1 goto error

:do_push
echo [3/3] Отправляем в репозиторий (git push)...
git push
if errorlevel 1 goto error

echo.
echo [Готово] Изменения успешно отправлены!
pause
exit /b 0

:error
echo.
echo [Ошибка] Операция не выполнена. Проверьте вывод выше.
pause
exit /b 1