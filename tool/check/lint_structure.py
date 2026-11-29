#!/usr/bin/env python3
"""A structural sanity check for Dart and Swift sources.

This is NOT a compiler and does not replace `flutter analyze`, `swift build`
or Xcode. It exists because ScrollVow is developed on machines that may have
neither a Flutter SDK nor a Swift toolchain, and it catches the class of
mistake that is cheapest to make and most embarrassing to push: unbalanced
brackets, an unterminated string or comment, a stray merge marker, a relative
import that points at nothing.

    python tool/check/lint_structure.py

Exit status is non-zero when a problem is found. Only the standard library is
used.
"""
from __future__ import annotations

import os
import re
import sys

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", ".."))
PAIRS = {")": "(", "]": "[", "}": "{"}
OPENERS = set(PAIRS.values())


def strip_code(text: str, language: str) -> tuple[str, list[str]]:
    """Returns the text with strings and comments blanked, plus any errors."""
    out: list[str] = []
    errors: list[str] = []
    index = 0
    length = len(text)
    # Each entry is the bracket depth at which a string interpolation began.
    interpolation: list[tuple[str, int]] = []
    depth = 0

    def line_of(position: int) -> int:
        return text.count("\n", 0, position) + 1

    def read_string(start: int) -> int:
        """Consumes a string literal starting at `start`; returns the new index."""
        nonlocal depth
        raw = False
        position = start
        if language == "dart" and text[position] == "r":
            raw = True
            position += 1
        hashes = 0
        if language == "swift":
            while position < length and text[position] == "#":
                hashes += 1
                position += 1
            raw = hashes > 0
        quote = text[position]
        triple = text.startswith(quote * 3, position)
        delimiter = quote * (3 if triple else 1)
        position += len(delimiter)
        closing = delimiter + "#" * hashes
        while position < length:
            if text.startswith(closing, position):
                return position + len(closing)
            character = text[position]
            if character == "\n" and not triple:
                errors.append(f"line {line_of(start)}: unterminated string")
                return position
            if not raw and character == "\\":
                if language == "swift" and text.startswith("\\(", position):
                    position = read_interpolation(position + 2, ")")
                    continue
                position += 2
                continue
            if not raw and language == "dart" and character == "$" and text.startswith("${", position):
                position = read_interpolation(position + 2, "}")
                continue
            position += 1
        errors.append(f"line {line_of(start)}: unterminated string")
        return position

    def read_interpolation(start: int, closer: str) -> int:
        """Consumes an interpolated expression up to its matching closer."""
        opener = PAIRS[closer]
        nesting = 1
        position = start
        while position < length and nesting > 0:
            character = text[position]
            if character in "\"'" and not (language == "swift" and character == "'"):
                position = read_string(position)
                continue
            if character == opener:
                nesting += 1
            elif character == closer:
                nesting -= 1
            position += 1
        return position

    while index < length:
        character = text[index]
        if text.startswith("//", index):
            end = text.find("\n", index)
            index = length if end == -1 else end
            continue
        if text.startswith("/*", index):
            nesting = 1
            position = index + 2
            while position < length and nesting > 0:
                if text.startswith("/*", position):
                    nesting += 1
                    position += 2
                elif text.startswith("*/", position):
                    nesting -= 1
                    position += 2
                else:
                    position += 1
            if nesting > 0:
                errors.append(f"line {line_of(index)}: unterminated block comment")
            out.append("\n" * text.count("\n", index, position))
            index = position
            continue
        is_string = character in "\"'" and not (language == "swift" and character == "'")
        is_raw_dart = (
            language == "dart" and character == "r" and index + 1 < length and text[index + 1] in "\"'"
            and (index == 0 or not (text[index - 1].isalnum() or text[index - 1] == "_"))
        )
        is_raw_swift = language == "swift" and character == "#" and re.match(r'#+"', text[index:]) is not None
        if is_string or is_raw_dart or is_raw_swift:
            end = read_string(index)
            out.append('""' + "\n" * text.count("\n", index, end))
            index = end
            continue
        out.append(character)
        index += 1
    return "".join(out), errors


def check_brackets(code: str) -> list[str]:
    errors: list[str] = []
    stack: list[tuple[str, int]] = []
    line = 1
    for character in code:
        if character == "\n":
            line += 1
        elif character in OPENERS:
            stack.append((character, line))
        elif character in PAIRS:
            if not stack:
                errors.append(f"line {line}: unexpected '{character}'")
                return errors
            opener, opened_at = stack.pop()
            if opener != PAIRS[character]:
                errors.append(f"line {line}: '{character}' closes '{opener}' opened on line {opened_at}")
                return errors
    for opener, opened_at in stack:
        errors.append(f"line {opened_at}: '{opener}' is never closed")
    return errors


def check_file(path: str) -> list[str]:
    language = "dart" if path.endswith(".dart") else "swift"
    with open(path, encoding="utf-8") as handle:
        text = handle.read()
    errors: list[str] = []
    if "\t" in text and language == "dart":
        errors.append("contains a tab character")
    for marker in ("<<<<<<<", ">>>>>>>"):
        if re.search(rf"^{re.escape(marker)}", text, re.M):
            errors.append(f"contains a merge conflict marker {marker}")
    code, string_errors = strip_code(text, language)
    errors.extend(string_errors)
    errors.extend(check_brackets(code))
    if language == "dart":
        for match in re.finditer(r"^(?:import|export|part)\s+'([^']+)'", text, re.M):
            target = match.group(1)
            if target.startswith(("package:", "dart:")) or target.endswith(".g.dart"):
                continue
            resolved = os.path.normpath(os.path.join(os.path.dirname(path), target))
            if not os.path.exists(resolved):
                errors.append(f"import of missing file {target}")
    return errors


def main() -> int:
    targets: list[str] = []
    for top in ("lib", "test", "pigeons", "integration_test", "ios"):
        for directory, directories, names in os.walk(os.path.join(ROOT, top)):
            directories[:] = [name for name in directories if name not in (".build", "Pods", "ephemeral", ".symlinks")]
            for name in names:
                if name.endswith((".dart", ".swift")) and not name.endswith((".g.dart", ".g.swift")):
                    targets.append(os.path.join(directory, name))

    failures = 0
    for path in sorted(targets):
        problems = check_file(path)
        for problem in problems:
            failures += 1
            print(f"{os.path.relpath(path, ROOT)}: {problem}")
    print(f"checked {len(targets)} files, {failures} problem(s)")
    return 1 if failures else 0


if __name__ == "__main__":
    sys.exit(main())
