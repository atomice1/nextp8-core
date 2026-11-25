//
// nextp8 core for the ZX Spectrum Next
//
// Copyright (C) 2025-2026 Chris January
// Derived from the Sinclair QL for the ZX Spectrum Next - KS2
// Copyright (c) 2024 Theodoulos Liontakis (Leon)
// Copyright (c) 2020 Victor Trucco
// original MiST Port of Sinclair QL
// Copyright (c) 2015 Till Harbaum <till@harbaum.org>
//
// This source file is free software: you can redistribute it and/or modify
// it under the terms of the GNU General Public License as published
// by the Free Software Foundation, either version 3 of the License, or
// (at your option) any later version.
//
// This source file is distributed in the hope that it will be useful,
// but WITHOUT ANY WARRANTY; without even the implied warranty of
// MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
// GNU General Public License for more details.
//
// You should have received a copy of the GNU General Public License
// along with this program.  If not, see <http://www.gnu.org/licenses/>.
//

`timescale 1ns / 1ps  // explicit: SRAM_PIN_DLY (simulation-only pin delay) is in ns
`default_nettype none

 module nextp8 #(
    parameter SIM = 0  // Set to 1 in simulation to reduce delays
)
(
    // Clocks
    input  wire clock_50_i,

    //SRAM (IS61WV204816BLL-10BLI)
    output wire [20:0] ram_addr_o,
    inout  wire [15:0] ram_data_io,
    output wire        ram_lb_n_o,
    output wire        ram_ub_n_o,
    output wire        ram_oe_n_o,
    output wire        ram_we_n_o,
    output wire        ram_cs_n_o,
    // output wire [ 3:0] ram_ce_n_o,

    // PS2
    inout wire ps2_clk_io,
    inout wire ps2_data_io,
    inout wire ps2_pin6_io,
    inout wire ps2_pin2_io,

    // SD Card
    output wire sd_cs0_n_o,
    output wire sd_cs1_n_o,
    output wire sd_sclk_o,
    output wire sd_mosi_o,
    input  wire sd_miso_i,

    // Joystick
    input  wire joyp1_i,
    input  wire joyp2_i,
    input  wire joyp3_i,
    input  wire joyp4_i,
    input  wire joyp6_i,
    output wire joyp7_o,
    input  wire joyp9_i,
    output wire joysel_o,

    // Audio
    output wire audioext_l_o,
    output wire audioext_r_o,

    // K7
    input  wire ear_port_i,

    // Buttons
    input  wire btn_divmmc_n_i,
    input  wire btn_multiface_n_i,
    input  wire btn_reset_n_i,

    // Matrix keyboard
    output wire [7:0] keyb_row_o,   // Keyboard row outputs (to keyboard matrix)
    input  wire [6:0] keyb_col_i,   // Keyboard column inputs (from keyboard matrix)

    // I2C (RTC and HDMI)
    inout  wire i2c_scl_io,
    inout  wire i2c_sda_io,

    // VGA
    output wire [3:0] rgb_r_o,
    output wire [3:0] rgb_g_o,
    output wire [3:0] rgb_b_o,
    output wire hsync_o,
    output wire vsync_o,
    output wire vgaclk_o,
    output wire vgaclkn_o,
    //output wire csync_o,

    // HDMI
    output wire [3:0] hdmi_p_o,
    output wire [3:0] hdmi_n_o,

    // ESP
    input  wire esp_rx_i,
    output wire esp_tx_o,

    // Pi UART (via GPIO pins 14/15)
    input  wire pi_uart_rx_i,
    output wire pi_uart_tx_o,

    // XADC Analog to Digital Conversion

    input wire XADC_VP,
    input wire  XADC_VN,

    input wire  XADC_15P,
    input wire  XADC_15N,

    input wire  XADC_7P,
    input wire  XADC_7N,

    // Postcode output
    output wire [5:0] postcode_o
);


//-------------- parameters --------------------

parameter API_VERSION = 8'h00;
parameter MAJOR_VERSION = 8'h00;
parameter MINOR_VERSION = 8'h09;
parameter PATCH_VERSION = 8'h00;
parameter VERSION = {API_VERSION, MAJOR_VERSION, MINOR_VERSION, PATCH_VERSION};

// MMIO register addresses
localparam [7:0] ADDR_PARAMS                   = 8'h01;
localparam [7:0] ADDR_POST_CODE                = 8'h03;
localparam [7:0] ADDR_BUILD_TIMESTAMP_HI       = 8'h04;
localparam [7:0] ADDR_BUILD_TIMESTAMP_LO       = 8'h06;
localparam [7:0] ADDR_HW_VERSION_HI            = 8'h08;
localparam [7:0] ADDR_HW_VERSION_LO            = 8'h0A;
localparam [7:0] ADDR_DEBUG_REG_HI             = 8'h0C;
localparam [7:0] ADDR_DEBUG_REG_LO             = 8'h0E;
localparam [7:0] ADDR_RESET_TYPE               = 8'h11;
localparam [7:0] ADDR_RESET_REQ                = 8'h11;
localparam [7:0] ADDR_VBLANK_INTR_CTRL         = 8'h13;
localparam [7:0] ADDR_UTIMER_1MHZ              = 8'h14;
localparam [7:0] ADDR_UTIMER_1MHZ_6348         = 8'h14;
localparam [7:0] ADDR_UTIMER_1MHZ_4732         = 8'h16;
localparam [7:0] ADDR_UTIMER_1MHZ_3116         = 8'h18;
localparam [7:0] ADDR_UTIMER_1MHZ_1500         = 8'h1A;
localparam [7:0] ADDR_VFRONT                   = 8'h1D;
localparam [7:0] ADDR_VFRONTREQ                = 8'h1D;
localparam [7:0] ADDR_OVERLAY_CONTROL          = 8'h1F;
localparam [7:0] ADDR_SDSPI_WRITE_ENABLE       = 8'h21;
localparam [7:0] ADDR_SDSPI_DIVIDER            = 8'h23;
localparam [7:0] ADDR_SDSPI_DATA_IN            = 8'h25;
localparam [7:0] ADDR_SDSPI_DATA_OUT           = 8'h27;
localparam [7:0] ADDR_SDSPI_READY              = 8'h29;
localparam [7:0] ADDR_SDSPI_CHIP_SELECT        = 8'h2B;
localparam [7:0] ADDR_UART_CTRL                = 8'h31;
localparam [7:0] ADDR_UART_DATA                = 8'h33;
localparam [7:0] ADDR_UART_BAUD_DIV            = 8'h34;
localparam [7:0] ADDR_ESP_CTRL                 = 8'h37;
localparam [7:0] ADDR_ESP_DATA                 = 8'h39;
localparam [7:0] ADDR_ESP_BAUD_DIV             = 8'h3A;
localparam [7:0] ADDR_I2C_DATA                 = 8'h3D;
localparam [7:0] ADDR_I2C_CTRL                 = 8'h3F;
localparam [7:0] ADDR_I2C_STATUS               = 8'h3F;
localparam [7:0] ADDR_DA_CONTROL               = 8'h40;
localparam [7:0] ADDR_DA_PERIOD                = 8'h42;
localparam [7:0] ADDR_JOYSTICK0                = 8'h49;
localparam [7:0] ADDR_JOYSTICK1                = 8'h4B;
localparam [7:0] ADDR_JOYSTICK0_LATCHED        = 8'h4D;
localparam [7:0] ADDR_JOYSTICK1_LATCHED        = 8'h4F;
localparam [7:0] ADDR_MOUSE_X                  = 8'h50;
localparam [7:0] ADDR_MOUSE_Y                  = 8'h52;
localparam [7:0] ADDR_MOUSE_Z                  = 8'h54;
localparam [7:0] ADDR_MOUSE_BUTTONS            = 8'h57;
localparam [7:0] ADDR_MOUSE_BUTTONS_LATCHED    = 8'h59;
localparam [7:0] ADDR_KEYBOARD_MATRIX          = 8'h60;
localparam [7:0] ADDR_KEYBOARD_MATRIX_LATCHED  = 8'h80;
localparam [7:0] ADDR_SCREEN_TRANSFORM         = 8'hA1;
localparam [7:0] ADDR_HIGH_COLOR_MODE          = 8'hA3;
localparam [7:0] ADDR_KEY_EVENT_QUEUE_HI       = 8'hA8;
localparam [7:0] ADDR_KEY_EVENT_QUEUE_LO       = 8'hAa;
localparam [7:0] ADDR_PS2_LED_STATUS           = 8'hAD;
localparam [7:0] ADDR_VOLUME_CONTROL           = 8'hB1;
localparam [7:0] ADDR_ROM_OVERLAY_CONTROL      = 8'hB3;

reg [15:0] params = 16'd0;
reg [5:0] post_code_cpu = 6'd3;

// -------------------------------------------------------------------------
// -------------------------- clock generation -----------------------------
// -------------------------------------------------------------------------

wire pll1_locked, pll_hdmi_locked, clk_sys, clk325, clk_tmds, clk65, mclk, clk_video;

pll pll
(
    .clk_in1   ( clock_50_i ),
    .clk_out1  ( clk_sys ),    // 11 MHz
    .clk_out2  ( clk325 ),     // 325 MHz (VCO input for PLL2)
    .clk_out3  ( mclk ),       // 39.4 MHz
    .locked    ( pll1_locked )
);

// pl2 is cascaded from PLL1's clk325, which is not stable until PLL1 locks,
// so hold pl2 in reset until then (and again if PLL1 ever loses lock).
pll_hdmi pl2
(
    .clk_in1   ( clk325 ),     // 325 MHz input (VCO = 975 MHz)
    .reset     ( !pll1_locked ),
    .clk_out1  ( clk65 ),      // 65.0 MHz pixel clock (VCO/15)
    .clk_out2  ( clk_tmds ),   // 325.0 MHz TMDS clock (VCO/3, exactly 5x clk65)
    .clk_out3  ( clk_video ),  // 32.5 MHz video timing clock (VCO/30, exactly clk65/2)
    .locked    ( pll_hdmi_locked )
);

// Both PLLs must be locked: this gates the system reset (and so the clk65 and
// clk_video reset synchronizers), the mclk bus and the "PLL not locked" post code.
wire pll_locked = pll1_locked && pll_hdmi_locked;


// ---------------------------------------------------------------------------------
// -------------------------------------- reset ------------------------------------
// ---------------------------------------------------------------------------------

localparam RESET_TYPE_POWER_ON = 2'b00;  // Power-on reset
localparam RESET_TYPE_BUTTON   = 2'b01;  // Physical reset button
localparam RESET_TYPE_SW       = 2'b10;  // Software-triggered reset

// Reset tyoe signals (clk_sys domain)
reg [1:0] reset_type_sys = RESET_TYPE_POWER_ON;
reg power_on_flag = 1'b1;

// Reset control signal (mclk domain)
reg reset_request_toggle_mclk;

// Reset synchronizer for mclk domain (async reset from clk_sys)
(* ASYNC_REG = "TRUE" *) reg reset_mclk_d = 1'b1, reset_mclk_q = 1'b1;

// CPU shutdown flag (mclk domain) - set when 0xff written to RESET_REQ
reg cpu_shutdown;

// Reset type signals (mclk domain)
(* ASYNC_REG = "TRUE" *) reg [1:0] reset_type_mclk_d;
(* ASYNC_REG = "TRUE" *) reg [1:0] reset_type_mclk_q;

// Toggle CDC synchronizers - clk_sys domain
(* ASYNC_REG = "TRUE" *) reg reset_request_toggle_d;
(* ASYNC_REG = "TRUE" *) reg reset_request_toggle_q;
reg reset_request_toggle_prev;
wire reset_request_edge = (reset_request_toggle_q != reset_request_toggle_prev);

reg reset_reg = 1'b1;

// PLL locked CDC synchronizer - clk_sys domain
// Sample pll_locked (from PLL IP, async) on clk_sys edge
(* ASYNC_REG = "TRUE" *) reg pll_locked_d = 1'b0, pll_locked_q = 1'b0;
always @(posedge clk_sys) begin
    pll_locked_d <= pll_locked;
    pll_locked_q <= pll_locked_d;
end

always @(posedge clk_sys) begin
    if (reset_reg) begin
        reset_request_toggle_d <= 1'b0;
        reset_request_toggle_q <= 1'b0;
        reset_request_toggle_prev <= 1'b0;
    end else begin
        reset_request_toggle_d <= reset_request_toggle_mclk;
        reset_request_toggle_q <= reset_request_toggle_d;
        reset_request_toggle_prev <= reset_request_toggle_q;
    end
end

// Reset type CDC synchronizer (clk_sys -> mclk). reset_type_sys only changes while
// the system is in reset, so it is stable by the time the CPU can read it.
always @(posedge mclk) begin
    if (reset_mclk_q) begin
        reset_type_mclk_d <= RESET_TYPE_POWER_ON;
        reset_type_mclk_q <= RESET_TYPE_POWER_ON;
    end else begin
        reset_type_mclk_d <= reset_type_sys;
        reset_type_mclk_q <= reset_type_mclk_d;
    end
end

// -------------------------------------- reset ------------------------------------
// Button debounce logic: require button to be stable for ~12ms at 11MHz (2^17 cycles)
parameter DEBOUNCE_CNT = 17'd131071;  // ~11.9ms at 11MHz
reg [16:0] debounce_cnt = 17'd0;
(* ASYNC_REG = "TRUE" *) reg btn_reset_n_d = 1'b1;
(* ASYNC_REG = "TRUE" *) reg btn_reset_n_q = 1'b1;

always @(posedge clk_sys) begin
    btn_reset_n_d <= btn_reset_n_i;
    btn_reset_n_q <= btn_reset_n_d;
end

reg btn_reset_n_stable = 1'b1;

always @(posedge clk_sys) begin
    if (btn_reset_n_q != btn_reset_n_stable) begin
        if (debounce_cnt >= DEBOUNCE_CNT - 1) begin
            btn_reset_n_stable <= btn_reset_n_q;
            debounce_cnt <= 17'd0;
        end else begin
            debounce_cnt <= debounce_cnt + 1'b1;
        end
    end else begin
        debounce_cnt <= 17'd0;
    end
end

// -------------------------------- hard reset ---------------------------------
// The reset button performs a hard reset: the FPGA is reconfigured from flash
// via ICAPE2 (IPROG), booting the ZX Next core at position 1 (as zxnext_top
// does for a hard reset). While the button is held the whole design is held in
// reset; when it is released reconfiguration starts and the design is kept in
// reset (all except flashboot_256) until the FPGA reconfigures.
reg btn_reset_n_stable_prev = 1'b1;
reg flashboot_start = 1'b0;

always @(posedge clk_sys) begin
    btn_reset_n_stable_prev <= btn_reset_n_stable;
    if (!flashboot_start && btn_reset_n_stable && !btn_reset_n_stable_prev)
        flashboot_start <= 1'b1;
end

flashboot_256 fpga_config (
    .i_CLK    (clk_sys),            // ICAPE2 clock must be < 20 MHz
    .i_reset  (!pll_locked_q),
    .i_start  (flashboot_start),
    .i_coreid (4'd1)                // ZX Next core at position 1
);

// Reset generation logic
//parameter RESET_CNT = 15'h7FFE;
parameter RESET_CNT = 15'h7f;
reg [14:0] reset_cnt = RESET_CNT;

always @(posedge clk_sys) begin
    if (!btn_reset_n_stable || flashboot_start || reset_request_edge || power_on_flag) begin
        reset_cnt <= RESET_CNT;
        reset_reg <= 1'b1;

        if (power_on_flag) begin
            reset_type_sys <= RESET_TYPE_POWER_ON;
            power_on_flag <= 1'b0;
        end else if (!btn_reset_n_stable) begin
            reset_type_sys <= RESET_TYPE_BUTTON;
        end else if (reset_request_edge) begin
            reset_type_sys <= RESET_TYPE_SW;
        end
    end else if(!pll_locked_q) begin
        reset_cnt <= RESET_CNT;
        reset_reg <= 1'b1;
    end else if(reset_cnt != 15'h0) begin
        reset_cnt <= reset_cnt - 15'h1;
        reset_reg <= 1'b1;
    end else begin
        reset_reg <= 1'b0;
    end
end

wire reset = reset_reg;

// Post code priority: system status overrides CPU value when active
wire [5:0] post_code;
assign post_code = (!pll_locked || !pll_locked_q) ? 6'd1 : // PLL not locked
                   reset ? 6'd2 :                          // in reset
                   post_code_cpu;

// Export postcode to top-level wrapper
assign postcode_o = post_code;

wire [31:0] build_timestamp;
wire cfgclk;
wire data_valid;
USR_ACCESSE2 USR_ACCESS (
    .CFGCLK(cfgclk),
    .DATA(build_timestamp),
    .DATAVALID(data_valid)
);

// ---------------------------------------------------------------------------------
// -------------------------------------- CPU --------------------------------------
// ---------------------------------------------------------------------------------

wire [31:0] cpu_addr;
wire [1:0] cpu_ds;
wire [15:0] cpu_dout;
wire [2:0] cpu_ipl;
wire cpu_rw;
wire [1:0] cpu_busstate;
wire cpu_rd = (cpu_busstate == 2'b00) || (cpu_busstate == 2'b10);
wire cpu_wr = (cpu_busstate == 2'b11) && !cpu_rw;
wire cpu_idle = (cpu_busstate == 2'b01);

// ROM overlay control (declared early since used in wire expressions below)
reg rom_overlay_enabled;

// address decoding
wire cpu_act = cpu_rd || cpu_wr;

// ROM overlay at address 0 disables SRAM access - ROM takes priority
wire rom_0_active = rom_overlay_enabled && cpu_addr[23:16] == 8'h00;
wire cpu_ram = cpu_addr[23:22] == 2'b00 && !rom_0_active;
// ROM access: either 0xf00000 range OR 0x00000000 range with overlay enabled
wire cpu_rom = (cpu_addr[23:16] == 8'hf0) || rom_0_active;

// Bus timing:
//   CPU reads:         2 cycles - cpu_start cycle presents address/strobes, rd_wait cycle completes
//   CPU SRAM writes:   2 cycles - cpu_start cycle presents address/data, wr_wait cycle pulses WE#
//   other CPU writes:  1 cycle  - strobed and completed in the cpu_start cycle
//   DMA reads:         2 cycles - dma_grant cycle, then dma_wait cycle
// cpu_start is high for exactly one cycle per bus access and never coincides with a
// DMA grant, so side-effecting MMIO strobes (memio_go etc.) fire exactly once.
wire cpu_start;         // assigned in the memory access section
reg  rd_wait = 1'b0;    // second cycle of a 2-cycle CPU read
reg  wr_wait = 1'b0;    // second cycle of a 2-cycle CPU SRAM write
reg  dma_wait = 1'b0;   // second cycle of a 2-cycle audio DMA read
wire dma_grant;  // assigned in the memory access section
wire sram_access = (!dma_wait && cpu_ram && !cpu_idle && !rom_0_active && !dma_grant);
reg [15:0] sram_rdata;  // SRAM read data latched on falling edge

reg [15:0] rom_rdata;  // ROM read data (registered every cycle from cpu_addr)

wire memio_rd = cpu_act && (cpu_addr[23:20] == 4'b1000);
wire memio_go = cpu_start && memio_rd;
wire p8audio_mem = memio_rd && cpu_addr[8];                              // $800100 - $8001ff
wire vid_mem = cpu_act && (cpu_addr[23:15] ==  9'b110000000);            // $c00000 - $c07fff
wire back_mem  = cpu_addr[23:13] == 11'b11000000000;                     // $c00000 - $c01fff
wire front_mem = cpu_addr[23:13] == 11'b11000000001;                     // $c02000 - $c03fff
wire overlay_back_mem  = cpu_addr[23:13] == 11'b11000000010;             // $c04000 - $c05fff
wire overlay_front_mem = cpu_addr[23:13] == 11'b11000000011;             // $c06000 - $c07fff
wire pal_mem = cpu_act && (cpu_addr[23:5]  == 19'b1100000010000000000);  // $c08000 - $c0801f
wire sec_pal_mem = cpu_act && (cpu_addr[23:4] == 20'b11000000100000000010); // $c08020 - $c0802f
wire hc_bf_mem   = cpu_act && (cpu_addr[23:4] == 20'b11000000100000000011); // $c08030 - $c0803f
wire da_mem  = cpu_act && (cpu_addr[23:14] == 10'b1100000011);           // $c0c000 - $c0ffff

reg [15:0] rdata;                // Audio DMA read data
reg [15:0] da_memory_cpu_rdata;  // Registered BRAM read output for CPU access
reg [15:0] memio_out;
wire [15:0] vdout1_main;
wire [15:0] vdout1_overlay;
wire vfront;

// Palette interface signals
wire [15:0] pal_dout;
wire pal_write_en;
wire pal_read_en;
wire pal_sel;

// Palette control signals
assign pal_write_en = pal_mem && cpu_wr && cpu_start;
assign pal_read_en  = pal_mem && cpu_rd && cpu_start;
assign pal_sel = cpu_addr[4] ? vfront : ~vfront;

// Secondary palette and bitfield control signals
wire sec_pal_write_en = sec_pal_mem && cpu_wr && cpu_start;
wire sec_pal_sel = ~vfront;  // Always write to back buffer
wire hc_bf_write_en = hc_bf_mem && cpu_wr && cpu_start;
wire hc_bf_sel = ~vfront;    // Always write to back buffer

// demultiplex the various data sources
// All reads are 2 cycles; the CPU samples cpu_din at the end of the rd_wait cycle.
//   SRAM:   sram_rdata, latched on the falling edge of the rd_wait cycle
//   MMIO:   memio_out, registered at the end of the cpu_start cycle
//   BRAM/ROM/palette: registered (1-cycle latency) outputs addressed in the cpu_start cycle
wire [15:0] cpu_din =
    memio_rd ? {memio_out} :
    sram_access ? sram_rdata :
    cpu_rom ? rom_rdata :
    da_mem ? da_memory_cpu_rdata :
    pal_mem ? pal_dout :
    (vid_mem && (back_mem || front_mem)) ? vdout1_main :
    (vid_mem && (overlay_back_mem || overlay_front_mem)) ? vdout1_overlay :
    16'hffff;

// CPU is tied to 68010 below, so the features the kernel can switch with the
// CPU input are fixed at their 68010 settings instead of being built switchable.
// DIV_Mode stays switchable (2): its 16-bit-only setting (0) does not detect
// DIVS.W overflow for -2^31 / 1, which the switchable divider gets right.
// BarrelShifter=2 selects the barrel shifter regardless of CPU, so it is kept.
TG68KdotC_Kernel #(
    .SR_Read        ( 1 ),   // MOVE SR is privileged (68010)
    .VBR_Stackframe ( 1 ),   // VBR and 68010 exception stack frames
    .extAddr_Mode   ( 0 ),   // no 68020 scaled-index/memory-indirect modes
    .MUL_Mode       ( 0 ),   // 16-bit MULU/MULS only
    .DIV_Mode       ( 2 ),
    .BitField       ( 0 ),   // no 68020 bit field instructions
    .BarrelShifter  ( 2 ),
    .MUL_Hardware   ( 1 )
)
tg68k (
    .clk            ( mclk           ),
    .nReset         ( ~reset_mclk_q  ),
    .clkena_in      ( cpu_enable     ),
    .data_in        ( cpu_din        ),
    .IPL            ( cpu_ipl        ),
    .IPL_autovector ( 1'b1           ),
    .berr           ( 1'b0           ),
    .clr_berr       ( ),                  //1'b0           ),
    .CPU            ( 2'b01          ), // 01-> 68010
    .addr_out       ( cpu_addr       ),
    .data_write     ( cpu_dout       ),
    .nUDS           ( cpu_ds[1]      ),
    .nLDS           ( cpu_ds[0]      ),
    .nWr            ( cpu_rw         ),
    .busstate       ( cpu_busstate   ), // 00-> fetch code 10->read data 11->write data 01->no memaccess
    .nResetOut      (                ),
    .FC             (                )
);


//-------------- audio port --------------------

// Monitor ROM overlay state for debugging
initial begin
    //$monitor("[$time] ROM overlay: enabled=%b, dma_wait=%b, cpu_addr=0x%08h, cpu_din=0x%04h, rdata=0x%04h, cpu_rom=%b, sram_access=%b",
    //    rom_overlay_enabled, dma_wait, cpu_addr, cpu_din, rdata, cpu_rom, sram_access);
end

wire audioL,audioR;
assign audioext_l_o = audioL;
assign audioext_r_o = audioR;


// P8 audio output (from p8audio module below)
localparam P8_PCM_WID = 12;
wire signed [P8_PCM_WID-1:0] p8audio_pcm_out;

// Reset synchronizer for clk65 domain (for DAC and HDMI mixing)
(* ASYNC_REG = "TRUE" *) reg reset65_d = 1'b1, reset65_q = 1'b1;  // clk65 domain

// Delta-Sigma DAC modules - uses clk65 (64.71 MHz) for ~1460x oversampling
dac #(11) audioDL
(
    .clk_i  (clk65),
    .res_i  (reset65_q),
    .dac_i  (pcm_audio_L[15:4]),
    .dac_o  (audioL)
);

dac #(11) audioDR
(
    .clk_i  (clk65),
    .res_i  (reset65_q),
    .dac_i  (pcm_audio_R[15:4]),
    .dac_o  (audioR)
);

//------------- Digital Audio --------------

// Digital audio runs in clk65 domain (audio output clock)
reg [15:0] da_data;  // clk65 domain (read from da_memory port A)
reg [12:0] da_address;  // clk65 domain
reg [15:0] da_cnt;  // clk65 domain (same width as da_period)
reg da_playing;  // clk65 domain

// CDC synchronizers for control signals (mclk -> clk65)
reg [15:0] da_period=16'd2948;  // mclk domain (written by CPU)
reg da_start;  // mclk domain (written by CPU)
reg da_mono;  // mclk domain (written by CPU)
(* ASYNC_REG = "TRUE" *) reg [15:0] da_period_65_d, da_period_65_q;  // clk65 domain
(* ASYNC_REG = "TRUE" *) reg da_start_65_d, da_start_65_q;  // clk65 domain
(* ASYNC_REG = "TRUE" *) reg da_mono_65_d, da_mono_65_q;  // clk65 domain

// CDC synchronizer for da_address status readback (clk65 -> mclk). da_address is a
// counter, so a sample taken while it increments can mix old and new bits. It changes
// at most once per audio sample (thousands of mclk cycles), so a value is accepted only
// once it has been seen on two consecutive mclk cycles; a torn sample never repeats.
(* ASYNC_REG = "TRUE" *) reg [12:0] da_address_mclk_d, da_address_mclk_q;  // mclk domain
reg [12:0] da_address_mclk_prev;    // mclk domain: previous stage 2
reg [12:0] da_address_mclk;         // mclk domain: stable value

// Volume control register (mclk -> clk65 CDC)
reg [7:0] volume_control;  // mclk domain (written by CPU), default 0x80
(* ASYNC_REG = "TRUE" *) reg [7:0] volume_control_65_d, volume_control_65_q;  // clk65 domain

// Dual-port BRAM: Port A = clk65 (audio playback), Port B = mclk (CPU access)
(* ram_style = "block" *) reg [15:0] da_memory [0:8191];

// 1KiB ROM at 0xf00000 (512 words x 16 bits)
(* ram_style = "block" *) reg [15:0] bootstrap_rom_mem [0:511];

integer mem_fd;

// Initialize ROM with bootstrap code
initial begin
    $display("[$time] Initializing bootstrap ROM from bootstrap_rom.mem");
`ifdef XILINX_SIMULATOR
    mem_fd = $fopen("bootstrap_rom.mem", "r");
    if (mem_fd == 0) begin
        $fatal(1, "[$time] ERROR: Bootstrap ROM init file bootstrap_rom.mem not found; aborting simulation");
    end
    $fclose(mem_fd);
`endif
    $readmemh("bootstrap_rom.mem", bootstrap_rom_mem);
`ifdef XILINX_SIMULATOR
    $display("[$time] bootstrap_rom.mem loaded: first 8 words = %04h %04h %04h %04h %04h %04h %04h %04h",
        bootstrap_rom_mem[0], bootstrap_rom_mem[1], bootstrap_rom_mem[2], bootstrap_rom_mem[3],
        bootstrap_rom_mem[4], bootstrap_rom_mem[5], bootstrap_rom_mem[6], bootstrap_rom_mem[7]);
`endif
end

// Port A: Audio playback read (clk65 domain)
always @(posedge clk65) begin
    da_data <= da_memory[da_address];  // Output: clk65 domain (used directly in audio mixing)
end

// Port B: CPU access (mclk domain)
always @(posedge mclk) begin
    // Read path: 1-cycle BRAM latency (CPU samples it at the end of the 2-cycle read)
    da_memory_cpu_rdata <= da_memory[cpu_addr[13:1]];  // mclk domain

    // Write path: 1-cycle CPU write, strobed once in the cpu_start cycle
    if (da_mem && cpu_wr && cpu_start) begin
        if (~cpu_ds[0]) da_memory[cpu_addr[13:1]][7:0] <= cpu_dout[7:0];
        if (~cpu_ds[1]) da_memory[cpu_addr[13:1]][15:8] <= cpu_dout[15:8];
    end
end

// Digital audio counter and state machine (clk65 domain)
always @(posedge clk65)
begin
    // CDC synchronizers for control signals (mclk -> clk65)
    if (reset65_q) begin
        da_period_65_d <= 16'd0;
        da_period_65_q <= 16'd0;
        da_start_65_d <= 1'b0;
        da_start_65_q <= 1'b0;
        da_mono_65_d <= 1'b0;
        da_mono_65_q <= 1'b0;
        volume_control_65_d <= 8'h80;
        volume_control_65_q <= 8'h80;
        da_address <= 13'd0;
        da_cnt <= 16'd0;
        da_playing <= 1'b0;
    end else begin
        da_period_65_d <= da_period;
        da_period_65_q <= da_period_65_d;
        da_start_65_d <= da_start;
        da_start_65_q <= da_start_65_d;
        da_mono_65_d <= da_mono;
        da_mono_65_q <= da_mono_65_d;
        volume_control_65_d <= volume_control;
        volume_control_65_q <= volume_control_65_d;
    end

    // Audio playback counter: one sample every da_period clk65 ticks
    // (DA_PERIOD = 65 MHz ticks per sample, e.g. 2948 = 22050 Hz,
    // 11791 = 5512.5 Hz; see the programmer's model).
    if (da_cnt != 16'd0) begin
        da_cnt <= da_cnt - 16'd1;
    end else begin
        da_cnt <= (da_period_65_q != 16'd0) ? da_period_65_q - 16'd1 : 16'd0;
        if (da_start_65_q == 1'b0) begin
            da_playing <= 1'b0;
            da_address <= 13'd0;
        end else if (!da_playing) begin
            if (da_address == 13'd0) da_playing <= 1'b1;
        end else begin
            da_address <= da_address + 13'd1;
        end
    end
end

//------------- P8 Audio --------------

// P8 Audio interface signals
wire [6:0]  p8audio_address;
wire [15:0] p8audio_din;
wire [15:0] p8audio_dout;
wire        p8audio_nUDS;
wire        p8audio_nLDS;
wire        p8audio_write_en;
wire        p8audio_read_en;
// p8audio_pcm_out already declared above

// P8 Audio DMA interface
wire [30:0] p8audio_dma_addr;
wire [15:0] p8audio_dma_rdata;
wire        p8audio_dma_req;
wire        p8audio_dma_ack;

// Latched DMA request/address (captured when req pulses, cleared when serviced)
// Both p8audio and the bus control logic run on mclk - same clock domain
reg         p8audio_dma_req_latched;
reg  [30:0] p8audio_dma_addr_latched;

// P8 Audio MMIO signal assignments
assign p8audio_address  = cpu_addr[7:1];  // 7-bit word address from bits 7:1
assign p8audio_din      = cpu_dout;
assign p8audio_nUDS     = cpu_ds[1];
assign p8audio_nLDS     = cpu_ds[0];
assign p8audio_write_en = p8audio_mem && cpu_wr && memio_go;
assign p8audio_read_en  = p8audio_mem && cpu_rd && memio_go;

// P8 Audio module instantiation
p8audio #(.PCM_WID(P8_PCM_WID)) p8audio_inst (
    // Clock and reset
    .mclk       (mclk),
    .clk_pcm    (clk_pcm),          // 22.05 kHz sample clock (proper clock)
    .clk_pcm_16x(clk_pcm_16x),      // 352.8 kHz SFX core clock (proper clock)
    .pcm_8x_ce  (pcm_8x_ce),        // clk_pcm_16x: alternate edges, the 176.4 kHz time-mux steps
    .resetn_sys     (~reset_mclk_q),    // Synchronized reset for mclk domain
    .resetn_pcm     (~reset_pcm_q),     // Synchronized reset for clk_pcm domain
    .resetn_pcm_8x  (~reset_pcm_8x_q),  // Synchronized reset, changes only on pcm_8x_ce edges

    // MMIO interface
    .address    (p8audio_address),
    .din        (p8audio_din),
    .dout       (p8audio_dout),
    .nUDS       (p8audio_nUDS),
    .nLDS       (p8audio_nLDS),
    .write_en   (p8audio_write_en),
    .read_en    (p8audio_read_en),

    // PCM output
    .pcm_out    (p8audio_pcm_out),

    // DMA interface
    .dma_addr   (p8audio_dma_addr),
    .dma_rdata  (p8audio_dma_rdata),
    .dma_req    (p8audio_dma_req),
    .dma_ack    (p8audio_dma_ack)
);

//------------- RTC -----------------

reg i2c_ena, i2c_rw;
wire i2c_busy, i2c_err;
wire [7:0] i2c_din;
// CDC synchronizers for i2c_din
(* ASYNC_REG = "TRUE" *) reg [7:0] i2c_din_d, i2c_din_q;
reg [7:0] i2c_dout;
reg [6:0] i2c_adr=7'b1101000; //DS1307 address

// 50 kHz: i2c_master places START/STOP edges a quarter SCL period from the SCL edges,
// so at 100 kHz tSU:STO/tHD:STA/tSU:STA are only ~2.5 us. At 50 kHz a quarter is ~5 us,
// which meets the DS1307's standard-mode minimums (4.0-4.7 us).
i2c_master #( .input_clk(11000000), .bus_clk(50000) )
rtc_i2c
(
    .clk      (clk_sys),                  ///system clock
    .reset_n  (!reset),                 //active low reset
    .ena       (i2c_ena_q),             //latch in command
    .addr      (i2c_adr),               //address of target slave
    .rw        (i2c_rw_q),              //'0' is write, '1' is read
    .data_wr   (i2c_dout_q),            //data to write to slave
    .busy      (i2c_busy),              //indicates transaction in progress
    .data_rd   (i2c_din),               //data read from slave
    .ack_error (i2c_err),               //flag if improper acknowledge from slave
    .sda       (i2c_sda_io),            //serial data output of i2c bus
    .scl       (i2c_scl_io)             //serial clock output of i2c bus
);

// ---------------------------------------------------------------------------------
// -------------------------------------- KBD --------------------------------------
// ---------------------------------------------------------------------------------

wire key_ms;
assign key_ms = params[0];  //keyboard or mouse at ps/2 port

// PS/2 pad sampling
wire ps2_main_clk_in, ps2_main_data_in;
wire ps2_alt_clk_in, ps2_alt_data_in;

assign ps2_main_clk_in = ps2_clk_io;
assign ps2_main_data_in = ps2_data_io;
assign ps2_alt_clk_in  = ps2_pin6_io;
assign ps2_alt_data_in = ps2_pin2_io;

// Per-function sampling
wire ps2_key_clk_in, ps2_key_data_in;
wire ps2_mouse_clk_in, ps2_mouse_data_in;

// Drive outputs from HOST controllers (0/Z)
wire ps2_key_clk_out;
wire ps2_key_data_out;
wire ps2_mouse_clk_out;
wire ps2_mouse_data_out;

// Select which controller owns each physical pad
wire ps2_main_clk_out;
wire ps2_main_data_out;
wire ps2_alt_clk_out;
wire ps2_alt_data_out;

// PS/2 keyboard LED status (mclk domain - written by CPU)
reg [2:0] ps2_led_status_mclk = 3'd0;
// CDC synchronizers (mclk -> clk_sys)
(* ASYNC_REG = "TRUE" *) reg [2:0] ps2_led_status_mclk_d, ps2_led_status_mclk_q;
// LED status in clk_sys domain (for keyboard module) - CDC output
wire [2:0] ps2_led_status_sys;
assign ps2_led_status_sys = ps2_led_status_mclk_q;

// SIM-ONLY: Force keyboard to main pins, mouse to ALT pins
generate
    if (SIM) begin
        assign ps2_main_clk_out  = ps2_key_clk_out;
        assign ps2_main_data_out = ps2_key_data_out;
        assign ps2_alt_clk_out   = ps2_mouse_clk_out;   // Mouse on ALT pins (pin6/pin2)
        assign ps2_alt_data_out  = ps2_mouse_data_out;
        assign ps2_key_clk_in    = ps2_main_clk_in;
        assign ps2_key_data_in   = ps2_main_data_in;
        assign ps2_mouse_clk_in  = ps2_alt_clk_in;
        assign ps2_mouse_data_in = ps2_alt_data_in;
    end else begin
// key_ms read from configuration at init :  0 = keyboard, 1 = mouse
        assign ps2_main_clk_out  = key_ms ? ps2_mouse_clk_out  : ps2_key_clk_out;
        assign ps2_main_data_out = key_ms ? ps2_mouse_data_out : ps2_key_data_out;
        assign ps2_alt_clk_out   = key_ms ? ps2_key_clk_out    : ps2_mouse_clk_out;
        assign ps2_alt_data_out  = key_ms ? ps2_key_data_out   : ps2_mouse_data_out;
        assign ps2_key_clk_in    = key_ms ? ps2_alt_clk_in  : ps2_main_clk_in;
        assign ps2_key_data_in   = key_ms ? ps2_alt_data_in : ps2_main_data_in;
        assign ps2_mouse_clk_in  = key_ms ? ps2_main_clk_in : ps2_alt_clk_in;
        assign ps2_mouse_data_in = key_ms ? ps2_main_data_in: ps2_alt_data_in;
    end
endgenerate

// Open-drain pad driving (drive 0 or release Z)
assign ps2_clk_io  = (ps2_main_clk_out  == 1'b0) ? 1'b0 : 1'bz;
assign ps2_data_io = (ps2_main_data_out == 1'b0) ? 1'b0 : 1'bz;
assign ps2_pin6_io = (ps2_alt_clk_out   == 1'b0) ? 1'b0 : 1'bz;
assign ps2_pin2_io = (ps2_alt_data_out  == 1'b0) ? 1'b0 : 1'bz;

wire [255:0] ps2_kbd_matrix;
wire [255:0] meb_kbd_matrix;
wire mem_kbd_active;
wire [7:0] keyb_row_int;

// Tristate logic for keyb_row_o
assign keyb_row_o[0] = keyb_row_int[0] ? 1'bz : 1'b0;
assign keyb_row_o[1] = keyb_row_int[1] ? 1'bz : 1'b0;
assign keyb_row_o[2] = keyb_row_int[2] ? 1'bz : 1'b0;
assign keyb_row_o[3] = keyb_row_int[3] ? 1'bz : 1'b0;
assign keyb_row_o[4] = keyb_row_int[4] ? 1'bz : 1'b0;
assign keyb_row_o[5] = keyb_row_int[5] ? 1'bz : 1'b0;
assign keyb_row_o[6] = keyb_row_int[6] ? 1'bz : 1'b0;
assign keyb_row_o[7] = keyb_row_int[7] ? 1'bz : 1'b0;

keyboard #(
    .SIM        ( SIM          )
) keyboard (
    .reset      ( reset        ),
    .clk        ( clk_sys      ),

    .ps2_clk_in     ( ps2_key_clk_in      ),
    .ps2_data_in    ( ps2_key_data_in     ),
    .ps2_clk_out    ( ps2_key_clk_out     ),
    .ps2_data_out   ( ps2_key_data_out    ),

    .matrix     ( ps2_kbd_matrix  ),
    .led_status   ( ps2_led_status_sys )
);

//------------------------------Membrane Keyboard---------------------

mkeyboard mkeyb (
.clk      ( clk_sys ),
.reset    ( reset ),
.rows_o   ( keyb_row_int ),
.cols_i   ( keyb_col_i ),
.omatrix  ( meb_kbd_matrix )
);
//-------------------------------------------------------------------

wire [255:0] kbd_matrix;

// '1' when any membrane keyboard matrix bit is active
assign mem_kbd_active = |meb_kbd_matrix;

// bit 0 is set if any membraned key is pressed; bits [255:1] from the OR'd matrices
assign kbd_matrix = { ps2_kbd_matrix[255:1] | meb_kbd_matrix[255:1], mem_kbd_active };

// CDC synchronizers for kbd_matrix
(* ASYNC_REG = "TRUE" *) reg [255:0] kbd_matrix_d, kbd_matrix_q;
reg [255:0] kbd_matrix_q_prev;

// CDC synchronizers for PS/2 LED status - declared earlier in file
// (mclk -> clk_sys for keyboard module)

// Latching keyboard matrix for btnp() support
reg [255:0] kbd_matrix_latched;

// ----------- Keyboard Event Queue -----------
// Keyboard event queue - stores key press/release events
// Operates in mclk domain (same as kbd_matrix_q)
wire [31:0] kbd_queue_data;

// Pop request signal (set by MMIO read)
reg kbd_queue_pop_req;

// Clear queue signal (set by MMIO write to event register)
reg kbd_queue_clear_req;

// Keyboard event push signals - mclk domain registers
wire [31:0] kbd_push_data;
wire kbd_push_req;

// ----------- Keyboard Event Queue Instance -----------
kbd_queue kbd_queue_inst (
    .clk          (mclk),
    .reset        (reset_mclk_q),
    .queue_data   (kbd_queue_data),
    .push_data    (kbd_push_data),
    .push_req     (kbd_push_req),
    .pop_req      (kbd_queue_pop_req),
    .clear_req    (kbd_queue_clear_req)
);

// ----------- Keyboard Event Module Instance -----------
kbd_event kbd_event_inst (
    .mclk              (mclk),
    .reset_mclk_q      (reset_mclk_q),
    .kbd_matrix_q      (kbd_matrix_q),
    .kbd_push_data     (kbd_push_data),
    .kbd_push_req      (kbd_push_req)
);

wire signed [15:0] mouse_x_raw, mouse_y_raw, mouse_z_raw;
wire [7:0] mouse_buttons_raw;

// CDC synchronizers for mouse signals
(* ASYNC_REG = "TRUE" *) reg signed [15:0] mouse_x_d, mouse_x_q;
(* ASYNC_REG = "TRUE" *) reg signed [15:0] mouse_y_d, mouse_y_q;
(* ASYNC_REG = "TRUE" *) reg signed [15:0] mouse_z_d, mouse_z_q;
// The mouse positions are accumulators, so a sample taken while one is updated can mix
// old and new bits. They change at most once per mouse packet, so, as for da_address,
// a value is accepted only once it has been seen on two consecutive mclk cycles.
reg signed [15:0] mouse_x_prev, mouse_y_prev, mouse_z_prev;  // mclk domain: previous stage 2
reg signed [15:0] mouse_x_mclk, mouse_y_mclk, mouse_z_mclk;  // mclk domain: stable values
(* ASYNC_REG = "TRUE" *) reg [7:0] mouse_buttons_d, mouse_buttons_q;
reg [7:0] mouse_buttons_q_prev;
reg [7:0] mouse_buttons_latched;

mouse #(
    .SIM          ( SIM                )
) mouse_inst (
    .clk          ( clk_sys            ),
    .reset        ( reset              ),
    .ps2_clk_in   ( ps2_mouse_clk_in   ),
    .ps2_data_in  ( ps2_mouse_data_in  ),
    .ps2_clk_out  ( ps2_mouse_clk_out  ),
    .ps2_data_out ( ps2_mouse_data_out ),
    .mouse_x      ( mouse_x_raw        ),
    .mouse_y      ( mouse_y_raw        ),
    .mouse_z      ( mouse_z_raw        ),
    .mouse_buttons( mouse_buttons_raw  )
);

// Latching joystick registers for btnp() support
reg [7:0] js0_latched;
reg [7:0] js1_latched;

// ----------- Joystick ---------------
// Generate ~84 Hz clock for joystick polling from clk_sys(11 MHz)
// Reset synchronizer for joy_clock domain (declare before use)
(* ASYNC_REG = "TRUE" *) reg reset_joy_d = 1'b1, reset_joy_q = 1'b1;

reg [15:0] joy_clk_div;
reg joy_clk_toggle;

always @(posedge clk_sys)
begin
    if (reset) begin
        joy_clk_div <= 16'd0;
        joy_clk_toggle <= 1'b0;
    end else begin
        joy_clk_div <= joy_clk_div + 16'd1;
        if (joy_clk_div == 16'hFFFF) begin
            joy_clk_toggle <= ~joy_clk_toggle;
        end
    end
end

wire joy_clock;
BUFG BUFG_joy_clock (.I(joy_clk_toggle), .O(joy_clock));

reg [7:0] js1 = 7'd0;
// CDC synchronizers for js1
(* ASYNC_REG = "TRUE" *) reg [7:0] js1_d, js1_q;
reg [7:0] js1_q_prev;
reg [7:0] js0 = 7'd0;
// CDC synchronizers for js0
(* ASYNC_REG = "TRUE" *) reg [7:0] js0_d, js0_q;
reg [7:0] js0_q_prev;
reg joys;
assign joyp7_o=1'b1;
assign joysel_o=joys;

always @(posedge joy_clock)
begin
    if (reset_joy_q) begin
        js0 = 7'd0;
        js1 = 7'd0;
        joys <= 1'b0;
    end else begin
        joys <= ~joys;
        if (joys) begin
            js1[0]=~joyp1_i;  // up
            js1[1]=~joyp2_i;  // down
            js1[2]=~joyp3_i;  // left
            js1[3]=~joyp4_i;  // right
            js1[4]=~joyp6_i;  // button 1
            js1[5]=~joyp9_i;  // button 2
        end else begin
            js0[0]=~joyp1_i;  // up
            js0[1]=~joyp2_i;  // down
            js0[2]=~joyp3_i;  // left
            js0[3]=~joyp4_i;  // right
            js0[4]=~joyp6_i;  // button 1
            js0[5]=~joyp9_i;  // button 2
        end
    end
end

// ---------------------------------------------------------------------------------
// -------------------------------------- video ------------------------------------
// ---------------------------------------------------------------------------------

wire [12:0] vaddr1_main;
wire [12:0] vaddr2_main;
wire [15:0] vdout2_main;
wire [15:0] vdin1_main;

wire [12:0] vaddr1_overlay;
wire [12:0] vaddr2_overlay;
wire [15:0] vdout2_overlay;
wire [15:0] vdin1_overlay;

// VRAM write enables: Combinatorial to match write conditions exactly
wire [1:0] vw1_main;
wire [1:0] vw1_overlay;

reg vfrontreq;

// Combinatorial write enables for VRAM - asserted only in the (single) cpu_start cycle of a write
assign vw1_main = (cpu_start && cpu_wr && (back_mem || front_mem)) ? ~cpu_ds : 2'b00;
assign vw1_overlay = (cpu_start && cpu_wr && (overlay_back_mem || overlay_front_mem)) ? ~cpu_ds : 2'b00;

// Combinational VRAM address and data
assign vaddr1_main = back_mem ? {~vfront, cpu_addr[12:1]} :
                     front_mem ? {vfront, cpu_addr[12:1]} :
                     {vfront, cpu_addr[12:1]};
assign vaddr1_overlay = overlay_back_mem  ? {~vfront, cpu_addr[12:1]} :
                        overlay_front_mem ? { vfront, cpu_addr[12:1]} :
                        {~vfront, cpu_addr[12:1]};
assign vdin1_main = cpu_dout;
assign vdin1_overlay = cpu_dout;

// overlay control register (clk_sys)
reg [7:0] overlay_ctrl_sys = 8'h00;  // [6]=enable, [3:0]=key_colour
(* ASYNC_REG = "TRUE" *) reg [7:0] overlay_ctrl_video_d, overlay_ctrl_video_q; // (clk_video)

// screen transform register (clk_sys)
reg [7:0] screen_transform_sys = 8'h00;
(* ASYNC_REG = "TRUE" *) reg [7:0] screen_transform_video_d, screen_transform_video_q; // (clk_video)

// high-color mode register (clk_sys)
reg [7:0] high_color_mode_sys = 8'h00;
(* ASYNC_REG = "TRUE" *) reg [7:0] high_color_mode_video_d, high_color_mode_video_q; // (clk_video)


vram_main vram_main (
  .clka(mclk),
  .wea(vw1_main),
  .addra(vaddr1_main),
  .dina(vdin1_main),
  .douta(vdout1_main),
  .clkb(clk_video),
  .web(2'b00),
  .addrb(vaddr2_main),
  .dinb(16'd0),
  .doutb(vdout2_main)
);

vram_overlay vram_overlay (
  .clka(mclk),
  .wea(vw1_overlay),
  .addra(vaddr1_overlay),
  .dina(vdin1_overlay),
  .douta(vdout1_overlay),
  .clkb(clk_video),
  .web(2'b00),
  .addrb(vaddr2_overlay),
  .dinb(16'd0),
  .doutb(vdout2_overlay)
);


wire [7:0] video_r, video_g, video_b;

wire video_hs, video_vs;
wire iblank;

// Vblank interrupt control
reg vsync_irq_enable;
reg vsync_irq;
reg vsync_ack;
// CDC synchronizer for video_vs (clk_video -> mclk)
(* ASYNC_REG = "TRUE" *) reg video_vs_mclk_d, video_vs_mclk_q;

always @(posedge mclk or posedge reset) begin
    if (reset) begin
        reset_mclk_d <= 1'b1;
        reset_mclk_q <= 1'b1;
    end else begin
        reset_mclk_d <= 1'b0;
        reset_mclk_q <= reset_mclk_d;
    end
end

// Reset synchronizer outputs for the clk_video domain (logic further below)
(* ASYNC_REG = "TRUE" *) reg reset_video_d = 1'b1, reset_video_q = 1'b1;

// Video RAM read pipeline (clk_video domain). VRAM port B is clocked by clk_video,
// so this is not a clock domain crossing. With p8video's vaddress register and
// the BRAM read, these two registers make a 4-cycle (8-pixel) address-to-data
// latency, which must match p8video's VRAM_PIPELINE_LATENCY_PIXELS.
reg [15:0] vdout2_main_d, vdout2_main_q;
reg [15:0] vdout2_overlay_d, vdout2_overlay_q;

always @(posedge clk_video) begin
    if (reset_video_q) begin
        vdout2_main_d <= 16'd0;
        vdout2_overlay_d <= 16'd0;
        vdout2_main_q <= 16'd0;
        vdout2_overlay_q <= 16'd0;
        overlay_ctrl_video_d <= 8'd0;
        overlay_ctrl_video_q <= 8'd0;
        screen_transform_video_d <= 8'd0;
        screen_transform_video_q <= 8'd0;
        high_color_mode_video_d <= 8'd0;
        high_color_mode_video_q <= 8'd0;
    end else begin
        vdout2_main_d <= vdout2_main;
        vdout2_main_q <= vdout2_main_d;
        vdout2_overlay_d <= vdout2_overlay;
        vdout2_overlay_q <= vdout2_overlay_d;
        overlay_ctrl_video_d <= overlay_ctrl_sys;
        overlay_ctrl_video_q <= overlay_ctrl_video_d;
        screen_transform_video_d <= screen_transform_sys;
        screen_transform_video_q <= screen_transform_video_d;
        high_color_mode_video_d <= high_color_mode_sys;
        high_color_mode_video_q <= high_color_mode_video_d;
    end
end

p8video p8video (
    // Clock and reset
    .mclk(mclk),
    .clk_video(clk_video),
    .reset_sys(reset_mclk_q),      // Synchronized reset for mclk domain
    .reset_video(reset_video_q),   // Synchronized reset for clk_video domain

    // MMIO palette interface (clk_sys domain)
    .address(cpu_addr[3:1]),
    .din(cpu_dout),
    .dout(pal_dout),
    .nUDS(cpu_ds[1]),
    .nLDS(cpu_ds[0]),
    .write_en(pal_write_en),
    .read_en(pal_read_en),
    .pal_sel(pal_sel),

    // Overlay control (clk_video domain, already CDC'd)
    .overlay_enable(overlay_ctrl_video_q[6]),
    .overlay_key_colour(overlay_ctrl_video_q[3:0]),

    // Screen transform (quasi-static, CDC'd internally)
    .screen_transform(screen_transform_video_q),

    // High-color mode (quasi-static, CDC'd internally)
    .high_color_mode(high_color_mode_video_q),

    // Secondary palette write interface (mclk domain)
    .sec_pal_write_en(sec_pal_write_en),
    .sec_pal_sel(sec_pal_sel),

    // High-color bitfield write interface (mclk domain)
    .hc_bf_write_en(hc_bf_write_en),
    .hc_bf_sel(hc_bf_sel),

    // VRAM interface (clk_video domain)
    .vaddress_main(vaddr2_main),
    .vdin_main(vdout2_main_q),
    .vaddress_overlay(vaddr2_overlay),
    .vdin_overlay(vdout2_overlay_q),

    // Double buffering interface (clk_video domain)
    .vfronto(vfront),
    .vfrontreq(vfrontreq_video_q),

    // Video output signals (clk_video domain)
    .VSB(video_vs),
    .HS(video_hs),
    .iblank(iblank),
    .VR(video_r),
    .VG(video_g),
    .VB(video_b)
    );

/*
// Debug monitor for vfront changes
reg vfront_prev = 1'b0;
always @(posedge mclk) begin
    if (vfront_prev != vfront) begin
        $display("[%d] VFRONT CHANGED: %b -> %b (vfrontreq=%b)", $time, vfront_prev, vfront, vfrontreq);
        vfront_prev <= vfront;
    end
end
*/

// VGA clocks to latch RGB data in external DACs
// vgaclk_o clocks ADV7125 (highest 4 bits), vgaclkn_o clocks 74ALVC574 (lowest 4 bits)
// Use pixel clock for synchronous data transfer
assign vgaclk_o = clk65;
assign vgaclkn_o = ~clk65;

// Vsync IRQ: Edge detection for video_vs in mclk domain
reg video_vs_mclk_prev;
wire video_vs_posedge = video_vs_mclk_q && !video_vs_mclk_prev;

always @(posedge mclk) begin
    if (reset_mclk_q) begin
        video_vs_mclk_prev <= 1'b0;
        vsync_irq <= 1'b0;
    end else begin
        video_vs_mclk_prev <= video_vs_mclk_q;

        // Set IRQ on rising edge of vsync if enabled
        if (video_vs_posedge && vsync_irq_enable) begin
            //$display("[%d] VSYNC IRQ ASSERTED", $time);
            vsync_irq <= 1'b1;
        end

        // Clear IRQ on acknowledgment
        if (vsync_ack) begin
            //$display("[%d] VSYNC IRQ CLEARED", $time);
            vsync_irq <= 1'b0;
        end
    end
end

// IPL output: interrupt level 2 when vsync_irq is asserted
assign cpu_ipl = { 1'b1, !vsync_irq, 1'b1 };

// -------------------------------------------------------------------------
// ---------------------- Audio Subsystem Clocks ----------------------------
// -------------------------------------------------------------------------
// Generate 352.8 kHz (clk_pcm_16x) from clk_sys (50 MHz * 26 / 118 = 11.0169491525 MHz)
// using a fractional-N divider
// For a toggled clock: need 2x target frequency for toggle rate
// Required toggle rate: 705,600 / 11,016,949.15 = 0.0640468
// Phase increment: 0.0640468 × 2^32 = 275,078,780 (twice the 176.4 kHz increment,
// 137,539,390, so every other rising edge falls on the clk_sys cycle where a
// 176.4 kHz clock made the same way would rise)
//
// The audio time-multiplexing steps at 176.4 kHz: logic on clk_pcm_16x steps on
// the edges where pcm_8x_ce is set. The SFX core uses the edges between them to
// compute each context's base waveform sample with the same waveform generator
// as its detune sample.

reg [31:0] clk_pcm_16x_phase;
reg clk_pcm_16x_pulse;
// Powers up low, although reset sets it high: a power-up value of 1 would make the
// clock's first transition (X -> 1 at time zero) a rising edge while everything it
// clocks is still being initialized, which timing simulation reports as violations.
reg clk_pcm_16x_div = 1'b0;

always @(posedge clk_sys)
begin
    if (reset) begin
        clk_pcm_16x_phase <= 32'd0;
        clk_pcm_16x_pulse <= 1'b0;
        // High in reset, so the first rising edge is at the 2nd overflow: the
        // rising edges are then the even overflows, and every other one of
        // them (the enabled ones, see pcm_8x_ce) is an odd overflow of the
        // 176.4 kHz accumulator, where a clock reset low would rise.
        clk_pcm_16x_div <= 1'b1;
    end else begin
        // Add fractional increment, pulse on overflow
        // Toggle rate = 2x desired clock frequency (705.6 kHz for 352.8 kHz clock)
        {clk_pcm_16x_pulse, clk_pcm_16x_phase} <= {1'b0, clk_pcm_16x_phase} + 33'd275078780;

        // Toggle clk_pcm_16x_div to create proper 50% duty cycle clock
        if (clk_pcm_16x_pulse) begin
            clk_pcm_16x_div <= ~clk_pcm_16x_div;
        end
    end
end

// Route clk_pcm_16x through global clock buffer
wire clk_pcm_16x;
BUFG BUFG_clk_pcm_16x (.I(clk_pcm_16x_div), .O(clk_pcm_16x));

// 176.4 kHz step enable: set on alternate clk_pcm_16x edges, starting with the
// first edge after reset
reg pcm_8x_ce = 1'b1;
always @(posedge clk_pcm_16x or posedge reset)
    if (reset)
        pcm_8x_ce <= 1'b1;
    else
        pcm_8x_ce <= ~pcm_8x_ce;

// Reset synchronizer for the pcm_8x_ce steps (async reset from clk_sys)
(* ASYNC_REG = "TRUE" *) reg reset_pcm_8x_d = 1'b1, reset_pcm_8x_q = 1'b1;

// Derive clk_pcm from the pcm_8x_ce steps at 1:8 ratio (22.05 kHz from 176.4 kHz)
// For toggled clock: need to toggle every 4 steps to get 1:8 frequency division
reg [1:0] clk_pcm_div_counter;
reg clk_pcm_div;

always @(posedge clk_pcm_16x)
if (pcm_8x_ce) begin
    if (reset_pcm_8x_q) begin
        clk_pcm_div_counter <= 2'd0;
        clk_pcm_div <= 1'b0;
    end else begin
        clk_pcm_div_counter <= clk_pcm_div_counter + 2'd1;

        // Toggle every 4 steps (when 2-bit counter wraps)
        // This creates 1:8 frequency division (4 toggles = 8 steps)
        if (clk_pcm_div_counter == 2'd3) begin
            clk_pcm_div <= ~clk_pcm_div;
        end
    end
end

// Route clk_pcm through global clock buffer
wire clk_pcm;
BUFG BUFG_clk_pcm (.I(clk_pcm_div), .O(clk_pcm));

// -------------------------------------------------------------------------
// ---------------- Reset Synchronizers for CDC ---------------------------
// -------------------------------------------------------------------------

// Reset synchronizer for clk_pcm domain (async reset from clk_sys)
(* ASYNC_REG = "TRUE" *) reg reset_pcm_d = 1'b1, reset_pcm_q = 1'b1;
always @(posedge clk_pcm or posedge reset) begin
    if (reset) begin
        reset_pcm_d <= 1'b1;
        reset_pcm_q <= 1'b1;
    end else begin
        reset_pcm_d <= 1'b0;
        reset_pcm_q <= reset_pcm_d;
    end
end

// Reset synchronizer for the pcm_8x_ce steps (async reset from clk_sys)
always @(posedge clk_pcm_16x or posedge reset) begin
    if (reset) begin
        reset_pcm_8x_d <= 1'b1;
        reset_pcm_8x_q <= 1'b1;
    end else if (pcm_8x_ce) begin
        reset_pcm_8x_d <= 1'b0;
        reset_pcm_8x_q <= reset_pcm_8x_d;
    end
end

// Reset synchronizer for clk65 domain (async reset from clk_sys)
always @(posedge clk65 or posedge reset) begin
    if (reset) begin
        reset65_d <= 1'b1;
        reset65_q <= 1'b1;
    end else begin
        reset65_d <= 1'b0;
        reset65_q <= reset65_d;
    end
end

// Reset synchronizer for joy_clock domain (async reset from clk_sys)
// reset_joy_d and reset_joy_q already declared above near joystick section
always @(posedge joy_clock or posedge reset) begin
    if (reset) begin
        reset_joy_d <= 1'b1;
        reset_joy_q <= 1'b1;
    end else begin
        reset_joy_d <= 1'b0;
        reset_joy_q <= reset_joy_d;
    end
end

// Reset synchronizer for clk_video domain (async reset from clk11)
always @(posedge clk_video or posedge reset) begin
    if (reset) begin
        reset_video_d <= 1'b1;
        reset_video_q <= 1'b1;
    end else begin
        reset_video_d <= 1'b0;
        reset_video_q <= reset_video_d;
    end
end

// -------------------------------------------------------------------------
// ---------------- vfrontreq synchronizer (mclk -> clk_video) -------------
// -------------------------------------------------------------------------
(* ASYNC_REG = "TRUE" *) reg vfrontreq_video_d, vfrontreq_video_q;

always @(posedge clk_video) begin
    if (reset_video_q) begin
        vfrontreq_video_d <= 1'b0;
        vfrontreq_video_q <= 1'b0;
    end else begin
        vfrontreq_video_d <= vfrontreq;
        vfrontreq_video_q <= vfrontreq_video_d;
    end
end

// -------------------------------------------------------------------------
// --------- memory/io access and rom initialization ----------
// -------------------------------------------------------------------------

// Audio DMA read = 2 cycles, same SRAM data path as a CPU read:
//   dma_grant cycle and dma_wait cycle: CS#/OE#/LB#/UB# low, address from
//   p8audio_dma_addr_latched (a register, stable until the DMA is acknowledged);
//   sram_rdata samples at the falling edge in dma_wait, and rdata holds it from the end of dma_wait.
// Outside CPU SRAM accesses and DMA the SRAM is deselected.
wire dma_access = dma_grant || dma_wait;

wire [ 1:0] sys_ds   =  ~cpu_ds;
wire [15:0] sys_dout =  cpu_dout;
wire        sys_wr   =  (cpu_wr && cpu_ram);
wire        sys_oe   =  (cpu_rd && cpu_ram);

// PLL locked CDC synchronizer for mclk domain
// Sample asynchronous pll_locked on mclk edge
reg pll_locked_mclk_d = 1'b0, pll_locked_mclk_q = 1'b0;
always @(posedge mclk) begin
    pll_locked_mclk_d <= pll_locked;
    pll_locked_mclk_q <= pll_locked_mclk_d;
end

// -------------------------------------------------------------------------
// CPU bus cycle control
//   reads:        2 cycles (cpu_start cycle, then rd_wait cycle; CPU samples at its end)
//   SRAM writes:  2 cycles (cpu_start cycle, then wr_wait cycle; WE# low in its low phase)
//   other writes: 1 cycle  (cpu_start cycle; CPU continues at its end)
// TG68K addr_out/busstate are combinational: in the worst case the SRAM pins and the
// decodes derived from them (sram_access, sys_wr, ...) settle only ~20-25 ns after the
// rising edge, so every decision that controls the SRAM strobes is registered at the end of
// the first cycle (rd_wait, wr_wait, sram_oe_cycle, dma_grant_q) and the strobes in the
// second cycle are driven from those registers. The pins do not switch between the two
// cycles of an access: the CPU is stalled, and dma_grant/dma_wait (the only other inputs to
// sram_access) are never set during a CPU access.
// A pending audio DMA request blocks cpu_start, and DMA is only granted when no
// access is half-way through, so a CPU access is never split by DMA.
// -------------------------------------------------------------------------
wire bus_run = pll_locked_mclk_q && !cpu_shutdown;
assign cpu_start = bus_run && !dma_wait && !cpu_idle && !rd_wait && !wr_wait && !p8audio_dma_req_latched;
wire sram_wr_start = cpu_start && sram_access && sys_wr;  // first cycle of an SRAM write

always @(posedge mclk) begin
    if (reset_mclk_q || !bus_run) begin
        rd_wait <= 1'b0;
        wr_wait <= 1'b0;
    end else begin
        rd_wait <= cpu_start && cpu_rd;
        wr_wait <= sram_wr_start;
    end
end

// SRAM data bus drive enable. The FPGA only drives ram_data_io from the wr_wait cycle of an
// SRAM write through the cycle after it, never from the TG68K-derived decode alone: that
// decode (sram_access && sys_wr) glitches while the TG68K outputs settle at the start of
// every bus cycle, and a glitch just after a read (while OE# is still low or the SRAM is
// within tHZOE) would make the FPGA and SRAM drive the bus at the same time.
//   wr_wait cycle:       driven (data valid ~5 ns in, well before tSD ahead of WE# rising)
//   cycle after a write: driven only while the TG68K still presents the write (tHD after
//                        WE# rises; the next access's decode then turns it off)
// A single register that stays 1 across the edge ending the write, so the enable cannot
// glitch off just before WE# rises.
reg sram_drive_en = 1'b0;
always @(posedge mclk) begin
    if (reset_mclk_q || !bus_run)
        sram_drive_en <= 1'b0;
    else
        sram_drive_en <= sram_wr_start || wr_wait;
end

// Disabled permanently if cpu_shutdown flag is set (until next reset)
wire cpu_enable = bus_run && !dma_wait &&
                  (cpu_idle || (cpu_start && cpu_wr && !(sram_access && sys_wr)) || rd_wait || wr_wait);

// SRAM WE#: ODDR gives a fixed, short clock-to-pad delay.
//   high phase of mclk: WE# = 1 (D1)
//   low phase of mclk:  WE# = 0 in the wr_wait cycle (D2, sampled at the falling edge from the
//                       wr_wait register, so no TG68K-derived logic is in this half-cycle path)
// The address/data/byte enables have had the whole first cycle to settle before WE# falls
// (tSA, tAW, tSD). WE# rises shortly after the rising edge that ends the write, before the
// TG68K-driven address/data change (tHA/tHD >= 0; checked by the SRAM output constraints in
// the XDC). No register-driven pin change happens on that edge (see dma_grant_q).
ODDR #(
    .DDR_CLK_EDGE ("OPPOSITE_EDGE"),
    .INIT         (1'b1),
    .SRTYPE       ("SYNC")
) ram_we_oddr (
    .Q  (ram_we_n_o),
    .C  (mclk),
    .CE (1'b1),
    .D1 (1'b1),
    .D2 (~wr_wait),
    .R  (1'b0),
    .S  (reset_mclk_q)
);

// SRAM OE#: ODDR, like WE#, low for the whole second cycle of a read (rd_wait of a CPU SRAM
// read, or dma_wait) and high otherwise. The decision is made a full cycle ahead:
//   D1 (sampled at the rising edge that starts the cycle): the previous cycle started a CPU
//      SRAM read or was a DMA grant
//   D2 (sampled at the falling edge): the same decision, held in sram_oe_cycle
// OE# goes high early in the cycle after every read, so the SRAM releases the bus (tHZOE <= 5 ns)
// before TG68K-driven write data reaches the pins (read->write turnaround), and it only falls a
// full cycle after the FPGA stops driving write data (write->read turnaround).
// Read timing: OE# falls ~P1 + 1.5-3 ns, so data is valid from OE# by ~P1 + 10 ns (tDOE = 6 ns
// plus board) and must reach the sram_rdata capture at P1 + T/2. This half-cycle path, not tAA
// from the address (valid within ~1 cycle), is what limits mclk (to 39.4 MHz; see the XDC).
wire sram_oe_next = (sram_access && cpu_start && cpu_rd) || dma_grant;
reg  sram_oe_cycle = 1'b0;
always @(posedge mclk)
    sram_oe_cycle <= !reset_mclk_q && sram_oe_next;
ODDR #(
    .DDR_CLK_EDGE ("OPPOSITE_EDGE"),
    .INIT         (1'b1),
    .SRTYPE       ("SYNC")
) ram_oe_oddr (
    .Q  (ram_oe_n_o),
    .C  (mclk),
    .CE (1'b1),
    .D1 (~sram_oe_next),
    .D2 (~sram_oe_cycle),
    .R  (1'b0),
    .S  (reset_mclk_q)
);

// Behavioural simulation only: in hardware the TG68K-driven SRAM pins (combinational) settle
// ~12-25 ns after the rising edge, after WE#/OE# (ODDRs, ~1-3 ns). In zero-delay RTL simulation
// they would change at the edge itself, before the unisim ODDR model (100 ps clock-to-Q), so
// the SRAM model would write to the next address/data and see bus contention that cannot happen
// in hardware. A 10 ns delay (well within the output budget in the XDC) restores the hardware
// ordering (#10 = 10 ns; this file sets its own timescale). Delays are not synthesized.
`ifdef SYNTHESIS
`define SRAM_PIN_DLY
`else
`define SRAM_PIN_DLY #10
`endif
assign `SRAM_PIN_DLY ram_addr_o = sram_access ? cpu_addr[21:1] : p8audio_dma_addr_latched[20:0];
assign `SRAM_PIN_DLY ram_cs_n_o = !(sram_access || dma_access);
// SRAM byte lanes are swapped relative to the 68000 bus to match the ZX Next, which
// maps even byte addresses to the lower byte (LB#, D7:0) and odd addresses to the upper
// byte (UB#, D15:8). The 68000 bus maps even addresses to UDS/D15:8, so without the swap
// an image written to SRAM by the Spectrum side would appear byte-swapped to the CPU.
// UDS (cpu_ds[1], even) -> LB#, LDS (cpu_ds[0], odd) -> UB#; data lanes swapped likewise
// here and in the sram_rdata capture below. Audio DMA reads go through sram_rdata too.
assign `SRAM_PIN_DLY ram_lb_n_o = sram_access ? cpu_ds[1] : !dma_access;
assign `SRAM_PIN_DLY ram_ub_n_o = sram_access ? cpu_ds[0] : !dma_access;
assign `SRAM_PIN_DLY ram_data_io = (sram_access && sys_wr && sram_drive_en) ? {cpu_dout[7:0], cpu_dout[15:8]} : 16'bZZZZZZZZZZZZZZZZ;
`undef SRAM_PIN_DLY

// SRAM read data capture. A CPU SRAM read is 2 cycles (P0 = rising edge starting it, T = period):
//   P0 .. P1   cpu_start cycle: cpu_enable = 0; address/CS#/LB#/UB# reach the pins within
//              ~1 cycle in the worst case; data valid at the FPGA tAA (10 ns) + board later
//   P1 .. P2   rd_wait cycle: OE# low; this register samples at the falling edge, P0 + 1.5T;
//              the CPU then samples cpu_din = sram_rdata at P2 (cpu_enable = 1)
// An audio DMA read has the same shape (dma_grant cycle, then dma_wait cycle, whose
// falling-edge sample is copied to rdata), with the address driven earlier from a register.
// The register runs every falling edge; only the second-cycle sample of a read is used.
// Capturing here splits the path: pins -> sram_rdata is a 2-cycle path (see the XDC), and
// sram_rdata -> TG68K data_in is a half-cycle path inside the FPGA.
always @(negedge mclk) begin
    // When only one byte lane is active, the other lane is undriven (Z).
    // This breaks TG68K so set the inactive byte to 0 to ensure stable data is always present.
    // Lanes swapped (see above): the even byte (CPU D15:8) is on LB# / D7:0.
    sram_rdata[15:8] <= (ram_lb_n_o && !ram_ub_n_o) ? 8'd0 : ram_data_io[7:0];
    sram_rdata[7:0]  <= (ram_ub_n_o && !ram_lb_n_o) ? 8'd0 : ram_data_io[15:8];
end

always @(posedge mclk) begin
    rom_rdata <= bootstrap_rom_mem[cpu_addr[9:1]];  // 9 bits for 1KiB ROM (512 words)
end

// P8 Audio DMA grant: never in the middle of a 2-cycle CPU or DMA read.
// DMA drives the SRAM pins from the start of its grant cycle (register-driven, ~3-5 ns),
// so it must not start on the edge that ends an SRAM write: the address would change
// before WE# rises (tHA). The grant is therefore decided one cycle ahead and held in a
// single flip-flop, so it cannot glitch when several of its conditions change on that edge.
// Grant next cycle if a request is (or will be) latched and next cycle is not:
//   the 2nd cycle of a DMA read (dma_grant now), the 2nd cycle of a CPU read
//   (cpu_start && cpu_rd now), the 2nd cycle of an SRAM write (sram_wr_start now), or the
//   cycle after an SRAM write (wr_wait now).
reg dma_grant_q = 1'b0;
always @(posedge mclk) begin
    if (reset_mclk_q)
        dma_grant_q <= 1'b0;
    else
        dma_grant_q <= bus_run && !dma_grant && (p8audio_dma_req || p8audio_dma_req_latched) &&
                       !(cpu_start && cpu_rd) && !sram_wr_start && !wr_wait;
end
assign dma_grant = dma_grant_q;

// P8 Audio DMA arbiter signals
// DMA read = 2 cycles: dma_grant then dma_wait (see dma_access); rdata <= sram_rdata at the
// end of dma_wait. Acknowledge is a single-cycle pulse in the cycle after dma_wait, when rdata
// is valid (rdata only changes on DMA reads, so it stays valid while the ack is forwarded).
reg p8audio_dma_ack_q = 1'b0;
always @(posedge mclk)
    p8audio_dma_ack_q <= !reset_mclk_q && dma_wait;
assign p8audio_dma_ack = p8audio_dma_ack_q;
assign p8audio_dma_rdata = rdata;

// P8 Audio DMA request capture - latch any request pulse until serviced
// Both p8audio and the bus control logic run on mclk (same clock domain)
always @(posedge mclk) begin
    if (reset_mclk_q) begin
        p8audio_dma_req_latched <= 1'b0;
        p8audio_dma_addr_latched <= 31'd0;
    end else begin
        // Latch request when it goes high
        if (p8audio_dma_req) begin
            p8audio_dma_req_latched <= 1'b1;
            p8audio_dma_addr_latched <= p8audio_dma_addr;
        end
        // Clear latched request in its grant cycle (a new request pulse takes priority)
        else if (dma_grant) begin
            p8audio_dma_req_latched <= 1'b0;
        end
    end
end

// Audio DMA read sequencing. DMA has priority over starting a new CPU access, but never
// interrupts a 2-cycle CPU read already in progress (rd_wait).
always @(posedge mclk) begin
    if (reset_mclk_q || !bus_run)
        dma_wait <= 1'b0;
    else
        dma_wait <= dma_grant;
    // Second DMA cycle: data was latched in sram_rdata at this cycle's falling edge
    if (dma_wait)
        rdata <= sram_rdata;
end

//-------------- user timer -----------------

reg [63:0] utimer_64bit=0;
// CDC synchronizers for utimer_64bit
(* ASYNC_REG = "TRUE" *) reg [63:0] utimer_64bit_d, utimer_64bit_q;
// utimer_64bit is a counter, so a sample taken while it increments can mix old and new
// bits (e.g. a carry seen in some bits only). It changes about once every 40 mclk
// cycles, so, as for da_address, a value is accepted only once it has been seen on two
// consecutive mclk cycles; a torn sample never repeats.
reg [63:0] utimer_64bit_prev;  // mclk domain: previous stage 2
reg [63:0] utimer_64bit_mclk;  // mclk domain: stable value
reg [31:0] utcnt_1mhz_phase=0;
reg utimer_pulse;
// Phase accumulator for 1 MHz from clk_sys = 50 MHz * 26 / 118 = 11.0169491525 MHz
// Increment = (1 / 11.0169491525) * 2^32 = 389850877.637
localparam UTIMER_INC = 33'd389850878;
always @(negedge clk_sys)
begin
    // Add fractional increment, pulse on overflow
    {utimer_pulse, utcnt_1mhz_phase} <= {1'b0, utcnt_1mhz_phase} + UTIMER_INC;

    if (utimer_pulse) begin
        utimer_64bit <= utimer_64bit + 64'd1;
    end
end

//------------------- ESP UART -----------------------------------------

reg  [7:0] esp_din;
wire [7:0] esp_dout;
// CDC synchronizers for esp_dout
(* ASYNC_REG = "TRUE" *) reg [7:0] esp_dout_d, esp_dout_q;
reg esp_r,esp_w=0;
wire esp_rd,esp_dr;
// CDC synchronizers for esp_rd, esp_dr
(* ASYNC_REG = "TRUE" *) reg esp_rd_d, esp_rd_q;
(* ASYNC_REG = "TRUE" *) reg esp_dr_d, esp_dr_q;
// New: ra and wa signals with CDC synchronizers
wire esp_ra, esp_wa;
(* ASYNC_REG = "TRUE" *) reg esp_ra_d, esp_ra_q;
(* ASYNC_REG = "TRUE" *) reg esp_wa_d, esp_wa_q;
reg  [14:0] esp_div=15'd95;  // 95 = 115200 bps

UART esp_uart (
        .Tx  (esp_tx_o),
        .Rx  (esp_rx_i),
        .clk (clk_sys),
        .reset (reset),
        .r (esp_r_q),
        .w (esp_w_q),
        .data_ready (esp_dr),
        .ready (esp_rd),
        .ra (esp_ra),
        .wa (esp_wa),
        .data_in (esp_din_q),
        .data_out (esp_dout),
        .speed (esp_div_q) // 95 = 115200 bps
    );

//------------------- Pi UART -----------------------------------------

reg  [7:0] uart_din;
wire [7:0] uart_dout;
// CDC synchronizers for uart_dout
(* ASYNC_REG = "TRUE" *) reg [7:0] uart_dout_d, uart_dout_q;
reg uart_r, uart_w;
wire uart_rd,uart_dr;
// CDC synchronizers for uart_rd, uart_dr
(* ASYNC_REG = "TRUE" *) reg uart_rd_d, uart_rd_q;
(* ASYNC_REG = "TRUE" *) reg uart_dr_d, uart_dr_q;
// New: ra and wa signals with CDC synchronizers
wire uart_ra, uart_wa;
(* ASYNC_REG = "TRUE" *) reg uart_ra_d, uart_ra_q;
(* ASYNC_REG = "TRUE" *) reg uart_wa_d, uart_wa_q;
reg  [14:0] uart_div=15'd95;  // 95 = 115200 bps

UART uart (
        .Tx  (pi_uart_tx_o),
        .Rx  (pi_uart_rx_i),
        .clk (clk_sys),
        .reset (reset),
        .r (uart_r_q),
        .w (uart_w_q),
        .data_ready (uart_dr),
        .ready (uart_rd),
        .ra (uart_ra),
        .wa (uart_wa),
        .data_in (uart_din_q),
        .data_out (uart_dout),
        .speed (uart_div_q) // 95 = 115200 bps
    );

//------------- SD card -------------------------------------

wire ql_sd_ready;
reg ql_sd_cs0_n_o;
reg ql_sd_cs1_n_o;
// Declare CDC synchronized versions before use
(* ASYNC_REG = "TRUE" *) reg ql_sd_cs0_n_o_d, ql_sd_cs0_n_o_q;
(* ASYNC_REG = "TRUE" *) reg ql_sd_cs1_n_o_d, ql_sd_cs1_n_o_q;
reg [7:0] qlsd_din;
reg [7:0] qlsd_div;
reg ql_sd_w;
wire [7:0] qlsd_data;
// CDC synchronizers for qlsd_data and ql_sd_ready (clk_sys -> mclk)
(* ASYNC_REG = "TRUE" *) reg [7:0] qlsd_data_d, qlsd_data_q;
(* ASYNC_REG = "TRUE" *) reg ql_sd_ready_d, ql_sd_ready_q;

assign sd_cs0_n_o  =  ql_sd_cs0_n_o_q;
assign sd_cs1_n_o  =  ql_sd_cs1_n_o_q;

spi qlsdspi(
    .sclko    (sd_sclk_o),
    .mosi     (sd_mosi_o),
    .miso     (sd_miso_i),
    .clk      (clk_sys),
    .reset    (reset),
    .w        (ql_sd_w_q),
    .readyo   (ql_sd_ready),
    .data_in  (qlsd_din_q),
    .data_out (qlsd_data),
    .divider  (qlsd_div_q)
);

// -------------------------------------------------------------------------
// ---------------- CDC synchronizers for mclk -> clk_sys crossings --------
// -------------------------------------------------------------------------

// ESP UART synchronizers (mclk -> clk_sys)
(* ASYNC_REG = "TRUE" *) reg [7:0] esp_din_d, esp_din_q;
(* ASYNC_REG = "TRUE" *) reg esp_r_d, esp_r_q;
(* ASYNC_REG = "TRUE" *) reg esp_w_d, esp_w_q;
(* ASYNC_REG = "TRUE" *) reg [14:0] esp_div_d, esp_div_q;

// Pi UART synchronizers (mclk -> clk_sys)
(* ASYNC_REG = "TRUE" *) reg [7:0] uart_din_d, uart_din_q;
(* ASYNC_REG = "TRUE" *) reg uart_r_d, uart_r_q;
(* ASYNC_REG = "TRUE" *) reg uart_w_d, uart_w_q;
(* ASYNC_REG = "TRUE" *) reg [14:0] uart_div_d, uart_div_q;

// I2C synchronizers (mclk -> clk_sys)
(* ASYNC_REG = "TRUE" *) reg [7:0] i2c_dout_d, i2c_dout_q;
(* ASYNC_REG = "TRUE" *) reg i2c_rw_d, i2c_rw_q;
(* ASYNC_REG = "TRUE" *) reg i2c_ena_d, i2c_ena_q;

// SD card synchronizers (mclk -> clk_sys)
(* ASYNC_REG = "TRUE" *) reg [7:0] qlsd_din_d, qlsd_din_q;
(* ASYNC_REG = "TRUE" *) reg ql_sd_w_d, ql_sd_w_q;
(* ASYNC_REG = "TRUE" *) reg [7:0] qlsd_div_d, qlsd_div_q;
// ql_sd_cs0_n_o_q and ql_sd_cs1_n_o_q already declared above near SD card section

// DA control synchronizers (mclk -> clk_sys)
// da_start_sys_d and da_start_sys_q already declared above near audio section

// P8 audio PCM synchronizer (clk_pcm -> clk_sys)
(* ASYNC_REG = "TRUE" *) reg signed [P8_PCM_WID-1:0] p8audio_pcm_out_sys_d, p8audio_pcm_out_sys_q;

// Synchronization logic in clk_sys domain
always @(posedge clk_sys) begin
    if (reset) begin
        // ESP UART
        esp_din_d <= 8'd0;
        esp_din_q <= 8'd0;
        esp_r_d <= 1'b0;
        esp_r_q <= 1'b0;
        esp_w_d <= 1'b0;
        esp_w_q <= 1'b0;
        esp_div_d <= 15'd95;
        esp_div_q <= 15'd95;

        // Pi UART
        uart_din_d <= 8'd0;
        uart_din_q <= 8'd0;
        uart_r_d <= 1'b0;
        uart_r_q <= 1'b0;
        uart_w_d <= 1'b0;
        uart_w_q <= 1'b0;
        uart_div_d <= 15'd95;
        uart_div_q <= 15'd95;

        // I2C
        i2c_dout_d <= 8'd0;
        i2c_dout_q <= 8'd0;
        i2c_rw_d <= 1'b1;
        i2c_rw_q <= 1'b1;
        i2c_ena_d <= 1'b0;
        i2c_ena_q <= 1'b0;

        // SD card
        qlsd_din_d <= 8'd0;
        qlsd_din_q <= 8'd0;
        ql_sd_w_d <= 1'b0;
        ql_sd_w_q <= 1'b0;
        qlsd_div_d <= 8'd2;
        qlsd_div_q <= 8'd2;
        ql_sd_cs0_n_o_d <= 1'b1;
        ql_sd_cs0_n_o_q <= 1'b1;
        ql_sd_cs1_n_o_d <= 1'b1;
        ql_sd_cs1_n_o_q <= 1'b1;

        // P8 audio PCM
        p8audio_pcm_out_sys_d <= {P8_PCM_WID{1'b0}};
        p8audio_pcm_out_sys_q <= {P8_PCM_WID{1'b0}};

        // PS/2 LED status CDC (mclk -> clk_sys)
        ps2_led_status_mclk_d <= 3'd0;
        ps2_led_status_mclk_q <= 3'd0;
    end else begin
        // ESP UART
        esp_din_d <= esp_din;
        esp_din_q <= esp_din_d;
        esp_r_d <= esp_r;
        esp_r_q <= esp_r_d;
        esp_w_d <= esp_w;
        esp_w_q <= esp_w_d;
        esp_div_d <= esp_div;
        esp_div_q <= esp_div_d;

        // Pi UART
        uart_din_d <= uart_din;
        uart_din_q <= uart_din_d;
        uart_r_d <= uart_r;
        uart_r_q <= uart_r_d;
        uart_w_d <= uart_w;
        uart_w_q <= uart_w_d;
        uart_div_d <= uart_div;
        uart_div_q <= uart_div_d;

        // I2C
        i2c_dout_d <= i2c_dout;
        i2c_dout_q <= i2c_dout_d;
        i2c_rw_d <= i2c_rw;
        i2c_rw_q <= i2c_rw_d;
        i2c_ena_d <= i2c_ena;
        i2c_ena_q <= i2c_ena_d;

        // SD card
        qlsd_din_d <= qlsd_din;
        qlsd_din_q <= qlsd_din_d;
        ql_sd_w_d <= ql_sd_w;
        ql_sd_w_q <= ql_sd_w_d;
        qlsd_div_d <= qlsd_div;
        qlsd_div_q <= qlsd_div_d;
        ql_sd_cs0_n_o_d <= ql_sd_cs0_n_o;
        ql_sd_cs0_n_o_q <= ql_sd_cs0_n_o_d;
        ql_sd_cs1_n_o_d <= ql_sd_cs1_n_o;
        ql_sd_cs1_n_o_q <= ql_sd_cs1_n_o_d;

        // P8 audio PCM
        p8audio_pcm_out_sys_d <= p8audio_pcm_out;
        p8audio_pcm_out_sys_q <= p8audio_pcm_out_sys_d;

        // PS/2 LED status CDC (mclk -> clk_sys)
        ps2_led_status_mclk_d <= ps2_led_status_mclk;
        ps2_led_status_mclk_q <= ps2_led_status_mclk_d;
    end
end
// -------------------------------------------------------------------------
// ---------------- CDC synchronizers for clk_sys -> mclk crossings --
// -------------------------------------------------------------------------

(* ASYNC_REG = "TRUE" *) reg i2c_busy_d, i2c_busy_q;
(* ASYNC_REG = "TRUE" *) reg i2c_err_d, i2c_err_q;

always @(posedge mclk)
begin
    if (reset_mclk_q) begin
        // Reset CDC synchronizers
        da_address_mclk_d <= 13'd0;
        da_address_mclk_q <= 13'd0;
        da_address_mclk_prev <= 13'd0;
        da_address_mclk <= 13'd0;
        kbd_matrix_d <= 256'd0;
        kbd_matrix_q <= 256'd0;
        kbd_matrix_q_prev <= 256'd0;
        mouse_x_d <= 16'd0;
        mouse_x_q <= 16'd0;
        mouse_y_d <= 16'd0;
        mouse_y_q <= 16'd0;
        mouse_z_d <= 16'd0;
        mouse_z_q <= 16'd0;
        mouse_x_prev <= 16'd0;
        mouse_y_prev <= 16'd0;
        mouse_z_prev <= 16'd0;
        mouse_x_mclk <= 16'd0;
        mouse_y_mclk <= 16'd0;
        mouse_z_mclk <= 16'd0;
        mouse_buttons_d <= 8'd0;
        mouse_buttons_q <= 8'd0;
        mouse_buttons_q_prev <= 8'd0;
        i2c_din_d <= 8'd0;
        i2c_din_q <= 8'd0;
        i2c_busy_d <= 1'd0;
        i2c_busy_q <= 1'd0;
        i2c_err_d <= 1'd0;
        i2c_err_q <= 1'd0;
        esp_dout_d <= 8'd0;
        esp_dout_q <= 8'd0;
        esp_rd_d <= 1'd0;
        esp_rd_q <= 1'd0;
        esp_dr_d <= 8'd0;
        esp_dr_q <= 8'd0;
        esp_ra_d <= 8'd0;
        esp_ra_q <= 8'd0;
        esp_wa_d <= 8'd0;
        esp_wa_q <= 8'd0;
        uart_dout_d <= 8'd0;
        uart_dout_q <= 8'd0;
        uart_rd_d <= 1'd0;
        uart_rd_q <= 1'd0;
        uart_dr_d <= 8'd0;
        uart_dr_q <= 8'd0;
        uart_ra_d <= 8'd0;
        uart_ra_q <= 8'd0;
        uart_wa_d <= 8'd0;
        uart_wa_q <= 8'd0;
        utimer_64bit_d <= 64'd0;
        utimer_64bit_q <= 64'd0;
        utimer_64bit_prev <= 64'd0;
        utimer_64bit_mclk <= 64'd0;
        qlsd_data_d <= 8'd0;
        qlsd_data_q <= 8'd0;
        ql_sd_ready_d <= 1'd0;
        ql_sd_ready_q <= 1'd0;
        js0_d <= 8'd0;
        js0_q <= 8'd0;
        js0_q_prev <= 8'd0;
        js1_d <= 8'd0;
        js1_q <= 8'd0;
        js1_q_prev <= 8'd0;
    end else begin
        da_address_mclk_d <= da_address;
        da_address_mclk_q <= da_address_mclk_d;
        da_address_mclk_prev <= da_address_mclk_q;
        if (da_address_mclk_q == da_address_mclk_prev)
            da_address_mclk <= da_address_mclk_q;
        kbd_matrix_d <= kbd_matrix;
        kbd_matrix_q <= kbd_matrix_d;
        kbd_matrix_q_prev <= kbd_matrix_q;
        mouse_x_d <= mouse_x_raw;
        mouse_x_q <= mouse_x_d;
        mouse_y_d <= mouse_y_raw;
        mouse_y_q <= mouse_y_d;
        mouse_z_d <= mouse_z_raw;
        mouse_z_q <= mouse_z_d;
        mouse_x_prev <= mouse_x_q;
        mouse_y_prev <= mouse_y_q;
        mouse_z_prev <= mouse_z_q;
        if (mouse_x_q == mouse_x_prev) mouse_x_mclk <= mouse_x_q;
        if (mouse_y_q == mouse_y_prev) mouse_y_mclk <= mouse_y_q;
        if (mouse_z_q == mouse_z_prev) mouse_z_mclk <= mouse_z_q;
        mouse_buttons_d <= mouse_buttons_raw;
        mouse_buttons_q <= mouse_buttons_d;
        mouse_buttons_q_prev <= mouse_buttons_q;
        i2c_din_d <= i2c_din;
        i2c_din_q <= i2c_din_d;
        i2c_busy_d <= i2c_busy;
        i2c_busy_q <= i2c_busy_d;
        i2c_err_d <= i2c_err;
        i2c_err_q <= i2c_err_d;
        esp_dout_d <= esp_dout;
        esp_dout_q <= esp_dout_d;
        esp_rd_d <= esp_rd;
        esp_rd_q <= esp_rd_d;
        esp_dr_d <= esp_dr;
        esp_dr_q <= esp_dr_d;
        esp_ra_d <= esp_ra;
        esp_ra_q <= esp_ra_d;
        esp_wa_d <= esp_wa;
        esp_wa_q <= esp_wa_d;
        uart_dout_d <= uart_dout;
        uart_dout_q <= uart_dout_d;
        uart_rd_d <= uart_rd;
        uart_rd_q <= uart_rd_d;
        uart_dr_d <= uart_dr;
        uart_dr_q <= uart_dr_d;
        uart_ra_d <= uart_ra;
        uart_ra_q <= uart_ra_d;
        uart_wa_d <= uart_wa;
        uart_wa_q <= uart_wa_d;
        utimer_64bit_d <= utimer_64bit;
        utimer_64bit_q <= utimer_64bit_d;
        utimer_64bit_prev <= utimer_64bit_q;
        if (utimer_64bit_q == utimer_64bit_prev)
            utimer_64bit_mclk <= utimer_64bit_q;
        qlsd_data_d <= qlsd_data;
        qlsd_data_q <= qlsd_data_d;
        ql_sd_ready_d <= ql_sd_ready;
        ql_sd_ready_q <= ql_sd_ready_d;
        js0_d <= js0;
        js0_q <= js0_d;
        js0_q_prev <= js0_q;
        js1_d <= js1;
        js1_q <= js1_d;
        js1_q_prev <= js1_q;
    end
end

// CDC synchronizer for video_vs (clk_video -> mclk)
always @(posedge mclk) begin
    video_vs_mclk_d <= video_vs;
    video_vs_mclk_q <= video_vs_mclk_d;
end

// -------------------------------------------------------------------------
// ---------------- Memory mapped ports ------------------------------------
// -------------------------------------------------------------------------

reg [63:0] utimer_latched;     // Latched value for atomic reads
reg [31:0] kbd_event_latched = 32'd0;  // Key event latched by the event queue high-word read
reg [1:0]  utimer_last_slice;  // Track last read slice
reg [31:0] debug_reg;

always @(posedge mclk)
begin
    kbd_queue_pop_req <= 1'b0;

    if (!reset_mclk_q && memio_go && memio_rd && cpu_rd) begin  // read memory mapped ports
        if (cpu_addr[8] == 1'b0) begin
            //--------------- QLSD --------------------------------------------------
            if (cpu_addr[7:1]==ADDR_SDSPI_DATA_OUT[7:1] && cpu_rd ) memio_out <= {qlsd_data_q, qlsd_data_q };
            if (cpu_addr[7:1]==ADDR_SDSPI_READY[7:1] && cpu_rd ) memio_out <= {7'd0, ql_sd_ready_q, 7'd0, ql_sd_ready_q};
            //--------------- reset ----------------------------------
            if (cpu_addr[7:1]==ADDR_RESET_REQ[7:1] && cpu_rd) memio_out <= {6'd0, reset_type_mclk_q, 6'd0, reset_type_mclk_q};
            // ------------ video ----------------------------------------------------
            if (cpu_addr[7:1]==ADDR_VFRONTREQ[7:1] && cpu_rd) memio_out <= {7'b0, vfront, 7'b0, vfront};
            if (cpu_addr[7:1]==ADDR_SCREEN_TRANSFORM[7:1] && cpu_rd) memio_out <= {screen_transform_sys, screen_transform_sys};
            if (cpu_addr[7:1]==ADDR_HIGH_COLOR_MODE[7:1] && cpu_rd) memio_out <= {high_color_mode_sys, high_color_mode_sys};
            //--------------- overlay ----------------------------------
            if (cpu_addr[7:1]==ADDR_OVERLAY_CONTROL[7:1] && cpu_rd) memio_out <= {overlay_ctrl_sys, overlay_ctrl_sys};
            //-------------- Build Info --------------------------------------------------
            if (cpu_addr[7:1]==ADDR_BUILD_TIMESTAMP_HI[7:1] && cpu_rd) memio_out <= build_timestamp[31:16];
            if (cpu_addr[7:1]==ADDR_BUILD_TIMESTAMP_LO[7:1] && cpu_rd) memio_out <= build_timestamp[15:0];
            if (cpu_addr[7:1]==ADDR_HW_VERSION_HI[7:1] && cpu_rd) memio_out <= VERSION[31:16];
            if (cpu_addr[7:1]==ADDR_HW_VERSION_LO[7:1] && cpu_rd) memio_out <= VERSION[15:0];
            //--------------- I2C --------------------------------------------------
            if (cpu_addr[7:1]==ADDR_I2C_DATA[7:1] && cpu_rd ) memio_out <= {i2c_din_q,i2c_din_q};
            if (cpu_addr[7:1]==ADDR_I2C_STATUS[7:1] && cpu_rd ) memio_out <= { 14'b0, i2c_err_q, i2c_busy_q };
            //-------------- ESP UART ----------------------------------------------------------
            if (cpu_addr[7:1]==ADDR_ESP_DATA[7:1] && cpu_rd) memio_out <= {esp_dout_q,esp_dout_q};
            if (cpu_addr[7:1]==ADDR_ESP_CTRL[7:1] && cpu_rd) memio_out <= {4'b0,esp_wa_q,esp_ra_q,esp_rd_q,esp_dr_q, 4'b0,esp_wa_q,esp_ra_q,esp_rd_q,esp_dr_q};
            //-------------- Pi UART ----------------------------------------------------------
            if (cpu_addr[7:1]==ADDR_UART_DATA[7:1] && cpu_rd) memio_out <= {uart_dout_q,uart_dout_q};
            if (cpu_addr[7:1]==ADDR_UART_CTRL[7:1] && cpu_rd) memio_out <= {4'b0,uart_wa_q,uart_ra_q,uart_rd_q,uart_dr_q, 4'b0,uart_wa_q,uart_ra_q,uart_rd_q,uart_dr_q};
            //------------- User timers (64-bit 1MHz) -------------------------
            // Reading any of the upper 3 words latches the current timer value
            // Subsequent reads of lower words use the latched value
            if (cpu_addr[7:1]==ADDR_UTIMER_1MHZ_6348[7:1] && cpu_rd) begin
                utimer_latched <= utimer_64bit_mclk;
                utimer_last_slice <= 2'd0;
                memio_out <= utimer_64bit_mclk[63:48];
            end
            if (cpu_addr[7:1]==ADDR_UTIMER_1MHZ_4732[7:1] && cpu_rd) begin
                if (utimer_last_slice != 2'd0) begin
                    utimer_latched <= utimer_64bit_mclk;
                    memio_out <= utimer_64bit_mclk[47:32];
                end else begin
                    memio_out <= utimer_latched[47:32];
                end
                utimer_last_slice <= 2'd1;
            end
            if (cpu_addr[7:1]==ADDR_UTIMER_1MHZ_3116[7:1] && cpu_rd) begin
                if (utimer_last_slice != 2'd1) begin
                    utimer_latched <= utimer_64bit_mclk;
                    memio_out <= utimer_64bit_mclk[31:16];
                end else begin
                    memio_out <= utimer_latched[31:16];
                end
                utimer_last_slice <= 2'd2;
            end
            if (cpu_addr[7:1]==ADDR_UTIMER_1MHZ_1500[7:1] && cpu_rd) begin
                if (utimer_last_slice != 2'd2) begin
                    utimer_latched <= utimer_64bit_mclk;
                    memio_out <= utimer_64bit_mclk[15:0];
                end else begin
                    memio_out <= utimer_latched[15:0];
                end
                utimer_last_slice <= 2'd3;
            end
            //------------- digital audio -----------------------------
            if (cpu_addr[7:1]==ADDR_DA_CONTROL[7:1] && cpu_rd) memio_out <= {3'd0,da_address_mclk};
            //------------- debug registers ------------------------------
            if (cpu_addr[7:1]==ADDR_DEBUG_REG_HI[7:1] && cpu_rd) memio_out <= debug_reg[31:16];
            if (cpu_addr[7:1]==ADDR_DEBUG_REG_LO[7:1] && cpu_rd) memio_out <= debug_reg[15:0];
            //------------- keyboard -----------------------------
            if (cpu_addr[7:5]==ADDR_KEYBOARD_MATRIX[7:5] && cpu_rd) memio_out <= {kbd_matrix_q[{cpu_addr[4:1], 4'b0} +: 8], kbd_matrix_q[{cpu_addr[4:1], 4'b1000} +: 8]};
            //------------- keyboard event queue -----------------
            // A 32-bit read is two bus reads, high word first. The high-word read
            // latches the event at the head of the queue (0 if empty), and the
            // low-word read returns the rest of that same event and pops it, so an
            // event pushed between the two halves is neither torn nor lost.
            if (cpu_addr[7:1]==ADDR_KEY_EVENT_QUEUE_HI[7:1] && cpu_rd) begin
                memio_out <= kbd_queue_data[31:16];
                kbd_event_latched <= kbd_queue_data;
            end
            if (cpu_addr[7:1]==ADDR_KEY_EVENT_QUEUE_LO[7:1] && cpu_rd) begin
                memio_out <= kbd_event_latched[15:0];
                kbd_queue_pop_req <= (kbd_event_latched != 32'd0);
                kbd_event_latched <= 32'd0;
            end
            //------------- latching keyboard (btnp) ----------------
            if (cpu_addr[7:5]==ADDR_KEYBOARD_MATRIX_LATCHED[7:5] && cpu_rd) memio_out <= {kbd_matrix_latched[{cpu_addr[4:1], 4'b0} +: 8], kbd_matrix_latched[{cpu_addr[4:1], 4'b1000} +: 8]};
            //------------- joystick -----------------------------
            if (cpu_addr[7:1]==ADDR_JOYSTICK0[7:1] && cpu_rd) memio_out <= {js0_q, js0_q};
            if (cpu_addr[7:1]==ADDR_JOYSTICK1[7:1] && cpu_rd) memio_out <= {js1_q, js1_q};
            //------------- latching joystick (btnp) -------------
            if (cpu_addr[7:1]==ADDR_JOYSTICK0_LATCHED[7:1] && cpu_rd) memio_out <= {js0_latched, js0_latched};
            if (cpu_addr[7:1]==ADDR_JOYSTICK1_LATCHED[7:1] && cpu_rd) memio_out <= {js1_latched, js1_latched};
            //------------- mouse (16-bit accumulators) ----------
            if (cpu_addr[7:1]==ADDR_MOUSE_X[7:1] && cpu_rd) memio_out <= mouse_x_mclk;
            if (cpu_addr[7:1]==ADDR_MOUSE_Y[7:1] && cpu_rd) memio_out <= mouse_y_mclk;
            if (cpu_addr[7:1]==ADDR_MOUSE_Z[7:1] && cpu_rd) memio_out <= mouse_z_mclk;
            if (cpu_addr[7:1]==ADDR_MOUSE_BUTTONS[7:1] && cpu_rd) memio_out <= {mouse_buttons_q, mouse_buttons_q};
            if (cpu_addr[7:1]==ADDR_MOUSE_BUTTONS_LATCHED[7:1] && cpu_rd) memio_out <= {mouse_buttons_latched, mouse_buttons_latched};
        end else begin
            //------------- P8 Audio ----------------------------- h800100-h8001FF
            if (cpu_rd) memio_out <= p8audio_dout;
        end
    end
end

always @(posedge mclk)
begin
    if (reset_mclk_q) begin
        kbd_matrix_latched <= 256'd0;
        js0_latched <= 8'd0;
        js1_latched <= 8'd0;
        mouse_buttons_latched <= 8'd0;
        vsync_irq_enable <= 1'b0;
        cpu_shutdown <= 1'b0;  // Clear shutdown flag on reset
        reset_request_toggle_mclk <= 1'b0;
        rom_overlay_enabled <= 1'b1;
        i2c_ena <= 1'b0;
        i2c_rw <= 1'b1;
        vfrontreq <= 1'b0;
        ql_sd_w <= 1'b0;
        ql_sd_cs0_n_o <= 1'b1;
        ql_sd_cs1_n_o <= 1'b1;
        qlsd_din <= 8'd0;
        qlsd_div <= 8'd2;
        da_start <= 1'b0;
        da_mono <= 1'b0;
        volume_control <= 8'h80;
        kbd_matrix_latched <= 256'd0;
        js0_latched <= 8'd0;
        js1_latched <= 8'd0;
        mouse_buttons_latched <= 8'd0;
        post_code_cpu <= 6'd3;
        uart_div <= 15'd95;
        esp_div <= 15'd95;
    end else begin
        // Latching input: only latch newly pressed keys/buttons (rising edge detection)
        // Only set bits that are high in current state but were low in previous state
        kbd_matrix_latched <= kbd_matrix_latched | (kbd_matrix_q & ~kbd_matrix_q_prev);
        js0_latched <= js0_latched | (js0_q & ~js0_q_prev);
        js1_latched <= js1_latched | (js1_q & ~js1_q_prev);
        mouse_buttons_latched <= mouse_buttons_latched | (mouse_buttons_q & ~mouse_buttons_q_prev);
    end
    kbd_queue_clear_req <= 1'b0;
    vsync_ack <= 1'b0;

    if (!reset_mclk_q && memio_go && memio_rd && cpu_wr && !cpu_shutdown) begin
        // Default: clear vsync_ack, will be set on write to h80000F
        if (cpu_addr[8] == 1'b0) begin
            // ------------  ql-sd io -------------------------------------------------
            if (cpu_addr[7:1]==ADDR_SDSPI_DATA_IN[7:1] && cpu_wr ) qlsd_din <= cpu_dout[7:0];
            if (cpu_addr[7:1]==ADDR_SDSPI_WRITE_ENABLE[7:1] && cpu_wr ) ql_sd_w <= cpu_dout[0];
            if (cpu_addr[7:1]==ADDR_SDSPI_DIVIDER[7:1] && cpu_wr ) qlsd_div <= cpu_dout[7:0];
            if (cpu_addr[7:1]==ADDR_SDSPI_CHIP_SELECT[7:1] && cpu_wr ) begin ql_sd_cs0_n_o <= cpu_dout[0]; ql_sd_cs1_n_o <= cpu_dout[1]; end
            //------------- post code -------------------------------------------------------
            if (cpu_addr[7:1]==ADDR_POST_CODE[7:1] && cpu_wr) post_code_cpu <= cpu_dout[13:8];
            //--------------- reset ----------------------------------
            if (cpu_addr[7:1]==ADDR_RESET_REQ[7:1] && cpu_wr) begin
                if (cpu_dout[15:8] == 8'hFF) begin
                    // Shutdown request: disable CPU permanently until next reset
                    cpu_shutdown <= 1'b1;
                end else begin
                    // Normal reset request
                    reset_request_toggle_mclk <= ~reset_request_toggle_mclk;
                end
            end
            // ------------ video ----------------------------------------------------
            if (cpu_addr[7:1]==ADDR_VFRONTREQ[7:1] && cpu_wr) begin
                vfrontreq <= cpu_dout[0];
                //$display("[%d] VFRONTREQ WRITE: vfrontreq_req=%b (current vfront=%b)", $time, cpu_dout[0], vfront);
            end
            if (cpu_addr[7:1]==ADDR_VBLANK_INTR_CTRL[7:1] && cpu_wr) begin
                vsync_ack <= 1'b1;
                vsync_irq_enable <= cpu_dout[0];
            end

            if (cpu_addr[7:1]==ADDR_SCREEN_TRANSFORM[7:1] && cpu_wr) screen_transform_sys <= cpu_dout[7:0];
            if (cpu_addr[7:1]==ADDR_HIGH_COLOR_MODE[7:1] && cpu_wr) high_color_mode_sys <= cpu_dout[7:0];
            //--------------- overlay ----------------------------------
            if (cpu_addr[7:1]==ADDR_OVERLAY_CONTROL[7:1] && cpu_wr) overlay_ctrl_sys <= cpu_dout[7:0];
            // ------------ parameters -------------------------------------------------------
            if (cpu_addr[7:1]==ADDR_PARAMS[7:1] && cpu_wr) params <= cpu_dout;
            //-------------- RTC -------------------------------------------------------
            if (cpu_addr[7:1]==ADDR_I2C_DATA[7:1] && cpu_wr ) i2c_dout <= cpu_dout[7:0];
            if (cpu_addr[7:1]==ADDR_I2C_CTRL[7:1] && cpu_wr ) begin i2c_rw <= cpu_dout[1];  i2c_ena <= cpu_dout[0]; end
            //-------------- UART ------------------------------------------------------
            if (cpu_addr[7:1]==ADDR_UART_CTRL[7:1] && cpu_wr) begin uart_r <= cpu_dout[1]; uart_w <= cpu_dout[0]; end
            if (cpu_addr[7:1]==ADDR_UART_DATA[7:1] && cpu_wr) begin uart_din <= cpu_dout[7:0]; end
            // ---------- UART baud rate divider  ------------------------------------------------------
            if (cpu_addr[7:1]==ADDR_UART_BAUD_DIV[7:1] && cpu_wr ) begin uart_div <= cpu_dout[14:0]; end
            //-------------- ESP UART ------------------------------------------------------
            if (cpu_addr[7:1]==ADDR_ESP_CTRL[7:1] && cpu_wr) begin esp_r <= cpu_dout[1]; esp_w <= cpu_dout[0]; end
            if (cpu_addr[7:1]==ADDR_ESP_DATA[7:1] && cpu_wr) begin esp_din <= cpu_dout[7:0]; end
            // ---------- esp baud rate divider  ------------------------------------------------------
            if (cpu_addr[7:1]==ADDR_ESP_BAUD_DIV[7:1] && cpu_wr ) begin esp_div <= cpu_dout[14:0]; end
            // --------------- digital audio -----------------------------------------------------------
            if (cpu_addr[7:1]==ADDR_DA_CONTROL[7:1] && cpu_wr ) begin da_start <= cpu_dout[0]; da_mono<= cpu_dout[8]; end
            if (cpu_addr[7:1]==ADDR_DA_PERIOD[7:1] && cpu_wr ) begin da_period <= cpu_dout; end
            //-------------- volume control ------------------------------------------------------------
            if (cpu_addr[7:1]==ADDR_VOLUME_CONTROL[7:1] && cpu_wr ) volume_control <= cpu_dout;
            //------------- ROM overlay control ---------------------------------------------------------
            if (cpu_addr[7:1]==ADDR_ROM_OVERLAY_CONTROL[7:1] && cpu_wr) rom_overlay_enabled <= !cpu_dout[0];
            //------------- keyboard event queue clear ----------------
            if (cpu_addr[7:1]==ADDR_KEY_EVENT_QUEUE_LO[7:1] && cpu_wr) begin kbd_queue_clear_req <= 1'b1; end
            //------------- PS/2 keyboard LED status (write-only) ----------------
            if (cpu_addr[7:1]==ADDR_PS2_LED_STATUS[7:1] && cpu_wr) begin
                ps2_led_status_mclk <= cpu_dout[2:0];
            end
            //------------- latching keyboard clear (btnp)
            if (cpu_addr[7:5]==ADDR_KEYBOARD_MATRIX_LATCHED[7:5] && cpu_wr && !cpu_ds[0]) begin
                kbd_matrix_latched[{cpu_addr[4:1], 4'b1000} +: 8] <= kbd_matrix_latched[{cpu_addr[4:1], 4'b1000} +: 8] & ~cpu_dout[7:0];
            end
            if (cpu_addr[7:5]==ADDR_KEYBOARD_MATRIX_LATCHED[7:5] && cpu_wr && !cpu_ds[1]) begin
                kbd_matrix_latched[{cpu_addr[4:1], 4'b0} +: 8] <= kbd_matrix_latched[{cpu_addr[4:1], 4'b0} +: 8] & ~cpu_dout[15:8];
            end
            //------------- latching joystick clear (btnp) ----------
            if (cpu_addr[7:1]==ADDR_JOYSTICK1_LATCHED[7:1] && cpu_wr) begin
                js1_latched <= js1_latched & ~cpu_dout[7:0];
            end
            if (cpu_addr[7:1]==ADDR_JOYSTICK0_LATCHED[7:1] && cpu_wr) begin
                js0_latched <= js0_latched & ~cpu_dout[15:8];
            end
            //------------- latching mouse buttons clear (btnp) -----
            if (cpu_addr[7:1]==ADDR_MOUSE_BUTTONS_LATCHED[7:1] && cpu_wr) begin
                mouse_buttons_latched <= mouse_buttons_latched & ~cpu_dout[15:8];
            end
            //------------------ debug ------------------------------
            if (cpu_addr[7:1]==ADDR_DEBUG_REG_HI[7:1] && cpu_wr) begin
                debug_reg[31:16] <= cpu_dout;
                $display("Debug reg hi write: %h at time %t, debug reg is now %h (%d / %d)", cpu_dout, $time, {cpu_dout, debug_reg[15:0]}, {cpu_dout, debug_reg[15:0]}, $signed({cpu_dout, debug_reg[15:0]}));
            end
            if (cpu_addr[7:1]==ADDR_DEBUG_REG_LO[7:1] && cpu_wr) begin
                debug_reg[15:0]  <= cpu_dout;
                $display("Debug reg lo write: %h at time %t, debug reg is now %h (%d / %d)", cpu_dout, $time, {debug_reg[31:16], cpu_dout}, {debug_reg[31:16], cpu_dout}, $signed({debug_reg[31:16], cpu_dout}));
            end
        end
    end
end

//------------- HDMI -------------------------------------


wire [9:0] ored,ogreen,oblue;
wire [3:0] tmds_out_p,tmds_out_n;
wire [15:0] pcm_audio_L,pcm_audio_R;  // clk65 domain

// CDC synchronizers for video signals (p8video clk_video domain -> HDMI clk65 domain)
(* ASYNC_REG = "TRUE" *) reg [7:0] video_r_d, video_r_q;  // clk65 domain
(* ASYNC_REG = "TRUE" *) reg [7:0] video_g_d, video_g_q;  // clk65 domain
(* ASYNC_REG = "TRUE" *) reg [7:0] video_b_d, video_b_q;  // clk65 domain
(* ASYNC_REG = "TRUE" *) reg iblank_d, iblank_q;  // clk65 domain
(* ASYNC_REG = "TRUE" *) reg video_hs_d, video_hs_q;  // clk65 domain
(* ASYNC_REG = "TRUE" *) reg video_vs_d, video_vs_q;  // clk65 domain

// P8 audio PCM synchronizer (clk_pcm -> clk65)
(* ASYNC_REG = "TRUE" *) reg signed [P8_PCM_WID-1:0] p8audio_pcm_out_65_d, p8audio_pcm_out_65_q;  // clk65 domain

always @(posedge clk65) begin
    // Video signals (clk_video -> clk65)
    if (reset65_q) begin
        video_r_d <= 8'd0;
        video_r_q <= 8'd0;
        video_g_d <= 8'd0;
        video_g_q <= 8'd0;
        video_b_d <= 8'd0;
        video_b_q <= 8'd0;
        iblank_d <= 1'b0;
        iblank_q <= 1'b0;
        video_hs_d <= 1'b0;
        video_hs_q <= 1'b0;
        video_vs_d <= 1'b0;
        video_vs_q <= 1'b0;
        p8audio_pcm_out_65_d <= {(P8_PCM_WID){1'b0}};
        p8audio_pcm_out_65_q <= {(P8_PCM_WID){1'b0}};
    end else begin
        video_r_d <= video_r;
        video_r_q <= video_r_d;
        video_g_d <= video_g;
        video_g_q <= video_g_d;
        video_b_d <= video_b;
        video_b_q <= video_b_d;
        iblank_d <= iblank;
        iblank_q <= iblank_d;
        video_hs_d <= video_hs;
        video_hs_q <= video_hs_d;
        video_vs_d <= video_vs;
        video_vs_q <= video_vs_d;

        // P8 audio PCM (clk_pcm -> clk65)
        p8audio_pcm_out_65_d <= p8audio_pcm_out;
        p8audio_pcm_out_65_q <= p8audio_pcm_out_65_d;
    end
end

// VGA outputs use clk65 domain CDC synchronizers
assign vsync_o = video_vs_q;
assign hsync_o = video_hs_q;
//assign csync_o = vga_csync;

assign rgb_r_o = video_r_q[7:4];
assign rgb_g_o = video_g_q[7:4];
assign rgb_b_o = video_b_q[7:4];

// Convert signed P8 audio to unsigned (MSB flip - equivalent to adding 2048 for 12-bit)
// Signed range: [-2048, 2047] -> Unsigned range: [0, 4095]
// Flip the MSB (bit 11 for 12-bit) to convert between signed and unsigned
wire [P8_PCM_WID-1:0] p8audio_unsigned = p8audio_pcm_out_65_q ^ {1'b1, {(P8_PCM_WID-1){1'b0}}};

// Audio mixing
wire [15:0] da_audio_l_raw = da_mono_65_q ? da_data : {da_data[7:0], 8'd0};
wire [15:0] da_audio_r_raw = da_mono_65_q ? da_data : {da_data[15:8], 8'd0};
wire [15:0] da_audio_l = da_playing ? da_audio_l_raw : 16'd0;
wire [15:0] da_audio_r = da_playing ? da_audio_r_raw : 16'd0;
// P8 audio is mono, send to both channels
wire [15:0] p8audio_extended = {p8audio_unsigned, {(16-P8_PCM_WID){1'b0}}};
// Mix digital audio with P8 audio
wire [15:0] mixed_l = da_audio_l + p8audio_extended;
wire [15:0] mixed_r = da_audio_r + p8audio_extended;
wire [23:0] mixed_l_extended = {8'd0, mixed_l};
wire [23:0] mixed_r_extended = {8'd0, mixed_r};

// Apply volume scaling to the combined audio
assign pcm_audio_L = (mixed_l_extended * volume_control_65_q) >> 8;
assign pcm_audio_R = (mixed_r_extended * volume_control_65_q) >> 8;

hdmi_out_xilinx hdmiqout (
    .clock_pixel_i     (clk65),
    .clock_tmds_i      (clk_tmds),
    .red_i    (ored),
    .green_i    (ogreen),
    .blue_i    (oblue),
    .tmds_out_p (hdmi_p_o),
    .tmds_out_n (hdmi_n_o)
);

// FREQ/CTS must match the actual pixel clock: CTS = f_pixel * N / (128 * 48 kHz)
// = 65 MHz * 6144 / 6144000 = 65000 (the defaults were for an old 64.706 MHz clock).
hdmi #(.FREQ(65000000), .FS(48000), .CTS(65000), .N(6144)) hdmi (
    .I_CLK_PIXEL (clk65),
    .I_R             ( video_r_q ),
    .I_G             ( video_g_q ),
    .I_B             ( video_b_q ),
    .I_BLANK            ( iblank_q ),
    .I_HSYNC            ( video_hs_q ),
    .I_VSYNC          ( video_vs_q ),
    .I_AUDIO_ENABLE ( 1'b1 ),
    .I_AUDIO_PCM_L   ( pcm_audio_L ),
    .I_AUDIO_PCM_R    ( pcm_audio_R ),
    .O_RED     (ored),
    .O_GREEN (ogreen),
    .O_BLUE    (oblue)
    );

endmodule



