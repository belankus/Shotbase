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

// Guest-only checks exercise the real renderer and WinRT handoff without
// opening a share target or persisting any pixels from the desktop.
static void editorProbe(Editor& editor){
    auto& s=editor.shot;
    verify(s.pixels.get(),s.width,s.height,editor.dpi,false);
    std::ofstream log("C:\\Results\\model.log");
    int x=s.width/2-128,y=s.height/2-96;
    auto& d=editor.doc;
    d.selection={x,y,x+256,y+192};
    auto original=d.render();
    require(!d.add({x-20,y,x,y+60}));
    require(d.add({x-4,y+20,x+80,y+60}));
    auto expected=d.render();
    for(int j=0;j<192;j++)for(int i=0;i<256;i++){
        auto p=expected.pixels.data()+(j*256+i)*4;
        bool mask=i<80 && j>=20 && j<60;
        require(p[0]==(mask?0:(i^j)) && p[1]==(mask?0:j) && p[2]==(mask?0:i) && p[3]==255);
    }
    log<<"PASS clipping and opaque redaction"<<std::endl;
    editor.command(Editor::Undo);
    require(d.render().pixels==original.pixels);
    editor.command(Editor::Redo);
    require(d.render().pixels==expected.pixels);
    auto check=[&](auto stream,auto const& pixels){
        auto dec=BitmapDecoder::CreateAsync(stream).get();
        auto actual=dec.GetPixelDataAsync(BitmapPixelFormat::Bgra8,BitmapAlphaMode::Straight,BitmapTransform(),
            ExifOrientationMode::IgnoreExifOrientation,ColorManagementMode::DoNotColorManage).get().DetachPixelData();
        require(std::equal(actual.begin(),actual.end(),pixels.begin(),pixels.end()));
    };
    check(d.render().png(),expected.pixels);
    log<<"PASS undo redo PNG"<<std::endl;
    auto view=editor.package().GetView();
    auto bitmap=view.GetBitmapAsync().get().OpenReadAsync().get();
    check(bitmap,expected.pixels);
    log<<"PASS Windows DataPackage bitmap decoded, no target invoked"<<std::endl;
    editor.command(Editor::Undo);
    check(d.render().png(),original.pixels);
    for(int i=0;i<64;i++)require(d.add(d.selection));
    require(!d.add(d.selection) && d.applied==64 && d.masks.size()==64);
    log<<"PASS history bound and redo invalidation"<<std::endl;
    d.applied=0;
    d.masks.clear();
    UINT dpi=editor.dpi;
    for(UINT n:{96,120,144,168,192}){
        editor.dpi=n;
        for(int left:{0,s.width-100})for(int top:{0,s.height-100}){
            d.selection={left,top,left+100,top+100};
            editor.layout();
            auto b=editor.bar;
            require(b.left>=0 && b.right<=s.width && b.top>=0 && b.bottom<=s.height);
        }
    }
    log<<"PASS toolbar bounds 20 cases"<<std::endl;
    // Extra cases are checked in physical coordinates at the guest DPI.
    editor.dpi=dpi;
    for(RECT test:{RECT{0,0,1,1},RECT{1,1,s.width-1,s.height-1},RECT{0,0,s.width,s.height}}){
        d.selection=test;
        editor.layout();
        for(int id:Editor::primary){
            auto button=editor.buttons[id-1];
            RECT screen{};
            check_bool(GetWindowRect(button,&screen));
            MapWindowPoints(nullptr,editor.wnd,(POINT*)&screen,2);
            require(screen.left>=0 && screen.right<=s.width && screen.top>=0 && screen.bottom<=s.height);
        }
    }
    log<<"PASS selection extremes. Tooltips "<<SendMessageW(editor.style.tips,TTM_GETTOOLCOUNT,0,0)<<std::endl;
    require(SendMessageW(editor.style.tips,TTM_GETTOOLCOUNT,0,0)==std::size(Editor::primary));
    log<<"PASS small, nearly full, full selection and 23 tooltip registrations"<<std::endl;
    d.selection={};
    editor.layout();
}
