// A map of the world with places, lines between them, and messages that fly along, as in the Mac app. Its pictures come from
// OpenStreetMap, straight to the browser and only while a map is open: the ones being looked at, and no others.

import { h, icon, button, color, still } from './ui.js'

const project = (y, x) => { const s = Math.sin(Math.max(-85.05, Math.min(85.05, y)) * Math.PI / 180); return [(x + 180) / 360, 0.5 - Math.log((1 + s) / (1 - s)) / (4 * Math.PI)] }
/// Without the jump from one edge of the world to the other. Across the date line, x runs on beyond 0 or 1.
const unbroken = way => { const out = []; for (const [x, y] of way) { const l = out.at(-1); out.push([l ? x + Math.round(l[0] - x) : x, y]) } return out }
/// The shortest way around the globe.
function shortest(a, b) {
  const v = ([y, x]) => { const u = y * Math.PI / 180, w = x * Math.PI / 180; return [Math.cos(u) * Math.cos(w), Math.cos(u) * Math.sin(w), Math.sin(u)] }
  const p = v(a), q = v(b), angle = Math.acos(Math.max(-1, Math.min(1, p[0] * q[0] + p[1] * q[1] + p[2] * q[2])))
  if (angle < 1e-6 || angle > Math.PI - 1e-6) return [project(...a), project(...b)]
  const steps = Math.max(2, Math.floor(angle * 90 / Math.PI)), out = []
  for (let k = 0; k <= steps; k++) {
    const f = k / steps, m = Math.sin((1 - f) * angle) / Math.sin(angle), n = Math.sin(f * angle) / Math.sin(angle), w = [0, 1, 2].map(i => m * p[i] + n * q[i])
    out.push(project(Math.asin(Math.max(-1, Math.min(1, w[2]))) * 180 / Math.PI, Math.atan2(w[1], w[0]) * 180 / Math.PI))
  }
  return unbroken(out)
}

/// Pictures that have been loaded, for every map.
const tiles = new Map(), failed = new Map(), MOST = 256 * 1024

class WorldMap {
  constructor(el) {
    this.el = el
    this.canvas = h('canvas', { tabindex: '0', role: 'application' })
    this.over = h('div.map-over')
    el.append(this.canvas, this.over,
      h('div.map-buttons', button('Zoom in', { icon: 'plus', only: true, onclick: () => this.zoom(2) }), button('Zoom out', { icon: 'minus', only: true, onclick: () => this.zoom(0.5) }), this.whole = button('Show all', { icon: 'all', only: true, onclick: () => this.fit(true) })),
      // OpenStreetMap asks for this credit, always visible, with a link to its licence.
      h('div.map-credit', h('a', { href: 'https://www.openstreetmap.org/copyright', target: '_blank', rel: 'noopener' }, '© OpenStreetMap contributors'), h('a', { href: 'https://www.openstreetmap.org/fixthemap', target: '_blank', rel: 'noopener' }, 'Report a map issue')))
    Object.assign(this, { x: 0.53, y: 0.33, scale: 1400, w: 900, t: 420, untouched: true, places: [], spots: new Map(), flights: [], flown: new Set() })
    this.watch = new ResizeObserver(() => { const r = el.getBoundingClientRect(); if (r.width > 1 && r.height > 1) { this.w = r.width; this.t = r.height; if (this.untouched) this.fitNow(); else this.settle(); this.draw() } })
    this.watch.observe(el)
    this.hands()
  }
  gone() { this.watch.disconnect(); this.isOver = true }

  // MARK: What is on it

  /// places: { id, y, x, filled, rough, rank, label, heading, color }; lines: { a, b, fresh, opacity }; trails and rays: lists of [y, x]
  update(o) {
    const chosen = o.chosen !== this.chosen, first = this.o == null
    this.o = o; this.chosen = o.chosen; this.places = o.places; this.closest = o.closest ?? 24
    this.spots = new Map(o.places.map(p => [p.id, project(p.y, p.x)]))
    const at = new Map(o.places.map(p => [p.id, [p.y, p.x]]))
    this.lines = (o.lines ?? []).map(l => ({ ...l, way: at.has(l.a) && at.has(l.b) ? shortest(at.get(l.a), at.get(l.b)) : null })).filter(l => l.way)
    this.trails = (o.trails ?? []).map(t => unbroken(t.map(p => project(...p))))
    this.rays = (o.rays ?? []).map(r => ({ ...r, way: unbroken(r.points.map(p => project(...p))) }))
    this.area = o.area?.map(p => project(...p))
    this.canvas.setAttribute('aria-label', o.about ?? `Map with ${o.places.length} places. The list has the same ones.`)
    this.whole.title = o.all ?? 'Show all'; this.whole.setAttribute('aria-label', o.all ?? 'Show all'); this.whole.disabled = !o.places.length
    this.over.replaceChildren(...[o.card].flat().filter(Boolean))
    if (chosen && !first) {
      this.flights = []
      if (o.chosen) { this.before ??= { x: this.x, y: this.y, scale: this.scale }; if (![...this.spots.values()].every(p => this.shows(p))) this.glide(() => this.fitTo([...this.spots.values()])) }
      else if (this.before) { const b = this.before; this.before = null; this.glide(() => Object.assign(this, b)) }
    } else if (this.untouched && !o.chosen) this.fitNow()
    this.draw()
  }
  fly(list) {
    if (still()) return
    const t = performance.now() / 1000, first = Math.max(t, (this.flights.at(-1)?.start ?? 0) + 0.5), gap = list.length > 20 ? 0.25 : 0.6
    list.forEach((f, i) => this.flights.push({ ...f, start: first + i * gap }))
    this.run()
  }

  // MARK: Where it looks

  get goesRound() { return this.w < this.scale }
  settle() {
    this.scale = Math.max(Math.min(this.w, this.t / 0.6), Math.min(MOST, this.scale))
    const half = this.t / this.scale / 2
    this.x = this.goesRound ? this.x - Math.floor(this.x) : 0.5
    this.y = half >= 0.5 ? 0.5 : Math.max(half, Math.min(1 - half, this.y))
  }
  at([x, y]) { return [(x - this.x) * this.scale + this.w / 2, (y - this.y) * this.scale + this.t / 2] }
  near([x, y]) { return this.at([this.goesRound ? x + Math.round(this.x - x) : x, y]) }
  world(px, py) { return [(px - this.w / 2) / this.scale + this.x, (py - this.t / 2) / this.scale + this.y] }
  shows(p) { const [x, y] = this.near(p); return x > 12 && y > 12 && x < this.w - 12 && y < this.t - 12 }
  fitTo(all) {
    if (!all.length) return
    const xs = all.map(p => p[0]).sort((a, b) => a - b), ys = all.map(p => p[1])
    let left = xs[0], right = xs.at(-1)
    const top = Math.min(...ys), bottom = Math.max(...ys)
    // Neighbours on both sides of the date line belong together.
    if (right - left > 0.5) { let k = 1; for (let i = 1; i < xs.length; i++) if (xs[i] - xs[i - 1] > xs[k] - xs[k - 1]) k = i; if (xs[k - 1] + 1 - xs[k] < 0.5) { left = xs[k]; right = xs[k - 1] + 1 } }
    this.scale = Math.min(this.closest * this.w, Math.max(50, this.w - 180) / Math.max(right - left, 1e-9), Math.max(50, this.t - 90) / Math.max(bottom - top, 1e-9))
    this.x = (left + right) / 2; this.y = (top + bottom) / 2
    this.settle()
  }
  fitNow() { const all = this.area ?? [...this.spots.values()]; if (all.length) this.fitTo(all); else this.settle() }
  fit() { this.untouched = !this.chosen; this.glide(() => this.fitTo([...this.spots.values()])) }
  zoom(by, px = this.w / 2, py = this.t / 2) { this.untouched = false; this.glide(() => this.zoomNow(by, px, py)) }
  zoomNow(by, px, py) {
    const a = this.world(px, py)
    this.scale = Math.max(Math.min(this.w, this.t / 0.6), Math.min(MOST, this.scale * by))
    const b = this.world(px, py)
    this.x += a[0] - b[0]; this.y += a[1] - b[1]
    this.settle()
  }
  glide(change) {
    const from = { x: this.x, y: this.y, scale: this.scale }
    change()
    if (still()) return this.draw()
    const to = { x: this.x, y: this.y, scale: this.scale }
    if (this.goesRound) to.x += Math.round(from.x - to.x)
    Object.assign(this, from)
    this.moving = { from, to, start: performance.now() / 1000 }
    this.run()
  }
  run() { if (!this.running) { this.running = true; requestAnimationFrame(() => this.tick()) } }
  tick() {
    this.running = false
    if (this.isOver) return
    const t = performance.now() / 1000, m = this.moving
    if (m) {
      const f = Math.min(1, (t - m.start) / 0.45), e = f * f * (3 - 2 * f)
      this.scale = Math.exp(Math.log(m.from.scale) + (Math.log(m.to.scale) - Math.log(m.from.scale)) * e)
      const part = Math.abs(m.to.scale / m.from.scale - 1) < 1e-6 ? e : (1 / this.scale - 1 / m.from.scale) / (1 / m.to.scale - 1 / m.from.scale)
      this.x = m.from.x + (m.to.x - m.from.x) * part; this.y = m.from.y + (m.to.y - m.from.y) * part
      if (f >= 1) { Object.assign(this, m.to); this.settle(); this.moving = null }
    }
    this.flights = this.flights.filter(f => t < f.start + 3.8)
    this.draw()
    if (this.moving || this.flights.length) this.run()
  }

  // MARK: Drawing

  draw() {
    if (this.isOver || !this.canvas.isConnected) return
    const by = window.devicePixelRatio || 1, c = this.canvas
    if (c.width !== Math.round(this.w * by) || c.height !== Math.round(this.t * by)) { c.width = Math.round(this.w * by); c.height = Math.round(this.t * by) }
    const g = c.getContext('2d')
    g.setTransform(by, 0, 0, by, 0, 0)
    g.fillStyle = 'rgb(170,211,223)'         // the sea on OpenStreetMap's pictures
    g.fillRect(0, 0, this.w, this.t)
    this.ground(g)
    g.fillStyle = 'rgba(255,255,255,.2)'      // paler, so that the places stand out
    g.fillRect(0, 0, this.w, this.t)
    const orange = '#f08000', blue = '#0a64d8'
    for (const l of this.lines) this.stroke(g, l.way, l.fresh ? orange : blue, l.fresh || this.chosen ? 3 : 1.5, l.opacity ?? 0.8)
    for (const t of this.trails) if (t.length > 1) this.stroke(g, t, blue, 2, 0.55)
    for (const r of this.rays) for (let k = 1; k < r.way.length; k++) this.stroke(g, [r.way[k - 1], r.way[k]], r.color ?? '#008a17', 3, r.fades ? 0.95 * (1 - (k - 1) / (r.way.length - 1)) : 0.9)
    for (const p of this.places) this.dot(g, p)
    g.font = '600 11px system-ui, sans-serif'
    for (const r of this.rays) if (r.label) { const [x, y] = this.near(r.way[Math.floor(r.way.length / 4)]); this.tag(g, r.label, x + 8, y - 8) }
    this.names(g)
    const t = performance.now() / 1000
    for (const f of this.flights) if (t >= f.start) this.flight(g, f, t - f.start)
  }
  ground(g) {
    const z = Math.max(0, Math.min(19, Math.round(Math.log2(this.scale / 256) + 0.2))), n = 2 ** z, side = this.scale / n, a = this.world(0, 0), b = this.world(this.w, this.t)
    const from = Math.max(0, Math.floor(a[1] * n)), to = Math.min(n - 1, Math.floor(b[1] * n)), left = this.goesRound ? Math.floor(a[0] * n) : Math.max(0, Math.floor(a[0] * n)), right = this.goesRound ? Math.floor(b[0] * n) : Math.min(n - 1, Math.floor(b[0] * n))
    const wanted = new Set()
    for (let ty = from; ty <= to; ty++) for (let tx = left; tx <= right; tx++) {
      const x = (tx % n + n) % n, [px, py] = this.at([tx / n, ty / n]), key = `${z}/${x}/${ty}`
      wanted.add(key)
      // Until a picture has arrived, a part of a coarser one takes its place.
      let k = [z, x, ty], depth = 0
      while (!tiles.get(k.join('/'))?.ok && k[0] > 0) { k = [k[0] - 1, k[1] >> 1, k[2] >> 1]; depth++ }
      const i = tiles.get(k.join('/'))
      if (!i?.ok) continue
      const part = 256 / 2 ** depth, ox = (x - (k[1] << depth)) * part, oy = (ty - (k[2] << depth)) * part
      g.drawImage(i.image, ox, oy, part, part, px, py, side + 0.4, side + 0.4)
    }
    // Pictures passed on the way to somewhere else are never asked for.
    clearTimeout(this.asks)
    this.asks = setTimeout(() => { if (!this.isOver) for (const k of wanted) load(k, () => this.draw()) }, 150)
  }
  stroke(g, way, style, width, opacity) {
    const xs = way.map(p => p[0]), first = Math.ceil(this.world(0, 0)[0] - Math.max(...xs)), last = Math.floor(this.world(this.w, 0)[0] - Math.min(...xs))
    g.save()
    if (!this.goesRound) { const [x, y] = this.at([0, 0]); g.beginPath(); g.rect(x, y, this.scale, this.scale); g.clip() }
    g.globalAlpha = opacity; g.strokeStyle = style; g.lineWidth = width; g.lineJoin = g.lineCap = 'round'
    for (let s = first; s <= last; s++) { g.beginPath(); way.forEach(([x, y], k) => g[k ? 'lineTo' : 'moveTo'](...this.at([x + s, y]))); g.stroke() }
    g.restore()
  }
  dot(g, p) {
    const [x, y] = this.near(this.spots.get(p.id)), r = p.id === this.chosen ? 7.5 : 5, c = p.color ?? '#0a64d8'
    if (x < -30 || y < -30 || x > this.w + 30 || y > this.t + 30) return
    g.save()
    g.translate(x, y)
    if (p.heading != null) {
      const s = r * 1.7
      g.rotate(p.heading * Math.PI / 180)
      g.beginPath(); g.moveTo(0, -s); g.lineTo(0.72 * s, 0.8 * s); g.lineTo(0, 0.45 * s); g.lineTo(-0.72 * s, 0.8 * s); g.closePath()
      g.lineWidth = 3; g.lineJoin = 'round'; g.strokeStyle = '#fff'; g.stroke(); g.fillStyle = c; g.fill()
    } else if (p.rough) {
      g.lineCap = 'round'
      for (const [w, s] of [[5, '#fff'], [2.5, c]]) { g.beginPath(); g.moveTo(-r, -r); g.lineTo(r, r); g.moveTo(-r, r); g.lineTo(r, -r); g.lineWidth = w; g.strokeStyle = s; g.globalAlpha = w > 3 || p.filled ? 1 : 0.55; g.stroke() }
    } else {
      const circle = r => { g.beginPath(); g.arc(0, 0, r, 0, 7) }
      circle(r + 1.5); g.fillStyle = '#fff'; g.fill()
      if (p.filled) { circle(r); g.fillStyle = c; g.fill() } else { circle(r - 1); g.lineWidth = 2; g.strokeStyle = c; g.stroke() }
    }
    g.restore()
  }
  tag(g, text, x, y, back = 'rgba(255,255,255,.85)') { const w = g.measureText(text).width + 6; g.fillStyle = back; g.beginPath(); g.roundRect(x, y, w, 16, 3); g.fill(); g.fillStyle = '#000'; g.fillText(text, x + 3, y + 12) }
  names(g) {
    const taken = [...this.spots.values()].map(p => { const [x, y] = this.near(p); return [x - 6, y - 6, 12, 12] }), hits = (a, b) => a[0] < b[0] + b[2] && b[0] < a[0] + a[2] && a[1] < b[1] + b[3] && b[1] < a[1] + a[3]
    for (const p of [...this.places].sort((a, b) => (b.id === this.chosen) - (a.id === this.chosen) || (b.rank ?? 0) - (a.rank ?? 0) || (a.id < b.id ? 1 : -1))) {
      const text = p.label ?? p.id, [x, y] = this.near(this.spots.get(p.id))
      if (!text || x < 0 || y < 0 || x > this.w || y > this.t) continue
      const w = g.measureText(text).width + 6
      // To the right, or wherever else there is room.
      const box = [[x + 9, y - 8], [x - 9 - w, y - 8], [x - w / 2, y - 25], [x - w / 2, y + 9]].map(([a, b]) => [a, b, w, 16]).find(b => b[0] >= 0 && b[1] >= 0 && b[0] + w <= this.w && b[1] + 16 <= this.t && !taken.some(t => hits(t, b)))
      if (box) { taken.push(box); this.tag(g, text, box[0], box[1]) }
    }
  }
  flight(g, f, t) {
    const a = this.places.find(p => p.id === f.from), b = f.to && this.places.find(p => p.id === f.to), fade = Math.min(1, Math.max(0, (3.8 - t) / 0.5)), orange = '#f08000'
    if (!a) return
    const ring = ([x, y], k, size) => { if (k <= 0 || k >= 1) return; g.save(); g.globalAlpha = 1 - k; g.beginPath(); g.arc(x, y, 6 + (size - 6) * k, 0, 7); g.lineWidth = 3; g.strokeStyle = orange; g.stroke(); g.restore() }
    const says = ([x, y], o) => { g.save(); g.globalAlpha = o; const w = g.measureText(f.text).width; this.tag(g, f.text, x - w / 2 - 3, y - 30, '#ffd699'); g.restore() }
    if (!b) { const c = this.near(project(a.y, a.x)); ring(c, t / 1.8, 46); ring(c, (t - 0.7) / 1.8, 46); return says(c, Math.min(fade, t * 4)) }
    const way = shortest([a.y, a.x], [b.y, b.x]), p = Math.min(1, t / 2.4), e = p * p * (3 - 2 * p)
    const along = f => { const at = f * (way.length - 1), k = Math.min(way.length - 2, Math.floor(at)), r = at - k; return [way[k][0] + (way[k + 1][0] - way[k][0]) * r, way[k][1] + (way[k + 1][1] - way[k][1]) * r] }
    for (let k = 0; k < 12; k++) { const u = Math.max(0, e - 0.3 * (12 - k) / 12), v = Math.max(0, e - 0.3 * (11 - k) / 12); if (v > u) this.stroke(g, [along(u), along(v)], orange, 4, 0.9 * (k + 1) / 12 * fade) }
    const head = along(e), c = this.near([head[0] - Math.floor(head[0]), head[1]])
    if (p >= 1) ring(c, (t - 2.4) / 0.9, 26)
    g.save(); g.globalAlpha = fade
    for (const [r, s] of [[7.5, '#fff'], [6, orange]]) { g.beginPath(); g.arc(c[0], c[1], r, 0, 7); g.fillStyle = s; g.fill() }
    g.restore()
    says(c, fade)
  }

  // MARK: Hands

  hands() {
    const c = this.canvas, down = new Map()
    let dragged = 0, apart = 0
    const at = e => { const r = c.getBoundingClientRect(); return [e.clientX - r.left, e.clientY - r.top] }
    const nearest = ([x, y]) => { let best = null, d = 18; for (const [id, p] of this.spots) { const [a, b] = this.near(p), k = Math.hypot(a - x, b - y); if (k < d) { d = k; best = id } } return best }
    c.onpointerdown = e => { c.setPointerCapture(e.pointerId); down.set(e.pointerId, at(e)); if (down.size === 1) dragged = 0; apart = 0 }
    c.onpointermove = e => {
      const p = at(e)
      if (!down.has(e.pointerId)) { c.style.cursor = nearest(p) ? 'pointer' : 'grab'; return }
      const [ox, oy] = down.get(e.pointerId)
      down.set(e.pointerId, p)
      this.moving = null
      if (down.size === 2) {
        const [a, b] = [...down.values()], d = Math.hypot(a[0] - b[0], a[1] - b[1])
        if (apart) { this.untouched = false; this.zoomNow(d / apart, (a[0] + b[0]) / 2, (a[1] + b[1]) / 2) }
        apart = d; dragged = 9
      } else { dragged += Math.abs(p[0] - ox) + Math.abs(p[1] - oy); if (dragged > 3) { this.untouched = false; this.x -= (p[0] - ox) / this.scale; this.y -= (p[1] - oy) / this.scale; this.settle() } }
      this.draw()
    }
    c.onpointerup = e => {
      down.delete(e.pointerId)
      if (dragged > 3 || down.size) return
      const id = nearest(at(e))
      if (id || this.chosen) this.o.choose?.(id === this.chosen ? null : id)
    }
    c.onpointercancel = e => down.delete(e.pointerId)
    c.ondblclick = e => { const p = at(e); if (!nearest(p)) this.zoom(2, ...p) }
    c.addEventListener('wheel', e => { e.preventDefault(); this.moving = null; this.untouched = false; this.zoomNow(Math.pow(e.ctrlKey ? 1.01 : 1.0018, -Math.max(-120, Math.min(120, e.deltaY)) * 1), ...at(e)); this.draw() }, { passive: false })
    c.onkeydown = e => {
      const step = { ArrowLeft: [-60, 0], ArrowRight: [60, 0], ArrowUp: [0, -60], ArrowDown: [0, 60] }[e.key]
      if (step) { e.preventDefault(); this.untouched = false; this.x += step[0] / this.scale; this.y += step[1] / this.scale; this.settle(); this.draw() }
      else if (e.key === '+' || e.key === '=') this.zoom(2)
      else if (e.key === '-') this.zoom(0.5)
      else if (e.key === 'Escape' && this.chosen) this.o.choose?.(null)
    }
  }
}
function load(key, then) {
  const t = tiles.get(key)
  if (t) return
  if (Date.now() - (failed.get(key) ?? 0) < 30000) return
  const image = new Image(), entry = { image, ok: false }
  tiles.set(key, entry)
  image.onload = () => { entry.ok = true; then() }
  image.onerror = () => { tiles.delete(key); failed.set(key, Date.now()) }
  image.src = `https://tile.openstreetmap.org/${key}.png`
  if (tiles.size > 500) for (const k of [...tiles.keys()].slice(0, 100)) if (Number(k.split('/')[0]) > 2) tiles.delete(k)
}

export function worldMap(o, key = 'map') {
  return h('div.map', { key, made: el => { const m = new WorldMap(el); el._gone = () => m.gone(); el._map = m; return m }, update: m => m.update(o) })
}
/// What stands on a map in a corner of its own: a card about a place.
export function card(title, close, ...lines) {
  return h('div.card', h('div.card-head', h('strong', title), close && button('Close', { icon: 'close', only: true, kind: 'plain', onclick: close })), lines)
}
export function legend(...all) {
  return h('div.legend', all.filter(Boolean).map(([kind, c, words, help]) => h('span', { title: help }, h('i', { class: kind, style: { '--c': c, color: c } }), words)))
}
export const links = all => all?.length ? h('p.links', all.map(l => h('a', { href: l.url, target: '_blank', rel: 'noopener noreferrer' }, l.name))) : null
