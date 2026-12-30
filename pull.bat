@echo off
setlocal
cd /d "%~dp0"

REM Novoline Phone Sync (HarmonyOS) <- GitHub one-click pull (fetch + merge remote main)
REM Usage: pull.bat           (fast-forward if possible, otherwise rebase)
REM        pull.bat -Rebase   (force rebase onto remote)
REM        pull.bat -NoRebase (never rebase; just report a conflict)

set "PROXY=http://127.0.0.1:7890"
set "REMOTE=origin"
set "BRANCH=main"
set "MODE=ff"
if /i "%~1"=="-Rebase"   set "MODE=rebase"
if /i "%~1"=="-NoRebase" set "MODE=no"

where git >nul 2>nul
if errorlevel 1 goto :git_missing

git rev-parse --is-inside-work-tree >nul 2>nul
if errorlevel 1 goto :not_repository

git remote get-url "%REMOTE%" >nul 2>nul
if errorlevel 1 goto :missing_remote

REM Uncommitted changes would block the merge: ask the user to commit or stash first.
git status --porcelain > "%TEMP%\novoline_phone_harmony_pull_status.txt" 2>nul
for /f "usebackq delims=" %%L in ("%TEMP%\novoline_phone_harmony_pull_status.txt") do goto :dirty_tree
echo [INFO] working tree clean.

echo [INFO] fetching %REMOTE% ...
git -c "http.proxy=%PROXY%" fetch %REMOTE%
if errorlevel 1 (
    echo [WARN] proxy fetch failed, trying direct...
    git -c "http.proxy=" fetch %REMOTE%
    if errorlevel 1 goto :fetch_failed
)
echo [OK] fetched.

REM How far behind are we?
for /f "delims=" %%C in ('git rev-list --count HEAD..%REMOTE%/%BRANCH% 2^>nul') do set "BEHIND=%%C"
if "%BEHIND%"=="0" (
    echo [INFO] already up to date with %REMOTE%/%BRANCH%.
    goto :done
)
echo [INFO] %BEHIND% new commit(s) on %REMOTE%/%BRANCH%.

if "%MODE%"=="rebase" goto :do_rebase
if "%MODE%"=="no"     goto :do_ff

:do_ff
git -c "http.proxy=%PROXY%" pull --ff-only %REMOTE% %BRANCH%
if errorlevel 1 goto :ff_failed
goto :done

:ff_failed
echo [WARN] fast-forward not possible (local commits diverge from remote).
echo [WARN] trying rebase onto %REMOTE%/%BRANCH% ...
goto :do_rebase

:do_rebase
git -c "http.proxy=%PROXY%" pull --rebase %REMOTE% %BRANCH%
if errorlevel 1 goto :rebase_failed
goto :done

:rebase_failed
echo [ERROR] rebase failed. Resolve conflicts, then:
echo    git rebase --continue   or   git rebase --abort
pause
exit /b 1

:done
echo.
echo [DONE] synced with https://github.com/BoostingLifeXD/Novoline-Phone-Sync-HarmonyOS
pause
exit /b 0

:dirty_tree
echo [ERROR] you have uncommitted changes. Commit or stash them first:
echo    git stash        (or)   push.bat
pause
exit /b 1

:git_missing
echo [ERROR] git not found in PATH.
pause
exit /b 1

:not_repository
echo [ERROR] this folder is not a git repository.
pause
exit /b 1

:missing_remote
echo [ERROR] remote "%REMOTE%" is not configured.
pause
exit /b 1

:fetch_failed
echo [ERROR] fetch failed. Check network / GitHub login / proxy.
pause
exit /b 1
