"""Wrap user-visible string literals in tr() and collect the English catalog (languages plan Phase 3, docs/i18n.md).

    python tool/l10n_codemod.py            # rewrite lib/, write i18n/strings.json (sorted English keys)
    python tool/l10n_codemod.py --check    # only list what would be wrapped, change nothing
    python tool/l10n_codemod.py --catalog  # rebuild i18n/strings.json from the tr('...') calls already in lib/

Positions: Text('…'), tooltip:/label:/title:/subtitle:/hintText:/labelText:/helperText:/errorText:/message:/
content:/semanticLabel:/counterText:/prefixText:/suffixText: '…', and switch arms `=> 'Sentence like this'`.
'$x' / '${expr}' become {x} / {p0} placeholders: tr('{n} answered', {'n': n}). Strings without letters outside
placeholders are left alone. Adjacent literals ('a' 'b') are joined. Afterwards run tool/l10n_unconst.py until
`flutter analyze` is clean (a tr() call can't sit inside a const expression). New code: write tr('...') yourself
and run --catalog, then translate (outstagram-server: python -m forge.translate.ui).
"""
from __future__ import annotations

import json
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
LIB = ROOT / "lib"
CATALOG = ROOT / "i18n" / "strings.json"
SKIP = {"core/l10n/tr.dart", "features/auth/brand_mark.dart"}  # the brand name is never translated
IMPORT = "import 'package:outstagram/core/l10n/tr.dart';"
QUOTES = "'\""

KEYS = ["tooltip", "label", "title", "subtitle", "hintText", "labelText", "helperText", "errorText", "message",
        "content", "semanticLabel", "semanticsLabel", "counterText", "prefixText", "suffixText", "text", "helpText",
        "confirmText", "cancelText", "fieldLabelText"]
HEAD = re.compile(r"(?<![\w.])(?:(?:const\s+)?Text\(\s*|(?:const\s+)?_[A-Z]\w*\(\s*|(?:" + "|".join(KEYS)
                  + r"):\s*|=>\s*)(?=['\"])")
# label tuples in lists: ('Avg accuracy', value, icon) / (icon, icon, 'Home'); never a call like academic('Academic')
TUPLE = re.compile(r"(?:(?<![\w>?])\(\s*(?='[A-Z][a-z'])|,\s*(?='[A-Z][a-z'][^'\n]*'\s*\)))")
ESC = {"n": "\n", "t": "\t", "'": "'", '"': '"', "\\": "\\", "$": "$"}


def scan_literal(s: str, i: int) -> int:
    """End index (after the closing quote) of the plain string literal starting at s[i], or -1. Understands
    escapes and ${...} interpolations containing their own strings and braces. Raw/triple strings: -1."""
    if i >= len(s) or s[i] not in QUOTES:
        return -1
    q = s[i]
    if s.startswith(q * 3, i) or (i > 0 and s[i - 1] in "rR" and (i < 2 or not (s[i - 2].isalnum() or s[i - 2] == "_"))):
        return -1
    j = i + 1
    while j < len(s):
        ch = s[j]
        if ch == "\\":
            j += 2
            continue
        if ch == "\n":
            return -1
        if ch == q:
            return j + 1
        if ch == "$" and j + 1 < len(s) and s[j + 1] == "{":
            depth, k = 1, j + 2
            while k < len(s) and depth:
                c = s[k]
                if c in QUOTES:
                    e = scan_literal(s, k)
                    if e < 0:
                        return -1
                    k = e
                    continue
                depth += {"{": 1, "}": -1}.get(c, 0)
                k += 1
            j = k
            continue
        j += 1
    return -1


def parse_literals(s: str, i: int):
    """Adjacent string literals starting at s[i] -> (end, [raw bodies]); None if not a plain literal run."""
    bodies, j = [], i
    while True:
        e = scan_literal(s, j)
        if e < 0:
            break
        bodies.append(s[j + 1:e - 1])
        j = e
        k = j
        while k < len(s) and s[k] in " \t\r\n":
            k += 1
        if k < len(s) and s[k] in QUOTES and scan_literal(s, k) > 0:
            j = k
            continue
        break
    return (j, bodies) if bodies else None


def split_interp(body: str):
    """Raw Dart literal body -> list of ('text', raw) / ('expr', code)."""
    out, buf, i = [], [], 0
    while i < len(body):
        ch = body[i]
        if ch == "\\" and i + 1 < len(body):
            buf.append(body[i:i + 2])
            i += 2
            continue
        if ch == "$" and i + 1 < len(body):
            if body[i + 1] == "{":
                depth, k = 1, i + 2
                while k < len(body) and depth:
                    if body[k] in QUOTES:
                        e = scan_literal(body, k)
                        if e > 0:
                            k = e
                            continue
                    depth += {"{": 1, "}": -1}.get(body[k], 0)
                    k += 1
                out.append(("text", "".join(buf)))
                buf = []
                out.append(("expr", body[i + 2:k - 1]))
                i = k
                continue
            m = re.match(r"[A-Za-z_]\w*", body[i + 1:])
            if m:
                out.append(("text", "".join(buf)))
                buf = []
                out.append(("expr", m.group(0)))
                i += 1 + m.end()
                continue
        buf.append(ch)
        i += 1
    out.append(("text", "".join(buf)))
    return [p for p in out if p[1] != "" or p[0] == "expr"]


def unescape(raw: str) -> str:
    def one(m):
        if m.group(1):
            return chr(int(m.group(1) or m.group(2), 16))
        if m.group(2):
            return chr(int(m.group(2), 16))
        return ESC.get(m.group(3), m.group(3))
    return re.sub(r"\\u([0-9a-fA-F]{4})|\\u\{([0-9a-fA-F]+)\}|\\(.)", one, raw)


def template(bodies: list[str], quote_of: list[str]):
    """-> (runtime English key, single-quoted Dart literal for the key, {name: expr}) or None (nothing to translate)."""
    args, key_parts = {}, []
    n = 0
    for body, q in zip(bodies, quote_of):
        for kind, v in split_interp(body):
            if kind == "text":
                key_parts.append(unescape(v))
            else:
                name = v if re.fullmatch(r"[A-Za-z_]\w*", v) else None
                if name is None or (name in args and args[name] != v):
                    name = f"p{n}"
                    n += 1
                args[name] = v
                key_parts.append("{" + name + "}")
    key = "".join(key_parts)
    if len(re.findall(r"[A-Za-z]", re.sub(r"\{\w+\}", "", key))) < 2:
        return None
    lit = "'" + key.replace("\\", "\\\\").replace("'", "\\'").replace("$", "\\$").replace("\n", "\\n") + "'"
    return key, lit, args


def rewrite(src: str, keys: set) -> tuple[str, int]:
    out, i, n = [], 0, 0
    for m in HEAD.finditer(src):
        if m.start() < i:
            continue
        lit = parse_literals(src, m.end())
        if not lit:
            continue
        end, bodies = lit
        quotes = []
        j = m.end()
        for b in bodies:  # the quote char of each literal, in order
            while src[j] not in QUOTES:
                j += 1
            quotes.append(src[j])
            j += len(b) + 2
        t = template(bodies, quotes)
        if not t:
            continue
        key, dart_lit, args = t
        if m.group(0).lstrip().startswith("=>") and not re.match(r"[A-Z][a-z']*[ ,.!?]", key):
            continue  # switch arms / getters: only sentence-like UI text, never ids or JSON keys
        call = "tr(" + dart_lit
        if args:
            call += ", {" + ", ".join(f"'{k}': {v}" for k, v in args.items()) + "}"
        call += ")"
        head = re.sub(r"^(\s*)const\s+", r"\1", m.group(0))
        out.append(src[i:m.start()] + head + call)
        i = end
        keys.add(key)
        n += 1
    out.append(src[i:])
    return "".join(out), n


UI_LINE = re.compile(r"(?<![\w.])(?:Text\(|(?:" + "|".join(KEYS) + r"):)")
BRANCH = re.compile(r"(?:(?<=\s)\?|(?<=\s):)\s*(?=['\"])")


def rewrite_ternaries(src: str, keys: set) -> tuple[str, int]:
    """`Text(cond ? 'A' : 'B')` and friends: wrap each branch literal (lines with a UI position, no tr( yet)."""
    out, n = [], 0
    for line in src.split("\n"):
        m = UI_LINE.search(line)
        q = line.find(" ? ", m.end()) if m and "tr(" not in line else -1
        if q < 0:
            out.append(line)
            continue
        parts, i = [], 0
        for b in BRANCH.finditer(line, q):
            if b.start() < i:
                continue
            lit = parse_literals(line, b.end())
            if not lit:
                continue
            end, bodies = lit
            quotes = [line[b.end()]] * len(bodies)
            t = template(bodies, quotes)
            if not t:
                continue
            key, dart_lit, args = t
            call = "tr(" + dart_lit + (", {" + ", ".join(f"'{k}': {v}" for k, v in args.items()) + "}" if args else "") + ")"
            parts.append(line[i:b.end()] + call)
            i = end
            keys.add(key)
            n += 1
        parts.append(line[i:])
        out.append("".join(parts))
    return "\n".join(out), n


def rewrite_tuples(src: str, keys: set) -> tuple[str, int]:
    """Capitalised UI labels at the start or end of a tuple/record literal."""
    out, i, n = [], 0, 0
    for m in TUPLE.finditer(src):
        if m.start() < i:
            continue
        lit = parse_literals(src, m.end())
        if not lit:
            continue
        end, bodies = lit
        t = template(bodies, [src[m.end()]] * len(bodies))
        if not t or not re.match(r"[A-Z][a-z']", t[0]):
            continue
        key, dart_lit, args = t
        call = "tr(" + dart_lit + (", {" + ", ".join(f"'{k}': {v}" for k, v in args.items()) + "}" if args else "") + ")"
        out.append(src[i:m.end()] + call)
        i = end
        keys.add(key)
        n += 1
    out.append(src[i:])
    return "".join(out), n


def add_import(src: str) -> str:
    if re.search(r"^import '[^']*core/l10n/tr\.dart';", src, re.M):
        return src
    imports = list(re.finditer(r"^import .*;[ \t]*$", src, re.M))
    if imports:
        last = imports[-1]
        return src[:last.end()] + "\n" + IMPORT + src[last.end():]
    lib = re.search(r"^library[^;]*;[ \t]*$", src, re.M)
    if lib:
        return src[:lib.end()] + "\n\n" + IMPORT + src[lib.end():]
    return IMPORT + "\n" + src


CALL = re.compile(r"(?<![\w.])tr\(\s*(?=['\"])")


def catalog_from_lib() -> list[str]:
    keys = set()
    for f in LIB.rglob("*.dart"):
        src = f.read_text(encoding="utf-8")
        for m in CALL.finditer(src):
            e = scan_literal(src, m.end())
            if e > 0:
                keys.add(unescape(src[m.end() + 1:e - 1]))
    return sorted(keys)


def main() -> None:
    check = "--check" in sys.argv
    if "--catalog" not in sys.argv:
        total = 0
        for f in sorted(LIB.rglob("*.dart")):
            rel = f.relative_to(LIB).as_posix()
            if rel in SKIP or rel.endswith(".g.dart"):
                continue
            src = f.read_text(encoding="utf-8")
            new, n = rewrite(src, set())
            new, n2 = rewrite_ternaries(new, set())
            new, n3 = rewrite_tuples(new, set())
            n += n2 + n3
            if n:
                total += n
                if not check:
                    f.write_text(add_import(new), encoding="utf-8", newline="")
                print(f"{n:4} {rel}")
        print(f"{total} strings wrapped")
    if not check:
        keys = catalog_from_lib()
        CATALOG.parent.mkdir(exist_ok=True)
        CATALOG.write_text(json.dumps(keys, ensure_ascii=False, indent=0) + "\n", encoding="utf-8")
        print(f"{len(keys)} catalog keys")


if __name__ == "__main__":
    main()
