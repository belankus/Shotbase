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
    static void Save(string path){
        Key("^s");
        Wait(()=>GetLastActivePopup(window)!=window && GetForegroundWindow()==GetLastActivePopup(window),"Save As dialog");
        Thread.Sleep(750);
        Key("^a");
        Key(path);
        Key("{ENTER}");
        Wait(()=>GetForegroundWindow()==window,"return from save");
        Thread.Sleep(400);
    }
    [STAThread] static int Main(){
        if(Environment.UserName!="WDAGUtilityAccount" || !File.Exists(@"C:\G1\Pattern.exe"))return 1;
        SetProcessDpiAwarenessContext(new IntPtr(-4));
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
            Assert(AutomationElement.FocusedElement.Current.Name=="Cancel","skip disabled buttons");
            Key("+{TAB}");
            Assert(AutomationElement.FocusedElement.Current.Name=="Select","reverse focus");
            Console.WriteLine("PASS accessible buttons and Tab and Shift+Tab order");
            Key("{F2}");
            Assert(AutomationElement.FromHandle(GetDlgItem(window,1)).Current.IsOffscreen,"F2 hide");
            Key("{F2}");
            Assert(!AutomationElement.FromHandle(GetDlgItem(window,1)).Current.IsOffscreen,"F2 restore");
            Console.WriteLine("PASS F2 toolbar visibility");
            Drag(0,0,230,170);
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
            Save(path);
            Assert(File.Exists(path),"save output");
            using(var b=new Bitmap(path))Pixels(b,true);
            File.Copy(path,@"C:\Results\export.png",true);
            Console.WriteLine("PASS saved PNG exact 49152 RGBA pixels");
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
                Key("^l");
                Wait(()=>GetLastActivePopup(window)!=window,"folder consent");
                Key("{ESC}");
                Wait(()=>GetForegroundWindow()==window,"consent cancelled");
                using(var b=ScreenArea(left,top,256,192))Pixels(b,true);
                Key("^l");
                Wait(()=>GetLastActivePopup(window)!=window,"retry consent");
                Key("%y");
                Wait(()=>GetForegroundWindow()==window,"consent accepted");
                Thread.Sleep(1200);
                Key("b"); Drag(0,0,100,100);
                Key("p"); Drag(130,60,230,160);
                Key("o"); Drag(90,60,210,155);
                using(var b=ScreenArea(left,top,256,192)){
                    Assert(b.GetPixel(90,60).ToArgb()==Color.Black.ToArgb(),"overlapping redaction");
                    Assert(b.GetPixel(210-1,60).R==240,"box");
                    Assert(b.GetPixel(150,120)==b.GetPixel(159,129),"pixelation");
                    Assert(b.GetPixel(0,0).R==4,"blur");
                }
                Key("^l");
                Thread.Sleep(1200);
                Key("{ESC}");
                Assert(app.WaitForExit(6000) && app.ExitCode==0,"exit");
                Console.WriteLine("PASS mixed effects and consent flow");
                return 0;
            }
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
