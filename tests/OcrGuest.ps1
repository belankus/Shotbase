$ErrorActionPreference='Stop'
if($env:USERNAME -ne 'WDAGUtilityAccount'){throw 'Windows Sandbox guest only'}
$log='C:\Results\status.log'
try{
    'Preparing OCR test' | Set-Content $log
    $languages=[Windows.Media.Ocr.OcrEngine,Windows.Foundation,ContentType=WindowsRuntime]::AvailableRecognizerLanguages
    "Windows OCR languages: $($languages.LanguageTag -join ', ')" | Add-Content $log
    Copy-Item C:\Input C:\Tests -Recurse
    New-Item -ItemType Directory C:\Tests\.runs -Force | Out-Null
    $upgrade=Test-Path C:\Tests\baseline.msi
    if(!$upgrade){
        robocopy C:\Build C:\App /E /R:1 /W:1 /NFL /NDL | Out-Null
        if($LASTEXITCODE -ge 8){throw 'Build copy failed'}
    }
    $failures=@()
    function Run-Test($name,$options){
        "RUN $name" | Add-Content $log
        $scriptName=if($name -eq 'Remove'){'RegressionUpgrade'}else{$name}
        $arguments=@('-NoProfile','-STA','-ExecutionPolicy','Bypass','-File',"C:\Tests\$scriptName.ps1")+$options
        $info=New-Object Diagnostics.ProcessStartInfo
        $info.FileName='powershell.exe'
        $info.Arguments=$arguments -join ' '
        $info.UseShellExecute=$false
        $info.CreateNoWindow=$true
        $info.RedirectStandardOutput=$true
        $info.RedirectStandardError=$true
        $worker=[Diagnostics.Process]::Start($info)
        $stdout=$worker.StandardOutput.ReadToEndAsync()
        $stderr=$worker.StandardError.ReadToEndAsync()
        if(!$worker.WaitForExit(1050000)){throw "Timeout $name"}
        $stdout.Result | Set-Content "C:\Results\$name.log"
        $stderr.Result | Set-Content "C:\Results\$name-error.log"
        if($worker.ExitCode -ne 0){$script:failures+=$name;"FAIL $name"|Add-Content $log}
        else{"PASS $name"|Add-Content $log}
    }
    if($upgrade){
        $env:SHOTBASE_RELEASE_REGRESSION='1'
        Run-Test RegressionUpgrade @()
        $install="$env:LOCALAPPDATA\Programs\Shotbase"
        if((Get-Item "$install\Shotbase.dll").VersionInfo.ProductVersion -notlike '0.4.0*'){throw 'Candidate not installed'}
        New-Item C:\App -ItemType Junction -Target $install | Out-Null
    }
    foreach($file in 'Shotbase.exe','shotbase-capture.exe','shotbase-agent.exe'){
        $hash=(Get-FileHash "C:\App\$file").Hash
        if($hash -ne (Get-FileHash "C:\Build\$file").Hash){throw "Staging mismatch $file"}
        "$file $hash" | Add-Content C:\Results\build.log
    }
    $modelDir=New-Item C:\EditorModel -ItemType Directory -Force
    Copy-Item C:\Input\model.exe "$modelDir\model.exe"
    $info=[Diagnostics.ProcessStartInfo]::new("$modelDir\model.exe",'--test-editor-model')
    $info.UseShellExecute=$false
    $info.WorkingDirectory=$modelDir.FullName
    $probe=[Diagnostics.Process]::Start($info)
    if(!$probe.WaitForExit(60000)){throw 'Editor model timeout'}
    "Editor model exit $($probe.ExitCode)" | Add-Content $log
    Copy-Item "$modelDir\editor-*" C:\Results
    if($probe.ExitCode -eq 0 -and (Test-Path C:\Results\editor-model.log)){'PASS Model'|Add-Content $log}else{$failures+='Model';'FAIL Model'|Add-Content $log}
    Run-Test AnnotationsGuest @()
    $legacy=Test-Path C:\Tests\legacy.only
    if(!$legacy){
    $mode=@()
    if(!$languages.Count){
        'Windows OCR language missing. Checking error handling, not native recognition.' | Add-Content $log
        $mode=@('-NoLanguage')
    }
    Run-Test OcrAgent (@('-Agent','C:\App\shotbase-agent.exe')+$mode)
    Run-Test M43 (@('-BuildFolder','C:\App')+$mode)
    Run-Test M44 (@('-BuildFolder','C:\App','-TestClipboard')+$mode)
    if($languages.Count){Run-Test M45 @('-BuildFolder','C:\App')}
    elseif(!(Test-Path C:\Env\pyvenv.cfg)){throw 'No OCR language. Use -Enhanced to test text extraction via PaddleOCR.'}
    if(Test-Path C:\Env\pyvenv.cfg){
        'Preparing Enhanced OCR' | Add-Content $log
        robocopy C:\PythonSource C:\Python /E /R:1 /W:1 /NFL /NDL /MT:8 /XD __pycache__ | Out-Null
        if($LASTEXITCODE -ge 8){throw 'Python copy failed'}
        if(Test-Path C:\Tests\VC){Copy-Item C:\Tests\VC\*.dll C:\Python -Force}
        & C:\Python\python.exe -I -m venv --without-pip C:\artifacts\ocr-env
        if($LASTEXITCODE){throw 'Could not create guest Python environment'}
        robocopy C:\Env\Lib C:\artifacts\ocr-env\Lib /E /R:1 /W:1 /NFL /NDL /MT:8 /XD __pycache__ | Out-Null
        if($LASTEXITCODE -ge 8){throw 'OCR environment copy failed'}
        $env:Path="C:\Python;"+$env:Path
        & cmd.exe /d /c 'C:\artifacts\ocr-env\Scripts\python.exe -I -B -c "import rapidocr,onnxruntime;print(onnxruntime.__version__)" > C:\Results\runtime.log 2>&1'
        $env:SHOTBASE_PRIVATE_TEST_CLIPBOARD='1'
        Run-Test M46 @('-BuildFolder','C:\App','-DirectEnhanced','-TestClipboard')
        if(!$languages.Count){Run-Test M45 @('-BuildFolder','C:\App','-Enhanced')}
    }
    }
    if($upgrade -or $legacy){
        $env:SHOTBASE_RELEASE_REGRESSION='1'
        foreach($name in 'QuickStart','M11','M12','M14','M31','M32','M35','M36'){
            $opts=@('-BuildFolder','C:\App')
            if($name -eq 'M32'){$opts+='-TestClipboard'}
            Run-Test $name $opts
        }
        Copy-Item C:\App\shotbase-agent.exe C:\G1\AppC
        if($legacy){$env:SHOTBASE_CHECK_SHARE='1'}
        Run-Test LibraryTest @()
        if($upgrade){Run-Test Remove @('-Phase','Remove')}
    }
    if($failures.Count){throw "Failed tests $failures"}
    'COMPLETE' | Add-Content $log
}catch{"ERROR $_" | Add-Content $log}
finally{shutdown.exe /s /t 0}
