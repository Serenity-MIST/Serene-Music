; Serene Music for Windows. Installs for the current user only, so Windows never
; asks for an administrator. Built by .github/workflows/windows-build.yml:
;   ISCC.exe /DAppVersion=1.2.0 app\windows\installer.iss
#ifndef AppVersion
  #error Pass the version: /DAppVersion=x.y.z
#endif

[Setup]
; Never change AppId: it is how an update finds the installed app.
AppId={{6E0B6E57-6C0B-4B5F-9A0C-5E4E1D7B2A11}
AppName=Serene Music
AppVersion={#AppVersion}
AppVerName=Serene Music {#AppVersion}
AppPublisher=Serenity-MIST
AppPublisherURL=https://github.com/Serenity-MIST/Serene-Music
AppSupportURL=https://github.com/Serenity-MIST/Serene-Music/issues
DefaultDirName={localappdata}\Programs\Serene Music
DisableDirPage=yes
DisableProgramGroupPage=yes
DisableReadyPage=yes
PrivilegesRequired=lowest
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
MinVersion=10.0.17763
OutputDir=..\..\dist
OutputBaseFilename=SereneMusic-{#AppVersion}-windows-setup
SetupIconFile=runner\resources\app_icon.ico
UninstallDisplayIcon={app}\SereneMusic.exe
UninstallDisplayName=Serene Music
WizardStyle=modern
Compression=lzma2/max
SolidCompression=yes
CloseApplications=yes
RestartApplications=no

[Tasks]
Name: desktopicon; Description: "Put Serene Music on the desktop"; Flags: unchecked

[InstallDelete]
; Files an older version had and this one doesn't. The library is not in here.
Type: filesandordirs; Name: "{app}\data"

[Files]
Source: "..\build\windows\x64\runner\Release\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{userprograms}\Serene Music"; Filename: "{app}\SereneMusic.exe"
; For when Serene itself won't open.
Name: "{userprograms}\Send Serene log"; Filename: "{app}\SereneMusic.exe"; Parameters: "--send-log"
Name: "{userdesktop}\Serene Music"; Filename: "{app}\SereneMusic.exe"; Tasks: desktopicon

[Registry]
; serene:// links bring you back to the app after signing in.
Root: HKCU; Subkey: "Software\Classes\serene"; ValueType: string; ValueData: "URL:Serene Music"; Flags: uninsdeletekey
Root: HKCU; Subkey: "Software\Classes\serene"; ValueType: string; ValueName: "URL Protocol"; ValueData: ""
Root: HKCU; Subkey: "Software\Classes\serene\DefaultIcon"; ValueType: string; ValueData: "{app}\SereneMusic.exe,0"
Root: HKCU; Subkey: "Software\Classes\serene\shell\open\command"; ValueType: string; ValueData: """{app}\SereneMusic.exe"" ""%1"""

; "Open when the PC starts" (written by Serene itself) goes when Serene goes.
Root: HKCU; Subkey: "Software\Microsoft\Windows\CurrentVersion\Run"; ValueType: none; ValueName: "SereneMusic"; Flags: uninsdeletevalue

[Run]
Filename: "{app}\SereneMusic.exe"; Description: "Open Serene Music"; Flags: nowait postinstall skipifsilent
; An update from inside the app: /UPDATE=1 (Restart to update) opens Serene again,
; /UPDATE=2 (Serene was closed) doesn't.
Filename: "{app}\SereneMusic.exe"; Flags: nowait; Check: IsUpdate

[Code]
var
  Installed: Boolean;

function IsUpdate: Boolean;
begin
  Result := ExpandConstant('{param:UPDATE|0}') = '1';
end;

{ Serene starts the update and then closes: wait for that (15 seconds at most),
  so none of its files are in use. The name is in runner/serene_native.cpp. }
function InitializeSetup: Boolean;
var
  I: Integer;
begin
  if ExpandConstant('{param:UPDATE|0}') <> '0' then
    for I := 1 to 150 do
    begin
      if not CheckForMutexes('SereneMusicSingleInstance') then Break;
      Sleep(100);
    end;
  Result := True;
end;

procedure CurStepChanged(CurStep: TSetupStep);
begin
  if CurStep = ssPostInstall then Installed := True;
end;

{ An update that failed must not leave the person without their music. }
procedure DeinitializeSetup;
var
  Exe: String;
  Code: Integer;
begin
  Exe := ExpandConstant('{localappdata}\Programs\Serene Music\SereneMusic.exe');
  if IsUpdate and not Installed and FileExists(Exe) then
    Exec(Exe, '', '', SW_SHOWNORMAL, ewNoWait, Code);
end;
