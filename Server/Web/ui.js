// Building the page out of elements. Whatever comes from the air goes in as text and never as HTML: there is no innerHTML
// anywhere in this program.

import { paths } from './icons.js'

const svgNS = 'http://www.w3.org/2000/svg'

/// h('div.row', { onclick: go }, 'text', h('b', 'more')): an element with its attributes, what it reacts to, and what is in it.
export function h(tag, props, ...kids) {
  if (props == null || typeof props !== 'object' || props instanceof Node || Array.isArray(props)) { kids.unshift(props); props = {} }
  const [name, ...classes] = tag.split('.')
  const el = document.createElement(name || 'div')
  if (classes.length) el.className = classes.join(' ')
  el._on = {}
  for (const [k, v] of Object.entries(props)) {
    // A box without its tick has to be said too, or `morph` leaves the tick of before.
    if (k === 'checked') { el.checked = !!v; el._value = true; continue }
    if (v == null || v === false) continue
    if (k === 'class') el.className = [el.className, v].filter(Boolean).join(' ')
    else if (k === 'style') for (const [n, x] of Object.entries(v)) n.startsWith('--') ? el.style.setProperty(n, x) : el.style[n] = x
    else if (k.startsWith('on')) { el._on[k] = v; el[k] = v }
    else if (k === 'key') el._key = String(v)
    else if (k === 'draw' || k === 'made' || k === 'update' || k === 'gone') el['_' + k] = v
    else if (k === 'value') { el[k] = v; el._value = true }
    else if (k === 'href') { const safe = link(v); if (safe) el.setAttribute('href', safe) }
    else el.setAttribute(k, v === true ? '' : v)
  }
  add(el, kids)
  if (props.value != null && name === 'select') el.value = props.value     // only now it has its choices
  return el
}
function add(el, kids) {
  for (const k of kids) {
    if (k == null || k === false || k === true || k === '') continue
    if (Array.isArray(k)) add(el, k)
    else el.append(k instanceof Node ? k : document.createTextNode(String(k)))
  }
}
/// Only to this page, or by https to another one.
function link(v) { return /^(#|\/(?!\/)|https:\/\/|http:\/\/planebase\.biz)/.test(v) ? v : null }

export function icon(name, more = '') {
  const s = document.createElementNS(svgNS, 'svg')
  s.setAttribute('viewBox', '0 0 24 24')
  s.setAttribute('class', `icon ${more}`.trim())
  s.setAttribute('aria-hidden', 'true')
  for (const d of [paths[name] ?? paths.question].flat()) {
    const p = document.createElementNS(svgNS, 'path')
    if (d.startsWith('*')) { p.setAttribute('class', 'full'); p.setAttribute('d', d.slice(1)) } else p.setAttribute('d', d)
    s.append(p)
  }
  return s
}

/// A button with a picture, words, or both. Without words, what it does is said to those who can't see the picture.
export function button(words, { icon: pic, only = false, kind = '', help, ...more }) {
  return h('button', { type: 'button', class: `button ${kind} ${only ? 'only' : ''}`.trim(), title: help ?? (only ? words : null), 'aria-label': only ? words : null, ...more }, pic && icon(pic), !only && h('span', words))
}
export function toggle(name, on, change, { help, small = false } = {}) {
  return h('input', { type: 'checkbox', role: 'switch', class: `switch ${small ? 'small' : ''}`, checked: !!on, 'aria-label': name, title: help, onchange: e => change(e.target.checked), onclick: e => e.stopPropagation() })
}
export function choose(name, value, all, change, help) {
  return h('select', { 'aria-label': name, title: help, value, onchange: e => change(e.target.value) }, all.map(([v, words]) => h('option', { value: v }, words)))
}
/// Two or more choices side by side, of which one counts.
export function segments(name, value, all, change) {
  return h('div.segments', { role: 'group', 'aria-label': name }, all.map(([v, words]) => h('button', { type: 'button', 'aria-pressed': String(v === value), onclick: () => change(v) }, words)))
}
export function empty(pic, title, text, ...more) {
  return h('div.empty', icon(pic), h('h3', title), text && (Array.isArray(text) ? text : [text]).map(t => h('p', t)), more)
}

// MARK: Putting something new in place of the old

/// Changes what is on the page into what it should be, and touches only what differs. So the keyboard stays where it was,
/// lists don't jump, and a slider can be moved while news arrive.
function morph(a, b) {
  if (a.nodeType !== b.nodeType || a.nodeName !== b.nodeName || a._key !== b._key) { drop(a); a.replaceWith(b); return }
  if (a.nodeType === 3) { if (a.data !== b.data) a.data = b.data; return }
  for (const { name } of [...a.attributes]) if (name !== 'style' && name !== 'open' && !b.hasAttribute(name)) a.removeAttribute(name)
  for (const { name, value } of b.attributes) if (name !== 'style' && a.getAttribute(name) !== value) a.setAttribute(name, value)
  if (a.style && a.style.cssText !== b.style.cssText && !a._made) a.style.cssText = b.style.cssText
  if (a._on && b._on) {
    for (const k of Object.keys(a._on)) if (!(k in b._on)) a[k] = null
    for (const [k, f] of Object.entries(b._on)) a[k] = f
    a._on = b._on
  }
  a._draw = b._draw; a._update = b._update; a._gone = b._gone
  if (!b._made) children(a, b)
  if (b._value && document.activeElement !== a) { if (a.type === 'checkbox') a.checked = b.checked; else if (a.value !== b.value) a.value = b.value }
  else if (b._value && a.type === 'checkbox') a.checked = b.checked
}
function children(a, b) {
  const keyed = new Map()
  for (const k of a.childNodes) if (k._key != null) keyed.set(k._key, k)
  let at = a.firstChild
  for (const n of [...b.childNodes]) {
    if (n._key != null) {
      const old = keyed.get(n._key)
      if (old && old.nodeName === n.nodeName) {
        keyed.delete(n._key)
        if (old === at) at = at.nextSibling; else a.insertBefore(old, at)
        morph(old, n)
      } else a.insertBefore(n, at)
      continue
    }
    while (at && at._key != null) at = at.nextSibling
    if (at) { const next = at.nextSibling; morph(at, n); at = next } else a.append(n)
  }
  while (at) { const next = at.nextSibling; if (at._key == null || keyed.has(at._key)) { drop(at); at.remove(); keyed.delete(at._key) } at = next }
  for (const k of keyed.values()) { drop(k); k.remove() }
}
function drop(n) {
  if (n.nodeType !== 1) return
  n._gone?.()
  for (const k of n.querySelectorAll('*')) k._gone?.()
}

export function show(place, ...content) {
  const next = place.cloneNode(false)
  add(next, content)
  children(place, next)
  settle(place)
}
/// Whatever draws itself does it now that it has its place and size.
function settle(place) {
  for (const el of place.querySelectorAll('*')) {
    if (el._made) { const make = el._made; if (!el._is) { el._is = make(el) ?? true } el._update?.(el._is) }
    if (el._draw) paint(el)
  }
}
export function paint(el) {
  if (!el._draw || !el.isConnected) return
  const r = el.getBoundingClientRect(), by = window.devicePixelRatio || 1, w = Math.round(r.width), t = Math.round(r.height)
  if (!w || !t) return
  if (el.width !== Math.round(w * by) || el.height !== Math.round(t * by)) { el.width = Math.round(w * by); el.height = Math.round(t * by) }
  const g = el.getContext('2d')
  g.setTransform(by, 0, 0, by, 0, 0)
  g.clearRect(0, 0, w, t)
  el._draw(g, w, t, el)
}
export const color = name => getComputedStyle(document.documentElement).getPropertyValue('--' + name).trim()
export const still = () => matchMedia('(prefers-reduced-motion: reduce)').matches

// MARK: Questions and explanations

/// A question or an explanation above the page. It gives the keyboard back to where it was.
export function ask(title, body, buttons, { wide = false, kept = false, closed } = {}) {
  const d = h('dialog', { class: wide ? 'wide' : '', 'aria-labelledby': 'dialog-title' })
  let answered = false
  const close = f => { answered = true; d.close(); d.remove(); f?.() }
  d.append(h('h2', { id: 'dialog-title' }, title), h('div.body', body), buttons?.length ? h('div.buttons', buttons.map(b => button(b.words, { kind: b.kind ?? '', help: b.help, autofocus: b.first, onclick: () => { if (b.may && !b.may()) return; close(b.go) } }))) : null)
  d.addEventListener('cancel', e => { if (kept) e.preventDefault() })
  d.addEventListener('close', () => { d.remove(); if (!answered) closed?.() })
  d.addEventListener('click', e => { if (e.target === d && !kept) d.close() })
  document.body.append(d)
  d.showModal()
  return { close: () => close(), element: d }
}
export function explain(e) {
  if (!e) return
  ask(e.name, [h('p.quiet', e.kind), explanation(e)], [{ words: 'Close', first: true }], { wide: true })
}
export function explanation(e) {
  const lines = t => t.split('\n\n').map(p => h('p', p))
  return h('div.explanation', lines(e.idea),
    e.table && h('table', h('thead', h('tr', h('th', e.table[0].what), h('th', e.table[0].value))), h('tbody', e.table.slice(1).map(r => h('tr', h('td', r.what), h('td', r.value))))),
    e.more && lines(e.more), h('h4', e.title), lines(e.reading))
}
/// A line at the foot of the page for a moment, which is also read out.
let saying
export function say(words) {
  const el = document.getElementById('said')
  el.textContent = words
  el.classList.add('on')
  clearTimeout(saying)
  saying = setTimeout(() => el.classList.remove('on'), 6000)
}
/// The menu of a row.
export function menu(at, items) {
  document.querySelector('.menu')?.remove()
  const back = document.activeElement
  const m = h('div.menu', { role: 'menu', onkeydown: e => {
    const all = [...m.querySelectorAll('button')], i = all.indexOf(document.activeElement)
    if (e.key === 'Escape') { close(); back?.focus() }
    else if (e.key === 'ArrowDown') { e.preventDefault(); all[(i + 1) % all.length].focus() }
    else if (e.key === 'ArrowUp') { e.preventDefault(); all[(i - 1 + all.length) % all.length].focus() }
  } }, items.filter(Boolean).map(i => i === '-' ? h('hr') : i.url ? h('a', { role: 'menuitem', href: i.url, target: i.save ? null : '_blank', rel: 'noopener noreferrer', onclick: () => close() }, i.words) : h('button', { type: 'button', role: 'menuitem', class: i.kind, onclick: () => { close(); i.go() } }, i.words)))
  const close = () => { m.remove(); removeEventListener('pointerdown', away, true) }
  const away = e => { if (!m.contains(e.target)) close() }
  document.body.append(m)
  const box = at.getBoundingClientRect?.() ?? { left: at.clientX, right: at.clientX, top: at.clientY, bottom: at.clientY }, size = m.getBoundingClientRect()
  m.style.left = Math.max(6, Math.min(innerWidth - size.width - 6, box.right - (at.getBoundingClientRect ? size.width : 0))) + 'px'
  m.style.top = Math.max(6, Math.min(innerHeight - size.height - 6, box.bottom + size.height + 6 > innerHeight ? box.top - size.height - 4 : box.bottom + 4)) + 'px'
  addEventListener('pointerdown', away, true)
  m.querySelector('button, a')?.focus()
}
