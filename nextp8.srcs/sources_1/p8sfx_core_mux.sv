//==============================================================
// p8sfx_core_mux.sv
// Time-multiplexed SFX/waveform generator core
// 8x context switching: 4 voices x 2 instruments (MAIN + CUSTOM)
//
// Clock: clk_pcm_16x (352.8 kHz) with pcm_8x_ce on every other edge: the enabled
//        edges (176.4 kHz) step the 8-way time division multiplexing, and the
//        edges between them compute the base waveform sample for the next
//        context, so one waveform generator serves both base and detune
//        clk_sys (nominally 33 MHz) for DMA and control
//
// Copyright (C) 2025-2026 Chris January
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
//==============================================================
`timescale 1ns/1ps
`default_nettype wire

module p8sfx_core_mux #(
    parameter PCM_WID = 12                    // Final PCM output width (S<PCM_WID>F<PCM_WID-1>)
) (
    // Clocks & Reset
    input         clk_sys,                    // System clock for DMA (33 MHz)
    input         clk_pcm_16x,                // 16x PCM sample clock (352.8 kHz)
    input         pcm_8x_ce,                  // clk_pcm_16x: high on alternate edges (176.4 kHz)
    input         resetn_sys,                 // Active-low reset synchronized to clk_sys
    input         resetn_pcm_8x,              // Active-low reset, changes only on pcm_8x_ce edges

    // Control (clk_sys domain)
    input         run,                        // clk_sys: Global run enable
    input  [31:0] base_addr,                  // clk_sys: SFX base address (e.g., 0x3200)

    // Per-context trigger inputs (clk_sys domain) - 4 MAIN contexts (contexts 1,3,5,7)
    input  [5:0]  sfx_index_in [0:3],         // clk_sys: SFX slot to play (0-63) for each MAIN context
    input  [5:0]  sfx_offset [0:3],           // clk_sys: Starting note offset (0-31)
    input  [15:0] sfx_length [0:3],           // clk_sys: Number of notes to play (0=until end/loop)
    input  [3:0]  play_strobe,                // clk_sys: 1-cycle pulse per MAIN context to load & start
    input  [3:0]  force_stop,                 // clk_sys: 1-cycle pulse to hard stop
    input  [3:0]  force_release,              // clk_sys: 1-cycle pulse to release from looping

    // Status outputs per MAIN context (clk_pcm_16x domain)
    output wire [3:0] voice_busy,             // clk_pcm_16x: High while each MAIN context is playing
    output reg [3:0]  sfx_done,               // clk_pcm_16x: 1-cycle pulse when SFX completes
    output reg [3:0]  sfx_pass_done,          // clk_pcm_16x: 1-cycle pulse when 32 notes have been played
    output reg [3:0]  looping,                // clk_pcm_16x: Loop status per MAIN context

    // DMA client (clk_sys domain) - shared across all contexts
    output reg [30:0] dma_addr,               // clk_sys: DMA address (word address)
    output reg        dma_req,                // clk_sys: DMA request
    input      [15:0] dma_rdata,              // clk_sys: DMA read data
    input             dma_ack,                // clk_sys: DMA acknowledge

    // PCM output (clk_pcm_16x domain) - 4 MAIN contexts (contexts 1,3,5,7)
    output reg signed [PCM_WID-1:0] pcm_out [0:3],    // clk_pcm_16x: PCM output per MAIN context

    // Status exports per MAIN context (clk_pcm_16x domain)
    output reg [5:0] stat_sfx_index [0:3],    // clk_pcm_16x: Current SFX index per MAIN context
    output reg [5:0] stat_note_index [0:3],   // clk_pcm_16x: Current note index per MAIN context

    // Hardware FX bytes (clk_sys domain inputs, CDC'd internally)
    input [7:0] hwfx_5f40, hwfx_5f41, hwfx_5f42, hwfx_5f43
);


//==============================================================
// PCM Chain Bit-Width Constants
//==============================================================
// Waveform generation internal precision
localparam WAVE_WID = 22;   // S22F18: total width for internal waveform math
localparam WAVE_PRC = 18;   // S22F18: fractional bits

// Phase accumulator width (wraps at 110 * 2^18)
localparam PHASE_WID = 29; // U25F18: phase accumulator width
localparam PHASE_PRC = WAVE_PRC;
localparam [PHASE_WID-1:0] PHASE_ACC_MAX = 110 << PHASE_PRC;

// Final PCM output width (derived from module parameter PCM_WID)
localparam PCM_PRC  = PCM_WID - 1;  // Fractional bits

// Sample width throughout the processing chain (waveform_gen output through post-processing)
localparam SAMP_WID = PCM_WID;  // total width
localparam SAMP_PRC = PCM_PRC;  // fractional bits

// Effective volume width (cur_vol << VOL_PRC)
localparam VOL_WID = 8;    // U8F5: total width for eff_vol
localparam VOL_PRC = 5;    // U8F5: fractional bits (shift from 3-bit cur_vol)
// Volume divisor: max eff_vol = ((2^(VOL_WID-VOL_PRC))-1) << VOL_PRC
localparam signed [VOL_WID:0] VOL_DIVISOR = ((1 << (VOL_WID - VOL_PRC)) - 1) << VOL_PRC;

// Phase increment (eff_inc, base_inc, detune_inc)
localparam INC_WID  = PHASE_PRC;  // U18F18: phase increment total width
localparam INC_PRC  = PHASE_PRC;  // Phase increment precision (= waveform phase precision)

// Phase multiplier (phase_mult, for custom instrument pitch scaling)
localparam PMUL_WID = 18;        // U18F12: phase multiplier total width
localparam PMUL_PRC = 12;        // U18F12: phase multiplier fractional bits

// Vibrato working precision (vib_temp, vibrato_alpha in calculate_eff_inc)
localparam VIB_WID  = 12;        // S12F11: vibrato temp/alpha total width
localparam VIB_PRC  = 11;        // S12F11: vibrato fractional bits

// Note offset interpolation (note_offset, note_offset_lut)
localparam NOFF_WID     = 24;    // U24F24: note offset total width
localparam NOFF_PRC     = NOFF_WID; // U24F24: note offset fractional bits
localparam NOFF_LUT_WID = NOFF_WID - 7;  // LUT stores top bits, zero-padded on load

// Pitch LUT entry width (pitch_phase_inc)
localparam PITCH_WID = 15;       // U15F(INC_PRC): pitch table entry width

// LFSR register width (noise generation)
localparam LFSR_WID  = 16;       // U16: Galois LFSR width

// Brown noise state
localparam BROWN_WID = INC_WID + 1;  // S19F18: brown noise total width
localparam BROWN_PRC = INC_PRC;       // Brown noise precision (= phase precision)

// Dampen filter alpha
localparam DAMP_WID  = 8;        // U8F8: damp alpha total width
localparam DAMP_PRC  = 8;        // U8F8: damp alpha fractional bits

// Saturation limits for PCM mixing (SAMP_WID+1 bits wide)
localparam signed [SAMP_WID:0] SAMP_MAX = (1 << (SAMP_WID - 1)) - 1;
localparam signed [SAMP_WID:0] SAMP_MIN = -(1 << (SAMP_WID - 1));

// Bitcrush clipping threshold (high bitcrush mode)
localparam signed [SAMP_WID-1:0] SAMP_BCR_CLIP = (1 << (SAMP_WID - 3)) - 1;

localparam ATK_REL_BITS = 6;
localparam ATK_REL_COEFF_WID = 12;
localparam ATK_REL_COEFF_PRC = ATK_REL_COEFF_WID;

//==============================================================
// Fixed-Point Arithmetic Macros
//==============================================================
// Base macros matching fp_ops.sv logic (see fp_ops.sv for derivation).
// Using macros instead of parameterized class static functions to work
// around Verilator scheduling issues with class methods.
//
// Sign/zero extension uses width-cast idiom: $signed(N'($signed(x))) for
// sign-extension, N'(x) for zero-extension.  This avoids bit-select inside
// replication ({count{expr[bit]}}) which Verilator's parser rejects.
//
// Parameters: WX/PX = result width/precision, WY/PY = y width/precision,
//             WZ/PZ = z width/precision, PS = post-shift
// MUL_SHIFT = PY + PZ - PX - PS;  DIV_SHIFT = PY - PX - PS
// All current specializations have MUL_SHIFT >= 0 and DIV_SHIFT >= 0.

// SS: signed × signed → signed
`define FP_MUL_SS(WX, PX, WY, PY, WZ, PZ, PS, y, z) \
    $signed((WX)'(($signed(((WY)+(WZ))'($signed((WY)'(y)))) * $signed(((WY)+(WZ))'($signed((WZ)'(z))))) >>> ((PY)+(PZ)-(PX)-(PS))))

// SS with bias: (signed × signed + bias) → signed (bias at product width)
`define FP_MUL_SS_BIAS(WX, PX, WY, PY, WZ, PZ, PS, y, z, bias) \
    $signed((WX)'(($signed(((WY)+(WZ))'($signed((WY)'(y)))) * $signed(((WY)+(WZ))'($signed((WZ)'(z)))) + (bias)) >>> ((PY)+(PZ)-(PX)-(PS))))

// SU: signed × unsigned → signed
`define FP_MUL_SU(WX, PX, WY, PY, WZ, PZ, PS, y, z) \
    $signed((WX)'(($signed(((WY)+(WZ))'($signed((WY)'(y)))) * $signed(((WY)+(WZ))'((WZ)'(z)))) >>> ((PY)+(PZ)-(PX)-(PS))))

// US: unsigned × signed → signed
`define FP_MUL_US(WX, PX, WY, PY, WZ, PZ, PS, y, z) \
    $signed((WX)'(($signed(((WY)+(WZ))'((WY)'(y))) * $signed(((WY)+(WZ))'($signed((WZ)'(z))))) >>> ((PY)+(PZ)-(PX)-(PS))))

// UU: unsigned × unsigned → unsigned
`define FP_MUL_UU(WX, PX, WY, PY, WZ, PZ, PS, y, z) \
    (WX)'((((WY)+(WZ))'((WY)'(y)) * ((WY)+(WZ))'((WZ)'(z))) >> ((PY)+(PZ)-(PX)-(PS)))

// SS division: signed / signed → signed
`define FP_DIV_SS(WX, PX, WY, PY, WZ, PZ, PS, y, z) \
    $signed((WX)'(($signed({(WY)'(y), {(PZ){1'b0}}}) / $signed(((WY)+(PZ))'($signed((WZ)'(z))))) >>> ((PY)-(PX)-(PS))))

// UU division: unsigned / unsigned → unsigned
`define FP_DIV_UU(WX, PX, WY, PY, WZ, PZ, PS, y, z) \
    (WX)'(({(WY)'(y), {(PZ){1'b0}}} / ((WY)+(PZ))'((WZ)'(z))) >> ((PY)-(PX)-(PS)))

// ---- Specialized macros (pre-fill fixed parameters from type specializations) ----

// Slide interpolation: S(INC_WID+1)F(INC_PRC) * NOFF → INC
`define fp_slide_mul_su(y, z) \
    `FP_MUL_SU(INC_WID, INC_PRC,\
               INC_WID+1, INC_PRC, \
               NOFF_WID, NOFF_PRC, \
               0, \
               y, z)

// Vibrato: INC * VIB / 16 → S(INC_PRC-3)F(INC_PRC-4)
`define fp_vibrato_mul_us(y, z) \
    `FP_MUL_US(INC_PRC-3, INC_PRC-4,\
               INC_WID, INC_PRC, \
               VIB_WID, VIB_PRC, \
               0, \
               y, z)

// Drop effect: INC * NOFF → INC
`define fp_drop_mul_uu(y, z) \
    `FP_MUL_UU(INC_WID, INC_PRC, \
               INC_WID, INC_PRC, \
               NOFF_WID, NOFF_PRC, \
               0, \
               y, z)

// Phase multiplier: INC / PITCH → PMUL
`define fp_phase_mult_div_uu(y, z) \
    `FP_DIV_UU(PMUL_WID, PMUL_PRC, \
               INC_WID, INC_PRC, \
               PITCH_WID, INC_PRC, \
               0, \
               y, z)

// Custom instrument phase: INC * PMUL → INC
`define fp_custom_phase_mul_uu(y, z) \
   `FP_MUL_UU(INC_WID, INC_PRC, \
              INC_WID, INC_PRC, \
              PMUL_WID, PMUL_PRC, \
              0, \
              y, z)

// Volume envelope: U3F0 * NOFF → VOL_WID
`define fp_vol_env_mul_uu(y, z) \
    `FP_MUL_UU(VOL_WID, VOL_PRC, \
               VOL_WID-VOL_PRC, 0, \
               NOFF_WID, NOFF_PRC, \
               0, \
               y, z)

// Waveform generation: WAVE * WAVE → WAVE
`define fp_wave_mul_ss(y, z) \
    `FP_MUL_SS(WAVE_WID, WAVE_PRC, \
               WAVE_WID, WAVE_PRC, \
               WAVE_WID, WAVE_PRC, \
               0, \
               y, z)
`define fp_wave_div_ss(y, z) \
    `FP_DIV_SS(WAVE_WID, WAVE_PRC, \
               WAVE_WID, WAVE_PRC, \
               WAVE_WID, WAVE_PRC, \
               0, \
               y, z)

// Phase adjustment: PHASE * PHASE -→ PHASE
`define fp_phase_mul_uu(y, z) \
    `FP_MUL_UU(PHASE_WID, PHASE_PRC, \
               PHASE_WID, PHASE_PRC, \
               PHASE_WID, PHASE_PRC, \
               0, \
               y, z)

// Waveform with 2x factor (organ buzz): POST_SHIFT=1
`define fp_wave_x2_mul_ss_bias(y, z, bias) \
    `FP_MUL_SS_BIAS(WAVE_WID, WAVE_PRC, \
                    WAVE_WID, WAVE_PRC, \
                    WAVE_WID, WAVE_PRC, \
                    1, \
                    y, z, bias)

// Brown noise decay: BROWN * INC → BROWN (8x via POST_SHIFT=3)
`define fp_brown_mul_su(y, z) \
    `FP_MUL_SU(BROWN_WID, BROWN_PRC, \
               BROWN_WID, BROWN_PRC, \
               INC_WID, INC_PRC, \
               3, \
               y, z)

// Brown noise output: BROWN * BROWN → SAMP
// PX = SAMP_WID+7: the +7 compensates for the ÷128 folded into the second operand
`define fp_brown_out_mul_ss(y, z) \
    `FP_MUL_SS(SAMP_WID, SAMP_WID + 7, \
               BROWN_WID, BROWN_PRC, \
               BROWN_WID, BROWN_PRC, \
               0, \
               y, z)

// Dampen filter: (SAMP+1) * DAMP → (SAMP+1)
`define fp_damp_mul_su(y, z) \
    `FP_MUL_SU(SAMP_WID+1, SAMP_PRC, \
               SAMP_WID+1, SAMP_PRC, \
               DAMP_WID, DAMP_PRC, \
               0, \
               y, z)

// Attack/release envelope: SAMP * ATK_REL_COEFF → SAMP
`define fp_ramp_mul_su(y, z) \
    `FP_MUL_SU(SAMP_WID, SAMP_PRC, \
               SAMP_WID, SAMP_PRC, \
               ATK_REL_COEFF_WID, ATK_REL_COEFF_PRC, \
               0, \
               y, z)

//==============================================================
// Constants
//==============================================================
localparam integer PCM_SAMPLE_RATE     = 22050;      // Base rate (x8 = 176400 Hz)
localparam        [7:0] SFX_BYTES      = 8'd68;      // bytes per SFX
localparam        [5:0] NOTE_MAX_INDEX = 6'd31;      // last note index
localparam        [7:0] NOTE_TICK_DIV  = 8'd183;     // sample divider for note timing

localparam [9:0] REVERB_TAPS_SHORT  = 10'd366;   // ~16.6ms @ 22.05KHz
localparam [9:0] REVERB_TAPS_LONG   = 10'd732;   // ~33.2ms @ 22.05KHz
localparam [9:0] REVERB_TAPS        = REVERB_TAPS_LONG;  // Use longest delay line for all contexts

// For reference - the alpha values are precalculated below
// localparam integer DAMP_FREQ_LOW     = 2400;
// localparam integer DAMP_FREQ_HIGH    = 1000;
// localparam integer DAMP_FREQ_STRONG  = 700;

// Pre-calculated dampen filter alpha constants (U8F8 format)
// alpha = (2*pi*freq) / sample_rate, scaled to DAMP format
localparam [DAMP_WID-1:0] DAMP_ALPHA_LOW    = DAMP_WID'($rtoi(2*3.14159265358979*2400/22050 * (2.0 ** DAMP_PRC)));
localparam [DAMP_WID-1:0] DAMP_ALPHA_HIGH   = DAMP_WID'($rtoi(2*3.14159265358979*1000/22050 * (2.0 ** DAMP_PRC)));
localparam [DAMP_WID-1:0] DAMP_ALPHA_STRONG = DAMP_WID'($rtoi(2*3.14159265358979*700/22050 * (2.0 ** DAMP_PRC)));

// Custom instrument pitch reference
localparam [6:0] PITCH_REF_C2        = 7'd24;

// Header byte indices in SFX
localparam [6:0] HEADER_IDX_FILTERS  = 7'd64;
localparam [6:0] HEADER_IDX_SPEED    = 7'd65;
localparam [6:0] HEADER_IDX_LOOPST   = 7'd66;
localparam [6:0] HEADER_IDX_LOOPEN   = 7'd67;

// DMA loader states
localparam L_IDLE = 3'd0;
localparam L_START_LOAD = 3'd1;
localparam L_LOAD = 3'd2;
localparam L_SCAN = 3'd3;

//==============================================================
// Context Rotation
//==============================================================
reg [2:0] ctx_idx;  // clk_pcm_16x: Current context being processed (0-7)

// Context mapping functions
function [1:0] voice_from_ctx;
    input [2:0] ctx;
    begin
        voice_from_ctx = ctx >> 1;
    end
endfunction

function [2:0] ctx_from_voice;
    input [1:0] voice;
    input       is_main;
    begin
        ctx_from_voice = {voice, is_main};
    end
endfunction

function is_main_context;
    input [2:0] ctx;
    begin
        is_main_context = ctx[0];
    end
endfunction

function is_custom_context;
    input [2:0] ctx;
    begin
        is_custom_context = ~ctx[0];
    end
endfunction

function [2:0] custom_from_main;
    input [2:0] main_ctx;
    begin
        custom_from_main = {main_ctx[2:1], 1'b0};  // Clear LSB: 1→0, 3→2, 5→4, 7→6
    end
endfunction

// Most per-context state is held in distributed RAM (ram_style below), which
// has no reset. On reset the state of one context is written with its reset
// values per step, so the core's own reset (core_resetn) is the external reset
// extended until all 8 contexts have been written: with an external reset of at
// least 8 steps the two are identical. The sweep also runs after configuration.
reg [3:0] clr_cnt = 4'd0;           // 0-7: context being reset, 8: sweep complete
reg       clr_resetn_prev = 1'b0;   // resetn_pcm_8x on the previous step
always @(posedge clk_pcm_16x) if (pcm_8x_ce) begin
    clr_resetn_prev <= resetn_pcm_8x;
    if (!resetn_pcm_8x && clr_resetn_prev)
        clr_cnt <= 4'd0;            // reset asserted: start a new sweep
    else if (!clr_cnt[3])
        clr_cnt <= clr_cnt + 4'd1;
end
wire core_resetn = resetn_pcm_8x && clr_cnt[3];
// Per-context state write address: the current context, or the sweep position
wire [2:0] wctx = core_resetn ? ctx_idx : clr_cnt[2:0];

reg clock_toggle; // Clock toggle for HWFX half-clock-rate

always @(posedge clk_pcm_16x) if (pcm_8x_ce) begin
    if (!core_resetn) begin
        ctx_idx <= 3'd0;
        // Reset clock cycle toggle for HWFX processing
        clock_toggle <= 1'b0;
    end else begin
        ctx_idx <= (ctx_idx == 3'd7) ? 3'd0 : ctx_idx + 1;
    end
    // Toggle clock cycle for HWFX processing
    if (ctx_idx == 3'd7) begin
        clock_toggle <= ~clock_toggle;
    end
end

// Context mapping helpers
wire [1:0] voice_idx = ctx_idx[2:1];  // Voice number (0-3) derived from context

//==============================================================
// Memories
//==============================================================
// Per-context SFX note cache (32 notes × 16-bit per context)
// Merged into single distributed RAM: 256 entries (8 contexts × 32 notes) = 4096 bits
// Address format: {ctx_idx[2:0], note_addr[4:0]} = 8 bits total
(* ram_style = "block" *) reg [15:0] sfx_notes [0:255];  // clk_sys(W)/clk_pcm_16x(R)
// Each entry contains 2 bytes: [15:8] = note_byte1, [7:0] = note_byte0

// Per-context reverb delay lines - flattened single array for block RAM inference
// Size: 8 contexts × REVERB_TAPS_LONG entries each = 8 × 732 = 5856 entries
// Format: reverb_flat[{ctx, idx}] = ctx * REVERB_TAPS + idx (concatenation for address)
(* ram_style = "block" *) reg signed [SAMP_WID-1:0] reverb_flat [0:8*REVERB_TAPS-1];

//==============================================================
// Per-Context State Storage (8x replicated arrays)
//==============================================================

// SFX header data (loaded from DMA)
reg [7:0] header_filters_sys_8x [0:7];
reg [7:0] header_speed_sys_8x [0:7];
reg [7:0] header_loopst_sys_8x [0:7];
reg [7:0] header_loopen_sys_8x [0:7];
(* ram_style = "distributed" *) reg [7:0] speed_byte_8x [0:7]; // 0-255
reg [7:0] speed_byte_nx;  // next value for the current context
(* ram_style = "distributed" *) reg       bass_flag_8x [0:7];
reg       bass_flag_nx;  // next value for the current context
(* ram_style = "distributed" *) reg       is_waveform_inst_8x [0:7];
reg       is_waveform_inst_nx;  // next value for the current context
(* ram_style = "distributed" *) reg [5:0] loop_start_8x [0:7]; // 0-32
reg [5:0] loop_start_nx;  // next value for the current context
(* ram_style = "distributed" *) reg [5:0] loop_end_8x [0:7];   // 0-32
reg [5:0] loop_end_nx;  // next value for the current context

// Filter settings
(* ram_style = "distributed" *) reg       filt_noiz_8x [0:7];
reg       filt_noiz_nx;  // next value for the current context
(* ram_style = "distributed" *) reg       filt_buzz_8x [0:7];
reg       filt_buzz_nx;  // next value for the current context
(* ram_style = "distributed" *) reg [1:0] filt_detune_8x [0:7]; // 0-2
reg [1:0] filt_detune_nx;  // next value for the current context
(* ram_style = "distributed" *) reg [1:0] filt_reverb_8x [0:7]; // 0-2
reg [1:0] filt_reverb_nx;  // next value for the current context
(* ram_style = "distributed" *) reg [1:0] filt_dampen_8x [0:7]; // 0-2
reg [1:0] filt_dampen_nx;  // next value for the current context

// Internal PCM output storage for CUSTOM contexts
reg signed [PCM_WID-1:0] custom_pcm_out [0:3];  // PCM output per CUSTOM context (contexts 0,2,4,6)

//==============================================================
// Explicit State Machine Registers
//==============================================================
// clk_pcm_16x domain states
localparam [1:0] PCM_IDLE     = 2'd0;  // Inactive, no SFX loaded
localparam [1:0] PCM_WARM_UP  = 2'd1;  // Warming up - decode first note
localparam [1:0] PCM_PLAYING  = 2'd2;  // Active playback

reg [1:0] pcm_state [0:7];  // Per-context state in clk_pcm_16x domain

(* ram_style = "distributed" *) reg [5:0] sfx_length_val_8x [0:7]; // notes to play, 0-63 (0 = no limit)
reg [5:0] sfx_length_val_nx;  // next value for the current context
(* ram_style = "distributed" *) reg [5:0] note_idx_8x [0:7];     // 0-32
reg [5:0] note_idx_nx;  // next value for the current context
(* ram_style = "distributed" *) reg [5:0] notes_played_8x [0:7]; // Total notes played (independent of looping), saturating at 63
reg [5:0] notes_played_nx;  // next value for the current context
(* ram_style = "distributed" *) reg [7:0] sample_ctr_8x [0:7];   // Sample counter for note timing (0-182)
reg [7:0] sample_ctr_nx;  // next value for the current context
(* ram_style = "distributed" *) reg [7:0] note_ctr_8x [0:7];     // Note counter (0-speed-1)
reg [7:0] note_ctr_nx;  // next value for the current context

// Current note parameters
(* ram_style = "distributed" *) reg [5:0] cur_note_idx_8x [0:7]; // Note index at last decode (for stat reporting)
reg [5:0] cur_note_idx_nx;  // next value for the current context
(* ram_style = "distributed" *) reg [5:0] cur_pitch_8x [0:7];   // 0-63
reg [5:0] cur_pitch_nx;  // next value for the current context
(* ram_style = "distributed" *) reg [2:0] cur_wave_8x [0:7];    // 0-7
reg [2:0] cur_wave_nx;  // next value for the current context
(* ram_style = "distributed" *) reg [2:0] cur_vol_8x [0:7];     // 0-7
reg [2:0] cur_vol_nx;  // next value for the current context
(* ram_style = "distributed" *) reg [2:0] cur_eff_8x [0:7];     // 0-7
reg [2:0] cur_eff_nx;  // next value for the current context
(* ram_style = "distributed" *) reg       cur_custom_8x [0:7];
reg       cur_custom_nx;  // next value for the current context

// Previous note (for slide)
(* ram_style = "distributed" *) reg [5:0] prev_pitch_8x [0:7];  // 0-63
reg [5:0] prev_pitch_nx;  // next value for the current context
(* ram_style = "distributed" *) reg [2:0] prev_vol_8x [0:7];    // 0-7
reg [2:0] prev_vol_nx;  // next value for the current context

// Note envelope
(* ram_style = "distributed" *) reg [NOFF_WID-1:0] note_offset_8x [0:7];
reg [NOFF_WID-1:0] note_offset_nx;  // next value for the current context
(* ram_style = "distributed" *) reg [(ATK_REL_BITS-1):0] attack_ctr_8x [0:7];
reg [(ATK_REL_BITS-1):0] attack_ctr_nx;  // next value for the current context
(* ram_style = "distributed" *) reg [(ATK_REL_BITS-1):0] release_ctr_8x [0:7];
reg [(ATK_REL_BITS-1):0] release_ctr_nx;  // next value for the current context
(* ram_style = "distributed" *) reg       releasing_8x [0:7];
reg       releasing_nx;  // next value for the current context

// Arpeggio
(* ram_style = "distributed" *) reg        arp_active_8x [0:7];
reg        arp_active_nx;  // next value for the current context
(* ram_style = "distributed" *) reg [2:0]  arp_accum_8x [0:7];    // 0-7
reg [2:0]  arp_accum_nx;  // next value for the current context
(* ram_style = "distributed" *) reg [1:0]  next_group_pos_8x [0:7];
reg [1:0]  next_group_pos_nx;  // next value for the current context
(* ram_style = "distributed" *) reg [7:0]  arp_speed_8x [0:7];    // Arpeggio speed 0,2,4,8
reg [7:0]  arp_speed_nx;  // next value for the current context

// SFX data from RAM
// Used for both note data and waveform dat
(* ram_style = "distributed" *) reg [15:0] sfx_data_8x [0:7];        // 16-bit word read from RAM
reg [15:0] sfx_data_nx;  // next value for the current context
(* ram_style = "distributed" *) reg        sfx_byte_sel_8x [0:7];    // Byte select bit for waveform mode
reg        sfx_byte_sel_nx;  // next value for the current context

// DSP state
(* ram_style = "distributed" *) reg [VIB_PRC-1:0] eff_vib_phase_8x [0:7];
reg [VIB_PRC-1:0] eff_vib_phase_nx;  // next value for the current context
(* ram_style = "distributed" *) reg [PHASE_WID-1:0] phase_acc_8x [0:7];
reg [PHASE_WID-1:0] phase_acc_nx;  // next value for the current context
(* ram_style = "distributed" *) reg [WAVE_WID-1:0] detune_acc_8x [0:7];
reg [WAVE_WID-1:0] detune_acc_nx;  // next value for the current context
(* ram_style = "distributed" *) reg [INC_WID-1:0] eff_inc_8x [0:7];
reg [INC_WID-1:0] eff_inc_nx;  // next value for the current context
(* ram_style = "distributed" *) reg [VOL_WID-1:0] eff_vol_8x [0:7];
reg [VOL_WID-1:0] eff_vol_nx;  // next value for the current context
reg [PMUL_WID-1:0] phase_mult_8x [0:7];  // 0.25-60.40795601
(* ram_style = "distributed" *) reg [INC_WID-1:0] detune_inc_8x [0:7];
reg [INC_WID-1:0] detune_inc_nx;  // next value for the current context

// Noise generators
(* ram_style = "distributed" *) reg [LFSR_WID-1:0]        lfsr_8x [0:7];
reg [LFSR_WID-1:0]        lfsr_nx;  // next value for the current context
(* ram_style = "distributed" *) reg signed [BROWN_WID-1:0] brown_state_8x [0:7];
reg signed [BROWN_WID-1:0] brown_state_nx;  // next value for the current context
(* ram_style = "distributed" *) reg [5:0]         lfsr_repeat_counter_8x [0:7];  // 0-63 sample-and-hold counter
reg [5:0]         lfsr_repeat_counter_nx;  // next value for the current context
(* ram_style = "distributed" *) reg signed [SAMP_WID-1:0]  lfsr_sample_8x [0:7];  // held LFSR sample
reg signed [SAMP_WID-1:0]  lfsr_sample_nx;  // next value for the current context

// Filter state
(* ram_style = "distributed" *) reg signed [SAMP_WID-1:0] damp_state_8x [0:7];
reg signed [SAMP_WID-1:0] damp_state_nx;  // next value for the current context
(* ram_style = "distributed" *) reg [DAMP_WID-1:0] damp_alpha_8x [0:7];
reg [DAMP_WID-1:0] damp_alpha_nx;  // next value for the current context

// Reverb indices (per-context) - single index, uses REVERB_TAPS (LONG)
(* ram_style = "distributed" *) reg [9:0] rev_idx_8x [0:7];         // 0-(REVERB_TAPS-1) - current write position
reg [9:0] rev_idx_nx;  // next value for the current context
(* ram_style = "distributed" *) reg [9:0] rev_idx_valid_8x [0:7];   // 0-(REVERB_TAPS-1) - number of valid delay line samples
reg [9:0] rev_idx_valid_nx;  // next value for the current context

// Waveform generator output, and the base sample held for the context of the
// next enabled clk_pcm_16x edge (see the main clk_pcm_16x block)
reg signed [SAMP_WID-1:0] wf_sample;       // procedural temporary
reg signed [SAMP_WID-1:0] wf_base_sample;

// Reverb read data register (shared, updated per context)
reg signed [SAMP_WID-1:0] reverb_rdata;

// Pre-reverb sample (saved before reverb is mixed, for writing to delay line)
reg signed [SAMP_WID-1:0] pre_reverb_sample;

// HWFX bytes (CDC'd from clk_sys)
reg [7:0] hwfx_5f40_sys;
reg [7:0] hwfx_5f41_sys;
reg [7:0] hwfx_5f42_sys;
reg [7:0] hwfx_5f43_sys;
(* ASYNC_REG = "TRUE" *) reg [7:0] hwfx_5f40_pcm;       // CDC stage 1
(* ASYNC_REG = "TRUE" *) reg [7:0] hwfx_5f40_pcm_q;     // CDC stage 2
(* ASYNC_REG = "TRUE" *) reg [7:0] hwfx_5f41_pcm;       // CDC stage 1
(* ASYNC_REG = "TRUE" *) reg [7:0] hwfx_5f41_pcm_q;     // CDC stage 2
(* ASYNC_REG = "TRUE" *) reg [7:0] hwfx_5f42_pcm;       // CDC stage 1
(* ASYNC_REG = "TRUE" *) reg [7:0] hwfx_5f42_pcm_q;     // CDC stage 2
(* ASYNC_REG = "TRUE" *) reg [7:0] hwfx_5f43_pcm;       // CDC stage 1
(* ASYNC_REG = "TRUE" *) reg [7:0] hwfx_5f43_pcm_q;     // CDC stage 2

// Custom instrument load request CDC (clk_pcm_16x -> clk_sys)
// Use per-voice toggles to handle multiple simultaneous requests
// Only MAIN contexts (1,3,5,7) can request, loading into CUSTOM contexts (0,2,4,6)
reg [3:0] custom_load_toggle_pcm;         // One bit per voice (0-3)
reg [2:0] custom_load_wave_pcm [0:3];     // Wave ID per voice
(* ASYNC_REG = "TRUE" *) reg [3:0] custom_load_toggle_sys;      // CDC stage 1
(* ASYNC_REG = "TRUE" *) reg [3:0] custom_load_toggle_sys_q;    // CDC stage 2
reg [3:0] custom_load_toggle_sys_prev;                          // edge detect

//==============================================================
// Current Context Wires (mux into current context)
//==============================================================

// SFX header data
wire [7:0] speed_byte = speed_byte_8x[ctx_idx];
wire       bass_flag = bass_flag_8x[ctx_idx];
wire       is_waveform_inst = is_waveform_inst_8x[ctx_idx];
wire [5:0] loop_start = loop_start_8x[ctx_idx];
wire [5:0] loop_end = loop_end_8x[ctx_idx];

// Filter settings
wire       filt_noiz = filt_noiz_8x[ctx_idx];
wire       filt_buzz = filt_buzz_8x[ctx_idx];
wire [1:0] filt_detune = filt_detune_8x[ctx_idx];
wire [1:0] filt_reverb = filt_reverb_8x[ctx_idx];
wire [1:0] filt_dampen = filt_dampen_8x[ctx_idx];

// Status outputs (derived from FSM state). voice_busy crosses to clk_sys, so it
// must come straight from a register: decoding pcm_state combinationally in
// front of the synchronizer could let a glitch be captured.
reg [3:0] voice_busy_r;
always @(posedge clk_pcm_16x) if (pcm_8x_ce) begin
    if (!core_resetn)
        voice_busy_r <= 4'b0000;
    else
        voice_busy_r <= {pcm_state[7] != PCM_IDLE, pcm_state[5] != PCM_IDLE,
                         pcm_state[3] != PCM_IDLE, pcm_state[1] != PCM_IDLE};
end
assign voice_busy = voice_busy_r;

// Aliases for current playback state
wire [5:0] sfx_length_val = sfx_length_val_8x[ctx_idx];
wire [5:0] note_idx = note_idx_8x[ctx_idx];
wire [7:0] sample_ctr = sample_ctr_8x[ctx_idx];
wire [7:0] note_ctr = note_ctr_8x[ctx_idx];

// Current note parameters
wire [5:0] cur_pitch = cur_pitch_8x[ctx_idx];
wire [2:0] cur_wave = cur_wave_8x[ctx_idx];
wire [2:0] cur_vol = cur_vol_8x[ctx_idx];
wire [2:0] cur_eff = cur_eff_8x[ctx_idx];
wire       cur_custom = cur_custom_8x[ctx_idx];

// Previous note (for slide)
wire [5:0] prev_pitch = prev_pitch_8x[ctx_idx];
wire [2:0] prev_vol = prev_vol_8x[ctx_idx];

// Note envelope
wire [NOFF_WID-1:0] note_offset = note_offset_8x[ctx_idx];
wire [(ATK_REL_BITS-1):0] attack_ctr = attack_ctr_8x[ctx_idx];
wire [(ATK_REL_BITS-1):0] release_ctr = release_ctr_8x[ctx_idx];
wire       releasing = releasing_8x[ctx_idx];

// Arpeggio
wire        arp_active = arp_active_8x[ctx_idx];
wire [2:0]  arp_accum = arp_accum_8x[ctx_idx];
wire [1:0]  next_group_pos = next_group_pos_8x[ctx_idx];
wire [7:0]  arp_speed = arp_speed_8x[ctx_idx];

// SFX data from RAM
wire [15:0] sfx_data = sfx_data_8x[ctx_idx];
wire        sfx_byte_sel = sfx_byte_sel_8x[ctx_idx];

// DSP state
wire [VIB_PRC-1:0] eff_vib_phase = eff_vib_phase_8x[ctx_idx];
wire [PHASE_WID-1:0] phase_acc = phase_acc_8x[ctx_idx];
wire [WAVE_WID-1:0] detune_acc = detune_acc_8x[ctx_idx];
wire [INC_WID-1:0] eff_inc = eff_inc_8x[ctx_idx];
wire [VOL_WID-1:0] eff_vol = eff_vol_8x[ctx_idx];
wire [PMUL_WID-1:0] phase_mult = phase_mult_8x[ctx_idx];
wire [INC_WID-1:0] detune_inc = detune_inc_8x[ctx_idx];

// Noise generators
wire [LFSR_WID-1:0]        lfsr = lfsr_8x[ctx_idx];
wire signed [BROWN_WID-1:0] brown_state = brown_state_8x[ctx_idx];
wire [5:0]         lfsr_repeat_counter = lfsr_repeat_counter_8x[ctx_idx]; // 0-63
wire signed [SAMP_WID-1:0]  lfsr_sample = lfsr_sample_8x[ctx_idx];

// Filter state
wire signed [SAMP_WID-1:0] damp_state = damp_state_8x[ctx_idx];
wire [DAMP_WID-1:0] damp_alpha = damp_alpha_8x[ctx_idx];

// Reverb indices (single shared index, using REVERB_TAPS = LONG)
wire [9:0] rev_idx = rev_idx_8x[ctx_idx];
wire [9:0] rev_idx_valid = rev_idx_valid_8x[ctx_idx];

// Hardware FX (CDC'd from clk_sys)
wire [7:0] hwfx_5f40_val = hwfx_5f40_pcm_q;
wire [7:0] hwfx_5f41_val = hwfx_5f41_pcm_q;
wire [7:0] hwfx_5f42_val = hwfx_5f42_pcm_q;
wire [7:0] hwfx_5f43_val = hwfx_5f43_pcm_q;

// Hardware FX local wires (from hwfx CDC registers)
wire hw_low_rev = hwfx_5f41_val[{1'b0, voice_idx}];
wire hw_high_rev = hwfx_5f41_val[{1'b1, voice_idx}];
wire hw_low_bcr = hwfx_5f42_val[{1'b0, voice_idx}];
wire hw_high_bcr = hwfx_5f42_val[{1'b1, voice_idx}];
wire hw_low_dmp = hwfx_5f43_val[{1'b0, voice_idx}];
wire hw_high_dmp = hwfx_5f43_val[{1'b1, voice_idx}];

// Reverb effective level wire
wire [1:0] eff_reverb = hw_low_rev ? 2'd2 : (hw_high_rev && (filt_reverb < 2'd2) ? 2'd1 : filt_reverb);

//==============================================================
// Shared Lookup Tables (ROM, not replicated)
//==============================================================
// 18-bits gives max frequency error of 0.10%. A 0.3%-0.5% error
// is the typical threshold for sounding out of tune.
reg [PITCH_WID-1:0] pitch_phase_inc [0:63];
initial begin
    pitch_phase_inc[ 0] = 15'h0309; pitch_phase_inc[ 1] = 15'h0337;
    pitch_phase_inc[ 2] = 15'h0368; pitch_phase_inc[ 3] = 15'h039c;
    pitch_phase_inc[ 4] = 15'h03d3; pitch_phase_inc[ 5] = 15'h040d;
    pitch_phase_inc[ 6] = 15'h044b; pitch_phase_inc[ 7] = 15'h048d;
    pitch_phase_inc[ 8] = 15'h04d2; pitch_phase_inc[ 9] = 15'h051b;
    pitch_phase_inc[10] = 15'h0569; pitch_phase_inc[11] = 15'h05bb;
    pitch_phase_inc[12] = 15'h0613; pitch_phase_inc[13] = 15'h066f;
    pitch_phase_inc[14] = 15'h06d1; pitch_phase_inc[15] = 15'h0739;
    pitch_phase_inc[16] = 15'h07a7; pitch_phase_inc[17] = 15'h081b;
    pitch_phase_inc[18] = 15'h0897; pitch_phase_inc[19] = 15'h091a;
    pitch_phase_inc[20] = 15'h09a4; pitch_phase_inc[21] = 15'h0a37;
    pitch_phase_inc[22] = 15'h0ad3; pitch_phase_inc[23] = 15'h0b77;
    pitch_phase_inc[24] = 15'h0c26; pitch_phase_inc[25] = 15'h0cdf;
    pitch_phase_inc[26] = 15'h0da3; pitch_phase_inc[27] = 15'h0e72;
    pitch_phase_inc[28] = 15'h0f4e; pitch_phase_inc[29] = 15'h1037;
    pitch_phase_inc[30] = 15'h112e; pitch_phase_inc[31] = 15'h1234;
    pitch_phase_inc[32] = 15'h1349; pitch_phase_inc[33] = 15'h146e;
    pitch_phase_inc[34] = 15'h15a6; pitch_phase_inc[35] = 15'h16ef;
    pitch_phase_inc[36] = 15'h184c; pitch_phase_inc[37] = 15'h19be;
    pitch_phase_inc[38] = 15'h1b46; pitch_phase_inc[39] = 15'h1ce5;
    pitch_phase_inc[40] = 15'h1e9d; pitch_phase_inc[41] = 15'h206f;
    pitch_phase_inc[42] = 15'h225d; pitch_phase_inc[43] = 15'h2468;
    pitch_phase_inc[44] = 15'h2692; pitch_phase_inc[45] = 15'h28dd;
    pitch_phase_inc[46] = 15'h2b4c; pitch_phase_inc[47] = 15'h2ddf;
    pitch_phase_inc[48] = 15'h3099; pitch_phase_inc[49] = 15'h337d;
    pitch_phase_inc[50] = 15'h368d; pitch_phase_inc[51] = 15'h39cb;
    pitch_phase_inc[52] = 15'h3d3b; pitch_phase_inc[53] = 15'h40df;
    pitch_phase_inc[54] = 15'h44ba; pitch_phase_inc[55] = 15'h48d1;
    pitch_phase_inc[56] = 15'h4d25; pitch_phase_inc[57] = 15'h51bb;
    pitch_phase_inc[58] = 15'h5698; pitch_phase_inc[59] = 15'h5bbe;
    pitch_phase_inc[60] = 15'h6132; pitch_phase_inc[61] = 15'h66fa;
    pitch_phase_inc[62] = 15'h6d1a; pitch_phase_inc[63] = 18'h7396;
end

// pitch_phase_inc[PITCH_REF_C2] as a constant, so the custom instrument phase
// multiplier divides by a literal rather than by a table entry.
localparam [PITCH_WID-1:0] PITCH_INC_C2 = 15'h0c26;

reg [NOFF_LUT_WID-1:0] note_offset_lut [0:255];
// NOFF_LUT_WID bits gives max frequency error of 0.26%
initial begin
    note_offset_lut[  0] = 17'h1ffff;
    note_offset_lut[  1] = 17'h1661e;   note_offset_lut[  2] = 17'h0b30f;   note_offset_lut[  3] = 17'h0775f;   note_offset_lut[  4] = 17'h05987;
    note_offset_lut[  5] = 17'h0479f;   note_offset_lut[  6] = 17'h03baf;   note_offset_lut[  7] = 17'h03328;   note_offset_lut[  8] = 17'h02cc3;
    note_offset_lut[  9] = 17'h027ca;   note_offset_lut[ 10] = 17'h023cf;   note_offset_lut[ 11] = 17'h0208e;   note_offset_lut[ 12] = 17'h01dd7;
    note_offset_lut[ 13] = 17'h01b8c;   note_offset_lut[ 14] = 17'h01994;   note_offset_lut[ 15] = 17'h017df;   note_offset_lut[ 16] = 17'h01661;
    note_offset_lut[ 17] = 17'h01510;   note_offset_lut[ 18] = 17'h013e5;   note_offset_lut[ 19] = 17'h012d9;   note_offset_lut[ 20] = 17'h011e7;
    note_offset_lut[ 21] = 17'h0110d;   note_offset_lut[ 22] = 17'h01047;   note_offset_lut[ 23] = 17'h00f92;   note_offset_lut[ 24] = 17'h00eeb;
    note_offset_lut[ 25] = 17'h00e53;   note_offset_lut[ 26] = 17'h00dc6;   note_offset_lut[ 27] = 17'h00d43;   note_offset_lut[ 28] = 17'h00cca;
    note_offset_lut[ 29] = 17'h00c59;   note_offset_lut[ 30] = 17'h00bef;   note_offset_lut[ 31] = 17'h00b8d;   note_offset_lut[ 32] = 17'h00b30;
    note_offset_lut[ 33] = 17'h00ada;   note_offset_lut[ 34] = 17'h00a88;   note_offset_lut[ 35] = 17'h00a3b;   note_offset_lut[ 36] = 17'h009f2;
    note_offset_lut[ 37] = 17'h009ad;   note_offset_lut[ 38] = 17'h0096c;   note_offset_lut[ 39] = 17'h0092e;   note_offset_lut[ 40] = 17'h008f3;
    note_offset_lut[ 41] = 17'h008bc;   note_offset_lut[ 42] = 17'h00886;   note_offset_lut[ 43] = 17'h00854;   note_offset_lut[ 44] = 17'h00823;
    note_offset_lut[ 45] = 17'h007f5;   note_offset_lut[ 46] = 17'h007c9;   note_offset_lut[ 47] = 17'h0079e;   note_offset_lut[ 48] = 17'h00775;
    note_offset_lut[ 49] = 17'h0074e;   note_offset_lut[ 50] = 17'h00729;   note_offset_lut[ 51] = 17'h00705;   note_offset_lut[ 52] = 17'h006e3;
    note_offset_lut[ 53] = 17'h006c1;   note_offset_lut[ 54] = 17'h006a1;   note_offset_lut[ 55] = 17'h00682;   note_offset_lut[ 56] = 17'h00665;
    note_offset_lut[ 57] = 17'h00648;   note_offset_lut[ 58] = 17'h0062c;   note_offset_lut[ 59] = 17'h00611;   note_offset_lut[ 60] = 17'h005f7;
    note_offset_lut[ 61] = 17'h005de;   note_offset_lut[ 62] = 17'h005c6;   note_offset_lut[ 63] = 17'h005af;   note_offset_lut[ 64] = 17'h00598;
    note_offset_lut[ 65] = 17'h00582;   note_offset_lut[ 66] = 17'h0056d;   note_offset_lut[ 67] = 17'h00558;   note_offset_lut[ 68] = 17'h00544;
    note_offset_lut[ 69] = 17'h00530;   note_offset_lut[ 70] = 17'h0051d;   note_offset_lut[ 71] = 17'h0050b;   note_offset_lut[ 72] = 17'h004f9;
    note_offset_lut[ 73] = 17'h004e7;   note_offset_lut[ 74] = 17'h004d6;   note_offset_lut[ 75] = 17'h004c6;   note_offset_lut[ 76] = 17'h004b6;
    note_offset_lut[ 77] = 17'h004a6;   note_offset_lut[ 78] = 17'h00497;   note_offset_lut[ 79] = 17'h00488;   note_offset_lut[ 80] = 17'h00479;
    note_offset_lut[ 81] = 17'h0046b;   note_offset_lut[ 82] = 17'h0045e;   note_offset_lut[ 83] = 17'h00450;   note_offset_lut[ 84] = 17'h00443;
    note_offset_lut[ 85] = 17'h00436;   note_offset_lut[ 86] = 17'h0042a;   note_offset_lut[ 87] = 17'h0041d;   note_offset_lut[ 88] = 17'h00411;
    note_offset_lut[ 89] = 17'h00406;   note_offset_lut[ 90] = 17'h003fa;   note_offset_lut[ 91] = 17'h003ef;   note_offset_lut[ 92] = 17'h003e4;
    note_offset_lut[ 93] = 17'h003d9;   note_offset_lut[ 94] = 17'h003cf;   note_offset_lut[ 95] = 17'h003c5;   note_offset_lut[ 96] = 17'h003ba;
    note_offset_lut[ 97] = 17'h003b1;   note_offset_lut[ 98] = 17'h003a7;   note_offset_lut[ 99] = 17'h0039e;   note_offset_lut[100] = 17'h00394;
    note_offset_lut[101] = 17'h0038b;   note_offset_lut[102] = 17'h00382;   note_offset_lut[103] = 17'h0037a;   note_offset_lut[104] = 17'h00371;
    note_offset_lut[105] = 17'h00369;   note_offset_lut[106] = 17'h00360;   note_offset_lut[107] = 17'h00358;   note_offset_lut[108] = 17'h00350;
    note_offset_lut[109] = 17'h00349;   note_offset_lut[110] = 17'h00341;   note_offset_lut[111] = 17'h00339;   note_offset_lut[112] = 17'h00332;
    note_offset_lut[113] = 17'h0032b;   note_offset_lut[114] = 17'h00324;   note_offset_lut[115] = 17'h0031d;   note_offset_lut[116] = 17'h00316;
    note_offset_lut[117] = 17'h0030f;   note_offset_lut[118] = 17'h00308;   note_offset_lut[119] = 17'h00302;   note_offset_lut[120] = 17'h002fb;
    note_offset_lut[121] = 17'h002f5;   note_offset_lut[122] = 17'h002ef;   note_offset_lut[123] = 17'h002e9;   note_offset_lut[124] = 17'h002e3;
    note_offset_lut[125] = 17'h002dd;   note_offset_lut[126] = 17'h002d7;   note_offset_lut[127] = 17'h002d1;   note_offset_lut[128] = 17'h002cc;
    note_offset_lut[129] = 17'h002c6;   note_offset_lut[130] = 17'h002c1;   note_offset_lut[131] = 17'h002bb;   note_offset_lut[132] = 17'h002b6;
    note_offset_lut[133] = 17'h002b1;   note_offset_lut[134] = 17'h002ac;   note_offset_lut[135] = 17'h002a7;   note_offset_lut[136] = 17'h002a2;
    note_offset_lut[137] = 17'h0029d;   note_offset_lut[138] = 17'h00298;   note_offset_lut[139] = 17'h00293;   note_offset_lut[140] = 17'h0028e;
    note_offset_lut[141] = 17'h0028a;   note_offset_lut[142] = 17'h00285;   note_offset_lut[143] = 17'h00281;   note_offset_lut[144] = 17'h0027c;
    note_offset_lut[145] = 17'h00278;   note_offset_lut[146] = 17'h00273;   note_offset_lut[147] = 17'h0026f;   note_offset_lut[148] = 17'h0026b;
    note_offset_lut[149] = 17'h00267;   note_offset_lut[150] = 17'h00263;   note_offset_lut[151] = 17'h0025f;   note_offset_lut[152] = 17'h0025b;
    note_offset_lut[153] = 17'h00257;   note_offset_lut[154] = 17'h00253;   note_offset_lut[155] = 17'h0024f;   note_offset_lut[156] = 17'h0024b;
    note_offset_lut[157] = 17'h00247;   note_offset_lut[158] = 17'h00244;   note_offset_lut[159] = 17'h00240;   note_offset_lut[160] = 17'h0023c;
    note_offset_lut[161] = 17'h00239;   note_offset_lut[162] = 17'h00235;   note_offset_lut[163] = 17'h00232;   note_offset_lut[164] = 17'h0022f;
    note_offset_lut[165] = 17'h0022b;   note_offset_lut[166] = 17'h00228;   note_offset_lut[167] = 17'h00224;   note_offset_lut[168] = 17'h00221;
    note_offset_lut[169] = 17'h0021e;   note_offset_lut[170] = 17'h0021b;   note_offset_lut[171] = 17'h00218;   note_offset_lut[172] = 17'h00215;
    note_offset_lut[173] = 17'h00211;   note_offset_lut[174] = 17'h0020e;   note_offset_lut[175] = 17'h0020b;   note_offset_lut[176] = 17'h00208;
    note_offset_lut[177] = 17'h00205;   note_offset_lut[178] = 17'h00203;   note_offset_lut[179] = 17'h00200;   note_offset_lut[180] = 17'h001fd;
    note_offset_lut[181] = 17'h001fa;   note_offset_lut[182] = 17'h001f7;   note_offset_lut[183] = 17'h001f4;   note_offset_lut[184] = 17'h001f2;
    note_offset_lut[185] = 17'h001ef;   note_offset_lut[186] = 17'h001ec;   note_offset_lut[187] = 17'h001ea;   note_offset_lut[188] = 17'h001e7;
    note_offset_lut[189] = 17'h001e5;   note_offset_lut[190] = 17'h001e2;   note_offset_lut[191] = 17'h001df;   note_offset_lut[192] = 17'h001dd;
    note_offset_lut[193] = 17'h001db;   note_offset_lut[194] = 17'h001d8;   note_offset_lut[195] = 17'h001d6;   note_offset_lut[196] = 17'h001d3;
    note_offset_lut[197] = 17'h001d1;   note_offset_lut[198] = 17'h001cf;   note_offset_lut[199] = 17'h001cc;   note_offset_lut[200] = 17'h001ca;
    note_offset_lut[201] = 17'h001c8;   note_offset_lut[202] = 17'h001c5;   note_offset_lut[203] = 17'h001c3;   note_offset_lut[204] = 17'h001c1;
    note_offset_lut[205] = 17'h001bf;   note_offset_lut[206] = 17'h001bd;   note_offset_lut[207] = 17'h001ba;   note_offset_lut[208] = 17'h001b8;
    note_offset_lut[209] = 17'h001b6;   note_offset_lut[210] = 17'h001b4;   note_offset_lut[211] = 17'h001b2;   note_offset_lut[212] = 17'h001b0;
    note_offset_lut[213] = 17'h001ae;   note_offset_lut[214] = 17'h001ac;   note_offset_lut[215] = 17'h001aa;   note_offset_lut[216] = 17'h001a8;
    note_offset_lut[217] = 17'h001a6;   note_offset_lut[218] = 17'h001a4;   note_offset_lut[219] = 17'h001a2;   note_offset_lut[220] = 17'h001a0;
    note_offset_lut[221] = 17'h0019e;   note_offset_lut[222] = 17'h0019c;   note_offset_lut[223] = 17'h0019b;   note_offset_lut[224] = 17'h00199;
    note_offset_lut[225] = 17'h00197;   note_offset_lut[226] = 17'h00195;   note_offset_lut[227] = 17'h00193;   note_offset_lut[228] = 17'h00192;
    note_offset_lut[229] = 17'h00190;   note_offset_lut[230] = 17'h0018e;   note_offset_lut[231] = 17'h0018c;   note_offset_lut[232] = 17'h0018b;
    note_offset_lut[233] = 17'h00189;   note_offset_lut[234] = 17'h00187;   note_offset_lut[235] = 17'h00186;   note_offset_lut[236] = 17'h00184;
    note_offset_lut[237] = 17'h00182;   note_offset_lut[238] = 17'h00181;   note_offset_lut[239] = 17'h0017f;   note_offset_lut[240] = 17'h0017d;
    note_offset_lut[241] = 17'h0017c;   note_offset_lut[242] = 17'h0017a;   note_offset_lut[243] = 17'h00179;   note_offset_lut[244] = 17'h00177;
    note_offset_lut[245] = 17'h00176;   note_offset_lut[246] = 17'h00174;   note_offset_lut[247] = 17'h00173;   note_offset_lut[248] = 17'h00171;
    note_offset_lut[249] = 17'h00170;   note_offset_lut[250] = 17'h0016e;   note_offset_lut[251] = 17'h0016d;   note_offset_lut[252] = 17'h0016b;
    note_offset_lut[253] = 17'h0016a;   note_offset_lut[254] = 17'h00168;   note_offset_lut[255] = 17'h00167;
end

reg [ATK_REL_COEFF_WID-1:0] atk_rel_coeff[0:(1 << ATK_REL_BITS)-1];
initial begin
    atk_rel_coeff[ 0] = 12'h000;
    atk_rel_coeff[ 1] = 12'h13b;
    atk_rel_coeff[ 2] = 12'h25d;
    atk_rel_coeff[ 3] = 12'h36a;
    atk_rel_coeff[ 4] = 12'h462;
    atk_rel_coeff[ 5] = 12'h547;
    atk_rel_coeff[ 6] = 12'h61a;
    atk_rel_coeff[ 7] = 12'h6de;
    atk_rel_coeff[ 8] = 12'h792;
    atk_rel_coeff[ 9] = 12'h839;
    atk_rel_coeff[10] = 12'h8d3;
    atk_rel_coeff[11] = 12'h961;
    atk_rel_coeff[12] = 12'h9e5;
    atk_rel_coeff[13] = 12'ha5e;
    atk_rel_coeff[14] = 12'hace;
    atk_rel_coeff[15] = 12'hb36;
    atk_rel_coeff[16] = 12'hb96;
    atk_rel_coeff[17] = 12'hbee;
    atk_rel_coeff[18] = 12'hc40;
    atk_rel_coeff[19] = 12'hc8b;
    atk_rel_coeff[20] = 12'hcd1;
    atk_rel_coeff[21] = 12'hd11;
    atk_rel_coeff[22] = 12'hd4c;
    atk_rel_coeff[23] = 12'hd83;
    atk_rel_coeff[24] = 12'hdb6;
    atk_rel_coeff[25] = 12'hde5;
    atk_rel_coeff[26] = 12'he10;
    atk_rel_coeff[27] = 12'he38;
    atk_rel_coeff[28] = 12'he5d;
    atk_rel_coeff[29] = 12'he7f;
    atk_rel_coeff[30] = 12'he9e;
    atk_rel_coeff[31] = 12'hebc;
    atk_rel_coeff[32] = 12'hed6;
    atk_rel_coeff[33] = 12'heef;
    atk_rel_coeff[34] = 12'hf06;
    atk_rel_coeff[35] = 12'hf1b;
    atk_rel_coeff[36] = 12'hf2f;
    atk_rel_coeff[37] = 12'hf41;
    atk_rel_coeff[38] = 12'hf52;
    atk_rel_coeff[39] = 12'hf61;
    atk_rel_coeff[40] = 12'hf6f;
    atk_rel_coeff[41] = 12'hf7d;
    atk_rel_coeff[42] = 12'hf89;
    atk_rel_coeff[43] = 12'hf94;
    atk_rel_coeff[44] = 12'hf9e;
    atk_rel_coeff[45] = 12'hfa8;
    atk_rel_coeff[46] = 12'hfb1;
    atk_rel_coeff[47] = 12'hfb9;
    atk_rel_coeff[48] = 12'hfc0;
    atk_rel_coeff[49] = 12'hfc7;
    atk_rel_coeff[50] = 12'hfce;
    atk_rel_coeff[51] = 12'hfd4;
    atk_rel_coeff[52] = 12'hfd9;
    atk_rel_coeff[53] = 12'hfde;
    atk_rel_coeff[54] = 12'hfe3;
    atk_rel_coeff[55] = 12'hfe7;
    atk_rel_coeff[56] = 12'hfeb;
    atk_rel_coeff[57] = 12'hfef;
    atk_rel_coeff[58] = 12'hff2;
    atk_rel_coeff[59] = 12'hff6;
    atk_rel_coeff[60] = 12'hff9;
    atk_rel_coeff[61] = 12'hffb;
    atk_rel_coeff[62] = 12'hffe;
    atk_rel_coeff[63] = 12'hfff;
end

//==============================================================
// DMA Loader (clk_sys domain) - Shared arbiter for 8 contexts
//==============================================================

// Loop variable for register initialization
integer i;

// DMA request queue (one bit per context)
reg [7:0] pending_load_sys;      // clk_sys: Bit[i] = context i has pending load request

// Force stop/release toggle registers (clk_sys domain, used in CDC below)
reg [7:0] force_stop_toggle_sys;
reg [7:0] force_release_toggle_sys;

// Per-context load request parameters (captured on play_strobe)
reg [5:0]  sfx_index_req_8x [0:7];   // clk_sys: Requested SFX index per context
reg [5:0]  sfx_offset_req_8x [0:7];  // clk_sys: Requested note offset per context
reg [15:0] sfx_length_req_8x [0:7];  // clk_sys[W], clk_pcm_16x[R]: Requested note length per context

// DMA arbiter state
reg [2:0] dma_state;             // clk_sys: L_IDLE, L_START_LOAD, L_LOAD, L_SCAN
reg [2:0] ctx_to_load;           // clk_sys: Context being loaded (0-7)
reg [2:0] last_served;           // clk_sys: Last context served (for round-robin)
reg [7:0] dma_cnt;               // clk_sys: Byte counter within current SFX (0-67)

// Per-context header data storage (clk_sys domain, written during L_SCAN)
reg [7:0] speed_byte_sys_8x [0:7];
reg       bass_flag_sys_8x [0:7];
reg       is_waveform_inst_sys_8x [0:7];
reg [5:0] loop_start_sys_8x [0:7];
reg [5:0] loop_end_sys_8x [0:7];
reg       filt_noiz_sys_8x [0:7];
reg       filt_buzz_sys_8x [0:7];
reg [1:0] filt_detune_sys_8x [0:7];
reg [1:0] filt_reverb_sys_8x [0:7];
reg [1:0] filt_dampen_sys_8x [0:7];

// Completion signaling (toggle-based CDC)
reg [7:0] load_done_toggle_sys;  // clk_sys: Toggle when context load completes

//==============================================================
// DMA Request Capture + Force Stop/Release Toggle Generation (clk_sys domain)
//==============================================================
always @(posedge clk_sys) begin
    if (!resetn_sys) begin
        pending_load_sys <= 8'd0;
        force_stop_toggle_sys <= 8'd0;
        force_release_toggle_sys <= 8'd0;
        for (i=0; i<8; i=i+1) begin
            sfx_index_req_8x[i] <= 6'd0;
            sfx_offset_req_8x[i] <= 6'd0;
            sfx_length_req_8x[i] <= 6'd0;
        end
    end else begin
        // Capture play_strobe pulses, store request parameters.
        // Preemption of an active voice is handled in the PCM domain via load_done_pcm_sticky.
        // Map 4 voice inputs to MAIN contexts (1,3,5,7)
        for (i=0; i<4; i=i+1) begin
            if (play_strobe[i]) begin
                pending_load_sys[ctx_from_voice(i, 1'b1)] <= 1'b1;
                sfx_index_req_8x[ctx_from_voice(i, 1'b1)] <= sfx_index_in[i];
                sfx_offset_req_8x[ctx_from_voice(i, 1'b1)] <= sfx_offset[i];
                sfx_length_req_8x[ctx_from_voice(i, 1'b1)] <= sfx_length[i];
            end else if (dma_state == L_SCAN && ctx_to_load == ctx_from_voice(i, 1'b1)) begin
                // Clear pending flag when load completes
                pending_load_sys[ctx_from_voice(i, 1'b1)] <= 1'b0;
            end
            // External force_stop/force_release from host
            if (force_stop[i]) begin
                force_stop_toggle_sys[ctx_from_voice(i, 1'b1)] <= ~force_stop_toggle_sys[ctx_from_voice(i, 1'b1)];
            end
            if (force_release[i]) begin
                force_release_toggle_sys[ctx_from_voice(i, 1'b1)] <= ~force_release_toggle_sys[ctx_from_voice(i, 1'b1)];
            end
        end

        // Handle custom instrument load requests from clk_pcm_16x
        // Check the 4 voices, loading into their paired CUSTOM contexts (0,2,4,6)
        for (i=0; i<4; i=i+1) begin
            if (custom_load_toggle_sys_q[i] != custom_load_toggle_sys_prev[i]) begin
                pending_load_sys[ctx_from_voice(i, 1'b0)] <= 1'b1;
                sfx_index_req_8x[ctx_from_voice(i, 1'b0)] <= {3'b0, custom_load_wave_pcm[i]};
                sfx_offset_req_8x[ctx_from_voice(i, 1'b0)] <= 6'd0;
                sfx_length_req_8x[ctx_from_voice(i, 1'b0)] <= 16'd0;
            end else if (dma_state == L_SCAN && ctx_to_load == ctx_from_voice(i, 1'b0)) begin
                // Clear pending flag when load completes for CUSTOM contexts
                pending_load_sys[ctx_from_voice(i, 1'b0)] <= 1'b0;
            end
        end
    end
end

//==============================================================
// DMA Arbiter FSM (clk_sys domain)
//==============================================================
always @(posedge clk_sys) begin
    if (!resetn_sys) begin
        dma_state <= L_IDLE;
        dma_req <= 1'b0;
        dma_addr <= 31'd0;
        dma_cnt <= 8'd0;
        ctx_to_load <= 3'd0;
        last_served <= 3'd7;  // Start from 7 so first search starts at 0
        load_done_toggle_sys <= 8'd0;
        for (i=0; i<8; i=i+1) begin
            speed_byte_sys_8x[i] <= 8'd1;
            bass_flag_sys_8x[i] <= 1'b0;
            is_waveform_inst_sys_8x[i] <= 1'b0;
            loop_start_sys_8x[i] <= 6'd0;
            loop_end_sys_8x[i] <= 6'd0;
            filt_noiz_sys_8x[i] <= 1'b0;
            filt_buzz_sys_8x[i] <= 1'b0;
            filt_detune_sys_8x[i] <= 2'd0;
            filt_reverb_sys_8x[i] <= 2'd0;
            filt_dampen_sys_8x[i] <= 2'd0;
        end
    end else begin
        case (dma_state)
            L_IDLE: begin
                dma_req <= 1'b0;

                // Round-robin arbiter: find next pending request
                // Search order: (last_served+1), (last_served+2), ..., wrapping around
                if (pending_load_sys != 8'd0) begin
                    // Priority encoder with round-robin starting point
                    if      (pending_load_sys[(last_served+1)&3'b111]) ctx_to_load <= (last_served+1)&3'b111;
                    else if (pending_load_sys[(last_served+2)&3'b111]) ctx_to_load <= (last_served+2)&3'b111;
                    else if (pending_load_sys[(last_served+3)&3'b111]) ctx_to_load <= (last_served+3)&3'b111;
                    else if (pending_load_sys[(last_served+4)&3'b111]) ctx_to_load <= (last_served+4)&3'b111;
                    else if (pending_load_sys[(last_served+5)&3'b111]) ctx_to_load <= (last_served+5)&3'b111;
                    else if (pending_load_sys[(last_served+6)&3'b111]) ctx_to_load <= (last_served+6)&3'b111;
                    else if (pending_load_sys[(last_served+7)&3'b111]) ctx_to_load <= (last_served+7)&3'b111;
                    else if (pending_load_sys[last_served])       ctx_to_load <= last_served;

                    dma_state <= L_START_LOAD;
                end
            end

            L_START_LOAD: begin
                // Calculate DMA address: base + (sfx_index * 68) >> 1 (word address)
                // Start DMA transfer for selected context
                dma_cnt <= 8'd0;
                dma_addr <= (base_addr >> 1) + sfx_index_req_8x[ctx_to_load] * (SFX_BYTES >> 1);
                dma_req <= 1'b1;
                dma_state <= L_LOAD;
            end

            L_LOAD: begin
                // DMA handshake: wait for ack, then pulse req for next transfer
                if (dma_ack) begin
                    // DMA acknowledge received - write data to context's SFX memory
                    // Big-endian: bits[15:8] = first byte, bits[7:0] = second byte

                    if (dma_cnt < 64) begin
                        // Bytes 0-63: Note data (32 notes × 2 bytes) - write to cache
                        sfx_notes[{ctx_to_load, dma_cnt[5:1]}] <= dma_rdata;
                    end else if (dma_cnt == 64) begin
                        // Bytes 64-65: FILTERS (byte 64) and SPEED (byte 65)
                        header_filters_sys_8x[ctx_to_load] <= dma_rdata[15:8];
                        header_speed_sys_8x[ctx_to_load] <= dma_rdata[7:0];
                    end else if (dma_cnt == 66) begin
                        // Bytes 66-67: LOOPST (byte 66) and LOOPEN (byte 67)
                        header_loopst_sys_8x[ctx_to_load] <= dma_rdata[15:8];
                        header_loopen_sys_8x[ctx_to_load] <= dma_rdata[7:0];
                    end

                    dma_cnt <= dma_cnt + 2;
                    dma_addr <= dma_addr + 1;  // Increment by 1 word (2 bytes)

                    if (dma_cnt + 2 >= SFX_BYTES) begin
                        // Done loading SFX - move to header scan
                        dma_req <= 1'b0;
                        dma_state <= L_SCAN;
                    end else begin
                        // More data to fetch - pulse request for next transfer
                        dma_req <= 1'b1;
                    end
                end else begin
                    // No ack - clear pulse (single cycle only)
                    dma_req <= 1'b0;
                end
            end

            L_SCAN: begin
                // Decode SFX header for current context
                speed_byte_sys_8x[ctx_to_load] <= (header_speed_sys_8x[ctx_to_load] == 8'd0) ?
                                                   8'd1 : header_speed_sys_8x[ctx_to_load];
                bass_flag_sys_8x[ctx_to_load] <= header_speed_sys_8x[ctx_to_load][0];
                loop_start_sys_8x[ctx_to_load] <= header_loopst_sys_8x[ctx_to_load][5:0];
                loop_end_sys_8x[ctx_to_load] <= header_loopen_sys_8x[ctx_to_load][5:0];
                filt_noiz_sys_8x[ctx_to_load] <= header_filters_sys_8x[ctx_to_load][1];
                filt_buzz_sys_8x[ctx_to_load] <= header_filters_sys_8x[ctx_to_load][2];

                // filt_detune: (x/8)%3 using bit shift and mod3 lookup
                case (header_filters_sys_8x[ctx_to_load][7:3])
                    5'd0, 5'd3, 5'd6, 5'd9, 5'd12, 5'd15, 5'd18, 5'd21, 5'd24, 5'd27, 5'd30:
                        filt_detune_sys_8x[ctx_to_load] <= 2'd0;
                    5'd1, 5'd4, 5'd7, 5'd10, 5'd13, 5'd16, 5'd19, 5'd22, 5'd25, 5'd28, 5'd31:
                        filt_detune_sys_8x[ctx_to_load] <= 2'd1;
                    default:
                        filt_detune_sys_8x[ctx_to_load] <= 2'd2;
                endcase

                // filt_reverb: (x/24)%3
                case (header_filters_sys_8x[ctx_to_load][7:3])
                    5'd0, 5'd1, 5'd2, 5'd9, 5'd10, 5'd11, 5'd18, 5'd19, 5'd20, 5'd27, 5'd28, 5'd29:
                        filt_reverb_sys_8x[ctx_to_load] <= 2'd0;
                    5'd3, 5'd4, 5'd5, 5'd12, 5'd13, 5'd14, 5'd21, 5'd22, 5'd23, 5'd30, 5'd31:
                        filt_reverb_sys_8x[ctx_to_load] <= 2'd1;
                    default:
                        filt_reverb_sys_8x[ctx_to_load] <= 2'd2;
                endcase

                // filt_dampen: (x/72)%3
                case (header_filters_sys_8x[ctx_to_load][7:3])
                    5'd0, 5'd1, 5'd2, 5'd3, 5'd4, 5'd5, 5'd6, 5'd7, 5'd8:
                        filt_dampen_sys_8x[ctx_to_load] <= 2'd0;
                    5'd9, 5'd10, 5'd11, 5'd12, 5'd13, 5'd14, 5'd15, 5'd16, 5'd17:
                        filt_dampen_sys_8x[ctx_to_load] <= 2'd1;
                    default:
                        filt_dampen_sys_8x[ctx_to_load] <= 2'd2;
                endcase

                // Check if waveform instrument (bit 7 of loop_start, only for SFX 0-7)
                is_waveform_inst_sys_8x[ctx_to_load] <= (sfx_index_req_8x[ctx_to_load] <= 6'd7) &&
                                                         header_loopst_sys_8x[ctx_to_load][7];

                // Signal completion via toggle
                load_done_toggle_sys[ctx_to_load] <= ~load_done_toggle_sys[ctx_to_load];

                // Update round-robin pointer
                last_served <= ctx_to_load;

                // Return to idle to check for more requests
                dma_state <= L_IDLE;
            end

            default: begin
                dma_state <= L_IDLE;
            end
        endcase
    end
end

//==============================================================
// CDC: clk_sys -> clk_pcm_16x
//==============================================================

// Toggle synchronizers and sticky flags(clk_pcm_16x domain)
// Each toggle goes through a 2-flop synchronizer (stage 1, stage 2); a third,
// ordinary register holds the previous stage-2 value for edge detection, so
// the possibly-metastable stage 1 never feeds logic.
(* ASYNC_REG = "TRUE" *) reg [7:0] load_done_toggle_pcm;        // CDC stage 1
(* ASYNC_REG = "TRUE" *) reg [7:0] load_done_toggle_pcm_q;      // CDC stage 2
reg [7:0] load_done_toggle_pcm_prev;                            // edge detect
reg [7:0] load_done_pcm_sticky;  // Sticky flag for load completion (persist until cleared)

// Force stop/release synchronizers and sticky flags
(* ASYNC_REG = "TRUE" *) reg [7:0] force_stop_toggle_pcm;       // CDC stage 1
(* ASYNC_REG = "TRUE" *) reg [7:0] force_stop_toggle_pcm_q;     // CDC stage 2
reg [7:0] force_stop_toggle_pcm_prev;                           // edge detect
reg [7:0] force_stop_pcm_sticky;  // Sticky flags for force_stop (persist until cleared)

(* ASYNC_REG = "TRUE" *) reg [7:0] force_release_toggle_pcm;    // CDC stage 1
(* ASYNC_REG = "TRUE" *) reg [7:0] force_release_toggle_pcm_q;  // CDC stage 2
reg [7:0] force_release_toggle_pcm_prev;                        // edge detect
reg [7:0] force_release_pcm_sticky;  // Sticky flags for force_release (persist until cleared)

// Global run enable (clk_sys -> clk_pcm_16x)
(* ASYNC_REG = "TRUE" *) reg run_pcm_d, run_pcm_q;

// HWFX synchronizers (clk_sys -> clk_pcm_16x)
always @(posedge clk_sys) begin
    if (!resetn_sys) begin
        hwfx_5f40_sys <= 8'd0;
        hwfx_5f41_sys <= 8'd0;
        hwfx_5f42_sys <= 8'd0;
        hwfx_5f43_sys <= 8'd0;
    end else begin
        hwfx_5f40_sys <= hwfx_5f40;
        hwfx_5f41_sys <= hwfx_5f41;
        hwfx_5f42_sys <= hwfx_5f42;
        hwfx_5f43_sys <= hwfx_5f43;
    end
end

// Synchronize custom load request to clk_sys
always @(posedge clk_sys) begin
    if (!resetn_sys) begin
        custom_load_toggle_sys <= 4'd0;
        custom_load_toggle_sys_q <= 4'd0;
        custom_load_toggle_sys_prev <= 4'd0;
    end else begin
        custom_load_toggle_sys <= custom_load_toggle_pcm;
        custom_load_toggle_sys_q <= custom_load_toggle_sys;
        custom_load_toggle_sys_prev <= custom_load_toggle_sys_q;
    end
end

// Synchronize to clk_pcm_16x and detect edges
always @(posedge clk_pcm_16x) if (pcm_8x_ce) begin
    if (!core_resetn) begin
        load_done_toggle_pcm <= 8'd0;
        load_done_toggle_pcm_q <= 8'd0;
        load_done_toggle_pcm_prev <= 8'd0;
        force_stop_toggle_pcm <= 8'd0;
        force_stop_toggle_pcm_q <= 8'd0;
        force_stop_toggle_pcm_prev <= 8'd0;
        force_release_toggle_pcm <= 8'd0;
        force_release_toggle_pcm_q <= 8'd0;
        force_release_toggle_pcm_prev <= 8'd0;
        run_pcm_d <= 1'b0;
        run_pcm_q <= 1'b0;
    end else begin
        // Two-stage synchronizers, plus previous value for edge detection
        load_done_toggle_pcm <= load_done_toggle_sys;
        load_done_toggle_pcm_q <= load_done_toggle_pcm;
        load_done_toggle_pcm_prev <= load_done_toggle_pcm_q;

        force_stop_toggle_pcm <= force_stop_toggle_sys;
        force_stop_toggle_pcm_q <= force_stop_toggle_pcm;
        force_stop_toggle_pcm_prev <= force_stop_toggle_pcm_q;

        force_release_toggle_pcm <= force_release_toggle_sys;
        force_release_toggle_pcm_q <= force_release_toggle_pcm;
        force_release_toggle_pcm_prev <= force_release_toggle_pcm_q;

        run_pcm_d <= run;
        run_pcm_q <= run_pcm_d;
    end
end

always @(posedge clk_pcm_16x) if (pcm_8x_ce) begin
    if (!core_resetn) begin
        hwfx_5f40_pcm <= 8'd0;
        hwfx_5f40_pcm_q <= 8'd0;
        hwfx_5f41_pcm <= 8'd0;
        hwfx_5f41_pcm_q <= 8'd0;
        hwfx_5f42_pcm <= 8'd0;
        hwfx_5f42_pcm_q <= 8'd0;
        hwfx_5f43_pcm <= 8'd0;
        hwfx_5f43_pcm_q <= 8'd0;
    end else begin
        hwfx_5f40_pcm <= hwfx_5f40_sys;
        hwfx_5f40_pcm_q <= hwfx_5f40_pcm;
        hwfx_5f41_pcm <= hwfx_5f41_sys;
        hwfx_5f41_pcm_q <= hwfx_5f41_pcm;
        hwfx_5f42_pcm <= hwfx_5f42_sys;
        hwfx_5f42_pcm_q <= hwfx_5f42_pcm;
        hwfx_5f43_pcm <= hwfx_5f43_sys;
        hwfx_5f43_pcm_q <= hwfx_5f43_pcm;
    end
end

// Edge detection strobes (transient, single-cycle pulses)
wire [7:0] force_stop_strobe = force_stop_toggle_pcm_q ^ force_stop_toggle_pcm_prev;
wire [7:0] force_release_strobe = force_release_toggle_pcm_q ^ force_release_toggle_pcm_prev;
wire [7:0] load_done_strobe = load_done_toggle_pcm_q ^ load_done_toggle_pcm_prev;

//==============================================================
// Load Done Handler Task (clk_pcm_16x domain)
//==============================================================
// Handle DMA load completion in IDLE state
task load_done;
    begin
        // Copy header data from clk_sys domain (CDC crossing - safe because sys domain is idle)
        speed_byte_nx = speed_byte_sys_8x[ctx_idx];
        bass_flag_nx = bass_flag_sys_8x[ctx_idx];
        is_waveform_inst_nx = is_waveform_inst_sys_8x[ctx_idx];
        loop_start_nx = loop_start_sys_8x[ctx_idx];
        loop_end_nx = loop_end_sys_8x[ctx_idx];
        filt_noiz_nx = filt_noiz_sys_8x[ctx_idx];
        filt_buzz_nx = filt_buzz_sys_8x[ctx_idx];
        filt_detune_nx = filt_detune_sys_8x[ctx_idx];
        filt_reverb_nx = filt_reverb_sys_8x[ctx_idx];
        filt_dampen_nx = filt_dampen_sys_8x[ctx_idx];
        sfx_length_val_nx = sfx_length_req_8x[ctx_idx];

        // Initialize playback state for this context
        note_idx_nx = (sfx_offset_req_8x[ctx_to_load] > 6'd31) ?
                                        6'd31 : sfx_offset_req_8x[ctx_to_load];
        notes_played_nx = 6'd0;  // Reset note counter
        // Don't reset phase accumulator as it will result in pops in between SFX when playing music.
        //phase_acc_nx = 0;
        //detune_acc_nx = 0;
        releasing_nx = 1'b0;
        note_offset_nx = 0;
        attack_ctr_nx = {ATK_REL_BITS{1'd0}};
        release_ctr_nx = {ATK_REL_BITS{1'd1}};
        arp_active_nx = 1'b0;
        arp_accum_nx = 3'd0;
        next_group_pos_nx = 2'd0;

        // Waveform instrument gets special initialization
        // Use is_waveform_inst_sys_8x directly since is_waveform_inst_8x was just updated above
        if (is_waveform_inst_sys_8x[ctx_idx]) begin
            cur_custom_nx = 1'd0;
            cur_eff_nx = 3'd0;
            cur_vol_nx = 3'd5;
            cur_wave_nx = 3'd0;
            cur_pitch_nx = 6'd24;
            attack_ctr_nx = {ATK_REL_BITS{1'b1}};
            releasing_nx = 1'b0;
            // Clear sfx_data to prevent playing from stale data
            sfx_data_nx = 16'd0;
            // Waveform instruments start immediately in PLAYING
            pcm_state[ctx_idx] <= PCM_PLAYING;
        end else begin
            eff_inc_nx = 0;
            detune_inc_nx = 0;
            eff_vol_nx = 0;
            cur_eff_nx = 3'd0;
            cur_vol_nx = 3'd0;
            cur_pitch_nx = 6'd0;

            // Note instruments: Set counters to just before note tick so normal timing logic handles initial decode
            // Need to be 3 samples before tick to allow time for:
            // - Sample -3: Default RAM read of note_idx
            // - Sample -2: Check for arpeggio, read arpeggio note if needed
            // - Sample -1: decode_current_note(), advance_note()
            // - Sample 0: First note tick, transition from PCM_WARM_UP to PCM_PLAYING
            sample_ctr_nx = NOTE_TICK_DIV - 8'd3;
            note_ctr_nx = speed_byte_sys_8x[ctx_idx] - 8'd1;

            pcm_state[ctx_idx] <= PCM_WARM_UP;
        end
    end
endtask

//==============================================================
// DSP Effects & Pitch Calculation (clk_pcm_16x domain)
//==============================================================
task calculate_eff_inc;
    reg [INC_WID-1:0] base_inc;                // Base phase increment
    reg [INC_WID-1:0] base_inc_prev;           // Previous phase increment
    reg signed [VIB_WID-1:0] vib_temp;         // Vibrato temp
    reg signed [INC_WID:0] slide_diff;          // Slide difference (INC + sign bit)
    reg signed [VIB_WID-1:0] vibrato_alpha;    // Vibrato multiplier

    localparam VIB_0_5  = VIB_WID'($rtoi(0.5 * (2.0 ** VIB_PRC)));
    localparam VIB_0_25 = VIB_WID'($rtoi(0.25 * (2.0 ** VIB_PRC)));
    begin
        // Apply note effects to compute base phase increment
        case (cur_eff)
            3'd1: begin  // Slide from prev_pitch to cur_pitch
                if (prev_pitch != cur_pitch) begin
                    base_inc_prev = pitch_phase_inc[prev_pitch] >> (bass_flag ? 1 : 0);
                    base_inc = pitch_phase_inc[cur_pitch] >> (bass_flag ? 1 : 0);
                    // Linear interpolation: U18F18 base_inc = U18F18 base_inc_prev + S19F18 * U24F24 → S18F18
                    slide_diff = $signed({1'b0, base_inc}) - $signed({1'b0, base_inc_prev});
                    base_inc = base_inc_prev + `fp_slide_mul_su(slide_diff, note_offset);
                end else begin
                    base_inc = pitch_phase_inc[cur_pitch] >> (bass_flag ? 1 : 0);
                end
            end

            3'd2: begin  // Vibrato: ~7.5 Hz (10.77Hz), +/-~0.5 (0.53) semitone
                base_inc = (pitch_phase_inc[cur_pitch] >> (bass_flag ? 1 : 0));
                // S1F11 vibrato_alpha = abs(U11F11 eff_vib_phase - S12F11 0.5) - S12F11 0.25
                vib_temp = $signed({1'b0, eff_vib_phase}) - VIB_0_5;
                vibrato_alpha = $signed((vib_temp < 0 ? -vib_temp : vib_temp) - VIB_0_25);
                // U18F18 base_inc += U18F18 base_inc * S12F11 vibrato_alpha / 16
                base_inc = $unsigned($signed({1'b0, base_inc}) + `fp_vibrato_mul_us(base_inc, vibrato_alpha));
            end

            3'd3: begin  // Drop: freq *= (1.0 - note_offset)
                base_inc = pitch_phase_inc[cur_pitch] >> (bass_flag ? 1 : 0);
                // U18F18 base_inc = U18F18 base_inc * U24F24 ~note_offset → U18F18
                base_inc = `fp_drop_mul_uu(base_inc, ~note_offset);
            end

            default: begin  // No pitch effect (effects 0, 4, 5, 6, 7 affect volume only)
                base_inc = pitch_phase_inc[cur_pitch] >> (bass_flag ? 1 : 0);
            end
        endcase

        // Hardware FX: octave-down (bit 4-7 of hwfx_5f40 for channels 0-3)
        if (hwfx_5f40_val[{1'b1, voice_idx}]) begin
            base_inc = base_inc >> 1;
        end

        // Phase multiplier for custom instruments (CUSTOM->MAIN coupling)
        // MAIN contexts (ctx_idx[0]=1, odd) compute phase multiplier for output
        // CUSTOM contexts (ctx_idx[0]=0, even) will read from their paired MAIN (ctx_idx+1)
        if (is_main_context(ctx_idx) && cur_custom) begin
            // MAIN context (odd) with custom instrument: compute pitch ratio relative to C2
            // U18F12 phase_mult = U18F18 base_inc / U15F18 pitch_phase_inc[PITCH_REF_C2]
            phase_mult_8x[ctx_idx] = `fp_phase_mult_div_uu(base_inc, PITCH_INC_C2);
        end else begin
            phase_mult_8x[ctx_idx] = 0;
        end

        // CUSTOM instrument: apply phase multiplier from paired MAIN context
        // CUSTOM contexts (ctx_idx[0]=0, even) read phase_mult from their MAIN partner (ctx_idx+1)
        // MAIN contexts (ctx_idx[0]=1, odd) use base_inc directly
        if (!is_main_context(ctx_idx) && phase_mult_8x[ctx_idx + 1] != 0) begin
            // CUSTOM context (even): multiply base_inc by phase multiplier from MAIN
            // U18F18 eff_inc = U18F18 base_inc * U18F12 phase_mult → U18F18
            eff_inc_nx = `fp_custom_phase_mul_uu(base_inc, phase_mult_8x[ctx_idx + 1]);
        end else begin
            // MAIN context or CUSTOM without multiplier: use base_inc
            eff_inc_nx = base_inc;  // U18F18
        end
    end
endtask

task calculate_detune_inc;
    begin
        // Calculate detune phase increment based on waveform
        case (cur_wave)
            3'd0: begin  // TRIANGLE
                if (filt_detune == 2'd1)
                    detune_inc_nx = eff_inc - (eff_inc >> 2);
                else if (filt_detune == 2'd2)
                    detune_inc_nx = eff_inc + (eff_inc >> 1);
                else
                    detune_inc_nx = eff_inc;
            end

            3'd5: begin  // ORGAN
                if (filt_detune == 2'd1)
                    detune_inc_nx = eff_inc + (eff_inc >> 8);
                else if (filt_detune == 2'd2)
                    detune_inc_nx = (eff_inc + (eff_inc >> 8)) << 2;
                else
                    detune_inc_nx = eff_inc;
            end

            3'd7: begin  // PHASER
                if (filt_detune == 2'd1)
                    detune_inc_nx = eff_inc - (eff_inc >> 6);
                else if (filt_detune == 2'd2)
                    detune_inc_nx = (eff_inc + (eff_inc >> 8)) << 1;
                else
                    detune_inc_nx = eff_inc;
            end

            default: begin  // Other waveforms
                if (filt_detune == 2'd1)
                    detune_inc_nx = eff_inc + (eff_inc >> 8);
                else if (filt_detune == 2'd2)
                    detune_inc_nx = (eff_inc + (eff_inc >> 8)) << 1;
                else
                    detune_inc_nx = eff_inc;
            end
        endcase
    end
endtask

task calculate_eff_vol;
    reg signed [3:0] vol_diff;  // S4F0 volume difference
    begin
        // Volume effects
        case (cur_eff)
            3'd1: begin  // Slide: interpolate volume
                if (prev_vol > 3'd0) begin
                    // eff_vol = prev_vol + (cur_vol - prev_vol) * note_offset
                    vol_diff = $signed({1'b0, cur_vol}) - $signed({1'b0, prev_vol});
                    eff_vol_nx = (prev_vol << VOL_PRC) + VOL_WID'(({{NOFF_WID{vol_diff[3]}}, vol_diff} * $signed({{4'd0, note_offset}})) >>> (NOFF_WID - VOL_PRC));
                end else begin
                    eff_vol_nx = cur_vol << VOL_PRC;
                end
            end

            3'd4: begin  // Fade in: volume * note_offset
                // U8F5 eff_vol = U3F0 cur_vol * U24F24 note_offset → U8F5
                eff_vol_nx = `fp_vol_env_mul_uu(cur_vol, note_offset);
            end

            3'd5: begin  // Fade out: volume * (1.0 - note_offset)
                // U8F5 eff_vol = U3F0 cur_vol * U24F24 ~note_offset → U8F5
                eff_vol_nx = `fp_vol_env_mul_uu(cur_vol, ~note_offset);
            end

            default: begin  // No volume effect
                eff_vol_nx = cur_vol << VOL_PRC;
            end
        endcase
    end
endtask

//==============================================================
// Per-Context Note Timing & Processing (clk_pcm_16x domain)
//==============================================================
// Decode note task (sets current note parameters from RAM data)
task decode_current_note;
    reg [7:0] note_byte0;  // Low byte of current note
    reg [7:0] note_byte1;  // High byte of current note
    reg       custom;
    reg [2:0] eff;
    reg [3:0] vol;
    reg [2:0] wave;
    reg [5:0] pitch;
    reg       should_attack;
    begin
        // Save previous note for slide effect
        prev_pitch_nx = cur_pitch;
        prev_vol_nx = cur_vol;

        // Read note bytes from RAM (sfx_data was pre-fetched in main always block)
        // sfx_data[15:8] = byte0, sfx_data[7:0] = byte1
        note_byte0 = sfx_data[15:8];
        note_byte1 = sfx_data[7:0];

        // Decode note parameters
        custom = note_byte1[7];
        eff    = note_byte1[6:4];
        vol    = note_byte1[3:1];
        wave   = {note_byte1[0], note_byte0[7:6]};
        pitch  = note_byte0[5:0];

        // Store current note parameters
        cur_custom_nx = custom;
        cur_eff_nx = eff;
        cur_vol_nx = vol;
        cur_wave_nx = wave;
        cur_pitch_nx = pitch;

        // Check if attack is needed
        should_attack = (eff != 3'd1) &&
                        ((wave != cur_wave ||
                          pitch != cur_pitch ||
                          vol != cur_vol) ^ (custom == 1'b1 && eff == 3'd3));
        if (should_attack) begin
            attack_ctr_nx = {ATK_REL_BITS{1'd0}};
        end else begin
            attack_ctr_nx = {ATK_REL_BITS{1'b1}};
        end
        releasing_nx = 1'b0;
        note_offset_nx = 0;

        // Handle custom instruments: when cur_custom is set, trigger SFX loading on paired CUSTOM context
        if (custom && is_main_context(ctx_idx)) begin
            // MAIN context with custom instrument: request loading of SFX with ID = cur_wave on paired CUSTOM context
            if ((pcm_state[custom_from_main(ctx_idx)] == PCM_IDLE) || ((cur_wave != wave || pitch != cur_pitch || cur_vol == 3'd0) ^ (eff == 3'd3))) begin
                custom_load_toggle_pcm[voice_from_ctx(ctx_idx)] <= ~custom_load_toggle_pcm[voice_from_ctx(ctx_idx)];
                custom_load_wave_pcm[voice_from_ctx(ctx_idx)] <= wave;
                pcm_state[custom_from_main(ctx_idx)] <= PCM_IDLE;
            end
        end else if (!custom && is_main_context(ctx_idx) && cur_custom) begin
            // Switching away from custom instrument: stop the paired CUSTOM context's SFX
            pcm_state[custom_from_main(ctx_idx)] <= PCM_IDLE;
        end
    end
endtask

// Advance to next note task
task advance_note;
    output reg should_stop;
    output reg new_arpeggio_group;
    reg [5:0] new_note_idx;
    begin
        // Default: not stopping
        should_stop = 1'b0;

        // Compute new note_idx based on mode
        new_note_idx = note_idx; // default

        // Advance note index based on mode
        if (is_custom_context(ctx_idx)) begin
            // Custom instruments play in continuous loop mode
            if (note_idx == NOTE_MAX_INDEX) begin
                new_note_idx = 6'd0;
            end else begin
                new_note_idx = note_idx + 1;
            end
        end else if (sfx_length_val != 6'd0 && notes_played_8x[ctx_idx] >= sfx_length_val) begin
            should_stop = 1'b1;
        end else begin
            // Full SFX mode: check loop points
            if ((loop_start != 6'd0) && (loop_end == 6'd0)) begin
                // Play from 0 up to (but not including) loop_start, then stop
                if (note_idx >= loop_start) begin
                    should_stop = 1'b1;
                end else begin
                    new_note_idx = note_idx + 1;
                end
            end else if (loop_start == loop_end) begin
                // No loop: play through once
                if (note_idx == NOTE_MAX_INDEX + 1) begin
                    should_stop = 1'b1;
                end else begin
                    new_note_idx = note_idx + 1;
                end
            end else begin
                // Normal loop
                if (note_idx == loop_end - 1) begin
                    new_note_idx = loop_start;
                end else if (note_idx == NOTE_MAX_INDEX) begin
                    new_note_idx = loop_start;
                end else begin
                    new_note_idx = note_idx + 1;
                end
            end
        end

        // Apply the new note_idx and increment the note counter. It saturates
        // rather than wrapping, so it stays >= any length (max 63) and >= 32.
        note_idx_nx = new_note_idx;
        if (!should_stop && notes_played_8x[ctx_idx] != 6'd63) begin
            notes_played_nx = notes_played_8x[ctx_idx] + 6'd1;
        end

        // Reset arpeggio group position if we moved to a new group
        if (new_note_idx[5:2] != note_idx[5:2]) begin
            new_arpeggio_group <= 1'b1;
        end else begin
            new_arpeggio_group <= 1'b0;
        end
    end
endtask

// Advance sample and note timing
task advance_note_timing;
    reg should_stop;
    reg new_arpeggio_group;
    reg about_to_stop;
    reg should_release;
    reg [7:0] note_byte0;
    reg [7:0] note_byte1;
    reg next_custom;
    reg [2:0] next_eff;
    reg [3:0] next_vol;
    reg [2:0] next_wave;
    reg [5:0] next_pitch;
    begin
        // Start releasing N samples before the next note or arpeggio advance
        // Check if we're close to advancing
        if (sample_ctr == NOTE_TICK_DIV + 1 - (1 << ATK_REL_BITS)) begin
            if ((!arp_active && note_ctr >= speed_byte - 1) ||
                (arp_active && (arp_accum + 1 >= arp_speed))) begin
                // About to advance to next note - check if release is needed
                // Read next note's parameters from sfx_data (already prefetched)
                note_byte0 = sfx_data[15:8];
                note_byte1 = sfx_data[7:0];
                next_custom = note_byte1[7];
                next_eff    = note_byte1[6:4];
                next_vol    = note_byte1[3:1];
                next_wave   = {note_byte1[0], note_byte0[7:6]};
                next_pitch  = note_byte0[5:0];

                // Check if release is needed (same condition as should_attack)
                should_release = (next_eff != 3'd1) &&
                                 ((next_wave != cur_wave ||
                                     next_pitch != cur_pitch ||
                                     next_vol != cur_vol) ^ (next_custom == 1'b1 && next_eff == 3'd3));
                // Also release if we're about to stop this SFX
                about_to_stop = !is_custom_context(ctx_idx) &&
                                ((sfx_length_val != 6'd0 && notes_played_8x[ctx_idx] >= sfx_length_val) ||
                                (loop_start != 6'd0 && loop_end == 6'd0 && note_idx >= loop_start) ||
                                (loop_start == loop_end && note_idx == NOTE_MAX_INDEX + 1));
                if (should_release || about_to_stop) begin
                    releasing_nx = 1'b1;
                    release_ctr_nx = {ATK_REL_BITS{1'b0}};
                end else begin
                    releasing_nx = 1'b0;
                end
            end
        end

        // Arpeggio accumulator: increment every sample when arpeggio is active
        if (arp_active && sample_ctr >= NOTE_TICK_DIV - 1) begin
            if (arp_accum >= arp_speed - 1) begin
                arp_accum_nx = 3'd0;

                // Advance to next position in group
                next_group_pos_nx = (next_group_pos == 2'd3) ? 2'd0 : (next_group_pos + 2'd1);
            end else begin
                arp_accum_nx = arp_accum + 3'd1;
            end
        end

        // Sample counter: increment every cycle
        if (sample_ctr >= NOTE_TICK_DIV - 1) begin
            sample_ctr_nx = 8'd0;

            // Note counter: check if note should advance
            if (note_ctr >= speed_byte - 1) begin
                note_ctr_nx = 8'd0;

                // Save the current note index (note_idx is always the *next* note)
                cur_note_idx_nx = note_idx;

                // Advance to next note
                advance_note(should_stop, new_arpeggio_group);

                if (new_arpeggio_group) begin
                    next_group_pos_nx = 2'd0;
                end

                // Handle state transitions after first note advance
                if (should_stop) begin
                    pcm_state[ctx_idx] <= PCM_IDLE;
                    if (is_main_context(ctx_idx)) begin
                        sfx_done[voice_idx] <= 1'b1;
                    end
                end else begin
                    // Transition from warm-up to playing after first note decoded
                    pcm_state[ctx_idx] <= PCM_PLAYING;
                end
            end else begin
                note_ctr_nx = note_ctr + 1;
            end
        end else begin
            sample_ctr_nx = sample_ctr + 1;
        end
    end
endtask

// Noise state update task
task update_noise_state;
    begin
        // LFSR for noise
        lfsr_nx = {lfsr[14:0], lfsr[15]^lfsr[13]^lfsr[9]^lfsr[8]};
 
        if (filt_noiz) begin
            // Sample-and-hold LFSR update
            if (lfsr_repeat_counter == 6'd0) begin
                // Capture SAMP_WID bits from LFSR as signed sample
                lfsr_sample_nx = $signed(lfsr[SAMP_WID-1:0]);
                // Reset counter
                lfsr_repeat_counter_nx = ~cur_pitch;
            end else begin
                // Hold current sample, decrement counter
                lfsr_repeat_counter_nx = lfsr_repeat_counter - 6'd1;
            end
        end else begin
            // S19F18 brown_state -= S19F18 brown_state * U18F18 eff_inc * 8 (POST_SHIFT=3)
            // S19F18 brown_state += (lfsr < 0) ? S19F18 -1/32 : S19F18 1/32
            brown_state_nx = brown_state - `fp_brown_mul_su(brown_state, eff_inc) + (lfsr[7] ? -14'sd8192 : 14'sd8192);
        end
    end
endtask

// Tick one sample
task sample_tick;
    begin
        // Calculate effective phase increment
        calculate_eff_inc();

        // Calculate detune phase increment
        calculate_detune_inc();

        // Calculate effective volume
        calculate_eff_vol();

        // Phase accumulator updates
        if (phase_acc + eff_inc >= PHASE_ACC_MAX) begin
            phase_acc_nx = phase_acc + eff_inc - PHASE_ACC_MAX;
        end else begin
            phase_acc_nx = phase_acc + eff_inc;
        end
        detune_acc_nx = detune_acc + detune_inc;
        // Vibrato phase accumulator (~7.5 Hz (10.77 Hz) modulation)
        eff_vib_phase_nx = eff_vib_phase + 1;

        // Note offset ramp (for slide/drop effects)
        note_offset_nx = note_offset + {{(NOFF_WID - NOFF_LUT_WID){1'b0}}, note_offset_lut[speed_byte]};

        // Attack/release counters
        if (attack_ctr != {ATK_REL_BITS{1'b1}}) begin
            attack_ctr_nx = attack_ctr + 1;
        end

        // Release counter decrement
        if (release_ctr != {ATK_REL_BITS{1'd1}}) begin
            release_ctr_nx = release_ctr + 1;
        end

        // Update noise state (LFSR and brown noise)
        update_noise_state();
    end
endtask

//==============================================================
// Waveform Generation Tasks
//==============================================================

// Base waveform generation task
// Waveform generation task (takes phase accumulator as input)
task waveform_gen;
    input [PHASE_WID-1:0] phase_in;     // phase input (PHASE_WID bits)
    output [SAMP_WID-1:0] sample_out;   // waveform sample output (SAMP_WID bits)

    // Fixed-point constants for waveform generation (WAVE_WID bits)
    localparam signed [WAVE_WID-1:0] WAVE_ONE        = WAVE_WID'($rtoi(1.0 * (2.0 ** WAVE_PRC)));
    localparam signed [WAVE_WID-1:0] WAVE_TWO        = WAVE_WID'($rtoi(2.0 * (2.0 ** WAVE_PRC)));
    localparam signed [WAVE_WID-1:0] WAVE_THREE      = WAVE_WID'($rtoi(3.0 * (2.0 ** WAVE_PRC)));
    localparam signed [WAVE_WID-1:0] WAVE_FOUR       = WAVE_WID'($rtoi(4.0 * (2.0 ** WAVE_PRC)));
    localparam signed [WAVE_WID-1:0] WAVE_SIX        = WAVE_WID'($rtoi(6.0 * (2.0 ** WAVE_PRC)));

    localparam signed [WAVE_WID-1:0] WAVE_HALF       = WAVE_WID'($rtoi(0.5 * (2.0 ** WAVE_PRC)));
    localparam signed [WAVE_WID-1:0] WAVE_QUARTER    = WAVE_WID'($rtoi(0.25 * (2.0 ** WAVE_PRC)));
    localparam signed [WAVE_WID-1:0] WAVE_EIGHTH     = WAVE_WID'($rtoi(0.125 * (2.0 ** WAVE_PRC)));
    localparam signed [WAVE_WID-1:0] WAVE_0_875      = WAVE_WID'($rtoi(0.875 * (2.0 ** WAVE_PRC)));
    localparam signed [WAVE_WID-1:0] WAVE_0_975      = WAVE_WID'($rtoi(0.975 * (2.0 ** WAVE_PRC)));
    localparam signed [WAVE_WID-1:0] WAVE_0_653      = WAVE_WID'($rtoi(0.653 * (2.0 ** WAVE_PRC)));
    localparam signed [WAVE_WID-1:0] WAVE_0_83       = WAVE_WID'($rtoi(0.83 * (2.0 ** WAVE_PRC)));
    localparam signed [WAVE_WID-1:0] WAVE_0_085      = WAVE_WID'($rtoi(0.085 * (2.0 ** WAVE_PRC)));
    localparam signed [WAVE_WID-1:0] WAVE_NEG_1_875  = WAVE_WID'($rtoi(-1.875 * (2.0 ** WAVE_PRC)));
    localparam signed [WAVE_WID-1:0] WAVE_NEG_2_4375 = WAVE_WID'($rtoi(-2.4375 * (2.0 ** WAVE_PRC)));
    localparam signed [WAVE_WID-1:0] WAVE_0_125      = WAVE_WID'($rtoi(0.125 * (2.0 ** WAVE_PRC)));
    localparam signed [WAVE_WID-1:0] WAVE_0_2        = WAVE_WID'($rtoi(0.2 * (2.0 ** WAVE_PRC)));
    localparam signed [WAVE_WID-1:0] WAVE_1_5        = WAVE_WID'($rtoi(1.5 * (2.0 ** WAVE_PRC)));
    localparam signed [WAVE_WID-1:0] WAVE_0_3        = WAVE_WID'($rtoi(0.3 * (2.0 ** WAVE_PRC)));
    localparam [PHASE_WID-1:0] PHASE_109_110         = WAVE_WID'($rtoi(109.0/110.0 * (2.0 ** PHASE_PRC)));
    // Reciprocal constants for output scaling
    localparam signed [WAVE_WID-1:0] WAVE_DIV9 = WAVE_WID'($rtoi(1.0/9.0 * (2.0 ** WAVE_PRC)));
    localparam signed [WAVE_WID-1:0] WAVE_DIV6 = WAVE_WID'($rtoi(1.0/6.0 * (2.0 ** WAVE_PRC)));
    // Integer 3 at WAVE_WID width (for blend multiplication)
    localparam signed [WAVE_WID-1:0] WAVE_INT_THREE = 3;

    localparam signed [PHASE_WID-1:0] PHASE_HALF     = PHASE_WID'($rtoi(0.5 * (2.0 ** PHASE_PRC)));

    // Fixed-point constants for waveform output (SAMP_WID bits)
    localparam signed [SAMP_WID-1:0] SAMP_QUARTER = SAMP_WID'($rtoi(0.25 * (2.0 ** SAMP_PRC)));

    reg signed [WAVE_WID-1:0] t;        // phase fraction (used by all waveforms)
    // General-purpose temporaries - shared across mutually-exclusive waveforms
    reg signed [WAVE_WID-1:0] temp0;
    reg signed [WAVE_WID-1:0] temp1;
    reg signed [WAVE_WID-1:0] temp2;
    reg signed [WAVE_WID-1:0] temp3;
    reg signed [WAVE_WID-1:0] temp4;
    reg [PHASE_WID-1:0] temp5;           // unsigned
    // Specialized wide temporaries
    reg signed [2*WAVE_WID:0] organ_temp;
    reg signed [WAVE_WID+4:0] organ_abs;
    begin
        // Standard waveform generation using full phase precision

        t = $signed({{(WAVE_WID-WAVE_PRC){1'b0}},
                    (PHASE_PRC >= WAVE_PRC ?
                     phase_in[PHASE_PRC-1 : PHASE_PRC-WAVE_PRC] :
                     {phase_in[PHASE_PRC-1:0], {(WAVE_PRC-PHASE_PRC){1'b0}}})});

        case (cur_wave)
            3'd0: begin // TRIANGLE
                // S22F18 temp1 = (4 * S22F18 t) - S22F18 2.0
                temp1 = (t <<< 2) - WAVE_TWO;
                // abs(temp1)
                temp1 = temp1[WAVE_WID-1] ? -temp1 : temp1;
                // S22F18 temp2 = S22F18 1.0 - S22F18 temp1
                temp2 = WAVE_ONE - temp1;
                if (filt_buzz) begin
                    // Tilted saw component for blending
                    // Uses same formula as TILTED_SAW with a=0.875
                    if (t < WAVE_0_875) begin
                        // Rising segment: 2 * t / 0.875 - 1.0
                        // S22F18 temp4 = S22F18 t * 2
                        temp4 = t <<< 1;
                        // S22F18 temp3 = S22F18 temp4 / S22F18 0.875 - S22F18 1.0
                        temp3 = `fp_wave_div_ss(temp4, WAVE_0_875) - WAVE_ONE;
                    end else begin
                        // Falling segment: 2 * ((1 - t) / (1 - 0.875)) - 1.0
                        // S22F18 temp4 = (S22F18 1.0 - S22F18 t) * 2
                        temp4 = (WAVE_ONE - t) <<< 1;
                        // S22F18 temp3 = S22F18 temp4 / S22F18 0.125 - S22F18 1.0
                        temp3 = `fp_wave_div_ss(temp4, WAVE_0_125) - WAVE_ONE;
                    end
                    // Blend: 75% triangle + 25% tilted_saw
                    // S22F18 temp0 = (S22F18 temp2 * 3 + S22F18 temp3) >>> 2
                    temp0 = (($signed({{WAVE_WID{temp2[WAVE_WID-1]}}, temp2}) * WAVE_INT_THREE) +
                                     ($signed({{WAVE_WID{temp3[WAVE_WID-1]}}, temp3}))) >>> 2;
                end else begin
                    temp0 = temp2;
                end
                // Scale by 0.5
                // S22F18 temp0 = S22F18 temp0 >>> 1
                temp0 = temp0 >>> 1;
                // Extract SAMP_WID bits from WAVE_PRC offset
                sample_out = temp0[WAVE_PRC -: SAMP_WID];
            end

            3'd1: begin // TILTED SAW: asymmetric breakpoint
                // S22F18 temp1 = filt_buzz ? WAVE_0_975 : WAVE_0_875
                temp1 = filt_buzz ? WAVE_0_975 : WAVE_0_875;
                if (t < temp1) begin
                    // Rising segment: 2 * t / breakpoint - 1
                    // S22F18 temp2 = S22F18 t * 2 = S22F18 t << 1
                    temp2 = t <<< 1;
                    // S22F18 temp0 = S22F18 temp2 / S22F18 temp1 - S22F18 1
                    // Divide by each possible breakpoint constant and select the
                    // quotient: a constant divisor is far smaller than a divider
                    // whose divisor is selected at run time.
                    temp0 = (filt_buzz ? `fp_wave_div_ss(temp2, WAVE_0_975)
                                       : `fp_wave_div_ss(temp2, WAVE_0_875)) - WAVE_ONE;
                end else begin
                    // Falling segment: 2 * ((1 - t) / (1 - breakpoint)) - 1
                    // S22F18 temp2 = S22F18 1 - S22F18 t
                    temp2 = WAVE_ONE - t;
                    // S22F18 temp2 = S22F18 temp2 * 2
                    temp2 = temp2 <<< 1;
                    // S22F18 temp0 = S22F18 temp2 / (S22F18 1 - S22F18 temp1) - S22F18 1
                    // (constant divisors, as for the rising segment)
                    temp0 = (filt_buzz ? `fp_wave_div_ss(temp2, WAVE_ONE - WAVE_0_975)
                                       : `fp_wave_div_ss(temp2, WAVE_ONE - WAVE_0_875)) - WAVE_ONE;
                end
                // Scale by 0.5
                // S22F18 temp0 = S22F18 temp0 >>> 1
                temp0 = temp0 >>> 1;
                // Extract SAMP_WID bits from WAVE_PRC offset
                sample_out = temp0[WAVE_PRC -: SAMP_WID];
            end

            3'd2: begin // SAW: linear ramp with buzz harmonic
                if (t < WAVE_HALF) begin  // phase < 0.5
                    temp1 = t;
                end else begin
                    temp1 = t - WAVE_ONE;
                end
                if (filt_buzz) begin
                    // Buzz harmonic: ret * 0.83 - (condition ? 0.085 : 0)
                    // Condition: abs(phase_in mod 2 - 1) < 0.5
                    // phase_in mod 2 uses bits [PHASE_PRC:0] of phase_in
                    // temp4 = signed(phase_in mod 2) - 1
                    /*temp4 = $signed({{(WAVE_WID-WAVE_PRC-1){1'b0}},
                        (PHASE_PRC >= WAVE_PRC ?
                         phase_in[PHASE_PRC : PHASE_PRC-WAVE_PRC] :
                         {phase_in[PHASE_PRC:0], {(WAVE_PRC-PHASE_PRC-1){1'b0}}})}) - WAVE_ONE;*/
                    temp4 = $signed({{(WAVE_WID-WAVE_PRC-1){1'b0}}, phase_in[PHASE_PRC : PHASE_PRC-WAVE_PRC]}) - WAVE_ONE;
                    // abs(temp4)
                    temp4 = temp4[WAVE_WID-1] ? -temp4 : temp4;
                    // temp2 = (temp4 < 0.5) ? 0.085 : 0
                    temp2 = (temp4 < WAVE_HALF) ? WAVE_0_085 : 0;
                    // temp1 = temp1 * 0.83 - temp2
                    temp1 = `fp_wave_mul_ss(temp1, WAVE_0_83) - temp2;
                end
                // S22F18 temp0 = S22F18 temp1 * S22F18 0.653
                temp0 = `fp_wave_mul_ss(temp1, WAVE_0_653);
                sample_out = temp0[WAVE_PRC -: SAMP_WID];
            end

            3'd3: begin // SQUARE: 50% duty (40% with buzz), amplitude ±0.25
                if (filt_buzz) begin
                    sample_out = (phase_in[PHASE_PRC-1:PHASE_PRC-6] < 6'd26) ? SAMP_QUARTER : -SAMP_QUARTER;
                end else begin
                    sample_out = phase_in[PHASE_PRC-1] ? -SAMP_QUARTER : SAMP_QUARTER;
                end
            end

            3'd4: begin // PULSE: 31.6% duty (25.5% with buzz), amplitude ±0.25
                if (filt_buzz) begin
                    sample_out = (phase_in[PHASE_PRC-1:PHASE_PRC-5] < 5'd8) ? SAMP_QUARTER : -SAMP_QUARTER;
                end else begin
                    sample_out = (phase_in[PHASE_PRC-1:PHASE_PRC-5] < 5'd10) ? SAMP_QUARTER : -SAMP_QUARTER;
                end
            end

            3'd5: begin // ORGAN: piecewise triangle
                if (t < WAVE_HALF) begin  // First half (t < 0.5)
                    // Calculate 24 * t (treating 24 as integer, result is S22F18)
                    // This doesn't overflow S22F18 since t < 0.5
                    temp1 = t * 24;
                    // Subtract 6.0 (S22F18)
                    temp1 = temp1 - WAVE_SIX;
                    // Take absolute value
                    temp1 = temp1[WAVE_WID-1] ? -temp1 : temp1;
                    // Subtract from 3.0
                    temp1 = WAVE_THREE - temp1;
                end else begin  // Second half (t >= 0.5)
                    // (t * 16 - 12) rewritten as (t * 8 - 6) * 2 to avoid overflow
                    temp1 = t * 8 - WAVE_SIX;
                    temp1 = temp1 <<< 1;
                    // Take absolute value
                    temp1 = temp1[WAVE_WID-1] ? -temp1 : temp1;
                    // Subtract from 1.0
                    temp1 = WAVE_ONE - temp1;
                end

                // Buzz processing
                if (filt_buzz) begin
                    // temp1 * 2 + 3 > -1.875
                    // temp1 * 2 > -1.875 - 3 = -4.875
                    // temp1 > -4.875 / 2 = -2.4375
                    if (t < WAVE_HALF && temp1 > WAVE_NEG_2_4375) begin
                        // S22F18 temp1 = ((S22F18 temp1 * 2 + S22F18 3.0) * S22F18 0.2) - S22F18 1.0
                        //              = (S22F18 temp1 * WAVE_0_2 + WAVE_0_3) * 2 - S22F18 1.0
                        // WAVE_0_3 bias is added at product width before >>> 17 (POST_SHIFT=1)
                        temp1 = `fp_wave_x2_mul_ss_bias(temp1, WAVE_0_2, WAVE_0_3) - WAVE_ONE;
                    end else begin
                        if (t < WAVE_HALF) begin
                            // S22F18 temp1 = (S22F18 temp1 * 2) + S22F18 3.0
                            temp1 = (temp1 <<< 1) + WAVE_THREE;
                        end
                        // S22F18 temp1 = S22F18 temp1 + S22F18 0.5
                        temp1 = temp1 + WAVE_HALF;
                    end
                end

                // Divide by 9
                temp0 = `fp_wave_mul_ss(temp1, WAVE_DIV9);
                sample_out = temp0[WAVE_PRC -: SAMP_WID];
            end

            3'd6: begin // NOISE
                if (filt_noiz) begin
                    sample_out = lfsr_sample >>> 2;
                end else begin
                    // S8 sample_out = S19F18 brown_state * S19F18 (eff_inc - 1554/2^18)
                    sample_out = `fp_brown_out_mul_ss(brown_state, $signed({1'b0, eff_inc}) - 19'sd1554);
                end
            end

            3'd7: begin // PHASER: sum of triangle waves at 1.0x and ~0.99x freq
                // Primary triangle: 2 - abs(8*t - 4)
                temp2 = t * 8;
                temp2 = temp2 - WAVE_FOUR;
                temp2 = temp2[WAVE_WID-1] ? -temp2 : temp2;  // abs
                temp2 = WAVE_TWO - temp2;

                // Secondary triangle at 109/110 frequency
                // Calculate phase * 109/110, take fractional part
                temp5 = `fp_phase_mul_uu(phase_in, PHASE_109_110);
                // Extract t_secondary (fractional part)
                temp4 = $signed({{(WAVE_WID-WAVE_PRC){1'b0}},
                                (PHASE_PRC >= WAVE_PRC ?
                                 temp5[PHASE_PRC-1 : PHASE_PRC-WAVE_PRC] :
                                 {temp5[PHASE_PRC-1:0], {(WAVE_PRC-PHASE_PRC){1'b0}}})});
                // Calculate: 1 - abs(4 * t_sec - 2)
                temp1 = temp4 * 4;
                temp1 = temp1 - WAVE_TWO;
                temp1 = temp1[WAVE_WID-1] ? -temp1 : temp1;  // abs
                temp2 = temp2 + WAVE_ONE - temp1;

                // Buzz harmonics
                if (filt_buzz) begin
                    // Harmonic at 2x: 0.25 - abs(1 * ((phase*2 + 0.5) mod 1) - 0.5)
                    // phase*2 + 0.5, take fractional part
                    temp5 = (phase_in <<< 1) + PHASE_HALF;
                    temp4 = $signed({{(WAVE_WID-WAVE_PRC){1'b0}},
                                    (PHASE_PRC >= WAVE_PRC ?
                                     temp5[PHASE_PRC-1 : PHASE_PRC-WAVE_PRC] :
                                     {temp5[PHASE_PRC-1:0], {(WAVE_PRC-PHASE_PRC){1'b0}}})});
                    // Calculate: 0.25 - abs(t - 0.5)
                    temp1 = temp4 - WAVE_HALF;
                    temp1 = temp1[WAVE_WID-1] ? -temp1 : temp1;  // abs
                    temp2 = temp2 + WAVE_QUARTER - temp1;

                    // Harmonic at 4x: 0.125 - abs(0.5 * ((phase*4) mod 1) - 0.25)
                    // phase*4, take fractional part
                    temp5 = phase_in <<< 2;
                    temp4 = $signed({{(WAVE_WID-WAVE_PRC){1'b0}},
                                    (PHASE_PRC >= WAVE_PRC ?
                                     temp5[PHASE_PRC-1 : PHASE_PRC-WAVE_PRC] :
                                     {temp5[PHASE_PRC-1:0], {(WAVE_PRC-PHASE_PRC){1'b0}}})});
                    // Calculate: 0.125 - abs(0.5*t - 0.25)
                    temp1 = (temp4 >>> 1) - WAVE_QUARTER;  // 0.5*t - 0.25
                    temp1 = temp1[WAVE_WID-1] ? -temp1 : temp1;  // abs
                    temp2 = temp2 + WAVE_EIGHTH - temp1;
                end

                // Divide by 6
                temp0 = `fp_wave_mul_ss(temp2, WAVE_DIV6);
                sample_out = temp0[WAVE_PRC -: SAMP_WID];
            end
        endcase
    end
endtask

// Waveform sample generation task
task generate_waveform_sample;
    output [SAMP_WID-1:0] sample_out;

    reg signed [SAMP_WID-1:0] base_sample;
    reg signed [SAMP_WID-1:0] detune_sample;
    reg signed [SAMP_WID:0] sat_temp;
    reg signed [SAMP_WID:0] damp_err;
    reg signed [SAMP_WID-1:0] sample;
    begin
        // Generate base waveform sample
        if (is_waveform_inst) begin
            // Custom waveform: use pre-fetched 16-bit word from RAM, select byte
            // sfx_byte_sel: 0=high byte, 1=low byte; shift to fill SAMP_WID
            sample_out = sfx_byte_sel ? $signed(sfx_data[7:0]) << (SAMP_WID-8) : $signed(sfx_data[15:8]) << (SAMP_WID-8);
        end else if (cur_custom && is_main_context(ctx_idx)) begin
            sample_out = custom_pcm_out[voice_idx];
        end else begin
            base_sample = wf_base_sample;

            // Generate detune waveform sample if needed
            if (filt_detune != 2'd0 && cur_wave != 3'd6) begin
                detune_sample = wf_sample;
                // Mix base + (detune>>1) with saturation
                sat_temp = $signed({base_sample[SAMP_WID-1], base_sample}) + ($signed({detune_sample[SAMP_WID-1], detune_sample}) >>> 1);
                if (sat_temp > SAMP_MAX) sample_out = SAMP_MAX[SAMP_WID-1:0];
                else if (sat_temp < SAMP_MIN) sample_out = SAMP_MIN[SAMP_WID-1:0];
                else sample_out = sat_temp[SAMP_WID-1:0];
            end else begin
                sample_out = base_sample;
            end
        end
    end
endtask

//==============================================================
// Waveform Post-Processing Tasks
//==============================================================
// Reverb sample mixing (uses pre-read reverb data)
// This task only does the arithmetic - RAM access happens in main always block
// Uses flattened reverb array: reverb_flat[{ctx, idx}]
task apply_reverb_mix;
    inout [SAMP_WID-1:0] sample;

    reg signed [SAMP_WID:0] sat_temp;
    begin
        // Mix reverb data (from previous cycle's read) with current sample
        // Use single reverb array - reverb_rdata is already loaded with current context's reverb data
        if (eff_reverb != 2'd0) begin
            // Both short and long reverb use the same reverb_rdata register
            // The index wrap logic in the main always block handles the different tap lengths
            if (rev_idx < rev_idx_valid) begin
                sat_temp = $signed({sample[SAMP_WID-1], sample}) + ($signed({reverb_rdata[SAMP_WID-1], reverb_rdata}) >>> 1);
                if (sat_temp > SAMP_MAX) sample = SAMP_MAX[SAMP_WID-1:0];
                else if (sat_temp < SAMP_MIN) sample = SAMP_MIN[SAMP_WID-1:0];
                else sample = sat_temp[SAMP_WID-1:0];
            end
        end
    end
endtask

// Dampen filter application task
task apply_dampen;
    inout [SAMP_WID-1:0] sample;

    reg signed [SAMP_WID:0] damp_err;
    begin
        // Calculate dampen alpha with HWFX overrides
        if (hw_low_dmp && hw_high_dmp) begin
            damp_alpha_nx = DAMP_ALPHA_STRONG;
        end else if (hw_low_dmp) begin
            damp_alpha_nx = DAMP_ALPHA_HIGH;
        end else if (hw_high_dmp && filt_dampen < 2'd2) begin
            damp_alpha_nx = DAMP_ALPHA_LOW;
        end else begin
            case (filt_dampen)
                2'd0:    damp_alpha_nx = 0;
                2'd1:    damp_alpha_nx = DAMP_ALPHA_LOW;
                2'd2:    damp_alpha_nx = DAMP_ALPHA_HIGH;
                default: damp_alpha_nx = DAMP_ALPHA_STRONG;
            endcase
        end

        // Apply dampen filter (IIR lowpass)
        if (damp_alpha != 0) begin
            // damp_err = sample - damp_state (sign-extended)
            damp_err = $signed({sample[SAMP_WID-1], sample}) - $signed({damp_state[SAMP_WID-1], damp_state});
            // damp_state += damp_err * damp_alpha
            damp_state_nx = damp_state + `fp_damp_mul_su(damp_err, damp_alpha);
            sample = damp_state;
        end
    end
endtask

// Bitcrush/distort application task
task apply_bitcrush;
    inout [SAMP_WID-1:0] sample;
    begin
        // Apply bitcrush/distort (HWFX 0x5F42)
        if (hw_low_bcr) begin
            sample = {sample[SAMP_WID-1:2], 2'd0};
        end else if (hw_high_bcr) begin
            if (sample > SAMP_BCR_CLIP) sample = SAMP_BCR_CLIP;
            else if (sample < -SAMP_BCR_CLIP) sample = -SAMP_BCR_CLIP;
            sample = {sample[SAMP_WID-1:2], 2'd0};
        end
    end
endtask

//==============================================================
// PCM processing chain
//==============================================================
task process_pcm_chain;
    reg signed [SAMP_WID-1:0] sample;
    reg signed [SAMP_WID-1:0] sample_before;
    reg [ATK_REL_COEFF_WID-1:0] coeff;
    begin
        // Generate waveform sample
        generate_waveform_sample(sample);
        // Volume scaling: sample * eff_vol / VOL_DIVISOR
        sample = (($signed({{VOL_WID{sample[SAMP_WID-1]}}, sample}) * $signed({{SAMP_WID{1'b0}}, eff_vol}))) / VOL_DIVISOR;

        if (attack_ctr != {ATK_REL_BITS{1'b1}} || releasing) begin
            coeff = atk_rel_coeff[releasing ? release_ctr : attack_ctr];
            if (releasing) coeff = ~coeff;
            sample_before = sample;
            sample = `fp_ramp_mul_su($signed(sample), coeff);
        end

        // Save pre-reverb sample (for delay line write in main always block)
        pre_reverb_sample = sample;

        // Apply reverb (add delayed sample with saturation)
        apply_reverb_mix(sample);

        // Apply dampen filter
        apply_dampen(sample);

        // Apply bitcrush/distort
        apply_bitcrush(sample);

        // Final PCM output
        if (is_main_context(ctx_idx)) begin
            pcm_out[voice_idx] <= sample;
        end else begin
            // CUSTOM contexts (0,2,4,6) - store for use by paired MAIN contexts
            custom_pcm_out[voice_idx] <= sample;
        end
    end
endtask

//==============================================================
// Main processing loop
//==============================================================
task update_status_outputs;
    begin
        // Update status outputs for current context
        // Only output status for MAIN contexts (odd indices: 1,3,5,7)
        if (is_main_context(ctx_idx)) begin
            looping[voice_idx] <= (pcm_state[ctx_idx] == PCM_PLAYING) ? (loop_start < loop_end) : 1'b0;
            stat_sfx_index[voice_idx] <= (pcm_state[ctx_idx] == PCM_PLAYING) ? sfx_index_req_8x[ctx_idx] : 6'h3F;
            stat_note_index[voice_idx] <= (pcm_state[ctx_idx] == PCM_PLAYING) ? cur_note_idx_8x[ctx_idx] : 6'h3F;
        end
    end
endtask

reg [9:0] next_idx;
reg [10:0] next_idx_for_read;  // Read pointer (offset for short reverb)
reg ignore;
reg [4:0] sfx_read_addr;
reg [2:0] next_eff;

// Combinatorial wires for timing conditions
wire is_two_samples_before_main_note_tick;
wire is_two_samples_before_arp_note_tick;
wire is_one_sample_before_main_note_tick;
wire is_one_sample_before_arp_note_tick;
wire should_check_arpeggio_effect;
wire should_decode_note;

assign is_two_samples_before_main_note_tick = (sample_ctr == NOTE_TICK_DIV - 2) && (note_ctr >= speed_byte - 1);
assign is_two_samples_before_arp_note_tick = (sample_ctr == NOTE_TICK_DIV - 2) && arp_active && (arp_accum >= arp_speed - 1);
assign is_one_sample_before_main_note_tick = (sample_ctr == NOTE_TICK_DIV - 1) && (note_ctr >= speed_byte - 1);
assign is_one_sample_before_arp_note_tick = (sample_ctr == NOTE_TICK_DIV - 1) && arp_active && (arp_accum >= arp_speed - 1);
assign should_check_arpeggio_effect = !is_waveform_inst && is_two_samples_before_main_note_tick;
assign should_decode_note = !is_waveform_inst && ((!arp_active && is_one_sample_before_main_note_tick) || is_one_sample_before_arp_note_tick);

// One waveform generator serves both samples of each context: on the edge
// before a context's enabled edge it produces the base sample (from phase_acc),
// which is held in wf_base_sample, and on the enabled edge it produces the
// detune sample (from detune_acc). It reads only registered context state,
// which changes only on enabled edges, so both are the samples the enabled edge
// would have computed itself.
always @(posedge clk_pcm_16x) begin
    waveform_gen(pcm_8x_ce ? detune_acc : phase_acc, wf_sample);
    if (!pcm_8x_ce)
        wf_base_sample <= wf_sample;

    if (pcm_8x_ce) begin
        // Per-context state in distributed RAM: start from the stored values,
        // and store the next values once at the end of the step
        arp_accum_nx = arp_accum_8x[ctx_idx];
        arp_active_nx = arp_active_8x[ctx_idx];
        arp_speed_nx = arp_speed_8x[ctx_idx];
        attack_ctr_nx = attack_ctr_8x[ctx_idx];
        bass_flag_nx = bass_flag_8x[ctx_idx];
        brown_state_nx = brown_state_8x[ctx_idx];
        cur_custom_nx = cur_custom_8x[ctx_idx];
        cur_eff_nx = cur_eff_8x[ctx_idx];
        cur_note_idx_nx = cur_note_idx_8x[ctx_idx];
        cur_pitch_nx = cur_pitch_8x[ctx_idx];
        cur_vol_nx = cur_vol_8x[ctx_idx];
        cur_wave_nx = cur_wave_8x[ctx_idx];
        damp_alpha_nx = damp_alpha_8x[ctx_idx];
        damp_state_nx = damp_state_8x[ctx_idx];
        detune_acc_nx = detune_acc_8x[ctx_idx];
        detune_inc_nx = detune_inc_8x[ctx_idx];
        eff_inc_nx = eff_inc_8x[ctx_idx];
        eff_vib_phase_nx = eff_vib_phase_8x[ctx_idx];
        eff_vol_nx = eff_vol_8x[ctx_idx];
        filt_buzz_nx = filt_buzz_8x[ctx_idx];
        filt_dampen_nx = filt_dampen_8x[ctx_idx];
        filt_detune_nx = filt_detune_8x[ctx_idx];
        filt_noiz_nx = filt_noiz_8x[ctx_idx];
        filt_reverb_nx = filt_reverb_8x[ctx_idx];
        is_waveform_inst_nx = is_waveform_inst_8x[ctx_idx];
        lfsr_nx = lfsr_8x[ctx_idx];
        lfsr_repeat_counter_nx = lfsr_repeat_counter_8x[ctx_idx];
        lfsr_sample_nx = lfsr_sample_8x[ctx_idx];
        loop_end_nx = loop_end_8x[ctx_idx];
        loop_start_nx = loop_start_8x[ctx_idx];
        next_group_pos_nx = next_group_pos_8x[ctx_idx];
        note_ctr_nx = note_ctr_8x[ctx_idx];
        note_idx_nx = note_idx_8x[ctx_idx];
        note_offset_nx = note_offset_8x[ctx_idx];
        notes_played_nx = notes_played_8x[ctx_idx];
        phase_acc_nx = phase_acc_8x[ctx_idx];
        prev_pitch_nx = prev_pitch_8x[ctx_idx];
        prev_vol_nx = prev_vol_8x[ctx_idx];
        release_ctr_nx = release_ctr_8x[ctx_idx];
        releasing_nx = releasing_8x[ctx_idx];
        rev_idx_nx = rev_idx_8x[ctx_idx];
        rev_idx_valid_nx = rev_idx_valid_8x[ctx_idx];
        sample_ctr_nx = sample_ctr_8x[ctx_idx];
        sfx_byte_sel_nx = sfx_byte_sel_8x[ctx_idx];
        sfx_data_nx = sfx_data_8x[ctx_idx];
        sfx_length_val_nx = sfx_length_val_8x[ctx_idx];
        speed_byte_nx = speed_byte_8x[ctx_idx];

        if (!core_resetn) begin
            // Reset control signals
            sfx_done <= 4'd0;
            force_stop_pcm_sticky <= 8'd0;
            force_release_pcm_sticky <= 8'd0;
            load_done_pcm_sticky <= 8'd0;

            // Reset all contexts
            for (i=0; i<8; i=i+1) begin
                pcm_state[i] <= PCM_IDLE;
                // Initialize all other per-context registers
            end
            // Reset main voice output arrays
            for (i=0; i<4; i=i+1) begin
                looping[i] <= 1'b0;
                sfx_pass_done[i] <= 1'b0;
                pcm_out[i] <= 0;
                custom_pcm_out[i] <= 0;
                custom_load_wave_pcm[i] <= 3'd0;
            end
            custom_load_toggle_pcm <= 4'd0;
        end else begin
            // Clear sfx_done pulses (will be set again if needed in FSM)
            sfx_done <= 4'd0;

            // sfx_pass_done: high when voice has played through all 32 notes
            if (is_main_context(ctx_idx)) begin
                sfx_pass_done[voice_idx] <= (pcm_state[ctx_idx] == PCM_PLAYING) &&
                                            (notes_played_8x[ctx_idx] >= 6'd32);
            end

            // Set sticky flags on edge detection for ALL contexts
            force_stop_pcm_sticky <= force_stop_pcm_sticky | force_stop_strobe;
            force_release_pcm_sticky <= force_release_pcm_sticky | force_release_strobe;
            load_done_pcm_sticky <= load_done_pcm_sticky | load_done_strobe;

            // Clear PCM outputs for current context
            if (is_main_context(ctx_idx)) begin
                pcm_out[voice_idx] <= 0;
            end else begin
                custom_pcm_out[voice_idx] <= 0;
            end

            if (run_pcm_q) begin
                // State machine for current context
                case (pcm_state[ctx_idx])
                    PCM_IDLE: begin
                        // Wait for load completion
                        if (load_done_pcm_sticky[ctx_idx]) begin
                            load_done();  // Handle load completion - transitions to PCM_WARM_UP or PCM_PLAYING
                            load_done_pcm_sticky[ctx_idx] <= 1'b0;
                        end

                        // Clear force_stop if it arrives while idle (no effect)
                        force_stop_pcm_sticky[ctx_idx] <= 1'b0;
                        if (is_main_context(ctx_idx)) begin
                            // When idle force the associated CUSTOM context to idle too.
                            pcm_state[custom_from_main(ctx_idx)] <= PCM_IDLE;
                        end
                    end

                    PCM_WARM_UP, PCM_PLAYING: begin
                        // Active synthesis - process audio and handle transitions

                        // Handle force_stop (stop immediately)
                        if (force_stop_pcm_sticky[ctx_idx]) begin
                            pcm_state[ctx_idx] <= PCM_IDLE;
                            force_stop_pcm_sticky[ctx_idx] <= 1'b0;
                            if (is_main_context(ctx_idx)) begin
                                sfx_done[voice_idx] <= 1'b1;
                            end
                        end

                        // Handle force_release (disable looping, continue playing)
                        else if (force_release_pcm_sticky[ctx_idx]) begin
                            loop_end_nx = loop_start_8x[ctx_idx];
                            force_release_pcm_sticky[ctx_idx] <= 1'b0;
                            // State remains unchanged
                        end

                        // HWFX processing: if voice_idx bit set in hwfx_5f40_val then skip every other clock cycle, otherwise process every clock cycle
                        if (hwfx_5f40_val[{1'b1, voice_idx}] ? clock_toggle : 1'b1) begin
                            // Advance note timing
                            if (!is_waveform_inst) begin
                                advance_note_timing();
                            end

                            // Tick one sample - DSP updates only during playing
                            if (pcm_state[ctx_idx] == PCM_PLAYING) begin
                                sample_tick();
                            end

                            // Process PCM output chain (only if playing, not during warm-up)
                            if (pcm_state[ctx_idx] == PCM_PLAYING) begin
                                process_pcm_chain();
                            end else begin
                                pre_reverb_sample = 0;
                            end

                            // SFX RAM access logic
                            // Waveform instruments: always read from phase accumulator
                            // Note instruments:
                            //   - Default: read current note_idx
                            //   - 2 samples before main note tick: check for arpeggio effect, read arpeggio note if needed
                            if (is_waveform_inst) begin
                                // Waveform/PCM instrument: read from phase accumulator
                                sfx_read_addr = phase_acc[WAVE_PRC-1:WAVE_PRC-5];
                                sfx_byte_sel_nx = phase_acc[WAVE_PRC-6];
                            end else begin
                                // Note instrument: default read next note (note_idx)
                                sfx_read_addr = (note_idx <= NOTE_MAX_INDEX) ? note_idx[4:0] : 5'd0;
                                sfx_byte_sel_nx = 1'b0;

                                // 2 samples before main note tick: check if next note has arpeggio effect
                                if (should_check_arpeggio_effect) begin
                                    // sfx_data contains note_idx data from previous reads
                                    // Check effect field: sfx_data[7:0] is byte1, bits [6:4] are effect
                                    next_eff = sfx_data[6:4];
                                    if ((next_eff == 3'd6 || next_eff == 3'd7) && note_idx <= NOTE_MAX_INDEX) begin
                                        // Arpeggio effect detected! Read arpeggio note instead.
                                        sfx_read_addr = ({note_idx[5:2], next_group_pos} <= NOTE_MAX_INDEX) ? {note_idx[5:2], next_group_pos} : 5'd0;
                                        arp_active_nx = 1'b1;
                                        // Arpeggio speed calculation
                                        arp_speed_nx = (next_eff == 3'd6) ? ((speed_byte <= 8) ? 8'd2 : 8'd4) :
                                                                 (next_eff == 3'd7) ? ((speed_byte <= 8) ? 8'd4 : 8'd8) :
                                                                8'd0;
                                        // Initialize arpeggio state
                                        if (!arp_active) begin
                                            arp_accum_nx = 3'd7; // Will trigger decode_current_note and then become 0 on next sample tick
                                        end
                                    end else begin
                                        // No arpeggio effect
                                        // TODO: If the end of the main note does not end along with the end of the arpeggio note its envelope won't be released properly.
                                        arp_active_nx = 1'b0;
                                    end
                                end
                                else if (is_two_samples_before_arp_note_tick) begin
                                    // Arpeggio active. Read arpeggio note instead.
                                    sfx_read_addr = ({note_idx[5:2], next_group_pos} <= NOTE_MAX_INDEX) ? {note_idx[5:2], next_group_pos} : 5'd0;
                                end
                                // 1 sample before note tick: decode the note
                                else if (should_decode_note) begin
                                    decode_current_note();
                                end
                            end

                            // Reverb BRAM access (must be in main always block for proper inference)
                            // This happens every sample regardless of PREFETCH or PLAYING state
                            // Write always uses full REVERB_TAPS (== REVERB_TAPS_LONG == 732) for the delay line
                            // Read uses offset based on eff_reverb to achieve short vs long reverb effect

                            // Calculate next write index (always wraps at full length)
                            next_idx = (rev_idx + 1 == REVERB_TAPS) ? 9'd0 : rev_idx + 1;

                            // Calculate read index:
                            // - eff_reverb == 0 (no reverb): read from same position (will be 0 anyway)
                            // - eff_reverb == 1 (short, 366 taps): read 366 taps back from write position
                            // - eff_reverb == 2 (long, 732 taps): read from next_idx (1 step behind write)
                            // Since next_idx is always < REVERB_TAPS (wrapped), adding REVERB_TAPS doesn't overflow
                            // and (next_idx + REVERB_TAPS - tap_length) is always < 2*REVERB_TAPS
                            // So we can use: read_idx = next_idx + REVERB_TAPS - tap_length (no mod needed)
                            if (eff_reverb == 2'd1) begin
                                // Short reverb: read 366 taps back (offset of 366 in 732-entry array)
                                next_idx_for_read = (next_idx + (REVERB_TAPS - REVERB_TAPS_SHORT));
                                if (next_idx_for_read > REVERB_TAPS) next_idx_for_read = next_idx_for_read - REVERB_TAPS;
                            end else begin
                                // Long reverb (or no reverb): read from next_idx position
                                next_idx_for_read = next_idx;
                            end

                            // Read from next position, write to current position
                            // Read SFX note data from merged array (block RAM)
                            sfx_data_nx = sfx_notes[{ctx_idx, sfx_read_addr}];

                            // Flattened reverb array access for current context
                            // Address = ctx_idx * REVERB_TAPS + idx
                            reverb_rdata <= reverb_flat[{ctx_idx, next_idx_for_read[9:0]}];
                            reverb_flat[{ctx_idx, rev_idx}] <= pre_reverb_sample;

                            // Update reverb index to next position
                            rev_idx_nx = next_idx;
                            if (rev_idx > rev_idx_valid)
                                rev_idx_valid_nx = rev_idx + 1;
                        end // sample tick
                    end


                    default: begin
                        pcm_state[ctx_idx] <= PCM_IDLE;
                    end
                endcase
            end
        end

        // Update status outputs
        update_status_outputs();

        // Store the per-context state: the next values of the current context,
        // or during reset the reset values of the context being swept (state
        // without a reset value keeps its contents through a reset)
        if (core_resetn) begin
            arp_accum_8x[wctx] <= arp_accum_nx;
            arp_active_8x[wctx] <= arp_active_nx;
            arp_speed_8x[wctx] <= arp_speed_nx;
            attack_ctr_8x[wctx] <= attack_ctr_nx;
            bass_flag_8x[wctx] <= bass_flag_nx;
            brown_state_8x[wctx] <= brown_state_nx;
            cur_custom_8x[wctx] <= cur_custom_nx;
            cur_eff_8x[wctx] <= cur_eff_nx;
            cur_note_idx_8x[wctx] <= cur_note_idx_nx;
            cur_pitch_8x[wctx] <= cur_pitch_nx;
            cur_vol_8x[wctx] <= cur_vol_nx;
            cur_wave_8x[wctx] <= cur_wave_nx;
            damp_alpha_8x[wctx] <= damp_alpha_nx;
            damp_state_8x[wctx] <= damp_state_nx;
            detune_acc_8x[wctx] <= detune_acc_nx;
            detune_inc_8x[wctx] <= detune_inc_nx;
            eff_inc_8x[wctx] <= eff_inc_nx;
            eff_vib_phase_8x[wctx] <= eff_vib_phase_nx;
            eff_vol_8x[wctx] <= eff_vol_nx;
            filt_buzz_8x[wctx] <= filt_buzz_nx;
            filt_dampen_8x[wctx] <= filt_dampen_nx;
            filt_detune_8x[wctx] <= filt_detune_nx;
            filt_noiz_8x[wctx] <= filt_noiz_nx;
            filt_reverb_8x[wctx] <= filt_reverb_nx;
            is_waveform_inst_8x[wctx] <= is_waveform_inst_nx;
            lfsr_8x[wctx] <= lfsr_nx;
            lfsr_repeat_counter_8x[wctx] <= lfsr_repeat_counter_nx;
            lfsr_sample_8x[wctx] <= lfsr_sample_nx;
            loop_end_8x[wctx] <= loop_end_nx;
            loop_start_8x[wctx] <= loop_start_nx;
            next_group_pos_8x[wctx] <= next_group_pos_nx;
            note_ctr_8x[wctx] <= note_ctr_nx;
            note_idx_8x[wctx] <= note_idx_nx;
            note_offset_8x[wctx] <= note_offset_nx;
            notes_played_8x[wctx] <= notes_played_nx;
            phase_acc_8x[wctx] <= phase_acc_nx;
            prev_pitch_8x[wctx] <= prev_pitch_nx;
            prev_vol_8x[wctx] <= prev_vol_nx;
            release_ctr_8x[wctx] <= release_ctr_nx;
            releasing_8x[wctx] <= releasing_nx;
            rev_idx_8x[wctx] <= rev_idx_nx;
            rev_idx_valid_8x[wctx] <= rev_idx_valid_nx;
            sample_ctr_8x[wctx] <= sample_ctr_nx;
            sfx_byte_sel_8x[wctx] <= sfx_byte_sel_nx;
            sfx_data_8x[wctx] <= sfx_data_nx;
            sfx_length_val_8x[wctx] <= sfx_length_val_nx;
            speed_byte_8x[wctx] <= speed_byte_nx;
        end else begin
            speed_byte_8x[wctx] <= 8'd0;
            bass_flag_8x[wctx] <= 1'b0;
            is_waveform_inst_8x[wctx] <= 1'b0;
            loop_start_8x[wctx] <= 6'd0;
            loop_end_8x[wctx] <= 6'd0;
            filt_noiz_8x[wctx] <= 1'b0;
            filt_buzz_8x[wctx] <= 1'b0;
            filt_detune_8x[wctx] <= 2'd0;
            filt_reverb_8x[wctx] <= 2'd0;
            filt_dampen_8x[wctx] <= 2'd0;
            sfx_length_val_8x[wctx] <= 6'd0;
            sample_ctr_8x[wctx] <= 8'd0;
            note_ctr_8x[wctx] <= 8'd0;
            note_idx_8x[wctx] <= 6'd0;
            phase_acc_8x[wctx] <= 0;
            detune_acc_8x[wctx] <= 0;
            cur_note_idx_8x[wctx] <= 6'd0;
            cur_pitch_8x[wctx] <= 6'd0;
            cur_wave_8x[wctx] <= 3'd0;
            cur_vol_8x[wctx] <= 3'd0;
            cur_eff_8x[wctx] <= 3'd0;
            cur_custom_8x[wctx] <= 1'b0;
            prev_pitch_8x[wctx] <= 6'd0;
            prev_vol_8x[wctx] <= 3'd0;
            note_offset_8x[wctx] <= 0;
            attack_ctr_8x[wctx] <= {ATK_REL_BITS{1'b1}};
            release_ctr_8x[wctx] <= {ATK_REL_BITS{1'd1}};
            releasing_8x[wctx] <= 1'b0;
            arp_active_8x[wctx] <= 1'b0;
            arp_accum_8x[wctx] <= 3'd0;
            next_group_pos_8x[wctx] <= 2'd0;
            arp_speed_8x[wctx] <= 8'd0;
            eff_vib_phase_8x[wctx] <= 0;
            lfsr_8x[wctx] <= 16'hACE1;  // Non-zero seed
            brown_state_8x[wctx] <= 0;
            lfsr_repeat_counter_8x[wctx] <= 6'd0;
            lfsr_sample_8x[wctx] <= 0;
            damp_alpha_8x[wctx] <= 0;
            damp_state_8x[wctx] <= 0;
            rev_idx_8x[wctx] <= 9'd0;
            rev_idx_valid_8x[wctx] <= 9'd0;
        end
    end
end

endmodule
