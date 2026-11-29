# Developing on Windows

ScrollVow was written on Windows and is meant to be workable from Windows. Apple only allows iOS apps to be compiled on macOS, so the work splits in two: what you run locally, and what GitHub's macOS runners run for you.

> CI runs the Dart half of this page on a Windows runner on every push (code generation, `flutter analyze`, `flutter test`), and it passes there. What nobody has done yet is the rest of the local half with an SDK installed: the two PowerShell scripts from start to finish, and the desktop preview. See [DEVELOPMENT_STATUS.md](../DEVELOPMENT_STATUS.md).

## What works where

| Task | Windows | macOS runner (CI) |
| --- | :-: | :-: |
| Edit Dart and Swift | Yes | — |
| Generate Pigeon and Drift code | Yes | Yes |
| `dart format`, `flutter analyze` | Yes | Yes |
| Unit, widget and accessibility tests (`flutter test`) | Yes | Yes |
| Python checks, Xcode project generation, shared vectors | Yes | Yes |
| Compile Swift, `swift test` | **No** | Yes |
| Build the iOS app | **No** | Yes |
| Run on the iOS Simulator | **No** | Yes (UI only; the Simulator cannot shield) |
| Sign and install on an iPhone | **No** | With your Apple credentials, see below |

The Swift core is the part you cannot compile locally. Its rules are deliberately mirrored by the Dart domain layer and by the Python reference implementation in `tool/vectors/`, so a logic mistake usually shows up in a check you *can* run before you push.

## Install the tools

1. **Git for Windows.**
2. **Python 3.10 or later.**
3. **Flutter SDK 3.50 or later.** Follow the Windows instructions on flutter.dev: download the stable SDK archive (or clone the `stable` branch), extract it to a path without spaces such as `C:\src\flutter`, and add `C:\src\flutter\bin` to your user `PATH`. Open a new terminal afterwards.

Allow roughly 4–5 GB: about 3 GB for the extracted SDK and the rest for the package cache and build output.

You do **not** need Android Studio, the Android SDK, Chrome or Visual Studio to analyse and test this project. `flutter doctor` will list them as missing; that is fine.

```powershell
flutter --version
```

```powershell
flutter doctor
```

## Bootstrap and check

From the repository root:

```powershell
powershell -ExecutionPolicy Bypass -File tool\bootstrap.ps1
```

```powershell
powershell -ExecutionPolicy Bypass -File tool\check.ps1
```

`bootstrap` fetches packages and generates code. `check` runs, in order: source structure, offline guard, bridge consistency, Xcode project up to date, formatting, static analysis, tests, and the offline guard again over the fully resolved dependency graph. It prints a list of anything that did not pass.

Before you commit, format what you changed:

```powershell
dart format .
```

The repository is already formatted, and CI's formatting job fails when a committed file is not.

No local SDK? The formatter can be run for you on GitHub: Actions → **Apply dart format (manual)** → Run workflow. It formats every committed Dart file, records `pubspec.lock`, pushes the result as one commit in your name to the branch you start it on, and starts CI for it. Pull afterwards.

## Seeing the UI

**Widget tests are the supported way to look at screens from Windows.** They build every major screen against the simulated engine, at several text sizes and in both themes, and they run in seconds.

You can also run the app as a Windows desktop program, with two caveats: it needs Visual Studio with the "Desktop development with C++" workload (several gigabytes), and it shows the UI only. In a debug build on anything other than iOS the app talks to an in-memory engine, keeps nothing between runs, and displays a permanent "Nothing is being blocked" banner.

```powershell
flutter create --platforms=windows .
```

```powershell
flutter run -d windows
```

`flutter create` adds a `windows/` folder, which `.gitignore` excludes. If it also creates `test/widget_test.dart`, delete that file: it tests Flutter's counter sample, not this app. A **release** build for Windows refuses to pretend: it shows a single screen saying that ScrollVow only works on iPhone.

A browser preview is not possible; the database layer uses `dart:ffi`.

## The macOS half, through CI

Push a branch to GitHub and open the **Actions** tab. `.github/workflows/ci.yml` runs:

| Job | Runner | What it tells you |
| --- | --- | --- |
| Structure, bridge, vectors, project file, offline guard | Ubuntu | The same Python checks as locally |
| Dart formatting | Ubuntu | Committed Dart files are formatted |
| Dart analysis and tests | Ubuntu and Windows | Analyzer and test results on both platforms |
| Swift core | macOS | `swift test` over the rule engine |
| iOS app (unsigned build) | macOS | The app and all four extensions compile and are embedded correctly |
| Flutter UI on an iOS simulator | macOS | Onboarding and the four tabs run on a real iOS runtime, against the simulated engine |

Reading a failed Swift job is the Windows developer's compiler: the log contains the same errors Xcode would show. Fix, push, repeat.

The "iOS app" job publishes an artifact named `ScrollVow-UNSIGNED-not-installable`. It proves the project builds. It cannot be installed and it blocks nothing.

macOS runner minutes are free for public repositories and are billed at a multiple of Linux minutes for private ones.

## Getting a build onto your iPhone without a Mac

Three things are needed that no script can supply: a paid Apple Developer Program membership, the Family Controls capability, and your iPhone registered with your account. With those in place, `.github/workflows/ios-signed.yml` can sign a build on a macOS runner. Read [ios-signing.md](ios-signing.md) first; that workflow is an unverified template.

Then, to install:

- **TestFlight** is the dependable route from Windows, because the phone installs the build itself. It requires Apple's approval of the Family Controls *distribution* entitlement for the app and each extension, which can take time ([family-controls-entitlement.md](family-controls-entitlement.md)).
- **A development-signed `.ipa`** needs only the development capability, but something has to copy it onto the phone. Xcode and Apple Configurator do that on a Mac. From Windows you would need a third-party tool that can install a signed `.ipa` on a registered device with Developer Mode enabled. The project has not tested any such tool and does not recommend a specific one. Tools that *re-sign* an app with a free Apple account will not work: re-signing drops the Family Controls entitlement, and the app then blocks nothing.

Borrowing a Mac for an afternoon is often the fastest way through the first device test.

## Windows-specific notes

- **Line endings.** `.gitattributes` forces LF everywhere. The shell scripts would not run with CRLF, and CI compares the generated Xcode project and test vectors byte for byte. If your editor insists on CRLF, change the editor, not the files.
- **Executable bit.** Git on Windows does not record that `tool/*.sh` are executable. CI and the docs call them through `bash`, so it does not matter.
- **PowerShell execution policy.** The commands above use `-ExecutionPolicy Bypass` for the single invocation instead of changing your system policy.
- **Long paths.** If `flutter pub get` or Git complains about path length, enable long paths: `git config --global core.longpaths true`, and turn on "Enable Win32 long paths" in Windows.
- **Nothing in `ios/` builds locally.** Editors will show Swift without code intelligence. `python tool/check/lint_structure.py` catches unbalanced brackets and the like before you spend a CI run on them.
