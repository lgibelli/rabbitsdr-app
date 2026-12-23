# Receivers on Windows

RabbitSDR reaches a receiver through WinUSB, a driver that is part of Windows. Windows has to connect the two first. For the Airspy HF+ it should do that by itself. For an RTL-SDR you do it once, with a small program called Zadig.

## Airspy HF+

Plug it in and wait a moment. There should be nothing else to do. If RabbitSDR says that Windows has no suitable driver, do the same as for an RTL-SDR below, but choose the entry with `AIRSPY HF+` in its name, with USB ID `03EB 800C`.

## RTL-SDR

These receivers were made for watching television. Windows takes them for that and gives them a television driver, or none. RabbitSDR needs the raw signal, and only WinUSB lets it through.

1. Plug the receiver in, and always use the same socket from now on. In another socket Windows may ask for the driver again.
2. Download Zadig from https://zadig.akeo.ie and start it. It needs an administrator's permission.
3. In the menu **Options**, tick **List All Devices**.
4. In the list, choose **Bulk-In, Interface (Interface 0)**. Some receivers appear as `RTL2838UHIDIR` or `RTL2832U` instead. The **USB ID** must be `0BDA 2838` or `0BDA 2832`. If it is anything else, stop: that is another device, and with a new driver it would no longer work.
5. To the right of the green arrow, choose **WinUSB**.
6. Click **Replace Driver** or **Install Driver** and wait until it says that it is done.
7. Start RabbitSDR, or wait two seconds if it runs already.

From then on, programs for watching television no longer find the receiver. To go back: in the Device Manager, right-click the receiver, choose **Uninstall device**, tick the box that also removes the driver, and plug it in again.

## If it doesn't work

- **"Another program is using the receiver."** With WinUSB only one program at a time can have it. Quit the others.
- **"Windows has no suitable driver for the receiver yet."** Interface 0 has another driver, or none. Go through the steps above. Interface 1 is for a remote control, and RabbitSDR doesn't need it.
- **The program doesn't start and misses `libusb-1.0.dll`.** That file has to be in the same folder as `rabbitsdr.exe`.

## For whoever builds it

Unpack [libusb's release for Windows](https://github.com/libusb/libusb/releases) and set `LIBUSB_DIR` to that folder. `Package.swift` looks for `include\libusb.h` or `include\libusb-1.0\libusb.h`, and for `libusb-1.0.lib` in `VS2022\MS64\dll` and similar folders, or in `lib`. Put the `libusb-1.0.dll` from beside that `.lib` next to `rabbitsdr.exe`. libusb is under the LGPL 2.1, so its `COPYING` goes with the DLL, and the DLL stays a file of its own that anybody can replace. The usual libusb for Windows doesn't say when something is plugged in, so RabbitSDR looks every two seconds. Version 1.0.30 has folders with `hotplug` in their names, whose library does; nobody has tried it with RabbitSDR.

## Not verified

The program is built, tested and started on Windows by GitHub, but no receiver has ever been plugged in there. Somebody still has to check these:

- That Windows gives the Airspy HF+ WinUSB by itself.
- The names in Zadig's list, its buttons, and the step back in the Device Manager.
- That another socket needs the driver again.
- That neither receiver loses samples.
