## ============================================================================
## nextp8 timing constraints
## ============================================================================
## The 50 MHz input clock (clock_50_i) is created by the clocking-wizard IP XDC,
## and Vivado derives every PLL output from it:
##
##   PLL1 (pll), VCO = 50 MHz * 26 = 1300 MHz
##     clk_out1  clk_sys   VCO/118 = 11.017 MHz
##     clk_out2  clk325    VCO/4   = 325 MHz     (only drives PLL2 CLKIN)
##     clk_out3  mclk      VCO/33  = 39.394 MHz
##   PLL2 (pl2), VCO = clk325 * 3 = 975 MHz
##     clk_out1  clk65     VCO/15  = 65 MHz      (pixel / audio DAC clock)
##     clk_out2  clk_tmds  VCO/3   = 325 MHz     (exactly 5 x clk65)
##     clk_out3  clk_video VCO/30  = 32.5 MHz    (exactly clk65 / 2)
##
## Fabric-divided clocks (toggle register -> BUFG). Every edge comes from a
## clk_sys edge, so these are synchronous to clk_sys and mclk.
## ============================================================================

## clk_pcm_16x: fractional-N toggle, 275078780 / 2^32 x clk_sys toggles per
## clk_sys cycle (~352.8 kHz). Each half period is 15 or 16 clk_sys cycles; the
## shorter one is used.
create_generated_clock -name clk_pcm_16x \
    -source [get_pins nextp8_inst/clk_pcm_16x_div_reg/C] -divide_by 30 \
    [get_pins nextp8_inst/clk_pcm_16x_div_reg/Q]

## clk_pcm: toggles every 4 pcm_8x_ce steps, i.e. every 8 clk_pcm_16x cycles
## (clk_pcm_16x / 16, ~22.05 kHz)
create_generated_clock -name clk_pcm \
    -source [get_pins nextp8_inst/clk_pcm_div_reg/C] -divide_by 16 \
    [get_pins nextp8_inst/clk_pcm_div_reg/Q]

## joy_clock: toggles every 65536 clk_sys cycles (clk_sys / 131072, ~84 Hz)
create_generated_clock -name joy_clock \
    -source [get_pins nextp8_inst/joy_clk_toggle_reg/C] -divide_by 131072 \
    [get_pins nextp8_inst/joy_clk_toggle_reg/Q]

## ----------------------------------------------------------------------------
## Clock domain crossings
## ----------------------------------------------------------------------------
## Synchronous (timed normally):
##   clk65 / clk_tmds / clk_video  exact 2:10:1, same PLL, phase 0
## Synchronizers with a bounded data path (see below):
##   clk_sys <-> mclk          same PLL, but the RTL does not rely on any ratio between them
## Asynchronous (crossings go through synchronizers in RTL):
##   PLL1 <-> PLL2             related on paper (PLL2 is fed from PLL1), but the periods have
##                             no usable common edge (mclk/clk_video edges can be 0.77 ns apart)
##   clk_pcm_16x / clk_pcm     audio clock family: synchronous to each other (exactly 16:1),
##                             asynchronous to everything else by design. That they are
##                             currently divided down from clk_sys is an implementation
##                             detail the RTL must not rely on.
##   joy_clock                 period too long for Vivado to expand against other clocks
set_clock_groups -asynchronous \
    -group [get_clocks -of_objects [get_pins {nextp8_inst/pll/clk_out1 nextp8_inst/pll/clk_out3}]] \
    -group [get_clocks {clk_pcm_16x clk_pcm}] \
    -group [get_clocks joy_clk_en_buf] \
    -group [get_clocks -include_generated_clocks -of_objects [get_pins {nextp8_inst/pl2/clk_out1 nextp8_inst/pl2/clk_out2 nextp8_inst/pl2/clk_out3}]]

## clk_sys <-> mclk: every crossing is a 2-flop synchronizer (_d/_q registers) carrying a
## level or toggle, or a multi-bit value that is quasi-static, written before the strobe
## that announces it, or two-sample filtered; the asynchronous reset is synchronized too.
## None relies on the ratio or phase of the two clocks, so mclk can be any PLL1 output
## frequency. The paths are not timed against clock edges; their data path is bounded to
## one mclk period instead, so a multi-bit value always settles well within the extra
## synchronizer cycle of the strobe that follows it.
set xing_clk_sys [get_clocks -of_objects [get_pins nextp8_inst/pll/clk_out1]]
set xing_mclk    [get_clocks -of_objects [get_pins nextp8_inst/pll/clk_out3]]
set xing_T       [get_property PERIOD $xing_mclk]
set_max_delay -datapath_only -from $xing_mclk    -to $xing_clk_sys $xing_T
set_max_delay -datapath_only -from $xing_clk_sys -to $xing_mclk    $xing_T

## ----------------------------------------------------------------------------
## External SRAM (IS61WV204816BLL-10) on mclk
## ----------------------------------------------------------------------------
## Bus cycles (see nextp8_top.v), T = mclk period, P0 = rising edge that starts the access:
##   reads:        2 cycles; OE# low for the 2nd cycle (from P0 + T); data captured by the
##                 falling-edge sram_rdata register at P0 + 1.5T
##   SRAM writes:  2 cycles; WE# low in the low phase of the 2nd cycle (P0 + 1.5T .. P0 + 2T)
## For CPU accesses, address/CS#/LB#/UB#/data-out are combinational from the TG68K (worst case
## ~20-25 ns clock-to-pad); for audio DMA reads they come from registers. WE#/OE# come from
## ODDRs driven by registered decisions, so their edges are a short, fixed delay after mclk.
## All budgets below are derived from the mclk period, so they track changes to the PLL.
##
## Reference: the SRAM is asynchronous, so only the times of the pin edges relative to each
## other (and to the sram_rdata capture) matter. Every constraint below is written relative to
## the same point: the mclk edge as seen at the clock_50_i pin, i.e. including the clock's
## source latency through the PLL. set_max_delay/set_min_delay from mclk to a port, and
## set_input_delay -source_latency_included, use this reference. (A plain set_output_delay or
## set_input_delay on mclk is instead relative to the PLL output, which with PLL compensation is
## 1.7-4.7 ns earlier depending on the corner; mixing the two hid a read timing failure.)
##
## Address/CS#/LB#/UB# must be valid at the pins by P0 + sram_pin_valid.
## Read data is valid at the pins by the later of
##   address: P0 + sram_pin_valid + board + tAA + board
##   OE#:     P0 + T + sram_we_max + board + tDOE + board
## and must reach sram_rdata by P0 + 1.5T (checked by the input delay below, using the routed
## pin -> register delay and the capture clock delay; sram_in_budget is only used to share the
## address -> data budget between the output and input paths). The OE# path does not depend on
## the address timing, so it sets the upper limit on mclk: T/2 >= sram_we_max + 2*board + tDOE
## + (pins -> sram_rdata - capture clock delay), about 12.7 ns in the slow corner, so
## mclk <= VCO/33 (39.4 MHz, ~30 ps slack on the routed design).
## Writes: tSA/tAW/tPWB are met with a large margin (WE# falls at P0 + 1.5T + sram_we_min).
## Write data must be valid at the pins tSD before WE# rises (P0 + 2T + sram_we_min).
## tHA/tHD = 0: TG68K-driven address/data/byte enables must not change before WE# rises
## (<= sram_we_max after the edge that ends the write).
## tPWE1: WE# is low for one mclk low phase (T/2 >= 8 ns needs mclk <= 62.5 MHz).
set sram_clk [get_clocks -of_objects [get_pins nextp8_inst/pll/clk_out3]]
set sram_T [get_property PERIOD $sram_clk]
set sram_addr [get_ports {ram_addr_o[*] ram_cs_n_o ram_lb_n_o ram_ub_n_o}]
set sram_data [get_ports {ram_data_io[*]}]
set sram_ddr  [get_ports {ram_we_n_o ram_oe_n_o}]
set sram_tAA   10.0
set sram_tDOE   6.0
set sram_tSD    6.0
set sram_board  0.5
## Budget for ram_data_io pins -> sram_rdata (IBUF + route + setup - capture clock delay)
set sram_in_budget 5.0
## WE#/OE# (ODDR) clock-to-pad window. These are FPGA-side limits, not SRAM parameters: the
## ODDR sits in the pad's OLOGIC and drives the OBUF directly, so the delay hardly depends on
## placement (~1.5 ns in the slow corner; the fast corner is shorter). sram_we_max is enforced by
## the set_max_delay below, so a build that exceeds it fails timing rather than misreading the
## SRAM. It is kept tight because the OE# -> data -> sram_rdata half-cycle path limits mclk.
set sram_we_min 0.5
set sram_we_max 1.9
set sram_pin_valid  [expr {1.5*$sram_T - $sram_tAA - 2*$sram_board - $sram_in_budget}]
set sram_data_valid [expr {2.0*$sram_T + $sram_we_min - $sram_tSD}]
set sram_rd_addr    [expr {$sram_pin_valid + $sram_tAA + 2*$sram_board}]
set sram_rd_oe      [expr {$sram_T + $sram_we_max + $sram_tDOE + 2*$sram_board}]

## Outputs: setup (address/control valid by sram_pin_valid, write data by sram_data_valid,
## both after the launching edge P0)
set_max_delay $sram_pin_valid  -from $sram_clk -to $sram_addr
set_max_delay $sram_data_valid -from $sram_clk -to $sram_data
## Outputs: tHA/tHD = 0 -> address/data/byte enables must not change before WE# rises
set_min_delay $sram_we_max -from $sram_clk -to [get_ports {ram_addr_o[*] ram_cs_n_o ram_lb_n_o ram_ub_n_o ram_data_io[*]}]
## WE#/OE# (ODDRs): each edge at the pin between sram_we_min and sram_we_max after the mclk
## edge that launches it
set_max_delay $sram_we_max -from $sram_clk -to $sram_ddr
set_min_delay $sram_we_min -from $sram_clk -to $sram_ddr
## The tHA hold check only matters for the TG68K-driven paths that change at the end of a
## write. The register-driven paths to these pins (dma_grant_q, dma_wait, sram_drive_en,
## p8audio_dma_addr_latched) never change on the edge that ends an SRAM write, so exclude them
## from the output hold check.
set_false_path -hold -from [get_cells -hier -filter {IS_SEQUENTIAL && NAME !~ "nextp8_inst/tg68k/*"}] -to [get_ports {ram_addr_o[*] ram_cs_n_o ram_lb_n_o ram_ub_n_o ram_data_io[*]}]

## Read data (CPU and audio DMA): launched at the rising edge of the first read cycle, valid at
## the pins by the later of the address and OE# times above, captured by the falling-edge
## sram_rdata register in the second cycle (1.5T)
set_input_delay -clock $sram_clk -source_latency_included -max [expr {max($sram_rd_addr, $sram_rd_oe)}] $sram_data
set_input_delay -clock $sram_clk -source_latency_included -min 0.0 $sram_data
## All inputs to sram_rdata (pins, and the byte-lane select from TG68K/DMA signals, which
## synthesis may map to the register's R/CE pins) are held for both cycles of a read and only
## the second-cycle sample is used.
set_multicycle_path -setup 2 -to [get_cells {nextp8_inst/sram_rdata_reg[*]}]
set_multicycle_path -hold  1 -to [get_cells {nextp8_inst/sram_rdata_reg[*]}]

## ----------------------------------------------------------------------------
## VGA: ADV7125 video DAC, clocked by vgaclk_o (= clk65 forwarded through the fabric)
## ----------------------------------------------------------------------------
## RGB/sync are launched by clk65 registers and captured by the DAC on the rising edge of
## vgaclk_o. ADV7125 datasheet: data/control setup t6 = 0.2 ns, hold t7 = 1.5 ns.
create_generated_clock -name vga_clk -source [get_pins nextp8_inst/pl2/clk_out1] -divide_by 1 [get_ports vgaclk_o]
set_output_delay -clock vga_clk -max  0.2 [get_ports {rgb_r_o[*] rgb_g_o[*] rgb_b_o[*] hsync_o vsync_o}]
set_output_delay -clock vga_clk -min -1.5 [get_ports {rgb_r_o[*] rgb_g_o[*] rgb_b_o[*] hsync_o vsync_o}]

## ----------------------------------------------------------------------------
## Outputs with no external capture clock
## ----------------------------------------------------------------------------
## HDMI: every lane (clock lane included) is ODDR -> OBUFDS -> pad, a fixed dedicated path,
## so the lanes are matched by construction and the sink recovers data from the TMDS clock.
## vgaclkn_o clocks the 74ALVC574 for the low colour bits, which nextp8 does not drive.
## audioext_*: delta-sigma DAC bitstreams into an RC filter.
set_false_path -to [get_ports {hdmi_p_o[*] hdmi_n_o[*] vgaclkn_o audioext_l_o audioext_r_o}]

## ----------------------------------------------------------------------------
## Asynchronous / slow I/O
## ----------------------------------------------------------------------------
## Inputs are sampled by synchronizers (or slow protocol state machines) and outputs come
## from registers. The protocols have at least one clk_sys period (90 ns) of margin around
## every edge, which dwarfs any pad or board delay:
##   reset button, joystick, keyboard matrix, PS/2, I2C (RTC), ESP UART, accelerator GPIO,
##   SD card SPI (SCLK >= 2 clk_sys cycles; MISO sampled >= 1 clk_sys cycle after SCLK).
set_false_path -from [get_ports {btn_reset_n_i joyp*_i keyb_col_i[*] esp_rx_i sd_miso_i \
                                 ps2_*_io i2c_*_io accel_io[*]}]
set_false_path -to   [get_ports {joysel_o keyb_row_o[*] esp_tx_o sd_cs0_n_o sd_cs1_n_o \
                                 sd_sclk_o sd_mosi_o ps2_*_io i2c_*_io accel_io[*]}]

## ----------------------------------------------------------------------------
## Known-safe clock domain crossings (CDC waivers)
## ----------------------------------------------------------------------------
## The asynchronous clock groups above leave these paths untimed. Each one has been
## checked by hand; the waivers stop report_cdc listing them, so that any new crossing
## stands out.

## Audio SFX load handshake (mclk -> clk_pcm_16x). The SFX header, request and note data
## are written on the mclk side, then load_done is toggled through a synchronizer. The
## clk_pcm_16x side only uses the data (or decodes is_waveform_inst from it) while
## handling the synchronized load_done strobe, by which time it has been stable for
## several clk_pcm_16x cycles.
create_waiver -type CDC -id {CDC-1} -user nextp8 \
    -from [get_pins -of [get_cells -hier -filter {NAME =~ nextp8_inst/p8audio_inst/core_mux_inst/* && (NAME =~ *_sys_8x_reg* || NAME =~ *_req_8x_reg* || NAME =~ *sfx_notes_reg*)}] -filter {IS_CLOCK}] \
    -to   [get_pins -of [get_cells -hier -filter {NAME =~ nextp8_inst/p8audio_inst/core_mux_inst/* && IS_SEQUENTIAL && (NAME =~ *_8x_reg* || NAME =~ *pcm_state_reg* || NAME =~ *stat_sfx_index_reg*)}] -filter {DIRECTION == IN && !IS_CLOCK}] \
    -description {Load handshake: data stable, consumed only on the synchronized load_done strobe}
create_waiver -type CDC -id {CDC-15} -user nextp8 \
    -from [get_pins -of [get_cells -hier -filter {NAME =~ nextp8_inst/p8audio_inst/core_mux_inst/* && (NAME =~ *_sys_8x_reg* || NAME =~ *_req_8x_reg* || NAME =~ *sfx_notes_reg*)}] -filter {IS_CLOCK}] \
    -to   [get_pins -of [get_cells -hier -filter {NAME =~ nextp8_inst/p8audio_inst/core_mux_inst/* && IS_SEQUENTIAL && (NAME =~ *_8x_reg* || NAME =~ *pcm_state_reg* || NAME =~ *stat_sfx_index_reg*)}] -filter {DIRECTION == IN && !IS_CLOCK}] \
    -description {Load handshake: data stable, consumed only on the synchronized load_done strobe}

## Custom instrument load (clk_pcm_16x -> mclk): the wave ID is held until the request
## toggle has passed through its synchronizer and been acted on.
create_waiver -type CDC -id {CDC-17} -user nextp8 \
    -from [get_pins -of [get_cells -hier -filter {NAME =~ nextp8_inst/p8audio_inst/core_mux_inst/custom_load_wave_pcm_reg*}] -filter {IS_CLOCK}] \
    -to   [get_pins -of [get_cells -hier -filter {NAME =~ nextp8_inst/p8audio_inst/core_mux_inst/sfx_index_req_8x_reg*}] -filter {DIRECTION == IN && !IS_CLOCK}] \
    -description {Wave ID held stable; consumed only on the synchronized custom_load toggle}

## Multi-bit values through 2-flop synchronizers (ASYNC_REG):
##   independent bits:  toggles (load_done, custom_load), voice busy/done/pass_done/looping
##                      flags, joystick js0/js1, hwfx_5f40 bit flags
##   filtered:          da_address, v_stat_*, music_fade_* (a value is used only once it has
##                      been seen on two consecutive destination cycles)
##   quasi-static CPU settings: palettes, hc_bitfield, screen_transform/high_color_mode
##                      (applied at frame start), da_period
create_waiver -type CDC -id {CDC-6} -user nextp8 \
    -to [get_pins -of [get_cells -hier -filter {NAME =~ nextp8_inst/p8audio_inst/core_mux_inst/load_done_toggle_pcm_reg* ||
                                  NAME =~ nextp8_inst/p8audio_inst/core_mux_inst/custom_load_toggle_sys_reg* ||
                                  NAME =~ nextp8_inst/p8audio_inst/core_mux_inst/hwfx_5f4*_pcm_reg* ||
                                  NAME =~ nextp8_inst/p8audio_inst/voice_*_sys_d_reg* ||
                                  NAME =~ nextp8_inst/p8audio_inst/v_stat_*_sys_d_reg* ||
                                  NAME =~ nextp8_inst/p8audio_inst/music_fade_*_d_reg* ||
                                  NAME =~ nextp8_inst/js?_d_reg* ||
                                  NAME =~ nextp8_inst/da_address_mclk_d_reg* ||
                                  NAME =~ nextp8_inst/da_period_65_d_reg* ||
                                  NAME =~ nextp8_inst/screen_transform_video_d_reg* ||
                                  NAME =~ nextp8_inst/high_color_mode_video_d_reg* ||
                                  NAME =~ nextp8_inst/p8video/*palette*_video_reg* ||
                                  NAME =~ nextp8_inst/p8video/hc_bf?_video_reg*}] -filter {REF_PIN_NAME == D}] \
    -description {Multi-bit synchronizer: independent bits, two-sample filtered, or quasi-static}

## Inputs sampled by the protocol rather than a synchronizer:
##   keyb_col_i  captured into mkeyb/matrix, which is only read >= 800 clk_sys cycles later
##   sd_miso_i   sampled by the SPI master half an SCLK period after the card drives it
##   joyp*_i     sampled by joy_clock; js0/js1 then pass through a 2-flop synchronizer
create_waiver -type CDC -id {CDC-1} -user nextp8 \
    -from [get_ports {keyb_col_i[*] sd_miso_i joyp*_i}] \
    -description {Input sampled at a protocol-defined time; settles long before use}

## Clock divider toggle registers: Q is the generated clock source and also feeds back to D.
create_waiver -type CDC -id {CDC-1} -user nextp8 \
    -from [get_pins {nextp8_inst/clk_pcm_16x_div_reg/Q nextp8_inst/joy_clk_toggle_reg/Q}] \
    -to   [get_pins {nextp8_inst/clk_pcm_16x_div_reg/D nextp8_inst/joy_clk_toggle_reg/D}] \
    -description {Divider register feeding itself; the clock source pin is not a crossing}
