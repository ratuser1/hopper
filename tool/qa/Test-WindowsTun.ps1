# Requires tool\Build-Native.ps1 -Platform Windows -StageOnly and flutter pub get.
# Relink a test-only HEV with an in-memory adapter and exercise Hopper on loopback.
[CmdletBinding()]
param()
$ErrorActionPreference = 'Stop'
$root = (Resolve-Path -LiteralPath (Join-Path $PSScriptRoot '..\..')).Path
$objects = Join-Path $root 'build\native\link.rsp'
if (!(Test-Path -LiteralPath $objects -PathType Leaf)) {
    throw 'Run .\tool\Build-Native.ps1 -Platform Windows -StageOnly first.'
}
$vswhere = Join-Path ([Environment]::GetFolderPath('ProgramFilesX86')) 'Microsoft Visual Studio\Installer\vswhere.exe'
$vs = & $vswhere -latest -products '*' -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath
$vcvars = Join-Path $vs 'VC\Auxiliary\Build\vcvars64.bat'
$qa = Join-Path $root 'build\qa\windows-tun'
New-Item -Path $qa -ItemType Directory -Force | Out-Null
$files = Get-Content -LiteralPath $objects
if (@($files -match 'hev-wintun\.o"$').Count -ne 1) { throw 'Expected a single Wintun adapter object' }
$files -notmatch 'hev-wintun\.o"$' | Set-Content -LiteralPath "$qa\memory.rsp" -Encoding Ascii

Push-Location "$root\build\hev"
try {
    $compile = 'cl.exe /nologo /c /O2 /utf-8 /MT /Isrc\misc /Fo..\qa\windows-tun\ ..\..\tool\qa\windows\memory_tun.c ..\..\windows\runner\tun.cpp /EHsc'
    $link = 'link.exe /nologo /dll /CETCOMPAT:NO /out:..\qa\windows-tun\hopper_tun_qa.dll ..\qa\windows-tun\memory_tun.obj ..\qa\windows-tun\tun.obj @..\qa\windows-tun\memory.rsp kernel32.lib ws2_32.lib iphlpapi.lib advapi32.lib shell32.lib libcmt.lib libucrt.lib libvcruntime.lib oldnames.lib'
    & cmd.exe /d /c ('call "' + $vcvars + '" && ' + $compile + ' && ' + $link)
    if ($LASTEXITCODE) { throw 'Failed to build the in-memory test adapter' }
} finally {
    Pop-Location
}

Push-Location $root
try {
    & flutter --no-version-check test --no-pub -r expanded tool/qa/windows/windows_tun_test.dart
    if ($LASTEXITCODE) { throw 'Windows tunnel test failed' }
} finally {
    Pop-Location
}
