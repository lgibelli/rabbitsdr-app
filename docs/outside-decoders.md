# Decoders outside the app

RabbitSDR can hand what the receiver hears around one frequency to another program on the same computer, and show what that program reads in it. That way you can use a decoder the app doesn't have, or one you are writing yourself.

You install and start the other program. RabbitSDR doesn't fetch, install or start it, and works just as well without one.

## How they talk

The decoder waits for a connection on a TCP port of 127.0.0.1, usually 8690. RabbitSDR connects to it when the receiver goes to that frequency, and hangs up when it leaves. It never connects to another computer.

### From RabbitSDR to the decoder

First one line of JSON that ends with a line feed:

```json
{"format":"cf32le","hz":869618000,"program":"RabbitSDR","rate":256000,"version":1,"width":62500}
```

| Name | Meaning |
|---|---|
| `hz` | The frequency that arrives at zero |
| `width` | How wide the signal is, in Hz, as set in the app |
| `rate` | Samples a second |
| `format` | Always `cf32le`: two 32-bit floating-point numbers for each sample, I and Q, the smallest byte first |

Then the samples, without anything in between, until the connection ends. The rate is 768,000 divided by a whole number, and at least four times the width if the receiver delivers that much. Read it from the line, because it depends on the width.

A decoder that falls more than two seconds behind misses blocks of samples.

### From the decoder to RabbitSDR

One JSON object on each line. Each needs one of the first four names:

| Name | Meaning |
|---|---|
| `packet` | A packet of MeshCore as it was sent, in hexadecimal, at most 255 bytes. The app reads it. |
| `text` | A text to show as it is |
| `error` | What is wrong, to be shown on the page |
| `hello` | What the decoder calls itself |
| `from` | With `text`: who sent it |
| `snr` | With `packet` or `text`: dB above the noise |
| `rssi` | With `packet`: dBm |

```json
{"hello":"My decoder 1.0"}
{"packet":"11002b7e…","snr":-3.5}
{"text":"Good morning","from":"Q1ABC"}
```

Names the app doesn't know are ignored, and so are lines that aren't JSON or are longer than 16,384 bytes.

## A decoder to begin with

This one only says how strong the signal is, once a second. It needs Python and nothing else.

```python
import array, json, math, socket

door = socket.create_server(("127.0.0.1", 8690))
while True:
    app, _ = door.accept()
    with app, app.makefile("rb") as stream:
        about = json.loads(stream.readline())
        say = lambda **what: app.sendall(json.dumps(what).encode() + b"\n")
        try:
            say(hello="Strength")
            while len(block := stream.read(8 * int(about["rate"]))) == 8 * int(about["rate"]):
                x = array.array("f", block)
                power = sum(v * v for v in x) / (len(x) / 2)
                say(text=f"{10 * math.log10(power + 1e-20):.1f} dB")
        except (BrokenPipeError, ConnectionResetError):
            pass
```

## Licences and patents

The other program is a program of its own, with its own licence, and nothing of it is part of RabbitSDR. Some techniques are patented in some countries. Whether you may use a decoder for them where you live is for you to find out.
