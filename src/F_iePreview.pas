unit F_iePreview;

{$ifdef FPC}
  {$unitpath common}
  {$ifndef DEBUG}
    {$define ODS:=//}
  {$endif}
{$endif}

////////////////////////////////////////////////////////////////////////////////////////////////////
interface

uses
{$ifdef FPC}
  Interfaces,
  LCLIntf,
  LCLType,
{$endif}
  Windows, SysUtils, Classes, Variants, Graphics, Controls, Forms, Generics.Collections,
  Dialogs, StdCtrls, ComCtrls, ExtCtrls, Buttons, SHDocVw, Utf8IniFiles,
  NppPlugin, NppDockingForms,
  WebBrowser,
  customstreams,
  extensions,
  U_CustomFilter;

type
  TBufferID = NativeInt;

  TFrmIEPreview = class(TNppDockingForm)
    wbIE: TWebBrowser;
    pnlButtons: TPanel;
    btnRefresh: TButton;
    btnClose: TButton;
    sbrIE: TStatusBar;
    pnlPreview: TPanel;
    pnlHTML: TPanel;
    btnSaveAs, btnAbout: TBitBtn;
    tmrAutorefresh: TTimer;
    dlgExportHTML: TSaveDialog;
    chkFreeze: TCheckBox;
    procedure btnRefreshClick(Sender: TObject);
    procedure btnCloseClick(Sender: TObject);
    procedure FormCreate(Sender: TObject);
    procedure FormKeyPress(Sender: TObject; var Key: Char);
    procedure FormHide(Sender: TObject);
    procedure FormFloat(Sender: TObject);
    procedure FormDock(Sender: TObject);
    procedure FormShow(Sender: TObject);
    procedure wbIETitleChange(ASender: TObject; const Text: WideString);
    procedure wbIEBeforeNavigate2(ASender: TObject; const pDisp: IDispatch; const URL, Flags,
      TargetFrameName, PostData, Headers: OleVariant; var Cancel: WordBool);
    procedure wbIENewWindow3(ASender: TObject; var ppDisp: IDispatch; var Cancel: WordBool;
      dwFlags: Cardinal; const bstrUrlContext, bstrUrl: WideString);
    procedure wbIEStatusTextChange(ASender: TObject; const Text: WideString);
    procedure wbIEStatusBar(ASender: TObject; StatusBar: WordBool);
    procedure ExecuteScript(const Code: WideString);
    procedure btnCloseStatusbarClick(Sender: TObject);
    procedure btnAboutClick(Sender: TObject);
    procedure FormDestroy(Sender: TObject);
    procedure tmrAutorefreshTimer(Sender: TObject);
    procedure chkFreezeClick(Sender: TObject);
    procedure btnSaveAsClick({%H-}Sender: TObject);
    procedure wbIEDocumentComplete(ASender: TObject; const pDisp: IDispatch; const URL: OleVariant);
{$ifdef FPC}
    procedure SubclassAndTheme(DmfMask: Cardinal); override;
    procedure sbrIEDrawPanel(StatusBar: TStatusBar; Panel: TStatusPanel; const Rect: TRect);
{$endif}
  private
    { Private declarations }
    FBufferID: TBufferID;
    FSciDirectPtr: HWND;
    FSciDirectFunc: TScintillaMessageFnc;
    FScrollPositions: TDictionary<TBufferID,TPoint>;
    FThreadQueue: array[0..15] of TCustomFilterThread;
    FFilterThread: TCustomFilterThread;
    FScrollTop: Integer;
    FScrollLeft: Integer;
    FThreadQueueFront, FThreadQueueBack: Integer;
    FUsingIE11Features: Boolean;
    FEnsureRendered: Boolean;
    FReloadDOM: Boolean;
    FRenderMarkdown: Boolean;
    FRenderWireloom: Boolean;

    procedure SaveScrollPos;
    procedure RestoreScrollPos(const BufferID: TBufferID);
    procedure GetDirectFunction;

    function  DetermineCustomFilter: string;
    function  ExecuteCustomFilter(const FilterName: string; const HTML: WideString; const BufferID: TBufferID): Boolean;
    function  TransformXMLToHTML(const XML: WideString): WideString;
    procedure ExportHTML;
    procedure SaveHTML(const Html: WideString);

    procedure FilterThreadTerminate(Sender: TObject);
  public
    { Public declarations }
    PrevTimerID: UIntPtr;
    constructor Create(AOwner: TComponent); override;
    procedure ToggleDarkMode; override;
    procedure ResetTimer;
    procedure ReloadSettings;
    procedure ForgetBuffer(const BufferID: TBufferID);
    procedure DisplayPreview(const BufferID: TBufferID);
    property  ReloadDOM: Boolean write FReloadDOM;
  end;

var
  frmIEPreview: TFrmIEPreview;

////////////////////////////////////////////////////////////////////////////////////////////////////
implementation
uses
  ShellAPI, ComObj, StrUtils, Masks, MSHTML,
  RegExpr,
  Registry,
  Debug,
{$ifndef FPC}
  F_About,
{$endif}
  U_Npp_PreviewHTML;

const
  PLACEHOLDER_CONTENT =
    '<html>' +
    ' <body>' +
    '   <p align="center" style="margin:14em 0">(no preview available)</p>' +
    ' </body>' +
    '</html>';

procedure PreviewRefreshTimer(WndHandle: HWND; Msg: UINT; EventID: UINT; TimeMS: UINT); stdcall;
begin
  if Assigned(frmIEPreview) then
  begin
    frmIEPreview.btnRefresh.Click;
    KillTimer(frmIEPreview.Handle, EventID);
  end;
end;

{$ifndef FPC}
function WideStringReplace(const S: string; const SubStr,Replacement: string; Flags: TReplaceFlags): string;
begin
  Result := StringReplace(S, SubStr, Replacement, Flags);
end;
{$endif}

{$ifdef FPC}
{$R *.lfm}
{$else}
{$R *.dfm}
{$endif}


{ ================================================================================================ }

constructor TFrmIEPreview.Create(AOwner: TComponent);
{$ifndef FPC}
var
  WinVerMajor, WinVerMinor, BuildNr: DWORD;
{$endif}
begin
  inherited;
{$ifndef FPC}
  if not IsAtLeastWindows11(WinVerMajor, WinVerMinor, BuildNr) then
    btnAbout.Margin := 4;
{$endif}
  self.Icon.Handle := LoadImage(Hinstance, 'TB_PREVIEW_HTML_ICO', IMAGE_ICON, 0, 0, (LR_DEFAULTSIZE or LR_LOADTRANSPARENT));
  self.NppDefaultDockingMask := (DWS_DF_CONT_RIGHT {$ifndef FPC} or DWS_USEOWNDARKMODE {$endif});
  with sbrIE.Panels.Add do begin
    Bevel := pbNone;
    Width := sbrIE.Width;
{$ifdef FPC}
    Style := psOwnerDraw;
{$endif}
  end;
  FUsingIE11Features := (GetBrowserEmulation >= 11000);
end;

{ ------------------------------------------------------------------------------------------------ }
// Standard components respond poorly to subclassing; see, e.g.,
// https://stackoverflow.com/a/15664777
// https://forum.lazarus.freepascal.org/index.php?topic=22366.0
procedure TFrmIEPreview.ToggleDarkMode;
{$ifndef FPC}
begin
end;
{$else}
var
  Palette: TDarkModeColors;
begin
  inherited; // implicit call to SubclassAndTheme()
  if Npp.IsDarkModeEnabled then begin
    Npp.GetDarkModeColors(@Palette);
    sbrIE.Canvas.Brush.Color := TColor(Palette.Background);
  end else
    sbrIE.Canvas.Brush.Color := GetRGBColorResolvingParent;

  ReloadSettings;
  FReloadDOM := True;
  BtnRefresh.Click;
end;

procedure TFrmIEPreview.SubclassAndTheme(DmfMask: Cardinal);
begin
  SendMessage(Npp.NppData.NppHandle, NPPM_DARKMODESUBCLASSANDTHEME, DmfMask, pnlButtons.Handle);
  SendMessage(Npp.NppData.NppHandle, NPPM_DARKMODESUBCLASSANDTHEME, DmfMask, sbrIE.Handle);
end;

procedure TFrmIEPreview.sbrIEDrawPanel(StatusBar: TStatusBar; Panel: TStatusPanel; const Rect: TRect);
var
  Palette: TDarkModeColors;
  H, X, Y: Integer;
begin
  StatusBar.Canvas.FillRect(Rect);
  StatusBar.Canvas.Font := StatusBar.Font;
  if Npp.IsDarkModeEnabled then begin
    Npp.GetDarkModeColors(@Palette);
    StatusBar.Canvas.Font.Color := TColor(Palette.DarkerText);
  end else
    StatusBar.Canvas.Font.Color := clWindowText;
  // https://forum.lazarus.freepascal.org/index.php/topic,60834.msg456446.html#msg456446
  H := StatusBar.Canvas.TextHeight(Panel.Text);
  Y := Rect.Top + (Rect.Height - H) div 2;
  X := Rect.Left + 2;
  StatusBar.Canvas.TextOut(X, Y, Panel.Text);
end;
{$endif}

{ ------------------------------------------------------------------------------------------------ }
procedure TFrmIEPreview.FormCreate(Sender: TObject);
begin
  FScrollPositions := TDictionary<TBufferID,TPoint>.Create;
  FThreadQueueFront := 0;
  FThreadQueueBack := 0;
  //self.KeyPreview := true; // special hack for input forms
  self.OnFloat := self.FormFloat;
  self.OnDock := self.FormDock;
  inherited;
  FBufferID := -1;
  ContentStream.Text := PLACEHOLDER_CONTENT;
end {TFrmIEPreview.FormCreate};
{ ------------------------------------------------------------------------------------------------ }
procedure TFrmIEPreview.FormDestroy(Sender: TObject);
var I: Integer;
begin
  FreeAndNil(FScrollPositions);
  for I:=0 to Length(FThreadQueue) - 1 do
    if Assigned(FThreadQueue[I]) then
      FreeAndNil(FThreadQueue[I]);
  inherited;
end {TFrmIEPreview.FormDestroy};


{ ------------------------------------------------------------------------------------------------ }
procedure TFrmIEPreview.btnCloseStatusbarClick(Sender: TObject);
begin
  sbrIE.Visible := False;
end;

{ ------------------------------------------------------------------------------------------------ }
procedure TFrmIEPreview.tmrAutorefreshTimer(Sender: TObject);
begin
  tmrAutorefresh.Enabled := False;
  btnRefresh.Click;
end {TFrmIEPreview.tmrAutorefreshTimer};

{ ------------------------------------------------------------------------------------------------ }
procedure TFrmIEPreview.btnRefreshClick(Sender: TObject);
  { - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - -}
  function HasFileExt (const exts: array of nppString; BuffID: TBufferID): Boolean;
  var I: Integer;
  begin
    Result := False;
    for I:=0 to Length(exts) - 1 do
    begin
      if WideSameText(exts[i], Npp.GetCurrentFileExt(BuffID)) then
      begin
        Result := True;
        Break;
      end;
    end;
  end;
  { - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - -}
var
  BufferID: TBufferID;
  Lexer: TNppLang;
  IsHTML, IsXML, IsCustom, IsMarkdown, IsWireloom: Boolean;
  DarkTheme, PreserveDOM: Boolean;
  Size: WPARAM;
  HTML, PlainText, BufferPath, StyleSheetPath: TUnicodeStreamString;
  FilterName: string;
  BufferName: array[0..MAX_PATH] of nppChar;
  CodePage: NativeInt;
begin
  if chkFreeze.Checked then
    Exit;

  try
    tmrAutorefresh.Enabled := False;
    PreserveDOM := False;
    SaveScrollPos;
    GetDirectFunction;
    ContentStream.Text := PLACEHOLDER_CONTENT;

    BufferID := SendMessage(Self.Npp.NppData.NppHandle, NPPM_GETCURRENTBUFFERID, 0, 0);

    Lexer := TNppPluginPreviewHTML(Npp).FileType;
    IsHTML := Lexer in [ L_HTML, L_PHP, L_ASP, L_JSP ];
    IsXML := (Lexer = L_XML);

    Screen.Cursor := crHourGlass;
    try
      {--- MCO 22-01-2013: determine whether the current document matches a custom filter ---}
      FilterName := DetermineCustomFilter;
      IsCustom := Length(FilterName) > 0;
      IsWireloom := FRenderWireloom and HasFileExt(['.wireloom'], BufferID);
      IsMarkdown := (not IsCustom) and FRenderMarkdown and
        HasFileExt(['.markdown','.md','.mkd','.mkdn','.mdwn','.mdown','.mdoc','.mdtext','.mdtxt'], BufferID);

      {$MESSAGE HINT 'TODO: Find a way to communicate why there is no preview, depending on the situation — MCO 22-01-2013'}

      if IsXML or IsHTML or IsCustom or IsMarkdown or IsWireloom then begin
        CodePage := FSciDirectFunc(FSciDirectPtr, SCI_GETCODEPAGE, 0, 0);
        Size := FSciDirectFunc(FSciDirectPtr, SCI_GETTEXT, 0, 0);
        Inc(Size);
        ContentStream.Size := Size;
        ContentStream.CodePage := CodePage;
        FSciDirectFunc(FSciDirectPtr, SCI_GETTEXT, Size, LPARAM(ContentStream.Data));
      end;

      HTML := ContentStream.Text;
      if IsCustom then begin
        FFilterThread := FThreadQueue[FThreadQueueFront];
        if Assigned(FFilterThread) and FFilterThread.Suspended then begin
          FFilterThread.Start;
          FFilterThread.WaitFor;
        end;
        if ExecuteCustomFilter(FilterName, HTML, BufferID) then begin
          wbIEStatusTextChange(wbIE, WideFormat('Running filter %s...', [FilterName]));
          FThreadQueue[FThreadQueueBack] := FFilterThread;
          if not Assigned(FThreadQueue[FThreadQueueFront]) then
            FThreadQueueFront := FThreadQueueBack;
          FThreadQueueBack := (FThreadQueueBack + 1) mod Length(FThreadQueue);
          Exit;
        end else begin
          wbIEStatusTextChange(wbIE, WideFormat('Failed filter %s...', [FilterName]));
          ContentStream.Text := '<pre style="color: darkred">ExecuteCustomFilter returned False</pre>';
        end;
      end else if IsMarkdown or IsWireloom then begin
        SendMessage(Self.Npp.NppData.NppHandle, NPPM_GETNAMEPART, MAX_PATH, LPARAM(@BufferName[0]));
        PlainText := Copy(HTML, 0, Length(HTML) - Length(TUnicodeStreamString(#$0000)));
        PreserveDOM := (not FReloadDOM) and FScrollPositions.ContainsKey(BufferID);
        DarkTheme := Npp.IsDarkModeEnabled;
        if not PreserveDOM then begin
          BufferPath := WideStringReplace(TNppPluginPreviewHTML(Npp).ExtAssetDir, PathDelim, '/', [rfReplaceAll]);
          StyleSheetPath := WideStringReplace(TNppPluginPreviewHTML(Npp).AssetDir, PathDelim, '/', [rfReplaceAll]);
          if DarkTheme then
            StyleSheetPath := StyleSheetPath + '/' + DEFAULT_DARK_STYLE_SHEET
          else
            StyleSheetPath := StyleSheetPath + '/' + DEFAULT_STYLE_SHEET;
          if IsWireloom then
            ContentStream.Text := Tes5.RenderWireloom(BufferPath, PlainText, BufferName, StyleSheetPath, DarkTheme)
          else if IsMarkdown then
            ContentStream.Text := Tes5.RenderMarkdown(BufferPath, PlainText, BufferName, StyleSheetPath, DarkTheme);
          FReloadDOM := False;
        end else begin
          if IsWireloom then
            ExecuteScript(Tes5.PrepareWLScript(PlainText, DarkTheme, tmrAutorefresh.Interval div 4))
          else if IsMarkdown then begin
            ExecuteScript(Tes5.PrepareMDScript(PlainText));
            ExecuteScript(Tes5.PrepareCodeBlockScript('wireloom', GetThemeName(DarkTheme)));
          end;
        end;
      end else if IsXML then begin
        ContentStream.Text := TransformXMLToHTML(HTML);
      end;

      if not PreserveDOM then
        DisplayPreview(BufferID);
    finally
      Screen.Cursor := crDefault;
    end;
  except
    on E: Exception do begin
ODS('btnRefreshClick ### %s: %s', [E.ClassName, StringReplace(E.Message, sLineBreak, '', [rfReplaceAll])]);
      sbrIE.Panels[0].Text := E.Message;
      sbrIE.Visible := True;
    end;
  end;
end {TFrmIEPreview.btnRefreshClick};

{ ------------------------------------------------------------------------------------------------ }
procedure TFrmIEPreview.chkFreezeClick(Sender: TObject);
begin
  btnRefresh.Enabled := not chkFreeze.Checked;
  if btnRefresh.Enabled then
    btnRefresh.Click;
end {TFrmIEPreview.chkFreezeClick};

{ ------------------------------------------------------------------------------------------------ }
procedure TFrmIEPreview.btnSaveAsClick(Sender: TObject);
begin
  ExportHTML;
end {TFrmIEPreview.btnSaveAsClick};

{ ------------------------------------------------------------------------------------------------ }
procedure TFrmIEPreview.DisplayPreview(const BufferID: TBufferID);
var
  IsHTML: Boolean;
  HeadStart: Integer;
  Size: WPARAM;
  Filename: nppString;
  HTML: TUniCodeStreamString;
begin
  try
    IsHTML := not WideSameText(ContentStream.Text, PLACEHOLDER_CONTENT);
    pnlHTML.Visible := IsHTML;
    sbrIE.Visible := IsHTML and (Length(sbrIE.Panels[0].Text) > 0);
    btnSaveAs.Enabled := FUsingIE11Features and IsHTML;
    btnSaveAs.ShowHint := btnSaveAs.Enabled;
    if IsHTML then begin
      HTML := ContentStream.Text;
ODS('DisplayPreview(HTML: "%s"(%d); BufferID: %x)', [StringReplace(Copy({$ifdef FPC}UTF8Encode{$endif}(HTML), 1, 10), #13#10, '', [rfReplaceAll]), Length(HTML), BufferID]);
      Size := SendMessage(Self.Npp.NppData.NppHandle, NPPM_GETFULLPATHFROMBUFFERID, BufferID, LPARAM(nil));
      SetLength(Filename, Size);
      SetLength(Filename, SendMessage(Self.Npp.NppData.NppHandle, NPPM_GETFULLPATHFROMBUFFERID, BufferID, LPARAM(nppPChar(Filename))));
      if (Pos('<base ', HTML) = 0) and FileExists(Filename) then begin
        HeadStart := Pos('<head>', HTML);
        if HeadStart > 0 then
          Inc(HeadStart, 6)
        else
          HeadStart := 1;
        Insert('<base href="' + Filename + '" />', HTML, HeadStart);
        ContentStream.Text := HTML;
      end;

      if FEnsureRendered then begin
        ResetTimer;
        FEnsureRendered := False;
      end;

      if wbIE.GetDocument <> nil then
        self.UpdateDisplayInfo({$ifdef FPC}UTF8Encode{$endif}(wbIE.GetDocument.title))
      else
        self.UpdateDisplayInfo('');

      {--- 2013-01-26 Martijn: the WebBrowser control has a tendency to steal the focus. We'll let
                                  the editor take it back. ---}

      // A direct function SHOULD NOT be used here because this method may be
      // called from a different thread (via `TCustomFilterThread.DoSynchronize`);
      // see https://www.scintilla.org/ScintillaDoc.html#DirectAccess
      SendMessage(Npp.CurrentScintilla, SCI_GRABFOCUS, 0, 0);
    end else begin
      self.UpdateDisplayInfo('');
    end;

    wbIE.LoadDocFromString(ContentStream.Text);

    if pnlHTML.Visible then begin
      Self.AlphaBlend := False;
    end else begin
      Self.AlphaBlend := True;
      Self.AlphaBlendValue := 127;
    end;

    pnlButtons.Enabled := not Self.AlphaBlend;
    RestoreScrollPos(BufferID);
  except
    on E: Exception do begin
ODS('DisplayPreview ### %s: %s', [E.ClassName, StringReplace(E.Message, sLineBreak, '', [rfReplaceAll])]);
      sbrIE.Panels[0].Text := E.Message;
      sbrIE.Visible := True;
    end;
  end;
end {TFrmIEPreview.DisplayPreview};

{ ------------------------------------------------------------------------------------------------ }
procedure TFrmIEPreview.SaveScrollPos;
var
  docEl: IHTMLElement2;
  P: TPoint;
begin
  FScrollTop := -1;
  FScrollLeft := -1;
  if FBufferID = -1 then
    Exit;

  if Assigned(wbIE.Document) and Assigned((wbIE.Document as IHTMLDocument3).documentElement) then begin
    docEl := (wbIE.Document as IHTMLDocument3).documentElement AS IHTMLElement2;
    P.Y := docEl.scrollTop;
    P.X := docEl.scrollLeft;
    FScrollPositions.AddOrSetValue(FBufferID, P);
    ODS('SaveScrollPos[%x]: %dx%d', [FBufferID, P.X, P.Y]);
  end else begin
    FScrollPositions.Remove(FBufferID);
    ODS('SaveScrollPos[%x]: --', [FBufferID]);
  end;
end {TFrmIEPreview.SaveScrollPos};

{ ------------------------------------------------------------------------------------------------ }
procedure TFrmIEPreview.RestoreScrollPos(const BufferID: TBufferID);
var
  P: TPoint;
  docEl: IHTMLElement2;
begin
  {--- MCO 22-01-2013: Look up this buffer's scroll position; if we know one, wait for the page
                          to finish loading, then restore the scroll position. ---}
  if FScrollPositions.TryGetValue(BufferID, P) then begin
    FScrollTop := P.Y;
    FScrollLeft := P.X;
    ODS('RestoreScrollPos[%x]: %dx%d', [BufferID, P.X, P.Y]);
    if (FScrollTop <> -1) and Assigned(wbIE.Document) and Assigned((wbIE.Document as IHTMLDocument3).documentElement) then begin
      docEl := (wbIE.Document as IHTMLDocument3).documentElement as IHTMLElement2;
      docEl.scrollTop := FScrollTop;
      docEl.scrollLeft := FScrollLeft;
      ODS('RestoreScrollPos: done!');
    end;
  end else begin
    ODS('RestoreScrollPos[%x]: --', [BufferID]);
  end;
  FBufferID := BufferID;
end {TFrmIEPreview.RestoreScrollPos};

{ ------------------------------------------------------------------------------------------------ }
procedure TFrmIEPreview.GetDirectFunction;
var
  HScintilla: HWND;
  DirectFuncPtr: NativeInt;
begin
  HScintilla := Npp.CurrentScintilla;
  DirectFuncPtr := SendMessageW(HScintilla, SCI_GETDIRECTFUNCTION, 0, 0);
  FSciDirectPtr := SendMessageW(HScintilla, SCI_GETDIRECTPOINTER, 0, 0);
  if (DirectFuncPtr > 0) and (FSciDirectPtr > 0) then begin
    FSciDirectFunc := TScintillaMessageFnc(DirectFuncPtr);
  end else begin
    FSciDirectFunc := TScintillaMessageFnc(@Windows.SendMessageW);
    FSciDirectPtr := HScintilla;
  end;
end {TFrmIEPreview.GetDirectFunction};

{ ------------------------------------------------------------------------------------------------ }
procedure TFrmIEPreview.ForgetBuffer(const BufferID: TBufferID);
begin
  if FBufferID = BufferID then
    FBufferID := -1;
  if Assigned(FScrollPositions) then begin
    FScrollPositions.Remove(BufferID);
  end;
  ResetTimer;
end {TFrmIEPreview.ForgetBuffer};

{ ------------------------------------------------------------------------------------------------ }
procedure TFrmIEPreview.ReloadSettings;
begin
  with TNppPluginPreviewHTML(Npp).GetSettings() do begin
    FRenderMarkdown := ReadBool('Extensions', 'Markdown', True);
    FRenderWireloom := ReadBool('Extensions', 'Wireloom', True);
    tmrAutorefresh.Interval := ReadInteger('Autorefresh', 'Interval', tmrAutorefresh.Interval);
    Free;
  end;
end {TFrmIEPreview.ReloadSettings};

{ ------------------------------------------------------------------------------------------------ }
procedure TFrmIEPreview.ResetTimer;
begin
  if tmrAutorefresh.Interval <> 0 then begin
    tmrAutorefresh.Enabled := False;
    tmrAutorefresh.Enabled := True;
  end else
    PrevTimerID := SetTimer(Handle, 0, 1000, @PreviewRefreshTimer);
end {TFrmIEPreview.ResetTimer};

{ ------------------------------------------------------------------------------------------------ }
function TFrmIEPreview.DetermineCustomFilter: string;
var
  DocFileName: nppString;
  Filters: TUtf8IniFile;
  Names: TStringList;
  i: Integer;
  Match: Boolean;
  Ext, Language: string;
  DocLanguage: widestring;
  DocLangType, LangType: Integer;
  Extensions: TStringList;
  Filespec: string;
begin
  DocFileName := Npp.GetCurrentBufferPath;

  DocLangType := -1;
  DocLanguage := '';
  Result := String.Empty;

  Filters := TNppPluginPreviewHTML(Npp).GetSettings('Filters.ini');
  Names := TStringList.Create;
  try
    Filters.ReadSections(Names);
    for i := 0 to Names.Count - 1 do begin
      {--- 2013-02-15 Martijn: empty filters should be skipped, and
                      any filter can be disabled by putting a '-' in front of its name. ---}
      if (Length(Names[i]) = 0) or (Names[i][1] = '-') then
        Continue;

      Match := False;

      {--- Martijn 03-03-2013: Test file name ---}
      Filespec := Trim(Filters.ReadString(Names[i], 'Filename', ''));
      if (Filespec <> '') then begin
        // http://docwiki.embarcadero.com/Libraries/XE2/en/System.Masks.MatchesMask#Description
        Match := Match or MatchesMask({$ifdef FPC}UTF8Encode{$endif}(ExtractFileName(DocFileName)), Filespec);
      end;

      {--- MCO 22-01-2013: Test extension ---}
      Ext := Trim(Filters.ReadString(Names[i], 'Extension', ''));
      if (Ext <> '') then begin
        Extensions := TStringList.Create;
        try
          Extensions.CaseSensitive := False;
          Extensions.Delimiter := ',';
          Extensions.DelimitedText := Ext;
          Match := Match or (Extensions.IndexOf({$ifdef FPC}UTF8Encode{$endif}(ExtractFileExt(DocFileName))) > -1);
        finally
          Extensions.Free;
        end;
      end;

      {--- MCO 22-01-2013: Test highlighter language ---}
      Language := Filters.ReadString(Names[i], 'Language', '');
      if Language <> '' then begin
        if DocLangType = -1 then begin
          SendMessage(Npp.NppData.NppHandle, NPPM_GETCURRENTLANGTYPE, WPARAM(0), LPARAM(@DocLangType));
        end;
        if DocLangType > -1 then begin
          if TryStrToInt(Language, LangType) and (LangType = DocLangType) then begin
            Match := True;
          end else begin
            if DocLanguage = '' then begin
              SetLength(DocLanguage, SendMessage(Npp.NppData.NppHandle, NPPM_GETLANGUAGENAME, WPARAM(DocLangType), LPARAM(nil)));
              SetLength(DocLanguage, SendMessage(Npp.NppData.NppHandle, NPPM_GETLANGUAGENAME, WPARAM(DocLangType), LPARAM(PWChar(DocLanguage))));
            end;
            if SameText(Language, {$ifdef FPC}UTF8Encode{$endif}(DocLanguage)) then begin
              Match := True;
            end;
          end;
        end;
      end;

      {$MESSAGE HINT 'TODO: Test lexer — MCO 22-01-2013'}

      if Match then
        SetString(Result, PChar(Names[i]), Length(Names[i]));
    end;
  finally
    Names.Free;
    Filters.Free;
  end;
end {TFrmIEPreview.DetermineCustomFilter};

{ ------------------------------------------------------------------------------------------------ }
function TFrmIEPreview.ExecuteCustomFilter(const FilterName: string; const HTML: WideString; const BufferID: TBufferID): Boolean;
var
  FilterData: TFilterData;
  DocFile: TFileName;
  Filters: TUtf8IniFile;
  BufferEncoding: NativeInt;
begin
  FilterData.Name := FilterName;
  FilterData.BufferID := BufferID;

  DocFile := Npp.GetCurrentBufferPath;
  FilterData.DocFile := DocFile;
  FilterData.Contents := HTML;

  BufferEncoding := SendMessage(Npp.NppData.NppHandle, NPPM_GETBUFFERENCODING, BufferID, 0);
  case BufferEncoding of
    1, 4: FilterData.Encoding := TEncoding.UTF8;
    2, 6: FilterData.Encoding := TEncoding.BigEndianUnicode;
    3, 7: FilterData.Encoding := TEncoding.Unicode;
    5:    FilterData.Encoding := TEncoding.UTF7;
    else  FilterData.Encoding := TEncoding.ANSI;
  end;
  FilterData.UseBOM := BufferEncoding in [1, 2, 3];
  FilterData.Modified := FSciDirectFunc(FSciDirectPtr, SCI_GETMODIFY, 0, 0) <> 0;

  Filters := TNppPluginPreviewHTML(Npp).GetSettings('Filters.ini');
  try
    FilterData.FilterInfo := TStringList.Create;
    Filters.ReadSectionValues(FilterName, FilterData.FilterInfo);
  finally
    Filters.Free;
  end;

  FilterData.OnTerminate := FilterThreadTerminate;

  {--- 2013-01-26 Martijn: Create a new TCustomFilterThread ---}
  FFilterThread := TCustomFilterThread.Create(FilterData);
  Result := Assigned(FFilterThread);
end {TFrmIEPreview.ExecuteCustomFilter};

{ ------------------------------------------------------------------------------------------------ }
procedure TFrmIEPreview.FilterThreadTerminate(Sender: TObject);
begin
ODS('FilterThreadTerminate');
if (Sender as TThread).FatalException is Exception then
begin
  ODS('Fatal %s: "%s"', [((Sender as TThread).FatalException as Exception).ClassName, ((Sender as TThread).FatalException as Exception).Message]);
end else
begin
  { Thread started before the form was visible -- refresh preview }
  if FEnsureRendered then
   ResetTimer
  else if tmrAutorefresh.Interval <> 0 then
   PrevTimerID := SetTimer(Handle, 0, tmrAutorefresh.Interval, @PreviewRefreshTimer);
end;
  FFilterThread := nil;
  FThreadQueueFront := (FThreadQueueFront + 1) mod Length(FThreadQueue);
  SendMessage(Npp.CurrentScintilla, SCI_GRABFOCUS, 0, 0);
end {TFrmIEPreview.FilterThreadTerminate};


{ ------------------------------------------------------------------------------------------------ }
procedure TFrmIEPreview.btnAboutClick(Sender: TObject);
begin
  (npp as TNppPluginPreviewHTML).CommandShowAbout;
end {TFrmIEPreview.btnAboutClick};

{ ------------------------------------------------------------------------------------------------ }
procedure TFrmIEPreview.btnCloseClick(Sender: TObject);
begin
  self.Hide;
end {TFrmIEPreview.btnCloseClick};

{ ------------------------------------------------------------------------------------------------ }
// special hack for input forms
// This is the best possible hack I could came up for
// memo boxes that don't process enter keys for reasons
// too complicated... Has something to do with Dialog Messages
// I sends a Ctrl+Enter in place of Enter
procedure TFrmIEPreview.FormKeyPress(Sender: TObject;
  var Key: Char);
begin
//  if (Key = #13) and (self.Memo1.Focused) then self.Memo1.Perform(WM_CHAR, 10, 0);
end;

{ ------------------------------------------------------------------------------------------------ }
// Docking code calls this when the form is hidden by either "x" or self.Hide
procedure TFrmIEPreview.FormHide(Sender: TObject);
begin
  SaveScrollPos;
  SendMessage(self.Npp.NppData.NppHandle, NPPM_SETMENUITEMCHECK, self.CmdID, 0);
{$ifdef FPC}
  self.Visible := False;
{$endif}
end;

{ ------------------------------------------------------------------------------------------------ }
procedure TFrmIEPreview.FormDock(Sender: TObject);
begin
  ResetTimer;
end;

{ ------------------------------------------------------------------------------------------------ }
procedure TFrmIEPreview.FormFloat(Sender: TObject);
begin
  if pnlButtons.Enabled then
    ResetTimer;
end;

{ ------------------------------------------------------------------------------------------------ }
procedure TFrmIEPreview.FormShow(Sender: TObject);
begin
  inherited;
  ToggleDarkMode;
  ReloadSettings;
  SendMessage(self.Npp.NppData.NppHandle, NPPM_SETMENUITEMCHECK, self.CmdID, 1);
  FEnsureRendered := True;
  FReloadDOM := True;
  ResetTimer;
end;

{ ------------------------------------------------------------------------------------------------ }
function TFrmIEPreview.TransformXMLToHTML(const XML: WideString): WideString;
  { - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - }
  function CreateDOMDocument: OleVariant;
  var
    RegKey: TRegistry;
    RegValues: TStringList;
    I: Integer;
    nVersion: Integer;
  begin
    Result := EmptyWideStr;
    VarClear(Result);
    RegValues := TStringList.Create;
    RegKey := TRegistry.Create;
    try
      RegKey.RootKey := HKEY_CLASSES_ROOT;
      if RegKey.OpenKeyReadOnly('CLSID\{2933BF90-7B36-11D2-B20E-00C04F983E60}\VersionList') then
        RegKey.GetValueNames(RegValues);
      if RegValues.Count <> 0 then begin
        for i := RegValues.Count - 1 downto 0 do
        begin
          Result := CreateOleObject(Format('MSXML2.DOMDocument.%s', [RegValues[i]]));
          if not VarIsClear(Result) and TryStrToInt(Copy(RegValues[i], 1, 1), nVersion) then
            Break;
        end;
      end;
      try
        if not VarIsClear(Result) then begin
          if nVersion >= 4 then begin
            Result.setProperty('NewParser', True);
          end;
          if nVersion >= 6 then begin
            Result.setProperty('AllowDocumentFunction', True);
            Result.setProperty('AllowXsltScript', True);
            Result.setProperty('ResolveExternals', True);
            Result.setProperty('UseInlineSchema', True);
            Result.setProperty('ValidateOnParse', False);
          end;
        end;
      except
        VarClear(Result);
      end;
    finally
      RegKey.Free;
      RegValues.Free;
    end;
  end {CreateDOMDocument};
  { - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - }
var
  bMethodHTML: Boolean;
  xDoc, xPI, xStylesheet, xOutput: OleVariant;
  rexHref: TRegExpr;
begin
  Result := PLACEHOLDER_CONTENT;
  try
    try
      {--- MCO 30-05-2012: Check to see if there's an xml-stylesheet to convert the XML to HTML. ---}
      xDoc := CreateDOMDocument;
      if VarIsClear(xDoc) then Exit;
      if not xDoc.LoadXML(XML) then Exit;

      xPI := xDoc.selectSingleNode('//processing-instruction("xml-stylesheet")');
      if VarIsClear(xPI) then Exit;

      rexHref := TRegExpr.Create;
      try
        rexHref.ModifierI := False;
        rexHref.Expression := '(^|\s+)href=["'']([^"'']*?)["'']';
        if not rexHref.Exec(xPI.nodeValue) then Exit;

        xStylesheet := CreateDOMDocument;
        if not xStylesheet.Load(rexHref.Match[2]) then Exit;
      finally
        rexHref.Free;
      end;

      bMethodHTML := SameText(xDoc.documentElement.nodeName, 'html');
      if not bMethodHTML then begin
        xStylesheet.setProperty('SelectionNamespaces', 'xmlns:xsl="http://www.w3.org/1999/XSL/Transform"');
        xOutput := xStylesheet.selectSingleNode('/*/xsl:output');
        if VarIsClear(xOutput) then
          Exit;

        bMethodHTML := SameStr(VarToStrDef(xOutput.getAttribute('method'), 'xml'), 'html');
      end;
      if not bMethodHTML then Exit;

      Result := xDoc.transformNode(xStylesheet.documentElement);
    except
      on E: Exception do begin
        {--- MCO 30-05-2012: Ignore any errors; we weren't able to perform the transformation ---}
        Result := WideFormat('<html><title>Error transforming XML to HTML</title><body><pre style="color: red">%s</pre></body></html>',
          [StringReplace(E.Message, '<', '&lt;', [rfReplaceAll])]);
      end;
    end;
  finally
    VarClear(xOutput);
    VarClear(xStylesheet);
    VarClear(xPI);
    VarClear(xDoc);
  end;
end {TFrmIEPreview.TransformXMLToHTML};

{ ------------------------------------------------------------------------------------------------ }
procedure TFrmIEPreview.ExportHTML;
const
  STRIP_LOCAL_CONTENT_JS =
    '(function() {' +
    '  var doc = document.cloneNode(true).querySelector("html");' +
    '  var _base = doc.querySelector("head base");' +
    '  var toArray = function toArray2(obj) {' +
    '    return Array.prototype.slice.call(obj);' +
    '  };' +
    '  try {' +
    '    if (_base) {' +
    '      var ts = "Exported " + (new Date()).toISOString();' +
    '      doc.querySelector("head").replaceChild(document.createComment(ts), _base);' +
    '    }' +
    '    toArray(doc.querySelectorAll("script")).forEach(function(s) {' +
    '      return s.parentNode.removeChild(s);' +
    '    });' +
    '    toArray(doc.querySelectorAll("link")).forEach(function(s) {' +
    '      if (s.href.indexOf("file:///") > -1) {' +
    '        s.parentNode.removeChild(s);' +
    '      }' +
    '    });' +
    '  } catch (_) {' +
    '  }' +
    '  var getDocType = function getDocType2() {' +
    '    if (!document.doctype || !document.doctype.publicId) {' +
    '      return "<!DOCTYPE html>";' +
    '    } else if (document.doctype && !document.doctype.systemId) {' +
    '      return "<!DOCTYPE html PUBLIC \"".concat(document.doctype.publicId, "\"");' +
    '    } else {' +
    '      return "<!DOCTYPE html PUBLIC \"".concat(document.doctype.publicId, "\" \"").concat(document.doctype.systemId, "\">");' +
    '    }' +
    '  };' +
    '  var _attrs = toArray(doc.attributes).map(function(a) {' +
    '    return "".concat(a.name, "=\"").concat(a.nodeValue, "\"");' +
    '  }).join(" ");' +
    '  var _export = document.createElement("div");' +
    '  _export.id = "for_export";' +
    '  _export.style.visibility = "hidden";' +
    '  document.body.appendChild(_export);'+
    '  _export.innerText = "".concat(getDocType(), "\n<").concat(("html " + _attrs).trim(), ">\n").concat(doc.innerHTML, "\n</html>\n");' +
    '})();';
var
  DOM: IHTMLDocument3;
  ExportContent: IHTMLElement;
  HtmlString: WideString;
begin
  try
    ExecuteScript(STRIP_LOCAL_CONTENT_JS);
    if Assigned(wbIE.Document) then
    begin
      DOM := wbIE.Document as IHTMLDocument3;
      ExportContent := DOM.getElementById('for_export') as IHTMLElement;
      if Assigned(ExportContent) then
      begin
        HtmlString := VarToWideStrDef(ExportContent.InnerText, EmptyWideStr);
        if HtmlString = '' then
          MessageBoxW(0, 'HTML could not be exported!', PWChar('Export HTML'), MB_ICONERROR)
        else
          SaveHTML(HtmlString);
      end;
    end;
  finally
    ExecuteScript('var _export=document.getElementById("export");if(_export!==null){document.body.removeChild(_export);}');
  end;
end {TFrmIEPreview.ExportHTML};

{ ------------------------------------------------------------------------------------------------ }
procedure TFrmIEPreview.SaveHTML(const Html: WideString);
var
  ExportFileName: array[0..MAX_PATH] of nppChar;
begin
  SendMessage(Npp.NppData.NppHandle, NPPM_GETNAMEPART, MAX_PATH, LPARAM(@ExportFileName[0]));
  dlgExportHTML.FileName := UTF8Encode(WideFormat('%s%s', [ExportFileName, dlgExportHTML.DefaultExt]));
  if dlgExportHTML.Execute then begin
    with TUnicodeStream.Create() do begin
      try
        Text := Html;
        SaveToFile(UTF8ToString(dlgExportHTML.FileName));
      finally
        Free;
      end;
    end;
  end;
end {TFrmIEPreview.SaveHTML};

{ ------------------------------------------------------------------------------------------------ }
procedure TFrmIEPreview.wbIEBeforeNavigate2(ASender: TObject; const pDisp: IDispatch; const URL,
  Flags, TargetFrameName, PostData, Headers: OleVariant; var Cancel: WordBool);
var
  Handle: HWND;
begin
  if not SameText(URL, 'about:blank') and not StartsText('javascript:', URL) then begin
    if Assigned(Npp) then
      Handle := Npp.NppData.NppHandle
    else
      Handle := 0;
    ShellExecute(Handle, nil, PChar(VarToStr(URL)), nil, nil, SW_SHOWDEFAULT);
    Cancel := True;
  end;
end;

{ ------------------------------------------------------------------------------------------------ }
procedure TFrmIEPreview.wbIEDocumentComplete(ASender: TObject; const pDisp: IDispatch;
  const URL: OleVariant);
var
  docEl: IHTMLElement2;
begin
  if (FScrollTop <> -1) and Assigned(wbIE.Document) and Assigned((wbIE.Document as IHTMLDocument3).documentElement) then begin
    docEl := (wbIE.Document as IHTMLDocument3).documentElement as IHTMLElement2;
    docEl.scrollTop := FScrollTop;
    docEl.scrollLeft := FScrollLeft;
    FScrollTop := -1;
    FScrollLeft := -1;
  end;
end {TFrmIEPreview.wbIEDocumentComplete};

{ ------------------------------------------------------------------------------------------------ }
procedure TFrmIEPreview.wbIENewWindow3(ASender: TObject; var ppDisp: IDispatch;
  var Cancel: WordBool; dwFlags: Cardinal; const bstrUrlContext, bstrUrl: WideString);
var
  Handle: HWND;
begin
  if not WideSameText(bstrUrl, 'about:blank') and not WideSameText('javascript:', Copy(bstrURL, 1, 11)) then begin
    if Assigned(Npp)  then
      Handle := Npp.NppData.NppHandle
    else
      Handle := 0;
    ShellExecuteW(Handle, nil, PWideChar(bstrUrl), nil, nil, SW_SHOWDEFAULT);
  end;
  Cancel := True;
end;

{ ------------------------------------------------------------------------------------------------ }
procedure TFrmIEPreview.wbIEStatusBar(ASender: TObject; StatusBar: WordBool);
begin
  sbrIE.Visible := StatusBar;
end;

{ ------------------------------------------------------------------------------------------------ }
procedure TFrmIEPreview.wbIEStatusTextChange(ASender: TObject; const Text: WideString);
begin
  sbrIE.Panels[0].Text := {$ifdef FPC}UTf8Encode{$endif}(Text);
  sbrIE.Visible := Length(Text) > 0;
  if sbrIE.Visible then
  sbrIE.Invalidate;
end;

{ ------------------------------------------------------------------------------------------------ }
procedure TFrmIEPreview.wbIETitleChange(ASender: TObject; const Text: WideString);
begin
  inherited;
  self.UpdateDisplayInfo({$ifdef FPC}UTF8Encode{$endif}(WideStringReplace(Text, 'about:blank', '', [rfReplaceAll])));
end;

{ ------------------------------------------------------------------------------------------------ }
procedure TFrmIEPreview.ExecuteScript(const Code: WideString);
var
  ParentWnd: IHTMLWindow2;
begin
  if Assigned(wbIE.Document) then
  begin
    ParentWnd := (wbIE.Document as IHTMLDocument2).ParentWindow as IHTMLWindow2;
    if Assigned(ParentWnd) then
      ParentWnd.execScript(Code, 'javascript');
  end;
end;

////////////////////////////////////////////////////////////////////////////////////////////////////
initialization

finalization
  if Assigned(frmIEPreview) then
    KillTimer(frmIEPreview.Handle, frmIEPreview.PrevTimerID);

end.
