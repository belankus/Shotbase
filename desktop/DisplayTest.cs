#if DEBUG
using System;
using System.Runtime.InteropServices;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;

namespace Shotbase;
public sealed partial class Gallery
{
    // Only this debug window may exceed the monitor's default tracking limit
    // while sizing a visual fixture. No desktop resolution or DPI changes.
    delegate IntPtr WindowCallback(IntPtr hwnd,uint message,IntPtr w,IntPtr l,UIntPtr id,UIntPtr data);
    [DllImport("comctl32.dll")]
    static extern bool SetWindowSubclass(IntPtr hwnd,WindowCallback callback,UIntPtr id,UIntPtr data);
    [DllImport("comctl32.dll")]
    static extern bool RemoveWindowSubclass(IntPtr hwnd,WindowCallback callback,UIntPtr id);
    [DllImport("comctl32.dll")]
    static extern IntPtr DefSubclassProc(IntPtr hwnd,uint message,IntPtr w,IntPtr l);

    static IntPtr AllowLargeFixture(IntPtr hwnd,uint message,IntPtr w,IntPtr l,UIntPtr id,UIntPtr data)
    {
        var result=DefSubclassProc(hwnd,message,w,l);
        if(message==0x24){ // WM_GETMINMAXINFO, ptMaxTrackSize
            Marshal.WriteInt32(l,32,4096);
            Marshal.WriteInt32(l,36,4096);
        }
        return result;
    }

    void ResizeFixture(bool large)
    {
        var hwnd=WinRT.Interop.WindowNative.GetWindowHandle(this);
        WindowCallback size=AllowLargeFixture;
        if(!SetWindowSubclass(hwnd,size,1,0))throw new InvalidOperationException("Cannot size fixture");
        try{
            var frame=AppWindow.Size;
            var client=AppWindow.ClientSize;
            AppWindow.Resize(new Windows.Graphics.SizeInt32(
                frame.Width-client.Width+(large?1536:680),
                frame.Height-client.Height+(large?1024:920)));
        }finally{RemoveWindowSubclass(hwnd,size,1);}
    }

    // Exercise layout at effective pixel sizes without changing Windows display settings.
    void ConfigureTestDisplay()
    {
        bool visual=Environment.GetEnvironmentVariable("SHOTBASE_VISUAL")=="1";
        bool compact=int.TryParse(Environment.GetEnvironmentVariable("SHOTBASE_TEST_SCALE"),out var scale)
            && scale is 125 or 200;
        if(!visual && !compact)return;
        Root.RequestedTheme=Enum.Parse<ElementTheme>(Environment.GetEnvironmentVariable("SHOTBASE_TEST_THEME"));
        ThemeChoice.SelectedIndex=(int)Root.RequestedTheme;
        if(visual)Root.Loaded+=(_,_)=>DispatcherQueue.TryEnqueue(()=>ResizeFixture(!compact));
        if(!compact)return;
        var grid=Root;
        Content=null;
        grid.Width=68000.0/scale;
        grid.Height=92000.0/scale;
        Content=new Viewbox {Child=grid,Stretch=Stretch.Uniform,RequestedTheme=grid.RequestedTheme};
        if(!visual)AppWindow.ResizeClient(new Windows.Graphics.SizeInt32(680,920));
    }
}
#endif
