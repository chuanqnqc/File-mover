# FileMover

A Windows Flutter app that relocates a directory and leaves an NTFS junction at
its original path. Select a source folder and a destination **parent** folder:
`C:\Games\Example` → `D:\Moved\Example`.

## Usage

1. Close applications using the folder and choose both folders.
2. Click **Check folders** to validate access, paths, and free space. This reads
   sizes and metadata only; file contents are hashed during the move.
3. Click **Apply move**, double-check the paths, acknowledge that applications
   are closed, then click **Confirm and move**.
4. Keep applications closed until verification and cleanup finish.

The app hashes all files and named streams with SHA-256. It keeps the original
as a sibling backup while copying, checks contents and metadata, publishes the
destination, creates a junction through Windows APIs, verifies access through
the junction, commits the journal, then removes the backup. The original path
can be briefly unavailable during migration. Cancellation before the final
switch rolls back safely; the final switch completes before cancellation.
Closing the window during an operation asks first, then stops the same safe way
before the app exits.

**History & recovery** lists incomplete operations after a restart. Recover the
original location or retry committed cleanup before starting another operation.
On failure, the partial copy is retained as a `.filemover-stage-…` folder in the
destination parent for inspection; its path appears in History, and the folders
are filled in again after a restart so the move can be retried. Remove retained copies manually only after checking
your restored data. Recovery stops when an unexpected directory occupies a path.
The app never recursively deletes a junction target during cleanup.

A damaged journal is listed as **Unreadable history entry** with its file path.
It cannot be recovered or undone by the app, but other entries keep working and
new migrations are not blocked. The app never changes or deletes that file.

**Undo migration** copies and verifies the destination's current contents back
to the original location, including files changed since migration. It removes
the junction only after verification, commits, then cleans the old destination.
Undo requires enough free space on the original volume and the recorded junction
and destination to remain intact.

## Languages

Use the globe button in the title bar to select **English** or **简体中文**.
On first launch, Chinese Windows locales use Simplified Chinese; other locales
use English. Your choice is saved. Dates and standard widget controls use the
selected locale where Flutter supports it.

Translations are bundled with the app. To add a language in the source code,
use `lib/l10n/app_en.arb` as the template for a new locale, keep the message
keys and placeholders, and run `flutter gen-l10n`. Add the language's name
to the selector in `lib/languages.dart` and rebuild.

## Supported limits

- Windows with Windows PowerShell 5.1 and .NET Framework 4.x; fixed local NTFS
  volumes, including migration between volumes. No automatic elevation.
- One migration/undo/recovery across app instances at a time.
- Existing destinations, overlapping paths, roots as sources, system/app
  directories, user profile roots, reparse points, encrypted files, and multiply
  linked files are rejected. Destination drive roots are allowed.
- Requires data size plus the greater of 5% or 256 MiB free space. Space and
  permissions can change after preflight; runtime failures also trigger recovery.
- The worker uses .NET Framework file APIs. Paths whose expanded backup/staging
  names approach legacy Windows limits are rejected before moving data.
- Copies timestamps, file attributes, alternate data streams, empty directories,
  and access rules. Copied ACLs are protected from destination inheritance to
  preserve source access rules; ownership and audit policies are not migrated.
- Live applications/databases and concurrent writers are unsupported. The worker
  locks existing files/streams against writes and compares the source again
  before committing; this is not a filesystem snapshot or a backup service.

## Architecture

Flutter UI and `WindowsMigrationService` launch an isolated C# Windows API worker
through PowerShell. JSON requests are base64-encoded arguments, never shell
interpolation. JSON-line events carry progress, results, and structured errors.
A small C++ method channel provides the Windows folder picker. The worker runs
outside the UI process and uses a named mutex for cross-instance serialization.

Worker assets live in `%LOCALAPPDATA%\FileMover\worker-v1`. Write-ahead journals
live in `%LOCALAPPDATA%\FileMover\operations`; each update flushes a temporary
file before atomic replacement. Directory identities and junction targets are
checked before switching, recovery, and cleanup. The compiled worker is cached
beside its source as `engine-<source hash>.dll` and rebuilt when the source changes. Do not delete journals while
recovery or cleanup is pending.

## Build and tests

Use Flutter **3.50.0 stable** with Dart **3.14.0** (or a compatible newer
version). The UI uses the standalone `material_ui` package; deprecated bundled
`package:flutter/material.dart` imports are no longer used.

```powershell
flutter pub get
flutter analyze
flutter test
powershell -NoProfile -ExecutionPolicy Bypass -File test/run_engine_tests.ps1
flutter build windows
```

Native integration tests use unique disposable folders in `build/` and a temporary
folder on another NTFS volume for cross-volume testing. They exercise real
junctions, streams, read-only files, verification failure, cancellation, undo,
conflicts, and interrupted journal states. They retain workspace fixtures for
inspection. Cross-volume testing requires `TEMP` on a different fixed NTFS drive
from the repository; otherwise that one test is reported as `SKIP`. The release executable is under
`build/windows/x64/runner/Release/`; distribute the entire Release folder.

## Release an installer

Requires [Inno Setup 7](https://jrsoftware.org/isdl.php).

1. Raise `version` in `pubspec.yaml` and `appVersion` in `lib/version.dart`.
2. Run the tests above, then:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File installer/build.ps1
```

This creates `build/installer/FileMover-Setup-<version>.exe`, including the
Visual C++ runtime. Keep the `AppId` in `installer/filemover.iss` unchanged so
new versions upgrade existing installs. Uninstalling keeps
`%LOCALAPPDATA%\FileMover`, because undo and recovery need its journals. The
installer is not code-signed, so Windows SmartScreen may warn about it.
