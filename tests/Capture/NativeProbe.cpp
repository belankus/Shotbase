// Sandbox-only latency comparison after the managed host exceeded the G1 warm budget.
// Build with the Windows SDK, cl /std:c++20 /EHsc /O2 /MT (see README).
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

static SoftwareBitmap take(HMONITOR monitor) {
    auto api = get_activation_factory<GraphicsCaptureItem, IGraphicsCaptureItemInterop>();
    GraphicsCaptureItem item{nullptr};
    check_hresult(api->CreateForMonitor(monitor,guid_of<IGraphicsCaptureItem>(),put_abi(item)));
    auto size = item.Size();
    if (size.Width < 256 || size.Height < 192 || int64_t(size.Width)*size.Height > 4096*2160)
        throw std::runtime_error("Unexpected guest resolution");
    com_ptr<ID3D11Device> hw;
    check_hresult(D3D11CreateDevice(nullptr,D3D_DRIVER_TYPE_HARDWARE,nullptr,D3D11_CREATE_DEVICE_BGRA_SUPPORT,
        nullptr,0,D3D11_SDK_VERSION,hw.put(),nullptr,nullptr));
    com_ptr<::IInspectable> raw;
    check_hresult(CreateDirect3D11DeviceFromDXGIDevice(hw.as<IDXGIDevice>().get(),raw.put()));
    auto device=raw.as<Direct3D11::IDirect3DDevice>();
    auto pool=Direct3D11CaptureFramePool::CreateFreeThreaded(device,DirectXPixelFormat::B8G8R8A8UIntNormalized,1,size);
    auto session=pool.CreateCaptureSession(item);
    session.IsCursorCaptureEnabled(false);
    session.StartCapture();
    auto deadline=GetTickCount64()+4000;
    while(GetTickCount64()<deadline) {
        auto frame=pool.TryGetNextFrame();
        if(!frame){Sleep(8);continue;}
        auto image=SoftwareBitmap::CreateCopyFromSurfaceAsync(frame.Surface(),BitmapAlphaMode::Premultiplied).get();
        frame.Close();
        session.Close();
        pool.Close();
        device.Close();
        return image;
    }
    throw std::runtime_error("WGC timeout");
}

static void verify(uint8_t* data,int w,int h,bool proof) {
    std::vector<uint8_t> pixels;
    pixels.reserve(256*192*4);
    for(int y=0;y<192;y++)for(int x=0;x<256;x++){
        auto p=data+4*((h/2-96+y)*w+w/2-128+x);
        if(p[0]!=(x^y)||p[1]!=y||p[2]!=x||p[3]!=255)throw std::runtime_error("Mismatch");
        pixels.insert(pixels.end(),p,p+4);
    }
    InMemoryRandomAccessStream stream;
    auto encoder=BitmapEncoder::CreateAsync(BitmapEncoder::PngEncoderId(),stream).get();
    encoder.SetPixelData(BitmapPixelFormat::Bgra8,BitmapAlphaMode::Ignore,256,192,96,96,pixels);
    encoder.FlushAsync().get();
    stream.Seek(0);
    auto decoder=BitmapDecoder::CreateAsync(stream).get();
    auto decoded=decoder.GetPixelDataAsync(BitmapPixelFormat::Bgra8,BitmapAlphaMode::Straight,BitmapTransform(),
        ExifOrientationMode::IgnoreExifOrientation,ColorManagementMode::DoNotColorManage).get().DetachPixelData();
    if(!std::equal(decoded.begin(),decoded.end(),pixels.begin(),pixels.end()))throw std::runtime_error("PNG");
    if(proof){
        stream.Seek(0);
        DataReader reader{stream};
        auto bytes=reader.LoadAsync(uint32_t(stream.Size())).get();
        std::vector<uint8_t> png(bytes);
        reader.ReadBytes(png);
        std::ofstream("C:\\G1\\proof.png",std::ios::binary).write((char*)png.data(),bytes);
    }
}

int WINAPI wWinMain(HINSTANCE,HINSTANCE,PWSTR args,int){
    auto start=GetTickCount64();
    wchar_t user[64]={};DWORD len=64;
    if(wcsncmp(args,L"--capture Shotbase-",19)||!GetUserNameW(user,&len)||wcscmp(user,L"WDAGUtilityAccount"))return 1;
    SetProcessDpiAwarenessContext(DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2);
    HWND pattern=FindWindowW(nullptr,L"Shotbase synthetic G1");
    if(!pattern||GetForegroundWindow()!=pattern)return 2;
    try {
        init_apartment();
        std::string mode;
        std::ifstream("C:\\G1\\mode")>>mode;
        if(mode!="success"&&mode!="cancel"&&mode!="proof")return 3;
        auto monitor=MonitorFromWindow(pattern,MONITOR_DEFAULTTONEAREST);
        UINT dpi=0,dy=0;
        check_hresult(GetDpiForMonitor(monitor,MDT_EFFECTIVE_DPI,&dpi,&dy));
        auto image=take(monitor);
        auto acquired=GetTickCount64();
        int w=image.PixelWidth(),h=image.PixelHeight();
        winrt::Windows::Storage::Streams::Buffer buf(w*h*4);
        image.CopyToBuffer(buf);
        HBITMAP bitmap=CreateBitmap(w,h,1,32,buf.data());
        HWND view=CreateWindowExW(0,L"STATIC",L"Shotbase G1 control",WS_POPUP|SS_BITMAP,0,0,w,h,nullptr,nullptr,nullptr,nullptr);
        if(!view||!bitmap) throw std::runtime_error("Preview");
        SendMessageW(view,STM_SETIMAGE,IMAGE_BITMAP,(LPARAM)bitmap);
        ShowWindow(view,SW_SHOW);
        SetForegroundWindow(view);
        UpdateWindow(view);
        check_hresult(DwmFlush());
        auto ready=GetTickCount64();
        if(mode!="cancel")verify(buf.data(),w,h,mode=="proof");
        PROCESS_MEMORY_COUNTERS_EX counters{};
        GetProcessMemoryInfo(GetCurrentProcess(),(PROCESS_MEMORY_COUNTERS*)&counters,sizeof(counters));
        auto copy=(HBITMAP)SendMessageW(view,STM_SETIMAGE,IMAGE_BITMAP,0);
        DestroyWindow(view);
        if(copy&&copy!=bitmap)DeleteObject(copy);
        DeleteObject(bitmap);
        image.Close();
        std::ofstream("C:\\G1\\result")<<mode<<","<<ready<<","<<GetCurrentProcessId()<<","<<w<<","<<h<<","<<dpi
            <<","<<counters.PeakWorkingSetSize<<","<<counters.PrivateUsage<<",False,"<<start<<","<<acquired-start<<","<<ready-acquired;
        return 0;
    }catch(...){
        std::ofstream("C:\\G1\\result")<<"error "<<std::hex<<int32_t(to_hresult());
        return 4;
    }
}
