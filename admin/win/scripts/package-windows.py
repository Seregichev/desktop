# SPDX-FileCopyrightText: 2026 Nextcloud GmbH and Nextcloud contributors
# SPDX-License-Identifier: GPL-2.0-or-later

from hashlib import file_digest
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tempfile


def replace_line(source, old, new):
    pattern = rf"(?m)^[ \t]*{re.escape(old)}[ \t]*$"
    result, count = re.subn(pattern, lambda _: new, source)
    if count != 1:
        raise ValueError(f"Expected one Craft insertion point for {old!r}, found {count}")
    return result


def configure_nsis(source, include, craft_includes):
    pending_check = include.parent.parent / "scripts/pending-replacement.ps1"
    replacements = (
        ('@{nsis_include_internal}', f'!addincludedir "{craft_includes}"'),
        ('@{nsis_include}', ''),
        ('!include "WordFunc.nsh"', f'!include "WordFunc.nsh"\n!define NEXTCLOUD_PENDING_CHECK "{pending_check}"\n!include "{include}"'),
        (
            r"""ExecWait '"$MultiUser.InstDir\uninstall.exe" /S _?=$MultiUser.InstDir'""",
            '  !insertmacro NextcloudInstallPayload "@{dataPath}" "@{dataName}" "@{7za}"',
        ),
        ('File /a "@{dataPath}"', ''),
        ('File /a "@{7za}"', ''),
        (
            r"""nsExec::ExecToLog '"$INSTDIR\7za.exe" x -r -y "$INSTDIR\@{dataName}" -o"$INSTDIR"'""",
            '',
        ),
        (r'Delete "$INSTDIR\7za.exe"', ''),
        (r'Delete "$INSTDIR\@{dataName}"', ''),
        ('AddSize @{installSize}', '!insertmacro NextcloudRegisterShell\nAddSize @{installSize}'),
        ('@{uninstallFiles}', '!insertmacro NextcloudUnregisterShell\n@{uninstallFiles}'),
    )
    for old, new in replacements:
        source = replace_line(source, old, new)
    # Craft retains the BOM while substituting variables in the final .nsi file.
    return '\ufeff' + source.lstrip('\ufeff')


def configure_blueprint(source):
    if not re.search(r"(?m)^import os[ \t]*$", source):
        source = replace_line(source, "import info", "import info\nimport os")

    # TypePackager runs the selected packager on this same Package instance.
    return replace_line(
        source,
        "return super().createPackage()",
        '        from pathlib import Path\n'
        '        self.scriptname = Path(os.environ["NEXTCLOUD_NSIS_TEMPLATE"])\n'
        '        return super().createPackage()',
    )


def installer_outputs(directory):
    return {path: path.stat().st_mtime_ns for path in directory.glob("*.exe") if "nextcloud" in path.name.lower()}


def package(workspace, target, craft_master, config, commit, temp_root):
    root = workspace / target
    blueprint = root / "etc/blueprints/locations/craft-blueprints-nextcloud/nextcloud-client/nextcloud-client.py"
    template = root / "craft/bin/Packager/Nsis/NullsoftInstaller.nsi"
    include = Path(__file__).resolve().parents[1] / "nsi/NextcloudInstaller.nsh"
    if not include.is_file():
        raise FileNotFoundError(include)

    original = blueprint.read_bytes()
    configured_blueprint = configure_blueprint(blueprint.read_text(encoding="utf-8"))
    configured_nsis = configure_nsis(template.read_text(encoding="utf-8"), include, template.parent)
    previous = installer_outputs(root / "tmp")

    with tempfile.TemporaryDirectory(prefix="nextcloud-nsis-", dir=temp_root) as temp:
        script = Path(temp) / "Nextcloud.nsi"
        script.write_text(configured_nsis, encoding="utf-8")
        env = dict(os.environ, NEXTCLOUD_NSIS_TEMPLATE=str(script))
        try:
            blueprint.write_text(configured_blueprint, encoding="utf-8")
            subprocess.run(
                [sys.executable, str(craft_master), "--config", str(config), "--targets", target,
                 "-c", "--package", "nextcloud-client"],
                cwd=workspace, env=env, check=True,
            )
        finally:
            blueprint.write_bytes(original)

    fresh = [path for path, stamp in installer_outputs(root / "tmp").items() if previous.get(path) != stamp]
    if len(fresh) != 1:
        raise RuntimeError(f"Expected one new Nextcloud installer, found: {fresh}")

    artifacts = workspace / "artifacts"
    artifacts.mkdir(exist_ok=True)
    artifact = artifacts / f"Nextcloud-DeferredUploads-{commit[:10]}-x64.exe"
    shutil.copyfile(fresh[0], artifact)
    with artifact.open("rb") as stream:
        checksum = file_digest(stream, "sha256").hexdigest()
    (artifacts / "SHA256SUMS.txt").write_text(f"{checksum}  {artifact.name}\n", encoding="ascii")
    print(f"Packaged {artifact.name} ({checksum})")


if __name__ == "__main__":
    package(
        Path(os.environ["GITHUB_WORKSPACE"]),
        os.environ["CRAFT_TARGET"],
        Path(os.environ["CRAFT_MASTER_LOCATION"]) / "CraftMaster.py",
        Path(os.environ["CRAFT_MASTER_CONFIG"]),
        os.environ["GITHUB_SHA"],
        os.environ["RUNNER_TEMP"],
    )
