; Kazenlo Windows x64 Installer Script (Inno Setup 6)
#define MyAppName "Kazenlo"
#define MyAppVersion "0.6.4"
#define MyAppPublisher "kurumitokisaki12666"
#define MyAppURL "https://github.com/kurumitokisaki12666/Kazenlo"
#define MyAppExeName "Kazenlo.exe"

[Setup]
AppId={{8D6B2A49-9F42-4B7C-A7E5-51C2F3E94B10}
AppName={#MyAppName}
AppVersion={#MyAppVersion}
AppPublisher={#MyAppPublisher}
AppPublisherURL={#MyAppURL}
AppSupportURL={#MyAppURL}
AppUpdatesURL={#MyAppURL}/releases
DefaultDirName={autopf}\{#MyAppName}
DefaultGroupName={#MyAppName}
DisableProgramGroupPage=yes
PrivilegesRequired=admin
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
OutputBaseFilename=Kazenlo-{#MyAppVersion}-windows-x64-setup
SetupIconFile=..\windows\runner\resources\app_icon.ico
UninstallDisplayIcon={app}\{#MyAppExeName}
Compression=lzma2/max
SolidCompression=yes
WizardStyle=modern
CloseApplications=yes
RestartApplications=no
ShowLanguageDialog=yes

[Languages]
Name: "chinesesimplified"; MessagesFile: "ChineseSimplified.isl"
Name: "english"; MessagesFile: "compiler:Default.isl"

[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; GroupDescription: "{cm:AdditionalIcons}"

[Files]
#define Bin "..\build\windows\x64\runner\Release"
Source: "{#Bin}\Kazenlo.exe"; DestDir: "{app}"; Flags: ignoreversion
Source: "{#Bin}\AvenRoute.exe"; DestDir: "{app}"; Flags: ignoreversion
Source: "{#Bin}\*.dll"; DestDir: "{app}"; Flags: ignoreversion
Source: "{#Bin}\avenroute.example.*"; DestDir: "{app}"; Flags: ignoreversion
Source: "{#Bin}\LICENSE"; DestDir: "{app}"; Flags: ignoreversion
Source: "{#Bin}\WINTUN-LICENSE.txt"; DestDir: "{app}"; Flags: ignoreversion
Source: "{#Bin}\WINDOWS-TUN.md"; DestDir: "{app}"; Flags: ignoreversion
Source: "{#Bin}\data\*"; DestDir: "{app}\data"; Flags: ignoreversion recursesubdirs createallsubdirs
Source: "..\README.md"; DestDir: "{app}"; Flags: ignoreversion
Source: "..\CHANGELOG.md"; DestDir: "{app}"; Flags: ignoreversion

[Icons]
Name: "{group}\{#MyAppName}"; Filename: "{app}\{#MyAppExeName}"; IconFilename: "{app}\{#MyAppExeName}"
Name: "{group}\{cm:UninstallProgram,{#MyAppName}}"; Filename: "{uninstallexe}"
Name: "{autodesktop}\{#MyAppName}"; Filename: "{app}\{#MyAppExeName}"; IconFilename: "{app}\{#MyAppExeName}"; Tasks: desktopicon

[Run]
Filename: "{app}\{#MyAppExeName}"; Description: "{cm:LaunchProgram,{#MyAppName}}"; Flags: nowait postinstall skipifsilent shellexec
