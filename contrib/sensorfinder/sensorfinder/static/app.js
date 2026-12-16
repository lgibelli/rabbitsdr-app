const $ = (id) => document.getElementById(id);
const LO = -45, HI = 0;                 // span of an 8-bit receiver, dB below full scale
const PLACES = ["Kitchen", "Garage", "Garden", "Bedroom"];

let S = null;                           // server state
let skew = 0;                           // server clock minus browser clock, seconds
let key = null;                         // sensor being located
let points = [], places = [];
let statsFrom = 0;                      // ignore packets before this in the statistics
let audio = null, staleAnnounced = false;

const now = () => Date.now() / 1000 + skew;
const pct = (db) => Math.max(0, Math.min(100, (db - LO) / (HI - LO) * 100));
const minus = (s) => String(s).replace("-", "−");
const db = (v, digits = 1) => v == null ? "–" : minus(v.toFixed(digits));
const temp = (v) => v == null ? "–" : `${minus(v.toFixed(1))}°`;
const gainText = (g) => g == null ? "automatic" : `${g} dB`;
const median = (a) => { const s = [...a].sort((x, y) => x - y), m = s.length >> 1; return s.length % 2 ? s[m] : (s[m - 1] + s[m]) / 2; };
const ago = (s) => s < 60 ? `${Math.max(0, Math.round(s))} s` : s < 3600 ? `${Math.floor(s / 60)} min ${Math.round(s % 60)} s` : `${Math.floor(s / 3600)} h ${Math.floor(s % 3600 / 60)} min`;
const clock = (ts) => new Date((ts - skew) * 1000).toLocaleTimeString();
const span = (s) => s < 90 ? `${s.toFixed(s < 20 ? 1 : 0)} s` : `${(s / 60).toFixed(1)} min`;

function el(tag, props = {}, ...kids) {
  const e = Object.assign(document.createElement(tag), props);
  e.append(...kids);
  return e;
}
function svg(tag, attrs, text) {
  const e = document.createElementNS("http://www.w3.org/2000/svg", tag);
  for (const [k, v] of Object.entries(attrs)) e.setAttribute(k, v);
  if (text != null) e.textContent = text;
  return e;
}
async function api(path, body) {
  const r = await fetch(path, body && { method: "POST", headers: { "Content-Type": "application/json" }, body: JSON.stringify(body) });
  const data = await r.json();
  if (!r.ok) throw new Error(data.error || r.statusText);
  return data;
}
async function act(path, body) {
  try { setState(await api(path, body)); }
  catch (e) { $("bannerText").textContent = e.message; $("banner").hidden = false; setTimeout(renderStatus, 5000); }
}

const sensor = () => S?.sensors.find((s) => s.key === key);
const isStale = (s) => { const age = now() - s.last_seen; return s.interval ? age > Math.max(10, s.interval * 2.5) : age > 180; };
function matchOf(s) {
  if (s.temperature_c == null || s.tpms) return -1;
  const d = S.targets.map((t) => Math.abs(s.temperature_c - t));
  const i = d.indexOf(Math.min(...d));
  return d[i] <= S.tolerance ? i : -1;
}

// ---- receiver status -------------------------------------------------------
function renderStatus() {
  const st = S.status, freqs = st.frequencies_mhz.join(" and ");
  $("listening").textContent = st.running
    ? `${st.mode === "sim" ? "Simulating" : "Listening on"} ${freqs} MHz. ${st.noise == null ? "Measuring noise…" : `Noise ${db(st.noise)} dB.`}`
    : "Not receiving.";
  const device = st.devices[0];
  let text = "";
  if (st.mode === "sim") {
    text = "Simulation. These sensors are not real. ";
    if (st.live_available) text += "A usable receiver is connected.";
    else text += device ? `Your ${device.product} can’t be used. ${device.reason} Plug in an RTL-SDR dongle to go live.` : "No SDR receiver is connected. Plug in an RTL-SDR dongle to go live.";
  }
  if (st.error) text = st.mode === "sim" ? `${text} ${st.error}` : st.error;
  if (st.mode === "live" && st.running && st.noise_ts && now() - st.noise_ts > 25) text = "The receiver has gone quiet. Unplug it and plug it back in.";
  if (st.mode === "live" && st.gain == null && key) text = "Gain is automatic, so RSSI can’t be compared between places. Choose a fixed gain.";
  $("banner").hidden = !text;
  $("bannerText").textContent = text;
  $("goLive").hidden = !(st.live_available && st.mode !== "live");

  const busy = document.activeElement;
  if (busy !== $("mode")) $("mode").value = st.mode;
  if (busy !== $("gain")) $("gain").value = st.gain ?? "auto";
  if (busy !== $("freq") && busy !== $("freqMhz")) {
    const v = st.frequencies_mhz.join(",");
    const known = [...$("freq").options].some((o) => o.value === v);
    $("freq").value = known ? v : "other";
    $("otherFreq").hidden = known;
    if (!known) $("freqMhz").value = st.frequencies_mhz[0];
  }
  $("gainNow").textContent = gainText(st.gain);
}

// ---- sensor list -----------------------------------------------------------
const rowCache = new Map();
function row(s) {
  let r = rowCache.get(s.key);
  if (!r) {
    const cell = (label, cls = "n") => { const td = el("td", { className: cls }); if (label) td.dataset.l = label; return td; };
    r = { tr: el("tr"), temp: el("span", { className: "temp" }), match: el("span", { className: "match" }),
      model: el("span", { className: "model" }), sub: el("span", { className: "sub" }), twin: el("span", { className: "sub twin" }),
      hum: cell("Humidity"), rssi: cell("RSSI"), snr: cell("SNR"), int: cell("Interval"), seen: cell("Last seen"), count: cell("Packets") };
    const go = el("button", { type: "button", textContent: "Locate", onclick: () => { location.hash = encodeURIComponent(s.key); } });
    r.tr.append(el("td", {}, r.temp, r.match), el("td", {}, r.model, el("br"), r.sub, r.twin), r.hum, r.rssi, r.snr, r.int, r.seen, r.count, el("td", {}, go));
    rowCache.set(s.key, r);
  }
  const m = matchOf(s), age = now() - s.last_seen;
  r.tr.className = `${m === 0 ? "a" : m === 1 ? "b" : ""} ${isStale(s) ? "old" : ""}`;
  r.temp.textContent = temp(s.temperature_c);
  r.match.textContent = m >= 0 ? `Could be your ${minus(S.targets[m])} °C reading` : "";
  r.model.textContent = s.model;
  r.sub.textContent = [`ID ${s.id ?? "none"}`, s.channel != null && `channel ${s.channel}`, s.protocol != null && `protocol ${s.protocol}`, s.battery_ok === 0 && "battery low", s.packets === 1 && "seen only once, may be a misread"].filter(Boolean).join(", ");
  const twins = S.sensors.filter((x) => x.alias_of === s.key);
  r.twin.textContent = twins.length ? `Same signal also decodes as ${twins.map((x) => `${x.model} ID ${x.id ?? "none"} (${temp(x.temperature_c)})`).join(", ")}` : "";
  r.hum.textContent = s.humidity == null ? "–" : `${s.humidity} %`;
  r.rssi.textContent = s.rssi == null ? "–" : `${db(s.rssi)} dB`;
  r.snr.textContent = s.snr == null ? "–" : `${db(s.snr)} dB`;
  r.int.textContent = s.interval ? `≈ ${span(s.interval)}` : "–";
  r.seen.textContent = `${ago(age)} ago`;
  r.seen.title = clock(s.last_seen);
  r.count.textContent = s.packets;
  return r.tr;
}
function renderList() {
  // Second decodings of a burst are named in the main sensor's row, not listed as sensors.
  const real = S.sensors.filter((s) => !s.alias_of);
  const withTemp = real.filter((s) => s.temperature_c != null && !s.tpms);
  const rest = real.filter((s) => s.temperature_c == null || s.tpms);
  const rank = (s) => { const m = matchOf(s); return (m < 0 ? 9 : m) + (s.packets === 1 ? 20 : 0); };
  withTemp.sort((a, b) => rank(a) - rank(b) || a.temperature_c - b.temperature_c || a.key.localeCompare(b.key));
  const rows = withTemp.map(row), body = $("rows");
  if (rows.length !== body.children.length || rows.some((r, i) => body.children[i] !== r)) body.replaceChildren(...rows);
  $("sensors").hidden = !rows.length;
  $("empty").hidden = rows.length > 0;
  if (!rows.length) {
    const st = S.status, t = st.started ? now() - st.started : 0;
    $("empty").textContent = !st.running ? "The receiver is off. Choose a source above to start."
      : t < 180 ? `No temperature sensors yet. Most transmit once every 30 to 90 seconds; listening for ${ago(t)}.`
      : `Nothing decoded in ${ago(t)}. Check the antenna, raise the gain, or try 868.3 MHz.`;
  }
  $("others").hidden = !rest.length;
  $("others").querySelector("summary").textContent = `${rest.length} other ${rest.length === 1 ? "transmitter" : "transmitters"} that are not room or outdoor thermometers`;
  $("otherRows").replaceChildren(...rest.map((s) => el("li", { textContent: `${s.model}, ID ${s.id ?? "none"}, ${db(s.rssi)} dB, ${ago(now() - s.last_seen)} ago` })));
}

// ---- localization ----------------------------------------------------------
const comparable = () => points.filter((p) => p.rssi != null && p.gain === S.status.gain && p.ts >= statsFrom && p.ts >= now() - +$("window").value);

function renderGauge() {
  const s = sensor();
  if (!s) { $("who").textContent = "Waiting for this sensor"; return; }
  const last = points.at(-1), age = now() - s.last_seen, stale = isStale(s), m = matchOf(s);
  $("who").textContent = `${s.model}, ${temp(s.temperature_c)}C`;
  $("whoMore").textContent = `ID ${s.id ?? "none"}${s.channel != null ? `, channel ${s.channel}` : ""}. ${m >= 0 ? `Could be your ${minus(S.targets[m])} °C reading.` : "Doesn’t match either clock reading."}`;

  const list = comparable(), rssi = list.map((p) => p.rssi);
  const med = rssi.length ? median(rssi) : null, peak = rssi.length ? Math.max(...rssi) : null;
  $("gauge").classList.toggle("stale", stale);
  $("big").textContent = last?.rssi == null ? "–" : db(last.rssi);
  $("fill").style.width = `${last?.rssi == null ? 0 : pct(last.rssi)}%`;
  for (const [id, v, label] of [["medianMark", med, "Median"], ["peakMark", peak, "Peak"]]) {
    $(id).hidden = v == null;
    if (v != null) {
      $(id).style.left = `${pct(v)}%`;
      $(id).classList.toggle("flip", pct(v) > 70);
      $(id).firstElementChild.textContent = `${label} ${db(v)}`;
    }
  }
  $("sNow").textContent = last?.rssi == null ? "–" : `${db(last.rssi)} dB`;
  $("sMed").textContent = med == null ? "–" : `${db(med)} dB`;
  $("sPeak").textContent = peak == null ? "–" : `${db(peak)} dB`;
  $("sSnr").textContent = last?.snr == null ? "–" : `${db(last.snr)} dB`;

  const left = s.interval ? s.interval - age : null;
  $("next").textContent = left == null ? `Last packet ${ago(age)} ago` : left > 0 ? `Stand still. Next packet in about ${ago(left)}` : stale ? `Last packet ${ago(age)} ago` : "Packet due now";

  let warn = "";
  if (stale) warn = `Signal is stale. ${s.interval ? `A packet was expected every ${span(s.interval)}, but none has arrived.` : "No packet for over 3 minutes."} The number above is old. Go back to where it last worked or raise the gain.`;
  else if (last && last.gain !== S.status.gain) warn = "Gain changed. Waiting for the first packet at the new gain.";
  else if (last?.rssi > -3) warn = "The signal is close to overloading the receiver. Lower the gain, or it will stop getting stronger as you approach.";
  $("alert").hidden = !warn;
  if ($("alert").textContent !== warn) $("alert").textContent = warn;
  if (stale && !staleAnnounced) { tone(110, .18); tone(110, .18, .28); }
  staleAnnounced = stale;

  const gains = S.status.gains, g = S.status.gain;
  $("gainDown").disabled = g != null && g <= gains[0];
  $("gainUp").disabled = g != null && g >= gains.at(-1);
}

function renderChips() {
  const names = [...PLACES];
  for (const n of [...S.locations, ...places.map((p) => p.location), S.location]) if (n && !names.some((x) => x.toLowerCase() === n.toLowerCase())) names.push(n);
  $("chips").replaceChildren(...names.map((n) => {
    const on = S.location?.toLowerCase() === n.toLowerCase();
    const b = el("button", { type: "button", textContent: n, onclick: () => act("/api/location", { name: on ? null : n }) });
    b.setAttribute("aria-pressed", on);
    return b;
  }));
  const here = places.find((p) => p.location === S.location && p.gain === S.status.gain)?.packets ?? 0;
  $("whereHint").textContent = !S.location ? "Choose a place to start recording there. Until then, packets are shown but not counted towards any location."
    : here < 5 ? `Recording in ${S.location}: ${here} of at least 5 packets. Leave the receiver still; moving the antenna a hand’s width can change the reading by several dB.`
    : `${here} packets recorded in ${S.location}. You can move on. Press ${S.location} again to stop recording while you walk.`;
}

function renderPlaces() {
  const g = S.status.gain, same = places.filter((p) => p.gain === g && g != null), other = places.filter((p) => !same.includes(p));
  const box = $("places");
  box.replaceChildren();
  if (!same.length) box.append(el("p", { className: "hint", textContent: "No measurements at this gain yet. Choose a place above and wait for a few packets." }));
  for (const p of same) {
    const strip = el("div", { className: "strip", title: `${p.packets} packets from ${db(p.min)} to ${db(p.max)} dB` });
    for (const v of p.values) { const d = el("i"); d.style.left = `${pct(v)}%`; strip.append(d); }
    const u = el("u"); u.style.left = `${pct(p.median)}%`; strip.append(u);
    const diff = p.median - same[0].median;
    box.append(el("div", { className: "place" }, el("b", { textContent: p.location }), strip,
      el("span", { className: "val", textContent: `${db(p.median)} dB` }),
      el("span", { className: "sub", textContent: `${p === same[0] ? "strongest" : `${db(diff)} dB`}, ${p.packets} ${p.packets === 1 ? "packet" : "packets"}` }),
      el("button", { type: "button", className: "quiet", textContent: "Clear", onclick: async () => { await act("/api/location/clear", { sensor: key, name: p.location }); loadSensor(); } })));
  }
  if (same.length) box.append(el("p", { className: "hint", textContent: `Dots are packets, bars are medians, on a scale from ${minus(LO)} to 0 dB. All at ${gainText(g)} gain.` }));
  if (other.length) {
    box.append(el("p", { className: "othergain", textContent: "Measured at another gain, so not comparable: " + other.map((p) => `${p.location} ${db(p.median)} dB at ${gainText(p.gain)} (${p.packets})`).join("; ") + "." }));
  }
}

function renderPlot() {
  const W = Math.max(320, $("plot").clientWidth - 16), H = 260, L = 38, R = 12, T = 12, B = 24;
  const win = +$("window").value, t1 = now(), t0 = t1 - win;
  const x = (t) => L + (t - t0) / win * (W - L - R), y = (v) => T + (HI - Math.max(LO, Math.min(HI, v))) / (HI - LO) * (H - T - B);
  const shown = points.filter((p) => p.ts >= t0 && p.rssi != null);
  const root = svg("svg", { viewBox: `0 0 ${W} ${H}`, role: "img", "aria-label": `RSSI over time, ${shown.length} packets` });
  for (const v of [0, -10, -20, -30, -40]) {
    root.append(svg("line", { class: "grid", x1: L, x2: W - R, y1: y(v), y2: y(v) }), svg("text", { x: L - 6, y: y(v) + 4, "text-anchor": "end" }, minus(v)));
  }
  for (let i = 0; i <= 5; i++) {
    const back = Math.round(win * (1 - i / 5) / 60 * 10) / 10;
    root.append(svg("text", { x: L + i / 5 * (W - L - R), y: H - 6, "text-anchor": i === 5 ? "end" : i ? "middle" : "start" }, back ? `${back} min ago` : "now"));
  }
  if (S.status.noise != null) {
    const ny = y(S.status.noise);
    root.append(svg("line", { class: "noise", x1: L, x2: W - R, y1: ny, y2: ny }), svg("text", { x: W - R - 4, y: ny - 5, "text-anchor": "end" }, `Noise ${db(S.status.noise)}`));
  }
  // Separate line per gain setting: levels on either side of a gain change do not connect.
  let run = [];
  const flush = () => { if (run.length > 1) root.append(svg("polyline", { class: "line", points: run.map((p) => `${x(p.ts)},${y(p.rssi)}`).join(" ") })); run = []; };
  shown.forEach((p, i) => {
    if (i && shown[i - 1].gain !== p.gain) {
      flush();
      root.append(svg("text", { x: x(p.ts), y: T + 10, "text-anchor": "middle" }, `gain ${gainText(p.gain)}`));
    }
    run.push(p);
  });
  flush();
  for (const p of shown) root.append(svg("circle", { class: `dot ${p.gain === S.status.gain ? "" : "off"}`, cx: x(p.ts), cy: y(p.rssi), r: 5 }));
  const tip = el("div", { className: "tip", hidden: true }), cross = svg("line", { class: "cross", y1: T, y2: H - B, visibility: "hidden" });
  root.append(cross);
  root.onpointermove = (e) => {
    if (!shown.length) return;
    const px = (e.clientX - root.getBoundingClientRect().left) * W / root.clientWidth;
    const p = shown.reduce((a, b) => Math.abs(x(b.ts) - px) < Math.abs(x(a.ts) - px) ? b : a);
    cross.setAttribute("x1", x(p.ts)); cross.setAttribute("x2", x(p.ts)); cross.setAttribute("visibility", "visible");
    tip.textContent = `${clock(p.ts)}: ${db(p.rssi)} dB, SNR ${db(p.snr)}, gain ${gainText(p.gain)}${p.location ? `, ${p.location}` : ""}`;
    tip.hidden = false;
    tip.style.left = `${Math.min(x(p.ts) + 14, W - tip.offsetWidth)}px`;
    tip.style.top = `${Math.max(0, y(p.rssi) - 34)}px`;
  };
  root.onpointerleave = () => { tip.hidden = true; cross.setAttribute("visibility", "hidden"); };
  $("plot").replaceChildren(root, tip);
  $("packetRows").replaceChildren(...shown.slice(-100).reverse().map((p) => el("tr", {}, el("td", { textContent: clock(p.ts) }),
    ...[`${db(p.rssi)} dB`, `${db(p.snr)} dB`, gainText(p.gain), `${temp(p.temperature_c)}C`].map((t) => el("td", { className: "n", textContent: t })), el("td", { textContent: p.location ?? "" }))));
}

function tone(freq, len = .3, delay = 0) {
  if (!audio) return;
  const t = audio.currentTime + delay, o = audio.createOscillator(), g = audio.createGain();
  o.type = "triangle"; o.frequency.value = freq;
  g.gain.setValueAtTime(0, t); g.gain.linearRampToValueAtTime(.5, t + .01); g.gain.setValueAtTime(.5, t + len - .05); g.gain.linearRampToValueAtTime(0, t + len);
  o.connect(g).connect(audio.destination); o.start(t); o.stop(t + len);
}
// One beep per packet, never in between: the radio says nothing between packets.
const beep = (rssi) => tone(220 * 2 ** (pct(rssi) / 100 * 3.5), .35);

async function loadSensor() {
  if (!key) return;
  const asked = key, d = await api(`/api/sensor?key=${encodeURIComponent(key)}`);
  if (asked !== key) return;
  points = d.points; places = d.locations;
  renderLocate();
}
function renderLocate() { renderGauge(); renderChips(); renderPlaces(); renderPlot(); }

// ---- wiring ----------------------------------------------------------------
function setState(s) {
  S = s; skew = s.now - Date.now() / 1000;
  if (!$("gain").options.length) $("gain").append(el("option", { value: "auto", textContent: "Automatic" }), ...s.status.gains.map((g) => el("option", { value: g, textContent: `${g} dB` })));
  for (const [id, v] of [["t0", s.targets[0]], ["t1", s.targets[1]], ["tol", s.tolerance]]) if (document.activeElement !== $(id)) $(id).value = v ?? "";
  renderStatus(); renderList();
  if (key) renderLocate();
}
async function refresh() { setState(await api("/api/state")); await loadSensor(); }
function route() {
  key = decodeURIComponent(location.hash.slice(1)) || null;
  points = []; places = []; staleAnnounced = false; statsFrom = 0;
  $("list").hidden = !!key; $("locate").hidden = !key;
  if (S) { renderStatus(); key ? loadSensor() : renderList(); }
  scrollTo(0, 0);
}
const receiver = (body) => act("/api/receiver", body).then(loadSensor);
$("mode").onchange = (e) => { e.target.blur(); receiver({ mode: e.target.value }); };
$("goLive").onclick = () => receiver({ mode: "live" });
$("gain").onchange = (e) => { e.target.blur(); receiver({ gain: e.target.value === "auto" ? null : +e.target.value }); };
$("freq").onchange = (e) => {
  const other = e.target.value === "other";
  $("otherFreq").hidden = !other;
  if (other) $("freqMhz").focus(); else { e.target.blur(); receiver({ frequencies_mhz: e.target.value.split(",").map(Number) }); }
};
$("freqMhz").onchange = (e) => { if (e.target.value) { const f = +e.target.value; e.target.blur(); receiver({ frequencies_mhz: [f] }); } };
$("receiver").onsubmit = $("targets").onsubmit = (e) => { e.preventDefault(); document.activeElement.blur(); };
$("targets").onchange = () => {
  const v = ["t0", "t1", "tol"].map((id) => $(id).value);
  if (v.every((x) => x !== "")) act("/api/targets", { targets: [+v[0], +v[1]], tolerance: +v[2] });
};
const step = (dir) => {
  const g = S.status.gains, cur = S.status.gain ?? 28;
  const next = dir > 0 ? g.find((x) => x > cur) : g.findLast((x) => x < cur);
  if (next) receiver({ gain: next });
};
$("gainUp").onclick = () => step(1);
$("gainDown").onclick = () => step(-1);
$("sound").onclick = () => {
  const on = !audio;
  if (on) { audio = new AudioContext(); const p = points.at(-1); if (p?.rssi != null) beep(p.rssi); else tone(440); } else { audio.close(); audio = null; }
  $("sound").setAttribute("aria-pressed", on);
  $("sound").textContent = on ? "Sound is on" : "Turn sound on";
};
$("reset").onclick = () => { statsFrom = now(); renderGauge(); };
$("window").onchange = () => { renderGauge(); renderPlot(); };
$("addPlace").onsubmit = (e) => { e.preventDefault(); const n = $("place").value.trim(); if (n) { $("place").value = ""; act("/api/location", { name: n }); } };
for (let v = -40; v < 0; v += 10) { const t = el("span", { textContent: minus(v) }); t.style.left = `${pct(v)}%`; $("ticks").append(t); }
addEventListener("hashchange", route);
addEventListener("resize", () => key && renderPlot());

const events = new EventSource("/events");
let dropped = false;
events.onopen = () => refresh();
events.onerror = () => { dropped = true; $("banner").hidden = false; $("bannerText").textContent = "Lost contact with the sensor finder. Is it still running in the terminal?"; $("goLive").hidden = true; };
events.addEventListener("status", (e) => {
  if (!S) return;
  const st = JSON.parse(e.data), changed = st.mode !== S.status.mode;
  S.status = st; renderStatus();
  if (changed) refresh(); else if (key) renderGauge();
});
events.addEventListener("location", (e) => { if (S) { S.location = JSON.parse(e.data).location; if (key) renderChips(); } });
events.addEventListener("packet", (e) => {
  if (!S) return;
  const { source, point, sensor: s, related = [] } = JSON.parse(e.data);
  if (source !== (S.status.mode === "sim" ? "sim" : "live")) return;
  for (const updated of [s, ...related]) {
    const i = S.sensors.findIndex((x) => x.key === updated.key);
    if (i < 0) S.sensors.push(updated); else S.sensors[i] = updated;
  }
  if (s.key === key) { points.push(point); if (point.rssi != null) beep(point.rssi); loadSensor(); }
  else if (!key) renderList();
});
setInterval(() => { if (!S || dropped && events.readyState !== 1) return; dropped = false; if (key) renderGauge(); else renderList(); }, 1000);
setInterval(() => key && S && renderPlot(), 10000);
route();
