using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Hosting;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Windowing;
using Microsoft.UI.Composition.SystemBackdrops;
using System;
using Windows.UI.ViewManagement;

namespace Shotbase;

public sealed partial class Gallery
{
    static readonly UISettings preferences=new();

    void InitializeChrome()
    {
        if(AppWindowTitleBar.IsCustomizationSupported()){
            ExtendsContentIntoTitleBar=true;
            SetTitleBar(TitleDrag);
            Root.ActualThemeChanged+=(_,_)=>UpdateCaption();
            Root.Loaded+=(_,_)=>UpdateCaption();
        }else{
            TitleDrag.Visibility=Visibility.Collapsed;
            LibraryPane.Margin=Viewer.Margin=new Thickness(0);
        }
        if(MicaController.IsSupported()){
            SystemBackdrop=new MicaBackdrop();
            Root.Background=null;
        }
        var area=DisplayArea.GetFromWindowId(AppWindow.Id,DisplayAreaFallback.Primary).WorkArea;
        int w=Math.Min(1400,(int)(area.Width*.88)),h=Math.Min(940,(int)(area.Height*.88));
        AppWindow.MoveAndResize(new Windows.Graphics.RectInt32(
            area.X+(area.Width-w)/2,area.Y+(area.Height-h)/2,w,h));
    }

    void UpdateCaption()
    {
        if(new AccessibilitySettings().HighContrast)return;
        var caption=AppWindow.TitleBar;
        caption.ButtonBackgroundColor=caption.ButtonInactiveBackgroundColor=Microsoft.UI.Colors.Transparent;
        caption.ButtonForegroundColor=Root.ActualTheme==ElementTheme.Dark?Microsoft.UI.Colors.White:Microsoft.UI.Colors.Black;
    }

    static string DisplayPath(string path)
    {
#if DEBUG
        // Do not embed workstation-specific profile paths in visual baselines.
        if(Environment.GetEnvironmentVariable("SHOTBASE_VISUAL")=="1" && path.StartsWith(Agent.Home,StringComparison.OrdinalIgnoreCase))
            return @"C:\Shotbase Fixture"+path.Substring(Agent.Home.Length);
#endif
        return path;
    }

    static void FadeIn(FrameworkElement target)
    {
        if(!preferences.AnimationsEnabled || !target.IsLoaded)return;
        var visual=ElementCompositionPreview.GetElementVisual(target);
        var animation=visual.Compositor.CreateScalarKeyFrameAnimation();
        animation.InsertKeyFrame(0,0);
        animation.InsertKeyFrame(1,1);
        animation.Duration=TimeSpan.FromMilliseconds(130);
        visual.StartAnimation("Opacity",animation);
    }
}
