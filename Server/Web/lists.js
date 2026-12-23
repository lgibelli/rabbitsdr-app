// Lists of signals and of recordings, and the dial above them.

import { h, button, icon, menu, choose, empty, ask } from './ui.js'
import { app, act, get, openSignal, tune, listen, playRecording, stop, pick, still, waiting, release, tuneButton, hold } from './core.js'
import { ago, clock, length, second, date, isToday, exactly, dayTitle, dayKey } from './words.js'
import { strip } from './draw.js'

export const categoryIcon = { radio: 'localRadio', ham: 'voice', aircraft: 'aircraft', cb: 'cb', digital: 'recordings', image: 'images', satellite: 'satellites', beacon: 'beacons', other: 'unknown' }
const open = id => { const x = find(id); if (x) openSignal(x) }
let latest = []
const find = id => latest.find(x => x.id === id) ?? { id, playable: true, canPlay: true }

/// The dial of a page and the list below it.
export const signalsPage = (key, { topics = ['signals', 'dial', 'recordings'] } = {}) => ({
  topics,
  load: async () => { const [list, dial] = await Promise.all([get('signals', { page: key, q: app.query }), get('dial', { page: key })]); return { list, dial } },
  view: d => signals(d, key),
})
export function signals(d, key) { return [d.dial.strips.length > 0 && h('div.dial', d.dial.strips.map(s => strip(s, d.dial.at, app.picked?.id, open))), signalList(d.list, key)] }

export function signalList(d, key, { onlyMarked = false } = {}) {
  const marked = d.marked, { rows, waiting: n } = onlyMarked ? { rows: [], waiting: null } : still(d.rows), count = marked.length + rows.length
  latest = [...marked, ...d.rows]
  return [h('div.line', h('div.counts',
      h('span', onlyMarked ? count === 1 ? '1 bookmark' : `${count} bookmarks` : count === 1 ? '1 signal' : `${count} signals`),
      !onlyMarked && d.unlisted > 0 && [h('span', { title: 'Somebody transmitted, or something nearby caused interference, but it was gone before it could be recorded.' }, d.all ? `${d.unlisted} of them with nothing to hear or read` : `${d.unlisted} more with nothing to hear or read`), h('button.link', { type: 'button', onclick: () => act('showsAll', { on: !d.all }) }, d.all ? 'Hide' : 'Show')],
      waiting(n)),
    h('div.controls',
      !onlyMarked && h('label.least', { title: 'Hides weaker signals on this page and its map. What the app has read, such as a station’s name, always stays. Everything is still received and recorded.' }, h('span', d.least === d.any ? 'Any strength' : `At least ${d.least} dB${d.weaker > 0 ? `, ${d.weaker} hidden` : ''}`), h('input', { type: 'range', min: d.any, max: d.most, value: d.least, 'aria-label': 'Least strength', onchange: e => { release(); act('least', { page: key, value: Number(e.target.value) }) } })),
      h('label', 'Sort by ', choose('Sort by', d.sort, d.sorts.map(s => [s.key, s.title]), v => { release(); act('sort', { text: v }) })))),
  count === 0 ? nothing(d, key)
    : onlyMarked ? h('div.rows', marked.map(signalRow))
    : [marked.length > 0 && h('div.rows', h('h2', 'Bookmarks'), marked.map(signalRow)), rows.length > 0 && h('div.rows', marked.length > 0 && h('h2', 'Other signals'), rows.map(signalRow))]]
}
function nothing(d, key) {
  if (app.query) return empty('search', `No results for “${app.query}”`, 'Try other words, or part of a frequency.')
  if (d.weaker > 0) return empty('recordings', 'Nothing this strong', d.weaker === 1 ? 'One weaker signal is hidden.' : `${d.weaker} weaker signals are hidden.`, button('Show Any Strength', { onclick: () => act('least', { page: key, value: d.any }) }))
  if (key === 'satellites' && !app.s.firstSweep) return empty('satellites', 'No satellite above you right now', app.s.satellites ? 'Weather satellites pass a few times a day, for about ten minutes. The app watches for them and keeps their pictures.' : 'Receiving weather pictures is switched off in the receiver’s plan.')
  return empty('recordings', app.s.firstSweep ? 'Still looking' : 'Nothing here right now', app.s.firstSweep ? 'Signals appear here as they are found.' : 'Many signals come and go. The receiver keeps checking.')
}

/// How it plays now: live, its last minute, or not at all.
export function plays(x) { const p = app.s.playing; return p && p.signal === x.id ? p.kind : null }

export function signalRow(x) {
  const kind = plays(x), live = kind === 'live', active = kind || app.picked?.id === x.id, faded = Date.now() / 1000 - x.seen > 1800
  const old = x.said && x.seen - x.said > 120 ? `At ${clock(x.said)}: ` : ''
  const help = x.loop ? `Play the last ${length(x.loop.seconds)} heard. They may come from several visits, the latest at ${clock(x.loop.recorded)}.`
    : x.dab ? x.canPlay ? 'A station of a DAB block. A click tunes in' : x.playable ? 'DAB blocks are 1.5 MHz wide; this receiver hears 0.77 MHz at once. An RTL-SDR can play it' : 'An old DAB station, which the app can’t play. Show what was read'
    : x.playable ? 'Nothing recorded here, so a click tunes in' : 'Show what was read'
  return h('div.row', { key: x.id, class: `${active ? 'active' : ''} ${faded ? 'faded' : ''}`, style: { '--c': `var(--${x.category})` }, oncontextmenu: e => { e.preventDefault(); signalMenu(x, e) } },
    h('button.open', { type: 'button', disabled: !x.canOpen, title: help, 'aria-label': `${x.loop ? `${kind === 'loop' ? 'Stop' : 'Play'} ${length(x.loop.seconds)} recorded of` : 'Tune in to'} ${x.mhz}, ${x.name}, ${x.away ? 'not received lately' : `${x.snr} dB, heard ${ago(x.seen)}`}`, onclick: () => openSignal(x) },
      icon(live ? 'live' : kind === 'loop' ? 'stop' : categoryIcon[x.category], 'mark'),
      h('span.what', h('strong', x.mhz), h('span', { class: x.strong ? 'ink' : '', title: x.lost ? `${x.name} isn’t in OurAirports’ list of aircraft beacons on this frequency, so it can’t be put on the map. It may be new, or have a new name.` : null }, x.title)),
      h('span.says', { class: x.morse ? 'mono' : '', title: x.text }, x.text && old + x.text),
      x.away ? h('span.away', { title: 'The bookmark stays. As soon as something is received here, it appears again.' }, 'Not received lately') : [
        h('span.snr', { title: 'Strength above the noise' }, `${x.snr} dB`),
        h('span.when', { title: `Last on the air ${exactly(x.seen)}` }, h('span', ago(x.seen)), x.use?.times && h('small', { title: `${x.use.times === 1 ? 'One transmission' : `${x.use.times} transmissions`} received here, ${length(x.use.seconds)} in all, since ${clock(x.use.since)}. People talking, under Frequencies, compares them all.` }, `${x.use.times}×, ${length(x.use.seconds)}`)),
        h('span.loop', recorded(x))]),
    live ? button('Stop', { icon: 'stop', help: 'Stop listening here', onclick: stop }) : x.playable ? tuneButton(() => tune(x), { off: !x.canPlay, help: x.canPlay ? 'Go to this frequency and listen live' : 'Only an RTL-SDR takes in a whole DAB block' }) : h('span.gap'),
    x.dab ? h('span') : bookmark(x), button('More', { icon: 'more', only: true, kind: 'plain', onclick: e => signalMenu(x, e.currentTarget) }))
}
function recorded(x) {
  if (x.loop) return [h('span.small-play', icon('play'), length(x.loop.seconds)), h('small', clock(x.loop.recorded))]
  if (x.fm) return h('small', { title: 'FM stations play all day, so they aren’t recorded. Tune In plays one live.' }, 'Live only')
  if (!x.waits) return null
  const gone = Date.now() / 1000 - x.seen > 1800, s = app.s, comes = s.running && s.mode !== 'paused' && s.jobs.stations.on
  return h('small', { title: gone ? 'It was seen while searching, but was gone before the receiver came back to record it.' : !comes ? 'It was seen while searching. The receiver is off or paused, or Radio stations are left out of the receiver’s plan, so it doesn’t come back to record it.' : 'It was seen while searching. The receiver will come back to record it, strong signals first.' }, gone || !comes ? 'Not recorded' : 'No recording yet')
}
export const bookmark = x => button(x.marked ? 'Remove Bookmark' : 'Bookmark', { icon: x.marked ? 'bookmarked' : 'bookmark', only: true, kind: 'plain', 'aria-pressed': String(x.marked), help: x.marked ? 'Remove the bookmark' : 'Bookmark this frequency. It’s then listed first and in the library, also while nothing is received there.', onclick: () => act('bookmark', { id: x.id, on: !x.marked }) })

function signalMenu(x, at) {
  menu(at, [{ words: 'Show Details', go: () => { hold(); pick(x.id) } }, ...(x.dab ? [] : [
    { words: x.marked ? 'Remove Bookmark' : 'Bookmark', go: () => act('bookmark', { id: x.id, on: !x.marked }) },
    { words: x.given ? 'Rename…' : 'Bookmark with a Name…', go: () => type('Name of the bookmark', `${x.mhz} is listed first, under this name.`, x.given ?? '', 'Save', text => act('rename', { id: x.id, text })) }, '-',
    x.blocked ? { words: 'Record Conversations Here Again', go: () => act('unblock', { hz: x.hz }) } : { words: 'Never Record Conversations Here', go: () => act('block', { hz: x.hz, text: x.name }) }])])
}
/// Asks for a few words.
export function type(title, text, value, yes, go) {
  const field = h('input', { type: 'text', value, maxlength: 200, placeholder: 'Who or what is it?', 'aria-label': 'Who or what is it?', autofocus: true, onkeydown: e => { if (e.key === 'Enter') { e.preventDefault(); d.close(); go(field.value) } } })
  const d = ask(title, [h('p', text), field], [{ words: 'Cancel' }, { words: yes, kind: 'first', go: () => go(field.value) }])
  field.select()
}

// MARK: Recordings

export function recordingRow(r, inLibrary = false) {
  const playing = app.s.playing?.id === r.id, active = playing || app.picked?.recording === r.id, picture = r.kind === 'picture', body = [
    h('span.what', h('strong', r.mhz), h('span', { class: r.heard ? '' : 'ink' }, [r.note ?? r.title, r.extras].filter(Boolean).join(', '))),
    h('span.says', { title: r.words ? `${r.words}\n\nWritten down by the computer, so expect mistakes.` : r.text }, r.words ?? r.text),
    h('span.snr', picture ? '' : length(r.seconds)),
    h('span.when', { title: exactly(r.start) }, h('span', second(r.start)), h('small', inLibrary || !isToday(r.start) ? date(r.start) : ago(r.start)))]
  return h('div.row.recording', { key: r.id, class: `${active ? 'active' : ''} ${r.heard ? '' : 'new'}`, style: { '--c': `var(--${r.category})` }, oncontextmenu: e => { e.preventDefault(); recordingMenu(r, e, inLibrary) } },
    picture ? h('a.open', { href: `/picture?id=${r.id}`, target: '_blank', title: 'Open the picture', onclick: () => act('heard', { id: r.id, on: true }) }, h('img.thumb', { src: `/picture?id=${r.id}`, alt: '', loading: 'lazy' }), body)
      : h('button.open', { type: 'button', 'aria-label': `${playing ? 'Stop' : 'Play'} ${r.mhz}, ${r.title}, ${Math.round(r.seconds)} seconds, ${ago(r.start)}${r.heard ? '' : ', not heard yet'}`, onclick: () => playRecording(r) }, icon(playing ? 'stop' : 'play', 'mark'), body),
    !inLibrary && r.kind === 'chatter' ? button('Block', { icon: 'block', only: true, kind: 'plain', help: `Never record ${r.mhz} again. You can undo this under People talking, Skipped.`, onclick: () => act('block', { hz: r.hz, text: r.title }) }) : h('span'),
    saveButton(r), button('More', { icon: 'more', only: true, kind: 'plain', onclick: e => recordingMenu(r, e.currentTarget, inLibrary) }))
}
const days = n => `${n} more ${n === 1 ? 'day' : 'days'}`
export const saveButton = (r, words = false) => button(r.saved ? words ? 'Saved' : 'Remove from Library' : words ? 'Save to Library' : 'Save', { icon: r.saved ? 'kept' : 'library', only: !words, kind: words ? '' : 'plain', 'aria-pressed': String(r.saved), help: r.saved ? `Remove from the library. It stays ${days(app.s.days)}, like a new recording, and is then deleted.` : 'Keep in the library', onclick: () => act('save', { id: r.id, on: !r.saved }) })
export const law = 'Save the recording as a file. Many countries forbid passing on conversations that weren’t meant for the public, so check the law where you are.'
function recordingMenu(r, at, inLibrary) {
  const erase = () => { if (app.picked?.recording === r.id) pick(null); act('delete', { id: r.id }) }
  menu(at, [app.s.running && r.kind !== 'picture' && { words: 'Tune In', go: () => listen(r.hz, r.mode) },
    { words: 'Save as a File…', url: `/${r.kind === 'picture' ? 'picture' : 'sound'}?id=${r.id}&save=1`, save: true },
    { words: r.heard ? 'Mark as Not Heard' : 'Mark as Heard', go: () => act('heard', { id: r.id, on: !r.heard }) },
    { words: 'Mark All as Heard', go: () => act('allHeard', { page: inLibrary ? 'library' : app.page, query: app.query, distance: app.distance }) }, '-',
    { words: 'Add a Note…', go: () => type('Note', 'The recording is kept in the library with your note.', r.note ?? '', 'Save to Library', text => act('save', { id: r.id, on: true, text })) }, '-',
    r.blocked ? { words: `Unblock ${r.mhz}`, go: () => act('unblock', { hz: r.hz }) } : { words: `Block ${r.mhz}`, go: () => act('block', { hz: r.hz, text: r.title }) },
    { words: 'Delete', kind: 'danger', go: () => r.saved ? ask('Delete this recording from the library?', h('p', 'It can’t be brought back.'), [{ words: 'Cancel', first: true }, { words: 'Delete', kind: 'danger', go: erase }]) : erase() }])
}
/// Newest first, under the day they were made.
export function byDay(rows, row, time = r => r.start) {
  const out = []
  for (const r of rows) { const k = dayKey(time(r)); if (out.at(-1)?.k !== k) out.push({ k, rows: [] }); out.at(-1).rows.push(r) }
  return out.map(d => h('div.rows', { key: 'day' + d.k }, h('h2', dayTitle(d.k)), d.rows.map(row)))
}
/// The rest of a long list comes when asked for.
export const more = (shown, all) => all > shown ? h('div.more', button(`Show ${Math.min(300, all - shown)} More of ${all}`, { onclick: () => { app.most = (app.most ?? 300) + 300; app.load() } })) : null
