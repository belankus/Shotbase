#define NOMINMAX
#include <windows.h>
#include <d3d11.h>
#include <dwmapi.h>
#include <psapi.h>
#include <shellscalingapi.h>
#include <windows.graphics.capture.interop.h>
#include <windows.graphics.directx.direct3d11.interop.h>
#include <winrt/Windows.Foundation.h>
#include <winrt/Windows.Graphics.Capture.h>
#include <winrt/Windows.Graphics.DirectX.Direct3D11.h>
#include <winrt/Windows.Graphics.Imaging.h>
#include <winrt/Windows.Storage.Streams.h>
#include <fstream>
#include <vector>
#include <string>
#include <stdexcept>

#pragma comment(lib,"windowsapp.lib")
#pragma comment(lib,"d3d11.lib")
#pragma comment(lib,"user32.lib")
#pragma comment(lib,"gdi32.lib")
#pragma comment(lib,"dwmapi.lib")
#pragma comment(lib,"shcore.lib")
#pragma comment(lib,"advapi32.lib")
using namespace winrt;
using namespace winrt::Windows::Graphics::Capture;
using namespace winrt::Windows::Graphics::DirectX;
using namespace winrt::Windows::Graphics::Imaging;
using namespace winrt::Windows::Storage::Streams;


#include <wtsapi32.h>
#include <appmodel.h>
#include <memory>
#pragma comment(lib,"wtsapi32.lib")

static void require(bool ok) {
    if (!ok) throw std::runtime_error("Capture unavailable");
}

static void requireSdr() {
    UINT32 paths{}, modes{};
    check_win32(GetDisplayConfigBufferSizes(QDC_ONLY_ACTIVE_PATHS,&paths,&modes));
    require(paths > 0);
    std::vector<DISPLAYCONFIG_PATH_INFO> links(paths);
    std::vector<DISPLAYCONFIG_MODE_INFO> configs(modes);
    check_win32(QueryDisplayConfig(QDC_ONLY_ACTIVE_PATHS,&paths,links.data(),&modes,configs.data(),nullptr));
    for (UINT32 i=0; i<paths; ++i) {
        auto& target=links[i].targetInfo;
        DISPLAYCONFIG_GET_ADVANCED_COLOR_INFO_2 info{};
        info.header={DISPLAYCONFIG_DEVICE_INFO_GET_ADVANCED_COLOR_INFO_2,sizeof(info),target.adapterId,target.id};
        check_win32(DisplayConfigGetDeviceInfo(&info.header));
        require(info.activeColorMode==DISPLAYCONFIG_ADVANCED_COLOR_MODE_SDR);
    }
}

struct Snapshot {
    int width, height;
    std::unique_ptr<uint8_t[]> pixels;
    ULONGLONG deviceReady{}, frameReady{}, copied{};
    bool painted{};
};

static Snapshot take(HMONITOR monitor, RECT bounds) {
    require(GraphicsCaptureSession::IsSupported());
    requireSdr();
    auto api=get_activation_factory<GraphicsCaptureItem, IGraphicsCaptureItemInterop>();
    GraphicsCaptureItem item{nullptr};
    check_hresult(api->CreateForMonitor(monitor,guid_of<IGraphicsCaptureItem>(),put_abi(item)));
    auto size=item.Size();
    int w=size.Width, h=size.Height;
    require(w==bounds.right-bounds.left && h==bounds.bottom-bounds.top);
    require(w>0 && h>0 && int64_t(w)*h<=4096*2160);
    Snapshot shot{w,h,std::make_unique_for_overwrite<uint8_t[]>(size_t(w)*h*4)};
    // WARP keeps the one-shot SDR frame CPU-accessible on remote desktops.
    com_ptr<ID3D11Device> hw;
    com_ptr<ID3D11DeviceContext> context;
    check_hresult(D3D11CreateDevice(nullptr,D3D_DRIVER_TYPE_WARP,nullptr,D3D11_CREATE_DEVICE_BGRA_SUPPORT,
        nullptr,0,D3D11_SDK_VERSION,hw.put(),nullptr,context.put()));
    com_ptr<::IInspectable> raw;
    check_hresult(CreateDirect3D11DeviceFromDXGIDevice(hw.as<IDXGIDevice>().get(),raw.put()));
    auto device=raw.as<Direct3D11::IDirect3DDevice>();
    shot.deviceReady=GetTickCount64();
    auto pool=Direct3D11CaptureFramePool::CreateFreeThreaded(device,DirectXPixelFormat::B8G8R8A8UIntNormalized,1,size);
    auto session=pool.CreateCaptureSession(item);
    session.IsCursorCaptureEnabled(false);
    session.StartCapture();
    auto deadline=GetTickCount64()+4000;
    while (GetTickCount64()<deadline) {
        auto frame=pool.TryGetNextFrame();
        if (!frame) {Sleep(2);continue;}
        shot.frameReady=GetTickCount64();
        auto actual=frame.ContentSize();
        require(actual.Width==w && actual.Height==h);
        auto access=frame.Surface().as<::Windows::Graphics::DirectX::Direct3D11::IDirect3DDxgiInterfaceAccess>();
        com_ptr<ID3D11Texture2D> src, staging;
        check_hresult(access->GetInterface(IID_PPV_ARGS(src.put())));
        D3D11_TEXTURE2D_DESC desc{};
        src->GetDesc(&desc);
        require(desc.Width==UINT(w) && desc.Height==UINT(h) && desc.Format==DXGI_FORMAT_B8G8R8A8_UNORM);
        desc.Usage=D3D11_USAGE_STAGING;
        desc.BindFlags=desc.MiscFlags=0;
        desc.CPUAccessFlags=D3D11_CPU_ACCESS_READ;
        check_hresult(hw->CreateTexture2D(&desc,nullptr,staging.put()));
        context->CopyResource(staging.get(),src.get());
        D3D11_MAPPED_SUBRESOURCE map{};
        check_hresult(context->Map(staging.get(),0,D3D11_MAP_READ,0,&map));
        for (int y=0;y<h;y++)
            memcpy(shot.pixels.get()+size_t(y)*w*4,static_cast<uint8_t*>(map.pData)+size_t(y)*map.RowPitch,w*4);
        context->Unmap(staging.get(),0);
        shot.copied=GetTickCount64();
        frame.Close();
        session.Close();
        pool.Close();
        device.Close();
        return shot;
    }
    throw std::runtime_error("WGC timeout");
}

#include "Editor.h"
#ifdef CAPTURE_TEST
#include "../../tests/Capture/Probe.h"
#include "../../tests/Capture/EditorModel.h"
#endif

static void notifySavedScreenshot(const output::fs::path& path) {
    wchar_t module[32768]{};
    auto length=GetModuleFileNameW(nullptr,module,DWORD(std::size(module)));
    if(!length || length>=std::size(module))return;
    auto app=output::fs::path(module).parent_path()/L"Shotbase.exe";
    auto command=L"\""+app.native()+L"\" --notify-screenshot \""+path.native()+L"\"";
    STARTUPINFOW startup{sizeof(startup)};
    PROCESS_INFORMATION child{};
    if(CreateProcessW(app.c_str(),command.data(),nullptr,nullptr,FALSE,0,nullptr,nullptr,&startup,&child)){
        CloseHandle(child.hThread);
        CloseHandle(child.hProcess);
    }else OutputDebugStringW(L"Shotbase could not launch Windows screenshot notification.\n");
}

int WINAPI wWinMain(HINSTANCE instance,HINSTANCE,PWSTR args,int) {
#ifdef CAPTURE_TEST
    if(!wcscmp(args,L"--test-editor-model"))return checkEditorModel(instance);
#endif
    auto start=GetTickCount64();
    constexpr wchar_t prefix[]=L"--capture Shotbase-";
    if (wcsncmp(args,prefix,_countof(prefix)-1)) return 1;
    wchar_t flag[2]{};
    if ((GetEnvironmentVariableW(L"SHOTBASE_CAPTURE_PREVIEW",flag,2)!=1 || flag[0]!=L'1') &&
        (GetFileAttributesW(L"capture-preview.enabled") & FILE_ATTRIBUTE_DIRECTORY)) return 0;
    auto key=std::wstring(L"Local\\Shotbase.Capture.Session");
    winrt::handle gate{CreateEventW(nullptr,TRUE,FALSE,key.c_str())};
    if (!gate || GetLastError()==ERROR_ALREADY_EXISTS) return 0;
    SetProcessDpiAwarenessContext(DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2);
    try {
        init_apartment();
        POINT cursor{};
        check_bool(GetCursorPos(&cursor));
        auto monitor=MonitorFromPoint(cursor,MONITOR_DEFAULTTONEAREST);
        MONITORINFO mi{sizeof(mi)};
        check_bool(GetMonitorInfoW(monitor,&mi));
        UINT dpi{},dy{};
        check_hresult(GetDpiForMonitor(monitor,MDT_EFFECTIVE_DPI,&dpi,&dy));
        auto shot=take(monitor,mi.rcMonitor);
        auto acquired=GetTickCount64();
        WNDCLASSW cls{};
        cls.hInstance=instance;
        cls.lpszClassName=L"Shotbase.Preview";
        cls.lpfnWndProc=preview;
        cls.hCursor=LoadCursorW(nullptr,IDC_ARROW);
        check_bool(RegisterClassW(&cls));
        Editor editor{shot,dpi};
        editor.profile=args+10;
        auto wnd=CreateWindowExW(0,cls.lpszClassName,L"Shotbase Capture",WS_POPUP|WS_CLIPCHILDREN,mi.rcMonitor.left,mi.rcMonitor.top,
            shot.width,shot.height,nullptr,nullptr,instance,&editor);
        check_pointer(wnd);
        editor.setup(wnd);
        check_bool(WTSRegisterSessionNotification(wnd,NOTIFY_FOR_THIS_SESSION));
        ShowWindow(wnd,SW_SHOW);
        SetForegroundWindow(wnd);
        check_bool(UpdateWindow(wnd));
        require(shot.painted);
        check_hresult(DwmFlush());
#ifdef CAPTURE_TEST
        if(testing() && GetFileAttributesW(L"C:\\G1\\editor.test")!=INVALID_FILE_ATTRIBUTES)
            editorProbe(editor);
        else probe(wnd,shot,dpi,start,acquired,GetTickCount64());
#endif
        MSG msg{};
        while (GetMessageW(&msg,nullptr,0,0)>0) {
            if(msg.message==WM_LBUTTONDOWN)editor.keyboard=false;
            if(msg.message==WM_KEYDOWN && msg.wParam==VK_TAB)editor.keyboard=true;
            if(msg.hwnd==editor.input && msg.message==WM_KEYDOWN){
                if(msg.wParam==VK_RETURN || msg.wParam==VK_ESCAPE){
                    if(msg.wParam==VK_ESCAPE)SetWindowTextW(editor.input,editor.looks[Editor::TextTool].text.c_str());
                    SetFocus(wnd);
                    continue;
                }
                if(msg.wParam!=VK_TAB){TranslateMessage(&msg);DispatchMessageW(&msg);continue;}
            }
            if(msg.message==WM_SYSKEYDOWN && msg.wParam=='H' && (msg.lParam & (1L<<29))){
                if(!(msg.lParam & (1L<<30)))editor.command(Editor::Share);
                continue;
            }
            // Holding Enter must not publish multiple PNGs or save after applying an edit.
            if(msg.message==WM_KEYDOWN && msg.wParam==VK_RETURN && (msg.lParam & (1L<<30))) continue;
            if(msg.message==WM_KEYDOWN && (msg.wParam==VK_ESCAPE || msg.wParam==VK_F2 || (msg.hwnd==wnd && msg.wParam!=VK_TAB) || GetKeyState(VK_CONTROL)<0)
               && editor.key(int(msg.wParam),GetKeyState(VK_CONTROL)<0,GetKeyState(VK_SHIFT)<0)) continue;
            if(!IsDialogMessageW(wnd,&msg)){TranslateMessage(&msg);DispatchMessageW(&msg);}
        }
        WTSUnRegisterSessionNotification(wnd);
        DestroyWindow(wnd);
#ifdef CAPTURE_TEST
        if(!testing())
#endif
            if(!editor.savedPath.empty())notifySavedScreenshot(editor.savedPath);
        return int(msg.wParam);
    } catch (...) {
#ifdef CAPTURE_TEST
        if (testing()) {
            std::ofstream("C:\\G1\\result")<<"error "<<std::hex<<int32_t(to_hresult());
            return 4;
        }
#endif
        MessageBoxW(nullptr,L"Capture unavailable. Use a supported SDR display up to 8.85 million pixels.",
            L"Shotbase",MB_ICONWARNING);
        return 4;
    }
}
