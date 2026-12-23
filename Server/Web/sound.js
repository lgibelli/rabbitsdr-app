// The loudspeaker. The program sends the sound of what plays as one long answer, piece by piece, and the lines of the
// waterfall with it. The pieces are put one behind the other here.

let context, gain, next = 0, reading = null, sources = [], volume = 0.8
export const water = { lines: [], centre: 0 }
/// Called when a line of the waterfall has come.
export let onLine = { do: () => {} }
/// Whether this browser plays along. Another one may have started it.
export const isOn = () => reading != null && context?.state === 'running'
/// Whether the program sends its sound here, heard or not.
export const isOpen = () => reading != null

export function setVolume(v) { volume = v; if (gain) gain.gain.setTargetAtTime(v, context.currentTime, 0.02) }

/// Has to begin with a click: browsers don't let a page make a sound by itself.
export async function open() {
  if (!context) {
    context = new (window.AudioContext || window.webkitAudioContext)({ latencyHint: 'interactive' })
    gain = context.createGain()
    gain.gain.value = volume
    gain.connect(context.destination)
  }
  context.resume()
  if (!reading) { const stop = new AbortController(); reading = stop; await new Promise(done => read(stop, done)) }
}
export function close() { reading?.abort(); reading = null; cut(); context?.suspend() }

function cut() { for (const s of sources) { try { s.stop() } catch {} } sources = []; next = 0 }

async function read(stop, begun) {
  let left = new Uint8Array(0)
  try {
    const answer = await fetch('/listen', { signal: stop.signal, cache: 'no-store' })
    begun()
    if (!answer.ok) throw new Error(answer.status)
    const r = answer.body.getReader()
    for (;;) {
      const { done, value } = await r.read()
      if (done) break
      const all = new Uint8Array(left.length + value.length)
      all.set(left); all.set(value, left.length)
      let at = 0
      while (all.length - at >= 4) {
        const n = all[at + 1] << 16 | all[at + 2] << 8 | all[at + 3]
        if (all.length - at < 4 + n) break
        piece(String.fromCharCode(all[at]), all.subarray(at + 4, at + 4 + n))
        at += 4 + n
      }
      left = all.slice(at)
    }
  } catch { begun() }
  if (reading === stop) reading = null
}
function piece(kind, body) {
  if (kind === 's') play(body)
  else if (kind === 'c') cut()
  else if (kind === 'e') { water.lines = []; onLine.do() }
  else if (kind === 'w') {
    water.centre = new DataView(body.buffer, body.byteOffset, 8).getFloat64(0, true)
    water.lines.unshift(body.slice(8))
    if (water.lines.length > 110) water.lines.pop()
    onLine.do()
  }
}
function play(body) {
  if (!context || context.state === 'closed') return
  const n = body.length >> 1, view = new DataView(body.buffer, body.byteOffset, body.length), buffer = context.createBuffer(1, n, 48000), out = buffer.getChannelData(0)
  for (let i = 0; i < n; i++) out[i] = view.getInt16(2 * i, true) / 32768
  const t = context.currentTime
  // It begins with a small reserve, so that uneven delivery doesn't crackle, and never lags far behind.
  if (next < t) next = t + 0.12
  if (next > t + 1.2) return
  const s = context.createBufferSource()
  s.buffer = buffer
  s.connect(gain)
  s.start(next)
  next += n / 48000
  sources.push(s)
  s.onended = () => { sources = sources.filter(x => x !== s) }
}
