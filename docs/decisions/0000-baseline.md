# Baseline and toolchain record

Recorded by `tool/preflight.dart`, which runs only after the approved design merge is present. The script does not install anything. Absolute paths under the user profile are replaced with `<user-profile>` and the local external adb directory with `<external-adb>`; command output is otherwise verbatim and normalised to LF.

## Facts

- Recorded at (UTC): 2026-12-13T14:18:11.477707Z
- Baseline HEAD: 3da2eb55439b530e9857a52e632095c9b9a7560f
- Required ancestor: 7fb0ca5112dd141d4d416b163f8fbb2714ceb9f4
- Required ancestor present: true
- Worktree unchanged outside this task before recording: true
- Task artifacts allowed before their commit: tool/preflight.dart, docs/decisions/0000-baseline.md
- Flutter version: 3.50.3
- Dart version: 3.14.3

## Commands

## git rev-parse HEAD

Exit code: 0

```text
3da2eb55439b530e9857a52e632095c9b9a7560f
```


## git merge-base --is-ancestor (required ancestor)

Exit code: 0

```text
(no output)
```


## git status --porcelain

Exit code: 0

```text
?? docs/decisions/0000-baseline.md
?? tool/preflight.dart
```


## flutter --version

Exit code: 0

```text
Flutter 3.50.3 • channel stable • https://github.com/flutter/flutter.git
Framework • revision 493b58a7f9 (3 days ago) • 2026-12-10 11:52:49 -0800
Engine • hash c2f14115add05f48beb96e5b5fbd13086b6e8dd7 (revision 9512202666) (3 days ago) • 2026-12-10 00:27:21.000Z
Tools • Dart 3.14.3 • DevTools 2.61.0
```


## dart --version

Exit code: 0

```text
Dart SDK version: 3.14.3 (stable) (Tue Dec 8 00:01:08 2026 -0800) on "windows_x64"
```


## flutter doctor -v

Exit code: 0

```text
[√] Flutter (Channel stable, 3.50.3, on Microsoft Windows [version 10.0.22631.6199], locale fr-FR) [548ms]
    • Flutter version 3.50.3 on channel stable at <flutter-sdk>
    • Upstream repository https://github.com/flutter/flutter.git
    • Framework revision 493b58a7f9 (3 days ago), 2026-12-10 11:52:49 -0800
    • Engine revision 9512202666
    • Dart version 3.14.3
    • DevTools version 2.61.0
    • Feature flags: enable-web, enable-linux-desktop, enable-macos-desktop, enable-windows-desktop, enable-android, enable-ios, cli-animations, enable-native-assets, enable-record-use, enable-swift-package-manager, omit-legacy-version-file, enable-lldb-debugging, enable-uiscene-migration

[√] Windows Version (11 Professionnel 64-bit, 23H2, 2009) [7,7s]

[!] Android toolchain - develop for Android devices (Android SDK version 36.0.0) [1 683ms]
    • Android SDK at <user-profile>\AppData\Local/Android/Sdk
    • Emulator version 34.1.12.0 (build_id 11146273) (CL:N/A)
    • Platform android-37.2, build-tools 36.0.0
    • ANDROID_HOME = <user-profile>\AppData\Local/Android/Sdk
    ! Multiple adb binaries found. This can cause conflicts and device detection issues:
        - <user-profile>\AppData\Local\Android\Sdk\platform-tools\adb.exe
        - <external-adb>
    • Java binary at: <android-studio-jbr>\bin\java
      This is the JDK bundled with the latest Android Studio installation on this machine.
      To manually set the JDK path, use: `flutter config --jdk-dir="path/to/jdk"`.
    • Java version OpenJDK Runtime Environment (build 21.0.8+-14196175-b1038.72)
    ! Some Android licenses not accepted. To resolve this, run: flutter doctor --android-licenses

[X] Chrome - develop for the web (Cannot find Chrome executable at .\Google\Chrome\Application\chrome.exe) [195ms]
    ! Cannot find Chrome. Try setting CHROME_EXECUTABLE to a Chrome executable.

[√] Visual Studio - develop Windows apps (Visual Studio Build Tools 2026 18.7.1) [194ms]
    • Visual Studio at <visual-studio-build-tools>
    • Visual Studio Build Tools 2026 version 18.7.11911.148
    • Windows 10 SDK version 10.0.26100.0

[√] Connected device (2 available) [859ms]
    • Windows (desktop) • windows • windows-x64    • Microsoft Windows [version 10.0.22631.6199]
    • Edge (web)        • edge    • web-javascript • Microsoft Edge 130.0.2849.80

[√] Network resources [914ms]
    • All expected network resources are available.

! Doctor found issues in 2 categories.
```


## flutter devices

Exit code: 0

```text
Found 2 connected devices:
  Windows (desktop) • windows • windows-x64    • Microsoft Windows [version 10.0.22631.6199]
  Edge (web)        • edge    • web-javascript • Microsoft Edge 130.0.2849.80

Run "flutter emulators" to list and start any available device emulators.

If you expected another device to be detected, please run "flutter doctor" to diagnose potential issues. You may also try increasing the time to wait for connected devices with the "--device-timeout" flag. Visit https://flutter.dev/setup/ for troubleshooting tips.
```

## Doctor gaps

-     ! Multiple adb binaries found. This can cause conflicts and device detection issues:
-     ! Some Android licenses not accepted. To resolve this, run: flutter doctor --android-licenses
- [X] Chrome - develop for the web (Cannot find Chrome executable at .\Google\Chrome\Application\chrome.exe) [195ms]
-     ! Cannot find Chrome. Try setting CHROME_EXECUTABLE to a Chrome executable.
- ! Doctor found issues in 2 categories.

## Verdict

PASS: the approved-design merge is an ancestor, the exact HEAD is recorded, and the worktree was unchanged outside this task before the record was written. Missing prerequisites remain gaps to report, not installations to run.
