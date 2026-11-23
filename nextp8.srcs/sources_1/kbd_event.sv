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

// Key state already reported as events. Changes are compared against this rather
// than the previous cycle's matrix: only one event is pushed per cycle, so when
// several keys change in the same cycle (the membrane matrix updates all keys at
// once) the remaining changes are reported on the following cycles, not lost.
reg [255:0] kbd_reported;

// Keyboard event found flag for limiting to one event per cycle
reg kbd_event_found;
integer kbd_event_i;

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

// Keyboard event push logic
always @(posedge mclk) begin
    if (reset_mclk_q) begin
        kbd_push_req_reg <= 1'b0;
        kbd_push_data_reg <= 32'd0;
        kbd_reported <= 256'd0;
    end else begin
        kbd_push_req_reg <= 1'b0;  // Clear push request
        kbd_push_data_reg <= 32'd0;

        // Detect key press (bit went from 0 to 1)
        // Detect key release (bit went from 1 to 0)
        // Push events for each key whose state differs from the reported state
        // Process bits [255:1] (bit 0 is mem_kbd_active)
        // Note: Only one event per cycle due to kbd_event_found logic

        kbd_event_found = 1'b0;

        for (kbd_event_i = 1; kbd_event_i < 256; kbd_event_i = kbd_event_i + 1) begin
            if (!kbd_event_found) begin
                if (kbd_matrix_q[kbd_event_i] && !kbd_reported[kbd_event_i]) begin
                    // Press event (bit 31=0)
                    kbd_push_data_reg <= {1'b0, kbd_matrix_q[0], 2'b00, lock_keys, modifiers, 8'd0, kbd_event_i[7:0]};
                    kbd_push_req_reg <= 1'b1;
                    kbd_reported[kbd_event_i] <= 1'b1;
                    kbd_event_found = 1'b1;
                end else if (!kbd_matrix_q[kbd_event_i] && kbd_reported[kbd_event_i]) begin
                    // Release event (bit 31=1)
                    kbd_push_data_reg <= {1'b1, kbd_matrix_q[0], 2'b00, lock_keys, modifiers, 8'd0, kbd_event_i[7:0]};
                    kbd_push_req_reg <= 1'b1;
                    kbd_reported[kbd_event_i] <= 1'b0;
                    kbd_event_found = 1'b1;
                end
            end
        end
    end
end

endmodule

`default_nettype none
