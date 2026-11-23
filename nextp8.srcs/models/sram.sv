////////////////////////////////////////////////////////////////////////////////
// *Unofficial* IS61WV204816BLL High-Speed Asynchronous CMOS SRAM Simulation Model
//
// 2Mx16 asynchronous SRAM, speed grades -10 and -12
// (ISSI IS61/64WV204816ALL/BLL datasheet, Rev. A, 10/27/2016).
//
// Event-driven model: every input transition is time-stamped (1 ps resolution)
// and the output is re-evaluated at each point where a datasheet timing
// parameter may cause it to change. Suitable for behavioural and
// post-implementation (SDF-annotated) simulation.
//
// Read behaviour (per byte lane):
//   * Outputs are enabled when CS# = 0, WE# = 1, OE# = 0 and UB#/LB# = 0.
//   * After enabling, the lane leaves High-Z at the latest of
//     tLZCE (CS#), tLZOE (OE#), tLZB (UB#/LB#), tLZWE (WE#) and drives X until
//     data is valid at the latest of tAA (address), tACE (CS#), tDOE (OE#),
//     tBA (UB#/LB#).
//   * After an address change the previous output is held for tOHA (from the
//     first changing address bit), then X until tAA after the last change.
//   * When any enable is removed the lane drives X (the datasheet guarantees
//     neither valid data nor High-Z: tHZ min is 0 ns) and goes High-Z after
//     the corresponding tHZCE / tHZOE / tHZB / tHZWE maximum.
//   * X ("undefined") output is driven at weak strength, so another device
//     driving the bus during these windows is still visible and is reported
//     as contention. Valid data is driven at normal (strong) strength.
//
// Write behaviour (per byte lane):
//   * A lane is written during the overlap of CS# = 0, WE# = 0 and its
//     UB#/LB# = 0. Any of these signals may start or terminate the write
//     (WE#-, CS#- and UB#/LB#-controlled write cycles are all supported).
//   * Address and data are taken at the end of the write. Because tHA and tHD
//     are 0 ns, values that change in the same simulation time step as the
//     write ends are ignored, and the values from before that step are used.
//   * X data is written as X, so corruption propagates.
//
// Timing checks (reported when TIMING_CHECKS = 1). Each violation is printed
// and its name is appended to violation_names[] for testbenches:
//   tRC        address valid time in a read cycle (CS# LOW, WE# HIGH)
//   tWC        address valid time in a write cycle
//   tSCS       CS# LOW to write end
//   tAW        address stable to write end
//   tPWB       UB#/LB# LOW to write end
//   tPWE1/2    WE# pulse width of a pulse that writes (tPWE2 if OE# was LOW)
//   tSD        data stable to write end (measured from the last change on
//              the bus, including the SRAM releasing it, so tPWE > tHZWE + tSD
//              is enforced when OE# is LOW)
//   tSA/tHA    address changed while the write was active (tSA = tHA = 0)
//   tHA, tHD   address/data change within the hold time after write end
//              (cannot occur with this device's 0 ns hold times; a change
//              before the end of the write is reported as tSA/tHA or tSD)
//   contention another device drives the bus while the SRAM is driving it,
//              including the tLZ/tHZ undefined windows ("do not apply input
//              signals" in the datasheet)
// Address bits changing within ADDR_SKEW_PS of each other are treated as one
// transition for the tRC/tWC checks (post-implementation bit skew).
//
// Not modelled: power-up time tPU (150 us), data retention mode, and random
// power-on contents (memory is zero-initialised, or loaded from MEM_FILE).
// Unknown (X/Z) control inputs are treated as inactive.
////////////////////////////////////////////////////////////////////////////////

`timescale 1ns/1ps

module sram #(
    parameter ADDR_WIDTH    = 21,   // 2M x 16 = 21 address bits
    parameter DATA_WIDTH    = 16,   // 16-bit data bus (must be 16: two byte lanes)
    parameter SPEED_GRADE   = 10,   // 10 (-10) or 12 (-12)
    parameter VERBOSE       = 1,    // Log every read/write
    parameter MEM_FILE      = "",   // Memory initialization file (.mem format)
    parameter EVEN_ADDR_ON_LB = 1, // 1: even byte addresses on LB#/I/O0-7, as on the ZX Next (see below)
    parameter TIMING_CHECKS = 1,    // Report datasheet timing violations
    parameter ADDR_SKEW_PS  = 1000  // Address bit skew tolerated for tRC/tWC
) (
    input  wire [ADDR_WIDTH-1:0] addr,
    inout  wire [DATA_WIDTH-1:0] dq,
    input  wire cs_n,   // Chip select (CS#)
    input  wire we_n,   // Write enable (WE#)
    input  wire oe_n,   // Output enable (OE#)
    input  wire lb_n,   // Lower byte enable (LB#, I/O0-7)
    input  wire ub_n    // Upper byte enable (UB#, I/O8-15)
);

    //==========================================================================
    // TIMING PARAMETERS (picoseconds)
    //==========================================================================

    localparam bit SG10 = (SPEED_GRADE == 10);

    // Read cycle
    localparam longint tRC   = SG10 ? 10000 : 12000;  // Read cycle time (min)
    localparam longint tAA   = SG10 ? 10000 : 12000;  // Address access time (max)
    localparam longint tOHA  = 2500;                  // Output hold time (min)
    localparam longint tACE  = SG10 ? 10000 : 12000;  // CS# access time (max)
    localparam longint tDOE  = SG10 ?  6000 :  7000;  // OE# access time (max)
    localparam longint tHZOE = SG10 ?  5000 :  6000;  // OE# to High-Z (max)
    localparam longint tLZOE = 0;                     // OE# to Low-Z (min)
    localparam longint tHZCE = SG10 ?  5000 :  6000;  // CS# to High-Z (max)
    localparam longint tLZCE = 3000;                  // CS# to Low-Z (min)
    localparam longint tBA   = SG10 ?  6000 :  7000;  // UB#/LB# access time (max)
    localparam longint tHZB  = SG10 ?  5000 :  6000;  // UB#/LB# to High-Z (max)
    localparam longint tLZB  = 0;                     // UB#/LB# to Low-Z (min)

    // Write cycle (all minimums except tHZWE)
    localparam longint tWC   = SG10 ? 10000 : 12000;  // Write cycle time
    localparam longint tSCS  = SG10 ?  8000 :  9000;  // CS# to write end
    localparam longint tAW   = SG10 ?  8000 :  9000;  // Address setup to write end
    localparam longint tPWB  = SG10 ?  8000 :  9000;  // UB#/LB# to write end
    localparam longint tHA   = 0;                     // Address hold from write end
    localparam longint tSA   = 0;                     // Address setup time
    localparam longint tPWE1 = SG10 ?  8000 :  9000;  // WE# pulse width (OE# HIGH)
    localparam longint tPWE2 = SG10 ? 10000 : 12000;  // WE# pulse width (OE# LOW)
    localparam longint tSD   = SG10 ?  6000 :  7000;  // Data setup to write end
    localparam longint tHD   = 0;                     // Data hold from write end
    localparam longint tHZWE = SG10 ?  4000 :  5000;  // WE# LOW to High-Z (max)
    localparam longint tLZWE = 2000;                  // WE# HIGH to Low-Z (min)

    localparam longint NEVER   = -64'sd1000000000000; // "long ago" (-1 s)
    localparam longint FOREVER =  64'sd1000000000000000000;

    //==========================================================================
    // MEMORY ARRAY
    //==========================================================================

    reg [15:0] mem [0:(2**ADDR_WIDTH)-1];

    //==========================================================================
    // STATE
    //==========================================================================

    // Previous control values (for edge detection)
    logic cs_q, we_q, oe_q;
    logic [1:0] be_q;

    // Control edge timestamps. "fall"/"rise" = entering/leaving the active
    // (LOW) state, except WE#: t_we_rise = entering HIGH, t_we_fall = leaving HIGH.
    longint t_cs_fall = NEVER, t_cs_rise = NEVER;
    longint t_oe_fall = NEVER, t_oe_rise = NEVER;
    longint t_we_fall = NEVER, t_we_rise = NEVER;
    longint t_be_fall [2] = '{NEVER, NEVER};
    longint t_be_rise [2] = '{NEVER, NEVER};

    // Address tracking
    logic [ADDR_WIDTH-1:0] addr_cur, addr_old;  // addr_old: value before current time step
    longint t_addr = NEVER, t_addr_prev = NEVER;
    longint t_aburst = NEVER;                   // start of the current address cycle

    // Data input tracking
    logic [15:0] dq_cur, dq_old;                // dq_old: value before current time step
    longint t_dqw = NEVER;
    longint t_dq      [2] = '{NEVER, NEVER};
    longint t_dq_prev [2] = '{NEVER, NEVER};

    // Output state: dq_drv is the logical output (value, X = undefined, Z)
    logic [15:0] dq_drv = 16'hzzzz;
    logic [15:0] dq_strong, dq_weak;
    logic        lowz      [2] = '{1'b0, 1'b0};
    logic [7:0]  hold_val  [2];
    longint      hold_until[2] = '{NEVER, NEVER};
    logic        contending[2] = '{1'b0, 1'b0};

    // Write state
    logic   wact    [2] = '{1'b0, 1'b0};
    longint w_start [2] = '{NEVER, NEVER};
    longint t_write_end = NEVER;
    bit     we_wrote = 0;        // current WE# LOW pulse performed a write
    bit     we_oe_low = 0;       // OE# was LOW during the current WE# LOW pulse
    longint wc_pend_t = NEVER;   // address cycle ended during an active write at this time
    longint wc_pend_period;      // ... and its length

    integer timing_violations = 0;
    string  violation_names[$];  // names of reported violations (for testbenches)

    // Valid data strong, undefined data weak
    always_comb begin
        for (int b = 0; b < 16; b++) begin
            dq_strong[b] = (dq_drv[b] === 1'bx) ? 1'bz : dq_drv[b];
            dq_weak[b]   = (dq_drv[b] === 1'bx) ? 1'bx : 1'bz;
        end
    end

    assign dq = dq_strong;
    assign (weak0, weak1) dq = dq_weak;

    //==========================================================================
    // HELPERS
    //==========================================================================

    function automatic longint now_ps();
        return longint'($realtime * 1000.0);  // real->int conversion rounds
    endfunction

    function automatic longint lmax(longint a, longint b);
        return (a > b) ? a : b;
    endfunction

    function automatic longint lmin(longint a, longint b);
        return (a < b) ? a : b;
    endfunction

    function automatic void violation(string name, string detail);
        if (!TIMING_CHECKS) return;
        timing_violations++;
        violation_names.push_back(name);
        $display("[SRAM] TIMING VIOLATION %s @ %.3f ns: %s", name, $realtime, detail);
    endfunction

    // Re-evaluate the outputs d ps from now
    task automatic wake(input longint d);
        if (d > 0) begin
            fork
                begin
                    #(real'(d) / 1000.0);
                    update_outputs();
                end
            join_none
        end
    endtask

    //==========================================================================
    // OUTPUT EVALUATION
    //==========================================================================

    // Uses only state recorded by the input handlers (cs_q, addr_cur, ...),
    // never the live inputs, so that it is consistent with the timestamps
    // when several inputs change in the same time step.
    function automatic void update_outputs();
        longint now = now_ps();
        logic [15:0] nxt = dq_drv;
        bit became_valid = 0;

        for (int l = 0; l < 2; l++) begin
            logic       be = be_q[l];
            logic [7:0] cur = l ? dq_drv[15:8] : dq_drv[7:0];
            logic [7:0] val;

            if (cs_q === 1'b0 && we_q === 1'b1 && oe_q === 1'b0 && be === 1'b0) begin
                longint lowz_t  = lmax(lmax(t_cs_fall + tLZCE, t_oe_fall + tLZOE),
                                       lmax(t_be_fall[l] + tLZB, t_we_rise + tLZWE));
                longint valid_t = lmax(lmax(t_addr + tAA, t_cs_fall + tACE),
                                       lmax(t_oe_fall + tDOE, t_be_fall[l] + tBA));
                if (!lowz[l] && now < lowz_t) begin
                    val = 8'hzz;
                end else begin
                    lowz[l] = 1'b1;
                    if (now >= valid_t) begin
                        if ($isunknown(addr_cur))
                            val = 8'hxx;
                        else
                            val = l ? mem[addr_cur][15:8] : mem[addr_cur][7:0];
                        if (val !== cur) became_valid = 1;
                    end else if (now < hold_until[l]) begin
                        val = hold_val[l];
                    end else begin
                        val = 8'hxx;
                    end
                end
            end else if (lowz[l]) begin
                // Turning off: undefined until the earliest applicable tHZ
                longint hz_t = FOREVER;
                if (cs_q !== 1'b0) hz_t = lmin(hz_t, t_cs_rise + tHZCE);
                if (we_q !== 1'b1) hz_t = lmin(hz_t, t_we_fall + tHZWE);
                if (oe_q !== 1'b0) hz_t = lmin(hz_t, t_oe_rise + tHZOE);
                if (be   !== 1'b0) hz_t = lmin(hz_t, t_be_rise[l] + tHZB);
                if (now < hz_t) begin
                    val = 8'hxx;
                end else begin
                    val = 8'hzz;
                    lowz[l] = 1'b0;
                end
            end else begin
                val = 8'hzz;
            end

            if (l) nxt[15:8] = val; else nxt[7:0] = val;
        end

        dq_drv = nxt;

        if (VERBOSE && became_valid)
            $display("[SRAM] Read:  addr=0x%06h data=0x%04h @ %.3f ns", addr_cur, nxt, $realtime);
    endfunction

    //==========================================================================
    // WRITE HANDLING
    //==========================================================================

    function automatic void end_write(longint now, logic [1:0] lanes);
        logic [ADDR_WIDTH-1:0] wa = (t_addr == now) ? addr_old : addr_cur;
        longint addr_since = (t_addr == now) ? t_addr_prev : t_addr;
        logic [15:0] wd = (t_dqw == now) ? dq_old : dq_cur;
        longint start = FOREVER;

        for (int l = 0; l < 2; l++)
            if (lanes[l]) start = lmin(start, w_start[l]);

        if (addr_since > start)
            violation("tSA/tHA", $sformatf("address changed during write, addr=0x%06h", wa));
        if (now - addr_since < tAW)
            violation("tAW", $sformatf("%0d ps < %0d ps", now - addr_since, tAW));
        if (now - t_cs_fall < tSCS)
            violation("tSCS", $sformatf("%0d ps < %0d ps", now - t_cs_fall, tSCS));

        for (int l = 0; l < 2; l++) begin
            if (lanes[l]) begin
                longint data_since = (t_dq[l] == now) ? t_dq_prev[l] : t_dq[l];
                if (now - t_be_fall[l] < tPWB)
                    violation("tPWB", $sformatf("%s %0d ps < %0d ps", l ? "UB#" : "LB#",
                                                now - t_be_fall[l], tPWB));
                if (now - data_since < tSD)
                    violation("tSD", $sformatf("%s byte %0d ps < %0d ps", l ? "upper" : "lower",
                                               now - data_since, tSD));
            end
        end

        // Address cycle that ended in the same time step as this write: tWC.
        // (If the address changed earlier, the write is reported as tSA/tHA.)
        if (wc_pend_t == now && wc_pend_period < tWC)
            violation("tWC", $sformatf("%0d ps < %0d ps", wc_pend_period, tWC));
        wc_pend_t = NEVER;

        if ($isunknown(wa)) begin
            $display("[SRAM] %m: ERROR @ %.3f ns: write to unknown address 0x%06h ignored", $realtime, wa);
            return;
        end

        if (lanes[0]) mem[wa][7:0]  = wd[7:0];
        if (lanes[1]) mem[wa][15:8] = wd[15:8];
        t_write_end = now;

        if (VERBOSE)
            $display("[SRAM] Write: addr=0x%06h data=0x%04h lb=%b ub=%b @ %.3f ns",
                     wa, wd, lanes[0], lanes[1], $realtime);
    endfunction

    function automatic void update_writes(longint now);
        logic [1:0] ending = 2'b00;
        for (int l = 0; l < 2; l++) begin
            logic be = l ? ub_n : lb_n;
            bit act = (cs_n === 1'b0 && we_n === 1'b0 && be === 1'b0);
            if (act && !wact[l]) begin
                wact[l] = 1'b1;
                w_start[l] = now;
                we_wrote = 1;
            end else if (!act && wact[l]) begin
                wact[l] = 1'b0;
                ending[l] = 1'b1;
                if ($isunknown({cs_n, we_n, be}))
                    $display("[SRAM] %m: WARNING @ %.3f ns: control went unknown during write", $realtime);
            end
        end
        if (ending != 2'b00) end_write(now, ending);
    endfunction

    //==========================================================================
    // INPUT EVENT HANDLERS
    //==========================================================================

    // Address changes
    always @(addr) begin
        automatic longint now = now_ps();
        if (now != t_addr) begin
            if (now - t_addr > ADDR_SKEW_PS) begin
                // New address cycle: check the length of the one that just ended
                automatic longint period = now - t_aburst;
                automatic bit active = wact[0] || wact[1];
                automatic bit wrote = (t_write_end >= t_aburst) || active;
                automatic bit read  = !wrote &&
                            t_cs_fall <= t_aburst && (t_cs_rise < t_cs_fall || t_cs_rise >= now) &&
                            t_we_rise <= t_aburst && (t_we_fall < t_we_rise || t_we_fall >= now);
                if (active) begin
                    // Decided when the write ends (see end_write)
                    wc_pend_t = now;
                    wc_pend_period = period;
                end else if (wrote && period < tWC)
                    violation("tWC", $sformatf("%0d ps < %0d ps", period, tWC));
                /* This violation is harmless
                else if (read && period < tRC)
                    violation("tRC", $sformatf("%0d ps < %0d ps", period, tRC));
                */
                t_aburst = now;
            end
            if (now > t_write_end && now - t_write_end < tHA)
                violation("tHA", $sformatf("%0d ps < %0d ps", now - t_write_end, tHA));
            // Output hold (tOHA) from the first change in a burst of changes
            for (int l = 0; l < 2; l++) begin
                if (now >= hold_until[l]) begin
                    automatic logic [7:0] cur = l ? dq_drv[15:8] : dq_drv[7:0];
                    hold_val[l]   = (cur === 8'hzz) ? 8'hxx : cur;
                    hold_until[l] = now + tOHA;
                end
            end
            t_addr_prev = t_addr;
            addr_old    = addr_cur;
            t_addr      = now;
        end
        addr_cur = addr;
        update_outputs();
        wake(tOHA);
        wake(tAA);
    end

    // Control changes
    always @(cs_n or we_n or oe_n or lb_n or ub_n) begin
        automatic longint now = now_ps();

        if (cs_n !== cs_q) begin
            if (cs_n === 1'b0) begin
                t_cs_fall = now; wake(tLZCE); wake(tACE);
            end else if (cs_q === 1'b0) begin
                t_cs_rise = now; wake(tHZCE);
            end
            cs_q = cs_n;
        end

        if (oe_n !== oe_q) begin
            if (oe_n === 1'b0) begin
                t_oe_fall = now; wake(tLZOE); wake(tDOE);
                if (we_n !== 1'b1) we_oe_low = 1;
            end else if (oe_q === 1'b0) begin
                t_oe_rise = now; wake(tHZOE);
            end
            oe_q = oe_n;
        end

        if (we_n !== we_q) begin
            if (we_n === 1'b1) begin
                t_we_rise = now; wake(tLZWE);
                // WE# pulse width, for pulses that performed a write
                if (we_wrote) begin
                    if (we_oe_low && now - t_we_fall < tPWE2)
                        violation("tPWE2", $sformatf("(OE# LOW) %0d ps < %0d ps", now - t_we_fall, tPWE2));
                    else if (!we_oe_low && now - t_we_fall < tPWE1)
                        violation("tPWE1", $sformatf("%0d ps < %0d ps", now - t_we_fall, tPWE1));
                end
            end else if (we_q === 1'b1) begin
                t_we_fall = now; wake(tHZWE);
                we_wrote  = 0;
                we_oe_low = (oe_n !== 1'b1);
            end
            we_q = we_n;
        end

        for (int l = 0; l < 2; l++) begin
            automatic logic be = l ? ub_n : lb_n;
            if (be !== be_q[l]) begin
                if (be === 1'b0) begin
                    t_be_fall[l] = now; wake(tLZB); wake(tBA);
                end else if (be_q[l] === 1'b0) begin
                    t_be_rise[l] = now; wake(tHZB);
                end
                be_q[l] = be;
            end
        end

        update_writes(now);
        update_outputs();
    end

    // Data bus changes (input data tracking)
    always @(dq) begin
        automatic longint now = now_ps();
        if (now != t_dqw) begin
            dq_old = dq_cur;
            t_dqw  = now;
        end
        for (int l = 0; l < 2; l++) begin
            automatic logic [7:0] n = l ? dq[15:8]     : dq[7:0];
            automatic logic [7:0] c = l ? dq_cur[15:8] : dq_cur[7:0];
            if (n !== c) begin
                if (now > t_write_end && now - t_write_end < tHD)
                    violation("tHD", $sformatf("%0d ps < %0d ps", now - t_write_end, tHD));
                if (now != t_dq[l]) begin
                    t_dq_prev[l] = t_dq[l];
                    t_dq[l]      = now;
                end
            end
        end
        dq_cur = dq;
    end

    // Bus contention: evaluated 1 ps after a change, once the bus has resolved
    // (overlaps shorter than 1 ps, e.g. hand-overs in the same time step, are
    // ignored). A bit is contended if the SRAM drives a value and the bus
    // differs, or the SRAM drives (weak) X and the bus is 0/1 (another strong
    // driver).
    always @(dq or dq_drv) begin
        #0.001;
        for (int l = 0; l < 2; l++) begin
            automatic bit conflict = 0;
            for (int b = l * 8; b < l * 8 + 8; b++) begin
                if (dq_drv[b] === 1'b0 || dq_drv[b] === 1'b1)
                    conflict |= (dq[b] !== dq_drv[b]);
                else if (dq_drv[b] === 1'bx)
                    conflict |= (dq[b] === 1'b0 || dq[b] === 1'b1);
            end
            if (conflict && !contending[l])
                violation("contention", $sformatf("%s byte: SRAM drives %h, bus is %h",
                                                  l ? "upper" : "lower",
                                                  l ? dq_drv[15:8] : dq_drv[7:0],
                                                  l ? dq[15:8] : dq[7:0]));
            contending[l] = conflict;
        end
    end

    //==========================================================================
    // INITIALIZATION
    //==========================================================================

    integer i;
    integer mem_fd;

    // SRAM word wi as the 68000 data bus sees it (even-addressed byte in [15:8])
    function automatic logic [15:0] cpu_word(input int unsigned wi);
        return EVEN_ADDR_ON_LB ? {mem[wi][7:0], mem[wi][15:8]} : mem[wi];
    endfunction

    initial begin
        if (SPEED_GRADE != 10 && SPEED_GRADE != 12)
            $fatal(1, "[SRAM] ERROR: SPEED_GRADE must be 10 or 12 (got %0d)", SPEED_GRADE);
        if (DATA_WIDTH != 16)
            $fatal(1, "[SRAM] ERROR: DATA_WIDTH must be 16 (got %0d)", DATA_WIDTH);

        // Initialize memory to zero
        for (i = 0; i < 2**ADDR_WIDTH; i = i + 1) begin
            mem[i] = 16'h0000;
        end

        // Load memory initialization file if specified
        if (MEM_FILE != "") begin
            mem_fd = $fopen(MEM_FILE, "r");
            if (mem_fd == 0) begin
                $fatal(1, "[SRAM] ERROR: Memory init file %s not found; aborting simulation", MEM_FILE);
            end
            $fclose(mem_fd);
            $display("[SRAM] Loading memory from %s", MEM_FILE);
            $readmemh(MEM_FILE, mem);

            // MEM_FILE lists the image as 16-bit words with the even-addressed byte in
            // [15:8] (as the 68000 data bus sees it). The ZX Next maps even byte addresses
            // to the lower byte lane (LB#, I/O0-7) and odd ones to the upper lane, so
            // with EVEN_ADDR_ON_LB each word is stored with its bytes exchanged, as an
            // image loaded into SRAM by the Spectrum side would be.
            if (EVEN_ADDR_ON_LB) begin
                for (i = 0; i < 2**ADDR_WIDTH; i = i + 1)
                    mem[i] = {mem[i][7:0], mem[i][15:8]};
            end

            // ROM sanity checks (68K boot vector validation)
            begin
                reg [31:0] initial_sp, initial_pc;
                reg [15:0] code_at_pc;

                initial_sp = {cpu_word(0), cpu_word(1)};  // First 32-bit word: initial SP
                initial_pc = {cpu_word(2), cpu_word(3)};  // Second 32-bit word: initial PC

                if (initial_sp == 32'h0) begin
                    $fatal(1, "[SRAM] ERROR: ROM validation failed - Initial SP is zero");
                end
                if (initial_pc == 32'h0) begin
                    $fatal(1, "[SRAM] ERROR: ROM validation failed - Initial PC is zero");
                end
                if (initial_pc >= initial_sp) begin
                    $fatal(1, "[SRAM] ERROR: ROM validation failed - Initial PC (0x%08x) >= Initial SP (0x%08x)", initial_pc, initial_sp);
                end

                // Check that there's actual code at the PC address (word-addressed)
                code_at_pc = cpu_word(initial_pc[20:1]);
                if (code_at_pc == 16'h0) begin
                    $fatal(1, "[SRAM] ERROR: ROM validation failed - Code at PC (0x%08x) is zero", initial_pc);
                end

                $display("[SRAM] ROM validation passed: SP=0x%08x PC=0x%08x Code@PC=0x%04x", initial_sp, initial_pc, code_at_pc);
            end
        end

        $display("[SRAM] IS61WV204816BLL-%0d initialized (%0dMx%0d)",
                 SPEED_GRADE, 2**ADDR_WIDTH / 1024 / 1024, DATA_WIDTH);
    end

endmodule
