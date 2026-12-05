unit U_Npp_PreviewHTML;

{$ifdef FPC}
  {$unitpath common}
{$endif}

////////////////////////////////////////////////////////////////////////////////////////////////////
{$WARN SYMBOL_PLATFORM OFF}
interface

uses
{$ifdef FPC}
  Interfaces,
  LCLIntf,
  LCLType,
  Forms,
{$endif}
  SysUtils, Windows, Utf8IniFiles,
  customstreams,
  NppForms,
  NppPlugin,
  F_About, F_wvPreview, F_iePreview;

const
  SCLEX_HTML  = 4;
  SCLEX_XML   = 5;
  SECTION_CSS = 'Style';
  SECTION_JS  = 'JavaScript';
  VAL_FNAME   = 'Filename';
  VAL_EXT     = 'Extension';
  VAL_EXT_ANY = '*';
  DEFAULT_STYLE_SHEET      = 'style-v202609.css';
  DEFAULT_DARK_STYLE_SHEET = 'style-dark-v202609.css';

type
  TNppPluginPreviewHTML = class(TNppPlugin)
  private
    FPreviewForm: TNppForm;
    FSettingsDir, FStaticAssetsDir, FExtAssetsDir: nppString;
    FCanUseWebView2: Boolean;
    function Caption: nppString;
    function UserAgentString: nppstring;
    function IsWebView2Installed: Boolean;
    function DocumentFileType: TNppLang;
    function TryCast<TForm: TNppForm>(out AForm: TForm): Boolean;
    procedure AddFuncSeparator;
    procedure SetMenuItemState(const Id: Integer; Disable: Boolean);
    procedure CommandSetIEVersion(const BrowserEmulation: Integer);
  public
    constructor Create;

    procedure SetInfo(NppData: TNppData); override;

    procedure CommandShowPreviewInIE;
    procedure CommandShowPreviewInWebView2;
    procedure CommandOpenFile(const Filename: nppString; Open: Boolean = True);
    procedure CommandShowAbout;

    procedure BeNotified(sn: PSciNotification); override;
    procedure DoNppnToolbarModification; override;
    procedure DoNppnFileClosed(const BufferID: NativeUInt); override;
    procedure DoNppnBufferActivated(const BufferID: NativeUInt); override;
    procedure DoModified(const hwnd: HWND; const modificationType: Integer); override;
    procedure DoNppnShutdown; override;

    function  GetAssetPath(const Name: string; const Mime: string = '.css'): WideString;
    function  GetSettings(const Name: WideString = 'Settings.ini'): TUtf8IniFile;

    property FileType: TNppLang read DocumentFileType;
    property UsingMsEdge: Boolean read FCanUseWebView2;
    property ConfigDir: nppString read FSettingsDir;
    property AssetDir: nppString read FStaticAssetsDir;
    property ExtAssetDir: nppString read FExtAssetsDir;
  end {TNppPluginPreviewHTML};

procedure _FuncShowPreview; cdecl;
procedure _FuncOpenSettings; cdecl;
procedure _FuncOpenFilters; cdecl;
procedure _FuncOpenDefaultStyleSheet; cdecl;
procedure _FuncOpenUserScript; cdecl;
procedure _FuncShowAbout; cdecl;



var
  Npp: TNppPluginPreviewHTML;
  ContentStream: TUnicodeStream;

////////////////////////////////////////////////////////////////////////////////////////////////////
implementation
uses
  Classes,
  Registry,
  Graphics,
{$ifndef FPC}
  Imaging.pngimage,
  System.IOUtils,
{$endif}
  WebBrowser,
  uWVLoader,
  uWVTypeLibrary,
  ModulePath,
  VersionInfo,
  Debug;

const
  ncDlgId = 0;

var
  StyleDlgId, ScriptDlgId: Integer;

{$ifdef FPC}
type
  TPngImage = TPortableNetworkGraphic;
var
  FauxModalTimerID: UIntPtr;
{$else}
var
  ToolbarBmp: TBitMap;
{$endif}

{ ------------------------------------------------------------------------------------------------ }
procedure _FuncOpenSettings; cdecl;
begin
  Npp.CommandOpenFile('Settings.ini');
end;
{ ------------------------------------------------------------------------------------------------ }
procedure _FuncOpenFilters; cdecl;
begin
  Npp.CommandOpenFile('Filters.ini');
end;
{ ------------------------------------------------------------------------------------------------ }
procedure _FuncOpenDefaultStyleSheet; cdecl;
var
  Fname: string;
begin
  with Npp.GetSettings() do begin
    Fname := Trim(ReadString(SECTION_CSS, VAL_FNAME, String.Empty));
    Free;
  end;
  if (Fname <> String.Empty) then
    Npp.DoOpen(Npp.GetAssetPath(Fname))
  else begin
    if Npp.IsDarkModeEnabled then
      Npp.DoOpen(Npp.GetAssetPath(DEFAULT_DARK_STYLE_SHEET))
    else
      Npp.DoOpen(Npp.GetAssetPath(DEFAULT_STYLE_SHEET));
  end
end;
{ ------------------------------------------------------------------------------------------------ }
procedure _FuncOpenUserScript; cdecl;
var
  Fname: string;
begin
  with Npp.GetSettings() do begin
    Fname := Trim(ReadString(SECTION_JS, VAL_FNAME, String.Empty));
    Free;
  end;
  if (Fname <> String.Empty) then
    Npp.DoOpen(Npp.GetAssetPath(Fname, '.js'));
end;
{ ------------------------------------------------------------------------------------------------ }
procedure _FuncShowAbout; cdecl;
begin
  Npp.CommandShowAbout;
end;
{ ------------------------------------------------------------------------------------------------ }
procedure _FuncShowPreview; cdecl;
begin
  if Npp.UsingMsEdge then
    Npp.CommandShowPreviewInWebView2
  else
    Npp.CommandShowPreviewInIE;
end;
{ ------------------------------------------------------------------------------------------------ }
procedure _FuncSetIE7; cdecl;
begin
  Npp.CommandSetIEVersion(7000);
end;
{ ------------------------------------------------------------------------------------------------ }
procedure _FuncSetIE8; cdecl;
begin
  { Webpages are displayed in IE8 Standards mode, regardless of the declared !DOCTYPE directive.
    Failing to declare a !DOCTYPE directive causes the page to load in Quirks. }
  Npp.CommandSetIEVersion(8888);
end;
{ ------------------------------------------------------------------------------------------------ }
procedure _FuncSetIE9; cdecl;
begin
  { Webpages are displayed in IE9 Standards mode, regardless of the declared !DOCTYPE directive. }
  Npp.CommandSetIEVersion(9999);
end;
{ ------------------------------------------------------------------------------------------------ }
procedure _FuncSetIE10; cdecl;
begin
  { Webpages are displayed in IE10 Standards mode, regardless of the !DOCTYPE directive. }
  Npp.CommandSetIEVersion(10001);
end;
{ ------------------------------------------------------------------------------------------------ }
procedure _FuncSetIE11; cdecl;
begin
  { Webpages are displayed in IE11 edge mode, regardless of the declared !DOCTYPE directive. }
  Npp.CommandSetIEVersion(11001);
end;


{ ================================================================================================ }
{ TNppPluginPreviewHTML }

{ ------------------------------------------------------------------------------------------------ }
constructor TNppPluginPreviewHTML.Create;
begin
  inherited;
  self.PluginName := '&Preview HTML'{$IFDEF DEBUG}+' (debug)'{$ENDIF};
end {TNppPluginPreviewHTML.Create};

{ ------------------------------------------------------------------------------------------------ }
function TNppPluginPreviewHTML.IsWebView2Installed: Boolean;
const
  SubKeyx86 = 'SOFTWARE\Microsoft';
  SubKeyx64 = 'SOFTWARE\WOW6432Node\Microsoft';
var
  SysInfo: TSystemInfo;
  RegKey: TRegistry;
  RegValues: TStringList;
  SubKeyPath: WideString;
begin
  Result := False;
  try
    RegValues := TStringList.Create;
    RegKey := TRegistry.Create(KEY_READ);
    RegKey.RootKey := HKEY_LOCAL_MACHINE;
    SubKeyPath := SubKeyx64 + '\EdgeUpdate\Clients\{F3017226-FE2A-4295-8BDF-00C3A9A7E4C5}';
    SysInfo := Default(TSystemInfo);

    GetSystemInfo(SysInfo);
    if SysInfo.wProcessorArchitecture = PROCESSOR_ARCHITECTURE_INTEL then
      SubKeyPath := SubKeyx86 + '\EdgeUpdate\Clients\{F3017226-FE2A-4295-8BDF-00C3A9A7E4C5}';

    if RegKey.KeyExists(SubKeyPath) and RegKey.OpenKeyReadOnly(SubKeyPath) then
      RegKey.GetValueNames(RegValues);

    if (RegValues.IndexOf('Location') > -1) and (RegValues.IndexOf('Pv') > -1) then
      Result := FileExists(RegKey.ReadString('Location') + '\' + RegKey.ReadString('Pv') + '\msedgewebview2.exe');
  finally
    RegKey.CloseKey;
    FreeAndNil(RegKey);
    FreeAndNil(RegValues);
  end;
end {TNppPluginPreviewHTML.IsWebView2Installed};

{ ------------------------------------------------------------------------------------------------ }
function TNppPluginPreviewHTML.DocumentFileType: TNppLang;
var
  LangId: NativeInt;
  Ext: NppString;
begin
  LangId := Ord(L_TEXT);
  SendNppMessage(NPPM_GETCURRENTLANGTYPE, 0, @LangId);
  Result := TNppLang(LangId);
  if not (Result in [ L_HTML, L_XML, L_PHP, L_ASP, L_JSP ]) then
  begin
    Ext := GetCurrentFileExt;
    if WideSameText('.htm', Copy(Ext, 1, 4))
      or WideSameText('htm', Copy(Ext, 3, 3))
      or WideSameText('htm', Copy(Ext, 4, 3))
      or WideSameText('.asp', Copy(Ext, 1, 4))
      or WideSameText('.php', Copy(Ext, 1, 4))
      or WideSameText('.jsp', Copy(Ext, 1, 4))
      or WideSameText('.xht', Ext) or WideSameText('.hta', Ext)
    then
      Result := L_HTML;
    end;
end;

{ ------------------------------------------------------------------------------------------------ }
function TNppPluginPreviewHTML.Caption: nppString;
begin
  Result := {$ifdef FPC}UnicodeStringReplace{$else}StringReplace{$endif}(Self.PluginName, '&', '', []);
end;

{ ------------------------------------------------------------------------------------------------ }
function TNppPluginPreviewHTML.UserAgentString: nppstring;
var
  NppVersion: Cardinal;
begin
  NppVersion := GetNppVersion;
  with TFileVersionInfo.Create(TModulePath.DLLFullName) do begin
    Result := WideFormat('%s/%d.%d.%d.%d (Notepad++ %d.%d %s)',
      [Self.Caption, MajorVersion, MinorVersion, Revision, Build,
      HiWord(NppVersion), LoWord(NppVersion),
      {$ifdef CPUx64}'x64'{$else}'x86'{$endif}]);
    Free;
  end;
end;

{ ------------------------------------------------------------------------------------------------ }
procedure TNppPluginPreviewHTML.AddFuncSeparator;
begin
  AddFuncItem('-', nil);
end;

{ ------------------------------------------------------------------------------------------------ }
procedure TNppPluginPreviewHTML.SetMenuItemState(const Id: Integer; Disable: Boolean);
var
  Flags: Cardinal;
begin
  Flags := MF_BYCOMMAND or MF_ENABLED;
  if Disable then
    Flags := MF_BYCOMMAND or MF_DISABLED or MF_GRAYED;
  EnableMenuItem(GetMenu(NppData.nppHandle), CmdIdFromDlgId(Id), Flags);
end;

{ ------------------------------------------------------------------------------------------------ }
function TNppPluginPreviewHTML.TryCast<TForm>(out AForm: TForm): Boolean;
begin
  Result := (FPreviewForm is TForm);
  if Result then
    AForm := TForm(FPreviewForm)
  else
    AForm := nil;
end;

{$ifndef fpc}
function ConcatPaths(Paths: array of string): string;
var I: LongInt;
begin
  Result := String.Empty;
  for I:=0 to Length(Paths) - 1 do
    Result := TPath.Combine(Result, Paths[i]);
end;
{$endif}

{ ------------------------------------------------------------------------------------------------ }
procedure CopyFileTree(DestPath, SrcPath: WideString; Mask: string);
{$ifndef fpc}
var
  FileNames: TArray<string>;
  FileName, OutDir, OutPath: string;
  I: LongInt;
begin
  with TStringList.Create do
  begin
    try
      CaseSensitive := False;
      Delimiter := ';';
      DelimitedText := Mask;
      for I:=0 to Count - 1 do
      begin
        FileNames := TDirectory.GetFiles(SrcPath, Strings[i], TSearchOption.soAllDirectories);
        for FileName in FileNames do
        begin
          OutDir := ExtractFileName(ExtractFileDir(FileName));
          if not SameText(OutDir, ExtractFileName(DestPath)) then
          begin
            ForceDirectories(TPath.Combine(DestPath, OutDir));
            OutPath := ConcatPaths([DestPath, OutDir, ExtractFileName(FileName)]);
          end else
            OutPath := TPath.Combine(DestPath, ExtractFileName(FileName));
          CopyFileW(PWChar(FileName), PWChar(OutPath), True);
        end;
      end;
    finally
      Free;
    end;
  end;
{$else}
  { - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - }
  procedure ProcessDir(SearchDir: WideString; Glob: string);
  var
    SR: TUnicodeSearchRec;
    OutDir: WideString;
  begin
    if FindFirst(ConcatPaths([SearchDir, UTF8ToString(Glob)]), faAnyFile, SR) = 0 then
    begin
      try
        repeat
          if (SR.Attr and faDirectory) = 0 then
          begin
            OutDir := ConcatPaths([DestPath, ExtractFileName(SearchDir)]);
            ForceDirectories(OutDir);
            CopyFileW(PWChar(ConcatPaths([SearchDir, SR.Name])),
              PWChar(ConcatPaths([OutDir, SR.Name])), True);
          end;
        until FindNext(SR) <> 0;
      finally
        SysUtils.FindClose(SR);
      end;
    end;
  end;
  { - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - }
var
  SR: TUnicodeSearchRec;
  I: Integer;
begin
  with TStringList.Create do begin
    try
      CaseSensitive := False;
      Delimiter := ';';
      DelimitedText := Mask;
      if FindFirst(ConcatPaths([SrcPath, '*']), faAnyFile, SR) = 0 then
      begin
        try
          repeat
            if ((SR.Attr and faDirectory) <> 0) and (Pos('.', SR.Name) = 0) then
            begin
              for I:=0 to Count - 1 do
                ProcessDir(ConcatPaths([SrcPath, SR.Name]), Strings[i]);
            end else
              if IndexOf('*'+UTF8Encode(ExtractFileExt(SR.Name))) > -1 then
                CopyFileW(PWChar(ConcatPaths([SrcPath, SR.Name])),
                  PWChar(ConcatPaths([DestPath, SR.Name])), True);
          until FindNext(SR) <> 0;
        finally
          SysUtils.FindClose(SR);
        end;
      end;
    finally
      Free;
    end;
  end;
{$endif}
end;

{ ------------------------------------------------------------------------------------------------ }
procedure TNppPluginPreviewHTML.SetInfo(NppData: TNppData);
var
  UserDataDir: WideString;
  DefaultStyleSheet, DefaultDarkStyleSheet: WideString;
  IEVersion: string;
  MajorIEVersion, EmulatedVersion, ParseResult, FnIndex: Integer;
  Psk: PShortcutKey;
begin
  inherited;

  Psk := MakeShortcutKey(True, False, True, Ord('H'));   // Ctrl-Shift-H
  self.AddFuncItem('&Preview HTML', _FuncShowPreview, Psk);

  FSettingsDir := GetPluginsConfigDir() + '\PreviewHTML\';
  if not DirectoryExists(FSettingsDir) then
    CreateDir(FSettingsDir);

  CommandOpenFile('Settings.ini', False);
  with GetSettings() do begin
    IEVersion := ReadString('Emulation', 'Installed IE version', {$ifdef FPC}UTF8Encode{$endif}(GetIEVersion));
    FCanUseWebView2 := not ReadBool('Emulation', 'NoEdge', False);
    Free;
  end;

  FCanUseWebView2 := FCanUseWebView2 and IsWebView2Installed;
  if not FCanUseWebView2 then begin
    if Pos('.', IEVersion) <> 0 then
      IEVersion := Copy(IEVersion, 1, Pos('.', IEVersion) - 1);
    Val(IEVersion, MajorIEVersion, ParseResult);
    if (ParseResult <> 0) then
      MajorIEVersion := 0;
    EmulatedVersion := GetBrowserEmulation div 1000;

    if MajorIEVersion >= 7 then begin
      self.AddFuncSeparator;
      FnIndex := self.AddFuncItem('View as IE&7', _FuncSetIE7);
      FuncArray[FnIndex].Checked := LongBool(EmulatedVersion = 7);
    end;
    if MajorIEVersion >= 8 then begin
      FnIndex := self.AddFuncItem('View as IE&8', _FuncSetIE8);
      FuncArray[FnIndex].Checked := LongBool(EmulatedVersion = 8);
    end;
    if MajorIEVersion >= 9 then begin
      FnIndex := self.AddFuncItem('View as IE&9', _FuncSetIE9);
      FuncArray[FnIndex].Checked := LongBool(EmulatedVersion = 9);
    end;
    if MajorIEVersion >= 10 then begin
      FnIndex := self.AddFuncItem('View as IE1&0', _FuncSetIE10);
      FuncArray[FnIndex].Checked := LongBool(EmulatedVersion = 10);
    end;
    if MajorIEVersion >= 11 then begin
      FnIndex := self.AddFuncItem('View as IE1&1', _FuncSetIE11);
      FuncArray[FnIndex].Checked := LongBool(EmulatedVersion = 11);
    end;
  end;

  self.AddFuncItem('Edit &settings', _FuncOpenSettings);
  self.AddFuncItem('Edit &filter definitions', _FuncOpenFilters);
  StyleDlgId := self.AddFuncItem('Edit default &CSS', _FuncOpenDefaultStyleSheet);

  if FCanUseWebView2 then begin
    ScriptDlgId := self.AddFuncItem('Edit default &JavaScript', _FuncOpenUserScript);
  end;

  self.AddFuncSeparator;

  self.AddFuncItem('&About', _FuncShowAbout);

  FStaticAssetsDir := FSettingsDir + 'Static';
  FExtAssetsDir := FStaticAssetsDir + '\ext\';
  UserDataDir := FSettingsDir + 'WebView2Cache';

  if not DirectoryExists(FStaticAssetsDir) then
    CreateDir(FStaticAssetsDir);

  if not DirectoryExists(FExtAssetsDir) then
    CreateDir(FExtAssetsDir);

  if not DirectoryExists(UserDataDir) then
    CreateDir(UserDataDir);

  DefaultStyleSheet := GetAssetPath(DEFAULT_STYLE_SHEET);
  DefaultDarkStyleSheet := GetAssetPath(DEFAULT_DARK_STYLE_SHEET);

  if not FileExists(DefaultStyleSheet) then
    CopyFileW(PWChar(ChangeFilePath(DEFAULT_STYLE_SHEET, TModulePath.DLL)),
      PWChar(DefaultStyleSheet), True);

  if not FileExists(DefaultDarkStyleSheet) then
    CopyFileW(PWChar(ChangeFilePath(DEFAULT_DARK_STYLE_SHEET, TModulePath.DLL)),
      PWChar(DefaultDarkStyleSheet), True);

  if not FileExists(FExtAssetsDir + 'highlightjs\index.js') then begin
    CreateDir(FExtAssetsDir + 'highlightjs');
    CopyFileTree(FExtAssetsDir + 'highlightjs', ConcatPaths([TModulePath.DLL,'ext','highlightjs']),'*.css;*.js;*.txt');
  end;

  if not FileExists(FExtAssetsDir+'marked\index.js') then begin
    CreateDir(FExtAssetsDir + 'marked');
    CopyFileTree(FExtAssetsDir + 'marked', ConcatPaths([TModulePath.DLL,'ext','marked']),'*.js;*.txt');
  end;

  if not FileExists(FExtAssetsDir + 'mermaid\index.js') then begin
    CreateDir(FExtAssetsDir + 'mermaid');
    CopyFileTree(FExtAssetsDir + 'mermaid', ConcatPaths([TModulePath.DLL,'ext','mermaid']),'*.js;*.txt');
  end;

  if not FileExists(FExtAssetsDir + 'plantuml\index.js') then begin
    CreateDir(FExtAssetsDir + 'plantuml');
    CopyFileTree(FExtAssetsDir + 'plantuml', ConcatPaths([TModulePath.DLL,'ext','plantuml']),'*.js;*.txt');
  end;

  if not FileExists(FExtAssetsDir + 'wireloom\index.js') then begin
    CreateDir(FExtAssetsDir + 'wireloom');
    CopyFileTree(FExtAssetsDir + 'wireloom', ConcatPaths([TModulePath.DLL,'ext','wireloom']),'*.js;*.txt');
  end;

  if not FCanUseWebView2 then
  begin
    if not FileExists(FExtAssetsDir + 'highlightjs\es5\index.js') then begin
      CreateDir(FExtAssetsDir + 'highlightjs\es5');
      CopyFileTree(FExtAssetsDir + 'highlightjs\es5', ConcatPaths([TModulePath.DLL,'ext','highlightjs','es5']),'*.js');
    end;

    if not FileExists(FExtAssetsDir+'marked\es5\index.js') then begin
      CreateDir(FExtAssetsDir + 'marked\es5');
      CopyFileTree(FExtAssetsDir + 'marked\es5', ConcatPaths([TModulePath.DLL,'ext','marked','es5']),'*.js');
    end;

    if not FileExists(FExtAssetsDir + 'wireloom\es5\index.js') then begin
      CreateDir(FExtAssetsDir + 'wireloom\es5');
      CopyFileTree(FExtAssetsDir + 'wireloom\es5', ConcatPaths([TModulePath.DLL,'ext','wireloom','es5']),'*.js');
    end;
    Exit;
  end;

  try
    GlobalWebView2Loader := TWVLoader.Create(nil);
    with GlobalWebView2Loader do begin
      UseInternalLoader := True;
      UserDataFolder := UserDataDir;
      UserAgent := UserAgentString;
      EnableGPU := False;
      AllowOldRuntime := True;
      ScrollBarStyle := COREWEBVIEW2_SCROLLBAR_STYLE_FLUENT_OVERLAY;
      StartWebView2;
    end;
  except
    ShowException(ExceptObject, ExceptAddr);
  end;
end {TNppPluginPreviewHTML.SetInfo};

{ ------------------------------------------------------------------------------------------------ }
procedure TNppPluginPreviewHTML.CommandOpenFile(const Filename: nppString; Open: Boolean);
var
  HIniFile: THandle;
  FullPath: nppString;
  ConfigSample, DllSample: nppString;
begin
  try
    HIniFile := THandle(-1);
    FullPath := FSettingsDir + Filename;
    if not FileExists(FullPath) then begin
      ConfigSample := ChangeFileExt(Filename, '.sample' + ExtractFileExt(FullPath));
      DllSample := ExtractFilePath(TModulePath.DLLFullName) + ConfigSample;
      if FileExists(DllSample) then
        Win32Check(CopyFileW(PWChar(DllSample), PWChar(FullPath), True))
      else begin
        try
          HIniFile := FileCreate(FullPath, fmShareDenyWrite);
        finally
          if HIniFile <> THandle(-1) then
            FileClose(HIniFile);
        end;
      end;
    end;
    if Open and DoOpen(FullPath) then
      MessageBoxW(Npp.NppData.NppHandle, PWChar(WideFormat('Unable to open "%s".', [FullPath])), PWChar(Caption), MB_ICONWARNING);
  except
    ShowException(ExceptObject, ExceptAddr);
  end;
end {TNppPluginPreviewHTML.CommandOpenFilters};
{ ------------------------------------------------------------------------------------------------ }
procedure TNppPluginPreviewHTML.CommandShowAbout;
{$ifdef FPC}
  procedure FauxModalTimer(WndHandle: HWND; Msg: UINT; EventID: UINT; TimeMS: UINT); stdcall;
  begin
    KillTimer(0, EventID);
    if Assigned(AboutForm) then
      AboutForm.SetFocus;
  end;
{$endif}
var
  FrmParent: TComponent;
  iePreviemFrm: TFrmIEPreview;
  wvPreviemFrm: TFrmWebView2Preview;
  CheckState: Boolean;
begin
{$ifdef FPC}
  if Assigned(AboutForm) then
    Exit;
{$endif}
  FrmParent := Nil;
  iePreviemFrm := Nil;
  wvPreviemFrm := Nil;
  CheckState := False;
  if (TryCast<TFrmIEPreview>(iePreviemFrm)) then
  begin
    FrmParent := TComponent(iePreviemFrm);
    CheckState := iePreviemFrm.chkFreeze.Checked;
    iePreviemFrm.chkFreeze.Checked := True;
  end else if (TryCast<TFrmWebView2Preview>(wvPreviemFrm)) then
  begin
    FrmParent := TComponent(wvPreviemFrm);
    CheckState := wvPreviemFrm.chkFreeze.Checked;
    wvPreviemFrm.chkFreeze.Checked := True;
  end;
  AboutForm := TAboutForm.Create(FrmParent);
  with AboutForm do begin
    Npp := Self;
    ToggleDarkMode;
{$ifdef FPC}
    FauxModalTimerID := SetTimer(0, 0, 100, @FauxModalTimer);
{$endif}
    ShowModal;
    Free;
  end;
  AboutForm := nil;
  if Assigned(iePreviemFrm) then
    iePreviemFrm.chkFreeze.Checked := CheckState
  else if Assigned(wvPreviemFrm) then
    wvPreviemFrm.chkFreeze.Checked := CheckState;
end {TNppPluginPreviewHTML.CommandShowAbout};

{ ------------------------------------------------------------------------------------------------ }
procedure TNppPluginPreviewHTML.CommandShowPreviewInWebView2;
begin
  if GlobalWebView2Loader.InitializationError then begin
    Exit;
  end;
  if (not Assigned(frmWV2Preview)) then begin
{$ifdef FPC}
    Application.CreateForm(TFrmWebView2Preview, frmWV2Preview);
{$else}
    frmWV2Preview := TFrmWebView2Preview.Create(self);
{$endif}
    FPreviewForm := TNppForm(frmWV2Preview);
    frmWV2Preview.Show(self, ncDlgId);
  end else begin
      if frmWV2Preview.Visible then begin
        frmWV2Preview.btnClose.Click;
        Exit;
      end;
      frmWV2Preview.Show
  end;
    frmWV2Preview.btnRefresh.Click;
end {TNppPluginPreviewHTML.CommandShowPreviewInWebView2};

{ ------------------------------------------------------------------------------------------------ }
procedure TNppPluginPreviewHTML.CommandShowPreviewInIE;
begin
  if (not Assigned(frmIEPreview)) then begin
{$ifdef FPC}
    Application.CreateForm(TFrmIEPreview, frmIEPreview);
{$else}
    frmIEPreview := TFrmIEPreview.Create(self);
{$endif}
    FPreviewForm := TNppForm(frmIEPreview);
    frmIEPreview.Show(self, ncDlgId);
  end else begin
      if frmIEPreview.Visible then begin
        frmIEPreview.btnClose.Click;
        Exit;
      end;
      frmIEPreview.Show
  end;
    frmIEPreview.btnRefresh.Click;
end {TNppPluginPreviewHTML.CommandShowPreviewInIE};

{ ------------------------------------------------------------------------------------------------ }
procedure TNppPluginPreviewHTML.CommandSetIEVersion(const BrowserEmulation: Integer);
begin
  if GetBrowserEmulation <> BrowserEmulation then begin
    SetBrowserEmulation(BrowserEmulation);
    MessageBoxW(Npp.NppData.NppHandle,
                PWideChar(WideFormat('The preview browser mode has been set to correspond to Internet Explorer version %d.'#13#10#13#10 +
                             'Please restart Notepad++ for the new browser mode to be taken into account.',
                             [BrowserEmulation div 1000])),
                PWideChar(Self.Caption), MB_ICONWARNING);
  end else begin
    MessageBoxW(Npp.NppData.NppHandle,
                PWideChar(WideFormat('The preview browser mode was already set to Internet Explorer version %d.',
                             [BrowserEmulation div 1000])),
                PWideChar(Self.Caption), MB_ICONINFORMATION);
  end;
end {TNppPluginPreviewHTML.CommandSetIEVersion};

{ ------------------------------------------------------------------------------------------------ }
function TNppPluginPreviewHTML.GetSettings(const Name: WideString): TUtf8IniFile;
begin
  Result := TUtf8IniFile.Create(FSettingsDir + Name);
end {TNppPluginPreviewHTML.GetSettings};

{ ------------------------------------------------------------------------------------------------ }
function TNppPluginPreviewHTML.GetAssetPath(const Name, Mime: string): WideString;
begin
  Result := ChangeFilePath(nppString(ChangeFileExt(Name, Mime)), FStaticAssetsDir);
end {TNppPluginPreviewHTML.GetAssetPath};

{ ------------------------------------------------------------------------------------------------ }
procedure TNppPluginPreviewHTML.BeNotified(sn: PSciNotification);
var
  iePreviemFrm: TFrmIEPreview;
  wvPreviemFrm: TFrmWebView2Preview;
begin
  inherited;
  if HWND(sn^.nmhdr.hwndFrom) = self.NppData.NppHandle then begin
    if (sn^.nmhdr.code = NPPN_READY) and Assigned(GlobalWebView2Loader)
      and GlobalWebView2Loader.InitializationError then begin
        EnableMenuItem(GetMenu(NppData.nppHandle), CmdIdFromDlgId(ncDlgId),
          MF_BYCOMMAND or MF_DISABLED or MF_GRAYED);
        Exit;
    end else
    if (sn^.nmhdr.code = NPPN_DARKMODECHANGED) then begin
      if (TryCast<TFrmIEPreview>(iePreviemFrm)) then iePreviemFrm.ToggleDarkMode
      else if (TryCast<TFrmWebView2Preview>(wvPreviemFrm)) then wvPreviemFrm.ToggleDarkMode;
      if Assigned(AboutForm) then AboutForm.ToggleDarkMode;
    end else
    if (sn^.nmhdr.code = NPPN_FILEBEFORESAVE) then begin
      if WideSameText(FSettingsDir+'Settings.ini', GetCurrentBufferPath(sn^.nmhdr.IdFrom)) then
        MessageBoxW(NppData.nppHandle, PWchar('Restart Notepad++ to apply new settings.'),
          PWChar(Caption), MB_ICONINFORMATION);
    end;
  end else if (sn^.nmhdr.code = NPPN_SNAPSHOTDIRTYFILELOADED) then begin
    DoNppnBufferActivated(sn.nmhdr.idFrom);
  end else if (sn^.nmhdr.code = SCN_AUTOCCOMPLETED) then begin
    if (TryCast<TFrmIEPreview>(iePreviemFrm)) and iePreviemFrm.Visible then
      iePreviemFrm.btnRefresh.Click
    else if (TryCast<TFrmWebView2Preview>(wvPreviemFrm)) and wvPreviemFrm.Visible then
      wvPreviemFrm.btnRefresh.Click;
  end;
end {TNppPluginPreviewHTML.BeNotified};

{ ------------------------------------------------------------------------------------------------ }
procedure TNppPluginPreviewHTML.DoNppnToolbarModification;
const
  hNil = THandle(-1);
var
  tb: TToolbarIcons;
  tbDM: TTbIconsDarkMode;
  bmpData: TPngImage;
  bmpResName: String;
  hHDC: HDC;
  bmpX, bmpY, icoX, icoY: Integer;
  WinVerMajor, WinVerMinor, BuildNr: DWORD;
begin
  hHDC := hNil;
  bmpData := TPngImage.Create;
{$ifdef FPC}
  bmpData.HandleType := TBitmapHandleType.bmDDB;
{$else}
  ToolbarBmp := TBitmap.Create;
{$endif}
  try
    hHDC := GetDC(hNil);
    bmpX := MulDiv(16, GetDeviceCaps(hHDC, LOGPIXELSX), 96);
    bmpY := MulDiv(16, GetDeviceCaps(hHDC, LOGPIXELSY), 96);
    icoX := MulDiv(32, GetDeviceCaps(hHDC, LOGPIXELSX), 96);
    icoY := MulDiv(32, GetDeviceCaps(hHDC, LOGPIXELSY), 96);
    try
      bmpResName := 'TB_BMP_DATA';
      if not IsAtLeastWindows11(WinVerMajor, WinVerMinor, BuildNr) then
        bmpResName := 'TB_BMP_16_DATA';
      bmpData.LoadFromResourceName(HInstance, bmpResName);
{$ifndef FPC}
      ToolbarBmp.Assign(bmpData);
      ToolbarBmp.PixelFormat := pf32bit;
      tb.ToolbarBmp := CopyImage(ToolbarBmp.Handle, IMAGE_BITMAP, bmpX, bmpY, LR_COPYRETURNORG);
{$else}
      tb.ToolbarBmp := CopyImage(bmpData.Handle, IMAGE_BITMAP, bmpX, bmpY, LR_COPYDELETEORG);
{$endif}
    except
      tb.ToolbarBmp := LoadImage(Hinstance, 'TB_PREVIEW_HTML', IMAGE_BITMAP, bmpX, bmpY, 0);
    end;
  finally
    ReleaseDC(hNil, hHDC);
    FreeAndNil(bmpData);
  end;
  tb.ToolbarIcon := LoadImage(Hinstance, 'TB_PREVIEW_HTML_ICO', IMAGE_ICON, icoX, icoY, (LR_DEFAULTSIZE or LR_LOADTRANSPARENT));
  if SupportsDarkMode then begin
    with tbDM do begin
      ToolbarBmp := tb.ToolbarBmp;
      ToolbarIcon := tb.ToolbarIcon;
      ToolbarIconDarkMode := LoadImage(Hinstance, 'TB_PREVIEW_HTML_ICO_DM', IMAGE_ICON, icoX, icoY, (LR_DEFAULTSIZE or LR_LOADTRANSPARENT));
    end;
    SendNppMessage(NPPM_ADDTOOLBARICON_FORDARKMODE, self.CmdIdFromDlgId(0), @tbDm);
  end else
    SendNppMessage(NPPM_ADDTOOLBARICON_DEPRECATED, self.CmdIdFromDlgId(0), @tb);
//  SendMessage(self.NppData.ScintillaMainHandle, SCI_SETMODEVENTMASK, SC_MOD_INSERTTEXT or SC_MOD_DELETETEXT, 0);
//  SendMessage(self.NppData.ScintillaSecondHandle, SCI_SETMODEVENTMASK, SC_MOD_INSERTTEXT or SC_MOD_DELETETEXT, 0);
end {TNppPluginPreviewHTML.DoNppnToolbarModification};

{ ------------------------------------------------------------------------------------------------ }
procedure TNppPluginPreviewHTML.DoNppnBufferActivated(const BufferID: NativeUInt);
begin
  inherited;
  if WideSameText(FSettingsDir+'Settings.ini', GetCurrentBufferPath(BufferID)) then
    Exit;
  if Assigned(frmIEPreview) and frmIEPreview.Visible then begin
    frmIEPreview.ReloadSettings;
    frmIEPreview.ReloadDOM := True;
    frmIEPreview.btnRefresh.Click;
  end else if Assigned(frmWV2Preview) and frmWV2Preview.Visible then begin
    frmWV2Preview.ReloadSettings;
    frmWV2Preview.ReloadDOM := True;
    frmWV2Preview.btnRefresh.Click;
  end;
  if not FCanUseWebView2 then
    Exit;
  with GetSettings() do begin
    SetMenuItemState(StyleDlgId, ReadBool(SECTION_CSS, 'Disable', False));
    SetMenuItemState(ScriptDlgId, not SectionExists(SECTION_JS) or ReadBool(SECTION_JS, 'Disable', False));
    Free;
  end;
end {TNppPluginPreviewHTML.DoNppnBufferActivated};

{ ------------------------------------------------------------------------------------------------ }
procedure TNppPluginPreviewHTML.DoNppnFileClosed(const BufferID: NativeUInt);
begin
  if Assigned(frmIEPreview) then begin
    frmIEPreview.ForgetBuffer(BufferID)
  end else if Assigned(frmWV2Preview) then begin
    frmWV2Preview.ForgetBuffer(BufferID);
  end;
  inherited;
end {TNppPluginPreviewHTML.DoNppnFileClosed};

{ ------------------------------------------------------------------------------------------------ }
procedure TNppPluginPreviewHTML.DoNppnShutdown;
var
  I: NativeUInt;
begin
  for I:=0 to SendNppMessage(NPPM_GETNBOPENFILES, 0, PRIMARY_VIEW) do
    DoNppnFileClosed(SendNppMessage(NPPM_GETBUFFERIDFROMPOS, I, PRIMARY_VIEW));
  for I:=0 to SendNppMessage(NPPM_GETNBOPENFILES, 0, SECOND_VIEW) do
    DoNppnFileClosed(SendNppMessage(NPPM_GETBUFFERIDFROMPOS, I, SECOND_VIEW));
  if Assigned(frmIEPreview) then
    KillTimer(frmIEPreview.Handle, frmIEPreview.PrevTimerID)
  else if Assigned(frmWV2Preview) then
    KillTimer(frmWV2Preview.Handle, frmWV2Preview.PrevTimerID);
end {TNppPluginPreviewHTML.DoNppnShutdown};

{ ------------------------------------------------------------------------------------------------ }
procedure TNppPluginPreviewHTML.DoModified(const hwnd: HWND; const modificationType: Integer);
begin
  if (modificationType and (SC_MOD_INSERTTEXT or SC_MOD_DELETETEXT) <> 0) then begin
    if Assigned(frmIEPreview) and frmIEPreview.Visible then
    begin
      if frmIEPreview.tmrAutorefresh.Interval <> 0 then
        frmIEPreview.ResetTimer
      else
        frmIEPreview.btnRefresh.Click;
    end
    else if Assigned(frmWV2Preview) and frmWV2Preview.Visible then
    begin
      if frmWV2Preview.tmrAutorefresh.Interval <> 0 then
        frmWV2Preview.ResetTimer
      else
        frmWV2Preview.btnRefresh.Click;
    end;
  end;
  inherited;
end {TNppPluginPreviewHTML.DoModified};



////////////////////////////////////////////////////////////////////////////////////////////////////
initialization
  ContentStream := TUnicodeStream.Create;
{$ifdef FPC}
  Application.CaptureExceptions := True;
{$ifdef VER3_2}
  Application.Scaled := True;
{$endif}
  Application.Initialize;
{$endif}
  try
    Npp := TNppPluginPreviewHTML.Create;
  except
    ShowException(ExceptObject, ExceptAddr);
  end;

finalization
  FreeAndNil(ContentStream);
{$ifndef FPC}
  if Assigned(ToolbarBmp) then
    FreeAndNil(ToolbarBmp);
{$else}
  KillTimer(0, FauxModalTimerID);
  if Assigned(AboutForm) then
    FreeAndNil(AboutForm);
{$endif}
end.
