#define Version "0.7.1"
[Setup]
AppId={{5A17F354-44D3-4F9F-B115-C4599719BB56}
AppName=Kazenlo Rust
AppVersion={#Version}
VersionInfoVersion={#Version}.0
AppPublisher=Kazenlo
DefaultDirName={autopf}\Kazenlo Rust
DefaultGroupName=Kazenlo Rust
DisableProgramGroupPage=yes
PrivilegesRequired=admin
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
OutputBaseFilename=Kazenlo-Rust-{#Version}-windows-x64-setup
SetupIconFile=..\windows\runner\resources\app_icon.ico
UninstallDisplayIcon={app}\kazenlo-desktop.exe
Compression=lzma2
SolidCompression=yes
WizardStyle=modern
CloseApplications=no
RestartApplications=no
ShowLanguageDialog=no
[Languages]
Name: "chinesesimplified"; MessagesFile: "..\installer\ChineseSimplified.isl"
[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; GroupDescription: "{cm:AdditionalIcons}"
[Files]
Source: "{#Bin}\kazenlo-desktop.exe"; DestDir: "{app}"; Flags: ignoreversion
Source: "{#Bin}\AvenRoute.exe"; DestDir: "{app}"; Flags: ignoreversion
Source: "{#Bin}\wintun.dll"; DestDir: "{app}"; Flags: ignoreversion
Source: "{#Bin}\vcruntime140.dll"; DestDir: "{app}"; Flags: ignoreversion
Source: "{#Bin}\*.md"; DestDir: "{app}"; Flags: ignoreversion
Source: "{#Bin}\LICENSE"; DestDir: "{app}"; Flags: ignoreversion
Source: "{#Bin}\WINTUN-LICENSE.txt"; DestDir: "{app}"; Flags: ignoreversion
[Icons]
Name: "{group}\Kazenlo Rust"; Filename: "{app}\kazenlo-desktop.exe"
Name: "{autodesktop}\Kazenlo Rust"; Filename: "{app}\kazenlo-desktop.exe"; Tasks: desktopicon
[Run]
Filename: "{app}\kazenlo-desktop.exe"; Description: "启动 Kazenlo Rust"; Flags: nowait postinstall skipifsilent runasoriginaluser unchecked
