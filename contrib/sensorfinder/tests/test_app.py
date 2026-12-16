import io
import threading
import json
import plistlib
import socket
import stat
import tempfile
import time
import unittest
from pathlib import Path
from unittest import mock

from sensorfinder import hardware
from sensorfinder.receiver import ReceiverManager
from sensorfinder.tracker import Tracker, interval_of, parse


def usb(vid, pid, name):
    return plistlib.dumps([{"idVendor": vid, "idProduct": pid, "USB Product Name": name}])


RTL = hardware.parse_ioreg(usb(0x0BDA, 0x2838, "RTL2838UHIDIR"))
HF = hardware.parse_ioreg(usb(0x03EB, 0x800C, "AIRSPY HF+"))


class Hardware(unittest.TestCase):
    def test_rtl_sdr_is_usable(self):
        self.assertTrue(RTL[0].usable)

    def test_airspy_hf_is_refused(self):
        self.assertFalse(HF[0].usable)
        self.assertFalse(HF[0].covers(433.92e6))
        self.assertTrue(HF[0].covers(100e6))

    def test_unknown_usb_devices_are_ignored(self):
        self.assertEqual(hardware.parse_ioreg(usb(1507, 1552, "Hub")), [])
        self.assertEqual(hardware.parse_ioreg(b""), [])


class Tracking(unittest.TestCase):
    def setUp(self):
        self.dir = tempfile.TemporaryDirectory()
        self.t = Tracker(Path(self.dir.name) / "t.sqlite")

    def tearDown(self):
        self.t.db.close()
        self.dir.cleanup()

    def add(self, ts, rssi=-20.0, gain=28.0, loc=None, **kw):
        msg = {"model": "Nexus-TH", "id": 142, "channel": 2, "temperature_C": 21.1, "rssi": rssi, "snr": 10.0, **kw}
        return self.t.add(msg, gain, loc, listening_since=0, ts=ts)

    def test_missing_levels_stay_missing(self):
        p = parse({"model": "X", "id": 1}, 1.0, None, None)
        self.assertIsNone(p["rssi"])
        self.assertIsNone(p["snr"])
        self.assertIsNone(p["temperature_c"])

    def test_same_id_on_another_channel_is_another_sensor(self):
        self.add(1)
        self.add(2, channel=1)
        self.add(3, model="Prologue-TH")
        self.assertEqual(len(self.t.summaries()), 3)

    def test_interval_survives_missed_packets(self):
        self.assertAlmostEqual(interval_of([57, 114, 57, 171, 114]), 57)

    def test_repeats_in_a_burst_do_not_shorten_the_interval(self):
        now = time.time()
        for i in range(5):
            self.add(now + i * 57)
            self.add(now + i * 57 + 0.3)
        s = self.t.summaries()[0]
        self.assertEqual(s["packets"], 10)
        self.assertAlmostEqual(s["interval"], 57, delta=0.5)

    def test_locations_are_never_merged_across_gain(self):
        for r in (-20, -22, -21):
            self.add(time.time(), r, 28.0, "Garage")
        self.add(time.time(), -40, 8.7, "Garage")
        self.add(time.time(), -30, 28.0, "Kitchen")
        got = {(l["location"], l["gain"]): (l["median"], l["packets"]) for l in self.t.locations("Nexus-TH/142/2")}
        self.assertEqual(got, {("Garage", 28.0): (-21, 3), ("Garage", 8.7): (-40, 1), ("Kitchen", 28.0): (-30, 1)})

    def test_clearing_a_location_keeps_packets(self):
        self.add(time.time(), loc="Garage")
        self.t.clear_location("Nexus-TH/142/2", "Garage")
        self.assertEqual(self.t.locations("Nexus-TH/142/2"), [])
        self.assertIn("Nexus-TH", self.t.csv())

    def test_two_decodings_of_one_burst_are_one_transmitter(self):
        now = time.time()
        for i in range(4):
            self.add(now + i * 57, -20 - i, model="Prologue-TH", id=87)
            if i:  # the second protocol accepts only some of the bursts
                self.add(now + i * 57 + 0.01, -20 - i, model="TFA-TwinPlus", id=41)
            self.add(now + i * 57 + 9, -30 - i)
        alias = {s["model"]: s["alias_of"] for s in self.t.summaries()}
        self.assertEqual(alias, {"Prologue-TH": None, "TFA-TwinPlus": "Prologue-TH/87/2", "Nexus-TH": None})

    def test_live_events_update_both_decodings(self):
        from sensorfinder.server import App
        app = App.__new__(App)
        app.trackers = {"live": self.t}
        app.receiver = mock.Mock(started=1)
        app.location = None
        client = {}

        def receive(kind, data):
            for s in [data["sensor"], *data["related"]]:
                client[s["key"]] = s["alias_of"]

        app.broadcast = receive
        for model in ["A", "B", "A"]:
            app.on_packet({"model": model, "rssi": -20}, "live", 28)
            self.assertEqual(client, {s["key"]: s["alias_of"] for s in self.t.summaries()})
        self.assertEqual(client["B/-/-"], "A/-/-")

    def test_packets_survive_a_restart(self):
        self.add(time.time())
        again = Tracker(Path(self.dir.name) / "t.sqlite")
        self.assertEqual(again.summaries()[0]["packets"], 1)
        again.db.close()


class Requests(unittest.TestCase):
    """The API reads at most 10,000 bytes, whatever Content-Length says."""

    def setUp(self):
        from sensorfinder.server import serve
        self.app = mock.Mock()
        self.app.post.return_value = {"ok": True}
        self.server = serve(self.app, "127.0.0.1", 0)
        threading.Thread(target=self.server.serve_forever, daemon=True).start()

    def tearDown(self):
        self.server.shutdown()
        self.server.server_close()

    def status(self, *headers):
        port = self.server.server_address[1]
        lines = ["POST /api/targets HTTP/1.1", f"Host: 127.0.0.1:{port}", "Content-Type: application/json", *headers]
        # The timeout makes a server that waits for the sender to stop fail the test, not hang it.
        with socket.create_connection(("127.0.0.1", port), timeout=5) as s:
            s.sendall(("\r\n".join(lines) + "\r\n\r\n{}").encode())
            return int(s.recv(100).split(b" ")[1])

    def test_negative_length_is_refused_at_once(self):
        self.assertEqual(self.status("Content-Length: -1"), 413)

    def test_length_over_the_limit_is_refused(self):
        self.assertEqual(self.status("Content-Length: 20000"), 413)

    def test_missing_or_garbled_length_is_refused(self):
        self.assertEqual(self.status(), 411)
        self.assertEqual(self.status("Content-Length: lots"), 411)
        self.app.post.assert_not_called()

    def test_a_normal_request_still_works(self):
        self.assertEqual(self.status("Content-Length: 2"), 200)
        self.app.post.assert_called_once_with("/api/targets", {})


class LivePath(unittest.TestCase):
    """Live mode with a stand-in rtl_433, since the command line is what can go wrong."""

    def run_live(self, devices, script, freqs=None, gain="keep", wait=1.0):
        with tempfile.TemporaryDirectory() as d:
            exe = Path(d) / "rtl_433"
            exe.write_text("#!/bin/sh\n" + script.replace("ARGS", f"{d}/args"))
            exe.chmod(exe.stat().st_mode | stat.S_IEXEC)
            packets = []
            info = {"path": str(exe), "version": "test", "protocols": 0, "temperature_protocols": 0}
            with mock.patch.object(hardware, "detect", return_value=devices), \
                 mock.patch.object(hardware, "rtl_433_info", return_value=info):
                m = ReceiverManager(Path(d), lambda *a: packets.append(a), lambda: None)
                m.configure(mode="live", freqs=freqs, gain=gain)
                time.sleep(wait)
                status = m.status()
                m.shutdown()
            args = (Path(d) / "args").read_text() if (Path(d) / "args").exists() else ""
            return packets, status, args

    OK = 'echo "$@" > ARGS\necho \'{"model":"Nexus-TH","id":1,"rssi":-9.5}\'\n' \
         'echo "Auto Level: Current noise level -35.1 dB, estimated noise -36.2 dB" >&2\nexec sleep 30\n'

    def test_restart_during_parse_discards_old_packet(self):
        m = ReceiverManager.__new__(ReceiverManager)
        m.lock, m._generation, m.mode, m.gain = threading.RLock(), 1, "sim", 28
        m.on_packet = mock.Mock()
        proc = mock.Mock(stdout=io.StringIO('{"model":"sim"}\n'))
        loads = json.loads

        def restart(line):
            m._generation, m.mode, m.gain = 2, "live", 8.7
            return loads(line)

        with mock.patch("sensorfinder.receiver.json.loads", side_effect=restart):
            m._read_packets(proc, 1)
        m.on_packet.assert_not_called()

    def test_fixed_gain_and_frequency_are_passed(self):
        packets, status, args = self.run_live(RTL, self.OK, gain=8.7)
        self.assertIn("-d 0 -s 250000 -f 433920000 -g 8.7 ", args)
        self.assertEqual(packets[0][0]["rssi"], -9.5)
        self.assertEqual(status["noise"], -36.2)
        self.assertTrue(status["running"])

    def test_868_uses_the_wide_sample_rate_and_hops(self):
        _, _, args = self.run_live(RTL, self.OK, freqs=[433.92e6, 868.3e6], gain=None)
        self.assertIn("-s 1024000 -f 433920000 -f 868300000 -H 90", args)
        self.assertNotIn("-g ", args)

    def test_airspy_hf_never_starts(self):
        _, status, args = self.run_live(HF, self.OK)
        self.assertEqual(args, "")
        self.assertFalse(status["running"])
        self.assertIn("cannot hear them", status["error"])

    def test_receiver_failure_is_reported(self):
        _, status, _ = self.run_live(RTL, 'echo "usb_claim_interface error -3" >&2\nexit 1\n')
        self.assertFalse(status["running"])
        self.assertIn("usb_claim_interface", status["error"])


if __name__ == "__main__":
    unittest.main()
