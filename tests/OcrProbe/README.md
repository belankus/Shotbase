# M4.0 local OCR performance probe

Run from the repository root on Windows with .NET 11, an installed OCR recognizer and the Rust build tools. Only synthetic images are processed. No running agent, personal screenshots or Shotbase library are required.

```powershell
New-Item -ItemType Directory -Force artifacts | Out-Null
dotnet run --project tests/OcrProbe -c Release > artifacts/ocr-probe.jsonl
if ($LASTEXITCODE) { throw "OCR probe failed" }
cargo run --manifest-path engine/Cargo.toml --locked --release --example ocr_search -- artifacts/ocr-probe.jsonl
```

The first JSON line lists available models. Each case records its actual language model. The probe uses a single sequential worker at below-normal process priority. It decodes a PNG from memory into BGRA8 and runs Windows OCR. The first call per case is separate from the 20 timed repeats. CPU is process CPU time divided by wall time and logical processors across all 21 calls. Memory is the cumulative process peak working set above the startup sample, including synthetic image generation. It cannot be attributed to an individual case.

## Local run on 2026-12-20

12 logical processors, en-US only. Values in milliseconds. Each range covers the English and Indonesian images.

| Input | Sparse light p50 | Dense dark p50 | Worst p95 |
| --- | ---: | ---: | ---: |
| 1280 × 720 | 13.7–17.3 | 43.0–47.2 | 51.4 |
| 1920 × 1080 | 26.8–33.6 | 64.7–70.0 | 74.9 |
| 3840 × 2160 | 97.0–100.3 | 196.7–209.8 | 215.8 |

Active CPU averaged 8.11–9.37% per case. Peak working set rose 127.4 MiB. The final result in each case contained all reference sentence words. The dense fixture repeats the same sentence 15 times. Word presence does not measure transcription accuracy or native Indonesian support.

The Rust example cycles through the 12 recognized texts, adds unique document IDs and inserts 10,000 rows into a fresh in-memory SQLite FTS5 table. Build time was 55 ms and the database occupied 8,142,848 bytes. For 50 ranked queries per term returning up to 50 IDs, p95 was 5.124 ms for screenshots, 6.234 ms for tangkapan, 0.085 ms for doc9999 and 13.276 ms for shotbase.

These numbers exclude file I/O, UI rendering, idle monitoring and contention with the running agent. Before enabling background indexing, test varied screenshots, disk-backed search, idle CPU, battery use, exclusions and cancellation. Keep OCR opt-in and bound the queue to one active image initially.

See [M4.0.1 engine comparison](Comparison.md) for the paired Windows and ONNX Runtime benchmark.
