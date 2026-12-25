using System;
using System.IO;
using System.Drawing;
using System.Diagnostics;
using System.Windows.Forms;
using System.Windows.Automation;
using System.Runtime.InteropServices;
using System.Threading;

class EditorTest {
    [DllImport("user32.dll")] static extern bool SetProcessDpiAwarenessContext(IntPtr context);
    [DllImport("user32.dll")] static extern IntPtr GetForegroundWindow();
    [DllImport("user32.dll")] static extern bool SetForegroundWindow(IntPtr hwnd);
    [DllImport("user32.dll")] static extern uint GetClipboardSequenceNumber();
    [DllImport("user32.dll")] static extern IntPtr GetDlgItem(IntPtr hwnd,int id);
    [DllImport("user32.dll")] static extern IntPtr GetLastActivePopup(IntPtr hwnd);
 [DllImport("user32.dll")] static extern bool SetWindowPos(IntPtr h,IntPtr after,int x,int y,int w,int height,uint flags);
 [DllImport("user32.dll")] static extern IntPtr WindowFromPhysicalPoint(long xy);
 [DllImport("user32.dll")] static extern bool SetPhysicalCursorPos(int x,int y);
 [DllImport("user32.dll")] static extern void mouse_event(int flags,int x,int y,int data,IntPtr info);
 public static void FocusPattern(IntPtr h){
    SetWindowPos(h,new IntPtr(-1),0,0,0,0,67);
    SetPhysicalCursorPos(80,80);
    if(WindowFromPhysicalPoint((80L<<32)|80)==h) mouse_event(6,0,0,0,IntPtr.Zero);
    SetWindowPos(h,new IntPtr(-2),0,0,0,0,3);
 }
    static IntPtr window;
    static int left,top;
    static void Assert(bool value,string label){if(!value) throw new Exception(label);}
    static void Wait(Func<bool> f,string name){
        for(int i=0;i<160;i++){if(f())return;Thread.Sleep(100);}
        throw new Exception(name);
    }
    static void Key(string text){
        SendKeys.SendWait(text);
        Thread.Sleep(220);
    }
    static void Drag(int x,int y,int u,int v){
        Assert(GetForegroundWindow()==window,"editor not active");
        Cursor.Position=new Point(left+x,top+y);
        Thread.Sleep(80);
        mouse_event(2,0,0,0,IntPtr.Zero);
        Thread.Sleep(80);
        Cursor.Position=new Point(left+u,top+v);
        Thread.Sleep(120);
        mouse_event(4,0,0,0,IntPtr.Zero);
        Thread.Sleep(240);
    }
    static void Button(int id){
        var element=AutomationElement.FromHandle(GetDlgItem(window,id));
        ((InvokePattern)element.GetCurrentPattern(InvokePattern.Pattern)).Invoke();
        Thread.Sleep(250);
    }
    static Bitmap ScreenArea(int x,int y,int w,int h){
        Assert(GetForegroundWindow()==window,"unexpected foreground");
        var b=new Bitmap(w,h);
        using(var g=Graphics.FromImage(b))g.CopyFromScreen(x,y,0,0,b.Size);
        return b;
    }
    static void Pixels(Bitmap b,bool mask){
        Assert(b.Width==256 && b.Height==192,"crop dimensions "+b.Size);
        for(int y=0;y<192;y++)for(int x=0;x<256;x++){
            Color expected=mask && x>=40 && x<180 && y>=50 && y<100?
                Color.Black:Color.FromArgb(x,y,x^y);
            if(b.GetPixel(x,y).ToArgb()!=expected.ToArgb())throw new Exception("pixel "+x+","+y+" "+b.GetPixel(x,y));
        }
    }
    [DllImport("user32.dll",CharSet=CharSet.Unicode)] static extern IntPtr FindWindow(string cls,string name);
    [DllImport("user32.dll")] static extern bool IsWindow(IntPtr hwnd);
    [DllImport("user32.dll")] static extern bool GetLayeredWindowAttributes(IntPtr h,out uint key,out byte alpha,out uint flags);
    [DllImport("user32.dll")] static extern bool GetWindowRect(IntPtr h,out Rectangle bounds);
    [DllImport("user32.dll")] static extern bool SystemParametersInfo(uint action,uint param,out int enabled,uint flags);
    static void CheckSaved(Process app,string mode){
        IntPtr toast=IntPtr.Zero;
        Wait(()=>!IsWindow(window) && (toast=FindWindow("Shotbase.Saved",null))!=IntPtr.Zero,"preview after "+mode);
        Thread.Sleep(450);
        var rect=AutomationElement.FromHandle(toast).Current.BoundingRectangle;
        var work=Screen.PrimaryScreen.WorkingArea;
        Assert(rect.Left>work.Width/2 && rect.Top>work.Height/2 && rect.Bottom<=work.Bottom && rect.Right<=work.Right,"preview position");
        Assert(GetForegroundWindow()!=toast,"preview stole focus");
        using(var b=new Bitmap((int)rect.Width,(int)rect.Height)){
            using(var g=Graphics.FromImage(b))g.CopyFromScreen((int)rect.Left,(int)rect.Top,0,0,b.Size);
            Assert(b.GetPixel(b.Width/2,b.Height*38/100).ToArgb()==Color.Black.ToArgb(),"preview mask");
            b.Save(@"C:\Results\preview-"+mode+".png",System.Drawing.Imaging.ImageFormat.Png);
        }
        if(Environment.GetEnvironmentVariable("SHOTBASE_TEST_OPEN")=="1"){
            bool close=mode=="SaveAs";
            Cursor.Position=new Point((int)(rect.Left+rect.Width*(close?.93:.5)),(int)(rect.Top+rect.Height*(close?.77:.4)));
            Thread.Sleep(90);
            mouse_event(6,0,0,0,IntPtr.Zero);
            Assert(app.WaitForExit(3500) && app.ExitCode==0,"click did not dismiss preview");
            if(close){
                Assert(Process.GetProcessesByName("Shotbase").Length==0,"dismiss launched gallery");
                Console.WriteLine("PASS dismiss without launch");
                return;
            }
            string dir=Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.MyPictures),@"Screenshots\Shotbase");
            var files=new DirectoryInfo(dir).GetFiles("Shotbase_*.png");
            Array.Sort(files,(a,b)=>b.CreationTimeUtc.CompareTo(a.CreationTimeUtc));
            string expected=files[0].Name;
            Wait(()=>{
                var windows=Process.GetProcessesByName("Shotbase");
                if(windows.Length!=1 || windows[0].MainWindowHandle==IntPtr.Zero)return false;
                if(GetForegroundWindow()!=windows[0].MainWindowHandle)return false;
                var root=AutomationElement.FromHandle(windows[0].MainWindowHandle);
                var label=root.FindFirst(TreeScope.Descendants,new PropertyCondition(AutomationElement.AutomationIdProperty,"FileNameText"));
                return label!=null && !label.Current.IsOffscreen && label.Current.Name==expected;
            },"foreground gallery preview "+expected);
            Console.WriteLine("PASS "+mode+" opened "+expected);
            return;
        }
        int enabled;
        if(SystemParametersInfo(0x1042,0,out enabled,0) && enabled!=0){
            bool faded=false,moved=false;
            var clock=Stopwatch.StartNew();
            while(IsWindow(toast) && clock.ElapsedMilliseconds<5800){
                byte opacity;
                uint key,flags;
                Rectangle bounds;
                if(GetLayeredWindowAttributes(toast,out key,out opacity,out flags) && opacity<245)faded=true;
                if(GetWindowRect(toast,out bounds) && bounds.Left>rect.Left+1)moved=true;
                Thread.Sleep(10);
            }
            Assert(faded && moved,"notification exit animation");
            Console.WriteLine("PASS exit slide and fade");
        }
        Assert(app.WaitForExit(6000) && app.ExitCode==0,"preview timeout");
        Console.WriteLine("PASS "+mode+" closed editor, masked preview bottom right, timeout");
    }
    static void Save(string path,bool success=false){
        Key("^s");
        Wait(()=>GetLastActivePopup(window)!=window && GetForegroundWindow()==GetLastActivePopup(window),"Save As dialog");
        Thread.Sleep(750);
        Key("^a");
        Key(path);
        int animations;
        Thread observer=null;
        bool entered=false;
        if(success && SystemParametersInfo(0x1042,0,out animations,0) && animations!=0){
            observer=new Thread(()=>{
                var clock=Stopwatch.StartNew();
                var start=int.MinValue;
                while(clock.ElapsedMilliseconds<4000){
                    var handle=FindWindow("Shotbase.Saved",null);
                    byte alpha;
                    uint key,flags;
                    Rectangle rect;
                    if(handle!=IntPtr.Zero && GetWindowRect(handle,out rect) &&
                        GetLayeredWindowAttributes(handle,out key,out alpha,out flags)){
                        if(alpha<245)start=Math.Max(start,rect.Left);
                        if(alpha==255 && start>rect.Left){entered=true;break;}
                    }
                    Thread.Sleep(8);
                }
            });
            observer.Start();
        }
        Key("{ENTER}");
        if(observer!=null){
            observer.Join();
            Assert(entered,"notification entrance animation");
            Console.WriteLine("PASS entrance slide and fade");
        }
        if(success)return;
        Wait(()=>GetForegroundWindow()==window,"return from save");
        Thread.Sleep(400);
    }
    [STAThread] static int Main(){
        if(Environment.UserName!="WDAGUtilityAccount" || !File.Exists(@"C:\G1\Pattern.exe"))return 1;
        SetProcessDpiAwarenessContext(new IntPtr(-4));
        bool library=Environment.GetEnvironmentVariable("SHOTBASE_LIBRARY_TEST")=="1";
        foreach(var mode in library?new[]{"SaveAs","Save","Enter"}:new[]{"SaveAs","Regression"})
            if(Run(mode)!=0)return 1;
        return 0;
    }
    static int Run(string mode){
        Process app=null,pattern=null;
        try {
            var screen=Screen.PrimaryScreen.Bounds;
            left=screen.Width/2-128;
            top=screen.Height/2-96;
            pattern=Process.Start(@"C:\G1\Pattern.exe");
            pattern.WaitForInputIdle(15000);
            Thread.Sleep(1400);
            pattern.Refresh();
            Wait(()=>{pattern.Refresh();return pattern.MainWindowHandle!=IntPtr.Zero;},"missing fixture");
            FocusPattern(pattern.MainWindowHandle);
            SetForegroundWindow(pattern.MainWindowHandle);
            Wait(()=>GetForegroundWindow()==pattern.MainWindowHandle,"pattern focus");
            Thread.Sleep(500);
            var seq=GetClipboardSequenceNumber();
            Environment.SetEnvironmentVariable("SHOTBASE_CAPTURE_PREVIEW","1");
            bool library=Environment.GetEnvironmentVariable("SHOTBASE_LIBRARY_TEST")=="1";
            if(library){
                Key(Environment.GetEnvironmentVariable("SHOTBASE_TEST_FIVE")=="1" ? "^+5" : "^+4");
                Wait(()=>Process.GetProcessesByName("shotbase-capture").Length==1,"agent hotkey");
                app=Process.GetProcessesByName("shotbase-capture")[0];
                Assert(app.Handle!=IntPtr.Zero,"retain process handle for exit code");
            }else app=Process.Start(@"C:\G1\AppC\shotbase-capture.exe","--capture Shotbase-editor");
            Wait(()=>{app.Refresh();window=app.MainWindowHandle;return window!=IntPtr.Zero && GetForegroundWindow()==window;},"overlay");
            Thread.Sleep(1200);
            var root=AutomationElement.FromHandle(window);
            for(int id=1;id<=12;id++){
                var e=AutomationElement.FromHandle(GetDlgItem(window,id));
                Assert(e.Current.ControlType==ControlType.Button && e.Current.Name.Length>0,"button "+id);
                Console.WriteLine("UIA "+id+" "+e.Current.Name);
            }
            Key("{TAB}");
            Assert(AutomationElement.FocusedElement.Current.ControlType==ControlType.Button,"Tab focus");
            var first=AutomationElement.FocusedElement.Current.Name;
            Assert(first=="Select","first focus "+first);
            Key("{TAB}");
            Assert(AutomationElement.FocusedElement.Current.Name=="Snipping area","area menu focus");
            Key("{TAB}");
            Assert(AutomationElement.FocusedElement.Current.Name=="Cancel","skip disabled buttons");
            Key("+{TAB}");
            Assert(AutomationElement.FocusedElement.Current.Name=="Snipping area","reverse menu focus");
            Key("+{TAB}");
            Assert(AutomationElement.FocusedElement.Current.Name=="Select","reverse focus");
            Console.WriteLine("PASS accessible buttons and Tab and Shift+Tab order");
            Key("{F2}");
            Assert(AutomationElement.FromHandle(GetDlgItem(window,1)).Current.IsOffscreen,"F2 hide");
            Key("{F2}");
            Assert(!AutomationElement.FromHandle(GetDlgItem(window,1)).Current.IsOffscreen,"F2 restore");
            Console.WriteLine("PASS F2 toolbar visibility");
            using(var b=ScreenArea(left,top,256,192)){
                for(int y=0;y<192;y++)for(int x=0;x<256;x++)
                    Assert(b.GetPixel(x,y).ToArgb()==Color.FromArgb((x*65+50)/100,(y*65+50)/100,((x^y)*65+50)/100).ToArgb(),"initial shade");
            }
            Console.WriteLine("PASS full initial shade across fixture");
            Cursor.Position=new Point(left,top);
            Thread.Sleep(80);
            mouse_event(2,0,0,0,IntPtr.Zero);
            try{
                for(int i=0;i<120;i++){
                    double phase=i*Math.PI/30;
                    Cursor.Position=new Point(left+(int)(left*.90*Math.Cos(phase)),top+(int)(top*.90*Math.Sin(phase)));
                    Thread.Sleep(8);
                }
                foreach(int end in new[]{230,135,215,150,230}){
                    Cursor.Position=new Point(left+end,top+170);
                    Thread.Sleep(140);
                    Assert(AutomationElement.FromHandle(GetDlgItem(window,1)).Current.IsOffscreen,"toolbar during drag");
                    using(var b=ScreenArea(left,top,256,192)){
                        for(int x=12;x<256;x++){
                            if(Math.Abs(x-end)<12)continue;
                            int r=x<end?x:(x*65+50)/100;
                            Assert(b.GetPixel(x,65).R==r,"drag redraw at "+x+" edge "+end);
                        }
                    }
                }
            }finally{mouse_event(4,0,0,0,IntPtr.Zero);}
            Thread.Sleep(240);
            Assert(!AutomationElement.FromHandle(GetDlgItem(window,1)).Current.IsOffscreen,"toolbar after drag");
            Console.WriteLine("PASS alternating drag edges, no stale pixels, toolbar restored");
            using(var b=ScreenArea(left,top,256,192)){
                Assert(b.GetPixel(245,150).ToArgb()==Color.FromArgb(159,98,64).ToArgb(),"outside shade "+b.GetPixel(245,150));
                Assert(b.GetPixel(120,80).ToArgb()==Color.FromArgb(120,80,120^80).ToArgb(),"inside shade");
            }
            Console.WriteLine("PASS outside dimmed 35%, inside unchanged");
            Drag(230,170,256,192);
            Drag(100,80,110,80);
            Drag(110,80,100,80);
            using(var b=ScreenArea(left,top,256,192))Pixels(b,false);
            Console.WriteLine("PASS select resize move");
            Button(2);
            Drag(40,50,180,100);
            using(var b=ScreenArea(left,top,256,192))Pixels(b,true);
            Key("^z");
            using(var b=ScreenArea(left,top,256,192))Pixels(b,false);
            Key("^y");
            using(var b=ScreenArea(left,top,256,192))Pixels(b,true);
            Console.WriteLine("PASS rendered redaction undo redo");
            Cursor.Position=new Point(20,20);
            using(var b=ScreenArea(left-490,top-150,1236,540))
                b.Save(@"C:\Results\editor.png",System.Drawing.Imaging.ImageFormat.Png);
            if(Environment.GetEnvironmentVariable("SHOTBASE_CHECK_SHARE")=="1"){
                Button(6);
                Thread.Sleep(3500);
                if(GetForegroundWindow()!=window){
                    var shareWindow=GetForegroundWindow();
                    var surface=AutomationElement.FromHandle(shareWindow);
                    Console.WriteLine("Share surface "+surface.Current.ClassName+" "+surface.Current.Name);
                    for(int i=0;i<5 && GetForegroundWindow()!=window;i++){
                        var active=AutomationElement.FromHandle(GetForegroundWindow());
                        Console.WriteLine("Share UI "+active.Current.ClassName+" "+active.Current.Name);
                        if(active.Current.Name.Length>0)break;
                        Thread.Sleep(1000);
                    }
                    Assert(GetForegroundWindow()!=window,"share already closed");
                    Key("{ESC}");
                    Thread.Sleep(1400);
                    Console.WriteLine("After Esc editor exited="+app.HasExited+" foreground="+AutomationElement.FromHandle(GetForegroundWindow()).Current.ClassName);
                    if(GetForegroundWindow()==shareWindow && surface.Current.ClassName=="ApplicationFrameWindow"){
                        Console.WriteLine("Dismiss guest share surface via Alt+F4");
                        Key("%{F4}");
                    }
                    Wait(()=>GetForegroundWindow()==window,"share cancel");
                    Console.WriteLine("PASS Share UI dismissed without choosing a target");
                }else{
                    var text=root.FindFirst(TreeScope.Children,
                        new PropertyCondition(AutomationElement.ControlTypeProperty,ControlType.Text));
                    Assert(text!=null && text.Current.Name.Contains("Share unavailable"),"no confirmed Share UI or fallback");
                    Console.WriteLine("PASS "+text.Current.Name);
                }
                Thread.Sleep(400);
                using(var b=ScreenArea(left,top,256,192))Pixels(b,true);
                Console.WriteLine("PASS Share preserved edited region");
            }
            string path=@"C:\G1\test"+DateTime.UtcNow.Ticks+".png";
            if(mode=="SaveAs"){
                Save(path,true);
                CheckSaved(app,mode);
                using(var b=new Bitmap(path))Pixels(b,true);
                File.Copy(path,@"C:\Results\export.png",true);
                Console.WriteLine("PASS saved PNG exact 49152 RGBA pixels");
                return 0;
            }
            if(library){
                Assert(seq==GetClipboardSequenceNumber(),"implicit clipboard write");
                Key("^c");
                Console.WriteLine("Clipboard formats "+String.Join(", ",Clipboard.GetDataObject().GetFormats()));
                Assert(seq!=GetClipboardSequenceNumber(),"copy did not update clipboard");
                using(var image=Clipboard.GetImage()){
                    Assert(image!=null,"clipboard bitmap missing");
                    using(var b=new Bitmap(image))Pixels(b,true);
                }
                Console.WriteLine("PASS explicit Copy");
                if(mode=="Save"){
                    Button(12);
                    CheckSaved(app,mode);
                    return 0;
                }
                Key("b"); Drag(0,0,100,100);
                Key("p"); Drag(130,60,230,160);
                Key("o"); Drag(90,60,210,155);
                using(var b=ScreenArea(left,top,256,192)){
                    Assert(b.GetPixel(90,60).ToArgb()==Color.Black.ToArgb(),"overlapping redaction");
                    Assert(b.GetPixel(210-1,60).R==240,"box");
                    Assert(b.GetPixel(150,120)==b.GetPixel(159,129),"pixelation");
                    Assert(b.GetPixel(0,0).R==4,"blur");
                }
                Key("{ENTER}");
                CheckSaved(app,mode);
                Console.WriteLine("PASS mixed effects and Enter without dialog");
                return 0;
            }
            File.Copy(@"C:\Results\export.png",path);
            Key("^z");
            Save(path);
            using(var b=new Bitmap(path))Pixels(b,true);
            using(var b=ScreenArea(left,top,256,192))Pixels(b,false);
            Console.WriteLine("PASS existing file unchanged after failed save, edits preserved");
            Key("^s");
            Wait(()=>GetLastActivePopup(window)!=window,"cancel dialog");
            Thread.Sleep(500);
            Key("{ESC}");
            Wait(()=>GetForegroundWindow()==window,"cancel save");
            Key("s");
            Key("+{LEFT}");
            Key("+{RIGHT}");
            Key("{RIGHT}");
            Key("{LEFT}");
            using(var b=ScreenArea(left,top,256,192))Pixels(b,false);
            Key("r");
            Key("{RIGHT}");
            Key("^s");
            Assert(GetLastActivePopup(window)==window,"pending mask exported");
            Key("{ENTER}");
            using(var b=ScreenArea(left,top,256,192))
                Assert(b.GetPixel(4,4).ToArgb()==Color.Black.ToArgb(),"keyboard mask");
            Key("^z");
            using(var b=ScreenArea(left,top,256,192))Pixels(b,false);
            Console.WriteLine("PASS keyboard mask pending guard and undo");
            Key("^a");
            Key("{F2}");
            using(var b=ScreenArea(left,top,256,192))Pixels(b,false);
            Key("{F2}");
            Assert(!AutomationElement.FromHandle(GetDlgItem(window,1)).Current.IsOffscreen,"fullscreen toolbar");
            Console.WriteLine("PASS full screen selection and toolbar recovery");
            Key("{ESC}");
            Assert(app.WaitForExit(6000) && app.ExitCode==0,"exit");
            Assert(seq==GetClipboardSequenceNumber(),"clipboard changed");
            Console.WriteLine("PASS Save As cancel, Esc, clipboard unchanged");
            return 0;
        }catch(Exception e){Console.WriteLine("FAIL "+e);return 1;}
        finally{
            if(app!=null && !app.HasExited)app.Kill();
            if(pattern!=null && !pattern.HasExited)pattern.Kill();
        }
    }
}
