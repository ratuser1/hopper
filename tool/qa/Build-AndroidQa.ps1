# Build isolated QA APKs. This script does not access ADB or install anything.
[CmdletBinding()]
param(
    [string]$Sdk = "$env:LOCALAPPDATA\Android\Sdk",
    [string]$Java = "C:\Program Files\Android\Android Studio\jbr",
    [string]$Key = "$env:USERPROFILE\.android\debug.keystore"
)
$ErrorActionPreference = 'Stop'
$bt = Join-Path $Sdk 'build-tools\36.0.0'
$jar = Join-Path $Sdk 'platforms\android-36\android.jar'
$out = Join-Path (Resolve-Path "$PSScriptRoot\..\..").Path 'build\qa'
$originalJavaHome = $env:JAVA_HOME
$originalPath = $env:Path

function Invoke-HopperQaTool([string]$Tool) {
    & $Tool @args
    if ($LASTEXITCODE) { throw "$Tool failed ($LASTEXITCODE)" }
}

try {
    $env:JAVA_HOME = $Java
    $env:Path = "$Java\bin;$originalPath"
    foreach ($name in 'handover', 'client') {
        $src = Join-Path $PSScriptRoot $name
        $work = Join-Path $out "$name-build"
        $dir = New-Item -ItemType Directory -Path "$work\classes" -Force
        Push-Location -LiteralPath $work
        try {
            $sources = @((Get-ChildItem -LiteralPath $src -Filter '*.java' -File).FullName)
            Invoke-HopperQaTool "$Java\bin\javac.exe" -J-Xmx256m -encoding UTF-8 --release 11 -classpath $jar -d $dir.FullName @sources
            $classes = @((Get-ChildItem -LiteralPath $dir.FullName -File -Recurse -Filter '*.class').FullName)
            Invoke-HopperQaTool "$bt\d8.bat" --min-api 26 --lib $jar --output . @classes
            Invoke-HopperQaTool "$bt\aapt2.exe" link -I $jar --manifest "$src\AndroidManifest.xml" -o raw.apk
            Invoke-HopperQaTool "$bt\aapt.exe" add raw.apk classes.dex
            Invoke-HopperQaTool "$bt\zipalign.exe" -f 4 raw.apk aligned.apk
            Invoke-HopperQaTool "$bt\apksigner.bat" sign --ks $Key --ks-pass pass:android --ks-key-alias androiddebugkey --out "$out\$name.apk" aligned.apk
            Invoke-HopperQaTool "$bt\apksigner.bat" verify "$out\$name.apk"
            Write-Output "Built $out\$name.apk"
        } finally {
            Pop-Location
        }
    }
} finally {
    $env:JAVA_HOME = $originalJavaHome
    $env:Path = $originalPath
}
