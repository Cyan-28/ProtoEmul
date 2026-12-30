# Layout results

From the public GitHub build of commit `c567b2a`, on 29 and 30 December 2026: [run 52632967546](https://github.com/Cyan-28/ProtoEmul/actions/runs/52632967546).
Layout, precheck and the gate-level tests all passed.

The full design-rule check is part of the precheck, on the finished chip. The same checks are switched off inside the layout step
(`RUN_KLAYOUT_DRC` and `RUN_MAGIC_DRC` in `src/config.json`), as in Tiny Tapeout's own example with these memories.

The clock is 60 MHz, or 16.67 ns. The layout is held to 16.5 ns.

| Corner | Setup slack | Hold slack | Setup, hold violations | Slew, load violations |
|---|---|---|---|---|
| Slow, 1.08 V, 125 °C | +2.950 ns | +0.4470 ns | 0, 0 | 0, 0 |
| Typical, 1.20 V, 25 °C | +4.890 ns | +0.4370 ns | 0, 0 | 0, 0 |
| Fast, 1.32 V, -40 °C | +4.872 ns | +0.2049 ns | 0, 0 | 0, 0 |

The smallest margin is hold in the fast corner. Hold does not depend on the clock speed.

| Area | |
|---|---|
| Placement area | 1.208 mm² |
| Used by cells | 0.640 mm², 53.0% |
| Used by the two queue memories | 0.293 mm², 24.2% |
| Logic | 0.235 mm² |
| Flip-flops and latches | 0.217 mm² |
| Buffers added to meet timing | 0.098 mm² |
| Clock tree | 0.063 mm² |
| Routing errors | 0 |

## The netlist with delays

`tests/gate/timed.py` runs the finished netlist with the delay of every cell and wire, as the layout tools worked them out.
All 18 runs passed, as part of the same build.

| Corner | Tests | Pins settle within | The two wires of a pair switch within |
|---|---|---|---|
| Slow | Live swap, USB, USB beside Ethernet, a serial line joined to Ethernet, and a CAN node at 60 MHz; the send-only Ethernet program at 20 MHz | 6.16 ns of the clock edge | 0.67 ns |
| Typical | The same six | 3.88 ns | 0.42 ns |
| Fast | The same six | 2.54 ns | 0.28 ns |

- The delays are those inside the chip. Pads and the board add more.
- The tests read the channel pins once a clock, just before the next edge. The table shows what that could hide.
- Icarus Verilog does not check setup and hold, so the first table above remains the evidence for those.
- Where a cell's delay depends on its other inputs, the slowest is used, or the fastest in the fast corner.
- As a control, the live swap was also run on an earlier layout with the clock made too fast, in the slow corner. [It passes at 11 ns and fails at 8 ns](https://github.com/Cyan-28/ProtoEmul/actions/runs/52472569022). So the delays do reach the simulation.

## As reported by the tools

```
clock__skew__worst_hold = -0.6671057228778892
clock__skew__worst_hold__corner:nom_fast_1p32V_m40C = -0.6671057228778892
clock__skew__worst_hold__corner:nom_slow_1p08V_125C = -1.3583374809416335
clock__skew__worst_hold__corner:nom_typ_1p20V_25C = -0.8959788720111547
clock__skew__worst_setup = 0.937053128281056
clock__skew__worst_setup__corner:nom_fast_1p32V_m40C = 0.937053128281056
clock__skew__worst_setup__corner:nom_slow_1p08V_125C = 1.7472803698463861
clock__skew__worst_setup__corner:nom_typ_1p20V_25C = 1.2617802715361346
design__instance__area = 1183450
design__instance__area__class:antenna_cell = 304.819
design__instance__area__class:buffer = 24058.9
design__instance__area__class:clock_buffer = 62627.6
design__instance__area__class:clock_inverter = 85.2768
design__instance__area__class:fill_cell = 250846
design__instance__area__class:inverter = 3296.76
design__instance__area__class:macro = 292827
design__instance__area__class:multi_input_combinational_cell = 234916
design__instance__area__class:sequential_cell = 216603
design__instance__area__class:timing_repair_buffer = 97885.1
design__instance__area__cover = 0
design__instance__area__macros = 292827
design__instance__area__padcells = 0
design__instance__area__stdcell = 639777
design__instance__utilization = 0.771913
design__instance__utilization__stdcell = 0.698946
design__max_cap_violation__count = 0
design__max_cap_violation__count__corner:nom_fast_1p32V_m40C = 0
design__max_cap_violation__count__corner:nom_slow_1p08V_125C = 0
design__max_cap_violation__count__corner:nom_typ_1p20V_25C = 0
design__max_slew_violation__count = 0
design__max_slew_violation__count__corner:nom_fast_1p32V_m40C = 0
design__max_slew_violation__count__corner:nom_slow_1p08V_125C = 0
design__max_slew_violation__count__corner:nom_typ_1p20V_25C = 0
route__drc_errors = 0
route__drc_errors__iter:0 = 0
route__drc_errors__iter:1 = 92
route__drc_errors__iter:2 = 58
route__drc_errors__iter:3 = 0
route__drc_errors__iter:4 = 6
route__drc_errors__iter:5 = 2
route__drc_errors__iter:6 = 2
route__drc_errors__iter:7 = 0
timing__hold__ws = 0.20491753318651004
timing__hold__ws__corner:nom_fast_1p32V_m40C = 0.20491753318651004
timing__hold__ws__corner:nom_slow_1p08V_125C = 0.447002891797994
timing__hold__ws__corner:nom_typ_1p20V_25C = 0.43699756161710207
timing__hold_vio__count = 0
timing__hold_vio__count__corner:nom_fast_1p32V_m40C = 0
timing__hold_vio__count__corner:nom_slow_1p08V_125C = 0
timing__hold_vio__count__corner:nom_typ_1p20V_25C = 0
timing__setup__ws = 2.9503946787453015
timing__setup__ws__corner:nom_fast_1p32V_m40C = 4.871601038236193
timing__setup__ws__corner:nom_slow_1p08V_125C = 2.9503946787453015
timing__setup__ws__corner:nom_typ_1p20V_25C = 4.889980114794843
timing__setup_vio__count = 0
timing__setup_vio__count__corner:nom_fast_1p32V_m40C = 0
timing__setup_vio__count__corner:nom_slow_1p08V_125C = 0
timing__setup_vio__count__corner:nom_typ_1p20V_25C = 0
```
