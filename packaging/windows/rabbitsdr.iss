; The installer, made by package.ps1 with Inno Setup. For one person, so Windows asks for no administrator.
[Setup]
AppId={{6D1C5B0E-6C0B-4B7E-9A55-52AB1717D5DB}
AppName=RabbitSDR
AppVersion={#Version}
AppPublisher=The RabbitSDR authors
AppPublisherURL=https://rabbitsdr.com
AppSupportURL=https://rabbitsdr.com/support/
DefaultDirName={autopf}\RabbitSDR
DisableProgramGroupPage=yes
DisableDirPage=yes
PrivilegesRequired=lowest
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
MinVersion=10.0.17763
OutputBaseFilename=RabbitSDR-{#Version}-setup
SetupIconFile=rabbitsdr.ico
UninstallDisplayIcon={app}\rabbitsdr.exe
LicenseFile={#App}\LICENSE.txt
WizardStyle=modern
Compression=lzma2
SolidCompression=yes
; A running RabbitSDR is asked to finish what it records.
CloseApplications=yes
RestartApplications=no

[Tasks]
Name: startup; Description: "Start RabbitSDR when I sign in"; Flags: unchecked

[InstallDelete]
; Libraries of an older version that this one no longer has.
Type: files; Name: "{app}\*.dll"

[Files]
Source: "{#App}\*"; DestDir: "{app}"; Flags: recursesubdirs ignoreversion

[Icons]
Name: "{autoprograms}\RabbitSDR"; Filename: "{app}\rabbitsdr.exe"
Name: "{autostartup}\RabbitSDR"; Filename: "{app}\rabbitsdr.exe"; Parameters: "--no-browser"; Tasks: startup

[Run]
Filename: "{app}\rabbitsdr.exe"; Description: "Start RabbitSDR"; Flags: nowait postinstall skipifsilent
