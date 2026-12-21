"""One isolated PP-OCRv5 Mobile request. stdin is RGB, stdout is UTF-8 JSON."""
import os
import sys
import threading
import json
import hashlib
from pathlib import Path

timer = threading.Timer(90, os._exit, args=(124,))
timer.daemon = True
timer.start()
output = sys.stdout.buffer
sys.stdout = sys.stderr

import cv2
import numpy as np
import rapidocr
from rapidocr import RapidOCR, ModelType, LangRec, OCRVersion, EngineType
from rapidocr.utils.download_file import DownloadFile


def offline(*args, **kwargs):
    raise RuntimeError("Only local models are supported")


DownloadFile.run = staticmethod(offline)
cv2.setNumThreads(1)
config = {"Global.use_cls": False, "Rec.lang_type": LangRec.LATIN,
          "EngineConfig.onnxruntime.intra_op_num_threads": 1,
          "EngineConfig.onnxruntime.inter_op_num_threads": 1,
          "Det.limit_type": "max", "Det.limit_side_len": 960}
models = Path(rapidocr.__file__).parent / "models"
for part, filename, expected in (
    ("Det", "ch_PP-OCRv5_det_mobile.onnx", "4d97c44a20d30a81aad087d6a396b08f786c4635742afc391f6621f5c6ae78ae"),
    ("Rec", "latin_PP-OCRv5_rec_mobile.onnx", "b20bd37c168a570f583afbc8cd7925603890efbcdc000a59e22c269d160b5f5a"),
):
    path = models / filename
    with path.open("rb") as f:
        if hashlib.file_digest(f, "sha256").hexdigest() != expected:
            raise ValueError("Unexpected model")
    config[part+".model_path"] = str(path)
    config[part+".model_type"] = ModelType.MOBILE
    config[part+".ocr_version"] = OCRVersion.PPOCRV5
    config[part+".engine_type"] = EngineType.ONNXRUNTIME

width, height = map(int, sys.argv[1:])
image = np.frombuffer(sys.stdin.buffer.read(), dtype=np.uint8).reshape(height, width, 3)
model = RapidOCR(params=config)
result = model(cv2.cvtColor(image, cv2.COLOR_RGB2BGR), use_cls=False)
output.write(json.dumps("\n".join(result.txts or ())).encode())
output.flush()
