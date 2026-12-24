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

static LRESULT CALLBACK preview(HWND wnd,UINT msg,WPARAM wp,LPARAM lp) {
    if (msg==WM_NCCREATE)
        SetWindowLongPtrW(wnd,GWLP_USERDATA,(LONG_PTR)reinterpret_cast<CREATESTRUCTW*>(lp)->lpCreateParams);
    if (msg==WM_PAINT) {
        auto& shot=*reinterpret_cast<Snapshot*>(GetWindowLongPtrW(wnd,GWLP_USERDATA));
        PAINTSTRUCT paint{};
        HDC dc=BeginPaint(wnd,&paint);
        BITMAPINFO info{};
        info.bmiHeader={sizeof(BITMAPINFOHEADER),shot.width,-shot.height,1,32,BI_RGB};
        int rows=SetDIBitsToDevice(dc,0,0,shot.width,shot.height,0,0,0,shot.height,shot.pixels.get(),&info,DIB_RGB_COLORS);
        SetTextAlign(dc,TA_CENTER);
        constexpr wchar_t hint[]=L"Shotbase preview  -  Esc to close";
        TextOutW(dc,shot.width/2,20,hint,_countof(hint)-1);
        EndPaint(wnd,&paint);
        shot.painted=rows==shot.height;
        if (!shot.painted) PostQuitMessage(1);
        return 0;
    }
    if (msg==WM_CLOSE || msg==WM_DISPLAYCHANGE || msg==WM_DPICHANGED || msg==WM_WTSSESSION_CHANGE ||
        (msg==WM_POWERBROADCAST && wp==PBT_APMSUSPEND) || (msg==WM_ACTIVATEAPP && !wp) ||
        (msg==WM_KEYDOWN && wp==VK_ESCAPE) || msg==WM_LBUTTONDOWN) {
        PostQuitMessage(0);
        return 0;
    }
    return DefWindowProcW(wnd,msg,wp,lp);
}

#ifdef CAPTURE_TEST
#include "../../tests/Capture/Probe.h"
#endif

int WINAPI wWinMain(HINSTANCE instance,HINSTANCE,PWSTR args,int) {
    auto start=GetTickCount64();
    constexpr wchar_t prefix[]=L"--capture Shotbase-";
    if (wcsncmp(args,prefix,_countof(prefix)-1)) return 1;
    wchar_t flag[2]{};
    if ((GetEnvironmentVariableW(L"SHOTBASE_CAPTURE_PREVIEW",flag,2)!=1 || flag[0]!=L'1') &&
        (GetFileAttributesW(L"capture-preview.enabled") & FILE_ATTRIBUTE_DIRECTORY)) return 0;
    auto key=std::wstring(args+10)+L"-capture";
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
        auto wnd=CreateWindowExW(0,cls.lpszClassName,L"Shotbase Capture",WS_POPUP,mi.rcMonitor.left,mi.rcMonitor.top,
            shot.width,shot.height,nullptr,nullptr,instance,&shot);
        check_pointer(wnd);
        check_bool(WTSRegisterSessionNotification(wnd,NOTIFY_FOR_THIS_SESSION));
        ShowWindow(wnd,SW_SHOW);
        SetForegroundWindow(wnd);
        check_bool(UpdateWindow(wnd));
        require(shot.painted);
        check_hresult(DwmFlush());
#ifdef CAPTURE_TEST
        probe(wnd,shot,dpi,start,acquired,GetTickCount64());
#endif
        MSG msg{};
        while (GetMessageW(&msg,nullptr,0,0)>0) DispatchMessageW(&msg);
        WTSUnRegisterSessionNotification(wnd);
        DestroyWindow(wnd);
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
