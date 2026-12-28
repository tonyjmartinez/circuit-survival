#!/usr/bin/env python3
"""Safe search-and-replace patcher (copy into any project).

Every edit must match its old text EXACTLY ONCE in the file (or the number
given with "all"/count); if any edit fails, NO file is written. That makes
scripted edits fail loudly instead of silently doing the wrong thing.

Python use:
    from patch import patch
    patch("scripts/car.gd", [("const A := 1", "const A := 2")])

CLI use (patch file, or stdin with "-"):
    python3 tools/patch.py edits.patch
Format - one or more blocks:
    @@@ scripts/car.gd
    <<<
    old text (any number of lines)
    ===
    new text
    >>>
Add "@@@ path all" to replace every occurrence of each block in that file.
"""
import sys


def patch(path, edits, expect=1, dry_run=False):
    """Apply [(old, new), ...] to path. expect: 1 (default), an int, or "all"."""
    with open(path, encoding="utf-8") as f:
        text = f.read()
    for i, (old, new) in enumerate(edits):
        n = text.count(old)
        ok = n >= 1 if expect == "all" else n == expect
        if not ok:
            raise SystemExit(f"patch: {path}: edit {i + 1} matched {n}x (want {expect}):\n{old[:200]}")
        text = text.replace(old, new)
    if not dry_run:
        with open(path, "w", encoding="utf-8") as f:
            f.write(text)
    return text


def parse(src):
    """Parse the block format into {path: (expect, [(old, new), ...])}."""
    out, path, mode, old, new, expect = {}, None, None, [], [], 1
    for line in src.splitlines(keepends=True):
        s = line.rstrip("\n")
        if s.startswith("@@@ ") and mode is None:
            parts = s[4:].split()
            path, expect = parts[0], ("all" if len(parts) > 1 and parts[1] == "all" else 1)
            out.setdefault(path, (expect, []))
        elif s == "<<<" and mode is None:
            mode, old, new = "old", [], []
        elif s == "===" and mode == "old":
            mode = "new"
        elif s == ">>>" and mode == "new":
            out[path][1].append(("".join(old).rstrip("\n"), "".join(new).rstrip("\n")))
            mode = None
        elif mode == "old":
            old.append(line)
        elif mode == "new":
            new.append(line)
    if mode is not None:
        raise SystemExit("patch: unterminated block")
    return out


def main():
    if len(sys.argv) != 2:
        raise SystemExit(__doc__)
    src = sys.stdin.read() if sys.argv[1] == "-" else open(sys.argv[1], encoding="utf-8").read()
    plan = parse(src)
    staged = {p: patch(p, e, x, dry_run=True) for p, (x, e) in plan.items()}  # all-or-nothing
    for p, text in staged.items():
        with open(p, "w", encoding="utf-8") as f:
            f.write(text)
        print(f"patched {p} ({len(plan[p][1])} edit(s))")


if __name__ == "__main__":
    main()
