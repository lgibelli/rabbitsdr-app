// Settings, with what each choice means written under it.

import { h, button, choose, toggle, segments, say } from './ui.js'
import { app, act, get, heading, mine } from './core.js'
import { size, moment, listed, plural } from './words.js'
import * as sound from './sound.js'

const section = (title, foot, ...rows) => h('section', title && h('h2', title), h('div.box', rows), foot && h('p.quiet', foot))
const row = (words, control) => h('label.choice', h('span', words), control)

export const settings = { topics: ['settings', 'recordings'], load: () => get('settings'), view: d => [h('div.heading', h('div.words', h('h1', 'Settings'))), h('div.settings',
  section('Where you are', place(d), h('label.choice', h('span', 'Locator or degrees'), h('input', { type: 'text', value: d.place, placeholder: 'JO62QN or 52.5, 13.4', maxlength: 60, spellcheck: false, onchange: e => act('place', { text: e.target.value }) }))),
  section('Receiver', 'Only one receiver works at a time. What it takes turns between is chosen in the sidebar: each row has a switch, and Scan above them switches all. Each page says whether the receiver comes there, and can let it stay.',
    row('Receiver', choose('Receiver', d.preferred, [['', 'Whichever is plugged in'], ...d.receivers.map(r => [r, r])], v => act('receiver', { text: v })))),
  section('Listening live', d.longLive === 'ask' && d.staysToday ? 'Today it keeps listening, as you chose. Tomorrow it asks again.' : 'While you listen live, the receiver picks up nothing else. After five minutes it can say so and go back to scanning a minute later, unless you keep listening.',
    row('After five minutes live', choose('After five minutes live', d.longLive, [['ask', 'Ask, then go back to scanning'], ['stay', 'Keep listening'], ['goBack', 'Go back to scanning']], v => act('afterLive', { text: v })))),
  section('Weather maps', `The German weather service sends maps to ships by short-wave fax. The app takes the one with highs, lows and fronts over the North Atlantic and Europe, at ${listed(d.mapTimes.map(moment))}. Each takes twenty minutes, and nothing else is received meanwhile. While you use the receiver for something else, or a page keeps it, the map has to wait. It comes only if Satellites is switched on in the sidebar.`,
    row('Receive the newest map four times a day', toggle('Receive the newest map four times a day', d.maps, v => act('maps', { on: v })))),
  section('Conversations', 'Off, nothing of a conversation is kept: not the patrol’s recordings, not the last minute of a signal where people talk, not what you listen to live. Broadcasts, beacons, messages and pictures are kept either way. Check the law where you are.',
    row('Record conversations', toggle('Record conversations', d.records, v => act('records', { on: v })))),
  section('Keeping', `Recordings saved to the library are never deleted automatically. FT8, FT4, JS8, WSPR, PSK31, RTTY, Olivia, MFSK, THOR, DominoEX, FSQ, MT63, Throb, packet radio, ACARS, teletype and MeshCore are kept as text for ${d.messageDays} days, because they take almost no room. The lines in the diary, also those about planes and ships, are deleted after the same time as the recordings. Cars are never saved.`,
    row('Delete recordings after', h('span', h('input', { type: 'number', min: 1, max: 90, value: d.keepDays, title: 'A new number counts once it has stayed for ten seconds.', 'aria-label': 'Days', onchange: e => keepDays(e.target, d.keepDays) }), d.keepDays === 1 ? ' day' : ' days')),
    h('div.choice', h('span', 'Library'), h('span', size(d.library))), h('div.choice', h('span', 'Other recordings'), h('span', size(d.other))), h('div.choice', h('span', 'Library folder'), h('span.select.path', d.folder))),
  section('Sound', 'Automatic cleans up voices and leaves music, Morse code and data alone. Recordings are stored unfiltered, so you can change this at any time. With some noise left, voices sound more natural. What you change beside a signal, such as its volume or filter, is remembered for that frequency.',
    row('Noise filter', choose('Noise filter', d.filter, d.filters.map(f => [f, f]), v => act('filter', { text: v }))), h('div.choice', h('span', 'Noise to take away'), segments('Noise to take away', d.strength, d.strengths.map(f => [f, f]), v => act('strength', { text: v }))),
    row('Volume', h('input', { type: 'range', min: 0, max: 1, step: 0.02, value: d.volume, onchange: e => { sound.setVolume(Number(e.target.value)); act('volume', { value: Number(e.target.value) }) } })),
    h('div.choice', h('span', 'Each frequency'), h('span', d.habits === 0 ? 'None has its own settings yet' : `${d.habits} ${d.habits === 1 ? 'has settings of its own ' : 'have settings of their own '}`, d.habits > 0 && button('Forget Them', { onclick: () => act('forgetHabits') })))),
  h('section', h('h2', 'Online'), h('p.quiet', 'What the receiver picks up stays on the computer it is connected to. Your browser gets the map pictures straight from OpenStreetMap while a map is open. The program goes online only for what is switched on below. Links open only when you click them.')),
  section('Planes', 'The receiver hears a plane’s number, call sign, position, height and speed. Its type, registration, owner and route come from adsbdb.com, adsb.lol and Planespotters.net, only for the plane you open, and are kept for an hour. These sites learn which plane you looked at and your internet address. Since the plane is near you, that tells them roughly where you are.',
    row('Look up the planes you open', toggle('Look up the planes you open', d.looksUp, v => act('lookUps', { on: v })))),
  section('Satellites, beacons and famous signals', 'The orbits of satellites change from day to day, and other lists now and then: which satellites work, where the beacons for aircraft are, and when famous stations are on the air. The app gets them from rabbitsdr.com, or the orbits from celestrak.org if that doesn’t answer. It sends nothing about you or what you receive. New beacons count from the next start on.',
    row('Get fresh lists once a day', toggle('Get fresh lists once a day', d.lists, v => act('lists', { on: v })))),
  section('This browser', null, h('div.choice', h('span', 'Look'), segments('Look', mine.get('look', ''), [['', 'Like the system'], ['light', 'Light'], ['dark', 'Dark']], v => { mine.set('look', v); look(); app.draw() }))),
  h('p.quiet', `RabbitSDR ${d.version}. `, h('a', { href: 'https://rabbitsdr.com', target: '_blank', rel: 'noopener' }, 'rabbitsdr.com')))] }
/// Fewer days delete recordings, so a field that was emptied or holds nonsense goes back to what it was.
async function keepDays(field, before) {
  const v = Number(field.value)
  if (!field.value.trim() || !Number.isInteger(v) || v < 1 || v > 90) { field.value = before; say('Recordings can be kept for 1 to 90 days.') } else if (await act('keepDays', { value: v }) == null) field.value = before
}
function place(d) {
  const use = 'For the times when satellites pass, and for how far planes, ships and stations are from you.'
  return d.placeIs === 'known' ? `${use} It stays on the computer the receiver is connected to.` : d.placeIs === 'unknown' ? 'This is no place the program knows. Type a locator such as JO62QN, or latitude and longitude such as 52.5, 13.4.'
    : d.city ? `Distances and the times when satellites pass are worked out for ${d.city}, the city of your time zone. Type your locator or latitude and longitude, and they are worked out for you.` : `Type your locator or latitude and longitude. ${use}`
}
export function look() { const v = mine.get('look', ''); document.documentElement.dataset.look = v }
