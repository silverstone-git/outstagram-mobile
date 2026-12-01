"""Drop the `const` that encloses each tr() call the analyzer rejects in a constant expression (after
tool/l10n_codemod.py). Repeats `dart analyze` until no such error is left.

    python tool/l10n_unconst.py
"""
from __future__ import annotations

import re
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
CODES = {"CONST_EVAL_METHOD_INVOCATION", "CONST_WITH_NON_CONSTANT_ARGUMENT", "INVALID_CONSTANT",
         "NON_CONSTANT_LIST_ELEMENT", "NON_CONSTANT_MAP_VALUE", "NON_CONSTANT_MAP_ELEMENT", "NON_CONSTANT_SET_ELEMENT",
         "CONST_INITIALIZED_WITH_NON_CONSTANT_VALUE", "NON_CONSTANT_DEFAULT_VALUE", "CONST_EVAL_TYPE_BOOL_NUM_STRING",
         "CONST_CONSTRUCTOR_PARAM_TYPE_MISMATCH", "NON_CONSTANT_CASE_EXPRESSION"}


def errors():
    r = subprocess.run("dart analyze --format=machine lib", cwd=ROOT, capture_output=True, text=True, shell=True,
                       encoding="utf-8")
    out = []
    for line in (r.stdout + r.stderr).splitlines():
        p = line.split("|")
        if len(p) >= 8 and p[0] == "ERROR" and p[2] in CODES:
            out.append((Path(p[3]), int(p[4]), int(p[5]), p[2]))
    return out


def skip_string(s: str, i: int) -> int:
    q = s[i]
    triple = s.startswith(q * 3, i)
    j = i + (3 if triple else 1)
    while j < len(s):
        if s[j] == "\\":
            j += 2
            continue
        if triple and s.startswith(q * 3, j):
            return j + 3
        if not triple and s[j] == q:
            return j + 1
        j += 1
    return j


def group_end(s: str, i: int) -> int:
    """s[i] is an opening bracket: index after its match (strings and comments skipped)."""
    pairs = {"(": ")", "[": "]", "{": "}", "<": ">"}
    stack = [pairs[s[i]]]
    j = i + 1
    while j < len(s) and stack:
        c = s[j]
        if c in "'\"":
            j = skip_string(s, j)
            continue
        if s.startswith("//", j):
            j = s.find("\n", j)
            continue
        if c in "([{":
            stack.append(pairs[c])
        elif c in ")]}":
            stack.pop()
        j += 1
    return j


def const_extent(s: str, k: int) -> tuple[int, bool]:
    """`const` at s[k]: (end of the constant expression or declaration, is_declaration)."""
    j = k + 5
    while s[j].isspace():
        j += 1
    m = re.match(r"[A-Za-z_][\w.]*(?:\s*<[^;{}()]*?>)?\s*", s[j:])
    if m:
        after = j + m.end()
        if after < len(s) and s[after] in "([{":
            return group_end(s, after), False
        # `const name = …;` / `static const name = …;` / `const Type name = …;`
        semi = s.find(";", j)
        return semi, True
    if s[j] in "([{<":
        if s[j] == "<":  # const <T>[...]
            j = group_end(s, j)
            while s[j].isspace():
                j += 1
        return group_end(s, j), False
    return j, False


def fix(path: Path, line: int, col: int) -> bool:
    s = path.read_text(encoding="utf-8")
    lines = s.split("\n")
    off = sum(len(x) + 1 for x in lines[:line - 1]) + col - 1
    for m in reversed(list(re.finditer(r"\bconst\b", s[:off]))):
        k = m.start()
        end, decl = const_extent(s, k)
        if k <= off < end:
            new = s[:k] + ("final" if decl else "") + s[k + 5:]
            if not decl:
                new = s[:k] + s[k + 5:].lstrip(" ")
            path.write_text(new, encoding="utf-8", newline="")
            return True
    print(f"no enclosing const for {path}:{line}:{col}")
    return False


def main() -> None:
    for round_ in range(30):
        errs = errors()
        print(f"round {round_}: {len(errs)} const errors")
        if not errs:
            return
        done = set()
        changed = False
        for path, line, col, _ in errs:
            if path in done:
                continue  # offsets shift after an edit: one fix per file per round
            if fix(path, line, col):
                changed = True
                done.add(path)
        if not changed:
            sys.exit("stuck")


if __name__ == "__main__":
    main()
