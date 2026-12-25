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

    void setup(HWND owner,const std::array<HWND,13>& buttons,UINT dpi){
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
            L"Blur (B)",L"Pixelate (P)",L"Outline rectangle (O)",L"Copy to clipboard (Ctrl+C)",L"Save (Enter or Ctrl+L)",L"Snipping area: Rectangle or Fullscreen (Ctrl+A)"};
        for(int i=0;i<int(buttons.size());++i){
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
        int radius=MulDiv(9,dpi,96);
        if(!contrast){
            RECT shadow=bar;
            OffsetRect(&shadow,0,MulDiv(2,dpi,96));
            COLORREF shade=blend(panel,RGB(0,0,0),36);
            rounded(dc,shadow,radius,shade,shade);
        }
        rounded(dc,bar,radius,panel,line);
    }
    void button(const DRAWITEMSTRUCT& d,HFONT font,UINT dpi,bool selected){
        const wchar_t* icons[]={L"\uE8B3",L"\uE91B",L"\uE7A7",L"\uE7A6",L"\uE792",L"\uE72D",L"\uE711",
            L"\uE7A3",L"\uE80A",L"\uE739",L"\uE8C8",L"\uE8B7"};
        const wchar_t* labels[]={L"Select",L"Redact",L"Undo",L"Redo",L"Save As",L"Share",L"Cancel",
            L"Blur",L"Pixelate",L"Box",L"Copy",L"Save"};
        const int index=int(d.CtlID)-1;
        auto px=[dpi](int v){return MulDiv(v,dpi,96);};
        auto dc=d.hDC;
        int saved=SaveDC(dc);
        RECT r=d.rcItem;
        FillRect(dc,&r,surface);
        bool disabled=(d.itemState&ODS_DISABLED)!=0;
        bool pressed=(d.itemState&ODS_SELECTED)!=0;
        bool over=hot==index && !disabled;
        bool focused=(d.itemState&ODS_FOCUS)!=0;
        int amount=motion?int(std::min<ULONGLONG>(100,GetTickCount64()-entered)):100;
        COLORREF fill=selected?tint:panel;
        if(over) fill=blend(fill,selected&&!contrast?blend(tint,accent,12):hover,amount);
        if(pressed) fill=contrast?accent:blend(fill,accent,22);
        COLORREF fg=disabled?muted:selected||(contrast&&(pressed||over))?active:ink;
        InflateRect(&r,-1,-1);
        rounded(dc,r,px(6),fill,focused?(contrast?ink:accent):fill);
        if(focused){RECT inner=r;InflateRect(&inner,-2,-2);rounded(dc,inner,px(5),fill,contrast?fg:accent);}
        if(pressed) OffsetRect(&r,0,1);
        SetBkMode(dc,TRANSPARENT);
        SetTextColor(dc,fg);
        SelectObject(dc,symbols);
        if(index==12){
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
        RECT glyph=r;
        glyph.bottom=r.top+px(29);
        if(index==1){
            int x=(glyph.left+glyph.right)/2,y=(glyph.top+glyph.bottom)/2;
            rounded(dc,{x-px(8),y-px(7),x+px(6),y-px(6)},0,fg,fg);
            rounded(dc,{x-px(9),y-px(3),x+px(9),y+px(4)},px(1),fg,fg);
            rounded(dc,{x-px(8),y+px(7),x+px(3),y+px(8)},0,fg,fg);
        }else DrawTextW(dc,icons[index],-1,&glyph,DT_SINGLELINE|DT_CENTER|DT_VCENTER);
        SelectObject(dc,font);
        RECT label=r;
        label.top=glyph.bottom-px(2);
        label.bottom-=px(4);
        DrawTextW(dc,labels[index],-1,&label,DT_SINGLELINE|DT_CENTER|DT_VCENTER);
        if(selected){
            int mid=(r.left+r.right)/2;
            RECT mark{mid-px(10),r.bottom-px(4),mid+px(10),r.bottom-px(2)};
            rounded(dc,mark,px(1),fg,fg);
        }
        RestoreDC(dc,saved);
    }
};
