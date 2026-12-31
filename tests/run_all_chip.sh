#!/bin/bash
# Every fast test of the current design, several at a time: bash tests/run_all_chip.sh [JOBS]
# Run from the repository root with Python (cocotb 2.1.0) and Icarus Verilog on PATH.
# PART=2/4 runs the second of four parts, to share the tests between machines.
# Each line below is a name and a command. Logs are in out/NAME.log.
JOBS=${1:-4}; PYTHON=${PYTHON:-python}; export PYTHON; mkdir -p out; rm -f out/failed
one() {
  name=${1%% *}; command=${1#* }
  if eval "$command" > "out/$name.log" 2>&1; then echo "pass $name ($SECONDS s)"; else
    echo "FAIL $name"; echo "$name" >> out/failed
    # GitHub shows these notes without signing in, unlike logs.
    [ -z "$GITHUB_ACTIONS" ] || echo "::error title=$name::$(grep -E 'Error|error|FAIL|assert' "out/$name.log" | tail -n 25 | cut -c1-300 | sed 's/%/%25/g' | awk '{printf "%s%%0A", $0}')"
  fi
}
export -f one
{
  echo 'assembler (cd tools/assembler && $PYTHON -m unittest test_proto_asm test_instruction_set_doc)'
  echo 'lint-waivers $PYTHON tests/check_lint_waivers.py'
  echo 'host (cd tools/host && $PYTHON -m unittest)'
  echo 'usb-firmware $PYTHON tests/test_usb_firmware.py'
  echo 'usb-firmware-edges $PYTHON tests/test_usb_firmware_edges.py'
  echo 'line $PYTHON tests/line/run.py out/line src test_line'
  echo 'line-manchester $PYTHON tests/line/run.py out/line-manchester src test_manchester'
  for c in 0 1; do for s in 1 2 3 4; do echo "queues-$c-$s \$PYTHON tests/queues/run.py out/queues-$c-$s counted=$c/seed=$s"; done; done
  echo 'queues-burst $PYTHON tests/queues/run.py out/queues-burst no_push'
  chip() { echo "$1 \$PYTHON tests/chip/run.py out/$1 $2 '${3:--}'"; }
  chip usb-slow test_usb side=slow
  chip usb-exact test_usb side=exact
  chip usb-fast test_usb side=fast
  chip usb-own test_usb own_packet
  chip keyboard-setup test_usb_keyboard set_up
  chip keyboard-slow test_usb_keyboard rate_error=-0.015
  chip keyboard-fast test_usb_keyboard rate_error=0.015
  chip keyboard-wait test_usb_keyboard waiting_report
  chip keyboard-unknown test_usb_keyboard unknown_requests
  # The same USB tests at the clock Ethernet receive needs.
  at40() { echo "$1 USB_CLOCK_HZ=40000000 \$PYTHON tests/chip/run.py out/$1 $2 '$3'"; }
  at40 usb-slow-40mhz test_usb side=slow
  at40 usb-exact-40mhz test_usb side=exact
  at40 usb-fast-40mhz test_usb side=fast
  at40 keyboard-setup-40mhz test_usb_keyboard set_up
  at40 keyboard-slow-40mhz test_usb_keyboard rate_error=-0.015
  at40 keyboard-fast-40mhz test_usb_keyboard rate_error=0.015
  # The same program at full speed, 12 Mbit/s, which needs a 48 MHz clock.
  for side in slow exact fast; do echo "usb-full-$side USB_SPEED=full \$PYTHON tests/chip/run.py out/usb-full-$side test_usb side=$side"; done
  echo "usb-full-own USB_SPEED=full \$PYTHON tests/chip/run.py out/usb-full-own test_usb own_packet"
  chip two-engines test_two_engines
  chip engine-isolation test_engine_isolation
  # One 60 MHz clock serves both full-speed USB and Ethernet.
  at60() { echo "$1 USB_SPEED=full USB_CLOCK_HZ=60000000 ETH_CLOCK_HZ=60000000 \$PYTHON tests/chip/run.py out/$1 $2 '${3:--}'"; }
  at60 two-engines-60mhz test_two_engines
  at60 usb-full-slow-60mhz test_usb side=slow
  at60 usb-full-fast-60mhz test_usb side=fast
  at60 ethernet-receive-60mhz test_ethernet_duplex receives
  at60 ethernet-answer-60mhz test_ethernet_duplex answers
  at60 demo demo_live_swap
  at60 demo-network demo_network
  at60 showcase test_showcase
  at60 usb-full-poor-60mhz test_usb_stress
  echo 'usb-full-poor USB_SPEED=full $PYTHON tests/chip/run.py out/usb-full-poor test_usb_stress'
  at40 usb-poor-40mhz test_usb_stress -
  for name in poor_line close_frames both_talk_at_once; do
    chip ethernet-$name test_ethernet_stress $name
    at60 ethernet-$name-60mhz test_ethernet_stress $name
  done
  # Two whole chips side by side: reprogramming one channel must not change the other by one clock.
  echo 'swap-compare sh flow/live_swap_test.sh'
  echo 'wide-select WIDE_SELECT=1 $PYTHON tests/chip/run.py out/wide-select test_review3_random swap_during_bursts'
  chip review3-live test_review3_random live_channels
  chip review3-swap test_review3_random swap_during_bursts
  chip review3-late test_review3_random late_bytes
  at60 manchester-good-60mhz test_manchester_good
  chip live-halves test_live_halves
  chip ethernet-receive test_ethernet_duplex receives
  chip ethernet-answer test_ethernet_duplex answers
  chip swap-uart test_swap_under_load kind=uart
  chip swap-i2c test_swap_under_load kind=i2c
  chip swap-ethernet test_swap_under_load kind=ethernet
  chip swap-stop test_swap_under_load without_keep
  # Two of the 40 request times, with and without the guard. The whole sweep draws docs/unguarded-swap.svg.
  echo 'swap-unguarded SWAP_ONLY=2,30 $PYTHON tests/chip/run.py out/swap-unguarded demo_unguarded_swap'
  for mode in standard fast; do
    chip i2c-$mode test_i2c_speed name=$mode
    at60 i2c-$mode-60mhz test_i2c_speed name=$mode
    chip i2c-programs-$mode test_i2c_hold mode=$mode
    at60 i2c-programs-$mode-60mhz test_i2c_hold mode=$mode
  done
  chip i2c-slow-fall test_i2c_hold slow_clock_fall
  at60 i2c-slow-fall-60mhz test_i2c_hold slow_clock_fall
  # The I2C target program. The test chooses the 60 MHz clock itself.
  for speed in fast standard; do
    for part in transfers cut_short stretching swapped_beside_others; do chip i2c-target-$part-$speed test_i2c_target "$part.name=$speed"; done
  done
  for pin in 4 5; do for third in 0 1 2; do chip i2c-target-spikes-$pin-$third test_i2c_target "spikes.pin=$pin.third=$third"; done; done
  chip i2c-target-faults-1 test_i2c_target 'mistakes.*=(hold|address|no_stop|no_restart)'
  chip i2c-target-faults-2 test_i2c_target 'mistakes.*=(no_nack|no_ack|setup|overflow)'
  chip i2c-target-faults-3 test_i2c_target 'mistakes.*=(early_safe|falsestart|unfiltered)'
  for name in long_programs load_races review3_repros timed_waits bursts packets_gate ethernet spi_modes review_repros review2_repros random line_random older_programs nec_ir can onewire jtag swd ps2 mdio; do chip $name test_$name; done
  # The same programs from the 60 MHz clock that full-speed USB and Ethernet share.
  for name in can onewire ws2812 jtag swd ps2 mdio ethernet spi_modes older_programs; do at60 $name-60mhz test_$name; done
  at60 nec_ir-60mhz-both test_nec_ir both_directions
  at60 nec_ir-60mhz-wrong test_nec_ir mistakes_are_noticed
  at60 nec_ir-60mhz-cut test_nec_ir cut_off_frame
  for name in size=32 size=56 size=1472 only_what full_queue; do chip network-$name test_network $name; done
  at40 ws2812-40mhz test_ws2812 -
  echo 'ethernet-40mhz ETH_CLOCK_HZ=40000000 $PYTHON tests/chip/run.py out/ethernet-40mhz test_ethernet'
  chip link-serial-to-ethernet test_link serial_to
  chip link-ethernet-to-serial test_link ethernet_to
  for name in ping sizes_and at_once; do chip repeater-$name test_repeater $name; done
  chip status-pins test_status_pins
  for name in channel=0 channel=1 every_word odd_returns; do chip calls-$name test_calls $name; done
  for name in size=32 size=56 size=1472 check_carries only_what channel=0 channel=1 fault=check fault=address fault=length; do chip ping-alone-$name test_ping_alone $name; done
  for rate in 125 500; do
    chip can-node-arbitrates-$rate test_can_node arbitrates/rate=$rate
    for error in 0.005 -0.005; do chip can-node-sends-$rate-$error test_can_node sends/rate=$rate/error=$error\$; for company in False True; do
      chip can-node-receives-$rate-$error-$company test_can_node acknowledges/rate=$rate/error=$error/company=$company
    done; done
  done
  for name in only_what repeats_until guarded=True guarded=False; do chip can-node-$name test_can_node $name; done
  for error in 0.0 0.005 -0.005; do chip review5-rates-$error test_review5 "can_back.*error=$error\$"; done
  for name in can_unread can_errors can_remote rate=125.error=0.0.pair rate=125.error=0.005.pair rate=500.error=0.0.pair rate=500.error=0.005.pair limit_errors oversized repeater_survives can_frame link_restarts; do chip review5-$name test_review5 $name; done
  for fault in silent unchecked no_resync; do chip can-node-$fault test_can_node fault=$fault; done
  echo 'ps2-short-queues SHORT_QUEUES=1 $PYTHON tests/chip/run.py out/ps2-short-queues test_ps2 keyboard'
  # The four protocols drawn at random, docs/flexibility-trial.md.
  at60 tm1637-traffic test_tm1637 '(writes_and|every_key|absent|late_host|held|keys_before)'
  at60 tm1637-swap test_tm1637 live_swap
  at60 tm1637-faults test_tm1637 mistakes
  for name in console_reads console_survives console_swapped console_mistakes controller_answers controller_swapped controller_mistakes; do at60 n64-$name test_n64 $name; done
  for name in sends_and newest host_gone swaps_live mistakes repeating safe_before; do at60 dshot-$name test_dshot $name; done
  for name in replies silent swaps_live mistakes; do at60 dshot-bidir-$name test_dshot_bidir $name; done
  for name in repeats host_gone swaps_live mistakes; do at60 dshot-full-$name test_dshot_full $name; done
  for name in contract slowest damaged slower too_slow half_messages replaced mistakes; do at60 usbpd-$name test_usbpd $name; done
  for name in midi modbus; do chip uart-$name test_uart_family $name; done
  chip dmx-frames test_dmx sends_frames
  for fault in break mark stop; do chip dmx-fault-$fault test_dmx fault=$fault; done
  # LIN runs from 60 MHz. These use ten times its fastest bit rate to save time, and the last the real 20 kbit/s.
  chip lin-rules test_lin rules
  chip lin-receive-short test_lin 'length=[1-4]$'
  chip lin-receive-long test_lin 'length=[5-8]$'
  for name in lengths=short lengths=long ignores error=-0.02 error=0.02 sign=-1 sign=1 pause=0 pause=70 host_late collision \
    kind=foreign kind=receive kind=answer commander_sends commander_receives commander_swap; do
    chip lin-$name test_lin $name\$
  done
  echo 'lin-real-rate LIN_RATE=20000 $PYTHON tests/chip/run.py out/lin-real-rate test_lin one_of_each'
} | awk -v part="${PART:-1/1}" 'BEGIN { split(part, p, "/") } (NR - 1) % p[2] == p[1] - 1' | xargs -P "$JOBS" -d '\n' -I{} bash -c 'one "$1"' _ {}
if [ -f out/failed ]; then echo "FAILED: $(tr '\n' ' ' < out/failed)"; exit 1; fi
echo "PASS all${PART:+ of part $PART}"
