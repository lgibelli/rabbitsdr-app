// The column about one signal, always in the same order: its sound, what it says, where it is, what came before, and how it works.

import { h, button, icon, choose, explanation, menu } from './ui.js'
import { app, act, hear, listen, tune, playRecording, stop, closeDetail, openSignal, pick, info, tuneButton, mine } from './core.js'
import { bookmark, saveButton, law } from './lists.js'
import { ago, clock, length, second, isToday, exactly, stamp, place, moment, begins, wholeTime, plural } from './words.js'
import { waterfall, playLine, neighbours, compass, turnOf, minute } from './draw.js'
import * as sound from './sound.js'

const part = (title, ...what) => h('section', h('h3', title), what)
const open = id => openSignal({ id, playable: true, canPlay: true })

export function detail(d) {
  if (!d) return h('div.waiting', 'One moment…')
  if (d.gone) return [h('div.detail-head', h('div.title', h('h2', 'Gone'), close())), h('p.pad', 'This signal isn’t in the list any more.')]
  const x = d.signal, r = d.recording, p = app.s.playing, mine_ = p && p.signal === x.id && !(p.kind === 'recording' && p.id !== r?.id) ? p : null
  return [
    h('div.detail-head',
      h('div.title', h('h2', x.mhz), !x.dab && bookmark(x), h('span.space'),
        r ? h('a.button.plain.only', { href: `/${r.kind === 'picture' ? 'picture' : 'sound'}?id=${r.id}&save=1`, title: law, 'aria-label': 'Save as a file' }, icon('save'))
          : x.loop && h('a.button.plain.only', { href: `/last-minute?id=${encodeURIComponent(x.id)}&save=1`, title: law, 'aria-label': 'Save as a file' }, icon('save')), close()),
      h('p.quiet', d.called), h('p.quiet.small', d.way, info('reach')),
      soundOf(x, r, d, mine_)),
    h('div.detail-body', { key: x.id },
      d.words && part('What was said', h('p.select', d.words), h('p.quiet.small', 'Written down by the computer, so expect mistakes.')),
      d.read && part(d.read.title, h('p.select', { class: d.read.morse ? 'mono' : '' }, d.read.text)),
      d.station && h('p', { class: d.station.urgent ? 'strong' : 'quiet' }, d.station.text),
      d.block && block(x, d.block),
      d.decoded && part('What it says', decoded(d.decoded, x, d)),
      d.repeater && part(d.repeater.title, h('dl', d.repeater.rows.map(q => [h('dt', q.what), h('dd', { class: q.strong ? 'strong' : '' }, q.value)]))),
      part('Where it is on the dial', neighbours(d.dial, x, open)),
      (d.earlier.length > 0 || d.use) && part('Earlier on this frequency',
        d.use && h('p.quiet', `${d.use.times === 1 ? 'One transmission' : `${d.use.times} transmissions`}, ${length(d.use.seconds)} in all, since ${clock(d.use.since)}.`),
        d.earlier.slice(0, 6).map(e => h('button.earlier', { key: e.id, type: 'button', title: e.words ?? 'Play this recording', onclick: () => playRecording(e) }, icon('play'), h('span', clock(e.start)), h('span.quiet', length(e.seconds)), h('span.quiet.cut', e.words))),
        d.earlier.length > 6 && button('Earlier Recordings', { icon: 'replay', onclick: e => menu(e.currentTarget, d.earlier.map(q => ({ words: `${stamp(q.start)}, ${length(q.seconds)}`, go: () => playRecording(q) }))) }),
        x.blocked ? button('Record Conversations Here Again', { onclick: () => act('unblock', { hz: x.hz }) }) : d.mayBlock && button('Never Record Conversations Here', { onclick: () => act('block', { hz: x.hz, text: x.name }) })),
      h('details.explains', { open: mine.get('explains', 'yes') === 'yes', ontoggle: e => mine.set('explains', e.target.open ? 'yes' : 'no') }, h('summary', 'How it works'), h('p.strong', d.explains.name), h('p.quiet', d.explains.kind), explanation(d.explains))),
  ]
}
const close = () => button('Close', { icon: 'close', only: true, kind: 'plain', help: 'Close this column. What plays stops.', onclick: closeDetail })

// MARK: Its sound

const STEPS = { wfm: 50000, usb: 50, lsb: 50, cw: 50 }
/// How it's heard, and a step down or up.
export function tuning(x) {
  const step = STEPS[x.mode] ?? 1000
  return [choose('How it’s heard', x.mode, app.words.modes.filter(m => m.key !== 'dab').map(m => [m.key, m.title]), v => hear('listen', { hz: x.hz, mode: v })),
    h('span.pair', button('Lower', { icon: 'minus', only: true, help: 'Tune down', onclick: () => hear('listen', { hz: x.hz - step, mode: x.mode }) }), button('Higher', { icon: 'plus', only: true, help: 'Tune up', onclick: () => hear('listen', { hz: x.hz + step, mode: x.mode }) }))]
}
function soundOf(x, r, d, p) {
  const live = p?.kind === 'live', plays = p && !live, running = app.s.running
  return h('div.sound',
    live && waterfall({ ...x, hz: p.hz, mode: p.mode }, hz => listen(hz)),
    plays && [playLine(d.outline ?? [], { ...p, received: app.received }, v => act('seek', { value: v })),
      h('div.times', h('span', place(p.progress * p.seconds)), h('label', h('input', { type: 'checkbox', checked: p.repeats, onchange: e => act('repeat', { on: e.target.checked }) }), ' Repeat'), h('span', place(p.seconds)))],
    h('p', says(x, r, p, d.block)),
    h('div.buttons',
      p && button('Stop', { icon: 'stop', onclick: stop }),
      !plays && (r ? r.kind !== 'picture' && button('Play', { icon: 'play', kind: 'first', onclick: () => playRecording(r) }) : x.loop && button('Play Recording', { icon: 'play', help: `The last ${length(x.loop.seconds)} heard, the latest at ${clock(x.loop.recorded)}`, onclick: async () => { await hear('playLoop', { id: x.id }); pick(x.id) } })),
      plays && r && [button('Previous', { icon: 'previous', only: true, help: 'The recording before this one', onclick: () => step(-1) }), button('Next', { icon: 'next', only: true, help: 'The recording after this one', onclick: () => step(1) })],
      !live && x.playable && tuneButton(() => r ? listen(r.hz, r.mode) : tune(x), { off: !x.canPlay && !r }),
      r ? saveButton(r, true) : x.loop && !live && button(d.savedLoop ? 'Saved' : 'Save to Library', { icon: d.savedLoop ? 'kept' : 'library', disabled: d.savedLoop, help: 'The last minute changes all the time. This keeps it as it is now.', onclick: () => act('saveLoop', { id: x.id }) }),
      live && !x.dab && tuning({ hz: p.hz, mode: p.mode })),
    p && h('div.buttons', !sound.isOn() && button('Hear It Here', { icon: 'live', kind: 'first', help: 'It plays, but not in this browser yet', onclick: () => sound.open().then(app.draw) }),
      h('label.volume', { title: 'The volume on this frequency. It is remembered.' }, icon('live'), h('input', { type: 'range', min: 0, max: 1, step: 0.02, value: p.volume, 'aria-label': 'Volume', oninput: e => sound.setVolume(Number(e.target.value)), onchange: e => act('volumeHere', { value: Number(e.target.value) }) })),
      button(`Noise filter: ${p.filters ? 'on' : 'off'}`, { icon: 'voice', help: 'It cleans up voices. What you choose here is remembered for this frequency.', onclick: e => menu(e.currentTarget, [
        ...app.words.filters.map(f => ({ words: `${f === p.filter ? '✓ ' : ''}${f}`, go: () => act('filterHere', { text: f }) })), '-',
        ...app.words.strengths.map(f => ({ words: `${f === p.strength ? '✓ ' : ''}Noise to take away: ${f.toLowerCase()}`, go: () => act('strengthHere', { text: f }) })), p.habit && '-', p.habit && { words: 'Use the General Settings Here', go: () => act('forgetHere') }]) })))
}
async function step(by) { await act('next', { value: by }) }
function says(x, r, p, block) {
  const l = app.s.level
  if (p?.kind === 'live') {
    if (l && !l.open && (x.mode === 'nfm' || x.mode === 'am')) return 'Quiet now. You’ll hear the next transmission.'
    if (l && !l.open && x.dab) return 'Nothing comes through yet. If it stays silent, the block is too weak here: a better antenna helps.'
    return `Live, ${Math.max(0, l?.snr ?? 0)} dB above the noise`
  }
  if (r) return `Recorded at ${isToday(r.start) ? second(r.start) : exactly(r.start)}, ${length(r.seconds)}, ${r.snr} dB above the noise`
  if (x.loop) return `The last ${length(x.loop.seconds)} heard, until ${clock(x.loop.recorded)}, ${ago(x.loop.recorded)}. ${x.snr} dB above the noise.`
  if (x.away) return 'Not received lately. The bookmark stays.'
  return `Last heard ${ago(x.seen)}, ${x.snr} dB above the noise. ` + (x.fm ? 'FM stations play all day, so they aren’t recorded. Tune In plays it live.' : x.dab ? x.playable ? 'DAB stations play all day, so they aren’t recorded. Tune In plays it live.' : 'The app can’t play this one.'
    : x.playable ? 'There is no recording of it yet.' : block ? 'Its stations are listed once the receiver has read them.' : 'It’s too wide for this receiver to play.')
}

// MARK: Digital radio

function block(x, b) {
  if (b.own) {
    const kind = [b.plus == null ? null : b.plus ? 'DAB+' : 'the old DAB', b.kbps && `${b.kbps} kbit/s`].filter(Boolean).join(', ')
    return [b.playing && part('What it says is playing', h('p.select', b.playing)), part('Its block',
      h('p', `One of ${b.count} stations on ${b.title}${b.name ? `, which calls itself ${b.name}` : ''}.${kind ? ` Sent as ${kind}.` : ''}`),
      h('p.quiet', x.playable ? 'A block carries all its stations together on one frequency, 1.5 MHz wide. To play one, the receiver takes in the whole block and picks out this station’s part.' : b.plus === false ? 'The old DAB codes its sound differently, and the app can’t play it.' : 'It isn’t known yet how this station is sent. That is read with the names.'))]
  }
  return part('Its stations', b.stations.length ? [b.stations.map(s => h('div.station', h('p', h('strong', { class: s.name ? '' : 'quiet' }, s.name ?? 'Name not read yet'), ' ', h('span.quiet', [s.plus == null ? null : s.plus ? 'DAB+' : 'DAB', s.kbps && `${s.kbps} kbit/s`].filter(Boolean).join(', '))), s.playing && h('p.select', s.playing))),
      h('p.quiet', `${b.read ? `Read at ${clock(b.read)}. ` : ''}What a station says is playing is its own text; not all send one, and the old DAB ones aren’t read. Each station is listed on its own, where Tune In plays it.`)]
    : h('p.quiet', app.s.kind === 'RTL-SDR' ? 'Not read yet. When the receiver takes its turn at radio stations, it stays with one block for up to 25 seconds and reads the names, every quarter of an hour at most.' : 'The Airspy HF+ takes in 0.77 MHz at once, too little for a block of 1.5 MHz, so it can’t read the names here. An RTL-SDR can.'))
}

// MARK: What it says

const note = (title, text) => [h('p.strong', title), h('p.quiet', text)]
let read = null
function decoded(d, x, all) {
  switch (d.kind) {
    case 'note': return note(d.title, d.text)
    case 'morse': return h('pre.sent', d.text)
    case 'nosatellite': return note('No satellite received right now', (d.next ? `The next one passes from ${begins(d.next.rises)} to ${moment(d.next.sets)}. ` : 'They pass a few times a day for about ten minutes. ') + 'You don’t have to wait here: the app looks for them by itself and keeps the pictures.')
    case 'picture': return arriving(d.picture)
    case 'bearing': return bearing(d, x)
    case 'landing': return landing(d)
    case 'clock': return clockOf(d)
    case 'typed': return typed(d)
    case 'messages': return d.messages.length ? [d.messages.map(messageLine), d.count > d.messages.length && h('p.quiet', `${d.count - d.messages.length} more are under ${d.under}.`)] : h('p.quiet', d.waiting)
  }
}
export function arriving(p) {
  const map = p.what === 'map', drawn = p.what === 'drawn', going = p.progress < 1
  return [h('img.arriving', { src: `/arriving.bmp?${Math.round(p.progress * 1000)}-${p.height}`, alt: 'The picture so far' }),
    h('p.strong', map ? going ? 'Receiving a weather map' : 'Weather map received' : drawn ? going ? 'Somebody is drawing letters' : 'Somebody drew letters' : going ? 'Receiving a picture' : 'Picture received'),
    drawn ? h('p.quiet', p.mode) : !(map && going) && h('p.quiet', `${p.mode}, ${p.width} by ${p.height} points`),
    going ? p.note ? [h('p', p.note), h('p.quiet', map ? 'Two lines a second. The map is kept when it’s complete, or when you stop.' : drawn ? 'The text comes as a picture of itself, column by column. It is kept when the sender stops.' : 'The satellite sends it line by line as it flies. It is kept when the pass is over.')] : h('progress', { value: p.progress, 'aria-label': 'How much has arrived' })
      : h('p.quiet', 'It is under All recordings, where you can save it.')]
}
function bearing(d, x) {
  const station = d.station ?? 'the beacon'
  return [compass(d.degrees), h('p.strong', `You are ${d.side} of ${station}`),
    h('p.quiet', `${Math.round(d.degrees) % 360}° from magnetic north${!d.north.length ? '' : d.spread < 2 ? ', give or take a degree or two' : `, but the readings scatter by ${Math.round(d.spread)}°. Buildings and hills bend the result`}.${d.older ? ` Measured ${d.measured ? `on ${exactly(d.measured)}` : 'on an earlier visit'}, not in this recording.` : ''}`),
    d.north.length > 0 && [turnOf(d.north, d.direction, d.degrees), h('p.quiet.small', 'The grey wave is the north signal, the same in all directions. The green one turns with the beam. How far apart their peaks arrive is the direction.')],
    d.morse ? h('p.mono', `${d.station}  ${d.morse}`) : h('p.quiet', 'It also sends its name in Morse code, every ten seconds or so. It appears here once it has been understood.')]
}
function landing(d) {
  const side = Math.abs(d.side), tone = (name, v) => h('div.tone', h('span', name), h('meter', { min: 0, max: 0.4, value: Math.min(0.4, v) }), h('span', `${Math.round(v * 100)} %`))
  return [h('div.runway', h('i', { style: { left: `${50 + d.side * 47}%` } })), h('p.strong', side < 0.1 ? 'On the runway line' : `${side > 0.95 ? 'Far to' : 'To'} the ${d.side < 0 ? 'left' : 'right'} of the runway line`), tone('Left beam, 90 Hz', d.left), tone('Right beam, 150 Hz', d.right),
    h('p.quiet', `This beam guides landing aircraft to ${d.station ? `the runway that identifies as ${d.station}` : 'a runway'}. Left and right are as the pilot sees them.`)]
}
function clockOf(d) {
  return [d.recorded ? h('p.quiet', 'From the recording') : Date.now() / 1000 - d.at > 5 && h('p.quiet', `Received ${ago(d.at)}`), h('p.strong', d.time ? wholeTime(d.time) : d.title), h('p.quiet', d.detail.replace('This Mac', 'This computer')), minute(d)]
}
function typed(d) {
  const all = d.messages, chosen = all.find(m => m.id === read) ?? (d.live ? null : all[0])
  return [all.length > 0 && choose('Text', chosen?.id ?? 'now', [...(d.live ? [['now', 'On the air now']] : []), ...all.map(m => [m.id, `${begins(m.time)}, ${m.meaning}`])], v => { read = v; app.draw() }),
    chosen ? h('pre.sent', chosen.text) : d.now ? h('pre.sent', d.now) : note('Waiting for text', `The first letters appear about ten seconds after a transmission begins. ${d.habit}`)]
}
function messageLine(m) {
  return h('div.message', { key: m.id, title: m.text }, h('span.quiet', stamp(m.time)), h('div', h('p.strong.select', m.line), m.meaning && h('p.quiet', m.meaning), m.weather && h('details', h('summary', 'Read the Report'), m.weather.map(weather))), h('span.quiet', m.snr == null ? '' : `${m.snr} dB`))
}
/// Airport weather as it came, group by group, and what each group says.
export function weather(w) {
  return h('div.weather', h('h4', w.title, info('airportWeather')), h('table', h('tbody', w.groups.map(g => h('tr', { class: `${g.change ? 'strong' : ''} ${g.inside ? 'inside' : ''}` }, h('td.mono', g.code), h('td', { class: g.meaning ? '' : 'quiet' }, g.meaning || 'Not read'))))))
}
