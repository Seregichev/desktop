# SPDX-FileCopyrightText: 2026 Nextcloud GmbH and Nextcloud contributors
# SPDX-License-Identifier: GPL-2.0-or-later

import argparse
from pathlib import Path
import shutil
import subprocess
import tempfile
from uuid import uuid4


def build_fixtures(compiler, seven_zip, output, target):
    scripts = Path(__file__).resolve().parents[1]
    helper = seven_zip.resolve(strict=True)
    real_macro = scripts.parent / "nsi/NextcloudInstaller.nsh"
    pending_script = scripts / "pending-replacement.ps1"
    payload = target / "payload/bin"
    payload.mkdir(parents=True, exist_ok=True)
    for name in ("nextcloud.exe", "NCOverlays.dll", "guarded.dat"):
        (payload / name).write_bytes((f"new payload {name}\n" * 10).encode())
    archive = target / "recovery.7z"
    subprocess.run([str(helper), "a", "-t7z", str(archive), "bin"], cwd=payload.parent,
                   stdout=subprocess.DEVNULL, check=True)
    old_text = target / "old.txt"
    old_text.write_bytes(b"old-version fixture")
    fixture_id = uuid4().hex
    (output / "fixture-id.txt").write_text(fixture_id, encoding="ascii")
    header = r'''
    Unicode true
    RequestExecutionLevel user
    SilentInstall silent
    Name "Nextcloud NSIS Recovery Fixture"
    InstallDir "$LOCALAPPDATA\Nextcloud NSIS Recovery Fixture"
    '''
    header += rf'!define regkey "Software\NextcloudCodexRecovery-{fixture_id}"' + "\n"
    header += rf'!define uninstkey "Software\Microsoft\Windows\CurrentVersion\Uninstall\NextcloudCodexRecovery-{fixture_id}"' + "\n"
    old = header + f'OutFile "{output / "old.exe"}"\n' + f'''
    Section
        SetOutPath "$INSTDIR\\bin"
        File /oname=nextcloud.exe "{old_text}"
        File /oname=NCOverlays.dll "{old_text}"
        File /oname=guarded.dat "{old_text}"
        WriteRegStr HKCU "${{regkey}}" "Install_Dir" "$INSTDIR"
        WriteRegStr HKCU "${{regkey}}" "Install_Mode" "CurrentUser"
        WriteRegStr HKCU "${{uninstkey}}" "DisplayVersion" "old-fixture"
        WriteUninstaller "$INSTDIR\\uninstall.exe"
    SectionEnd
    Section "Uninstall"
        Delete "$INSTDIR\\bin\\nextcloud.exe"
        Delete "$INSTDIR\\bin\\NCOverlays.dll"
        Delete "$INSTDIR\\uninstall.exe"
        DeleteRegKey HKCU "${{regkey}}"
        DeleteRegKey HKCU "${{uninstkey}}"
    SectionEnd
    '''
    new = header + f'''
    OutFile "{output / "new.exe"}"
    !include "LogicLib.nsh"
    !include "x64.nsh"
    Var MultiUser.InstDir
    Var MultiUser.InstallMode
    !define NEXTCLOUD_PENDING_CHECK "{pending_script}"
    !include "{real_macro}"

    Section
        StrCpy $MultiUser.InstDir "$INSTDIR"
        StrCpy $MultiUser.InstallMode "CurrentUser"
        !insertmacro NextcloudInstallPayload "{archive}" "{archive.name}" "{helper}"
    SectionEnd
    '''
    for label, text in (("old", old), ("new", new)):
        script = target / (label + ".nsi")
        script.write_text(text, encoding="utf-8-sig")
        subprocess.run([str(compiler), "/V2", str(script)], check=True)
        print(label, (output / (label + ".exe")).stat().st_size)


def main():
    parser = argparse.ArgumentParser(description="Build isolated Windows installer recovery fixtures.")
    parser.add_argument("--makensis", required=True, type=Path)
    parser.add_argument("--seven-zip", required=True, type=Path)
    parser.add_argument("--output", required=True, type=Path)
    args = parser.parse_args()
    output = args.output.resolve()
    output.mkdir()
    with tempfile.TemporaryDirectory(dir=output) as temp:
        build_fixtures(args.makensis.resolve(strict=True), args.seven_zip, output, Path(temp))
    shutil.copyfile(Path(__file__).with_name("test-installer-recovery.ps1"), output / "run-recovery.ps1")


if __name__ == "__main__":
    main()
