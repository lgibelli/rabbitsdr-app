"""Per-sensor bookkeeping and SQLite storage of every decoded packet."""
from __future__ import annotations

import csv
import io
import json
import sqlite3
import statistics
import threading
import time
from collections import Counter, deque
from dataclasses import dataclass, field
from pathlib import Path

SAME_TRANSMISSION = 1.5   # seconds; repeats inside one burst are one transmission
KEEP_IN_MEMORY = 1000     # packets per sensor

SCHEMA = """
CREATE TABLE IF NOT EXISTS packets (
  id INTEGER PRIMARY KEY, ts REAL NOT NULL, sensor TEXT NOT NULL,
  model TEXT, protocol INTEGER, sensor_id TEXT, channel TEXT,
  temperature_c REAL, humidity REAL, battery_ok REAL,
  rssi REAL, snr REAL, noise REAL, freq_mhz REAL,
  gain REAL, location TEXT, raw TEXT NOT NULL);
CREATE INDEX IF NOT EXISTS packets_sensor ON packets (sensor, ts);
"""
COLUMNS = ["ts", "sensor", "model", "protocol", "sensor_id", "channel", "temperature_c", "humidity",
           "battery_ok", "rssi", "snr", "noise", "freq_mhz", "gain", "location", "raw"]


def number(value):
    return value if isinstance(value, (int, float)) and not isinstance(value, bool) else None


def parse(msg: dict, ts: float, gain: float | None, location: str | None) -> dict:
    """Flatten one rtl_433 message. Anything rtl_433 did not report stays None."""
    ident = msg.get("id", msg.get("sid"))
    channel = msg.get("channel")
    temp = number(msg.get("temperature_C"))
    if temp is None:
        temp = next((number(v) for k, v in msg.items()
                     if k.startswith("temperature") and k.endswith("_C") and number(v) is not None), None)
    return {
        "ts": ts,
        "sensor": f"{msg['model']}/{'-' if ident is None else ident}/{'-' if channel is None else channel}",
        "model": str(msg["model"]), "protocol": number(msg.get("protocol")),
        "sensor_id": None if ident is None else str(ident),
        "channel": None if channel is None else str(channel),
        "temperature_c": temp, "humidity": number(msg.get("humidity")),
        "battery_ok": number(msg.get("battery_ok")),
        "rssi": number(msg.get("rssi")), "snr": number(msg.get("snr")), "noise": number(msg.get("noise")),
        "freq_mhz": number(msg.get("freq", msg.get("freq1"))),
        "gain": gain, "location": location, "raw": json.dumps(msg),
        "tpms": msg.get("type") == "TPMS",
    }


def interval_of(gaps) -> float | None:
    """Estimate the transmit interval from gaps between received transmissions.

    A missed packet makes a gap longer, never shorter, so use the lower quartile
    rather than the median: it stays right even when many packets are lost.
    """
    if len(gaps) < 2:
        return None
    ordered = sorted(gaps)
    return ordered[(len(ordered) - 1) // 4]


@dataclass
class Sensor:
    key: str
    count: int = 0
    first: float = 0.0
    last: dict = field(default_factory=dict)
    gaps: deque = field(default_factory=lambda: deque(maxlen=40))
    last_tx: float = 0.0
    recent: deque = field(default_factory=lambda: deque(maxlen=KEEP_IN_MEMORY))
    shared: Counter = field(default_factory=Counter)  # other sensor key -> bursts in common

    def add(self, p: dict, listening_since: float) -> None:
        self.count += 1
        self.first = self.first or p["ts"]
        # Skip gaps during which the receiver was stopped or restarting.
        if self.last_tx and p["ts"] - self.last_tx > SAME_TRANSMISSION and self.last_tx >= listening_since:
            self.gaps.append(p["ts"] - self.last_tx)
        if p["ts"] - self.last_tx > SAME_TRANSMISSION:
            self.last_tx = p["ts"]
        self.last = p
        self.recent.append(p)

    def summary(self) -> dict:
        p = self.last
        return {
            "key": self.key, "model": p["model"], "protocol": p["protocol"], "id": p["sensor_id"],
            "channel": p["channel"], "temperature_c": p["temperature_c"], "humidity": p["humidity"],
            "battery_ok": p["battery_ok"], "rssi": p["rssi"], "snr": p["snr"], "noise": p["noise"],
            "freq_mhz": p["freq_mhz"], "gain": p["gain"], "interval": interval_of(self.gaps),
            "first_seen": self.first, "last_seen": p["ts"], "packets": self.count, "tpms": p.get("tpms", False),
        }


def point(p: dict) -> dict:
    return {k: p[k] for k in ("ts", "rssi", "snr", "noise", "gain", "temperature_c", "location")}


class Tracker:
    def __init__(self, path: Path, load_hours: float = 24):
        self.lock = threading.RLock()
        self.db = sqlite3.connect(path, check_same_thread=False)
        self.db.row_factory = sqlite3.Row
        self.db.execute("PRAGMA journal_mode=WAL")
        self.db.executescript(SCHEMA)
        self.sensors: dict[str, Sensor] = {}
        self.burst: list[dict] = []  # packets decoded from the most recent radio burst
        for row in self.db.execute("SELECT * FROM packets WHERE ts > ? ORDER BY ts", (time.time() - load_hours * 3600,)):
            p = dict(row)
            p["tpms"] = '"TPMS"' in p["raw"]
            # Gaps from before this launch may span restarts, so they are not learned from.
            self._track(p, listening_since=float("inf"))

    def _track(self, p: dict, listening_since: float) -> Sensor:
        s = self.sensors.setdefault(p["sensor"], Sensor(p["sensor"]))
        s.add(p, listening_since)
        self._note_shared_burst(p, s)
        return s

    def _note_shared_burst(self, p: dict, s: Sensor) -> None:
        """Several rtl_433 protocols can accept the same burst, which looks like extra sensors.

        Such decodes carry exactly the same measured levels and arrive together.
        """
        fields = ("rssi", "snr", "noise", "freq_mhz")
        if self.burst and (p["rssi"] is None or p["ts"] - self.burst[0]["ts"] > 1
                           or any(p[f] != self.burst[0][f] for f in fields)):
            self.burst = []
        for key in {q["sensor"] for q in self.burst} - {s.key}:
            s.shared[key] += 1
            self.sensors[key].shared[s.key] += 1
        self.burst.append(p)

    def _alias_of(self, s: Sensor) -> str | None:
        """The better-supported sensor that this one is just another decoding of, if any."""
        for key, n in s.shared.most_common(1):
            other = self.sensors[key]
            if n >= 0.7 * s.count and (other.count, other.key) > (s.count, s.key):
                return key
        return None

    def _summary(self, s: Sensor) -> dict:
        return {**s.summary(), "alias_of": self._alias_of(s)}

    def add(self, msg: dict, gain, location, listening_since: float, ts: float | None = None) -> tuple[dict, dict]:
        p = parse(msg, ts or time.time(), gain, location)
        with self.lock:
            self.db.execute(f"INSERT INTO packets ({','.join(COLUMNS)}) VALUES ({','.join('?' * len(COLUMNS))})",
                            [p[c] for c in COLUMNS])
            self.db.commit()
            s = self._track(p, listening_since)
            return point(p), self._summary(s)

    def related(self, key: str) -> list[dict]:
        """Another decoding's alias may change when this sensor gains a packet."""
        with self.lock:
            return [self._summary(self.sensors[k]) for k in self.sensors[key].shared]

    def summaries(self) -> list[dict]:
        with self.lock:
            return [self._summary(s) for s in self.sensors.values()]

    def history(self, key: str) -> list[dict]:
        with self.lock:
            s = self.sensors.get(key)
            return [point(p) for p in s.recent] if s else []

    def locations(self, key: str) -> list[dict]:
        """RSSI statistics per location and gain. Different gains are never merged."""
        groups: dict[tuple, list] = {}
        with self.lock:
            rows = self.db.execute("SELECT ts, rssi, snr, gain, location FROM packets WHERE sensor = ? "
                                   "AND location IS NOT NULL AND rssi IS NOT NULL ORDER BY ts", (key,)).fetchall()
        for r in rows:
            groups.setdefault((r["location"], r["gain"]), []).append(r)
        out = []
        for (name, gain), g in groups.items():
            rssi = [r["rssi"] for r in g]
            snr = [r["snr"] for r in g if r["snr"] is not None]
            out.append({"location": name, "gain": gain, "packets": len(g),
                        "median": statistics.median(rssi), "min": min(rssi), "max": max(rssi),
                        "spread": statistics.pstdev(rssi) if len(rssi) > 1 else None,
                        "snr_median": statistics.median(snr) if snr else None,
                        "last_seen": g[-1]["ts"], "values": rssi[-60:]})
        return sorted(out, key=lambda d: -d["median"])

    def location_names(self) -> list[str]:
        with self.lock:
            return [r[0] for r in self.db.execute(
                "SELECT location FROM packets WHERE location IS NOT NULL GROUP BY location ORDER BY MIN(ts)")]

    def clear_location(self, key: str, name: str) -> None:
        """Forget which packets belong to a location. The packets themselves are kept."""
        with self.lock:
            self.db.execute("UPDATE packets SET location = NULL WHERE sensor = ? AND location = ?", (key, name))
            self.db.commit()
            if key in self.sensors:
                for p in self.sensors[key].recent:
                    if p["location"] == name:
                        p["location"] = None

    def csv(self) -> str:
        buf = io.StringIO()
        w = csv.writer(buf)
        w.writerow(["time_iso", *COLUMNS])
        with self.lock:
            for row in self.db.execute(f"SELECT {','.join(COLUMNS)} FROM packets ORDER BY ts"):
                w.writerow([time.strftime("%Y-%m-%dT%H:%M:%S%z", time.localtime(row["ts"])), *row])
        return buf.getvalue()
