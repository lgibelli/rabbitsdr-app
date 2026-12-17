# Changelog

## Unreleased

- The rabbit of the icon sits beside the status at the top, on the blue of the icon, as tall as the display. While the receiver scans it looks slowly left and right, with its ears half out and the waves of the icon beside them, and hops each time the receiver moves on; when a signal is recorded, followed or read, its ears shoot all the way out, the tips light up and the waves pulse; while you listen live it listens too; when the receiver stops or pauses, it pulls its ears in and sleeps. It is cut from the icon, and keeps still with Reduce Motion on. Settings › General › Look switches it off.
- When the app opens, a card shows the rabbit waking up, the version, sdrspy.com and who made it, IU1AMD. It goes after three seconds or a click, and About in the app menu shows it again.
- Distances in Now count from where you are now. A place changed in Settings used to leave the entries already there counting from the old one; now they keep where the station, plane or beacon was and work the distance out each time. Entries saved before keep their distance only when a locator gives the place back, as in FT8; for the others the old distance is left out.
- A station that sends no locator is put on the map of Messages and data anyway, as a cross somewhere in the country that gave out its call sign, which the first letters tell. Each call keeps its own spot near the middle of the country. Long calls, such as those of special stations, have no room for a locator in FT8, so they were missing before. The list says where they are from, such as “EM35UARL calls anyone, from Ukraine”, and names the country after a locator as well. The middles of the countries come from Natural Earth, which is in the public domain.
- The number beside Messages and data counts the messages of the time chosen on its page, such as the last day, so that it is the number the list shows. It counted every message kept, up to 90 days.
- Settings has tabs, as other Mac apps do: General (where you are, and the look of the status), Receiver (which one, listening live, weather maps), Recordings, Transcripts, Sound, and Online, which gathers all that goes online with what each sends. What each choice means is written under it. The last tab open comes back, and Set My Place opens General. A gear in the toolbar, beside the pause button, opens Settings from the window; ⌘, still works. Which receiver to use, until now only in the Receiver menu, is under Receiver too.
- Scan, above the rows of the sidebar, says how many of them the receiver takes turns between, such as 5 of 12 on, and its button switches all of them on or off at once. It's a heading, not a page, so it can't be selected. With all of them off the receiver rests and says so.
- At the foot of the sidebar, a card titled Antenna Setup says how to set up the antenna for the page that is open: upright or lying flat in a V, and how far to pull out each arm, such as 6.5 cm for planes, with why. On Now, Today and the other pages of everything it gives one length for all that is switched on, the one that suits the most of it, and names what it doesn't suit. Before a satellite pass it says when. Its arrow folds it to one line. Advice, not a measurement.
- The status at the top of the window shows the frequency in seven segments, as on a radio, and a meter of how strong the signal is: a bar for every 3 dB above the noise, while listening live or from the receiver's last look. Settings › General › Look has two more ways for it to look, both like the display of a radio of the nineties: amber, or glowing green, with lights for scanning, busy or stopped and for how it is heard, and the status in a line of dots. These sit in the middle of the toolbar, in a frame of their own.
- Where you are, in Settings, also takes the name of your town: press Return or Find, and Apple's maps say where it is. It shows what it found, such as Berlin, Germany, so that a wrong one can be told by adding the country. Until then distances count from the city of your Mac's time zone, as before. Only the name you typed goes to Apple, and only when you ask; the place found stays on your Mac. The privacy texts say so.
- Phone masts, a new page under In line of sight, with an RTL-SDR: once an hour the receiver steps through the bands at 700, 800, 900 and 1500 MHz, 0.6 MHz at a time with its gain held still, about 40 seconds in all, and draws what arrives. Each carrier is marked and named by its width, measured 6 dB below its middle: LTE or 5G, with the channel it fills nine tenths of (1.4, 3, 5, 10, 15 or 20 MHz), 3G, or GSM. Its strength is how far it stands above the noise. The app doesn't read which network or mast a carrier belongs to, because the ways to read that are patented until the end of 2028. Stay Here measures again and again, to try places for the antenna. How it works explains it, under Phones, and sdrspy.com/lte/ how to read more with another program. The demo has made-up masts. Made-up carriers only, not yet tried on the air.
- Aircraft can be replayed: under On the Map, Replay shows the planes of the last hour, 24 hours, 7 days or month again, at 1×, 2×, 10× or 20×. Bars under the buttons show how many planes were heard each minute; a click or a drag goes to another moment, and where none was heard for five minutes the replay jumps to the next plane. For this the app writes down where each plane is, every 30 seconds while it flies straight on and every 8 while it turns, climbs or descends, in 36 bytes, and keeps a month of it on this Mac; in between, the replay draws each plane on the straight line between two points. The demo has a made-up month to replay.
- Live, the other choice there, shows the planes of the last hour, as before, and those that haven't sent anything for five minutes stay on the map too, grey and without their name, at the place they were last heard. The map keeps in sight those still around.
- DMR stays switched off until midday UTC on 20 February 2027, when it is that day all over the United States. A US patent that may cover telling DMR by its patterns runs until 19 February. Until then the app doesn't look for DMR, the demo's DMR repeater keeps quiet, and How It Works leaves DMR out. From then on, DMR says who is speaking and to whom: the number of their radio, the name they set in it if their radio or network sends it, the talkgroup or the radio they call, which of the two turns they use, and where they are if their radio sends that. A drawing shows one burst as received, with its parts marked. The app reads this from the pieces sent during the voice. It doesn't open the header before the voice, because the way its contents are checked is patented until July 2027. Generated signals only, not yet tried on the air.
- D-STAR shows where the speaker is when their radio sends its GPS position, as an APRS report or as GPS sentences. It also no longer mistakes slow data that happens to look like the pattern for the start of a superframe. Generated signals only.
- The app opens on Now. In the Go menu, Now is ⌘1 and Today ⌘2, as in the sidebar.
- DAB digital radio, with an RTL-SDR: when the receiver takes its turn at radio stations, it stays with one DAB block for up to 25 seconds and reads the name of the block, of each station, and what DAB+ stations say is playing. Each station then has a row of its own, and Tune In plays DAB+ stations live. DAB+ codes its sound as AAC in blocks of 960 samples, which the Mac's decoder refuses; the app tells it they are the usual 1,024 and plays the result a fifteenth faster, which is exactly right. How it works, under DAB, explains it. The old DAB isn't played.
- DAB finds a weak block at once and stays with it. The receiver now takes the block's frequency from the reference symbol that begins each frame, which the standard defines carrier by carrier, instead of from where the band begins and ends; on an uneven block that could be 21 kHz off, and nothing was read after. A frame or two that can't be placed no longer loses the block.
- Your antenna, under How it works, has the arm length for DAB: 34 cm.
- Speech can be written down in 23 more languages, among them Polish, Dutch, Swedish, Czech, Russian and Ukrainian. macOS's speech recogniser doesn't know them, so its dictation writes them down. Dictation doesn't say how sure it is, but it leaves out what it isn't sure of, so what it writes counts unless another language was heard clearly. Add them in Settings, under Add Language.
- After five minutes of listening live, a window says that the receiver goes back to scanning in a minute, counting down, and then closes and does so. Always, This Time and For Today keep listening, the first for good, the last until tomorrow; Never goes back at once and from then on without asking. Settings, under Receiver, has the same choice.
- While you listen live, the page no longer jumps up and down. The strength beside the meter broke onto a second line whenever it reached 10 dB, which made the strip taller and pushed everything below it down. Where room is short, the station's name now gives way first and Back to Scanning shows only its icon.
- Repeat is off when something starts playing, also for the last minute of a signal, which used to repeat. Each group of the sidebar remembers whether you last had it on or off for its recordings. Play All always starts with it off, so that it goes on to the next.
- CB radio finds out whether a channel is AM or FM also when it arrives only about four times stronger than the noise, where it used to need ten. It measures the part of the signal at right angles to the carrier, which noise moves just as much as the strength, instead of the phase, which slips by whole turns in weak signals. Until a voice has shown which, the channel says "FM or AM?" instead of the band plan's guess.
- How It Works has a page about your antenna: how long the arms should be for each band, how to stand it, where to put it, and how to compare one setup with another. It is on sdrspy.com/antenna too.
- What the receiver takes turns between is shown and switched in the sidebar, no longer in chips at the top. Each row has a switch; a row left out fades, and a green dot marks where the receiver is now. New conversations show as a blue count, as Mail counts unread mail. Aircraft and Ships switch the planes or ships and the voices of pilots or sailors together, CB radio its channels, People talking the ham bands and services. The strip at the top keeps one line: Scan, Bookmarks or Live, the receiver, and how the last minutes were shared. Beacons, radio stations and People talking now have the bar that says whether the receiver comes there.
- Planes stay in the aircraft list for an hour. Once one hasn't been heard for five minutes, it is greyed, moves to the end of the list with when it was last seen, and leaves the map unless you pick it. The counts and the nearest plane on Today are of those still around.
- Now comes before Today in the sidebar.
- A new icon: a rabbit whose ears are telescopic antennas, on blue.
- A strip under the toolbar shows how the receiver works, on every page: Scan, Bookmarks or Live, three keys like a scanner's. While it scans, it shows where it listens for voices and its other jobs, with the one it's at now outlined and for how long. It is also the receiver's plan, which used to open from the status at the top: a click on a job or a place tells what it is, with its switch and Stay Here, and the × or + beside it leaves it out or takes it back, so that what is left out has a dashed outline and a + rather than being greyed, Voices has whether conversations are recorded and how long it stays with one, and beside the keys are the receiver in use, Stop Receiver and how the last ten minutes were shared. Bookmarks shows the ones it goes round. Live goes back to the last frequency you tuned in, which you can type over, with the mode, steps, the signal and Back to Scanning. The Tune to MHz field in the toolbar is gone.
- Before listening live, a note says that the receiver then picks up nothing else, and stays live until you go back to scanning. It comes once each time the app starts, until you tick Do Not Show This Message Again.
- A click on a recording plays only that one. Play All and Play New still go on from one to the next. The lists of signals and of frequencies are sorted by when each was last heard, until you pick another order, which is then kept.
- The top of the window shows at a glance whether the receiver scans by itself, in a green moving badge, or you listen live, in a red one with the frequency, beside a Back to Scanning button. Only listening live is called listening: the scanner scans for voices, waits for sensors and receives planes and ships.
- Conversations are recorded and written down only if you choose it. The first-start notice asks, with Listen Without Recording as the default, and the choice can be changed in Settings or the receiver’s plan. Until it is made, the receiver keeps no sound of a signal where people may talk, whatever starts it: not from the patrol, not from the 12-second visits, not from listening live. Broadcasts, beacons, messages and pictures are kept as before.
- Remote controls of gates, garages and alarms, and doorbell buttons, appear under Sensors and remotes, as Sensors nearby is now called: whether each sends a fixed or a rolling code, and how often it was pressed. The app never shows or keeps the code. Besides 433.92 MHz it now also listens at 868.3 MHz, used in Europe, and 315 MHz, used in America and Japan. A format it doesn't know shows its bits only once they have changed.
- The demo no longer loses the start of a transmission that begins exactly at the start of a block of samples.
- A click on a message whose stations didn't say where they are no longer empties the messages map. The map keeps every station and says why those two aren't on it.
- At the first start, a note that the law about listening differs from country to country, and that the app records conversations by itself. The About box names who made SDRSpy.
- Under the dial of a navigation beacon, two bars move with the beam: the flash of the north signal, and how strong the beacon is at you. The delay between them is your direction.
- The card of a plane can show its type, registration, owner, route and a photo, from adsbdb.com, adsb.lol and Planespotters.net, each named beside what it said. It is off until you ask, looks up only the plane you open, and keeps the answers for an hour.
- The card of a radio amateur on the messages map, and a right-click on a message, lead to QRZ.com and PSK Reporter.
- A click on a message no longer hides all the others. It shows its station on the map, whose card has Only Its Messages for when that is wanted.
- Messages read from FT8, WSPR, packet radio and the other digital modes are kept for 90 days, whatever the time for recordings: they are text and take almost no room. Their list can also show the last week.
- Scan Bookmarks, on the Bookmarks page: the receiver goes round your bookmarks where people talk and records whoever does, like the memory scan of a scanner. Under Where to Listen, the voices can also be kept to the bookmarks while the receiver takes turns.
- A click on what the receiver does, at the top of the window, opens its plan as a panel, on every page. Now shows the diary alone, over the whole width.
- A new icon: three rings of distance around your antenna, with something on each, as in the sidebar: close by, in line of sight, over the horizon.
- Ready for the Mac App Store: the privacy manifest Apple asks for, and the store's texts in docs/app-store.
- Tells by itself whether CB radio is in AM or FM. Most of Europe talks in FM there, some countries in AM, and nothing on the air says which. The app listens both ways at once and keeps what the signal shows: in AM the voice moves its strength, in FM its frequency. From then on that channel is recorded and tuned in that way. Before, it always took FM, and AM sounded like noise. Only tried with generated signals so far.
- Fixes after a review of the whole app:
  - With a receiver plugged in that another program holds, the app no longer restarts every two seconds. It tries again when something is plugged in or out, or after half a minute.
  - Frequencies you block or want in the demo stay in the demo, and so do the volume and the filters. The real receiver no longer skips them.
  - Never Record Conversations Here also applies to the conversation going on at that moment, to station visits and to the neighbours of a station you listen to.
  - A page that keeps the receiver for itself (planes, ships, messages) no longer does so while its job is switched off. It says so and offers Take Turns With.
  - Stopping the receiver, or losing it, no longer stops a recording that plays. Stay Here is kept when the receiver starts again.
  - Quitting saves the signals, the transcripts and a volume you just changed, and waits for a recording still being written.
  - An RTL-SDR next to an Airspy no longer gives up for good after one failed tuning, and comes back when it is plugged in again. Stop works at once while a receiver that went away is being waited for.
  - A full disk no longer makes saving a recording wait for ever. Pieces of recordings that were never finished are removed.
  - Orbits that come straight from CelesTrak, when sdrspy.com doesn’t answer, are checked like those from sdrspy.com. A list that can’t be fetched is asked for again the next day, not every hour.
  - What a visit read, a teletype message for example, is no longer lost when the next sweep finds the same signal.
  - Tune In on a famous station uses its own mode, upper sideband for example, instead of AM.
  - Bookmarks, pictures, messages and satellites can be seen without a receiver. The pages Not identified and the weather fax have explanations under How it works.
  - The Tune to field keeps what you typed when it can’t go there, and its help gives the range of the receiver you use.
- No longer records FM stations, neither on its rounds nor while you listen: they play all day, and Tune In has them live. The receiver goes to a new one only to read its name.
- Recognises digital voice on the ham bands: D-STAR and Yaesu System Fusion, and DMR from 20 February 2027 (see above). Each sends a fixed pattern at fixed moments, and the app checks that it keeps its rhythm. For DMR it also tells a repeater from radios talking to each other and reads the colour code, and for D-STAR the repeater’s call sign, who speaks and their text. The voices themselves can’t be played, and aren’t kept as conversations. Tried with generated signals, not on the air yet.
- Recognises repeaters that never send their call sign where the app listens: after each turn their carrier stays on for a moment, waiting for an answer, while a radio stops at once. Three such turns are enough.
- A new order for the whole app: by how far the waves come. The sidebar has thermometers and tyres close by, then what comes in line of sight (local radio, aircraft, ships, satellites), then what comes from over the horizon (world radio, beacons and clocks). People talking and messages come from near and far. Everything about a subject is on its page. For aircraft that’s the map, the voices, the text messages and the beacons.
- Today shows on one page the latest from each, and draws how its waves travel.
- Now shows the diary, and beside it what the receiver does, how it shared the last ten minutes, and what it takes turns between. Switch off what doesn’t interest you, or let the receiver stay with one thing. Before, these switches were in three places.
- The receiver now takes turns all the time, not only while the diary is open. So planes, ships and sensors also appear while you look at something else, and the map keeps them for ten minutes. With an RTL-SDR this takes time from the conversations, so they have only every other round, and in the round between their time goes to voices. Switch off Sensors, Planes or Ships under Now to give the rest back.
- Everything about one signal is in a column on the right: its sound, what was said or read, its place on the dial, what came before, and how it works. It replaces the player at the bottom.
- How it works, in the sidebar, has all the explanations in one place, with two new ones: how far waves travel, and how the receiver shares its time.
- A diary of everything on the air, as it happens and in plain words: a thermometer that got warmer, a plane and how far away it is, a station on FT8 and its country, a conversation, a beacon, a clock. A click on a line leads to the place that shows more. The lines are kept as long as recordings, except those about cars.
- Reads WSPR, where stations find out how far a few milliwatts go. Every 20 minutes or so, and more often while the page with the messages is open, the receiver stays for the two minutes that a message takes. Only tried with generated signals so far.
- Reads what radio amateurs type to each other in PSK31 and RTTY, everybody within 3 kHz at once. It listens where they usually are, and anywhere in a ham band while you are tuned in. The receiver stays a little longer while somebody is typing. Tried with generated signals and two recordings from the web so far.
- Stays until a conversation is over and records all of it. Before, a recording ended after two minutes without a pause, and the receiver moved on after three. You can switch this off under Where to Listen.
- Looks at the repeaters of the 2 m and 70 cm ham bands much more often.
- Shows planes and ships around you on a map, with name, height, speed, direction and how far away they are. Planes (ADS-B) need an RTL-SDR, ships (AIS) work with both receivers. Ships were only tried with published messages and generated signals so far.
- Shows satellites on a globe that you can turn: the weather satellites, the space station and the ham radio satellites that still work, with day and night. A list says how high each one stands above you, in which direction, how far away, on which frequency, and when it comes next. Click a pass to watch it in twelve seconds.
- Gets the orbits, the list of working satellites, the list of aircraft beacons and the timetables of famous stations once a day from sdrspy.com, so they stay right without a new version. Before, the app got only the orbits of the weather satellites, from celestrak.org. You can switch it off in Settings.
- Shows a direction beacon for aircraft (VOR) at work: its antenna turning, 180 times slower than in reality, with the beam, the north signal and both waves moving along, and its name in Morse code. If the direction was measured on an earlier visit and not in the recording you hear, it says so.
- Draws the weather maps that the German weather service sends to ships by short-wave fax. Four times a day the receiver goes there by itself for the newest map of the North Atlantic and Europe, on whichever of three frequencies is strongest. Everything else it sends, such as forecasts, waves and ice, is in the timetable under Famous signals. Tried with generated signals and three samples from the web, not on the air yet.
- A page for pictures: those that amateurs send to each other (SSTV), weather maps, and those of weather satellites, also while they arrive.
- A page for CB radio, with the number of the channel and how it works. Before, it was under Everything else.
- The page with the messages shows the last day, not just the last hour, and says so when there are only older ones. In the lists, a message that came earlier has its time.
- Counts how many transmissions it receives on each frequency and how long they take together. People talking compares the frequencies, and the lists show the numbers below the time. Whatever never stops is left out: beacons, clocks, sensors, broadcasters. The count begins with the recordings you still have.
- Shows the pulses of RWM, DCF77 and MSF next to the clock of your Mac, as both run, with the difference in thousandths of a second: how much of it is the way from the transmitter, and how much is left for the Mac’s clock. Only tried with generated signals so far.
- Opening the page with the aircraft or the ships no longer clears its map: those heard in the last ten minutes stay. With none in sight, it says when the last one was heard.
- Says when planes don’t know where they are. Where GPS is jammed, they send their name, height and speed but no position, and the map stayed empty without a reason.
- Keeps a list as it is once you have clicked one of its lines. Before, each new recording pushed that line further down until it was out of sight. “Show 3 New” brings the list up to date.
- Bookmarks have a page of their own, and the library shows them too.
- Knows the steady tones that an RTL-SDR makes itself, at 144, 432, 864 MHz and other multiples of its crystal’s 28.8 MHz. They are no longer recorded or listed as Morse code.
- Says when a message was received, if the signal was there again later without anything to read.
- Keeps times such as “3 min ago” up to date. They used to stand still until something else in the line changed.
- Shows Morse code as dots and dashes that light up while you hear them in a recording.
- Shows the compass of an aircraft beacon and how it works while its recording plays, and remembers the direction. 0.1.0 showed them only with Tune In, and forgot the direction when you quit the app.
- Shows the number that each tyre sensor sends.
- Click a thermometer or a tyre to see its last message as it was received, with every bit and what it says. You can hear it in slow motion, with each bit lit up, or as fast as it was. The message is never saved.
- Helps you find a lost thermometer. Find It shows how strong it is, beeps at each transmission, counts down to the next one and compares the places you name. The app turns an RTL-SDR up and down in steps of a known size, so the strength keeps growing right up to the antenna. This was only tried with generated signals so far.
- Keeps the names of aircraft beacons it has listened for. Before, it listened for a minute and then forgot what it had read, so most beacons stayed without a name.
- Finds the simple aircraft beacons (NDB) on medium wave, with the Airspy HF+.
- Reads the name of a beacon also from a short or noisy recording, and keeps the last recording in which it came through. Before, the minute spent listening for a name was thrown away, and what you could play was pieced together from short visits.
- Counts how many of the four dashes of an international beacon get through.
- Records conversations only where somebody really talks, and keeps only the parts with words. Before, a noise that sounded like speech for a moment was recorded for two minutes.
- Bookmarks for frequencies you like. They are listed first on their page, also while nothing is received there, and can have a name of your own.
- Lists the frequencies it skips under People talking, with what was recorded there last. Before, they were in Settings.
- Goes back to a frequency that it skipped because it never paused, once it's silent more often than not. Before, two long noises were enough to leave a frequency out for good.
- One wide noise, or one strong transmitter that spills over, is no longer taken for several conversations on different frequencies.
- Keeps wide noise and the interference of switching power supplies out of the signal list. A charger or a lamp near the antenna sends narrow lines at equal distances that wander all the time, so every look found other signals that didn’t exist. In a test of eight minutes with such a device nearby, the list shrank from 1,010 entries to 174. What is in the list already goes within a day.
- With an RTL-SDR, a very strong station no longer appears again on wrong frequencies nearby. The app now turns the receiver down where its samples overflow. This was only tried with generated signals so far.
- Writes down what is said in the last minute heard of each signal too, not only in recorded conversations. The search finds it, and airport information (ATIS) is recognised and explained.
- Shows how the time is read from the DCF77 clock: every bit, what it counts, and which ones were misheard. For RWM in Moscow it finds the beginning of the minute, shows what is sent when, and reads what the double pulses say about the turning of the Earth. RWM’s pulses were only tried with generated signals so far.
- Time signals and beacons can be played and tuned to from the map. A beacon whose place nobody knows says so in the list.
- The map of the planes starts listening when you open it.
- Links from beacons, planes and ships to sites that know more about them.
- The map of beacons shows by colour and time how long ago each one was received, and says what it sends.
- Identifies repeaters by the call sign they send in Morse code and their low tone (CTCSS), and shows keys pressed on a radio (DTMF).

## [0.1.0] - 2026-12-14

The first version to download. It works with the Airspy HF+ and the RTL-SDR Blog V3. Other RTL-SDR receivers with an R820T tuner should work too, but weren't tried. The [README](https://github.com/lgibelli/sdrspy-app#what-it-can-read) says which of the signals below were checked on the air, and which only with generated signals.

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

[0.1.0]: https://github.com/lgibelli/sdrspy-app/releases/tag/v0.1.0
