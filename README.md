<p align="center"><img src="docs/images/icon.png" width="128" alt="RabbitSDR icon"></p>

<h1 align="center">RabbitSDR: automatic Airspy HF+ and RTL-SDR scanner for Mac</h1>

RabbitSDR is a free, open-source SDR (software-defined radio) app for macOS. Plug in an Airspy HF+ or an RTL-SDR and it scans what the receiver can hear by itself, from short wave to VHF and beyond. It finds the signals, sorts them, records them and puts them on a map. Click one to listen. It is made for short wave listeners, radio amateurs and anyone curious about what is on the air.

More at [rabbitsdr.com](https://rabbitsdr.com). RabbitSDR is an independent project, not made or endorsed by Airspy or the makers of RTL-SDR receivers.

![The map of signals and the list below it, running the built-in demo](docs/screenshot.png)

*The screenshot shows the built-in demo. Its stations are made up.*

## Download

**[RabbitSDR.dmg](https://github.com/lgibelli/rabbitsdr-app/releases/latest/download/RabbitSDR.dmg)** is the latest release, signed and notarised by Apple. It needs a Mac with Apple silicon and macOS 27. What the [changelog](CHANGELOG.md) lists as unreleased isn’t in it yet. Until December 2026 and version 0.1.0, the app was called SDRSpy.

## Linux and Windows

There is a version for Linux and Windows too, but no download yet. It has the same decoders, lists and explanations, and shows them on a page in your browser. So it can also run on a small computer beside the antenna, without a screen, and you open the page on a telephone.

What is known about it so far: it is built and tested by GitHub on Ubuntu, on PCs and ARM computers, and on Windows, and its packages are installed and opened there, on Ubuntu 22.04 and 24.04 and Debian 12 and 13. **Nobody has tried it with a real receiver yet**, only with made-up ones. A few things are missing: the sound of DAB+ stations, writing down what people say, the replay of planes and the globe. Windows needs [a driver for the receiver](docs/windows-usb.md) first.

How it is made, how to start it, who can open its page and what differs from the Mac is in [docs/OTHER-SYSTEMS.md](docs/OTHER-SYSTEMS.md).

## What it does

- **Scans automatically.** It starts when you plug in the receiver, and you never have to tune. With an Airspy HF+ it sweeps the whole range, 9 kHz to 31 MHz and 60 to 260 MHz, in about two minutes, then keeps looking for new signals. The list shows those with something to hear or read; the rest is one click away.
- **Sorts the air by how far it comes.** Thermometers and tyres close by, radio stations, planes, ships and satellites in line of sight, world radio and beacons from over the horizon. Today shows the latest from each on one page, with a drawing of how its waves travel. People talking, messages and pictures come from near and far, so they have their own pages.
- **Keeps a diary.** The Now page tells in plain words what is on the air, as it happens: "The thermometer measures 21.6 °C, up from 21.3 °C", "The plane DEMO1 is flying 84 km from you, to the west", "On FT8, VK3ABC from Australia calls distant stations". A click on a line leads to the page that shows more. The lines are kept as long as recordings, except those about cars, which are never saved.
- **Shows what the receiver does.** It can be in only one place at a time, so it takes turns between new signals, voices, messages, beacons, radio stations, satellites, sensors, planes, ships and phone masts. A strip under the toolbar, on every page, says whether it scans, goes round your bookmarks or stays live on one frequency, with three keys to switch, like a scanner's. Beside the keys are the receiver in use and how the last ten minutes were shared. What it takes turns between is lit in the sidebar, which is ordered by subject: a green dot marks where the receiver is now, and each row has a switch to leave it out, which fades the row. Scan, above the rows, says how many are on and switches them all at once. The status at the top shows the frequency in seven segments and a signal meter, plain or, chosen in Settings, like the amber or glowing display of a radio of the nineties. Aircraft and Ships switch the planes or ships and the voices of pilots or sailors together. Each page says whether the receiver comes there, and can let it stay. Live goes back to where you last tuned in, and there you type another frequency. After five minutes live it says that it goes back to scanning in a minute, unless you keep listening: this time, for today or always.
- **Records conversations, if you choose it.** It asks at the first start, and listens without recording until you say otherwise. Then, whenever you aren't listening live, it patrols the airband, ham radio, marine, CB and other voice bands and records when somebody talks. It stays until the conversation is over, however long that takes, unless you switch this off. It looks at the repeaters of the 2 m and 70 cm ham bands more often than at other places. Stations that never pause are left out by themselves, and you can block any frequency. People talking lists both under Skipped. Recordings not heard yet are shown in bold, like new mail. Under Frequencies you see where most is going on: how many transmissions there were on each, and how long they took together.
- **Keeps what you want to keep.** Recordings are deleted after a number of days you choose. One click saves one to the library for good, with its frequency, time, strength and your note. The library also lists the frequencies you bookmarked. FT8, FT4, WSPR, PSK31, RTTY, Olivia, MFSK, THOR, DominoEX, FSQ, MT63, Throb, packet radio, ACARS, teletype and MeshCore are kept as text, without the sound.
- **Reads digital signals** and picks the right decoder by itself; see the table below. While the page with the messages is open, it looks for nothing else, unless you press Take Turns Instead.
- **Has a page for each subject.** Aircraft, for example, has the map, what pilots say, their text messages and the beacons that guide them. Each list of signals has a slider that hides weak signals. Frequencies you bookmark come first, with a name of your own if you like, and stay there also while nothing is received.
- **Names what it can.** FM stations show their own name and the song text they send (RDS), and navigation beacons are named by the identifier they key.
- **Plays what it recorded** when you click a signal. A column on the right shows the shape of the sound, what was said or read, what came before on this frequency, and how it works. **Tune In** goes to the frequency and plays it live, with a waterfall of its surroundings. FM, narrow FM, AM, USB, LSB and CW.
- **Says how to set up the antenna.** A card at the foot of the sidebar says, for the page that is open, whether to stand the antenna upright or lay it flat in a V, and how far to pull out each arm. For a page of everything it gives the length that suits most of what is switched on, and names what loses out.
- **Explains how it works.** For each kind of signal the app says in plain words what travels through the air, why it is done that way, and how it reads it. With an aircraft beacon you see the two waves that tell where you are, as they arrive. How it works, in the sidebar, has all the explanations to read in one go.
- **Writes down what people say** in conversations and in the last minute heard of each signal, with the speech recogniser of macOS, or for languages it doesn’t know, such as Polish, Dutch or Swedish, with macOS’s dictation. The search finds it. This happens on your Mac and can be switched off. Radio is hard to understand, so expect mistakes.
- **Cleans up voices** with a neural network made for speech, [DPDFNet](https://github.com/ceva-ip/DPDFNet), live and in recordings. You choose how much noise goes, and the app remembers it, and the volume, for each frequency. Recordings are stored unfiltered.
- **Knows famous signals**, from the DCF77 clock near Frankfurt to the transmitters that reach submarines, with the times when they are on the air.
- **Shows who talks to whom.** A map of the stations heard in FT8, JS8, WSPR, PSK31, RTTY, Olivia, MFSK, THOR, DominoEX, FSQ, MT63, Throb and packet radio, with a line for each exchange. A station that gave no locator is put somewhere in the country its call sign comes from, as a cross. Messages fly across it as they arrive, and a click on a station shows only those it talked to. Its card, and a right-click on a message, lead to QRZ.com, which says who holds a call, and to PSK Reporter, which shows where its signals are being heard.
- **Shows where beacons are.** Aircraft beacons, time signals, ham radio beacons and the 18 beacons of the International Beacon Project on a map, with those you receive filled in. Colours and times show which ones came through lately, so you see at a glance how far short waves reach right now. A click tells what a beacon sends, and links to sites that know more about it.
- **Listens to MeshCore**, small radios that pass each other’s messages on, if you have a MeshCore radio and plug it in by USB beside the receiver. The app shows the stations that announced themselves on a map, with how many repeaters they came through, and the messages on the radio’s channels. It only listens: it never asks the radio to send. Messages that waited in the radio move to the app, so another program won’t get them any more. The radio needs the firmware called USB companion.
- **Hands the receiver to a decoder of your own**, if you write or install one and start it yourself on the same Mac. The app sends it what the receiver hears around one frequency and shows what it answers. It never fetches, installs or starts such a program. [How they talk](docs/outside-decoders.md) is a page with an example in 20 lines of Python.
- **Shows planes and ships around you** on a map, with name, speed, direction, how far away they are and the way they came. While it listens to them it receives nothing else, unless you have both receivers. At other times it looks for them in turn, and the map keeps ships of the last ten minutes. Live shows the planes of the last hour: those not heard for five minutes turn grey, on the map and in the list, with when they were last seen. Replay shows the last hour, 24 hours, 7 days or month again, at 1, 2, 10 or 20 times the speed, with bars of how many planes were heard each minute, and jumps over the stretches in which none was. For that the app writes down where each plane is, every 30 seconds while it flies straight on and every 8 while it turns, climbs or descends, and keeps a month of it on your Mac. The diary also keeps a line for each. If you ask, the card of a plane also shows its type, registration, owner, route and a photo, from [adsbdb.com](https://www.adsbdb.com), [adsb.lol](https://adsb.lol) and [Planespotters.net](https://www.planespotters.net), each named beside what it said.
- **Shows where phone masts send**, with an RTL-SDR. Once an hour, for about 40 seconds, it measures the bands at 700, 800, 900 and 1500 MHz and draws what arrives, with each carrier marked and named by its width: LTE or 5G with the width of its channel, 3G, or GSM. It doesn't read which network or which mast a carrier belongs to: the ways to read that are patented until the end of 2028. Above 1766 MHz the RTL-SDR hears nothing.
- **Shows satellites around the Earth**, on a globe you can turn: the weather satellites, the space station, and the ham radio satellites that still work. For each one it says how high it stands above your horizon, in which direction, how far away it is, on which frequency to listen, and when it comes next. You can show only those above you now, or watch a pass in some seconds. It takes the city of your time zone, or your own place if you enter it in Settings: your town, a locator or latitude and longitude.
- **Keeps what it hears on your Mac.** It goes online for two things, and two more if you ask. While a map is open, it loads map tiles from OpenStreetMap, whose servers then see your internet address and which part of the map you look at. And once a day it asks rabbitsdr.com for lists that change: the orbits of the satellites, which of them work, where the beacons for aircraft are, and when famous stations are on the air. If that doesn’t answer, it gets the orbits from their source, [CelesTrak](https://celestrak.org). You can switch this off in Settings. If you turn on Look Up Planes, opening a plane sends its number and call sign to adsbdb.com, adsb.lol and Planespotters.net; they see your internet address and which plane you opened, and so roughly where you are. Their answers are kept in memory for an hour. If you type a town in Settings, rather than a locator or latitude and longitude, macOS asks Apple's maps where it is: Apple gets the name you typed and your internet address ([Apple Maps & Privacy](https://www.apple.com/legal/privacy/data/en/apple-maps/)), and the place found stays on your Mac. Apart from that, where you are and what you receive is never sent to another computer. If you hand the receiver to a decoder of your own, that program gets what is received around its frequency, over a connection inside your Mac. Links to other sites open in your browser, only when you click them. If you press Download for a speech model, macOS gets it from Apple. The sandbox lets it use USB, serial ports for a MeshCore radio, and open connections, nothing else.

Names come from the band plan for Europe (ITU Region 1), so they say what a frequency is normally used for. They don't prove who is transmitting.

## What it can read

| Signal | What you see | How it was checked |
| --- | --- | --- |
| FM station data (RDS) | Station name, song text | On the air |
| | Kind of programme, traffic news, alarms, other frequencies, the station’s clock | Generated signals |
| DAB and DAB+ digital radio, with an RTL-SDR | The name of each block and of its stations, DAB or DAB+, the bit rate, the text DAB+ stations send about what is playing, and the sound of DAB+ stations | Generated signals, built bit by bit as a transmitter does, with noise, an echo and a frequency error. On the air, the names of a weak block. The sound, from a public recording of a block in Sydney. |
| Morse code | The text of both sides of a conversation, also when it is weak, fades or is sent unevenly by hand. In a recording, each dot and dash lights up while you hear it. | [Practice recordings of the ARRL](http://www.arrl.org/code-practice-files), as they are and with noise and fading added, and generated signals |
| Names of aircraft beacons | Their Morse identifier, also through interference | On the air on VHF. Generated signals on medium wave, which needs the Airspy HF+. |
| FT8, FT4 | Every message, also in plain words | On the air, and 60 reference recordings from ft8_lib |
| JS8 | Messages of any length at all three speeds, put together frame by frame, also in plain words, down to about 19 dB below the noise, 22 at the slow speed | Generated signals, checked both ways against the decoder and encoder of JS8Core, whose 39 reference frames it reads |
| WSPR | Who sends, from where, and with how little power, down to about 29 dB below the noise | Generated signals, and the published tones of other encoders |
| PSK31, and the faster PSK63 and PSK125 | What people type to each other, everybody within 3 kHz at once, down to about 10, 7 and 3 dB below the noise | Generated signals, and a sample of each from the [Signal Identification Wiki](https://www.sigidwiki.com) |
| QPSK31, QPSK63 and QPSK125, which move the phase by quarter turns | The same, and single mistakes are mended. Down to about 8, 5 and 2 dB below the noise. | Generated signals, and a sample of QPSK31 from the same wiki |
| RTTY, teletype between radio amateurs | The same, most of all in contests, down to about 5 dB below the noise. Letters that aren’t certain appear as a low line. | Generated signals, and a sample from the same wiki |
| Olivia, for typing through noise | The same, in the six usual kinds wherever they are, and in others once RSID announces them. The most common one, with 8 tones in 250 Hz, down to about 14 dB below the noise. | Generated signals, and seven samples from the same wiki |
| MFSK16 and MFSK32, 16 tones for typing over long distances | The same, wherever they are within 3 kHz, and the slower MFSK8 once RSID announces it. MFSK16 down to about 12 dB below the noise, MFSK32 to about 8 dB. | Generated signals, samples from the same wiki, and six recorded radio programmes that send text |
| THOR and DominoEX, which send steps between 18 tones | The same at 11, 16 and 22 steps a second, and the slower ones at 4, 5 and 8 once RSID announces them. THOR, which repairs mistakes, down to about 13, 11 and 9 dB below the noise, DominoEX to about 10, 8 and 7. | Generated signals, and a sample of each at 11 steps from the same wiki |
| FSQ, short sentences between 33 tones | Sentences that begin with a call sign and its two check characters, as most programs send them, at any speed between 2 and 6 tones a second. Down to about 14 dB below the noise at the usual 4 tones a second, and 12 dB at 6. | Generated signals, and a sample from the same wiki |
| MT63, every letter spread over 64 tones and several seconds | The same, in all six kinds, 500, 1000 and 2000 Hz wide, short and long, wherever they are within 3 kHz. Down to about 8, 5 and 2 dB below the noise. | Generated signals, a sample of each of the six kinds from the same wiki, and recorded radio programmes that send text |
| Throb and ThrobX, one or two tones that swell and fade | The same, at 1, 2 and 4 letters a second, wherever they are within 3 kHz. Down to about 15, 12 and 10 dB below the noise. | Generated signals, and a sample of each of the six kinds from the same wiki |
| RSID, the short tune that says which mode comes next | Which of 143 modes it is and where, down to about 15 dB below the noise | Generated signals, and tunes recorded from radio programmes that send text |
| Packet radio, APRS | Positions, weather, messages | On the air |
| MeshCore, with a MeshCore radio on USB | Stations with name, kind and place, and the messages on the radio’s channels. The radio reads LoRa, not the app. | A made-up radio, which MeshCore’s own JavaScript library understands too, and a published announcement. Not with a real radio yet. |
| Safety messages for ships (NAVTEX, 518 and 490 kHz) | Warnings and forecasts in full, with what they are about. Repeated ones are listed once. Letters can be wrong, so this is not for navigation. | Generated signals |
| Teletype of the German weather service | The forecasts and measurements as they are sent | Generated signals |
| Aircraft text messages (ACARS) | The text, with aircraft and flight. Airport weather in them (METAR, SPECI, TAF) group by group in words. | Generated signals, and written reports |
| Pictures (SSTV) | The picture, line by line: Martin, Scottie, Robot and PD formats | Generated signals and files made by [PySSTV](https://github.com/dnet/pySSTV) |
| Hellschreiber (Feld-Hell), letters that are drawn | The strip of paper as a picture, with lines broken between the words, down to about 10 dB below the noise | Generated signals, and a sample from the same wiki |
| Weather maps of the German weather service (short-wave fax) | The map as it is drawn, two lines a second, with what it shows. Also from its middle on, if you tune in late. On other frequencies the app waits for the tone that begins a map. | Generated signals with noise, fading and echoes, and three samples from the same wiki |
| Weather satellites (Meteor-M, LRPT) | Pictures of the Earth, daylight and infrared, as the satellite passes | Generated signals |
| Times of their passes | When, how high and in which direction | 35 passes over Berlin compared with [Heavens-Above](https://www.heavens-above.com): times within 5 seconds, heights within 1° |
| VOR navigation beacons | Your direction from the beacon, with the two waves it is measured from, and as a line on the map, turned from magnetic to true north with the World Magnetic Model | On the air. The direction was right for the one beacon compared with a map. The magnetic model gives NOAA’s test values. |
| International Beacon Project | Which of the 18 beacons around the world get through, and how many of their four dashes, from 100 watts down to a tenth of a watt | Generated signals |
| Landing beams (ILS) | Which side of the runway line you are on | Generated signals |
| DCF77 clock | Time and date, added up over several minutes when it is weak. You see every bit, what it counts, which ones were misheard, and how far this Mac’s clock is off, in thousandths of a second. | Generated signals |
| RWM time signal, Moscow | The beginning of the minute, what is sent when, and how far the Earth has drifted from the atomic clocks, and its pulses next to this Mac’s clock, with the difference in thousandths of a second. It doesn’t send the time of day. | Generated signals |
| Ham radio repeaters | The call sign they send in Morse code, their low tone (CTCSS), and keys pressed on a radio (DTMF). Without a call sign, a repeater is known by how each turn ends: its carrier stays on for a moment, while a radio stops at once. | Generated signals with noise and voices |
| Digital voice: D-STAR, Yaesu System Fusion, and DMR from 20 February 2027 | Which kind it is, from the pattern each sends at fixed moments. For D-STAR, the repeater, who speaks, their text and where they are. Fusion says nothing more: there is no public description of its format. DMR is in the code but switched off until midday UTC on 20 February 2027, because a US patent that may cover telling DMR by its patterns runs until 19 February. From then on, the app says whether a repeater or a radio sends it, the colour code, who speaks (the number of their radio and the name they set in it), to which talkgroup or radio, on which turn, and where if their radio says so. The voices can't be played: their code belongs to one company. | Generated signals with noise, not yet on the air |
| Aircraft positions (ADS-B, 1090 MHz) | Flight number, kind, height, speed and place of each aircraft, on a map. Needs an RTL-SDR. | On the air, published messages and generated signals |
| Ship positions (AIS) | Name, kind, speed, destination and place of each ship, on a map. Not for navigation. | Published messages and generated signals |
| Navy transmitters on very long waves | Whether it really is one. The messages are encrypted. | On the air |
| Wireless thermometers at 433.92 MHz | Temperature, humidity, and the last message bit by bit | On the air, with an RTL-SDR. The Airspy HF+ stops at 260 MHz and would need a frequency converter. |
| Tyre pressure sensors of cars at 433.92 MHz | Pressure, temperature and number of each wheel’s sensor, and its last message bit by bit, for the type Toyota uses | On the air, with an RTL-SDR, and compared with [rtl_433](https://github.com/merbanan/rtl_433). Cars are never saved. |
| Remote controls of gates, garages and alarms, and doorbell buttons, at 433.92, 868.3 and 315 MHz | Whether the code is fixed or rolling, the chip, and how often each remote was pressed. Never the code itself: a fixed code could open somebody’s gate. | With generated signals of the EV1527 and KeeLoq kinds |

## What it doesn't do

- It can follow conversations only within 600 kHz at a time, so while it listens in one place it misses the others.
- Only DAB+ is played, and only with an RTL-SDR. The old DAB codes its sound differently. The Airspy HF+ hears too little at once even for the names, since a block is 1.5 MHz wide. Amateur television is too wide for either.
- VDL2 is not decoded, and the voice of DMR, D-STAR and Fusion isn't played.
- While a weather satellite passes, up to a quarter of an hour, nothing else is received. Switch Satellites off in the sidebar to stop this. The app doesn't look for satellites while you listen to a frequency, to the sensors, or to planes and ships.
- The newest weather map for the North Atlantic and Europe is received four times a day, for twenty minutes each. Nothing else comes in meanwhile, and a satellite that rises in the middle is missed. This has its own switch in Settings.
- Keep the antenna away from the Mac's power adapter. With an antenna touching the adapter of a MacBook Air M5, there were 10 dB of noise on the satellites' frequency whenever the Mac had little to do. It was gone when the antenna was moved. Work for one processor core silenced it too, so with the Airspy the app keeps one core busy during a pass.

## Requirements

- A Mac with Apple silicon and macOS 27
- An Airspy HF+ or an RTL-SDR with an antenna. Without one, choose Receiver > Open Demo.

Only one program can use the receiver at a time, so close other radio apps first.

## Which receivers work

| Receiver | Works? |
| --- | --- |
| Airspy HF+ Discovery | Yes. The app was made with one. |
| The older Airspy HF+, with two antenna sockets | It should, because it uses the same driver library, but nobody has tried it. [Tell us](https://github.com/lgibelli/rabbitsdr-app/issues) if you do. |
| Airspy R2, Airspy Mini | No |
| RTL-SDR Blog V3 | Yes, since December 2026. It was tried with one. |
| Other RTL-SDR dongles | Those with an R820T or R820T2 tuner should work. Other tuners, and the V4, don't. Short wave needs a dongle made for it, such as the V3. |

Where to get one: the V3 on [rtl-sdr.com](https://www.rtl-sdr.com/buy-rtl-sdr-dvb-t-dongles/), for about $35, and the HF+ Discovery, the HF+ that is sold today, from the [dealers](https://airspy.com/purchase/) of [Airspy](https://airspy.com/airspy-hf-discovery/), for about $170 (December 2026, without antenna, shipping and tax).

Support for more receivers is on its way. If yours isn't here, [open an issue](https://github.com/lgibelli/rabbitsdr-app/issues/new?title=Support%20for%20another%20receiver%3A%20) and tell us which one it is.

What an RTL-SDR changes:

- It hears 0.5 to 14.5 MHz and everything from 24 MHz up. Of the part above 260 MHz, the app looks at the 70 cm ham band, PMR446 walkie-talkies and the gadgets around 433 and 868 MHz. Planes at 1090 MHz have a page of their own.
- It misses long wave, NAVTEX, the DCF77 clock, the navy transmitters, and 14.5 to 24 MHz with the 17 m and 15 m ham bands.
- It takes about three minutes for the first look at everything, and is less sensitive on short wave.
- If both receivers are plugged in, the Airspy explores and the RTL-SDR listens for wireless thermometers and tyre sensors, and for planes in turn, and for ships when you open their page. You can choose another one in the Receiver menu. This has not been tried with both at once yet.

For other receivers on a Mac there are [SDR++](https://github.com/AlexandreRouma/SDRPlusPlus), [Gqrx](https://github.com/gqrx-sdr/gqrx) and [SDRangel](https://github.com/f4exb/sdrangel). You tune them yourself. RabbitSDR goes through the whole range on its own and lists what is on the air.

## Ham radio bands

With an Airspy HF+ it covers 630 m, 160 m to 10 m, 4 m and 2 m, with the band limits for Europe. That receiver has a gap between 31 and 60 MHz and stops at 260 MHz. An RTL-SDR adds 6 m and 70 cm, but leaves out 630 m, 17 m and 15 m. The app only receives.

## Build

You need Xcode 27 and [XcodeGen](https://github.com/yonaskolb/XcodeGen).

```sh
brew install xcodegen
xcodegen generate
open RabbitSDR.xcodeproj
```

Every push is tested and built by GitHub Actions. The app it produces is not notarised, so macOS will warn before opening it. The [download](#download) is.

## Thermometers it understands

Find It, beside each thermometer under Sensors and remotes, helps you look for one: you carry the receiver from place to place, and the app compares how strongly it arrives. Thermometers send only about once a minute, so this takes patience. It needs an RTL-SDR, and was only tried with generated signals so far.

Sensors of the Nexus, Rubicson, Prologue, GT-WT-02, inFactory, LaCrosse TX141 (also sold by TFA) and Bresser 3CH types, which are sold under many other names. For anything else it shows the timing and the bits it received, which is what you need to work out a new format, but only once they have changed: bits that are the same every time may be the key of a remote. Remote controls are told apart by a number made from their code with a secret that changes each time the app starts, so the code can't be worked out from it. The decoders were written for this app from the formats as [rtl_433](https://github.com/merbanan/rtl_433) documents them, and compared with it. rtl_433 is the better choice if you need more formats.

## How it is put together

| Folder | Contents |
| --- | --- |
| `App` | The SwiftUI interface and audio output |
| `Core` | Sweeping, signal detection, demodulation, all decoders, chatter recording, the library, band plan |
| `USB` | How the receivers are reached: on a Mac over Apple's IOKit, on Linux and Windows over libusb |
| `Data` | Lists that can change without a new version. The app comes with a copy, rabbitsdr.com has the newest |
| `Vendor/airspyhf` | libairspyhf 1.6.8, built for Apple silicon, with its header and licence, and its source for Linux and Windows |
| `Vendor/ft8_lib` | The decoder of ft8_lib, for FT8 and FT4 |
| `Vendor/js8core` | The dictionary of JS8, made from JS8Core's, with its licence |
| `Vendor/dpdfnet` | The trained network of the noise filter, DPDFNet for 8 kHz sound |
| `Tests` | Tests that run without a receiver |

## Licence

RabbitSDR is under the [Apache License 2.0](LICENSE). It includes [libairspyhf](https://github.com/airspy/airspyhf), under the BSD 3-Clause License, the decoder of [ft8_lib](https://github.com/kgoba/ft8_lib), under the MIT License, and the neural network [DPDFNet](https://github.com/ceva-ip/DPDFNet), under the Apache License 2.0; see [THIRD-PARTY.txt](THIRD-PARTY.txt).

RabbitSDR is made by Luca Gibelli, [IU1AMD](https://www.qrz.com/db/IU1AMD). 73!

## The law

The law about listening differs from country to country. In many places anyone may listen to broadcasts, radio amateurs and weather services, but not to every conversation, and some countries forbid recording or passing on what wasn’t meant for the public. RabbitSDR records and writes down conversations only if you choose it, at the first start or later in Settings or the receiver’s plan. Until then the receiver itself keeps no sound of a signal where people may talk, whatever else asks it to: not from its patrol, not from its visits, not from what you listen to live. Please check what applies where you are. The app says so once, at the first start.
