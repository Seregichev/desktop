# SPDX-FileCopyrightText: 2026 Nextcloud GmbH and Nextcloud contributors
# SPDX-License-Identifier: GPL-2.0-or-later

import importlib.util
import os
from pathlib import Path, PureWindowsPath
import subprocess
import tempfile
import unittest
from unittest.mock import patch


SCRIPT = Path(__file__).resolve().parents[1] / "package-windows.py"
SPEC = importlib.util.spec_from_file_location("package_windows", SCRIPT)
PACKAGING = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(PACKAGING)

TEMPLATE = r"""
@{nsis_include_internal}
@{nsis_include}
!include "WordFunc.nsh"
Section
  ExecWait '"$MultiUser.InstDir\uninstall.exe" /S _?=$MultiUser.InstDir'
File /a "@{dataPath}"
File /a "@{7za}"
File /a "@{icon}"
nsExec::ExecToLog '"$INSTDIR\7za.exe" x -r -y "$INSTDIR\@{dataName}" -o"$INSTDIR"'
Delete "$INSTDIR\7za.exe"
Delete "$INSTDIR\@{dataName}"
AddSize @{installSize}
SectionEnd
Section "Uninstall"
@{uninstallFiles}
SectionEnd
"""
BLUEPRINT = "import info\n\nclass Package(Base):\n    def createPackage(self):\n        return super().createPackage()\n"


class PackagingTests(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory(dir=os.environ.get("RUNNER_TEMP"))
        self.addCleanup(temp.cleanup)
        self.workspace = Path(temp.name)
        root = self.workspace / "target"
        self.output = root / "tmp"
        self.output.mkdir(parents=True)
        self.blueprint = root / "etc/blueprints/locations/craft-blueprints-nextcloud/nextcloud-client/nextcloud-client.py"
        self.blueprint.parent.mkdir(parents=True)
        self.original = BLUEPRINT.replace("\n", "\r\n").encode()
        self.blueprint.write_bytes(self.original)
        self.template = root / "craft/bin/Packager/Nsis/NullsoftInstaller.nsi"
        self.template.parent.mkdir(parents=True)
        self.template.write_text(TEMPLATE, encoding="utf-8")

    def package(self):
        PACKAGING.package(
            self.workspace, "target", self.workspace / "CraftMaster.py",
            self.workspace / "craftmaster.ini", "0123456789abcdef", self.workspace,
        )

    def test_windows_template_keeps_native_quoted_paths_and_a_bom(self):
        include = PureWindowsPath(r"D:\checkout with spaces", "\u6f22\u5b57", "NextcloudInstaller.nsh")
        craft = PureWindowsPath(r"D:\Craft path\Nsis")
        compiled = PACKAGING.configure_nsis(TEMPLATE, include, craft)
        self.assertTrue(compiled.startswith("\ufeff"))
        self.assertIn(f'!include "{include}"', compiled)
        self.assertIn(f'!addincludedir "{craft}"', compiled)
        self.assertNotIn("@{nsis_include", compiled)

    def test_artifact_comes_from_this_packaging_invocation(self):
        (self.output / "Nextcloud-stale.exe").write_bytes(b"old")

        def create_installer(command, *, cwd, env, check):
            self.assertEqual(command[-5:], ["--targets", "target", "-c", "--package", "nextcloud-client"])
            self.assertTrue(check)
            self.assertEqual(cwd, self.workspace)
            patched_blueprint = self.blueprint.read_text(encoding="utf-8")
            self.assertIn("import os", patched_blueprint)
            self.assertIn("self.scriptname = Path(", patched_blueprint)
            compiled_template = Path(env["NEXTCLOUD_NSIS_TEMPLATE"]).read_text(encoding="utf-8")
            for macro in ("NextcloudInstallPayload", "NextcloudRegisterShell", "NextcloudUnregisterShell"):
                self.assertIn(f"!insertmacro {macro}", compiled_template)
            self.assertIn('File /a "@{icon}"', compiled_template)
            self.assertNotIn("$INSTDIR\\7za.exe", compiled_template)
            (self.output / "Nextcloud-current.exe").write_bytes(b"abc")

        with patch.object(PACKAGING.subprocess, "run", side_effect=create_installer):
            self.package()

        artifacts = self.workspace / "artifacts"
        self.assertEqual((artifacts / "Nextcloud-DeferredUploads-0123456789-x64.exe").read_bytes(), b"abc")
        self.assertEqual(
            (artifacts / "SHA256SUMS.txt").read_text(encoding="ascii"),
            "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad  "
            "Nextcloud-DeferredUploads-0123456789-x64.exe\n",
        )
        self.assertEqual(self.blueprint.read_bytes(), self.original)
        self.assertEqual(self.template.read_text(encoding="utf-8"), TEMPLATE)

    def test_changed_template_fails_before_invoking_craft(self):
        self.template.write_text(TEMPLATE.replace("AddSize ", "OtherCommand "), encoding="utf-8")
        with patch.object(PACKAGING.subprocess, "run") as craft:
            with self.assertRaisesRegex(ValueError, "AddSize"):
                self.package()
        craft.assert_not_called()
        self.assertEqual(self.blueprint.read_bytes(), self.original)

    def test_failed_craft_restores_blueprint(self):
        with patch.object(PACKAGING.subprocess, "run", side_effect=subprocess.CalledProcessError(1, ["craft"])):
            with self.assertRaises(subprocess.CalledProcessError):
                self.package()
        self.assertEqual(self.blueprint.read_bytes(), self.original)
        self.assertFalse((self.workspace / "artifacts").exists())

    def test_no_new_installer_rejects_stale_output(self):
        (self.output / "Nextcloud-stale.exe").write_bytes(b"old")
        with patch.object(PACKAGING.subprocess, "run"):
            with self.assertRaisesRegex(RuntimeError, "one new Nextcloud installer"):
                self.package()
        self.assertFalse((self.workspace / "artifacts").exists())
