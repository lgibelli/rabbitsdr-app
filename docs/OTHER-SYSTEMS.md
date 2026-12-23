# RabbitSDR on Linux and Windows

The Mac app is made from `project.yml`. For Linux and Windows there is a Swift package, `Package.swift`, with the same core and the same tests. There is one core: a new decoder works everywhere without extra work.

## The shape of it

- **A program without a window.** `rabbitsdr` runs beside the antenna and serves a page to the browser, on Linux, Windows, a telephone or a tablet. By default only the computer it runs on can open the page.
- **`Core/`** is shared, and so is the app's own model, `App/AppModel.swift` with the files it needs: what the receiver does and when, the diary, recordings and messages. Only what is seen is new.
- **`Portable/Accelerate/`** has the functions of Apple's maths library that the core calls, under the same names, written for this project. Linux and Windows get it as the module `Accelerate`, so the decoders need no change. The Mac goes on using Apple's.
- **`Portable/CReceivers/`** gives Swift the C code: ft8_lib, and the receivers over USB. On a Mac that is IOKit, elsewhere libusb.
- **`Server/`** has the program: its web server, what it tells the page, and the page itself in `Server/Web/`.

## Running it

`rabbitsdr` prints where its page is and, where there is a desktop, opens it. `rabbitsdr --help` lists the options: `--demo`, `--port`, `--data`, `--open-to-network`, `--no-browser`, `--version`. Ctrl-C or SIGTERM ends it; what is being recorded is finished first.

Everything it keeps is in `~/.local/share/rabbitsdr` on Linux (or `$XDG_DATA_HOME/rabbitsdr`) and in `%LOCALAPPDATA%\RabbitSDR` on Windows. On a Mac it starts only with `--data`, so that it never touches what the app keeps.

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
| Your place | A town, a locator or degrees | A locator or degrees |
| Satellites | A globe | A flat view of the sky above you |
| Only on the Mac for now | | Replaying the planes of a day, Find It, comparing clocks, Morse code that lights up as it plays, photos of planes, the amber and the glowing display |

## Rules

- Where the systems differ, `#if canImport(…)` or `#if os(…)`, in as few files as possible. The Mac app's behaviour and speed don't change.
- No code under the GPL, nothing that is patented, no outside package where a few hundred lines of our own will do. Every licence of other people's code goes into `THIRD-PARTY.txt`.
- Comments and texts in plain words, like the rest of the project.
- `swift build -c release`, always: signal processing is unusably slow unoptimised. Tests: `swift test -c release -Xswiftc -enable-testing`.
