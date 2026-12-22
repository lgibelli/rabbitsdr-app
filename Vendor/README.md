# Code by others

| Folder | From | What was changed |
| --- | --- | --- |
| `airspyhf` | https://github.com/airspy/airspyhf, version 1.6.8 | Nothing. Built for Apple silicon as a static library. SHA-256 of `libairspyhf.a` a2b910e82b8dfecc664f4d36a3ba6fd6f009a25d2ccf23e4cf4e15ffc84d18cf |
| `ft8_lib` | https://github.com/kgoba/ft8_lib, commit 9fec6ca39886edbf96f4f5e71edc76da5074e871 | Only the `ft8` folder is included. The app computes the spectrum itself. |
| `dpdfnet` | https://huggingface.co/Ceva-IP/DPDFNet, revision dd6818d00f50c836fed43a6243ebe49116de5964, `onnx/dpdfnet8_8khz.onnx` | Nothing. It is only the trained network; `Core/Network.swift` runs it. SHA-256 c061bcc56b803fa2fa97d448a45db6d966f7d17aff1304e464455d748745ea62 |
| `ourairports` | https://ourairports.com/data/, `navaids.csv` of 13 December 2026, SHA-256 d7292380662c33a95214945023ec0a5b13189599305fd18be739e167a97a9bd1 | Only NDB and VOR beacons, and of each the identifier, type, frequency in kHz, position, country and name. In the public domain. |

The licences are in each folder and, all together, in `THIRD-PARTY.txt`.
