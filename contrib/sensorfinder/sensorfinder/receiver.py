"""Runs rtl_433 (live or fed by the simulator) and turns its output into callbacks."""
from __future__ import annotations

import json
import re
import subprocess
import sys
import threading
import time
from collections import deque
from pathlib import Path

from . import hardware

SIM_LOCATION_FILE = "sim-location.txt"


def decoder_args() -> list[str]:
    return [
        "-C", "si", "-F", "json", "-F", "log",
        "-M", "level", "-M", "protocol", "-M", "noise:5",
        # Without autolevel rtl_433 ignores signals below -12.1 dB and reports anything
        # near that floor as exactly -12.1 dB, which would make RSSI useless for locating.
        "-Y", "autolevel",
        # The default 8-bit level estimator uses coarse integer maths and is several dB off
        # below about -24 dB. tests/test_level_accuracy.py checks this one against known levels.
        "-Y", "magest",
    ]


def sample_rate(freqs: list[float]) -> int:
    # 868 MHz sensors are usually wide FSK; rtl_433 recommends about 1 MS/s there.
    return 1_024_000 if any(f > 800e6 for f in freqs) else 250_000


class ReceiverManager:
    """Owns at most one rtl_433 process. All public methods are thread safe."""

    RETRY_SECONDS = 5

    def __init__(self, data_dir: Path, on_packet, on_status):
        self.data_dir = data_dir
        self.on_packet = on_packet
        self.on_status = on_status
        self.lock = threading.RLock()
        self.rtl433 = hardware.rtl_433_info()
        self.devices = hardware.detect()
        self.mode = "stopped"      # what was asked for: stopped | live | sim
        self.running = False
        self.error = ""
        self.freqs = [433_920_000.0]
        self.gain: float | None = 28.0   # None = automatic
        self.noise: float | None = None
        self.noise_ts: float | None = None
        self.started: float | None = None
        self.log: deque[str] = deque(maxlen=40)
        self._procs: list[subprocess.Popen] = []
        self._generation = 0
        threading.Thread(target=self._watch_usb, daemon=True).start()

    # ---- state ----------------------------------------------------------------
    def status(self) -> dict:
        with self.lock:
            return {
                "mode": self.mode, "running": self.running, "error": self.error,
                "frequencies_mhz": [f / 1e6 for f in self.freqs], "gain": self.gain,
                "gains": hardware.RTL_GAINS, "noise": self.noise, "noise_ts": self.noise_ts,
                "started": self.started, "rtl_433": self.rtl433,
                "devices": [d.public() for d in self.devices],
                "live_available": self.usable() is not None,
            }

    def usable(self) -> hardware.Receiver | None:
        return next((d for d in self.devices if d.usable), None)

    # ---- control --------------------------------------------------------------
    def configure(self, mode=None, freqs=None, gain="keep") -> None:
        with self.lock:
            if freqs:
                self.freqs = freqs
            if gain != "keep":
                self.gain = gain
            if mode:
                self.mode = mode
            self._restart()
        self.on_status()

    def set_sim_location(self, name: str | None) -> None:
        (self.data_dir / SIM_LOCATION_FILE).write_text(name or "", encoding="utf-8")

    def shutdown(self) -> None:
        with self.lock:
            self.mode = "stopped"
            self._stop()

    # ---- process handling -------------------------------------------------------
    def _stop(self) -> None:
        self._generation += 1
        procs, self._procs = self._procs, []
        for p in procs:
            p.terminate()
        for p in procs:
            try:
                p.wait(3)
            except subprocess.TimeoutExpired:
                p.kill()
                p.wait()
        self.running = False
        self.noise = self.noise_ts = self.started = None

    def _restart(self) -> None:
        self._stop()
        self.error = ""
        if self.mode == "stopped":
            return
        exe = self.rtl433["path"]
        if not exe:
            self.error = "rtl_433 is not installed. Run: brew install rtl_433"
            return
        rate = sample_rate(self.freqs)
        feeder = None
        if self.mode == "sim":
            cmd = [sys.executable, "-m", "sensorfinder.simulator",
                   "--gain", str(self.gain if self.gain is not None else 28.0),
                   "--location-file", str(self.data_dir / SIM_LOCATION_FILE)]
            feeder = subprocess.Popen(cmd, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL,
                                      cwd=Path(__file__).resolve().parent.parent)
            args = ["-s", "250000", "-f", str(int(self.freqs[0])), "-r", "cu8:-"]
        else:
            dev = self.usable()
            if not dev:
                self.error = self._no_hardware_message()
                return
            outside = [f for f in self.freqs if not dev.covers(f)]
            if outside:
                self.error = f"{dev.name} cannot receive {outside[0] / 1e6:g} MHz."
                return
            args = ["-d", "0", "-s", str(rate)]
            for f in self.freqs:
                args += ["-f", str(int(f))]
            if len(self.freqs) > 1:
                args += ["-H", "90"]
            if self.gain is not None:
                args += ["-g", str(self.gain)]
        proc = subprocess.Popen([exe, *args, *decoder_args()],
                                stdin=feeder.stdout if feeder else subprocess.DEVNULL,
                                stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True, errors="replace")
        if feeder:
            feeder.stdout.close()  # the decoder holds the only read end now
        self._procs = [p for p in (proc, feeder) if p]
        self.running = True
        self.started = time.time()
        self.log.clear()
        gen = self._generation
        threading.Thread(target=self._read_packets, args=(proc, gen), daemon=True).start()
        threading.Thread(target=self._read_log, args=(proc, gen), daemon=True).start()

    def _no_hardware_message(self) -> str:
        if not self.devices:
            return "No SDR receiver found on USB. Plug in an RTL-SDR dongle."
        d = self.devices[0]
        return f"{d.product} can't be used. {d.reason}"

    def _read_packets(self, proc, gen) -> None:
        with proc.stdout:
            for line in proc.stdout:
                if gen != self._generation:
                    return
                if not line.startswith("{"):
                    continue
                try:
                    msg = json.loads(line)
                except json.JSONDecodeError:
                    continue
                # A restart during JSON decoding invalidates this packet. Keep the
                # generation, gain, source and listening start consistent through delivery.
                with self.lock:
                    if gen != self._generation:
                        return
                    if "model" in msg:
                        if self.mode == "sim" and isinstance(msg.get("noise"), (int, float)):
                            # rtl_433 prints periodic noise reports only for live receivers.
                            self.noise, self.noise_ts = msg["noise"], time.time()
                        self.on_packet(msg, self.mode, self.gain)
        proc.wait()
        with self.lock:
            if gen != self._generation:
                return  # stopped on purpose
            self._stop()
            tail = [l for l in self.log if "noise level" not in l][-3:]
            self.error = "The receiver stopped. " + (" ".join(tail) or f"rtl_433 exited with code {proc.returncode}.")
            retry_gen = self._generation
        self.on_status()
        time.sleep(self.RETRY_SECONDS)
        with self.lock:
            if retry_gen == self._generation and self.mode != "stopped":
                keep = self.error
                self._restart()
                self.error = self.error or ("" if self.running else keep)
        self.on_status()

    def _read_log(self, proc, gen) -> None:
        with proc.stderr:
            for line in proc.stderr:
                with self.lock:
                    if gen != self._generation:
                        return
                    line = line.strip()
                    if not line:
                        continue
                    self.log.append(line)
                    m = re.search(r"estimated noise (-?[\d.]+) ?dB", line)
                    if m:
                        self.noise, self.noise_ts = float(m.group(1)), time.time()
                        self.on_status()

    def _watch_usb(self) -> None:
        while True:
            time.sleep(4)
            found = hardware.detect()
            if [d.public() for d in found] != [d.public() for d in self.devices]:
                with self.lock:
                    self.devices = found
                    if self.mode == "live" and not self.running and self.usable():
                        self._restart()
                self.on_status()
