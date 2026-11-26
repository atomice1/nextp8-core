//////////////////////////////////////////////////////////////////////////////////
// tb_nextp8_joystick.sv
// Joystick MMIO register testbench
// Copyright (C) 2026 Chris January
//////////////////////////////////////////////////////////////////////////////////

`timescale 1ns/1ns

module tb_nextp8_joystick ();

reg clock_50_i = 0;
always #10 clock_50_i = ~clock_50_i;

wire [20:0] ram_addr_o;
wire [15:0] ram_data_io;
wire ram_lb_n_o;
wire ram_ub_n_o;
wire ram_oe_n_o;
wire ram_we_n_o;
wire ram_cs_n_o;

tri1 ps2_clk_io;
tri1 ps2_data_io;
tri1 ps2_pin6_io;
tri1 ps2_pin2_io;

wire sd_cs0_n_o;
wire sd_cs1_n_o;
wire sd_sclk_o;
wire sd_mosi_o;
wire sd_miso_i = 1'b1;

wire flash_cs_n_o;
wire flash_sclk_o;
wire flash_mosi_o;
wire flash_miso_i;
wire flash_wp_o;
wire flash_hold_o;

reg joy0_p1 = 1'b1;
reg joy0_p2 = 1'b1;
reg joy0_p3 = 1'b1;
reg joy0_p4 = 1'b1;
reg joy0_p6 = 1'b1;
reg joy0_p9 = 1'b1;
reg joy1_p1 = 1'b1;
reg joy1_p2 = 1'b1;
reg joy1_p3 = 1'b1;
reg joy1_p4 = 1'b1;
reg joy1_p6 = 1'b1;
reg joy1_p9 = 1'b1;
wire joysel_o;

wire joy_p1, joy_p2, joy_p3, joy_p4, joy_p6, joy_p9;

assign joy_p1 = joysel_o ? joy1_p1 : joy0_p1;
assign joy_p2 = joysel_o ? joy1_p2 : joy0_p2;
assign joy_p3 = joysel_o ? joy1_p3 : joy0_p3;
assign joy_p4 = joysel_o ? joy1_p4 : joy0_p4;
assign joy_p6 = joysel_o ? joy1_p6 : joy0_p6;
assign joy_p9 = joysel_o ? joy1_p9 : joy0_p9;

wire audioext_l_o;
wire audioext_r_o;
wire audioint_o;

wire ear_port_i;
wire mic_port_o;

wire btn_divmmc_n_i = 1'b1;
wire btn_multiface_n_i = 1'b1;
wire btn_reset_n_i = 1'b1;

wire [7:0] keyb_row_o;
reg [6:0] keyb_col_i;

wire [3:0] rgb_r_o;
wire [3:0] rgb_g_o;
wire [3:0] rgb_b_o;
wire hsync_o;
wire vsync_o;
wire vgaclk_o;
wire vgaclkn_o;

wire [3:0] hdmi_p_o;
wire [3:0] hdmi_n_o;

wire i2c_scl_io;
wire i2c_sda_io;

wire esp_rx_i = 1'b1;
wire esp_tx_o;

wire pi_uart_rx_i = 1'b1;
wire pi_uart_tx_o;

wire XADC_VP;
wire XADC_VN;
wire XADC_15P;
wire XADC_15N;
wire XADC_7P;
wire XADC_7N;

wire [5:0] postcode_o;

wire sram_clk_i;
assign sram_clk_i = clock_50_i;

wire read_en_i;
wire write_en_i;
wire [20:0] addr_i;
wire lb_i;
wire ub_i;
wire [15:0] data_in_i;
wire [15:0] data_out_o;

sram_simple #(
    .MEM_FILE("joystick_test_rom.mem")
) sram (
    .read_en_i(read_en_i),
    .write_en_i(write_en_i),
    .addr_i(addr_i),
    .lb_i(lb_i),
    .ub_i(ub_i),
    .data_in_i(data_in_i),
    .data_out_o(data_out_o)
);

assign addr_i = ram_addr_o;
assign data_in_i = ~ram_we_n_o ? ram_data_io : 16'h0;
assign ram_data_io = ram_we_n_o ? data_out_o : 'bz;
assign lb_i = ~ram_lb_n_o;
assign ub_i = ~ram_ub_n_o;
assign read_en_i = ~ram_oe_n_o && ~ram_cs_n_o;
assign write_en_i = ~ram_we_n_o && ~ram_cs_n_o;

nextp8 #(
    .SIM(1)
) nextp8(
    .clock_50_i(clock_50_i),
    .ram_addr_o(ram_addr_o),
    .ram_data_io(ram_data_io),
    .ram_lb_n_o(ram_lb_n_o),
    .ram_ub_n_o(ram_ub_n_o),
    .ram_oe_n_o(ram_oe_n_o),
    .ram_we_n_o(ram_we_n_o),
    .ram_cs_n_o(ram_cs_n_o),
    .ps2_clk_io(ps2_clk_io),
    .ps2_data_io(ps2_data_io),
    .ps2_pin6_io(ps2_pin6_io),
    .ps2_pin2_io(ps2_pin2_io),
    .sd_cs0_n_o(sd_cs0_n_o),
    .sd_cs1_n_o(sd_cs1_n_o),
    .sd_sclk_o(sd_sclk_o),
    .sd_mosi_o(sd_mosi_o),
    .sd_miso_i(sd_miso_i),
    .joyp1_i(joy_p1),
    .joyp2_i(joy_p2),
    .joyp3_i(joy_p3),
    .joyp4_i(joy_p4),
    .joyp6_i(joy_p6),
    .joyp7_o(joy_p7),
    .joyp9_i(joy_p9),
    .joysel_o(joysel_o),
    .audioext_l_o(audioext_l_o),
    .audioext_r_o(audioext_r_o),
    .ear_port_i(ear_port_i),
    .btn_divmmc_n_i(btn_divmmc_n_i),
    .btn_multiface_n_i(btn_multiface_n_i),
    .btn_reset_n_i(btn_reset_n_i),
    .keyb_row_o(keyb_row_o),
    .keyb_col_i(keyb_col_i),
    .i2c_scl_io(i2c_scl_io),
    .i2c_sda_io(i2c_sda_io),
    .rgb_r_o(rgb_r_o),
    .rgb_g_o(rgb_g_o),
    .rgb_b_o(rgb_b_o),
    .hsync_o(hsync_o),
    .vsync_o(vsync_o),
    .vgaclk_o(vgaclk_o),
    .vgaclkn_o(vgaclkn_o),
    .hdmi_p_o(hdmi_p_o),
    .hdmi_n_o(hdmi_n_o),
    .esp_rx_i(esp_rx_i),
    .esp_tx_o(esp_tx_o),
    .pi_uart_rx_i(pi_uart_rx_i),
    .pi_uart_tx_o(pi_uart_tx_o),
    .XADC_VP(XADC_VP),
    .XADC_VN(XADC_VN),
    .XADC_15P(XADC_15P),
    .XADC_15N(XADC_15N),
    .XADC_7P(XADC_7P),
    .XADC_7N(XADC_7N),
    .postcode_o(postcode_o)
);

reg [5:0] last_postcode = 6'd0;
always @(posedge clock_50_i) begin
    if (postcode_o != last_postcode) begin
        last_postcode <= postcode_o;
        $display("Time %t: POST CODE = %d (joyp1=%b joyp2=%b joyp3=%b joyp4=%b joyp6=%b joyp9=%b)",
                 $time, postcode_o, joy_p1, joy_p2, joy_p3, joy_p4, joy_p6, joy_p9);
    end
end

initial begin
    $display("======================================");
    $display("=== JOYSTICK TESTBENCH STARTING ===");
    $display("======================================");

    // Wait for POST 6 (ROM started)
    wait(postcode_o == 6'd6);
    // ROM has delay loop, no need for extra delay here

    // Wait for POST 7 (initial release check)
    wait(postcode_o == 6'd7);
    $display("Time %t: ROM checking initial release state", $time);

    // Wait for POST 8 (initial release passed)
    wait(postcode_o == 6'd8);
    $display("Time %t: ROM verified initial release (all 0x00)", $time);

    joy0_p1 = 1'b1;  // up pressed (js0 bit 0)
    joy0_p2 = 1'b0;  // down pressed (js0 bit 1)
    joy0_p3 = 1'b1;  // left pressed (js0 bit 2)
    joy0_p4 = 1'b1;  // right pressed (js0 bit 3)
    joy0_p6 = 1'b1;  // btn1 pressed (js0 bit 4)
    joy0_p9 = 1'b1;  // btn2 pressed (js0 bit 5)

    // Wait for POST 10 (joystick 0 verified)
    wait(postcode_o == 6'd10);
    $display("Time %t: ROM verified joystick 0 (0x04)", $time);

    joy1_p1 = 1'b1;  // up pressed (js1 bit 0)
    joy1_p2 = 1'b1;  // down pressed (js1 bit 1)
    joy1_p3 = 1'b0;  // left pressed (js1 bit 2)
    joy1_p4 = 1'b1;  // right pressed (js1 bit 3)
    joy1_p6 = 1'b1;  // btn1 pressed (js1 bit 4)
    joy1_p9 = 1'b1;  // btn2 pressed (js1 bit 5)

    wait(postcode_o == 6'd11);

    // Latching test - ROM will set POST 13, then 14, 15, 16, 17
    wait(postcode_o == 6'd13);
    $display("Time %t: ROM starting latching test", $time);

    wait(postcode_o == 6'd14);
    wait(postcode_o == 6'd15);
    wait(postcode_o == 6'd16);
    wait(postcode_o == 6'd17);
    $display("Time %t: ROM verified latching", $time);

    // Wait for POST 22 (success)
    wait(postcode_o == 6'd22);
    $display("*************************************");
    $display("*** JOYSTICK TEST PASSED! ***");
    $display("*************************************");
    #100;
    $finish(0);
end

initial begin
    #10000000; // 10ms timeout
    $display("******************************");
    $display("*** TIMEOUT - TEST FAILED! ***");
    $display("******************************");
    $finish(1);
end

endmodule
