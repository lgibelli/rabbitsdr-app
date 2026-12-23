// Times, lengths and numbers, written the way the browser's language does it.

const made = {}
const format = (name, how) => d => (made[name] ??= new Intl.DateTimeFormat(undefined, how)).format(new Date(d * 1000))

export const now = () => Date.now() / 1000
export const moment = format('moment', { hour: '2-digit', minute: '2-digit' })
export const second = format('second', { hour: '2-digit', minute: '2-digit', second: '2-digit' })
const dayMoment = format('dayMoment', { day: 'numeric', month: 'short', hour: '2-digit', minute: '2-digit' })
const weekMoment = format('weekMoment', { weekday: 'short', hour: '2-digit', minute: '2-digit' })
export const date = format('date', { day: 'numeric', month: 'numeric', year: 'numeric' })
export const longDay = format('longDay', { weekday: 'long', day: 'numeric', month: 'long' })
export const wholeTime = format('wholeTime', { weekday: 'long', day: 'numeric', month: 'long', year: 'numeric', hour: '2-digit', minute: '2-digit' })
export const exactly = format('exactly', { day: 'numeric', month: 'short', year: 'numeric', hour: '2-digit', minute: '2-digit', second: '2-digit' })

const dayOf = d => { const x = new Date(d * 1000); return new Date(x.getFullYear(), x.getMonth(), x.getDate()).getTime() / 1000 }
export const isToday = d => dayOf(d) === dayOf(now())
/// The time of day, with the date unless it was today.
export const clock = d => isToday(d) ? moment(d) : dayMoment(d)
/// The same with the seconds.
export const stamp = d => isToday(d) ? second(d) : dayMoment(d)
/// A time to come, with the day unless it's today.
export const begins = d => isToday(d) ? moment(d) : weekMoment(d)
export const dayTitle = d => { const n = dayOf(now()), t = dayOf(d); return t === n ? 'Today' : t === dayOf(n - 3600) ? 'Yesterday' : longDay(d) }
export const dayKey = dayOf

/// For example "3 min ago".
export function ago(d, at = now()) {
  const s = Math.floor(at - d)
  return s < 5 ? 'now' : s < 60 ? `${s} s ago` : s < 3600 ? `${Math.floor(s / 60)} min ago` : s < 86400 ? `${Math.floor(s / 3600)} h ago` : `${Math.floor(s / 86400)} d ago`
}
export function length(seconds) {
  const s = Math.round(seconds)
  return s < 60 ? `${s} s` : s < 3600 ? `${Math.floor(s / 60)}:${String(s % 60).padStart(2, '0')} min` : `${Math.floor(s / 3600)} h ${Math.floor(s % 3600 / 60)} min`
}
export const place = s => `${Math.floor(s / 60)}:${String(Math.floor(s % 60)).padStart(2, '0')}`
export const number = (v, digits = 0) => v.toLocaleString(undefined, { minimumFractionDigits: digits, maximumFractionDigits: digits })
export const plural = (n, one, many) => `${n} ${n === 1 ? one : many}`
export function size(bytes) {
  for (const [unit, by] of [['GB', 1e9], ['MB', 1e6], ['KB', 1e3]]) if (bytes >= by) return `${number(bytes / by, bytes / by < 10 ? 1 : 0)} ${unit}`
  return bytes === 0 ? 'Nothing' : `${bytes} bytes`
}
export const listed = all => all.length < 2 ? all.join('') : `${all.slice(0, -1).join(', ')} and ${all.at(-1)}`
