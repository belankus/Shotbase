using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Runtime.InteropServices;
using System.Threading;
using System.Threading.Tasks;
using Windows.Graphics.Imaging;
using Windows.Storage.Streams;

namespace Shotbase;

static class IconStore
{
    internal static readonly int[] Sizes=[16,24,32,48];
    static readonly SemaphoreSlim Workers=new(3);
    static string Folder=>Path.Combine(Agent.Home,"icons");
    static bool Safe(string path)=>Directory.Exists(path) &&
        !File.GetAttributes(path).HasFlag(FileAttributes.ReparsePoint);

    [ComImport,Guid("bcc18b79-ba16-442f-80c4-8a59c30c463b"),InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    interface IShellItemImageFactory { void GetImage(Size size,uint flags,out IntPtr bitmap); }
    [StructLayout(LayoutKind.Sequential)] struct Size {public int Width,Height;}
    [StructLayout(LayoutKind.Sequential)] struct Bitmap {
        public int Type,Width,Height,Stride;
        public ushort Planes,Bits;
        public IntPtr Data;
    }
    [StructLayout(LayoutKind.Sequential)] struct Header {
        public uint Size;
        public int Width,Height;
        public ushort Planes,Bits;
        public uint Compression,ImageSize,X,Y,Used,Important;
    }
    [DllImport("shell32.dll",CharSet=CharSet.Unicode,PreserveSig=false)]
    static extern void SHCreateItemFromParsingName(string path,IntPtr context,ref Guid iid,
        [MarshalAs(UnmanagedType.Interface)] out IShellItemImageFactory factory);
    [DllImport("gdi32.dll")] static extern int GetObjectW(IntPtr handle,int size,out Bitmap bitmap);
    [DllImport("gdi32.dll")] static extern IntPtr CreateCompatibleDC(IntPtr dc);
    [DllImport("gdi32.dll")] static extern bool DeleteDC(IntPtr dc);
    [DllImport("gdi32.dll")] static extern bool DeleteObject(IntPtr obj);
    [DllImport("gdi32.dll")] static extern int GetDIBits(IntPtr dc,IntPtr bitmap,uint start,uint count,
        [Out] byte[] pixels,ref Header header,uint usage);

    static async Task<byte[]> Extract(string source,int size)
    {
        var iid=typeof(IShellItemImageFactory).GUID;
        SHCreateItemFromParsingName(source,IntPtr.Zero,ref iid,out var factory);
        IntPtr handle=IntPtr.Zero,dc=IntPtr.Zero;
        byte[] pixels;
        Bitmap info;
        try{
            factory.GetImage(new Size {Width=size,Height=size},0x4,out handle); // SIIGBF_ICONONLY
            if(GetObjectW(handle,Marshal.SizeOf<Bitmap>(),out info)==0 ||
               info.Width is <=0 or >1024 || info.Height is <=0 or >1024)return null;
            dc=CreateCompatibleDC(IntPtr.Zero);
            var header=new Header {Size=40,Width=info.Width,Height=-info.Height,Planes=1,Bits=32};
            pixels=new byte[info.Width*info.Height*4];
            if(GetDIBits(dc,handle,0,(uint)info.Height,pixels,ref header,0)!=info.Height)return null;
        }finally{
            if(dc!=IntPtr.Zero)DeleteDC(dc);
            if(handle!=IntPtr.Zero)DeleteObject(handle);
            Marshal.ReleaseComObject(factory);
        }
        using var stream=new InMemoryRandomAccessStream();
        var encoder=await BitmapEncoder.CreateAsync(BitmapEncoder.PngEncoderId,stream);
        encoder.SetPixelData(BitmapPixelFormat.Bgra8,BitmapAlphaMode.Premultiplied,
            (uint)info.Width,(uint)info.Height,96,96,pixels);
        encoder.BitmapTransform.ScaledWidth=encoder.BitmapTransform.ScaledHeight=(uint)size;
        await encoder.FlushAsync();
        stream.Seek(0);
        using var reader=new DataReader(stream);
        var png=new byte[stream.Size];
        await reader.LoadAsync((uint)png.Length);
        reader.ReadBytes(png);
        return png;
    }

    internal static async Task<byte[]> Read(CatalogApp app,string source,int size,bool refresh)
    {
        await Workers.WaitAsync();
        try{
            string dir=Path.Combine(Folder,size.ToString());
            if(!Safe(Agent.Home))return null;
            Directory.CreateDirectory(Folder);
            if(!Safe(Folder))return null;
            Directory.CreateDirectory(dir);
            if(!Safe(dir))return null;
            string path=Path.Combine(dir,app.CacheKey+".png");
            bool cached=File.Exists(path) && new FileInfo(path).Length is >0 and <1048576 &&
                !File.GetAttributes(path).HasFlag(FileAttributes.ReparsePoint);
            if(source!=null && (!cached || refresh)){
                try{
                    var bytes=await Extract(source,size);
                    if(bytes!=null){
                        string temp=path+"."+Guid.NewGuid().ToString("N")+".tmp";
                        try{await File.WriteAllBytesAsync(temp,bytes);File.Move(temp,path,true);}
                        finally{File.Delete(temp);}
                        return bytes;
                    }
                }catch(COMException){} // Preserve the last working icon if Shell is busy.
            }
            return cached?await File.ReadAllBytesAsync(path):null;
        }finally{Workers.Release();}
    }

    internal static void Prune(IEnumerable<CatalogApp> apps)
    {
        if(!Safe(Folder))return;
        var keep=apps.Select(a=>a.CacheKey).ToHashSet(StringComparer.OrdinalIgnoreCase);
        foreach(var size in Sizes){
            var dir=Path.Combine(Folder,size.ToString());
            if(!Safe(dir))continue;
            foreach(var path in Directory.EnumerateFiles(dir,"*.png")){
                var key=Path.GetFileNameWithoutExtension(path);
                if(key.Length==64 && key.All(Uri.IsHexDigit) && !keep.Contains(key))File.Delete(path);
            }
        }
    }
}
