# Privacy

The text for rabbitsdr.com/privacy, which the App Store needs as the privacy policy. Check every sentence against the app and the site before it goes up: when either changes, this changes too.

---

## RabbitSDR and your privacy

**RabbitSDR collects nothing about you.** It has no account, no analytics and no advertising, and it doesn't track you across apps or websites.

### What stays on your Mac

Everything the app receives stays on your Mac: recordings, the diary, transcripts, the signals it found, the planes, ships and sensors it heard, the messages and stations from a MeshCore radio if you connect one, your bookmarks and your notes. So does your place, if you enter it to see when satellites come over and how far planes are. None of it is ever sent anywhere, with two exceptions that you choose: looking up planes, and finding your town, below.

Transcripts are made by the speech recogniser of macOS, on your Mac.

If you run a decoder of your own on the same Mac and hand the receiver to it, the app sends that program what the receiver hears around one frequency. That connection never leaves your Mac. What the program does with it is up to the program, not to RabbitSDR. This is off each time the app starts.

### When the app goes online

- **Map pictures.** While a map is open, the app loads its pictures from OpenStreetMap. Their servers see your internet address and which part of the map you look at, as with any website. See the [OpenStreetMap privacy policy](https://osmfoundation.org/wiki/Privacy_Policy).
- **Lists that change.** Once a day the app asks rabbitsdr.com for the orbits of satellites, which of them still work, where aircraft beacons are, and when famous stations are on the air. The request says only which version of RabbitSDR asks. Version 0.1.0, when the app was still called SDRSpy, asks sdrspy.com, which is this same site. If rabbitsdr.com doesn't answer, the orbits come from where they are published, [CelesTrak](https://celestrak.org). You can switch this off in Settings.
- **Planes, if you ask.** When “Look up the planes you open” is on, opening a plane on the map sends its number and call sign to [adsbdb.com](https://www.adsbdb.com) and [Planespotters.net](https://www.planespotters.net), and sometimes to [adsb.lol](https://adsb.lol), for its type, owner, route and a photo. Only the plane you open is looked up, and the answers are kept in memory for an hour. These services see your internet address and which plane you opened, and since the plane is near you, roughly where you are. It stays off until you turn it on, in the plane's card or in Settings.
- **Your town, if you type one.** If you type a town in Settings, rather than a locator or latitude and longitude, and press Return or Find, macOS asks Apple's maps where it is. Apple gets the name you typed and your internet address; see [Apple Maps & Privacy](https://www.apple.com/legal/privacy/data/en/apple-maps/). The place found is kept on your Mac, and nothing else is sent.
- **Speech models.** If you press Download for a language, macOS gets it from Apple.
- **Links** to other sites, such as QRZ.com and PSK Reporter for radio amateurs, open in your browser, and only when you click them.

### This website

rabbitsdr.com runs on Cloudflare, which handles every request and so sees your internet address. The site has no analytics and sets no cookies.

### Questions

Open an issue at [github.com/lgibelli/rabbitsdr-app](https://github.com/lgibelli/rabbitsdr-app/issues).

*Last changed: [DATE]*
