# How the design got here

Working notes from each step, kept as they were written. They describe the design at that
time, so sizes and limits in them may be out of date.

Milestone handoffs, each with hashes, interfaces and test results:

- **Core.** [SAFE guard](gpt-guard-handoff.md),
  [queues](gpt-queues-handoff.md),
  [primitives](gpt-primitives-handoff.md),
  [activation](gpt-activation-handoff.md),
  [local reset](gpt-local-reset-handoff.md),
  [runtime init](gpt-runtime-handoff.md),
  [loader](gpt-loader-handoff.md),
  [channel](gpt-channel-handoff.md),
  [config images](gpt-config-image-handoff.md),
  [input path](gpt-input-handoff.md)
- **Programmable sequencer.** [UART TX](gpt-programmable-proto-handoff.md),
  [UART RX](gpt-programmable-rx-handoff.md),
  [streaming RX](gpt-streaming-rx-handoff.md),
  [SPI](gpt-programmable-spi-handoff.md),
  [SPI bursts](gpt-spi-burst-handoff.md),
  [bounded loops](gpt-sequencer-loop-handoff.md),
  [executable model](gpt-sequencer-model-handoff.md)
- **I2C.** [probe](gpt-i2c-probe-handoff.md),
  [write](gpt-i2c-write-handoff.md),
  [read](gpt-i2c-read-handoff.md),
  [multi-byte read](gpt-i2c-multiread-handoff.md),
  [combined transfer](gpt-i2c-combined1-handoff.md),
  [bus clear](gpt-i2c-bus-clear-handoff.md)
- **Host and integration.** [SPI host](gpt-spi-host-handoff.md),
  [host lifecycle](gpt-spi-host-lifecycle-handoff.md),
  [client-to-RTL demo](gpt-spi-client-rtl-handoff.md),
  [image packer](gpt-host-image-handoff.md),
  [host-to-activation](gpt-host-activation-handoff.md)
- **Demos and FPGA.** [UART TX demo](gpt-uart-tx-handoff.md),
  [UART RX demo](gpt-uart-rx-handoff.md),
  [FPGA echo top](gpt-fpga-echo-handoff.md),
  [FPGA fit review](gpt-review-fpga-fit-2026-09-25.md),
  [UART host checker](../tools/host/README.md)
- **Benchmark and reviews.** [storage benchmark](gpt-benchmark-handoff.md),
  [review of independent evidence](gpt-review-claude-2026-09-24.md)

Planning and status notes: [proposal and schedule](../protocol-emulator-proposal.md),
[judge-readiness checkpoint](gpt-judge-readiness.md), [source audit](source-audit.md),
[work split](work-split.md).
