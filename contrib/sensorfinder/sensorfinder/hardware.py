"""Detect USB SDR receivers and say honestly which frequencies they can hear."""
from __future__ import annotations

import plistlib
import re
import shutil
import subprocess
from dataclasses import asdict, dataclass, field

MHZ = 1_000_000


@dataclass(frozen=True)
class Model:
    name: str
    # Ranges (Hz) the receiver can really hear. A successful tune call proves nothing:
    # measured on an Airspy HF+ (firmware R3.0.6), tuning to 433.92 or 868.3 MHz returns
    # success but the radio stays on its previous frequency.
    ranges: tuple[tuple[float, float], ...]
    # True if the Homebrew build of rtl_433 can open it directly.
    native: bool


RTL_SDR = Model("RTL-SDR", ((24 * MHZ, 1766 * MHZ),), True)
AIRSPY_HF = Model("Airspy HF+", ((9_000, 31 * MHZ), (60 * MHZ, 260 * MHZ)), False)

KNOWN = {
    (0x0BDA, 0x2838): RTL_SDR,
    (0x0BDA, 0x2832): RTL_SDR,
    (0x03EB, 0x800C): AIRSPY_HF,
    (0x1D50, 0x60A1): Model("Airspy R2 / Mini", ((24 * MHZ, 1700 * MHZ),), False),
    (0x1D50, 0x6089): Model("HackRF One", ((1 * MHZ, 6000 * MHZ),), False),
    (0x1DF7, 0x2500): Model("SDRplay RSP1", ((10_000, 2000 * MHZ),), False),
    (0x1DF7, 0x3000): Model("SDRplay RSP1A", ((1_000, 2000 * MHZ),), False),
    (0x1DF7, 0x3010): Model("SDRplay RSP2", ((1_000, 2000 * MHZ),), False),
    (0x1DF7, 0x3020): Model("SDRplay RSPduo", ((1_000, 2000 * MHZ),), False),
}

# Gain steps of the R820T/R828D tuner used in nearly all current RTL-SDR dongles.
# 0.0 is left out on purpose: rtl_433 reads "-g 0" as automatic gain.
RTL_GAINS = [0.9, 1.4, 2.7, 3.7, 7.7, 8.7, 12.5, 14.4, 15.7, 16.6, 19.7, 20.7, 22.9, 25.4,
             28.0, 29.7, 32.8, 33.8, 36.4, 37.2, 38.6, 40.2, 42.1, 43.4, 43.9, 44.5, 48.0, 49.6]


@dataclass
class Receiver:
    name: str
    usb_id: str
    product: str
    ranges_mhz: list[list[float]]
    usable: bool
    reason: str
    model: Model = field(repr=False)

    def public(self) -> dict:
        d = asdict(self)
        d.pop("model")
        return d

    def covers(self, hz: float) -> bool:
        return any(lo <= hz <= hi for lo, hi in self.model.ranges)


def _describe(model: Model) -> tuple[bool, str]:
    covered = [f for f in (433.92, 868.3) if any(lo <= f * MHZ <= hi for lo, hi in model.ranges)]
    if not covered:
        bands = " and ".join(f"{lo / MHZ:g}–{hi / MHZ:g} MHz" if lo >= MHZ else f"{lo / 1000:g} kHz–{hi / MHZ:g} MHz"
                            for lo, hi in model.ranges)
        return False, (f"It receives {bands}. Sensors transmit at 433.92 or 868 MHz, "
                       f"so this receiver cannot hear them.")
    if not model.native:
        return False, ("It covers the sensor bands, but the Homebrew rtl_433 is built without "
                       "SoapySDR and cannot open it. An rtl_433 built with SoapySDR is needed.")
    return True, "Ready. Covers 433.92 and 868 MHz."


def parse_ioreg(blob: bytes) -> list[Receiver]:
    found = []
    for dev in plistlib.loads(blob) if blob.strip() else []:
        key = (dev.get("idVendor"), dev.get("idProduct"))
        model = KNOWN.get(key)
        if not model:
            continue
        usable, reason = _describe(model)
        found.append(Receiver(
            name=model.name,
            usb_id=f"{key[0]:04x}:{key[1]:04x}",
            product=str(dev.get("USB Product Name") or dev.get("kUSBProductString") or model.name),
            ranges_mhz=[[lo / MHZ, hi / MHZ] for lo, hi in model.ranges],
            usable=usable, reason=reason, model=model))
    return sorted(found, key=lambda r: not r.usable)


def detect() -> list[Receiver]:
    try:
        out = subprocess.run(["ioreg", "-a", "-r", "-c", "IOUSBHostDevice", "-d", "1"],
                             capture_output=True, timeout=10).stdout
        return parse_ioreg(out)
    except (OSError, subprocess.TimeoutExpired, plistlib.InvalidFileException):
        return []


def rtl_433_info() -> dict:
    path = shutil.which("rtl_433") or shutil.which("rtl_433", path="/opt/homebrew/bin:/usr/local/bin")
    if not path:
        return {"path": None, "version": None, "protocols": 0, "temperature_protocols": 0}
    ver = subprocess.run([path, "-V"], capture_output=True, text=True, timeout=10)
    text = ver.stdout + ver.stderr
    m = re.search(r"version (\S+)", text)
    protos = subprocess.run([path, "-R", "help"], capture_output=True, text=True, timeout=10)
    lines = re.findall(r"^\s*\[(\d+)\](\*?)\s+(.*)$", protos.stdout + protos.stderr, re.M)
    temp = [l for l in lines if re.search(r"temp|therm|weather|hygro", l[2], re.I)]
    return {"path": path, "version": m.group(1) if m else "?", "protocols": len(lines),
            "temperature_protocols": len(temp)}
