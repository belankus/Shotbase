# M4.0.1 · OCR engine comparison

Run in PowerShell on Windows x64 with uv, Segoe UI, Consolas and the Windows en-US OCR recognizer. Use separate processes sequentially on the same machine. The Python environment and generated data live under ignored artifacts. RapidOCR downloads missing ONNX weights on first use. No screenshot folder is opened. The test is independent of the shipped Rust agent.

```powershell
uv venv artifacts/ocr-env --python 3.12
$py = 'artifacts/ocr-env/Scripts/python.exe'
uv pip install --python $py -r tests/OcrProbe/requirements.txt
& $py tests/OcrProbe/compare.py generate
foreach ($engine in 'windows','paddle','paddle960') {
    & $py tests/OcrProbe/compare.py $engine
    if ($LASTEXITCODE) { throw "Failed $engine" }
}
& $py tests/OcrProbe/summary.py
```

Windows uses the en-US WinRT recognizer. Paddle uses RapidOCR 3.10.1 with ONNX Runtime 1.32.0 CPU, one intra-op and inter-op thread, OpenCV limited to one thread, no angle classifier and default RapidOCR resizing (global maximum side 2000). Paddle 960 additionally caps the detector input at 960 pixels on the longest side. The detector and Latin recognizer total 12,724,089 bytes. The local run used these SHA-256 verified RapidOCR conversions.

- ch_PP-OCRv5_det_mobile.onnx — 4d97c44a20d30a81aad087d6a396b08f786c4635742afc391f6621f5c6ae78ae
- latin_PP-OCRv5_rec_mobile.onnx — b20bd37c168a570f583afbc8cd7925603890efbcdc000a59e22c269d160b5f5a

All engines decode identical in-memory PNG bytes using Pillow. Times include conversion, detection and recognition. One warm-up per image precedes 20 sequential samples. CPU is timed process CPU time divided by elapsed time and 12 logical processors. Peak working set includes Python, libraries, model initialization and image decoding. It excludes any external system services. These values are not incremental native app RAM and cannot be directly compared with the earlier C# probe. Model initialization is excluded from timed repeats.

Character error rate (CER) divides total edit distance by total reference characters after whitespace normalization. Case and punctuation matter. The ten synthetic inputs consist of five layouts with light and dark variants. English, Indonesian and code are 1080p, small text is 720p and dense bilingual text is 4K. The sample does not cover camera images, multi-column layouts or general Indonesian accuracy.

## Results

| Engine | Median of case medians | CPU ms/image | Active CPU | Peak MiB | CER |
|---|---:|---:|---:|---:|---:|
| Windows | 55 ms | 74.9 | 8.19% | 228.4 | 2.14% |
| Paddle | 1967.4 ms | 1973.5 | 8.12% | 604.0 | 0.71% |
| Paddle 960 | 730 ms | 842.7 | 8.18% | 322.4 | 0.59% |

Use Windows for background search indexing. Evaluate Paddle 960 on demand for code. Its reduction in errors came entirely from the two code images. Validate on more varied layouts before shipping. The Python probe does not measure native Rust integration.

The id-light and dense-light Paddle cases and dense-light Paddle 960 case were rerun after elapsed-time interruptions. These replacements use 20 fresh measurements each. The tables show p50 milliseconds / p95 milliseconds / character edits.

| Input | Windows | Paddle | Paddle 960 |
|---|---:|---:|---:|
| en-light | 55.02 / 63.86 / 0 | 1972.71 / 2039.76 / 0 | 716.2 / 795.45 / 0 |
| en-dark | 55.51 / 60.32 / 0 | 1976.97 / 2023.86 / 0 | 867.06 / 989.78 / 0 |
| id-light | 55.08 / 59 / 0 | 2452.86 / 2557.14 / 0 | 691.76 / 845.23 / 0 |
| id-dark | 55.07 / 59.83 / 0 | 1962 / 2027.88 / 0 | 743.85 / 762.5 / 0 |
| code-light | 49.71 / 58.11 / 14 | 1939.87 / 1984.04 / 0 | 761.99 / 834.81 / 0 |
| code-dark | 52.51 / 59.65 / 14 | 1827.23 / 1888.88 / 4 | 679.14 / 699.39 / 2 |
| small-light | 25.16 / 27.56 / 4 | 966.92 / 1000.55 / 4 | 630.79 / 651.69 / 4 |
| small-dark | 24.71 / 27.23 / 4 | 958.34 / 1004.18 / 4 | 645.53 / 692.34 / 4 |
| dense-light | 192.56 / 210.58 / 0 | 3232.88 / 3387.07 / 0 | 1447.71 / 1565.04 / 0 |
| dense-dark | 190.04 / 199.47 / 0 | 2901.93 / 3436.29 / 0 | 1391.57 / 1511.37 / 0 |
