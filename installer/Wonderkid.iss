#ifndef StageRoot
  #error StageRoot must point to a verified Connector package
#endif
#ifndef OutputRoot
  #define OutputRoot "."
#endif
[Setup]
#ifdef SmokeTest
AppId={{3E2D25C1-5D16-4CEE-9271-F4604FB264E5}
CreateUninstallRegKey=no
#else
AppId={{451A299B-0D7A-4A61-A8C4-8434A3BA0301}
#endif
AppName=Wonderkid Connector
AppVersion=0.1.11
VersionInfoVersion=0.1.11.0
AppPublisher=Wonderkid Life
AppPublisherURL=https://wonderkid.life
AppSupportURL=https://wonderkid.life
DefaultDirName={localappdata}\Programs\Wonderkid
DefaultGroupName=Wonderkid
PrivilegesRequired=lowest
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
MinVersion=10.0
OutputDir={#OutputRoot}
#ifdef SmokeTest
OutputBaseFilename=WonderkidSetupSmoke
#else
OutputBaseFilename=WonderkidSetup
#endif
Compression=lzma2/normal
SolidCompression=yes
ArchiveExtraction=full
InfoBeforeFile=online-runtime-info.txt
WizardStyle=modern
WizardBackColor=#f4f5f3
WizardSizePercent=112,116
WizardImageFile=brand\wizard-life.bmp
WizardSmallImageFile=brand\wizard-wordmark.bmp
WizardImageStretch=yes
SetupIconFile=..\branding\wonderkid-v1\windows\wonderkid.ico
DisableProgramGroupPage=yes
AppMutex=Local\WonderkidConnector
CloseApplications=no
RestartApplications=no
UninstallDisplayName=Wonderkid Connector
UninstallDisplayIcon={app}\Wonderkid Connector.exe
SetupLogging=yes

[Languages]
Name: "english"; MessagesFile: "compiler:Default.isl"

[LangOptions]
DialogFontName=Segoe UI
DialogFontSize=10
TitleFontName=Segoe UI
TitleFontSize=25

[Messages]
WelcomeLabel1=Install Wonderkid Connector
WelcomeLabel2=Wonderkid Connector connects your web career to Football Life 27 on this computer.%n%nAfter setup, connect your account and choose your game folder.
FinishedHeadingLabel=Wonderkid Connector%nis ready
FinishedLabel=Open Connector to link your account and Football Life 27 folder. Continue your career at wonderkid.life.

[Types]
Name: "compact"; Description: "Core game connection"

[Components]
Name: "core"; Description: "Core game connection and required runtime"; Types: compact; Flags: fixed

[Files]
; Font stays private to the setup process; it is never installed system-wide.
Source: "brand\BarlowCondensed-ExtraBoldItalic.ttf"; Flags: dontcopy
Source: "{#StageRoot}\tools\connector\installer-maintenance.mjs"; DestDir: "{tmp}"; DestName: "connector-upgrade-check.mjs"; Flags: dontcopy
#include AddBackslash(OutputRoot) + "embedded-files.iss"
Source: "{#OutputRoot}\features-basic.json"; DestDir: "{app}"; DestName: "installed-features.json"; Flags: ignoreversion
Source: "{#StageRoot}\package-manifest.json"; DestDir: "{app}"; Flags: ignoreversion; AfterInstall: VerifyInstalledRuntime

#ifndef SmokeTest
[Tasks]
Name: "desktopicon"; Description: "Create a desktop shortcut"; Flags: unchecked
Name: "startup"; Description: "Start Connector when Windows starts"; Flags: unchecked

[Icons]
Name: "{group}\Wonderkid Connector"; Filename: "{app}\Wonderkid Connector.exe"
Name: "{autodesktop}\Wonderkid Connector"; Filename: "{app}\Wonderkid Connector.exe"; Tasks: desktopicon

[Registry]
Root: HKCU; Subkey: "Software\Classes\wonderkid"; ValueType: string; ValueData: "URL:Wonderkid Connector"; Flags: uninsdeletekey
Root: HKCU; Subkey: "Software\Classes\wonderkid"; ValueType: string; ValueName: "URL Protocol"; ValueData: ""
Root: HKCU; Subkey: "Software\Classes\wonderkid\shell\open\command"; ValueType: string; ValueData: """{app}\Wonderkid Connector.exe"" ""%1"""
Root: HKCU; Subkey: "Software\Microsoft\Windows\CurrentVersion\Run"; ValueType: string; ValueName: "WonderkidConnector"; ValueData: """{app}\Wonderkid Connector.exe"""; Flags: uninsdeletevalue; Tasks: startup

[Run]
Filename: "{app}\Wonderkid Connector.exe"; Description: "Open Wonderkid Connector"; Flags: nowait postinstall skipifsilent
#endif

[Code]
var
  BrandFontPath: String;
  BrandFontLoaded: Boolean;
  NotebookGap, NotebookBottom: Integer;

function AddFontResourceExW(FileName: String; Flags: Cardinal; Reserved: LongWord): Integer;
  external 'AddFontResourceExW@gdi32.dll stdcall';
function RemoveFontResourceExW(FileName: String; Flags: Cardinal; Reserved: LongWord): Boolean;
  external 'RemoveFontResourceExW@gdi32.dll stdcall';

procedure InitializeWizard();
begin
  ExtractTemporaryFile('BarlowCondensed-ExtraBoldItalic.ttf');
  BrandFontPath := ExpandConstant('{tmp}\BarlowCondensed-ExtraBoldItalic.ttf');
  BrandFontLoaded := AddFontResourceExW(BrandFontPath, $10, 0) > 0;
  WizardForm.Color := $00F3F5F4;
  WizardForm.MainPanel.Color := $00F3F5F4;
  WizardForm.PageNameLabel.Font.Color := $001B1815;
  WizardForm.PageDescriptionLabel.Font.Color := $00494B48;
  WizardForm.WelcomeLabel1.Font.Color := $001B1815;
  WizardForm.FinishedHeadingLabel.Font.Color := $001B1815;
  if BrandFontLoaded then begin
    WizardForm.WelcomeLabel1.Font.Name := 'Barlow Condensed ExtraBold';
    WizardForm.WelcomeLabel1.Font.Style := [fsItalic];
    WizardForm.WelcomeLabel1.Font.Size := 28;
    WizardForm.FinishedHeadingLabel.Font.Name := 'Barlow Condensed ExtraBold';
    WizardForm.FinishedHeadingLabel.Font.Style := [fsItalic];
    WizardForm.FinishedHeadingLabel.Font.Size := 28;
    WizardForm.PageNameLabel.Font.Name := 'Barlow Condensed ExtraBold';
    WizardForm.PageNameLabel.Font.Style := [fsItalic];
    WizardForm.PageNameLabel.Font.Size := 21;
  end;
  NotebookGap := WizardForm.InnerNotebook.Top - WizardForm.MainPanel.Height;
  NotebookBottom := WizardForm.InnerNotebook.Top + WizardForm.InnerNotebook.Height;
end;

procedure CurPageChanged(CurPageID: Integer);
var LeftEdge, TextWidth, BodyTop: Integer;
begin
  if CurPageID = wpWelcome then begin
    WizardForm.WelcomeLabel1.AdjustHeight;
    WizardForm.WelcomeLabel2.Top := WizardForm.WelcomeLabel1.Top + WizardForm.WelcomeLabel1.Height + ScaleY(8);
  end else if CurPageID = wpFinished then begin
    { Inno sizes the run list before our display font is measured. Keep its
      bottom margin and let Inno position the restart choices when needed. }
    with WizardForm do begin
      if YesRadio.Visible or NoRadio.Visible then Exit;
      FinishedHeadingLabel.Caption := Trim(FinishedHeadingLabel.Caption);
      FinishedHeadingLabel.AdjustHeight;
      FinishedLabel.Caption := Trim(FinishedLabel.Caption);
      FinishedLabel.Top := FinishedHeadingLabel.Top + FinishedHeadingLabel.Height + ScaleY(8);
      FinishedLabel.AdjustHeight;
      if RunList.Visible then begin
        BodyTop := FinishedLabel.Top + FinishedLabel.Height + ScaleY(12);
        IncTopDecHeight(RunList, BodyTop - RunList.Top);
      end;
    end;
  end else begin
    LeftEdge := WizardForm.InnerNotebook.Left;
    WizardForm.WizardSmallBitmapImage.SetBounds(WizardForm.MainPanel.Width - LeftEdge - ScaleX(130),
      ScaleY(19), ScaleX(130), ScaleY(18));
    TextWidth := WizardForm.WizardSmallBitmapImage.Left - LeftEdge - ScaleX(16);
    WizardForm.PageNameLabel.SetBounds(LeftEdge, ScaleY(10), TextWidth, ScaleY(26));
    WizardForm.PageNameLabel.WordWrap := True;
    WizardForm.PageNameLabel.AdjustHeight;
    WizardForm.PageDescriptionLabel.SetBounds(LeftEdge,
      WizardForm.PageNameLabel.Top + WizardForm.PageNameLabel.Height + ScaleY(3),
      WizardForm.MainPanel.Width - 2 * LeftEdge, ScaleY(16));
    WizardForm.PageDescriptionLabel.AdjustHeight;
    WizardForm.MainPanel.Height := WizardForm.PageDescriptionLabel.Top + WizardForm.PageDescriptionLabel.Height + ScaleY(12);
    WizardForm.Bevel1.Top := WizardForm.MainPanel.Height;
    BodyTop := WizardForm.MainPanel.Height + NotebookGap;
    WizardForm.InnerNotebook.SetBounds(LeftEdge, BodyTop, WizardForm.InnerNotebook.Width, NotebookBottom - BodyTop);
  end;
end;

procedure DeinitializeSetup();
begin
  if BrandFontLoaded then RemoveFontResourceExW(BrandFontPath, $10, 0);
end;

procedure VerifyInstalledRuntime();
var Code: Integer;
begin
  if not Exec(ExpandConstant('{app}\runtime\node\node.exe'),
    '"' + ExpandConstant('{app}\tools\connector\verify-installed-package.mjs') + '" --complete-upgrade',
    ExpandConstant('{app}'), SW_HIDE, ewWaitUntilTerminated, Code) then
    RaiseException('The setup files could not be verified. Installation did not complete.');
  if Code <> 0 then
    RaiseException('Setup files are missing or changed. Installation did not complete; try again.');
end;

function CheckSafeToChange(Uninstalling: Boolean): Boolean;
var Code: Integer; NodePath, ScriptPath, Params: String;
begin
  Result := True;
#ifndef SmokeTest
  NodePath := ExpandConstant('{app}\runtime\node\node.exe');
  if FileExists(NodePath) then begin
    if Uninstalling then ScriptPath := ExpandConstant('{app}\tools\connector\installer-maintenance.mjs')
    else begin
      ExtractTemporaryFile('connector-upgrade-check.mjs');
      ScriptPath := ExpandConstant('{tmp}\connector-upgrade-check.mjs');
    end;
    Params := '"' + ScriptPath + '"';
    if Uninstalling then Params := Params + ' --uninstall';
    Result := Exec(NodePath, Params, ExpandConstant('{app}'), SW_HIDE, ewWaitUntilTerminated, Code) and (Code = 0);
  end;
#endif
end;

function PrepareToInstall(var NeedsRestart: Boolean): String;
begin
  Result := '';
  if not CheckSafeToChange(False) then Result := 'Close Football Life and Connector before updating. Setup preserves pending match data.';
end;

function InitializeUninstall(): Boolean;
begin
  Result := CheckSafeToChange(True);
  if not Result then MsgBox('Cannot uninstall while a game is active or a result is pending. Sync the result and close the game first.', mbError, MB_OK);
end;

// User data, career backups, DPAPI credentials and result evidence are deliberately
// outside {app}. No recursive game-directory or user-data uninstall deletion.
