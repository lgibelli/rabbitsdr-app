// Planes, ships, and what computers send each other: on a map, and as a list.

import { h, button, icon, empty, choose, menu } from './ui.js'
import { app, act, get, heading, parts, receiverBar, mine, info } from './core.js'
import { signalsPage } from './lists.js'
import { worldMap, card, legend, links } from './map.js'
import { weather } from './detail.js'
import { ago, clock, stamp, number, plural, date, exactly, isToday, listed as listing } from './words.js'

// MARK: Tables

/// Columns: [title, what to show, what to sort by, what is left out where there's little room]
const orders = {}
export function table(key, columns, rows, { chosen, choose: pick, last = () => 0 } = {}) {
  const o = orders[key] ??= { by: null, down: false }, c = columns.find(c => c.title === o.by)
  const sorted = c?.sort ? [...rows].sort((a, b) => { const x = c.sort(a), y = c.sort(b); return last(a) - last(b) || (x < y ? -1 : x > y ? 1 : 0) * (o.down ? -1 : 1) }) : rows
  return h('div.table', h('table', h('thead', h('tr', columns.map(c => h('th', { scope: 'col', class: `${c.number ? 'number' : ''} ${c.spare ? 'spare' : ''}`, 'aria-sort': c.title === o.by ? o.down ? 'descending' : 'ascending' : null },
      c.sort ? h('button', { type: 'button', onclick: () => { if (o.by === c.title) o.down = !o.down; else { o.by = c.title; o.down = false } app.draw() } }, c.title, o.by === c.title && icon(o.down ? 'down' : 'up')) : c.title)))),
    h('tbody', sorted.map(r => h('tr', { key: r.id, class: `${r.id === chosen ? 'chosen' : ''} ${r.quiet ? 'faded' : ''}`, onclick: () => { if (!String(getSelection())) pick?.(r) } },
      columns.map((c, i) => h('td', { class: `${c.number ? 'number' : ''} ${c.spare ? 'spare' : ''} ${c.wide ? 'wide' : ''}`, title: c.help?.(r) }, i === 0 && pick ? h('button.cell', { type: 'button', 'aria-pressed': String(r.id === chosen), onclick: e => { e.stopPropagation(); pick(r) } }, c.show(r)) : c.show(r))))))))
}
/// A map above and a list below, with a line between them that can be dragged.
export function split(above, below) {
  return h('div.split', h('div.above', { style: { height: mine.get('split', '46') + '%' } }, above), h('div.grip', { role: 'separator', 'aria-label': 'Between the map and the list', tabindex: '0',
    onpointerdown: e => { const el = e.currentTarget; el.setPointerCapture(e.pointerId); el._drag = true }, onpointerup: e => { e.currentTarget._drag = false },
    onpointermove: e => { if (e.currentTarget._drag) { const r = e.currentTarget.parentElement.getBoundingClientRect(); size(e.currentTarget, (e.clientY - r.top) / r.height * 100) } },
    onkeydown: e => { const by = { ArrowUp: -5, ArrowDown: 5 }[e.key]; if (by) { e.preventDefault(); size(e.currentTarget, Number(mine.get('split', '46')) + by) } } }), h('div.below', below))
}
function size(grip, v) { const s = String(Math.round(Math.max(15, Math.min(80, v)))); mine.set('split', s); grip.previousElementSibling.style.height = s + '%' }

// MARK: Planes and ships

const chosen = {}
export function arrive(page, part, id) { if (id) chosen[page === 'data' ? part : page] = id }
const talking = { aircraft: signalsPage('aircraft-talking'), ships: signalsPage('ships') }
let beaconPage
export const setBeacons = p => { beaconPage = p }

const text = {
  aircraft: { map: ['Planes say by radio who and where they are, at 1090 MHz.', 'planes'], talking: ['Pilots and controllers, and airports that read out their weather. Their conversations are under People talking too.', 'airband'], texts: ['The computers of airliners and of their companies send each other short texts.', 'acars'], beacons: ['They stand on the ground and show planes the way. They show you your direction too.', 'vor'] },
  ships: { map: ['Ships say by radio who they are and where they are going, at 161.975 and 162.025 MHz.', 'ships'], talking: ['Crews, ports and locks on marine radio. Their conversations are under People talking too.', 'narrow'], texts: ['Warnings and forecasts for ships, sent as text on medium wave. Not for navigation.', 'navtex'] },
}
const crafts = (page, kind, job) => ({
  parts: page === 'aircraft' ? ['map', 'talking', 'texts', 'beacons'] : ['map', 'talking', 'texts'], full: part => part !== 'talking', job: part => part === 'map' ? job : null,
  topics: ['crafts', 'signals', 'messages', 'beacons', 'dial', 'recordings'],
  load: async part => ({ c: await get(kind), d: part === 'talking' ? await talking[page].load() : part === 'texts' ? await get('messages', { kind: page === 'aircraft' ? 'acars' : 'navtex', most: app.most }) : part === 'beacons' ? await beaconPage.load() : null }),
  view: ({ c, d }, part) => {
    const n = c.counts, [words, key] = text[page][part]
    return [heading(page === 'aircraft' ? 'Aircraft' : 'Ships', words, key, parts(page === 'aircraft' ? [['map', 'On the Map', n.map], ['talking', 'Talking', n.talking], ['texts', 'Text Messages', n.texts], ['beacons', 'Beacons', n.beacons]] : [['map', 'On the Map', n.map], ['talking', 'Talking', n.talking], ['texts', 'Safety Messages', n.warnings]])),
      part === 'map' ? [receiverBar(job), craftsMap(c, page, kind, job)] : part === 'talking' ? talking[page].view(d) : part === 'beacons' ? beaconPage.view(d)
        : messageTable(d, page === 'aircraft' ? ['No text messages yet', 'The receiver looks for them at 131.5 to 131.8 MHz, together with the other messages.'] : ['No safety messages yet', 'The transmitters on 518 and 490 kHz take turns of ten minutes. The receiver comes by every half an hour.'])]
  },
})
export const aircraft = crafts('aircraft', 'planes', 'planes'), ships = crafts('ships', 'ships', 'ships')

function craftsMap(d, page, kind, job) {
  const planes = kind === 'planes', noun = planes ? 'plane' : 'ship', all = d.rows, pick = id => { chosen[page] = id; if (id && planes && d.looksUp) act('lookUp', { id }); app.draw() }
  if (!app.s.jobs[job].can && !all.length) return empty('aircraft', 'Planes need an RTL-SDR', 'They send at 1090 MHz, and the Airspy HF+ stops at 260 MHz. With an RTL-SDR, also one beside the Airspy, you see them here on a map. What pilots say, the text messages and the beacons come in with either.')
  if (!all.length) return empty(planes ? 'aircraft' : 'ships', d.last ? `No ${noun} at the moment` : app.s.focus === job ? `Waiting for the first ${noun}` : 'Nothing heard yet', [d.last && `The last one, ${d.last.title}, was heard at ${clock(d.last.seen)}. The diary under Now keeps them all.`,
    planes ? 'Every aircraft with the usual equipment sends several times a second. Their waves travel in straight lines, so an antenna at a window sees only part of the sky.' : 'Moving ships send every few seconds, those at anchor every three minutes. Far from the sea and from large rivers there is nothing to hear.'].filter(Boolean))
  const one = all.find(c => c.id === chosen[page]), id = one?.id, placed = all.filter(c => c.y != null).sort((a, b) => b.quiet - a.quiet), around = placed.filter(c => !c.quiet)
  const map = worldMap({
    places: placed.map(c => ({ id: c.id, y: c.y, x: c.x, filled: c.kind !== 'mark' && c.fresh, rank: c.quiet ? -1 : c.height ?? c.speed ?? 0, label: c.quiet && c.id !== id ? '' : c.title, heading: c.kind === 'mark' ? null : c.course, color: c.quiet ? '#8e8e93' : '#0a64d8' })),
    trails: (one ? [one] : around).map(c => c.track).filter(Boolean), chosen: id, choose: pick, closest: 110, area: around.length ? around.map(c => [c.y, c.x]) : null, all: 'Show All',
    card: one ? craftCard(one, d, () => pick(null)) : placed.some(c => !c.fresh) ? legend(placed.some(c => c.fresh) && ['dot', '#0a64d8', 'Heard just now'], placed.some(c => !c.fresh && !c.quiet) && ['ring', '#0a64d8', 'Where it was some minutes ago'], placed.some(c => c.quiet) && ['dot', '#8e8e93', 'Silent for five minutes or more']) : null,
  }, page)
  return split([map, !placed.length && h('p.over-map', d.why)], table(page, [
    { title: 'Name', show: c => [h('strong', c.title), c.quiet && ` Last seen ${ago(c.seen)}`], sort: c => c.title },
    { title: 'Kind', spare: true, show: c => c.type ?? (c.kind === 'mark' ? 'Buoy or station on land' : ''), sort: c => c.type ?? '~' },
    planes ? { title: 'Height', number: true, show: c => c.ground ? 'On the ground' : c.height != null ? `${number(c.height)} m` : '', help: c => c.height != null ? `${number(Math.round(c.height / 0.3048 / 25) * 25)} feet` : null, sort: c => c.height ?? -1 } : { title: 'Going to', show: c => c.destination, sort: c => c.destination ?? '~' },
    { title: 'Distance', number: true, show: c => c.away?.text, help: c => c.away ? `To the ${c.away.to} of ${d.from ?? 'you'}` : c.lost ? 'It says it doesn’t know where it is.' : 'It hasn’t said where it is.', sort: c => c.away?.km ?? 1e9 },
    { title: 'Speed', number: true, show: c => c.speed == null ? '' : planes ? `${number(c.speed)} km/h` : `${number(c.speed / 1.852, 1)} knots`, sort: c => c.speed ?? -1 },
    { title: 'Direction', spare: true, show: c => c.towards },
    { title: 'Strength', number: true, spare: true, show: c => `${c.snr} dB`, sort: c => c.snr }], [...all].sort((a, b) => a.quiet - b.quiet), { chosen: id, choose: c => pick(c.id === id ? null : c.id), last: c => c.quiet }))
}
function craftCard(c, d, close) {
  const plane = c.kind === 'plane', p = t => t && h('p', t)
  return card(c.title, close, p(c.type), c.named && p(plane ? `Number ${c.id}, which belongs to the aircraft and never changes` : `Number ${c.id}`), c.call && p(`Call sign ${c.call}`), p(c.doing), c.destination && p(`Going to ${c.destination}`), p(c.way),
    c.away && [p(`${c.away.text} from ${d.from ?? 'you'}, to the ${c.away.to}`), d.guessed && h('a.button', { href: '#settings' }, 'Set My Place')],
    c.lost != null ? p(c.lost > 0 ? `Since ${clock(c.lost)} it says it doesn’t know where it is.` : 'It says it doesn’t know where it is.') : p(c.unread),
    Math.abs(c.climb ?? 0) >= 1 && p(`${c.climb > 0 ? 'Climbing' : 'Descending'} ${Math.round(Math.abs(c.climb))} m a second`), p(`${plural(c.messages, 'message', 'messages')}, the last one ${ago(c.seen)}`), plane && !app.s.demo && facts(c, d), links(c.links))
}
function facts(c, d) {
  if (!d.looksUp) return [h('p.quiet', 'Its type, owner and route can be looked up online.'), button('Look Up Planes', { help: 'Asks adsbdb.com, adsb.lol and Planespotters.net about each plane you open. Settings can turn it off again.', onclick: async () => { await act('lookUps', { on: true }); act('lookUp', { id: c.id }) } })]
  const f = c.facts
  if (!f || f.state === 'looking') return h('p.quiet', 'Looking it up…')
  if (f.state === 'unknown') return h('p.quiet', 'adsbdb.com, adsb.lol and Planespotters.net don’t know this plane.')
  if (f.state === 'failed') return h('p.quiet', 'The services for planes didn’t answer. The app tries again in a few minutes.')
  return [(f.type || f.registration) && h('p', f.type && f.registration ? `${f.type}, registered as ${f.registration}` : f.type ?? f.registration), f.owner && h('p', `Belongs to ${f.owner}`),
    f.route && h('p', { title: `${f.airports}. The route goes with the call sign. Airlines use some call signs for more than one flight, so now and then it is out of date.` }, f.route),
    f.photo && h('p.links', h('a', { href: f.photo.page, target: '_blank', rel: 'noopener noreferrer' }, `Photo © ${f.photo.by}, on Planespotters.net`)), credit(f.sources)]
}
/// Who said what, in one line, in the words of the Mac app.
function credit(s) {
  const a = (words, href) => h('a', { href, target: '_blank', rel: 'noopener noreferrer' }, words), out = [], base = s.includes('adsbdb'), routes = s.includes('routes')
  if (base || routes) out.push('From ', a('adsbdb.com', 'https://www.adsbdb.com'), base && [', with data from ', a('PlaneBase', 'http://planebase.biz')], routes && (base ? ' and routes by David Taylor and Jim Mason' : ', with routes by David Taylor and Jim Mason'))
  if (s.includes('adsbLol')) out.push(out.length ? '. Also from ' : 'From ', a('adsb.lol', 'https://adsb.lol'), ', under the ', a('ODbL', 'https://opendatacommons.org/licenses/odbl/1-0/'))
  return out.length > 0 && h('p.quiet.small', out, '.')
}

// MARK: Messages

let opened = null
export function messageTable(d, [title, detail], pick) {
  const m = d.rows.find(m => m.id === opened)
  if (!d.rows.length) return empty('data', title, detail)
  const lookup = (m, at) => menu(at, m.calls.flatMap(c => c.links.map(l => ({ words: l.name === 'QRZ.com' ? `Look Up ${c.call} on QRZ.com` : `Where ${c.call} Is Heard, on PSK Reporter`, url: l.url }))))
  return h('div.messages', table('messages', [
      { title: 'Time', show: m => stamp(m.time) }, { title: 'Mode', show: m => m.kind }, { title: 'Frequency', number: true, spare: true, show: m => m.mhz }, { title: 'Message', wide: true, show: m => h('b', m.line), help: m => m.text }, { title: 'What it means', wide: true, show: m => h('span.quiet', m.meaning), help: m => m.meaning },
      { title: 'Strength', number: true, spare: true, show: m => m.snr == null ? '' : `${m.snr} dB` }, { title: '', show: m => m.calls && button('Look up', { icon: 'search', only: true, kind: 'plain', help: 'Look up the call signs', onclick: e => { e.stopPropagation(); lookup(m, e.currentTarget) } }) }],
    d.rows, { chosen: opened, choose: m => { opened = opened === m.id ? null : m.id; if (opened) pick?.(m); app.draw() } }),
    d.count > d.rows.length && h('div.more', button(`Show More of ${d.count}`, { onclick: () => { app.most = (app.most ?? 200) + 300; app.load() } })),
    m && (m.weather || m.long) && h('div.opened', { key: m.id }, m.weather ? m.weather.map(weather) : h('pre', m.text)))
}

const spans = [['quarter', 'Last 15 minutes'], ['hour', 'Last hour'], ['day', 'Last day'], ['week', 'Last week'], ['all', 'Everything']]
let band = '', only = false, unplaced = [], unplacedFT8 = false, meshPart = 'messages'
const dataSignals = signalsPage('data')
export const data = {
  parts: ['messages', 'mesh', 'signals'], full: part => part !== 'signals', job: part => part === 'mesh' ? null : 'messages', topics: ['messages', 'signals', 'dial', 'mesh', 'recordings'],
  load: async part => {
    const span = mine.get('span', 'day'), station = only ? chosen.messages : null
    const m = await get('messages', part === 'messages' ? { map: 1, span, band, only: station, most: app.most } : { kind: part === 'mesh' ? 'mesh' : null, most: part === 'mesh' ? app.most : 1 })
    if (band && m.bands && !m.bands.includes(band)) band = ''
    return { m, more: part === 'mesh' ? await get('mesh') : part === 'signals' ? await dataSignals.load() : null }
  },
  view: ({ m, more }, part) => [heading('Messages and data', part === 'mesh' ? 'Small radios that pass each other’s messages on, from pocket to roof to hill. A MeshCore radio of your own listens to them.' : 'Radio amateurs on FT8, JS8, WSPR, PSK31, RTTY, Olivia, MFSK, THOR, DominoEX, FSQ, MT63, Throb and packet radio, the German weather service, and navies that write to their submarines.', part === 'mesh' ? 'meshCore' : 'ft8',
      parts([['messages', 'Messages', part === 'messages' ? m.count : m.whole], ['mesh', 'MeshCore', m.counts.mesh], ['signals', 'Signals', m.counts.signals]])),
    part === 'mesh' ? mesh(more, m) : [receiverBar('messages'), part === 'signals' ? dataSignals.view(more) : traffic(m)]],
}
function traffic(d) {
  const span = mine.get('span', 'day'), showsMap = mine.get('map', 'yes') === 'yes', stations = new Map(d.stations.map(s => [s.call, s])), one = stations.get(chosen.messages), now = Date.now() / 1000, rough = d.stations.filter(s => s.country).length, n = d.stations.length
  const pick = id => { if (chosen.messages !== id) { only = false; if (id) unplaced = [] } chosen.messages = id; app.draw(); if (only === false) app.load() }
  const summary = n === 0 ? d.unplaced === 0 ? d.whole ? 'No stations in this time' : 'No stations yet' : `${plural(d.unplaced, 'station', 'stations')}, none of them said where it is`
    : `${plural(n, 'station', 'stations')} on the map, ${plural(d.lineCount, 'exchange', 'exchanges')}${rough === 0 ? '' : rough === n ? ', only their countries known' : `, ${rough} only by country`}${d.unplaced ? `. ${d.unplaced} more didn’t say where they are.` : ''}`
  const fly = list => document.querySelector('.map')?._map?.fly(list)
  // What has just come flies over the map once.
  const newest = d.rows[0]?.id
  if (showsMap && flown && newest !== flown) { const ids = []; for (const m of d.rows) { if (m.id === flown || ids.length >= 40) break; if (now - m.time < 60) ids.push(m.id) } const late = d.flights.filter(f => ids.includes(f.id)); if (late.length) setTimeout(() => fly(late), 100) }
  flown = newest
  const list = !d.rows.length && d.whole ? olderOnly(d, span) : messageTable(d, ['Nothing read yet', 'FT8 stations take turns of 15 seconds, FT4 stations of 7.5, WSPR stations of two minutes. What they send appears here once it is complete.'], m => {
    // A click on a message shows its station on the map, or says why it isn't there.
    if (!m.calls) return
    const calls = m.calls.map(c => c.call), there = calls.find(c => stations.has(c))
    if (there) { unplaced = []; if (there !== chosen.messages) pick(there) } else { chosen.messages = null; unplaced = calls; unplacedFT8 = ['FT8', 'FT4'].includes(m.kind) }
  })
  const bar = h('div.line', h('div.counts', h('span', summary)), h('div.controls', choose('Band', band, [['', 'All bands'], ...d.bands.map(b => [b, b])], v => { band = v; chosen.messages = null; unplaced = []; app.load() }), choose('Time', span, spans, v => { mine.set('span', v); app.load() }),
    button('Replay', { icon: 'play', disabled: !showsMap || !n, help: 'Show the last messages once more, flying from station to station', onclick: () => fly(d.flights) }), button('Map', { 'aria-pressed': String(showsMap), onclick: () => { mine.set('map', showsMap ? 'no' : 'yes'); app.draw() } })))
  const only_ = only && chosen.messages && h('div.bar', h('p', `Only the messages to and from ${chosen.messages}`), h('div.controls', button('Show All', { onclick: () => { only = false; app.load() } })))
  if (!showsMap) return [bar, only_, list]
  const group = one && new Set([one.call, ...one.contacts ?? []])
  return [bar, only_, split(worldMap({
    places: d.stations.filter(s => !group || group.has(s.call)).map(s => ({ id: s.call, y: s.y, x: s.x, filled: s.heard != null, rough: !!s.country, rank: s.heard ?? 0 })),
    lines: d.lines.filter(l => !one || l.a === one.call || l.b === one.call).map(l => ({ a: l.a, b: l.b, fresh: now - l.last < 45, opacity: now - l.last < 45 || one ? 0.95 : Math.max(0.3, 0.8 - (now - l.last) / 7200) })), chosen: one?.call, choose: pick, all: 'Show All Stations',
    card: one ? stationCard(one, stations, () => pick(null)) : [n > 0 && legend(['stroke', '#f08000', 'Just now'], ['stroke', '#0a64d8', 'Earlier'], ['ring', '#0a64d8', 'Called by others, not heard here'], rough > 0 && ['cross', '#0a64d8', 'Only the country is known', 'It sent no locator. The first letters of its call sign tell which country gave it out, so it is somewhere in that country, not exactly here.']),
      unplaced.length > 0 && h('p.legend', `${listing(unplaced)} didn’t say where ${unplaced.length === 1 ? 'it is, so it isn’t' : 'they are, so they aren’t'} on the map.${unplacedFT8 ? ' FT8 stations send their locator when they call CQ or first answer, not in the rest of a contact.' : ''}`)],
  }, 'messages' + band + span), list)]
}
let flown = null
function olderOnly(d, span) {
  const wide = spans.find(([k]) => k === 'all' || d.latest > Date.now() / 1000 - { quarter: 900, hour: 3600, day: 86400, week: 604800 }[k]) ?? spans[4], name = spans.find(s => s[0] === span)[1].toLowerCase()
  return empty('data', `Nothing ${band ? 'here ' : ''}in the ${name}`, d.whole === 1 ? `There is one older message, from ${clock(d.latest)}.` : `There are ${d.whole} older messages, the latest from ${clock(d.latest)}.`, button(wide[0] === 'all' ? 'Show Everything' : `Show the ${wide[1]}`, { onclick: () => { band = ''; mine.set('span', wide[0]); app.load() } }))
}
function stationCard(s, all, close) {
  const partners = [...s.contacts ?? []].sort((a, b) => all.has(b) - all.has(a)), lost = partners.filter(p => !all.has(p)).length
  return card(s.call, close, h('p', s.square ? `Somewhere in locator square ${s.square}` : s.country ? `Somewhere in ${s.country}: it sent no locator, but its call sign tells the country.` : `${s.y.toFixed(3)}°, ${s.x.toFixed(3)}°`),
    h('p', s.heard ? `Heard ${ago(s.heard)}${s.mhz ? ` on ${s.mhz} MHz` : ''}${s.snr != null ? `, ${s.snr} dB` : ''}` : 'Not heard here, only called by others'), links(s.links),
    !only && button('Only Its Messages', { help: `Keep the list to the messages to and from ${s.call}`, onclick: () => { only = true; app.load() } }),
    partners.length > 0 && h('p', `In contact with ${partners.slice(0, 6).join(', ')}${partners.length > 6 ? ` and ${partners.length - 6} more` : ''}${lost ? `. ${lost} of them didn’t say where they are.` : ''}`))
}

// MARK: MeshCore

function mesh(d, m) {
  const name = d.name, last = d.last ? `${plural(d.packets, 'packet', 'packets')} heard, the last one ${ago(d.last)}.` : 'Nothing heard yet.', all = d.stations, one = all.find(s => s.id === chosen.mesh), placed = all.filter(s => s.y != null), fresh = s => s.heard != null && Date.now() / 1000 - s.heard < 86400
  const pick = id => { chosen.mesh = id; app.draw() }, connect = q => button(`Connect ${q.name}`, { help: q.path, onclick: () => act('mesh', { id: q.path }) })
  const words = { none: 'No MeshCore radio is connected.', away: `${name} isn’t plugged in. The app listens to it again as soon as it is.`, connecting: `Asking ${name} what it knows…`, silent: `${name} doesn’t answer. Is it a MeshCore radio with the firmware called USB companion? With the one for Bluetooth it doesn’t talk over the cable.`, failed: `${name} can’t be listened to. ${d.why} The app tries again every ten seconds.`,
    listening: d.radio ? `${d.radio.name ? `“${d.radio.name}”` : name} listens at ${d.radio.mhz}, ${d.radio.khz} kHz wide, spreading factor ${d.radio.spreading}. ${last}` : 'Listening.' }[d.state]
  const bar = h('div.bar', { class: d.state === 'listening' ? 'on' : '' }, h('i.lamp'), h('p', words), h('div.controls', d.chosen ? button('Disconnect', { help: 'Stop listening to this radio. What was heard stays.', onclick: () => act('meshOff') }) : (all.length || m.rows.length) && d.devices?.map(connect)))
  if (!all.length && !m.rows.length) return [bar, d.state === 'listening' ? empty('masts', 'Nothing heard yet', 'Repeaters announce themselves once or twice a day, or even less often, and people’s radios only when their owner wants, so the map fills slowly. If nothing comes at all, compare the radio’s settings with those others use where you are: frequency, width and spreading factor all have to match.')
    : d.state !== 'none' ? empty('cable', d.state === 'connecting' ? 'One moment' : 'Waiting for the radio') : empty('data', 'MeshCore needs a radio of its own', ['These networks use LoRa, which your receiver can’t read. A small MeshCore radio on USB can, and the app shows what it hears, beside everything else. It needs the firmware called USB companion.', 'The app only listens: it never sends, and it leaves the radio’s settings alone. Messages that wait in the radio move here, so another program won’t get them any more.', !d.devices?.length && 'No radio is plugged in at the moment.'].filter(Boolean), d.devices?.map(connect))]
  return [bar, split([worldMap({ places: placed.map(s => ({ id: s.id, y: s.y, x: s.x, filled: fresh(s), rank: s.heard ?? 0, label: s.title })), chosen: one?.id, choose: pick, closest: 110, all: 'Show All Stations',
      card: one ? card(one.title, () => pick(null), h('p', one.kind), h('p', one.away ? `${one.away.text} from ${d.from ?? 'you'}, to the ${one.away.to}` : one.y == null && 'It doesn’t say where it is.'), h('p', one.heard ? `Announced itself ${ago(one.heard)}${one.way ? `, heard ${one.way}` : ''}` : 'Known to the radio from before. The app hasn’t heard it yet.'),
        one.snr != null && h('p', `${one.hops > 0 ? 'The last repeater was ' : ''}${Math.abs(one.snr)} dB ${one.snr < 0 ? 'below' : 'above'} the noise${one.rssi != null ? `, ${one.rssi} dBm` : ''}`), h('p.quiet', { title: one.id }, `Number ${one.id.slice(0, 12)}…`)) : !placed.every(fresh) && legend(['dot', '#0a64d8', 'Heard in the last day'], ['ring', '#0a64d8', 'Heard earlier, or only known to the radio']) }, 'mesh'),
      !placed.length && h('p.over-map', all.length ? 'None of the stations heard says where it is.' : 'No station has announced itself yet.')],
    [h('div.line', h('div.segments', [['messages', 'Messages', m.count], ['stations', 'Stations', all.length]].map(([k, w, n]) => h('button', { type: 'button', 'aria-pressed': String(meshPart === k), onclick: () => { meshPart = k; app.draw() } }, n ? `${w} ${n}` : w)))),
      meshPart === 'messages' ? messageTable(m, ['No messages yet', 'Messages on the channels your radio knows, and those written to it, appear here.'], q => { chosen.mesh = all.find(s => s.name === q.from)?.id })
        : table('mesh', [{ title: 'Name', show: s => h('strong', s.title), sort: s => s.title }, { title: 'Kind', spare: true, show: s => s.kind, sort: s => s.kind }, { title: 'Distance', number: true, show: s => s.away?.text, sort: s => s.away?.km ?? 1e9 }, { title: 'Way', show: s => s.way && s.way[0].toUpperCase() + s.way.slice(1), sort: s => s.hops ?? 99 }, { title: 'Strength', number: true, spare: true, show: s => s.snr == null ? '' : `${s.snr} dB`, sort: s => s.snr ?? -99 }, { title: 'Last heard', show: s => s.heard ? ago(s.heard) : 'Not yet', sort: s => -(s.heard ?? 0) }], all, { chosen: one?.id, choose: s => pick(s.id === one?.id ? null : s.id) })])]
}
