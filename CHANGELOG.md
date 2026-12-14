# Changelog

## Unreleased

- Shows when the weather satellites pass within the next 24 hours, and how high they climb. The page about sensors warns you if a good pass is near, because nothing else is received while it listens for them.
- Reads much weaker Morse code, and reads on when it fades, when somebody sends it unevenly by hand, or when a louder station sends right beside it. While you listen, the text stays, with a new line whenever the other one begins.
- Reads NAVTEX, the safety messages for ships on 518 and 490 kHz, and the teletype in which the German weather service sends its forecasts on short wave. Both were only checked with generated signals so far.
- Chooses Morse code by itself when you tune to a part of a ham band that is kept for it.
- Shows station names, Morse code and everything else it reads also for frequencies you type in or click on the map. The buttons for fine tuning work near signals it knows, where they had no effect.
- Reads the pressure sensors in car tyres, so far of the type Toyota uses, and groups the wheels of a car.
- Works with RTL-SDR receivers that have an R820T tuner, such as the RTL-SDR Blog V3. That adds 6 m, 70 cm, walkie-talkies and the wireless thermometers around 433.92 MHz.
- With both receivers plugged in, the Airspy explores and the RTL-SDR listens for thermometers all the time.
- Shows what an FM station says about itself: the kind of programme, whether traffic news or an alarm is on the air, its other frequencies, and how its clock compares with the Mac's.
- Reads DCF77 when it is weak. It used to need one perfect minute; now it adds up several.
- The map of FT8 and packet radio stations zooms out to the whole world, and messages fly across it as they arrive. Replay shows the last ones again.
- A click on a station, or on one of its messages, leaves only that station on the map and those it talked to.
- Shows the last minute of a time signal, second by second, also for MSF and RWM.

## [0.1.0] - 2026-12-13

The first version to download.

- Sweeps everything an Airspy HF+ hears, 9 kHz to 31 MHz and 60 to 260 MHz, in about two minutes, and shows what it finds on a map.
- Plays FM, narrow FM, AM, sideband and Morse code live, and cleans up voices with a noise filter. How much noise it takes away is up to you. The filter and the volume are remembered for each frequency.
- Records conversations whenever nobody listens live. Recordings are deleted after some days unless saved to the library.
- Reads RDS, Morse code, FT8, FT4, APRS, ACARS, SSTV, VOR, ILS and DCF77, and recognises navy transmitters on very long waves. The README says which of these were checked on the air.
- Receives pictures from the Meteor-M weather satellites. So far only checked with generated signals.
- Keeps one processor core busy while it receives a satellite with the Airspy, because the power adapter of a Mac with little to do can make noise on that frequency if the antenna is close to it.
- Shows beacons and time signals on a map: aircraft beacons by their identifier, ham radio beacons by the locator they send, and the 18 international beacons that take turns on five short wave frequencies. These were only checked with generated signals so far.
- Writes down what people say in recorded conversations, with the speech recogniser of macOS. This happens on the Mac. When the speech model is missing, the app offers to download it from Apple.
- Lists only signals with something to hear or read, or on the air right now. The others are one click away.
- Shows when the last minute of each signal was recorded.
- Shows the stations heard in FT8 and packet radio on a map, and who talks to whom, where their places are known. The map comes from OpenStreetMap, so the app now uses the internet, for this only.
- Records strong new signals first. Before, every second strong broadcast station was gone before its turn to be recorded.
- Looks only for messages while their page is open, and then stays long enough to hear both sides of an FT8 contact.
- Keeps the messages it reads, such as FT8, after it quits, for as many days as recordings. Their sound isn't kept, only the text.
- Forgets signals that don't come back, with their replay loops, so the disk doesn't fill up.
- No longer lists a false second signal beside a transmission that just started or ended.
- Reconnects by itself when the receiver drops off USB for a moment.

Anyone who built the app from source before: it now has its final bundle id, so it starts with an empty library. The old recordings are in `~/Library/Containers/local.bandatlas/Data/Library/Application Support/BandAtlas`.

[0.1.0]: https://github.com/lgibelli/SDRSpy/releases/tag/v0.1.0
