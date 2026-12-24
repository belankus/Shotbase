#pragma once

// Own only the final, flattened crop. No additional image is written to disk.
struct SavedPreview {
    Image image{};
    std::wstring name;
    UINT dpi{};
    output::fs::path path;
    bool open=false,leaving=false;
    BOOL animate=TRUE;
    ULONGLONG started=0;
    int x=0,y=0;
    double visible=0,exitFrom=1;
    void frame(HWND wnd,double value){
        visible=value;
        SetLayeredWindowAttributes(wnd,0,BYTE(255*value),LWA_ALPHA);
        SetWindowPos(wnd,nullptr,x+int(px(30)*(1-value)),y,0,0,SWP_NOACTIVATE|SWP_NOSIZE|SWP_NOZORDER);
    }
    void dismiss(HWND wnd,bool clicked){
        if(leaving)return;
        open=clicked;
        leaving=true;
        exitFrom=visible;
        started=GetTickCount64();
        if(!animate || !SetTimer(wnd,1,15,nullptr))DestroyWindow(wnd);
    }
    void tick(HWND wnd){
        auto elapsed=GetTickCount64()-started;
        if(leaving){
            if(elapsed>=155){DestroyWindow(wnd);return;}
            double t=elapsed/155.0;
            frame(wnd,exitFrom*(1-t*t));
        }else if(animate && elapsed<210){
            double t=1-elapsed/210.0;
            frame(wnd,1-t*t*t);
        }else if(elapsed>=4500)dismiss(wnd,false);
        else{
            frame(wnd,1);
            SetTimer(wnd,1,UINT(4500-elapsed),nullptr);
        }
    }
    int px(int n) const { return MulDiv(n,dpi,96); }

    void paint(HWND wnd,HDC dc){
        RECT r{};
        GetClientRect(wnd,&r);
        auto brush=GetStockObject(DC_BRUSH);
        SetDCBrushColor(dc,RGB(33,35,40));
        FillRect(dc,&r,(HBRUSH)brush);
        int pad=px(14), w=r.right-2*pad, h=px(130);
        RECT frame{pad,pad,pad+w,pad+h};
        SetDCBrushColor(dc,RGB(20,21,24));
        FillRect(dc,&frame,(HBRUSH)brush);
        double scale=std::min(double(w)/image.w,double(h)/image.h);
        int iw=std::max(1,int(image.w*scale)),ih=std::max(1,int(image.h*scale));
        BITMAPINFO info{};
        info.bmiHeader={sizeof(BITMAPINFOHEADER),image.w,-image.h,1,32,BI_RGB};
        SetStretchBltMode(dc,HALFTONE);
        SetBrushOrgEx(dc,0,0,nullptr);
        StretchDIBits(dc,pad+(w-iw)/2,pad+(h-ih)/2,iw,ih,0,0,image.w,image.h,
            image.pixels.data(),&info,DIB_RGB_COLORS,SRCCOPY);
        SetBkMode(dc,TRANSPARENT);
        auto line=[&](int y,int size,int weight,COLORREF color,const wchar_t* text,UINT flags){
            auto font=CreateFontW(-px(size),0,0,0,weight,0,0,0,DEFAULT_CHARSET,0,0,CLEARTYPE_QUALITY,0,L"Segoe UI");
            auto old=SelectObject(dc,font);
            SetTextColor(dc,color);
            RECT box{pad,px(y),r.right-pad,r.bottom};
            DrawTextW(dc,text,-1,&box,DT_SINGLELINE|DT_NOPREFIX|DT_END_ELLIPSIS|flags);
            SelectObject(dc,old);
            DeleteObject(font);
        };
        line(153,15,600,RGB(158,234,196),L"Screenshot saved",0);
        line(151,18,400,RGB(225,225,230),L"×",DT_RIGHT);
        line(178,13,400,RGB(225,225,230),name.c_str(),0);
    }
    static LRESULT CALLBACK proc(HWND hwnd,UINT msg,WPARAM wp,LPARAM lp){
        if(msg==WM_NCCREATE)
            SetWindowLongPtrW(hwnd,GWLP_USERDATA,(LONG_PTR)((CREATESTRUCTW*)lp)->lpCreateParams);
        auto self=(SavedPreview*)GetWindowLongPtrW(hwnd,GWLP_USERDATA);
        if(msg==WM_PAINT && self){
            PAINTSTRUCT ps{};
            auto dc=BeginPaint(hwnd,&ps);
            self->paint(hwnd,dc);
            EndPaint(hwnd,&ps);
            return 0;
        }
        if(msg==WM_TIMER && self){self->tick(hwnd);return 0;}
        if(msg==WM_LBUTTONUP && self){
            int x=LOWORD(lp),y=HIWORD(lp);
            bool close=x>=self->px(302) && y>=self->px(145) && y<self->px(180);
            self->dismiss(hwnd,!close);
            return 0;
        }
        if(msg==WM_CLOSE || msg==WM_DISPLAYCHANGE ||
           msg==WM_WTSSESSION_CHANGE || msg==WM_DPICHANGED){
            DestroyWindow(hwnd);
            return 0;
        }
        return DefWindowProcW(hwnd,msg,wp,lp);
    }
    void show(HINSTANCE instance,RECT work){
        if(image.pixels.empty())return;
        WNDCLASSW cls{};
        cls.hInstance=instance;
        cls.lpszClassName=L"Shotbase.Saved";
        cls.lpfnWndProc=proc;
        cls.hCursor=LoadCursorW(nullptr,IDC_HAND);
        if(!RegisterClassW(&cls))return;
        x=work.right-px(356); y=work.bottom-px(224);
        auto wnd=CreateWindowExW(WS_EX_LAYERED|WS_EX_TOPMOST|WS_EX_NOACTIVATE|WS_EX_TOOLWINDOW,cls.lpszClassName,
            L"Shotbase · Screenshot saved",WS_POPUP,x,y,
            px(340),px(208),nullptr,nullptr,instance,this);
        if(!wnd)return;
        WTSRegisterSessionNotification(wnd,NOTIFY_FOR_THIS_SESSION);
        DWORD corner=2;
        DwmSetWindowAttribute(wnd,DWMWA_WINDOW_CORNER_PREFERENCE,&corner,sizeof(corner));
        SystemParametersInfoW(SPI_GETCLIENTAREAANIMATION,0,&animate,0);
        started=GetTickCount64();
        frame(wnd,animate?0:1);
        if(SetTimer(wnd,1,animate?15:4500,nullptr)){
            ShowWindow(wnd,SW_SHOWNOACTIVATE);
            MSG msg{};
            while(IsWindow(wnd) && GetMessageW(&msg,nullptr,0,0)>0)DispatchMessageW(&msg);
        }
        if(IsWindow(wnd))DestroyWindow(wnd);
    }
};
