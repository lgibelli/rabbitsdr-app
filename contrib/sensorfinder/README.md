# Sensor finder

Finds the 433/868 MHz temperature sensors around you with a USB SDR, shows which ones match
your clock, and helps you walk towards one of them. Everything runs on this Mac.

This tool came first: the project began with it, before RabbitSDR could read these sensors itself. It is
kept here as a separate tool and is not part of the app.

    ./run.sh                          # live if a usable receiver is connected, else simulation
    ./run.sh --detect                 # list the receiver and say whether it can be used
    ./run.sh --mode live --freq 868.3 # other band
    ./run.sh --freq 433.92 868.3      # alternate between bands every 90 s
    ./run.sh --host 0.0.0.0           # also reachable from your phone (anyone on your Wi-Fi can open it)

## Receiver

You need an **RTL-SDR dongle** (RTL2832U with an R820T, R828D or similar tuner) and an antenna for
433 MHz (a straight wire or rod of about 17 cm).

The **Airspy HF+ cannot be used**. It covers 9 kHz–31 MHz and 60–260 MHz. Asked for 433.92 or
868.3 MHz it reports success but stays on its previous frequency, so the app refuses it.
Homebrew's rtl_433 also has no SoapySDR support, so an Airspy R2, HackRF or SDRplay needs an
rtl_433 built with SoapySDR.

## Finding a transmitter

1. Type the temperatures your clock shows **right now**, with a small tolerance. A clock repeats the
   number its sensor sent, so the right sensor should match closely, and keep matching as it changes.
2. Wait a few minutes. Most sensors transmit once every 30–90 seconds.
3. Press **Locate**. Pick a fixed gain at which the signal is between about −30 and −10 dB.
4. Choose a place, leave the receiver still for at least 5 packets, then go to the next place.
5. Head for the strongest place. When the signal passes −3 dB, lower the gain and measure again.
   Very close in, use the lowest gain, or remove the antenna.

Taking the batteries out of the sensor you find should make it go stale here. Many sensors pick a new
ID when the batteries go back in, and the clock may then need to be paired again.

## What the numbers mean

- **RSSI** is measured by rtl_433 in dB below the receiver's full scale. It is not dBm and not a
  distance: walls, metal and antenna direction easily change it by 10 dB. It moves with gain, so
  statistics are kept separately for each gain setting and never mixed.
- **SNR** is RSSI minus the noise measured just around that packet.
- **Interval** is estimated from the gaps between packets and tolerates missed ones.
- There is no reading between packets. The sound is one beep per packet, higher when stronger.
- One burst can satisfy two rtl_433 protocols and look like two sensors. Decodes with identical
  signal measurements at the same moment are shown as one transmitter.

rtl_433 runs with `-Y autolevel -Y magest`. Its defaults never report less than −12.1 dB and are several dB
off on weak signals; `tests/test_level_accuracy.py` checks the readings against known levels.

## Data

`data/live.sqlite` holds every packet, including the raw rtl_433 JSON (table `packets`). The
dashboard can export CSV. Simulated packets go to `data/simulation.sqlite`, which is emptied at each
start.

The simulation generates radio samples and has the real rtl_433 decode them. Its sensors transmit more
often than real ones.

## Tests

    .venv/bin/python -m unittest discover -s tests
