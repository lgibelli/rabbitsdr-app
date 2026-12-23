// The rabbit of the icon, whose ears are telescopic antennas. It looks left and right while the receiver scans and hops each
// time it moves on, puts its ears out when a signal is heard, puts headphones on to play a recording, and sleeps when the
// receiver stops. The pieces and the way it moves are those of the Mac app.

import { h, still } from './ui.js'

const poses = {
  scan: { top: 70, waves: 1 }, caught: { lean: 6, lit: 1, waves: 1, wide: 1 }, live: { lean: 4, lit: 0.8, waves: 1 },
  playback: { lean: -4, top: 70, phones: 1 }, stop: { lean: -30, middle: 100, top: 85, shut: 1 },
}
const parts = ['lean', 'middle', 'top', 'lit', 'waves', 'wide', 'shut', 'phones']
const pose = m => Object.fromEntries(parts.map(k => [k, poses[m][k] ?? 0]))
/// The ears overshoot a little, as a spring would, the rest fades.
function mix(a, b, f) { const s = 1 + 2.2 * (f - 1) ** 3 + 1.2 * (f - 1) ** 2, e = f * f * (3 - 2 * f); return Object.fromEntries(parts.map((k, i) => [k, a[k] + (b[k] - a[k]) * (i < 3 ? s : e)])) }
const says = { scan: 'The rabbit looks around while the receiver scans', caught: 'The rabbit has its ears out: a signal is being received', live: 'The rabbit listens with its ears out', playback: 'The rabbit listens to a recording with headphones on', stop: 'The rabbit sleeps: the receiver is stopped' }

const images = {}
for (const n of ['head', 'earl1', 'earl2', 'earl3', 'earr1', 'earr2', 'earr3']) { const i = new Image(); i.src = `/rabbit-${n}.png`; i.onload = () => { stale = true }; images[n] = i }
let stale = true
const ears = [
  { lower: ['earl1', 340, 382, 154, 258], middle: ['earl2', 310, 282, 86, 122], top: ['earl3', 244, 122, 102, 174], base: [432.75, 560], ball: [284.5, 163.5], axis: [-0.3511, -0.9363], side: 1 },
  { lower: ['earr1', 528, 382, 158, 258], middle: ['earr2', 626, 282, 90, 122], top: ['earr3', 674, 122, 106, 174], base: [589.25, 560], ball: [737.5, 163.5], axis: [0.3511, -0.9363], side: -1 },
]
const cream = '242,237,230', ink = '31,31,31', amber = '255,199,61', coral = '250,112,99', rad = Math.PI / 180

let mood = 'scan', from = pose('scan'), changed = -10, hopped = -10, dial = null
const seconds = () => performance.now() / 1000
const at = t => still() ? pose(mood) : mix(from, pose(mood), Math.min(1, (t - changed) / 0.5))

export function rabbit(m, d) {
  const t = seconds()
  if (m !== mood) { from = at(t); mood = m; changed = t; if (m === 'caught') hopped = t; stale = true }
  if (d !== dial) { dial = d; if (mood === 'scan' && t - hopped > 1.5) hopped = t }
  return h('canvas.rabbit', { role: 'img', 'aria-label': says[m], width: 72, height: 72, made: run })
}
function run(el) {
  const g = el.getContext('2d')
  let before = 0
  const tick = () => {
    if (!el.isConnected) return
    const t = seconds()
    // Asleep, or for whoever wants no movement, it keeps still.
    const moves = !still() && !(mood === 'stop' && t - changed > 1)
    if (!document.hidden && (stale || moves && t - before > 1 / 24)) { before = t; stale = t - changed < 1; draw(g, el.width, t) }
    requestAnimationFrame(tick)
  }
  tick()
}
export function draw(g, size, t) {
  const p = at(t), quiet = still()
  g.setTransform(1, 0, 0, 1, 0, 0)
  g.fillStyle = 'rgb(0,41,237)'
  g.fillRect(0, 0, size, size)
  // While scanning it looks left, then right, every ten seconds, and the ears lean the same way.
  let look = mood === 'live' ? 0.9 : 0
  if (mood === 'scan' && !quiet) { const k = t % 10 / 10, ease = x => { x = Math.min(1, Math.max(0, x)); return x * x * (3 - 2 * x) }; look = (k < 0.15 ? -1 : k < 0.35 ? -1 + 2 * ease((k - 0.15) / 0.2) : k < 0.65 ? 1 : k < 0.85 ? 1 - 2 * ease((k - 0.65) / 0.2) : -1) * Math.min(1, (t - changed) / 0.5) }
  const since = t - hopped, hop = quiet || since > 0.35 ? 0 : Math.sin(Math.PI * since / 0.35) * (mood === 'caught' ? 70 : 40), period = mood === 'caught' ? 1.1 : mood === 'playback' ? 0.9 : 2.6
  const pulse = shift => { if (quiet || mood === 'scan') return 1; const k = ((t / period - shift) % 1 + 1) % 1; return k < 0.3 ? k / 0.3 : 1 - (k - 0.3) / 0.7 }
  const glow = quiet ? p.lit : p.lit * (mood === 'caught' ? 0.55 + 0.45 * (0.5 + 0.5 * Math.sin(2 * Math.PI * t / period)) : 0.8)
  const arc = (x, y, r, from, wide, c, o) => { g.beginPath(); g.arc(x, y, r, from * rad, (from + 70) * rad); g.lineWidth = wide; g.lineCap = 'round'; g.strokeStyle = `rgba(${c},${o})`; g.stroke() }
  const k = size / 984
  g.scale(k, k); g.translate(-20, -40 - hop)
  if (p.phones > 0.01 && !quiet) { g.translate(512, 1000); g.rotate(3 * p.phones * Math.sin(2 * Math.PI * t / 1.8) * rad); g.translate(-512, -1000) }
  for (const e of ears) {
    g.save()
    g.translate(...e.base); g.rotate((e.side * p.lean + 4 * look) * rad); g.translate(-e.base[0], -e.base[1])
    const up = p.middle + p.top, bx = e.ball[0] - e.axis[0] * up, by = e.ball[1] - e.axis[1] * up
    if (glow > 0.01) { const r = g.createRadialGradient(bx, by, 0, bx, by, 95); r.addColorStop(0, `rgba(${amber},${0.9 * glow})`); r.addColorStop(1, `rgba(${amber},0)`); g.fillStyle = r; g.beginPath(); g.arc(bx, by, 95, 0, 7); g.fill() }
    for (const [[n, x, y, w, t], shift] of [[e.top, up], [e.middle, p.middle], [e.lower, 0]]) if (images[n].complete && images[n].naturalWidth) g.drawImage(images[n], x - e.axis[0] * shift, y - e.axis[1] * shift, w, t)
    if (p.lit > 0.01) { g.fillStyle = `rgba(${amber},${0.6 * p.lit})`; g.beginPath(); g.arc(bx, by, 41, 0, 7); g.fill() }
    if (p.waves > 0.01) for (const [r, w, s] of [[104, 30, 0], [166, 34, 0.25]]) arc(bx, by, r, e.side > 0 ? 145 : -35, w, cream, p.waves * pulse(s))
    g.restore()
  }
  if (images.head.complete && images.head.naturalWidth) g.drawImage(images.head, 204, 520, 610, 504)
  eyes(g, p, look)
  if (p.phones > 0.01) phones(g, p.phones, pulse, arc)
}
/// A bar for the lid with half a pupil under it. Wide open, the pupils are whole; shut, only the bars are left.
function eyes(g, p, look) {
  const box = (x, y, w, t, r, c) => { g.fillStyle = c; g.beginPath(); g.roundRect(x, y, w, t, r); g.fill() }, bars = (y, o) => { for (const x of [386, 636]) box(x - 78.5, y, 157, 16, 7, `rgba(${ink},${o})`) }, disc = (x, y, r, c) => { g.fillStyle = c; g.beginPath(); g.arc(x, y, r, 0, 7); g.fill() }
  const lazy = (1 - p.wide) * (1 - p.shut)
  if (lazy > 0.01) { for (const x of [386, 636]) { const c = x + 36 * look; g.save(); g.beginPath(); g.rect(c - 40, 754, 80, 40); g.clip(); disc(c, 754, 37.5, `rgba(${ink},${lazy})`); g.restore() } bars(740, lazy) }
  if (p.wide > 0.01) { for (const x of [386, 636]) { disc(x, 772, 36, `rgba(${ink},${p.wide})`); disc(x + 12, 760, 9, `rgba(255,255,255,${p.wide})`) } bars(712, p.wide) }
  if (p.shut > 0.01) bars(750, p.shut * (1 - p.wide))
}
function phones(g, on, pulse, arc) {
  const y = 836 - 120 * (1 - on)
  g.beginPath()
  for (let a = 198; a <= 342; a += 3) g[a === 198 ? 'moveTo' : 'lineTo'](507 + 301 * Math.cos(a * rad), y + 280 * Math.sin(a * rad))
  g.lineWidth = 34; g.lineCap = g.lineJoin = 'round'; g.strokeStyle = `rgba(${coral},${on})`; g.stroke()
  for (const [x, side] of [[206, -1], [808, 1]]) {
    g.fillStyle = `rgba(${coral},${on})`; g.beginPath(); g.roundRect(x - 52, y - 92, 104, 184, 48); g.fill()
    g.fillStyle = `rgba(${ink},${0.75 * on})`; g.beginPath(); g.roundRect(side < 0 ? x + 22 : x - 48, y - 66, 26, 132, 13); g.fill()
    for (const [r, w, s] of [[112, 26, 0], [168, 30, 0.25]]) arc(x, y, r, side < 0 ? 165 : -55, w, cream, on * pulse(s))
  }
}
