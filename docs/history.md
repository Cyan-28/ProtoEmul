# How the design got here

Working notes from each step, kept as they were written. They describe the design at that
time, so sizes and limits in them may be out of date.

Milestone handoffs, each with hashes, interfaces and test results:

- **Core.** [SAFE guard](development-notes/gpt-guard-handoff.md),
  [queues](development-notes/gpt-queues-handoff.md),
  [primitives](development-notes/gpt-primitives-handoff.md),
  [activation](development-notes/gpt-activation-handoff.md),
  [local reset](development-notes/gpt-local-reset-handoff.md),
  [runtime init](development-notes/gpt-runtime-handoff.md),
  [loader](development-notes/gpt-loader-handoff.md),
  [channel](development-notes/gpt-channel-handoff.md),
  [config images](development-notes/gpt-config-image-handoff.md),
  [input path](development-notes/gpt-input-handoff.md)
- **Programmable sequencer.** [UART TX](development-notes/gpt-programmable-proto-handoff.md),
  [UART RX](development-notes/gpt-programmable-rx-handoff.md),
  [streaming RX](development-notes/gpt-streaming-rx-handoff.md),
  [SPI](development-notes/gpt-programmable-spi-handoff.md),
  [SPI bursts](development-notes/gpt-spi-burst-handoff.md),
  [bounded loops](development-notes/gpt-sequencer-loop-handoff.md),
  [executable model](development-notes/gpt-sequencer-model-handoff.md)
- **I2C.** [probe](development-notes/gpt-i2c-probe-handoff.md),
  [write](development-notes/gpt-i2c-write-handoff.md),
  [read](development-notes/gpt-i2c-read-handoff.md),
  [multi-byte read](development-notes/gpt-i2c-multiread-handoff.md),
  [combined transfer](development-notes/gpt-i2c-combined1-handoff.md),
  [bus clear](development-notes/gpt-i2c-bus-clear-handoff.md)
- **Host and integration.** [SPI host](development-notes/gpt-spi-host-handoff.md),
  [host lifecycle](development-notes/gpt-spi-host-lifecycle-handoff.md),
  [client-to-RTL demo](development-notes/gpt-spi-client-rtl-handoff.md),
  [image packer](development-notes/gpt-host-image-handoff.md),
  [host-to-activation](development-notes/gpt-host-activation-handoff.md)
- **Demos and FPGA.** [UART TX demo](development-notes/gpt-uart-tx-handoff.md),
  [UART RX demo](development-notes/gpt-uart-rx-handoff.md),
  [FPGA echo top](development-notes/gpt-fpga-echo-handoff.md),
  [FPGA fit review](development-notes/gpt-review-fpga-fit-2026-09-25.md),
  [UART host checker](development-notes/host-helpers.md)
- **Benchmark and reviews.** [storage benchmark](development-notes/gpt-benchmark-handoff.md),
  [review of independent evidence](development-notes/gpt-review-claude-2026-09-24.md)

Planning and status notes: [proposal and schedule](development-notes/protocol-emulator-proposal.md),
[judge-readiness checkpoint](development-notes/gpt-judge-readiness.md), [source audit](development-notes/source-audit.md),
[work split](development-notes/work-split.md).
