#!/usr/bin/env python3
"""Cross-checks the Dart <-> Swift bridge against its Pigeon definition.

`pigeons/protection_api.dart` is the contract. Pigeon generates the DTO types
and the method stubs from it, but four hand-written files have to agree with
what it generates:

    ios/Runner/Bridge/ProtectionBridge.swift         implements every method
    ios/Runner/Bridge/BridgeMappers.swift            builds the Swift DTOs
    lib/core/platform/pigeon_protection_gateway.dart calls every method, builds
                                                     the Dart DTOs
    lib/**                                           domain enums that mirror
                                                     the DTO enums by index

The compiler catches a mismatch, but the Swift half only compiles on macOS.
This script reads the same files as text and reports the mismatches that are
cheap to find without a compiler:

  * a host method the Swift bridge does not implement, or Dart never calls;
  * a Swift DTO initializer whose labels are unknown, out of declaration
    order, or missing a required field (Swift's memberwise initializers take
    their arguments in the order the fields are declared);
  * a Dart DTO constructor with an unknown or missing named argument;
  * a domain enum whose cases differ, in name or order, from its DTO enum;
  * a field called `description` (the generated Swift structs would clash
    with CustomStringConvertible) or any type that could carry a token.

It is a text-level check and deliberately conservative: it knows nothing
about types. Passing it does not mean the bridge compiles.

    python tool/check/bridge_consistency.py

Only the standard library is used.
"""
from __future__ import annotations

import os
import re
import sys

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", ".."))
PIGEON = os.path.join(ROOT, "pigeons", "protection_api.dart")
SWIFT_BRIDGE_DIR = os.path.join(ROOT, "ios", "Runner", "Bridge")
SWIFT_BRIDGE = os.path.join(SWIFT_BRIDGE_DIR, "ProtectionBridge.swift")
DART_GATEWAY = os.path.join(ROOT, "lib", "core", "platform", "pigeon_protection_gateway.dart")
DART_LIB = os.path.join(ROOT, "lib")

# Types that must never appear in the contract: Apple's opaque selection tokens.
FORBIDDEN_TYPE_FRAGMENTS = ("Token", "FamilyActivitySelection", "Uint8List", "ByteData")


def read(path: str) -> str:
    with open(path, encoding="utf-8") as handle:
        return handle.read()


def strip_comments(text: str) -> str:
    text = re.sub(r"/\*.*?\*/", lambda match: "\n" * match.group(0).count("\n"), text, flags=re.S)
    return re.sub(r"//[^\n]*", "", text)


def relative(path: str) -> str:
    return os.path.relpath(path, ROOT).replace("\\", "/")


# --------------------------------------------------------------------------
# The contract
# --------------------------------------------------------------------------
class Field:
    def __init__(self, name: str, type_name: str):
        self.name = name
        self.type_name = type_name
        self.required = not type_name.endswith("?")


class Contract:
    def __init__(self) -> None:
        self.enums: dict[str, list[str]] = {}
        self.classes: dict[str, list[Field]] = {}
        self.methods: list[tuple[str, str, str]] = []  # (name, return type, parameters)


def enum_cases(body: str) -> list[str]:
    """Case names of an enum body, ignoring members after the first `;`."""
    cases = []
    for part in body.split(";", 1)[0].split(","):
        match = re.match(r"\s*([A-Za-z_]\w*)", part)
        if match:
            cases.append(match.group(1))
    return cases


def parse_contract() -> Contract:
    text = strip_comments(read(PIGEON))
    contract = Contract()

    for match in re.finditer(r"^enum\s+(\w+)\s*\{(.*?)\}", text, flags=re.S | re.M):
        contract.enums[match.group(1)] = enum_cases(match.group(2))

    for match in re.finditer(r"^class\s+(\w+)\s*\{(.*?)^\}", text, flags=re.S | re.M):
        fields = []
        for line in match.group(2).split("\n"):
            # A field is `Type name;` - constructor lines contain parentheses.
            field = re.match(r"^\s*([A-Za-z_][\w<>?, ]*?)\s+([a-z]\w*);\s*$", line)
            if field and "(" not in line:
                fields.append(Field(field.group(2), field.group(1).strip()))
        contract.classes[match.group(1)] = fields

    api = re.search(r"^abstract class\s+\w+\s*\{(.*?)^\}", text, flags=re.S | re.M)
    if api:
        for match in re.finditer(r"@async\s+([\w<>?, ]+?)\s+(\w+)\(([^)]*)\);", api.group(1)):
            contract.methods.append((match.group(2), match.group(1).strip(), match.group(3).strip()))
    return contract


# --------------------------------------------------------------------------
# A small scanner for call arguments (shared by Swift and Dart)
# --------------------------------------------------------------------------
def skip_string(text: str, index: int) -> int:
    """Index just past the string literal that starts at `index`."""
    quote = text[index]
    triple = text.startswith(quote * 3, index)
    position = index + (3 if triple else 1)
    while position < len(text):
        character = text[position]
        if character == "\\":
            if text.startswith("\\(", position):  # Swift interpolation
                position = skip_group(text, position + 1)
                continue
            position += 2
            continue
        if triple and text.startswith(quote * 3, position):
            return position + 3
        if not triple and character == quote:
            return position + 1
        position += 1
    return position


def skip_group(text: str, index: int) -> int:
    """Index just past the bracket group that opens at `index`."""
    depth = 0
    position = index
    while position < len(text):
        character = text[position]
        if character in "\"'":
            position = skip_string(text, position)
            continue
        if character in "([{":
            depth += 1
        elif character in ")]}":
            depth -= 1
            if depth == 0:
                return position + 1
        position += 1
    return position


def argument_labels(inner: str) -> list[str | None]:
    """The label of each top-level argument, or None for an unlabelled one."""
    parts: list[str] = []
    depth = 0
    start = 0
    position = 0
    while position < len(inner):
        character = inner[position]
        if character in "\"'":
            position = skip_string(inner, position)
            continue
        if character in "([{":
            depth += 1
        elif character in ")]}":
            depth -= 1
        elif character == "," and depth == 0:
            parts.append(inner[start:position])
            start = position + 1
        position += 1
    if inner[start:].strip():
        parts.append(inner[start:])

    labels: list[str | None] = []
    for part in parts:
        match = re.match(r"\s*([A-Za-z_]\w*)\s*:(?!:)", part)
        labels.append(match.group(1) if match else None)
    return labels


def constructor_calls(text: str, class_names: set[str], prefix: str = ""):
    """Yields (class name, line number, labels) for each `Name(...)` call."""
    pattern = re.compile(r"(?<![\w.])" + re.escape(prefix) + r"(\w+)\(")
    for match in pattern.finditer(text):
        name = match.group(1)
        if name not in class_names:
            continue
        open_index = match.end() - 1
        close_index = skip_group(text, open_index)
        inner = text[open_index + 1:close_index - 1]
        line = text.count("\n", 0, match.start()) + 1
        yield name, line, argument_labels(inner)


# --------------------------------------------------------------------------
# Checks
# --------------------------------------------------------------------------
def check_contract(contract: Contract) -> list[str]:
    problems = []
    source = relative(PIGEON)
    for name, fields in contract.classes.items():
        for field in fields:
            if field.name == "description":
                problems.append(
                    f"{source}: {name}.description would clash with CustomStringConvertible in Swift"
                )
            if any(fragment in field.type_name for fragment in FORBIDDEN_TYPE_FRAGMENTS):
                problems.append(f"{source}: {name}.{field.name} has type {field.type_name}; tokens must stay native")
    for name, return_type, parameters in contract.methods:
        signature = f"{return_type} {name}({parameters})"
        if any(fragment in signature for fragment in FORBIDDEN_TYPE_FRAGMENTS):
            problems.append(f"{source}: {name} carries a token-like type")
    return problems


def check_swift(contract: Contract) -> tuple[list[str], int]:
    problems = []
    checked = 0
    class_names = set(contract.classes)

    bridge = strip_comments(read(SWIFT_BRIDGE))
    for name, _, _ in contract.methods:
        if not re.search(r"\bfunc\s+" + re.escape(name) + r"\s*\(", bridge):
            problems.append(f"{relative(SWIFT_BRIDGE)}: does not implement {name}")

    for file_name in sorted(os.listdir(SWIFT_BRIDGE_DIR)):
        if not file_name.endswith(".swift") or file_name.endswith(".g.swift"):
            continue
        path = os.path.join(SWIFT_BRIDGE_DIR, file_name)
        text = strip_comments(read(path))
        for name, line, labels in constructor_calls(text, class_names):
            checked += 1
            where = f"{relative(path)}:{line}: {name}("
            fields = contract.classes[name]
            order = {field.name: index for index, field in enumerate(fields)}
            if any(label is None for label in labels):
                problems.append(f"{where} has an unlabelled argument")
                continue
            unknown = [label for label in labels if label not in order]
            if unknown:
                problems.append(f"{where} unknown labels: {', '.join(unknown)}")
                continue
            positions = [order[label] for label in labels]
            if positions != sorted(positions):
                expected = ", ".join(field.name for field in fields)
                problems.append(f"{where} labels are not in declaration order ({expected})")
            if len(set(labels)) != len(labels):
                problems.append(f"{where} repeats a label")
            missing = [field.name for field in fields if field.required and field.name not in labels]
            if missing:
                problems.append(f"{where} missing required: {', '.join(missing)}")
    return problems, checked


def check_dart(contract: Contract) -> tuple[list[str], int]:
    problems = []
    checked = 0
    text = strip_comments(read(DART_GATEWAY))
    source = relative(DART_GATEWAY)

    for name, _, _ in contract.methods:
        # Either a call (`_api.name(...)`) or a tear-off (`_call(_api.name)`).
        if not re.search(r"\.\s*" + re.escape(name) + r"\b", text):
            problems.append(f"{source}: never calls {name}")

    # The gateway imports the generated file with a prefix; accept both forms.
    prefix_match = re.search(r"import\s+'[^']*protection_api\.g\.dart'\s+as\s+(\w+)\s*;", text)
    prefixes = [prefix_match.group(1) + "."] if prefix_match else [""]
    for prefix in prefixes:
        for name, line, labels in constructor_calls(text, set(contract.classes), prefix=prefix):
            checked += 1
            where = f"{source}:{line}: {name}("
            fields = contract.classes[name]
            known = {field.name for field in fields}
            if any(label is None for label in labels):
                problems.append(f"{where} has a positional argument; Pigeon classes take named ones")
                continue
            unknown = [label for label in labels if label not in known]
            if unknown:
                problems.append(f"{where} unknown arguments: {', '.join(unknown)}")
            missing = [field.name for field in fields if field.required and field.name not in labels]
            if missing:
                problems.append(f"{where} missing required: {', '.join(missing)}")
    return problems, checked


def domain_enums() -> dict[str, tuple[str, list[str]]]:
    """Every enum declared in hand-written Dart under lib/."""
    found: dict[str, tuple[str, list[str]]] = {}
    for directory, _, names in os.walk(DART_LIB):
        for name in names:
            if not name.endswith(".dart") or name.endswith(".g.dart"):
                continue
            path = os.path.join(directory, name)
            text = strip_comments(read(path))
            for match in re.finditer(r"^enum\s+(\w+)[^{]*\{", text, flags=re.M):
                close_index = skip_group(text, match.end() - 1)
                body = text[match.end():close_index - 1]
                found[match.group(1)] = (relative(path), enum_cases(body))
    return found


def check_enums(contract: Contract) -> list[str]:
    problems = []
    domain = domain_enums()
    for dto_name, dto_cases in contract.enums.items():
        base = dto_name[:-3] if dto_name.endswith("Dto") else dto_name
        if base not in domain:
            problems.append(f"no domain enum named {base} mirrors {dto_name}")
            continue
        path, cases = domain[base]
        if cases != dto_cases:
            problems.append(
                f"{path}: enum {base} is [{', '.join(cases)}] but {dto_name} is [{', '.join(dto_cases)}]; "
                "they are converted by index and must match exactly"
            )
    return problems


def main() -> int:
    contract = parse_contract()
    if not contract.classes or not contract.enums or not contract.methods:
        print("bridge consistency: could not parse pigeons/protection_api.dart")
        return 1

    swift_problems, swift_calls = check_swift(contract)
    dart_problems, dart_calls = check_dart(contract)
    problems = check_contract(contract) + swift_problems + dart_problems + check_enums(contract)
    for problem in problems:
        print(problem)
    print(
        f"bridge consistency: {len(problems)} problem(s); "
        f"{len(contract.methods)} methods, {len(contract.classes)} classes, {len(contract.enums)} enums; "
        f"{swift_calls} Swift and {dart_calls} Dart DTO constructions checked"
    )
    return 1 if problems else 0


if __name__ == "__main__":
    sys.exit(main())
