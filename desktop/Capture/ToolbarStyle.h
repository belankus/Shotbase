#pragma once
#include <commctrl.h>
#pragma comment(lib,"comctl32.lib")

// Keep HWND buttons and their UI Automation providers. Custom draw changes only
// the visuals. Measurements are in DIPs, with the same radii as Gallery.xaml.
struct ToolbarStyle {
    COLORREF panel,ink,muted,line,accent,tint,hover,active;
    bool contrast{},motion{};
    HFONT symbols{};
    HBRUSH surface{};
    HWND tips{};
    int hot=-1;
    ULONGLONG entered{};
    static constexpr UINT timer=71;

    ~ToolbarStyle(){
        if(symbols) DeleteObject(symbols);
        if(surface) DeleteObject(surface);
    }

    void refresh(){
        HIGHCONTRASTW hc{sizeof(hc)};
        contrast=SystemParametersInfoW(SPI_GETHIGHCONTRAST,sizeof(hc),&hc,0) && (hc.dwFlags&HCF_HIGHCONTRASTON);
        BOOL effects=FALSE;
        SystemParametersInfoW(SPI_GETCLIENTAREAANIMATION,0,&effects,0);
        DWORD light=1,size=sizeof(light);
        if(RegGetValueW(HKEY_CURRENT_USER,L"Software\\Microsoft\\Windows\\CurrentVersion\\Themes\\Personalize",
                     L"AppsUseLightTheme",RRF_RT_REG_DWORD,nullptr,&light,&size)!=ERROR_SUCCESS) light=1;
#ifdef CAPTURE_TEST
        wchar_t mode[16]{};
        GetEnvironmentVariableW(L"SHOTBASE_TEST_THEME",mode,16);
        if(!wcscmp(mode,L"dark")) light=0;
        if(!wcscmp(mode,L"light")) light=1;
        if(!wcscmp(mode,L"contrast")) contrast=true;
        if(*mode) effects=FALSE;
#endif
        motion=effects && !contrast;
        if(contrast){
            panel=GetSysColor(COLOR_WINDOW);
            ink=GetSysColor(COLOR_WINDOWTEXT);
            muted=GetSysColor(COLOR_GRAYTEXT);
            line=ink;
            accent=GetSysColor(COLOR_HIGHLIGHT);
            active=GetSysColor(COLOR_HIGHLIGHTTEXT);
            tint=hover=accent;
        }else{
            panel=light?RGB(253,253,254):RGB(35,37,42);
            ink=light?RGB(26,34,49):RGB(246,248,254);
            muted=light?RGB(113,122,138):RGB(163,170,184);
            line=light?RGB(203,211,224):RGB(86,94,111);
            accent=light?RGB(20,83,180):RGB(146,194,255);
            tint=light?RGB(222,235,255):RGB(40,66,103);
            hover=light?RGB(235,239,246):RGB(57,61,70);
            active=accent;
        }
        if(surface) DeleteObject(surface);
        surface=CreateSolidBrush(panel);
    }

    template<size_t N>
    void setup(HWND owner,const std::array<HWND,N>& buttons,UINT dpi){
        INITCOMMONCONTROLSEX common{sizeof(common),ICC_WIN95_CLASSES};
        check_bool(InitCommonControlsEx(&common));
        refresh();
        symbols=CreateFontW(-MulDiv(18,dpi,96),0,0,0,FW_NORMAL,0,0,0,DEFAULT_CHARSET,0,0,
                           ANTIALIASED_QUALITY,0,L"Segoe Fluent Icons");
        tips=CreateWindowExW(WS_EX_TOPMOST|WS_EX_NOACTIVATE,TOOLTIPS_CLASSW,nullptr,
            WS_POPUP|TTS_ALWAYSTIP|TTS_NOPREFIX,0,0,0,0,owner,nullptr,nullptr,nullptr);
        if(!tips) return;
        static const wchar_t* hints[]={L"Select or move region (S)",
            L"Draw a solid mask (R)  •  Apply keyboard mask (Enter)",L"Undo (Ctrl+Z)",L"Redo (Ctrl+Y)",
            L"Save As (Ctrl+S)",L"Share the final PNG (Alt+H)",L"Cancel capture (Esc)",
            L"Blur (B)",L"Pixelate (P)",L"Outline rectangle (O)",L"Copy to clipboard (Ctrl+C)",L"Save (Enter or Ctrl+L)",
            L"Snipping area: Rectangle or Fullscreen (Ctrl+A)",L"More capture commands",L"Edit (E)",L"Text (T)",L"Highlight (H)",L"Pen (D)",L"Arrow (A)",L"Background",L"Color",L"Size",L"Properties",L"Delete annotation",L"Back to selection (S)"};
        for(int i=0;i<int(buttons.size());++i){
            if(!buttons[i])continue;
            TOOLINFOW tool{TTTOOLINFOW_V2_SIZE};
            tool.hwnd=owner;
            tool.uFlags=TTF_IDISHWND|TTF_SUBCLASS;
            tool.uId=(UINT_PTR)buttons[i];
            tool.lpszText=const_cast<wchar_t*>(hints[i]);
            SendMessageW(tips,TTM_ADDTOOLW,0,(LPARAM)&tool);
        }
    }

    static void rounded(HDC dc,RECT r,int radius,COLORREF fill,COLORREF edge){
        auto pen=SelectObject(dc,GetStockObject(DC_PEN));
        auto brush=SelectObject(dc,GetStockObject(DC_BRUSH));
        SetDCPenColor(dc,edge);
        SetDCBrushColor(dc,fill);
        RoundRect(dc,r.left,r.top,r.right,r.bottom,2*radius,2*radius);
        SelectObject(dc,brush);
        SelectObject(dc,pen);
    }
    static COLORREF blend(COLORREF a,COLORREF b,int amount){
        auto channel=[=](int x,int y){return x+(y-x)*amount/100;};
        return RGB(channel(GetRValue(a),GetRValue(b)),channel(GetGValue(a),GetGValue(b)),
                   channel(GetBValue(a),GetBValue(b)));
    }
    void background(HDC dc,RECT bar,UINT dpi){
        int radius=MulDiv(8,dpi,96);
        if(!contrast){
            RECT shadow=bar;
            OffsetRect(&shadow,0,MulDiv(2,dpi,96));
            COLORREF shade=blend(panel,RGB(0,0,0),16);
            rounded(dc,shadow,radius,shade,shade);
        }
        rounded(dc,bar,radius,panel,contrast?line:panel);
    }
    COLORREF swatch{};
    int amount{};
    std::wstring option;
    void button(const DRAWITEMSTRUCT& d,HFONT font,UINT dpi,bool keyboard,bool selected){
        const wchar_t* icons[]={L"\uE8B3",L"\uE91B",L"\uE7A7",L"\uE7A6",L"\uE792",L"\uE72D",L"\uE711",
            L"\uE7A3",L"\uE80A",L"\uE739",L"\uE8C8",L"\uE74E",L"",L"\uE712",L"\uE70F",L"\uE8D2",L"\uE7E6",L"\uED63",L"\uE8A7",L"\uEB9F",L"",L"",L"",L"\uE74D",L"\uE72B"};
        const int index=int(d.CtlID)-1;
        auto px=[dpi](int v){return MulDiv(v,dpi,96);};
        auto dc=d.hDC;
        int saved=SaveDC(dc);
        RECT r=d.rcItem;
        FillRect(dc,&r,surface);
        bool disabled=(d.itemState&ODS_DISABLED)!=0;
        bool pressed=(d.itemState&ODS_SELECTED)!=0;
        bool over=hot==index && !disabled;
        bool focused=keyboard && (d.itemState&ODS_FOCUS);
        COLORREF fill=selected?accent:panel;
        if(over && !selected)fill=hover;
        if(pressed && !contrast)fill=blend(fill,ink,10);
        COLORREF fg=disabled?muted:selected?(contrast?active:GetRValue(accent)<100?RGB(255,255,255):RGB(18,26,38)):
            (contrast&&over)?active:ink;
        InflateRect(&r,-1,-1);
        rounded(dc,r,px(4),fill,focused?ink:fill);
        SetBkMode(dc,TRANSPARENT);
        SetTextColor(dc,fg);
        SelectObject(dc,symbols);
        if(index==0 || index==7 || (index>=15 && index<=18)){
            Gdiplus::Graphics g(dc);
            g.SetSmoothingMode(Gdiplus::SmoothingModeAntiAlias);
            g.TranslateTransform(float(r.left+r.right)/2,float(r.top+r.bottom)/2);
            g.ScaleTransform(float(dpi)/96,float(dpi)/96);
            Gdiplus::Pen pen(::ink(fg),1.45f);
            pen.SetLineJoin(Gdiplus::LineJoinRound);
            pen.SetLineCap(Gdiplus::LineCapRound,Gdiplus::LineCapRound,Gdiplus::DashCapRound);
            using P=Gdiplus::Point;
            auto path=[&](std::initializer_list<P> points){g.DrawLines(&pen,points.begin(),int(points.size()));};
            if(index==0)path({{-6,-8},{7,2},{0,3},{-3,8},{-6,-8}});
            if(index==7){
                Gdiplus::GraphicsPath drop;
                drop.AddBezier(0,-8,-1,-6,-6,-1,-6,2);
                drop.AddBezier(-6,2,-6,10,6,10,6,2);
                drop.AddBezier(6,2,6,-1,1,-6,0,-8);
                g.DrawPath(&pen,&drop);
                g.DrawArc(&pen,-3,-1,6,6,95,85);
            }
            if(index==15){
                path({{-6,-4},{-6,-7},{6,-7},{6,-4}});
                path({{0,-7},{0,7}});path({{-3,7},{3,7}});
            }
            if(index==16){
                path({{-6,3},{4,-7},{8,-3},{-2,7},{-6,3}});
                path({{-4,5},{-7,8},{-2,8}});path({{2,7},{8,7}});
            }
            if(index==17){
                path({{-7,7},{-6,3},{4,-7},{7,-4},{-3,6},{-7,7}});
                path({{1,7},{7,7}});
            }
            if(index==18){
                path({{-7,7},{6,-6}});path({{-2,-6},{6,-6},{6,2}});
            }
        }else if(index==20){
            int x=(r.left+r.right)/2,y=(r.top+r.bottom)/2,n=px(9);
            rounded(dc,{x-n,y-n,x+n,y+n},n,swatch,ink);
        }else if(index==21 || index==22){
            SelectObject(dc,font);
            auto value=index==21?std::to_wstring(amount)+L" px":option;
            RECT text=r;
            text.right-=px(18);
            DrawTextW(dc,value.c_str(),-1,&text,DT_CENTER|DT_VCENTER|DT_SINGLELINE);
            int x=r.right-px(15),y=(r.top+r.bottom)/2;
            POINT arrow[]={{x-px(3),y-px(1)},{x,y+px(2)},{x+px(3),y-px(1)}};
            SelectObject(dc,GetStockObject(DC_PEN));SetDCPenColor(dc,fg);
            Polyline(dc,arrow,3);
        }else if(index==12){
            int x=(r.left+r.right)/2,y=(r.top+r.bottom)/2;
            auto pen=CreatePen(PS_SOLID,px(2),fg);
            auto old=SelectObject(dc,pen);
            POINT points[]={{x-px(4),y-px(2)},{x,y+px(2)},{x+px(4),y-px(2)}};
            Polyline(dc,points,3);
            SelectObject(dc,old);
            DeleteObject(pen);
            RestoreDC(dc,saved);
            return;
        }
        else if(index==1){
            int x=(r.left+r.right)/2,y=(r.top+r.bottom)/2;
            rounded(dc,{x-px(8),y-px(7),x+px(6),y-px(6)},0,fg,fg);
            rounded(dc,{x-px(9),y-px(3),x+px(9),y+px(4)},px(1),fg,fg);
            rounded(dc,{x-px(8),y+px(7),x+px(3),y+px(8)},0,fg,fg);
        }else DrawTextW(dc,icons[index],-1,&r,DT_SINGLELINE|DT_CENTER|DT_VCENTER);
        RestoreDC(dc,saved);
    }
};
