# Layout results

From the public GitHub build of commit `6bb765b`, on 31 December 2026: [run 52912938365](https://github.com/Cyan-28/ProtoEmul/actions/runs/52912938365).
Layout, precheck and the gate-level tests all passed.

The full design-rule check is part of the precheck, on the finished chip. The same checks are switched off inside the layout step
(`RUN_KLAYOUT_DRC` and `RUN_MAGIC_DRC` in `src/config.json`), as in Tiny Tapeout's own example with these memories.

The clock is 60 MHz, or 16.67 ns. The layout is held to 16.5 ns.

| Corner | Setup slack | Hold slack | Setup, hold violations | Slew, load violations |
|---|---|---|---|---|
| Slow, 1.08 V, 125 °C | +2.508 ns | +0.3130 ns | 0, 0 | 2, 0 |
| Typical, 1.20 V, 25 °C | +5.135 ns | +0.4256 ns | 0, 0 | 0, 0 |
| Fast, 1.32 V, -40 °C | +5.296 ns | +0.1840 ns | 0, 0 | 0, 0 |

The smallest margin is hold in the fast corner. Hold does not depend on the clock speed.

In the slow corner the signal at two pins, both on one wire, changes slightly more slowly than the cell library allows: 2.61 ns against 2.51 ns.
Setup is met on that wire with the slow edge counted.

| Area | |
|---|---|
| Placement area | 1.208 mm² |
| Used by cells | 0.681 mm², 56.3% |
| Used by the two queue memories | 0.293 mm², 24.2% |
| Logic | 0.265 mm² |
| Flip-flops and latches | 0.240 mm² |
| Buffers added to meet timing | 0.105 mm² |
| Clock tree | 0.043 mm² |
| Routing errors | 0 |

## The netlist with delays

`tests/gate/timed.py` runs the finished netlist with the delay of every cell and wire, as the layout tools worked them out.
All 18 runs passed, as part of the same build.

| Corner | Tests | Pins settle within | The two wires of a pair switch within |
|---|---|---|---|
| Slow | Live swap, USB, USB beside Ethernet, a serial line joined to Ethernet, and a CAN node at 60 MHz; the send-only Ethernet program at 20 MHz | 5.84 ns of the clock edge | 0.77 ns |
| Typical | The same six | 3.65 ns | 0.48 ns |
| Fast | The same six | 2.44 ns | 0.31 ns |

- The delays are those inside the chip. Pads and the board add more.
- The tests read the channel pins once a clock, just before the next edge. The table shows what that could hide.
- Icarus Verilog does not check setup and hold, so the first table above remains the evidence for those.
- Where a cell's delay depends on its other inputs, the slowest is used, or the fastest in the fast corner.
- As a control, the live swap was also run on an earlier layout with the clock made too fast, in the slow corner. [It passes at 11 ns and fails at 8 ns](https://github.com/Cyan-28/ProtoEmul/actions/runs/52472569022). So the delays do reach the simulation.

## As reported by the tools

```
clock__skew__worst_hold = -1.2636577697461775
clock__skew__worst_hold__corner:nom_fast_1p32V_m40C = -1.2636577697461775
clock__skew__worst_hold__corner:nom_slow_1p08V_125C = -2.2479334585590927
clock__skew__worst_hold__corner:nom_typ_1p20V_25C = -1.658750295180555
clock__skew__worst_setup = 1.7912397627719783
clock__skew__worst_setup__corner:nom_fast_1p32V_m40C = 1.7912397627719783
clock__skew__worst_setup__corner:nom_slow_1p08V_125C = 3.6063126838876327
clock__skew__worst_setup__corner:nom_typ_1p20V_25C = 2.4824982772113726
design__instance__area = 1183450
design__instance__area__class:antenna_cell = 440.899
design__instance__area__class:buffer = 23797.7
design__instance__area__class:clock_buffer = 42540.4
design__instance__area__class:clock_inverter = 70.7616
design__instance__area__class:fill_cell = 210084
design__instance__area__class:inverter = 3993.49
design__instance__area__class:macro = 292827
design__instance__area__class:multi_input_combinational_cell = 264579
design__instance__area__class:sequential_cell = 240263
design__instance__area__class:timing_repair_buffer = 104854
design__instance__area__cover = 0
design__instance__area__macros = 292827
design__instance__area__padcells = 0
design__instance__area__stdcell = 680540
design__instance__utilization = 0.805652
design__instance__utilization__stdcell = 0.743478
design__max_cap_violation__count = 0
design__max_cap_violation__count__corner:nom_fast_1p32V_m40C = 0
design__max_cap_violation__count__corner:nom_slow_1p08V_125C = 0
design__max_cap_violation__count__corner:nom_typ_1p20V_25C = 0
design__max_slew_violation__count = 2
design__max_slew_violation__count__corner:nom_fast_1p32V_m40C = 0
design__max_slew_violation__count__corner:nom_slow_1p08V_125C = 2
design__max_slew_violation__count__corner:nom_typ_1p20V_25C = 0
route__drc_errors = 0
route__drc_errors__iter:0 = 0
route__drc_errors__iter:1 = 6
route__drc_errors__iter:2 = 6
route__drc_errors__iter:3 = 0
route__drc_errors__iter:4 = 0
route__drc_errors__iter:5 = 2
route__drc_errors__iter:6 = 2
route__drc_errors__iter:7 = 0
timing__hold__ws = 0.18397306421230397
timing__hold__ws__corner:nom_fast_1p32V_m40C = 0.18397306421230397
timing__hold__ws__corner:nom_slow_1p08V_125C = 0.3130353842520855
timing__hold__ws__corner:nom_typ_1p20V_25C = 0.42558091588739183
timing__hold_vio__count = 0
timing__hold_vio__count__corner:nom_fast_1p32V_m40C = 0
timing__hold_vio__count__corner:nom_slow_1p08V_125C = 0
timing__hold_vio__count__corner:nom_typ_1p20V_25C = 0
timing__setup__ws = 2.508478828990011
timing__setup__ws__corner:nom_fast_1p32V_m40C = 5.2963026574632135
timing__setup__ws__corner:nom_slow_1p08V_125C = 2.508478828990011
timing__setup__ws__corner:nom_typ_1p20V_25C = 5.134597781174814
timing__setup_vio__count = 0
timing__setup_vio__count__corner:nom_fast_1p32V_m40C = 0
timing__setup_vio__count__corner:nom_slow_1p08V_125C = 0
timing__setup_vio__count__corner:nom_typ_1p20V_25C = 0
```
