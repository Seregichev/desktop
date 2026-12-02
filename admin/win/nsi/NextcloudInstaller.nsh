; SPDX-FileCopyrightText: 2026 Nextcloud GmbH and Nextcloud contributors
; SPDX-License-Identifier: GPL-2.0-or-later

!macro NextcloudInstallPayload dataPath dataName sevenZip
  IfFileExists "$INSTDIR\bin\NCOverlays.dll.nextcloud-update" 0 nextcloud_stage
  MessageBox MB_OK|MB_ICONEXCLAMATION "Restart Windows to finish the previous Nextcloud update before installing again." /SD IDOK
  SetErrorLevel 10
  Abort
nextcloud_stage:
  InitPluginsDir
  SetOutPath "$PLUGINSDIR"
  File /a "${dataPath}"
  File /a "${sevenZip}"
  nsExec::ExecToLog '"$PLUGINSDIR\7za.exe" x -r -y "$PLUGINSDIR\${dataName}" -o"$PLUGINSDIR\payload"'
  Pop $0
  IfFileExists "$PLUGINSDIR\payload\bin\nextcloud.exe" 0 nextcloud_bad_payload
  IfFileExists "$PLUGINSDIR\payload\bin\NCOverlays.dll" 0 nextcloud_bad_payload
  StrCmp $0 0 nextcloud_payload_ready
nextcloud_bad_payload:
  DetailPrint "Could not extract Nextcloud package (7za: $0)"
  MessageBox MB_OK|MB_ICONSTOP "Could not extract the Nextcloud package (7za: $0)." /SD IDOK
  SetErrorLevel 11
  Abort
nextcloud_payload_ready:
  ClearErrors
  Rename "$PLUGINSDIR\payload\bin\NCOverlays.dll" "$PLUGINSDIR\NCOverlays.dll"
  ${If} ${Errors}
    MessageBox MB_OK|MB_ICONSTOP "Could not stage NCOverlays.dll." /SD IDOK
    SetErrorLevel 14
    Abort
  ${EndIf}

  IfFileExists "$MultiUser.InstDir\uninstall.exe" 0 nextcloud_old_version_handled
  ClearErrors
  ; Craft stops executables under the old path, including an uninstaller run in place.
  CopyFiles /SILENT "$MultiUser.InstDir\uninstall.exe" "$PLUGINSDIR"
  ${If} ${Errors}
    MessageBox MB_OK|MB_ICONSTOP "Could not stage the previous Nextcloud uninstaller." /SD IDOK
    SetErrorLevel 12
    Abort
  ${EndIf}
  StrCpy $0 "launch failed"
  ExecWait '"$PLUGINSDIR\uninstall.exe" /S /$MultiUser.InstallMode _?=$MultiUser.InstDir' $0
  ${If} ${Errors}
  ${OrIf} $0 != 0
    DetailPrint "The previous Nextcloud uninstaller failed ($0)"
    MessageBox MB_OK|MB_ICONSTOP "The previous Nextcloud uninstaller failed ($0). Close Nextcloud and retry." /SD IDOK
    SetErrorLevel 13
    Abort
  ${EndIf}
nextcloud_old_version_handled:
  ; Copy individual files into existing directories, including bin if Explorer still uses an overlay.
  nsExec::ExecToLog '"$SYSDIR\robocopy.exe" "$PLUGINSDIR\payload" "$INSTDIR" /E /IS /IT /R:0 /W:0 /NP'
  Pop $0
  ${If} $0 == "error"
  ${OrIf} $0 == "timeout"
  ${OrIf} $0 >= 8
    DetailPrint "Could not copy Nextcloud program files (Robocopy: $0)"
    MessageBox MB_OK|MB_ICONSTOP "Could not copy Nextcloud program files (Robocopy: $0)." /SD IDOK
    SetErrorLevel 15
    Abort
  ${EndIf}
  ; Keep the replacement on the same volume and outside the staging directory.
  System::Call 'kernel32::CopyFileW(w "$PLUGINSDIR\NCOverlays.dll", w "$INSTDIR\bin\NCOverlays.dll.nextcloud-update", i 1) i.r0'
  ${If} $0 == 0
    MessageBox MB_OK|MB_ICONSTOP "Could not stage the replacement for NCOverlays.dll." /SD IDOK
    SetErrorLevel 16
    Abort
  ${EndIf}
  ; MOVEFILE_REPLACE_EXISTING
  System::Call 'kernel32::MoveFileExW(w "$INSTDIR\bin\NCOverlays.dll.nextcloud-update", w "$INSTDIR\bin\NCOverlays.dll", i 1) i.r0 ?e'
  Pop $1
  ${If} $0 == 0
    ${If} $1 != 5
    ${AndIf} $1 != 32
    ${AndIf} $1 != 33
    ${AndIf} $1 != 1224
      Delete "$INSTDIR\bin\NCOverlays.dll.nextcloud-update"
      MessageBox MB_OK|MB_ICONSTOP "Could not replace NCOverlays.dll (Windows error $1)." /SD IDOK
      SetErrorLevel 17
      Abort
    ${EndIf}
    ; MOVEFILE_REPLACE_EXISTING | MOVEFILE_DELAY_UNTIL_REBOOT
    System::Call 'kernel32::MoveFileExW(w "$INSTDIR\bin\NCOverlays.dll.nextcloud-update", w "$INSTDIR\bin\NCOverlays.dll", i 5) i.r0'
    ${If} $0 == 0
      Delete "$INSTDIR\bin\NCOverlays.dll.nextcloud-update"
      MessageBox MB_OK|MB_ICONSTOP "Could not schedule replacement of NCOverlays.dll." /SD IDOK
      SetErrorLevel 18
      Abort
    ${EndIf}
    SetRebootFlag true
    DetailPrint "NCOverlays.dll will be replaced when Windows restarts"
    MessageBox MB_OK|MB_ICONINFORMATION "Restart Windows to finish updating the Nextcloud Explorer icons." /SD IDOK
  ${EndIf}
!macroend

!macro NextcloudRegisterShell
  IfRebootFlag 0 +2
  SetErrorLevel 3010
  ClearErrors
  CreateShortCut "$SMPROGRAMS\Nextcloud.lnk" "$INSTDIR\bin\nextcloud.exe"
  ${If} ${Errors}
    DetailPrint "Could not create the Nextcloud Start Menu shortcut"
    SetErrorLevel 1
  ${EndIf}
  ${If} $MultiUser.InstallMode == "AllUsers"
    ${DisableX64FSRedirection}
    ExecWait '"$SYSDIR\regsvr32.exe" /s "$INSTDIR\bin\NCOverlays.dll"' $0
    ${EnableX64FSRedirection}
    ${If} $0 != 0
      DetailPrint "Nextcloud overlay registration failed ($0)"
      SetErrorLevel 1
    ${EndIf}
  ${EndIf}
!macroend

!macro NextcloudUnregisterShell
  Delete "$INSTDIR\bin\NCOverlays.dll.nextcloud-update"
  Delete "$SMPROGRAMS\Nextcloud.lnk"
  ${If} $MultiUser.InstallMode == "AllUsers"
    ${DisableX64FSRedirection}
    ExecWait '"$SYSDIR\regsvr32.exe" /s /u "$INSTDIR\bin\NCOverlays.dll"'
    ${EnableX64FSRedirection}
  ${EndIf}
!macroend
