@echo off
setlocal
REM Short clean PATH avoids "input line is too long" when flutter_zxing runs vcvars64.
set "PATH=C:\flutter\bin;C:\WINDOWS\system32;C:\WINDOWS;C:\WINDOWS\System32\Wbem;C:\WINDOWS\System32\WindowsPowerShell\v1.0\;C:\Program Files\Git\cmd"
set "CMAKE_BUILD_PARALLEL_LEVEL=1"
set "CL=/MP1"
cd /d c:\Users\Admin\Desktop\Shop
flutter build windows --release
exit /b %ERRORLEVEL%
