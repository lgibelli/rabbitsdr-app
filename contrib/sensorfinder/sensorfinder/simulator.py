"""Simulated radio: writes real OOK sensor transmissions as 8-bit IQ to stdout.

This does not make up RSSI numbers. It produces the sample stream an RTL-SDR would
deliver, and the normal rtl_433 decoder measures RSSI, SNR and noise from it, so the
simulation exercises the same path as live reception.
"""
from __future__ import annotations

import argparse
import math
import os
import sys
import time
import zlib
from dataclasses import dataclass

import numpy as np

RATE = 250_000
US = RATE / 1e6  # samples per microsecond


def nexus_bits(ident: int, channel: int, temp_c: float, humidity: int) -> str:
    t = round(temp_c * 10) & 0xFFF
    return f"{ident:08b}10{channel - 1:02b}{t:012b}1111{humidity:08b}"


def prologue_bits(ident: int, channel: int, temp_c: float, humidity: int | None) -> str:
    t = round(temp_c * 10) & 0xFFF
    return f"1001{ident:08b}10{channel - 1:02b}{t:012b}{0xCC if humidity is None else humidity:08b}"


def ppm(bits: str, repeats: int, pulse: int, gap0: int, gap1: int, sync: int) -> np.ndarray:
    """On/off envelope: fixed pulse, the length of the following gap carries the bit."""
    on = np.ones(int(pulse * US), np.float32)
    gaps = {"0": np.zeros(int(gap0 * US), np.float32), "1": np.zeros(int(gap1 * US), np.float32)}
    sync_gap = np.zeros(int(sync * US), np.float32)
    frame = [on, sync_gap]
    for b in bits:
        frame += [on, gaps[b]]
    return np.concatenate(frame * repeats + [on, sync_gap])


@dataclass
class SimSensor:
    kind: str
    ident: int
    channel: int
    temp: float
    humidity: int | None
    interval: float
    level: float   # dBFS at 28 dB gain, no location selected
    offset_hz: float

    def envelope(self, t: float) -> np.ndarray:
        temp = self.temp + 0.3 * math.sin(t / 240)
        if self.kind == "nexus":
            return ppm(nexus_bits(self.ident, self.channel, temp, self.humidity or 0), 12, 500, 1000, 2000, 4000)
        return ppm(prologue_bits(self.ident, self.channel, temp, self.humidity), 7, 500, 2000, 4000, 9000)


SENSORS = [
    SimSensor("prologue", 87, 1, 0.2, 86, 17, -17, 9_000),
    SimSensor("nexus", 142, 2, 21.1, 44, 23, -13, -14_000),
    SimSensor("nexus", 201, 1, 6.8, 71, 29, -24, 21_000),
    SimSensor("prologue", 33, 3, -18.4, None, 37, -21, -30_000),
]


def path_offset(sensor: SimSensor, location: str, t: float) -> float:
    """Level change in dB. Fixed per location label; slow wandering when none is set."""
    if location:
        h = zlib.crc32(f"{sensor.kind}{sensor.ident}:{location.lower()}".encode())
        return -12 + (h % 240) / 10
    return 8 * math.sin(t / 45 + sensor.ident)


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("--gain", type=float, default=28.0)
    ap.add_argument("--location-file", default="")
    ap.add_argument("--fast", type=float, default=0, help="write this many seconds without pacing, then exit")
    a = ap.parse_args()

    rng = np.random.default_rng()
    gain_db = a.gain - 28.0
    # Receiver noise rises with gain, the converter's own noise does not.
    noise = math.hypot(10 ** ((-46 + gain_db) / 20), 10 ** (-43 / 20))
    pool = (rng.normal(size=RATE * 4) + 1j * rng.normal(size=RATE * 4)).astype(np.complex64) * noise / math.sqrt(2)

    n = RATE // 10
    due = [1.0 + i * 1.6 for i in range(len(SENSORS))]
    active: list[list] = []  # [samples, position]
    out = sys.stdout.buffer
    start, pos = time.monotonic(), 0
    while True:
        t = pos / RATE
        location = ""
        if a.location_file and os.path.exists(a.location_file):
            with open(a.location_file, encoding="utf-8") as f:
                location = f.read().strip()
        for i, s in enumerate(SENSORS):
            if t >= due[i]:
                level = s.level + gain_db + path_offset(s, location, t) + rng.normal(0, 1.2)
                env = s.envelope(t)
                carrier = np.exp(2j * np.pi * s.offset_hz / RATE * np.arange(len(env)))
                active.append([(env * carrier * 10 ** (level / 20)).astype(np.complex64), 0])
                due[i] = t + s.interval + rng.normal(0, 0.05)
        k = int(rng.integers(0, len(pool) - n))
        x = pool[k:k + n].copy()
        for item in active:
            part = item[0][item[1]:item[1] + n]
            x[:len(part)] += part
            item[1] += n
        active = [i for i in active if i[1] < len(i[0])]
        iq = np.empty(2 * n, np.float32)
        iq[0::2], iq[1::2] = x.real, x.imag
        try:
            out.write(np.clip(np.round(iq * 127.5 + 127.5), 0, 255).astype(np.uint8).tobytes())
            out.flush()
        except BrokenPipeError:
            os._exit(0)
        pos += n
        if a.fast:
            if pos / RATE >= a.fast:
                return
        else:
            time.sleep(max(0, start + pos / RATE - time.monotonic()))


if __name__ == "__main__":
    main()
