@echo off
setlocal
cd /d "%~dp0"

REM Novoline Phone Sync (HarmonyOS) -> GitHub one-click push
REM Usage: push.bat            (auto commit message with date/time)
REM        push.bat "message"  (custom commit message)
REM        push.bat -NoCommit   (push without creating a commit)

set "PROXY=http://127.0.0.1:7890"
set "REMOTE=origin"
set "BRANCH=main"
set "NO_COMMIT=0"
set "CURRENT_BRANCH="
set "MSG=%~1"
if /i "%~1"=="-NoCommit" set "NO_COMMIT=1"
if "%NO_COMMIT%"=="0" if "%MSG%"=="" set "MSG=update %DATE% %TIME%"

where git >nul 2>nul
if errorlevel 1 goto :git_missing

git rev-parse --is-inside-work-tree >nul 2>nul
if errorlevel 1 goto :not_repository

git symbolic-ref --quiet --short HEAD >nul 2>nul
if errorlevel 1 goto :detached_head
for /f "delims=" %%B in ('git symbolic-ref --quiet --short HEAD') do set "CURRENT_BRANCH=%%B"
if not "%CURRENT_BRANCH%"=="%BRANCH%" goto :wrong_branch

git remote get-url "%REMOTE%" >nul 2>nul
if errorlevel 1 goto :missing_remote

if "%NO_COMMIT%"=="1" goto :push

git add -A
if errorlevel 1 goto :add_failed

git diff --cached --quiet
if errorlevel 2 goto :diff_failed
if errorlevel 1 goto :commit_changes
echo [INFO] no changes to commit.
goto :push

:commit_changes
git commit -m "%MSG%"
if errorlevel 1 goto :commit_failed
echo [OK] committed: %MSG%

:push
echo [INFO] pushing to %REMOTE%/%BRANCH% ...
git -c "http.proxy=%PROXY%" push %REMOTE% %BRANCH%
if errorlevel 1 (
    echo [WARN] proxy push failed, trying direct...
    git -c "http.proxy=" push %REMOTE% %BRANCH%
    if errorlevel 1 goto :push_failed
)

echo.
echo [DONE] pushed to https://github.com/BoostingLifeXD/Novoline-Phone-Sync-HarmonyOS
pause
exit /b 0

:git_missing
echo [ERROR] git not found in PATH.
goto :failed

:not_repository
echo [ERROR] current directory is not a Git repository.
goto :failed

:detached_head
echo [ERROR] detached HEAD; switch to %BRANCH% before pushing.
goto :failed

:wrong_branch
echo [ERROR] current branch is %CURRENT_BRANCH%; this script only pushes %BRANCH%.
goto :failed

:missing_remote
echo [ERROR] remote %REMOTE% is not configured.
goto :failed

:add_failed
echo [ERROR] git add failed.
goto :failed

:diff_failed
echo [ERROR] git diff --cached failed.
goto :failed

:commit_failed
echo [ERROR] git commit failed.
goto :failed

:push_failed
echo [ERROR] push failed. Check network / GitHub login.

:failed
pause
exit /b 1
