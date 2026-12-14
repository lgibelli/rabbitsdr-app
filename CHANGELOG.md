# Changelog

## Unreleased

- Stays until a conversation is over and records all of it. Before, a recording ended after two minutes without a pause, and the receiver moved on after three. You can switch this off in Settings.
- Looks at the repeaters of the 2 m and 70 cm ham bands much more often.
- Shows planes and ships around you on a map, with name, height, speed, direction and how far away they are. Planes (ADS-B) need an RTL-SDR, ships (AIS) work with both receivers. Ships were only tried with published messages and generated signals so far.
- Shows Morse code as dots and dashes that light up while you hear them in a recording.
- Shows the compass of an aircraft beacon and how it works while its recording plays, and remembers the direction. 0.1.0 showed them only with Tune In, and forgot the direction when you quit the app.
- Shows the number that each tyre sensor sends.
- Keeps the names of aircraft beacons it has listened for. Before, it listened for a minute and then forgot what it had read, so most beacons stayed without a name.
- Finds the simple aircraft beacons (NDB) on medium wave, with the Airspy HF+.
- Counts how many of the four dashes of an international beacon get through.
- Links from beacons, planes and ships to sites that know more about them.
- The map of beacons shows by colour and time how long ago each one was received, and says what it sends.
- Identifies repeaters by the call sign they send in Morse code and their low tone (CTCSS), and shows keys pressed on a radio (DTMF).

## [0.1.0] - 2026-12-14

The first version to download. It works with the Airspy HF+ and the RTL-SDR Blog V3. Other RTL-SDR receivers with an R820T tuner should work too, but weren't tried. The [README](https://github.com/lgibelli/SDRSpy#what-it-can-read) says which of the signals below were checked on the air, and which only with generated signals.

**Finding and listening**

- Sweeps everything the receiver hears and shows what it finds on a map. With an Airspy HF+, that is 9 kHz to 31 MHz and 60 to 260 MHz, in about two minutes.
- A click on a signal plays its recording and shows the shape of the sound. Tune In goes to the frequency and plays it live: FM, narrow FM, AM, sideband and Morse code.
- Explains every kind of signal in plain words: what it is, why it is sent that way, and how the app reads it.
- A noise filter cleans up voices, and how much noise it takes away is up to you. The app remembers that, and the volume, for each frequency.
- Lists only signals with something to hear or read, or on the air right now. The others are one click away. A slider hides weak ones, separately for each kind of signal.
- Goes on when the receiver drops off USB for a moment.
- With both receivers plugged in, the Airspy explores and the RTL-SDR listens for thermometers and tyres all the time.

**Recording**

- Records conversations whenever nobody listens live, and writes down what people say. This happens on the Mac. When the speech model is missing, the app offers to download it from Apple.
- Deletes recordings after some days unless they are saved to the library.

**Reading**

- What FM stations say about themselves (RDS), Morse code, FT8, FT4, packet radio and APRS, ACARS, SSTV, VOR, ILS and the DCF77 clock. It also recognises navy transmitters on very long waves.
- NAVTEX, the safety messages for ships on 518 and 490 kHz, and the teletype in which the German weather service sends its forecasts on short wave. Letters can be wrong, so this is not for navigation.
- Wireless thermometers around 433.92 MHz, and the pressure sensors in car tyres, so far of the type Toyota uses. This needs an RTL-SDR.
- Keeps messages as text, for as many days as recordings.

**Weather satellites**

- Receives pictures from the Meteor-M satellites. So far this was only checked with generated signals.
- Shows when they pass within the next 24 hours, and how high they climb.

**Maps**

- Stations heard in FT8 and packet radio, and who talks to whom, wherever the stations said where they are.
- Aircraft beacons, time signals, ham radio beacons and the 18 international beacons that take turns on short wave.

**Privacy**

- What it hears stays on the Mac. It goes online for map tiles from OpenStreetMap while a map is open, and once a day for the satellites' orbits from CelesTrak.

[0.1.0]: https://github.com/lgibelli/SDRSpy/releases/tag/v0.1.0
