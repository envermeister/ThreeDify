; packaging/windows/package.ps1 tarafından çalıştırılır.
[Setup]
AppId={{36428634-310B-4F79-8F56-6A845C4AC9B6}
AppName=ThreeDify
AppVersion={#Version}
AppPublisher=Enver Anil Karakoc
AppPublisherURL=https://github.com/envermeister/ThreeDify
DefaultDirName={autopf}\ThreeDify
DefaultGroupName=ThreeDify
DisableProgramGroupPage=yes
PrivilegesRequired=lowest
PrivilegesRequiredOverridesAllowed=dialog commandline
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
OutputBaseFilename=threedify-windows-x64-setup
SetupIconFile=..\..\windows\runner\resources\app_icon.ico
UninstallDisplayIcon={app}\threedify.exe
Compression=lzma2
SolidCompression=yes
WizardStyle=modern

[Tasks]
Name: desktopicon; Description: "{cm:CreateDesktopIcon}"; Flags: unchecked

[Files]
Source: "{#Bundle}\*"; DestDir: "{app}"; Flags: recursesubdirs ignoreversion

[Icons]
Name: "{group}\ThreeDify"; Filename: "{app}\threedify.exe"
Name: "{autodesktop}\ThreeDify"; Filename: "{app}\threedify.exe"; Tasks: desktopicon

[Run]
Filename: "{app}\threedify.exe"; Description: "{cm:LaunchProgram,ThreeDify}"; Flags: nowait postinstall skipifsilent
