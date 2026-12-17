Unicode true
!include "MUI2.nsh"
!include "x64.nsh"
Name "CrossAmp ${VERSION} (local preparation)"
OutFile "${OUTPUT}"
InstallDir "$LOCALAPPDATA\Programs\CrossAmp"
InstallDirRegKey HKCU "Software\CrossAmp" "InstallDir"
RequestExecutionLevel user
SetCompressor /SOLID lzma
!ifdef BRAND_ICON
  Icon "${BRAND_ICON}"
  UninstallIcon "${BRAND_ICON}"
!endif
!insertmacro MUI_PAGE_WELCOME
!insertmacro MUI_PAGE_LICENSE "${STAGE}\LICENSE.txt"
!insertmacro MUI_PAGE_LICENSE "${STAGE}\RUNTIME_USE_TERMS.txt"
!insertmacro MUI_PAGE_DIRECTORY
!insertmacro MUI_PAGE_INSTFILES
!insertmacro MUI_PAGE_FINISH
!insertmacro MUI_UNPAGE_CONFIRM
!insertmacro MUI_UNPAGE_INSTFILES
!insertmacro MUI_LANGUAGE "English"
Function .onInit
  ${IfNot} ${RunningX64}
    MessageBox MB_OK|MB_ICONSTOP "CrossAmp requires Windows x64."
    Abort
  ${EndIf}
  FindWindow $0 "" "CrossAmp"
  ${If} $0 != 0
    MessageBox MB_OK|MB_ICONSTOP "Close CrossAmp before installing or updating."
    Abort
  ${EndIf}
FunctionEnd
Function un.onInit
  FindWindow $0 "" "CrossAmp"
  ${If} $0 != 0
    MessageBox MB_OK|MB_ICONSTOP "Close CrossAmp before uninstalling. Saved data is retained."
    Abort
  ${EndIf}
FunctionEnd
Section "CrossAmp"
  SetShellVarContext current
  !include "${INSTALL_FILES}"
  WriteUninstaller "$INSTDIR\Uninstall.exe"
  CreateDirectory "$SMPROGRAMS\CrossAmp"
  CreateShortcut "$SMPROGRAMS\CrossAmp\CrossAmp.lnk" "$INSTDIR\cross_amp.exe"
  CreateShortcut "$SMPROGRAMS\CrossAmp\Uninstall.lnk" "$INSTDIR\Uninstall.exe"
  WriteRegStr HKCU "Software\CrossAmp" "InstallDir" "$INSTDIR"
  WriteRegStr HKCU "Software\Microsoft\Windows\CurrentVersion\Uninstall\CrossAmp" "DisplayName" "CrossAmp ${VERSION}"
  WriteRegStr HKCU "Software\Microsoft\Windows\CurrentVersion\Uninstall\CrossAmp" "DisplayVersion" "${VERSION}"
  WriteRegStr HKCU "Software\Microsoft\Windows\CurrentVersion\Uninstall\CrossAmp" "Publisher" "CrossAmp"
  WriteRegStr HKCU "Software\Microsoft\Windows\CurrentVersion\Uninstall\CrossAmp" "DisplayIcon" "$INSTDIR\cross_amp.exe"
  WriteRegStr HKCU "Software\Microsoft\Windows\CurrentVersion\Uninstall\CrossAmp" "UninstallString" '"$INSTDIR\Uninstall.exe"'
  WriteRegDWORD HKCU "Software\Microsoft\Windows\CurrentVersion\Uninstall\CrossAmp" "NoModify" 1
  WriteRegDWORD HKCU "Software\Microsoft\Windows\CurrentVersion\Uninstall\CrossAmp" "NoRepair" 1
SectionEnd
Section "Uninstall"
  SetShellVarContext current
  !include "${UNINSTALL_FILES}"
  Delete "$INSTDIR\Uninstall.exe"
  RMDir "$INSTDIR"
  Delete "$SMPROGRAMS\CrossAmp\CrossAmp.lnk"
  Delete "$SMPROGRAMS\CrossAmp\Uninstall.lnk"
  RMDir "$SMPROGRAMS\CrossAmp"
  DeleteRegKey HKCU "Software\Microsoft\Windows\CurrentVersion\Uninstall\CrossAmp"
  DeleteRegKey HKCU "Software\CrossAmp"
  ; State/imports in application support are deliberately retained.
  ; File deletion is generated per shipped path, never recursive $INSTDIR.
SectionEnd
