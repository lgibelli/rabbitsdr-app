// People talking, all recordings, the library and the bookmarks.

import { h, button, icon, empty, choose, segments, ask, toggle } from './ui.js'
import { app, act, get, heading, parts, receiverBar, listen, playRecording, still, waiting, release, hear, askToRecord, tuneButton, pick } from './core.js'
import { signalsPage, signalList, signalRow, recordingRow, byDay, more } from './lists.js'
import { ago, clock, length, exactly, plural } from './words.js'

const onAir = signalsPage('people')
const distance = () => segments('Distance', app.distance ?? '', [['', 'All distances'], ['sight', 'In line of sight'], ['horizon', 'Over the horizon']], v => { app.distance = v || null; release(); app.load() })
const list = () => ({ q: app.query, distance: app.distance, most: app.most ?? 300 })
const kept = n => n === 1 ? 'a day' : `${n} days`

export const people = {
  parts: ['conversations', 'signals', 'frequencies', 'skipped'], topics: ['recordings', 'signals', 'dial'],
  load: async part => part === 'signals' ? { ...await onAir.load(), ...await get('recordings', { page: 'people', ...list(), most: 1 }) } : get(part === 'conversations' ? 'recordings' : 'frequencies', { page: 'people', ...list() }),
  view: (d, part) => {
    const n = d.counts
    return [heading('People talking', part === 'conversations' ? app.s.jobs.voices.on ? `The app records whenever somebody talks and the receiver isn’t busy with you. Deleted after ${kept(d.days)} unless you save them.` : 'Recording conversations is switched off.'
        : part === 'signals' ? 'Where the receiver heard somebody on the ham bands, on CB and on walkie-talkies. Click one to hear its last minute.' : part === 'frequencies' ? 'Where people talk, and how much, as far as the receiver was there.'
        : 'Frequencies you blocked, and those that never pause, such as recorded airport information. When one of those falls silent more often than not, it’s recorded again by itself.', 'narrow',
        parts([['conversations', 'Conversations', n.conversations], ['signals', 'On the Air', n.signals], ['frequencies', 'Frequencies', n.frequencies], ['skipped', 'Skipped', n.skipped]])),
      receiverBar('voices'), part === 'conversations' ? conversations(d) : part === 'signals' ? onAir.view(d) : part === 'frequencies' ? frequencies(d) : skipped(d)]
  },
}
function conversations(d) {
  const { rows, waiting: n } = still(d.rows)
  return [h('div.line', h('div.counts', distance(), d.count > 0 && h('span', `${plural(d.count, 'recording', 'recordings')}, ${d.new === 0 ? 'all heard' : `${d.new} not heard yet`}`), waiting(n)),
      h('div.controls', button('Where to Listen…', { help: 'Fewer places means each is checked more often', onclick: whereToListen }), playNew(d))),
    rows.length ? [byDay(rows, r => recordingRow(r)), more(d.rows.length, d.count)]
      : app.query ? empty('search', `No results for “${app.query}”`) : !app.s.jobs.voices.on ? empty('people', 'Not recording conversations', 'You can still tune in and listen live.', button('Record Conversations', { onclick: () => app.s.records ? act('job', { id: 'voices', on: true }) : act('records', { on: true }) }))
      : app.distance && d.any ? empty('people', `Nothing ${app.distance === 'sight' ? 'in line of sight' : 'from over the horizon'} yet`, null, button('Show All Distances', { onclick: () => { app.distance = null; app.load() } }))
      : empty('people', 'Nothing yet', app.s.firstSweep ? 'Recording starts after the first look around.' : 'Voices come and go. Leave the program running and look again later.')]
}
/// Like new mail: start with the oldest not heard yet and go on from there.
const playNew = d => button(d.firstIsNew ? 'Play New' : 'Play All', { icon: 'play', kind: 'first', disabled: !d.first, help: 'Play one after another, oldest first', onclick: () => playRecording({ id: d.first }, true) })

function frequencies(d) {
  const most = Math.max(1, ...d.rows.map(u => d.order === 'seconds' ? u.seconds : u.times)), times = d.rows.reduce((n, u) => n + u.times, 0)
  return [h('div.line', h('div.counts', distance(), d.rows.length > 0 && h('span', { title: 'Beacons, clocks, sensors, broadcasters and everything else that never stops are left out, and so are digital messages.' }, `${plural(times, 'transmission', 'transmissions')}, ${length(d.rows.reduce((n, u) => n + u.seconds, 0))} in all, since ${clock(Math.min(...d.rows.map(u => u.since)))}`)),
      h('div.controls', h('label', 'Sort by ', choose('Sort by', d.order, d.orders.map(o => [o.key, o.title]), v => act('order', { text: v }))))),
    d.rows.length === 0 ? app.query ? empty('search', `No results for “${app.query}”`) : empty('recordings', 'Nothing counted yet', 'Each time somebody talks, the app counts the transmission and how long it took.')
      : h('div.rows', d.rows.map(u => { const r = u.recording, plays = r && app.s.playing?.id === r.id
        return h('div.row.usage', { key: u.hz + u.mode, class: plays ? 'active' : '', style: { '--c': `var(--${u.category})` } },
          h('button.open', { type: 'button', disabled: !r && !app.s.running, title: r ? 'Play the last recording from here' : 'No recording from here is left, so a click tunes in', onclick: () => r ? playRecording(r) : listen(u.hz, u.mode) }, icon(plays ? 'stop' : 'people', 'mark'), h('span.what', h('strong', u.mhz), h('span', u.name)),
            h('span.share', h('i', { style: { width: `${Math.max(2, 100 * (d.order === 'seconds' ? u.seconds : u.times) / most)}%` } })), h('span.sum', { title: `About ${length(u.seconds / u.times)} each. Counted since ${clock(u.since)}, whenever the receiver was there.` }, h('span', plural(u.times, 'transmission', 'transmissions')), h('small', `${length(u.seconds)} in all`)), h('span.when', { title: `Last heard ${exactly(u.last)}` }, ago(u.last))),
          tuneButton(() => listen(u.hz, u.mode)), u.blocked ? button('Unblock', { onclick: () => act('unblock', { hz: u.hz }) }) : button('Block', { icon: 'block', only: true, kind: 'plain', help: `Never record ${u.mhz} again`, onclick: () => act('block', { hz: u.hz, text: u.name }) })) }))]
}
function skipped(d) {
  const why = { blocked: 'blocked by you', constant: 'never pauses', wanted: 'never pauses, recorded anyway' }
  const change = { blocked: ['Unblock', 'unblock', 'Record conversations here again'], constant: ['Record Anyway', 'want', 'Record here although it never pauses'], wanted: ['Skip Again', 'unwant', 'Leave it out again because it never pauses'] }
  if (!d.skipped.length) return empty('block', app.query ? 'Nothing found' : 'No frequency skipped', 'To stop recording conversations on a frequency, press the crossed circle beside one of its recordings.')
  return h('div.rows', d.skipped.map(s => { const r = s.recording, plays = r && app.s.playing?.id === r.id, [words, name, help] = change[s.why]
    return h('div.row', { key: s.hz, class: plays ? 'active' : '', style: { '--c': `var(--${s.category})` } },
      h('button.open', { type: 'button', disabled: !r && !app.s.running, title: r ? 'Play the last recording from here' : 'Nothing recorded here is left, so a click tunes in', onclick: () => r ? playRecording(r) : listen(s.hz) }, icon(plays ? 'stop' : { blocked: 'block', constant: 'endless', wanted: 'record' }[s.why], 'mark'), h('span.what', h('strong', s.mhz), h('span', [s.name, why[s.why]].filter(Boolean).join(', '))), h('span.says', r?.words), r && h('span.loop', h('span.small-play', icon('play'), length(r.seconds)), h('small', clock(r.start)))),
      tuneButton(() => listen(s.hz)), button(words, { help, onclick: () => act(name, { hz: s.hz }) })) }))
}

/// Where to listen for conversations, and how long.
async function whereToListen() {
  let d = await get('recordings', { page: 'people', most: 1 })
  const box = h('div'), again = async (name, more) => { if (await act(name, more) != null) { d = await get('recordings', { page: 'people', most: 1 }); draw() } }
  const line = (words, on, change, off = false) => { const t = toggle(words, on, change); t.disabled = off; return h('label.choice', h('span', words), t) }
  const draw = () => { const p = d.plan
    box.replaceChildren(line('Record whenever somebody talks', p.on, v => app.s.records || !v ? again('job', { id: 'voices', on: v }) : again('records', { on: true })), h('hr'),
      line('Only at my bookmarks', p.onlyMarks, v => again('onlyMarks', { on: v }), !p.marks && !p.onlyMarks), ...p.places.map(q => line(q.name, q.on, v => again('listenAt', { id: q.key, on: v }), p.onlyMarks)),
      h('p.quiet', p.onlyMarks ? 'It goes round the bookmarks where people talk, in AM, FM or SSB, and nowhere else.' : `The receiver hears 0.6 MHz at a time. The fewer places you choose, the less it misses.${p.marks ? '' : ' Bookmark frequencies where people talk to listen only there.'}`), h('hr'),
      line('Stay until a conversation is over', p.stays, v => again('stays', { on: v })), h('p.quiet', 'It waits half a minute or more for an answer on the ham bands, some seconds elsewhere, and records everything, however long it takes. Meanwhile nothing else is received. Switched off, it moves on after a short silence, and after three minutes at the latest.')) }
  draw()
  ask('Where to listen', box, [{ words: 'Done', kind: 'first' }])
}

// MARK: Everything recorded, what was saved, and the bookmarks

const saved = inLibrary => ({
  topics: ['recordings', 'signals'], load: () => get('recordings', { page: inLibrary ? 'library' : 'recordings', q: app.query, most: app.most ?? 300 }),
  view: d => {
    const { rows, waiting: n } = still(d.rows)
    return [heading(inLibrary ? 'Library' : 'All recordings', inLibrary ? 'What you want to keep: frequencies you bookmarked, and recordings you saved.' : `Everything recorded, conversations and all the rest. Deleted after ${kept(d.days)} unless you save it.`, null,
        d.count > 0 && h('span.quiet', `${plural(d.count, 'recording', 'recordings')}, ${d.new === 0 ? 'all heard' : `${d.new} not heard yet`}`), waiting(n), playNew(d)),
      rows.length || d.marked.length ? [d.marked.length > 0 && h('div.rows', h('h2', 'Bookmarked frequencies'), d.marked.map(signalRow)), rows.length > 0 && h('div.rows', d.marked.length > 0 && h('h2', 'Saved recordings'), rows.map(r => recordingRow(r, inLibrary))), more(d.rows.length, d.count)]
        : app.query ? empty('search', `No results for “${app.query}”`) : inLibrary ? empty('library', 'Nothing saved yet', 'Press the books next to a recording to keep it for good, or the bookmark next to a signal to find its frequency again.')
        : empty('recordings', 'Nothing yet', app.s.firstSweep ? 'Recording starts after the first look around.' : 'Leave the program running and look again later.')]
  },
})
export const library = saved(true), recordings = saved(false)

export const bookmarks = { topics: ['signals'], load: () => get('signals', { page: 'everything', q: app.query }), view: d => [
  heading('Bookmarks', 'The frequencies you marked. They are also listed first on their own page.'), scanBar(),
  d.marked.length ? signalList(d, 'everything', { onlyMarked: true }) : empty('bookmark', app.query ? 'Nothing found' : 'No bookmarks yet', 'Click the bookmark next to a signal to keep its frequency here, with a name of your own if you like.')] }
function scanBar() {
  const s = app.s, n = s.marks.length, on = s.scansMarks, these = n === 1 ? 'the bookmark' : `the ${n} bookmarks`, all = s.allMarks
  if (!s.running || !all) return null
  const text = n === 0 ? 'Bookmark frequencies where people talk, in AM, FM or SSB, and the receiver can go round them alone, like the memory of a scanner.' : on ? `The receiver goes round ${these} where people talk, and records whoever does. Nothing else is received.`
    : s.onlyMarks ? `Between its other jobs, the receiver listens for voices only at ${these} where people talk.` : `${n === all ? n === 1 ? 'This bookmark is' : `These ${n} bookmarks are` : `${n} of these ${all} bookmarks ${n === 1 ? 'is' : 'are'}`} where people talk. The receiver can go round them alone, like the memory of a scanner.`
  return h('div.bar', { class: on ? 'on' : '' }, h('i.lamp'), h('p', text), h('div.controls', on ? button('Stop Scanning', { help: 'The receiver takes turns between its jobs again, and listens for voices everywhere', onclick: () => act('scan') })
    : [s.onlyMarks && button('Listen Everywhere', { help: 'Listen for voices in all the places chosen under Where to Listen', onclick: () => act('everywhere') }), n > 0 && button('Scan Bookmarks', { help: 'Listen only at these frequencies, record whoever talks, and receive nothing else', onclick: () => s.records ? act('bookmarks')
      : askToRecord('Scanning records whoever talks at your bookmarks', 'You chose to listen without recording. Scanning needs recording to be on, for this and from now on, until you switch it off in Settings.', 'Record Conversations and Scan', () => act('bookmarks', { all: true })) })]))
}
