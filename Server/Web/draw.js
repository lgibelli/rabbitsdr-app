// What is drawn rather than written: the dial, the waterfall, the digits of the display, and the shapes behind some signals.

import { h, color, paint, still } from './ui.js'
import { water, onLine } from './sound.js'

export const categoryColor = c => color(c)
const quiet = () => color('quiet'), ink = () => color('ink')

// MARK: The digits and the meter of the status

const lit = { 0: 'abcdef', 1: 'bc', 2: 'abged', 3: 'abgcd', 4: 'fgbc', 5: 'afgcd', 6: 'afgedc', 7: 'abc', 8: 'abcdefg', 9: 'abcdfg', '-': 'g', ' ': '' }
/// In a box 12 wide and 22 high, before slanting.
const parts = {
  a: [1.8, 1.5, 2.8, 0.5, 9.2, 0.5, 10.2, 1.5, 9.2, 2.5, 2.8, 2.5], b: [11, 2.2, 12, 3.2, 12, 9.3, 11, 10.3, 10, 9.3, 10, 3.2], c: [11, 11.7, 12, 12.7, 12, 18.8, 11, 19.8, 10, 18.8, 10, 12.7], d: [1.8, 20.5, 2.8, 19.5, 9.2, 19.5, 10.2, 20.5, 9.2, 21.5, 2.8, 21.5],
  e: [1, 11.7, 2, 12.7, 2, 18.8, 1, 19.8, 0, 18.8, 0, 12.7], f: [1, 2.2, 2, 3.2, 2, 9.3, 1, 10.3, 0, 9.3, 0, 3.2], g: [1.8, 11, 2.8, 10, 9.2, 10, 10.2, 11, 9.2, 12, 2.8, 12],
}
export function digits(text, height = 16) {
  const unit = height / 23, wide = 16 * unit, dot = Math.max(3, height * 0.16), gap = Math.max(1, Math.round(height / 14)), chars = [...text]
  const width = chars.reduce((n, c) => n + (c === '.' ? dot : wide), 0) + gap * (chars.length - 1)
  return h('canvas.digits', { role: 'img', 'aria-label': text.includes('-') ? 'No frequency' : `${text.trim()} megahertz`, style: { width: width + 'px', height: height + 'px' }, draw: g => {
    g.fillStyle = ink()
    let x = 0
    for (const c of chars) {
      if (c === '.') { g.globalAlpha = 1; g.fillRect(x, 20.1 * unit, 2 * unit, 2 * unit); x += dot + gap; continue }
      for (const [name, p] of Object.entries(parts)) {
        g.globalAlpha = (lit[c] ?? '').includes(name) ? 1 : 0.08
        g.beginPath()
        for (let i = 0; i < p.length; i += 2) g[i ? 'lineTo' : 'moveTo'](x + (p[i] - 0.14 * p[i + 1] + 3.1) * unit, (p[i + 1] + 0.5) * unit)
        g.fill()
      }
      x += wide + gap
    }
  } })
}
/// A bar for every 3 dB above the noise. Past the ninth, as past S9, they change colour.
export function meter(snr, count = 15) {
  const on = snr == null ? 0 : Math.max(0, Math.min(count, Math.round(snr / 3)))
  return h('span.meter', { role: 'img', 'aria-label': snr == null ? 'Signal: nothing measured' : `Signal: ${Math.max(0, snr)} decibels above the noise` }, Array.from({ length: count }, (_, i) => h('i', { class: i < on ? i >= 9 ? 'hot' : 'on' : '', style: { height: Math.round(12 * (0.35 + 0.65 * i / (count - 1))) + 'px' } })))
}

// MARK: The dial

/// One strip: the bands, how strong everything was, and the signals as dots.
export function strip(s, at, picked, open, about) {
  const span = s.to - s.from, x = (hz, w) => (hz - s.from) / span * w
  let over = null
  const y = (v, t) => t - 20 - Math.max(0, Math.min(60, v)) / 60 * (t - 28)
  const near = (e, el) => { const r = el.getBoundingClientRect(), px = e.clientX - r.left, py = e.clientY - r.top; let best = null, d = 18; for (const q of s.signals) { const k = Math.hypot(x(q.hz, r.width) - px, (y(q.snr, r.height) - py) * 0.5); if (k < d) { d = k; best = q } } return best }
  const canvas = h('canvas.strip', { role: 'img', 'aria-label': `Map of ${s.signals.length} signals from ${s.marks[0]?.text ?? ''} to ${s.marks.at(-1)?.text ?? ''} megahertz. The list below has the same signals.`,
    onpointermove: e => { const el = e.currentTarget, n = near(e, el); el.style.cursor = n?.open ? 'pointer' : 'default'; if (n?.id !== el._over?.id) { el._over = n; tip(el, n, x, y); paint(el) } },
    onpointerleave: e => { e.currentTarget._over = null; tip(e.currentTarget, null); paint(e.currentTarget) },
    onclick: e => { const n = near(e, e.currentTarget); if (n?.open) open(n.id) },
    draw: (g, w, t, el) => {
      const low = t - 20
      for (const b of s.bands) {
        const a = x(b.from, w), n = Math.max(1, x(b.to, w) - a)
        g.fillStyle = color(b.category)
        g.globalAlpha = b.on ? 0.1 : 0.02; g.fillRect(a, 0, n, low)
        g.globalAlpha = b.on ? 0.9 : 0.2; g.fillRect(a, low, n, 3)
      }
      g.globalAlpha = 1; g.font = '11px system-ui, sans-serif'; g.fillStyle = quiet(); g.textAlign = 'center'
      s.marks.forEach((m, i) => { const last = i === s.marks.length - 1, a = x(m.hz, w); if (!last && a > w - 75) return; const right = a > w - 30; g.textAlign = right ? 'right' : 'center'; g.fillText(last ? m.text + ' MHz' : m.text, right ? Math.min(a, w - 2) : a, t - 4) })
      g.beginPath(); g.moveTo(0, low)
      s.levels.forEach((v, i) => g.lineTo(x(s.first + i * s.step, w), y(v, t)))
      g.lineTo(w, low); g.closePath()
      g.globalAlpha = 0.2; g.fillStyle = ink(); g.fill()
      if (at != null && at >= s.from && at <= s.to) { g.globalAlpha = 0.7; g.fillRect(x(at, w) - 1, 0, 2, low) }
      for (const q of s.signals) {
        const big = q.id === picked || q.id === el._over?.id, r = big ? 6 : 4
        g.globalAlpha = 1; g.beginPath(); g.arc(x(q.hz, w), y(q.snr, t), r, 0, 7); g.lineWidth = 3; g.strokeStyle = color('paper'); g.stroke()
        g.globalAlpha = q.faint ? 0.4 : 1; g.fillStyle = color(q.category); g.fill()
      }
    } })
  return h('div.strip-box', canvas, h('div.tip', { hidden: true, 'aria-hidden': 'true' }))
}
function tip(el, s, x, y) {
  const t = el.parentElement.querySelector('.tip')
  t.hidden = !s
  if (!s) return
  const r = el.getBoundingClientRect(), a = x(s.hz, r.width)
  t.replaceChildren(h('strong', s.mhz), h('span', `${s.name}, ${s.snr} dB`))
  t.style.left = (a > r.width - 220 ? a - 200 : a + 12) + 'px'
  t.style.top = Math.min(y(s.snr, r.height), r.height - 50) + 'px'
}
/// A piece of the dial with one signal in the middle of its neighbours.
export function neighbours(d, s, open) {
  const span = d.to - d.from, x = (hz, w) => 8 + (hz - d.from) / span * (w - 16)
  return h('canvas.neighbours', { role: 'img', 'aria-label': `${s.mhz} among ${d.near.length} other signals`, title: `${d.band || 'Between bands'}, in ${d.from < 1e6 ? 'kHz' : 'MHz'}. Click another dot to go there.`,
    onclick: e => { const r = e.currentTarget.getBoundingClientRect(), px = e.clientX - r.left; const n = d.near.map(q => [q, Math.abs(x(q.hz, r.width) - px)]).sort((a, b) => a[1] - b[1])[0]; if (n && n[1] < 12) open(n[0].id) },
    draw: (g, w, t) => {
      const low = t - 16, y = v => low - 6 - Math.max(0, Math.min(50, v)) / 50 * (low - 16), unit = d.from < 1e6 ? 1e3 : 1e6
      g.globalAlpha = 0.7; g.fillStyle = color(s.category); g.fillRect(0, low, w, 2)
      g.globalAlpha = 1; g.fillStyle = quiet(); g.font = '11px system-ui, sans-serif'
      for (let k = 0; k <= 4; k++) { const hz = d.from + k / 4 * span; g.textAlign = k === 0 ? 'left' : k === 4 ? 'right' : 'center'; g.fillText((hz / unit).toFixed(unit === 1e3 ? 0 : span > 4e5 ? 1 : 2), x(hz, w), t - 2) }
      for (const q of d.near) { g.globalAlpha = 0.55; g.fillStyle = color(q.category); g.beginPath(); g.arc(x(q.hz, w), y(q.snr), 3, 0, 7); g.fill() }
      g.globalAlpha = 1; g.fillStyle = ink(); g.fillRect(x(s.hz, w) - 0.75, 0, 1.5, low)
      g.fillStyle = color(s.category); g.beginPath(); g.arc(x(s.hz, w), y(s.snr), 6, 0, 7); g.fill()
    } })
}

// MARK: The waterfall

const SPAN = 768000 * 768 * 5 / 4096
const ramp = Array.from({ length: 256 }, (_, i) => { const t = i / 255, mix = (a, b, c) => t < 0.5 ? a + (b - a) * t * 2 : b + (c - b) * (t - 0.5) * 2; return [mix(10, 37, 225), mix(22, 125, 240), mix(34, 224, 255)] })
const widths = { wfm: 150000, nfm: 12500, am: 9000, usb: 2700, lsb: 2700, cw: 500, lrpt: 115000, dab: 1536000 }
export function waterfall(p, listen) {
  return h('canvas.waterfall', { role: 'img', 'aria-label': `Waterfall of the signals around ${p.mhz}`, title: 'Click a bright streak to hear it',
    made: el => { onLine.do = () => paint(el) }, gone: () => { onLine.do = () => {} },
    onclick: e => { const r = e.currentTarget.getBoundingClientRect(); listen(Math.round((water.centre + (e.clientX - r.left - r.width / 2) / r.width * SPAN) / 100) * 100) },
    draw: (g, w, t) => {
      g.fillStyle = 'rgb(10,22,34)'; g.fillRect(0, 0, w, t)
      if (!water.lines.length) return
      const small = document.createElement('canvas')
      small.width = 768; small.height = 110
      const s = small.getContext('2d'), d = s.createImageData(768, 110)
      for (let i = 3; i < d.data.length; i += 4) d.data[i] = 0
      water.lines.forEach((line, y) => { for (let x = 0; x < 768; x++) { const c = ramp[line[x]], i = (y * 768 + x) * 4; d.data[i] = c[0]; d.data[i + 1] = c[1]; d.data[i + 2] = c[2]; d.data[i + 3] = 255 } })
      s.putImageData(d, 0, 0)
      g.drawImage(small, 0, 0, w, t)
      const by = w / SPAN, wide = Math.max(3, (widths[p.mode] ?? 0) * by), middle = w / 2 + (p.hz - water.centre) * by + (p.mode === 'usb' ? wide / 2 : p.mode === 'lsb' ? -wide / 2 : 0)
      g.strokeStyle = '#fff'; g.lineWidth = 1.5; g.strokeRect(middle - wide / 2 - 2, 1, wide + 4, t - 2)
    } })
}
/// The shape of the recording that plays. A click goes to another place in it.
export function playLine(outline, p, seek) {
  return h('canvas.playline', { tabindex: '0', role: 'slider', 'aria-label': 'Place in the recording', 'aria-valuemin': '0', 'aria-valuemax': String(Math.round(p.seconds)), 'aria-valuenow': String(Math.round(p.progress * p.seconds)),
    onpointerdown: e => { const el = e.currentTarget, go = e => { const r = el.getBoundingClientRect(); seek(Math.max(0, Math.min(1, (e.clientX - r.left) / r.width))) }; go(e) },
    onkeydown: e => { const by = { ArrowLeft: -5, ArrowRight: 5 }[e.key]; if (by) { e.preventDefault(); seek(Math.max(0, Math.min(1, p.progress + by / Math.max(1, p.seconds)))) } },
    draw: (g, w, t) => {
      const n = Math.floor(w / 3), at = Math.min(1, p.progress + (Date.now() - p.received) / 1000 / Math.max(1, p.seconds)) * w
      for (let i = 0; i < n; i++) {
        const from = Math.floor(i * outline.length / n), v = Math.max(0, ...outline.slice(from, Math.max(from + 1, Math.floor((i + 1) * outline.length / n)))), high = Math.max(2, v * (t - 4))
        g.globalAlpha = i * 3 < at ? 1 : 0.35; g.fillStyle = color(p.category); g.fillRect(i * 3, (t - high) / 2, 2, high)
      }
      g.globalAlpha = 1; g.fillStyle = ink(); g.fillRect(at - 1, 0, 2, t)
    } })
}

// MARK: What some signals look like

/// Moves as long as it can be seen.
function moving(tag, props, draw) {
  return h(tag, { ...props, made: el => { const go = () => { if (!el.isConnected) return; if (!document.hidden) paint(el); requestAnimationFrame(go) }; if (!still()) requestAnimationFrame(go) }, draw })
}
const beamAt = () => (Date.now() / 6000 % 1) * 360
/// The beacon in the middle with its antenna turning, and where the receiver is as seen from there.
export function compass(degrees) {
  return moving('canvas.compass', { 'aria-hidden': 'true', title: 'The green shape is how strong the beacon is in each direction. It turns with the antenna. The grey ring is the north signal, which leaves in all directions each time the beam passes north.' }, (g, w, t) => {
    const beam = still() ? degrees : beamAt(), cx = w / 2, cy = t / 2, r = Math.min(w, t) / 2 - 22, green = color('beacon'), rad = Math.PI / 180
    const at = (d, k) => [cx + Math.sin(d * rad) * r * k, cy - Math.cos(d * rad) * r * k], circle = ([x, y], r) => { g.beginPath(); g.arc(x, y, r, 0, 7) }, line = (a, b) => { g.beginPath(); g.moveTo(...a); g.lineTo(...b); g.stroke() }
    const strength = d => (1 + 0.45 * Math.cos((d - beam) * rad)) / 1.45
    g.strokeStyle = quiet(); g.lineWidth = 1.5; circle([cx, cy], r); g.stroke()
    for (let d = 0; d < 360; d += 30) line(at(d, 0.92), at(d, 1))
    g.fillStyle = ink(); g.font = '600 13px system-ui, sans-serif'; g.textAlign = 'center'; g.textBaseline = 'middle'
    for (const [d, s] of [[0, 'N'], [90, 'E'], [180, 'S'], [270, 'W']]) g.fillText(s, ...at(d, 1.14))
    const flash = beam / 90
    if (flash < 1 && !still()) { g.globalAlpha = 0.9 * (1 - flash); g.lineWidth = 3; circle([cx, cy], Math.max(1, flash * r)); g.stroke() }
    g.beginPath(); for (let d = 0; d < 360; d += 4) g[d ? 'lineTo' : 'moveTo'](...at(d, 0.78 * strength(d))); g.closePath()
    g.fillStyle = g.strokeStyle = green; g.globalAlpha = 0.16; g.fill(); g.globalAlpha = 0.6; g.lineWidth = 1.5; g.stroke()
    const you = at(degrees, 0.78)
    g.globalAlpha = 1; g.setLineDash([3, 3]); line([cx, cy], you); g.setLineDash([])
    g.strokeStyle = ink(); g.lineWidth = 5; g.lineCap = 'round'; line(at(beam + 180, 0.17), at(beam, 0.17))
    circle(at(beam, 0.17), 5); g.fill()
    g.fillStyle = ink(); circle([cx, cy], 4); g.fill()
    const heard = Math.pow(Math.max(0, Math.cos((beam - degrees) * rad)), 6)
    g.fillStyle = green; g.globalAlpha = 0.3 * heard; circle(you, 7 + 9 * heard); g.fill(); g.globalAlpha = 1; circle(you, 7); g.fill()
    g.fillStyle = ink(); g.fillText('You', you[0] + Math.cos(degrees * rad) * 24, you[1] + Math.sin(degrees * rad) * 18)
  })
}
/// Both signals of the beacon as they arrive, while its beam turns once.
export function turnOf(north, direction, degrees) {
  return moving('canvas.turn', { role: 'img', 'aria-label': `The two signals during one turn of the beam. The direction signal has its peak ${Math.round(degrees) % 360}° after the north signal`, title: 'One turn of the beam takes a thirtieth of a second. The letters show where it points.' }, (g, w, t) => {
    const wide = w - 16, high = t - 17, x = d => 8 + d / 360 * wide, y = v => high / 2 - Math.max(-1.15, Math.min(1.15, v)) * (high / 2 - 5) / 1.15, beam = beamAt(), line = d => { g.beginPath(); g.moveTo(x(d), 0); g.lineTo(x(d), high); g.stroke() }
    g.font = '600 11px system-ui, sans-serif'; g.textAlign = 'center'; g.fillStyle = quiet()
    for (const [d, s] of [[0, 'N'], [90, 'E'], [180, 'S'], [270, 'W'], [360, 'N']]) { g.globalAlpha = 0.3; g.strokeStyle = quiet(); line(d); g.globalAlpha = 1; g.fillText(s, x(d), high + 13) }
    g.strokeStyle = color('beacon'); g.lineWidth = 1.5; g.setLineDash([3, 3]); line(degrees); g.setLineDash([])
    if (!still()) { g.strokeStyle = ink(); g.globalAlpha = 0.6; g.lineWidth = 1; line(beam); g.globalAlpha = 1 }
    for (const [wave, c] of [[north, quiet()], [direction, color('beacon')]]) {
      g.strokeStyle = g.fillStyle = c; g.lineWidth = 2; g.lineJoin = 'round'
      g.beginPath(); wave.forEach((v, k) => g[k ? 'lineTo' : 'moveTo'](x((k + 0.5) * 360 / wave.length), y(v))); g.stroke()
      if (!still() && wave.length) { g.beginPath(); g.arc(x(beam), y(wave[Math.min(wave.length - 1, Math.floor(beam / 360 * wave.length))]), 4, 0, 7); g.fill() }
    }
  })
}
/// The last minute of a time signal: one column for each second, from its beginning at the top to its end.
export function minute(d) {
  return h('canvas.minute', { role: 'img', 'aria-label': 'The last minute, one column for each second', draw: (g, w, t) => {
    const wide = w / 60, low = d.odds ? t - 32 : t
    d.rows.forEach((row, i) => {
      const back = d.rows.length - 1 - i, column = d.second != null ? (d.second - back + 120) % 60 : 59 - back, high = low / row.length
      row.forEach((v, k) => { g.globalAlpha = 0.06 + 0.94 * v; g.fillStyle = color('accent'); g.fillRect(column * wide, k * high, wide - 1, high + 0.5) })
    })
    g.globalAlpha = 1; g.fillStyle = ink()
    if (d.second == null) return
    g.fillRect((d.second + 1) * wide - 1.5, 0, 2, low)
    if (!d.odds) return
    g.font = `${Math.min(11, wide * 1.3)}px ui-monospace, monospace`; g.textAlign = 'center'
    d.odds.forEach((v, i) => { const column = (d.second - (d.odds.length - 1 - i) + 120) % 60; if (column === 59) return; g.fillStyle = v >= 1 ? ink() : quiet(); g.fillText(Math.abs(v) < 1 ? '?' : v > 0 ? '1' : '0', (column + 0.45) * wide, low + 11) })
    g.fillStyle = quiet(); g.font = '10px system-ui, sans-serif'
    for (const p of d.parts ?? []) { const a = p.from * wide, n = (p.to - p.from + 1) * wide; g.fillRect(a, low + 15, n - 1, 1); const s = p.name === 'Weekday' ? 'Wkd' : p.name; if (g.measureText(s).width < n + 6) g.fillText(s, a + n / 2, low + 27) }
  } })
}
/// How the waves get here: from next door, in a straight line, by way of the sky, or both.
export function way(reach) {
  return h('canvas.way', { 'aria-hidden': 'true', draw: (g, w, t) => {
    g.scale(w / 200, t / 56); g.lineCap = g.lineJoin = 'round'
    const line = (p, c, wide = 1.8, dash = []) => { g.strokeStyle = c; g.lineWidth = wide; g.setLineDash(dash); g.beginPath(); p.forEach((q, i) => g[i ? 'lineTo' : 'moveTo'](...q)); g.stroke(); g.setLineDash([]) }, dot = (x, y, r, c) => { g.fillStyle = c; g.beginPath(); g.arc(x, y, r, 0, 7); g.fill() }, i = ink()
    g.globalAlpha = 0.35; g.fillStyle = color('beacon'); g.beginPath(); g.moveTo(0, 56)
    if (reach === 'close') { g.lineTo(0, 50); g.lineTo(200, 50) } else { g.lineTo(0, 52); g.quadraticCurveTo(100, 34, 200, 52) }
    g.lineTo(200, 56); g.fill(); g.globalAlpha = 1
    const antenna = (x, foot, top) => { line([[x, foot], [x, top]], i, 1.6); line([[x - 4, top], [x + 4, top]], i, 1.6) }
    if (reach === 'close') {
      const c = color('sensors')
      line([[28, 50], [28, 30], [48, 17], [68, 30], [68, 50]], i, 1.6); antenna(60, 24, 10)
      line([[102, 40], [62, 12]], c, 1.5, [3, 4]); line([[150, 40], [62, 12]], c, 1.5, [3, 4]); dot(102, 43, 4.5, c)
      line([[138, 47], [138, 43], [143, 39], [157, 39], [162, 43], [162, 47], [138, 47]], i, 1.6); dot(144, 48, 3, i); dot(157, 48, 3, i)
      return
    }
    if (reach !== 'sight') { g.strokeStyle = quiet(); g.lineWidth = 1.5; g.setLineDash([4, 4]); g.beginPath(); g.moveTo(0, 14); g.quadraticCurveTo(100, -2, 200, 14); g.stroke(); g.setLineDash([]) }
    if (reach === 'sight') {
      const c = color('aircraft')
      line([[60, 29], [24, 9]], c); line([[60, 29], [122, 22]], c); line([[60, 29], [168, 12]], c); antenna(60, 44, 29); line([[118, 43], [122, 22], [126, 43]], i, 1.6)
      line([[12, 8], [36, 8]], color('satellite'), 3); g.fillStyle = color('satellite'); g.fillRect(20, 4, 8, 8)
      g.save(); g.translate(166, 3); g.scale(0.62, 0.62); g.fillStyle = c; g.fill(new Path2D('M21.500 12c0-.8-.7-1.400-1.500-1.400h-5L10.500 3.500H8.400l2.300 7.100H6.200L4.400 8.200H2.800L4 12l-1.200 3.800h1.600l1.800-2.400h4.500l-2.300 7.100h2.100l4.500-7.100h5c.8 0 1.500-.6 1.500-1.400z')); g.restore()
    } else if (reach === 'horizon') { line([[16, 40], [58, 8], [100, 42], [142, 8], [184, 40]], color('beacon')); antenna(16, 49, 39); antenna(184, 49, 39) }
    else { line([[60, 29], [24, 37]], color('ham')); line([[60, 29], [122, 5], [186, 40]], color('digital')); antenna(60, 44, 29); antenna(24, 48, 37); antenna(186, 50, 40) }
  } })
}
/// The antenna as the advice says to set it up: standing, lying flat in a V seen from above, or a wire from a window.
export function antenna(stance) {
  return h('canvas.antenna-picture', { 'aria-hidden': 'true', draw: (g, w, t) => {
    const line = (p, wide, o = 1, dash = []) => { g.globalAlpha = o; g.strokeStyle = ink(); g.lineWidth = wide; g.lineCap = g.lineJoin = 'round'; g.setLineDash(dash); g.beginPath(); p.forEach((q, i) => g[i ? 'lineTo' : 'moveTo'](...q)); g.stroke(); g.setLineDash([]); g.globalAlpha = 1 }, foot = (x, y) => { g.fillStyle = color('accent'); g.beginPath(); g.roundRect(x - 5, y - 5, 10, 10, 2.5); g.fill() }
    if (stance === 'upright') { line([[w / 2, 3], [w / 2, t - 3]], 2); foot(w / 2, t / 2) }
    else if (stance === 'flat') { const x = w * 0.32, y = t / 2, arm = t * 0.42; line([[x, 2], [x, t - 2]], 1, 0.35, [2, 3]); line([[x, y], [x + arm * 0.866, y - arm / 2]], 2); line([[x, y], [x + arm * 0.866, y + arm / 2]], 2); foot(x, y); g.fillStyle = quiet(); g.font = '700 8px system-ui'; g.fillText('N', x + 4, 8) }
    else { line([[3, t * 0.45], [w * 0.42, t * 0.45], [w * 0.42, t - 6], [3, t - 6], [3, t * 0.45]], 1, 0.35); line([[w * 0.22, t - 9], [w * 0.22, t * 0.55], [w - 4, 6]], 1.5); line([[w - 4, 4], [w - 4, t - 2]], 2.5, 0.35) }
  } })
}
