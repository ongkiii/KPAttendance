#ifndef MyAppVersion
  #define MyAppVersion "1.1.11"
#endif
#ifndef MyPublishDir
  #define MyPublishDir "..\..\build\win-x64-publish"
#endif
#ifndef MyOutputDir
  #define MyOutputDir "..\..\build"
#endif
#ifndef MyOutputBaseFilename
  #define MyOutputBaseFilename "KPAttendance-v" + MyAppVersion + "-Windows-Setup"
#endif

[Setup]
AppId={{7D84B2A9-5A2F-4F5E-8B31-9E12C4A88F10}
AppName=KP Attendance
AppVersion={#MyAppVersion}
AppVerName=KP Attendance v{#MyAppVersion}
AppPublisher=ongkiii
AppPublisherURL=https://github.com/ongkiii/KPAttendance
AppSupportURL=https://github.com/ongkiii/KPAttendance/issues
AppUpdatesURL=https://github.com/ongkiii/KPAttendance/releases
DefaultDirName={localappdata}\Programs\KP Attendance
DefaultGroupName=KP Attendance
DisableProgramGroupPage=yes
PrivilegesRequired=lowest
PrivilegesRequiredOverridesAllowed=dialog
OutputDir={#MyOutputDir}
OutputBaseFilename={#MyOutputBaseFilename}
SetupIconFile=..\src\KPAttendance.Windows\Assets\app.ico
UninstallDisplayIcon={app}\KPAttendance.exe
Compression=lzma2/max
SolidCompression=yes
WizardStyle=modern
#if VER >= 0x06030000
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
#else
ArchitecturesAllowed=x64
ArchitecturesInstallIn64BitMode=x64
#endif
CloseApplications=force
CloseApplicationsFilter=KPAttendance.exe
RestartApplications=yes

[Languages]
Name: "english"; MessagesFile: "compiler:Default.isl"

[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; GroupDescription: "{cm:AdditionalIcons}"
Name: "autostart"; Description: "Launch KP Attendance in background when signing in to Windows"; GroupDescription: "Startup options:"; Flags: unchecked

[Files]
Source: "{#MyPublishDir}\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{autostartmenu}\KP Attendance"; Filename: "{app}\KPAttendance.exe"; WorkingDir: "{app}"; AppUserModelID: "com.angkit.KPAttendance"
Name: "{autodesktop}\KP Attendance"; Filename: "{app}\KPAttendance.exe"; WorkingDir: "{app}"; AppUserModelID: "com.angkit.KPAttendance"; Tasks: desktopicon

[Registry]
Root: HKCU; Subkey: "Software\Microsoft\Windows\CurrentVersion\Run"; ValueType: string; ValueName: "KPAttendance"; ValueData: """{app}\KPAttendance.exe"" --background"; Flags: uninsdeletevalue; Tasks: autostart

[Run]
Filename: "{app}\KPAttendance.exe"; Description: "{cm:LaunchProgram,KP Attendance}"; Flags: nowait postinstall skipifsilent
