// Testbench for the IS61WV204816BLL SRAM model (models/sram.sv), -10 grade.
//
// Covers every timing diagram in the datasheet:
//   Read Cycle No. 1  (address controlled)
//   Read Cycle No. 2  (OE# controlled)
//   Write Cycle No. 1 (CS# controlled, OE# HIGH or LOW)
//   Write Cycle No. 2 (WE# controlled, OE# HIGH during write)
//   Write Cycle No. 3 (WE# controlled, OE# LOW during write)
//   Write Cycle No. 4 (UB#/LB# controlled, CS# = OE# = LOW)
// For each cycle a clean run checks output behaviour / stored data with no
// violations, and every applicable violation is provoked individually and the
// exact set of reported violations is checked (dut.violation_names).
//
// Notes on violations that cannot occur in isolation:
//   * tHA = tHD = 0: an address/data "hold" violation is a change before the
//     end of the write, reported as tSA/tHA (+ tAW) or tSD. A change in the
//     same instant as the write ends is legal and is tested as such.
//   * tSA = 0: a setup violation is an address change after the write has
//     started, reported as tSA/tHA.
//   * Write Cycle No. 1: the WE# pulse encloses the CS# pulse, so tPWE cannot
//     be violated without also violating tSCS. tWC cannot be violated in
//     Write Cycle No. 3 without also violating tPWE2.
//   * Contention cannot occur in Write Cycle No. 1 (CS# HIGH before the write,
//     so the SRAM never drives).

`timescale 1ns/1ps

module tb_sram;

    reg  [20:0] addr = 0;
    reg  [15:0] dout = 16'hzzzz;   // testbench drive onto dq
    wire [15:0] dq;
    reg cs_n = 1, we_n = 1, oe_n = 1, lb_n = 1, ub_n = 1;

    assign dq = dout;

    sram #(.SPEED_GRADE(10), .VERBOSE(0)) dut (
        .addr(addr), .dq(dq), .cs_n(cs_n), .we_n(we_n), .oe_n(oe_n),
        .lb_n(lb_n), .ub_n(ub_n)
    );

    integer errors = 0;
    integer tests  = 0;
    logic [20:0] next_a = 21'h01000;

    //==========================================================================
    // Helpers
    //==========================================================================

    task automatic check(input string what, input [15:0] exp);
        if (dq !== exp) begin
            $display("FAIL @ %.3f ns: %s: dq=%h expected %h", $realtime, what, dq, exp);
            errors++;
        end
    endtask

    function automatic string join_sorted(ref string q[$]);
        string s;
        q.sort();
        s = "";
        foreach (q[i]) begin
            if (i > 0) s = {s, ","};
            s = {s, q[i]};
        end
        return s;
    endfunction

    function automatic string sort_list(string csv);
        string q[$];
        int st = 0;
        for (int i = 0; i <= csv.len(); i++) begin
            if (i == csv.len() || csv[i] == ",") begin
                if (i > st) q.push_back(csv.substr(st, i - 1));
                st = i + 1;
            end
        end
        return join_sorted(q);
    endfunction

    // Check the violations reported since the last call, then clear them
    task automatic expect_viol(input string name, input string exp);
        string g[$];
        string got, e;
        foreach (dut.violation_names[i]) g.push_back(dut.violation_names[i]);
        got = join_sorted(g);
        e   = sort_list(exp);
        tests++;
        if (got != e) begin
            $display("FAIL: %s: violations [%s], expected [%s]", name, got, e);
            errors++;
        end else begin
            $display("PASS: %-46s [%s]", name, got);
        end
        dut.violation_names.delete();
    endtask

    task automatic idle();
        cs_n = 1; we_n = 1; oe_n = 1; lb_n = 1; ub_n = 1; dout = 16'hzzzz;
        #30;
    endtask

    function automatic logic [20:0] new_addr();
        next_a += 21'h10;
        return next_a;
    endfunction

    //==========================================================================
    // Generic write cycle: event times in ns relative to the start (address
    // valid at t = 0); negative = event does not occur
    //==========================================================================

    typedef struct {
        real a_mid;          // address changes to A+1 during the cycle
        real cs_f, cs_r;
        real we_f, we_r;
        real be_f, be_r;     // UB# and LB# together
        real oe_f, oe_r;
        real d_on;           // data D1 driven
        real d_chg;          // data changes to D2 = ~D1
        real d_off;          // data released
        real a_next;         // address changes to A+2 (end of cycle)
    } wt_t;

    localparam logic [15:0] DATA1 = 16'hd1d1;   // placeholder for D1 in chk_at

    // Output checks to perform during the next run_write (time, value)
    real         chk_t[$];
    logic [15:0] chk_v[$];

    task automatic chk_at(input real t, input [15:0] v);
        chk_t.push_back(t);
        chk_v.push_back(v);
    endtask

    // mem_exp: 0 = don't check, 1 = mem[A] must be D1, 2 = must be D2
    task automatic run_write(input string name, input wt_t w, input string exp,
                             input int mem_exp = 0);
        logic [20:0] A  = new_addr();
        logic [15:0] D1 = {A[7:0] ^ 8'h5a, A[7:0] ^ 8'hc3};
        logic [15:0] D2 = ~D1;
        dut.mem[A] = 16'h0bad;
        addr = A;
        fork
            begin  // output checks, in ascending time order
                real tprev = 0;
                foreach (chk_t[i]) begin
                    #(chk_t[i] - tprev);
                    tprev = chk_t[i];
                    check($sformatf("%s: dq @ %.3f", name, chk_t[i]),
                          (chk_v[i] === DATA1) ? D1 : chk_v[i]);
                end
            end
            if (w.a_mid  >= 0) begin #(w.a_mid)  addr = A + 1;           end
            if (w.cs_f   >= 0) begin #(w.cs_f)   cs_n = 0;               end
            if (w.cs_r   >= 0) begin #(w.cs_r)   cs_n = 1;               end
            if (w.we_f   >= 0) begin #(w.we_f)   we_n = 0;               end
            if (w.we_r   >= 0) begin #(w.we_r)   we_n = 1;               end
            if (w.be_f   >= 0) begin #(w.be_f)   {ub_n, lb_n} = 2'b00;   end
            if (w.be_r   >= 0) begin #(w.be_r)   {ub_n, lb_n} = 2'b11;   end
            if (w.oe_f   >= 0) begin #(w.oe_f)   oe_n = 0;               end
            if (w.oe_r   >= 0) begin #(w.oe_r)   oe_n = 1;               end
            if (w.d_on   >= 0) begin #(w.d_on)   dout = D1;              end
            if (w.d_chg  >= 0) begin #(w.d_chg)  dout = D2;              end
            if (w.d_off  >= 0) begin #(w.d_off)  dout = 16'hzzzz;        end
            if (w.a_next >= 0) begin #(w.a_next) addr = A + 2;           end
        join
        chk_t.delete(); chk_v.delete();
        #15;
        idle();
        expect_viol(name, exp);
        if (mem_exp != 0 && dut.mem[A] !== ((mem_exp == 1) ? D1 : D2)) begin
            $display("FAIL: %s: mem=%h expected %h", name, dut.mem[A], (mem_exp == 1) ? D1 : D2);
            errors++;
        end
    endtask

    function automatic wt_t wt_none();
        wt_t w;
        w.a_mid = -1; w.cs_f = -1; w.cs_r = -1; w.we_f = -1; w.we_r = -1;
        w.be_f = -1; w.be_r = -1; w.oe_f = -1; w.oe_r = -1;
        w.d_on = -1; w.d_chg = -1; w.d_off = -1; w.a_next = -1;
        return w;
    endfunction

    // Write Cycle No. 1 (CS# controlled): WE#, UB#/LB# low first, CS# pulse
    //   tSA 2, tSCS 10, tAW 12, tPWB 11, tPWE 12, tSD 8, tWC 14
    function automatic wt_t wc1_base();
        wt_t w = wt_none();
        w.we_f = 1;  w.be_f = 1;  w.cs_f = 2;  w.d_on = 4;
        w.cs_r = 12; w.we_r = 13; w.be_r = 13; w.d_off = 13; w.a_next = 14;
        return w;
    endfunction

    // Write Cycle No. 2 (WE# controlled, OE# HIGH during write), preceded by a
    // read with OE# LOW; data applied after tHZOE.
    //   tSA 12, tPWE1 12, tSCS 24, tAW 24, tPWB 24, tSD 7.5, tWC 26
    function automatic wt_t wc2_base();
        wt_t w = wt_none();
        w.cs_f = 0;  w.be_f = 0;  w.oe_f = 0;  w.oe_r = 11; w.we_f = 12;
        w.d_on = 16.5; w.we_r = 24; w.d_off = 24.5; w.cs_r = 25; w.be_r = 25;
        w.a_next = 26;
        return w;
    endfunction

    // Write Cycle No. 3 (WE# controlled, OE# LOW), preceded by a read; data
    // applied after tHZWE, released before tLZWE.
    //   tSA 12, tPWE2 10.5, tSCS 22.5, tAW 22.5, tPWB 22.5, tSD 6, tWC 27
    function automatic wt_t wc3_base();
        wt_t w = wt_none();
        w.cs_f = 0;  w.be_f = 0;  w.oe_f = 0;  w.we_f = 12; w.d_on = 16.5;
        w.we_r = 22.5; w.d_off = 23.5; w.oe_r = 26; w.cs_r = 26; w.be_r = 26;
        w.a_next = 27;
        return w;
    endfunction

    // Write Cycle No. 4 (UB#/LB# controlled, CS# = OE# = WE# = LOW)
    //   tSA 1, tPWB 8.5, tSCS 9.5, tAW 9.5, tSD 7.5, tWC 10.5
    function automatic wt_t wc4_base();
        wt_t w = wt_none();
        w.cs_f = 0;  w.oe_f = 0;  w.we_f = 0;  w.be_f = 1;  w.d_on = 2;
        w.be_r = 9.5; w.d_off = 10; w.a_next = 10.5; w.we_r = 11;
        w.cs_r = 12; w.oe_r = 12;
        return w;
    endfunction

    //==========================================================================
    // Tests
    //==========================================================================

    wt_t w;
    logic [20:0] A;
    logic [15:0] D;

    initial begin
        #200;
        dut.violation_names.delete();

        //======================================================================
        $display("\n=== Read Cycle No. 1 (address controlled) ===");
        //======================================================================
        dut.mem[21'h10] = 16'h1111; dut.mem[21'h11] = 16'h2222;
        dut.mem[21'h12] = 16'h3333; dut.mem[21'h13] = 16'h4444;
        addr = 21'h10; cs_n = 0; oe_n = 0; lb_n = 0; ub_n = 0;
        #20 check("RC1 initial", 16'h1111);
        addr = 21'h11;
        #2.4  check("RC1 previous data held (tOHA)", 16'h1111);
        #0.2  check("RC1 undefined after tOHA", 16'hxxxx);
        #7.3  check("RC1 before tAA", 16'hxxxx);
        #0.2  check("RC1 valid at tAA", 16'h2222);
        #1.9  addr = 21'h12;                // tRC = 12
        #10.0 addr = 21'h13;                // tRC = 10 (exactly minimum)
        #12   check("RC1 after tRC = 10 cycle", 16'h4444);
        // Address bits skewed by 0.3 ns (post-implementation): 0x13 -> 0x12 -> 0x10
        addr[0] = 1'b0;
        #0.3  addr[1] = 1'b0;
        #2.1  check("RC1 skew: held tOHA from first bit", 16'h4444);   // t = 2.4
        #0.2  check("RC1 skew: undefined", 16'hxxxx);                  // t = 2.6
        #7.5  check("RC1 skew: before tAA from last bit", 16'hxxxx);   // t = 10.1
        #0.3  check("RC1 skew: valid tAA after last bit", 16'h1111);   // t = 10.4
        #12;
        expect_viol("RC1 clean (tAA, tOHA, tRC, skew)", "");

        addr = 21'h11;
        #8    addr = 21'h12;                // tRC = 8
        #7.9  check("RC1 tRC violation: data never valid", 16'hxxxx);
        #12   check("RC1 after tRC violation", 16'h3333);
        expect_viol("RC1 tRC violation", "tRC");

        #10   dout = 16'h0000;              // drive while SRAM drives valid data
        #1    dout = 16'hzzzz;
        #10   expect_viol("RC1 contention (valid data)", "contention,contention");

        addr = 21'h13;
        #3    dout = 16'h0000;              // drive while SRAM output undefined
        #1    dout = 16'hzzzz;
        #12   expect_viol("RC1 contention (undefined window)", "contention,contention");
        idle();
        dut.violation_names.delete();

        //======================================================================
        $display("\n=== Read Cycle No. 2 (OE# controlled) ===");
        //======================================================================
        // Address coincident with CS# LOW (note 1), OE# LOW 3 ns later
        A = new_addr(); D = 16'h1357; dut.mem[A] = D;
        addr = A; cs_n = 0; lb_n = 0; ub_n = 0;
        #2.9  check("RC2 before tLZCE/tLZOE", 16'hzzzz);
        #0.1  oe_n = 0;                     // t = 3
        #0.1  check("RC2 Low-Z after tLZCE", 16'hxxxx);
        #6.8  check("RC2 before tACE/tAA", 16'hxxxx);
        #0.2  check("RC2 valid at tACE/tAA", D);
        #4.9  oe_n = 1;                     // t = 15
        #0.1  check("RC2 OE# HIGH: undefined", 16'hxxxx);
        #4.8  check("RC2 before tHZOE", 16'hxxxx);
        #0.2  check("RC2 High-Z after tHZOE", 16'hzzzz);
        idle();
        expect_viol("RC2 clean (tLZCE, tACE, tAA, tHZOE)", "");

        // OE# late: tLZOE, tDOE; then CS# HIGH: tHZCE
        A = new_addr(); D = 16'h2468; dut.mem[A] = D;
        addr = A; cs_n = 0; lb_n = 0; ub_n = 0;
        #5.9  check("RC2 OE# late: before OE#", 16'hzzzz);
        #0.1  oe_n = 0;                     // t = 6
        #0.1  check("RC2 Low-Z at tLZOE", 16'hxxxx);
        #5.8  check("RC2 before tDOE", 16'hxxxx);
        #0.2  check("RC2 valid at tDOE", D);
        #2.9  cs_n = 1;                     // t = 15
        #0.1  check("RC2 CS# HIGH: undefined", 16'hxxxx);
        #4.8  check("RC2 before tHZCE", 16'hxxxx);
        #0.2  check("RC2 High-Z after tHZCE", 16'hzzzz);
        idle();
        expect_viol("RC2 clean (tLZOE, tDOE, tHZCE)", "");

        // UB#/LB# late: tLZB, tBA; then UB# HIGH: tHZB
        A = new_addr(); D = 16'h9ace; dut.mem[A] = D;
        addr = A; cs_n = 0; oe_n = 0;
        #7.9  check("RC2 BE late: before UB#/LB#", 16'hzzzz);
        #0.1  lb_n = 0; ub_n = 0;           // t = 8
        #0.1  check("RC2 Low-Z at tLZB", 16'hxxxx);
        #5.8  check("RC2 before tBA", 16'hxxxx);
        #0.2  check("RC2 valid at tBA", D);
        #5.9  ub_n = 1;                     // t = 20
        #0.1  check("RC2 UB# HIGH: upper undefined", {8'hxx, D[7:0]});
        #4.8  check("RC2 before tHZB", {8'hxx, D[7:0]});
        #0.2  check("RC2 upper High-Z after tHZB", {8'hzz, D[7:0]});
        idle();
        expect_viol("RC2 clean (tLZB, tBA, tHZB)", "");

        // Lower byte only
        A = new_addr(); D = 16'hbeef; dut.mem[A] = D;
        addr = A; cs_n = 0; oe_n = 0; lb_n = 0;
        #10.1 check("RC2 lower byte read", {8'hzz, D[7:0]});
        idle();
        expect_viol("RC2 clean (byte read)", "");

        // Bus driven before tLZCE and released in time: legal
        A = new_addr(); D = 16'h7531; dut.mem[A] = D;
        addr = A; cs_n = 0; oe_n = 0; lb_n = 0; ub_n = 0; dout = 16'h0000;
        #2.5  dout = 16'hzzzz;
        #8    check("RC2 valid after early bus release", D);
        idle();
        expect_viol("RC2 bus released before tLZCE", "");

        // tRC violation (CS#-selected read, address changed after 7 ns)
        A = new_addr();
        addr = A; cs_n = 0; oe_n = 0; lb_n = 0; ub_n = 0;
        #7    addr = A + 1;
        #15;
        idle();
        expect_viol("RC2 tRC violation", "tRC");

        // Contention in the Low-Z (undefined) window before data is valid
        A = new_addr();
        addr = A; cs_n = 0; oe_n = 0; lb_n = 0; ub_n = 0;
        #5    dout = 16'h0000;
        #1    dout = 16'hzzzz;
        #10;
        idle();
        expect_viol("RC2 contention (tLZ window)", "contention,contention");

        // Contention in the tHZOE window after OE# HIGH
        A = new_addr();
        addr = A; cs_n = 0; oe_n = 0; lb_n = 0; ub_n = 0;
        #15   oe_n = 1;
        #1    dout = 16'h0000;
        #1    dout = 16'hzzzz;
        #10;
        idle();
        expect_viol("RC2 contention (tHZOE window)", "contention,contention");

        //======================================================================
        $display("\n=== Write Cycle No. 1 (CS# controlled) ===");
        //======================================================================
        w = wc1_base();
        chk_at(3, 16'hzzzz); chk_at(8, DATA1); chk_at(13.5, 16'hzzzz);
        run_write("WC1 clean (OE# HIGH)", w, "", 1);
        w = wc1_base(); w.oe_f = 0; w.oe_r = 14;
        chk_at(3, 16'hzzzz); chk_at(13.5, 16'hzzzz);
        run_write("WC1 clean (OE# LOW)", w, "", 1);
        w = wc1_base(); w.d_chg = 12;
        run_write("WC1 data change at write end (tHD = 0)", w, "", 1);
        w = wc1_base(); w.a_mid = 12; w.a_next = 26;
        run_write("WC1 address change at write end (tHA = 0)", w, "", 1);

        w = wc1_base();
        w.we_f = 0.5; w.be_f = 0.5; w.cs_f = 1; w.d_on = 2; w.cs_r = 9;
        w.we_r = 9.2; w.be_r = 9.2; w.d_off = 9.2; w.a_next = 9.5;
        run_write("WC1 tWC violation", w, "tWC", 1);
        w = wc1_base(); w.cs_f = 5;
        run_write("WC1 tSCS violation", w, "tSCS");
        w = wc1_base(); w.a_mid = 3; w.a_next = 15;
        run_write("WC1 tSA violation", w, "tSA/tHA");
        w = wc1_base(); w.a_mid = 5; w.a_next = 17;
        run_write("WC1 tAW violation", w, "tSA/tHA,tAW");
        w = wc1_base(); w.a_mid = 11.999; w.a_next = 24;
        run_write("WC1 tHA violation", w, "tSA/tHA,tAW");
        w = wc1_base(); w.be_f = 5;
        run_write("WC1 tPWB violation", w, "tPWB,tPWB");
        w = wc1_base(); w.d_on = 7;
        run_write("WC1 tSD violation", w, "tSD,tSD");
        w = wc1_base(); w.d_chg = 11.999;
        run_write("WC1 tHD violation", w, "tSD,tSD");

        //======================================================================
        $display("\n=== Write Cycle No. 2 (WE# controlled, OE# HIGH) ===");
        //======================================================================
        w = wc2_base();
        chk_at(10.5, 16'h0bad); chk_at(11.5, 16'hxxxx); chk_at(15.9, 16'hxxxx);
        chk_at(16.1, 16'hzzzz); chk_at(20, DATA1);
        run_write("WC2 clean (read, tHZOE, write)", w, "", 1);
        w = wc2_base(); w.d_chg = 24;
        run_write("WC2 data change at write end (tHD = 0)", w, "", 1);
        w = wc2_base(); w.a_mid = 24; w.a_next = 36;
        run_write("WC2 address change at write end (tHA = 0)", w, "", 1);

        w = wt_none();
        w.cs_f = 0; w.be_f = 0; w.we_f = 0.5; w.d_on = 1; w.we_r = 9;
        w.d_off = 9.2; w.cs_r = 9.2; w.be_r = 9.2; w.a_next = 9.5;
        run_write("WC2 tWC violation", w, "tWC", 1);
        w = wc2_base(); w.cs_f = 17;
        run_write("WC2 tSCS violation", w, "tSCS");
        w = wc2_base(); w.a_mid = 13; w.a_next = 25;
        run_write("WC2 tSA violation", w, "tSA/tHA");
        w = wc2_base(); w.a_mid = 18; w.a_next = 30;
        run_write("WC2 tAW violation", w, "tSA/tHA,tAW");
        w = wc2_base(); w.a_mid = 23.999; w.a_next = 36;
        run_write("WC2 tHA violation", w, "tSA/tHA,tAW");
        w = wc2_base(); w.we_f = 17;
        run_write("WC2 tPWE1 violation", w, "tPWE1");
        w = wc2_base(); w.be_f = 17;
        run_write("WC2 tPWB violation", w, "tPWB,tPWB");
        w = wc2_base(); w.d_on = 19;
        run_write("WC2 tSD violation", w, "tSD,tSD");
        w = wc2_base(); w.d_chg = 23.999;
        run_write("WC2 tHD violation", w, "tSD,tSD");
        w = wc2_base(); w.d_on = 13;
        run_write("WC2 data applied within tHZOE", w, "contention,contention");

        //======================================================================
        $display("\n=== Write Cycle No. 3 (WE# controlled, OE# LOW) ===");
        //======================================================================
        w = wc3_base();
        chk_at(10.5, 16'h0bad); chk_at(12.1, 16'hxxxx); chk_at(15.9, 16'hxxxx);
        chk_at(16.1, 16'hzzzz); chk_at(20, DATA1); chk_at(24.4, 16'hzzzz);
        chk_at(24.6, DATA1);
        run_write("WC3 clean (tHZWE, write, tLZWE)", w, "", 1);
        w = wc3_base(); w.d_chg = 22.5; w.d_off = 23;
        run_write("WC3 data change at write end (tHD = 0)", w, "", 1);
        w = wc3_base(); w.a_mid = 22.5; w.a_next = 34.5;
        run_write("WC3 address change at write end (tHA = 0)", w, "", 1);

        w = wc3_base(); w.we_f = 0.5; w.d_on = 1; w.we_r = 9.5; w.d_off = 9.6; w.a_next = 9.7;
        run_write("WC3 tWC violation", w, "tPWE2,tWC", 1);
        w = wc3_base(); w.cs_f = 15;
        run_write("WC3 tSCS violation", w, "tSCS");
        w = wc3_base(); w.a_mid = 13; w.a_next = 25;
        run_write("WC3 tSA violation", w, "tSA/tHA");
        w = wc3_base(); w.a_mid = 16; w.a_next = 28;
        run_write("WC3 tAW violation", w, "tSA/tHA,tAW");
        w = wc3_base(); w.a_mid = 22.499; w.a_next = 34.5;
        run_write("WC3 tHA violation", w, "tSA/tHA,tAW");
        w = wc3_base(); w.we_r = 21.5; w.d_off = 22.5;
        run_write("WC3 tPWE2 violation", w, "tPWE2,tSD,tSD");
        w = wc3_base(); w.be_f = 15;
        run_write("WC3 tPWB violation", w, "tPWB,tPWB");
        w = wc3_base(); w.d_on = 17.5;
        run_write("WC3 tSD violation", w, "tSD,tSD");
        w = wc3_base(); w.d_chg = 22.499;
        run_write("WC3 tHD violation", w, "tSD,tSD");
        w = wc3_base(); w.d_on = 14;
        run_write("WC3 data applied within tHZWE", w, "contention,contention");
        w = wc3_base(); w.d_chg = 23; w.d_off = 25;
        run_write("WC3 data held past tLZWE", w, "contention,contention");

        //======================================================================
        $display("\n=== Write Cycle No. 4 (UB#/LB# controlled) ===");
        //======================================================================
        // Two words with WE# held LOW, as in the datasheet diagram
        A = new_addr();
        addr = A; cs_n = 0; oe_n = 0; we_n = 0;
        #1    lb_n = 0; ub_n = 0;
        #1    dout = 16'h1122;
        #3    check("WC4 word 1: SRAM not driving", 16'h1122);
        #4.5  lb_n = 1; ub_n = 1;           // t = 9.5: tPWB 8.5, tSD 7.5
        #0.5  dout = 16'hzzzz;
        #0.5  addr = A + 1;                 // t = 10.5: tWC 10.5
        #0.5  lb_n = 0; ub_n = 0;           // t = 11
        #1    dout = 16'h3344;
        #7.5  lb_n = 1; ub_n = 1;           // t = 19.5
        #0.5  dout = 16'hzzzz;
        #0.5  we_n = 1;
        #1    addr = A + 2;                 // t = 21.5: tWC 11
        #2    check("WC4 after WE# HIGH, UB#/LB# HIGH", 16'hzzzz);
        idle();
        expect_viol("WC4 clean (two words)", "");
        if (dut.mem[A] !== 16'h1122 || dut.mem[A + 1] !== 16'h3344) begin
            $display("FAIL: WC4 stored %h %h", dut.mem[A], dut.mem[A + 1]); errors++;
        end

        w = wc4_base();
        run_write("WC4 clean (one word)", w, "", 1);
        w = wc4_base(); w.d_chg = 9.5;
        run_write("WC4 data change at write end (tHD = 0)", w, "", 1);
        w = wc4_base(); w.be_r = 10; w.d_off = 10.5; w.a_mid = 10; w.a_next = 22;
        run_write("WC4 address change at write end (tHA = 0)", w, "", 1);

        w = wc4_base(); w.a_next = 9.8;
        run_write("WC4 tWC violation", w, "tWC", 1);
        w = wc4_base(); w.cs_f = 2;
        run_write("WC4 tSCS violation", w, "tSCS");
        w = wc4_base(); w.a_mid = 1.5; w.a_next = 13.5;
        run_write("WC4 tSA violation", w, "tSA/tHA");
        w = wc4_base(); w.a_mid = 4; w.a_next = 16;
        run_write("WC4 tAW violation", w, "tSA/tHA,tAW");
        w = wc4_base(); w.a_mid = 9.499; w.a_next = 21.5;
        run_write("WC4 tHA violation", w, "tSA/tHA,tAW");
        w = wc4_base(); w.be_r = 8.5;
        run_write("WC4 tPWB violation", w, "tPWB,tPWB");
        w = wc4_base(); w.d_on = 5;
        run_write("WC4 tSD violation", w, "tSD,tSD");
        w = wc4_base(); w.d_chg = 9.499;
        run_write("WC4 tHD violation", w, "tSD,tSD");
        // Note 1: read in progress (OE# LOW), WE# falls, data applied within tHZWE
        w = wt_none();
        w.cs_f = 0; w.oe_f = 0; w.be_f = 0; w.we_f = 12; w.d_on = 13;
        w.be_r = 24; w.d_off = 24.5; w.we_r = 25; w.cs_r = 26; w.oe_r = 26; w.a_next = 27;
        run_write("WC4 data applied within tHZWE", w, "contention,contention");

        //======================================================================
        $display("");
        if (errors == 0) $display("*** ALL %0d TESTS PASSED ***", tests);
        else             $display("*** %0d FAILURES (%0d tests) ***", errors, tests);
        $finish;
    end

endmodule
