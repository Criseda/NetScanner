; Inno Setup script for the NetScanner desktop app.
; Built by Scripts/build-release.ps1, which passes:
;   /DAppVersion=1.0.0  /DSourceDir=<self-contained publish folder>  /DOutputDir=<artifacts>
;
; Per-user install (no admin prompt) into %LOCALAPPDATA%\Programs\NetScanner,
; with a Start menu entry and an uninstaller in Settings > Apps. The app is
; published self-contained (.NET + Windows App SDK), so there are no
; prerequisites to install.
;
; One page, then Install: no folder, license or confirmation pages (the GPL
; asks for no acceptance; its text is installed with the app). /DIR= and
; /ALLUSERS on the command line still choose where and for whom.
; Needs Inno Setup 6.6 or later.

#ifndef AppVersion
  #error Pass /DAppVersion=x.y.z (see Scripts/build-release.ps1)
#endif
#ifndef SourceDir
  #error Pass /DSourceDir=<publish folder> (see Scripts/build-release.ps1)
#endif
#ifndef OutputDir
  #define OutputDir "..\artifacts"
#endif

#define AppName "NetScanner"
#define AppExe "NetScannerDesktop.exe"
#define AppUrl "https://github.com/Criseda/NetScanner"

[Setup]
; Never change AppId: it is how upgrades find the existing install.
AppId={{1EBB780C-4C78-4EB4-AABA-B2A6228307E6}
AppName={#AppName}
AppVersion={#AppVersion}
AppVerName={#AppName} {#AppVersion}
AppPublisher=Criseda
AppPublisherURL={#AppUrl}
AppSupportURL={#AppUrl}/issues
AppUpdatesURL={#AppUrl}/releases
DefaultDirName={localappdata}\Programs\{#AppName}
DefaultGroupName={#AppName}
DisableProgramGroupPage=yes
PrivilegesRequired=lowest
PrivilegesRequiredOverridesAllowed=commandline
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
MinVersion=10.0.17763
SetupIconFile=..\NetScannerDesktop\Assets\AppIcon.ico
UninstallDisplayIcon={app}\{#AppExe}
UninstallDisplayName={#AppName}
; Windows 11 look, in the system's light or dark.
WizardStyle=modern dynamic windows11
; The app's icon in place of Inno's own pictures: beside the last page's
; text, at its own size, and in the corner of the first.
WizardImageFile=..\NetScannerDesktop (Package)\Images\Square44x44Logo.scale-200.png
WizardImageFileDynamicDark=..\NetScannerDesktop (Package)\Images\Square44x44Logo.scale-200.png
WizardImageStretch=no
WizardSmallImageFile=..\NetScannerDesktop (Package)\Images\Square150x150Logo.scale-200.png
WizardSmallImageFileDynamicDark=..\NetScannerDesktop (Package)\Images\Square150x150Logo.scale-200.png
; Upgrades go to the folder of the earlier install.
DisableDirPage=yes
DisableReadyPage=yes
Compression=lzma2/max
SolidCompression=yes
OutputDir={#OutputDir}
OutputBaseFilename=NetScanner-Setup-{#AppVersion}-x64
VersionInfoVersion={#AppVersion}
VersionInfoProductName={#AppName}
; Close a running NetScanner before replacing its files on upgrade.
CloseApplications=yes
RestartApplications=no

[Languages]
Name: "english"; MessagesFile: "compiler:Default.isl"

[Messages]
; The one page before installing is Inno's page of tasks: say what it is for.
WizardSelectTasks=Install NetScanner
SelectTasksDesc=It only takes a few seconds.
SelectTasksLabel2=Choose any shortcuts you want, then click Install.

[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; GroupDescription: "{cm:AdditionalIcons}"; Flags: unchecked

[InstallDelete]
; Upgrades replace the whole app folder, so files dropped by a newer
; build never linger next to the new ones. Only in NetScanner's own
; folder: the user chooses where to install, and may choose one that holds
; other files.
Type: filesandordirs; Name: "{app}\*"; Check: IsNetScannerFolder
; Engines self-installed by app versions before 1.2. The app now only runs
; the ns.exe it ships with.
Type: filesandordirs; Name: "{localappdata}\NetScanner\Tools"

[Files]
Source: "{#SourceDir}\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs
Source: "..\LICENSE.txt"; DestDir: "{app}"; Flags: ignoreversion

[Icons]
Name: "{autoprograms}\{#AppName}"; Filename: "{app}\{#AppExe}"
Name: "{autodesktop}\{#AppName}"; Filename: "{app}\{#AppExe}"; Tasks: desktopicon

[Run]
Filename: "{app}\{#AppExe}"; Description: "{cm:LaunchProgram,{#AppName}}"; Flags: nowait postinstall skipifsilent

; Settings and scan history live in
; %LOCALAPPDATA%\NetScanner and are kept on uninstall, like most apps.

[Code]
const
  UninstallKey = 'Software\Microsoft\Windows\CurrentVersion\Uninstall\{1EBB780C-4C78-4EB4-AABA-B2A6228307E6}_is1';

// An earlier install for all users is upgraded as one: setup starts again as
// administrator, rather than put a second copy next to it for this user.
function InitializeSetup: Boolean;
var
  Code: Integer;
begin
  Result := True;
  if not IsAdminInstallMode and RegKeyExists(HKLM64, UninstallKey)
    and not RegKeyExists(HKCU, UninstallKey) then
    Result := not ShellExec('', ExpandConstant('{srcexe}'), '/ALLUSERS ' + GetCmdTail, '', SW_SHOW, ewNoWait, Code);
end;

// With no confirmation page, the button on the last page is the one that
// installs, and Inno still calls it Next.
procedure CurPageChanged(CurPageID: Integer);
begin
  if CurPageID = wpSelectTasks then
    WizardForm.NextButton.Caption := SetupMessage(msgButtonInstall);
end;

// True when the folder holds an earlier NetScanner and is named for it, so
// emptying it cannot take anything else along.
function IsNetScannerFolder: Boolean;
begin
  Result := (CompareText(ExtractFileName(RemoveBackslashUnlessRoot(ExpandConstant('{app}'))), '{#AppName}') = 0)
    and FileExists(ExpandConstant('{app}\{#AppExe}'));
end;
