// Keyboard event handling module
// nextp8 core for the ZX Spectrum Next
//
// Handles keyboard event detection, matrix latching, and queue interface
// in the mclk domain.
//
// Event format (32 bits):
//   [31]   0: press, 1: release
//   [30]   membrane mode
//   [29:28] reserved
//   [27:24] lock keys (mode, scroll, caps, num)
//   [23:16] modifiers (rgui, lgui, ralt, lalt, rctrl, lctrl, rshift, lshift)
//   [15:0]  scancode

`default_nettype none

module kbd_event (
    input wire mclk,
    input wire reset_mclk_q,

    // Keyboard matrix inputs (mclk domain)
    input wire [255:0] kbd_matrix_q,

    // Keyboard event queue interface
    output wire [31:0] kbd_push_data,
    output wire        kbd_push_req
);

// ============================================================================
// Keyboard event detection
// ============================================================================

// Keyboard event (32-bit) push signals - mclk domain registers
reg [31:0] kbd_push_data_reg;
reg kbd_push_req_reg;

// Key state already reported as events, one bit per key. Changes are compared
// against this rather than the previous cycle's matrix, so when several keys
// change in the same cycle (the membrane matrix updates all keys at once) each
// change is still reported, on a later cycle, rather than lost.
//
// The matrix is scanned one key per cycle: kbd_scan_idx steps through keys
// 1..255 (bit 0 is mem_kbd_active), so a full sweep takes 255 mclk cycles
// (6.5 us at 39.394 MHz), far faster than keys change. Comparing one key per cycle
// needs a 256:1 multiplexer instead of a 255-input priority chain, and lets
// kbd_reported live in a 256x1 distributed RAM.
(* ram_style = "distributed" *) reg kbd_reported [0:255];
reg [7:0] kbd_scan_idx;

// Distributed RAM has no reset, so after a reset one sweep writes zero to every
// entry (as the reset of the old register did) before any events are reported.
reg kbd_clearing;

// Modifier keys
wire kbd_lshift     = kbd_matrix_q['he1];
wire kbd_rshift     = kbd_matrix_q['he5];
wire kbd_lctrl      = kbd_matrix_q['he0];
wire kbd_rctrl      = kbd_matrix_q['he4];
wire kbd_lalt       = kbd_matrix_q['he2];
wire kbd_ralt       = kbd_matrix_q['he6];
wire kbd_lgui       = kbd_matrix_q['he3];
wire kbd_rgui       = kbd_matrix_q['he7];

wire [7:0] modifiers = {kbd_rgui, kbd_lgui, kbd_ralt, kbd_lalt, kbd_rctrl, kbd_lctrl, kbd_rshift, kbd_lshift};
wire [3:0] lock_keys = 4'd0;

assign kbd_push_data = kbd_push_data_reg;
assign kbd_push_req = kbd_push_req_reg;

// State of the key being scanned, and the state last reported for it
wire kbd_key_down     = kbd_matrix_q[kbd_scan_idx];
wire kbd_key_reported = kbd_reported[kbd_scan_idx];

// Reported-state RAM: one write port, written at the key being scanned
always @(posedge mclk) begin
    if (kbd_clearing)
        kbd_reported[kbd_scan_idx] <= 1'b0;
    else if (kbd_key_down != kbd_key_reported)
        kbd_reported[kbd_scan_idx] <= kbd_key_down;
end

// Keyboard event push logic
always @(posedge mclk) begin
    if (reset_mclk_q) begin
        kbd_push_req_reg <= 1'b0;
        kbd_push_data_reg <= 32'd0;
        kbd_scan_idx <= 8'd1;
        kbd_clearing <= 1'b1;
    end else begin
        kbd_push_req_reg <= 1'b0;  // Clear push request
        kbd_push_data_reg <= 32'd0;

        kbd_scan_idx <= (kbd_scan_idx == 8'd255) ? 8'd1 : kbd_scan_idx + 8'd1;
        if (kbd_scan_idx == 8'd255)
            kbd_clearing <= 1'b0;

        // Push an event if the scanned key differs from its reported state:
        // press (bit 31=0) if it went down, release (bit 31=1) if it went up
        if (!kbd_clearing && kbd_key_down != kbd_key_reported) begin
            kbd_push_data_reg <= {!kbd_key_down, kbd_matrix_q[0], 2'b00, lock_keys, modifiers, 8'd0, kbd_scan_idx};
            kbd_push_req_reg <= 1'b1;
        end
    end
end

endmodule

`default_nettype none
