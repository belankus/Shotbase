# Shotbase third-party components

Shotbase is MIT licensed. See LICENSE for the application terms. Rust-notices.txt contains Rust dependencies and their supplied licenses. Runtime-notices.txt collects the license and notice files available in restored .NET, Windows App SDK and related NuGet packages, including Windows ML components. Windows OCR uses the Windows installation.

## Optional Enhanced OCR

Install-EnhancedOCR.ps1 is a separate opt-in downloader. The MSI and ZIP include the installer and hash lock, without Python wheels or model weights. The installer uses the user's uv installation to fetch managed CPython 3.12 and install the packages listed in enhanced.lock from PyPI. See the managed interpreter's LICENSE and the installed Lib/site-packages/*.dist-info directories for license files, attribution and metadata. These include RapidOCR 3.10.1 (Apache-2.0), ONNX Runtime 1.32.0 (MIT), OpenCV Python headless, NumPy, Pillow and their dependencies.

The PP-OCRv5 Mobile detector and Latin recognizer are derived from PaddleOCR by the PaddlePaddle authors. RapidAI converted them to ONNX. Shotbase downloads the unmodified RapidAI conversions from the RapidAI/RapidOCR v3.10.0 model registry on ModelScope. The model license is Apache-2.0. Both the installer and recognition worker check the following SHA-256 digests.

- ch_PP-OCRv5_det_mobile.onnx — 4d97c44a20d30a81aad087d6a396b08f786c4635742afc391f6621f5c6ae78ae
- latin_PP-OCRv5_rec_mobile.onnx — b20bd37c168a570f583afbc8cd7925603890efbcdc000a59e22c269d160b5f5a

See [model attribution and conversion details](https://rapidai.github.io/RapidOCRDocs/latest/en/model_licenses/), the [detector](https://huggingface.co/PaddlePaddle/PP-OCRv5_mobile_det), [Latin recognizer](https://huggingface.co/PaddlePaddle/latin_PP-OCRv5_mobile_rec) and [Apache License 2.0](https://www.apache.org/licenses/LICENSE-2.0).
