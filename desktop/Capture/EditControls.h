// Editor member functions. Buttons retain their Win32 automation providers.
void layout(){
    auto r=doc.selection;
    std::vector<int> tools,props;
    if(!redact || extended)tools={Select,AreaMenu};
    else tools={Back};
    if(extended || redact)
        tools.insert(tools.end(),{0,Redact,Blur,Pixelate,0,TextTool,Highlight,PenTool,Arrow,Box,0,Background});
    else tools.push_back(EditMode);
    tools.insert(tools.end(),{0,Undo,Redo,0,Copy,Library,More,Cancel});
    if(redact){
        if(active==TextTool)props.push_back(100);
        if(active!=Blur && active!=Pixelate)props.push_back(ColorChoice);
        if(active==TextTool || active==PenTool || active==Highlight || active==Arrow || active==Box)
            props.push_back(SizeChoice);
        if(active==Highlight || active==TextTool || active==Background)props.push_back(Options);
        if(object>=0)props.push_back(Remove);
    }
    int pad=px(5),step=px(42),row=px(38),maxWidth=shot.width-2*pad;
    struct Slot{int id,x,y,w;};
    std::vector<Slot> slots;
    separators.clear();
    auto place=[&](std::vector<int>& ids,RECT& box){
        box={};
        if(ids.empty())return;
        int x=pad,y=pad,w=0;
        for(int id:ids){
            int size=id==0?px(10):id==AreaMenu?px(24):id==100?px(160):
                id==SizeChoice?px(84):id==Options?px(116):step;
            if(x+size+pad>maxWidth){x=pad;y+=row;}
            slots.push_back({id,x,y,size});
            x+=size;
            w=std::max(w,x+pad);
        }
        box.right=w;
        box.bottom=y+row+pad;
    };
    place(tools,bar);
    size_t split=slots.size();
    place(props,properties);
    int extra=properties.bottom?properties.bottom+px(8):0;
    int h=bar.bottom+extra+(!note.empty()?px(26):0);
    int gap=px(16)+(selected()?doc.background().padding*int(doc.background().background!=0):0);
    int center=selected()?(r.left+r.right)/2:shot.width/2;
    int y=selected()?r.bottom+gap:px(20);
    if(y+h>shot.height)y=r.top-h-gap;
    y=std::clamp(y,0,std::max(0,shot.height-h));
    auto position=[&](RECT& box,int top){
        int left=std::clamp(center-width(box)/2,0,std::max(0,shot.width-width(box)));
        OffsetRect(&box,left,top);
    };
    position(bar,y);
    if(extra)position(properties,bar.bottom+px(8));
    bool show=!hidden && !drag;
    auto batch=BeginDeferWindowPos(int(std::size(primary))+2);
    auto put=[&](HWND control,int x,int top,int w,int ht,bool visible){
        if(batch)batch=DeferWindowPos(batch,control,nullptr,x,top,w,ht,
            SWP_NOACTIVATE|SWP_NOZORDER|SWP_NOCOPYBITS|(show&&visible?SWP_SHOWWINDOW:SWP_HIDEWINDOW));
    };
    for(int id:primary){
        bool allowed=selected() || id==Select || id==AreaMenu || id==Cancel;
        if(id==Undo)allowed=selected() && doc.applied>0;
        if(id==Redo)allowed=selected() && doc.applied<doc.masks.size();
        EnableWindow(buttons[id-1],allowed);
        if(std::find(tools.begin(),tools.end(),id)==tools.end() && std::find(props.begin(),props.end(),id)==props.end())
            put(buttons[id-1],0,0,0,0,false);
    }
    if(!redact || active!=TextTool)put(input,0,0,0,0,false);
    for(size_t i=0;i<slots.size();i++){
        auto [id,x,top,w]=slots[i];
        RECT box=i<split?bar:properties;
        if(!id){
            if(height(bar)==row+2*pad)separators.push_back(box.left+x+w/2);
            continue;
        }
        auto control=id==100?input:buttons[id-1];
        int inset=id==100?px(6):0;
        put(control,box.left+x,box.top+top+inset,w-px(2),row-px(2)-2*inset,true);
        InvalidateRect(control,nullptr,FALSE);
    }
    int sw=std::min(px(520),shot.width);
    put(status,std::clamp(center-sw/2,0,shot.width-sw),y+h-px(26),sw,px(26),!note.empty());
    check_bool(batch && EndDeferWindowPos(batch));
    SetWindowTextW(status,note.c_str());
    style.swatch=looks[active].color;
    style.amount=active==TextTool?looks[active].size:looks[active].stroke;
    style.option=active==Background?L"Background":active==Highlight?L"Opacity":L"Text style";
    InvalidateRect(wnd,nullptr,FALSE);
}
void overlay(HDC dc){
    auto r=doc.selection;
    auto bg=doc.background();
    if(selected() && bg.background && !drag){
        auto image=doc.render();
        BITMAPINFO info{};
        info.bmiHeader={sizeof(BITMAPINFOHEADER),image.w,-image.h,1,32,BI_RGB};
        SetDIBitsToDevice(dc,r.left-bg.padding,r.top-bg.padding,image.w,image.h,0,0,0,image.h,
            image.pixels.data(),&info,DIB_RGB_COLORS);
    }
    if(selected() && !redact){
        COLORREF white=style.contrast?style.ink:RGB(255,255,255);
        RECT border=r;
        InflateRect(&border,1,1);
        SetDCBrushColor(dc,white);
        FrameRect(dc,&border,(HBRUSH)GetStockObject(DC_BRUSH));
        POINT mouse{};
        GetCursorPos(&mouse);ScreenToClient(wnd,&mouse);
        if(!drag)for(int i:{1,0,2})for(int j:{4,0,8}){
            if(!i && !j)continue;
            int x=i==1?r.left:i==2?r.right:(r.left+r.right)/2;
            int y=j==4?r.top:j==8?r.bottom:(r.top+r.bottom)/2;
            int w=px(!i?22:!j?4:9),h=px(!i?4:!j?22:9);
            RECT grip{x-w/2,y-h/2,x-w/2+w,y-h/2+h};
            bool over=hit(mouse)==(i|j);
            ToolbarStyle::rounded(dc,grip,px(5),over?style.accent:white,over?white:style.muted);
        }
        if(!hidden && (r.top>=px(38) || r.bottom+px(38)<=shot.height)){
            auto value=std::to_wstring(width(r))+L" × "+std::to_wstring(height(r))+L" px";
            SelectObject(dc,font);
            SIZE size{};GetTextExtentPoint32W(dc,value.c_str(),int(value.size()),&size);
            int w=size.cx+px(20),left=std::clamp(int((r.left+r.right-w)/2),0,std::max(0,shot.width-w));
            int top=r.top>=px(38)?r.top-px(36):r.bottom+px(9);
            RECT badge{left,top,left+w,top+px(23)},overlap{};
            if(drag || !IntersectRect(&overlap,&bar,&badge)){
                auto fill=style.contrast?style.panel:RGB(34,37,42);
                ToolbarStyle::rounded(dc,badge,px(5),fill,fill);
                SetBkMode(dc,TRANSPARENT);SetTextColor(dc,white);
                DrawTextW(dc,value.c_str(),-1,&badge,DT_CENTER|DT_VCENTER|DT_SINGLELINE);
            }
        }
    }
    if(!hidden && (!drag || moving)){
        if(redact && object>=0 && size_t(object)<doc.applied && doc.visible(object))
            drawObjectFrame(dc,moving?previewMark:doc.masks[object],true);
        if(hovered>=0 && hovered!=object && size_t(hovered)<doc.applied && doc.visible(hovered))
            drawObjectFrame(dc,doc.masks[hovered],false);
    }
    if(redact && !moving && !IsRectEmpty(&pending)){
        if(drag==32 && !moving && (effect==Effect::Pen || effect==Effect::Highlight || effect==Effect::Arrow)){
            Gdiplus::Graphics g(dc);
            g.SetClip(Gdiplus::Rect(r.left,r.top,width(r),height(r)));
            g.SetSmoothingMode(Gdiplus::SmoothingModeAntiAlias);
            auto& a=looks[active];
            Gdiplus::Pen line(ink(a.color,effect==Effect::Highlight?a.opacity*255/100:255),float(a.stroke));
            line.SetLineCap(Gdiplus::LineCapRound,Gdiplus::LineCapRound,Gdiplus::DashCapRound);
            float span=arrowSpan(a.stroke)/a.stroke;
            Gdiplus::AdjustableArrowCap head(span*1.25f,span,TRUE);
            if(effect==Effect::Arrow)line.SetCustomEndCap(&head);
            if(effect==Effect::Pen){
                std::vector<Gdiplus::Point> points;
                for(auto p:stroke)points.emplace_back(p.x,p.y);
                if(points.size()>1)g.DrawLines(&line,points.data(),int(points.size()));
            }else g.DrawLine(&line,int(anchor.x),int(anchor.y),int(endPoint.x),int(endPoint.y));
        }else DrawFocusRect(dc,&pending);
    }
    if(!hidden && !drag){
        style.background(dc,bar,dpi);
        if(!IsRectEmpty(&properties))style.background(dc,properties,dpi);
        for(auto x:separators){
            RECT line{x,bar.top+px(14),x+1,bar.bottom-px(14)};
            SetDCBrushColor(dc,style.line);
            FillRect(dc,&line,(HBRUSH)GetStockObject(DC_BRUSH));
        }
    }
}

void setObject(int index){
    object=index;
    if(index>=0)looks[active]=doc.masks[index].style;
    if(active==TextTool)SetWindowTextW(input,looks[active].text.c_str());
}
void commit(Edit edit){
    if(edit.kind==Effect::Text && !edit.removed)fitText(edit,doc.selection);
    hovered=-1;
    if(!doc.commit(std::move(edit))){
        note=L"Maximum 64 edit steps. Undo a step to continue.";
        return;
    }
    object=doc.masks.back().removed || active==Background?-1:int(doc.applied)-1;
}
void revise(bool remove=false){
    if(active==Background){
        commit({doc.selection,Effect::Background,looks[active]});
    }else if(object>=0){
        auto e=doc.masks[object];
        e.previous=object;
        e.style=looks[active];
        e.removed=remove;
        commit(std::move(e));
    }
}
void finishText(){
    if(!redact || active!=TextTool)return;
    wchar_t value[161]{};
    GetWindowTextW(input,value,161);
    auto& text=looks[TextTool].text;
    if(text!=value){
        text=value;
        revise();
    }
}
void configure(int id){
    auto& a=looks[active];
    if(id==ColorChoice){
        static COLORREF custom[16]={RGB(255,225,70),RGB(108,225,152),RGB(96,205,255),RGB(255,130,184)};
        CHOOSECOLORW pick{sizeof(pick)};
        pick.hwndOwner=wnd;pick.lpCustColors=custom;
        pick.rgbResult=a.color;pick.Flags=CC_RGBINIT|CC_FULLOPEN;
        dialog=true;
        bool ok=ChooseColorW(&pick);
        dialog=false;
        if(!ok)return;
        a.color=pick.rgbResult;
        if(active==Background && !a.background)a.background=1;
    }else{
        auto menu=CreatePopupMenu();
        if(!menu)return;
        auto item=[&](int key,const std::wstring& text,bool checked){
            AppendMenuW(menu,MF_STRING|(checked?MF_CHECKED:0),key,text.c_str());
        };
        auto line=[&]{AppendMenuW(menu,MF_SEPARATOR,0,nullptr);};
        if(id==SizeChoice){
            for(int n:{2,4,6,8,12,16,20,24,32,40,48,64,80}){
                if(active==TextTool && n<12)continue;
                item(n,std::to_wstring(n)+L" px",n==(active==TextTool?a.size:a.stroke));
            }
        }else if(active==Highlight){
            for(int n:{20,40,60,75,90,100})item(n,std::to_wstring(n)+L"%",a.opacity==n);
        }else if(active==TextTool){
            item(1,L"Segoe UI",a.face==L"Segoe UI");
            item(2,L"Arial",a.face==L"Arial");
            item(3,L"Georgia",a.face==L"Georgia");
            item(4,L"Consolas",a.face==L"Consolas");
            line();item(5,L"Bold",a.bold);line();
            item(6,L"Transparent background",!a.textFill);
            item(7,L"White background",a.textFill==1);
            item(8,L"Black background",a.textFill==2);
        }else{
            item(1,L"None",!a.background);item(2,L"Solid",a.background==1);item(3,L"Gradient",a.background==2);
            line();
            for(int n:{0,12,24,48,64})item(100+n,L"Padding  "+std::to_wstring(n),a.padding==n);
            line();
            for(int n:{0,8,12,24})item(200+n,L"Radius  "+std::to_wstring(n),a.radius==n);
            line();
            for(int n:{0,24,48})item(300+n,L"Shadow  "+std::to_wstring(n),a.shadow==n);
        }
        RECT pos{};GetWindowRect(buttons[id-1],&pos);
        int n=TrackPopupMenu(menu,TPM_RETURNCMD|TPM_NONOTIFY,pos.left,pos.bottom,0,wnd,nullptr);
        DestroyMenu(menu);
        if(!n)return;
        if(id==SizeChoice)(active==TextTool?a.size:a.stroke)=n;
        else if(active==Highlight)a.opacity=n;
        else if(active==TextTool){
            static const wchar_t* faces[]={L"",L"Segoe UI",L"Arial",L"Georgia",L"Consolas"};
            if(n<=4)a.face=faces[n];
            else if(n==5)a.bold=!a.bold;
            else a.textFill=n-6;
        }else if(n>=300)a.shadow=n-300;
        else if(n>=200)a.radius=n-200;
        else if(n>=100)a.padding=n-100;
        else a.background=n-1;
    }
    revise();
}
void startMark(POINT p,Target target){
    moving=target.index>=0;
    changed=false;
    handle=target.handle;
    stroke={p};
    endPoint=p;
    hovered=-1;
    object=-1;
    if(moving){
        previewMark=doc.masks[target.index];
        if(!redact){
            effect=previewMark.kind;
            active=toolFor(effect);
            redact=true;
        }
        setObject(target.index);
    }
}
void finishMark(){
    if(moving){
        if(changed){
            previewMark.previous=object;
            commit(std::move(previewMark));
        }
        return;
    }
    if(effect==Effect::Text){
        Edit e{{anchor.x,anchor.y,anchor.x+1,anchor.y+1},effect,looks[active]};
        if(abs(endPoint.x-anchor.x)>px(32)){
            e.area.left=std::min(anchor.x,endPoint.x);
            e.wrapWidth=abs(endPoint.x-anchor.x);
        }
        commit(std::move(e));
        return;
    }
    if((effect==Effect::Arrow || effect==Effect::Pen || effect==Effect::Highlight) &&
        width(pending)<px(3) && height(pending)<px(3))return;
    apply();
}
