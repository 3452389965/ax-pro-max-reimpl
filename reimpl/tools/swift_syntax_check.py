"""Lightweight Swift delimiter checker.

No Swift toolchain is available on the Windows host, so this scanner catches
the most common structural mistakes before CI: unbalanced (), [], {}, an
unterminated string, or an unterminated block comment.

It is not a parser. CI still runs the real compiler.

Usage:
    python reimpl/tools/swift_syntax_check.py reimpl
"""

from __future__ import annotations

import os
import sys

PAIRS = {")": "(", "]": "[", "}": "{"}
OPEN = set("([{")


def check_file(path: str) -> list[str]:
    with open(path, "r", encoding="utf-8") as fh:
        text = fh.read()

    errors: list[str] = []
    stack: list[tuple[str, int, int]] = []
    i = 0
    line = 1
    col = 1
    n = len(text)

    def advance(ch: str) -> None:
        nonlocal line, col
        if ch == "\n":
            line += 1
            col = 1
        else:
            col += 1

    while i < n:
        ch = text[i]

        # Line comment
        if ch == "/" and i + 1 < n and text[i + 1] == "/":
            while i < n and text[i] != "\n":
                advance(text[i])
                i += 1
            continue

        # Block comment (Swift allows nesting)
        if ch == "/" and i + 1 < n and text[i + 1] == "*":
            depth = 1
            advance("/")
            advance("*")
            i += 2
            while i < n and depth > 0:
                if text[i] == "/" and i + 1 < n and text[i + 1] == "*":
                    depth += 1
                    advance("/")
                    advance("*")
                    i += 2
                elif text[i] == "*" and i + 1 < n and text[i + 1] == "/":
                    depth -= 1
                    advance("*")
                    advance("/")
                    i += 2
                else:
                    advance(text[i])
                    i += 1
            if depth != 0:
                errors.append(f"{path}:{line}: unterminated block comment")
            continue

        # Raw string: one or more '#' then '"'
        if ch == "#":
            j = i
            while j < n and text[j] == "#":
                j += 1
            if j < n and text[j] == '"':
                hashes = j - i
                terminator = '"' + "#" * hashes
                i = j + 1
                advance('"')
                while i < n:
                    if text.startswith(terminator, i):
                        for _ in terminator:
                            advance(text[i])
                            i += 1
                        break
                    advance(text[i])
                    i += 1
                else:
                    errors.append(f"{path}:{line}: unterminated raw string")
                continue

        # Triple-quoted string
        if text.startswith('"""', i):
            i += 3
            advance('"')
            advance('"')
            advance('"')
            while i < n and not text.startswith('"""', i):
                if text[i] == "\\" and i + 1 < n:
                    advance(text[i])
                    advance(text[i + 1])
                    i += 2
                else:
                    advance(text[i])
                    i += 1
            if i >= n:
                errors.append(f"{path}:{line}: unterminated multiline string")
            else:
                i += 3
                advance('"')
                advance('"')
                advance('"')
            continue

        # Normal string with interpolation; treat \( ... ) as string content
        if ch == '"':
            start_line = line
            i += 1
            advance('"')
            while i < n:
                c = text[i]
                if c == "\\":
                    advance(c)
                    i += 1
                    if i < n:
                        advance(text[i])
                        i += 1
                    continue
                if c == '"':
                    i += 1
                    advance('"')
                    break
                advance(c)
                i += 1
            else:
                errors.append(f"{path}:{start_line}: unterminated string")
            continue

        if ch in OPEN:
            stack.append((ch, line, col))
            advance(ch)
            i += 1
            continue

        if ch in PAIRS:
            if not stack:
                errors.append(f"{path}:{line}:{col}: unmatched {ch!r}")
            else:
                opening, oline, ocol = stack.pop()
                if opening != PAIRS[ch]:
                    errors.append(
                        f"{path}:{line}:{col}: {ch!r} closes {opening!r} from {oline}:{ocol}"
                    )
            advance(ch)
            i += 1
            continue

        advance(ch)
        i += 1

    for opening, oline, ocol in stack:
        errors.append(f"{path}:{oline}:{ocol}: unclosed {opening!r}")
    return errors


def main(argv: list[str]) -> int:
    roots = argv[1:] or ["reimpl"]
    failures: list[str] = []
    count = 0
    for root in roots:
        if os.path.isfile(root):
            paths = [root]
        else:
            paths = []
            for base, _dirs, files in os.walk(root):
                for name in files:
                    if name.endswith(".swift"):
                        paths.append(os.path.join(base, name))
        for path in sorted(paths):
            count += 1
            failures.extend(check_file(path))
    for failure in failures:
        print(failure)
    print(f"checked {count} Swift files, {len(failures)} structural error(s)")
    return 1 if failures else 0


if __name__ == "__main__":
    raise SystemExit(main(sys.argv))
