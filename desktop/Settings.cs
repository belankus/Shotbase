using System;
using System.IO;
using System.Reflection;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Input;

namespace Shotbase;

public sealed partial class Gallery
{
    bool InSettings => Preferences.Visibility==Visibility.Visible;
    double galleryScroll;
    Control returnFocus;
    bool restorePane;

    static string ExitPreference => Path.Combine(Agent.Home,"exit-on-close");
    void InitializeSettings()
    {
        var version=typeof(Gallery).Assembly.GetCustomAttribute<AssemblyInformationalVersionAttribute>()?.InformationalVersion;
        VersionText.Text="Shotbase "+version?.Split('+')[0];
        BackgroundChoice.IsChecked=!File.Exists(ExitPreference);
        DescribeBackground();
        InitializeCapture();
        Closed+=(_,_)=>{
            if(BackgroundChoice.IsChecked==false)Agent.QuitTray();
        };
    }

    void DescribeBackground() => BackgroundHint.Text=BackgroundChoice.IsChecked==true
        ?"Closing the gallery keeps Shotbase in the system tray. Use Quit Shotbase to exit."
        :"Closing the gallery also quits the tray agent and stops monitoring.";

    void BackgroundChanged(object sender,RoutedEventArgs e)
    {
        try{
            Directory.CreateDirectory(Agent.Home);
            if(BackgroundChoice.IsChecked==true)File.Delete(ExitPreference);
            else File.WriteAllText(ExitPreference,"1");
        }catch(Exception ex){
            BackgroundChoice.IsChecked=!File.Exists(ExitPreference);
            ReportError("Could not save background behavior. "+ex.Message);
        }
        DescribeBackground();
    }

    void ReportError(string text)
    {
        Status.Text=text;
        if(!InSettings)return;
        SettingsMessage.Text=text;
        SettingsMessage.Visibility=Visibility.Visible;
    }

    void OpenSettings(object sender,RoutedEventArgs e)=>Settings();
    void SettingsKey(KeyboardAccelerator sender,KeyboardAcceleratorInvokedEventArgs args)
    {
        args.Handled=true;
        Settings();
    }
    void SettingsEscape(KeyboardAccelerator sender,KeyboardAcceleratorInvokedEventArgs args)
    {
        if(!InSettings || ThemeChoice.IsDropDownOpen || AppFilter.IsDropDownOpen)return;
        args.Handled=true;
        if(wide==false && Navigation.IsPaneOpen)Navigation.IsPaneOpen=false;
        else LeaveSettings();
    }

    internal void Settings()
    {
        CaptureQuickTip.IsOpen=false;
        if(Viewer.Visibility==Visibility.Visible)ClosePreview();
        if(!InSettings){
            galleryScroll=Scroller(Shots)?.VerticalOffset??0;
            returnFocus=Root.XamlRoot==null?null:FocusManager.GetFocusedElement(Root.XamlRoot) as Control;
            restorePane=Navigation.IsPaneOpen;
            GalleryActions.Visibility=GalleryHeader.Visibility=GalleryBody.Visibility=Visibility.Collapsed;
            Preferences.Visibility=Visibility.Visible;
            FadeIn(Preferences);
            SettingsMessage.Visibility=Visibility.Collapsed;
            SettingsScroll.ChangeView(null,0,null,true);
            UpdateSidebar();
        }
        ScheduleOcr();
        Navigation.IsPaneOpen=wide==true;
        DispatcherQueue.TryEnqueue(()=>{if(InSettings)SettingsBack.Focus(FocusState.Programmatic);});
    }

    void BackToLibrary(object sender,RoutedEventArgs e)=>LeaveSettings();
    void LeaveSettings(bool restore=true)
    {
        if(!InSettings)return;
        Preferences.Visibility=Visibility.Collapsed;
        GalleryActions.Visibility=GalleryHeader.Visibility=GalleryBody.Visibility=Visibility.Visible;
        Navigation.IsPaneOpen=wide==true && restorePane;
        UpdateSidebar();
        if(!restore)return;
        GalleryBody.UpdateLayout();
        var focus=returnFocus;
        returnFocus=null;
        if(focus==null || !focus.Focus(FocusState.Programmatic))Search.Focus(FocusState.Programmatic);
        DispatcherQueue.TryEnqueue(Microsoft.UI.Dispatching.DispatcherQueuePriority.Low,()=>{
            if(!InSettings && Viewer.Visibility!=Visibility.Visible)
                Scroller(Shots)?.ChangeView(null,galleryScroll,null,true);
        });
    }
}
