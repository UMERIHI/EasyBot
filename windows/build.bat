@echo off
setlocal
set CSC=%WINDIR%\Microsoft.NET\Framework64\v4.0.30319\csc.exe
if not exist "%CSC%" set CSC=%WINDIR%\Microsoft.NET\Framework\v4.0.30319\csc.exe

echo Compiling GhostBot.exe with %CSC% ...
"%CSC%" /nologo /target:winexe /optimize+ /out:GhostBot.exe ^
  /r:System.dll /r:System.Drawing.dll /r:System.Windows.Forms.dll ^
  GhostBot.cs

if errorlevel 1 (
  echo Build FAILED!
  exit /b 1
)
echo Build SUCCEEDED: GhostBot.exe
