#!/usr/bin/env bash
# Package the entire Flutter bundle so it can also run without installation.
set -euo pipefail
cd "$(dirname "$0")/.."
bundle=build/linux/x64/release/bundle
dist=build/dist
version=$(awk '/^version:/ {split($2,v,"+"); print v[1]}' pubspec.yaml)
[[ $version =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]
[[ $(dpkg --print-architecture) == amd64 ]]
for f in hopper lib/libflutter_linux_gtk.so lib/libapp.so data/icudtl.dat \
  lib/libfile_selector_linux_plugin.so lib/liburl_launcher_linux_plugin.so \
  data/flutter_assets/assets/icons/launcher{,_dark}.png; do
  test -s "$bundle/$f"
done
test -x "$bundle/hopper"
libs=$(ldd "$bundle/hopper")
if grep -q 'not found' <<< "$libs"; then
  echo "$libs" >&2
  exit 1
fi
mkdir -p "$dist"
stage=$(mktemp -d)
trap 'rm -rf -- "$stage"' EXIT
cp -a "$bundle" "$stage/Hopper"
tar -C "$stage" --owner=0 --group=0 -czf "$dist/Hopper-Linux-x64.tar.gz" Hopper

root="$stage/deb"
id=io.github.ratuser1.hopper
mkdir -p "$root"/{DEBIAN,usr/{bin,lib,share/{applications,icons/hicolor/128x128/apps}}}
mv "$stage/Hopper" "$root/usr/lib/hopper"
ln -s ../lib/hopper/hopper "$root/usr/bin/hopper"
install -m 644 assets/icons/launcher.png "$root/usr/share/icons/hicolor/128x128/apps/$id.png"
cat > "$root/usr/share/applications/$id.desktop" <<EOF
[Desktop Entry]
Type=Application
Name=Hopper
Comment=HTTP and SOCKS5 proxy client
Comment[ru]=Прокси-клиент HTTP и SOCKS5
Exec=/usr/bin/hopper
Icon=$id
StartupWMClass=$id
Terminal=false
Categories=Network;
EOF
cat > "$root/DEBIAN/control" <<EOF
Package: hopper
Version: $version
Architecture: amd64
Maintainer: Hopper <ratuser1@users.noreply.github.com>
Section: net
Priority: optional
Installed-Size: $(du -sk "$root/usr" | cut -f1)
Depends: libc6 (>= 2.34), libstdc++6, libgtk-3-0t64 | libgtk-3-0, libgl1, libsodium23
Recommends: gsettings-desktop-schemas, libayatana-appindicator3-1
Homepage: https://github.com/ratuser1/hopper
Description: Desktop HTTP and SOCKS5 proxy client
 Local proxy, chained connections, reachability checks and GNOME integration.
EOF
dpkg-deb --root-owner-group --build "$root" "$dist/Hopper-Linux-x64.deb"
test "$(dpkg-deb -f "$dist/Hopper-Linux-x64.deb" Version)" = "$version"
tar -tzf "$dist/Hopper-Linux-x64.tar.gz" > "$stage/entries"
grep -Fxq Hopper/hopper "$stage/entries"
cd "$dist"
sha256sum Hopper-Linux-x64.{deb,tar.gz} > SHA256SUMS.txt
cat SHA256SUMS.txt
