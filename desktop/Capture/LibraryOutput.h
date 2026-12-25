#pragma once
#include <filesystem>
#include <winrt/Windows.Foundation.Collections.h>
#include <shlobj.h>
#include <winrt/Windows.Data.Json.h>
#pragma comment(lib,"shell32.lib")
#pragma comment(lib,"ole32.lib")
#pragma comment(lib,"uuid.lib")

namespace output {
namespace fs=std::filesystem;
using namespace winrt::Windows::Data::Json;
static fs::path folder(){
    if(fs::exists(L"capture-folder.txt")){
        std::ifstream f("capture-folder.txt",std::ios::binary);
        std::string text;
        require(bool(std::getline(f,text)) && text.size()<32768);
        fs::path path(to_hstring(text).c_str());
        require(path.is_absolute() && fs::is_directory(path));
        return path;
    }
    PWSTR raw{};
    check_hresult(SHGetKnownFolderPath(FOLDERID_Screenshots,KF_FLAG_DONT_VERIFY,nullptr,&raw));
    fs::path path(raw);
    CoTaskMemFree(raw);
    require(path.is_absolute());
    path/=L"Shotbase";
    fs::create_directories(path);
    return path;
}

// The agent validates the client PID and the destination before indexing.
// The capture host never sends pixels or opens the library database.
static JsonObject requestCapture(const std::wstring& profile,const fs::path& file,RECT area,bool open){
    wchar_t pid[20]{};
    auto n=GetEnvironmentVariableW(L"SHOTBASE_AGENT_PID",pid,20);
    require(n && n<20);
    auto name=L"\\\\.\\pipe\\"+profile;
    JsonObject params,request;
    JsonArray bounds;
    for(auto value:{area.left,area.top,area.right,area.bottom})
        bounds.Append(JsonValue::CreateNumberValue(value));
    params.Insert(L"area",bounds);
    params.Insert(L"path",JsonValue::CreateStringValue(file.native()));
    request.Insert(L"v",JsonValue::CreateNumberValue(1));
    request.Insert(L"id",JsonValue::CreateStringValue(L"capture"));
    request.Insert(L"method",JsonValue::CreateStringValue(open?L"capture.open":L"capture.prepare"));
    request.Insert(L"params",params);
    auto line=to_string(request.Stringify())+"\n";
    require(line.size()<4096);
    winrt::handle channel{CreateFileW(name.c_str(),GENERIC_READ|GENERIC_WRITE,0,nullptr,
                                      OPEN_EXISTING,SECURITY_SQOS_PRESENT|SECURITY_IDENTIFICATION,nullptr)};
    ULONG server{};
    require(channel && GetNamedPipeServerProcessId(channel.get(),&server) && server==wcstoul(pid,nullptr,10));
    // Only a click on the saved preview can delegate activation to this agent.
    if(open) AllowSetForegroundWindow(server);
    DWORD length{};
    check_bool(WriteFile(channel.get(),line.data(),DWORD(line.size()),&length,nullptr));
    require(length==line.size());
    std::string response;
    auto deadline=GetTickCount64()+1800;
    while(GetTickCount64()<deadline && response.size()<8192){
        DWORD available{};
        check_bool(PeekNamedPipe(channel.get(),nullptr,0,nullptr,&available,nullptr));
        if(!available){Sleep(10);continue;}
        char chunk[1024];
        check_bool(ReadFile(channel.get(),chunk,std::min<DWORD>(available,sizeof(chunk)),&length,nullptr));
        response.append(chunk,length);
        if(response.ends_with('\n')){
            auto reply=JsonObject::Parse(to_hstring(response));
            require(reply.GetNamedString(L"id")==L"capture");
            return reply.GetNamedObject(L"result");
        }
    }
    throw std::runtime_error("Library busy");
}

static fs::path uniqueFile(const fs::path& dir){
    GUID id{};
    check_hresult(CoCreateGuid(&id));
    SYSTEMTIME t{};
    GetLocalTime(&t);
    wchar_t name[96]{};
    swprintf_s(name,L"Shotbase_%04u-%02u-%02u_%02u%02u%02u_%08lX.png",
        t.wYear,t.wMonth,t.wDay,t.wHour,t.wMinute,t.wSecond,id.Data1);
    return dir/name;
}

static void publish(const fs::path& file,const std::vector<uint8_t>& data){
    auto temp=file;
    temp.replace_extension(L".shotbase-tmp");
    saveNew(temp.c_str(),data);
    if(!MoveFileExW(temp.c_str(),file.c_str(),MOVEFILE_WRITE_THROUGH)){
        auto error=GetLastError();
        DeleteFileW(temp.c_str());
        throw_hresult(HRESULT_FROM_WIN32(error));
    }
}

// Supply an opaque, bottom-up DIB. Only an explicit Copy touches the clipboard.
static void copy(HWND owner,const Image& image){
    auto block=GlobalAlloc(GMEM_MOVEABLE,sizeof(BITMAPINFOHEADER)+image.pixels.size());
    if(!block) throw std::bad_alloc();
    auto header=static_cast<BITMAPINFOHEADER*>(GlobalLock(block));
    if(!header){GlobalFree(block);throw std::bad_alloc();}
    *header={sizeof(BITMAPINFOHEADER),image.w,image.h,1,32,BI_RGB};
    auto dst=reinterpret_cast<uint8_t*>(header+1);
    size_t stride=size_t(image.w)*4;
    for(int y=0;y<image.h;y++)
        memcpy(dst+y*stride,image.pixels.data()+(image.h-1-y)*stride,stride);
    GlobalUnlock(block);
    if(OpenClipboard(owner)){
        if(EmptyClipboard() && SetClipboardData(CF_DIB,block))block=nullptr;
        CloseClipboard();
    }
    if(block){GlobalFree(block);throw std::runtime_error("Clipboard unavailable");}
}
}
