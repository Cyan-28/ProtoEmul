# SPI device scenario through the Python host client

6 October 2026. GPT integration; independent acceptance remains Claude's.

For the later command-dependent, open-drain ID/status personality, see the
[two-register handoff](gpt-spi-register-pair-handoff.md). This document retains
the push-pull fixed-byte scenario and its evidence.

## What this connects

The existing `SpiClient` uploads and activates the 31-word SPI device program
through the actual host SPI pins of `pe_spi_programmable_proto`. A separate
simulated controller drives channel 0 MOSI, SCLK and CS and observes MISO. Channel
1 sends UART while channel 0 changes reply, stalls, fails and recovers.

All program loading, commits, status reads, FIFO operations and local resets use
the public Python client and real RTL host front end. There are no direct loader
commands or internal state overrides. External pin control is a simulation
fixture, not a new hardware command or device feature. Production RTL, image
format, host command set and ISA are unchanged.

## Reproduce

```powershell
.\.local-tools\oss-cad-suite\lib\python3.exe tools/host/run_spi_device_rtl.py --out build/spi-device-client-fresh
```

Use a fresh directory. The runner compiles with open-source Icarus, records source,
compiler, runtime and executable hashes, saves commands and native logs, and
requires unchanged sources before accepting the result. It also uploads a program
returning the wrong reply and requires the external controller assertion to fail.

**PASS:** five image uploads and seven decoded UART frames, with all 35 source
inputs unchanged and the wrong-reply control rejected at its intended assertion.
Output: `build/spi-device-client-20261006`; `result.json` records provenance and
`summary.json` records milestones. The [source manifest](../../archive/docs/spi-device-client-sources.sha256)
pins the reviewed inputs. Peer start spacing is 1,802,340 simulation ns for both
the baseline and all four intervals in the live stream.

The interactive [bridge](../../src/bench/tb_spi_client_bridge.sv) adds external pad
drive/read commands. Its default remains pulled-up undriven inputs. A simulation
assertion rejects simultaneous external and DUT drive. The original seven-upload,
26-UART-frame integration passes unchanged in
`build/spi-client-pad-regression-20261006`, with all 33 inputs stable during that run.

## Directed scenario

1. Upload/activate the `a5` device reply. Send MOSI `96`, check MISO `a5`, then
   retrieve `96` through the host RX command.
2. Activate UART on channel 1. Two baseline frames establish start spacing at
   16,384 system clocks per UART bit. Queue five further bytes for the live window.
3. Upload reply `5a` while the old program runs. Select the device, send the first
   bit, then commit via the host link while device CS remains asserted. Check the
   old image is still valid and replacement pending. Finish MOSI `b6`, end CS and
   observe the new bank/tag through host status. Read the old `b6` from RX: default
   activation policy preserved it. The next transaction returns `5a`.
4. Abort a partial selection and require an empty RX response. Fill the four-byte
   RX queue, send a fifth transaction, observe sticky overflow through host status,
   and drain the original four bytes in order. MISO releases despite the full queue.
5. Upload a successor, start a transaction, stop SCLK and commit with a
   128-system-clock deadline. Require host-observed ERROR, timeout, old bank/tag
   held and active validity cleared.
6. Deassert device CS after ERROR and check the MISO driver remains held as the
   architecture specifies. Reset only channel 0 through the host command; check
   MISO releases. Reload/activate `a5`, exchange `3c`, and read it through host RX.
7. Require unchanged peer lifecycle status, correct five-byte UART payload and all
   four start intervals equal to the baseline. The host-observed swap, timeout and
   recovery milestones must each overlap a decoded peer frame.

## Scope and limits

This is a directed latch-storage simulation with one peer phase, not an exhaustive
isolation proof or a board demonstration. The external SPI clock pauses while host
commands execute; this run establishes concurrent host/device operation, not a
maximum device clock rate. The [separate program test](gpt-spi-peripheral-handoff.md)
contains the exact-period and phase matrix. The UART spacing comparison is made
between pin-decoded frame starts, not merely correct received byte counts.

The reply is still one fixed byte per CS. No register map or command-dependent
response has been added. MISO release remains software-delayed, and ERROR holds
output enables: **shared-bus hardware needs external CS-qualified gating**. The
fixture deliberately exposes that held driver; it does not hide it with a model
of an external gate. No physical adapter, FPGA pins or board voltage are selected.

Claude's next acceptance can independently reproduce this scenario, vary host and
device timing, and inspect the queue and ERROR contracts. Physical routing and
board bring-up remain separate gates.
