"""Run each engine in its own process. No personal images or library access."""
import asyncio
import io
import json
import math
import os
from pathlib import Path
import statistics
import sys
import time
import psutil
from rapidfuzz.distance import Levenshtein

OUT = Path("artifacts/ocr-comparison")
CASES = {
    "en": ["Search screenshots by application and date", "Open the folder to view recent files",
           "Keep running in the background", "Last updated Monday at 10:45 AM"],
    "id": ["Cari tangkapan layar berdasarkan aplikasi", "Simpan perubahan sebelum keluar",
           "Pengaturan bahasa dan pemberitahuan", "Jumlah pembayaran Rp1.250.000"],
    "code": ["fn main() {", "let count = items.len();", "if count >= 10 && active {",
             'println!("ready: {}", count);', "}", "}"],
    "small": ["File Explorer   Downloads   Documents", "Laporan_keuangan_2026.xlsx",
              "Diperbarui 20 Desember 2026", "Settings > Privacy & security"],
    "dense": ["Review incoming documents", "Project planning and deadlines",
              "Pencarian berdasarkan nama berkas", "Buka folder unduhan",
              "Notification settings", "Tampilkan pratinjau gambar", "Automatic updates",
              "Recent files and folders", "Simpan salinan di perangkat ini",
              "System information", "Zoom level 125%", "Keyboard shortcuts",
              "Jangan tampilkan pesan ini lagi", "Apply changes", "Cancel"],
}


def generate():
    from PIL import Image, ImageDraw, ImageFont
    OUT.mkdir(parents=True, exist_ok=True)
    for name, lines in CASES.items():
        for dark in (False, True):
            width = {"small":1280, "dense":3840}.get(name,1920)
            size = {"small":14, "code":18, "dense":36}.get(name,26)
            pic = Image.new("RGB", (width,width*9//16), "#18191c" if dark else "#fafafa")
            draw = ImageDraw.Draw(pic)
            font = ImageFont.truetype(str(Path(os.environ["WINDIR"])/"Fonts"/
                ("consola.ttf" if name=="code" else "segoeui.ttf")),size)
            for i, line in enumerate(lines):
                draw.text((60,50+i*size*2),line,font=font,fill="#eaeaea" if dark else "#202124")
            pic.save(OUT/f"{name}-{'dark' if dark else 'light'}.png")


def init(engine):
    if engine == "windows":
        from winrt.windows.media.ocr import OcrEngine
        from winrt.windows.globalization import Language
        from winrt.windows.graphics.imaging import SoftwareBitmap, BitmapPixelFormat, BitmapAlphaMode
        from winrt.windows.security.cryptography import CryptographicBuffer
        model = OcrEngine.try_create_from_language(Language("en-US"))
        if not model:
            raise RuntimeError("en-US recognizer required")

        async def recognize(img):
            buf = CryptographicBuffer.create_from_byte_array(img.tobytes("raw","BGRA"))
            bitmap = SoftwareBitmap.create_copy_from_buffer(buf, BitmapPixelFormat.BGRA8,
                *img.size, BitmapAlphaMode.PREMULTIPLIED)
            try:
                return (await model.recognize_async(bitmap)).text
            finally:
                bitmap.close()
    else:
        from rapidocr import RapidOCR, ModelType, LangRec, OCRVersion, EngineType
        import numpy as np
        import cv2
        cv2.setNumThreads(1)
        config = {"Global.use_cls":False, "Rec.lang_type":LangRec.LATIN,
                  "EngineConfig.onnxruntime.intra_op_num_threads":1,
                  "EngineConfig.onnxruntime.inter_op_num_threads":1}
        for part in ("Det","Rec"):
            config[part+".model_type"] = ModelType.MOBILE
            config[part+".ocr_version"] = OCRVersion.PPOCRV5
            config[part+".engine_type"] = EngineType.ONNXRUNTIME
        if engine == "paddle960":
            config.update({"Det.limit_type":"max", "Det.limit_side_len":960})
        model = RapidOCR(params=config)

        async def recognize(img):
            result = model(cv2.cvtColor(np.asarray(img),cv2.COLOR_RGBA2BGR),use_cls=False)
            return " ".join(result.txts or ())
    return recognize


async def run(engine, repeats):
    from PIL import Image
    proc = psutil.Process()
    proc.nice(psutil.BELOW_NORMAL_PRIORITY_CLASS)
    start = time.perf_counter()
    recognize = init(engine)
    startup = time.perf_counter()-start
    rows = []
    retry = set(sys.argv[3:])
    if retry:
        previous = json.loads((OUT/(engine+".json")).read_text(encoding="utf8"))
        assert previous["repeats"] == repeats
        assert retry <= {r["case"] for r in previous["rows"]}
        startup = previous["initMs"]/1000
    for name, lines in CASES.items():
        for theme in ("light","dark"):
            case = name+"-"+theme
            if retry and case not in retry:
                rows.append(next(r for r in previous["rows"] if r["case"]==case))
                continue
            data = (OUT/(case+".png")).read_bytes()
            async def once():
                with Image.open(io.BytesIO(data)) as png:
                    return " ".join((await recognize(png.convert("RGBA"))).split())
            t = time.perf_counter()
            warm = await once()
            first = time.perf_counter()-t
            cpu = proc.cpu_times()
            timings = []
            start = time.perf_counter()
            for _ in range(repeats):
                t = time.perf_counter()
                text = await once()
                timings.append(1000*(time.perf_counter()-t))
            elapsed = time.perf_counter()-start
            end = proc.cpu_times()
            seconds = end.user+end.system-cpu.user-cpu.system
            truth = " ".join(lines)
            row = dict(case=case, text=text, expected=truth, chars=len(truth),
                edits=Levenshtein.distance(truth,text), firstMs=round(first*1000,2),
                p50=round(statistics.median(timings),2),
                p95=round(sorted(timings)[math.ceil(.95*repeats)-1],2),
                cpuSeconds=seconds, elapsed=elapsed, stable=warm==text)
            rows.append(row)
            print(engine,case,row["p50"],row["edits"],flush=True)
    report = dict(engine=engine, repeats=repeats, initMs=round(startup*1000,1),
        peakMiB=round(proc.memory_info().peak_wset/2**20,1),
        cpuPct=round(100*sum(r["cpuSeconds"] for r in rows)/sum(r["elapsed"] for r in rows)/psutil.cpu_count(),2),
        cerPct=round(100*sum(r["edits"] for r in rows)/sum(r["chars"] for r in rows),2))
    if retry:
        report["peakMiB"] = max(report["peakMiB"],previous["peakMiB"])
        report["rerun"] = sorted(retry)
    print(report)
    (OUT/(engine+".json")).write_text(json.dumps(dict(report,rows=rows),indent=2),encoding="utf8")


if __name__=="__main__":
    if sys.argv[1]=="generate":
        generate()
    elif sys.argv[1] in ("windows","paddle","paddle960"):
        asyncio.run(run(sys.argv[1],int(sys.argv[2]) if len(sys.argv)>2 else 20))
    else:
        raise SystemExit("generate | windows | paddle | paddle960")
