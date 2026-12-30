// Assembler and host for the chip in a web page. The same work as tools/assembler and tools/host,
// and demo/test_demo.mjs compares the two.
const CONDITIONS = ["END", "GOOD", "PACKET", "RXEMPTY", "TXDATA", "UNDERRUN", "MATCH0", "MATCH1"];
const CHECKS = ["STUFFED", "CHECKED"];
const PLAIN = {
  NOP: 0, SAFE: 0x2000, POP: 0x3000, WAIT: 0x8000, READRX: 0xb000, PUSH: 0xc000, TRYPUSH: 0xc001, TRAP: 0xf000,
  POPT: 0x3001, PUSHT: 0xc002, LNEXT: 0x400, LGET: 0x401, LPUTA: 0x402, LEND: 0x403, LENDCRC: 0x404, KEEPTX: 0x405,
  REWIND: 0x406, KEEPRX: 0x407, DROPRX: 0x408, SETLOOPA: 0x409, STOP: 0x40a, SETLOOPW: 0x40b, CHECKNEW: 0x40c,
  CHECKBIT: 0x40d, READCHECK: 0x40e, SWAP: 0x40f, COPY: 0x410, POPS: 0x3002, RET: 0xfe00,
};
// Each operand is [lowest, highest, shift].
const NUMBERS = {
  SAMPLE: [0xb108, [0, 3, 0]], SAMPLESHIFT: [0xb110, [0, 3, 0]], ODBIT: [0x800, [0, 3, 0], [0, 31, 2]],
  PIN: [0x1000, [0, 15, 8], [0, 15, 4], [0, 15, 0]], PXFER: [0x7040, [0, 62, 0]], XORI: [0xe800, [0, 2047, 0]],
  MOVI: [0x4000, [0, 4095, 0]], ORI: [0x5000, [0, 4095, 0]], SHL: [0x6000, [0, 31, 0]], SHR: [0xe000, [0, 31, 0]],
  XFER: [0x7000, [0, 63, 0]], RXFER: [0xa000, [0, 63, 0]], ADDI: [0x6800, [-1024, 1023, 0]],
  WAITPIN: [0xb100, [0, 3, 0], [0, 1, 2]], WAITPINT: [0xb118, [0, 3, 0], [0, 1, 2]],
  QUALIFY: [0xb400, [0, 3, 0], [0, 1, 2], [1, 127, 3]], SETLOOP: [0xf100, [1, 255, 0]],
  SKEQ: [0x100, [0, 255, 0]], SKNE: [0x200, [0, 255, 0]], LPUT: [0x300, [0, 255, 0]],
};
const JUMPS = {
  JMP: 0x9000, JBIT: 0xd000, LOOP: 0xf200, JIF: 0xf440, JNOT: 0xf400, JPIN: 0xf800, FJMP: 0xfa00, FCALL: 0xfb00, CALL: 0xfd00,
};

/** The words of each half of a program: [{words, lines}]. Errors carry the line number. */
export function assemble(text, depth = 64) {
  const labels = new Map(), halves = [[]];
  const wrong = (line, words) => { throw Object.assign(new Error(`line ${line}: ${words}`), { line }); };
  text.split(/\r?\n/).forEach((row, index) => {
    const at = index + 1;
    row = row.split(";", 1)[0].trim();
    if (!row) return;
    const colon = row.indexOf(":");
    if (colon >= 0) {
      const label = row.slice(0, colon).trim();
      if (!/^[A-Za-z_]\w*$/.test(label) || labels.has(label)) wrong(at, "invalid or repeated label");
      labels.set(label, [halves.length - 1, halves.at(-1).length]);
      row = row.slice(colon + 1).trim();
    }
    if (row.toUpperCase() === "SECOND") {
      if (halves.length === 2) wrong(at, "a program has at most two halves");
      halves.push([]);
    } else if (row) halves.at(-1).push([at, row.replaceAll(",", " ").trim().split(/\s+/)]);
  });
  return halves.map((records, half) => {
    if (!records.length || records.length > depth) throw new Error(`${records.length} instructions do not fit: each half holds 1 to ${depth}`);
    const words = records.map(([at, [first, ...operands]]) => {
      const name = first.toUpperCase();
      const need = (count) => { if (operands.length !== count) wrong(at, `${name} takes ${count} operand${count === 1 ? "" : "s"}`); };
      const number = (token, low, high) => {
        if (!/^[+-]?(0x[\da-f]+|0b[01]+|0o[0-7]+|[1-9]\d*|0+)$/i.test(token)) wrong(at, `${token} is not a number or a known label`);
        const value = /^[+-]/.test(token) ? Number(token.slice(1)) * (token[0] === "-" ? -1 : 1) : Number(token);
        if (value < low || value > high) wrong(at, `${token} is outside ${low} to ${high}`);
        return value;
      };
      if (Object.hasOwn(PLAIN, name)) { need(0); return PLAIN[name]; }
      if (Object.hasOwn(NUMBERS, name)) {
        const [base, ...fields] = NUMBERS[name];
        need(fields.length);
        const word = fields.reduce((sum, [low, high, shift], n) => sum | (number(operands[n], low, high) & (low < 0 ? 2047 : 4095)) << shift, base);
        if (name === "PXFER" && word & 1) wrong(at, "PXFER needs an even count");
        return word;
      }
      if (!Object.hasOwn(JUMPS, name)) wrong(at, `unknown instruction ${first}`);
      need({ JBIT: 3, JPIN: 3, JIF: 2, JNOT: 2 }[name] ?? 1);
      let word = JUMPS[name], target = labels.get(operands.at(-1));
      const far = name === "FJMP" || name === "FCALL";
      if (!target) target = number(operands.at(-1), 0, depth - 1);
      else if ((target[0] !== half) !== far) wrong(at, "FJMP and FCALL go to the other half, and nothing else does");
      else if (target[1] >= depth) wrong(at, "the label is past the last word");
      else target = target[1];
      if (name === "FCALL" && half) wrong(at, "FCALL is for the first half");
      if (name === "JBIT") return word | number(operands[0], 0, 31) << 6 | number(operands[1], 0, 1) << 5 | target & 31 | target >> 5 << 11;
      if (name === "JPIN") return word | number(operands[0], 0, 3) << 7 | number(operands[1], 0, 1) << 6 | target;
      if (name === "JIF" || name === "JNOT") {
        const condition = operands[0].toUpperCase(), check = CHECKS.indexOf(condition), known = CONDITIONS.indexOf(condition);
        if (check >= 0) return (name === "JIF" ? 0xfc40 : 0xfc00) | check << 7 | target;
        if (known < 0) wrong(at, `unknown condition ${operands[0]}`);
        word |= known << 7;
      }
      return word | target;
    });
    return { words, lines: records.map(([at]) => at) };
  });
}

const DEFAULTS = { period: 60, first_delay: null, count: 10, width: 16, lsb_first: true };

/** Program words, settings and the checksum that the chip compares before it accepts them. */
export function image(words, channel, bank, tag, settings, depth = 64) {
  const s = { ...DEFAULTS, ...settings }, limit = (name, value, low, high) => {
    if (!Number.isInteger(value) || value < low || value > high) throw new Error(`${name} must be ${low} to ${high}`);
    return value;
  };
  const all = [...words, ...Array(depth - words.length).fill(0xf000), 0,
    limit("first delay", s.first_delay ?? s.period, 1, 65535), limit("period", s.period, 1, 65535),
    limit("count", s.count, 1, 63) | { 8: 0, 16: 1, 32: 2 }[s.width] << 6 | (s.lsb_first ? 1 : 0) << 8];
  let crc = 0xffff;
  for (const word of [0xa100 | channel << 1 | bank, all.length, tag, ...all])
    for (let bit = 15; bit >= 0; bit--) crc = (crc << 1 ^ ((crc >> 15 ^ word >> bit) & 1 ? 0x1021 : 0)) & 0xffff;
  return { words: all, crc };
}

const OK = 0, WOULD_BLOCK = 4, RETRY_LOAD = 5;
const RESULTS = ["accepted", "bad command", "refused", "try again after the swap", "queue full or empty", "bank in use", "channel in reset"];
const HALF = 4;                        // clocks in each half of the host's SCK: the fastest the chip allows
export const CLOCK_HZ = 60e6;

export class Chip {
  static async load(bytes) {
    const none = new Proxy({}, { get: () => () => 0 });
    const { instance } = await WebAssembly.instantiate(bytes, { wasi_snapshot_preview1: none });
    instance.exports._initialize();
    return new Chip(instance.exports);
  }

  constructor(core) { this.core = core; this.reset(); }

  reset() {
    this.core.power_up();
    this.sequence = 0;
    this.tag = 1;
    this.jobs = [];
    this.edges = [];                   // [clock, levels | driven << 8 | status pins << 16 | banks in use << 24]
    this.drain();
  }

  get now() { return this.core.clocks() >>> 0; }
  get lights() { return this.edges.length ? this.edges.at(-1)[1] >> 16 : 0; }

  /** Move new pin changes out of the chip's buffer. */
  drain() {
    const count = this.core.change_count();
    const log = new Uint32Array(this.core.memory.buffer, this.core.changes(), count * 2);
    for (let i = 0; i < count; i++) this.edges.push([log[i * 2], log[i * 2 + 1]]);
    this.core.forget();
  }

  /** Put pins on one wire. groups: lists of pins 0 to 7. */
  wire(groups) {
    for (let pin = 0; pin < 8; pin++)
      this.core.join(pin, (groups.find((g) => g.includes(pin)) ?? []).reduce((mask, p) => mask | 1 << p, 0));
  }

  /** One host command. Whoever calls pump() sends it. */
  command(op, channel, argument = 0, bank = 0) {
    return new Promise((done, failed) => this.jobs.push({ op, channel, argument, bank, done, failed }));
  }

  exchange({ op, channel, argument, bank, done, failed }) {
    const sequence = this.sequence++ & 255, memory = () => new Uint8Array(this.core.memory.buffer);
    const frame = [0xa5, sequence, op, channel | bank << 1, argument >>> 24, argument >>> 16 & 255, argument >>> 8 & 255, argument & 255];
    memory().set([...frame, ...Array(9).fill(0)], this.core.frame());
    this.core.exchange(HALF);
    const reply = memory().slice(this.core.answer(), this.core.answer() + 17);
    if (reply[9] !== 0x5a || reply[10] !== sequence || reply[12] !== op) failed(new Error("the chip gave no proper answer"));
    else done({ result: reply[11], value: (reply[13] << 24 | reply[14] << 16 | reply[15] << 8 | reply[16]) >>> 0 });
  }

  /** Run the chip for about `clocks`, sending host commands as they come. Stops early when `late()`. */
  async pump(clocks, late = () => false) {
    const end = this.now + clocks;
    while (this.now < end && !late()) {
      if (this.jobs.length) this.exchange(this.jobs.shift());
      else this.core.run(Math.min(500, end - this.now));
      this.drain();
      await null;                      // let whoever waits for an answer send the next command
    }
  }

  async must(...command) {
    const { result, value } = await this.command(...command);
    if (result !== OK) throw new Error(`the chip answered: ${RESULTS[result] ?? result}`);
    return value;
  }

  async stop(channel) { await this.must(0x01, channel, 0); await this.must(0x01, channel, 1); }

  async status(channel) {
    const page0 = await this.must(0x00, channel, 0), page1 = await this.must(0x00, channel, 1);
    return { bank: page0 >> 2 & 1, error: page0 >> 5 & 1, fault: page0 >> 6 & 1, pc: page0 >> 9 & 63, second: page0 >> 20 & 1,
      released: page1 >> 22 & 1, valid: page1 >> 20 & 1, pending: page1 >> 24 & 1, cancelled: page1 >> 25 & 1, tag: page1 & 0xffff };
  }

  /** Swap in a program while the old one runs. Resolves when the new one is running.
   *  settings.flush: 1 also clears the send queue at the swap, 2 the receive queue, 3 both. */
  async start(channel, text, settings = {}, progress = () => {}) {
    const halves = assemble(text);
    let state = await this.status(channel);
    if (!state.released || state.error || state.fault) { await this.stop(channel); state = await this.status(channel); }
    const tag = this.tag = this.tag % 65535 + 1, steps = halves.length * 70;
    let bank = 1 - state.bank, sent = 0;
    const patient = async (...command) => {
      for (let tries = 0; tries < 2000; tries++) {
        const { result } = await this.command(...command);
        if (result === OK) return progress(++sent / steps);
        if (result !== RETRY_LOAD) throw new Error(`the chip answered: ${RESULTS[result] ?? result}`);
      }
      throw new Error("the program never left its second half");
    };
    for (const [half, { words }] of halves.entries()) {
      const { words: all, crc } = image(words, channel, bank, tag, settings);
      await patient(0x10, channel, (tag << 16 | crc) >>> 0, bank);
      for (const [index, word] of all.entries()) await patient(0x11, channel, index << 16 | word, bank);
      await patient(0x12, channel, 0, bank);
      if (half) break;
      const keep = state.valid;        // with no safe point in time, a running program carries on
      await this.must(0x21, channel, keep << 18 | (settings.flush ?? 0) << 16 | 60000);
      do state = await this.status(channel); while (state.pending);
      if (state.error || state.tag !== tag) throw new Error("no SAFE point came within 1 ms, so the old program is still running");
      bank = 1 - bank;
    }
    return halves;
  }

  /** Queue bytes for the program, waiting while its queue is full. */
  async send(channel, bytes) {
    for (let at = 0; at < bytes.length; at += 4) {
      const some = bytes.slice(at, at + 4), value = some.reduce((sum, byte) => sum * 256 + byte, 0);
      let result;
      do ({ result } = await this.command(0x33 + some.length, channel, value)); while (result === WOULD_BLOCK);
      if (result !== OK) throw new Error(`the chip answered: ${RESULTS[result] ?? result}`);
    }
  }

  /** The bytes the program has received so far. */
  async receive(channel, most = 64) {
    const bytes = [];
    while (bytes.length < most) {
      const { result, value } = await this.command(0x31, channel);
      if (result !== OK) break;
      bytes.push(value);
    }
    return bytes;
  }
}

// ---- Reading protocols back from the pins. Each takes changes of the pins from `begin` on,
// and gives [begin, end, text] for everything complete, with a fourth item if it is on a later pin.

function pinEdges(edges, pin, begin) {
  const out = [];
  let level = edges.length ? edges[0][1] >> pin & 1 : 1;
  for (const [time, value] of edges) {
    const next = value >> pin & 1;
    if (next !== level && time >= begin) out.push([time, next]);
    level = next;
  }
  return out;
}

const hex = (value) => value.toString(16).padStart(2, "0");
const letter = (byte) => byte === 32 ? "\u2423" : byte > 32 && byte < 127 ? String.fromCharCode(byte) : hex(byte);

export const decoders = {
  uart(edges, pin, { period }, begin, end) {
    const line = pinEdges(edges, pin, begin), out = [];
    let at = 0, level = 1;
    const levelAt = (time) => { while (at < line.length && line[at][0] <= time) level = line[at++][1]; return level; };
    for (let after = begin; ;) {
      while (at < line.length && (line[at][1] || line[at][0] < after)) level = line[at++][1];
      if (at >= line.length) return out;
      const from = line[at][0];
      if (from + 9.5 * period > end) return out;
      let byte = 0;
      if (levelAt(from + period / 2)) { after = from + period; continue; }      // too short for a start bit
      for (let bit = 0; bit < 8; bit++) byte |= levelAt(from + (bit + 1.5) * period) << bit;
      after = from + 9.5 * period;
      out.push([from, after, levelAt(after) ? letter(byte) : "?"]);
    }
  },
  spi(edges, pin, _, begin) {                  // MOSI, SCLK, MISO and CS on pin and the next three
    const out = [];
    let bits = 0, mosi = 0, miso = 0, from = 0, before = 15;
    for (const [time, value] of edges) {
      const now = value >> pin & 15;
      if (now & 8) bits = 0;
      else if (now & ~before & 2 && time > begin) {
        if (!bits) from = time;
        mosi = mosi << 1 & 255 | now & 1;
        miso = miso << 1 & 255 | now >> 2 & 1;
        if (++bits === 8) { out.push([from, time, hex(mosi), 0], [from, time, hex(miso), 2]); bits = 0; }
      }
      before = now;
    }
    return out;
  },
  ws2812(edges, pin, _, begin) {
    const out = [];
    let bits = 0, value = 0, from = 0, rise = null, fall = 0;
    for (const [time, level] of pinEdges(edges, pin, begin)) {
      if (level) {
        if (time - fall > 3000) bits = 0;
        if (!bits) from = time;
        rise = time;
      } else if (rise !== null) {
        value = (value << 1 | (time - rise > 30 ? 1 : 0)) & 0xffffff;
        fall = time;
        if (++bits === 24) { out.push([from, time, `#${hex(value >> 8 & 255)}${hex(value >> 16)}${hex(value & 255)}`]); bits = 0; }
      }
    }
    return out;
  },
};

/** The index of the last change before `time`, or 0. */
export function before(edges, time) {
  let low = 0, high = edges.length;
  while (low < high) { const middle = low + high >> 1; if (edges[middle][0] < time) low = middle + 1; else high = middle; }
  return Math.max(0, low - 1);
}

/** Decodes one pin as the chip runs, each part once. */
export class Reader {
  /** idle: the line may be busy already, so wait for a pause as long as a character, as a receiver must. */
  constructor(kind, pin, settings, from, idle = false) { Object.assign(this, { kind, pin, settings, next: from, idle, found: [] }); }
  read(edges, now) {
    if (this.idle) {
      const line = pinEdges(edges.slice(before(edges, this.next)), this.pin, this.next);
      const start = line.findIndex(([time, level], i) => !level && time - (line[i - 1]?.[0] ?? this.next) > 10 * this.settings.period);
      if (start < 0) return;
      this.next = line[start][0];
      this.idle = false;
    }
    const fresh = decoders[this.kind](edges.slice(before(edges, this.next)), this.pin, this.settings, this.next, now);
    if (!fresh.length) return;
    this.found.push(...fresh);
    this.next = fresh.at(-1)[1];
  }
}
