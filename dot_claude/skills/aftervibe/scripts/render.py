"""Fill {placeholder}s in a prompt template.

usage: render.py <template> <run_dir> [key=file_or_@literal ...] > rendered.md
Placeholders default to files in run_dir (see DEFAULTS); `key=@text` substitutes text literally,
`key=path` substitutes a file's contents (relative paths resolve against run_dir).
Unknown placeholders are left untouched, so JSON braces inside substituted text are safe.
"""
import os
import sys

DEFAULTS = {
    "conversation_context": "transcript.txt",
    "unified_diff": "diff.patch",
    "metadata_json": "metadata.json",
    "observed_test_commands": "observed_test_commands.txt",
}


def render(template, run_dir, overrides=None):
    sources = {**DEFAULTS, **(overrides or {})}
    text = open(template).read()
    values = {}
    for key, src in sources.items():
        if "{" + key + "}" not in text:
            continue
        if src.startswith("@"):
            values[key] = src[1:]
        else:
            path = src if os.path.isabs(src) else os.path.join(run_dir, src)
            values[key] = open(path).read()
    # Single pass so substituted text is never re-scanned for placeholders.
    out, i = [], 0
    while i < len(text):
        j = text.find("{", i)
        if j < 0:
            out.append(text[i:])
            break
        k = text.find("}", j)
        key = text[j + 1:k] if k > j else None
        if key in values:
            out.append(text[i:j] + values[key])
            i = k + 1
        else:
            out.append(text[i:j + 1])
            i = j + 1
    return "".join(out)


def main():
    template, run_dir, *pairs = sys.argv[1:]
    overrides = dict(p.split("=", 1) for p in pairs)
    sys.stdout.write(render(template, run_dir, overrides))


if __name__ == "__main__":
    main()
