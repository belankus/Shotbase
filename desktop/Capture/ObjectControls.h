// Shared geometry for the hover indicator, cursor and pointer-down target.
struct Target { int index=-1,handle=0; };
static constexpr int tailHandle=16,tipHandle=17;
int hovered=-1,handle=0;
Edit previewMark;
bool changed=false;

template<class F> void handles(const Edit& e,F visit) const {
    auto r=e.area;
    if(e.kind==Effect::Arrow && e.points.size()==2){
        visit(tailHandle,e.points.front());
        visit(tipHandle,e.points.back());
    }else if(e.kind==Effect::Box || e.kind==Effect::Text){
        for(int x:{1,0,2})for(int y:{4,0,8}){
            if(!x && !y)continue;
            if(e.kind==Effect::Text && y)continue;
            visit(x|y,POINT{x==1?r.left:x==2?r.right:(r.left+r.right)/2,
                            y==4?r.top:y==8?r.bottom:(r.top+r.bottom)/2});
        }
    }
}
static double distanceTo(POINT p,POINT a,POINT b){
    double dx=b.x-a.x,dy=b.y-a.y;
    double t=std::clamp(((p.x-a.x)*dx+(p.y-a.y)*dy)/std::max(1.,dx*dx+dy*dy),0.,1.);
    return std::hypot(p.x-a.x-t*dx,p.y-a.y-t*dy);
}
static Tool toolFor(Effect kind){
    switch(kind){
        case Effect::Text:return TextTool;
        case Effect::Box:return Box;
        case Effect::Arrow:return Arrow;
        case Effect::Highlight:return Highlight;
        case Effect::Pen:return PenTool;
        default:return Select;
    }
}
Target targetAt(POINT p) const {
    if(!selected() || !PtInRect(&doc.selection,p) || (!redact && hit(p)!=64) ||
       (!hidden && (PtInRect(&bar,p)||PtInRect(&properties,p))))return {};
    if(redact && (active==Redact || active==Background))return {};
    for(int i=int(doc.applied)-1;i>=0;i--){
        const auto& e=doc.masks[i];
        if(!doc.visible(i) || (redact?e.kind!=effect:toolFor(e.kind)==Select))continue;
        if(redact && i==object){
            int part=0;
            double best=px(8)+0.5;
            handles(e,[&](int id,POINT pos){
                double d=distanceTo(p,pos,pos);
                if(d<best){best=d;part=id;}
            });
            if(part)return {i,part};
        }
        int margin=px(7);
        if(e.kind==Effect::Arrow && e.points.size()==2){
            auto a=e.points.front(),b=e.points.back();
            double length=std::max(1.,distanceTo(a,b,b));
            double along=((b.x-p.x)*(b.x-a.x)+(b.y-p.y)*(b.y-a.y))/length;
            if(along>=0 && along<=arrowSpan(e.style.stroke)*1.25 &&
               distanceTo(p,a,b)<=margin+along*.4)return {i};
        }
        if(!e.points.empty()){
            for(size_t k=1;k<e.points.size();++k)
                if(distanceTo(p,e.points[k-1],e.points[k])<=margin+e.style.stroke/2.)return {i};
        }else{
            RECT r=e.area;
            if(e.kind==Effect::Box)margin+=e.style.stroke/2;
            InflateRect(&r,margin,margin);
            if(PtInRect(&r,p))return {i};
        }
    }
    return {};
}
LPCWSTR objectCursor(int part) const {
    switch(part){
        case 1:case 2:return IDC_SIZEWE;
        case 4:case 8:return IDC_SIZENS;
        case 5:case 10:return IDC_SIZENWSE;
        case 6:case 9:return IDC_SIZENESW;
        case tailHandle:case tipHandle:return IDC_CROSS;
        default:return IDC_SIZEALL;
    }
}
void hoverObject(int index){
    if(hovered==index)return;
    hovered=index;
    if(index>=0){
        TRACKMOUSEEVENT track{sizeof(track),TME_LEAVE,wnd,0};
        TrackMouseEvent(&track);
    }
    InvalidateRect(wnd,nullptr,FALSE);
}
void drawObjectFrame(HDC dc,const Edit& e,bool selectedObject){
    if(toolFor(e.kind)==Select && e.kind!=Effect::Blur && e.kind!=Effect::Pixelate)return;
    Gdiplus::Graphics g(dc);
    g.SetSmoothingMode(Gdiplus::SmoothingModeAntiAlias);
    Gdiplus::Pen halo(ink(style.panel),float(px(3))),edge(ink(style.accent),float(px(1)));
    if(!selectedObject)edge.SetDashStyle(Gdiplus::DashStyleDash);
    RECT r=e.area;
    int pad=e.kind==Effect::Text?px(2):e.style.stroke/2+px(2);
    if(e.kind==Effect::Arrow)pad=int(arrowSpan(e.style.stroke)/2)+px(3);
    InflateRect(&r,pad,pad);
    for(auto pen:{&halo,&edge}){
        if(e.kind==Effect::Arrow && e.points.size()==2){
            auto a=e.points[0],b=e.points[1];
            double angle=std::atan2(double(b.y-a.y),double(b.x-a.x));
            auto state=g.Save();
            g.TranslateTransform(float(a.x),float(a.y));
            g.RotateTransform(float(angle*180/3.14159265));
            g.DrawRectangle(pen,-pad,-pad,int(distanceTo(b,a,a))+2*pad,2*pad);
            g.Restore(state);
        }else g.DrawRectangle(pen,int(r.left),int(r.top),width(r),height(r));
    }
    if(selectedObject){
        Gdiplus::SolidBrush fill(ink(style.panel));
        edge.SetWidth(float(px(2)));
        handles(e,[&](int id,POINT pos){
            int n=px(id==tipHandle?4:5);
            g.FillEllipse(&fill,int(pos.x)-n,int(pos.y)-n,2*n,2*n);
            g.DrawEllipse(&edge,int(pos.x)-n,int(pos.y)-n,2*n,2*n);
        });
    }
}
void reshape(POINT p){
    auto& original=doc.masks[object];
    previewMark=original;
    auto& e=previewMark;
    auto& r=e.area;
    auto dx=p.x-anchor.x,dy=p.y-anchor.y;
    changed=std::max(abs(dx),abs(dy))>=px(3);
    if(!changed)return;
    if(handle==tipHandle || handle==tailHandle){
        auto& point=e.points[handle==tipHandle?1:0];
        point.x=std::clamp(point.x+dx,initial.left,initial.right-1);
        point.y=std::clamp(point.y+dy,initial.top,initial.bottom-1);
        r=ordered(e.points.front(),e.points.back());
        ++r.right;++r.bottom;
    }else if(handle){
        int minWidth=e.kind==Effect::Text?std::max(px(32),e.style.size*2):px(8);
        if(handle&1)r.left=std::max(initial.left,std::min(r.left+dx,r.right-minWidth));
        if(handle&2)r.right=std::min(initial.right,std::max(r.right+dx,r.left+minWidth));
        if(handle&4)r.top=std::max(initial.top,std::min(r.top+dy,r.bottom-px(8)));
        if(handle&8)r.bottom=std::min(initial.bottom,std::max(r.bottom+dy,r.top+px(8)));
        if(e.kind==Effect::Text){
            e.wrapWidth=width(r);
            fitText(e,initial);
        }
    }else{
        dx=std::clamp(dx,initial.left-r.left,std::max(initial.left-r.left,initial.right-r.right));
        dy=std::clamp(dy,initial.top-r.top,std::max(initial.top-r.top,initial.bottom-r.bottom));
        OffsetRect(&r,dx,dy);
        for(auto& point:e.points){point.x+=dx;point.y+=dy;}
    }
    if(EqualRect(&r,&original.area) && !handle)changed=false;
}
