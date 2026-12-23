#!/bin/bash
# Tries the receivers' code for Linux and Windows without a receiver, on a made-up libusb: once as it is, once with the
# address sanitizer and once with the thread sanitizer. It needs clang, pkg-config and the headers of libusb-1.0.
set -euo pipefail
cd "$(dirname "$0")/.."
out="$(mktemp -d)"
trap 'rm -rf "$out"' EXIT
flags="-std=gnu17 -g -O1 -DRABBITSDR_LIBUSB -DRABBITSDR_FAKE_USB $(pkg-config --cflags libusb-1.0)"
ours="USB/rtl_usb_libusb.c USB/airspy_libusb.c USB/receivers_libusb.c Portable/CReceivers/test/fake_libusb.c Portable/CReceivers/test/receivers_test.c"
libs="-lm -lpthread"
# The clang that comes with Swift for Linux watches Swift's queues as well, so its thread sanitizer needs them.
swift="$(dirname "$(command -v "${CC:-clang}")")/../lib/swift/linux"
[ -e "$swift/libdispatch.so" ] && libs="$libs -L$swift -Wl,-rpath,$swift -ldispatch -lBlocksRuntime"
for sanitizer in none address,undefined thread; do
    echo "Sanitizer: $sanitizer"
    s=""; [ $sanitizer = none ] || s="-fsanitize=$sanitizer -fno-sanitize-recover=undefined"
    # shellcheck disable=SC2086
    "${CC:-clang}" $flags $s -w -c Vendor/airspyhf/src/iqbalancer.c -o "$out/iqbalancer.o"
    # shellcheck disable=SC2086
    "${CC:-clang}" $flags $s -Wall -Wextra -Wno-sign-compare -Wno-unused-parameter $ours "$out/iqbalancer.o" $libs -o "$out/test"
    for how in "" silent; do
        ASAN_OPTIONS="detect_leaks=${LEAKS:-0}" TSAN_OPTIONS="halt_on_error=1 suppressions=Portable/CReceivers/test/thread-sanitizer.txt" "$out/test" $how
    done
done
