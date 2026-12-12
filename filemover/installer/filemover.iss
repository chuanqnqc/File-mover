; Inno Setup 7 script for FileMover. Build it with installer\build.ps1, which
; also builds the app and passes the version from pubspec.yaml.

#ifndef AppVersion
  #error Run installer\build.ps1, or pass /DAppVersion=x.y.z to ISCC.
#endif
#define Release "..\build\windows\x64\runner\Release"

[Setup]
; Never change AppId: it is how a new installer finds and upgrades an old install.
AppId={{8A0E1F4C-5B7D-4C39-9E62-3D1B7F0A94C5}
AppName=FileMover
AppVersion={#AppVersion}
AppVerName=FileMover {#AppVersion}
AppPublisher=chuanqnqc
AppPublisherURL=https://github.com/chuanqnqc/File-mover
AppSupportURL=https://github.com/chuanqnqc/File-mover/issues
VersionInfoVersion={#AppVersion}
VersionInfoProductName=FileMover
VersionInfoDescription=FileMover Setup
; Held by the worker while it runs, so setup and uninstall wait for a move to finish.
AppMutex=FileMover.DirectoryMigration.v1
; Setup's RedirectionGuard is inherited by the app it opens on the last page, and
; blocks access through the junctions that FileMover creates.
RedirectionGuard=no
; Installs for the current user without administrator rights; the user can
; choose to install for everyone instead.
PrivilegesRequired=lowest
PrivilegesRequiredOverridesAllowed=dialog
DefaultDirName={autopf}\FileMover
DisableProgramGroupPage=yes
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
MinVersion=10.0
SetupIconFile=..\windows\runner\resources\app_icon.ico
UninstallDisplayIcon={app}\filemover.exe
Compression=lzma2/max
SolidCompression=yes
WizardStyle=modern
OutputDir=..\build\installer
OutputBaseFilename=FileMover-Setup-{#AppVersion}

[Languages]
Name: "en"; MessagesFile: "compiler:Default.isl"
Name: "zh"; MessagesFile: "compiler:Languages\ChineseSimplified.isl"

[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; GroupDescription: "{cm:AdditionalIcons}"; Flags: unchecked

[InstallDelete]
; Remove app data left by an older version before copying the new files.
Type: filesandordirs; Name: "{app}\data"

[Files]
Source: "{#Release}\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs
Source: "..\..\LICENSE"; DestDir: "{app}"; DestName: "LICENSE.txt"; Flags: ignoreversion

[Icons]
Name: "{autoprograms}\FileMover"; Filename: "{app}\filemover.exe"
Name: "{autodesktop}\FileMover"; Filename: "{app}\filemover.exe"; Tasks: desktopicon

[Run]
Filename: "{app}\filemover.exe"; Description: "{cm:LaunchProgram,FileMover}"; Flags: nowait postinstall skipifsilent

; Uninstall keeps %LOCALAPPDATA%\FileMover on purpose. Its journals are needed to
; undo or recover moves after FileMover is installed again.
