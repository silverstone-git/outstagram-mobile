"""Second pass after tool/l10n_codemod.py: wrap the UI text the position rules miss (validator returns, map and list
values, notification texts, error messages, strings with escaped quotes) in tr().

    python tool/l10n_sweep.py          # list candidates (file:line: text)
    python tool/l10n_sweep.py --apply  # wrap them, then run tool/l10n_unconst.py and turn any static/top-level
                                       # final holding tr() into a getter (it would keep the first language)

A literal is a candidate when its text reads like UI English (a space and a letter word, or a capitalised word of
3+ letters), it sits in a value position (after `(`, `,`, `=`, `=>`, `?`, `:` of a ternary/map value, `return`, `[`)
and is not a map key, an index, a comparison, a `case`, a Key/RegExp/Uri argument, or in an excluded place.
"""
from __future__ import annotations

import re
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
from l10n_codemod import LIB, add_import, scan_literal, template  # noqa: E402

# never translated: topic/section names double as API keys; the English fallback disclaimer; product names;
# the brand mark; tr itself
EXCLUDE_FILES = {"core/l10n/tr.dart", "features/auth/brand_mark.dart", "features/i18n/languages.dart"}
EXCLUDE_LINES = {("features/exams/engine/engine.dart", None)}  # whole file except ALLOW below
ALLOW = {("features/exams/engine/engine.dart", n) for n in (170, 171, 172)}
# post categories: the enum's labels are API values (shown through PostCategory.display); a const default parameter
SKIP_LINES = {("features/feed/models.dart", n) for n in range(1, 20)} | {("features/i18n/language_widgets.dart", 13)}
EXCLUDE_TEXT = {"Outstagram Pro", "Outstagram", "Outstagram plans", "Pro"}
BAD_BEFORE = re.compile(r"(?:\b(?:Key|ValueKey|RegExp|Uri\.parse|Uri|startsWith|endsWith|contains|split|replaceAll|"
                        r"getString|setString|getBool|setBool|remove|debugPrint|log|print|assert|jsonDecode|tr|"
                        r"Locale|DateFormat|NumberFormat|Intl\.\w+|kDebugMode|path|query|get|post|patch|put|delete"
                        r"|case|==|!=)\s*\(?\s*$|\[\s*$|case\s+$|==\s*$|!=\s*$)")
GOOD_BEFORE = re.compile(r"(?:[(,=?{]|=>|\breturn|:|\[|\+)\s*$")


def ui_like(text: str) -> bool:
    plain = re.sub(r"\{\w+\}", "", text)
    if re.search(r"https?:|\.dart|[a-z]_[a-z]|^[a-z_]+$|^[A-Z_]+$|\\|=|^\W*$|^/|\.json|@\w+\.\w", plain):
        return False
    words = re.findall(r"[A-Za-z]{2,}", plain)
    if not words:
        return False
    return (" " in plain.strip() and len(words) >= 2) or bool(re.match(r"[A-Z][a-z]{2,}", plain.strip()))


def literals(src: str):
    """(start, end) of every plain string literal outside comments."""
    i, n = 0, len(src)
    while i < n:
        c = src[i]
        if src.startswith("//", i):
            i = src.find("\n", i)
            if i < 0:
                return
            continue
        if src.startswith("/*", i):
            i = src.find("*/", i) + 2
            continue
        if c in "'\"":
            e = scan_literal(src, i)
            if e < 0:  # raw / triple / broken: skip to the closing quote of the same kind
                q = src[i] * (3 if src.startswith(src[i] * 3, i) else 1)
                j = src.find(q, i + len(q))
                i = (j + len(q)) if j > 0 else n
                continue
            yield i, e
            i = e
            continue
        i += 1


def candidates(path: Path, rel: str):
    src = path.read_text(encoding="utf-8")
    out = []
    for s, e in literals(src):
        line = src.count("\n", 0, s) + 1
        if (rel, None) in EXCLUDE_LINES and (rel, line) not in ALLOW:
            continue
        if (rel, line) in SKIP_LINES:
            continue
        before = src[max(0, s - 60):s]
        after = src[e:e + 20]
        if not GOOD_BEFORE.search(before) or BAD_BEFORE.search(before):
            continue
        if re.match(r"\s*:(?!:)", after) and not re.search(r"\?[^:]*$", before[-40:]):  # map key (not ternary)
            continue
        if re.match(r"\s*(?:==|!=|\])", after):
            continue
        linetext = src[src.rfind("\n", 0, s) + 1:src.find("\n", e) if src.find("\n", e) > 0 else len(src)]
        if re.match(r"\s*(import|export|part|library)\b", linetext) or "@pragma" in linetext:
            continue
        # adjacent literals ('a' 'b') are one string: take the run
        from l10n_codemod import parse_literals
        run = parse_literals(src, s)
        if not run:
            continue
        end, bodies = run
        quotes = [src[s]] * len(bodies)
        t = template(bodies, quotes)
        if not t or t[0] in EXCLUDE_TEXT or not ui_like(t[0]):
            continue
        out.append((s, end, line, t))
    # drop runs that start inside an earlier run
    clean, last = [], -1
    for c in out:
        if c[0] >= last:
            clean.append(c)
            last = c[1]
    return src, clean


def main() -> None:
    apply = "--apply" in sys.argv
    total = 0
    for f in sorted(LIB.rglob("*.dart")):
        rel = f.relative_to(LIB).as_posix()
        if rel in EXCLUDE_FILES or rel.endswith(".g.dart"):
            continue
        src, cands = candidates(f, rel)
        if not cands:
            continue
        total += len(cands)
        if not apply:
            for s, e, line, (key, _, _) in cands:
                print(f"{rel}:{line}: {key[:90]}")
            continue
        parts, i = [], 0
        for s, e, line, (key, lit, args) in cands:
            call = "tr(" + lit + (", {" + ", ".join(f"'{k}': {v}" for k, v in args.items()) + "}" if args else "") + ")"
            head = src[i:s]
            head = re.sub(r"\bconst\s+$", "", head)  # `const 'x'` is not a thing, but `const [ 'x' ]` is handled by unconst
            parts.append(head + call)
            i = e
        parts.append(src[i:])
        f.write_text(add_import("".join(parts)), encoding="utf-8", newline="")
    print(f"{total} candidates" + (" wrapped" if apply else ""))


if __name__ == "__main__":
    main()
