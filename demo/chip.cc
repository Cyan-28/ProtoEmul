// The chip for a web page: its own Verilog, translated by Yosys (CXXRTL), with wires on its pins.
// tools/build_demo.py makes chip.wasm from this and src/.
#include "chip_rtl.h"
#include <cstdint>
#define EXPORT(name) extern "C" __attribute__((export_name(#name))) 

static cxxrtl_design::p_tt__um__hsyad__protocol__emulator chip;
static const unsigned LOG = 1 << 18;
static uint32_t log_[LOG * 2];           // clock, then levels | driven << 8 | outputs << 16 | banks << 24, at each change
static uint32_t used, now, last;
static uint8_t joined[8] = {1, 2, 4, 8, 16, 32, 64, 128};   // the pins on the same wire as each pin
static uint8_t host = 1, outside = 0, forced = 0;           // SPI pins; levels put on wires from outside
static uint8_t cells_[1 << 15];                              // levels for the forced pins, three clocks each
static uint32_t playing, played;
static uint8_t frame_[17], answer_[17];

static uint8_t wires() {
    uint8_t out = chip.p_uio__out.get<uint8_t>(), driven = chip.p_uio__oe.get<uint8_t>(), level = 0;
    for (int pin = 0; pin < 8; pin++) {
        uint8_t on = joined[pin] & driven;                  // a low wins, and an undriven wire is pulled up
        bool high = !(on & ~out) && !(joined[pin] & forced & ~outside);
        level |= high << pin;
    }
    return level;
}

static uint32_t banks() { return chip.p_core_2e_core_2e_store_2e_program__store_2e_active__bank__q.curr.data[0]; }

static void tick() {
    if (played < playing) outside = cells_[played++ / 3];
    chip.p_ui__in.set<uint8_t>(host);
    chip.p_uio__in.set<uint8_t>(wires());
    chip.p_clk.set<bool>(false);
    chip.step();
    chip.p_clk.set<bool>(true);
    chip.step();
    now++;
    uint32_t seen = wires() | chip.p_uio__oe.get<uint8_t>() << 8 | (chip.p_uo__out.get<uint8_t>() & 0xfc) << 16 | banks() << 24;
    if (seen != last && used < LOG) {
        log_[used * 2] = now;
        log_[used++ * 2 + 1] = last = seen;
    }
}

EXPORT(power_up) void power_up() {
    chip.reset();
    chip.p_ena.set<bool>(true);
    host = 1; forced = 0; now = used = playing = played = 0; last = ~0u;
    chip.p_rst__n.set<bool>(false);
    for (int i = 0; i < 5; i++) tick();
    chip.p_rst__n.set<bool>(true);
    for (int i = 0; i < 5; i++) tick();
}
EXPORT(run) void run(uint32_t clocks) { while (clocks--) tick(); }
EXPORT(join) void join(uint32_t pin, uint32_t pins) { joined[pin & 7] = pins | 1u << (pin & 7); }
EXPORT(force) void force(uint32_t pins, uint32_t levels) { forced = pins; outside = levels; }
EXPORT(cells) uint8_t *cells() { return cells_; }
EXPORT(play) void play(uint32_t count) { played = 0; playing = 3 * count; }     // the last cell stays
EXPORT(frame) uint8_t *frame() { return frame_; }
EXPORT(answer) uint8_t *answer() { return answer_; }
// One 17-byte SPI exchange, with `half` clocks for each half of SCK.
EXPORT(exchange) void exchange(uint32_t half) {
    for (int bit = 0; bit < 136; bit++) {
        uint8_t mosi = (frame_[bit >> 3] >> (7 - (bit & 7)) & 1) << 2;
        host = mosi;
        run(half);
        uint8_t miso = chip.p_uo__out.get<uint8_t>() & 1, place = 7 - (bit & 7);
        answer_[bit >> 3] = (answer_[bit >> 3] & ~(1 << place)) | miso << place;
        host = mosi | 2;
        run(half);
    }
    host = 0; run(half);
    host = 1; run(half * 2);
}
EXPORT(clocks) uint32_t clocks() { return now; }
EXPORT(changes) uint32_t *changes() { return log_; }
EXPORT(change_count) uint32_t change_count() { return used; }
EXPORT(forget) void forget() { used = 0; }
