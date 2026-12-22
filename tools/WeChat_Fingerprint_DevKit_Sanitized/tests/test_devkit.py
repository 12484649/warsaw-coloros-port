"""Self-contained synthetic tests; no SDK, original repository, or device access."""
import getpass
import importlib.util
import ipaddress
import json
import re
import socket
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
SCRIPTS = ROOT / "scripts"
spec = importlib.util.spec_from_file_location("standalone_verifier", SCRIPTS / "verify_patched_smali.py")
VERIFIER = importlib.util.module_from_spec(spec)
spec.loader.exec_module(VERIFIER)
SYNTHETIC = '''.class public Landroid/app/OplusActivityThreadExtImpl;
.super Ljava/lang/Object;

.method public blacklist hookBindApplication(Landroid/content/pm/ApplicationInfo;)V
    .locals 1
    .param p1, "ai"
    .annotation runtime Lsynthetic/Marker;
        value = "synthetic only"
    .end annotation
    .line 1
    return-void
.end method
'''
PROFILE = {
    "manufacturer": "YOUR_STOCK_MANUFACTURER", "model": "YOUR_MODEL_CODE",
    "release": "YOUR_STOCK_RELEASE", "incremental": "YOUR_STOCK_INCREMENTAL",
    "display": "YOUR_STOCK_DISPLAY_ID",
}


def forbidden_literals():
    # Construct deny rules without embedding the sensitive host literals in exports.
    codes = (
        (47, 85, 115, 101, 114, 115, 47),
        (120, 109, 97, 103, 101),
        (83, 67, 48, 48, 49),
        (31185, 30740),
        (68, 101, 115, 107, 116, 111, 112),
        (68, 111, 119, 110, 108, 111, 97, 100, 115),
        (112, 101, 97, 114, 108, 45, 99, 111, 115, 49, 55),
    )
    return tuple("".join(map(chr, values)) for values in codes)


PATTERNS = {
    "personal_path": r"(?i)(?:/(?:Volumes|home|root|private|tmp|mnt|media)/|(?<![A-Za-z0-9_])[A-Z]:[\\/]|\\\\[A-Za-z0-9_.-]+\\)",
    "other_host_path": r"/(?:System|Library|Applications|var|etc)/|/opt/(?!homebrew(?:/|\b))[A-Za-z0-9_-]+",
    "email": r"(?i)\b[A-Z0-9._%+\-]+@[A-Z0-9.\-]+\.[A-Z]{2,}\b",
    "hardware_address": r"(?i)(?<![0-9a-f])(?:[0-9a-f]{2}[:-]){5}[0-9a-f]{2}(?![0-9a-f])",
    "equipment_or_phone": r"(?<![A-Za-z0-9])\+?\d{10,16}(?![A-Za-z0-9])",
    "opaque_identifier": r"(?i)\b[0-9a-f]{14,16}\b|\b[0-9a-f]{32,128}\b|\b[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}\b",
    "identifier_assignment": r'''(?ix)(?:serial(?:no|number)?|imei|meid|ssid|bssid|duid|oaid|android[_ -]?id|account[_ -]?id|user[_ -]?id|phone)\s*["']?\s*[:=]\s*["']?[A-Za-z0-9_+./:-]{4,}''',
    "credential_assignment": r'''(?ix)(?:password|passwd|cookie|token|api[_-]?key|access[_-]?key|pin)\s*["']?\s*[:=]\s*["']?[A-Za-z0-9_+./:-]{4,}''',
    "key_material": r"-----BEGIN [A-Z ]*(?:KEY|CERTIFICATE)-----|\bAKIA[A-Z0-9]{16}\b|\beyJ[A-Za-z0-9_-]{16,}\.[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+",
    "git_person": r"(?im)^\s*(?:author|committer)\s+.+<|^\s*(?:name|email)\s*=",
    "private_service_user": r"(?i)(?:coolapk|weixin|alipay|微信|支付宝|酷安)[_ -]?(?:uid|user|account|用户|网名|账号)\s*[:=]\s*\S+",
}


def privacy_issues(text, host_bindings=()):
    issues = []
    for value in (*forbidden_literals(), *host_bindings):
        if value and value.casefold() in text.casefold():
            issues.append("forbidden_literal")
    for label, pattern in PATTERNS.items():
        if re.search(pattern, text):
            issues.append(label)
    for match in re.finditer(r"(?<![\w.])(?:\d{1,3}\.){3}\d{1,3}(?![\w.])", text):
        try:
            ipaddress.ip_address(match.group())
            issues.append("network_address")
        except ValueError:
            pass
    if re.search(r"(?i)(?<![\w:])(?:[0-9a-f]{0,4}:){3,}[0-9a-f:]{0,20}(?![\w:])", text):
        issues.append("network_address")
    return issues


class DevkitTests(unittest.TestCase):
    def invoke_patch(self, directory, source=SYNTHETIC, profile=None, output_name="patched.smali"):
        source_path = directory / "input.smali"
        source_path.write_text(source, encoding="utf-8")
        output_path = directory / output_name
        args = [sys.executable, str(SCRIPTS / "patch_wechat_identity_smali.py"),
                "--input-smali", str(source_path), "--output-smali", str(output_path)]
        for key, value in (PROFILE if profile is None else profile).items():
            args.extend(("--" + key, value))
        result = subprocess.run(args, capture_output=True, text=True)
        return result, source_path, output_path

    def with_patch(self, directory):
        result, source, output = self.invoke_patch(directory)
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        return source, output, output.read_text(encoding="utf-8")

    def test_patch_and_independent_cli_verify(self):
        with tempfile.TemporaryDirectory(prefix=".synthetic-", dir=ROOT) as temporary:
            directory = Path(temporary)
            source, output, text = self.with_patch(directory)
            self.assertTrue(VERIFIER.verify(text, SYNTHETIC))
            result = subprocess.run([sys.executable, str(SCRIPTS / "verify_patched_smali.py"),
                                     "--input-smali", str(output), "--original-smali", str(source)],
                                    capture_output=True, text=True)
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
            self.assertEqual(source.read_text(), SYNTHETIC)

    def test_repeated_input_and_existing_output_rejected(self):
        with tempfile.TemporaryDirectory(prefix=".synthetic-", dir=ROOT) as temporary:
            directory = Path(temporary)
            _, output, text = self.with_patch(directory)
            result, _, second = self.invoke_patch(directory, source=text, output_name="second.smali")
            self.assertNotEqual(result.returncode, 0)
            self.assertFalse(second.exists())
            result, _, _ = self.invoke_patch(directory)
            self.assertNotEqual(result.returncode, 0)
            self.assertEqual(output.read_text(), text)

    def test_exact_filter_and_mutated_control_flow(self):
        with tempfile.TemporaryDirectory(prefix=".synthetic-", dir=ROOT) as temporary:
            _, _, text = self.with_patch(Path(temporary))
            # Verifier enforces the guarded equals instruction sequence, not just a string's presence.
            mutations = (
                text.replace('"com.tencent.mm"', '"com.tencent.mm.fake"'),
                text.replace("->equals(Ljava/lang/Object;)Z", "->startsWith(Ljava/lang/String;)Z"),
                text.replace("if-eqz v0, :wx_done", "if-nez v0, :wx_done"),
                text.replace("    if-eqz p0, :wx_done\n", ""),
                text.replace("    invoke-static {},", "    invoke-static {p0},", 1),
            )
            for changed in mutations:
                with self.subTest(mutation=mutations.index(changed)):
                    with self.assertRaises(ValueError):
                        VERIFIER.verify(changed)
            scope = text.split(".method private static wxDevkitApply", 1)[1].split(".end method", 1)[0]
            literal = re.search(r'const-string v1, "([^"]+)"', scope).group(1)
            self.assertEqual(literal, "com.tencent.mm")
            self.assertNotEqual(literal, "com.tencent.mm.fake")
            self.assertNotIn("processName", scope)

    def test_field_owner_sdk_arguments_and_logging_mutations(self):
        with tempfile.TemporaryDirectory(prefix=".synthetic-", dir=ROOT) as temporary:
            _, _, text = self.with_patch(Path(temporary))
            mutations = (
                text.replace('"DISPLAY"', '"SDK_INT"'),
                text.replace('"DISPLAY"', '"MISSING"'),
                text.replace("const-class v0, Landroid/os/Build$VERSION;", "const-class v0, Landroid/os/Build;", 1),
                text.replace("{v1, p1, v0}, Landroid/util/Log;->w", "{v1, v1, v0}, Landroid/util/Log;->w"),
                text.replace("    move-exception v0", "    move-exception p1"),
                text.replace("Log;->w", "Log;->i"),
                text.replace("    .locals 2", "    .locals 1", 1),
                text.replace("{p1 .. p1}", "{p0 .. p0}"),
                text.replace("    return-void", "    sput v0, Landroid/os/Build$VERSION;->SDK_INT:I\n    return-void", 1),
            )
            for changed in mutations:
                with self.subTest(mutation=mutations.index(changed)):
                    with self.assertRaises(ValueError):
                        VERIFIER.verify(changed)

    def test_original_text_diff_gate(self):
        with tempfile.TemporaryDirectory(prefix=".synthetic-", dir=ROOT) as temporary:
            _, _, text = self.with_patch(Path(temporary))
            with self.assertRaises(ValueError):
                VERIFIER.verify(text.replace('.param p1, "ai"', '.param p1, "changed"'), SYNTHETIC)
            changed = text.replace("    return-void", "    invoke-static {}, Landroid/app/OplusActivityThreadExtImpl;->wxDevkitSetFive()V\n    return-void", 1)
            with self.assertRaises(ValueError):
                VERIFIER.verify(changed)

    def test_high_register_entry_and_zero_locals(self):
        for declaration in (".locals 20", ".locals 0", ".registers 22"):
            with self.subTest(declaration=declaration):
                with tempfile.TemporaryDirectory(prefix=".synthetic-", dir=ROOT) as temporary:
                    source = SYNTHETIC.replace(".locals 1", declaration)
                    result, _, output = self.invoke_patch(Path(temporary), source=source)
                    self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
                    self.assertTrue(VERIFIER.verify(output.read_text(), source))

    def test_wrong_source_missing_duplicate_static_or_registers(self):
        sources = (
            SYNTHETIC.replace("OplusActivityThreadExtImpl;", "Unrelated;"),
            SYNTHETIC.replace("hookBindApplication", "anotherMethod"),
            SYNTHETIC + ".method" + SYNTHETIC.split(".method", 1)[1],
            SYNTHETIC.replace("public blacklist", "public static"),
            SYNTHETIC.replace(".locals 1", ".registers 1"),
            SYNTHETIC.replace(".locals 1", ""),
        )
        for source in sources:
            with self.subTest(source_case=sources.index(source)):
                with tempfile.TemporaryDirectory(prefix=".synthetic-", dir=ROOT) as temporary:
                    result, _, output = self.invoke_patch(Path(temporary), source=source)
                    self.assertNotEqual(result.returncode, 0)
                    self.assertFalse(output.exists())

    def test_profile_injection_rejected(self):
        for bad in ('Bad"\nreturn-void', "relative/path", "", "bad\\escape"):
            with self.subTest(value_case=len(bad)):
                with tempfile.TemporaryDirectory(prefix=".synthetic-", dir=ROOT) as temporary:
                    profile = dict(PROFILE, model=bad)
                    result, _, output = self.invoke_patch(Path(temporary), profile=profile)
                    self.assertNotEqual(result.returncode, 0)
                    self.assertFalse(output.exists())

    def test_bash_syntax_only(self):
        result = subprocess.run(["bash", "-n", str(SCRIPTS / "diagnose_soter_readonly.sh")],
                                capture_output=True, text=True)
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)

    def test_example_is_valid_json_and_all_parameters_present(self):
        data = json.loads((ROOT / "examples/device_profile.example.json").read_text())
        self.assertEqual({key: data[key] for key in PROFILE}, PROFILE)

    def test_privacy_detector_negative_cases(self):
        examples = list(forbidden_literals())
        examples.extend((
            "1" * 15,
            ":".join(["aa"] * 6),
            "audit" + "@" + "example" + ".invalid",
            "token" + "=" + "synthetic_secret",
            "serial" + "=" + "synthetic_device",
            "ssid" + "=" + "synthetic_network",
            ".".join(["127", "0", "0", "1"]),
            ":".join(["2001", "db8", "0", "0", "0", "0", "0", "1"]),
            "-----BEGIN " + "PRIVATE KEY-----",
            "/" + "home" + "/" + "synthetic" + "/sample",
        ))
        for index, example in enumerate(examples):
            with self.subTest(detector_case=index):
                self.assertTrue(privacy_issues(example), "detector missed synthetic case")

    def test_z_privacy_entire_package(self):
        expected = {
            "README.md", "docs/ARCHITECTURE_AND_PORTING_GUIDE.md",
            "scripts/patch_wechat_identity_smali.py", "scripts/verify_patched_smali.py",
            "scripts/diagnose_soter_readonly.sh", "examples/device_profile.example.json",
            "tests/test_devkit.py",
        }
        observed = set()
        bindings = tuple(value for value in (getpass.getuser(), socket.gethostname()) if len(value) > 3)
        banned_suffixes = {".jks", ".pk8", ".pem", ".apk", ".jar", ".so", ".dex", ".img", ".bin", ".pyc", ".der", ".crt", ".cer", ".p12"}
        for path in sorted(ROOT.rglob("*")):
            relative = path.relative_to(ROOT).as_posix()
            self.assertFalse(path.is_symlink(), "symlink rejected")
            if path.is_dir():
                continue
            self.assertTrue(path.is_file(), "special file rejected")
            self.assertNotIn(path.suffix.lower(), banned_suffixes, "binary or signing material rejected")
            self.assertFalse(privacy_issues(relative, bindings), "unsafe relative filename")
            content = path.read_bytes()
            self.assertNotIn(b"\x00", content, "binary content rejected")
            decoded = content.decode("utf-8", errors="strict")
            self.assertEqual(privacy_issues(decoded, bindings), [], "privacy finding; inspect locally without exporting matches")
            observed.add(relative)
        self.assertEqual(observed, expected, "unexpected or missing package files")


if __name__ == "__main__":
    unittest.main()
