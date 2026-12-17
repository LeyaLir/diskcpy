unit main;

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, FileUtil, Forms, Controls, Graphics, Dialogs, StdCtrls,
  ComCtrls, ExtCtrls, DefaultTranslator,
  {$IFDEF WINDOWS} windows, JwaWinIoctl, registry,
  {$ELSE}iconvenc, BaseUnix,{$ENDIF}
  LCLProc, zstream, Masks, LCLIntf, LazUTF8, LazFileUtils;

type

  { TCopyThread }

  TCopyThread = class(TThread)
  private
    {$IFDEF WINDOWS}
    src,dst:THandle;
    {$ENDIF}
    off:int64;
    fSrcFile,fDstFile:string;
    fSrcSize,fDstSize:int64;
    fDstIsFile,fSrcIsFile:boolean;
    fDialogResult:integer;
    procedure UpdateInfos;
    procedure NoSpaceLeft;
    procedure SourceDstExists;
    procedure LessSpace;
    procedure CopyFinished;
  protected
    procedure Execute; override;
    procedure DoTerminate; override;
  public
    procedure SetFiles(SrcFile, DstFile: string; SrcIsFile, DstIsFile: boolean);
  end;

  { TForm1 }

  TForm1 = class(TForm)
    Button1: TButton;
    Button2: TButton;
    Button3: TButton;
    Button4: TButton;
    Button5: TButton;
    Button6: TButton;
    ComboBox1: TComboBox;
    ComboBox2: TComboBox;
    ComboBox3: TComboBox;
    Label1: TLabel;
    Label2: TLabel;
    ListView1: TListView;
    OpenDialog1: TOpenDialog;
    Panel1: TPanel;
    ProgressBar1: TProgressBar;
    SaveDialog1: TSaveDialog;
    StatusBar1: TStatusBar;
    procedure Button1Click(Sender: TObject);
    procedure Button2Click(Sender: TObject);
    procedure Button3Click(Sender: TObject);
    procedure Button4Click(Sender: TObject);
    procedure Button5Click(Sender: TObject);
    procedure Button6Click(Sender: TObject);
    procedure ComboBox1GetItems(Sender: TObject);
    procedure ComboBox1Select(Sender: TObject);
    procedure ComboBox2Select(Sender: TObject);
    procedure CopyThreadTerminate(Sender: TObject);
    procedure FormActivate(Sender: TObject);
    procedure FormCreate(Sender: TObject);
    procedure FormDestroy(Sender: TObject);
    procedure FormResize(Sender: TObject);
    procedure FormShow(Sender: TObject);
    procedure ListView1Resize(Sender: TObject);
    procedure OpenDialog1TypeChange(Sender: TObject);
    procedure SaveDialog1TypeChange(Sender: TObject);
  private
    fSrcFile,fDstFile:string;
    fSector:integer;
    fCopyThread:TCopyThread;
    fDevices:TStringList;
    function GetFilterExt(Filter: string; FilterIndex: integer): String;
    Procedure ReadSector;
    Procedure UpdateDevices(Sender: TObject);
    Procedure UpdateQemu();
    { private declarations }
  public
    { public declarations }
  end; 

var
  Form1: TForm1; 

{$IFNDEF WINDOWS}
function GetValueFromFile(afile: string):string;
{$ENDIF}

implementation

uses
{$IFDEF WINDOWS}
  SetupAPI;
{$ELSE}
  Unix, unixtype;
{$ENDIF}

resourcestring
  rsCopyed='Copyed %dKB';
  rsSourceDstExists='Copy failed, check if source and destination exists and ready!';
  rsSourceMoreThanDest='The source is more large than destination, copy may failure! Proceed otherwise?';
  rsDstHasNoSpaceLeft='Copy failed, check if destination has needing space!';
  rsCopyFinished='Copying finished sucessfully!';
  rsSector='Sector: %d';
  rsFile='File...';
  rsShowSectors='Show sectors';
  rsHideSectors='Hide sectors';
  rsDriveRewrite='Are you really want to copy media? This will may erase all data on destination!';
  rsFileRewrite='Are you really want to copy media? This will may erase destination file!';
  rsCancel = 'Cancel';
  rsCopy = 'Copy';

{ TCopyThread }

procedure TCopyThread.UpdateInfos;
begin
  Form1.Statusbar1.Panels[0].Text:=Format(rsCopyed,[off div 1024]);
  Form1.ProgressBar1.Position:=Round(off/fSrcSize*100);
end;

procedure TCopyThread.NoSpaceLeft;
begin
  fDialogResult:=MessageDlg(rsDstHasNoSpaceLeft,mtError,[mbOK],0);
end;

procedure TCopyThread.SourceDstExists;
begin
  fDialogResult:=MessageDlg(rsSourceDstExists,mtError,[mbOK],0);
end;

procedure TCopyThread.LessSpace;
begin
  fDialogResult:=MessageDlg(rsSourceMoreThanDest,mtWarning,mbYesNo,0);
end;

procedure TCopyThread.CopyFinished;
begin
  fDialogResult:=MessageDlg(rsCopyFinished,mtInformation,[mbOK],0);
end;

procedure TCopyThread.Execute;
var
  buff:array[0..1*1024*1024-1] of byte;
//  buff:array[0..511] of byte;
  r,r1:dword;
  bResult:boolean;
  {$IFDEF WINDOWS}
  pdg:DISK_GEOMETRY;
  {$ENDIF}
  spc,pbs,nfc,tnc:longword;
  srcs,dsts:TFileStream;
  srce,dste:boolean;
  srcst:Tdecompressionstream;
  dstst:Tcompressionstream;
  sz:qword;
  {$IFNDEF WINDOWS}
  afsinfo:TStatfs;
  {$ENDIF}
begin
  {$IFDEF WINDOWS}
  if not fSrcIsFile then
  begin
    src:=CreateFileW(PWideChar(UTF8Decode(fSrcFile)),GENERIC_READ,FILE_SHARE_READ or FILE_SHARE_WRITE,
    nil,OPEN_EXISTING,FILE_FLAG_RANDOM_ACCESS,0);
    srce:=src<>INVALID_HANDLE_VALUE;
  end else
  {$ENDIF}
  begin
    srce:=FileExistsUTF8(fSrcFile);
    if srce then
    begin
      srcs:=TFileStream.Create(UTF8ToSys(fSrcFile),fmOpenRead);
    end;
  end;
  {$IFDEF WINDOWS}
  if not fDstIsFile then
  begin
    dst:=CreateFileW(PWideChar(UTF8Decode(fDstFile)),GENERIC_WRITE,FILE_SHARE_READ or FILE_SHARE_WRITE,
    nil,OPEN_EXISTING,FILE_FLAG_RANDOM_ACCESS,0);
    dste:=dst<>INVALID_HANDLE_VALUE;
  end else
  {$ENDIF}
  begin
    DeleteFileUTF8(fDstFile);
    dsts:=TFileStream.Create(UTF8ToSys(fDstFile),fmCreate);
    dste:=true;
  end;
  if not (srce and dste) then
  begin
    Synchronize(@SourceDstExists);
  end else
  begin
    {$IFDEF WINDOWS}
    if fSrcIsFile then
    begin
    {$ENDIF}
      if UTF8LowerCase(ExtractFileExt(fSrcFile))='.imgz' then
      begin
        srcs.Read(sz,sizeof(sz));
        srcst:=Tdecompressionstream.create(srcs,false);
        fSrcSize:=sz;
      end else
      begin
        srcst:=nil;
        {$IFNDEF WINDOWS}
        if pos('/dev/',fSrcFile)=1 then
        begin
          fSrcSize:=StrToInt(GetValueFromFile('/sys/block/'+ExtractFileName(fSrcFile)+'/size'))*512;
        end else
        {$ENDIF}
        fSrcSize:=FileSize(Utf8ToSys(fSrcFile));
      end;
    {$IFDEF WINDOWS}
    end else
    begin
      bResult:=DeviceIoControl(src,IOCTL_DISK_GET_DRIVE_GEOMETRY,nil,0,@pdg,sizeof(pdg),r,nil);
      if bResult then
        fSrcSize := (pdg.Cylinders.QuadPart * pdg.TracksPerCylinder * pdg.SectorsPerTrack * pdg.BytesPerSector)
      else
        fSrcSize:=0;
    end;
    {$ENDIF}
    if fDstIsFile then
    begin
      {$IFDEF WINDOWS}
      GetDiskFreeSpaceW(PWideChar(UTF8Decode(ExtractFileDrive(fDstFile))),spc,pbs,nfc,tnc);
      fDstSize := round(spc*pbs*double(nfc));
      {$ELSE}
      fpStatFS(PChar(Utf8ToSys(fDstFile)),@afsinfo);
      fDstSize:=afsinfo.bavail*afsinfo.bsize;
      {$ENDIF}
    end else
    begin
      {$IFDEF WINDOWS}
      bResult:=DeviceIoControl(dst,IOCTL_DISK_GET_DRIVE_GEOMETRY,nil,0,@pdg,sizeof(pdg),r,nil);
      if bResult then
        fDstSize := (pdg.Cylinders.QuadPart * pdg.TracksPerCylinder * pdg.SectorsPerTrack * pdg.BytesPerSector)
      else
      begin
        fDstSize:=0;
      end;
      {$ELSE}
      if pos('/dev/',fDstFile)=1 then
      begin
        fDstSize:=StrToInt(GetValueFromFile('/sys/block/'+ExtractFileName(fDstFile)+'/size'))*512;
      end else
        fDstSize:=FileSize(Utf8ToSys(fDstFile));
      {$ENDIF}
    end;
    if fSrcSize>fDstSize then
    begin
      Synchronize(@LessSpace);
      if fDialogResult<>mrYes then exit;
    end;
    sz:=Round(fSrcSize);
    off:=0;
    if fDstIsFile then
      if UTF8LowerCase(ExtractFileExt(fDstFile))='.imgz' then
      begin
        dsts.Write(sz,SizeOf(sz));
        dstst:=Tcompressionstream.create(clmax,dsts,false)
      end else
        dstst:=nil;
    Synchronize(@UpdateInfos);
    {$IFDEF WINDOWS}
    if fSrcIsFile then
    begin
    {$ENDIF}
      if srcst<>nil then
        r:=srcst.Read(buff,length(buff))
      else
        r:=srcs.Read(buff,length(buff));
      srce:=r>0;
    {$IFDEF WINDOWS}
    end else
      srce:=ReadFile(src,buff,length(buff),r,nil);
    {$ENDIF}
    if srce then
    while (not Terminated) and (r>0){(off<fSrcSize)} do
    begin
      //if off+r>fSrcSize then
      //  r:=fSrcSize-off;
      r1:=0;
      {$IFDEF WINDOWS}
      if fDstIsFile then
      begin
      {$ENDIF}
        if dstst<>nil then
          r1:=dstst.Write(buff,r)
        else
          r1:=dsts.Write(buff,r);
        dste:=r1>0;
      {$IFDEF WINDOWS}
      end else
      begin
        FileSeek(dst,off,fsFromBeginning);
        dste:=WriteFile(dst,buff,r,r1,nil);
      end;
      {$ENDIF}
      off:=off+r;
      if (off div 1024) mod 5 = 0 then
        Synchronize(@UpdateInfos);
      if r1<>r then
      begin
        Synchronize(@NoSpaceLeft);
        break;
      end;
      if r<length(buff) then
        r:=0
      else
        {$IFDEF WINDOWS}
        if fSrcIsFile then
        begin
        {$ENDIF}
          if srcst<>nil then
            r:=srcst.Read(buff,length(buff))
          else
            r:=srcs.Read(buff,length(buff));
          srce:=r>0;
        {$IFDEF WINDOWS}
        end else
        begin
          FileSeek(src,off,fsFromBeginning);
          srce:=ReadFile(src,buff,length(buff),r,nil);
        end;
        {$ENDIF}
    end;
    Synchronize(@UpdateInfos);
    if fSrcIsFile then
    begin
      if srcst<>nil then
        srcst.Free;
      srcs.Free;
    end;
    if fDstIsFile then
    begin
      if dstst<>nil then
      begin
        dstst.flush;
        dstst.Free;
      end;
      dsts.Free;
    end else
    begin
      {$IFDEF WINDOWS}
      FlushFileBuffers(dst);
      {$ELSE}
      r:=FpOpen(UTF8ToSys(fDstFile),fmOpenReadWrite);
      fpfsync(r);
      FpClose(r);
      {$ENDIF}
    end;
    if off>=fSrcSize then
      Synchronize(@CopyFinished);
  end;
end;

procedure TCopyThread.DoTerminate;
begin
  inherited DoTerminate;
  {$IFDEF WINDOWS}
  if not fSrcIsFile then
    if src<>INVALID_HANDLE_VALUE then
      CloseHandle(src);
  if not fDstIsFile then
    if dst<>INVALID_HANDLE_VALUE then
      CloseHandle(dst);
  {$ENDIF}
end;

procedure TCopyThread.SetFiles(SrcFile, DstFile: string; SrcIsFile, DstIsFile:boolean);
begin
  fSrcFile:=SrcFile;
  fDstFile:=DstFile;
  fDstIsFile:=DstIsFile;
  fSrcIsFile:=SrcIsFile;
end;

{$R *.lfm}

{ TForm1 }

procedure TForm1.ListView1Resize(Sender: TObject);
begin
  ListView1.Column[0].Width:=ListView1.ClientWidth-ListView1.Column[1].Width-40;
end;

function TForm1.GetFilterExt(Filter:string;FilterIndex:integer): String;
var
  ParsedFilter: TParseStringList;
begin
  Result := '';

  ParsedFilter := TParseStringList.Create(Filter, '|');
  try
    if (FilterIndex > 0) and (FilterIndex * 2 <= ParsedFilter.Count) then
    begin
      Result := AnsiLowerCase(ParsedFilter[FilterIndex * 2 - 1]);
      // remove *.*
      if (Result <> '') and (Result[1] = '*') then Delete(Result, 1, 1);
      if (Result <> '') and (Result[1] = '.') then Delete(Result, 1, 1);
      if (Result <> '') and (Result[1] = '*') then Delete(Result, 1, 1);
      // remove all after ;
      if Pos(';', Result) > 0 then Delete(Result, Pos(';', Result), MaxInt);
    end;

    if Result = '' then Result := '';
  finally
    ParsedFilter.Free;
  end;
end;

procedure TForm1.OpenDialog1TypeChange(Sender: TObject);
begin
end;

procedure TForm1.SaveDialog1TypeChange(Sender: TObject);
begin
  SaveDialog1.DefaultExt:='.'+GetFilterExt(SaveDialog1.Filter,SaveDialog1.FilterIndex);
end;

procedure TForm1.ReadSector;
var
  i:integer;
  hDevice:THandle;
  r:dword;
  buff:array[0..511] of byte;
  s1,s2,s3:string;
  li:TListItem;
begin
  ListView1.Items.Clear;
  {$IFDEF WINDOWS}
  hDevice:=CreateFileW(PWideChar(UTF8Decode(fSrcFile)),GENERIC_READ,FILE_SHARE_READ,
    nil,OPEN_EXISTING,FILE_FLAG_RANDOM_ACCESS,0);
  if hDevice<>INVALID_HANDLE_VALUE then
  {$ELSE}
  hdevice:=FileOpen(UTF8ToSys(fSrcFile),fmOpenRead);
  if hDevice<>-1 then
  {$ENDIF}
  begin
    FileSeek(hDevice,fSector*512,fsFromBeginning);
    {$IFDEF WINDOWS}
    if ReadFile(hDevice,buff,512,r,nil) then
    {$ELSE}
    r:=FileRead(hDevice,buff,512);
    if r>0 then
    {$ENDIF}
    begin
      s1:='';
      s2:='';
      for i:=0 to r-1 do
      begin
        s1:=s1+inttohex(buff[i],2)+' ';
        if buff[i]<>0 then
        begin
          {$IFNDEF WINDOWS}
          Iconvert(Chr(buff[i]),s3,'cp866','utf-8');
          {$ENDIF}
          s2:=s2+{$IFDEF WINDOWS}AnsiToUTF8(Chr(buff[i])){$ELSE}s3{$ENDIF}
        end else
          s2:=s2+'.';
        if ((i+1) mod 8 = 0) and ((i+1) mod 16 <> 0) then
          s1:=s1+'  ';
        if ((i+1) mod 16 = 0) then
        begin
          li:=ListView1.Items.Add;
          li.Caption:=s1;
          li.SubItems.Add(s2);
          s1:='';
          s2:='';
        end;
      end;
      li:=ListView1.Items.Add;
      li.Caption:=s1;
      li.SubItems.Add(s2);
      Statusbar1.Panels[0].Text:=Format(rsSector,[fSector]);
    end else
      Dec(fSector);
    {$IFDEF WINDOWS}
    CloseHandle(hDevice);
    {$ELSE}
    FileClose(hDevice);
    {$ENDIF}
  end;
end;

{$IFDEF WINDOWS}
function SetupDiGetDeviceInterfaceDetail(DeviceInfoSet:HDEVINFO;const DeviceInterfaceData:TSPDeviceInterfaceData;
    DeviceInterfaceDetailData:PSPDeviceInterfaceDetailData;DeviceInterfaceDetailDataSize:DWORD;
    var RequiredSize:DWORD; DeviceInfoData:PSPDevInfoData):BOOL; stdcall; external SetupApiModuleName name 'SetupDiGetDeviceInterfaceDetailW';

function GetDevicePath(PnPHandle: HDEVINFO; const DevData: TSPDeviceInterfaceData; var Description: string): string;
var
  BytesReturned: DWORD;
  DevInfo: TSPDevInfoData;
  DetailData: TSPDeviceInterfaceDetailData;
  DeviceInstanceStr:string;
  RegDataType: DWORD;
  Buffer: array [0..512] of CHAR;
  ret: bool;
begin
  Result := '';
  Description := '';
  BytesReturned := 0;
  DeviceInstanceStr := '';
  SetupDiGetDeviceInterfaceDetail(PnPHandle, DevData, nil, 0, BytesReturned, nil);
  DetailData.cbSize:=sizeof(DetailData.cbSize)+4;
  DevInfo.cbSize:=sizeof(DevInfo);
  ret := SetupDiGetDeviceInterfaceDetail(PnPHandle, DevData, @DetailData, sizeof(DetailData), BytesReturned, @DevInfo);
  if ret then
    DeviceInstanceStr := UTF8UpperCase(UTF8Encode(WideString(PWideChar(PChar(DetailData.DevicePath)))));
  Result := DeviceInstanceStr;
  BytesReturned := 0;
  RegDataType := 0;
  Buffer[0] := #0;
  Buffer[1] := #0;
  SetupDiGetDeviceRegistryProperty(PnPHandle, DevInfo, SPDRP_FRIENDLYNAME,
    RegDataType, PByte(@Buffer[0]), SizeOf(Buffer), BytesReturned);
  Description := UTF8Encode(WideString(PWideChar(PChar(Buffer))));
  if Result<>'' then exit;
  BytesReturned := 0;
  RegDataType := 0;
  Buffer[0] := #0;
  Buffer[1] := #0;
  SetupDiGetDeviceRegistryProperty(PnPHandle, DevInfo, SPDRP_DEVICEDESC,
    RegDataType, PByte(@Buffer[0]), SizeOf(Buffer), BytesReturned);
  Description := UTF8Encode(WideString(PWideChar(PChar(Buffer))));
end;
{$ELSE}
function GetValueFromFile(afile: string):string;
var
  i:integer;
  s:TStream;
  Buffer:PChar;
begin
  result:='';
  if not FileExistsUTF8(afile) then exit;
  s:=TFileStream.Create(afile,fmOpenRead);
  Buffer:=GetMem(s.Size);
  s.Read(Buffer^,s.Size);
  result:=Buffer;
  Freemem(Buffer);
  i:=pos(#10,result);
  result:=Trim(Copy(result,1,i-1));
  s.Free;
end;
{$ENDIF}

procedure TForm1.UpdateDevices(Sender: TObject);
var
  {$IFDEF WINDOWS}
  DrivePnPHandle: HDEVINFO;
  DeviceNumber:DWORD;
  DevData: TSPDeviceInterfaceData;
  RES:BOOL;
  DiskSize:double;
  pdg:DISK_GEOMETRY;
  devfilename:string;
  devname:string;
  devfile:THandle;
  disknumber:STORAGE_DEVICE_NUMBER;
  DiskGuid:TGUID;
  r:dword;
  {$ELSE}
  i,j,r:integer;
  fsr,subsr:TSearchRec;
  smodel,ssize:string;
//  sremovable:string;
  {$ENDIF}
begin
  fDevices.Clear;
  ComboBox1.Clear;
  ComboBox1.Items.AddObject(rsFile,TObject(-1));

  {$IFDEF WINDOWS}
  DiskGuid := GUID_DEVINTERFACE_DISK;
  DrivePnPHandle := SetupDiGetClassDevs(@DiskGuid, nil, 0, DIGCF_PRESENT or DIGCF_DEVICEINTERFACE);
  if DrivePnPHandle <> INVALID_HANDLE_VALUE then
  begin
    DeviceNumber := 0;
    repeat
      DevData.cbSize := SizeOf(TSPDeviceInterfaceData);
      RES := SetupDiEnumDeviceInterfaces(DrivePnPHandle, nil, DiskGuid, DeviceNumber, DevData);
      if (RES) then
      begin
        devfilename:=GetDevicePath(DrivePnPHandle, DevData, devname);
        devfile:=CreateFileW(PWideChar(UTF8Decode(devfilename)),0,FILE_SHARE_READ,
                 nil,OPEN_EXISTING,0,0);
        DiskSize:=0;
        if DeviceIoControl(devfile, IOCTL_DISK_GET_DRIVE_GEOMETRY,nil,0,@pdg,sizeof(pdg),r,nil) then
          DiskSize := (pdg.Cylinders.QuadPart * pdg.TracksPerCylinder * pdg.SectorsPerTrack * pdg.BytesPerSector);
//        if DeviceIoControl(devfile, IOCTL_STORAGE_GET_DEVICE_NUMBER,nil,0,@diskNumber, sizeof(STORAGE_DEVICE_NUMBER), r, nil) then
//          devfilename := '\\?\PhysicalDrive'+inttostr(disknumber.DeviceNumber);
        CloseHandle(devfile);
        ComboBox1.Items.AddObject(devname+' - '+IntToStr(Round(DiskSize/1024/1024))+'MB',TObject(PtrInt(fDevices.Add(devfilename))));
        Inc(DeviceNumber);
      end;
    until not RES;
    SetupDiDestroyDeviceInfoList(DrivePnPHandle);
  end;
  {$ELSE}
  r:=FindFirstUTF8('/sys/class/scsi_disk/*',faDirectory,fsr);
  while r=0 do
  begin
    if (fsr.Name<>'.') and (fsr.Name<>'..') and ((fsr.Attr and faDirectory)=faDirectory) then
    begin
      j:=FindFirstUTF8('/sys/class/scsi_disk/'+fsr.Name+'/device/block/*',faDirectory,subsr);
      while j=0 do
      begin
        if (subsr.Name<>'.') and (subsr.Name<>'..') and ((subsr.Attr and faDirectory)=faDirectory) then
        begin
          smodel:=GetValueFromFile('/sys/class/scsi_disk/'+fsr.Name+'/device/model');
          ssize:=GetValueFromFile('/sys/class/scsi_disk/'+fsr.Name+'/device//block/'+subsr.Name+'/size');
//          sremovable:=GetValueFromFile('/sys/class/scsi_disk/'+fsr.Name+'/device/block/'+subsr.Name+'/removable');
//          if(sremovable='1') then
            ComboBox1.Items.AddObject(smodel+' - '+floattostr(round(strtoint(ssize)*512/1048576*10)/10)+'MB (/dev/'+subsr.Name+')',TObject(Pointer(fDevices.Add('/dev/'+subsr.Name))));
        end;
        j:=FindNextUTF8(subsr);
      end;
      FindCloseUTF8(subsr);
    end;
    r:=FindNextUTF8(fsr);
  end;
  FindCloseUTF8(fsr);
  {$ENDIF}

  ComboBox2.Items.Assign(ComboBox1.Items);
  if Sender<>nil then
    if Sender = ComboBox1 then
      ComboBox2.Items[0]:=fDstFile
    else
      ComboBox1.Items[0]:=fSrcFile;
end;

procedure TForm1.UpdateQemu();
var
  i,r:integer;
  fsr:TSearchRec;
  pathl:TStringList;
begin
  ComboBox3.Clear;

  {$IFDEF WINDOWS}
  r:=FindFirstUTF8(ProgramDirectory+'/qemu/qemu-system-*w.exe' ,faAnyFile,fsr);
  while r=0 do
  begin
    if (fsr.Name<>'.') and (fsr.Name<>'..') then
    begin
      ComboBox3.Items.Add(utf8copy(fsr.Name, 13, UTF8Length(fsr.Name)-17));
    end;
    r:=FindNextUTF8(fsr);
  end;
  FindCloseUTF8(fsr);
  if ComboBox3.Items.Count>0 then
  begin
    ComboBox3.Visible:=true;
    Button6.Visible:=true;
  end else
  begin
    ComboBox3.Visible:=false;
    Button6.Visible:=false;
  end;
  {$ELSE}
  pathl:=TStringList.Create;
  pathl.Delimiter:=':';
  pathl.DelimitedText:=GetEnvironmentVariableUTF8('PATH');
  for i:=0 to pathl.count-1 do
  begin
    r:=FindFirstUTF8(pathl[i]+'/qemu-system-*' ,faAnyFile,fsr);
    while r=0 do
    begin
      if (fsr.Name<>'.') and (fsr.Name<>'..') then
      begin
        ComboBox3.Items.Add(utf8copy(fsr.Name, 13, UTF8Length(fsr.Name)-12));
      end;
      r:=FindNextUTF8(fsr);
    end;
    FindCloseUTF8(fsr);
    if ComboBox3.Items.Count>0 then
    begin
      ComboBox3.Visible:=true;
      Button6.Visible:=true;
    end else
    begin
      ComboBox3.Visible:=false;
      Button6.Visible:=false;
    end;
  end;
  pathl.Free;
  {$ENDIF}

end;

procedure TForm1.FormCreate(Sender: TObject);
begin
  Constraints.MinHeight:=0;
  Height:=Button5.Top+Button5.Height+5+StatusBar1.Height;
  Constraints.MaxHeight:=Height;
  Constraints.MinHeight:=Height;
  Button5.Caption:=rsShowSectors;
  Panel1.Top:=Button5.Top+Button5.Height+5;
  fSrcFile:='';
  fDstFile:='';
  fDevices:=TStringList.Create;
  fCopyThread:=nil;
  UpdateDevices(nil);
  UpdateQemu();
  ComboBox1.ItemIndex:=1;
  ComboBox2.ItemIndex:=1;
  ComboBox3.ItemIndex:=0;
  ComboBox1.OnSelect(ComboBox1);
  ComboBox2.OnSelect(ComboBox2);
  {$IFNDEF WINDOWS}
  StatusBar1.Panels[0].Width:=200;
  {$ELSE}
  StatusBar1.Panels[0].Width:=150;
  {$ENDIF}
  ProgressBar1.Left:=StatusBar1.Panels[0].Width+1;
end;

procedure TForm1.FormDestroy(Sender: TObject);
begin
  fDevices.Free;
end;

procedure TForm1.FormResize(Sender: TObject);
begin
  if Panel1.Visible then
  begin
    Panel1.Height:=Height-(Button5.Top+Button5.Height+15+StatusBar1.Height);
  end;
end;

procedure TForm1.FormShow(Sender: TObject);
begin
  FormResize(self);
end;

procedure TForm1.ComboBox1Select(Sender: TObject);
begin
  if ComboBox1.ItemIndex=0 then
  begin
    if OpenDialog1.Execute then
    begin
     fSrcFile:=OpenDialog1.FileName;
     ComboBox1.Items[0]:=fSrcFile;
    end else
     ComboBox1.ItemIndex:=1;
  end else
    fSrcFile:=fDevices[PtrInt(Pointer(ComboBox1.Items.Objects[ComboBox1.ItemIndex]))];
end;

procedure TForm1.Button1Click(Sender: TObject);
begin
  fSector:=0;
  ReadSector;
end;

procedure TForm1.Button2Click(Sender: TObject);
begin
  Dec(fSector);
  if fSector<0 then fSector:=0;
  ReadSector;
end;

procedure TForm1.Button3Click(Sender: TObject);
begin
  Inc(fSector);
  ReadSector;
end;

procedure TForm1.Button4Click(Sender: TObject);
begin
  if fCopyThread<>nil then
  begin
    fCopyThread.Terminate;
    fCopyThread:=nil;
  end else
  begin
    if ComboBox2.ItemIndex<>0 then
    begin
      if MessageDlg(rsDriveRewrite,mtWarning,mbYesNo,0)<>mrYes then exit;
    end else
    begin
      if FileExists(UTF8ToSys(fDstFile)) then
        if MessageDlg(rsFileRewrite,mtWarning,mbYesNo,0)<>mrYes then exit;
    end;
    ProgressBar1.Top:=StatusBar1.Top+2;
    ProgressBar1.Height:=StatusBar1.Height-4;
    ProgressBar1.Visible:=true;
    Button4.Caption:=rsCancel;
    FCopyThread:=TCopyThread.Create(true);
    FCopyThread.OnTerminate:=@CopyThreadTerminate;
    FCopyThread.SetFiles(fSrcFile,fDstFile,ComboBox1.ItemIndex=0,ComboBox2.ItemIndex=0);
    FCopyThread.Resume;
  end;
end;

procedure TForm1.Button5Click(Sender: TObject);
begin
  Panel1.Top:=Button5.Top+Button5.Height+5;
  if Panel1.Visible then
  begin
    Panel1.Visible:=false;
    Constraints.MinHeight:=0;
    Height:=Button5.Top+Button5.Height+5+StatusBar1.Height;
    Constraints.MaxHeight:=Height;
    Constraints.MinHeight:=Height;
    Button5.Caption:=rsShowSectors;
  end else
  begin
    Constraints.MaxHeight:=0;
    Constraints.MinHeight:=Button5.Top+Button5.Height+15+230;
    Height:=Button5.Top+Button5.Height+15+StatusBar1.Height+Panel1.Height;
    Panel1.Visible:=true;
    Button5.Caption:=rsHideSectors;
    Button1.Click;
  end;
end;

procedure TForm1.Button6Click(Sender: TObject);
begin
  {$IFDEF WINDOWS}
  ExecuteProcess(ProgramDirectory+'\qemu\qemu-system-'+ComboBox3.Text+'w.exe',
   ['-L',ProgramDirectory+'\qemu\Bios','-boot','menu=on',
   '-rtc','base=localtime,clock=host','-drive','file='+fDstFile+',media=disk,cache=writeback',
   '-net','nic','-net','user','-no-reboot'], []);
  {$ELSE}
  ExecuteProcess(FileSearchUTF8('qemu-system-'+ComboBox3.Text,GetEnvironmentVariableUTF8('PATH'),false),
   ['-boot','menu=on',
   '-rtc','base=localtime,clock=host','-drive','file='+fDstFile+',media=disk,cache=writeback',
   '-net','nic','-net','user','-no-reboot'], []);
  {$ENDIF}
end;

procedure TForm1.ComboBox1GetItems(Sender: TObject);
var
  fSrcItem,fDstItem:integer;
  fSrcStr,fDstStr:string;
begin
  fSrcItem:=ComboBox1.ItemIndex;
  fDstItem:=ComboBox2.ItemIndex;
  fSrcStr:=ComboBox1.Items[fSrcItem];
  fDstStr:=ComboBox2.Items[fDstItem];
  UpdateDevices(Sender);
  if fSrcItem<>0 then
  begin
    if ComboBox1.Items.IndexOf(fSrcStr)<>-1 then
      ComboBox1.ItemIndex:=ComboBox1.Items.IndexOf(fSrcStr)
    else
      ComboBox1.ItemIndex:=fSrcItem;
    ComboBox1.OnSelect(ComboBox1);
  end else
    ComboBox1.ItemIndex:=0;
  if fDstItem<>0 then
  begin
    if ComboBox2.Items.IndexOf(fDstStr)<>-1 then
      ComboBox2.ItemIndex:=ComboBox2.Items.IndexOf(fDstStr)
    else
      ComboBox2.ItemIndex:=fDstItem;
    ComboBox2.OnSelect(ComboBox2);
  end else
    ComboBox2.ItemIndex:=0;
end;

procedure TForm1.ComboBox2Select(Sender: TObject);
begin
  if ComboBox2.ItemIndex=0 then
  begin
    if SaveDialog1.Execute then
    begin
     fDstFile:=SaveDialog1.FileName;
     ComboBox2.Items[0]:=fDstFile;
    end else
     ComboBox2.ItemIndex:=1;
  end else
    fDstFile:=fDevices[PtrInt(Pointer(ComboBox2.Items.Objects[ComboBox2.ItemIndex]))];
end;

procedure TForm1.CopyThreadTerminate(Sender: TObject);
begin
  ProgressBar1.Visible:=false;
  Button4.Caption:=rsCopy;
  fCopyThread:=nil;
end;

procedure TForm1.FormActivate(Sender: TObject);
begin
end;

end.

