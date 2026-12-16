#!/usr/bin/env python3
"""Generates ios/Runner.xcodeproj/project.pbxproj.

Why this exists
---------------
ScrollVow is developed on Windows, where there is no Xcode to maintain the
project file, yet the iOS project is far from the Flutter default: it has five
extension targets, shared native sources that belong to several targets, App
Group entitlements and two different extension embedding styles. Rather than
hand-editing an opaque file, the project is described here and written out
deterministically.

    python tool/xcodeproj/generate.py          # write the project
    python tool/xcodeproj/generate.py --check  # verify the committed project is up to date

Swift files are discovered by directory, so adding a file to a target is:
create the file in the right folder, run this script, commit both.

Compatibility
-------------
Every object of the stock Flutter template (3.50) keeps the identifier the
template gives it. The Flutter tool's project migrations look those identifiers
up (for example to confirm Swift Package Manager integration), so a project
that preserves them is treated as an ordinary, already-migrated Flutter iOS
project.

If you edit the project in Xcode, port the change back here; otherwise the next
run of this script will discard it. CI runs `--check`.
"""
from __future__ import annotations

import hashlib
import os
import re
import sys
from collections import OrderedDict

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", ".."))
IOS = os.path.join(ROOT, "ios")
OUTPUT = os.path.join(IOS, "Runner.xcodeproj", "project.pbxproj")

DEPLOYMENT_TARGET = "17.0"
SWIFT_VERSION = "5.0"
DEVICE_FAMILY = "1"


# --------------------------------------------------------------------------
# Object model
# --------------------------------------------------------------------------
class Ref:
    """A reference to another object, rendered as `ID /* comment */`."""

    def __init__(self, identifier: str, comment: str = ""):
        self.identifier = identifier
        self.comment = comment


def new_id(key: str) -> str:
    """Deterministic 24-character identifier for a ScrollVow-specific object."""
    return hashlib.md5(("scrollvow:" + key).encode("utf-8")).hexdigest()[:24].upper()


class Project:
    def __init__(self) -> None:
        self.objects: "OrderedDict[str, tuple[str, OrderedDict, str]]" = OrderedDict()

    def add(self, identifier: str, isa: str, fields: dict, comment: str = "") -> Ref:
        if identifier in self.objects:
            raise ValueError(f"duplicate object id {identifier} ({comment})")
        ordered = OrderedDict()
        ordered["isa"] = isa
        ordered.update(fields)
        self.objects[identifier] = (isa, ordered, comment)
        return Ref(identifier, comment)


SAFE = re.compile(r"^[A-Za-z0-9_./$]+$")


def quote(text: str) -> str:
    if text != "" and SAFE.match(text):
        return text
    escaped = text.replace("\\", "\\\\").replace('"', '\\"').replace("\n", "\\n")
    return f'"{escaped}"'


def render(value, indent: int, inline: bool = False) -> str:
    tabs = "\t" * indent
    if isinstance(value, Ref):
        return f"{value.identifier} /* {value.comment} */" if value.comment else value.identifier
    if isinstance(value, bool):
        return "YES" if value else "NO"
    if isinstance(value, int):
        return str(value)
    if isinstance(value, str):
        return quote(value)
    if isinstance(value, (list, tuple)):
        if inline:
            return "(" + " ".join(render(item, 0, True) + "," for item in value) + " )"
        lines = ["("]
        for item in value:
            lines.append(f"{tabs}\t{render(item, indent + 1)},")
        lines.append(f"{tabs})")
        return "\n".join(lines)
    if isinstance(value, dict):
        if inline:
            body = " ".join(f"{quote(key)} = {render(item, 0, True)};" for key, item in value.items())
            return "{" + body + " }"
        lines = ["{"]
        for key, item in value.items():
            lines.append(f"{tabs}\t{quote(key)} = {render(item, indent + 1)};")
        lines.append(f"{tabs}}}")
        return "\n".join(lines)
    raise TypeError(type(value))


SINGLE_LINE = {"PBXBuildFile", "PBXFileReference"}


def serialize(project: Project, root: Ref) -> str:
    out = ["// !$*UTF8*$!", "{", "\tarchiveVersion = 1;", "\tclasses = {", "\t};",
           "\tobjectVersion = 54;", "\tobjects = {", ""]
    for isa in sorted({isa for isa, _, _ in project.objects.values()}):
        out.append(f"/* Begin {isa} section */")
        entries = [(identifier, fields, comment)
                   for identifier, (kind, fields, comment) in project.objects.items() if kind == isa]
        for identifier, fields, comment in sorted(entries, key=lambda entry: entry[0]):
            label = f"{identifier} /* {comment} */" if comment else identifier
            if isa in SINGLE_LINE:
                out.append(f"\t\t{label} = {render(fields, 0, inline=True)};")
            else:
                out.append(f"\t\t{label} = {render(fields, 2)};")
        out.append(f"/* End {isa} section */")
        out.append("")
    out.append("\t};")
    out.append(f"\trootObject = {render(root, 1)};")
    out.append("}")
    return "\n".join(out) + "\n"


# --------------------------------------------------------------------------
# Discovery
# --------------------------------------------------------------------------
def swift_files(relative_directory: str, recursive: bool = False) -> list[str]:
    base = os.path.join(IOS, relative_directory)
    found: list[str] = []
    if recursive:
        for directory, _, names in os.walk(base):
            for name in names:
                if name.endswith(".swift"):
                    found.append(os.path.relpath(os.path.join(directory, name), IOS))
    else:
        for name in os.listdir(base):
            if name.endswith(".swift"):
                found.append(os.path.join(relative_directory, name))
    return sorted(path.replace("\\", "/") for path in found)


FILE_TYPES = {
    ".swift": "sourcecode.swift",
    ".h": "sourcecode.c.h",
    ".m": "sourcecode.c.objc",
    ".plist": "text.plist.xml",
    ".entitlements": "text.plist.entitlements",
    ".xcconfig": "text.xcconfig",
    ".xcprivacy": "text.xml",
    ".xcassets": "folder.assetcatalog",
}

# Identifiers of the stock Flutter template. Do not change them.
TEMPLATE_FILE_IDS = {
    "Runner/GeneratedPluginRegistrant.h": "1498D2321E8E86230040F4C2",
    "Runner/GeneratedPluginRegistrant.m": "1498D2331E8E89220040F4C2",
    "Runner/Runner-Bridging-Header.h": "74858FAD1ED2DC5600515810",
    "Runner/AppDelegate.swift": "74858FAE1ED2DC5600515810",
    "Runner/SceneDelegate.swift": "7884E8672EC3CC0400C636F2",
    "Runner/Assets.xcassets": "97C146FD1CF9000F007C117D",
    "Runner/Info.plist": "97C147021CF9000F007C117D",
}
TEMPLATE_BUILD_FILE_IDS = {
    ("Runner", "Runner/GeneratedPluginRegistrant.m"): "1498D2341E8E89220040F4C2",
    ("Runner", "Runner/AppDelegate.swift"): "74858FAF1ED2DC5600515810",
    ("Runner", "Runner/SceneDelegate.swift"): "7884E8682EC3CC0700C636F2",
    ("Runner", "Runner/Assets.xcassets"): "97C146FE1CF9000F007C117D",
}

RUNNER_TARGET = "97C146ED1CF9000F007C117D"
PROJECT_OBJECT = "97C146E61CF9000F007C117D"
MAIN_GROUP = "97C146E51CF9000F007C117D"
PRODUCTS_GROUP = "97C146EF1CF9000F007C117D"
FLUTTER_GROUP = "9740EEB11CF90186004384FC"
RUNNER_GROUP = "97C146F01CF9000F007C117D"


class Extension:
    def __init__(self, target: str, folder: str, bundle_suffix: str, extension_kit: bool,
                 uses_core: bool, uses_enforcement: bool, privacy_manifest: bool):
        self.target = target
        self.folder = folder
        self.bundle_suffix = bundle_suffix
        self.extension_kit = extension_kit
        self.uses_core = uses_core
        self.uses_enforcement = uses_enforcement
        self.privacy_manifest = privacy_manifest

    @property
    def product(self) -> str:
        return self.target + ".appex"


# Target names are deliberately NOT the framework type names. A module called
# "ShieldConfiguration" or "DeviceActivityReport" would shadow the Apple type
# of the same name inside the extension.
EXTENSIONS = [
    Extension("SVMonitorExtension", "DeviceActivityMonitor", "MonitorExtension",
              extension_kit=False, uses_core=True, uses_enforcement=True, privacy_manifest=True),
    Extension("SVShieldConfigurationExtension", "ShieldConfiguration", "ShieldConfigurationExtension",
              extension_kit=False, uses_core=True, uses_enforcement=False, privacy_manifest=True),
    Extension("SVShieldActionExtension", "ShieldAction", "ShieldActionExtension",
              extension_kit=False, uses_core=True, uses_enforcement=False, privacy_manifest=True),
    Extension("SVReportExtension", "DeviceActivityReport", "ReportExtension",
              extension_kit=True, uses_core=False, uses_enforcement=False, privacy_manifest=False),
    # Home Screen and Lock Screen widgets. Reads the policy; needs the App
    # Group but not Family Controls.
    Extension("SVWidgetExtension", "ScrollVowWidget", "WidgetExtension",
              extension_kit=False, uses_core=True, uses_enforcement=False, privacy_manifest=True),
]


# --------------------------------------------------------------------------
# Build
# --------------------------------------------------------------------------
def build() -> str:
    project = Project()
    file_refs: dict[str, Ref] = {}

    def file_ref(path: str, *, generated: bool = False) -> Ref:
        """File reference for `path` (relative to ios/), created on first use."""
        if path in file_refs:
            return file_refs[path]
        name = os.path.basename(path)
        extension = os.path.splitext(name)[1]
        fields: dict = {}
        if extension in (".swift", ".m", ".xcconfig"):
            fields["fileEncoding"] = 4
        fields["lastKnownFileType"] = FILE_TYPES[extension]
        fields["path"] = name
        fields["sourceTree"] = "<group>"
        identifier = TEMPLATE_FILE_IDS.get(path) or new_id("file:" + path)
        file_refs[path] = project.add(identifier, "PBXFileReference", fields, name)
        return file_refs[path]

    def build_file(target: str, path: str, phase: str) -> Ref:
        reference = file_ref(path)
        identifier = TEMPLATE_BUILD_FILE_IDS.get((target, path)) or new_id(f"build:{target}:{path}")
        comment = f"{os.path.basename(path)} in {phase}"
        return project.add(identifier, "PBXBuildFile", {"fileRef": reference}, comment)

    # ---- Sources ---------------------------------------------------------
    core_sources = swift_files("Shared/Sources/ScrollVowCore", recursive=True)
    enforcement_sources = swift_files("Shared/Enforcement")
    bridge_sources = sorted(set(swift_files("Runner/Bridge") + ["Runner/Bridge/ProtectionApi.g.swift"]))
    runner_sources = (
        ["Runner/AppDelegate.swift", "Runner/SceneDelegate.swift", "Runner/GeneratedPluginRegistrant.m"]
        + bridge_sources
        + swift_files("Runner/Platform")
        + swift_files("Runner/AI")
        # The Live Activity's attributes: drawn by the widget extension,
        # started by the app.
        + ["ScrollVowWidget/ProtectionActivity.swift"]
        + core_sources
        + enforcement_sources
    )
    privacy_manifest = "Shared/Resources/PrivacyInfo.xcprivacy"

    # ---- Template file references that need non-default fields -----------
    def raw_ref(identifier: str, comment: str, fields: dict) -> Ref:
        return project.add(identifier, "PBXFileReference", fields, comment)

    app_framework_info = raw_ref("3B3967151E833CAA004F5970", "AppFrameworkInfo.plist", {
        "fileEncoding": 4, "lastKnownFileType": "text.plist.xml", "name": "AppFrameworkInfo.plist",
        "path": "Flutter/AppFrameworkInfo.plist", "sourceTree": "<group>"})
    plugin_package = raw_ref("78E0A7A72DC9AD7400C4905E", "FlutterGeneratedPluginSwiftPackage", {
        "lastKnownFileType": "wrapper", "name": "FlutterGeneratedPluginSwiftPackage",
        "path": "Flutter/ephemeral/Packages/FlutterGeneratedPluginSwiftPackage", "sourceTree": "<group>"})
    release_xcconfig = raw_ref("7AFA3C8E1D35360C0083082E", "Release.xcconfig", {
        "lastKnownFileType": "text.xcconfig", "name": "Release.xcconfig",
        "path": "Flutter/Release.xcconfig", "sourceTree": "<group>"})
    debug_xcconfig = raw_ref("9740EEB21CF90195004384FC", "Debug.xcconfig", {
        "fileEncoding": 4, "lastKnownFileType": "text.xcconfig", "name": "Debug.xcconfig",
        "path": "Flutter/Debug.xcconfig", "sourceTree": "<group>"})
    generated_xcconfig = raw_ref("9740EEB31CF90195004384FC", "Generated.xcconfig", {
        "fileEncoding": 4, "lastKnownFileType": "text.xcconfig", "name": "Generated.xcconfig",
        "path": "Flutter/Generated.xcconfig", "sourceTree": "<group>"})
    runner_app = raw_ref("97C146EE1CF9000F007C117D", "Runner.app", {
        "explicitFileType": "wrapper.application", "includeInIndex": 0,
        "path": "Runner.app", "sourceTree": "BUILT_PRODUCTS_DIR"})
    main_storyboard_base = raw_ref("97C146FB1CF9000F007C117D", "Base", {
        "lastKnownFileType": "file.storyboard", "name": "Base",
        "path": "Base.lproj/Main.storyboard", "sourceTree": "<group>"})
    launch_storyboard_base = raw_ref("97C147001CF9000F007C117D", "Base", {
        "lastKnownFileType": "file.storyboard", "name": "Base",
        "path": "Base.lproj/LaunchScreen.storyboard", "sourceTree": "<group>"})

    main_storyboard = project.add("97C146FA1CF9000F007C117D", "PBXVariantGroup", {
        "children": [main_storyboard_base], "name": "Main.storyboard", "sourceTree": "<group>"}, "Main.storyboard")
    launch_storyboard = project.add("97C146FF1CF9000F007C117D", "PBXVariantGroup", {
        "children": [launch_storyboard_base], "name": "LaunchScreen.storyboard", "sourceTree": "<group>"},
        "LaunchScreen.storyboard")

    extension_config = file_ref("Config/Extension.xcconfig")
    identity_config = file_ref("Config/Identity.xcconfig")

    # ---- Extension products ----------------------------------------------
    products: dict[str, Ref] = {}
    for extension in EXTENSIONS:
        products[extension.target] = raw_ref(new_id("product:" + extension.target), extension.product, {
            "explicitFileType": "wrapper.extensionkit-extension" if extension.extension_kit else "wrapper.app-extension",
            "includeInIndex": 0, "path": extension.product, "sourceTree": "BUILT_PRODUCTS_DIR"})

    # ---- Runner build phases ---------------------------------------------
    package_product = project.add("78A3181F2AECB46A00862997", "XCSwiftPackageProductDependency", {
        "productName": "FlutterGeneratedPluginSwiftPackage"}, "FlutterGeneratedPluginSwiftPackage")
    package_build_file = project.add("78A318202AECB46A00862997", "PBXBuildFile", {
        "productRef": package_product}, "FlutterGeneratedPluginSwiftPackage in Frameworks")
    package_reference = project.add("781AD8BC2B33823900A9FFBB", "XCLocalSwiftPackageReference", {
        "relativePath": "Flutter/ephemeral/Packages/FlutterGeneratedPluginSwiftPackage"},
        'XCLocalSwiftPackageReference "Flutter/ephemeral/Packages/FlutterGeneratedPluginSwiftPackage"')

    run_script = project.add("9740EEB61CF901F6004384FC", "PBXShellScriptBuildPhase", {
        "alwaysOutOfDate": 1, "buildActionMask": 2147483647, "files": [], "inputPaths": [],
        "name": "Run Script", "outputPaths": [], "runOnlyForDeploymentPostprocessing": 0,
        "shellPath": "/bin/sh",
        "shellScript": '/bin/sh "$FLUTTER_ROOT/packages/flutter_tools/bin/xcode_backend.sh" build'}, "Run Script")
    thin_binary = project.add("3B06AD1E1E4923F5004D2608", "PBXShellScriptBuildPhase", {
        "alwaysOutOfDate": 1, "buildActionMask": 2147483647, "files": [],
        "inputPaths": ["${TARGET_BUILD_DIR}/${INFOPLIST_PATH}"], "name": "Thin Binary", "outputPaths": [],
        "runOnlyForDeploymentPostprocessing": 0, "shellPath": "/bin/sh",
        "shellScript": '/bin/sh "$FLUTTER_ROOT/packages/flutter_tools/bin/xcode_backend.sh" embed_and_thin'},
        "Thin Binary")

    runner_sources_phase = project.add("97C146EA1CF9000F007C117D", "PBXSourcesBuildPhase", {
        "buildActionMask": 2147483647,
        "files": [build_file("Runner", path, "Sources") for path in runner_sources],
        "runOnlyForDeploymentPostprocessing": 0}, "Sources")
    runner_frameworks_phase = project.add("97C146EB1CF9000F007C117D", "PBXFrameworksBuildPhase", {
        "buildActionMask": 2147483647, "files": [package_build_file],
        "runOnlyForDeploymentPostprocessing": 0}, "Frameworks")

    launch_build_file = project.add("97C147011CF9000F007C117D", "PBXBuildFile", {
        "fileRef": launch_storyboard}, "LaunchScreen.storyboard in Resources")
    framework_info_build_file = project.add("3B3967161E833CAA004F5970", "PBXBuildFile", {
        "fileRef": app_framework_info}, "AppFrameworkInfo.plist in Resources")
    main_build_file = project.add("97C146FC1CF9000F007C117D", "PBXBuildFile", {
        "fileRef": main_storyboard}, "Main.storyboard in Resources")
    runner_resources_phase = project.add("97C146EC1CF9000F007C117D", "PBXResourcesBuildPhase", {
        "buildActionMask": 2147483647,
        "files": [
            launch_build_file,
            framework_info_build_file,
            build_file("Runner", "Runner/Assets.xcassets", "Resources"),
            main_build_file,
            build_file("Runner", privacy_manifest, "Resources"),
        ],
        "runOnlyForDeploymentPostprocessing": 0}, "Resources")
    embed_frameworks = project.add("9705A1C41CF9048500538489", "PBXCopyFilesBuildPhase", {
        "buildActionMask": 2147483647, "dstPath": "", "dstSubfolderSpec": 10, "files": [],
        "name": "Embed Frameworks", "runOnlyForDeploymentPostprocessing": 0}, "Embed Frameworks")

    def embed_build_file(extension: Extension, phase: str) -> Ref:
        return project.add(new_id("embed:" + extension.target), "PBXBuildFile", {
            "fileRef": products[extension.target],
            "settings": {"ATTRIBUTES": ["RemoveHeadersOnCopy"]}}, f"{extension.product} in {phase}")

    # Both embed phases sit BEFORE "Thin Binary". With them after it, Xcode
    # reports a dependency cycle between the script and the copy.
    embed_foundation = project.add(new_id("phase:embed-foundation"), "PBXCopyFilesBuildPhase", {
        "buildActionMask": 2147483647, "dstPath": "", "dstSubfolderSpec": 13,
        "files": [embed_build_file(e, "Embed Foundation Extensions") for e in EXTENSIONS if not e.extension_kit],
        "name": "Embed Foundation Extensions", "runOnlyForDeploymentPostprocessing": 0},
        "Embed Foundation Extensions")
    embed_extension_kit = project.add(new_id("phase:embed-extensionkit"), "PBXCopyFilesBuildPhase", {
        "buildActionMask": 2147483647, "dstPath": "$(EXTENSIONS_FOLDER_PATH)", "dstSubfolderSpec": 16,
        "files": [embed_build_file(e, "Embed ExtensionKit Extensions") for e in EXTENSIONS if e.extension_kit],
        "name": "Embed ExtensionKit Extensions", "runOnlyForDeploymentPostprocessing": 0},
        "Embed ExtensionKit Extensions")

    # ---- Build configurations --------------------------------------------
    def configuration_list(key: str, owner: str, configurations: list[Ref], identifier: str | None = None) -> Ref:
        return project.add(identifier or new_id("configlist:" + key), "XCConfigurationList", {
            "buildConfigurations": configurations, "defaultConfigurationIsVisible": 0,
            "defaultConfigurationName": "Release"}, f'Build configuration list for {owner}')

    def project_settings(name: str) -> OrderedDict:
        settings = OrderedDict([
            ("ALWAYS_SEARCH_USER_PATHS", "NO"),
            ("ASSETCATALOG_COMPILER_GENERATE_SWIFT_ASSET_SYMBOL_EXTENSIONS", "YES"),
            ("CLANG_ANALYZER_NONNULL", "YES"),
            ("CLANG_CXX_LANGUAGE_STANDARD", "gnu++0x"),
            ("CLANG_CXX_LIBRARY", "libc++"),
            ("CLANG_ENABLE_MODULES", "YES"),
            ("CLANG_ENABLE_OBJC_ARC", "YES"),
            ("CLANG_WARN_BLOCK_CAPTURE_AUTORELEASING", "YES"),
            ("CLANG_WARN_BOOL_CONVERSION", "YES"),
            ("CLANG_WARN_COMMA", "YES"),
            ("CLANG_WARN_CONSTANT_CONVERSION", "YES"),
            ("CLANG_WARN_DEPRECATED_OBJC_IMPLEMENTATIONS", "YES"),
            ("CLANG_WARN_DIRECT_OBJC_ISA_USAGE", "YES_ERROR"),
            ("CLANG_WARN_EMPTY_BODY", "YES"),
            ("CLANG_WARN_ENUM_CONVERSION", "YES"),
            ("CLANG_WARN_INFINITE_RECURSION", "YES"),
            ("CLANG_WARN_INT_CONVERSION", "YES"),
            ("CLANG_WARN_NON_LITERAL_NULL_CONVERSION", "YES"),
            ("CLANG_WARN_OBJC_IMPLICIT_RETAIN_SELF", "YES"),
            ("CLANG_WARN_OBJC_LITERAL_CONVERSION", "YES"),
            ("CLANG_WARN_OBJC_ROOT_CLASS", "YES_ERROR"),
            ("CLANG_WARN_RANGE_LOOP_ANALYSIS", "YES"),
            ("CLANG_WARN_STRICT_PROTOTYPES", "YES"),
            ("CLANG_WARN_SUSPICIOUS_MOVE", "YES"),
            ("CLANG_WARN_UNREACHABLE_CODE", "YES"),
            ("CLANG_WARN__DUPLICATE_METHOD_MATCH", "YES"),
            ("CODE_SIGN_IDENTITY[sdk=iphoneos*]", "iPhone Developer"),
            ("COPY_PHASE_STRIP", "NO"),
        ])
        if name == "Debug":
            settings.update([
                ("DEBUG_INFORMATION_FORMAT", "dwarf"),
                ("ENABLE_STRICT_OBJC_MSGSEND", "YES"),
                ("ENABLE_TESTABILITY", "YES"),
                ("ENABLE_USER_SCRIPT_SANDBOXING", "NO"),
                ("GCC_C_LANGUAGE_STANDARD", "gnu99"),
                ("GCC_DYNAMIC_NO_PIC", "NO"),
                ("GCC_NO_COMMON_BLOCKS", "YES"),
                ("GCC_OPTIMIZATION_LEVEL", "0"),
                ("GCC_PREPROCESSOR_DEFINITIONS", ["DEBUG=1", "$(inherited)"]),
            ])
        else:
            settings.update([
                ("DEBUG_INFORMATION_FORMAT", "dwarf-with-dsym"),
                ("ENABLE_NS_ASSERTIONS", "NO"),
                ("ENABLE_STRICT_OBJC_MSGSEND", "YES"),
                ("ENABLE_USER_SCRIPT_SANDBOXING", "NO"),
                ("GCC_C_LANGUAGE_STANDARD", "gnu99"),
                ("GCC_NO_COMMON_BLOCKS", "YES"),
            ])
        settings.update([
            ("GCC_WARN_64_TO_32_BIT_CONVERSION", "YES"),
            ("GCC_WARN_ABOUT_RETURN_TYPE", "YES_ERROR"),
            ("GCC_WARN_UNDECLARED_SELECTOR", "YES"),
            ("GCC_WARN_UNINITIALIZED_AUTOS", "YES_AGGRESSIVE"),
            ("GCC_WARN_UNUSED_FUNCTION", "YES"),
            ("GCC_WARN_UNUSED_VARIABLE", "YES"),
            ("IPHONEOS_DEPLOYMENT_TARGET", DEPLOYMENT_TARGET),
            ("MTL_ENABLE_DEBUG_INFO", "YES" if name == "Debug" else "NO"),
        ])
        if name == "Debug":
            settings["ONLY_ACTIVE_ARCH"] = "YES"
        settings["SDKROOT"] = "iphoneos"
        settings["STRING_CATALOG_GENERATE_SYMBOLS"] = "YES"
        if name != "Debug":
            settings["SUPPORTED_PLATFORMS"] = "iphoneos"
        if name == "Release":
            settings["SWIFT_COMPILATION_MODE"] = "wholemodule"
            settings["SWIFT_OPTIMIZATION_LEVEL"] = "-O"
        settings["TARGETED_DEVICE_FAMILY"] = DEVICE_FAMILY
        if name != "Debug":
            settings["VALIDATE_PRODUCT"] = "YES"
        return settings

    project_configs = [
        project.add("97C147031CF9000F007C117D", "XCBuildConfiguration", {
            "buildSettings": project_settings("Debug"), "name": "Debug"}, "Debug"),
        project.add("97C147041CF9000F007C117D", "XCBuildConfiguration", {
            "buildSettings": project_settings("Release"), "name": "Release"}, "Release"),
        project.add("249021D3217E4FDB00AE95B9", "XCBuildConfiguration", {
            "buildSettings": project_settings("Profile"), "name": "Profile"}, "Profile"),
    ]

    def runner_settings(name: str) -> OrderedDict:
        settings = OrderedDict([
            ("ASSETCATALOG_COMPILER_APPICON_NAME", "AppIcon"),
            ("CLANG_ENABLE_MODULES", "YES"),
            ("CODE_SIGN_ENTITLEMENTS", "Runner/Runner.entitlements"),
            ("CURRENT_PROJECT_VERSION", "$(FLUTTER_BUILD_NUMBER)"),
            ("ENABLE_BITCODE", "NO"),
            ("INFOPLIST_FILE", "Runner/Info.plist"),
            ("IPHONEOS_DEPLOYMENT_TARGET", DEPLOYMENT_TARGET),
            ("LD_RUNPATH_SEARCH_PATHS", ["$(inherited)", "@executable_path/Frameworks"]),
            ("PRODUCT_BUNDLE_IDENTIFIER", "$(SV_BUNDLE_ID)"),
            ("PRODUCT_NAME", "$(TARGET_NAME)"),
            ("SWIFT_OBJC_BRIDGING_HEADER", "Runner/Runner-Bridging-Header.h"),
        ])
        if name == "Debug":
            settings["SWIFT_ACTIVE_COMPILATION_CONDITIONS"] = "DEBUG"
            settings["SWIFT_OPTIMIZATION_LEVEL"] = "-Onone"
        settings["SWIFT_VERSION"] = SWIFT_VERSION
        settings["TARGETED_DEVICE_FAMILY"] = DEVICE_FAMILY
        settings["VERSIONING_SYSTEM"] = "apple-generic"
        return settings

    runner_configs = [
        project.add("97C147061CF9000F007C117D", "XCBuildConfiguration", {
            "baseConfigurationReference": debug_xcconfig,
            "buildSettings": runner_settings("Debug"), "name": "Debug"}, "Debug"),
        project.add("97C147071CF9000F007C117D", "XCBuildConfiguration", {
            "baseConfigurationReference": release_xcconfig,
            "buildSettings": runner_settings("Release"), "name": "Release"}, "Release"),
        project.add("249021D4217E4FDB00AE95B9", "XCBuildConfiguration", {
            "baseConfigurationReference": release_xcconfig,
            "buildSettings": runner_settings("Profile"), "name": "Profile"}, "Profile"),
    ]

    def extension_settings(extension: Extension, name: str) -> OrderedDict:
        settings = OrderedDict([
            ("APPLICATION_EXTENSION_API_ONLY", "YES"),
            ("CLANG_ENABLE_MODULES", "YES"),
            ("CODE_SIGN_ENTITLEMENTS", f"{extension.folder}/{extension.folder}.entitlements"),
            ("CODE_SIGN_STYLE", "Automatic"),
            ("CURRENT_PROJECT_VERSION", "$(FLUTTER_BUILD_NUMBER)"),
            ("ENABLE_BITCODE", "NO"),
            ("GENERATE_INFOPLIST_FILE", "NO"),
            ("INFOPLIST_FILE", f"{extension.folder}/Info.plist"),
            ("IPHONEOS_DEPLOYMENT_TARGET", DEPLOYMENT_TARGET),
            ("LD_RUNPATH_SEARCH_PATHS", [
                "$(inherited)", "@executable_path/Frameworks", "@executable_path/../../Frameworks"]),
            ("MARKETING_VERSION", "$(FLUTTER_BUILD_NAME)"),
            ("PRODUCT_BUNDLE_IDENTIFIER", f"$(SV_BUNDLE_ID).{extension.bundle_suffix}"),
            ("PRODUCT_NAME", "$(TARGET_NAME)"),
            ("SKIP_INSTALL", "YES"),
        ])
        if name == "Debug":
            settings["SWIFT_ACTIVE_COMPILATION_CONDITIONS"] = "DEBUG"
            settings["SWIFT_OPTIMIZATION_LEVEL"] = "-Onone"
        settings["SWIFT_VERSION"] = SWIFT_VERSION
        settings["TARGETED_DEVICE_FAMILY"] = DEVICE_FAMILY
        return settings

    # ---- Extension targets -----------------------------------------------
    extension_targets: list[Ref] = []
    extension_dependencies: list[Ref] = []
    extension_groups: list[Ref] = []
    target_attributes = OrderedDict()
    target_attributes[RUNNER_TARGET] = OrderedDict([("CreatedOnToolsVersion", "7.3.1"), ("LastSwiftMigration", 1100)])

    for extension in EXTENSIONS:
        own_sources = swift_files(extension.folder)
        sources = list(own_sources)
        if extension.uses_core:
            sources += core_sources
        if extension.uses_enforcement:
            sources += enforcement_sources

        sources_phase = project.add(new_id(f"phase:sources:{extension.target}"), "PBXSourcesBuildPhase", {
            "buildActionMask": 2147483647,
            "files": [build_file(extension.target, path, "Sources") for path in sources],
            "runOnlyForDeploymentPostprocessing": 0}, "Sources")
        frameworks_phase = project.add(new_id(f"phase:frameworks:{extension.target}"), "PBXFrameworksBuildPhase", {
            "buildActionMask": 2147483647, "files": [], "runOnlyForDeploymentPostprocessing": 0}, "Frameworks")
        resources = [build_file(extension.target, privacy_manifest, "Resources")] if extension.privacy_manifest else []
        resources_phase = project.add(new_id(f"phase:resources:{extension.target}"), "PBXResourcesBuildPhase", {
            "buildActionMask": 2147483647, "files": resources, "runOnlyForDeploymentPostprocessing": 0}, "Resources")

        configs = [
            project.add(new_id(f"config:{extension.target}:{name}"), "XCBuildConfiguration", {
                "baseConfigurationReference": extension_config,
                "buildSettings": extension_settings(extension, name), "name": name}, name)
            for name in ("Debug", "Release", "Profile")
        ]
        config_list = configuration_list(extension.target, f'PBXNativeTarget "{extension.target}"', configs)

        target_id = new_id("target:" + extension.target)
        target = project.add(target_id, "PBXNativeTarget", {
            "buildConfigurationList": config_list,
            "buildPhases": [sources_phase, frameworks_phase, resources_phase],
            "buildRules": [],
            "dependencies": [],
            "name": extension.target,
            "productName": extension.target,
            "productReference": products[extension.target],
            "productType": ("com.apple.product-type.extensionkit-extension" if extension.extension_kit
                            else "com.apple.product-type.app-extension")}, extension.target)
        extension_targets.append(target)
        target_attributes[target_id] = OrderedDict([("CreatedOnToolsVersion", "26.0")])

        proxy = project.add(new_id("proxy:" + extension.target), "PBXContainerItemProxy", {
            "containerPortal": Ref(PROJECT_OBJECT, "Project object"), "proxyType": 1,
            "remoteGlobalIDString": target_id, "remoteInfo": extension.target}, "PBXContainerItemProxy")
        extension_dependencies.append(project.add(new_id("dependency:" + extension.target), "PBXTargetDependency", {
            "target": target, "targetProxy": proxy}, "PBXTargetDependency"))

        children = [file_ref(path) for path in own_sources]
        children.append(file_ref(f"{extension.folder}/Info.plist"))
        children.append(file_ref(f"{extension.folder}/{extension.folder}.entitlements"))
        extension_groups.append(project.add(new_id("group:" + extension.folder), "PBXGroup", {
            "children": children, "path": extension.folder, "sourceTree": "<group>"}, extension.folder))

    # ---- Runner target ---------------------------------------------------
    runner_config_list = configuration_list(
        "Runner", 'PBXNativeTarget "Runner"', runner_configs, "97C147051CF9000F007C117D")
    runner_target = project.add(RUNNER_TARGET, "PBXNativeTarget", {
        "buildConfigurationList": runner_config_list,
        "buildPhases": [run_script, runner_sources_phase, runner_frameworks_phase, runner_resources_phase,
                        embed_frameworks, embed_foundation, embed_extension_kit, thin_binary],
        "buildRules": [],
        "dependencies": extension_dependencies,
        "name": "Runner",
        "packageProductDependencies": [package_product],
        "productName": "Runner",
        "productReference": runner_app,
        "productType": "com.apple.product-type.application"}, "Runner")

    # ---- Groups ----------------------------------------------------------
    def folder_group(relative: str, paths: list[str], name: str | None = None) -> Ref:
        """A group for directory `relative`, containing `paths` and subfolders."""
        children: list[Ref] = []
        subfolders: "OrderedDict[str, list[str]]" = OrderedDict()
        for path in paths:
            remainder = path[len(relative) + 1:]
            if "/" in remainder:
                subfolders.setdefault(remainder.split("/")[0], []).append(path)
            else:
                children.append(file_ref(path))
        groups = [folder_group(f"{relative}/{folder}", members) for folder, members in sorted(subfolders.items())]
        display = name or os.path.basename(relative)
        return project.add(new_id("group:" + relative), "PBXGroup", {
            "children": groups + children, "path": os.path.basename(relative), "sourceTree": "<group>"}, display)

    flutter_group = project.add(FLUTTER_GROUP, "PBXGroup", {
        "children": [plugin_package, app_framework_info, debug_xcconfig, release_xcconfig, generated_xcconfig],
        "name": "Flutter", "sourceTree": "<group>"}, "Flutter")
    config_group = project.add(new_id("group:Config"), "PBXGroup", {
        "children": [identity_config, extension_config], "path": "Config", "sourceTree": "<group>"}, "Config")

    runner_subgroups = [
        folder_group("Runner/Bridge", bridge_sources),
        folder_group("Runner/Platform", swift_files("Runner/Platform")),
        folder_group("Runner/AI", swift_files("Runner/AI")),
    ]
    runner_group = project.add(RUNNER_GROUP, "PBXGroup", {
        "children": [
            main_storyboard,
            file_ref("Runner/Assets.xcassets"),
            launch_storyboard,
            file_ref("Runner/Info.plist"),
            file_ref("Runner/Runner.entitlements"),
            file_ref("Runner/GeneratedPluginRegistrant.h"),
            file_ref("Runner/GeneratedPluginRegistrant.m"),
            file_ref("Runner/AppDelegate.swift"),
            file_ref("Runner/SceneDelegate.swift"),
            file_ref("Runner/Runner-Bridging-Header.h"),
        ] + runner_subgroups,
        "path": "Runner", "sourceTree": "<group>"}, "Runner")

    shared_group = project.add(new_id("group:Shared"), "PBXGroup", {
        "children": [
            folder_group("Shared/Sources", core_sources),
            folder_group("Shared/Enforcement", enforcement_sources),
            folder_group("Shared/Resources", [privacy_manifest]),
        ],
        "path": "Shared", "sourceTree": "<group>"}, "Shared")

    products_group = project.add(PRODUCTS_GROUP, "PBXGroup", {
        "children": [runner_app] + [products[e.target] for e in EXTENSIONS],
        "name": "Products", "sourceTree": "<group>"}, "Products")

    project.add(MAIN_GROUP, "PBXGroup", {
        "children": [flutter_group, config_group, runner_group, shared_group] + extension_groups + [products_group],
        "sourceTree": "<group>"}, "")

    # ---- Project object --------------------------------------------------
    project_config_list = configuration_list(
        "project", 'PBXProject "Runner"', project_configs, "97C146E91CF9000F007C117D")
    root = project.add(PROJECT_OBJECT, "PBXProject", {
        "attributes": OrderedDict([
            ("BuildIndependentTargetsInParallel", "YES"),
            ("LastUpgradeCheck", 1510),
            ("ORGANIZATIONNAME", ""),
            ("TargetAttributes", target_attributes),
        ]),
        "buildConfigurationList": project_config_list,
        "compatibilityVersion": "Xcode 9.3",
        "developmentRegion": "en",
        "hasScannedForEncodings": 0,
        "knownRegions": ["en", "Base"],
        "mainGroup": Ref(MAIN_GROUP),
        "packageReferences": [package_reference],
        "productRefGroup": products_group,
        "projectDirPath": "",
        "projectRoot": "",
        "targets": [runner_target] + extension_targets}, "Project object")

    text = serialize(project, root)
    validate(text)
    return text


# --------------------------------------------------------------------------
# Validation: parse the output back and check that it hangs together
# --------------------------------------------------------------------------
class Parser:
    """Minimal parser for the OpenStep property list dialect Xcode uses."""

    def __init__(self, text: str):
        self.text = text
        self.position = 0

    def skip(self) -> None:
        while self.position < len(self.text):
            if self.text[self.position].isspace():
                self.position += 1
            elif self.text.startswith("/*", self.position):
                self.position = self.text.index("*/", self.position) + 2
            elif self.text.startswith("//", self.position):
                self.position = self.text.index("\n", self.position)
            else:
                return

    def expect(self, character: str) -> None:
        self.skip()
        if self.text[self.position] != character:
            raise ValueError(f"expected {character!r} at offset {self.position}, found {self.text[self.position]!r}")
        self.position += 1

    def value(self):
        self.skip()
        character = self.text[self.position]
        if character == "{":
            self.position += 1
            result = OrderedDict()
            while True:
                self.skip()
                if self.text[self.position] == "}":
                    self.position += 1
                    return result
                key = self.string()
                self.expect("=")
                result[key] = self.value()
                self.expect(";")
        if character == "(":
            self.position += 1
            items = []
            while True:
                self.skip()
                if self.text[self.position] == ")":
                    self.position += 1
                    return items
                items.append(self.value())
                self.skip()
                if self.text[self.position] == ",":
                    self.position += 1
        return self.string()

    def string(self) -> str:
        self.skip()
        if self.text[self.position] == '"':
            self.position += 1
            out = []
            while self.text[self.position] != '"':
                if self.text[self.position] == "\\":
                    self.position += 1
                    out.append({"n": "\n"}.get(self.text[self.position], self.text[self.position]))
                else:
                    out.append(self.text[self.position])
                self.position += 1
            self.position += 1
            return "".join(out)
        match = re.compile(r"[A-Za-z0-9_./$]+").match(self.text, self.position)
        if not match:
            raise ValueError(f"unexpected character at offset {self.position}: {self.text[self.position]!r}")
        self.position = match.end()
        return match.group(0)


IDENTIFIER = re.compile(r"^[0-9A-F]{24}$")


def validate(text: str) -> None:
    parser = Parser(text[text.index("{"):])
    document = parser.value()
    objects = document["objects"]
    root = document["rootObject"]
    assert root in objects, "rootObject is missing"

    def references(value):
        if isinstance(value, str):
            if IDENTIFIER.match(value):
                yield value
        elif isinstance(value, list):
            for item in value:
                yield from references(item)
        elif isinstance(value, dict):
            for item in value.values():
                yield from references(item)

    reachable: set[str] = set()
    stack = [root]
    while stack:
        identifier = stack.pop()
        if identifier in reachable:
            continue
        if identifier not in objects:
            raise AssertionError(f"dangling reference to {identifier}")
        reachable.add(identifier)
        stack.extend(references(objects[identifier]))
    orphans = set(objects) - reachable
    assert not orphans, f"unreferenced objects: {sorted(orphans)}"

    targets = [objects[identifier] for identifier in objects[root]["targets"]]
    assert [target["name"] for target in targets] == ["Runner"] + [e.target for e in EXTENSIONS]
    for target in targets:
        configurations = objects[target["buildConfigurationList"]]["buildConfigurations"]
        names = [objects[identifier]["name"] for identifier in configurations]
        assert names == ["Debug", "Release", "Profile"], (target["name"], names)
        for identifier in configurations:
            settings = objects[identifier]["buildSettings"]
            assert settings["IPHONEOS_DEPLOYMENT_TARGET"] == DEPLOYMENT_TARGET
            assert settings["SWIFT_VERSION"] == SWIFT_VERSION
            for key in ("INFOPLIST_FILE", "CODE_SIGN_ENTITLEMENTS"):
                assert os.path.exists(os.path.join(IOS, settings[key])), f"{settings[key]} does not exist"

    # Every source file must exist, except the two the build generates.
    generated = {"ProtectionApi.g.swift", "GeneratedPluginRegistrant.m", "GeneratedPluginRegistrant.h",
                 "Generated.xcconfig"}
    parents: dict[str, str] = {}
    for identifier, entry in objects.items():
        if entry["isa"] in ("PBXGroup", "PBXVariantGroup"):
            for child in entry["children"]:
                assert child not in parents, f"{child} appears in two groups"
                parents[child] = identifier

    def resolve(identifier: str) -> str:
        parts = []
        current = identifier
        while current in objects:
            entry = objects[current]
            if entry.get("sourceTree") == "<group>" and "path" in entry:
                parts.append(entry["path"])
            if current not in parents:
                break
            current = parents[current]
        return os.path.join(IOS, *reversed(parts))

    for identifier, entry in objects.items():
        if entry["isa"] != "PBXFileReference" or entry.get("sourceTree") != "<group>":
            continue
        if os.path.basename(entry["path"]) in generated or entry.get("lastKnownFileType") == "wrapper":
            continue
        assert identifier in parents, f"{entry['path']} is not in any group"
        assert os.path.exists(resolve(identifier)), f"missing on disk: {resolve(identifier)}"

    # Build order: extensions are embedded before Flutter thins the binary.
    runner = objects[RUNNER_TARGET]
    phases = [objects[identifier].get("name", objects[identifier]["isa"]) for identifier in runner["buildPhases"]]
    assert phases.index("Embed Foundation Extensions") < phases.index("Thin Binary"), phases
    assert phases.index("Embed ExtensionKit Extensions") < phases.index("Thin Binary"), phases
    assert phases[0] == "Run Script", phases

    # Swift Package Manager integration, as the Flutter tool expects it.
    for identifier in ("78A318202AECB46A00862997", "78A3181F2AECB46A00862997",
                       "781AD8BC2B33823900A9FFBB", "78E0A7A72DC9AD7400C4905E"):
        assert identifier in objects, f"missing Flutter SwiftPM object {identifier}"


def main() -> int:
    text = build()
    if "--check" in sys.argv:
        with open(OUTPUT, encoding="utf-8") as handle:
            current = handle.read()
        if current != text:
            print("ios/Runner.xcodeproj/project.pbxproj is out of date. Run: python tool/xcodeproj/generate.py")
            return 1
        print("project.pbxproj is up to date")
        return 0
    os.makedirs(os.path.dirname(OUTPUT), exist_ok=True)
    with open(OUTPUT, "w", encoding="utf-8", newline="\n") as handle:
        handle.write(text)
    object_count = text.count(" = {isa = ") + len(re.findall(r"^\t\t[0-9A-F]{24}.* = \{$", text, re.M))
    print(f"wrote ios/Runner.xcodeproj/project.pbxproj ({object_count} objects, {len(text.splitlines())} lines)")
    return 0


if __name__ == "__main__":
    sys.exit(main())
