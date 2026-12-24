"""Collects the text players see into project/locale/unproven.pot, the template for translations.

Godot translates the text of controls (labels, buttons, tooltips) by itself once a translation for
the language is added (Project Settings > Localization > Translations): the text is the key. This
gathers that text from the scripts and scenes, so translators get all of it in one file:

    python tools/extract_text.py

What counts as text: string literals in .gd files that read like words for people (a capital
letter or a space, at least two letters), and `text`, `tooltip_text` and `placeholder_text` in
.tscn files. Paths, StringNames (&"..."), settings keys, node names and lines that only print or
report errors are left out. Formatted text ("%d players") is collected as written; to translate it,
the script must pass it through tr() before formatting it, which is not done everywhere yet.
"""
import os
import re
import sys

ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "project")
OUT = os.path.join(ROOT, "locale", "unproven.pot")
SKIP_DIRS = {".godot", "addons", "bin", "locale"}
SKIP_FILES = ("_self_test.gd", "_smoke_test.gd", "benchmark")

STRING = re.compile(r'(?<![&\w])"((?:[^"\\\n]|\\.)*)"')
SKIP_LINE = re.compile(r"\b(print|printerr|push_error|push_warning|assert|preload|load|get_node|has_node|find_child"
                       r"|get_value|set_value|has_setting|get_setting|ProjectSettings|InputMap|get_meta|set_meta|has_meta"
                       r"|add_theme_\w+_override|theme_type_variation|connect|emit_signal|call_deferred|rpc|OS\.)\b")
SCENE_TEXT = re.compile(r'^(text|tooltip_text|placeholder_text) = "((?:[^"\\]|\\.)*)"', re.M)


def wanted(text: str) -> bool:
    if len(re.findall(r"[A-Za-z]", text)) < 2:
        return False
    if "://" in text or text.startswith(("res:", "user:", "/", "#")) or text.endswith((".gd", ".tscn", ".png", ".tres", ".json", ".cfg")):
        return False
    if re.fullmatch(r"[a-z0-9_./:\-]+", text):   # keys, ids, file names
        return False
    if re.fullmatch(r"\[/?\w+[^\]]*\]", text) or re.fullmatch(r"[A-Z0-9_]+", text):   # bbcode tags, constants
        return False
    return bool(re.search(r"[A-Z]", text) or " " in text)


def collect() -> dict:
    found: dict = {}
    for folder, dirs, files in os.walk(ROOT):
        dirs[:] = sorted(d for d in dirs if d not in SKIP_DIRS and not d.startswith("."))
        for name in sorted(files):
            path = os.path.join(folder, name)
            where = os.path.relpath(path, ROOT).replace(os.sep, "/")
            if name.endswith(".gd") and not name.startswith("zz_") and not any(part in name for part in SKIP_FILES):
                with open(path, encoding="utf-8") as file:
                    for number, line in enumerate(file, 1):
                        code = line.split("#", 1)[0] if line.lstrip().startswith("#") else line
                        if line.lstrip().startswith("#") or SKIP_LINE.search(code):
                            continue
                        for match in STRING.finditer(code):
                            text = match.group(1)
                            if wanted(text):
                                found.setdefault(text, []).append(f"res://{where}:{number}")
            elif name.endswith(".tscn"):
                with open(path, encoding="utf-8") as file:
                    content = file.read()
                for match in SCENE_TEXT.finditer(content):
                    text = match.group(2)
                    if wanted(text):
                        line = content.count("\n", 0, match.start()) + 1
                        found.setdefault(text, []).append(f"res://{where}:{line}")
    return found


def main() -> int:
    found = collect()
    os.makedirs(os.path.dirname(OUT), exist_ok=True)
    with open(OUT, "w", encoding="utf-8", newline="\n") as out:
        out.write('# Text of Unproven, for translators. Made by tools/extract_text.py: run it again after changes.\n')
        out.write('msgid ""\nmsgstr ""\n"Content-Type: text/plain; charset=UTF-8\\n"\n\n')
        for text in sorted(found, key=lambda t: found[t][0]):
            for place in found[text][:5]:
                out.write(f"#: {place}\n")
            out.write(f'msgid "{text}"\nmsgstr ""\n\n')
    print(f"{len(found)} texts in {os.path.relpath(OUT)}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
