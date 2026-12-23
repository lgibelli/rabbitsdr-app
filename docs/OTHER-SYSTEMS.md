# RabbitSDR on Linux and Windows

The Mac app is made from `project.yml`. For Linux and Windows there is a Swift package, `Package.swift`, with the same core and the same tests. There is one core: a new decoder works everywhere without extra work.

## The shape of it

- **A program without a window.** `rabbitsdr` runs beside the antenna and serves a page to the browser, on Linux, Windows, a telephone or a tablet. By default only the computer it runs on can open the page.
- **`Core/`** is shared, and so is the app's own model, `App/AppModel.swift` with the files it needs: what the receiver does and when, the diary, recordings and messages. Only what is seen is new.
- **`Portable/Accelerate/`** has the functions of Apple's maths library that the core calls, under the same names, written for this project. Linux and Windows get it as the module `Accelerate`, so the decoders need no change. The Mac goes on using Apple's. There every function is compared with Apple's by the tests, and with `RABBITSDR_PORTABLE_MATHS=1` in front of `swift build` or `swift test` the whole core uses ours instead, so the app's own tests can be run with it. `RABBITSDR_SPEED=1` and `--filter SpeedTests` print how long both take.
- **`Portable/CReceivers/`** gives Swift the C code: ft8_lib, and the receivers over USB. On a Mac that is IOKit, elsewhere libusb.
- **`Server/`** has the program: its web server, what it tells the page, and the page itself in `Server/Web/`.

## What differs from the Mac app

| | Mac | Linux and Windows |
| --- | --- | --- |
| Recordings | AAC in .m4a | FLAC, which needs no licence and which browsers play |
| Writing down what people say | macOS | Not at first |
| Telling speech from other sounds | macOS | A simpler measurement of our own |
| Sound of DAB+ stations | the decoder of macOS | Not at first: AAC needs a decoder the system brings along |

## Rules

- Where the systems differ, `#if canImport(…)` or `#if os(…)`, in as few files as possible. The Mac app's behaviour and speed don't change.
- No code under the GPL, nothing that is patented, no outside package where a few hundred lines of our own will do. Every licence of other people's code goes into `THIRD-PARTY.txt`.
- Comments and texts in plain words, like the rest of the project.
- `swift build -c release`, always: signal processing is unusably slow unoptimised. Tests: `swift test -c release -Xswiftc -enable-testing`.
