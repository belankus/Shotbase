#include <cmath>

// Local DIPs, exclusive right and bottom. Reject selection outside this monitor.
static RECT crop(RECT monitor,double x,double y,double right,double bottom,UINT dpi) {
    require(dpi>0);
    auto pixel=[dpi](double n){return std::lround(n*dpi/96.0);};
    RECT r{pixel(x),pixel(y),pixel(right),pixel(bottom)};
    require(r.left>=0 && r.top>=0 && r.right>r.left && r.bottom>r.top &&
        r.right<=monitor.right-monitor.left && r.bottom<=monitor.bottom-monitor.top);
    return r;
}

static void verify(uint8_t* data,int w,int h,UINT dpi,bool proof) {
    for (UINT scale:{96,120,144,168,192}) {
        double step=96.0/scale;
        RECT display{-1920,-1080,0,0};
        auto r=crop(display,step,3*step,1920*step,1080*step,scale);
        require(display.left+r.left==-1919 && display.top+r.top==-1077 && r.right==1920 && r.bottom==1080);
        bool rejected=false;
        try {crop(display,0,0,1921*step,1080*step,scale);} catch (const std::runtime_error&) {rejected=true;}
        require(rejected);
    }
    double step=96.0/dpi;
    auto r=crop({0,0,w,h},(w/2-128)*step,(h/2-96)*step,(w/2+128)*step,(h/2+96)*step,dpi);
    require(r.right-r.left==256 && r.bottom-r.top==192);
    std::vector<uint8_t> pixels;
    pixels.reserve(256*192*4);
    for(int y=0;y<192;y++)for(int x=0;x<256;x++){
        auto p=data+4*((r.top+y)*w+r.left+x);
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

static bool testing() {
    wchar_t user[64]={};DWORD len=64;
    return GetUserNameW(user,&len) && !wcscmp(user,L"WDAGUtilityAccount") &&
        GetFileAttributesW(L"C:\\G1\\mode")!=INVALID_FILE_ATTRIBUTES;
}

static void probe(HWND wnd,Snapshot& s,UINT dpi,ULONGLONG start,ULONGLONG acquired,ULONGLONG ready) {
    if (!testing()) return;
    std::string mode;
    std::ifstream("C:\\G1\\mode")>>mode;
    require(mode=="cancel" || mode=="proof" || mode=="success");
    require(s.width>=256 && s.height>=192);
    if (mode!="cancel") verify(s.pixels.get(),s.width,s.height,dpi,mode=="proof");
    PROCESS_MEMORY_COUNTERS_EX counters{};
    check_bool(GetProcessMemoryInfo(GetCurrentProcess(),(PROCESS_MEMORY_COUNTERS*)&counters,sizeof(counters)));
    UINT32 length{};
    bool packaged=GetCurrentPackageFullName(&length,nullptr)==ERROR_INSUFFICIENT_BUFFER;
    std::ofstream("C:\\G1\\result")<<mode<<","<<ready<<","<<GetCurrentProcessId()<<","<<s.width<<","<<s.height<<","<<dpi
        <<","<<counters.PeakWorkingSetSize<<","<<counters.PrivateUsage<<","<<(packaged?"True":"False")
        <<","<<start<<","<<acquired-start<<","<<ready-acquired<<","<<s.deviceReady-start<<","<<s.frameReady-s.deviceReady
        <<","<<s.copied-s.frameReady<<","<<acquired-s.copied;
    check_bool(PostMessageW(wnd,mode=="cancel"?WM_KEYDOWN:WM_CLOSE,VK_ESCAPE,0));
}
