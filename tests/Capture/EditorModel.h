// Test-only entry point. Uses synthetic BGRA data and never captures a screen.
static int checkEditorModel(HINSTANCE instance){
    std::ofstream log("editor-model.log");
    try{
        init_apartment();
        Snapshot shot{1024,720,std::make_unique<uint8_t[]>(1024*720*4)};
        for(int y=0;y<720;++y)for(int x=0;x<1024;++x){
            auto p=shot.pixels.get()+(y*1024+x)*4;
            p[0]=BYTE(x);p[1]=BYTE(y);p[2]=200;p[3]=255;
        }
        Editor e{shot,96};
        WNDCLASSW cls{};
        cls.lpfnWndProc=preview;cls.hInstance=instance;cls.lpszClassName=L"Shotbase.EditorModel";
        check_bool(RegisterClassW(&cls));
        auto wnd=CreateWindowExW(0,cls.lpszClassName,L"Model",WS_POPUP,0,0,1024,720,nullptr,nullptr,instance,&e);
        check_pointer(wnd);
        e.setup(wnd);
        auto& d=e.doc;
        d.selection={170,100,850,470};
        auto base=d.render();
        for(bool wide:{false,true})for(UINT dpi:{96,120,144,192}){
            e.dpi=dpi;e.extended=wide;
            for(int id:{Editor::Select,Editor::TextTool,Editor::Highlight}){
                e.command(id);
                for(auto b:{e.bar,e.properties})require(b.left>=0 && b.top>=0 && b.right<=1024 && b.bottom<=720);
                for(int button:{Editor::Library,Editor::Copy,Editor::More})
                    require(GetWindowLongPtrW(e.buttons[button-1],GWL_STYLE)&WS_VISIBLE);
            }
        }
        log<<"PASS Compact and Extended, 24 layout cases including More"<<std::endl;
        e.dpi=96;e.extended=false;
        auto snapshot=[&](const wchar_t* path){
            auto dc=GetDC(wnd);
            e.paint(dc,e.bounds);
            ReleaseDC(wnd,dc);
            for(int id:Editor::primary){
                auto button=e.buttons[id-1];
                if(!(GetWindowLongPtrW(button,GWL_STYLE)&WS_VISIBLE))continue;
                RECT pos{};
                GetWindowRect(button,&pos);
                MapWindowPoints(nullptr,wnd,(POINT*)&pos,2);
                int saved=SaveDC(e.buffer);
                SetViewportOrgEx(e.buffer,pos.left,pos.top,nullptr);
                DRAWITEMSTRUCT draw{ODT_BUTTON,UINT(id),0,ODA_DRAWENTIRE,IsWindowEnabled(button)?0u:UINT(ODS_DISABLED),
                    button,e.buffer,{0,0,width(pos),height(pos)}};
                SendMessageW(wnd,WM_DRAWITEM,id,(LPARAM)&draw);
                RestoreDC(e.buffer,saved);
            }
            GdiFlush();
            Image view{shot.width,shot.height,std::vector<uint8_t>(e.frame,e.frame+shot.width*shot.height*4)};
            auto bytes=bytesOf(view.png());
            std::ofstream file(path,std::ios::binary);
            file.write((const char*)bytes.data(),bytes.size());
        };
        e.command(Editor::Select);
        snapshot(L"editor-selection.png");
        e.command(Editor::Select);e.command(Editor::EditMode);
        auto draw=[&](int id,POINT a,POINT b){
            e.command(id);
            e.down(a);e.move(b);e.up(b);
        };
        draw(Editor::Redact,{210,145},{315,220});
        require(d.applied==1);
        auto masked=d.render();
        draw(Editor::Redact,{220,155},{360,255});
        require(d.masks.back().previous==-1);
        e.command(Editor::Undo);
        require(d.render().pixels==masked.pixels);
        draw(Editor::Highlight,{180,180},{550,180});
        draw(Editor::Arrow,{490,250},{215,165});
        draw(Editor::PenTool,{320,110},{460,330});
        draw(Editor::Box,{230,200},{455,300});
        draw(Editor::TextTool,{350,230},{350,230});
        SetWindowTextW(e.input,L"Shotbase 0.4");
        e.finishText();
        require(d.masks.back().style.text==L"Shotbase 0.4");
        auto annotated=d.render();
        e.command(Editor::Highlight);
        snapshot(L"editor-highlight.png");
        e.command(Editor::TextTool);
        require(annotated.pixels!=masked.pixels);
        draw(Editor::TextTool,{355,235},{380,275});
        require(d.render().pixels!=annotated.pixels);
        e.command(Editor::Undo);require(d.render().pixels==annotated.pixels);
        e.command(Editor::Redo);
        log<<"PASS annotation, text revision, move and undo/redo"<<std::endl;
        auto checkpoint=d.applied;
        e.command(Editor::Select);
        auto beforeHover=d.render();
        e.move({390,280});
        require(e.hovered==int(checkpoint)-1);
        require(e.objectCursor(e.targetAt({390,280}).handle)==IDC_SIZEALL);
        snapshot(L"editor-hover.png");
        require(d.applied==checkpoint && beforeHover.pixels==d.render().pixels);
        e.down({390,280});e.up({390,280});
        require(e.active==Editor::TextTool && d.applied==checkpoint);
        auto text=d.masks[e.object].area;
        POINT side{text.right,(text.top+text.bottom)/2};
        require(e.targetAt(side).handle==2);
        e.down(side);e.up({text.left+154,side.y});
        auto wrapped=d.masks[e.object].area;
        require(width(wrapped)==154 && height(wrapped)>height(text));
        snapshot(L"editor-wrap.png");
        require(e.targetAt({wrapped.left-4,wrapped.top+3}).index==e.object);
        e.command(Editor::Undo);
        require(d.applied==checkpoint);
        log<<"PASS Select hover, click without duplicate, text wrapping and undo"<<std::endl;
        e.command(Editor::Box);
        e.down({260,260});e.up({260,260});
        require(e.object>=0 && d.applied==checkpoint);
        require(e.targetAt({455,300}).handle==10);
        e.down({455,300});e.up({515,360});
        require(d.masks[e.object].area.right==515 && d.masks[e.object].area.bottom==360);
        snapshot(L"editor-box.png");
        e.command(Editor::Undo);
        e.command(Editor::Arrow);
        require(e.targetAt({480,170}).index==-1);
        e.down({350,207});e.up({350,207});
        require(e.object>=0 && d.applied==checkpoint);
        require(e.targetAt({215,165}).handle==Editor::tipHandle);
        e.down({215,165});e.up({185,330});
        require(d.masks[e.object].points.back().y==330 && d.masks[e.object].points.front().x==490);
        snapshot(L"editor-arrow.png");
        e.command(Editor::Undo);
        require(d.applied==checkpoint);
        log<<"PASS Box corner, Arrow segment hit and endpoint revision"<<std::endl;
        draw(Editor::Blur,{185,126},{370,230});
        draw(Editor::Pixelate,{192,131},{385,242});
        auto final=d.render();
        for(int y=45;y<120;y++)for(int x=40;x<145;x++){
            auto p=final.pixels.data()+(y*final.w+x)*4;
            require(!p[0] && !p[1] && !p[2] && p[3]==255);
        }
        log<<"PASS opaque redaction with overlapping effects"<<std::endl;
        Appearance bg;bg.background=2;bg.color=RGB(214,220,255);
        require(d.commit({d.selection,Effect::Background,bg}));
        auto result=d.render();
        require(result.w==728 && result.h==418);
        auto stream=e.package().GetView().GetBitmapAsync().get().OpenReadAsync().get();
        auto decoder=BitmapDecoder::CreateAsync(stream).get();
        require(decoder.PixelWidth()==728 && decoder.PixelHeight()==418);
        auto pixels=decoder.GetPixelDataAsync(BitmapPixelFormat::Bgra8,BitmapAlphaMode::Straight,
            BitmapTransform(),ExifOrientationMode::IgnoreExifOrientation,ColorManagementMode::DoNotColorManage).get().DetachPixelData();
        require(std::equal(pixels.begin(),pixels.end(),result.pixels.begin(),result.pixels.end()));
        log<<"PASS gradient frame and share PNG roundtrip"<<std::endl;
        e.command(Editor::Undo);require(d.render().pixels==final.pixels);
        while(d.applied)e.command(Editor::Undo);
        require(d.render().pixels==base.pixels);
        for(int i=0;i<64;i++)require(d.add(d.selection));
        require(!d.add(d.selection));
        log<<"PASS original restored and history bounded"<<std::endl;
        DestroyWindow(wnd);
        return 0;
    }catch(...){log<<"FAILED"<<std::endl;return 1;}
}
