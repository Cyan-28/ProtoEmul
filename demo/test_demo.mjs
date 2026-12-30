// Run by tests/check_demo.py. Everything is taken out of the page itself.
import assert from "node:assert/strict";
import fs from "node:fs";

const page = fs.readFileSync("docs/try-it.html", "utf8"), expected = JSON.parse(fs.readFileSync("build/demo/expected.json", "utf8"));
assert.equal(page.match(/<meta name="chip" content="(\w+)">/)[1], expected.chip, "the page holds an older chip: run tools/build_demo.py");
const code = page.slice(page.indexOf('<script type="module">') + 22, page.indexOf("const $ ="));
const names = "Chip, Reader, assemble, image, arpRequest, pingRequest, onTheWire, readFrame, EXAMPLES, ETHERNET, WASM";
const { Chip, Reader, assemble, image, arpRequest, pingRequest, onTheWire, readFrame, EXAMPLES, ETHERNET, WASM } = await import("data:text/javascript;base64," +
  Buffer.from(code + `\nexport { ${names} };`).toString("base64"));

let refused = 0;
for (const [text, want] of expected.programs) {
  let got = null, reason;
  try {
    got = assemble(text).map(({ words }, half) => {
      const { words: all, crc } = image(words, 1, half, 77, { period: 123, first_delay: 55, count: 9, width: 8, lsb_first: false });
      return [all, crc];
    });
  } catch (problem) { reason = problem; refused++; }
  assert.deepEqual(got, want, `the assemblers disagree on:\n${text}\n${reason ?? ""}`);
}
console.log(`assembler: ${expected.programs.length} programs agree, ${refused} of them refused by both`);

const chip = await Chip.load(Buffer.from(WASM, "base64"));
const [uart, listener, spi, leds, hears, says, own] = EXAMPLES, text = (bytes) => Buffer.from(bytes).toString();
const wait = async (clocks) => { const end = chip.now + clocks; while (chip.now < end) await chip.status(0); };
const idle = async (clocks) => { const end = chip.now + clocks; while (chip.now < end) await new Promise(setImmediate); };
const seen = (reader) => { reader.read(chip.edges, chip.now); return reader.found.map(([, , words]) => words); };

async function story() {
  chip.wire([[0, 4]]);
  await chip.start(1, listener.text, listener.settings);
  await chip.start(0, uart.text, uart.settings);
  const line = new Reader("uart", 0, uart.settings, chip.now);
  await chip.send(0, [...Buffer.from("Hello, chip")]);
  await wait(9000);
  assert.equal(text(await chip.receive(1)), "Hello, chip");
  assert.equal(seen(line).join(""), "Hello,\u2423chip");

  const long = "still going fine ".repeat(20);             // channel 0 sends this through three swaps
  await chip.send(0, [...Buffer.from(long)]);
  chip.wire([]);
  await chip.start(1, leds.text, leds.settings);
  let reader = new Reader("ws2812", 4, {}, chip.now);
  await chip.send(1, [6, 0x20, 0xf0, 0x40, 0x90, 0x20, 0xf0]);
  await wait(6000);
  assert.deepEqual(seen(reader), ["#f02040", "#2090f0"]);

  assert.match(text(await chip.receive(1)), /^still going/);  // a swap keeps the queues, unless told otherwise
  await chip.send(1, [0x99]);
  chip.wire([[4, 6]]);
  await chip.start(1, spi.text, { ...spi.settings, flush: 3 });
  reader = new Reader("spi", 4, {}, chip.now);
  await chip.send(1, [0xa5, 0x31]);
  await wait(3000);
  assert.deepEqual([seen(reader), await chip.receive(1)], [["a5", "a5", "31", "31"], [0xa5, 0x31]]);
  await assert.rejects(chip.start(1, "loop: JMP loop\nJMP nowhere"), /line 2/);
  chip.wire([]);
  await chip.start(1, own.text, own.settings);

  await assert.doesNotReject(chip.start(1, "NOP\nstay: JMP stay"));
  await assert.rejects(chip.start(1, own.text, own.settings), /old program is still running/);
  await chip.stop(1);
  await chip.start(1, "SAFE\nCALL sub\nMOVI 0x42\nPUSH\nFCALL far\nPUSH\nhere: JMP here\nsub: MOVI 0x41\nPUSH\nRET\nSECOND\nfar: MOVI 0x43\nRET");
  await wait(3000);                                         // the far call may have run before its half was there
  const got = text(await chip.receive(1));
  assert.ok(got === "ABC" || got === "ABB", got);

  while (chip.lights >> 4 & 1 ^ 1) await wait(2000);
  await wait(1500);
  assert.equal(seen(line).join(""), ("Hello, chip" + long).replaceAll(" ", "\u2423"));
  assert.equal(line.found.some(([from], i) => i > 11 && from !== line.found[i - 1][0] + line.found[12][0] - line.found[11][0]), false, "channel 0 paused");

  chip.hold(0b1100, 0b1000);                                // a computer on the network, and no host
  for (const ch of [0, 1]) { await chip.stop(ch); await chip.engine(ch, ETHERNET, ch === 0); }
  await chip.start(1, says.text, says.settings);
  await chip.start(0, hears.text, hears.settings);
  const asked = new Reader("ethernet", 2, {}, chip.now), answers = new Reader("ethernet", 4, {}, chip.now);
  const data = [...Buffer.from("any thirty-two bytes would do...")], commands = chip.sequence, wrong = pingRequest(8, data);
  wrong[50] ^= 1;                                           // spoils the message, not the frame, so it is answered as it came
  const questions = [arpRequest(), pingRequest(7, data), arpRequest([192, 168, 1, 78]), wrong];
  for (const question of questions) {
    const cells = onTheWire(question);
    chip.play(cells);
    await idle(3 * cells.length + 9000);
  }
  assert.equal(chip.sequence, commands, "the host was used");
  seen(asked); seen(answers);
  assert.deepEqual(asked.found.map((f) => f[4]), questions);
  assert.deepEqual(answers.found.map((f) => { const { kind, good, number } = readFrame(f[4]); return [kind, good, number]; }),
    [["arp reply", true, undefined], ["ping reply", true, 7], ["ping reply", false, 8]]);
  assert.deepEqual(readFrame(answers.found[1][4]).data, data);
}

let result;
const run = story().then(() => { result = true; }, (problem) => { result = problem; });
while (!result) { await chip.pump(20000); await new Promise(setImmediate); }
await run;
if (result !== true) throw result;
console.log(`chip: two channels talk, four live swaps, a refused swap, a program of two halves, and answers to ARP and ping, in ${chip.now} clocks`);
