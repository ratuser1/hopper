; Build with Build-WindowsInstaller.ps1. The input is the checked portable ZIP.
[Setup]
AppId=io.github.ratuser1.hopper
AppName=Hopper
AppVersion={#HopperVersion}
AppPublisher=ratuser1
AppPublisherURL=https://github.com/ratuser1/hopper
AppUpdatesURL=https://github.com/ratuser1/hopper/releases
VersionInfoVersion={#HopperVersion}.0
UninstallDisplayName=Hopper
UninstallDisplayIcon={app}\hopper.exe
DefaultDirName={localappdata}\Programs\Hopper
PrivilegesRequired=lowest
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
DisableProgramGroupPage=yes
DisableDirPage=yes
DisableWelcomePage=no
UsePreviousLanguage=yes
SetupIconFile=..\..\windows\runner\resources\app_icon.ico
OutputBaseFilename=Hopper-Windows-x64-Setup
OutputDir=..\..\build\dist
Compression=lzma2/fast
SolidCompression=yes
WizardStyle=modern
CloseApplications=no
RestartApplications=no

[Languages]
Name: "ru"; MessagesFile: "compiler:Languages\Russian.isl"
Name: "en"; MessagesFile: "compiler:Default.isl"

[Files]
Source: "{#HopperPayload}\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{userprograms}\Hopper"; Filename: "{app}\hopper.exe"; WorkingDir: "{app}"; Comment: "Hopper"

[Run]
Filename: "{app}\hopper.exe"; Description: "{cm:LaunchProgram,Hopper}"; WorkingDir: "{app}"; Flags: nowait postinstall skipifsilent

[CustomMessages]
ru.CloseHopper=Завершите Hopper через «Выйти» в трее и повторите установку.
en.CloseHopper=Exit Hopper from its tray menu and try again.
ru.NewerHopper=Уже установлена более новая версия Hopper.
en.NewerHopper=A newer version of Hopper is already installed.

[Code]
const
  RunKey = 'Software\Microsoft\Windows\CurrentVersion\Run';
  TraySuffix = '\hopper.exe" --tray';

function PrepareToInstall(var NeedsRestart: Boolean): String;
var
  Exe: String;
  OldMS, OldLS, NewMS, NewLS: Cardinal;
begin
  Result := '';
  Exe := ExpandConstant('{app}\hopper.exe');
  if not FileExists(Exe) then exit;
  if GetVersionNumbers(Exe, OldMS, OldLS) and
      GetVersionNumbers(ExpandConstant('{srcexe}'), NewMS, NewLS) and
      ((OldMS > NewMS) or ((OldMS = NewMS) and (OldLS shr 16 > NewLS shr 16))) then
    Result := CustomMessage('NewerHopper')
  else if CheckForMutexes('Local\HopperSingleInstance') then
    Result := CustomMessage('CloseHopper');
end;

function InitializeUninstall(): Boolean;
begin
  Result := not CheckForMutexes('Local\HopperSingleInstance');
  if not Result then
    SuppressibleMsgBox(CustomMessage('CloseHopper'), mbInformation, MB_OK, IDOK);
end;

function StartupCommand(): String;
begin
  Result := '"' + ExpandConstant('{app}\hopper.exe') + '" --tray';
end;

procedure CurStepChanged(Step: TSetupStep);
var
  Old: String;
begin
  // Only migrate an existing Hopper autostart entry.
  if (Step = ssPostInstall) and RegQueryStringValue(HKCU, RunKey, 'Hopper', Old) and
      (CompareText(Copy(Old, Length(Old) - Length(TraySuffix) + 1,
        Length(TraySuffix)), TraySuffix) = 0) then
    RegWriteStringValue(HKCU, RunKey, 'Hopper', StartupCommand());
end;

procedure CurUninstallStepChanged(Step: TUninstallStep);
var
  Old: String;
begin
  if (Step = usUninstall) and RegQueryStringValue(HKCU, RunKey, 'Hopper', Old) and
      (CompareText(Old, StartupCommand()) = 0) then
    RegDeleteValue(HKCU, RunKey, 'Hopper');
end;
