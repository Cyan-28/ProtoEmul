# Timing constraints for pe_uart_echo_top on an Arria 10 candidate device.
#
# STATUS: PROVISIONAL. The board is not identified. There are no pin locations,
# no measured I/O voltage standard, and no confirmed oscillator frequency. This
# constrains internal logic and states its I/O assumptions explicitly; it is NOT
# a board timing contract and must be replaced once the board profile exists.

# ---------------------------------------------------------------------------
# Clock. 50 MHz matches the default CLOCK_HZ parameter of the echo top. The real
# oscillator pin and frequency are unconfirmed.
# ---------------------------------------------------------------------------
create_clock -name clk -period 20.000 [get_ports {clk_i}]
derive_clock_uncertainty

# ---------------------------------------------------------------------------
# Asynchronous UART inputs are resynchronized by pe_input_sync.
#
# The exception is NARROW BY DESIGN: it targets only the FIRST synchronizer
# stage. A blanket "-to [all_registers]" would hide real timing on every
# downstream path. An earlier revision of this flow did exactly that and it is
# recorded as a defect, not a style preference.
# ---------------------------------------------------------------------------
set_false_path -from [get_ports {uart_rx_i[*]}] \
               -to   [get_registers {*input_path|meta_q*}]

# ---------------------------------------------------------------------------
# Asynchronous reset requests are synchronized by pe_reset_release. Constrain
# only the request-to-first-stage hop. Recovery and removal on the SYNCHRONIZED
# release stay analysed rather than excluded, which is where the reported
# recovery and removal slacks come from.
#
# NOTE: this pattern names the reset-release hierarchy rather than a single
# register. The actual matched endpoints must be read back from the STA report
# (Ignored Constraints / exception coverage) and recorded, not assumed.
# ---------------------------------------------------------------------------
set_false_path -from [get_ports {reset_n_i}] \
               -to   [get_registers {*reset_release*|*}]
set_false_path -from [get_ports {channel_reset_n_i[*]}] \
               -to   [get_registers {*reset_release*|*}]

# ---------------------------------------------------------------------------
# Output ports.
#
# An earlier revision left every output UNCONSTRAINED, so the UART TX pins and
# the status outputs were silently unanalysed while the report still showed
# healthy internal slack. Placeholder output delays are applied here so those
# paths are ANALYSED with a stated assumption instead of skipped.
#
# The numbers are deliberately conservative placeholders, not board data. UART
# TX at 115200 baud has a bit time of roughly 8.7 us, so output timing is not
# remotely critical; the point is that the paths are covered, not that these
# values are correct. Replace with real board figures when available.
# ---------------------------------------------------------------------------
set_output_delay -clock clk -max 2.000 [get_ports {uart_tx_o[*]}]
set_output_delay -clock clk -min -1.000 [get_ports {uart_tx_o[*]}]
set_output_delay -clock clk -max 2.000 [get_ports {ready_o[*] activity_o[*] error_o[*]}]
set_output_delay -clock clk -min -1.000 [get_ports {ready_o[*] activity_o[*] error_o[*]}]
