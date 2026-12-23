// Sensors, phone masts, beacons and clocks, satellites, and pictures.

import { h, button, icon, empty, menu, choose, segments, color, say } from './ui.js'
import { app, act, get, hear, heading, parts, receiverBar, openSignal, listen, tuneButton, stop, info, pick, mine, tune } from './core.js'
import { signalsPage, signalList } from './lists.js'
import { worldMap, card, legend, links } from './map.js'
import { split, arrive as arriveOnMap } from './traffic.js'
import { arriving } from './detail.js'
import { ago, clock, moment, begins, date, number, plural, listed as listing, isToday, second } from './words.js'

// MARK: Sensors

let opened = null, telegram = null, player = null
export function openSensor(id) { opened = id; telegram = null; if (id) load() }
async function load() { const id = opened, t = await get('telegram', { id }); if (id === opened) { telegram = t; app.draw() } }
function show(id) { player?.pause(); player = null; if (opened === id) { opened = null; app.draw() } else { opened = id; telegram = null; app.draw(); load() } }

export const sensors = {
  job: () => 'sensors', topics: ['sensors'],
  // The opened message is asked for again each time, because it changes with the reading.
  load: async () => { const d = await get('sensors'), id = opened; if (id) { const t = await get('telegram', { id }); if (id === opened) telegram = t }; return d },
  view: d => [heading('Sensors and remotes', 'Wireless thermometers, weather sensors, the pressure sensors in car tyres and the remote controls of gates and garages send short messages, mostly at 433.92 MHz. The app also listens at 868.3 MHz, used in Europe, and 315 MHz, used in America and Japan.', 'thermometer'),
    receiverBar('sensors'), d.airspy && converter(d),
    !d.sensors.length && !d.cars.length && !d.remotes.length && !d.strangers.length ? empty('sensors', d.listening ? 'Waiting for a transmission' : 'Nothing heard yet', 'Most thermometers send every 30 to 60 seconds. Some tyres send every minute or two, others only while the car moves. Remotes send only while somebody presses a button.')
      : h('div.sensors', d.sensors.map(sensor), d.sensors.length > 0 && h('p.quiet', 'Click a thermometer to see and hear its last message, bit by bit. The bars show how strong the last ones were.'),
        d.cars.length > 0 && [h('h2', 'Tyres', info('tyre')), d.cars.map(car), h('p.quiet', 'Below each pressure is the number that this sensor sends. Click it to see and hear how it’s sent. Wheels whose numbers begin the same are shown as one car, which is a good guess but not certain. Several makes of car use the same type of sensor, so it doesn’t tell which car it is. Cars are forgotten after an hour, and never saved.')],
        d.remotes.length > 0 && [h('h2', 'Remote controls', info('remote')), d.remotes.map(r => h('div.sensor', { key: r.id }, icon('key', 'big'), h('div.what', h('strong', r.name), h('p', r.fixed ? 'Fixed code: the same at every press' : 'Rolling code: new at every press'), h('p.quiet', `${r.bits} bits, from ${r.chip}, at ${r.mhz} MHz`)), h('span', `${r.snr} dB`), h('span.quiet', times(r.presses)), h('span.quiet', ago(r.seen)))),
          h('p.quiet', 'The app never shows or keeps the code a remote sends: it tells them apart by a number it forgets when it quits. A fixed code could open somebody’s gate.')],
        d.strangers.length > 0 && [h('h2', 'Formats this app doesn’t know'), d.strangers.map(s => h('div.sensor', { key: s.id }, icon('question', 'big'), h('div.what', h('strong', s.id), s.bits ? h('p.mono.quiet', s.bits) : s.same && h('p.quiet', 'The same bits every time. They aren’t shown, because this may be a remote control and they its key.')), h('span', `${s.snr} dB`), h('span.quiet', times(s.times)), h('span.quiet', ago(s.seen))))])],
}
const times = n => n === 1 ? 'once' : `${n} times`
function converter(d) {
  return h('div.bar', h('p', 'The Airspy HF+ can’t tune there by itself. It needs an RTL-SDR beside it, or a converter between the antenna and the receiver.'), h('label', 'My converter moves 433.92 MHz to ', h('input', { type: 'number', min: 0, max: 2000, step: 0.0001, value: d.converted, 'aria-label': 'MHz', onchange: e => act('converted', { value: Number(e.target.value) }) }), ' MHz'), d.converted > 0 && !d.reaches && h('p.danger', 'The receiver can’t hear that.'))
}
function sensor(s) {
  const isOpen = opened === s.id
  return [h('div.sensor', { key: s.id, class: isOpen ? 'open' : '' }, h('button.open', { type: 'button', 'aria-expanded': String(isOpen), title: 'Click to see and hear the last message', disabled: !s.message, onclick: () => show(s.id) }, icon(isOpen ? 'down' : 'right'), h('span.degrees', h('strong', number(s.temperature, 1)), ' °C'), h('span.what', h('strong', s.model), h('span.quiet', s.details)),
      h('span.strengths', { 'aria-hidden': 'true' }, s.strengths.map((v, i) => h('i', { class: i === s.strengths.length - 1 ? 'on' : '', style: { height: Math.max(3, Math.min(50, v) / 50 * 34) + 'px' } }))), h('span', { title: 'Strength above the noise' }, `${s.strengths.at(-1) ?? 0} dB`), h('span.quiet', ago(s.seen)))),
    isOpen && message(s.seen)]
}
function car(c) {
  const low = Math.min(...c.wheels.map(w => w.pressure)), heat = c.wheels.map(w => w.temperature).filter(t => t != null), a = Math.floor(Math.min(...heat)), b = Math.floor(Math.max(...heat)), one = c.wheels.find(w => w.id === opened)
  return [h('div.sensor', { key: c.id }, icon('car', 'big'), h('div.what', h('div.wheels', c.wheels.map(w => h('button', { type: 'button', class: opened === w.id ? 'on' : '', title: `${w.snr} dB, ${ago(w.seen)}. Click to see and hear the message.`, disabled: !w.message, onclick: () => show(w.id) }, h('strong', { class: c.gap != null && w.pressure === low ? 'danger' : '' }, number(w.pressure, 2)), h('span.mono.quiet', w.id.toUpperCase()))), h('span.quiet', 'bar')),
      h('p.quiet', [c.wheels.length === 1 ? '1 wheel so far' : `${c.wheels.length} wheels`, `${c.wheels.length === 1 ? 'sensor' : 'sensors'} of the ${c.make}`, heat.length > 0 && (a === b ? `${a} °C` : `${a} to ${b} °C`), c.gap != null && `one is ${number(c.gap, 1)} bar lower than another`].filter(Boolean).join(', '))), h('span', `${c.snr} dB`), h('span.quiet', ago(c.seen))), one && message(one.seen)]
}
/// The last message of a sensor, bit by bit: how it was sent, what each part says, and how it sounds.
function message(seen) {
  const t = telegram
  if (!t) return h('p.quiet', 'One moment…')
  const sound = slowly => { player?.pause(); player = new Audio(`/message.wav?id=${encodeURIComponent(opened)}${slowly ? '' : '&really=1'}`); player.play().catch(() => say('This browser can’t play it.')) }
  return h('div.telegram', h('div.buttons', button('Slow Motion', { icon: 'play', help: `${t.slowness} times slower, so that you can follow every bit`, onclick: () => sound(true) }), button('Real Speed', { icon: 'play', help: 'The way a radio would sound', onclick: () => sound(false) }), h('span.quiet', `The last message, received ${ago(seen)}`)),
    h('p', t.explanation), bits(t),
    h('table', h('tbody', t.opening && h('tr', h('td', 'Beginning'), h('td'), h('td.quiet', t.opening)), t.parts.map(p => h('tr', h('td', p.name), h('td.mono', p.raw), h('td.quiet', p.how))))))
}
function bits(t) {
  const short = Math.min(...t.edges.slice(1).map((e, i) => e - t.edges[i])), box = Math.min(document.getElementById('page').clientWidth - 48, 1100), begin = i => i === 0 ? t.start : t.edges[i]
  // Lines end where a part of the message ends, and are about as long as each other.
  const fill = most => { const out = []; for (const p of t.parts) { const l = out.at(-1); if (l && t.edges[p.to] - begin(l[0]) <= most) l[1] = p.to; else out.push([p.from, p.to]) } return out }
  const longest = Math.max(200, box) / (13 / short), least = fill(longest).length
  let rows = fill(longest)
  for (let k = 1; k <= 60; k++) { const f = fill(longest * k / 60); if (f.length <= least) { rows = f; break } }
  const from = ([a]) => begin(a), widest = Math.max(...rows.map(r => t.edges[r[1]] - from(r))), scale = Math.min(24 / short, Math.max(200, box) / widest)
  return h('canvas.bits', { role: 'img', 'aria-label': `The bits of the message: ${t.bits}`, style: { height: rows.length * 102 - 8 + 'px' }, draw: g => rows.forEach((r, n) => {
    const x = s => (s - from(r)) * scale, top = n * 102, ink = color('ink'), quiet = color('quiet'), end = x(t.edges[r[1]])
    g.textAlign = 'center'
    t.parts.forEach((p, k) => { if (p.from < r[0] || p.from >= r[1]) return; const a = x(t.edges[p.from]), b = x(t.edges[Math.min(p.to, r[1])]); g.globalAlpha = k % 2 ? 0.07 : 0.14; g.fillStyle = quiet; g.beginPath(); g.roundRect(a + 0.5, top, b - a - 1, 90, 4); g.fill(); g.globalAlpha = 1; g.fillStyle = ink
      for (const [s, y, f] of [[p.value, 72, '600 12px'], [p.name, 86, '10px']]) { g.font = `${f} system-ui, sans-serif`; if (g.measureText(s).width <= b - a) g.fillText(s, (a + b) / 2, top + y) } })
    g.font = '11px ui-monospace, monospace'
    for (let i = r[0]; i < r[1]; i++) { g.globalAlpha = 0.5; g.fillStyle = quiet; g.fillRect(x(t.edges[i]), top, 0.5, 60); g.globalAlpha = 1; g.fillStyle = ink; g.fillText(t.bits[i], (x(t.edges[i]) + x(t.edges[i + 1])) / 2, top + 57) }
    g.strokeStyle = ink; g.lineWidth = 1.25; g.beginPath()
    for (let px = 0; px <= end; px += 0.5) { const at = (from(r) + px / scale) * t.rate - 0.5, k = Math.max(0, Math.min(t.curve.length - 1, Math.floor(at))), v = t.curve[k] + ((t.curve[k + 1] ?? t.curve[k]) - t.curve[k]) * Math.max(0, Math.min(1, at - k)); g[px ? 'lineTo' : 'moveTo'](px, top + 42 - 34 * Math.max(-0.2, Math.min(1.2, v))) }
    g.stroke()
  }) })
}

// MARK: Phone masts

let carrier = null
const kindColor = { lte: 'masts', umts: 'orange', gsm: 'teal', other: 'quiet' }
export const masts = { topics: ['masts'], load: () => get('masts'), view: d => [heading('Phone masts', 'The towers phones talk to, seen by the shape of what they send.', 'masts'), receiverBar('masts'),
  !app.s.jobs.masts.can ? empty('masts', 'Phone masts need an RTL-SDR', 'They send between 700 and 1500 MHz, and the Airspy HF+ stops at 260 MHz. With an RTL-SDR you see here what each band holds.')
    : !d.sweeps.length ? empty('masts', d.measuring ? 'Measuring the first band' : 'Not measured yet', 'Once an hour the receiver steps through the bands phones use, about 40 seconds in all. Stay Here measures them again and again, for example while you try another place for the antenna.')
    : h('div.masts', d.sweeps.map(sweep), h('p.quiet', 'Which network or which mast a carrier belongs to isn’t read: the ways to read it are patented until the end of 2028, and the app leaves out what is patented. ', h('a', { href: 'https://rabbitsdr.com/lte/', target: '_blank', rel: 'noopener' }, 'How LTE says who it is, and how to read it with another program')))] }
function sweep(s) {
  const id = c => `${s.start}-${c.low}`, choosing = c => { carrier = carrier === id(c) ? null : id(c); app.draw() }
  return h('section', { key: s.start }, h('div.line', h('h2', s.title), h('span.quiet', `Measured at ${moment(s.time)}`)),
    h('canvas.sweep', { role: 'img', 'aria-label': `What arrives between ${Math.floor(s.start / 1e6)} and ${Math.floor(s.end / 1e6)} MHz`, onclick: e => { const r = e.currentTarget.getBoundingClientRect(), hz = s.start + (e.clientX - r.left) / r.width * (s.end - s.start), c = s.carriers.find(c => c.low <= hz && hz <= c.high); carrier = c ? id(c) : null; app.draw() },
      draw: (g, w, t) => {
        const low = t - 16, top = Math.max(30, ...s.levels), x = hz => (hz - s.start) / (s.end - s.start) * w, y = v => low - Math.max(0, Math.min(1, v / top)) * (low - 32), quiet = color('quiet')
        g.font = '11px system-ui, sans-serif'
        for (const b of s.bands) { g.fillStyle = quiet; g.globalAlpha = 0.09; g.fillRect(x(b.from), 0, x(b.to) - x(b.from), low); g.globalAlpha = 1; g.textAlign = 'left'; g.fillText(`Band ${b.number}`, x(b.from) + 4, 11) }
        g.textAlign = 'center'
        for (const c of s.carriers) { const c_ = color(kindColor[c.kind]), a = x(c.low), n = Math.max(2, x(c.high) - a), up = y(c.level), on = carrier === id(c); g.fillStyle = g.strokeStyle = c_; g.globalAlpha = on ? 0.45 : 0.22; g.fillRect(a, up, n, low - up); g.globalAlpha = 1; if (on) { g.lineWidth = 1.5; g.strokeRect(a, up, n, low - up) }; const l = c.kind === 'lte' && c.channel ? `${c.name} · ${c.channel} MHz` : c.name; if (g.measureText(l).width < n + 30) g.fillText(l, a + n / 2, up - 4) }
        g.strokeStyle = color('ink'); g.globalAlpha = 0.75; g.lineWidth = 1; g.beginPath(); s.levels.forEach((v, i) => g[i ? 'lineTo' : 'moveTo'](x(s.start + (i + 0.5) / s.levels.length * (s.end - s.start)), y(v))); g.stroke()
        g.globalAlpha = 1; g.fillStyle = quiet; g.fillRect(0, low, w, 1)
        for (let m = Math.ceil(s.start / 1e7) * 1e7; m <= s.end; m += 1e7) { g.fillRect(x(m), low, 1, 4); g.fillText(Math.round(m / 1e6), x(m), t - 2) }
      } }),
    s.carriers.length ? h('table.carriers', h('tbody', s.carriers.map(c => h('tr', { class: carrier === id(c) ? 'chosen' : '', onclick: () => choosing(c) }, h('td.number', h('button.cell', { type: 'button', 'aria-pressed': String(carrier === id(c)), onclick: e => { e.stopPropagation(); choosing(c) } }, `${c.mhz} MHz`)), h('td', { style: { color: `var(--${kindColor[c.kind]})` } }, h('strong', c.name)), h('td.quiet', c.about), h('td.number', { title: 'How far it stands above the noise' }, `${Math.round(c.level)} dB`)))))
      : h('p.quiet', 'No carrier stands out of the noise here.'))
}

// MARK: Beacons and clocks

const beaconList = signalsPage('beacons'), planeBeacons = signalsPage('aircraft-beacons'), ages = { now: '#f08000', today: '#0a64d8', before: '#8e8e93' }
let beacon = null
export function chooseBeacon(id) { beacon = id }
const beaconPage = air => ({
  full: () => true, job: () => air ? null : 'beacons', topics: ['beacons', 'signals'],
  load: async () => ({ b: await get('beacons', { aircraft: air ? 1 : null }), list: await get('signals', { page: air ? 'aircraft-beacons' : 'beacons', q: app.query }) }),
  view: ({ b, list }) => [!air && [heading('Beacons and clocks', 'Stations that only say who they are, so that others can tell how far waves get today, and clocks that send the exact time.', 'beaconProject'), receiverBar('beacons')],
    h('p.line.quiet', summary(b, air)), split(beaconMap(b, air), signalList(list, air ? 'aircraft-beacons' : 'beacons'))],
})
export const beacons = beaconPage(false), aircraftBeacons = beaconPage(true)
function summary(b, air) {
  const heard = b.rows.filter(r => r.heard).length, n = b.lost.length, one = n === 1
  return [heard === 0 ? 'No beacon with a known place received yet' : `${plural(heard, 'beacon', 'beacons')} received, ${b.rows.filter(r => r.age === 'now').length} in the last 2 hours`,
    n > 0 && `${b.lost.slice(0, 4).join(', ')}${n > 4 ? ` and ${n - 4} more` : ''} ${one ? 'isn’t' : 'aren’t'} in OurAirports’ list of aircraft beacons, so nobody knows where ${one ? 'it stands' : 'they stand'}`,
    b.deaf && (air ? 'The RTL-SDR starts at 500 kHz, so it can’t hear the simple beacons below that. The Airspy HF+ can' : 'The RTL-SDR starts at 500 kHz, so it can’t hear the DCF77 and MSF clocks. The Airspy HF+ can')].filter(Boolean).join('. ') + '.'
}
function beaconMap(b, air) {
  const one = b.rows.find(r => r.id === beacon), line = b.lines.find(l => l.signal === app.picked?.id), choosing = id => { beacon = id; app.draw() }, you = b.you && (air || b.lines.length > 0)
  const places = [...b.rows].sort((x, y) => (x.heard ?? 0) - (y.heard ?? 0)).map(r => ({ id: r.id, y: r.y, x: r.x, filled: r.heard != null, rank: r.heard ?? 0, label: r.heard ? `${r.id}, ${ago(r.heard)}` : r.id, color: ages[r.age] ?? '#8e8e93' }))
  if (you) places.push({ id: 'You', y: b.you[0], x: b.you[1], filled: true, rank: Infinity, color: '#d70015' })
  return worldMap({ places, rays: b.lines.map(l => ({ points: l.points, fades: !l.anchored, label: l.anchored ? null : `${l.name} is somewhere along here`, color: '#008a17' })), chosen: one?.id, choose: id => { if (id !== 'You') choosing(id) }, closest: air ? 400 : 24, area: air ? [...places.map(p => [p.y, p.x]), ...b.lines.flatMap(l => l.points)] : null, all: 'Show All Beacons',
    card: one ? beaconCard(one, () => choosing(null)) : [legend(['dot', ages.now, 'Last 2 hours'], ['dot', ages.today, 'Last 24 hours'], ['dot', ages.before, 'Earlier'], ['ring', ages.before, 'Not received yet'], b.lines.length > 0 && ['stroke', '#008a17', 'Where a beacon says you are']), line && h('p.legend', caption(line, b.reach))] }, air ? 'air' : 'world')
}
function caption(l, reach) {
  const turned = `Magnetic north is ${number(Math.abs(l.declination), 1)}° ${l.declination < 0 ? 'west' : 'east'} of true north ${l.anchored ? 'there' : 'here'}`, said = `${l.name} says you are ${l.radial % 360}° from magnetic north as seen from it`
  return l.anchored ? `${said}. ${turned}, so on the map that is ${l.heading % 360}°. You are somewhere on this line, where the line of another beacon would cross it.` : `${said}. Nobody knows where ${l.name} stands. ${turned}, so it lies towards ${l.heading % 360}° from you, somewhere along this line. On the ground, hills and the curve of the Earth hide a beacon after some tens of kilometres, so the line fades out at ${reach} km.`
}
function beaconCard(b, close) {
  const p = app.s.playing, live = p?.kind === 'live' && Math.abs(p.hz - b.hz) < 300, plays = p?.kind === 'loop' && p.signal === b.signal, x = { id: b.signal, playable: true, canPlay: true }
  return card(b.id, close, h('p', `${b.kind}, ${b.place}`), h('p', b.heard ? `Received ${ago(b.heard)}${b.at ? ` on ${b.at}` : ''}${b.snr != null ? `, ${b.snr} dB` : ''}` : 'Not received yet'), h('p', b.message),
    b.dashes != null && [h('div.dashes', ['100 W', '10 W', '1 W', '0.1 W'].map((w, k) => h('span', { class: k < b.dashes ? 'on' : '' }, h('i'), w))), h('p', b.dashes === 0 ? 'The call got through, but none of the dashes.' : b.dashes === 4 ? 'All four got through, so a tenth of a watt is enough.' : `${['One', 'Two', 'Three'][b.dashes - 1]} of four got through, so it takes about ${['100 watts', '10 watts', '1 watt'][b.dashes - 1]}.`)],
    h('div.buttons', b.signal && b.loop && button(plays ? 'Stop' : 'Play Recording', { icon: plays ? 'stop' : 'play', onclick: () => openSignal(x) }), b.hz != null && (live ? button('Stop', { icon: 'stop', onclick: stop }) : tuneButton(() => b.signal ? tune(x) : listen(b.hz, b.mode)))), links(b.links),
    b.project && h('p.quiet', 'Eighteen beacons share five frequencies and take turns, ten seconds each. The app listens for them every 40 minutes.'))
}

// MARK: Satellites

let satellite = null, onlyUp = false
const heardFrom = signalsPage('satellites')
export const satellites = {
  parts: ['sky', 'pictures', 'signals'], full: part => part === 'sky', slow: 30, topics: ['sky', 'recordings', 'signals', 'detail', 'dial'],
  load: async part => ({ sky: await get('sky'), more: part === 'pictures' ? await get('images') : part === 'signals' ? await heardFrom.load() : null }),
  view: ({ sky: d, more }, part) => {
    const [words, key] = { sky: ['Where they are right now, and when weather satellites pass over you.', 'orbits'], pictures: ['Weather satellites send what they see to anybody who listens. The app keeps the pictures.', 'weatherSatellite'], signals: ['What was received in the bands for satellites.', 'orbits'] }[part]
    return [heading('Satellites', words, key, parts([['sky', 'In the Sky'], ['pictures', 'Pictures', d.pictures], ['signals', 'Signals', d.signals]])),
      part === 'signals' ? heardFrom.view(more) : part === 'pictures' ? satellitePictures(more, d) : [d.known ? inTheSky(d) : empty('satellites', 'Where are you?', 'Enter your place in Settings to see which satellites are above you.', h('a.button', { href: '#settings' }, 'Set My Place')), passes(d)]]
  },
}
const lately = d => Date.now() / 1000 - d.at
/// Where one is now, between two of the places the program sent.
function whereIs(r, d) { const at = Math.max(0, Math.min(11.99, lately(d) / 10)), k = Math.floor(at), f = at - k, a = r.way[k], b = r.way[k + 1] ?? a, turn = ((b[1] - a[1] + 540) % 360) - 180; return { height: a[0] + (b[0] - a[0]) * f, to: (a[1] + turn * f + 360) % 360, km: a[2] + (b[2] - a[2]) * f } }
const names = ['north', 'north-east', 'east', 'south-east', 'south', 'south-west', 'west', 'north-west'], side = v => names[Math.round(v / 45) % 8]
function inTheSky(d) {
  const up = d.rows.filter(r => r.up), rows = onlyUp ? up : d.rows, choosing = id => { satellite = satellite === id ? null : id; app.draw() }
  return h('div.sky', h('div.dome', h('canvas', { role: 'img', 'aria-label': `The sky above you with ${up.length} satellites. The list has the same ones.`, title: 'The sky as you see it lying on your back with your head to the north: the middle is straight up, the edge is the horizon.', made: el => { const t = setInterval(() => { if (!el.isConnected) clearInterval(t); else if (!document.hidden) import('./ui.js').then(u => u.paint(el)) }, 1000) },
      onclick: e => { const el = e.currentTarget, r = el.getBoundingClientRect(), p = [e.clientX - r.left, e.clientY - r.top], hit = el._spots?.map(s => [s, Math.hypot(s.x - p[0], s.y - p[1])]).sort((a, b) => a[1] - b[1])[0]; if (hit && hit[1] < 20) choosing(hit[0].id) }, draw: (g, w, t, el) => dome(g, w, t, el, d) })),
    h('div.sky-list', h('div.line', segments('Show', onlyUp, [[false, `All ${d.rows.length}`], [true, `Above you now: ${up.length}`]], v => { onlyUp = v; app.draw() }), info('orbits')),
      !rows.length ? empty('satellites', 'None above you right now', d.rows[0]?.next && `Next is ${d.rows[0].name} at ${begins(d.rows[0].next.rises)}.`) : rows.map(r => satelliteRow(r, d, choosing))))
}
function dome(g, w, t, el, d) {
  const cx = w / 2, cy = t / 2, big = Math.min(w, t) / 2 - 22, at = (height, to) => { const k = (90 - Math.max(0, height)) / 90 * big, a = to * Math.PI / 180; return [cx + Math.sin(a) * k, cy - Math.cos(a) * k] }
  const sky = g.createRadialGradient(cx, cy, 0, cx, cy, big)
  sky.addColorStop(0, '#0d1730'); sky.addColorStop(1, '#1c3157'); g.fillStyle = sky; g.beginPath(); g.arc(cx, cy, big, 0, 7); g.fill()
  g.strokeStyle = 'rgba(255,255,255,.25)'; g.lineWidth = 1
  for (const h of [0, 30, 60]) { g.beginPath(); g.arc(cx, cy, (90 - h) / 90 * big, 0, 7); g.stroke(); if (h) { g.fillStyle = 'rgba(255,255,255,.55)'; g.font = '10px system-ui'; g.textAlign = 'left'; g.fillText(`${h}°`, cx + 3, cy - (90 - h) / 90 * big + 11) } }
  g.beginPath(); g.moveTo(cx - big, cy); g.lineTo(cx + big, cy); g.moveTo(cx, cy - big); g.lineTo(cx, cy + big); g.stroke()
  g.fillStyle = color('ink'); g.font = '600 12px system-ui'; g.textAlign = 'center'; g.textBaseline = 'middle'
  for (const [s, a] of [['N', 0], ['E', 90], ['S', 180], ['W', 270]]) { const r = a * Math.PI / 180; g.fillText(s, cx + Math.sin(r) * (big + 11), cy - Math.cos(r) * (big + 11)) }
  el._spots = []
  for (const r of [...d.rows].sort((a, b) => (a.id === satellite) - (b.id === satellite))) {
    const now = whereIs(r, d), picked = r.id === satellite, c = r.weather ? color('satellite') : '#73e6ff'
    if (r.arc && (picked || now.height > 0)) { g.strokeStyle = c; g.globalAlpha = picked ? 0.95 : 0.3; g.lineWidth = picked ? 2.5 : 1; g.setLineDash(now.height > 0 ? [] : [4, 4]); g.beginPath(); r.arc.forEach((p, i) => g[i ? 'lineTo' : 'moveTo'](...at(...p))); g.stroke(); g.setLineDash([]); g.globalAlpha = 1 }
    if (now.height <= 0) continue
    const [x, y] = at(now.height, now.to)
    g.beginPath(); g.arc(x, y, picked ? 7 : 5, 0, 7); g.fillStyle = c; g.fill(); g.lineWidth = 1.5; g.strokeStyle = 'rgba(0,0,0,.6)'; g.stroke()
    g.fillStyle = '#fff'; g.font = `${picked ? '600 ' : ''}11px system-ui`; g.textAlign = x > cx ? 'right' : 'left'; g.fillText(`${r.name}  ${Math.round(now.height)}°`, x + (x > cx ? -10 : 10), y)
    el._spots.push({ id: r.id, x, y })
  }
  g.textBaseline = 'alphabetic'
}
function satelliteRow(r, d, choosing) {
  const now = whereIs(r, d), open = satellite === r.id, n = r.next
  return h('div.satellite', { key: r.id, class: open ? 'open' : '' }, h('button.open', { type: 'button', 'aria-expanded': String(open), onclick: () => choosing(r.id) }, h('i', { class: r.weather ? 'weather' : '' , style: { opacity: r.up ? 1 : 0.4 } }), h('span.what', h('strong', r.name), h('span.quiet', `${r.sends[0]?.mhz} MHz`)),
      h('span.right', r.up ? [h('strong', `${Math.round(now.height)}° high, ${side(now.to)}`), h('span.quiet', `${number(Math.round(now.km))} km away${n && n.rises <= Date.now() / 1000 ? `, until ${moment(n.sets)}` : ''}`)] : [h('span', n ? `${begins(n.rises)} to ${moment(n.sets)}` : 'Not within a day'), h('span.quiet', n?.peak ?? 'Below the horizon')])),
    open && h('div.about', h('p', r.about), r.sends.map(s => h('div.sends', h('div', h('strong', `${s.mhz} MHz`), h('p.quiet', s.what), s.heard && h('p.quiet', `Heard at ${s.heard} MHz now, because it ${s.comes ? 'comes towards you' : 'flies away'}.`)),
      !s.picture && tuneButton(() => listen(s.tune, s.mode), { off: !s.covered, help: s.covered ? 'Go there and listen. There is something to hear only while the satellite is above you and somebody uses it.' : 'Your receiver doesn’t reach this frequency. An RTL-SDR does.' }))), h('p.quiet', `Catalogue number ${r.id}`)))
}
function passes(d) {
  if (!d.watches) return h('div.bar', h('p', 'Weather pictures are left out, so the receiver doesn’t wait for these satellites.'), h('div.controls', button('Receive Them', { onclick: () => act('satellites', { on: true }) })))
  if (!d.known) return null
  const now = Date.now() / 1000
  return h('div.passes', h('div.line', h('h2', 'Weather pictures', info('weatherSatellite')), h('p.quiet', `${d.place ? `Roughly, for ${d.place}. ` : ''}${d.old ? `The orbits are from ${date(d.old)}, so times may be some minutes off. ` : ''}The higher a satellite climbs, the better its picture.`), d.place && !d.demo && h('a.button', { href: '#settings' }, 'Set My Place')),
    h('div.cards', d.weather.map(p => h('button', { type: 'button', class: p.rises <= now ? 'on' : '', title: `From the ${p.from} to the ${p.to}, highest at ${moment(p.top)}. The times are for at least 5° above the horizon.`, onclick: () => { satellite = d.rows.find(r => r.name === p.satellite)?.id ?? satellite; app.draw() } }, h('strong', p.rises <= now ? `Now, until ${moment(p.sets)}` : `${begins(p.rises)} to ${moment(p.sets)}`), h('span', { class: p.height >= 30 ? '' : 'quiet' }, p.peak), h('span.quiet', p.satellite)))))
}

// MARK: Pictures

const imageSignals = signalsPage('images')
let chosenPicture = null
export function choosePicture(id) { chosenPicture = id }
const tile = (r, words) => h('figure', { key: r.id, class: r.id === chosenPicture ? 'chosen' : '', oncontextmenu: e => { e.preventDefault(); pictureMenu(r, e) } }, h('a', { href: `/picture?id=${r.id}`, target: '_blank', title: 'Open the picture', onclick: () => act('heard', { id: r.id, on: true }) }, h('img', { src: `/picture?id=${r.id}`, alt: words ?? r.title, loading: 'lazy' })),
  h('figcaption', h('div', h('p', { class: r.heard ? '' : 'strong' }, isToday(r.start) ? moment(r.start) : clock(r.start)), words && h('p.quiet', words), (r.note ?? r.text) && h('p.quiet.cut', { title: r.note ?? r.text }, r.note ?? r.text)), button('More', { icon: 'more', only: true, kind: 'plain', onclick: e => pictureMenu(r, e.currentTarget) })))
const pictureMenu = (r, at) => menu(at, [{ words: 'Save as a File…', url: `/picture?id=${r.id}&save=1`, save: true }, { words: r.saved ? 'Remove from Library' : 'Save to Library', go: () => act('save', { id: r.id, on: !r.saved }) }, app.s.running && { words: 'Tune In', go: () => listen(r.hz, r.mode) }, '-', { words: 'Delete', kind: 'danger', go: () => act('delete', { id: r.id }) }])
const grid = (now, past, says) => h('div.pictures', now && h('figure', arriving(now)), past.map(r => tile(r, says?.(r))))
function satellitePictures(m, d) {
  const past = m.rows.filter(r => r.category === 'satellite'), now = m.nowIsSatellite ? m.now : null
  return now || past.length ? grid(now, past) : empty('images', 'No pictures yet', d.watches ? 'The app takes one by itself when a weather satellite passes high enough. An antenna outdoors with a free view of the sky helps most.' : 'Receiving weather pictures is switched off in the receiver’s plan.')
}
export const images = {
  parts: ['pictures', 'signals'], topics: ['recordings', 'detail', 'signals', 'dial'], load: async part => ({ m: await get('images'), s: part === 'signals' ? await imageSignals.load() : null }),
  view: ({ m, s }, part) => {
    const amateurs = 'Amateurs send pictures to each other by short wave, mostly on 14.230 MHz and during the day. Each takes one or two minutes. '
    return [heading('Pictures', part === 'pictures' ? 'What radio amateurs send each other by short wave, weather maps for ships, and what weather satellites see.' : 'Where amateurs send pictures. Between two of them it’s often quiet for hours.', 'sstv', parts([['pictures', 'Pictures', m.rows.length], ['signals', 'Signals', m.signals]])),
      part === 'signals' ? imageSignals.view(s) : m.now || m.rows.length ? grid(m.now, m.rows, r => r.mhz + (r.category === 'satellite' ? ', weather satellite' : r.map ? ', weather map' : ', sent by an amateur'))
        : empty('images', 'No pictures yet', !m.watches ? amateurs + 'Satellites and pictures are left out of the receiver’s plan, so the app doesn’t wait for weather satellites or weather maps.'
          : amateurs + (m.next ? `A weather satellite sends a picture of what it flies over, and the next one passes from ${begins(m.next.rises)} to ${moment(m.next.sets)}. ` : 'Weather satellites send a picture of what they fly over, a few times a day. ') + (m.maps ? 'The app watches for both, and four times a day it receives a weather map that the German weather service sends to ships.' : 'The app watches for both.'))]
  },
}
