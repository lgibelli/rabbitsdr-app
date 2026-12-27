import Foundation

/// What a signal is, for people who want to understand it: what travels through the air, why it's done that way,
/// and what the app does to read it.
struct HowItWorks: Equatable {
    var name: String
    /// In a few words, for the line above what is being read.
    var kind: String
    var idea: String
    var reading: String
    /// A table after the idea, its first row the heading, and what follows it.
    var table: [Row] = []
    var more = ""
    var readingTitle = "How the app reads it"

    struct Row: Equatable { var what: String, value: String }

    /// What has been received counts more than what usually is on a frequency.
    static func of(_ s: Signal, read: Message.Kind?, guidance: Guidance?, picture: Picture?) -> HowItWorks {
        if let picture, s.mode != .lrpt { return picture.mode == Fax.mode ? weatherMap : picture.mode == Hell.mode ? hell : sstv }
        switch guidance {
        case .bearing: return vor
        case .landing: return landing
        case nil: break
        }
        switch read {
        case .ft8: return ft8
        case .ft4: return ft4
        case .js8: return js8
        case .wspr: return wspr
        case .aprs, .packet: return packet
        case .acars: return acars
        case .navtex: return navtex
        case .teletype: return teletype
        case .psk, .psk63, .psk125: return psk31
        case .qpsk: return qpsk
        case .rtty: return rtty
        case .olivia: return olivia
        case .mfsk: return mfsk
        case .thor, .domino: return thor
        case .fsq: return fsq
        case .mt63: return mt63
        case .throb: return throb
        case .mesh: return meshCore
        case .outside, nil: return of(s)
        }
    }
    static func of(_ b: Beacon) -> HowItWorks {
        switch b.kind {
        case .time: b.id == "DCF77" ? dcf77 : b.id == "RWM" ? rwm : clock
        case .project: beaconProject
        case .aircraft: (b.hz ?? 0) > 1e8 ? vor : beacon
        case .ham: morse
        }
    }

    static func of(_ s: Signal) -> HowItWorks {
        if s.own == true { return ownTone }
        let mark = BandPlan.landmark(near: s.hz), band = BandPlan.band(at: s.hz), name = mark?.name ?? ""
        if name.contains("FT8") { return ft8 }
        if name.contains("FT4") { return ft4 }
        if name == "JS8" { return js8 }
        if name == "WSPR" { return wspr }
        if name == "PSK31" { return psk31 }
        if name == "RTTY" { return rtty }
        if name == "Olivia" { return olivia }
        if name.contains("SSTV") { return sstv }
        if mark?.isMap == true { return weatherMap }
        if name.contains("ACARS") { return acars }
        if name.contains("AIS") { return ships }
        if name.contains("VDL2") { return unread }
        if name.contains("APRS") || name.contains("packet") { return packet }
        if let t = mark?.teletype { return t.kind == .navtex ? navtex : teletype }
        if mark?.isNavy == true { return navy }
        if mark?.isProject == true, s.mode == .cw { return beaconProject }
        if abs(s.hz - 77_500) < 200 { return dcf77 }
        if mark?.isClock == true { return name.hasPrefix("RWM") ? rwm : clock }
        if name.hasPrefix("Standard time") { return standard }
        if band?.category == .cb { return citizens }
        if s.digital != nil { return digitalVoice }
        switch s.mode {
        case .lrpt: return weatherSatellite
        case .wfm: return radio
        case .cw: return morse
        case .usb, .lsb: return sideband
        case .nfm: return band?.isRepeaters == true || s.category == .ham && (s.station != nil || s.text?.hasPrefix("Repeater") == true) ? repeater : narrow
        case .am:
            // Channels are 50 kHz apart. Up to 112 MHz, those with an odd tenth of a megahertz belong to runways.
            if (108e6..<111.975e6).contains(s.hz), Int((s.hz / 50_000).rounded()) / 2 % 2 == 1 { return landing }
            if (108e6...117.975e6).contains(s.hz) { return vor }
            if s.hz < 1.8e6, band?.category == .beacon { return beacon }
            return band?.category == .aircraft ? airband : broadcast
        case .none, .dab: return dab
        }
    }

    static let ownTone = HowItWorks(name: "The receiver hears itself", kind: "A steady tone, with nothing in it",
        idea: """
        Nobody sends this. Inside an RTL-SDR, a small crystal swings 28.8 million times a second, and everything in the stick keeps time by it. A little of that leaks into the receiver’s own input, and with it the multiples: 5 times 28.8 is 144 MHz, 15 times is 432 MHz, 30 times is 864 MHz.

        Every receiver has such places, and hams call them birdies. The test is simple: unplug the antenna. What comes from outside is gone, and a birdie stays.
        """,
        reading: "The app knows the crystal’s frequency. A steady tone on an exact multiple counts as the receiver’s own: it isn’t recorded, and it’s listed with the signals that have nothing to hear. If a voice or data turns up there, it counts as a signal like any other.")

    // MARK: Finding the way

    static let vor = HowItWorks(name: "VOR, a direction beacon for aircraft", kind: "AM carrier with two waves, 30 turns a second",
        idea: """
        Think of a lighthouse whose beam turns round 30 times a second. Wherever you are, the signal is strongest at the moment the beam points at you. That is the direction signal.

        To tell when the beam started its turn, the beacon also sends a north signal. It is the same everywhere, and has its peak when the beam points to magnetic north. The later the beam reaches you after that, the further round you are: a quarter of a turn means you are east of the beacon, half a turn means south.

        The north signal hides in a tone at 9,960 Hz, whose pitch goes up and down 30 times a second. The beacon also says its name in Morse code. Many newer ones use a ring of antennas instead of a turning beam, but to a receiver it looks the same.
        """,
        reading: "The app takes both waves out of the signal and measures how far one lags behind the other, as an average of the last twelve seconds. This gives a direction but no distance: you are somewhere on a line that begins at the beacon. With the line of a second beacon you would know where, because you are where they cross. Walls and hills can bend the result.\n\nOn the map the app draws that line. A beacon counts from magnetic north, which lies a few degrees away from true north and slowly wanders, so the app turns the line by the difference for that place and year. It works that out with the World Magnetic Model, which NOAA and the British Geological Survey publish for everybody. Where the beacon isn’t in the list of aircraft beacons, nobody knows where the line begins. Then the app draws it the other way round: from you towards the beacon, which is somewhere along it.")
    static let landing = HowItWorks(name: "ILS, a landing beam", kind: "AM carrier with two tones, 90 and 150 Hz",
        idea: """
        Antennas at the far end of the runway send two beams side by side. For a pilot who comes in to land, the left one carries a tone of 90 Hz and the right one a tone of 150 Hz. Exactly in line with the runway, both are equally strong.

        An instrument shows the pilot which tone is stronger. A second transmitter, on another frequency, does the same for the height.
        """,
        reading: "The app measures how strong both tones are and compares them. This means something only near the line of the runway. Elsewhere you receive the beam’s edges and reflections, and the result can be wrong.")
    static let beacon = HowItWorks(name: "NDB, a simple beacon for aircraft", kind: "Steady carrier with its name in Morse code",
        idea: "This is the oldest and simplest kind of beacon. It sends the same in all directions, all the time, and only has to say who it is: two or three letters in Morse code, again and again.\n\nThe direction is found in the aircraft. A loop antenna receives almost nothing when it faces the sender, so turning it, or doing the same with electronics, shows where the beacon is.",
        reading: "The app listens for the Morse tone inside the carrier, reads the letters, and looks them up in a list of the world’s beacons to find out where this one stands.")

    // MARK: Time

    static let dcf77 = HowItWorks(name: "DCF77, the clock of Central Europe", kind: "Carrier that gets weaker once a second",
        idea: """
        At the beginning of each second the transmitter near Frankfurt lowers its power. A tenth of a second means 0, two tenths mean 1. In one minute this gives 59 bits: the time and date of the next minute, and some check bits. Fourteen more bits carried an encrypted weather forecast for clocks whose makers had paid for the key. They have been empty since June 2026.

        In the last second nothing happens. That is how a receiver knows that a new minute is about to begin. Atomic clocks set the time, and the radio-controlled clock on your wall listens to this signal too.
        """,
        reading: """
        Each column of the display is one second, and the gap at its top is the 0 or the 1 written below it.

        To make a number out of the bits, each one has a weight. For the minute they are 1, 2, 4, 8, 10, 20 and 40. Add up the weights of all ones: 2 + 4 + 10 + 20 is minute 36. A last bit makes the number of ones even, so that a receiver notices when it misheard one.

        When the signal is weak, the app adds up several minutes, because most bits stay the same from one to the next. That’s how it knows which ones it misheard, and it marks them in orange.

        Under Compare Clocks you see how well your Mac’s clock agrees, to a thousandth of a second.

        """ + compared)
    static let rwm = HowItWorks(name: "RWM, the time signal from Moscow", kind: "Carrier switched on and off once a second",
        idea: """
        RWM doesn’t say what time it is. It only marks exactly when a second and a minute begin, so you need a clock that is right to within half a minute. The programme repeats every half hour: a steady carrier for eight minutes, its name in Morse code, ten minutes with a pulse every second, and ten with ten pulses a second. The pulse that begins a minute is five times as long as the others.

        Some pulses come twice. That is a message too. The Earth doesn’t turn as evenly as an atomic clock runs, and the number of double pulses says how far the two have drifted apart. Sailors who find their place by the stars need to know.
        """,
        reading: """
        The app puts the pulses next to the clock of your \(ThisComputer.name). Above you see both run. Below, the last half minute of pulses lies on top of each other, so that a difference of a thousandth of a second shows.

        """ + compared + """


        Under Last Minute, each column is one second, beginning at the top. The app looks for the long pulse. Once it’s found, the first column is the beginning of the minute, and the app counts the double pulses in those that follow.
        """)
    /// What a difference between two clocks is made of.
    private static let compared = """
        Part of the difference is the way. Radio needs a thousandth of a second for 300 km, and short waves go up to the ionosphere and down again. The app works that out from where you are. Its own filters take 5 ms, which it knows exactly and takes off. The receiver and the USB cable add about one more.

        What is left over is your \(ThisComputer.name)’s clock. It’s set over the internet, where an answer sometimes takes longer than a question, so some hundredths of a second are normal.
        """
    static let clock = HowItWorks(name: "Time signal", kind: "Carrier with a mark every second",
        idea: "Laboratories with atomic clocks send the time by radio, so that anybody can set a clock or test a receiver. A short gap or pulse marks each second. The frequency itself is just as exact, so it also shows how far off a receiver is.",
        reading: "The app puts the marks next to the clock of your \(ThisComputer.name) and shows the difference, but it doesn’t read the time from this station.\n\n" + compared)
    static let standard = HowItWorks(name: "Standard time and frequency", kind: "AM with a mark every second",
        idea: "Laboratories with atomic clocks send the time by radio, so that anybody can set a clock or test a receiver. Several countries share this frequency, so you may hear more than one at once. Which of them gets through depends on the hour and the season.\n\nThe frequency itself is just as exact as the time, so it also shows how far off a receiver is.",
        reading: "You hear the seconds as ticks or beeps, and from some stations a voice. The app plays them, but it doesn’t read the time from these stations.")

    // MARK: Text and data

    static let morse = HowItWorks(name: "Morse code", kind: "One tone, switched on and off",
        idea: "A dash is three times as long as a dot. The pause inside a letter is as long as a dot, between letters three times, and between words seven times as long. Everything is in the timing.\n\nOne tone that goes on and off needs only about 100 Hz of space. All the power goes into it, so a few watts can reach another continent.",
        reading: "The app measures how long the tone is on and off, works out the sender’s speed, and chooses the letters that fit best. People don’t send as evenly as machines, so it keeps following them.")
    static let ft8 = HowItWorks(name: "FT8", kind: "Eight tones in turns of 15 seconds",
        idea: """
        All stations watch the clock and begin together, every 15 seconds. Each one sends 79 short tones in a row, and each tone is one of eight, only 6.25 Hz apart.

        A message has just 77 bits: enough for two call signs and a place or a report. Another 97 bits are there for checking and repairing, so the message survives even if many tones are lost. That is why FT8 still works when your ears hear nothing but noise. One signal is 50 Hz wide, so dozens fit beside each other.
        """,
        reading: "The app waits for the end of a turn, looks for the pattern of tones that marks every FT8 signal, and works out the bits until all checks agree. If they never do, it shows nothing. “From locator” is the square of about 100 km that the station names for itself. A long call, such as a special station’s, leaves no room for one. Then the app names the country that gave out the call, which its first letters tell, and the map puts the station somewhere in that country, as a cross.")
    static let ft4 = HowItWorks(name: "FT4", kind: "Four tones in turns of 7.5 seconds",
        idea: "FT4 is the quick relative of FT8, made for contests. Stations take turns of 7.5 seconds instead of 15, and send four tones that change 21 times a second. The messages are the same. The price for the speed is a wider signal that has to be a little stronger.",
        reading: "As with FT8, the app looks for the pattern that marks a signal at the end of each turn, and shows a message only if all its checks agree.")
    static let js8 = HowItWorks(name: "JS8, longer messages the FT8 way", kind: "Eight tones in turns of 15 seconds, frame after frame",
        idea: """
        JS8 sends like FT8: eight tones 6.25 Hz apart, 79 of them in each turn of 15 seconds, with the same kind of checks, so it works far below the noise too. But FT8 only has room for two call signs and a report. JS8 is for writing to each other.

        Each turn carries twelve characters, and a message takes as many turns as it needs. Each frame says whether it is the first or the last. Common letters get short codes, as in Morse code, and common words are sent as their number in a dictionary of 262,144 words, whichever is shorter. Some frames are fixed formats: a heartbeat says a station is on the air and listening, others ask how strong a signal arrives, or whom a station hears.

        There are three speeds: normal, fast with turns of 10 seconds, and slow with turns of 30, which reaches farther. Jordan Sherer, KN4CRD, made JS8 and its program, JS8Call.
        """,
        reading: "The app listens at all three speeds at once. At the end of each turn it looks for the pattern of tones that marks every frame, works out the bits until all checks agree, and reads what kind of frame it is. Frames on the same tone, turn after turn, belong to the same sender, so the app puts them together until the last one comes. When the receiver moves on before that, the message ends with “…”, and one whose beginning was missed starts with it.\n\nThe tables that say what the bits mean come from JS8Core, a library of JS8Call’s developers under the MIT licence.")
    static let wspr = HowItWorks(name: "WSPR, whispering around the world", kind: "Four tones, each held for 0.7 seconds",
        idea: "These stations don’t talk to each other. Each one only says who it is, where it is and how much power it uses, to find out how far that gets. It’s often less power than a night light takes, and it’s heard on other continents.\n\nThe trick is patience. Three facts, 50 bits, take almost two minutes to send. The four tones are 1.5 Hz apart, so all power is in a piece of the band narrower than a hair on the dial, and the receiver can collect each tone for a long time. The name is short for Weak Signal Propagation Reporter. It’s said like “whisper”.",
        reading: "Every transmission begins one second after an even minute, so the app listens for two minutes. Half of the bits are known in advance. It tries every frequency and beginning until that half fits, then follows the 2,000 most likely messages, bit by bit, and keeps the one that fits best. This works down to about 29 dB below the noise, far below what an ear can find.\n\nWSPR has no checksum, so a wrong message can slip through now and then.")
    static let psk31 = HowItWorks(name: "PSK31, typing to each other", kind: "One tone that turns around, 31 times a second",
        idea: """
        Two people type and read along, letter by letter. All they send is one steady tone. A tone is a wave that goes up and down, and 31 times a second there is a choice: go on as before, or turn the wave upside down. A turn is a 0, no turn is a 1.

        As in Morse code, common letters are short: an “e” is 11, a “Z” is 1010101101. Two zeros in a row never happen inside a letter, so they mark the gap between two. That is about as fast as most people type, and why capital letters take longer.

        For each turn the tone fades out and in again, because a sudden one would click far across the band. The whole signal is only about 60 Hz wide, and 30 conversations fit where one voice would be.

        PSK63 and PSK125 are the same at two and four times the speed. They are two and four times as wide, and need a stronger signal, because each turn has less time to be heard.
        """,
        reading: "The app looks for tones that turn 31, 63 or 125 times a second, anywhere in the 3 kHz it hears, and reads all of them at once. It doesn’t need to know where the wave began, only whether it looks like the moment before. There is no check for mistakes, so noise makes wrong letters. Where it can’t tell the turns from noise, the app shows nothing.")
    static let qpsk = HowItWorks(name: "QPSK31, PSK31 that mends itself", kind: "One tone with four phases, 31 steps a second",
        idea: """
        PSK31 has only one choice at each step: turn the wave upside down, or go on. Between the two there’s room for more, a quarter turn forwards or backwards. With four possible turns each step carries two bits instead of one, and the signal gets no wider.

        The second bit isn’t used for more speed, but for safety. Which of the four turns is sent depends on the newest bit and the four before it, so every bit leaves its mark on five steps in a row. If a crackle spoils one of them, the other four still tell what it was.

        It has a price. A quarter turn is harder to recognise than a half one, so a very weak signal that only fights with noise is better off with PSK31. Where signals fade and crackle, as they mostly do on short waves, QPSK31 makes fewer mistakes. Peter Martinez, G3PLX, made it together with PSK31. QPSK63 and QPSK125 are the same at two and four times the speed.
        """,
        reading: "The app looks for tones whose phase moves by quarter turns, 31, 63 or 125 times a second. Then it searches for the text that fits all these turns best, with the method Andrew Viterbi found in 1967. Noise alone fits a text to about 80 percent, so only what fits better than that counts. The strength has to agree too: it must go down to nothing where the phase turns around, and stay as it is where it goes on. The letters come two seconds late in QPSK31, because what is sent after each letter has to fit as well.")
    static let rtty = HowItWorks(name: "RTTY, radio teletype", kind: "Two tones, 45 steps a second",
        idea: """
        This is how typewriters talked to each other by wire in the 1930s, and amateurs still send it the same way, most of all in contests. Two tones, 170 Hz apart, take turns. By ear it warbles.

        Each letter begins with a step of the lower tone, then come five steps that say which letter it is, and one and a half of the upper tone, in which the machine had time to get ready for the next. Five steps make only 32 patterns, too few for letters and figures. So two of them mean “figures from now on” and “letters again”. If that one gets lost, “TOO” turns into “599”.
        """,
        reading: "The app looks for two tones at the right distance that take turns, and then for the rhythm of seven and a half steps. It weighs all letters of the last seconds together, so it notices when a change between figures and letters was lost. What isn’t certain appears as a low line.")
    static let olivia = HowItWorks(name: "Olivia, typing through the noise", kind: "4 to 32 tones, one at a time",
        idea: """
        Olivia is for writing to each other when hardly anything gets through. One of several tones sounds at a time, so by ear it’s a wandering tune. The usual kind has 8 tones within 250 Hz and plays 31 of them a second. Others have 4 to 32 tones and take up to 1,000 Hz.

        What makes it sturdy is how widely each letter is spread. A letter needs only 7 bits, but 64 are sent for it, one in each of 64 tones in a row. Several letters travel in the same tones at once. The patterns of any two letters differ in at least 32 of the 64 places, so even if 15 of them arrive wrong, the right letter is still the nearest one.

        The price is speed: with 8 tones it’s three letters every two seconds, slower than most people type. Pawel Jalocha, SP9VRC, invented it.
        """,
        reading: "The app tries every frequency in the 3 kHz it hears, and every moment at which a letter could have begun. Each time it compares the last 64 tones with the patterns of all 128 letters. Only where both are right does one pattern stand out from the others. The letters that were sent together appear together, once all of their tones have come.")
    static let mfsk = HowItWorks(name: "MFSK, an organ that types", kind: "16 tones, one at a time",
        idea: """
        MFSK is for typing to each other over long distances. One of 16 tones sounds at a time, so it’s a little like an organ looking for its tune. MFSK16 plays 16 of them a second and takes about 300 Hz, MFSK32 is twice as fast and twice as wide.

        Short waves often arrive on several paths at once, a little late or shifted against each other. That spoils signals like PSK31, whose phase has to be right. Here the receiver only needs to hear which tone is the loudest, and long tones leave time for the echoes to die away.

        Against crackles and short fades, every bit is sent as two, each a mixture of seven bits in a row, and the four bits of one tone come from moments up to two seconds apart. If a few tones are lost, the gaps are spread so thinly that the rest is enough to fill them. Murray Greenman, ZL1BPU, and Nino Porcino, IZ8BLY, invented it in 2000.
        """,
        reading: "The app looks for places where one of 16 tones stands out at every step. There it searches for the text that fits all the tones best, with the method Andrew Viterbi found in 1967. Some text fits even noise a little, so only one that fits almost perfectly counts. The letters come about four seconds late in MFSK16 and two in MFSK32, because their bits are so far apart. MFSK8, which is slower and has 32 tones, is read once RSID has announced it.")
    static let thor = HowItWorks(name: "THOR and DominoEX, steps instead of tones", kind: "18 tones, one at a time, and only the steps between them count",
        idea: """
        MFSK only works if the receiver is tuned to within a few hertz, and stays there. Radios warm up and drift. So these two don’t say anything with the tones themselves, only with the step from one tone to the next. If everything is 50 Hz too high, the steps are still the same, like a song that somebody sings in another key.

        There are 18 tones in a circle, and 16 different steps, enough for four bits each. Every step is made two larger than it has to be, so no tone ever comes twice in a row, nor the one right above it. An echo of the last tone that arrives late is then never mistaken for the next one. That helps most on evenings when short waves come straight down again from high above.

        DominoEX uses the steps for letters directly: one step for e or a space, two for capitals, and three for rare signs. The first step of a letter is always a small one and the others are large, so it’s clear where each letter begins. THOR uses the steps for the same doubled and spread out bits as MFSK, which makes it half as fast, but it can repair what gets lost.

        Steve Olney, VK2ZTO, had the idea of sending steps. Murray Greenman, ZL1BPU, and Con, ZL2AFP, made DominoEX of it in 2004, and Dave Freese, W1HKJ, made THOR.
        """,
        reading: "The app looks for places where one of 18 tones stands out, 11, 16 or 22 times a second, and then reads the steps in both ways. In THOR only a text that fits almost perfectly counts. DominoEX has no check for mistakes, but some steps never happen in it: none or just one tone up, and three large ones in a row. Where they do, it’s something else. The letters of THOR 11 come about six seconds late, those of DominoEX almost at once. The slower kinds, with 4, 5 or 8 steps a second, are read once RSID has announced them.")
    static let fsq = HowItWorks(name: "FSQ, short sentences to each other", kind: "33 tones, one at a time, and every letter is a step to the next tone",
        idea: """
        FSQ is made for chatting on one frequency that everybody in a group listens to, a little like text messages. Somebody types a sentence, and only when it’s finished does it go out as a whole.

        It uses 33 tones, 8.8 Hz apart. As in DominoEX, not the tone itself counts but how far it is from the last one, so it doesn’t matter if a radio is a little off. With 32 possible steps, one is enough for each small letter, the space and the full stop. Capitals, digits and signs take two. That’s why six tones a second or fewer are as fast as most people type.

        Most programs put the sender’s call sign before each sentence, and after it two characters calculated from that call sign. If they fit, the beginning was read correctly, and the programs can do things by themselves: show only what is meant for you, answer how well they hear somebody, or pass a message on.

        Con Wassilieff, ZL2AFP, and Murray Greenman, ZL1BPU, made FSQ in New Zealand in 2014. The name stands for Fast Simple QSO, and QSO is what amateurs call a conversation.
        """,
        reading: "Nobody says how fast they send, so the app doesn’t look for a rhythm. It searches for the line of steady tones that fits best to what it hears, with the method of Andrew Viterbi, and takes every step from one tone to the next as a letter. Only when the two characters after a call sign are right does it show the sentence. So noise never becomes a message, but sentences without a call sign at the beginning are missed.")
    static let mt63 = HowItWorks(name: "MT63, a choir of 64 voices", kind: "64 tones, all at once",
        idea: """
        MT63 sounds like rushing water, because 64 tones sing at the same time, side by side. In the usual kind they take 1,000 Hz and make ten steps a second. Others are half or twice as wide, and half or twice as fast.

        At each step a tone either turns its wave upside down or goes on as before, as in PSK31. One letter is sent as 64 such turns, one in each tone, but not all at the same moment: every tone has its own delay. So a letter is spread over the whole width and over several seconds. A crackle spoils only a little of many letters, and a whistle only one of the 64 tones.

        There are 64 patterns, and each can also be sent with every turn reversed. That makes 128, one for each letter, digit and sign. Any two of them differ in at least half of their turns, so up to 15 of the 64 can arrive wrong and the right letter is still the nearest.

        The price is room: MT63 takes as much of the band as thirty conversations in PSK31. And it needs patience, because a letter isn’t complete before its last tone has come. Pawel Jalocha, SP9VRC, who later invented Olivia, made it.
        """,
        reading: "The app looks for 64 tones at the right distance whose waves only turn around or go on, with every other tone half a step behind its neighbours. Then it collects the 64 turns of each letter and looks for the pattern that fits best. It tries the short and the long kind at once, and only one of them makes letters. In the usual width they come about three seconds late in the short kind and six in the long one. Letters that don’t fit clearly aren’t shown.")
    static let throb = HowItWorks(name: "Throb, two tones that swell and fade", kind: "9 or 11 tones, one or two at a time",
        idea: """
        In Throb every letter is a chord. One or two of nine tones swell together and fade again, then comes the next letter, so it sounds as if it were breathing. E is the highest tone alone, T the highest and the lowest together, and a break in typing is the middle tone alone, over and over.

        Soft edges keep the signal narrow: all nine tones fit into about 70 Hz, or 140 Hz in the fastest kind. And it’s slow. There is one letter a second, or two, or four. A slow tone lasts longer, so it can be weaker and still be found.

        ThrobX has eleven tones and always uses two of them. A space has two chords that take turns, so that several in a row can be told apart.

        There are no small letters, and nothing is sent twice, so what gets lost is lost. Lionel Sear, G3PPT, made Throb in 2000 and ThrobX in 2003.
        """,
        reading: "The app looks for places where the two strongest of the nine or eleven tones hold nearly everything that can be heard around them, one, two or four times a second. Other signals look like that for a moment as well. So it checks that the sound fades between two letters, because other modes go on there. It reads all the kinds that fit, keeps the one that makes the most sense, and shows it only if there are words. Which tones mean which letter was read from recordings whose text is known. They had letters and digits in them but no signs, so where a sign was sent there is a low line.")
    static let hell = HowItWorks(name: "Hellschreiber", kind: "One tone that draws letters, column by column",
        idea: """
        Other modes send a code for each letter, and the receiver has to know the code. Hellschreiber sends what the letter looks like. Each is drawn in seven narrow columns, from the bottom to the top, and the tone is on wherever there is ink. That makes 17½ columns a second, or two and a half letters.

        So there are no wrong letters. With much noise the paper gets dirty and the letters pale, but eyes are very good at finding letters in a mess.

        Rudolf Hell patented it in Germany in 1929. Teleprinters were complicated and expensive then, and his receiver had only two moving parts. News agencies used it until the 1980s. It printed the text twice, one line above the other: if the two machines didn’t run at quite the same speed, the text climbed slowly, but one of the two lines could always be read.

        Hell means bright in German, so some take the name for a description. It was simply his name. Amateurs brought his machines back to life, and today programs do the printing.
        """,
        reading: "Above and below the letters, some rows are always empty. The app looks for a tone that is silent 17½ times a second at the same moment, which hardly anything else does, and then knows where the columns begin. It follows them if the sender’s clock is a little fast or slow, so one line is enough. When somebody else answers after a pause, it looks for the columns again and begins a new strip. The app doesn’t turn the drawing into text. It shows it to you, with lines broken between the words, and keeps it with the pictures.")
    static let rsid = HowItWorks(name: "RSID, a signature tune", kind: "15 tones in 1.4 seconds that name what follows",
        idea: """
        Amateurs have invented dozens of ways to send text, and many of them sound alike. So some programs play a short tune first. It’s always 15 tones long, each tone has one of 16 pitches, and every way of sending has a tune of its own. Whoever knows the tunes knows what comes next, and on exactly which frequency.

        They are made with the mathematics that also repairs scratches on a CD, the Reed-Solomon code, which gives RSID its name. Any two tunes differ in at least 13 of their 15 tones, so one is still recognised when a few tones get lost. Patrick Lindecker, F6CTE, invented it in 2006.
        """,
        reading: "Where people type to each other, the app listens for these tunes all the time, and hears them down to about 15 dB below the noise. At least 11 of the 15 tones have to be right. If the app can read what was announced, it begins at that place. If it can’t, it says what it was.")
    static let packet = HowItWorks(name: "Packet radio and APRS", kind: "Two tones on narrow FM, 1,200 bits a second",
        idea: "A message is packed like a letter: who it’s from, who it’s for, the text, and a checksum. The bits become two tones, 1,200 and 2,200 Hz, as in old telephone modems. What counts is whether the tone changes or stays.\n\nAPRS is its best-known use. Stations send their position, the weather or a short message, and relays on hills repeat it so that it gets further.",
        reading: "The app follows the changes between the tones, finds where each packet begins and ends, and works out the checksum. If it doesn’t fit, the packet is thrown away.")
    static let meshCore = HowItWorks(name: "MeshCore, messages from radio to radio", kind: "Tones that slide, passed on by repeaters",
        idea: """
        Small, cheap radios, in a pocket or on a roof, make a network of their own, without the internet and without anybody who runs it. Whoever writes a message sends it to everybody in reach. A repeater that hears it sends it again, and so it goes from hill to hill. Each repeater adds a short mark, so the message shows how many have passed it on.

        The radios speak LoRa. A tone slides up through the whole width of the channel, and when it reaches the top it goes on from the bottom. What counts is where it begins. With 256 places to begin, each slide carries 8 bits and, in a channel 62.5 kHz wide, takes four thousandths of a second. A slide is so unlike noise that it’s found even when the noise is ten times stronger.

        Every message is encrypted, but not every one is secret. The key of the channel Public is published, and the key of a channel such as #boats is made from its name. Anybody can read along there. What somebody writes to one person, only those two can read. Now and then each station announces its name and, if its owner wants, its place. Everybody can read that, and a signature shows that nobody changed it.
        """,
        reading: "Receiving LoRa is covered by patents, so the app leaves that to a MeshCore radio on USB, which has a chip made for it. The radio tells the app which messages came in on its channels, which stations announced themselves, and how strong they were. An announcement whose signature doesn’t fit is left out. The app only listens: it never asks the radio to send.\n\nThe strength is that of the last hop. If a message came through repeaters, it tells how well you hear the last of them, not whoever wrote it.")
    static let acars = HowItWorks(name: "ACARS, text messages of airliners", kind: "Two tones on AM, 2,400 bits a second",
        idea: "Airliners and their companies exchange short texts: departure times, weather, reports about the engines. The bits travel as tones of 1,200 and 2,400 Hz on the same kind of AM signal that carries voices. The higher tone means that a bit is the same as the last one, the lower one that it isn’t.\n\nOne message takes less than a second. By ear it’s a short rasp.",
        reading: "The app follows the tones and works out the checksum of the whole message. If it fits, the text is shown with the aircraft and the flight.")
    static let airportWeather = HowItWorks(name: "METAR and TAF, the weather at airports", kind: "Groups of letters and figures, read the same everywhere",
        idea: """
        Airports measure the weather every half hour or every hour and write it down in a code that pilots read the same way all over the world. That is a METAR. A TAF is the forecast for the next hours, up to 30, in the same code. A SPECI is a METAR made in between, because the weather changed a lot.

        Each group has its place. First the airport, by four letters: the first one or two say where it is, E for northern Europe and L for southern, so ED is Germany and LI Italy, and K is the United States. Then the day and the time in UTC, the wind, how far one can see, the weather, the clouds, the temperature and the dew point, and the air pressure.

        24012G25KT means wind from 240 degrees, the south-west, at 12 knots, in gusts 25. Directions count from true north, and a knot is 1.852 km/h. Cloud heights are in hundreds of feet above the airport, so BKN025 is more than half the sky covered, 2,500 feet up. A forecast says what changes with BECMG, becoming, TEMPO, now and then, and FM, from.
        """,
        reading: "Airliners ask for the weather where they are going, and the answer comes by ACARS as text. Wherever a received text holds a report, the app finds it by its beginning: the four letters of an airport followed by a day and a time. It reads it group by group and writes each one out in words. A group it doesn’t know keeps its place, marked as not read.",
        table: [.init(what: "Code", value: "Means"), .init(what: "FEW, SCT", value: "1 or 2, or 3 or 4 eighths of the sky covered"), .init(what: "BKN, OVC", value: "5 to 7 eighths, or all of it"),
                .init(what: "CB, TCU", value: "Storm clouds, and clouds growing into showers"), .init(what: "RA, SN, DZ", value: "Rain, snow, drizzle"), .init(what: "BR, FG, HZ", value: "Mist, fog, haze"),
                .init(what: "SH, TS, FZ", value: "Showers, thunderstorm, freezing"), .init(what: "-, +, VC", value: "Light, heavy, nearby"), .init(what: "CAVOK", value: "10 km or more, no low clouds, no weather"),
                .init(what: "Q1013", value: "Air pressure, 1013 hPa"), .init(what: "NOSIG", value: "No big change in the next two hours")])
    static let planes = HowItWorks(name: "ADS-B, aircraft that say where they are", kind: "Pulses of half a microsecond at 1090 MHz",
        idea: """
        An airliner works out its position from navigation satellites and tells everybody around it, twice a second: position and height in one message, speed and direction in another, and its flight number every few seconds. Radar stations, other aircraft and you all hear the same.

        Everybody shares one frequency and nobody waits for a turn. So each message is very short, a tenth of a millisecond for 112 bits. A bit is one microsecond long: a pulse in its first half means 1, in its second half 0. If two messages collide, both are lost, but the next ones come in a moment.

        To save space, a position is only the place inside a zone about 700 km wide. Every other message uses zones of a slightly different size, and only one place on Earth fits both.

        Where somebody jams satellite navigation, an aircraft may not know where it is. It then says exactly that, and goes on sending its name, height and speed. The pilots have other ways to find theirs.
        """,
        reading: "The app looks for the four pulses at the start of every message, reads the bits and works out the checksum of 24 bits. From an aircraft it already knows, it can repair up to four wrong ones. These waves travel in straight lines, so you receive a plane 300 km away if it’s high and nothing is in between, but not one behind the next house.")
    static let masts = HowItWorks(name: "Phone masts", kind: "Flat blocks 5 to 20 MHz wide, between 700 and 1500 MHz",
        idea: """
        A phone mast sends towards the phones around it all the time, also when nobody calls: phones have to be able to find it. Each network sends on its own frequencies, bought at auction, in carriers of a fixed width. Phones answer on other frequencies nearby, far more weakly.

        LTE, 4G, and 5G spread what they send over hundreds of tones 15 kHz apart, all at once. Side by side they make a flat block that fills about nine tenths of its channel: 4.5 MHz of a 5 MHz channel, 9 of 10, 18 of 20. 3G sends one signal 3.84 MHz wide with soft edges. GSM, the 2G network, uses narrow carriers 0.2 MHz apart. So the width says which kind it is, but LTE and 5G look alike.
        """,
        reading: """
        Once an hour the receiver steps through the bands 0.6 MHz at a time, about 40 seconds in all, with its amplification held still so that the steps can be joined into one picture. The quietest twentieth of each range counts as the noise, and what stands more than 6 dB above it is a carrier. Its width, measured 6 dB below its middle, says what kind it is. Strength is how far it stands above the noise: the strongest come from the nearest mast, or from the one your antenna sees best.

        The app doesn’t read which network or which mast a carrier belongs to. Every carrier says so, but to read it a receiver first has to find the signals that mark where each frame begins and the block that says how the carrier is set up, and ways to do that are patented until the end of 2028. The app leaves out what is patented. rabbitsdr.com/lte explains how it works and how to read it with another program. Above 1766 MHz the RTL-SDR hears nothing, so the bands at 1800, 2100 and 2600 MHz, and 5G at 3.5 GHz, are out of its reach.
        """,
        table: [.init(what: "Band", value: "Masts send at"), .init(what: "700 MHz, band 28", value: "758 to 788 MHz"), .init(what: "800 MHz, band 20", value: "791 to 821 MHz"),
                .init(what: "900 MHz, band 8", value: "925 to 960 MHz, with GSM and 3G"), .init(what: "1500 MHz, band 32", value: "1452 to 1496 MHz, only towards phones")])
    static let ships = HowItWorks(name: "AIS, ships that say where they are", kind: "Two pitches, 9,600 bits a second",
        idea: """
        Large ships have to say by radio who and where they are, and many small ones do it too. In narrow waters they see each other this way behind a bend or in fog. Buoys and lighthouses also use it.

        Two channels are divided into turns of 27 milliseconds, 2,250 in a minute. Nobody hands them out. Each ship listens, picks a turn that is free, and announces which one it will take next, so that the others keep away from it.

        Fast ships send every two seconds, ships at anchor every three minutes. Name and destination come every six minutes.
        """,
        reading: "The app listens to both channels at once and finds the bits at five places within each, because it doesn’t know exactly when a ship begins. It shows a message only if the checksum fits. The destination is typed in by the crew, so it can be old or a joke.")
    static let navtex = HowItWorks(name: "NAVTEX, safety messages for ships", kind: "Two tones, 100 steps a second",
        idea: """
        Coast stations all over the world share this frequency, so they take turns of ten minutes. Their warnings and forecasts reach ships a few hundred kilometres away.

        Each letter is a pattern of seven steps between two tones, 170 Hz apart. In every pattern one tone comes four times and the other three times, so any other count must be a mistake. Each letter is also sent a second time, a third of a second later, so a short crackle does no harm.
        """,
        reading: "For every step the app compares both tones, and then puts the two copies of each letter together. Where it isn’t sure, it shows “_”. Letters can still be wrong, so this is not for navigation.")
    static let teletype = HowItWorks(name: "Teletype (RTTY)", kind: "Two tones, 50 steps a second",
        idea: "This is how telex machines talked to each other for most of the 20th century. Each letter has five steps, each on one of two tones, with one more step in front and one and a half behind to keep the machines together.\n\nFive steps give only 32 patterns, too few for letters and figures. So one pattern means “letters from here”, and another “figures from here”. If such a sign gets lost, what follows is nonsense.",
        reading: "For every step the app compares both tones. Where it isn’t sure, it shows “_”. There’s no second copy and nothing to check with, so a wrong letter can look right.")
    static let navy = HowItWorks(name: "Submarine radio", kind: "Two pitches 100 Hz apart, 200 bits a second",
        idea: "Sea water stops radio waves. Only very long ones get in, some ten to twenty metres deep. So navies talk to their submarines with waves 10 to 20 km long, from antennas on masts hundreds of metres high. The submarines only listen.\n\nThe signal glides between two pitches, without a jump, to fit many bits into little space.",
        reading: "The messages are encrypted. The app only checks the rhythm: multiplied by itself, such a signal leaves two thin lines exactly 200 Hz apart, and the hum of a power supply doesn’t.")
    static let beaconProject = HowItWorks(name: "International Beacon Project", kind: "Morse code and four dashes, each weaker",
        idea: "Eighteen stations around the world share this frequency. They take turns of ten seconds, so each one comes back every three minutes. It sends its call and then four long dashes: the first with 100 watts, the others with 10, 1 and a tenth of a watt.\n\nIf you receive one, short waves are travelling between there and you right now. If you can hear even the last dash, they do so very well.",
        reading: "The clock says whose turn it is. The app compares what arrives with the call of that station, so it recognises a beacon that is too weak for the ear.")
    static let unread = HowItWorks(name: "Data", kind: "Digital, not read by this app",
        idea: "Computers send short bursts of bits here. By ear they are a rasp or a click.", reading: "The app knows what this frequency is for, but can’t read this kind of signal yet.")

    // MARK: Pictures

    static let sstv = HowItWorks(name: "Pictures by radio (SSTV)", kind: "One tone whose pitch is the brightness",
        idea: "The picture is sent point by point and line by line, like a very slow fax. A pitch of 1,500 Hz is black, 2,300 Hz is white, and everything between is a shade. Short beeps at 1,200 Hz show where a line begins. The parts of each colour come one after the other.\n\nOne picture takes a minute or two, but it fits through any radio made for voices.",
        reading: "The first beeps name the format, so the app knows how many lines will come and how long each one takes. Then it measures the pitch all the time and paints it.")
    static let weatherMap = HowItWorks(name: "Weather map by fax", kind: "One tone, high for white and low for black",
        idea: """
        The weather service reads a finished map line by line, two lines a second, and turns each point into a pitch: 2,300 Hz for white, 1,500 Hz for black. Ships print it far out at sea, without any internet.

        First a rough tone of five seconds switches the fax machines on. Then come black lines, each with a short white pulse, for half a minute. They show the machine where a line begins. After the map, another rough tone switches it off again. A map takes ten to twenty minutes.

        The thin lines join places with the same air pressure. Where they crowd together, the wind is strong. H and T mark high and low pressure, because T stands for Tief, the German word for low. Thick lines with half circles are warm fronts, those with triangles cold fronts.
        """,
        reading: "The app follows the white pulses to learn where a line begins and how long it takes. This has to be very exact, or the whole map leans to one side. Then it measures the pitch 3,600 times a second and paints it. If you tune in halfway, it looks for the strip that stays white from line to line: that’s the edge of the paper.")
    static let orbits = HowItWorks(name: "Satellites on their way", kind: "Where they are, worked out from their orbits",
        idea: """
        A satellite falls around the Earth all the time. The ones shown here fly 400 to 1,500 km up and need about an hour and a half for one round. Meanwhile the Earth turns below them, so every round leads over other places, and a few times a day one of them comes over you.

        Their waves travel in straight lines, so you receive a satellite only while it’s above your horizon, for five to twenty minutes. The circle on the globe is the part of the Earth that can receive it at this moment. When the circle reaches you, the pass begins.

        A satellite that comes towards you is heard a little above its own frequency, and one that flies away a little below, like the siren of a passing ambulance. At 437 MHz that is up to 10 kHz.
        """,
        reading: "Radar measures the orbits every day. From these the app works out where each satellite is now, to within some ten kilometres, and how that looks from your place. None of this is received, so a satellite on the globe may be silent. Which ones still work is known from the reports of radio amateurs.")
    static let weatherSatellite = HowItWorks(name: "Weather satellite (LRPT)", kind: "Digital, 72,000 steps a second with two bits each",
        idea: """
        The satellite flies 820 km up and scans the strip of Earth below it, line by line. It sends what it sees at once, to anybody who listens. Nothing is stored for you, so you get the part that you and the satellite can both see.

        The bits are in the position of the wave: each step shifts it to one of four places. Every bit goes out twice in disguise, and further bytes are added for repairs, because the satellite has only a few watts and is never closer than 820 km.
        """,
        reading: "The satellite’s speed changes the pitch of its signal, as with a passing ambulance, and the app follows that. It works out the steps of the wave, repairs mistakes, and puts the picture together strip by strip.\n\nIt looks for them about once a minute while one should be in the sky, but not while you listen live or the receiver stays with the sensors. During a pass, up to a quarter of an hour, nothing else is received.\n\nKeep the antenna away from the \(ThisComputer.name)’s power adapter, which can make noise on the satellites’ frequency. With the Airspy the app keeps one processor core busy as well, because that can make the adapter quieter.")

    // MARK: Voices and music

    static let radio = HowItWorks(name: "FM radio", kind: "FM, about 200 kHz wide, with data (RDS)",
        idea: """
        The sound moves the station’s frequency up and down, by up to 75 kHz. Most noise changes the strength instead of the frequency, and an FM receiver ignores strength. That is why FM sounds so clean.

        Above the sound, too high to hear, there is more: a tone at 19 kHz that announces stereo, then the difference between left and right, and at 57 kHz a slow stream of data called RDS, with the station’s name and what it is playing.
        """,
        reading: "The app turns the changes in frequency back into sound. For the name it takes out the part at 57 kHz and reads its 1,187.5 bits a second. They come in groups with check bits, so it knows which ones arrived intact.\n\nFM stations play all day, so the app doesn’t record them. It goes to a new one once, for its name, and Tune In plays it live.")
    static let broadcast = HowItWorks(name: "AM radio", kind: "AM, about 9 kHz wide",
        idea: "The sound makes a steady carrier stronger and weaker. It’s the oldest way to send speech, and so simple that a crystal radio receives it without a battery. The price is noise, because every crackle changes the strength too.\n\nShort waves bounce off layers high in the air and come down far away. Medium and long waves do that mainly after dark, so in the evening distant stations appear.",
        reading: "The app follows the strength of the carrier and plays its changes.")
    static let airband = HowItWorks(name: "Airband", kind: "AM voice, a few kHz wide",
        idea: "Pilots and controllers still use AM, the oldest kind of voice radio, for a good reason. If two talk at once, you hear both or at least a whistle. With FM the stronger one would silently cover the other.\n\nThese waves travel in straight lines. High up, an aircraft can be heard from hundreds of kilometres away, while the controller on the ground may be hidden behind the next hill.",
        reading: "The app follows the strength of the carrier and plays its changes. It stays quiet until somebody talks.")
    static let airport = HowItWorks(name: "ATIS, the airport’s recorded information", kind: "AM voice, repeated all day by a machine",
        idea: """
        Before landing or taking off, pilots need to know the weather at the airport and which runway is in use. A machine reads it out again and again on a frequency of its own, so that nobody has to ask the controller.

        Each new version gets the next letter of the alphabet: Alpha, Bravo, Charlie. A pilot who calls the controller and mentions Charlie shows that they heard the latest one. QNH is the air pressure to set the altimeter to.
        """,
        reading: Transcriber.isPossible ? "The app recognises it by words such as temperature, runway and visibility. Your Mac writes it down and often mishears radio, so never use it for flying."
            : "It plays like any other voice. What one hears on the radio is easily misunderstood, so never use it for flying.")
    static let sideband = HowItWorks(name: "Single sideband", kind: "Half of an AM signal, about 3 kHz wide",
        idea: "An AM signal holds the voice twice, once on each side of a strong carrier that itself says nothing. Single sideband sends only one of the copies and leaves the carrier out. All the power goes into the voice, and it needs half the space. That’s why hams, ships and aircraft use it over long distances.\n\nBy custom, hams use the lower side below 10 MHz and the upper side above.",
        reading: "The app puts the missing carrier back at the frequency you see. If that’s a little off, voices sound like ducks or giants. Use − and + until they sound natural.")
    static let narrow = HowItWorks(name: "Narrow FM", kind: "FM voice, 10 to 16 kHz wide",
        idea: "The voice moves the frequency up and down by a few kHz. This is what walkie-talkies, harbours, firms and hams use over short distances. It sounds clean as long as the signal is strong enough, and then turns into noise quite suddenly.",
        reading: "The app turns the changes in frequency back into sound. Without a signal there would be only loud noise, so it stays quiet until somebody talks.")
    static let citizens = HowItWorks(name: "CB radio", kind: "FM or AM voice, 40 channels around 27 MHz",
        idea: """
        CB stands for citizens’ band: radio for everybody. Hams pass an exam and get a call sign. Here anybody can buy a radio and talk, in most of Europe without a licence or a fee. Truck drivers, farmers and hobbyists share 40 channels, most of them with 4 watts. Channel 9 was meant for emergencies, and drivers often meet on channel 19.

        That usually reaches between a few kilometres and a few dozen. But these waves are almost short waves. When the sun is very active, the upper air sends them back to the ground, and the same small radio is heard a thousand kilometres away.
        """,
        reading: "Most of Europe talks in FM here, some countries in AM, and nothing on the air says which. So the app listens both ways at once and keeps what the signal shows. In AM the voice makes the signal stronger and weaker, in FM it pushes the frequency up and down while the strength stays. Noise does both alike, so the app compares the two every hundredth of a second, and a fifth of a second of a voice is enough, if it is about four times stronger than the noise. Until then the channel says “FM or AM?”. From then on it is recorded and tuned in the way it showed. Some people use single sideband instead: then tune in and choose LSB or USB. Toys, remote controls and power supplies also send around 27 MHz, so not every signal here is a person.")
    static let repeater = HowItWorks(name: "Ham radio repeater", kind: "FM voice, sent again from a high place",
        idea: """
        A walkie-talkie reaches a few kilometres, because houses and hills are in the way. A repeater stands on a tower or a mountain. It listens on one frequency and at the same moment sends what it hears on another, so people who could never hear each other can talk. You hear both sides of the conversation, and for a moment after each turn only the repeater itself.

        Several repeaters share each frequency, far enough apart not to disturb each other. Many send a low tone all the time, known as CTCSS, somewhere between 67 and 254 Hz. Radios filter it out, so people don’t notice it, but it tells which repeater this is. Often a radio has to send the same tone before the repeater lets it in.

        By law a repeater has to say who it is. Most do it every few minutes with their call sign in Morse code.
        """,
        reading: "The app looks at these frequencies more often than at others, and stays until nobody has answered for half a minute. It measures the low tone once a second and compares it with the 50 usual ones. It shows a call sign only after reading the same one twice. If somebody presses keys on their radio to control the repeater, it writes those down too.\n\nSome repeaters never send their call sign where the app happens to listen. Then it watches how each turn ends. When somebody lets go of the button on a radio, the radio stops sending at once. A repeater goes on sending for a second or more, in case the next one answers. After three turns that end like that, the app calls it a repeater.")
    static let digitalVoice = Date() >= DigitalVoice.dmrFrom ? digitalVoiceWithDMR : digitalVoiceWithoutDMR
    private static let digitalVoiceWithDMR = HowItWorks(name: "Digital voice", kind: "DMR, D-STAR or Fusion: a voice sent as numbers",
        idea: """
        These radios don't send the voice itself. They send numbers that describe it, 4,800 symbols a second. On an ordinary radio that sounds like a hoarse buzz. A radio of the same kind turns the numbers back into a voice. The code for that, called AMBE, belongs to one company, so the app doesn't play it.

        Three kinds are used on the ham bands. DMR comes from radios for businesses and fits two conversations on one frequency, taking turns of 30 thousandths of a second each. D-STAR was designed by Japanese radio amateurs, and Fusion by Yaesu, a maker of radios. Many of these repeaters are connected over the internet, so the person speaking may be on another continent.

        On DMR every radio has a number of up to 8 digits. Radio amateurs get theirs from RadioID.net. A speaker picks a talkgroup rather than a person, and every radio set to that talkgroup hears them, on this repeater and on the ones linked to it.
        """,
        reading: "Each kind sends a fixed pattern at fixed moments: DMR every 30 thousandths of a second, Fusion every tenth and D-STAR every 0.42 seconds. The app looks for these patterns and only believes them when they keep their rhythm. DMR uses one pattern for repeaters and another for radios. Next to it comes a colour code from 0 to 15, which keeps neighbouring repeaters apart.\n\nDMR also says who is speaking. The voice of each turn comes in rounds of six bursts, 0.36 seconds in all. The first holds the pattern, and the next four carry a quarter each of a short message: the number of the speaker's radio, and the talkgroup or radio they are calling. Some radios and networks send in the same place, in turn, the name the owner set, up to 31 letters, and sometimes where the radio is. The app puts the quarters together, mends one wrong bit in each of their seven rows, and believes them only when their checksum agrees. Before the voice comes a header that says the same again. The app leaves it closed, because the way its contents are checked is patented until 2027.\n\nD-STAR slowly sends call signs and a short text alongside the voice, and the app reads them. A radio with GPS can also send where it is that way, as an APRS position or as the lines a GPS receiver writes. The app shows the position only when its check agrees, or when the same line comes twice.")
    /// Until the app looks for DMR, see `DigitalVoice.dmrFrom`.
    private static let digitalVoiceWithoutDMR = HowItWorks(name: "Digital voice", kind: "D-STAR or Fusion: a voice sent as numbers",
        idea: """
        These radios don't send the voice itself. They send numbers that describe it, 4,800 symbols a second. On an ordinary radio that sounds like a hoarse buzz. A radio of the same kind turns the numbers back into a voice. The code for that, called AMBE, belongs to one company, so the app doesn't play it.

        D-STAR was designed by Japanese radio amateurs, and Fusion by Yaesu, a maker of radios. Many of these repeaters are connected over the internet, so the person speaking may be on another continent.
        """,
        reading: "Each kind sends a fixed pattern at fixed moments: Fusion every tenth of a second and D-STAR every 0.42 seconds. The app looks for these patterns and only believes them when they keep their rhythm.\n\nD-STAR slowly sends call signs and a short text alongside the voice, and the app reads them. A radio with GPS can also send where it is that way, as an APRS position or as the lines a GPS receiver writes. The app shows the position only when its check agrees, or when the same line comes twice.")
    static let dab = HowItWorks(name: "DAB, digital radio", kind: "1,536 carriers side by side",
        idea: "One block carries a dozen or more stations at once, as data on 1,536 thin carriers, 1.5 MHz wide together. Every 96 milliseconds a frame begins with a moment of near silence, by which a receiver finds it. Then each carrier turns a little from one moment to the next, and which way it turns carries two bits. Bits that follow each other go on carriers far apart and are sent at different moments, and spare bits let the receiver mend what is lost, so an echo off a hill or a passing fade doesn’t spoil anything. The start of each frame says which stations there are and what they are called. The rest is their sound, a slice of each in turn.",
        reading: "An RTL-SDR takes in 2.3 MHz at once, enough for a whole block. When the receiver takes its turn at radio stations, it stays with one block for up to 25 seconds, each block every quarter of an hour at most. It reads the name of the block and of its stations, and the text that DAB+ stations send along with their sound, often the song and who sings it. Then each station has a row of its own" + (DABSound.isPossible ? ", and Tune In plays it.\n\nDAB+ codes its sound as AAC, like many music files, but in blocks of 960 samples instead of the usual 1,024, and the Mac’s decoder refuses those. The numbers in a block are written the same way, there are only fewer of them. So the app tells the decoder it gets the usual kind. Each block then comes out 1,024 samples long: the same sound, stretched by a fifteenth. Played that much faster, it is exactly right.\n\nThe sound needs a much cleaner signal than the names. These come round again and again, so a few good pieces are enough, while the sound has to arrive almost whole. The old DAB codes its sound differently and isn’t played." : ".\n\n" + DABSound.whyNot) + " The Airspy HF+ takes in 0.77 MHz at once, too little for a block.")

    static let plan = HowItWorks(name: "How the receiver shares its time", kind: "One receiver, taking turns",
        idea: "All of this is in the air around your antenna at the same time, day and night. But a receiver hears only a small piece of it at once, less than a hundredth of the whole. So the diary isn’t complete. It tells what was sent while the receiver happened to be there.\n\nHow often something can be heard decides how long to wait for it. Planes send twice a second, so a few seconds are enough. A thermometer sends about once a minute, so the receiver has to stay that long. People talk whenever they like.",
        reading: "The receiver goes round: planes, voices, messages, sensors, new signals, ships, beacons, radio stations. A round takes some minutes, and most of it goes to voices. Sensors, planes and ships have every other round, because they take long and come back anyway. In the round between, their time goes to voices. When somebody talks, it stays until they have finished, however long that takes, if you left that on. Switch off what doesn’t interest you, and the others have their turn more often. Stay Here keeps it with one of them, until you press Take Turns.\n\nOnly news gets a line in the diary: a thermometer when the temperature has changed, a station on FT8 when it wasn’t heard for six hours, a plane once an hour.\n\nThe lines stay as long as your recordings. Only those about cars are gone when you quit. Planes and ships want everybody to know where they are, but nobody who drives by knows that their tyres can be heard.")

    static let antenna = HowItWorks(name: "Your antenna", kind: "How long, at what angle, and where",
        idea: "An antenna is a piece of metal in which passing waves stir a tiny current. It does that best when its length suits the wave. The usual antenna for these receivers has two arms, and each should be about a quarter of a wavelength. The wavelength in metres is 300 divided by the frequency in MHz. An arm comes out a little shorter than the exact quarter: about 7,100 divided by the frequency, in centimetres.",
        reading: "The app can’t see your antenna, but it lets you compare. On the Aircraft page, press Stay Here and wait ten minutes. Note how many planes it hears and how far away the farthest is. Then change one thing, the length, the angle or the place, and do it again. The Strength column says by how many dB each plane stands above the noise, and 3 dB more is twice as strong.\n\nTo learn whether a signal comes from outside at all, unplug the antenna. What stays is made in the receiver or the computer.",
        table: [Row(what: "To hear", value: "Each arm"),
                Row(what: "Planes, 1090 MHz", value: "6.5 cm"),
                Row(what: "Sensors, 868 MHz", value: "8 cm"),
                Row(what: "Sensors and remotes, 433 MHz", value: "16.5 cm"),
                Row(what: "DAB digital radio, 174 to 240 MHz", value: "34 cm"),
                Row(what: "Ships, 156 to 162 MHz", value: "45 cm"),
                Row(what: "Radio amateurs, 145 MHz", value: "49 cm"),
                Row(what: "Weather satellites, 137 MHz", value: "53 cm"),
                Row(what: "Pilots, 118 to 137 MHz", value: "57 cm"),
                Row(what: "FM radio, 88 to 108 MHz", value: "71 cm"),
                Row(what: "CB radio, 27 MHz", value: "2.6 m")],
        more: """
        Within a tenth either way is close enough. For receiving, the wrong length costs less than you’d think: a few dB, which a strong signal doesn’t notice. It counts for weak ones, such as planes far away, a satellite low over the horizon or a CB station across town. No single length suits everything the app goes round, from 27 to 1090 MHz, so set it for what you care about most. Around 50 cm an arm is a good middle for pilots, ships and radio amateurs. Many kits come with a short pair of arms and a long pair: the short pair is for sensors and planes.

        Stand it upright. The antennas of planes, ships, walkie-talkies, CB radios, most radio amateurs and most DAB transmitters are upright too, so their waves are vertical, and an antenna turned the same way often hears them ten times stronger than one lying flat. Upright, it hears all around equally well.

        Weather satellites are the exception. They pass overhead, where an upright antenna hears least. For them, lay it flat, open the arms to a V of about 120°, 53 cm each, and turn it so that it lies north and south. Never fold the arms towards each other into a narrow V: the closer they come, the more the two cancel out.

        Where it stands counts more than all of this. Higher is better, at a window better than behind a wall, and outside better than in. Metal blinds, coated glass and concrete with steel in it hold a lot back. Keep it away from the computer, USB 3 ports and cables, chargers and LED lamps, which all send noise across the dial. Use a cable rather than plugging the receiver in right beside the Mac.

        Short wave, below 30 MHz, wants much more: a wire of 5 to 10 metres, out of a window or along a fence, does far better than any telescopic arms.
        """,
        readingTitle: "What the app shows")

    static let reach = HowItWorks(name: "How far waves travel", kind: "Straight, along the ground, or by way of the sky",
        idea: "Above about 30 MHz a wave travels nearly straight, like light. You receive what your antenna could see if nothing were in the way. The Earth is round, so a transmitter on a mast of 100 m is below your horizon after some 50 km. A plane at cruising height can be heard over 400 km, and a satellite over thousands.\n\nBelow that, waves have two more ways. Long and medium waves follow the ground for hundreds of kilometres. Short waves go up to the ionosphere, layers high in the air that the sun has charged, and come down again far away, sometimes after several such jumps. So what you hear changes with the hour, the season and the spots on the sun. Towards noon the higher short waves go farthest. After dark it’s the lower ones, and medium wave stations from far away appear.",
        reading: "The app knows the frequency, so it knows how a signal most likely came, and sorts its pages by that. 30 MHz is a rule of thumb and not a border. CB radio at 27 MHz is mostly the neighbourhood, but on some days it’s another continent, and in some weather FM stations from several hundred kilometres away come in.\n\nWireless thermometers and tyres send with a few thousandths of a watt, from inside a house or a wheel. That ends after a hundred metres or so.\n\nPeople and computers use every kind of wave, so those pages have signals from near and far.")

    static let unknown = HowItWorks(name: "Signals nobody can name", kind: "Mostly interference from the house",
        idea: "Not everything on the dial is a transmitter. Chargers, LED lamps, computers, power supplies and solar inverters switch current on and off thousands of times a second, and each switch sends out a little radio wave. Many of them land where no service is planned, as a steady tone, a buzz or a wide hiss that comes and goes with the device.",
        reading: "The app knows what each part of the dial is used for. A signal where no single use is planned, with no sound or data it can read, ends up here. Switch off a device in the house and see whether one goes away. Now and then it is a real transmitter, at a place the band plan doesn’t name.")

    /// Everything the app can explain, for the page where it's all together.
    static let groups: [(name: String, all: [HowItWorks])] = [
        ("The air and the receiver", [reach, antenna, plan, finding, ownTone, unknown]),
        ("Voices and radio stations", [radio, broadcast, dab, narrow, citizens, sideband, repeater, digitalVoice, morse]),
        ("Aircraft and ships", [planes, airband, airport, acars, airportWeather, vor, landing, beacon, ships, navtex]),
        ("Phones", [masts]),
        ("Satellites and pictures", [orbits, weatherSatellite, sstv, weatherMap]),
        ("Messages and data", [ft8, ft4, js8, wspr, psk31, qpsk, rtty, olivia, mfsk, thor, fsq, mt63, throb, hell, rsid, packet, meshCore, teletype, navy, unread]),
        ("Beacons and clocks", [dcf77, rwm, clock, standard, beaconProject]),
        ("Around the house", [thermometer, tyre, remote]),
    ]

    // MARK: At 433.92 MHz and the other gadget bands

    static let thermometer = HowItWorks(name: "Wireless thermometers", kind: "One frequency, switched on and off",
        idea: "A cheap thermometer has no receiver. It can’t know whether anybody heard it, so it sends its reading every minute or so, several times in a row, and hopes for the best.\n\nIts transmitter flashes like a torch. In many types all flashes are equally long, and the dark between them is the message: one millisecond for 0, for example, and two for 1. Some 40 bits hold the sensor’s number, the temperature and often the humidity.",
        reading: "The app measures each flash and each pause and compares them with the formats it knows. It believes a reading only if the checksum fits, or, for types without one, if the same message arrives several times. Click a thermometer to see and hear its last message.")
    static let finding = HowItWorks(name: "Finding a transmitter", kind: "By how strongly it arrives",
        idea: "A transmitter gets stronger as you come closer: in the open by 6 dB each time the distance halves, so the last metre changes more than all the rooms before it. Indoors, walls, metal and your own body change it as well, and a step to the side can make 10 dB. So compare places by several transmissions, hold the antenna the same way each time, and don’t expect a distance.\n\nA thermometer saves its battery and sends for about a second each minute. In between there is nothing to measure. Stand still until it has sent, then go on.",
        reading: "A receiver normally turns itself down for strong signals, so that everything sounds equally loud. Then every place looks the same. For the search the app turns it up and down itself, in steps of a known size, and adds what it took away, so the number keeps growing. This needs an RTL-SDR.\n\nVery close, even the lowest step may be too much. Then unscrew the antenna: without it, only what is almost touching the receiver is still strong.")
    static let remote = HowItWorks(name: "Remote controls", kind: "On and off, a few hundred millionths of a second at a time",
        idea: "The remote of a gate or a garage, a doorbell button or an alarm sensor sends a code for as long as its button is held, again and again. Each bit is a flash of the transmitter: a short one for one value, a long one for the other. Cheap remotes send a fixed code, the same at every press, so anybody who records it once can send it again. Better ones send a rolling code: part of it is new at every press, worked out with a secret that only the remote and its receiver share, so a copy opens nothing.",
        reading: "The app recognises the timing of the common chips: the EV1527 and PT2262 for fixed codes and KeeLoq for rolling ones. It never shows or keeps the code. It tells remotes apart by a number made from the code and a secret that changes each time the app starts, so it can’t be turned back into the code. It listens at 433.92 MHz most of the time, and also at 868.3 MHz, used in Europe, and 315 MHz, used in America and Japan, because gadgets travel.")

    static let tyre = HowItWorks(name: "Tyre pressure sensors", kind: "Two frequencies, 20,000 steps a second",
        idea: "Inside each wheel sits a sensor with a small battery that has to last for years. So it wakes up only now and then, more often while the wheel turns, and sends for a hundredth of a second: its number, the pressure and the temperature. The car knows the numbers of its own wheels, and a garage has to teach it the new ones when the sensors are replaced. Nothing in the message says which make or model the car is.\n\nThe two frequencies don’t simply stand for 0 and 1. The frequency jumps at the beginning of every bit, and for a 0 once more in the middle. So the receiver can keep in step by the jumps, and it doesn’t matter if it mixes the two frequencies up. Engineers call this differential Manchester code.",
        reading: "The app follows the jumps between the two frequencies and shows a tyre only if the checksum fits. So far it knows the type that Toyota and some others use. Its number has 32 bits, written as eight digits from 0 to F. Click the number to see and hear the last message.")
}

/// The eight directions of a compass.
enum Compass {
    static func name(_ degrees: Double) -> String {
        ["north", "north-east", "east", "south-east", "south", "south-west", "west", "north-west"][Int((degrees / 45).rounded()) % 8]
    }
}
