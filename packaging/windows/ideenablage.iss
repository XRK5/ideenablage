; Installer für Windows (Inno Setup 6). Baut GitHub Actions, siehe .github/workflows/build.yml:
;   iscc /DAppVersion=1.14.0 /DSourceDir=<Ordner mit ideenablage.exe> packaging\windows\ideenablage.iss
; Installiert nur für den angemeldeten Benutzer (keine Administratorrechte nötig).
; Update aus der App: läuft mit /SILENT /FORCECLOSEAPPLICATIONS /RESTARTAPP=1 und startet die App danach neu
; (siehe lib/updater.dart). Lief der Mini-Kalender, startet er nach jedem Update wieder.

#ifndef AppVersion
  #define AppVersion "0.0.0"
#endif
#ifndef SourceDir
  #define SourceDir "..\..\build\windows\x64\runner\Release"
#endif

[Setup]
; Feste Kennung: Updates ersetzen die alte Version, statt eine zweite zu installieren. Nie ändern.
AppId={{8F3D6C2A-5B1E-4A7F-9C3D-2E6B8A4F1D07}
AppName=Ideenablage
AppVersion={#AppVersion}
AppVerName=Ideenablage {#AppVersion}
AppPublisher=Ideenablage
AppPublisherURL=https://github.com/XRK5/ideenablage
AppSupportURL=https://github.com/XRK5/ideenablage/issues
DefaultDirName={autopf}\Ideenablage
DefaultGroupName=Ideenablage
DisableProgramGroupPage=yes
PrivilegesRequired=lowest
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
OutputDir=..\..\dist
OutputBaseFilename=Ideenablage-Setup
SetupIconFile=..\..\windows\runner\resources\app_icon.ico
UninstallDisplayIcon={app}\ideenablage.exe
LicenseFile=..\..\LICENSE
Compression=lzma2
SolidCompression=yes
WizardStyle=modern
; Läuft die App noch, bietet das Setup an, sie zu schließen.
CloseApplications=yes
RestartApplications=no

[Languages]
Name: "de"; MessagesFile: "compiler:Languages\German.isl"
Name: "en"; MessagesFile: "compiler:Default.isl"

[CustomMessages]
de.MiniCalendar=Ideenablage Mini-Kalender
en.MiniCalendar=Ideenablage mini calendar
de.DesktopIcon=Verknüpfung auf dem Desktop
en.DesktopIcon=Desktop shortcut

[Tasks]
Name: "desktopicon"; Description: "{cm:DesktopIcon}"; Flags: unchecked

[Files]
Source: "{#SourceDir}\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{autoprograms}\Ideenablage"; Filename: "{app}\ideenablage.exe"; AppUserModelID: "Ideenablage.Ideenablage"
Name: "{autoprograms}\{cm:MiniCalendar}"; Filename: "{app}\ideenablage.exe"; Parameters: "--widget"
Name: "{autodesktop}\Ideenablage"; Filename: "{app}\ideenablage.exe"; Tasks: desktopicon

[Run]
Filename: "{app}\ideenablage.exe"; Description: "{cm:LaunchProgram,Ideenablage}"; Flags: nowait postinstall skipifsilent
Filename: "{app}\ideenablage.exe"; Flags: nowait; Check: RestartApp
Filename: "{app}\ideenablage.exe"; Parameters: "--widget"; Flags: nowait; Check: RestartMiniCalendar

[UninstallRun]
; Mini-Kalender und App beenden, damit sich alle Dateien löschen lassen.
Filename: "{sys}\taskkill.exe"; Parameters: "/F /IM ideenablage.exe"; Flags: runhidden; RunOnceId: "StopApp"

[Registry]
; Autostart des Mini-Kalenders entfernen (die Einstellung legt ihn in der App an). Die Daten im Ordner
; „Ideenablage“ im Benutzerordner bleiben erhalten.
Root: HKCU; Subkey: "Software\Microsoft\Windows\CurrentVersion\Run"; ValueType: none; ValueName: "Ideenablage Mini-Kalender"; Flags: uninsdeletevalue dontcreatekey

[Code]
var
  MiniWasRunning: Boolean;

function InitializeSetup(): Boolean;
begin
  // Vor dem Schließen merken, ob der Mini-Kalender offen war (Fensterklasse aus windows/runner/main.cpp).
  MiniWasRunning := FindWindowByClassName('IDEENABLAGE_MINIKALENDER') <> 0;
  Result := True;
end;

function RestartApp(): Boolean;
begin
  Result := ExpandConstant('{param:RESTARTAPP|0}') = '1';
end;

function RestartMiniCalendar(): Boolean;
begin
  Result := MiniWasRunning;
end;
