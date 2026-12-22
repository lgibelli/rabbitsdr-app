#!/bin/bash
# Makes the two downloads for Linux from what `swift build` has built: a .deb for Debian, Ubuntu and Raspberry Pi OS, and a
# .tar.gz for all others. Run on Linux: packaging/linux/package.sh [folder for the results]
# It runs on systems whose C library is as new as here or newer, so releases are made on an old one, Ubuntu 22.04.
set -euo pipefail
cd "$(dirname "$0")/../.."
here=packaging/linux; out=${1:-build/linux}
version=$(sed -n 's/^ *MARKETING_VERSION: "\([0-9.]*\)".*/\1/p' project.yml); [ -n "$version" ]
# The Swift library goes inside, so that nobody has to install Swift.
swift build -c release --static-swift-stdlib --product rabbitsdr
bin=$(swift build -c release --static-swift-stdlib --show-bin-path); machine=$(uname -m)
case $machine in x86_64) arch=amd64 ;; aarch64) arch=arm64 ;; *) echo "no package for $machine" >&2; exit 1 ;; esac
rm -rf "$out"; root=$out/root; mkdir -p "$out"
lib=$root/usr/lib/rabbitsdr
install -D -m 755 "$bin/rabbitsdr" "$lib/rabbitsdr"; strip "$lib/rabbitsdr"
# The lists, the network and the page, which the program looks for beside itself.
found=0; for r in "$bin"/*.resources "$bin"/*.bundle; do [ -d "$r" ] && { cp -R "$r" "$lib/"; found=1; }; done; [ $found = 1 ]
mkdir -p "$root/usr/bin" && ln -s ../lib/rabbitsdr/rabbitsdr "$root/usr/bin/rabbitsdr"
install -D -m 644 $here/rabbitsdr.service "$root/usr/lib/systemd/user/rabbitsdr.service"
install -D -m 644 $here/rabbitsdr.desktop "$root/usr/share/applications/rabbitsdr.desktop"
install -D -m 644 $here/rabbitsdr.png "$root/usr/share/icons/hicolor/256x256/apps/rabbitsdr.png"
install -D -m 644 $here/60-rabbitsdr.rules "$root/usr/lib/udev/rules.d/60-rabbitsdr.rules"
for f in LICENSE NOTICE THIRD-PARTY.txt; do install -D -m 644 $f "$root/usr/share/doc/rabbitsdr/$f"; done
cp LICENSE "$root/usr/share/doc/rabbitsdr/copyright"
if ldd "$lib/rabbitsdr" | grep -i 'swift\|not found'; then echo "it still needs something that isn't there" >&2; exit 1; fi

tar -C "$root" --owner=0 --group=0 -czf "$out/rabbitsdr-$version-linux-$machine.tar.gz" usr
mkdir -p "$root/DEBIAN"
cat > "$root/DEBIAN/control" <<CONTROL
Package: rabbitsdr
Version: $version
Architecture: $arch
Maintainer: The RabbitSDR authors <https://github.com/lgibelli/rabbitsdr-app/issues>
Installed-Size: $(du -sk "$root/usr" | cut -f1)
Depends: libc6 (>= $(getconf GNU_LIBC_VERSION | cut -d" " -f2)), libstdc++6, libgcc-s1, libusb-1.0-0
Recommends: xdg-utils
Section: hamradio
Priority: optional
Homepage: https://rabbitsdr.com
Description: automatic radio scanner for Airspy HF+ and RTL-SDR
 Finds what is on the air by itself, from short wave to VHF and beyond, sorts
 it, reads digital signals and shows it all on a page in the browser.
CONTROL
cat > "$root/DEBIAN/postinst" <<'POST'
#!/bin/sh
set -e
# From now on everybody at this computer may use the receivers, without plugging them in again.
if [ "$1" = configure ] && command -v udevadm > /dev/null; then udevadm control --reload || true; udevadm trigger --subsystem-match=usb || true; fi
POST
chmod 755 "$root/DEBIAN/postinst"
dpkg-deb --root-owner-group --build "$root" "$out/rabbitsdr_${version}_$arch.deb" > /dev/null
rm -rf "$root"; ls -l "$out"
