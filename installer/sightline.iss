; Sightline - Inno Setup 6 installer script.
; Build with:  powershell -ExecutionPolicy Bypass -File tools\build_installer.ps1
; or directly: ISCC.exe /DAppVersion=1.0.0 installer\sightline.iss
;
; Payload comes from dist\windows (Sightline.exe, Sightline.pck, gdext_bridge.dll, content\).
; User data lives in %APPDATA%\Sightline (Godot custom user dir) and is never installed,
; overwritten or removed by setup, upgrades or the uninstaller.

#ifndef AppVersion
  #define AppVersion "1.0.0"
#endif
#define AppName "Sightline"
#define AppPublisher "Sightline Open-Source"
#define AppExeName "Sightline.exe"
#define SourceDir "..\dist\windows"
#define OutputDir "..\dist"

[Setup]
; Stable application id - upgrades and the uninstaller locate the same installation through it.
; Do not change it between releases.
AppId={{9B2E4C1A-6D7F-4A83-B0E5-2F1C8D3A7E64}
AppName={#AppName}
AppVersion={#AppVersion}
AppVerName={#AppName} {#AppVersion}
AppPublisher={#AppPublisher}
VersionInfoVersion={#AppVersion}.0
VersionInfoProductName={#AppName}
VersionInfoProductVersion={#AppVersion}.0
VersionInfoCompany={#AppPublisher}
VersionInfoDescription={#AppName} Setup
VersionInfoCopyright=MIT License
DefaultDirName={autopf}\{#AppName}
DefaultGroupName={#AppName}
DisableProgramGroupPage=yes
; Per-user install by default (no UAC prompt); the dialog lets the user pick "all users" instead.
PrivilegesRequired=lowest
PrivilegesRequiredOverridesAllowed=dialog
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
LicenseFile=..\LICENSE
OutputDir={#OutputDir}
OutputBaseFilename={#AppName}-Setup-v{#AppVersion}
SetupIconFile=..\godot\assets\branding\sightline.ico
UninstallDisplayIcon={app}\{#AppExeName}
UninstallDisplayName={#AppName}
WizardStyle=modern
ShowLanguageDialog=no
Compression=lzma2/max
SolidCompression=yes
CloseApplications=yes
RestartApplications=no
ChangesAssociations=no
AllowNoIcons=yes

[Languages]
Name: "english"; MessagesFile: "compiler:Default.isl"

[Tasks]
Name: "startmenuicon"; Description: "Create a Start Menu shortcut for {#AppName}"; GroupDescription: "Shortcuts:"
Name: "desktopicon"; Description: "Create a Desktop shortcut for {#AppName}"; GroupDescription: "Shortcuts:"; Flags: unchecked

[Files]
Source: "{#SourceDir}\{#AppExeName}"; DestDir: "{app}"; Flags: ignoreversion
Source: "{#SourceDir}\Sightline.pck"; DestDir: "{app}"; Flags: ignoreversion
Source: "{#SourceDir}\gdext_bridge.dll"; DestDir: "{app}"; Flags: ignoreversion
Source: "{#SourceDir}\content\*"; DestDir: "{app}\content"; Flags: ignoreversion recursesubdirs createallsubdirs
Source: "..\LICENSE"; DestDir: "{app}"; DestName: "LICENSE.txt"; Flags: ignoreversion

[Icons]
Name: "{autoprograms}\{#AppName}"; Filename: "{app}\{#AppExeName}"; Comment: "{#AppName} - FPS aim trainer"; Tasks: startmenuicon
Name: "{autodesktop}\{#AppName}"; Filename: "{app}\{#AppExeName}"; Comment: "{#AppName} - FPS aim trainer"; Tasks: desktopicon

[Run]
Filename: "{app}\{#AppExeName}"; Description: "Launch {#AppName}"; Flags: nowait postinstall skipifsilent

[UninstallDelete]
; Leftovers inside the install folder only. %APPDATA%\Sightline (settings, telemetry, logs) is
; never listed here, so an uninstall or upgrade keeps every setting and recorded session.
Type: filesandordirs; Name: "{app}\logs"
