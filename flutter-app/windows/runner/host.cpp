#include <winsock2.h>
#include <ws2tcpip.h>
#include <netioapi.h>
#include "host.h"
#include "resource.h"
#include <wincrypt.h>
#include <shlobj.h>
#include <shellapi.h>
#include <tlhelp32.h>
#include <filesystem>
#include <fstream>
#include <algorithm>
#include <set>
#include <stdexcept>
#include <vector>
#include <string>

namespace fs=std::filesystem;
using V=flutter::EncodableValue;
using List=flutter::EncodableList;
using Result=flutter::MethodResult<V>;

namespace {
constexpr UINT kTray=WM_APP+73;
constexpr UINT kNewNetwork=WM_APP+74;
void CALLBACK networkChanged(PVOID context, PMIB_UNICASTIPADDRESS_ROW, MIB_NOTIFICATION_TYPE) {
  // Never read or transmit the address. Only signal the UI thread to reconnect.
  PostMessageW(static_cast<HWND>(context),kNewNetwork,0,0);
}
constexpr wchar_t kRun[]=L"Software\\Microsoft\\Windows\\CurrentVersion\\Run";
constexpr wchar_t kRunName[]=L"V1ewMaaPetitCommunity";
void require(bool ok) {
  if (!ok) throw std::runtime_error("Windows operation failed");
}
std::wstring env(const wchar_t* key){
  std::wstring value(32768,L'\0');
  DWORD n=GetEnvironmentVariableW(key,value.data(),static_cast<DWORD>(value.size()));
  if (n>=value.size()) return {};
  value.resize(n);
  return value;
}
std::wstring wide(const std::string& v) {
  if (v.empty()) return {};
  auto size=MultiByteToWideChar(CP_UTF8,MB_ERR_INVALID_CHARS,v.data(),static_cast<int>(v.size()),nullptr,0);
  require(size>0);
  std::wstring s(size,L'\0');
  MultiByteToWideChar(CP_UTF8,0,v.data(),static_cast<int>(v.size()),s.data(),size);
  return s;
}
fs::path downloads_path(){
  PWSTR value=nullptr;
  require(SUCCEEDED(SHGetKnownFolderPath(FOLDERID_Downloads,KF_FLAG_DEFAULT,nullptr,&value)));
  fs::path folder(value);
  CoTaskMemFree(value);
  require(folder.is_absolute()&&fs::is_directory(folder));
  return folder;
}
fs::path config_path() {
  fs::path path(env(L"LOCALAPPDATA"));
  require(path.is_absolute());
  return path / L"V1ewMaaPetitCommunity" / L"profiles.dat";
}
std::string decode(const std::string& raw){
  DATA_BLOB data{static_cast<DWORD>(raw.size()),reinterpret_cast<BYTE*>(const_cast<char*>(raw.data()))}, plain{};
  require(CryptUnprotectData(&data,nullptr,nullptr,nullptr,nullptr,CRYPTPROTECT_UI_FORBIDDEN,&plain)!=0);
  std::string result(reinterpret_cast<char*>(plain.pbData),plain.cbData);
  SecureZeroMemory(plain.pbData,plain.cbData);
  LocalFree(plain.pbData);
  return result;
}
std::string encode(const std::string& raw) {
  DATA_BLOB data{static_cast<DWORD>(raw.size()),reinterpret_cast<BYTE*>(const_cast<char*>(raw.data()))}, cipher{};
  require(CryptProtectData(&data,L"Petit Planet Fishing",nullptr,nullptr,nullptr,CRYPTPROTECT_UI_FORBIDDEN,&cipher)!=0);
  std::string result(reinterpret_cast<char*>(cipher.pbData),cipher.cbData);
  LocalFree(cipher.pbData);
  return result;
}
std::string load() {
  if(Host::check){
    require(decode(encode("probe"))=="probe");
    return "{}";
  }
  const auto path=config_path();
  if(!fs::exists(path))return "{}";
  require(fs::file_size(path)<8*1024*1024);
  std::ifstream f(path,std::ios::binary);
  require(f.good());
  return decode(std::string(std::istreambuf_iterator<char>(f),{}));
}
void save(const std::string& raw) {
  require(!Host::check);
  const auto file=config_path();
  fs::create_directories(file.parent_path());
  auto tmp=file;
  tmp+=L".pending";
  auto sealed=encode(raw);
  std::ofstream out(tmp,std::ios::binary|std::ios::trunc);
  out.write(sealed.data(),static_cast<std::streamsize>(sealed.size()));
  out.flush();
  out.close();
  require(out.good());
  require(MoveFileExW(tmp.c_str(),file.c_str(),MOVEFILE_REPLACE_EXISTING|MOVEFILE_WRITE_THROUGH)!=0);
}

List roots(){
  std::vector<fs::path> candidates;
  HANDLE snapshot=CreateToolhelp32Snapshot(TH32CS_SNAPPROCESS,0);
  if(snapshot!=INVALID_HANDLE_VALUE){
    PROCESSENTRY32W p{};
    p.dwSize=sizeof(p);
    if(Process32FirstW(snapshot,&p)){
      do{
        if(_wcsicmp(p.szExeFile,L"MaaPetit.exe")!=0)continue;
        HANDLE proc=OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION,FALSE,p.th32ProcessID);
        if(!proc)continue;
        wchar_t path[32768]{};
        DWORD len=32768;
        if(QueryFullProcessImageNameW(proc,0,path,&len)) candidates.push_back(fs::path(path).parent_path());
        CloseHandle(proc);
      }while(Process32NextW(snapshot,&p));
    }
    CloseHandle(snapshot);
  }
  std::vector<fs::path> folders={env(L"LOCALAPPDATA"),fs::path(env(L"LOCALAPPDATA"))/L"Programs",env(L"ProgramFiles"),
      env(L"USERPROFILE"),fs::path(env(L"USERPROFILE"))/L"Downloads",fs::path(env(L"USERPROFILE"))/L"Desktop",fs::current_path()};
  DWORD drives=GetLogicalDrives();
  for(unsigned i=0;i<26;i++){
    if((drives&(1u<<i))==0)continue;
    std::wstring drive=L"A:\\";
    drive[0]=static_cast<wchar_t>(L'A'+i);
    if(GetDriveTypeW(drive.c_str())==DRIVE_FIXED)folders.emplace_back(drive);
  }
  for(const auto& f:folders){
    if(!f.is_absolute())continue;
    candidates.push_back(f/L"MaaPetit");
    candidates.push_back(f);
  }
  std::set<fs::path> seen;
  List results;
  for(const auto& path:candidates){
    std::error_code ec;
    if(seen.insert(path).second&&fs::exists(path/L"config"/L"mxu-MaaPetit.json",ec))results.emplace_back(path.u8string());
  }
  return results;
}
std::wstring startup_command(){
  auto exe=env(L"V1EWMAAPETIT_LAUNCHER");
  if(exe.empty()||!fs::is_regular_file(exe)){
    wchar_t filename[32768]{};
    require(GetModuleFileNameW(nullptr,filename,32768)>0);
    exe=filename;
  }
  return L"\""+exe+L"\" --background";
}
bool startup(const V* value){
  if(Host::check)return false;
  HKEY key=nullptr;
  const auto enabled=value?std::get_if<bool>(value):nullptr;
  if(enabled){
    require(RegCreateKeyExW(HKEY_CURRENT_USER,kRun,0,nullptr,0,KEY_SET_VALUE,nullptr,&key,nullptr)==ERROR_SUCCESS);
    auto cmd=startup_command();
    auto result=*enabled?RegSetValueExW(key,kRunName,0,REG_SZ,reinterpret_cast<const BYTE*>(cmd.c_str()),
        static_cast<DWORD>((cmd.size()+1)*sizeof(wchar_t))):RegDeleteValueW(key,kRunName);
    RegCloseKey(key);
    require(result==ERROR_SUCCESS||(!*enabled&&result==ERROR_FILE_NOT_FOUND));
    return *enabled;
  }
  std::wstring raw(32768,L'\0');
  DWORD size=static_cast<DWORD>(raw.size()*sizeof(wchar_t));
  if(RegGetValueW(HKEY_CURRENT_USER,kRun,kRunName,RRF_RT_REG_SZ,nullptr,raw.data(),&size)!=ERROR_SUCCESS)return false;
  return _wcsicmp(raw.c_str(),startup_command().c_str())==0;
}

V choose(HWND window){
  IFileOpenDialog* picker=nullptr;
  require(SUCCEEDED(CoCreateInstance(CLSID_FileOpenDialog,nullptr,CLSCTX_INPROC_SERVER,IID_PPV_ARGS(&picker))));
  DWORD opts=0;
  picker->GetOptions(&opts);
  picker->SetOptions(opts|FOS_PICKFOLDERS|FOS_FORCEFILESYSTEM|FOS_PATHMUSTEXIST);
  picker->SetTitle(L"选择 MaaPetit 安装目录");
  V answer;
  if(SUCCEEDED(picker->Show(window))){
    IShellItem* item=nullptr;
    if(SUCCEEDED(picker->GetResult(&item))){
      PWSTR path=nullptr;
      if(SUCCEEDED(item->GetDisplayName(SIGDN_FILESYSPATH,&path))){
        answer=V(fs::path(path).u8string());
        CoTaskMemFree(path);
      }
      item->Release();
    }
  }
  picker->Release();
  return answer;
}
}  // namespace

Host::Host(HWND window,flutter::BinaryMessenger* messenger)
    :window_(window),channel_(messenger,"petit/host",&flutter::StandardMethodCodec::GetInstance()){
  recovered_=RegisterWindowMessageW(L"TaskbarCreated");
  if(!check) {
    install_tray();
    if(NotifyUnicastIpAddressChange(AF_UNSPEC,networkChanged,window_,FALSE,&addressWatcher_)!=NO_ERROR)
      addressWatcher_=nullptr;
  }
  channel_.SetMethodCallHandler([this](const auto& call,std::unique_ptr<Result> reply){
    try{
      const auto& op=call.method_name();
      const auto* args=call.arguments();
      V result;
      if(op=="load")result=V(load());
      else if(op=="save")save(std::get<std::string>(*args));
      else if(op=="startup")result=V(startup(args));
      else if(op=="roots")result=V(roots());
      else if(op=="chooseFolder")result=choose(window_);
      else if(op=="updateFolder")result=V(downloads_path().u8string());
      else if(op=="showUpdateFolder"){
        const auto folder=downloads_path();
        require(reinterpret_cast<INT_PTR>(ShellExecuteW(window_,L"open",folder.c_str(),nullptr,nullptr,SW_SHOWNORMAL))>32);
      }
      else if(op=="open"){
        auto url=wide(std::get<std::string>(*args));
        require(url.rfind(L"https://",0)==0||url.rfind(L"http://127.0.0.1:",0)==0);
        require(reinterpret_cast<INT_PTR>(ShellExecuteW(window_,L"open",url.c_str(),nullptr,nullptr,SW_SHOWNORMAL))>32);
      }
      else if(op=="show")show();
      else if(op=="hide"){
        if(tray_)ShowWindow(window_,SW_HIDE);else ShowWindow(window_,SW_MINIMIZE);
        notify("hidden");
      }
      else if(op=="exit"){quitting_=true;PostMessageW(window_,WM_CLOSE,0,0);}
      else if(op=="captureState")capturing_=std::get<bool>(*args);
      else if(op=="background")result=V(background&&tray_);
      else if(op=="tray")result=V(tray_);
      else {reply->NotImplemented();return;}
      reply->Success(result);
    }catch(...){reply->Error("windows","无法完成 Windows 系统操作");}
  });
}
Host::~Host(){
  if(addressWatcher_)CancelMibChangeNotify2(addressWatcher_);
  if(tray_){
    NOTIFYICONDATAW icon{};
    icon.cbSize=sizeof(icon);icon.hWnd=window_;icon.uID=1;
    Shell_NotifyIconW(NIM_DELETE,&icon);
  }
}
void Host::notify(const char* op){
  channel_.InvokeMethod("event",std::make_unique<V>(std::string(op)));
}
void Host::install_tray(){
  NOTIFYICONDATAW icon{};
  icon.cbSize=sizeof(icon);icon.hWnd=window_;icon.uID=1;
  icon.uFlags=NIF_ICON|NIF_MESSAGE|NIF_TIP;
  icon.uCallbackMessage=kTray;
  icon.hIcon=LoadIconW(GetModuleHandleW(nullptr),MAKEINTRESOURCEW(IDI_APP_ICON));
  wcscpy_s(icon.szTip,L"V1ewMaaPetit · 星布谷地渔获助手");
  tray_=Shell_NotifyIconW(NIM_ADD,&icon)!=FALSE;
}
void Host::show(){
  ShowWindow(window_,SW_RESTORE);SetForegroundWindow(window_);notify("shown");
}
bool Host::message(UINT type,WPARAM wp,LPARAM param){
  if(type==kNewNetwork || (type==WM_POWERBROADCAST &&
      (wp==PBT_APMRESUMEAUTOMATIC || wp==PBT_APMRESUMESUSPEND))){
    notify("networkChanged");
    return type==kNewNetwork;
  }
  if(type==WM_GETMINMAXINFO){
    auto data=reinterpret_cast<MINMAXINFO*>(param);
    const auto dpi=GetDpiForWindow(window_);
    data->ptMinTrackSize={MulDiv(470,dpi,96),MulDiv(560,dpi,96)};
    return true;
  }
  if(type==WM_APP+5){show();return true;}
  if(type==recovered_&&!check){install_tray();return true;}
  if(type==WM_CLOSE&&!quitting_&&tray_){
    ShowWindow(window_,SW_HIDE);notify("hidden");return true;
  }
  if(type!=kTray)return false;
  if(param==WM_LBUTTONDBLCLK)show();
  if(param==WM_RBUTTONUP){
    HMENU menu=CreatePopupMenu();
    AppendMenuW(menu,MF_STRING,1,L"打开 V1ewMaaPetit");
    AppendMenuW(menu,MF_STRING,2,capturing_?L"停止同步":L"采集设置…");
    AppendMenuW(menu,MF_STRING,3,L"立即刷新");
    AppendMenuW(menu,MF_SEPARATOR,0,nullptr);
    AppendMenuW(menu,MF_STRING,4,L"退出");
    POINT p{};GetCursorPos(&p);SetForegroundWindow(window_);
    auto command=TrackPopupMenu(menu,TPM_RETURNCMD|TPM_RIGHTBUTTON,p.x,p.y,0,window_,nullptr);
    DestroyMenu(menu);
    if(command==1)show();
    if(command==2){
      if(!capturing_)show();
      notify(capturing_?"toggleCapture":"source");
    }
    if(command==3)notify("refresh");
    if(command==4){quitting_=true;PostMessageW(window_,WM_CLOSE,0,0);}
    PostMessageW(window_,WM_NULL,0,0);
  }
  return true;
}
