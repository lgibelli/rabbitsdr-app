// The frame around the pages: what the receiver does, the sidebar, the keys for how it works, and the news from the program.

import { h, show, ask, button, icon, toggle, menu, paint, say, empty } from './ui.js'
import { app, act, get, who, hear, stop, listen, pick, closeDetail, release, askToRecord, info, tuneButton, mine, openSignal, letGo, nowPlays, begin } from './core.js'
import { digits, meter, antenna } from './draw.js'
import { clock, moment, length, now as time } from './words.js'
import { detail, tuning } from './detail.js'
import { signalsPage } from './lists.js'
import { now, today, howItWorks, famous } from './overview.js'
import { people, library, recordings, bookmarks } from './people.js'
import { aircraft, ships, data, setBeacons, arrive } from './traffic.js'
import { sensors, masts, beacons, aircraftBeacons, satellites, images, openSensor, chooseBeacon, choosePicture } from './near.js'
import { settings, look } from './settings.js'
import { rabbit } from './rabbit.js'
import * as sound from './sound.js'
import { heading, receiverBar } from './core.js'

setBeacons(aircraftBeacons)
const simple = (key, title, text, about, stations) => { const p = signalsPage(key); return { ...p, view: d => [heading(title, text, about), stations && receiverBar('stations'), p.view(d)] } }
const pages = {
  now, today, sensors, masts, aircraft, ships, satellites, beacons, people, data, images, bookmarks, library, recordings, famous, howItWorks, settings,
  localRadio: simple('localRadio', 'Local radio', 'The stations on the towers around you, on FM and DAB. FM stations say their name and often what they play.', 'radio', true),
  worldRadio: simple('worldRadio', 'World radio', 'Long, medium and short wave, from the next country to other continents. More of them come in after dark.', 'broadcast', true),
  cb: simple('cb', 'CB radio', 'Radio for everybody, without an exam, on 40 channels around 27 MHz. Mostly the neighbourhood and passing trucks. Conversations are under People talking too.', 'citizens'),
  unknown: simple('unknown', 'Not identified', 'Signals at places with no single use, so the app can’t say what they are. Many come from chargers and lamps in the house.', 'unknown'),
  everything: simple('everything', 'All signals', 'Everything the receiver has found, over the whole dial. Click one to hear it.', 'reach'),
}
/// What can be seen without a receiver, and before anything was received. MeshCore, under Messages, has a radio of its own.
const always = ['howItWorks', 'famous', 'library', 'recordings', 'settings', 'satellites', 'bookmarks', 'data']
const el = id => document.getElementById(id)

// MARK: Going from page to page

let content = null, loading = false, again = false, began = 0, visited = null
app.go = (page, part, chosen) => {
  if (chosen) { if (page === 'sensors') openSensor(chosen); else if (page === 'beacons' || part === 'beacons') chooseBeacon(chosen); else if (page === 'images') choosePicture(chosen); else arrive(page, part, chosen) }
  const to = '#' + page + (part ? '/' + part : '')
  if (location.hash === to) app.load(); else location.hash = to
}
function route() {
  const [page, part] = location.hash.slice(1).split('/').map(decodeURIComponent), before = app.page + app.part
  app.page = pages[page] ? page : 'now'
  const p = pages[app.page]
  app.part = p.parts ? p.parts.includes(part) ? part : mine.get('part-' + app.page, p.parts[0]) : part ?? ''
  if (p.parts) mine.set('part-' + app.page, app.part)
  if (before !== app.page + app.part) { content = null; begin(); release(); el('page').scrollTop = 0 }
  el('frame').classList.remove('pages')
  visit(); app.draw(); app.load(); advice()
}
/// Some pages keep the receiver for what they show. The program is told who looks at which.
function visit(always) { const job = pages[app.page].job?.(app.part) ?? null; if (job !== visited || always) { visited = job; act('visit', { page: who, id: job }) } }

app.load = async () => {
  if (loading) { again = true; return }
  loading = true; again = false; began = Date.now()
  const page = app.page, part = app.part, q = app.query
  try { const d = await pages[page].load(part); if (page === app.page && part === app.part && q === app.query) { content = d; drawPage() } else again = true } catch (e) { if (e.message !== 'closed') console.error(e) }
  loading = false
  if (again) soon()
}
let waits
/// A page that is busy asks again once a second, not at every change.
function soon() { clearTimeout(waits); waits = setTimeout(app.load, Math.max(50, 1000 * (pages[app.page].slow ?? 1) - (Date.now() - began))) }
let detailLoading = false
app.loadDetail = async () => {
  const p = app.picked
  if (!p || detailLoading) return
  detailLoading = true
  try { const d = await get('signal', { id: p.id, recording: p.recording }); if (app.picked === p) { app.detail = d; drawDetail() } } catch (e) { console.error(e) }
  detailLoading = false
  if (app.picked && app.picked !== p) app.loadDetail()
}

// MARK: News

let news, run = null, changed = {}, quietSince = null
function connect() {
  news?.close()
  news = new EventSource('/events?who=' + who)
  news.onopen = () => { document.body.classList.remove('lost'); if (app.s) visit(true) }
  news.onerror = () => document.body.classList.add('lost')
  news.onmessage = e => {
    const s = JSON.parse(e.data)
    // The program was started anew, so this page belongs to an older one.
    if (run && s.run !== run) return location.reload()
    run = s.run
    const first = !app.s, before = first ? null : relevant(app.s), topics = Object.keys(s.changed).filter(k => s.changed[k] !== changed[k])
    changed = s.changed; app.s = s; app.received = Date.now()
    if (first) return route()
    drawFrame()
    if (before !== relevant(s)) { drawPage(); if (app.picked) app.loadDetail() }
    if (topics.some(t => pages[app.page].topics.includes(t))) soon()
    if (app.picked && topics.some(t => ['signals', 'recordings', 'detail', 'messages'].includes(t))) app.loadDetail()
    else if (s.playing && app.picked?.id === s.playing.signal) drawDetail()
    if (s.playing) sound.setVolume(s.playing.volume)
    listening(s); questions(s)
    if (topics.includes('settings')) advice()
  }
}
/// What the pages show of the state. The rest of it changes all the time.
const relevant = s => JSON.stringify([s.demo, s.running, s.mode, s.why, s.focus, s.stay, s.doing, s.records, s.onlyMarks, s.scansMarks, s.jobs, s.satellites, s.firstSweep, s.playing && [s.playing.kind, s.playing.id, s.playing.signal, s.playing.repeats, s.playing.filters, s.playing.strength]])

/// When a recording ends and the next one begins, the column goes along. After the end the sound is let go.
let last = null
function listening(s) {
  const p = s.playing, mark = p && p.kind + (p.id ?? p.signal)
  if (mark !== last) {
    if (p && last && app.picked && sound.isOn()) app.picked.id !== p.signal || app.picked.recording !== (p.id ?? null) ? pick(p.signal, p.id ?? null) : null
    last = mark
  }
  nowPlays(p)
  if (!p) letGo()
}
document.addEventListener('visibilitychange', () => {
  if (document.hidden) quietSince = setTimeout(() => { if (!sound.isOn()) { news.close(); news = null } }, 60000)
  else { clearTimeout(quietSince); if (!news) connect(); else { app.draw(); app.load() } }
})

// MARK: Drawing

app.draw = () => { drawFrame(); drawPage(); drawDetail() }
function drawFrame() { if (!app.s) return; drawTop(); drawSide(); drawStrip() }
function drawPage() {
  const s = app.s, place = el('page')
  if (!s) return
  const p = pages[app.page], silent = !s.running && !s.demo && s.jobs && !always.includes(app.page) && !app.query && content && nothing(content)
  place.className = p.full?.(app.part) ? 'full' : ''
  document.title = s.demo ? 'RabbitSDR Demo' : 'RabbitSDR'
  if (silent) return show(place, empty('tune', 'Plug in your Airspy HF+ or RTL-SDR', [s.why, 'It starts by itself and needs about two minutes to look at everything it can receive.'].filter(Boolean), h('div.buttons', button('Try the demo', { onclick: () => act('demo') }))))
  show(place, content ? p.view(content, app.part) : h('p.waiting', 'One moment…'))
}
/// Whether no part of the page has anything, also those behind the other keys at its top.
const nothing = d => ![d.rows, d.marked, d.list?.rows, d.list?.marked, d.sensors, d.cars, d.remotes, d.strangers, d.sweeps, d.b?.rows?.filter(r => r.heard), d.m?.rows].some(r => r?.length)
  && !Object.values(d.c?.counts ?? d.counts ?? {}).some(Boolean) && !d.m?.signals && !(app.page === 'today' && d.image)
function drawDetail() {
  const side = el('detail')
  side.hidden = !app.picked
  el('frame').classList.toggle('picked', !!app.picked)
  if (app.picked) show(side, detail(app.detail))
}

const modes = { off: ['Off', 'stop'], paused: ['Paused', 'pause'], scanning: ['Scanning', 'tune'], live: ['Live', 'live'] }
function drawTop() {
  const s = app.s, [word, pic] = modes[s.mode], p = s.playing
  show(el('top'), button('Pages', { icon: 'menu', only: true, kind: 'plain menu-button', onclick: () => el('frame').classList.toggle('pages') }), rabbit(s.mood, s.dial),
    h('div.status', { title: s.detail }, h('span.mode', { class: s.mode }, icon(pic), word), h('span.dial-digits', digits(s.dial, 15), h('small', p?.kind === 'live' ? `MHz ${p.way}` : 'MHz')), meter(s.meter), h('span.doing', s.detail)),
    p && !sound.isOn() && button('Hear It Here', { icon: 'live', kind: 'first', help: 'Something plays, but not in this browser yet', onclick: () => sound.open().then(app.draw) }),
    p && p.kind !== 'live' && app.picked?.id !== p.signal && button('Stop', { icon: 'stop', help: `Stop ${p.mhz}`, onclick: stop }),
    h('span.space'), s.running ? button(s.mode === 'paused' ? 'Resume' : 'Pause', { icon: s.mode === 'paused' ? 'play' : 'pause', only: true, kind: 'plain', help: s.mode === 'paused' ? 'Let the receiver go on' : 'Let the receiver rest', onclick: () => act('pause') }) : button('Start Receiver', { icon: 'play', only: true, kind: 'plain', help: 'Start the receiver', onclick: () => act('power') }),
    h('a.button.plain.only', { href: '#settings', title: 'Settings: where you are, recordings, sound, what goes online', 'aria-label': 'Settings' }, icon('settings')),
    h('label.search', icon('search'), h('input', { type: 'search', placeholder: 'Name, band or frequency', 'aria-label': 'Search by name, band or frequency', value: app.query, oninput: e => { app.query = e.target.value.slice(0, 200); release(); begin(); clearTimeout(typing); typing = setTimeout(app.load, 200) } })))
}
let typing

const colors = { sensors: 'sensors', localRadio: 'radio', masts: 'masts', cb: 'cb', aircraft: 'aircraft', ships: 'ships', satellites: 'satellite', worldRadio: 'radio', beacons: 'beacon', people: 'ham', data: 'digital', images: 'image', unknown: 'other', everything: 'accent' }
let foldable = mine.get('antenna', 'open') === 'open', advised = null
async function advice() { if (!app.s) return; try { advised = await get('antenna', { page: app.page }); drawSide(); document.querySelector('#side [aria-current]')?.scrollIntoView({ block: 'nearest' }) } catch {} }
function drawSide() {
  const s = app.s, link = (page, title, pic, badge) => h('a.page', { href: '#' + page, 'aria-current': app.page === page ? 'page' : null }, icon(pic), h('span.name', title), badge ? h('span.badge.new', badge) : null)
  const all = s.of > 0 && s.on === s.of
  show(el('side'), h('div.scroll', link('now', 'Now', 'now'), link('today', 'Today', 'today'),
      h('div.scan', h('strong', 'Scan'), h('span', s.on === 0 ? 'nothing on' : all ? `all ${s.of} on` : `${s.on} of ${s.of} on`), button(all ? 'All Off' : 'All On', { help: all ? 'Switch off every row below. The receiver then waits until you switch one on.' : 'Switch on every row below, so the receiver takes turns between all of them', onclick: () => act('rows', { on: !all }) })),
      s.groups.map(g => [h('h2', g.title, g.hint && h('span', g.hint)), g.rows.map(row)]),
      h('h2', 'Kept'), link('bookmarks', 'Bookmarks', 'bookmark'), link('library', 'Library', 'library', s.libraryNew), link('recordings', 'All recordings', 'recordings'),
      h('h2', 'Learn'), link('famous', 'Famous signals', 'famous'), link('howItWorks', 'How it works', 'how')),
    advised && antennaBox(advised))
}
function row(r) {
  const s = app.s, faded = r.turn === 'off' || r.turn === 'cannot', page = r.page, pass = s.nextPass, title = r.title
  const badge = page === 'satellites' ? pass && (pass.rises <= time() ? 'now' : moment(pass.rises)) : r.badge
  return h('div.turn', { key: page, class: faded ? 'faded' : '', style: { '--c': `var(--${colors[page]})` } }, h('a.page', { href: '#' + page, 'aria-current': app.page === page ? 'page' : null, title: r.turn === 'cannot' ? `The ${s.kind} can’t receive this. It needs an RTL-SDR.` : r.turn === 'off' ? 'Left out, so the others come round more often' : null },
      icon(page, 'mark'), h('span.name', title), r.here && h('i.here', { role: 'img', 'aria-label': 'The receiver is here right now', title: 'The receiver is here right now' }), badge ? h('span.badge', { class: page === 'people' ? 'new' : '', title: page === 'people' ? `${badge} new conversations` : null }, badge) : null),
    r.turn && r.turn !== 'cannot' ? toggle(`Take turns with ${title}`, r.turn === 'on', () => turn(page, title), { small: true, help: r.turn === 'on' ? `The receiver takes turns with ${title}. Switch off to leave it out, so the others come round more often.` : `Switch on to let the receiver take turns with ${title} again` }) : null)
}
async function turn(id, title) {
  if ((await act('row', { id }))?.asks) { askToRecord('Listening for voices records whoever talks', `You chose to listen without recording. Taking turns with ${title} needs recording to be on, from now on, until you switch it off in Settings.`, 'Record Conversations', () => act('row', { id, all: true })); drawSide() }
}
function antennaBox(a) {
  const fold = v => { foldable = v; mine.set('antenna', v ? 'open' : 'closed'); drawSide() }
  return foldable ? h('div.antenna', h('div.antenna-head', icon('tune'), h('strong', 'Antenna Setup'), button('Fold', { icon: 'down', only: true, kind: 'plain', help: 'Fold the advice on the antenna', onclick: () => fold(false) })), h('div.antenna-body', antenna(a.stance), h('div', h('strong', a.title), h('p.quiet', a.why), h('a', { href: 'https://rabbitsdr.com/antenna/', target: '_blank', rel: 'noopener' }, 'More about antennas'))))
    : h('button.antenna.folded', { type: 'button', title: 'How to set up the antenna for this page', onclick: () => fold(true) }, icon('tune'), h('span', `Antenna: ${a.short}`), icon('up'))
}

// MARK: The strip under the toolbar

const jobColor = { sweep: 'other', voices: 'ham', messages: 'digital', beacons: 'beacon', stations: 'radio', pictures: 'satellite', sensors: 'sensors', planes: 'aircraft', ships: 'ships', masts: 'masts' }
function drawStrip() {
  const s = app.s, way = s.playing?.kind === 'live' ? 'live' : s.scansMarks ? 'bookmarks' : 'scan', n = s.marks.length
  const key = (id, words, can, help, go) => h('button', { type: 'button', class: id, 'aria-pressed': String(way === id), disabled: way !== id && !can, title: help, onclick: () => { if (way !== id) go() } }, words)
  show(el('strip'), s.running && h('div.control', { class: way, role: 'group', 'aria-label': 'How the receiver works' },
      h('div.keys', key('scan', 'Scan', true, 'The receiver takes turns between its jobs by itself', () => act('scan')),
        key('bookmarks', 'Bookmarks', n > 0, n ? 'The receiver goes round your bookmarks where people talk, records whoever does, and receives nothing else' : 'Bookmark frequencies where people talk, in AM, FM or SSB, and the receiver can go round them alone', () => s.records ? act('bookmarks') : askToRecord('Going round your bookmarks records whoever talks', 'You chose to listen without recording. Going round the bookmarks needs recording to be on, for this and from now on, until you switch it off in Settings.', 'Record Conversations and Go Round', () => act('bookmarks', { all: true }))),
        key('live', 'Live', s.canGoLive, s.canGoLive ? 'Listen live where you last tuned in. Nothing else is received until you go back to scanning' : 'Click Tune In on a signal to listen to it live', async () => { await hear('live'); setTimeout(() => app.s.playing && pick(app.s.playing.signal), 500) })),
      way === 'live' ? live(s) : way === 'bookmarks' ? chips(s) : scanning(s)),
    s.demo && h('div.demo', icon('mask'), h('strong', 'Demo: everything here is invented. Nothing comes from an antenna.'), button('Use My Receiver', { onclick: () => act('start') })),
    s.error && h('div.notice', icon('info'), h('p', s.error), button('OK', { onclick: () => act('errorRead') })),
    !s.running && h('div.notice', icon('info'), h('p', s.why ?? 'The receiver is off. Recordings still play.'), button('Start', { onclick: () => act('start') })))
}
function scanning(s) {
  const paused = s.mode === 'paused', began = s.turns[0]?.from ?? time(), whole = Math.max(1, time() - began)
  return h('div.turning', button(s.receiver, { icon: 'tune', kind: 'plain drop', help: 'Which receiver to use when both are plugged in, or stop it', onclick: e => menu(e.currentTarget, [...[['', 'Any Receiver'], ...s.receivers.map(r => [r, r])].map(([v, w]) => ({ words: (s.preferred === v ? '✓ ' : '') + w, go: () => act('receiver', { text: v }) })), '-', { words: 'Stop Receiver', go: () => act('power') }]) }),
    s.turns.length > 0 && h('div.turns', { role: 'img', 'aria-label': 'How the last minutes were shared: ' + shares(s.turns) }, h('div', s.turns.map(t => h('i', { title: `${t.name ?? (s.running ? 'Listening live, or paused' : 'Off')}, ${length(t.seconds)}, from ${moment(t.from)}`, style: { flexGrow: Math.max(0.01, t.seconds), background: t.job ? `var(--${jobColor[t.job]})` : 'var(--line)' } }))), h('p', h('span', whole > 570 ? 'ten minutes ago' : `${length(whole)} ago`), h('span', 'now'))),
    h('p.words', { class: paused || s.focus ? 'waits' : '' }, paused ? 'Paused. Resume lets the receiver go on from where it was.' : s.focus ? [`It stays with ${s.jobs[s.focus].noun}. The others wait. `, button('Take Turns', { onclick: () => act('turns') })] : 'It takes turns between what is lit in the sidebar.'), info('plan'))
}
function shares(turns) { const all = {}; for (const t of turns) if (t.name) all[t.name] = (all[t.name] ?? 0) + t.seconds; return Object.entries(all).sort((a, b) => b[1] - a[1]).map(([n, t]) => `${n} ${length(t)}`).join(', ') }
function chips(s) {
  const near = s.spot != null && [...s.marks].sort((a, b) => Math.abs(a.hz - s.spot) - Math.abs(b.hz - s.spot))[0], here = near && Math.abs(near.hz - s.spot) < 300000 ? near.hz : null
  return h('div.marks', h('div.chips', s.marks.map(m => h('span', { class: m.hz === here ? 'here' : '' }, h('strong', m.name), m.mhz))), h('p.quiet', 'It stops at whoever talks and records them, then goes on. Planes, ships, sensors and messages wait.'))
}
function live(s) {
  const p = s.playing, l = s.level ?? { snr: 0 }, on = Math.max(0, Math.min(10, Math.round(l.snr / 3)))
  const tuneIn = e => { const v = Number(e.target.value.replace(',', '.')); if (v > 0) listen(v * 1e6); else e.target.value = (p.hz / 1e6).toFixed(4) }
  return h('div.tuned', h('div.tuner', h('label.mhz', h('input', { type: 'text', inputmode: 'decimal', value: (p.hz / 1e6).toFixed(4), 'aria-label': 'Frequency in MHz', title: `Type a frequency in MHz and press Return. The ${s.kind} hears ${s.coverage} MHz.`, onkeydown: e => { if (e.key === 'Enter') e.target.blur() }, onchange: tuneIn }), 'MHz'), !p.dab && tuning(p),
      h('div.what', h('strong', p.title), h('span.quiet', p.about)), h('span.small-meter', { role: 'img', 'aria-label': `Signal: ${Math.max(0, l.snr)} decibels above the noise` }, Array.from({ length: 10 }, (_, i) => h('i', { class: i < on ? l.open ? 'on' : 'weak' : '', style: { height: 6 + i * 1.4 + 'px' } })), h('b', `${Math.max(0, l.snr)} dB`)),
      button('Back to Scanning', { icon: 'tune', kind: 'first', help: 'Stop listening live. The receiver goes on scanning by itself.', onclick: stop })),
    h('p.quiet', `Nothing else is received while you listen: no planes, ships, voices, messages or sensors. It stays here until you go back to scanning${s.longLive === 'stay' || s.staysToday ? '.' : s.longLive === 'goBack' ? ', or for five minutes at most.' : ', or asks after five minutes.'}`))
}

// MARK: What the program asks

const asked = {}
/// A question is there as long as the program waits for the answer. Another browser may give it.
function question(key, on, make) { if (on && !asked[key]) asked[key] = make(() => {}); else if (!on && asked[key]) { const d = asked[key]; delete asked[key]; if (d.element.isConnected) d.close() } }
function questions(s) {
  question('law', s.asksToRecord, () => ask('Before you listen', [
    h('p', 'The law about listening differs from country to country. In many places anyone may listen to broadcasts, radio amateurs and weather services, but not to every conversation, and some countries forbid recording or passing on what wasn’t meant for the public.'),
    h('p', 'RabbitSDR can record the conversations it finds, all on the computer it runs on. It does that only if you choose it. Without it, you can still tune in and listen live, and planes, ships, sensors, messages and pictures work as before. You can change this later in Settings or in the receiver’s plan.'),
    h('p', 'Please check what applies where you are.')], [{ words: 'Record Conversations', go: () => act('records', { on: true }) }, { words: 'Listen Without Recording', kind: 'first', first: true, go: () => act('records', { on: false }) }], { kept: true }))
  question('live', !!s.asksLive, () => {
    const never = h('input', { type: 'checkbox' }), after = s.longLive === 'stay' ? '.' : s.longLive === 'goBack' ? ', or for five minutes at most.' : '. After five minutes it asks, and goes back by itself a minute later.'
    const no = () => act('stayScanning', { on: never.checked })
    return ask('Listening live stops the scanning', [h('p', `While you listen to ${s.asksLive.mhz}, the receiver can’t pick up anything on other frequencies: no planes, ships, voices, messages or sensors. It stays like this until you go back to scanning${after}`), h('label', never, ' Don’t ask again')],
      [{ words: 'Cancel', go: no }, { words: 'Listen Live', kind: 'first', first: true, go: async () => { await hear('goLive', { on: never.checked }); setTimeout(() => app.s.playing && pick(app.s.playing.signal), 500) } }], { closed: no })
  })
  question('long', s.backToScanning != null, () => {
    const left = h('strong'), tick = () => { left.textContent = `${Math.max(0, Math.ceil((app.s.backToScanning ?? 0) - time()))} s`; if (left.isConnected || !drawn) { drawn = true; setTimeout(tick, 500) } }
    let drawn = false
    tick()
    const say = id => () => act('longLive', { id })
    return ask('Going back to scanning', [h('p', 'In ', left, '. You have been listening live', s.playing ? ` to ${s.playing.mhz}` : '', ' for five minutes. Meanwhile the receiver picks up nothing else: no planes, ships, voices, messages or sensors. Keep listening live?'), h('p.quiet', 'You can change this again in Settings, under Receiver.')],
      [{ words: 'Always', help: 'Keep listening, and never ask again', go: say('always') }, { words: 'This Time', kind: 'first', first: true, help: 'Keep listening, and ask again the next time you listen live', go: say('thisTime') }, { words: 'For Today', help: 'Keep listening, and don’t ask again until tomorrow', go: say('today') }, { words: 'Never', help: 'Go back to scanning now, and from now on after five minutes without asking', go: say('never') }], { closed: say('thisTime') })
  })
}

// MARK: Beginning

addEventListener('hashchange', route)
/// On a small screen the sidebar goes away with a click beside it.
el('middle').addEventListener('click', () => el('frame').classList.remove('pages'))
addEventListener('resize', () => { clearTimeout(typing); typing = setTimeout(app.draw, 100) })
matchMedia('(prefers-color-scheme: dark)').addEventListener('change', () => app.draw())
addEventListener('keydown', e => {
  if (e.target.closest?.('input, select, textarea, dialog, .menu')) return
  if (e.key === '/') { e.preventDefault(); document.querySelector('.search input').focus() }
  if (e.key === 'Escape' && app.picked && !e.target.closest('.map')) closeDetail()
})
/// "3 min ago" has to stay true, and a recording moves on between two pieces of news.
setInterval(() => { if (!document.hidden && app.s) { drawPage(); drawDetail() } }, 10000)
setInterval(() => { if (!document.hidden && app.s?.playing && app.s.playing.kind !== 'live') for (const c of document.querySelectorAll('.playline')) paint(c) }, 100)
setInterval(() => { if (!document.hidden && app.s && pages[app.page].slow >= 5) app.load() }, 60000)
look()
app.words = await get('explanations')
connect()
