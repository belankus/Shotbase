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

#include "Annotations.h"

static void applyEffect(Image& image,RECT r,Effect kind,COLORREF solid=0){
    auto pixel=[&](int x,int y){return &image.pixels[4*(size_t(y)*image.w+x)];};
    if(kind==Effect::Blur){
        // Two sliding windows, each confined to the selected edit.
        for(int axis=0;axis<2;axis++){
            int len=axis?height(r):width(r), lines=axis?width(r):height(r);
            std::vector<uint8_t> row(len*4);
            for(int j=0;j<lines;j++){
                auto at=[&](int i){return pixel(r.left+(axis?j:i),r.top+(axis?i:j));};
                int sum[3]{},lo=0,hi=0;
                for(int i=0;i<len;i++){
                    while(hi<len && hi<=i+8){
                        auto p=at(hi++);
                        for(int c=0;c<3;c++)sum[c]+=p[c];
                    }
                    if(lo<i-8){
                        auto p=at(lo++);
                        for(int c=0;c<3;c++)sum[c]-=p[c];
                    }
                    for(int c=0;c<3;c++)row[i*4+c]=uint8_t(sum[c]/(hi-lo));
                }
                for(int i=0;i<len;i++)memcpy(at(i),row.data()+4*i,3);
            }
        }
    }else if(kind==Effect::Pixelate){
        for(int y=r.top;y<r.bottom;y+=10)for(int x=r.left;x<r.right;x+=10){
            int endX=std::min<LONG>(x+10,r.right),endY=std::min<LONG>(y+10,r.bottom);
            int sum[3]{};
            for(int j=y;j<endY;j++)for(int i=x;i<endX;i++)
                for(int c=0;c<3;c++)sum[c]+=pixel(i,j)[c];
            for(int j=y;j<endY;j++)for(int i=x;i<endX;i++)
                for(int c=0;c<3;c++)pixel(i,j)[c]=uint8_t(sum[c]/((endX-x)*(endY-y)));
        }
    }else{
        for(int y=r.top;y<r.bottom;y++)for(int x=r.left;x<r.right;x++){
            auto p=pixel(x,y);
            if(kind==Effect::Solid){p[0]=GetBValue(solid);p[1]=GetGValue(solid);p[2]=GetRValue(solid);}
            else if(x<r.left+3 || y<r.top+3 || x>=r.right-3 || y>=r.bottom-3){
                p[0]=48;p[1]=48;p[2]=240;
            }
        }
    }
}

// Each command is a physical rectangle on the immutable monitor snapshot.
// Keep a bounded history without throwing away earlier redactions.
struct Document {
    const Snapshot& source;
    RECT selection{};
    std::vector<Edit> masks;
    size_t applied=0;

    bool add(RECT r,Effect kind=Effect::Solid){
        RECT clipped{};
        if(applied>=64 || !IntersectRect(&clipped,&selection,&r)) return false;
        masks.resize(applied);
        masks.push_back({clipped,kind});
        ++applied;
        return true;
    }
    bool commit(Edit edit){
        if(applied>=64)return false;
        masks.resize(applied);
        masks.push_back(std::move(edit));
        ++applied;
        return true;
    }
    bool visible(size_t index) const {
        if(masks[index].removed)return false;
        for(size_t j=index+1;j<applied;j++)if(masks[j].previous==int(index))return false;
        return true;
    }
    Appearance background() const {
        for(size_t j=applied;j>0;--j)if(masks[j-1].kind==Effect::Background)return masks[j-1].style;
        return {};
    }
    Image render(bool decorate=true,int replacement=-1,const Edit* draft=nullptr) const {
        int w=width(selection), h=height(selection);
        require(w>0 && h>0 && selection.left>=0 && selection.top>=0 &&
                selection.right<=source.width && selection.bottom<=source.height);
        Image image{w,h,std::vector<uint8_t>(size_t(w)*h*4)};
        for(int y=0;y<h;y++){
            auto dst=image.pixels.data()+y*w*4;
            memcpy(dst,source.pixels.get()+((selection.top+y)*source.width+selection.left)*4,w*4);
            for(int x=0;x<w;x++) dst[4*x+3]=255;
        }
        // Hide sensitive pixels before sampling and restore solid masks last.
        for(int pass=0;pass<3;pass++)for(size_t i=0;i<applied;i++){
            if(!visible(i))continue;
            const auto& edit=draft && int(i)==replacement?*draft:masks[i];
            if(edit.kind==Effect::Background)continue;
            if((pass==1)==(edit.kind==Effect::Solid))continue;
            RECT r{};
            if(!IntersectRect(&r,&selection,&edit.area))continue;
            OffsetRect(&r,-selection.left,-selection.top);
            if(edit.kind>=Effect::Box)annotate(image,edit,selection);
            else applyEffect(image,r,edit.kind,edit.style.color);
        }
        auto bg=background();
        if(decorate && bg.background)return framed(image,bg);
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


#include <fstream>
#include "LibraryOutput.h"
#include "ToolbarStyle.h"

struct Editor {
    Snapshot& shot;
    UINT dpi;
    Document doc{shot};
    HWND wnd{}, status{};
    HFONT font{};
    enum Tool {Select=1,Redact,Undo,Redo,Save,Share,Cancel,Blur,Pixelate,Box,Copy,Library,AreaMenu,More,
        EditMode,TextTool,Highlight,PenTool,Arrow,Background,ColorChoice,SizeChoice,Options,Remove,Back,Layout};
    static constexpr int primary[]={Select,AreaMenu,EditMode,Back,Redact,Blur,Pixelate,TextTool,Highlight,PenTool,Arrow,Box,Background,Undo,Redo,Copy,Library,More,Cancel,ColorChoice,SizeChoice,Options,Remove};
    bool extended=false,keyboard=false;
    std::array<Appearance,Layout> looks{};
    HWND input{};
    RECT properties{};
    std::vector<int> separators;
    std::vector<POINT> stroke;
    int object=-1;
    bool moving=false;
    POINT endPoint{};
    DrawingSession drawing;
    std::wstring profile;
    output::fs::path savedPath;
    Tool active=Select;
    Effect effect=Effect::Solid;
    std::array<HWND,Layout> buttons{};
    RECT bounds{0,0,shot.width,shot.height}, initial{}, pending{}, bar{};
    POINT anchor{};
    int drag=0,hoverEdge=-1;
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
        if(redact)return active==Background?0:32;
        auto r=doc.selection;
        if(!selected()) return 16;
        int t=px(9);
        RECT area=r;
        InflateRect(&area,t,t);
        if(!PtInRect(&area,p)) return 16;
        int edges=(abs(p.x-r.left)<=t?1:abs(p.x-r.right)<=t?2:0) |
                  (abs(p.y-r.top)<=t?4:abs(p.y-r.bottom)<=t?8:0);
        return edges?edges:64;
    }
    #include "ObjectControls.h"
    void cursor(){
        POINT p{};
        GetCursorPos(&p);
        ScreenToClient(wnd,&p);
        LPCWSTR shape=IDC_CROSS;
        switch(drag?drag:hit(p)){
            case 1: case 2: shape=IDC_SIZEWE;break;
            case 4: case 8: shape=IDC_SIZENS;break;
            case 5: case 10: shape=IDC_SIZENWSE;break;
            case 6: case 9: shape=IDC_SIZENESW;break;
            case 64: shape=IDC_SIZEALL;break;
        }
        if(moving)shape=objectCursor(handle);
        else if(!drag){
            auto target=targetAt(p);
            if(target.index>=0)shape=objectCursor(target.handle);
        }
        if(!hidden && !drag && (PtInRect(&bar,p)||PtInRect(&properties,p))) shape=IDC_ARROW;
        SetCursor(LoadCursorW(nullptr,shape));
    }
    void toggleBar(){
        hidden=!hidden;
        SetFocus(wnd);
        layout();
    }

    HDC buffer{};
    HBITMAP bitmap{};
    HGDIOBJ previousBitmap{};
    uint8_t* frame{};
    ~Editor(){
        if(previousBitmap) SelectObject(buffer,previousBitmap);
        if(bitmap) DeleteObject(bitmap);
        if(buffer) DeleteDC(buffer);
        if(manager && token.value) manager.DataRequested(token);
        if(font) DeleteObject(font);
    }
    int px(int n) const {return MulDiv(n,dpi,96);}
    bool selected() const {return !IsRectEmpty(&doc.selection);}
    void setup(HWND window){
        wnd=window;
        font=CreateFontW(-px(13),0,0,0,FW_MEDIUM,0,0,0,DEFAULT_CHARSET,0,0,CLEARTYPE_QUALITY,0,L"Segoe UI");
        const wchar_t* labels[]={L"&Select",L"&Redact",L"&Undo",L"Redo",L"Save &As",L"S&hare",L"&Cancel",L"Blur",L"Pixelate",L"Box",L"Copy",L"Save",L"Snipping area",L"More capture commands",
            L"Edit",L"Text",L"Highlight",L"Pen",L"Arrow",L"Background",L"Color",L"Size",L"Options",L"Delete annotation",L"Back to selection"};
        extended=std::ifstream("capture-toolbar.txt").get()=='1';
        looks[Highlight].color=RGB(255,225,70); looks[Highlight].stroke=28;
        looks[Background].color=RGB(215,217,255);
        looks[Box].color=looks[Arrow].color=looks[PenTool].color=RGB(240,48,48);
        looks[Arrow].stroke=5;
        looks[TextTool].color=RGB(24,45,70);
        looks[TextTool].text=L"Text";
        for(int id:primary){
            int i=id-1;
            buttons[i]=CreateWindowExW(0,L"BUTTON",labels[i],WS_CHILD|WS_TABSTOP|BS_OWNERDRAW,
                0,0,0,0,wnd,(HMENU)INT_PTR(i+1),nullptr,nullptr);
            check_pointer(buttons[i]);
            check_bool(SetWindowSubclass(buttons[i],hoverProc,i,(DWORD_PTR)this));
            SendMessageW(buttons[i],WM_SETFONT,(WPARAM)font,0);
        }
        style.setup(wnd,buttons,dpi);
        input=CreateWindowExW(WS_EX_CLIENTEDGE,L"EDIT",L"Text",WS_CHILD|WS_TABSTOP|ES_AUTOHSCROLL,
            0,0,0,0,wnd,(HMENU)100,nullptr,nullptr);
        check_pointer(input);
        SendMessageW(input,WM_SETFONT,(WPARAM)font,0);
        SendMessageW(input,EM_SETLIMITTEXT,160,0);
        status=CreateWindowExW(0,L"STATIC",L"",WS_CHILD|SS_CENTER|SS_CENTERIMAGE|SS_ENDELLIPSIS,
            0,0,0,0,wnd,nullptr,nullptr,nullptr);
        check_pointer(status);
        SendMessageW(status,WM_SETFONT,(WPARAM)font,0);
        layout();
    }
    #include "EditControls.h"
    std::unique_ptr<uint8_t[]> dimmed;
    void paint(HDC target,RECT dirty){
        if(IsRectEmpty(&dirty))return;
        if(!buffer){
            buffer=CreateCompatibleDC(target);
            check_pointer(buffer);
            BITMAPINFO info{};
            info.bmiHeader={sizeof(BITMAPINFOHEADER),shot.width,-shot.height,1,32,BI_RGB};
            void* data{};
            bitmap=CreateDIBSection(target,&info,DIB_RGB_COLORS,&data,nullptr,0);
            check_pointer(bitmap);
            previousBitmap=SelectObject(buffer,bitmap);
            check_pointer(previousBitmap);
            frame=static_cast<uint8_t*>(data);
        }
        auto dc=buffer;
        // Cache the dimmed preview once. Document and every export read the original.
        if(!dimmed){
            const size_t count=size_t(shot.width)*shot.height*4;
            dimmed=std::make_unique_for_overwrite<uint8_t[]>(count);
            for(size_t i=0;i<count;i+=4){
                for(int c=0;c<3;c++)
                    dimmed[i+c]=uint8_t((shot.pixels[i+c]*65+50)/100);
                dimmed[i+3]=255;
            }
        }
        // Finish queued GDI work before writing directly into the top-down DIB.
        GdiFlush();
        RECT r=doc.selection,inside{};
        IntersectRect(&inside,&dirty,&r);
        Image edited{};
        if(doc.applied && !IsRectEmpty(&inside) && (drag || !doc.background().background))edited=doc.render(false,object,moving?&previewMark:nullptr);
        for(int y=dirty.top;y<dirty.bottom;y++){
            size_t row=size_t(y)*shot.width*4;
            auto copyShade=[&](int left,int right){
                if(left<right)memcpy(frame+row+4*left,dimmed.get()+row+4*left,4*(right-left));
            };
            if(y<inside.top || y>=inside.bottom){
                copyShade(dirty.left,dirty.right);
                continue;
            }
            copyShade(dirty.left,inside.left);
            auto pos=row+4*inside.left;
            auto src=!edited.pixels.empty()?edited.pixels.data()+4*(size_t(y-r.top)*edited.w+inside.left-r.left)
                                :shot.pixels.get()+pos;
            memcpy(frame+pos,src,4*width(inside));
            copyShade(inside.right,dirty.right);
        }
        int saved=SaveDC(dc);
        check_bool(saved!=0);
        IntersectClipRect(dc,dirty.left,dirty.top,dirty.right,dirty.bottom);
        overlay(dc);
        RestoreDC(dc,saved);
        check_bool(BitBlt(target,dirty.left,dirty.top,width(dirty),height(dirty),dc,dirty.left,dirty.top,SRCCOPY));
        shot.painted=true;
    }
    void down(POINT p){
        if(!hidden && (PtInRect(&bar,p)||PtInRect(&properties,p)))return;
        if(redact && active==Background)return;
        finishText();
        note.clear();
        SetFocus(wnd);
        anchor=p;
        initial=doc.selection;
        auto target=targetAt(p);
        drag=target.index>=0?32:hit(p);
        if(redact && !PtInRect(&initial,p)){drag=0;return;}
        if(drag==32)startMark(p,target);
        SetCapture(wnd);
        if(!hidden)layout();
    }
    void move(POINT p){
        if(!drag){
            hoverObject(targetAt(p).index);
            if(selected() && !redact){
                int edge=hit(p);
                if(edge!=hoverEdge){hoverEdge=edge;InvalidateRect(wnd,nullptr,FALSE);}
            }
            return;
        }
        p.x=std::clamp(p.x,0L,bounds.right);
        p.y=std::clamp(p.y,0L,bounds.bottom);
        RECT before=drag==32?pending:doc.selection;
        RECT r=initial;
        if(drag==32){
            p.x=std::clamp(p.x,initial.left,initial.right-1);
            p.y=std::clamp(p.y,initial.top,initial.bottom-1);
            endPoint=p;
            auto box=ordered(anchor,p);
            if(moving){
                reshape(p);
                box=previewMark.area;
                InvalidateRect(wnd,nullptr,FALSE);
            }else if(effect==Effect::Pen || effect==Effect::Arrow || effect==Effect::Highlight){
                ++box.bottom;++box.right;
                if(effect==Effect::Pen){
                    if(stroke.size()<8192)stroke.push_back(p);
                    if(!IsRectEmpty(&pending))UnionRect(&box,&box,&pending);
                }
            }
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
        RECT after=drag==32?pending:doc.selection;
        if(EqualRect(&before,&after) && !(drag==32 && effect==Effect::Pen))return;
        RECT dirty{};
        UnionRect(&dirty,&before,&after);
        InflateRect(&dirty,px(100),px(48));
        InvalidateRect(wnd,&dirty,FALSE);
    }
    void apply(){
        if(IsRectEmpty(&pending)){note=L"Draw inside the selection.";return;}
        Edit e{pending,effect,looks[active]};
        if(effect==Effect::Arrow || effect==Effect::Highlight || effect==Effect::Pen){
            if(drag==32){
                if(effect==Effect::Pen)e.points=stroke;
                else e.points={anchor,endPoint};
            }else e.points={{pending.left,pending.top},{pending.right-1,pending.bottom-1}};
        }
        commit(std::move(e));
        pending={};
    }
    void up(POINT p){
        if(!drag) return;
        move(p);
        if(drag==32){finishMark();pending={};}
        moving=false;
        drag=0;
        ReleaseCapture();
        layout();
        if(redact && active==TextTool && !changed){
            SetFocus(input);SendMessageW(input,EM_SETSEL,0,-1);
        }
    }

    void save(){
        wchar_t name[MAX_PATH]{};
        wcscpy_s(name,output::uniqueFile({}).c_str());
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
        auto image=doc.render();
        saveNew(name,bytesOf(image.png()));
        savedPath=name;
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
    void library(){
        auto dir=output::folder();
        auto file=output::uniqueFile(dir);
        RECT area=doc.selection;
        POINT origin{};
        check_bool(ClientToScreen(wnd,&origin));
        OffsetRect(&area,origin.x,origin.y);
        auto image=doc.render();
        auto data=bytesOf(image.png());
        require(!output::prepareCapture(profile,file,area).GetNamedBoolean(L"consent"));
        output::publish(file,data);
        savedPath=std::move(file);
    }
    void chooseArea(){
        if(drag) return;
        auto menu=CreatePopupMenu();
        if(!menu) return;
        RECT pos{};
        GetWindowRect(buttons[AreaMenu-1],&pos);
        AppendMenuW(menu,MF_STRING,1,L"&Rectangle");
        AppendMenuW(menu,MF_STRING,2,L"&Fullscreen\tCtrl+A");
        int choice=TrackPopupMenu(menu,TPM_RETURNCMD|TPM_NONOTIFY,pos.left,pos.bottom,0,wnd,nullptr);
        DestroyMenu(menu);
        if(!choice) return;
        if(!IsRectEmpty(&pending)){
            note=L"Press Enter to apply the pending edit or S to discard it.";
        }else{
            doc.selection=choice==2?bounds:RECT{};
            redact=false;active=Select;object=hovered=-1;
            note.clear();
        }
        SetFocus(wnd);
        layout();
    }
    void command(int id){
        if(drag) return;
        finishText();
        hovered=-1;
        if(id==More){
            auto menu=CreatePopupMenu();
            if(!menu)return;
            AppendMenuW(menu,MF_STRING,Save,L"Save &as…\tCtrl+S");
            AppendMenuW(menu,MF_STRING,Share,L"S&hare\tAlt+H");
            AppendMenuW(menu,MF_SEPARATOR,0,nullptr);
            AppendMenuW(menu,MF_STRING,Layout,extended?L"Use &Compact toolbar":L"Use &Extended toolbar");
            RECT pos{};
            GetWindowRect(buttons[More-1],&pos);
            TPMPARAMS params{sizeof(params),pos};
            int choice=TrackPopupMenuEx(menu,TPM_RETURNCMD|TPM_NONOTIFY|TPM_RIGHTALIGN,
                pos.right,pos.bottom,wnd,&params);
            DestroyMenu(menu);
            if(!choice)return;
            id=choice;
        }
        note.clear();
        if(id==Cancel){PostQuitMessage(0);return;}
        if(!IsRectEmpty(&pending) && (id==Save || id==Share || id==Library || id==Copy)){
            note=L"Press Enter to apply the pending edit or S to discard it.";
            SetFocus(wnd);
            layout();
            return;
        }
        if(!selected() && id!=Select){note=L"Select an area first.";layout();return;}
        pending={};
        try{
            switch(id){
                case Layout:{
                    std::ofstream f("capture-toolbar.txt",std::ios::trunc);
                    f<<(extended?"0":"1");f.close();
                    if(!f)note=L"Layout changed for this capture only.";
                    extended=!extended;
                    break;
                }
                case Remove:revise(true);break;
                case Options:case ColorChoice:case SizeChoice:configure(id);break;
                case Back:case Select: redact=false;active=Select;object=-1;break;
                case EditMode:case Redact:case Blur:case Pixelate:case Box:
                case TextTool:case PenTool:case Highlight:case Arrow:case Background:
                    if(id==EditMode)id=Redact;
                    redact=true;active=Tool(id);
                    effect=id==Blur?Effect::Blur:id==Pixelate?Effect::Pixelate:id==Box?Effect::Box:
                        id==TextTool?Effect::Text:id==PenTool?Effect::Pen:id==Highlight?Effect::Highlight:
                        id==Arrow?Effect::Arrow:id==Background?Effect::Background:Effect::Solid;
                    setObject(-1);
                    if(id==Blur || id==Pixelate)note=L"For sensitive information use Redact.";
                    if(id==Background){
                        if(doc.background().background)looks[Background]=doc.background();
                        configure(Options);
                    }
                    break;
                case Copy: output::copy(wnd,doc.render()); note=L"Copied. Clipboard history may retain this image."; break;
                case Library: library(); break;
                case Undo:case Redo:
                    object=-1;
                    if(id==Undo && doc.applied)--doc.applied;
                    if(id==Redo && doc.applied<doc.masks.size())++doc.applied;
                    if(active==Background)looks[Background]=doc.background();
                    break;
                case Save: save(); break;
                case Share: share(); break;
            }
        }catch(...){
            sharing=false;
            note=id==Library?L"Library unavailable. Check access and monitoring or use Save As.":
                 id==Copy?L"Clipboard unavailable. Retry Copy.":id==Share?L"Share unavailable. Use Save As. Edits kept.":L"Save failed. Try a new name in a writable folder.";
        }
        if(!savedPath.empty()){PostQuitMessage(0);return;}
        SetFocus(wnd);
        layout();
    }
    bool key(int k,bool ctrl,bool shift){
        if(k==VK_ESCAPE){PostQuitMessage(0);return true;}
        if(drag) return true;
        if(k==VK_F2){toggleBar();return true;}
        if(hidden && (k==VK_RETURN || k=='S' || k=='R')) toggleBar();
        if(ctrl && k=='A'){
            doc.selection=bounds; redact=false;active=Select;object=hovered=-1; pending={}; note.clear(); layout();
        }else if(ctrl && (k=='Z'||k=='Y')) command(k=='Y'||shift?Redo:Undo);
        else if(k=='S') command(ctrl?Save:Select);
        else if(ctrl && k=='L') command(Library);
        else if(ctrl && k=='C') command(Copy);
        else if(!ctrl && k=='E')command(EditMode);
        else if(!ctrl && k=='T')command(TextTool);
        else if(!ctrl && k=='D')command(PenTool);
        else if(!ctrl && k=='A')command(Arrow);
        else if(!ctrl && k=='H')command(Highlight);
        else if(!ctrl && k=='B') command(Blur);
        else if(!ctrl && k=='P') command(Pixelate);
        else if(!ctrl && k=='O') command(Box);
        else if(k=='R') command(Redact);
        else if(k==VK_RETURN){
            if(redact && !IsRectEmpty(&pending)){apply();layout();}
            else command(Library);
        }else if(selected() && k>=VK_LEFT && k<=VK_DOWN){
            if(redact && active==Background)return true;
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
                if(wp>=1 && wp<Editor::Layout && e->style.surface){
                    e->style.button(*reinterpret_cast<DRAWITEMSTRUCT*>(lp),e->font,e->dpi,e->keyboard,wp==(e->redact?UINT(e->active):1u));
                    return TRUE;
                }
                break;

            case WM_PAINT:{
                PAINTSTRUCT ps{};
                auto dc=BeginPaint(wnd,&ps);
                try{e->paint(dc,ps.rcPaint);}catch(...){PostQuitMessage(1);}
                EndPaint(wnd,&ps);
                return 0;
            }
            case WM_LBUTTONDOWN: e->keyboard=false;e->down(p);return 0;
            case WM_MOUSEMOVE: e->move(p);return 0;
            case WM_MOUSELEAVE:e->hoverObject(-1);return 0;
            case WM_LBUTTONUP: e->up(p);return 0;
            case WM_CAPTURECHANGED:
                if(e->drag){e->drag=0;e->moving=false;e->doc.selection=e->initial;e->pending={};e->layout();}
                return 0;
            case WM_COMMAND:
                if((HWND)lp==e->input){
                    if(HIWORD(wp)==EN_KILLFOCUS){e->finishText();e->layout();}
                    return 0;
                }
                if(HIWORD(wp)==BN_CLICKED){
                    if(LOWORD(wp)==Editor::AreaMenu) e->chooseArea();
                    else e->command(LOWORD(wp));
                }
                return 0;
            case WM_KEYDOWN:
                if(e->key(int(wp),GetKeyState(VK_CONTROL)<0,GetKeyState(VK_SHIFT)<0))return 0;
                break;
            case WM_ACTIVATEAPP:
                if(wp) e->sharing=false;
                else if(!e->sharing && !e->dialog && e->savedPath.empty()) PostQuitMessage(0);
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
