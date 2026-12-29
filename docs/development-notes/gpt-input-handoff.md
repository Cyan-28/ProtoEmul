# Synchronized input path handoff

25 September 2026. The event-interface channel now has an optional physical-pin
input path, with two sampling stages per pin and an explicit settling interval
after activation. It feeds both RX sampling and the existing EDGE observer.
This supplies input plumbing; it does not implement UART receive framing.

Follow-up: the separate [fixed UART RX demonstration](gpt-uart-rx-handoff.md)
now uses this plumbing for start/data/stop validation and explicit idle-gap
recovery. Programmable-channel receive framing remains to integrate.

## 1. Interface and cycle contract

`src/pe_input_sync.v` samples independent asynchronous levels on every system
clock, including while held. Only its second stage reaches consumers. Both stage
registers carry `ASYNC_REG="TRUE"`; the physical flow must preserve and place them
appropriately. There is no execution-enable dependency.

Reset asynchronously clears both stages and the two-bit settling state. Reset
deassertion must meet system-clock recovery/removal requirements; reset-source
synchronization/distribution remains a top-level integration obligation. Local
reset applies only to the addressed channel's input path.

`rearm_i` clears settling state on each asserted clock edge and immediately masks
`ready_o`. The stages keep sampling. After rearm drops, two rising edges are
required before readiness. The consumer must refresh EDGE history while not
ready, and must not launch transfers before readiness.

The channel connection implements those obligations:

| Setting | Behavior |
|---|---|
| `INPUT_SYNC=0` (default) | Original supplied `serial_i` and `synchronized_levels_i` contract; no synchronizer instantiated |
| `INPUT_SYNC=1` | Use four `asynchronous_levels_i`; ignore the original two input ports |
| `SERIAL_INPUT_PIN=0..3` | Static local RX input selection, default pin 0; not a banked routing field |
| `input_ready_o` | Settled input path in synchronized mode; local reset status in supplied-input mode |

The synchronizer rearms whenever the resident image is invalid or runtime
initializes. Runtime hold includes `!input_ready_o`, so EDGE history is refreshed
through settling. Launch offers are also gated by readiness, preserving the
guard's offered-effect contract and atomic FIFO-backed launch. There is no path
from capture/timeout combinational decisions back through input readiness.

At cold startup, the invalid-image interval keeps rearm asserted while input
levels establish their baseline. The standalone synchronizer does not itself
identify an initial idle level or reject the first post-reset level change.

For an activation whose final held/release edge is H:

| Edge | Input-path behavior |
|---|---|
| H | Image releases; input path still unready, history refreshed |
| H+1 | First settling sample; no transfer launch, history refreshed |
| H+2 | Second settling sample; no transfer launch on this edge; ready becomes high afterward |
| H+3 | Earliest accepted transfer launch or consumption of a fresh synchronized edge |

A level transition sampled only on or before H is absorbed into refreshed
history. A new transition sampled at H+1 reaches the second stage after H+2 and
can be observed at H+3. This is the digital two-stage latency contract; it does
not model analog metastability or promise a fixed physical resolution time.

Activation promotion, resident checks, flush and `active_valid_o` timing are
unchanged. The settling interval delays transfer launch, including transmit-only
launches in this development interface. It does not block host queues, SAFE or
manual pin instructions once the activation controller permits those actions.

Independent level synchronizers do not provide coherent multi-bit messages,
guaranteed capture of short pulses, or an asynchronous SPI command interface.
The unit test explicitly demonstrates a pulse between sample clocks being
missed. Protocol timing must budget sampling latency. UART RX must still qualify
idle/start and recover to a fresh frame after the allowed activation-window loss;
input settling alone does not distinguish a data-bit transition from a start bit.

## 2. Developer evidence and reproduction

Sources are pinned in [input-sources.sha256](../../archive/docs/input-sources.sha256). The shared
`channel.f` and channel/configuration manifests include the new production module.
`pe_system_fixture` forwards `INPUT_SYNC` and exposes raw inputs/readiness for
both channels; its default preserves the original fixture behavior.

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File ./run-input-smoke.ps1 `
  -IcarusBin .local-tools/iverilog/ucrt64/bin -RuntimeBin C:/msys64/ucrt64/bin
```

Icarus Verilog 13.0, `-g2012 -Wall`, no compiler warnings:

| Test | Result |
|---|---|
| Two synchronizers plus EDGE, PINS=1 | PASS, 81,702 checks |
| Same, PINS=4 | PASS, 81,702 checks |
| Same, PINS=8 | PASS, 81,702 checks |
| Configured two-channel system, 32-word latches, synchronized pins | PASS, 24,873 checks; 151 peer transfers; 5,091 observed edge cycles |
| Same, 16-word latches | PASS, 14,848 checks; 90 peer transfers; 3,052 observed edge cycles |
| Same, 16-word DFFs | PASS, 14,848 checks; 90 peer transfers; 3,052 observed edge cycles |

The unit bench checks exact sampling latency, first-stage isolation, high inputs
at reset release, held-transition offsets, fresh transitions after release,
between-clock reset pulses, short pulses and 5,000 deterministic randomized cycles
with independent reset/rearm/activity on both instances.

The integrated bench uses the existing complete-image loader/activation regression
with independently changing raw pin inputs. Its reference sample history checks
every visible rising/falling indication and RX SHIFT result. It also checks the
two-cycle launch wait, no FIFO consumption during that wait, exact peer TX cadence,
CRC-covered configuration replacement and channel-local reset recovery. Pin 0 is
the serial input exercised here; other static serial selections need independent
coverage. These are generic transfers, not decoded UART frames.

The original supplied-input regressions also pass, with their existing counts:
channel 3,166 / 2,006 / 2,006 and configured image 8,002 / 4,796 / 4,796.

Yosys 0.69+150 checks the synchronizer and the flattened configured system with
`CONFIG_WORDS=4, INPUT_SYNC=1` for all three storage variants. After reading
`channel.f`'s sources and `src/bench/pe_system_fixture.v`, apply:

```text
chparam -set DEPTH 16 -set USE_LATCHES 0 -set CONFIG_WORDS 4 -set INPUT_SYNC 1 pe_system_fixture
hierarchy -check -top pe_system_fixture
proc; flatten; opt
check -assert
select -assert-none t:$dlatch t:$adlatch
scc -expect 0
stat
```

For each latch variant, select its depth and `USE_LATCHES=1`, and replace the
latch assertion with `select -assert-any t:$dlatch`. All tops pass structural
checks with zero combinational loops. The standalone input module has no latches;
its exported JSON retains both synchronizer attributes and the stage connection.
Logs and that JSON are under `build/input/`. This is not physical CDC signoff.

Three temporary-source negative controls are caught by explicit assertions:
exposing stage one instead of stage two; omitting the rearm settling reset; and
feeding raw input directly to channel RX. Compilation succeeds in each case and
simulation fails at the intended latency/readiness/RX assertion, rather than a
tool crash. Sources/logs are under `build/input/mutations/`; production files were
not mutated.

## 3. Review of Claude's latest evidence

Read the updated report and actual task statuses/log tails before this handoff:
loader BMC depth 14 and its covers pass; assembled-channel BMC depth 10 and covers
pass; image-store configuration isolation passes k-induction and covers. Preserve
the report's parameter limits: four loader words; two-word channel with two-bit
DIV/watchdog; image store with 16 DFF program words and one configuration word.
These results do not cover this new synchronized-input mode. In particular, the
current channel harness defaults to `INPUT_SYNC=0`.

The report now includes configuration-store SG13G2 proxy mapping and correctly
counts that wrapper as containing program storage. Those figures remain partial
channel estimates, not CMOS5L closure or a completed gate. No area branch is
selected. The report's opening group/file counts and P1-P10/missing-implementation
summary still lag its newer sections; reconcile them with the current tasks and
manifests before presenting an overall status.

## 4. Claude follow-up and remaining work

- Extend the independent runner/source checks to the new manifest and both input
  modes. Explicitly select `INPUT_SYNC=1` for new channel checks; default-mode
  proofs or mapping otherwise omit this entire path.
- Independently check settling, suppressed stale edges, RX's second-stage source,
  atomic FIFO launch during settling, fresh post-release observations and peer
  isolation under local reset. Leave activation/inputs adversarial in the harness.
- Audit reset deassertion, first-stage fanout, preservation/placement and sampling
  constraints in the target physical flow. Digital assertions do not establish
  metastability reliability or physical timing.
- Add this input path to C: four pins add eight sampling DFFs and two settling
  DFFs per channel, plus qualification glue. The existing runtime EDGE observer
  is reused, not duplicated. Two channels add 20 state bits before optimization.
  Measure with `INPUT_SYNC=1` and production DIV/watchdog widths; the fixed
  storage/SHIFT benchmark remains unchanged.

UART RX framing/resynchronization, final sequencer/ISA and program fit, banked
routing, the real SPI host front end and target-process feasibility remain open.
No new independent formal proof, physical timing or complete-channel acceptance
claim follows from these developer tests.
