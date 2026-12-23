# Package the signed Flutter release APK and the complete portable Windows app.
[CmdletBinding()]
param(
    [string]$WindowsRelease,
    [ValidateSet('All', 'Windows', 'Android')]
    [string]$Platform = 'All'
)
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.IO.Compression
Add-Type -AssemblyName System.IO.Compression.FileSystem
$root = (Resolve-Path -LiteralPath (Join-Path $PSScriptRoot '..')).Path
$release = if ($WindowsRelease) {
    (Resolve-Path -LiteralPath $WindowsRelease).Path
} else {
    Join-Path $root 'build\windows\x64\runner\Release'
}
$apk = Join-Path $root 'build/app/outputs/flutter-apk/app-release.apk'
$dist = Join-Path $root 'build/dist'
$version = (Select-String -LiteralPath "$root/pubspec.yaml" -Pattern '^version:\s+([^\s]+)').Matches[0].Groups[1].Value

function Test-WindowsRelease {
    $required = @(
        'hopper.exe', 'hev-socks5-tunnel.dll', 'wintun.dll', 'flutter_windows.dll',
        'msvcp140.dll', 'vcruntime140.dll', 'vcruntime140_1.dll',
        'file_selector_windows_plugin.dll', 'url_launcher_windows_plugin.dll',
        'data\app.so', 'data\icudtl.dat', 'data\flutter_assets\AssetManifest.bin',
        'data\licenses\hev-socks5-tunnel.txt', 'data\licenses\wintun.txt'
    )
    foreach ($item in $required) {
        if (!(Test-Path -LiteralPath (Join-Path $release $item) -PathType Leaf)) {
            throw "Missing Windows release file: $item. Run flutter build windows --release."
        }
    }
    if ((Get-Item -LiteralPath "$release\hopper.exe").VersionInfo.ProductVersion -ne $version) {
        throw "Rebuild Windows for Hopper $version."
    }
    foreach ($dll in 'hev-socks5-tunnel.dll', 'wintun.dll') {
        if ((Get-FileHash -LiteralPath "$release\$dll").Hash -ne
            (Get-FileHash -LiteralPath "$root\windows\native\$dll").Hash) {
            throw "Unexpected Windows library: $dll"
        }
    }
}

function Test-AndroidRelease {
    if (!(Test-Path -LiteralPath $apk -PathType Leaf)) {
        throw 'Run flutter build apk --release before packaging.'
    }
    $gradle = Join-Path $root 'build/app/outputs/apk/release'
    $metadata = Get-Content -LiteralPath "$gradle/output-metadata.json" -Raw | ConvertFrom-Json
    $package = $metadata.elements | Where-Object { $_.outputFile -eq 'app-release.apk' }
    if ($metadata.applicationId -ne 'io.github.ratuser1.hopper' -or
        "$($package.versionName)+$($package.versionCode)" -ne $version -or
        (Get-FileHash -LiteralPath $apk).Hash -ne (Get-FileHash -LiteralPath "$gradle/app-release.apk").Hash) {
        throw "Rebuild the universal release APK for Hopper $version."
    }
    $android = [IO.Compression.ZipFile]::OpenRead($apk)
    try {
        foreach ($abi in 'arm64-v8a', 'armeabi-v7a', 'x86_64') {
            foreach ($lib in 'libapp.so', 'libflutter.so', 'libhev-socks5-tunnel.so') {
                if (!$android.GetEntry("lib/$abi/$lib")) { throw "Missing APK library: $abi/$lib" }
            }
        }
    } finally {
        $android.Dispose()
    }
}

function Write-WindowsArchive {
    $temp = Join-Path $dist ([IO.Path]::GetRandomFileName())
    try {
        $archive = [IO.Compression.ZipFile]::Open($temp, [IO.Compression.ZipArchiveMode]::Create)
        try {
            $files = Get-ChildItem -LiteralPath $release -File -Recurse | Sort-Object FullName
            foreach ($file in $files) {
                $relative = $file.FullName.Substring($release.Length + 1).Replace('\', '/')
                if ($relative -notmatch '^(hopper\.exe|[^/]+\.dll|native_assets\.json|data/.+)$') { continue }
                [IO.Compression.ZipFileExtensions]::CreateEntryFromFile(
                    $archive, $file.FullName, $relative, [IO.Compression.CompressionLevel]::Optimal
                ) | Out-Null
            }
        } finally {
            $archive.Dispose()
        }
        [IO.File]::Copy($temp, $zip, $true)
    } finally {
        if (Test-Path -LiteralPath $temp -PathType Leaf) { Remove-Item -LiteralPath $temp }
    }
}

# A local release checks both packages before replacing either. CI builds each
# platform on its own runner, so only include files produced by this invocation.
if ($Platform -ne 'Android') { Test-WindowsRelease }
if ($Platform -ne 'Windows') { Test-AndroidRelease }
New-Item -ItemType Directory -Force -Path $dist | Out-Null
$outputs = @()
if ($Platform -ne 'Windows') {
    $target = Join-Path $dist 'Hopper-Android.apk'
    [IO.File]::Copy($apk, $target, $true)
    $outputs += $target
}
if ($Platform -ne 'Android') {
    $zip = Join-Path $dist 'Hopper-Windows-x64.zip'
    Write-WindowsArchive
    $outputs += $zip
}
$hashes = foreach ($file in $outputs) {
    $hash = Get-FileHash -Algorithm SHA256 -LiteralPath $file
    "$($hash.Hash.ToLowerInvariant())  $([IO.Path]::GetFileName($file))"
}
$hashes | Set-Content -LiteralPath "$dist/SHA256SUMS.txt" -Encoding Ascii
"Hopper $version in $dist"
$hashes
