"""Local HTTP server: static dashboard, small JSON API and a server-sent event stream."""
from __future__ import annotations

import ipaddress
import json
import queue
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from urllib.parse import parse_qs, urlsplit

from . import hardware
from .receiver import ReceiverManager
from .tracker import Tracker

STATIC = Path(__file__).parent / "static"
FILES = {"/": ("index.html", "text/html"), "/app.js": ("app.js", "text/javascript"),
         "/style.css": ("style.css", "text/css")}
DEFAULTS = {"targets": [0, 21], "tolerance": 2, "gain": 28.0, "frequencies_mhz": [433.92]}


class BadRequest(Exception):
    pass


class App:
    def __init__(self, data_dir: Path):
        data_dir.mkdir(parents=True, exist_ok=True)
        self.settings_path = data_dir / "settings.json"
        self.settings = dict(DEFAULTS)
        try:
            self.settings.update(json.loads(self.settings_path.read_text()))
        except (OSError, ValueError):
            pass
        # Simulated packets live in their own file, emptied at each launch, so they
        # can never be mistaken for real measurements.
        for suffix in ("", "-wal", "-shm"):
            (data_dir / f"simulation.sqlite{suffix}").unlink(missing_ok=True)
        self.trackers = {"live": Tracker(data_dir / "live.sqlite"), "sim": Tracker(data_dir / "simulation.sqlite")}
        self.location: str | None = None
        self.clients: set[queue.Queue] = set()
        self.clients_lock = threading.Lock()
        self.receiver = ReceiverManager(data_dir, self.on_packet, self.on_status)
        self.receiver.set_sim_location(None)
        self.receiver.gain = self.settings["gain"]
        self.receiver.freqs = [f * 1e6 for f in self.settings["frequencies_mhz"]]

    # ---- events ---------------------------------------------------------------
    def broadcast(self, kind: str, data) -> None:
        text = f"event: {kind}\ndata: {json.dumps(data)}\n\n".encode()
        with self.clients_lock:
            for q in list(self.clients):
                try:
                    q.put_nowait(text)
                except queue.Full:
                    self.clients.discard(q)  # stalled browser; it reconnects and reloads the state

    def on_packet(self, msg: dict, mode: str, gain) -> None:
        tracker = self.trackers.get(mode)
        if tracker:
            point, summary = tracker.add(msg, gain, self.location, self.receiver.started or time.time())
            self.broadcast("packet", {"source": mode, "point": point, "sensor": summary,
                                      "related": tracker.related(summary["key"])})

    def on_status(self) -> None:
        self.broadcast("status", self.receiver.status())

    # ---- state ----------------------------------------------------------------
    @property
    def tracker(self) -> Tracker:
        return self.trackers["sim" if self.receiver.mode == "sim" else "live"]

    def state(self) -> dict:
        return {"now": time.time(), "status": self.receiver.status(),
                "targets": self.settings["targets"], "tolerance": self.settings["tolerance"],
                "location": self.location, "locations": self.tracker.location_names(),
                "sensors": self.tracker.summaries()}

    def save(self, **changes) -> None:
        self.settings.update(changes)
        self.settings_path.write_text(json.dumps(self.settings, indent=2))

    # ---- actions --------------------------------------------------------------
    def post(self, path: str, body: dict) -> dict:
        if path == "/api/receiver":
            kw = {}
            if "mode" in body:
                if body["mode"] not in ("live", "sim", "stopped"):
                    raise BadRequest("mode must be live, sim or stopped")
                kw["mode"] = body["mode"]
                self.location = None
                self.receiver.set_sim_location(None)
            if "gain" in body:
                g = body["gain"]
                if g is not None:
                    if not isinstance(g, (int, float)) or not 0 < g <= 50:
                        raise BadRequest("Gain must be between 0.9 and 49.6 dB, or automatic.")
                    g = min(hardware.RTL_GAINS, key=lambda x: abs(x - g))
                kw["gain"] = g
                self.save(gain=g)
            if "frequencies_mhz" in body:
                f = body["frequencies_mhz"]
                if not isinstance(f, list) or not 1 <= len(f) <= 4 or not all(
                        isinstance(x, (int, float)) and 24 <= x <= 1766 for x in f):
                    raise BadRequest("Frequency must be between 24 and 1766 MHz.")
                kw["freqs"] = [x * 1e6 for x in f]
                self.save(frequencies_mhz=f)
            self.receiver.configure(**kw)
        elif path == "/api/location":
            name = body.get("name")
            if name is not None:
                name = str(name).strip()[:40] or None
            self.location = name
            self.receiver.set_sim_location(name)
            self.broadcast("location", {"location": name})
        elif path == "/api/location/clear":
            self.tracker.clear_location(str(body.get("sensor")), str(body.get("name")))
        elif path == "/api/targets":
            t, tol = body.get("targets"), body.get("tolerance")
            ok = (isinstance(t, list) and 1 <= len(t) <= 2
                  and all(isinstance(x, (int, float)) and -60 <= x <= 80 for x in t)
                  and isinstance(tol, (int, float)) and 0 < tol <= 20)
            if not ok:
                raise BadRequest("Temperatures must be between -60 and 80 °C, tolerance up to 20 °C.")
            self.save(targets=t, tolerance=tol)
        else:
            raise KeyError(path)
        return self.state()


def local_name(host: str) -> bool:
    """Accept only addresses a web page elsewhere cannot point at us by DNS tricks."""
    name = urlsplit(f"//{host}").hostname or ""
    if name == "localhost" or name.endswith(".local"):
        return True
    try:
        ipaddress.ip_address(name)
        return True
    except ValueError:
        return False


def make_handler(app: App):
    class Handler(BaseHTTPRequestHandler):
        protocol_version = "HTTP/1.1"

        def log_message(self, *args):
            pass

        def _send(self, body: bytes, ctype: str, code=200, extra=()):
            self.send_response(code)
            self.send_header("Content-Type", f"{ctype}; charset=utf-8")
            self.send_header("Content-Length", str(len(body)))
            self.send_header("Cache-Control", "no-store")
            self.send_header("Content-Security-Policy", "default-src 'self'; img-src 'self' data:; style-src 'self' 'unsafe-inline'")
            for k, v in extra:
                self.send_header(k, v)
            self.end_headers()
            self.wfile.write(body)

        def _json(self, data, code=200):
            self._send(json.dumps(data).encode(), "application/json", code)

        def _allowed(self) -> bool:
            host = self.headers.get("Host", "")
            origin = self.headers.get("Origin")
            if local_name(host) and (not origin or urlsplit(origin).netloc == host):
                return True
            self._json({"error": "This server only answers local requests."}, 403)
            return False

        def do_GET(self):
            if not self._allowed():
                return
            url = urlsplit(self.path)
            q = {k: v[0] for k, v in parse_qs(url.query).items()}
            if url.path in FILES:
                name, ctype = FILES[url.path]
                self._send((STATIC / name).read_bytes(), ctype)
            elif url.path == "/api/state":
                self._json(app.state())
            elif url.path == "/api/sensor":
                key = q.get("key", "")
                self._json({"key": key, "points": app.tracker.history(key), "locations": app.tracker.locations(key)})
            elif url.path == "/api/export.csv":
                name = "simulated-packets.csv" if app.receiver.mode == "sim" else "packets.csv"
                self._send(app.tracker.csv().encode(), "text/csv",
                           extra=[("Content-Disposition", f'attachment; filename="{name}"')])
            elif url.path == "/events":
                self._events()
            else:
                self._json({"error": "Not found"}, 404)

        def do_POST(self):
            if not self._allowed():
                return
            # read(-1) would read until the sender stops, past any cap, so the length is checked
            # first. The body of a refused request stays unread: close rather than parse it as
            # the next request.
            try:
                length = int(self.headers.get("Content-Length", ""))
            except ValueError:
                self.close_connection = True
                return self._json({"error": "Send a Content-Length."}, 411)
            if not 0 <= length <= 10_000:
                self.close_connection = True
                return self._json({"error": "Requests are limited to 10,000 bytes."}, 413)
            raw = self.rfile.read(length)
            if "application/json" not in self.headers.get("Content-Type", ""):
                return self._json({"error": "Send JSON."}, 415)
            try:
                body = json.loads(raw)
                if not isinstance(body, dict):
                    raise BadRequest("Send a JSON object.")
                self._json(app.post(urlsplit(self.path).path, body))
            except (BadRequest, json.JSONDecodeError) as e:
                self._json({"error": str(e)}, 400)
            except KeyError:
                self._json({"error": "Not found"}, 404)

        def _events(self):
            q: queue.Queue = queue.Queue(maxsize=500)
            self.send_response(200)
            self.send_header("Content-Type", "text/event-stream")
            self.send_header("Cache-Control", "no-store")
            self.send_header("Connection", "close")
            self.end_headers()
            with app.clients_lock:
                app.clients.add(q)
            try:
                self.wfile.write(f"event: status\ndata: {json.dumps(app.receiver.status())}\n\n".encode())
                while q in app.clients:
                    try:
                        self.wfile.write(q.get(timeout=10))
                    except queue.Empty:
                        self.wfile.write(b": still here\n\n")
                    self.wfile.flush()
            except OSError:
                pass
            finally:
                with app.clients_lock:
                    app.clients.discard(q)
                self.close_connection = True

    return Handler


class Server(ThreadingHTTPServer):
    daemon_threads = True
    allow_reuse_address = True


def serve(app: App, host: str, port: int) -> Server:
    return Server((host, port), make_handler(app))
