#define Version "0.7.6"
[Setup]
AppId={{5A17F354-44D3-4F9F-B115-C4599719BB56}
AppName=Kazenlo
AppVersion={#Version}
VersionInfoVersion={#Version}.0
AppPublisher=Kazenlo
DefaultDirName={autopf}\Kazenlo Desktop
DefaultGroupName=Kazenlo
DisableProgramGroupPage=yes
PrivilegesRequired=admin
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
OutputBaseFilename=Kazenlo-{#Version}-windows-x64-setup
SetupIconFile=..\windows\runner\resources\app_icon.ico
UninstallDisplayIcon={app}\Kazenlo.exe
Compression=lzma2
SolidCompression=yes
WizardStyle=modern
CloseApplications=yes
CloseApplicationsFilter=Kazenlo.exe,kazenlo-desktop.exe,AvenRoute.exe,wintun.dll
UsePreviousAppDir=yes
RestartApplications=no
ShowLanguageDialog=no
[Languages]
Name: "chinesesimplified"; MessagesFile: "..\installer\ChineseSimplified.isl"
[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; GroupDescription: "{cm:AdditionalIcons}"
[InstallDelete]
; Reuse the Inno-registered directory. Only remove the retired executable
; and its exact shortcut names. Never recursively delete user directories.
Type: files; Name: "{app}\kazenlo-desktop.exe"
Type: files; Name: "{autoprograms}\Kazenlo Rust\Kazenlo Rust.lnk"
Type: files; Name: "{autodesktop}\Kazenlo Rust.lnk"
Type: dirifempty; Name: "{autoprograms}\Kazenlo Rust"
[Files]
Source: "{#Bin}\Kazenlo.exe"; DestDir: "{app}"; Flags: ignoreversion
Source: "{#Bin}\AvenRoute.exe"; DestDir: "{app}"; Flags: ignoreversion
Source: "{#Bin}\wintun.dll"; DestDir: "{app}"; Flags: ignoreversion
Source: "{#Bin}\vcruntime140.dll"; DestDir: "{app}"; Flags: ignoreversion
Source: "{#Bin}\vcruntime140_1.dll"; DestDir: "{app}"; Flags: ignoreversion
Source: "{#Bin}\*.md"; DestDir: "{app}"; Flags: ignoreversion
Source: "{#Bin}\LICENSE"; DestDir: "{app}"; Flags: ignoreversion
Source: "{#Bin}\WINTUN-LICENSE.txt"; DestDir: "{app}"; Flags: ignoreversion
[Icons]
Name: "{group}\Kazenlo"; Filename: "{app}\Kazenlo.exe"
Name: "{autodesktop}\Kazenlo"; Filename: "{app}\Kazenlo.exe"; Tasks: desktopicon
[Run]
Filename: "{app}\Kazenlo.exe"; Description: "启动 Kazenlo"; Flags: nowait postinstall skipifsilent runasoriginaluser unchecked

[Code]
function CheckLocks(Dir: String): String;
var
  Files: array[0..3] of String;
  I: Integer;
  H: TFileStream;
  F: String;
begin
  Files[0] := 'Kazenlo.exe';
  Files[1] := 'AvenRoute.exe';
  Files[2] := 'wintun.dll';
  Files[3] := 'kazenlo-desktop.exe';
  Result := '';
  for I := 0 to 3 do begin
    F := AddBackslash(Dir) + Files[I];
    if FileExists(F) then begin
      try
        H := TFileStream.Create(F, fmOpenReadWrite or fmShareExclusive);
        H.Free;
      except
        Result := '文件正在使用或不可写。请从托盘选择“停止内核并退出”，再重试。 文件：' + Files[I];
        exit;
      end;

    end;
  end;
end;

function PrepareToInstall(var NeedsRestart: Boolean): String;
begin
  Result := CheckLocks(ExpandConstant('{app}'));
  if Result = '' then
    Result := CheckLocks(ExpandConstant('{autopf}\Kazenlo Rust'));
  if (Result = '') and FileExists(ExpandConstant('{app}\flutter_windows.dll')) then
    Result := '此目录已有 Flutter 版，请选择独立的安装目录。';
end;
