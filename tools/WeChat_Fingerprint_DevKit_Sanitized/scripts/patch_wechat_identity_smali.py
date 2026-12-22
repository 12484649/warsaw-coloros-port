#!/usr/bin/env python3
"""Generate an offline, exact-package compatibility patch; standard library only."""
import argparse
import re
from pathlib import Path

CLASS = "Landroid/app/OplusActivityThreadExtImpl;"
SIGNATURE = "hookBindApplication(Landroid/content/pm/ApplicationInfo;)V"
BEGIN = "# WX_DEVKIT_HELPERS_BEGIN"
END = "# WX_DEVKIT_HELPERS_END"
CALL = ("    invoke-static/range {p1 .. p1}, " + CLASS
        + "->wxDevkitApply(Landroid/content/pm/ApplicationInfo;)V\n")
FIELDS = (
    ("Landroid/os/Build;", "MANUFACTURER", "manufacturer"),
    ("Landroid/os/Build;", "MODEL", "model"),
    ("Landroid/os/Build$VERSION;", "RELEASE", "release"),
    ("Landroid/os/Build$VERSION;", "INCREMENTAL", "incremental"),
    ("Landroid/os/Build;", "DISPLAY", "display"),
)


def entry_offset(method):
    """Find the first opcode/label, respecting method and parameter annotations."""
    offset = 0
    depth = 0
    registers = []
    for index, line in enumerate(method.splitlines(keepends=True)):
        item = line.strip()
        if index == 0:
            offset += len(line)
            continue
        if item.startswith((".annotation ", ".subannotation ")):
            depth += 1
        elif item in (".end annotation", ".end subannotation"):
            depth -= 1
        elif not depth:
            match = re.fullmatch(r"\.(locals|registers)\s+(\d+)", item)
            if match:
                registers.append((match[1], int(match[2])))
            elif item and not item.startswith((".", "#")):
                if len(registers) != 1:
                    raise ValueError("expected one register declaration")
                kind, count = registers[0]
                if count < (2 if kind == "registers" else 0) or count > 65533:
                    raise ValueError("unsupported register count")
                return offset
        offset += len(line)
    raise ValueError("missing method entry")


def helpers(profile):
    rows = []
    for owner, field, key in FIELDS:
        value = profile[key]
        if not re.fullmatch(r"[A-Za-z0-9][A-Za-z0-9 ._+\-]{0,159}", value):
            raise ValueError("profile values must be short printable identity strings")
        rows.extend((
            "    const-class v0, " + owner,
            '    const-string v1, "' + field + '"',
            '    const-string v2, "' + value + '"',
            "    invoke-static {v0, v1, v2}, " + CLASS
            + "->wxDevkitSetField(Ljava/lang/Class;Ljava/lang/String;Ljava/lang/String;)V",
        ))
    return """
# WX_DEVKIT_HELPERS_BEGIN
.method private static wxDevkitApply(Landroid/content/pm/ApplicationInfo;)V
    .locals 2
    if-eqz p0, :wx_done
    iget-object v0, p0, Landroid/content/pm/ApplicationInfo;->packageName:Ljava/lang/String;
    if-eqz v0, :wx_done
    const-string v1, "com.tencent.mm"
    invoke-virtual {v0, v1}, Ljava/lang/String;->equals(Ljava/lang/Object;)Z
    move-result v0
    if-eqz v0, :wx_done
    invoke-static {}, Landroid/app/OplusActivityThreadExtImpl;->wxDevkitSetFive()V
    :wx_done
    return-void
.end method

.method private static wxDevkitSetFive()V
    .locals 3
""" + "\n".join(rows) + """
    return-void
.end method

.method private static wxDevkitSetField(Ljava/lang/Class;Ljava/lang/String;Ljava/lang/String;)V
    .locals 2
    :wx_try_start
    invoke-virtual {p0, p1}, Ljava/lang/Class;->getDeclaredField(Ljava/lang/String;)Ljava/lang/reflect/Field;
    move-result-object v0
    const/4 v1, 0x1
    invoke-virtual {v0, v1}, Ljava/lang/reflect/Field;->setAccessible(Z)V
    const/4 v1, 0x0
    invoke-virtual {v0, v1, p2}, Ljava/lang/reflect/Field;->set(Ljava/lang/Object;Ljava/lang/Object;)V
    :wx_try_end
    .catch Ljava/lang/ReflectiveOperationException; {:wx_try_start .. :wx_try_end} :wx_error
    .catch Ljava/lang/SecurityException; {:wx_try_start .. :wx_try_end} :wx_error
    return-void
    :wx_error
    move-exception v0
    const-string v1, "WxIdentity"
    invoke-static {v1, p1, v0}, Landroid/util/Log;->w(Ljava/lang/String;Ljava/lang/String;Ljava/lang/Throwable;)I
    return-void
.end method
# WX_DEVKIT_HELPERS_END
"""


def patch(source, profile):
    if "wxDevkit" in source or "WX_DEVKIT" in source:
        raise ValueError("already patched or reserved helper collision")
    if not re.search(r"^\.class\s+[^\n]* " + re.escape(CLASS) + r"\s*$", source, re.M):
        raise ValueError("unexpected class")
    methods = list(re.finditer(r"^\.method[^\n]*\n.*?^\.end method[ \t]*$", source, re.M | re.S))
    targets = [m for m in methods if m.group().splitlines()[0].split()[-1] == SIGNATURE]
    if len(targets) != 1:
        raise ValueError("target method must be unique")
    target = targets[0]
    if "static" in target.group().splitlines()[0].split():
        raise ValueError("target must be an instance method")
    at = target.start() + entry_offset(target.group())
    result = source[:at] + CALL + source[at:]
    return result + "\n" + helpers(profile)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--input-smali", required=True, type=Path)
    parser.add_argument("--output-smali", required=True, type=Path)
    for _, _, name in FIELDS:
        parser.add_argument("--" + name, required=True)
    args = parser.parse_args()
    try:
        source = args.input_smali.read_text(encoding="utf-8")
        result = patch(source, vars(args))
        # Sibling verifier is included in this package; no repository imports.
        from verify_patched_smali import verify
        verify(result, source)
        with args.output_smali.open("x", encoding="utf-8", newline="\n") as stream:
            stream.write(result)
    except (OSError, UnicodeError, ValueError):
        print("REJECT: invalid source/profile, duplicate patch, or unavailable output")
        return 1
    print("PASS: patch written; static checks only")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
