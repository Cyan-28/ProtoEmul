# Layout results

From the public GitHub build of commit `44b6f9b`, on 29 December 2026: [run 52429078871](https://github.com/Cyan-28/ProtoEmul/actions/runs/52429078871).
Layout, precheck and the gate-level tests all passed. The hardware has not changed since. The build of commit `31b741e`, which has the
same hardware, gave the same figures.

The clock is 60 MHz, or 16.67 ns. The layout is held to 16.5 ns.

| Corner | Setup slack | Hold slack | Setup, hold violations | Slew, load violations |
|---|---|---|---|---|
| Slow, 1.08 V, 125 °C | +2.935 ns | +0.0047 ns | 0, 0 | 0, 0 |
| Typical, 1.20 V, 25 °C | +4.721 ns | +0.4984 ns | 0, 0 | 0, 0 |
| Fast, 1.32 V, -40 °C | +4.733 ns | +0.2284 ns | 0, 0 | 0, 0 |

The smallest margin is hold in the slow corner, under 0.005 ns. It is positive, but thin. Hold does not depend on the clock speed.

| Area | |
|---|---|
| Placement area | 1.208 mm² |
| Used by cells | 0.692 mm², 57.3% |
| Logic | 0.251 mm² |
| Flip-flops and latches | 0.246 mm² |
| Buffers added to meet timing | 0.132 mm² |
| Clock tree | 0.037 mm² |
| Routing errors | 0 |

## The netlist with delays

`tests/gate/timed.py` runs the finished netlist with the delay of every cell and wire, as the layout tools worked them out.
[Run 52468366322](https://github.com/Cyan-28/ProtoEmul/actions/runs/52468366322): all 12 pass. Later layouts repeat it as part of the build.

| Corner | Tests | Pins settle within | The two wires of a pair switch within |
|---|---|---|---|
| Slow | Live swap, USB, and USB beside Ethernet at 60 MHz; the send-only Ethernet program at 20 MHz | 5.80 ns of the clock edge | 0.97 ns |
| Typical | The same four | 3.67 ns | 0.60 ns |
| Fast | The same four | 2.46 ns | 0.42 ns |

- The delays are those inside the chip. Pads and the board add more.
- The tests read the channel pins once a clock, just before the next edge. The table shows what that could hide.
- Icarus Verilog does not check setup and hold, so the first table above remains the evidence for those.
- Where a cell's delay depends on its other inputs, the slowest is used, or the fastest in the fast corner.
- As a control, the live swap was also run with the clock made too fast, in the slow corner. [It passes at 11 ns and fails at 8 ns](https://github.com/Cyan-28/ProtoEmul/actions/runs/52472569022). So the delays do reach the simulation.
## As reported by the tools

```
clock__skew__worst_hold = -1.2419245983129716
clock__skew__worst_hold__corner:nom_fast_1p32V_m40C = -1.2419245983129716
clock__skew__worst_hold__corner:nom_slow_1p08V_125C = -2.5723988112175604
clock__skew__worst_hold__corner:nom_typ_1p20V_25C = -1.7070989549581397
clock__skew__worst_setup = 1.4132814207835311
clock__skew__worst_setup__corner:nom_fast_1p32V_m40C = 1.4132814207835311
clock__skew__worst_setup__corner:nom_slow_1p08V_125C = 2.983462228379766
clock__skew__worst_setup__corner:nom_typ_1p20V_25C = 1.991730836634119
design__instance__area = 1208170
design__instance__area__class:antenna_cell = 397.354
design__instance__area__class:buffer = 22625.6
design__instance__area__class:clock_buffer = 36923
design__instance__area__class:clock_inverter = 76.2048
design__instance__area__class:fill_cell = 515925
design__instance__area__class:inverter = 3391.11
design__instance__area__class:multi_input_combinational_cell = 251089
design__instance__area__class:sequential_cell = 245984
design__instance__area__class:timing_repair_buffer = 131762
design__instance__area__cover = 0
design__instance__area__macros = 0
design__instance__area__padcells = 0
design__instance__area__stdcell = 692248
design__instance__utilization = 0.572971
design__instance__utilization__stdcell = 0.572971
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
route__drc_errors__iter:1 = 36
route__drc_errors__iter:2 = 30
route__drc_errors__iter:3 = 0
route__drc_errors__iter:4 = 7
route__drc_errors__iter:5 = 0
timing__hold__ws = 0.004716227541991689
timing__hold__ws__corner:nom_fast_1p32V_m40C = 0.22837088422272006
timing__hold__ws__corner:nom_slow_1p08V_125C = 0.004716227541991689
timing__hold__ws__corner:nom_typ_1p20V_25C = 0.4983722464664098
timing__hold_vio__count = 0
timing__hold_vio__count__corner:nom_fast_1p32V_m40C = 0
timing__hold_vio__count__corner:nom_slow_1p08V_125C = 0
timing__hold_vio__count__corner:nom_typ_1p20V_25C = 0
timing__setup__ws = 2.9354528527681025
timing__setup__ws__corner:nom_fast_1p32V_m40C = 4.732752990136001
timing__setup__ws__corner:nom_slow_1p08V_125C = 2.9354528527681025
timing__setup__ws__corner:nom_typ_1p20V_25C = 4.721206226264125
timing__setup_vio__count = 0
timing__setup_vio__count__corner:nom_fast_1p32V_m40C = 0
timing__setup_vio__count__corner:nom_slow_1p08V_125C = 0
timing__setup_vio__count__corner:nom_typ_1p20V_25C = 0
```
