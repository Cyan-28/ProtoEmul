const $ = (id) => document.getElementById(id);
const chip = await Chip.load(Uint8Array.from(atob(WASM), (c) => c.charCodeAt(0)));
const HISTORY = 3e6, scope = $("scope"), channels = [0, 1].map(() => ({ log: [], busy: false, pause: 0 }));
let network = false, question = null, number = 0, held = null, swaps = [], scanned = 0, waiting = null, rate = 0, mark = [performance.now(), 0];

const parse = (box) => box.dataset.numbers
  ? box.value.trim().split(/[\s,]+/).filter(Boolean).map((t) => { if (!/^[\da-f]{1,2}$/i.test(t)) throw new Error(`${t} is not a hexadecimal byte`); return parseInt(t, 16); })
  : [...new TextEncoder().encode(box.value)];
const say = (words, bad) => { $("news").textContent = words; $("news").className = bad ? "bad" : ""; };

$("pair").innerHTML = [0, 1].map((ch) => `<section style="--c:var(--c${ch})">
<div class="row"><h2>Channel ${ch}</h2><label class="grow" for="pick${ch}"><select id="pick${ch}" class="grow" aria-label="Program for channel ${ch}">${EXAMPLES.map((e, i) => `<option value="${i}">${e.name}</option>`).join("")}</select></label>
<button class="main" id="load${ch}">Load into channel ${ch}</button></div>
<p class="soft" id="about${ch}"></p>
<textarea id="text${ch}" spellcheck="false" autocapitalize="off" aria-label="Program text of channel ${ch}"></textarea>
<p class="soft" id="size${ch}" role="status"></p>
<fieldset>${[["first_delay", "First delay"], ["period", "Period"], ["count", "Count"]].map(([key, name]) => `<label for="${key}${ch}">${name}<input id="${key}${ch}" inputmode="numeric"></label>`).join("")}
<label for="width${ch}">Bits<select id="width${ch}"><option>8<option>16<option>32</select></label>
<label for="lsb_first${ch}">First bit<select id="lsb_first${ch}"><option value="1">lowest</option><option value="0">highest</option></select></label></fieldset>
<div class="row"><input class="grow" id="send${ch}" aria-label="Bytes to send on channel ${ch}"><label for="repeat${ch}"><input type="checkbox" id="repeat${ch}">Repeat</label><button id="go${ch}">Send</button></div>
<div><span class="soft">Received by the program</span><output id="got${ch}"></output></div>
</section>`).join("");

function settings(ch) {
  const whole = (key) => { const v = Number($(key + ch).value); if (!Number.isInteger(v)) throw new Error(`${key.replace("_", " ")} must be a whole number`); return v; };
  return { first_delay: whole("first_delay"), period: whole("period"), count: whole("count"), width: Number($("width" + ch).value), lsb_first: $("lsb_first" + ch).value === "1" };
}

function check(ch) {
  const size = $("size" + ch);
  try {
    const halves = assemble($("text" + ch).value);
    size.textContent = `${halves.map((h) => h.words.length).join(" + ")} of 58 instructions${halves.length > 1 ? " in each half" : ""}`;
    size.className = "soft";
  } catch (problem) { size.textContent = problem.message; size.className = "bad"; }
}

function choose(ch, index) {
  const example = EXAMPLES[index];
  $("pick" + ch).value = index;
  $("text" + ch).value = example.text;
  $("about" + ch).textContent = example.about;
  for (const [key, value] of Object.entries(example.settings)) $(key + ch).value = key === "lsb_first" ? Number(value) : value;
  const box = $("send" + ch);
  box.dataset.numbers = example.numbers ? "1" : "";
  box.value = example.send;
  box.placeholder = example.numbers ? "Hexadecimal bytes, such as 1f 80" : "Text to send";
  $("repeat" + ch).checked = Boolean(example.send);
  check(ch);
}

function wires() {
  chip.wire(channels.flatMap(({ example }, ch) => (example?.wires ?? []).map((w) => w[0] === "own" ? w.slice(1).map((pin) => pin + 4 * ch) : w)));
}

async function load(ch, quiet) {
  const state = channels[ch], button = $("load" + ch), example = EXAMPLES[$("pick" + ch).value], other = channels[1 - ch];
  if (state.busy) return;
  state.busy = button.disabled = true;
  try {
    const chosen = settings(ch), before = state.example;
    assemble($("text" + ch).value);
    state.example = example;
    state.log = [];
    $("got" + ch).textContent = "";
    if (!example.wires.length || !before) wires();      // take a wire off before its pin is driven
    say(`Loading ${example.name} into channel ${ch} over the host's SPI wires. The old program is still running.`);
    const begun = chip.now;
    if (!quiet) waiting = { ch, name: example.name };
    await chip.start(ch, $("text" + ch).value, { ...chosen, flush: 3 });
    wires();
    state.next = { kind: example.read, chosen };
    state.stream = example.stream;
    if (quiet) { state.since = chip.now; state.reader = null; }
    else say(`Channel ${ch} now runs ${example.name}. It loaded in ${((chip.now - begun) / 60000).toFixed(1)} ms of chip time, and the swap is marked in the picture.${other.reader ? ` Channel ${1 - ch} never stopped.` : ""}`);
  } catch (problem) { waiting = null; say(`Channel ${ch}: ${problem.message}`, true); }
  state.busy = button.disabled = false;
}

async function feed(ch) {                                // keep a repeated message going, and read what came
  const state = channels[ch];
  if (state.feeding || state.busy || !state.example) return;
  state.feeding = true;
  try {
    if (chip.lights >> (2 + ch) & 1) {
      const bytes = await chip.receive(ch, 16);
      if (!state.busy) state.log.push(...bytes);           // not what the last program heard
      state.log = state.log.slice(-400);
      const numbers = $("send" + ch).dataset.numbers;
      $("got" + ch).textContent = state.log.map((b) => numbers || b < 32 || b > 126 ? hex(b) + " " : String.fromCharCode(b)).join("");
      $("got" + ch).scrollTop = 1e6;
    }
    if ($("repeat" + ch).checked && chip.now > state.pause) {
      const empty = chip.lights >> (4 + ch) & 1;
      if (!empty) state.pause = chip.now + (state.stream ? 1500 : 9000);        // a pause before the next message
      else {
        const text = parse($("send" + ch));
        let bytes = text;
        if (state.stream && text.length) while (bytes.length < 60) bytes = [...bytes, ...text];
        await chip.send(ch, bytes);
      }
    }
  } catch (problem) { $("repeat" + ch).checked = false; say(`Channel ${ch}: ${problem.message}`, true); }
  state.feeding = false;
}

function draw() {
  const span = Number($("span").value), end = held ?? chip.now, begin = end - span;
  const wide = scope.clientWidth, high = scope.clientHeight, dense = devicePixelRatio || 1;
  if (scope.width !== Math.round(wide * dense)) { scope.width = Math.round(wide * dense); scope.height = Math.round(high * dense); }
  const pen = scope.getContext("2d");
  const probe = (name) => { scope.style.color = `var(${name})`; return getComputedStyle(scope).color; };
  const ink = probe("--ink"), soft = probe("--soft"), colours = [probe("--c0"), probe("--c1")];
  const left = wide < 600 ? 44 : 92, x = (time) => left + (wide - left - 8) * (time - begin) / span, lane = (high - 28) / 8;
  pen.setTransform(dense, 0, 0, dense, 0, 0);
  pen.clearRect(0, 0, wide, high);
  pen.font = "13px system-ui, sans-serif";
  pen.textBaseline = "alphabetic";
  const edges = chip.edges, from = before(edges, begin);
  for (let pin = 0; pin < 8; pin++) {
    const low = 24 + lane * (pin + 1) - 10, top = low - lane * 0.38, colour = colours[pin >> 2];
    pen.fillStyle = colour;
    pen.textAlign = "left";
    pen.fillText(wide < 600 ? `${pin >> 2}.${pin & 3}` : `Ch ${pin >> 2} pin ${pin & 3}`, 10, low - 2);
    pen.strokeStyle = colour;
    for (const driven of [0, 1]) {
      pen.lineWidth = driven ? 1.8 : 0.6;
      pen.beginPath();
      for (let i = from; i < edges.length && edges[i][0] < end; i++) {
        const value = edges[i][1];
        if ((value >> (8 + pin) & 1) !== driven) continue;
        const y = value >> pin & 1 ? top : low, a = Math.max(left, x(edges[i][0])), b = Math.min(wide - 8, x(edges[i + 1]?.[0] ?? chip.now));
        const last = edges[i - 1]?.[1] >> pin & 1;
        if (i > from && last !== (value >> pin & 1)) { pen.moveTo(a, last ? top : low); pen.lineTo(a, y); } else pen.moveTo(a, y);
        if (b > a) pen.lineTo(b, y);
      }
      pen.stroke();
    }
  }
  pen.fillStyle = ink;
  pen.textAlign = "center";
  for (const [ch, { reader, past }] of channels.entries())
    for (const source of [past, reader]) if (source) {
      for (let i = source.found.length - 1; i >= 0 && source.found[i][1] > begin; i--) {
        const [a, b, words, later = 0] = source.found[i], base = 24 + lane * (source.pin + later + 1) - 14 - lane * 0.38;
        if (a > begin && b < end && pen.measureText(words).width < x(b) - x(a) + 14) pen.fillText(words, (x(a) + x(b)) / 2, base);
      }
    }
  for (const { at, ch, name } of swaps) if (at > begin && at < end) {
    pen.strokeStyle = ink;
    pen.lineWidth = 1;
    pen.setLineDash([4, 3]);
    pen.beginPath(); pen.moveTo(x(at), 20); pen.lineTo(x(at), high); pen.stroke();
    pen.setLineDash([]);
    pen.textAlign = x(at) > wide * 0.6 ? "right" : "left";
    pen.fillText(`Channel ${ch} becomes ${name}`, x(at) - (pen.textAlign === "left" ? 2 : -2), 14);
  }
  if (held !== null) { pen.fillStyle = soft; pen.textAlign = "right"; if (!swaps.some((s) => s.at > begin && s.at < end)) pen.fillText("held", wide - 10, 14); }
  $("clock").textContent = `${(chip.now / 60000).toFixed(2)} ms of chip time${rate ? `, ${Number((60e6 / rate).toPrecision(2)).toLocaleString("en")} times slower than the real chip` : ""}`;
  $("follow").textContent = held === null ? "Hold the picture" : "Follow the chip";
}

function notice() {                                       // once a pump: swaps, decoding and old history
  let at = null;
  if (waiting)
    for (let i = Math.max(1, before(chip.edges, scanned)); i < chip.edges.length; i++)
      if ((chip.edges[i][1] ^ chip.edges[i - 1][1]) >> (24 + waiting.ch) & 1) at = chip.edges[i][0];
  scanned = chip.now;
  if (at !== null) {
    const { ch, name } = waiting, state = channels[ch];
    swaps.push({ at, ch, name });
    swaps = swaps.slice(-8);
    waiting = null;
    held = at + Number($("span").value) * 0.65;
    state.past = state.reader;
    state.reader = null;
    state.since = at;
    state.pause = 0;
  }
  for (const [ch, state] of channels.entries()) {
    if (state.next && !state.busy) {
      const { kind, chosen } = state.next;
      state.reader = kind && new Reader(kind[0], kind[1] + 4 * ch, chosen, state.since, kind[2] === "idle");
      state.next = null;
    }
    state.reader?.read(chip.edges, chip.now);
    if (ch && question) answered();
    if (state.reader?.found.length > 4000) state.reader.found.splice(0, 2000);
  }
  if (chip.edges.length > 60000 || (chip.edges.length && chip.edges[0][0] < chip.now - 2 * HISTORY)) chip.edges.splice(0, before(chip.edges, chip.now - HISTORY) || 20000);
}

const INTRO = ["Choose another program for channel 1, load it, and look at channel 0's line around the swap.",
  "A simulated computer is wired to channel 0's pins 2 and 3 by 10 Mbit/s Ethernet, and hears channel 1's pins 0 and 1. Send it a ping: the two programs answer with no help from the chip's host. You can still swap a program."];

async function scene(next) {
  if (channels.some((c) => c.busy) || question) return;
  network = Boolean(next);
  for (const n of [0, 1]) $("scene" + n).ariaPressed = String(n === next);
  $("network").hidden = !network;
  $("intro").textContent = INTRO[next];
  say(network ? "Loading both ping programs\u2026" : "Loading a UART sender and a receiver\u2026");
  held = null; swaps = []; waiting = null;
  const first = network ? EXAMPLES.findIndex((e) => e.network) : 0;
  for (const ch of [0, 1]) {
    Object.assign(channels[ch], { busy: true, example: null, reader: null, past: null, next: null, log: [] });
    for (const [i, e] of EXAMPLES.entries()) $("pick" + ch).options[i].disabled = Boolean(e.network) && !network;
    choose(ch, first + ch);
  }
  try {
    chip.wire([]);
    chip.hold(network ? 0b1100 : 0, 0b1000);
    for (const ch of [0, 1]) { await chip.stop(ch); await chip.engine(ch, network && ETHERNET, ch === 0); }
    for (const c of channels) c.busy = false;
    await load(1, true);                                  // first, so that it hears the first character
    await load(0, true);
  } catch (problem) { return say(problem.message, true); }
  finally { for (const c of channels) c.busy = false; }
  if (network) ask(pingRequest(++number, letters));
  else say("Channel 0 sends text to channel 1 over one wire. Now give channel 1 another program: choose one and press Load.");
}

const letters = [...new TextEncoder().encode("abcdefghijklmnopqrstuvwabcdefghi")];         // what Windows sends

function ask(frame) {
  if (question || channels.some((c) => c.busy)) return;
  const cells = onTheWire(frame);
  held = null;
  question = { frame, sent: chip.now, ends: chip.now + 3 * cells.length, commands: chip.sequence, had: channels[1].reader?.found.length ?? 0 };
  chip.play(cells);
}

function answered() {                                     // called while a question is out
  const { frame, sent, ends, commands, had } = question, reply = channels[1].reader?.kind === "ethernet" && channels[1].reader.found[had];
  if (!reply && chip.now < ends + 12000) return;
  const asked = readFrame(frame), span = Number($("span").value), used = chip.sequence - commands;
  question = null;
  held = Math.max((reply ? reply[1] : ends) + 600, sent - 600 + Math.min(span, 18000));
  if (!reply) return say(`${asked.text}: no answer came within 200 \u00b5s.`, true);
  const got = reply[4] && readFrame(reply[4]);
  const right = got?.good && got.kind === `${asked.kind} reply` && (asked.kind === "arp" || got.number === asked.number && String(got.data) === String(asked.data));
  const wait = ((reply[0] - ends + 21) / 60).toFixed(1);  // from the last bit, before the end marker
  if (!right) return say(`${asked.text}: the answer was wrong.`, true);
  say(`${asked.kind === "arp" ? `${asked.text} ${got.text}.` : `Ping ${asked.number} was answered with the same ${asked.data.length} bytes, and every check in the reply is right.`} The answer began ${wait} \u00b5s after the question ended. The chip's host sent ${used || "no"} command${used === 1 ? "" : "s"} meanwhile.`);
}

let last = performance.now(), owed = 0;
async function frame() {
  const now = performance.now(), passed = Math.min(100, now - last), speed = Number($("speed").value);
  last = now;
  for (const ch of [0, 1]) if (speed || channels[ch].busy) feed(ch);
  const hurry = channels.some((c) => c.busy) || question || (held !== null && chip.now < held);
  const stop = now + 24;
  owed = hurry ? 1e9 : Math.min(speed * passed / 1000 + (owed < 1e6 ? owed : 0), 1e9);
  while (owed >= 1 && performance.now() < stop) {         // short steps, so that a swap is seen when it happens
    const step = Math.min(owed, waiting || hurry ? 200 : 2000), begun = chip.now;
    await chip.pump(Math.floor(step));
    owed = Math.max(0, owed - (chip.now - begun));
    notice();
    if (hurry && !question && !channels.some((c) => c.busy) && !(held !== null && chip.now < held)) { owed = 0; break; }
  }
  if (now - mark[0] > 700) { rate = (chip.now - mark[1]) / (now - mark[0]) * 1000; mark = [now, chip.now]; }
  draw();
  requestAnimationFrame(frame);
}

for (const ch of [0, 1]) {
  $("pick" + ch).onchange = () => choose(ch, Number($("pick" + ch).value));
  $("text" + ch).oninput = () => check(ch);
  $("load" + ch).onclick = () => load(ch);
  $("go" + ch).onclick = async () => {
    try { await chip.send(ch, parse($("send" + ch))); } catch (problem) { say(`Channel ${ch}: ${problem.message}`, true); }
  };
}
$("follow").onclick = () => { held = held === null ? chip.now : null; };
let drag = null;
scope.onpointerdown = (event) => { drag = { x: event.clientX, end: held ?? chip.now }; scope.setPointerCapture(event.pointerId); };
scope.onpointermove = (event) => {
  if (!drag || Math.abs(event.clientX - drag.x) < 4) return;
  held = Math.min(chip.now, drag.end - (event.clientX - drag.x) * Number($("span").value) / scope.clientWidth);
};
scope.onpointerup = scope.onpointercancel = () => { drag = null; };
$("again").onclick = () => location.reload();
for (const n of [0, 1]) $("scene" + n).onclick = () => scene(n);
$("ping").onclick = () => ask(pingRequest(++number, letters));
$("arp").onclick = () => ask(arpRequest());

requestAnimationFrame(frame);
scene(0);
