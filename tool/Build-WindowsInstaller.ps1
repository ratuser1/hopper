# Package the same files as the portable build. No system-wide build tools.
[CmdletBinding()]
param()
$ErrorActionPreference = 'Stop'
$root = (Resolve-Path -LiteralPath "$PSScriptRoot\..").Path
$dist = Join-Path $root 'build\dist'
$zip = Join-Path $dist 'Hopper-Windows-x64.zip'
$setup = Join-Path $dist 'Hopper-Windows-x64-Setup.exe'
$tools = Join-Path $root 'build\tools'
$compilerDir = Join-Path $tools 'iscc-7.1.1'
$compiler = Join-Path $compilerDir 'ISCC.exe'
if (!(Test-Path -LiteralPath $zip -PathType Leaf)) { throw 'Package Windows before building the installer.' }

if (!(Test-Path -LiteralPath $compiler -PathType Leaf)) {
    $download = Join-Path $tools 'innosetup-7.1.1-x64.exe'
    $expected = '8a5a6711c3766a6e5fb74f280ba0e3551e719ce94538d901fdbd1f8f9920b3f0'
    New-Item -ItemType Directory -Force -Path $tools | Out-Null
    if (!(Test-Path -LiteralPath $download)) {
        Invoke-WebRequest -UseBasicParsing -Uri 'https://github.com/jrsoftware/issrc/releases/download/is-7_1_1/innosetup-7.1.1-x64.exe' -OutFile $download
    }
    if ((Get-FileHash -LiteralPath $download).Hash -ne $expected) { throw 'Inno Setup checksum mismatch' }
    $arguments = @('/PORTABLE=1','/CURRENTUSER','/VERYSILENT','/SUPPRESSMSGBOXES','/NORESTART','/NOICONS',('/DIR="{0}"' -f $compilerDir))
    $process = Start-Process -FilePath $download -ArgumentList $arguments -WindowStyle Hidden -PassThru -Wait
    if ($process.ExitCode -ne 0) { throw 'Failed to prepare Inno Setup' }
}
$payload = Join-Path $tools ("payload-" + [guid]::NewGuid().ToString('N'))
Expand-Archive -LiteralPath $zip -DestinationPath $payload
$version = (Select-String -LiteralPath "$root\pubspec.yaml" -Pattern '^version:\s+([0-9]+\.[0-9]+\.[0-9]+)\+').Matches[0].Groups[1].Value
$exe = Get-Item -LiteralPath "$payload\hopper.exe"
if ($exe.VersionInfo.ProductVersion -notlike "$version+*") { throw 'Unexpected Hopper version' }
& $compiler '/Q' "/DHopperPayload=$payload" "/DHopperVersion=$version" "$root\tool\windows\Hopper.iss"
if ($LASTEXITCODE -ne 0) { throw 'Inno Setup failed' }
$hash = Get-FileHash -LiteralPath $setup
$line = "$($hash.Hash.ToLowerInvariant())  Hopper-Windows-x64-Setup.exe"
$manifest = Join-Path $dist 'SHA256SUMS.txt'
$other = @(Get-Content -LiteralPath $manifest | Where-Object { $_ -notmatch '  Hopper-Windows-x64-Setup\.exe$' })
($other + $line) | Set-Content -LiteralPath $manifest -Encoding Ascii
$line
