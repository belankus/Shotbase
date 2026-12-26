#pragma once
#include <cmath>
#include <gdiplus.h>
#pragma comment(lib,"gdiplus.lib")

struct DrawingSession {
    ULONG_PTR token{};
    DrawingSession(){
        Gdiplus::GdiplusStartupInput options;
        require(Gdiplus::GdiplusStartup(&token,&options,nullptr)==Gdiplus::Ok);
    }
    ~DrawingSession(){Gdiplus::GdiplusShutdown(token);}
};
enum class Effect {Solid,Blur,Pixelate,Box,Text,Highlight,Pen,Arrow,Background};
struct Appearance {
    COLORREF color=RGB(0,0,0);
    int stroke=3, opacity=75, size=32;
    bool bold=false;
    std::wstring face=L"Segoe UI", text;
    int textFill=0,background=0,padding=24,radius=12,shadow=24;
};
struct Edit {
    RECT area{};
    Effect kind=Effect::Solid;
    Appearance style;
    std::vector<POINT> points;
    int previous=-1;
    bool removed=false;
    int wrapWidth=0; // Zero fits the text up to the crop edge.
};
// Measure with the same font, layout width and rendering mode used for export.
static void fitText(Edit& e,RECT crop){
    using namespace Gdiplus;
    auto& a=e.style;
    Bitmap sample(1,1,PixelFormat32bppRGB);
    Graphics g(&sample);
    g.SetTextRenderingHint(TextRenderingHintAntiAliasGridFit);
    Font font(a.face.c_str(),REAL(a.size),a.bold?FontStyleBold:FontStyleRegular,UnitPixel);
    auto& r=e.area;
    int available=std::max<int>(1,crop.right-r.left);
    int w=e.wrapWidth?std::min(e.wrapWidth,available):available;
    RectF extent;
    auto measure=[&]{
        require(g.MeasureString(a.text.empty()?L" ":a.text.c_str(),-1,&font,
            RectF(0,0,REAL(w),65536.f),nullptr,&extent)==Ok);
    };
    measure();
    if(!e.wrapWidth){
        w=std::min(w,std::max(a.size*2,int(std::ceil(extent.Width))+3));
        measure();
    }
    r.right=r.left+w;
    r.bottom=r.top+std::max(a.size,int(std::ceil(extent.Height))+2);
}
static Gdiplus::Color ink(COLORREF c,int alpha=255){
    return Gdiplus::Color(BYTE(alpha),GetRValue(c),GetGValue(c),GetBValue(c));
}
static float arrowSpan(int stroke){
    return std::max(14.f,stroke*3.6f);
}
static void annotate(Image& image,const Edit& e,RECT crop){
    using namespace Gdiplus;
    Bitmap target(image.w,image.h,image.w*4,PixelFormat32bppRGB,image.pixels.data());
    Graphics g(&target);
    require(g.GetLastStatus()==Ok);
    g.SetSmoothingMode(SmoothingModeAntiAlias);
    g.SetTextRenderingHint(TextRenderingHintAntiAliasGridFit);
    g.TranslateTransform(-REAL(crop.left),-REAL(crop.top));
    auto& a=e.style;
    auto color=ink(a.color,e.kind==Effect::Highlight?a.opacity*255/100:255);
    Gdiplus::Pen pen(color,REAL(a.stroke));
    pen.SetLineCap(LineCapRound,LineCapRound,DashCapRound);
    pen.SetLineJoin(LineJoinRound);
    auto r=e.area;
    if(e.kind==Effect::Text){
        Font font(a.face.c_str(),REAL(a.size),a.bold?FontStyleBold:FontStyleRegular,UnitPixel);
        require(font.GetLastStatus()==Ok);
        RectF layout(REAL(r.left),REAL(r.top),REAL(width(r)),REAL(height(r)));
        if(a.textFill){
            SolidBrush fill(a.textFill==1?Color::White:Color::Black);
            g.FillRectangle(&fill,layout);
        }
        SolidBrush brush(color);
        if(!a.text.empty())require(g.DrawString(a.text.c_str(),-1,&font,layout,nullptr,&brush)==Ok);
    }else if(e.kind==Effect::Box){
        g.DrawRectangle(&pen,int(r.left),int(r.top),width(r)-1,height(r)-1);
    }else if(e.points.size()>=2){
        std::vector<Point> points;
        for(auto p:e.points)points.emplace_back(p.x,p.y);
        float span=arrowSpan(a.stroke)/a.stroke;
        AdjustableArrowCap head(span*1.25f,span,TRUE);
        if(e.kind==Effect::Arrow)pen.SetCustomEndCap(&head);
        require(g.DrawLines(&pen,points.data(),INT(points.size()))==Ok);
    }
}
static Image framed(const Image& src,const Appearance& a){
    using namespace Gdiplus;
    int pad=a.padding,w=src.w+2*pad,h=src.h+2*pad;
    ::Image out{w,h,std::vector<uint8_t>(size_t(w)*h*4,255)};
    Bitmap target(w,h,w*4,PixelFormat32bppRGB,out.pixels.data());
    Bitmap source(src.w,src.h,src.w*4,PixelFormat32bppRGB,const_cast<BYTE*>(src.pixels.data()));
    Graphics g(&target);
    require(g.GetLastStatus()==Ok);
    if(a.background==2){
        LinearGradientBrush brush(Point(0,0),Point(w,h),ink(a.color),Color(255,220,186));
        require(g.FillRectangle(&brush,0,0,w,h)==Ok);
    }else require(g.Clear(ink(a.color))==Ok);
    int d=std::min({a.radius*2,src.w,src.h});
    GraphicsPath path;
    if(d>1){
        path.AddArc(pad,pad,d,d,180,90);
        path.AddArc(pad+src.w-d,pad,d,d,270,90);
        path.AddArc(pad+src.w-d,pad+src.h-d,d,d,0,90);
        path.AddArc(pad,pad+src.h-d,d,d,90,90);
        path.CloseFigure();
    }else path.AddRectangle(Rect(pad,pad,src.w,src.h));
    if(a.shadow && pad){
        g.SetSmoothingMode(SmoothingModeAntiAlias);
        for(int n=1;n<=std::min(pad,14);n++){
            Gdiplus::Pen shadow(Color(BYTE(a.shadow/4),0,0,0),REAL(n*2));
            g.DrawPath(&shadow,&path);
        }
    }
    require(g.SetClip(&path)==Ok);
    require(g.DrawImage(&source,pad,pad,src.w,src.h)==Ok);
    return out;
}
