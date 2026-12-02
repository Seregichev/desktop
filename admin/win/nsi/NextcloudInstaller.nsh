; SPDX-FileCopyrightText: 2026 Nextcloud GmbH and Nextcloud contributors
; SPDX-License-Identifier: GPL-2.0-or-later

Var NextcloudBackup
Var NextcloudRestoreFailed
Var NextcloudPreviousOverlay

!macro NextcloudCopyTree from to
  nsExec::ExecToLog '"$SYSDIR\robocopy.exe" "${from}" "${to}" /E /XJ /R:0 /W:0 /NP'
  Pop $0
!macroend

!macro NextcloudInstallPayload dataPath dataName sevenZip
  IfFileExists "$INSTDIR\bin\NCOverlays.dll.nextcloud-update" 0 nextcloud_stage
  InitPluginsDir
  SetOutPath "$PLUGINSDIR"
  File "/oname=check-pending-replacement.ps1" "${NEXTCLOUD_PENDING_CHECK}"
  ${DisableX64FSRedirection}
  nsExec::ExecToLog '"$SYSDIR\WindowsPowerShell\v1.0\powershell.exe" -NoProfile -NonInteractive -ExecutionPolicy Bypass -File "$PLUGINSDIR\check-pending-replacement.ps1" -Source "$INSTDIR\bin\NCOverlays.dll.nextcloud-update" -Destination "$INSTDIR\bin\NCOverlays.dll"'
  Pop $0
  ${EnableX64FSRedirection}
  ${If} $0 == 10
    MessageBox MB_OK|MB_ICONEXCLAMATION "Restart Windows to finish the previous Nextcloud update before installing again." /SD IDOK
    SetErrorLevel 10
    Abort
  ${EndIf}
  ${If} $0 != 0
    MessageBox MB_OK|MB_ICONSTOP "Could not check the pending Nextcloud update ($0)." /SD IDOK
    SetErrorLevel 19
    Abort
  ${EndIf}
  ClearErrors
  Delete "$INSTDIR\bin\NCOverlays.dll.nextcloud-update"
  ${If} ${Errors}
    MessageBox MB_OK|MB_ICONSTOP "Could not remove the incomplete Nextcloud update file." /SD IDOK
    SetErrorLevel 19
    Abort
  ${EndIf}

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

  StrCpy $NextcloudBackup ""
  IfFileExists "$MultiUser.InstDir\uninstall.exe" 0 nextcloud_old_version_handled

  ; Snapshot the previous files and registrations before the uninstaller can change them.
  StrCpy $NextcloudBackup "$PLUGINSDIR\previous"
  ClearErrors
  CreateDirectory "$NextcloudBackup"
  ${If} ${Errors}
    Goto nextcloud_backup_failed
  ${EndIf}
  !insertmacro NextcloudCopyTree "$MultiUser.InstDir" "$NextcloudBackup\files"
  ${If} $0 == "error"
  ${OrIf} $0 == "timeout"
  ${OrIf} $0 >= 8
    Goto nextcloud_backup_failed
  ${EndIf}

  StrCpy $2 HKCU
  StrCpy $NextcloudPreviousOverlay ""
  ${If} $MultiUser.InstallMode == "AllUsers"
    StrCpy $2 HKLM
    SetRegView 64
    ReadRegStr $NextcloudPreviousOverlay HKLM "SOFTWARE\Microsoft\Windows\CurrentVersion\Explorer\ShellIconOverlayIdentifiers\                NextcloudOK" ""
    SetRegView 32
  ${EndIf}
  nsExec::ExecToLog '"$SYSDIR\reg.exe" export "$2\${regkey}" "$NextcloudBackup\product.reg" /y'
  Pop $0
  ${If} $0 != 0
    Goto nextcloud_backup_failed
  ${EndIf}
  nsExec::ExecToLog '"$SYSDIR\reg.exe" export "$2\${uninstkey}" "$NextcloudBackup\uninstall.reg" /y'
  Pop $0
  ${If} $0 != 0
    Goto nextcloud_backup_failed
  ${EndIf}
  IfFileExists "$SMPROGRAMS\Nextcloud.lnk" 0 nextcloud_previous_saved
  ClearErrors
  CopyFiles /SILENT "$SMPROGRAMS\Nextcloud.lnk" "$NextcloudBackup"
  ${If} ${Errors}
    Goto nextcloud_backup_failed
  ${EndIf}

nextcloud_previous_saved:
  ClearErrors
  ; Craft stops executables under the old path, including an uninstaller run in place.
  CopyFiles /SILENT "$MultiUser.InstDir\uninstall.exe" "$PLUGINSDIR"
  ${If} ${Errors}
    MessageBox MB_OK|MB_ICONSTOP "Could not stage the previous Nextcloud uninstaller." /SD IDOK
    SetErrorLevel 12
    Goto nextcloud_rollback
  ${EndIf}
  StrCpy $0 "launch failed"
  ExecWait '"$PLUGINSDIR\uninstall.exe" /S /$MultiUser.InstallMode _?=$MultiUser.InstDir' $0
  ${If} ${Errors}
  ${OrIf} $0 != 0
    DetailPrint "The previous Nextcloud uninstaller failed ($0)"
    MessageBox MB_OK|MB_ICONSTOP "The previous Nextcloud uninstaller failed ($0). Close Nextcloud and retry." /SD IDOK
    SetErrorLevel 13
    Goto nextcloud_rollback
  ${EndIf}
nextcloud_old_version_handled:
  ; Copy individual files into existing directories, including bin if Explorer still uses an overlay.
  nsExec::ExecToLog '"$SYSDIR\robocopy.exe" "$PLUGINSDIR\payload" "$INSTDIR" /E /IS /IT /XJ /R:0 /W:0 /NP'
  Pop $0
  ${If} $0 == "error"
  ${OrIf} $0 == "timeout"
  ${OrIf} $0 >= 8
    DetailPrint "Could not copy Nextcloud program files (Robocopy: $0)"
    MessageBox MB_OK|MB_ICONSTOP "Could not copy Nextcloud program files (Robocopy: $0)." /SD IDOK
    SetErrorLevel 15
    Goto nextcloud_rollback
  ${EndIf}
  ; Keep the replacement on the same volume and outside the staging directory.
  System::Call 'kernel32::CopyFileW(w "$PLUGINSDIR\NCOverlays.dll", w "$INSTDIR\bin\NCOverlays.dll.nextcloud-update", i 1) i.r0'
  ${If} $0 == 0
    MessageBox MB_OK|MB_ICONSTOP "Could not stage the replacement for NCOverlays.dll." /SD IDOK
    SetErrorLevel 16
    Goto nextcloud_rollback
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
      Goto nextcloud_rollback
    ${EndIf}
    ; MOVEFILE_REPLACE_EXISTING | MOVEFILE_DELAY_UNTIL_REBOOT
    System::Call 'kernel32::MoveFileExW(w "$INSTDIR\bin\NCOverlays.dll.nextcloud-update", w "$INSTDIR\bin\NCOverlays.dll", i 5) i.r0'
    ${If} $0 == 0
      Delete "$INSTDIR\bin\NCOverlays.dll.nextcloud-update"
      MessageBox MB_OK|MB_ICONSTOP "Could not schedule replacement of NCOverlays.dll." /SD IDOK
      SetErrorLevel 18
      Goto nextcloud_rollback
    ${EndIf}
    SetRebootFlag true
    DetailPrint "NCOverlays.dll will be replaced when Windows restarts"
    MessageBox MB_OK|MB_ICONINFORMATION "Restart Windows to finish updating the Nextcloud Explorer icons." /SD IDOK
  ${EndIf}
  ${If} $NextcloudBackup != ""
    RMDir /r "$NextcloudBackup"
  ${EndIf}
  Goto nextcloud_install_finished

nextcloud_backup_failed:
  ${If} $NextcloudBackup != ""
    RMDir /r "$NextcloudBackup"
  ${EndIf}
  MessageBox MB_OK|MB_ICONSTOP "Could not back up the previous Nextcloud installation. It has not been removed." /SD IDOK
  SetErrorLevel 21
  Abort

nextcloud_rollback:
  ${If} $NextcloudBackup != ""
    StrCpy $NextcloudRestoreFailed 0
    ; A loaded DLL that was never replaced is skipped if its backup matches its size and timestamp.
    !insertmacro NextcloudCopyTree "$NextcloudBackup\files" "$MultiUser.InstDir"
    ${If} $0 == "error"
    ${OrIf} $0 == "timeout"
    ${OrIf} $0 >= 8
      StrCpy $NextcloudRestoreFailed 1
    ${EndIf}
    nsExec::ExecToLog '"$SYSDIR\reg.exe" import "$NextcloudBackup\product.reg"'
    Pop $0
    ${If} $0 != 0
      StrCpy $NextcloudRestoreFailed 1
    ${EndIf}
    nsExec::ExecToLog '"$SYSDIR\reg.exe" import "$NextcloudBackup\uninstall.reg"'
    Pop $0
    ${If} $0 != 0
      StrCpy $NextcloudRestoreFailed 1
    ${EndIf}
    IfFileExists "$NextcloudBackup\Nextcloud.lnk" 0 nextcloud_restore_overlay
    ClearErrors
    CopyFiles /SILENT "$NextcloudBackup\Nextcloud.lnk" "$SMPROGRAMS"
    ${If} ${Errors}
      StrCpy $NextcloudRestoreFailed 1
    ${EndIf}

nextcloud_restore_overlay:
    ${If} $NextcloudPreviousOverlay != ""
      ${DisableX64FSRedirection}
      nsExec::ExecToLog '"$SYSDIR\regsvr32.exe" /s "$MultiUser.InstDir\bin\NCOverlays.dll"'
      Pop $0
      ${EnableX64FSRedirection}
      ${If} $0 != 0
        StrCpy $NextcloudRestoreFailed 1
      ${EndIf}
    ${EndIf}
    ${If} $NextcloudRestoreFailed == 1
      ClearErrors
      GetTempFileName $3
      ${IfNot} ${Errors}
        Delete "$3"
        Rename "$NextcloudBackup" "$3"
      ${EndIf}
      ${If} ${Errors}
        MessageBox MB_OK|MB_ICONSTOP "Could not fully restore Nextcloud or save the backup." /SD IDOK
      ${Else}
        DetailPrint "Could not fully restore Nextcloud. Backup retained at $3"
        MessageBox MB_OK|MB_ICONSTOP "Could not fully restore Nextcloud. Backup retained at $3" /SD IDOK
      ${EndIf}
      SetErrorLevel 22
    ${Else}
      DetailPrint "Restored the previous Nextcloud installation"
      RMDir /r "$NextcloudBackup"
    ${EndIf}
  ${EndIf}
  Abort

nextcloud_install_finished:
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
