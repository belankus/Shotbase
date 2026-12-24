#pragma once
#include <windowsx.h>
#include <commdlg.h>
#include <shobjidl.h>
#include <winrt/Windows.ApplicationModel.DataTransfer.h>
#include <algorithm>
#include <array>
#pragma comment(lib,"comdlg32.lib")
#pragma comment(linker,"/manifestdependency:\"type='win32' name='Microsoft.Windows.Common-Controls' version='6.0.0.0' processorArchitecture='amd64' publicKeyToken='6595b64144ccf1df' language='*'\"")
namespace transfer=winrt::Windows::ApplicationModel::DataTransfer;

static int width(RECT r){return r.right-r.left;}
static int height(RECT r){return r.bottom-r.top;}
static RECT ordered(POINT a,POINT b){
    return {std::min(a.x,b.x),std::min(a.y,b.y),std::max(a.x,b.x),std::max(a.y,b.y)};
}

struct Image {
    int w,h;
    std::vector<uint8_t> pixels;

    InMemoryRandomAccessStream png() const {
        InMemoryRandomAccessStream stream;
        auto enc=BitmapEncoder::CreateAsync(BitmapEncoder::PngEncoderId(),stream).get();
        enc.SetPixelData(BitmapPixelFormat::Bgra8,BitmapAlphaMode::Ignore,w,h,96,96,pixels);
        enc.FlushAsync().get();
        stream.Seek(0);
        return stream;
    }
};

static std::vector<uint8_t> bytesOf(InMemoryRandomAccessStream stream){
    stream.Seek(0);
    DataReader reader{stream.GetInputStreamAt(0)};
    std::vector<uint8_t> result(size_t(stream.Size()));
    require(reader.LoadAsync(UINT(result.size())).get()==result.size());
    reader.ReadBytes(result);
    return result;
}

// Each command is a physical rectangle on the immutable monitor snapshot.
// Keep a bounded history without throwing away earlier redactions.
struct Document {
    const Snapshot& source;
    RECT selection{};
    std::vector<RECT> masks;
    size_t applied=0;

    bool add(RECT r){
        RECT clipped{};
        if(applied>=64 || !IntersectRect(&clipped,&selection,&r)) return false;
        masks.resize(applied);
        masks.push_back(clipped);
        ++applied;
        return true;
    }
    Image render() const {
        int w=width(selection), h=height(selection);
        require(w>0 && h>0 && selection.left>=0 && selection.top>=0 &&
                selection.right<=source.width && selection.bottom<=source.height);
        Image image{w,h,std::vector<uint8_t>(size_t(w)*h*4)};
        for(int y=0;y<h;y++){
            auto dst=image.pixels.data()+y*w*4;
            memcpy(dst,source.pixels.get()+((selection.top+y)*source.width+selection.left)*4,w*4);
            for(int x=0;x<w;x++) dst[4*x+3]=255;
        }
        for(size_t i=0;i<applied;i++){
            RECT r{};
            if(!IntersectRect(&r,&selection,&masks[i])) continue;
            OffsetRect(&r,-selection.left,-selection.top);
            for(int y=r.top;y<r.bottom;y++)
                memset(image.pixels.data()+(y*w+r.left)*4,0,width(r)*4);
            for(int y=r.top;y<r.bottom;y++)
                for(int x=r.left;x<r.right;x++) image.pixels[(y*w+x)*4+3]=255;
        }
        return image;
    }
};

static void saveNew(const wchar_t* path,const std::vector<uint8_t>& data){
    winrt::handle file{CreateFileW(path,GENERIC_WRITE|DELETE,0,nullptr,CREATE_NEW,FILE_ATTRIBUTE_NORMAL,nullptr)};
    if(!file) throw_last_error();
    DWORD count{};
    if(!WriteFile(file.get(),data.data(),DWORD(data.size()),&count,nullptr) ||
       count!=data.size() || !FlushFileBuffers(file.get())){
        FILE_DISPOSITION_INFO remove{TRUE};
        SetFileInformationByHandle(file.get(),FileDispositionInfo,&remove,sizeof(remove));
        throw std::runtime_error("PNG write failed");
    }
}

static void blit(HDC dc,int x,int y,int w,int h,const void* data){
    BITMAPINFO info{};
    info.bmiHeader={sizeof(BITMAPINFOHEADER),w,-h,1,32,BI_RGB};
    SetDIBitsToDevice(dc,x,y,w,h,0,0,0,h,data,&info,DIB_RGB_COLORS);
}

#include "ToolbarStyle.h"

struct Editor {
    Snapshot& shot;
    UINT dpi;
    Document doc{shot};
    HWND wnd{}, status{};
    HFONT font{};
    enum Tool {Select=1,Redact,Undo,Redo,Save,Share,Cancel};
    std::array<HWND,7> buttons{};
    RECT bounds{0,0,shot.width,shot.height}, initial{}, pending{}, bar{};
    POINT anchor{};
    int drag=0;
    bool redact=false, dialog=false, sharing=false;
    std::wstring note;
    transfer::DataTransferManager manager{nullptr};
    winrt::event_token token{};
    ToolbarStyle style;
    bool hidden=false;
    static LRESULT CALLBACK hoverProc(HWND button,UINT msg,WPARAM wp,LPARAM lp,UINT_PTR id,DWORD_PTR ctx){
        auto& e=*reinterpret_cast<Editor*>(ctx);
        auto& skin=e.style;
        if(msg==WM_MOUSEMOVE && skin.hot!=int(id)){
            skin.hot=int(id);
            skin.entered=GetTickCount64();
            TRACKMOUSEEVENT track{sizeof(track),TME_LEAVE,button,0};
            TrackMouseEvent(&track);
            if(skin.motion) SetTimer(e.wnd,ToolbarStyle::timer,16,nullptr);
            InvalidateRect(button,nullptr,FALSE);
        }else if(msg==WM_MOUSELEAVE && skin.hot==int(id)){
            skin.hot=-1;
            InvalidateRect(button,nullptr,FALSE);
        }
        return DefSubclassProc(button,msg,wp,lp);
    }
    int hit(POINT p) const {
        if(redact) return 32;
        auto r=doc.selection;
        if(!selected()) return 16;
        int t=px(6);
        RECT area=r;
        InflateRect(&area,t,t);
        if(!PtInRect(&area,p)) return 16;
        int edges=(abs(p.x-r.left)<=t?1:abs(p.x-r.right)<=t?2:0) |
                  (abs(p.y-r.top)<=t?4:abs(p.y-r.bottom)<=t?8:0);
        return edges?edges:64;
    }
    void cursor(){
        POINT p{};
        GetCursorPos(&p);
        ScreenToClient(wnd,&p);
        auto shape=IDC_CROSS;
        switch(drag?drag:hit(p)){
            case 1: case 2: shape=IDC_SIZEWE;break;
            case 4: case 8: shape=IDC_SIZENS;break;
            case 5: case 10: shape=IDC_SIZENWSE;break;
            case 6: case 9: shape=IDC_SIZENESW;break;
            case 64: shape=IDC_SIZEALL;break;
        }
        if(!hidden && PtInRect(&bar,p)) shape=IDC_ARROW;
        SetCursor(LoadCursorW(nullptr,shape));
    }
    void toggleBar(){
        hidden=!hidden;
        SetFocus(wnd);
        for(auto b:buttons) ShowWindow(b,hidden?SW_HIDE:SW_SHOWNA);
        ShowWindow(status,hidden?SW_HIDE:SW_SHOWNA);
        layout();
    }

    ~Editor(){
        if(manager && token.value) manager.DataRequested(token);
        if(font) DeleteObject(font);
    }
    int px(int n) const {return MulDiv(n,dpi,96);}
    bool selected() const {return !IsRectEmpty(&doc.selection);}
    void setup(HWND window){
        wnd=window;
        font=CreateFontW(-px(13),0,0,0,FW_MEDIUM,0,0,0,DEFAULT_CHARSET,0,0,CLEARTYPE_QUALITY,0,L"Segoe UI");
        const wchar_t* labels[]={L"&Select",L"&Redact",L"&Undo",L"Redo",L"Save &As",L"S&hare",L"&Cancel"};
        for(int i=0;i<7;i++){
            buttons[i]=CreateWindowExW(0,L"BUTTON",labels[i],WS_CHILD|WS_VISIBLE|WS_TABSTOP|BS_OWNERDRAW,
                0,0,0,0,wnd,(HMENU)INT_PTR(i+1),nullptr,nullptr);
            check_pointer(buttons[i]);
            check_bool(SetWindowSubclass(buttons[i],hoverProc,i,(DWORD_PTR)this));
            SendMessageW(buttons[i],WM_SETFONT,(WPARAM)font,0);
        }
        style.setup(wnd,buttons,dpi);
        status=CreateWindowExW(0,L"STATIC",L"",WS_CHILD|WS_VISIBLE|SS_CENTER|SS_CENTERIMAGE|SS_ENDELLIPSIS,
            0,0,0,0,wnd,nullptr,nullptr,nullptr);
        check_pointer(status);
        SendMessageW(status,WM_SETFONT,(WPARAM)font,0);
        layout();
    }
    void layout(){
        auto r=doc.selection;
        int gap=px(7), cell=px(80), row=px(59);
        int cols=std::clamp((shot.width-gap*2)/cell,1,7);
        int w=cols*cell+gap, h=((7+cols-1)/cols)*row+px(35);
        int x=selected()?(r.left+r.right-w)/2:(shot.width-w)/2;
        int y=selected()?r.bottom+gap*2:gap*3;
        if(y+h>shot.height && selected()) y=r.top-h-gap*2;
        x=std::clamp(x,0,std::max(0,shot.width-w));
        y=std::clamp(y,0,std::max(0,shot.height-h));
        bar={x,y,x+w,y+h};
        for(int i=0;i<7;i++)
            MoveWindow(buttons[i],x+gap+(i%cols)*cell,y+gap+(i/cols)*row,cell-gap,row-gap,TRUE);
        MoveWindow(status,x+gap,y+h-px(30),w-gap*2,px(25),TRUE);
        EnableWindow(buttons[Undo-1],doc.applied>0);
        EnableWindow(buttons[Redo-1],doc.applied<doc.masks.size());
        for(int id:{Redact,Save,Share}) EnableWindow(buttons[id-1],selected());
        std::wstring hint=selected()?std::to_wstring(width(r))+L" × "+std::to_wstring(height(r))+L" px    ":
            L"Drag to select   •   Ctrl+A full screen   •   F2 toolbar   •   Esc cancel";
        for(auto b:buttons) InvalidateRect(b,nullptr,FALSE);
        if(selected()) hint+=L"F2 toolbar   •   ";
        if(!note.empty()) hint=note;
        else if(selected()) hint+=redact?L"Drag to redact  •  Arrows position mask  •  Enter apply":
            L"Arrows move  •  Shift resize  •  R redact  •  Enter save";
        SetWindowTextW(status,hint.c_str());
        InvalidateRect(wnd,nullptr,FALSE);
    }
    void paint(HDC dc){
        blit(dc,0,0,shot.width,shot.height,shot.pixels.get());
        RECT r=doc.selection;
        auto brush=GetSysColorBrush(COLOR_HIGHLIGHT);
        if(selected()){
            auto image=doc.render();
            blit(dc,r.left,r.top,image.w,image.h,image.pixels.data());
            InflateRect(&r,1,1);
            FrameRect(dc,&r,brush);
            int n=px(5);
            for(auto x:{r.left,(r.left+r.right)/2,r.right}) for(auto y:{r.top,(r.top+r.bottom)/2,r.bottom}){
                if(x!=r.left && x!=r.right && y!=r.top && y!=r.bottom)continue;
                LONG gx=x==r.left?x-n:x==r.right?x:x-n/2;
                LONG gy=y==r.top?y-n:y==r.bottom?y:y-n/2;
                RECT grip{gx,gy,gx+n,gy+n};
                ToolbarStyle::rounded(dc,grip,n,style.accent,style.panel);
            }
        }
        if(redact && !IsRectEmpty(&pending)) DrawFocusRect(dc,&pending);
        if(!hidden){
            style.background(dc,bar,dpi);
            if(width(bar)==7*px(80)+px(7)){
                for(int col:{2,4,6}){
                    LONG x=bar.left+col*px(80)+px(7)/2;
                    RECT line{x,bar.top+px(16),x+1,bar.top+px(50)};
                    SetDCBrushColor(dc,style.line);
                    FillRect(dc,&line,(HBRUSH)GetStockObject(DC_BRUSH));
                }
            }
        }
        shot.painted=true;
    }
    void down(POINT p){
        if(!hidden && PtInRect(&bar,p)) return;
        note.clear();
        SetFocus(wnd);
        anchor=p;
        initial=doc.selection;
        drag=hit(p);
        if(redact && !PtInRect(&initial,p)){drag=0;return;}
        SetCapture(wnd);
    }
    void move(POINT p){
        if(!drag) return;
        p.x=std::clamp(p.x,0L,bounds.right);
        p.y=std::clamp(p.y,0L,bounds.bottom);
        RECT r=initial;
        if(drag==32){
            auto box=ordered(anchor,p);
            IntersectRect(&pending,&box,&initial);
        }else{
            if(drag==16) r=ordered(anchor,p);
            else if(drag==64) OffsetRect(&r,std::clamp(p.x-anchor.x,-r.left,bounds.right-r.right),
                                           std::clamp(p.y-anchor.y,-r.top,bounds.bottom-r.bottom));
            else{
                if(drag&1) r.left=std::min(p.x,r.right-1);
                if(drag&2) r.right=std::max(p.x,r.left+1);
                if(drag&4) r.top=std::min(p.y,r.bottom-1);
                if(drag&8) r.bottom=std::max(p.y,r.top+1);
            }
            if(!IsRectEmpty(&r)) doc.selection=r;
        }
        InvalidateRect(wnd,nullptr,FALSE);
    }
    void apply(){
        if(!doc.add(pending)) note=L"Draw inside the selection. Maximum 64 masks.";
        pending={};
    }
    void up(POINT p){
        if(!drag) return;
        move(p);
        if(drag==32) apply();
        drag=0;
        ReleaseCapture();
        layout();
    }

    void save(){
        wchar_t name[MAX_PATH]=L"Shotbase.png";
        OPENFILENAMEW file{sizeof(file)};
        file.hwndOwner=wnd;
        file.lpstrFilter=L"PNG image\0*.png\0";
        file.lpstrDefExt=L"png";
        file.lpstrFile=name;
        file.nMaxFile=MAX_PATH;
        file.Flags=OFN_PATHMUSTEXIST|OFN_NOCHANGEDIR|OFN_EXPLORER;
        dialog=true;
        bool chosen=GetSaveFileNameW(&file);
        dialog=false;
        if(!chosen){
            note=CommDlgExtendedError()?L"Save dialog unavailable. Retry.":L"Save cancelled. Edits kept.";
            return;
        }
        if(!std::wstring(name).ends_with(L".png") && !std::wstring(name).ends_with(L".PNG")){
            note=L"Choose a new file ending in .png";
            return;
        }
        saveNew(name,bytesOf(doc.render().png()));
        note=L"PNG saved. Esc closes the editor.";
    }
    transfer::DataPackage package(){
        auto stream=doc.render().png();
        transfer::DataPackage data;
        data.Properties().Title(L"Shotbase capture");
        data.SetBitmap(RandomAccessStreamReference::CreateFromStream(stream));
        return data;
    }
    void share(){
        auto data=package();
        auto api=get_activation_factory<transfer::DataTransferManager,IDataTransferManagerInterop>();
        if(!manager) check_hresult(api->GetForWindow(wnd,guid_of<transfer::DataTransferManager>(),put_abi(manager)));
        if(token.value) manager.DataRequested(token);
        token=manager.DataRequested([data](auto const&,transfer::DataRequestedEventArgs const& args){
            args.Request().Data(data);
        });
        sharing=true;
        check_hresult(api->ShowShareUIForWindow(wnd));
        note=L"Share opened. If cancelled, edits remain available.";
    }
    void command(int id){
        if(drag) return;
        note.clear();
        if(id==Cancel){PostQuitMessage(0);return;}
        if(!IsRectEmpty(&pending) && (id==Save || id==Share)){
            note=L"Press Enter to apply the pending mask or S to discard it.";
            SetFocus(wnd);
            layout();
            return;
        }
        if(!selected() && id!=Select){note=L"Select an area first.";layout();return;}
        pending={};
        try{
            switch(id){
                case Select: redact=false; break;
                case Redact: redact=true; break;
                case Undo: if(doc.applied) --doc.applied; break;
                case Redo: if(doc.applied<doc.masks.size()) ++doc.applied; break;
                case Save: save(); break;
                case Share: share(); break;
            }
        }catch(...){
            sharing=false;
            note=id==Share?L"Share unavailable. Use Save As. Edits kept.":L"Save failed. Try a new name in a writable folder.";
        }
        SetFocus(wnd);
        layout();
    }
    bool key(int k,bool ctrl,bool shift){
        if(k==VK_ESCAPE){PostQuitMessage(0);return true;}
        if(drag) return true;
        if(k==VK_F2){toggleBar();return true;}
        if(hidden && (k==VK_RETURN || k=='S' || k=='R')) toggleBar();
        if(ctrl && k=='A'){
            doc.selection=bounds; redact=false; pending={}; note.clear(); layout();
        }else if(ctrl && (k=='Z'||k=='Y')) command(k=='Y'||shift?Redo:Undo);
        else if(k=='S') command(ctrl?Save:Select);
        else if(k=='R') command(Redact);
        else if(k==VK_RETURN){
            if(redact && !IsRectEmpty(&pending)){apply();layout();}
            else command(Save);
        }else if(selected() && k>=VK_LEFT && k<=VK_DOWN){
            RECT& r=redact?pending:doc.selection;
            RECT limit=redact?doc.selection:bounds;
            if(IsRectEmpty(&r)){
                r=limit;
                r.right=std::min(r.right,r.left+px(32));
                r.bottom=std::min(r.bottom,r.top+px(20));
            }
            int step=ctrl?10:1;
            int dx=((k==VK_RIGHT)-(k==VK_LEFT))*step,dy=((k==VK_DOWN)-(k==VK_UP))*step;
            if(shift){
                r.right=std::clamp(r.right+dx,r.left+1,limit.right);
                r.bottom=std::clamp(r.bottom+dy,r.top+1,limit.bottom);
            }else OffsetRect(&r,std::clamp(LONG(dx),limit.left-r.left,limit.right-r.right),
                              std::clamp(LONG(dy),limit.top-r.top,limit.bottom-r.bottom));
            note.clear();
            layout();
        }else return false;
        return true;
    }
};

static LRESULT CALLBACK preview(HWND wnd,UINT msg,WPARAM wp,LPARAM lp){
    if(msg==WM_NCCREATE)
        SetWindowLongPtrW(wnd,GWLP_USERDATA,(LONG_PTR)reinterpret_cast<CREATESTRUCTW*>(lp)->lpCreateParams);
    auto e=reinterpret_cast<Editor*>(GetWindowLongPtrW(wnd,GWLP_USERDATA));
    if(!e) return DefWindowProcW(wnd,msg,wp,lp);
    POINT p{GET_X_LPARAM(lp),GET_Y_LPARAM(lp)};
    try{
        switch(msg){
            case WM_SETCURSOR:
                if((HWND)wp==wnd && LOWORD(lp)==HTCLIENT){e->cursor();return TRUE;}
                break;
            case WM_TIMER:
                if(wp==ToolbarStyle::timer){
                    auto& skin=e->style;
                    if(skin.hot>=0) InvalidateRect(e->buttons[skin.hot],nullptr,FALSE);
                    if(skin.hot<0 || GetTickCount64()-skin.entered>=100) KillTimer(wnd,wp);
                    return 0;
                }
                break;
            case WM_SYSCOLORCHANGE: case WM_THEMECHANGED: case WM_SETTINGCHANGE:
                if(e->status){
                    e->style.refresh();
                    RedrawWindow(wnd,nullptr,nullptr,RDW_INVALIDATE|RDW_ALLCHILDREN);
                }
                break;
            case WM_CTLCOLORSTATIC:
                if(e->style.surface){
                    SetTextColor((HDC)wp,e->style.ink);
                    SetBkColor((HDC)wp,e->style.panel);
                    return (LRESULT)e->style.surface;
                }
                break;
            case WM_DRAWITEM:
                if(wp>=1 && wp<=7 && e->style.surface){
                    e->style.button(*reinterpret_cast<DRAWITEMSTRUCT*>(lp),e->font,e->dpi,wp==(e->redact?2u:1u));
                    return TRUE;
                }
                break;

            case WM_PAINT:{
                PAINTSTRUCT ps{};
                auto dc=BeginPaint(wnd,&ps);
                try{e->paint(dc);}catch(...){PostQuitMessage(1);}
                EndPaint(wnd,&ps);
                return 0;
            }
            case WM_LBUTTONDOWN: e->down(p);return 0;
            case WM_MOUSEMOVE: e->move(p);return 0;
            case WM_LBUTTONUP: e->up(p);return 0;
            case WM_CAPTURECHANGED:
                if(e->drag){e->drag=0;e->doc.selection=e->initial;e->pending={};e->layout();}
                return 0;
            case WM_COMMAND:
                if(HIWORD(wp)==BN_CLICKED) e->command(LOWORD(wp));
                return 0;
            case WM_KEYDOWN:
                if(e->key(int(wp),GetKeyState(VK_CONTROL)<0,GetKeyState(VK_SHIFT)<0))return 0;
                break;
            case WM_ACTIVATEAPP:
                if(wp) e->sharing=false;
                else if(!e->sharing && !e->dialog) PostQuitMessage(0);
                break;
            case WM_POWERBROADCAST:
                if(wp!=PBT_APMSUSPEND) break;
                [[fallthrough]];
            case WM_CLOSE: case WM_DISPLAYCHANGE: case WM_DPICHANGED: case WM_WTSSESSION_CHANGE:
                PostQuitMessage(0);return 0;
        }
    }catch(...){PostQuitMessage(1);return 0;}
    return DefWindowProcW(wnd,msg,wp,lp);
}
