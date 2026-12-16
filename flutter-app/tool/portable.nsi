Unicode true
!include FileFunc.nsh
Name "V1ewMaaPetit Community"
OutFile "${OUTPUT}"
Icon "..\windows\runner\resources\app_icon.ico"
RequestExecutionLevel admin
SilentInstall silent
SetCompressor /SOLID lzma
SetCompressorDictSize 24
VIProductVersion "2.2.7.0"
VIAddVersionKey "ProductName" "V1ewMaaPetit"
VIAddVersionKey "FileDescription" "V1ewMaaPetit · 星布谷地渔获助手"
VIAddVersionKey "ProductVersion" "2.2.7"
VIAddVersionKey "FileVersion" "2.2.7"
VIAddVersionKey "LegalCopyright" "Unofficial companion for Petit Planet"

Section
  InitPluginsDir
  SetOutPath "$PLUGINSDIR\client"
  File /r "${STAGE}\*"
  ${GetParameters} $0
  System::Call 'kernel32::SetEnvironmentVariableW(w "V1EWMAAPETIT_LAUNCHER", w "$EXEPATH") i.r1'
  ExecWait '"$OUTDIR\V1ewMaaPetit.exe" $0' $1
  IfErrors launch_error
  SetErrorLevel $1
  Goto done
  launch_error:
    MessageBox MB_ICONSTOP "V1ewMaaPetit 启动失败，请检查文件是否完整。"
    SetErrorLevel 1
  done:
SectionEnd
