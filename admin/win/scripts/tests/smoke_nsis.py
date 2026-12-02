# SPDX-FileCopyrightText: 2026 Nextcloud GmbH and Nextcloud contributors
# SPDX-License-Identifier: GPL-2.0-or-later

import argparse
import os
from pathlib import Path
import re
import runpy
import shutil
import subprocess
import sys
import tempfile
import time


def compile_fixture(compiler, template_dir, fixture, configure_nsis, sources):
    checkout = fixture / "checkout" / "nsi"
    checkout.mkdir(parents=True)
    for source in sources:
        destination = checkout.parent / source.parent.name / source.name
        destination.parent.mkdir(exist_ok=True)
        shutil.copyfile(source, destination)

    craft = fixture / "craft includes"
    shutil.copytree(template_dir, craft)
    archive = fixture / "test-payload.7z"
    archive.write_bytes(b"NSIS compilation fixture")
    helper = fixture / "7za.exe"
    helper.write_bytes(b"NSIS compilation fixture")
    icon = checkout / "installer.ico"
    output = fixture / "test-installer.exe"
    template = (craft / "NullsoftInstaller.nsi").read_text(encoding="utf-8")
    program = configure_nsis(template, checkout / "NextcloudInstaller.nsh", craft)

    variables = {
        "productname": "Nextcloud",
        "company": "Nextcloud GmbH",
        "architecture": "x86_64",
        "version": "0.0-test",
        "setupname": str(output),
        "multiuser_use_programfiles64": "!define MULTIUSER_USE_PROGRAMFILES64",
        "installerIcon": f'!define MUI_ICON "{icon}"',
        "website": "https://nextcloud.com",
        "preInstallHook": "",
        "license": "",
        "readme": "",
        "sections_page": "",
        "registry_hook": "",
        "shortcuts": "",
        "sections": "",
        "un_sections": "",
        "SnoreToastExe": "",
        "estimated_size": "1",
        "iconname": icon.name,
        "icon": str(icon),
        "dataPath": str(archive),
        "dataName": archive.name,
        "7za": str(helper),
        "installSize": "1",
        "uninstallFiles": 'Delete "$INSTDIR\\uninstall.exe"',
        "uninstallDirs": 'RMDir "$INSTDIR"',
    }
    script = fixture / "configured.nsi"
    # Match the UTF-8 read/write and placeholder expansion used by Craft.
    script.write_text(re.sub(r"@\{([^{}]+)\}", lambda match: variables[match[1]], program), encoding="utf-8")

    result = subprocess.run(
        [str(compiler), "/V3", str(script)],
        cwd=fixture, capture_output=True, timeout=30,
    )
    if result.returncode or not output.is_file():
        print(result.stdout.decode(errors="replace"), end="")
        print(result.stderr.decode(errors="replace"), end="")
        raise RuntimeError(f"Native NSIS did not produce the fixture: {fixture.name}")
    print(f"Native NSIS compiled {ascii(fixture.name)} ({output.stat().st_size} bytes)")


def main():
    parser = argparse.ArgumentParser(description="Compile the Craft template with native Windows NSIS.")
    parser.add_argument("--makensis", required=True, type=Path)
    parser.add_argument("--template-dir", required=True, type=Path)
    args = parser.parse_args()
    if os.name != "nt":
        parser.error("this test requires Windows MakeNSIS")

    scripts = Path(__file__).resolve().parents[1]
    nsi = scripts.parent / "nsi"
    sources = (nsi / "NextcloudInstaller.nsh", nsi / "installer.ico", scripts / "pending-replacement.ps1")
    configure_nsis = runpy.run_path(str(scripts / "package-windows.py"))["configure_nsis"]

    sys.stdout.reconfigure(errors="backslashreplace")
    start = time.monotonic()
    with tempfile.TemporaryDirectory(prefix="nsis-smoke-", dir=os.environ.get("RUNNER_TEMP")) as temp:
        for folder in ("ascii", "path with spaces", "path-\u0422\u0435\u0441\u0442-\u6f22\u5b57"):
            compile_fixture(args.makensis.resolve(), args.template_dir.resolve(), Path(temp) / folder,
                            configure_nsis, sources)
    print(f"Native packaging checks passed in {time.monotonic() - start:.2f} seconds")


if __name__ == "__main__":
    main()
