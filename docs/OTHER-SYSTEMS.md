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

Each of these has one file in `Core/`: `SoundFile`, `SpeechJudge`, `PictureFile`, `Signatures`, `SerialPortElsewhere`, `DemoVoice`, `DemoPen`, `XZ`. The rest of the core doesn't know where it runs. What is ours is compiled on a Mac too, so that the tests can compare it with what macOS does.

## Trying it on a Mac

With `RABBITSDR_PORTABLE=1` the package leaves out Apple's frameworks and uses what Linux and Windows get:

```
RABBITSDR_PORTABLE=1 swift test -c release -Xswiftc -enable-testing --scratch-path .build/portable
```

It takes a scratch path of its own, because the two kinds of build don't mix. In the code this is the condition `PORTABLE`, as in `#if canImport(AVFoundation) && !PORTABLE`. It doesn't show what is missing in Foundation on Linux and Windows; only a build there does.

## Telling speech from other sounds

`OwnJudge` in `Core/SpeechJudge.swift` measures pitch, loudness and shape in stretches of 1.5 seconds, and a small network of twelve nodes weighs them. It was fitted to voices of macOS in some 30 languages and to made-up noise, tones, data and music, all sent through a simulated radio. It never saw what the classifier of macOS says. On sound it wasn't fitted to, the two agreed in 99 of 100 stretches; for speech alone, much of it weak, in 95. It takes selective calling and a buzz that comes and goes for speech more easily than macOS does. `testAgreesWithTheMac` compares the two on everything the demo sends.

## Rules

- Where the systems differ, `#if canImport(…)` or `#if os(…)`, in as few files as possible. The Mac app's behaviour and speed don't change.
- No code under the GPL, nothing that is patented, no outside package where a few hundred lines of our own will do. Every licence of other people's code goes into `THIRD-PARTY.txt`.
- Comments and texts in plain words, like the rest of the project.
- `swift build -c release`, always: signal processing is unusably slow unoptimised. Tests: `swift test -c release -Xswiftc -enable-testing`.
