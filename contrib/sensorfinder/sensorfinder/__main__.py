from __future__ import annotations

import argparse
import os
import signal
import subprocess
import sys
import threading
import webbrowser
from pathlib import Path

from . import hardware
from .server import App, serve


def main() -> int:
    ap = argparse.ArgumentParser(prog="sensorfinder", description="Find wireless temperature sensors with a USB SDR.")
    ap.add_argument("--mode", choices=["auto", "live", "sim"], default="auto",
                    help="auto uses the receiver if it can hear the sensor bands, otherwise simulates (default)")
    ap.add_argument("--freq", type=float, nargs="+", metavar="MHZ", help="e.g. --freq 433.92, or --freq 433.92 868.3 to alternate")
    ap.add_argument("--gain", type=float, help="fixed tuner gain in dB")
    ap.add_argument("--host", default="127.0.0.1", help="use 0.0.0.0 to open the dashboard from your phone")
    ap.add_argument("--port", type=int, default=8433)
    ap.add_argument("--data", type=Path, default=Path(__file__).resolve().parent.parent / "data")
    ap.add_argument("--no-browser", action="store_true")
    ap.add_argument("--detect", action="store_true", help="print detected hardware and exit")
    a = ap.parse_args()

    info = hardware.rtl_433_info()
    devices = hardware.detect()
    print(f"rtl_433   {info['version'] or 'NOT INSTALLED (brew install rtl_433)'}"
          + (f", {info['protocols']} protocols, about {info['temperature_protocols']} for temperature/weather" if info["path"] else ""))
    for d in devices:
        print(f"Receiver  {d.product} [{d.usb_id}]  {'OK' if d.usable else 'NOT USABLE'}: {d.reason}")
    if not devices:
        print("Receiver  none found on USB")
    if a.detect:
        return 0 if any(d.usable for d in devices) else 1

    app = App(a.data)
    if a.gain:
        app.receiver.gain = min(hardware.RTL_GAINS, key=lambda g: abs(g - a.gain))
    if a.freq:
        app.receiver.freqs = [f * 1e6 for f in a.freq]
    mode = a.mode
    if mode == "auto":
        mode = "live" if app.receiver.usable() else "sim"
    try:
        server = serve(app, a.host, a.port)
    except OSError as e:
        print(f"Cannot open port {a.port}: {e.strerror}. Try --port {a.port + 1}.", file=sys.stderr)
        return 1
    app.receiver.configure(mode=mode)
    url = f"http://127.0.0.1:{a.port}/"
    print(f"Mode      {'LIVE' if mode == 'live' else 'SIMULATION (not real sensors)'}")
    print(f"Dashboard {url}   (Ctrl-C to stop)", flush=True)
    # Keep the Mac from idle-sleeping while this process is alive.
    subprocess.Popen(["caffeinate", "-i", "-w", str(os.getpid())], stderr=subprocess.DEVNULL)
    if not a.no_browser:
        threading.Timer(0.5, webbrowser.open, [url]).start()

    def stop(*_):
        raise KeyboardInterrupt

    signal.signal(signal.SIGTERM, stop)
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        pass
    finally:
        app.receiver.shutdown()
    return 0


if __name__ == "__main__":
    sys.exit(main())
