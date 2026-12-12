# File-mover

FileMover is a Windows desktop app, built with Flutter, that moves a folder to
another location on a local NTFS drive and leaves a junction (a folder link) at
the original path, so programs keep finding their files. Copies are verified
with SHA-256, interrupted moves can be recovered, and finished moves can be
undone. The interface is available in English and Simplified Chinese.

The app is in [`filemover/`](filemover/). See its
[README](filemover/README.md) for usage, limits, architecture, and tests.

```powershell
cd filemover
flutter pub get
flutter run -d windows
```

Licensed under the terms in [LICENSE](LICENSE).
