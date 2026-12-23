// What all pages share: what the program said last, how to ask it for something, and which signal is open.

import * as sound from './sound.js'
import { h, ask, say, explain, icon, button } from './ui.js'
import { plural } from './words.js'

const token = document.querySelector('meta[name=rabbit-token]').content
/// This page among others that may be open.
export const who = [...crypto.getRandomValues(new Uint8Array(9))].map(b => b.toString(36)).join('')

export const app = {
  /// The state the program sends, and the explanations.
  s: null, words: null,
  page: 'now', part: '', query: '',
  /// The signal in the column on the right, perhaps with one of its recordings.
  picked: null, detail: null,
  /// Set by app.js.
  draw: () => {}, load: () => {}, loadDetail: () => {}, go: () => {},
}

export async function get(name, q = {}) {
  const words = new URLSearchParams(Object.entries(q).filter(([, v]) => v != null && v !== ''))
  const r = await fetch(`/data/${name}?${words}`, { cache: 'no-store' })
  if (r.status === 401 || r.status === 403) { location.reload(); throw new Error('closed') }
  if (!r.ok) throw new Error(String(r.status))
  return r.json()
}
/// Asks for something to be done. Nil if it couldn't be, which has been said then.
export async function act(name, more = {}) {
  try {
    const r = await fetch('/do', { method: 'POST', headers: { 'Content-Type': 'application/json', 'X-RabbitSDR-Token': token }, body: JSON.stringify({ act: name, ...more }) })
    if (r.status === 401 || r.status === 403) { location.reload(); return null }
    if (!r.ok) { say('That didn’t work.'); return null }
    const a = await r.json()
    if (!a.ok) { say(a.why); return null }
    return a.answer ?? {}
  } catch { say('The program doesn’t answer. Is it still running?'); return null }
}

// MARK: Listening

/// Everything that makes a sound begins here, with the click that asked for it.
let asking = 0, letting = null
export async function hear(name, more) {
  asking++
  clearTimeout(letting); letting = null
  try { await sound.open(); return await act(name, more) } finally { asking--; letGo() }
}
/// Gives the sound back in a moment, unless something plays by then, is being opened, or waits for an answer. Otherwise this page
/// would play what somebody starts in another browser, and the program would think that somebody listens.
export function letGo() {
  if (asking || !sound.isOpen()) return
  letting ??= setTimeout(() => { letting = null; const s = app.s; if (!s.playing && !s.opening && !s.asksLive) sound.close() }, 1500)
}
const here = () => ({ page: app.page, query: app.query, distance: app.distance ?? null })
export async function openSignal(x) {
  hold()
  const makes = x.loop || x.playable && x.canPlay, again = app.s.playing?.signal === x.id
  if ((makes && !again ? await hear('open', { id: x.id, ...here() }) : await act('open', { id: x.id, ...here() })) == null) return
  pick(x.id)
}
export async function tune(x) { hold(); if (await hear('tune', { id: x.id }) != null) pick(x.id) }
export async function listen(hz, mode) { if (await hear('listen', { hz, mode }) != null) followLive() }
/// Tuned by hand there is no line in a list, so the column shows whatever plays.
function followLive() { setTimeout(() => { const p = app.s.playing; if (p?.kind === 'live') pick(p.signal) }, 400) }
export async function playRecording(r, all = false) {
  hold()
  if (app.s.playing?.id === r.id && !all) return act('stop')
  awaited = r.id
  if (await hear('play', { id: r.id, all, ...here() }) == null) awaited = null
}
/// A long recording takes a moment to open. The column shows it once it plays.
let awaited = null
export function nowPlays(p) { if (awaited && p?.id === awaited) pick(p.signal, p.id) }
export function stop() { awaited = null; return act('stop') }

export function pick(id, recording = null) {
  awaited = null
  app.picked = id ? { id, recording } : null
  app.detail = null
  app.draw(); app.loadDetail()
}
/// Closes the column. What plays stops, as in the Mac app.
export function closeDetail() {
  const p = app.s?.playing
  if (p && p.signal === app.picked?.id) act('stop')
  pick(null)
}

// MARK: Lists that keep still

/// After a click the list stays as it is, so that the line doesn't move away.
let held = null, shown = []
export function hold() { if (!held) held = [...shown] }
export function release() { held = null }
export function still(rows) {
  if (!held) { shown = rows.map(r => r.id); return { rows, waiting: null } }
  const all = new Map(rows.map(r => [r.id, r])), kept = held.filter(id => all.has(id)).map(id => all.get(id)), fresh = rows.length - kept.length
  return { rows: kept, waiting: fresh > 0 || kept.some((r, i) => r !== rows[i]) ? fresh : null }
}
export function waiting(n) {
  return n == null ? null : h('button.link', { type: 'button', title: 'Since you clicked a line, the list stays as it is, so that the line doesn’t move away. This brings it up to date.', onclick: () => { release(); app.draw() } }, n > 0 ? `Show ${n} New` : 'Sort Again')
}

// MARK: Pieces of pages

const explained = name => app.words?.groups.flatMap(g => g.all).find(e => e.name === name)
export const about = key => explained(app.words?.names[key])
export function info(e, help) {
  return h('button.info', { type: 'button', 'aria-label': 'How it works', title: help ?? 'How it works', onclick: () => explain(typeof e === 'string' ? about(e) : e) }, icon('info'))
}
export function heading(title, text, key, ...controls) {
  return h('div.heading', h('div.words', h('h1', title, key && info(key)), h('p', text)), controls.some(Boolean) && h('div.controls', controls))
}
/// The parts of a page, with how much there is in each.
export function parts(all) {
  return h('div.segments', { role: 'group', 'aria-label': 'Show' }, all.map(([key, words, n]) => h('a', { href: `#${app.page}/${key}`, 'aria-current': app.part === key ? 'page' : null }, n ? `${words} ${n}` : words)))
}
/// Long lists come in pieces. One has at most so many lines, then the next begins with the last line of this one.
const LONGEST = 2000
export const piece = first => ({ most: app.most ?? first, from: app.from })
export function begin() { app.most = app.from = undefined }
export function more(d, first = 300, step = 300) {
  const left = d.count - d.before - d.rows.length
  return left > 0 && h('div.more', button(`Show ${Math.min(step, left)} More of ${d.count}`, { onclick: () => {
    release()
    if ((app.most ?? first) + step <= LONGEST) app.most = (app.most ?? first) + step
    else { begin(); app.from = d.rows.at(-1).id; document.getElementById('page').scrollTop = 0 }
    app.load()
  } }))
}
/// Stands above a piece that isn't the first.
export const newest = d => d.before > 0 && h('div.more', button('Back to the Newest', { help: `${plural(d.before, 'line', 'lines')} above these`, onclick: () => { release(); begin(); app.load() } }))
/// Whether the receiver comes to this page, and how to change that.
export function receiverBar(job) {
  const s = app.s, j = s.jobs[job], focus = s.focus
  if (!s.running || !j.can) return null
  const second = s.second && ['sensors', 'planes', 'ships'].includes(job)
  const text = s.playing?.kind === 'live' ? 'The receiver waits while you listen live.'
    : focus === job ? second ? `Your RTL-SDR stays with ${j.noun}. The Airspy does the rest.` : `The receiver stays with ${j.noun}${s.stay ? '' : ' while this page is open'}. Meanwhile nothing else is received${job === 'messages' ? ', apart from weather satellites.' : '.'}`
    : focus ? `The receiver stays with ${s.jobs[focus].noun}, as you asked.`
    : job === 'voices' && !s.records ? 'You chose not to record conversations, so the receiver doesn’t listen for them.'
    : !j.on ? `${j.title} are left out, so nothing new arrives here.`
    : second && job !== 'ships' ? 'Your RTL-SDR takes turns between sensors and planes. The Airspy does the rest.'
    : s.doing === job ? 'The receiver is here right now, and goes on in a moment.' : 'The receiver comes here in turn, every few minutes.'
  return h('div.bar', { class: focus === job ? 'on' : '' }, h('i.lamp'), h('p', text), h('div.controls',
    job === 'voices' && !s.records ? button('Record Conversations', { help: 'The receiver records whoever talks, all on the computer it is connected to. You can switch it off in Settings.', onclick: () => act('records', { on: true }) })
    : focus === job ? button('Take Turns Instead', { help: 'The receiver does its other jobs too. This page keeps what it has and goes on from there.', onclick: () => act('turns') })
    : [!focus && !j.on && button(`Take Turns With ${j.title}`, { onclick: () => act('job', { id: job, on: true }) }), button('Stay Here', { help: 'Receive nothing else while this page is open', onclick: () => act('stay', { id: job }) })]))
}
/// Recording whoever talks has to be chosen first, in these words.
export function askToRecord(title, text, yes, go) { ask(title, h('p', text), [{ words: 'Cancel' }, { words: yes, kind: 'first', first: true, go }]) }
export const tuneButton = (go, { small = false, off = false, help = 'Go to this frequency and listen live', words = 'Tune In' } = {}) => button(words, { icon: 'tune', only: small, disabled: off || !app.s.running, help, onclick: go })
export async function copy(text) { try { await navigator.clipboard.writeText(text); say('Copied') } catch { say('This browser doesn’t let the page copy.') } }
/// A setting of this browser, not of the program.
export const mine = { get: (k, or) => { try { return localStorage.getItem(k) ?? or } catch { return or } }, set: (k, v) => { try { localStorage.setItem(k, v) } catch {} } }
