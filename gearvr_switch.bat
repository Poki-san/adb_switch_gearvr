@echo off
setlocal EnableExtensions EnableDelayedExpansion

rem gearvr_switch.bat - disable / enable Samsung Gear VR services over ADB.
rem With Gear VR services disabled the phone no longer switches to VR mode when
rem docked in the headset, so the headset can be used as a plain dock/holder
rem (NOLO, Cardboard, etc.).
rem Run without arguments for an interactive menu.

set "SCRIPT_DIR=%~dp0"
set "PKG_FILE=%SCRIPT_DIR%gearvr_packages.txt"
set "STRONG_FILE=%SCRIPT_DIR%gearvr_strong_packages.txt"
set "QUIRK_FILE=%SCRIPT_DIR%gearvr_quirk_packages.txt"
set "META_FILE=%SCRIPT_DIR%gearvr_meta_fix.txt"
set "STATE_FILE=%SCRIPT_DIR%.gearvr_state"
set "LISTENER=com.samsung.android.hmt.vrsvc/com.samsung.android.hmt.vrsvc.service.NotificationListener"
set "RESULT=0"
set "ACTION=%~1"

if /I "%ACTION%"=="" goto :menu
if /I "%ACTION%"=="off" set "ACTION=disable"
if /I "%ACTION%"=="on" set "ACTION=enable"
if /I "%ACTION%"=="disable" goto :run
if /I "%ACTION%"=="enable" goto :run
if /I "%ACTION%"=="status" goto :run
if /I "%ACTION%"=="wizard" goto :run
if /I "%ACTION%"=="fix" set "ACTION=wizard" & goto :run
if /I "%ACTION%"=="help" goto :usage
if /I "%ACTION%"=="-h" goto :usage
if /I "%ACTION%"=="--help" goto :usage
echo Unknown command: %ACTION%
set "RESULT=2"
goto :usage

:menu
set "INTERACTIVE=1"
echo ==========================================================
echo   Gear VR services switch
echo ==========================================================
echo   1 - Disable Gear VR services (phone stays in normal mode)
echo   2 - Enable Gear VR services
echo   3 - Show status
echo   4 - Clear the setup wizard after the first dock
echo   0 - Exit
echo.
set "CHOICE="
set /p "CHOICE=Enter 1-4 (or 0 to exit): "
if "%CHOICE%"=="1" (set "ACTION=disable" & goto :run)
if "%CHOICE%"=="2" (set "ACTION=enable" & goto :run)
if "%CHOICE%"=="3" (set "ACTION=status" & goto :run)
if "%CHOICE%"=="4" (set "ACTION=wizard" & goto :run)
if "%CHOICE%"=="0" (set "INTERACTIVE=" & goto :done)
echo.
goto :menu

:run
call :find_adb
if errorlevel 1 goto :abort
call :check_device
if errorlevel 1 goto :abort
call :load_packages
if errorlevel 1 goto :abort
call :fetch_lists
if errorlevel 1 goto :abort

if /I "%ACTION%"=="status" goto :show_status
if /I "%ACTION%"=="wizard" goto :do_wizard

echo.
if /I "%ACTION%"=="disable" (
    echo Disabling Gear VR services on !SERIAL! ...
) else (
    echo Enabling Gear VR services on !SERIAL! ...
)
echo.
if /I "%ACTION%"=="disable" (
    for /l %%I in (1,1,!PKG_COUNT!) do call :process_normal "!PKG_%%I!"
    for /l %%I in (1,1,!STRONG_COUNT!) do call :process_strong_off "!STRONG_%%I!"
    call :ensure_quirk_disabled
    call :ensure_meta_factory
    rem Leave VR mode immediately if it is running right now.
    "%ADB%" shell input keyevent KEYCODE_HOME >nul 2>nul
) else (
    for /l %%I in (1,1,!STRONG_COUNT!) do call :process_strong_on "!STRONG_%%I!"
    for /l %%I in (1,1,!PKG_COUNT!) do call :process_normal "!PKG_%%I!"
    call :ensure_quirk_disabled
    call :ensure_meta_factory
    call :ensure_oculus_enabled
)
echo.

:enable_hint
if /I "%ACTION%"=="enable" (
    echo   The first dock after enable may show the Gear VR setup wizard once:
    echo   reinstalling the service wipes its internal setup flag. Undock and run:
    echo   %~nx0 wizard
    echo.
)
goto :show_status

:do_wizard
echo.
echo Clearing the Gear VR setup wizard flag on !SERIAL! ...
echo.
call :ensure_meta_factory
call :ensure_oculus_enabled
call :ensure_wizard_flag
echo.

:show_status
call :print_status
goto :cleanup

:abort
set "RESULT=1"

:cleanup
if defined TMP_ALL del /f /q "%TMP_ALL%" >nul 2>nul
if defined TMP_DIS del /f /q "%TMP_DIS%" >nul 2>nul
if defined TMP_USR del /f /q "%TMP_USR%" >nul 2>nul
if defined TMP_OUT del /f /q "%TMP_OUT%" >nul 2>nul
if defined TMP_DUMP del /f /q "%TMP_DUMP%" >nul 2>nul
if defined TMP_PERM del /f /q "%TMP_PERM%" >nul 2>nul
if not "%RESULT%"=="0" (
    echo.
    echo Finished with errors.
)
goto :done

:done
if defined INTERACTIVE pause
endlocal & exit /b %RESULT%

:usage
echo.
echo Usage: %~nx0 [disable^|enable^|status^|wizard]
echo.
echo   disable   Disable Gear VR services (no VR mode when docked)
echo   enable    Re-enable Gear VR services
echo   status    Show the current state of the Gear VR packages
echo   wizard    Clear "setup wizard required" after the first dock
echo.
echo Run without arguments for an interactive menu.
echo Package lists: %PKG_FILE%, %STRONG_FILE%
echo.
echo Both disable and enable revert the Meta apps (com.facebook.system,
echo com.facebook.appmanager) to their factory version - their updates break
echo the Oculus app (black screen, "Oculus requires installation").
echo enable also makes sure com.oculus.horizon and the Gear VR setup wizard
echo are enabled.
echo.
echo After disable - enable the very first dock may show the Gear VR setup wizard
echo once: reinstalling the service wipes the private setting the service uses to
echo remember that setup was completed. Dock once, remove the phone and run
echo "wizard" - the next dock goes straight to VR.
goto :done

:find_adb
set "ADB="
if exist "%SCRIPT_DIR%platform-tools-windows\adb.exe" set "ADB=%SCRIPT_DIR%platform-tools-windows\adb.exe"
if not defined ADB (
    for /f "delims=" %%A in ('where adb.exe 2^>nul') do if not defined ADB set "ADB=%%A"
)
if not defined ADB (
    for /f "delims=" %%A in ('where adb 2^>nul') do if not defined ADB set "ADB=%%A"
)
if not defined ADB (
    echo [ERROR] adb.exe not found.
    echo         Put platform-tools-windows next to this script or add adb to PATH.
    exit /b 1
)
exit /b 0

:check_device
"%ADB%" get-state >nul 2>nul
if errorlevel 1 (
    echo [ERROR] No device in "device" state.
    echo.
    "%ADB%" devices
    echo.
    echo Make sure USB debugging is enabled on the phone and the RSA prompt is accepted.
    echo If several devices are connected, set ANDROID_SERIAL to the target serial.
    exit /b 1
)
set "SERIAL="
for /f "usebackq delims=" %%S in (`"%ADB%" get-serialno 2^>nul`) do set "SERIAL=%%S"
if not defined SERIAL set "SERIAL=unknown"
exit /b 0

:load_packages
set "PKG_COUNT=0"
set "STRONG_COUNT=0"
set "QUIRK_COUNT=0"
set "META_COUNT=0"
call :load_list "%PKG_FILE%" PKG
if errorlevel 1 exit /b 1
call :load_list "%STRONG_FILE%" STRONG
if errorlevel 1 exit /b 1
call :load_list "%QUIRK_FILE%" QUIRK
if errorlevel 1 exit /b 1
call :load_list "%META_FILE%" META
if errorlevel 1 exit /b 1
if "%PKG_COUNT%%STRONG_COUNT%"=="00" (
    echo [ERROR] No packages defined in %PKG_FILE% or %STRONG_FILE%
    exit /b 1
)
exit /b 0

:load_list
rem %1 = file, %2 = variable prefix
if not exist "%~1" (
    echo [ERROR] Package list not found: %~1
    exit /b 1
)
for /f "usebackq eol=# tokens=1" %%P in ("%~1") do (
    set /a %~2_COUNT+=1
    set "%~2_!%~2_COUNT!=%%P"
)
exit /b 0

:fetch_lists
if defined TMP_ALL del /f /q "%TMP_ALL%" >nul 2>nul
if defined TMP_DIS del /f /q "%TMP_DIS%" >nul 2>nul
if defined TMP_USR del /f /q "%TMP_USR%" >nul 2>nul
set "TMP_ALL=%TEMP%\gvr_all_%RANDOM%%RANDOM%.txt"
set "TMP_DIS=%TEMP%\gvr_dis_%RANDOM%%RANDOM%.txt"
set "TMP_USR=%TEMP%\gvr_usr_%RANDOM%%RANDOM%.txt"
set "TMP_OUT=%TEMP%\gvr_out_%RANDOM%%RANDOM%.txt"
set "TMP_DUMP=%TEMP%\gvr_dump_%RANDOM%%RANDOM%.txt"
set "TMP_PERM=%TEMP%\gvr_perm_%RANDOM%%RANDOM%.txt"
"%ADB%" exec-out pm list packages -u > "%TMP_ALL%" 2>nul
"%ADB%" exec-out pm list packages --user 0 > "%TMP_USR%" 2>nul
"%ADB%" exec-out pm list packages -d > "%TMP_DIS%" 2>nul
set "SIZE=0"
for %%A in ("%TMP_ALL%") do set "SIZE=%%~zA"
if %SIZE% LSS 10 (
    echo [ERROR] Failed to read the package list from the device.
    exit /b 1
)
exit /b 0

:pkg_in_file
rem %1 = list file, %2 = package name; sets FOUND=0/1
set "FOUND=0"
for /f "usebackq delims=" %%L in ("%~1") do (
    if /I "%%L"=="package:%~2" set "FOUND=1"
)
exit /b 0

:pkg_suspended
rem %1 = package; sets SUSPENDED=1/0
set "SUSPENDED=0"
"%ADB%" shell dumpsys package %~1 > "%TMP_OUT%" 2>nul
findstr /C:"suspended=true" "%TMP_OUT%" >nul 2>nul && set "SUSPENDED=1"
exit /b 0

:read_setting
rem %1,2 = namespace name; sets SETVAL
set "SETVAL="
for /f "usebackq delims=" %%V in (`"%ADB%" shell settings get %~1 %~2 2^>nul`) do set "SETVAL=%%V"
exit /b 0

:sleep
set /a SLEEP_TICKS=%~1+1
ping -n %SLEEP_TICKS% 127.0.0.1 >nul 2>nul
exit /b 0

:snapshot_state
set "PKG=%~1"
if exist "%STATE_FILE%" exit /b 0
del /f /q "%STATE_FILE%" >nul 2>nul

call :read_setting global vr_setupwizard_completed
if not defined SETVAL set "SETVAL=null"
>>"%STATE_FILE%" echo wizard=!SETVAL!

call :read_setting secure enabled_notification_listeners
echo !SETVAL! | findstr /C:"com.samsung.android.hmt.vrsvc/" >nul 2>nul
if not errorlevel 1 (
    >>"%STATE_FILE%" echo listener=1
) else (
    >>"%STATE_FILE%" echo listener=0
)

call :read_setting secure enabled_accessibility_services
if defined SETVAL (
    echo !SETVAL! | findstr /C:"com.samsung.android.hmt.vrsvc/" >nul 2>nul
    if not errorlevel 1 >>"%STATE_FILE%" echo accessibility=!SETVAL!
)

"%ADB%" shell dumpsys package %PKG% > "%TMP_DUMP%" 2>nul
rem Runtime permissions are the lines with ", flags=[" after granted=true.
findstr /C:"granted=true," "%TMP_DUMP%" > "%TMP_PERM%" 2>nul
for /f "usebackq tokens=1 delims=: " %%P in ("%TMP_PERM%") do >>"%STATE_FILE%" echo perm=%%P
exit /b 0

:ensure_wizard_flag
set "WF="
for /f "usebackq delims=" %%V in (`"%ADB%" shell settings get global vr_setupwizard_completed 2^>nul`) do if not defined WF set "WF=%%V"
if /I "!WF!"=="1" (
    echo   [ok]   vr_setupwizard_completed is 1
    exit /b 0
)
"%ADB%" shell settings put global vr_setupwizard_completed 1 >nul 2>nul
if not defined WF set "WF=unset"
echo   [fix]  vr_setupwizard_completed: !WF! -^> 1 ^(no setup wizard^)
exit /b 0

:restore_state
set "PKG=%~1"
if not exist "%STATE_FILE%" exit /b 0
set "RESTORE_LISTENER=0"
set "R_WIZARD_SET=0"
set "R_WIZARD="
for /f "usebackq delims=" %%L in ("%STATE_FILE%") do call :restore_line "%%L"
if "!RESTORE_LISTENER!"=="1" call :restore_listener
rem The setup flag is written last: starting the service app can reset it.
if "!R_WIZARD_SET!"=="1" (
    if /I "!R_WIZARD!"=="null" (
        "%ADB%" shell settings delete global vr_setupwizard_completed >nul 2>nul
    ) else (
        "%ADB%" shell settings put global vr_setupwizard_completed !R_WIZARD! >nul 2>nul
    )
)
del /f /q "%STATE_FILE%" >nul 2>nul
exit /b 0

:restore_line
set "RLINE=%~1"
set "KEY="
set "VAL="
for /f "tokens=1,* delims==" %%A in ("!RLINE!") do (
    set "KEY=%%A"
    set "VAL=%%B"
)
if /I "!KEY!"=="wizard" (
    set "R_WIZARD=!VAL!"
    set "R_WIZARD_SET=1"
)
if /I "!KEY!"=="listener" if "!VAL!"=="1" set "RESTORE_LISTENER=1"
if /I "!KEY!"=="accessibility" if defined VAL "%ADB%" shell settings put secure enabled_accessibility_services !VAL! >nul 2>nul
if /I "!KEY!"=="perm" if defined VAL "%ADB%" shell pm grant --user 0 %PKG% !VAL! >nul 2>nul
exit /b 0

:restore_listener
rem install-existing leaves the package in the "stopped" state; the notification
rem manager cannot bind a listener of a stopped app and drops the entry again.
"%ADB%" shell am start -n com.samsung.android.hmt.vrsvc/.MainActivity >nul 2>nul
call :sleep 3
"%ADB%" shell input keyevent KEYCODE_HOME >nul 2>nul
set "LISTENER_OK=0"
set "LISTENER_TRY=0"
:restore_listener_loop
set /a LISTENER_TRY+=1
call :read_setting secure enabled_notification_listeners
echo !SETVAL! | findstr /C:"com.samsung.android.hmt.vrsvc/" >nul 2>nul
if not errorlevel 1 (
    set "LISTENER_OK=1"
    goto :restore_listener_done
)
"%ADB%" shell cmd notification allow_listener %LISTENER% >nul 2>nul
if !LISTENER_TRY! LSS 5 (
    call :sleep 1
    goto :restore_listener_loop
)
:restore_listener_done
if "!LISTENER_OK!"=="1" (
    echo   [ok]   notification listener is granted again
) else (
    echo   [warn] notification listener could not be restored automatically
    echo          run: adb shell cmd notification allow_listener %LISTENER%
)
exit /b 0

rem Oculus Home and the setup wizard must stay enabled: after the Meta fix
rem horizon no longer crashes, and SetupChecker needs the wizard package.
:ensure_oculus_enabled
for %%P in (com.oculus.horizon com.samsung.android.app.vrsetupwizard) do call :oculus_one "%%P"
exit /b 0

:oculus_one
set "PKG=%~1"
call :pkg_in_file "%TMP_ALL%" "%PKG%"
if "!FOUND!"=="0" (
    echo   [skip] %PKG% - not installed
    exit /b 0
)
call :pkg_in_file "%TMP_USR%" "%PKG%"
if "!FOUND!"=="0" (
    "%ADB%" shell pm install-existing --user 0 %PKG% > "%TMP_OUT%" 2>nul
    if errorlevel 1 (
        echo   [warn] %PKG% - could not restore
    ) else (
        echo   [on]   %PKG% ^(restored for user 0^)
    )
    exit /b 0
)
call :pkg_in_file "%TMP_DIS%" "%PKG%"
if "!FOUND!"=="1" (
    "%ADB%" shell pm enable --user 0 %PKG% > "%TMP_OUT%" 2>nul
    if errorlevel 1 (
        echo   [warn] %PKG% - could not enable
    ) else (
        echo   [on]   %PKG% ^(enabled again^)
    )
    exit /b 0
)
echo   [ok]   %PKG% is enabled
exit /b 0

:ensure_meta_factory
rem Play Store updates of the Meta installer/manager reject the Oculus signing key,
rem which makes the Oculus app crash. Removing the update reverts them to the
rem factory version that works.
for /l %%I in (1,1,!META_COUNT!) do call :meta_one "!META_%%I!"
exit /b 0

:meta_one
set "PKG=%~1"
call :pkg_in_file "%TMP_ALL%" "%PKG%"
if "!FOUND!"=="0" (
    echo   [skip] %PKG% - not installed
    exit /b 0
)
set "BEFORE="
for /f "usebackq tokens=2 delims==" %%V in (`"%ADB%" shell dumpsys package %PKG% 2^>nul ^| findstr /C:"versionName="`) do if not defined BEFORE set "BEFORE=%%V"
set "PPATH="
for /f "usebackq delims=" %%V in (`"%ADB%" shell pm path %PKG% 2^>nul`) do if not defined PPATH set "PPATH=%%V"
echo !PPATH! | findstr /I /C:"/system/" /C:"/product/" /C:"/vendor/" /C:"/odm/" >nul 2>nul
if not errorlevel 1 (
    echo   [ok]   %PKG% at factory version ^(!BEFORE!^)
    exit /b 0
)
set "AFTER="
"%ADB%" shell pm uninstall %PKG% > "%TMP_OUT%" 2>nul
findstr /C:"Success" "%TMP_OUT%" >nul 2>nul
if errorlevel 1 (
    echo   [warn] %PKG% - could not remove the update ^(!BEFORE!^)
    exit /b 0
)
for /f "usebackq tokens=2 delims==" %%V in (`"%ADB%" shell dumpsys package %PKG% 2^>nul ^| findstr /C:"versionName="`) do if not defined AFTER set "AFTER=%%V"
if /I "!BEFORE!"=="!AFTER!" (
    echo   [ok]   %PKG% already at factory version ^(!AFTER!^)
) else (
    echo   [fix]  %PKG%: !BEFORE! -^> !AFTER! ^(factory version^)
)
exit /b 0

:ensure_quirk_disabled
rem Optional: keep listed packages installed but disabled.
for /l %%I in (1,1,!QUIRK_COUNT!) do call :quirk_one "!QUIRK_%%I!"
exit /b 0

:quirk_one
set "PKG=%~1"
call :pkg_in_file "%TMP_ALL%" "%PKG%"
if "!FOUND!"=="0" (
    echo   [skip] %PKG% - not installed
    exit /b 0
)
call :pkg_in_file "%TMP_DIS%" "%PKG%"
if "!FOUND!"=="1" (
    echo   [ok]   %PKG% - installed, disabled
    exit /b 0
)
"%ADB%" shell pm disable-user --user 0 %PKG% > "%TMP_OUT%" 2>nul
findstr /I /C:"new state" "%TMP_OUT%" >nul 2>nul
if errorlevel 1 (
    echo   [warn] %PKG% could not be disabled
) else (
    echo   [off]  %PKG% ^(installed, disabled; it crashes when launched^)
)
exit /b 0

:package_state
rem %1 = package, %2 = is strong (1/0); sets PSTATE
call :pkg_in_file "%TMP_ALL%" "%~1"
if "!FOUND!"=="0" (
    set "PSTATE=not installed"
    exit /b 0
)
if "%~2"=="1" (
    call :pkg_in_file "%TMP_USR%" "%~1"
    if "!FOUND!"=="0" (
        set "PSTATE=REMOVED (off)"
        exit /b 0
    )
    call :pkg_suspended "%~1"
    if "!SUSPENDED!"=="1" (
        set "PSTATE=SUSPENDED"
        exit /b 0
    )
)
call :pkg_in_file "%TMP_DIS%" "%~1"
if "!FOUND!"=="1" (
    set "PSTATE=DISABLED"
) else (
    set "PSTATE=enabled"
)
exit /b 0

:process_normal
set "PKG=%~1"
call :pkg_in_file "%TMP_ALL%" "%PKG%"
if "!FOUND!"=="0" (
    echo   [skip] %PKG% - not installed
    exit /b 0
)
call :pkg_in_file "%TMP_DIS%" "%PKG%"
if /I "%ACTION%"=="disable" (
    if "!FOUND!"=="1" (
        echo   [ok]   %PKG% - already disabled
        exit /b 0
    )
    "%ADB%" shell pm disable-user --user 0 %PKG% > "%TMP_OUT%" 2>nul
    findstr /I /C:"new state" "%TMP_OUT%" >nul 2>nul
    if errorlevel 1 (
        echo   [fail] %PKG%
        set "RESULT=1"
    ) else (
        echo   [off]  %PKG%
    )
) else (
    if "!FOUND!"=="0" (
        echo   [ok]   %PKG% - already enabled
        exit /b 0
    )
    "%ADB%" shell pm enable --user 0 %PKG% > "%TMP_OUT%" 2>nul
    findstr /I /C:"new state" "%TMP_OUT%" >nul 2>nul
    if errorlevel 1 (
        echo   [fail] %PKG%
        set "RESULT=1"
    ) else (
        echo   [on]   %PKG%
    )
)
exit /b 0

:process_strong_off
set "PKG=%~1"
call :pkg_in_file "%TMP_ALL%" "%PKG%"
if "!FOUND!"=="0" (
    echo   [skip] %PKG% - not installed
    exit /b 0
)
call :pkg_in_file "%TMP_USR%" "%PKG%"
if "!FOUND!"=="0" (
    echo   [ok]   %PKG% - already off
    exit /b 0
)
call :snapshot_state "%PKG%"
if exist "%STATE_FILE%" (
    echo   [save] permissions and settings saved to .gearvr_state
) else (
    echo   [warn] could not save the current state
)
call :pkg_suspended "%PKG%"
if "!SUSPENDED!"=="1" "%ADB%" shell pm unsuspend --user 0 %PKG% >nul 2>nul
"%ADB%" shell pm uninstall -k --user 0 %PKG% > "%TMP_OUT%" 2>nul
findstr /C:"Success" "%TMP_OUT%" >nul 2>nul
if errorlevel 1 (
    echo   [fail] %PKG%
    set "RESULT=1"
) else (
    echo   [off]  %PKG% ^(removed for user 0, data kept^)
)
exit /b 0

:process_strong_on
set "PKG=%~1"
call :pkg_in_file "%TMP_ALL%" "%PKG%"
if "!FOUND!"=="0" (
    echo   [skip] %PKG% - not installed
    exit /b 0
)
set "HAD_STATE=0"
if exist "%STATE_FILE%" set "HAD_STATE=1"
call :pkg_in_file "%TMP_USR%" "%PKG%"
if "!FOUND!"=="0" (
    "%ADB%" shell pm install-existing --user 0 %PKG% > "%TMP_OUT%" 2>nul
    findstr /C:"installed" "%TMP_OUT%" >nul 2>nul
    if errorlevel 1 (
        echo   [fail] %PKG%
        set "RESULT=1"
        exit /b 0
    )
    echo   [on]   %PKG% ^(restored for user 0^)
) else (
    call :pkg_suspended "%PKG%"
    if "!SUSPENDED!"=="1" (
        "%ADB%" shell pm unsuspend --user 0 %PKG% >nul 2>nul
        echo   [on]   %PKG% ^(unsuspended^)
    ) else if "!HAD_STATE!"=="0" (
        echo   [ok]   %PKG% - already enabled
    )
    call :pkg_in_file "%TMP_DIS%" "%PKG%"
    if "!FOUND!"=="1" "%ADB%" shell pm enable --user 0 %PKG% >nul 2>nul
)
if "!HAD_STATE!"=="1" (
    call :restore_state "%PKG%"
    if exist "%STATE_FILE%" (
        echo   [warn] state file was not consumed
    ) else (
        echo   [ok]   permissions and settings restored
    )
)
call :ensure_wizard_flag
exit /b 0

:oculus_state_row
set "OPKG=%~1"
call :package_state "!OPKG!" 0
set "OPAD=!OPKG!                                             "
echo   !OPAD:~0,45! !PSTATE!
exit /b 0

:vr_setting_row
set "SKEY=%~1"
set "SVAL="
for /f "usebackq delims=" %%V in (`"%ADB%" shell settings get global !SKEY! 2^>nul`) do if not defined SVAL set "SVAL=%%V"
if not defined SVAL set "SVAL=unset"
set "SPAD=!SKEY!                                             "
echo   !SPAD:~0,45! !SVAL!
exit /b 0

:print_status
call :fetch_lists
if errorlevel 1 exit /b 1
echo.
echo Device: !SERIAL!
echo.
echo   PACKAGE                                       STATE
echo   --------------------------------------------- ---------------
set "N_INST=0"
set "N_OFF=0"
for /l %%I in (1,1,!PKG_COUNT!) do call :status_row "!PKG_%%I!" 0
for /l %%I in (1,1,!STRONG_COUNT!) do call :status_row "!STRONG_%%I!" 1
if !META_COUNT! GTR 0 (
    echo.
    echo   META APPS                                     VERSION
    echo   --------------------------------------------- ---------------
    for /l %%I in (1,1,!META_COUNT!) do call :meta_row "!META_%%I!"
)
echo.
echo   OCULUS                                        STATE
echo   --------------------------------------------- ---------------
call :oculus_state_row com.oculus.horizon
call :oculus_state_row com.samsung.android.app.vrsetupwizard
echo.
echo   VR SETTINGS                                   VALUE
echo   --------------------------------------------- ---------------
call :vr_setting_row vr_setupwizard_completed
echo.
echo   Installed: !N_INST!, off: !N_OFF!
if !N_OFF! EQU 0 (
    echo   Gear VR services are ON.
) else if !N_OFF! EQU !N_INST! (
    echo   Gear VR services are OFF.
) else (
    echo   Gear VR services are PARTIALLY disabled.
)
exit /b 0

:meta_row
set "MPKG=%~1"
call :pkg_in_file "%TMP_ALL%" "!MPKG!"
if "!FOUND!"=="0" (
    set "MVER=not installed"
    set "MSTATE=-"
    set "MPAD=!MPKG!                                             "
    echo   !MPAD:~0,45! !MVER!
    exit /b 0
)
set "MVER="
for /f "usebackq tokens=2 delims==" %%V in (`"%ADB%" shell dumpsys package !MPKG! 2^>nul ^| findstr /C:"versionName="`) do if not defined MVER set "MVER=%%V"
set "MPATH="
for /f "usebackq delims=" %%V in (`"%ADB%" shell pm path !MPKG! 2^>nul`) do if not defined MPATH set "MPATH=%%V"
set "MSTATE=UPDATED (breaks Oculus!)"
echo !MPATH! | findstr /I /C:"/system/" /C:"/product/" /C:"/vendor/" /C:"/odm/" >nul 2>nul
if not errorlevel 1 set "MSTATE=factory"
if not defined MVER set "MVER=unknown"
set "MPAD=!MPKG!                                             "
echo   !MPAD:~0,45! !MVER!  [!MSTATE!]
exit /b 0

:status_row
set "PKG=%~1"
call :package_state "%~1" "%~2"
set "PAD=!PKG!                                             "
if not "!PSTATE!"=="not installed" (
    set /a N_INST+=1
    if /I "!PSTATE!"=="DISABLED" set /a N_OFF+=1
    if /I "!PSTATE!"=="SUSPENDED" set /a N_OFF+=1
    if /I "!PSTATE!"=="REMOVED (off)" set /a N_OFF+=1
)
echo   !PAD:~0,45! !PSTATE!
exit /b 0
