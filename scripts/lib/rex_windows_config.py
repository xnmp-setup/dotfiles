"""Merge tracked settings into Rex's config.ini on Windows.

  python3 -I rex_windows_config.py <tracked.ini> <config.ini>

Rex and set-theme both write config.ini too, so only the tracked settings are
changed and every other line is kept. The file is rewritten (atomically) only
when a value differs, because Rex reloads it on every write.

Exit status: 0 merged or already up to date; 1 not merged, with the reason on
stderr.
"""

import os
import re
import sys

# -I leaves the script's own directory off the import path.
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from rex_windows_theme import SECTION, _read, _write_if_changed  # noqa: E402

SETTING = re.compile(r"^\s*([^#\s=][^=]*?)\s*=(.*)$")
COMMENTED = re.compile(r"^#\s?([^#\s=]+)\s*=")


def _section(line):
    """The section a header line opens ("" for the global one), else None."""
    header = SECTION.match(line)
    if not header:
        return None
    name = header.group(1).strip()
    return "" if name == "*" else name


def _setting(line):
    """(key, value without its trailing comment), or None."""
    match = SETTING.match(line.rstrip("\r\n"))
    return match and (match.group(1), re.split(r"\s#", match.group(2))[0].strip())


def parse(text):
    """{(section, key): value} of the active settings."""
    settings, section = {}, ""
    for line in text.splitlines():
        header = _section(line)
        if header is not None:
            section = header
        elif _setting(line):
            key, value = _setting(line)
            settings[section, key] = value
    return settings


def set_value(text, section, key, value):
    """text with key = value in section.

    Replaces the active line(s), else enables the commented default Rex
    writes, else adds the key at the top of the section, which is created at
    the end of the file when missing.
    """
    newline = "\r\n" if "\r\n" in text else "\n"
    lines = text.splitlines(keepends=True)
    if lines and not lines[-1].endswith("\n"):
        lines[-1] += newline
    setting = f"{key} = {value}".rstrip() + newline

    active, commented = [], None
    current, top = "", 0 if section == "" else None
    for i, line in enumerate(lines):
        header = _section(line)
        if header is not None:
            current = header
            if current == section and top is None:
                top = i + 1
        elif current == section:
            found, example = _setting(line), COMMENTED.match(line)
            if found and found[0] == key:
                active.append(i)
            elif example and example.group(1) == key and commented is None:
                commented = i

    if active:
        for i in active:
            if _setting(lines[i])[1] != value:
                lines[i] = setting
    elif commented is not None:
        lines[commented] = setting
    elif top is not None:
        lines.insert(top, setting)
    else:
        lines += [newline, f"[{section}]{newline}", setting]
    return "".join(lines)


def merge(tracked, config):
    """config with every tracked setting; ValueError if the formats differ."""
    settings = parse(tracked)
    wanted = settings.pop(("", "version"), None)
    actual = parse(config).get(("", "version"))
    if wanted != actual:
        raise ValueError(f"config.ini is version {actual}, the tracked settings are for {wanted}")
    for (section, key), value in settings.items():
        config = set_value(config, section, key, value)
    return config


def main(argv):
    if len(argv) != 3:
        print("usage: rex_windows_config.py <tracked.ini> <config.ini>", file=sys.stderr)
        return 1
    texts = [_read(path, newline="") for path in argv[1:]]
    if None in texts:
        print(f"cannot read {argv[1 + texts.index(None)]}", file=sys.stderr)
        return 1
    try:
        if _write_if_changed(argv[2], merge(*texts)):
            print("windows Rex sync: updated config.ini")
    except (OSError, ValueError) as error:
        print(error, file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
