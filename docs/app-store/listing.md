# RabbitSDR in the Mac App Store

What to type into App Store Connect, field by field. The limits are Apple's; the numbers in brackets are the length of the text below.

## App information

| Field | Value |
| --- | --- |
| Name (30) | RabbitSDR: SDR Radio Scanner (25) |
| Subtitle (30) | Planes, ships, satellites, ham (30) |
| Primary category | Utilities |
| Secondary category | Education |
| Price | Free |
| Copyright | 2026 The RabbitSDR authors |
| Marketing URL | https://rabbitsdr.com |
| Support URL | https://rabbitsdr.com/support |
| Privacy policy URL | https://rabbitsdr.com/privacy (text: [privacy.md](privacy.md)) |

The name carries "SDR Radio Scanner" because people search for those words; the app itself stays RabbitSDR. The subtitle names what people look for rather than the tagline, which goes on the screenshots and the site instead.

## Promotional text (170)

Can be changed at any time without a new version.

> The radio that tunes itself. Plug in a receiver, and RabbitSDR finds what’s on the air around you: thermometers, planes, ships, satellites, radio amateurs, weather maps. (166)

## Description (4000)

Apple's search doesn't read it, but Google does, and people decide by it. So it names what they search for, in sentences.

> RabbitSDR is a software-defined radio (SDR) app for Mac that finds everything on the air around you by itself, and tells you in plain words what it is.
>
> Plug in an RTL-SDR or an Airspy HF+ and RabbitSDR starts on its own. No rtl_tcp server, no Terminal, no tuning: it scans what the receiver can hear, finds the signals, sorts them by how far they come, and records what people say. Click a signal to listen.
>
> What you can find, depending on your receiver and antenna:
> • Planes around you on a map, from their ADS-B signals, received by your own antenna. A flight tracker that needs no internet.
> • Ships nearby from their AIS signals, with name, speed and course
> • Air traffic control and pilots on the airband, recorded whenever someone talks
> • Ham radio: conversations, repeaters, Morse code (CW), FT8, FT4, WSPR, PSK31, RTTY, SSTV pictures, packet radio and APRS
> • Digital voice recognised: D-STAR, with who speaks and where, and Yaesu System Fusion
> • Satellites on a globe: the space station and weather satellites, when they come over and where to listen. Weather satellite pictures from Meteor-M.
> • Weather maps sent by short-wave fax, drawn line by line as they arrive
> • Shortwave: broadcasters, beacons, time signals and famous stations, with the times they are on the air
> • Wireless thermometers and tyre pressure sensors (TPMS) at 433 MHz, with what they measure
> • FM radio stations with their name and the song that is playing (RDS)
> • CB radio and marine VHF
>
> In plain words
> For each kind of signal, RabbitSDR explains what travels through the air, why it is done that way, and how the app decodes it. The diary tells what happens as it happens: a thermometer that got warmer, a plane and how far away it is, a station on the other side of the world.
>
> It stays on your Mac
> What you receive stays on your Mac. RabbitSDR has no account and collects no data. It goes online for map pictures and, once a day, for lists that change, like the orbits of satellites. If you ask, it also looks up the planes you open, and finds the town you type. The lists and the planes have a switch in Settings, and map pictures are loaded only while a map is open.
>
> What you need
> • An RTL-SDR with an R820T or R820T2 tuner, such as the RTL-SDR Blog V3, or an Airspy HF+. The RTL-SDR Blog V4 doesn't work yet.
> • An antenna. The one that comes with the receiver is enough to start.
> • A Mac with Apple silicon.
> No receiver yet? Choose Receiver, Open Demo, to try every page with made-up stations.
>
> RabbitSDR is free and open source, under the Apache License 2.0. It is an independent project, not made or endorsed by Airspy or the makers of RTL-SDR receivers. Made by Luca Gibelli, IU1AMD.
>
> The law about listening differs from country to country. In many places anyone may listen to broadcasts, radio amateurs and weather services, but not to every conversation, and some countries forbid recording or passing on what wasn’t meant for the public. Please check what applies where you are.

## Keywords (100)

    amateur,rtl,adsb,ais,flight,tracker,shortwave,weather,morse,code,ft8,receiver,decoder,atc,airband,cb (100)

## How these words were chosen

Apple's search reads only the name, the subtitle and the keyword field, and it combines words from all three: "ham" in the subtitle and "radio" in the name answer a search for "ham radio". So no word appears twice, the keyword field has no spaces, and words are singular. The description, the promotional text and the reviews aren't searched.

What people look for, and where RabbitSDR now shows up:

| Search | Matched by |
| --- | --- |
| sdr, sdr radio, sdr receiver, rtl sdr, rtl-sdr | name, keywords |
| radio scanner, scanner radio | name |
| ham radio, amateur radio, shortwave radio | subtitle, keywords |
| flight tracker, plane tracker, adsb | keywords, subtitle |
| ship tracker, ais | subtitle, keywords |
| atc radio, airband radio, cb radio | keywords |
| satellite tracker, weather satellite | subtitle, keywords |
| morse code decoder, ft8 decoder | keywords |

Left out on purpose:
- **Police scanner**, by far the most searched radio word. RabbitSDR can't receive the police (in Europe they use encrypted TETRA), and Apple removes apps whose keywords promise what they don't do. People who came for it would leave one star.
- **Other companies' names** (Airspy, Flightradar24, MarineTraffic, SDR#): Apple refuses trademarks in the keyword field.
- **Words Apple adds by itself**: "app", "free", "Mac" and the category "utilities".

The competition on the Mac App Store: two SDR apps, both paid, and both need a separate rtl_tcp server running before they work. RabbitSDR works when you plug in the receiver, which the description says.

Each language in App Store Connect has its own name, subtitle and keyword field. An Italian page (radioamatore, ricevitore, aerei, navi, onde corte) would bring in searches in Italy; the app can stay in English.

## What's new in this version

App Store Connect asks for it only from the second version on. Write it from CHANGELOG.md then.

## Age rating

The app shows and plays what is on the air, which it doesn't choose. People on CB radio and elsewhere sometimes swear.

| Question | Answer |
| --- | --- |
| Profanity or crude humour | Infrequent or mild |
| Everything else | None |
| Unrestricted web access | No (links open in the browser) |
| User-generated content | No |

App Store Connect works out the age from these answers.

## App privacy ("nutrition label")

Data not collected. OpenStreetMap, which serves the map pictures, sees the Mac's internet address like any website would; that is not collection by the app. Looking up planes, which is off until the user turns it on, sends only an aircraft's number and call sign to adsbdb.com, adsb.lol and Planespotters.net, to show their answer at once: nothing about the user, and nothing that RabbitSDR's developer receives. A town typed in Settings goes to Apple's maps through MapKit, Apple's own framework, to find where it is; the developer receives nothing.

## Notes for App Review

> The app needs an Airspy HF+ or RTL-SDR radio receiver connected by USB. Without one, choose Receiver, Open Demo, to see every function with made-up stations. The demo needs no network and no account. At the first start, a note says that the law about listening differs from country to country and asks whether to record conversations. Listen Without Recording is the default; then no sound of a conversation is kept and nothing is transcribed. Recording can be switched on later in Settings.
>
> The privacy policy is in the Help menu, in About RabbitSDR and in Settings under Online.
>
> The USB entitlement is for the receiver. The serial entitlement is for a MeshCore radio, which some people connect by USB beside it. The app opens no serial port until the user chooses one. The network entitlement is for map pictures from OpenStreetMap, for lists of satellite orbits and beacons from rabbitsdr.com, or, when that doesn't answer, orbits from celestrak.org, and, when the user turns it on, for the type, route and photo of a plane from adsbdb.com, adsb.lol and Planespotters.net. A town typed in Settings is found with MapKit. The user can also hand the receiver to a decoder that they installed and started themselves on the same Mac: the app then connects to a port of 127.0.0.1, sends radio samples and reads text. This is optional and off at every start. The app doesn’t download, install or start any program, and everything else works without one.

## Screenshots

2880 × 1800 pixels, from the demo only: real reception shows where the person lives. Each has one line on top in Archivo, on the icon's night sky:

1. Today. "The radio that tunes itself."
2. Now, the diary. "It tells you what happens, as it happens."
3. Aircraft, on the map. "Planes around you, from your own antenna."
4. Satellites, on the globe. "Satellites, and when they pass over you."
5. A D-STAR repeater, with How it works. "Every signal explained, down to who is talking."

They are kept outside the repository, because together they weigh 9 MB. To make them again: run the demo hidden at 1440 × 900 points without its orange bar, take each page from the window server at twice the size, and put it under its line.
