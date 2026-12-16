"""Feed signals of known strength through the real rtl_433 and compare its RSSI."""
import json
import shutil
import subprocess
import unittest

import numpy as np

from sensorfinder.receiver import decoder_args
from sensorfinder.simulator import RATE, nexus_bits, ppm


def measure(levels, noise_db=-40.0):
    rng = np.random.default_rng(1)
    env = ppm(nexus_bits(142, 2, 21.1, 44), 12, 500, 1000, 2000, 4000)
    gap = RATE * 2
    total = gap + len(levels) * (len(env) + gap)
    x = (rng.normal(size=total) + 1j * rng.normal(size=total)) * 10 ** (noise_db / 20) / np.sqrt(2)
    pos = gap
    for level in levels:
        x[pos:pos + len(env)] += env * 10 ** (level / 20) * np.exp(2j * np.pi * 12e3 / RATE * np.arange(len(env)))
        pos += len(env) + gap
    iq = np.empty(2 * total)
    iq[0::2], iq[1::2] = x.real, x.imag
    raw = np.clip(np.round(iq * 127.5 + 127.5), 0, 255).astype(np.uint8).tobytes()
    out = subprocess.run([shutil.which("rtl_433"), "-s", str(RATE), "-f", "433.92M", "-r", "cu8:-", *decoder_args()],
                         input=raw, capture_output=True).stdout
    return [json.loads(l) for l in out.splitlines() if l.startswith(b"{") and b'"model"' in l]


@unittest.skipUnless(shutil.which("rtl_433"), "rtl_433 not installed")
class LevelAccuracy(unittest.TestCase):
    def test_rssi_follows_true_level(self):
        true = [-6, -12, -18, -24, -28]
        got = measure(true)
        self.assertEqual(len(got), len(true), "every transmission should decode")
        for want, packet in zip(true, got):
            self.assertEqual(packet["temperature_C"], 21.1)
            self.assertAlmostEqual(packet["rssi"], want, delta=1.5)


if __name__ == "__main__":
    unittest.main()
