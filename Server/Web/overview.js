// Now, Today, and the pages to read: famous signals and how it works.

import { h, button, icon, empty, menu, explanation, ask, say } from './ui.js'
import { app, act, get, hear, heading, listen, pick, copy, tuneButton, mine, tune } from './core.js'
import { byDay } from './lists.js'
import { moment, ago, clock, exactly, longDay, isToday, begins, number, plural, wholeTime } from './words.js'
import { way } from './draw.js'
import * as sound from './sound.js'

// MARK: Now

const looks = { thermometer: ['sensors', 'sensors'], tyre: ['car', 'sensors'], remote: ['key', 'sensors'], plane: ['aircraft', 'aircraft'], ship: ['ships', 'ships'], message: ['data', 'digital'], morse: ['morse', 'ham'], voice: ['people', 'ham'], beacon: ['beacons', 'beacon'], station: ['localRadio', 'radio'], picture: ['images', 'image'] }

export const now = {
  topics: ['diary'],
  load: () => get('diary', { q: app.query, most: app.most ?? 300 }),
  view: d => [heading('Now', 'What your antenna picks up, as it happens. Click a line to see more.', 'plan'),
    d.count === 0 ? empty('now', app.query ? 'Nothing found' : 'Nothing to tell yet', app.query ? `No line here has “${app.query}”.` : app.s.running ? 'The first lines appear within a minute or two.' : 'Start the receiver to see what is on the air.')
      : [byDay(d.rows, line, e => e.time), d.count > d.rows.length && h('div.more', button('Show Earlier Lines', { onclick: () => { app.most = (app.most ?? 300) + 500; app.load() } }))]],
}
function line(e) {
  const [pic, c] = looks[e.kind] ?? ['question', 'other']
  return h('div.row.diary', { key: e.id, style: { '--c': `var(--${c})` }, oncontextmenu: ev => { ev.preventDefault(); lineMenu(e, ev) } },
    h('button.open', { type: 'button', title: e.goal, onclick: () => openLine(e) }, h('span.time', moment(e.time)), icon(pic, 'mark'), h('span.what', h('span.ink', e.text), e.details && h('span', { title: e.details }, e.details)), h('span.where', h('span', e.mhz), e.snr != null && h('small', { title: 'Strength above the noise' }, `${e.snr} dB`))),
    e.links?.[0] ? h('a.link', { href: e.links[0].url, target: '_blank', rel: 'noopener noreferrer' }, e.links[0].name) : null,
    button('More', { icon: 'more', only: true, kind: 'plain', onclick: ev => lineMenu(e, ev.currentTarget) }))
}
function lineMenu(e, at) {
  menu(at, [{ words: e.goal, go: () => openLine(e) }, ...(e.links ?? []).map(l => ({ words: l.name, url: l.url })),
    { words: 'Copy', go: () => copy([exactly(e.time), e.text, e.details, e.mhz].filter(Boolean).join('. ')) }, '-', { words: `Leave Out ${e.jobTitle}`, go: () => act('job', { id: e.job, on: false }) }])
}
async function openLine(e) {
  const plays = ['voice', 'station', 'morse', 'beacon'].includes(e.kind), to = plays ? await hear('diary', { id: e.id }) : await act('diary', { id: e.id })
  if (!to) return
  if (to.page) app.go(to.page, to.part, to.chosen)
  if (to.signal) pick(to.signal, to.recording)
}

// MARK: Today

export const today = { topics: ['signals', 'crafts', 'sensors', 'messages', 'recordings', 'masts', 'beacons', 'sky'], slow: 5, load: () => get('today'), view: t => {
  const s = app.s, on = j => s.jobs[j].on, can = j => s.jobs[j].can, left = j => can(j) && !on(j) ? 'The receiver doesn’t go there, so the others get more time.' : null
  const include = j => button(`Take Turns With ${j === 'pictures' ? 'Satellites' : s.jobs[j].title}`, { onclick: () => act('job', { id: j, on: true }) })
  const waiting = !s.running ? 'The receiver is off.' : s.firstSweep ? 'The receiver is still looking around for the first time.' : 'Nothing received yet. The receiver comes by in turn.'
  const station = q => `${q.station ? `${q.station} on ` : 'The one on '}${q.mhz} is the strongest.`, near = c => `${c.title} is the nearest, ${c.away.text} to the ${c.away.to}.`
  const tuneTo = q => q && tuneButton(() => tune(q), { help: `Listen live to ${q.station ?? q.mhz}` }), n = t.counts, pass = s.nextPass, here = pass && pass.rises <= Date.now() / 1000, last = t.satellitePicture
  const showPicture = r => h('a.button', { href: `/picture?id=${r.id}`, target: '_blank', onclick: () => act('heard', { id: r.id, on: true }) }, 'Show the Picture')
  const air = 'and the Airspy HF+ stops at 260 MHz. This needs an RTL-SDR.', clockSays = t.clock && ` DCF77 sent ${moment(t.clock.time)}${Math.abs(t.clock.ahead) < 2 ? ', and this computer agrees.' : `. This computer is ${Math.floor(Math.abs(t.clock.ahead))} s ${t.clock.ahead > 0 ? 'ahead' : 'behind'}.`}`
  return h('div.today',
    h('div.heading', h('div.words', h('h1', 'Today'), h('p', `${longDay(Date.now() / 1000)}. What your antenna picked up, by how far it came.`)), h('div.controls', h('a.button', { href: '#howItWorks/' + encodeURIComponent(app.words.names.reach) }, 'How Far Waves Travel'))),
    group('Close by', 'close', 'Small transmitters in and around the house. After a hundred metres or so their signal is gone.',
      tile('sensors', 'Thermometers', 'sensors', 'sensors', !can('sensors') ? 'Out of reach' : t.sensor ? `${number(t.sensor.temperature, 1)} °C` : 'None yet',
        !can('sensors') ? `They send at 433.92 MHz, ${air}` : t.sensor ? `${t.sensor.model}, ${ago(t.sensor.seen)}. ${t.sensors === 1 ? 'The only one so far.' : `${t.sensors} thermometers in all.`}` : left('sensors') ?? 'They send about once a minute, at 433.92 MHz.', !t.sensor && left('sensors') && include('sensors')),
      tile('sensors', 'Tyres', 'car', 'sensors', t.car ? `${number(t.car.softest, 1)} bar` : 'None lately', t.car ? `The softest of ${plural(t.car.wheels, 'wheel', 'wheels')}, ${ago(t.car.seen)}. ${plural(t.cars, 'car', 'cars')} in the last hour. Cars are never saved.` : 'Sensors inside the wheels of passing cars. They are forgotten after an hour and never saved.')),
    group('In line of sight', 'sight', 'Above 30 MHz, waves travel straight. You receive what your antenna could see: towers, ships, planes, satellites.',
      tile('localRadio', 'Local radio', 'localRadio', 'radio', plural(n.localRadio, 'station', 'stations'), t.localRadio ? station(t.localRadio) + (t.localRadio.text ? ` It sends “${t.localRadio.text}”.` : '') : waiting, tuneTo(t.localRadio)),
      tile('masts', 'Phone masts', 'masts', 'masts', !can('masts') ? 'Out of reach' : left('masts') ? 'Left out' : !t.measured ? 'Not measured yet' : plural(t.phones, 'LTE or 5G carrier', 'LTE or 5G carriers'),
        !can('masts') ? `They send between 700 and 1500 MHz, ${air}` : left('masts') ?? (t.mast ? `The strongest at ${t.mast.mhz} MHz, ${t.mast.level} dB above the noise. ${plural(t.carriers, 'carrier', 'carriers')} in all.` : t.measured ? 'No phone network sends where this receiver can hear.' : 'The receiver measures the bands phones use once an hour.'), left('masts') && include('masts')),
      tile('aircraft', 'Aircraft', 'aircraft', 'aircraft', can('planes') && on('planes') ? plural(t.planes, 'plane', 'planes') : plural(n.aircraft, 'frequency', 'frequencies'),
        `${t.plane ? near(t.plane) + ' ' : ''}${plural(n.aircraft, 'frequency', 'frequencies')} with voices or beacons${t.texts ? `, ${plural(t.texts, 'text message', 'text messages')} in the last hour.` : '.'}${can('planes') ? '' : ' To see planes on a map, it takes an RTL-SDR.'}`, can('planes') && (left('planes') ? include('planes') : h('a.button', { href: '#aircraft/map' }, 'Show the Map'))),
      tile('ships', 'Ships', 'ships', 'ships', left('ships') ? 'Left out' : plural(t.ships, 'ship', 'ships'), left('ships') ?? (t.ship ? near(t.ship) : t.ships ? 'None of them said where it is yet.' : 'Far from the sea and from large rivers there is nothing to hear.'), left('ships') && include('ships')),
      tile('satellites', 'Satellites', 'satellites', 'satellite', !s.satellites ? 'Left out' : pass ? here ? 'Passing now' : `Next at ${begins(pass.rises)}` : 'None today',
        !s.satellites ? 'The receiver doesn’t wait for weather pictures.' : (pass ? `${pass.satellite}, up to ${pass.height}° high${here ? `, until ${moment(pass.sets)}` : ''}.` : 'Enter your place in Settings to see when they pass.') + (last ? ` The last picture came ${ago(last.start)}.` : ''), !s.satellites ? include('pictures') : last && showPicture(last))),
    group('Over the horizon', 'horizon', 'Below 30 MHz, waves follow the ground or bounce off layers high in the air. How far depends on the hour.',
      tile('worldRadio', 'World radio', 'worldRadio', 'radio', plural(n.worldRadio, 'station', 'stations'), t.worldRadio ? `${station(t.worldRadio)} More of them come in after dark.` : waiting, tuneTo(t.worldRadio)),
      tile('beacons', 'Beacons and clocks', 'beacons', 'beacon', `${t.beacons} received`, `${t.world} of the 18 world beacons got through in the last two hours.${clockSays ?? ''}`),
      tile('famous', 'Famous signals', 'famous', 'star', t.famousOn ? 'On the air now' : t.famousNext ? `Next at ${moment(t.famousNext.starts)}` : 'Well known', t.famousOn ? `${t.famousOn.name}: ${t.famousOn.what}` : t.famousNext ? `${t.famousNext.name}: ${t.famousNext.what}` : 'Transmissions worth looking for, and the stories behind them.',
        t.famousOn && tuneButton(() => listen(t.famousOn.hz, t.famousOn.mode), { words: `Tune In, ${t.famousOn.mhz}` }))),
    group('Near and far', null, 'People and computers use every kind of wave.',
      tile('people', 'People talking', 'people', 'ham', !on('voices') && !t.people ? 'Left out' : t.peopleNew ? `${t.peopleNew} new ${t.peopleNew === 1 ? 'conversation' : 'conversations'}` : plural(t.people, 'conversation', 'conversations'),
        t.peopleLast ? `The latest ${isToday(t.peopleLast.start) ? 'at' : 'on'} ${clock(t.peopleLast.start)} on ${t.peopleLast.mhz}${t.peopleLast.words ? `: “${t.peopleLast.words.slice(0, 90)}${t.peopleLast.words.length > 90 ? '…' : ''}”` : '.'}` : on('voices') ? 'The app records when somebody talks. Voices come and go.' : 'Conversations aren’t recorded.',
        !on('voices') ? !t.people && h('a.button', { href: '#people/conversations' }, 'Open') : t.peopleFirst && button('Play New', { icon: 'play', onclick: async () => { app.distance = null; app.go('people', 'conversations'); await hear('play', { id: t.peopleFirst, all: true, page: 'people' }) } })),
      tile('data', 'Messages and data', 'data', 'digital', left('messages') ? 'Left out' : `${t.messages} in the last hour`, left('messages') ?? (t.farthest ? `The farthest station is ${t.farthest} away. ` : 'FT8, WSPR, PSK31, RTTY, Olivia, MFSK, THOR, DominoEX, FSQ, MT63, Throb, packet radio and teletype. ') + (s.doing === 'messages' ? 'The receiver is here right now.' : ''), left('messages') && include('messages')),
      tile('images', 'Pictures', 'images', 'image', plural(t.images, 'picture', 'pictures'), t.image ? `The latest came ${ago(t.image.start)}, ${t.image.category === 'satellite' ? 'from a weather satellite' : t.image.map ? 'a weather map for ships' : 'from a radio amateur'}.` : 'Amateurs and weather services send some by short wave, and weather satellites from above.', t.image && showPicture(t.image)),
      tile('unknown', 'Not identified', 'unknown', 'other', plural(n.unknown, 'signal', 'signals'), 'At places with no single use. Many come from chargers and lamps in the house.')))
} }
const group = (name, reach, text, ...tiles) => h('section.distance', h('div.about', h('h2', name), way(reach), h('p.quiet', text)), h('div.tiles', tiles))
const tile = (page, title, pic, c, big, text, action) => h('div.tile', { style: { '--c': `var(--${c})` } }, h('a', { href: '#' + page }, h('span.name', icon(pic, 'mark'), title, icon('right', 'on')), h('strong', big), h('span.quiet', text)), action)

// MARK: Reading

const has = (q, ...all) => !q || all.some(t => t.toLowerCase().includes(q))
export const howItWorks = { topics: [], load: async () => app.words, view: d => {
  const q = app.query.trim().toLowerCase(), groups = d.groups.map(g => ({ name: g.name, all: g.all.filter(e => has(q, e.name, e.kind, e.idea, e.more ?? '', e.reading)) })).filter(g => g.all.length)
  const all = groups.flatMap(g => g.all), chosen = all.find(e => e.name === app.part) ?? all[0]
  if (!chosen) return empty('search', `No results for “${app.query}”`)
  return h('div.reading', h('nav', { 'aria-label': 'How it works' }, groups.map(g => [h('h2', g.name), g.all.map(e => h('a', { key: e.name, href: '#howItWorks/' + encodeURIComponent(e.name), 'aria-current': e === chosen ? 'page' : null }, e.name))])),
    h('article', { key: chosen.name }, h('h1', chosen.name), h('p.kind', chosen.kind), explanation(chosen)))
} }

export const famous = { topics: ['signals'], slow: 5, load: async () => ({ all: await get('famous') }), view: d => {
  const q = app.query.trim().toLowerCase(), groups = new Map()
  for (const f of d.all) if (has(q, f.name, f.story, f.group)) groups.set(f.group, [...groups.get(f.group) ?? [], f])
  return [heading('Famous signals', 'Transmissions worth looking for, the stories behind them, and when they are on the air.', 'reach'),
    groups.size === 0 ? empty('search', `No results for “${app.query}”`) : h('div.famous', [...groups].map(([name, all]) => h('section', h('h2', name), all.map(f => h('article', { key: f.name }, icon('famous'), h('div', h('h3', f.name), h('p', f.story), h('p.quiet', f.advice),
      f.places.length > 0 && h('div.buttons', f.places.map(go)),
      f.now.map(n => h('div.buttons', h('strong', `On the air now: ${n.what}`), n.places.map(go))),
      f.next && h('p.quiet', `Next: ${f.next.what} at ${begins(f.next.starts)}, ${f.next.where}`)))))))]
} }
function go(p) {
  const live = app.s.playing?.kind === 'live' && Math.abs(app.s.playing.hz - p.hz) < 300
  return button([p.mhz, p.label, p.heard && `${p.heard.snr} dB`].filter(Boolean).join(', '), { icon: live ? 'live' : 'play', disabled: !app.s.running, help: p.heard ? `Heard ${ago(p.heard.seen)}. Click to listen.` : 'Not noticed yet. Click to listen anyway.', onclick: () => listen(p.hz, p.mode) })
}
