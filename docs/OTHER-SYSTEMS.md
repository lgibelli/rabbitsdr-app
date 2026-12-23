# RabbitSDR on Linux and Windows

The Mac app is made from `project.yml`. For Linux and Windows there is a Swift package, `Package.swift`, with the same core and the same tests. There is one core: a new decoder works everywhere without extra work.

## The shape of it

- **A program without a window.** `rabbitsdr` runs beside the antenna and serves a page to the browser, on Linux, Windows, a telephone or a tablet. By default only the computer it runs on can open the page.
- **`Core/`** is shared, and so is the app's own model, `App/AppModel.swift` with the files it needs: what the receiver does and when, the diary, recordings and messages. Only what is seen is new.
- **`Portable/Accelerate/`** has the functions of Apple's maths library that the core calls, under the same names, written for this project. Linux and Windows get it as the module `Accelerate`, so the decoders need no change. The Mac goes on using Apple's.
- **`Portable/CReceivers/`** gives Swift the C code: ft8_lib, and the receivers over USB. On a Mac that is IOKit, elsewhere libusb.
- **`Server/`** has the program: its web server, what it tells the page, and the page itself in `Server/Web/`.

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

`OwnJudge` in `Core/SpeechJudge.swift` measures pitch, loudness and shape in stretches of 1.5 seconds, and a small network of twelve nodes weighs them. It was fitted to the app's own robot voice in many variations and to made-up noise, tones, data and music, all sent through a simulated radio. Of some twenty such fits the one was taken that, on a first set of voices and sounds, took the fewest other sounds for speech and agreed with macOS about as well as the best.

That set flatters it, so it was compared once more with the classifier of macOS on sounds that had no part in this, and not changed afterwards:

| | Same answer in stretches of 1.5 s | Same verdict on whether somebody talks |
| --- | --- | --- |
| 30 new lines in 20 languages by the Mac's voices, in FM, AM and SSB, two in five weak or fading | 868 of 1,073 (81 %) | 130 of 150 |
| 20 minutes of new noise | 1,560 of 1,560 | 20 of 20 |
| New tones, Morse code, data, music and machines | 1,142 of 1,176 (97 %) | 80 of 84 |

Of the 150 sounds with speech, ours found 131 and macOS 125. They miss different ones. The four others it took for speech were two buzzes that come and go, quick music and a pump; macOS was right about all of them. On what the demo sends the two agree nearly always, but the demo was part of the first set. If the Mac speaks there instead of the robot, ours misses the line in AM about every second time, and now and then another. `testAgreesWithTheMac` compares them there.

All of this is simulated. It has not been tried on what a real receiver hears.

## Rules

- Where the systems differ, `#if canImport(…)` or `#if os(…)`, in as few files as possible. The Mac app's behaviour and speed don't change.
- No code under the GPL, nothing that is patented, no outside package where a few hundred lines of our own will do. Every licence of other people's code goes into `THIRD-PARTY.txt`.
- Comments and texts in plain words, like the rest of the project.
- `swift build -c release`, always: signal processing is unusably slow unoptimised. Tests: `swift test -c release -Xswiftc -enable-testing`.
