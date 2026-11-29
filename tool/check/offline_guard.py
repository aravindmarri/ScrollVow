#!/usr/bin/env python3
"""Guards ScrollVow's "fully offline, nothing leaves the device" promise.

The app has no server and must not make network requests. This script fails
the build if the shipped source code or its dependencies could contradict
that:

  * Dart or Swift source that references networking APIs, or contains a URL;
  * a runtime dependency from the networking / analytics / advertising /
    crash-reporting families. By default the direct `dependencies:` of
    pubspec.yaml are checked; CI passes the resolved dependency graph with
    `--deps-json` (the output of `dart pub deps --json`) and the script walks
    it from the app's regular dependencies, so transitive packages are
    covered and build-time tooling (dev dependencies) is not;
  * Info.plist keys that only make sense for an app that talks to the network.

It is a tripwire, not a proof: it cannot see what Apple's own frameworks do
(Screen Time authorization and Apple Intelligence model downloads are system
services - see docs/offline.md). It exists so that adding, say, an HTTP client
is a deliberate, reviewed act rather than an accident.

    python tool/check/offline_guard.py
    dart pub deps --json | python tool/check/offline_guard.py --deps-json -

Only the standard library is used.
"""
from __future__ import annotations

import json
import os
import plistlib
import re
import sys

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", ".."))

DART_PATTERNS = {
    r"\bHttpClient\b": "dart:io HttpClient",
    r"\bHttpServer\b": "dart:io HttpServer",
    r"\bWebSocket\b": "WebSocket",
    r"\b(?:Raw)?(?:Secure)?Socket\b": "socket API",
    r"\bInternetAddress\b": "network address lookup",
    r"package:http/": "package:http",
    r"package:dio/": "package:dio",
    r"package:web_socket_channel/": "package:web_socket_channel",
    r"dart:html": "dart:html",
    r"\bNetworkImage\b": "NetworkImage",
    r"Image\.network": "Image.network",
    r"Uri\.https?\(": "Uri.http(s)",
    r"https?://": "a URL literal",
}

SWIFT_PATTERNS = {
    r"\bURLSession\b": "URLSession",
    r"\bURLRequest\b": "URLRequest",
    r"\bNWConnection\b": "Network.framework connection",
    r"\bNWPathMonitor\b": "Network.framework path monitor",
    r"import\s+Network\b": "import Network",
    r"\bCFNetwork\b": "CFNetwork",
    r"\bWKWebView\b": "WKWebView",
    r"\bSFSafariViewController\b": "SFSafariViewController",
    r"\bPrivateCloudComputeLanguageModel\b": "Private Cloud Compute model",
    r"\bCloudKit\b": "CloudKit",
    r"\bNSUbiquitousKeyValueStore\b": "iCloud key-value store",
    r"\bMCSession\b": "MultipeerConnectivity",
    r"https?://": "a URL literal",
}

# Package name fragments that have no place in an offline, tracker-free app.
FORBIDDEN_PACKAGES = [
    "http", "dio", "chopper", "retrofit", "graphql", "grpc", "web_socket", "socket_io",
    "firebase", "cloud_firestore", "supabase", "appwrite", "amplify", "parse_server",
    "sentry", "crashlytics", "bugsnag", "datadog", "instabug", "rollbar",
    "analytics", "amplitude", "mixpanel", "segment", "posthog", "appsflyer", "adjust_sdk",
    "google_mobile_ads", "admob", "facebook", "applovin", "unity_ads",
    "google_fonts", "cached_network_image", "url_launcher", "webview", "connectivity",
    "in_app_purchase", "purchases_flutter", "google_sign_in", "sign_in_with_apple", "oauth",
    "openai", "google_generative_ai", "anthropic", "langchain", "ollama",
]
# Exact package names that merely *contain* a forbidden fragment but are fine.
ALLOWED_PACKAGES: set[str] = set()

FORBIDDEN_PLIST_KEYS = [
    "NSAppTransportSecurity",
    "NSLocalNetworkUsageDescription",
    "NSBonjourServices",
    "NSUserTrackingUsageDescription",
    "SKAdNetworkItems",
]


def strip_comments(text: str) -> str:
    """Removes // and /* */ comments so prose about networking is not flagged."""
    text = re.sub(r"/\*.*?\*/", lambda match: "\n" * match.group(0).count("\n"), text, flags=re.S)
    return re.sub(r"(^|[^:\"'])//[^\n]*", lambda match: match.group(1), text)


def scan_sources() -> list[str]:
    problems: list[str] = []
    roots = [("lib", ".dart", DART_PATTERNS), ("ios", ".swift", SWIFT_PATTERNS)]
    for top, extension, patterns in roots:
        for directory, directories, names in os.walk(os.path.join(ROOT, top)):
            directories[:] = [
                name for name in directories
                if name not in (".build", "Pods", "ephemeral", ".symlinks", "Tests")
            ]
            for name in names:
                if not name.endswith(extension) or name.endswith((".g.dart", ".g.swift")):
                    continue
                path = os.path.join(directory, name)
                with open(path, encoding="utf-8") as handle:
                    code = strip_comments(handle.read())
                for line_number, line in enumerate(code.splitlines(), start=1):
                    for pattern, description in patterns.items():
                        if re.search(pattern, line):
                            relative = os.path.relpath(path, ROOT).replace("\\", "/")
                            problems.append(f"{relative}:{line_number}: {description}")
    return problems


def runtime_closure(document: dict) -> list[str]:
    """Packages reachable from the app's regular (non-dev) dependencies.

    `dart pub deps --json` cannot be combined with `--no-dev`: it always lists
    every resolved package and leaves the filtering to the reader. Each entry
    carries `directDependencies` (regular dependencies only). Dart 3.5 and
    earlier only had `dependencies`, which for the root package also contains
    the dev dependencies; those are recognisable by `kind == "dev"`.
    """
    packages = {package["name"]: package for package in document["packages"]}
    root_name = document.get("root")
    root = packages.get(root_name) or next(
        package for package in document["packages"] if package.get("kind") == "root"
    )

    def regular_dependencies(package: dict) -> list[str]:
        if "directDependencies" in package:
            return list(package["directDependencies"])
        names = list(package.get("dependencies", []))
        if package is root:
            names = [name for name in names if packages.get(name, {}).get("kind") != "dev"]
        return names

    closure: list[str] = []
    seen = {root["name"]}
    queue = regular_dependencies(root)
    while queue:
        name = queue.pop()
        if name in seen:
            continue
        seen.add(name)
        closure.append(name)
        if name in packages:
            queue.extend(regular_dependencies(packages[name]))
    return sorted(closure)


def runtime_packages(deps_json: str | None) -> tuple[list[str], str]:
    """Runtime package names and a description of where they were read from."""
    if deps_json:
        if deps_json == "-":
            data = sys.stdin.buffer.read()
        else:
            with open(deps_json, "rb") as handle:
                data = handle.read()
        # Windows PowerShell redirects as UTF-16; everything else gives UTF-8.
        text = data.decode("utf-16" if data[:2] in (b"\xff\xfe", b"\xfe\xff") else "utf-8-sig")
        # `dart pub deps --json` may print progress lines before the JSON.
        names = runtime_closure(json.loads(text[text.index("{"):]))
        origin = "standard input" if deps_json == "-" else deps_json
        return names, f"{origin} ({len(names)} runtime packages, transitive included)"

    with open(os.path.join(ROOT, "pubspec.yaml"), encoding="utf-8") as handle:
        text = handle.read()
    match = re.search(r"^dependencies:\n((?:[ #].*\n|\n)+)", text, re.M)
    names = re.findall(r"^  ([a-z0-9_]+):", match.group(1), re.M) if match else []
    return names, f"pubspec.yaml ({len(names)} direct dependencies; pass --deps-json for transitive ones)"


def scan_dependencies(packages: list[str]) -> list[str]:
    problems: list[str] = []
    for package in packages:
        if package in ALLOWED_PACKAGES:
            continue
        for fragment in FORBIDDEN_PACKAGES:
            if fragment in package:
                problems.append(f"runtime dependency '{package}' matches forbidden family '{fragment}'")
                break
    return problems


def scan_plists() -> list[str]:
    problems: list[str] = []
    for directory, directories, names in os.walk(os.path.join(ROOT, "ios")):
        directories[:] = [name for name in directories if name not in (".build", "Pods", "ephemeral")]
        for name in names:
            if name != "Info.plist":
                continue
            path = os.path.join(directory, name)
            with open(path, "rb") as handle:
                contents = plistlib.load(handle)
            for key in FORBIDDEN_PLIST_KEYS:
                if key in contents:
                    relative = os.path.relpath(path, ROOT).replace("\\", "/")
                    problems.append(f"{relative}: contains {key}")
    return problems


def main() -> int:
    deps_json = None
    if "--deps-json" in sys.argv:
        deps_json = sys.argv[sys.argv.index("--deps-json") + 1]
    packages, source = runtime_packages(deps_json)

    problems = scan_sources() + scan_dependencies(packages) + scan_plists()
    for problem in problems:
        print(problem)
    print(f"offline guard: {len(problems)} problem(s); dependencies from {source}")
    return 1 if problems else 0


if __name__ == "__main__":
    sys.exit(main())
