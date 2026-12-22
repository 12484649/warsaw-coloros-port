#!/usr/bin/env python3
"""Independent structural verification. Does not assemble or run device code."""
import argparse
import re
from pathlib import Path

OWNER = "Landroid/app/OplusActivityThreadExtImpl;"
BEGIN = "# WX_DEVKIT_HELPERS_BEGIN"
END = "# WX_DEVKIT_HELPERS_END"
HOOK = ("invoke-static/range {p1 .. p1}, " + OWNER
        + "->wxDevkitApply(Landroid/content/pm/ApplicationInfo;)V")


def require(condition, reason):
    if not condition:
        raise ValueError(reason)


def lines(text):
    return [s.strip() for s in text.splitlines() if s.strip() and not s.strip().startswith("#")]


def verify(text, original=None):
    require(text.count(BEGIN) == text.count(END) == 1, "helper markers")
    head, rest = text.split(BEGIN)
    block, tail = rest.split(END)
    require(not tail.strip(), "unexpected trailing content")
    require(re.search(r"^\.class\s+[^\n]* " + re.escape(OWNER) + r"\s*$", head, re.M), "class")
    require(head.count("wxDevkit") == 1, "extra helper call outside helpers")
    require(not re.search(r"\bsput\S*[^\n]*->SDK_INT:|const-string[^\n]*\"SDK_INT\"", text), "SDK setter")
    methods = list(re.finditer(r"^\.method[^\n]*\n.*?^\.end method[ \t]*$", head, re.M | re.S))
    target = [m for m in methods if m.group().splitlines()[0].split()[-1] ==
              "hookBindApplication(Landroid/content/pm/ApplicationInfo;)V"]
    require(len(target) == 1, "unique hook")
    require("static" not in target[0].group().splitlines()[0].split(), "instance hook")
    hook_lines = lines(target[0].group())
    require(hook_lines.count(HOOK) == 1, "p1 call")
    # No original opcode or branch may precede the injected call.
    before_call = hook_lines[1:hook_lines.index(HOOK)]
    depth = 0
    declarations = []
    for item in before_call:
        if item.startswith((".annotation ", ".subannotation ")):
            depth += 1
        elif item in (".end annotation", ".end subannotation"):
            depth -= 1
        elif not depth:
            require(item.startswith("."), "hook is not at entry")
            match = re.fullmatch(r"\.(locals|registers)\s+(\d+)", item)
            if match:
                declarations.append((match[1], int(match[2])))
    require(depth == 0 and len(declarations) == 1, "hook registers")
    kind, count = declarations[0]
    require((2 if kind == "registers" else 0) <= count <= 65533, "register bounds")
    helpers = re.findall(r"^\.method[^\n]*\n.*?^\.end method[ \t]*$", block, re.M | re.S)
    require(len(helpers) == 3 and lines(block) == sum((lines(m) for m in helpers), []), "helper set")
    scope = lines(helpers[0])
    expected_scope = lines('''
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
''')
    require(scope == expected_scope, "exact package equality and guarded call required")
    five = lines(helpers[1])
    require(five[:2] == [".method private static wxDevkitSetFive()V", ".locals 3"], "five-field entry")
    require(five[-2:] == ["return-void", ".end method"] and len(five) == 24, "five-field length")
    fields = (("Landroid/os/Build;", "MANUFACTURER"), ("Landroid/os/Build;", "MODEL"),
              ("Landroid/os/Build$VERSION;", "RELEASE"), ("Landroid/os/Build$VERSION;", "INCREMENTAL"),
              ("Landroid/os/Build;", "DISPLAY"))
    for index, (owner, field) in enumerate(fields):
        group = five[2 + index * 4:6 + index * 4]
        require(group[0] == "const-class v0, " + owner, "field owner")
        require(group[1] == 'const-string v1, "' + field + '"', "field name")
        require(re.fullmatch(r'const-string v2, "[A-Za-z0-9][A-Za-z0-9 ._+\-]{0,159}"', group[2]), "field value")
        require(group[3] == "invoke-static {v0, v1, v2}, " + OWNER
                + "->wxDevkitSetField(Ljava/lang/Class;Ljava/lang/String;Ljava/lang/String;)V", "field call")
    expected_setter = lines('''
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
''')
    require(lines(helpers[2]) == expected_setter, "p1 preservation and visible exception logging required")
    if original is not None:
        restored = head.replace("    " + HOOK + "\n", "", 1)
        require(restored == original + "\n\n", "non-patch source changed")
    return True


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--input-smali", required=True, type=Path)
    parser.add_argument("--original-smali", type=Path, help="Also check that original text was preserved")
    args = parser.parse_args()
    try:
        original = args.original_smali.read_text(encoding="utf-8") if args.original_smali else None
        verify(args.input_smali.read_text(encoding="utf-8"), original)
    except (OSError, UnicodeError, ValueError):
        print("FAIL: input or static structure rejected")
        return 1
    print("PASS: exact scope, five fields, preserved arguments, visible errors; runtime UNTESTED")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
