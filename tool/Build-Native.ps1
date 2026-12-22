# Optional rebuild of the native libraries checked in with Hopper.
[CmdletBinding()]
param(
    [ValidateSet('All', 'Android', 'Windows')]
    [string]$Platform = 'All',
    [string]$Ndk = "$env:LOCALAPPDATA\Android\Sdk\ndk\28.2.13676358",
    [ValidateRange(1, 32)][int]$Jobs = 4,
    [switch]$StageOnly
)
$ErrorActionPreference = 'Stop'
$root = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
$work = Join-Path $root 'build'
$stage = Join-Path $work 'native'
$hev = Join-Path $work 'hev'
$revision = '80e1e93dce825d94917942d7d1988a0a41982dcf'
$abis = 'arm64-v8a', 'armeabi-v7a', 'x86_64'
$originalPath = $env:Path

function Assert-HopperTool([string]$Step) {
    if ($LASTEXITCODE -ne 0) { throw "$Step failed with code $LASTEXITCODE" }
}

function Get-HopperDependency([string]$Url, [string]$File, [string]$Checksum) {
    if (!(Test-Path -LiteralPath $File)) {
        & curl.exe -fsSL --retry 2 --max-time 120 $Url -o $File
        Assert-HopperTool "Download $File"
    }
    if ((Get-FileHash -LiteralPath $File -Algorithm SHA256).Hash -ne $Checksum) {
        throw "SHA256 mismatch for $File"
    }
}

function Copy-HopperBinary([string]$Source, [string]$Relative) {
    $target = Join-Path $stage $Relative
    New-Item -ItemType Directory -Path (Split-Path $target) -Force | Out-Null
    Copy-Item -LiteralPath $Source -Destination $target -Force
    if (!$StageOnly) {
        $projectTarget = Join-Path $root $Relative
        New-Item -ItemType Directory -Path (Split-Path $projectTarget) -Force | Out-Null
        Copy-Item -LiteralPath $target -Destination $projectTarget -Force
    }
    Write-Output "$((Get-FileHash $target).Hash)  $Relative"
}

New-Item -ItemType Directory -Path $stage -Force | Out-Null
if (!(Test-Path -LiteralPath "$Ndk\ndk-build.cmd")) { throw "Missing Android NDK in $Ndk" }
if (!(Test-Path -LiteralPath $hev)) {
    & git init -q $hev
    Assert-HopperTool 'git init'
    & git -C $hev remote add origin 'https://github.com/heiher/hev-socks5-tunnel.git'
    Assert-HopperTool 'git remote'
    & git -C $hev fetch --depth 1 origin $revision
    Assert-HopperTool 'git fetch'
    & git -C $hev checkout --detach $revision
    Assert-HopperTool 'git checkout'
    & git -C $hev submodule update --init --recursive --depth 1
    Assert-HopperTool 'git submodule'
}
if ((& git -C $hev rev-parse HEAD) -ne $revision) { throw "Unexpected hev revision in $hev" }
$modules = & git -C $hev submodule status --recursive
Assert-HopperTool 'Verify submodules'
if ($modules -match '^[-+U]' -or @($modules).Count -lt 4) {
    throw 'Check the pinned hev submodules in build\hev'
}
& git -C $hev diff --quiet HEAD --ignore-submodules=untracked
Assert-HopperTool 'Verify source tree'
Push-Location $hev
try {
    if ($Platform -ne 'Windows') {
        & "$Ndk\ndk-build.cmd" NDK_PROJECT_PATH=. APP_BUILD_SCRIPT=Android.mk APP_PLATFORM=android-24 "APP_ABI=$($abis -join ' ')" APP_MODULES=hev-socks5-tunnel "-j$Jobs"
        Assert-HopperTool 'Android build'
        foreach ($abi in $abis) {
            Copy-HopperBinary "libs\$abi\libhev-socks5-tunnel.so" "android\app\src\main\jniLibs\$abi\libhev-socks5-tunnel.so"
        }
    }

    if ($Platform -ne 'Android') {
        # Use Android NDK's LLVM as an MSVC cross-compiler. Its stdatomic.h
        # targets Android, so use the matching upstream LLVM header for x64.
        $headers = Join-Path $work 'clang-headers'
        New-Item -ItemType Directory -Path $headers -Force | Out-Null
        Get-HopperDependency 'https://raw.githubusercontent.com/llvm/llvm-project/llvmorg-19.1.7/clang/lib/Headers/stdatomic.h' "$headers\stdatomic.h" '728B690F127FC85FAA32B9031E3A0019DA92F77DB92CA91B749571E45617A9EA'
        $vswhere = Join-Path ([Environment]::GetFolderPath('ProgramFilesX86')) 'Microsoft Visual Studio\Installer\vswhere.exe'
        $vs = & $vswhere -latest -products '*' -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath
        $vcvars = Join-Path $vs 'VC\Auxiliary\Build\vcvars64.bat'
        $gitRoot = Split-Path (Split-Path (Get-Command git.exe).Source)
        if (!(Test-Path "$gitRoot\usr\bin\sh.exe")) { throw 'Git for Windows is required' }
        $env:Path = "$Ndk\toolchains\llvm\prebuilt\windows-x86_64\bin;$Ndk\prebuilt\windows-x86_64\bin;$gitRoot\usr\bin;$originalPath"
        # Keep the upstream compiler flags and target-specific dllexport. The
        # final link uses MSVC directly because the NDK's linker targets ELF.
        @'
.PHONY: hopper-objects
hopper-objects: CCFLAGS+=-DENABLE_LIBRARY -Wno-dll-attribute-on-redeclaration
hopper-objects: EXPORT_SYMBOL=__declspec(dllexport)
hopper-objects: $(LDOBJS) tp-static
'@ | Set-Content -LiteralPath "$stage\objects.mk" -Encoding Ascii
        $include = $headers.Replace('\', '/')
        & cmd.exe /d /c "call `"$vcvars`" && make -j$Jobs -f Makefile -f ../native/objects.mk hopper-objects SHELL=sh `"CFLAGS=-I$include`""
        Assert-HopperTool 'Windows object build'
        New-Item -ItemType Directory -Path 'bin' -Force | Out-Null
        $objects = @(Get-ChildItem -Path build -Recurse -Filter *.o -File | Sort-Object FullName)
        $libraries = @(Get-ChildItem -Path 'third-part\*\bin\*.lib' -File | Sort-Object FullName)
        if (!$objects.Count -or $libraries.Count -ne 3) { throw 'Missing native objects' }
        ($objects + $libraries) | ForEach-Object { '"' + (Resolve-Path -Relative $_.FullName) + '"' } |
            Set-Content -LiteralPath "$stage\link.rsp" -Encoding Ascii
        & cmd.exe /d /c "call `"$vcvars`" && link.exe /nologo /dll /CETCOMPAT:NO /out:bin\hev-socks5-tunnel.dll @..\native\link.rsp kernel32.lib ws2_32.lib iphlpapi.lib advapi32.lib libcmt.lib libucrt.lib libvcruntime.lib oldnames.lib"
        Assert-HopperTool 'Windows DLL link'
        Copy-HopperBinary 'bin\hev-socks5-tunnel.dll' 'windows\native\hev-socks5-tunnel.dll'

        Get-HopperDependency 'https://www.wintun.net/builds/wintun-0.14.1.zip' "$work\wintun.zip" '07c256185d6ee3652e09fa55c0b673e2624b565e02c4b9091c79ca7d2f24ef51'
        Expand-Archive -LiteralPath "$work\wintun.zip" -DestinationPath "$work\wintun-package" -Force
        $driver = "$work\wintun-package\wintun\bin\amd64\wintun.dll"
        if ((Get-FileHash -LiteralPath $driver).Hash -ne 'E5DA8447DC2C320EDC0FC52FA01885C103DE8C118481F683643CACC3220DAFCE') {
            throw 'Unexpected Wintun DLL'
        }
        Copy-HopperBinary $driver 'windows\native\wintun.dll'
    }
} finally {
    $env:Path = $originalPath
    Pop-Location
}
