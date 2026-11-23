// Simple SRAM model for testbenches
// Parameterized memory with 68K boot vector validation

module sram_simple #(
    parameter ADDR_WIDTH = 21,
    parameter DATA_WIDTH = 16,
    parameter MEM_FILE = "memory.mem", // Memory initialization file
    parameter EVEN_ADDR_ON_LB = 1 // 1: even byte addresses on LB/data[7:0], as on the ZX Next (see below)
) (
    input  wire                       read_en_i,
    input  wire                       write_en_i,
    input  wire [ADDR_WIDTH-1:0]      addr_i,
    input  wire                       lb_i,
    input  wire                       ub_i,
    input  wire [DATA_WIDTH-1:0]      data_in_i,
    output reg  [DATA_WIDTH-1:0]      data_out_o
);

    // Declare the memory array
    reg [DATA_WIDTH-1:0] mem [2**ADDR_WIDTH-1:0];

    // Behavioral model for read and write
    always @(posedge write_en_i) begin
        // Write operation
        if (lb_i)
            mem[addr_i][7:0] <= data_in_i[7:0];
        if (ub_i)
            mem[addr_i][15:8] <= data_in_i[15:8];
    end

    // Read operation (combinational)
    always @(*) begin
        if (read_en_i && ~write_en_i) begin
            data_out_o = mem[addr_i];
        end else begin
            data_out_o = 'bz; // High impedance
        end
    end

    integer i;
    integer mem_fd;

    // SRAM word wi as the 68000 data bus sees it (even-addressed byte in [15:8])
    function [15:0] cpu_word(input integer wi);
        cpu_word = EVEN_ADDR_ON_LB ? {mem[wi][7:0], mem[wi][15:8]} : mem[wi];
    endfunction
    initial begin
        // Initialize memory to zero
        for (i=0; i<(2**ADDR_WIDTH); i=i+1) begin
            mem[i] = 16'h0000;
        end
        
        // Load ROM from .mem file
        $display("Loading %s...", MEM_FILE);
        mem_fd = $fopen(MEM_FILE, "r");
        if (mem_fd == 0) begin
            $fatal(1, "[SRAM] ERROR: Memory init file %s not found; aborting simulation", MEM_FILE);
        end
        $fclose(mem_fd);
        $readmemh(MEM_FILE, mem);
        $display("ROM loaded");

        // MEM_FILE lists the image as 16-bit words with the even-addressed byte in
        // [15:8] (as the 68000 data bus sees it). The ZX Next maps even byte addresses
        // to the lower byte lane (LB, data[7:0]) and odd ones to the upper lane, so
        // with EVEN_ADDR_ON_LB each word is stored with its bytes exchanged, as an
        // image loaded into SRAM by the Spectrum side would be.
        if (EVEN_ADDR_ON_LB) begin
            for (i=0; i<(2**ADDR_WIDTH); i=i+1)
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

endmodule
