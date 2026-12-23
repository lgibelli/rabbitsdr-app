# RabbitSDR on Linux and Windows

The Mac app is made from `project.yml`. For Linux and Windows there is a Swift package, `Package.swift`, with the same core and the same tests. There is one core: a new decoder works everywhere without extra work.

## The shape of it

- **A program without a window.** `rabbitsdr` runs beside the antenna and serves a page to the browser, on Linux, Windows, a telephone or a tablet. By default only the computer it runs on can open the page.
- **`Core/`** is shared, and so is the app's own model, `App/AppModel.swift` with the files it needs: what the receiver does and when, the diary, recordings and messages. Only what is seen is new.
- **`Portable/Accelerate/`** has the functions of Apple's maths library that the core calls, under the same names, written for this project. Linux and Windows get it as the module `Accelerate`, so the decoders need no change. The Mac goes on using Apple's. There every function is compared with Apple's by the tests, and with `RABBITSDR_PORTABLE_MATHS=1` in front of `swift build` or `swift test` the whole core uses ours instead, so the app's own tests can be run with it. `RABBITSDR_SPEED=1` and `--filter SpeedTests` print how long both take.
- **`Portable/CReceivers/`** gives Swift the C code: ft8_lib, and the receivers over USB. On a Mac that is IOKit, elsewhere libusb.
- **`Server/`** has the program: its web server, what it tells the page, and the page itself in `Server/Web/`.

## Receivers

- **On Linux** the package needs `libusb-1.0-0-dev`. Ordinary users may use the receivers once `packaging/linux/60-rabbitsdr.rules` is installed; the file says how. Linux has a television driver for the RTL-SDR, which steps aside while RabbitSDR has the receiver and gets it back afterwards.
- **On Windows** see [windows-usb.md](windows-usb.md), for users and for whoever builds it.
- **On a Mac** the package reaches them over IOKit like the app. `RABBITSDR_LIBUSB=1 swift build …` uses Homebrew's libusb instead.
- **Plugged in and out:** `Receiver.watch { … }` calls back at once where libusb notices it, and every two seconds in any case. It calls on a thread of its own, so go to the main thread from there. `Receiver.connected` only reads a list and is cheap.
- **Tests without a receiver:** `scripts/test-receivers.sh` tries the C code on a made-up libusb, also with the address and thread sanitizers. `RABBITSDR_LIBUSB=fake swift test -c release -Xswiftc -enable-testing --filter ReceiverUSBTests` does it with the core on top. Real receivers are never touched. Use a `--scratch-path` of its own for each value of `RABBITSDR_LIBUSB`.

## Running it

`rabbitsdr` prints where its page is and, where there is a desktop, opens it. `rabbitsdr --help` lists the options: `--demo`, `--port`, `--data`, `--open-to-network`, `--no-browser`, `--version`. Ctrl-C or SIGTERM ends it; what is being recorded is finished first.

Everything it keeps is in `~/.local/share/rabbitsdr` on Linux (or `$XDG_DATA_HOME/rabbitsdr`) and in `%LOCALAPPDATA%\RabbitSDR` on Windows. On a Mac it starts only with `--data`, so that it never touches what the app keeps.

One program at a time uses a folder: it holds a lock on the file `lock` in it, and a second one says so and ends. The system lets go of the lock however the program ends, so a file that is left behind is no obstacle.

## Who gets in

- It listens on 127.0.0.1 alone. With `--open-to-network` everybody on the network can ask for the page, and has to type the password the program prints. The connection isn't encrypted, so that is for the network at home.
- Every request has to come under a name this computer really has, and not from another web site. Whatever changes something is a POST with a token that only the page knows.
- Files are found by their name in a list, recordings by their number. Nothing a browser sends becomes part of a path.
- What comes from the air is text, never HTML: the page is built out of elements, and its policy forbids any script but its own files. The only thing it loads from elsewhere are OpenStreetMap's pictures, while a map is open.
- Every request has limits: its size, how long it may take, and how many connections one computer may have.

`Server/Tests` asks a running server all of this, with the demo and never with a real receiver.

## The files of the page

`Server/Web/` is plain HTML, CSS and JavaScript, without a build step: what is there is what the browser gets. `core.js` talks to the program, `ui.js` builds elements, `app.js` is the frame around the pages, and each group of pages has a file. The program sends its state whenever that changes, with a number for each kind of list; a page asks again for its list when that number has changed. The sound and the waterfall come as one long answer.

## What differs from the Mac app

| | Mac | Linux and Windows |
| --- | --- | --- |
| Recordings | AAC in .m4a | FLAC, which needs no licence and which browsers play |
| Writing down what people say | macOS | Not at first |
| Telling speech from other sounds | macOS | A simpler measurement of our own |
| Sound of DAB+ stations | the decoder of macOS | Not at first: AAC needs a decoder the system brings along |
| Pictures | ImageIO | A PNG writer of our own |
| Signatures of MeshCore stations | CryptoKit | Ed25519 and SHA-2 of our own, only to check signatures and for the demo |
| Serial ports | IOKit | `/sys` and `/dev/serial/by-id` on Linux, the registry on Windows |
| Voices in the demo | macOS speaks | A small robot voice of our own |
| Your place | A town, a locator or degrees | A locator or degrees |
| Satellites | A globe | A flat view of the sky above you |
| Only on the Mac for now | | Replaying the planes of a day, Find It, comparing clocks, Morse code that lights up as it plays, photos of planes, the amber and the glowing display |

Each of these has one file in `Core/`: `SoundFile`, `SpeechJudge`, `PictureFile`, `Signatures`, `SerialPortElsewhere`, `DemoVoice`, `DemoPen`, `XZ`. The rest of the core doesn't know where it runs. What is ours is compiled on a Mac too, so that the tests can compare it with what macOS does.

## Trying it on a Mac

With `RABBITSDR_PORTABLE=1` the package leaves out Apple's frameworks and uses what Linux and Windows get:

```
RABBITSDR_PORTABLE=1 swift test -c release -Xswiftc -enable-testing --scratch-path .build/portable
```

It takes a scratch path of its own, because the two kinds of build don't mix. In the code this is the condition `PORTABLE`, as in `#if canImport(AVFoundation) && !PORTABLE`. It doesn't show what is missing in Foundation on Linux and Windows; only a build there does.

## Telling speech from other sounds

`OwnJudge` in `Core/SpeechJudge.swift` measures pitch, loudness and shape in stretches of 1.5 seconds, and a small network of twelve nodes weighs them. It was fitted to the app's own robot voice in many variations and to made-up noise, tones, data and music, all sent through a simulated radio. Of some twenty such fits the one was taken that, on a first set of voices and sounds, took the fewest other sounds for speech and agreed with macOS about as well as the best.

That set flatters it, so it was compared once more with the classifier of macOS on sounds that had no part in this, and not changed afterwards:

| | Same answer in stretches of 1.5 s | Same verdict on whether somebody talks |
| --- | --- | --- |
| 30 new lines in 20 languages by the Mac's voices, in FM, AM and SSB, two in five weak or fading | 868 of 1,073 (81 %) | 130 of 150 |
| 20 minutes of new noise | 1,560 of 1,560 | 20 of 20 |
| New tones, Morse code, data, music and machines | 1,142 of 1,176 (97 %) | 80 of 84 |

Of the 150 sounds with speech, ours found 131 and macOS 125. They miss different ones. The four others it took for speech were two buzzes that come and go, quick music and a pump; macOS was right about all of them. On what the demo sends the two agree nearly always, but the demo was part of the first set. If the Mac speaks there instead of the robot, ours misses the line in AM about every second time, and now and then another. `testAgreesWithTheMac` compares them there.

All of this is simulated. It has not been tried on what a real receiver hears.

## Packages, and what GitHub tests

- **Linux:** `packaging/linux/package.sh` makes a `.deb` for Debian, Ubuntu and Raspberry Pi OS and a `.tar.gz` for others. They bring the udev rules, an entry in the menu and a service: `systemctl --user enable --now rabbitsdr` starts RabbitSDR whenever you sign in, and after `sudo loginctl enable-linger $USER` also when nobody does. They are made on Ubuntu 22.04 and need a C library at least as new as its.
- **Windows:** `packaging\windows\package.ps1` makes an installer, which needs no administrator, and a `.zip`. The program has no window. An icon beside the clock says what it does, opens the page and ends it, and what the program has to say goes to `rabbitsdr.log` in its folder. The installer isn't signed, so Windows warns about it.
- **Each push** builds everything on Linux, PC and ARM, and on Windows, and runs all tests there. Then the packages are installed on clean systems, and the demo is opened, looked at and ended.
- **What no machine of GitHub can show:** a real receiver, whether samples get lost, and how fast it is on a Raspberry Pi.

## Rules

- Where the systems differ, `#if canImport(…)` or `#if os(…)`, in as few files as possible. The Mac app's behaviour and speed don't change.
- No code under the GPL, nothing that is patented, no outside package where a few hundred lines of our own will do. Every licence of other people's code goes into `THIRD-PARTY.txt`.
- Comments and texts in plain words, like the rest of the project.
- `swift build -c release`, always: signal processing is unusably slow unoptimised. Tests: `swift test -c release -Xswiftc -enable-testing`.
