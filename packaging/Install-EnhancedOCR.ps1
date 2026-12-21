# Run as the Windows user who runs Shotbase. No administrator access needed.
[CmdletBinding()]
param()
$ErrorActionPreference='Stop'
$uv=(Get-Command uv.exe -CommandType Application -ErrorAction Stop).Source
$root=Join-Path ([Environment]::GetFolderPath('LocalApplicationData')) 'ShotbaseEnhanced\ppocr-v5-0.2.0'
$ready=Join-Path $root 'ready'
if(Test-Path $ready){throw "Enhanced OCR is already installed at $root"}
$python=Join-Path $root 'Scripts\python.exe'
if(!(Test-Path $python)){
    & $uv venv --no-config --python 3.12 --managed-python $root
    if($LASTEXITCODE){throw 'Could not create the Python 3.12 environment'}
}
& $uv pip install --no-config --python $python --require-hashes --only-binary :all: --index-url https://pypi.org/simple -r "$PSScriptRoot\enhanced.lock"
if($LASTEXITCODE){throw 'Enhanced OCR dependencies failed verification or installation'}
$models=Join-Path $root 'Lib\site-packages\rapidocr\models'
New-Item -ItemType Directory -Path $models -Force | Out-Null
$base='https://www.modelscope.cn/models/RapidAI/RapidOCR/resolve/v3.10.0/onnx/PP-OCRv5'
$files=@{
    'det/ch_PP-OCRv5_det_mobile.onnx'='4d97c44a20d30a81aad087d6a396b08f786c4635742afc391f6621f5c6ae78ae'
    'rec/latin_PP-OCRv5_rec_mobile.onnx'='b20bd37c168a570f583afbc8cd7925603890efbcdc000a59e22c269d160b5f5a'
}
$ProgressPreference='SilentlyContinue'
foreach($file in $files.Keys){
    $target=Join-Path $models (Split-Path $file -Leaf)
    if(!(Test-Path $target) -or (Get-FileHash $target -Algorithm SHA256).Hash -ne $files[$file]){
        Invoke-WebRequest -UseBasicParsing -Uri "$base/$file" -OutFile "$target.part" -TimeoutSec 180
        if((Get-FileHash "$target.part" -Algorithm SHA256).Hash -ne $files[$file]){throw "Model verification failed for $file"}
        Move-Item -LiteralPath "$target.part" -Destination $target -Force
    }
}
& $python -I -B -c "import rapidocr,cv2,onnxruntime,sys; assert sys.version_info[:2]==(3,12) and sys.maxsize>2**32"
if($LASTEXITCODE){throw 'Enhanced OCR runtime check failed'}
'0.2.0' | Set-Content $ready -Encoding ascii
"Enhanced OCR installed at $root. Quit Shotbase from the tray and reopen it."
