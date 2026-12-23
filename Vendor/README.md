# Code by others

| Folder | From | What was changed |
| --- | --- | --- |
| `airspyhf` | https://github.com/airspy/airspyhf, version 1.6.8 | Nothing. For the Mac built for Apple silicon as a static library, and its source for Linux and Windows, see below. SHA-256 of `libairspyhf.a` a2b910e82b8dfecc664f4d36a3ba6fd6f009a25d2ccf23e4cf4e15ffc84d18cf |
| `ft8_lib` | https://github.com/kgoba/ft8_lib, commit 9fec6ca39886edbf96f4f5e71edc76da5074e871 | Only the `ft8` folder is included. The app computes the spectrum itself. |
| `dpdfnet` | https://huggingface.co/Ceva-IP/DPDFNet, revision dd6818d00f50c836fed43a6243ebe49116de5964, `onnx/dpdfnet8_8khz.onnx` | Nothing. It is only the trained network; `Core/Network.swift` runs it. SHA-256 c061bcc56b803fa2fa97d448a45db6d966f7d17aff1304e464455d748745ea62 |
| `ourairports` | https://ourairports.com/data/, `navaids.csv` of 13 December 2026, SHA-256 d7292380662c33a95214945023ec0a5b13189599305fd18be739e167a97a9bd1 | Only NDB and VOR beacons, and of each the identifier, type, frequency in kHz, position, country and name. In the public domain. |

## The source of `airspyhf`

The Mac app links `libairspyhf.a`. It is Homebrew's build of version 1.6.8, to the last byte. On Linux and Windows the same version is compiled from `airspyhf/src`, against the system's libusb.

- From https://github.com/airspy/airspyhf, tag 1.6.8, folder `libairspyhf/src`, and the `LICENSE` at the top. Homebrew builds from https://github.com/airspy/airspyhf/archive/refs/tags/1.6.8.tar.gz, SHA-256 cd1e5ae89e09b813b096ae4a328e352c9432a582e03fd7da86760ba60efa77ab.
- `airspyhf.h` and `LICENSE` are the same files as in `airspyhf/include` and `airspyhf`.
- Nothing in these files was changed. What has to be different is in `USB/airspy_libusb.c`, which includes `airspyhf.c` and says why. The `pthread.h` that it needs on Windows is our own, in `Portable/CReceivers/windows`.

| File | SHA-256 |
| --- | --- |
| `airspyhf.c` | bbc1b60c7d9d79c44bfe7a6aad82c78b6132d67a3ab7b2655561a567b8f6d4a9 |
| `airspyhf.h` | ec8fbe773651d3a5fe057b4b4d62e46fbdd68279f6752731b71bacfc22c17b44 |
| `airspyhf_commands.h` | 0a3b280f59e314f7d8f0c118dbd486358620c3bc57c3f21fff3948e69e50cc18 |
| `iqbalancer.c` | 73414bdddf9a0d09be272ed38b4335ca56e54c2f8a87d0158647abdfb4475641 |
| `iqbalancer.h` | 858de580337bad9c04a7a104941d38138e421b5cf6444d80fa0f534c39eb909f |
| `LICENSE` | b4c330f1c73fda6b5ea4b87b08fbf7fe030fd128ca115e84e37f03eaebaaddd6 |

`tzdb/zone.tab` is the list of time zones and their places from the tz database, unchanged and in the public domain. Only Linux and Windows get it, because macOS has its own.

libusb itself is not here. It is under the LGPL 2.1, so it is only linked, as a library of its own that anybody can replace.

The licences are in each folder and, all together, in `THIRD-PARTY.txt`.
