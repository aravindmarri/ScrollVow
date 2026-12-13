#!/usr/bin/env python3
"""Fails the build when a resolved package is known to be unsafe to ship.

Reads the output of `flutter pub outdated --json --show-all` and fails if any package in
the resolved graph is:

  * affected by a security advisory (pub.dev's GitHub Advisory Database feed);
  * retracted by its author at the version in use;
  * discontinued.

Newer versions alone are not a failure: ScrollVow pins exact versions on
purpose (see pubspec.yaml) and upgrades deliberately. Those are listed for
information only.

    flutter pub outdated --json --show-all | python3 tool/check/dependency_audit.py -
    python3 tool/check/dependency_audit.py outdated.json

Only the standard library is used.
"""
from __future__ import annotations

import json
import sys


def _version(entry: object) -> str:
    if isinstance(entry, dict):
        return str(entry.get("version", "?"))
    return "?"


def audit(report: dict) -> tuple[list[str], list[str]]:
    problems: list[str] = []
    notes: list[str] = []
    for package in report.get("packages", []):
        name = package.get("package", "?")
        current = _version(package.get("current"))
        if package.get("isCurrentAffectedByAdvisory"):
            problems.append(f"{name} {current}: affected by a security advisory")
        if package.get("isCurrentRetracted"):
            problems.append(f"{name} {current}: this version was retracted")
        if package.get("isDiscontinued"):
            replaced = package.get("replacedBy")
            suffix = f" (replaced by {replaced})" if replaced else ""
            problems.append(f"{name}: discontinued{suffix}")
        latest = _version(package.get("latest"))
        if current not in ("?", latest) and latest != "?":
            notes.append(f"{name} {current} (latest {latest})")
    return problems, notes


def main(argv: list[str]) -> int:
    if len(argv) != 2:
        print(__doc__)
        return 2
    source = sys.stdin if argv[1] == "-" else open(argv[1], encoding="utf-8")
    with source:
        text = source.read()
    # `flutter pub outdated` may print notices before the JSON object.
    start = text.find("{")
    if start < 0:
        print("dependency audit: no JSON report found")
        return 2
    report = json.loads(text[start:])
    problems, notes = audit(report)
    for problem in problems:
        print(f"PROBLEM {problem}")
    if notes:
        print(f"{len(notes)} package(s) have newer versions (not a failure): " + ", ".join(notes))
    print(f"dependency audit: {len(problems)} problem(s); {len(report.get('packages', []))} packages checked")
    return 1 if problems else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
