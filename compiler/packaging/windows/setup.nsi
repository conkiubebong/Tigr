Unicode true
RequestExecutionLevel user
Name "Tigr Self-Hosted"
InstallDir "$LOCALAPPDATA\Programs\Tigr\SelfHost"
OutFile "${OUTPUT}"
SetCompressor /SOLID zlib

!include "MUI2.nsh"
!include "LogicLib.nsh"
!include "FileFunc.nsh"
!include "Sections.nsh"
!include "WinMessages.nsh"

!define PRODUCT_KEY "Software\Microsoft\Windows\CurrentVersion\Uninstall\TigrSelfHosted"
!define MUI_ICON "${PAYLOAD}\branding\compiler.ico"
!define MUI_UNICON "${PAYLOAD}\branding\compiler.ico"
!define MUI_ABORTWARNING

!insertmacro MUI_PAGE_WELCOME
!insertmacro MUI_PAGE_DIRECTORY
!insertmacro MUI_PAGE_COMPONENTS
!insertmacro MUI_PAGE_INSTFILES
!insertmacro MUI_UNPAGE_CONFIRM
!insertmacro MUI_UNPAGE_INSTFILES
!insertmacro MUI_LANGUAGE "English"

Section "Tigr compiler (required)" Core
    SectionIn RO
    ReadRegStr $0 HKCU "${PRODUCT_KEY}" "InstallLocation"
    ${If} $0 != ""
    ${AndIf} $0 != "$INSTDIR"
        DetailPrint "Uninstall the existing Tigr installation before changing folders."
        SetErrorLevel 2
        Abort
    ${EndIf}
    SetOutPath "$INSTDIR"
    File /r "${PAYLOAD}\*"
    WriteUninstaller "$INSTDIR\uninstall.exe"
    WriteRegStr HKCU "${PRODUCT_KEY}" "DisplayName" "Tigr Self-Hosted"
    WriteRegStr HKCU "${PRODUCT_KEY}" "DisplayVersion" "${RELEASE_VERSION}"
    WriteRegStr HKCU "${PRODUCT_KEY}" "InstallLocation" "$INSTDIR"
    WriteRegStr HKCU "${PRODUCT_KEY}" "DisplayIcon" "$INSTDIR\daomai.exe,0"
    WriteRegStr HKCU "${PRODUCT_KEY}" "UninstallString" '"$INSTDIR\uninstall.exe"'
    WriteRegDWORD HKCU "${PRODUCT_KEY}" "NoModify" 1
    WriteRegDWORD HKCU "${PRODUCT_KEY}" "NoRepair" 1
SectionEnd

Section /o "Add daomai to the user PATH" PathSection
    nsExec::ExecToLog '"$SYSDIR\WindowsPowerShell\v1.0\powershell.exe" -NoProfile -NonInteractive -ExecutionPolicy Bypass -File "$INSTDIR\user-path.ps1" -Mode Add'
    Pop $0
    ${If} $0 != 0
        DetailPrint "Could not update PATH."
        SetErrorLevel 2
        Abort
    ${EndIf}
    SendMessage ${HWND_BROADCAST} 0x001A 0 "STR:Environment" /TIMEOUT=5000
SectionEnd

Function .onInit
    ${GetParameters} $0
    ClearErrors
    ${GetOptions} "$0" "/ADDTOPATH" $1
    ${IfNot} ${Errors}
        SectionSetFlags ${PathSection} ${SF_SELECTED}
    ${EndIf}
FunctionEnd

Section "Uninstall"
    ${If} ${FileExists} "$INSTDIR\.path-owned"
        nsExec::ExecToLog '"$SYSDIR\WindowsPowerShell\v1.0\powershell.exe" -NoProfile -NonInteractive -ExecutionPolicy Bypass -File "$INSTDIR\user-path.ps1" -Mode Remove'
        Pop $0
        ${If} $0 != 0
            DetailPrint "Could not remove the PATH entry."
            SetErrorLevel 2
            Abort
        ${EndIf}
        SendMessage ${HWND_BROADCAST} 0x001A 0 "STR:Environment" /TIMEOUT=5000
    ${EndIf}
    ReadRegStr $0 HKCU "${PRODUCT_KEY}" "InstallLocation"
    ${If} $0 == "$INSTDIR"
        DeleteRegKey HKCU "${PRODUCT_KEY}"
    ${EndIf}
    SetOutPath "$TEMP"
    !include "${REMOVE_FILES}"
    Delete "$INSTDIR\uninstall.exe"
    RMDir "$INSTDIR"
SectionEnd
