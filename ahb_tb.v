//============================================================
// ahb_tb.v
// Testbench for AHB master+slave with EPWave (VCD) dump.
// On EDA Playground: set tool to a Verilog simulator (e.g.
// Icarus Verilog or Aldec) and tick "Open EPWave after run".
//============================================================
`timescale 1ns/1ps

module ahb_tb;

    localparam ADDR_WIDTH = 32;
    localparam DATA_WIDTH = 32;
    localparam MEM_WORDS  = 256;

    reg                    HCLK;
    reg                    HRESETn;

    reg                    cmd_valid;
    reg                    cmd_write;
    reg  [ADDR_WIDTH-1:0]  cmd_addr;
    reg  [DATA_WIDTH-1:0]  cmd_wdata;
    wire                   cmd_ready;
    wire [DATA_WIDTH-1:0]  cmd_rdata;
    wire                   cmd_done;
    wire                   cmd_error;

    // DUT
    ahb_top #(
        .ADDR_WIDTH(ADDR_WIDTH),
        .DATA_WIDTH(DATA_WIDTH),
        .MEM_WORDS(MEM_WORDS)
    ) dut (
        .HCLK(HCLK), .HRESETn(HRESETn),
        .cmd_valid(cmd_valid), .cmd_write(cmd_write),
        .cmd_addr(cmd_addr),  .cmd_wdata(cmd_wdata),
        .cmd_ready(cmd_ready),.cmd_rdata(cmd_rdata),
        .cmd_done(cmd_done),  .cmd_error(cmd_error)
    );

    // 100 MHz clock
    initial HCLK = 1'b0;
    always #5 HCLK = ~HCLK;

    //--------------------------------------------------------
    // Task: single write
    //--------------------------------------------------------
    task ahb_write(input [ADDR_WIDTH-1:0] addr,
                   input [DATA_WIDTH-1:0] data);
    begin
        @(posedge HCLK);
        cmd_valid <= 1'b1;
        cmd_write <= 1'b1;
        cmd_addr  <= addr;
        cmd_wdata <= data;
        // wait until master accepts
        @(posedge HCLK);
        while (!cmd_ready) @(posedge HCLK);
        cmd_valid <= 1'b0;
        // wait for completion
        while (!cmd_done) @(posedge HCLK);
        $display("[%0t] WRITE addr=0x%08h data=0x%08h err=%b",
                 $time, addr, data, cmd_error);
    end
    endtask

    //--------------------------------------------------------
    // Task: single read
    //--------------------------------------------------------
    task ahb_read(input  [ADDR_WIDTH-1:0] addr,
                  output [DATA_WIDTH-1:0] data);
    begin
        @(posedge HCLK);
        cmd_valid <= 1'b1;
        cmd_write <= 1'b0;
        cmd_addr  <= addr;
        @(posedge HCLK);
        while (!cmd_ready) @(posedge HCLK);
        cmd_valid <= 1'b0;
        while (!cmd_done) @(posedge HCLK);
        data = cmd_rdata;
        $display("[%0t] READ  addr=0x%08h data=0x%08h err=%b",
                 $time, addr, data, cmd_error);
    end
    endtask

    reg [DATA_WIDTH-1:0] rd;

    //--------------------------------------------------------
    // Stimulus
    //--------------------------------------------------------
    initial begin
        // waveform dump for EPWave
        $dumpfile("dump.vcd");
        $dumpvars(0, ahb_tb);

        cmd_valid = 1'b0;
        cmd_write = 1'b0;
        cmd_addr  = {ADDR_WIDTH{1'b0}};
        cmd_wdata = {DATA_WIDTH{1'b0}};
        HRESETn   = 1'b0;

        repeat (4) @(posedge HCLK);
        HRESETn = 1'b1;
        repeat (2) @(posedge HCLK);

        // --- basic write/read pairs ---
        ahb_write(32'h0000_0000, 32'hDEAD_BEEF);
        ahb_write(32'h0000_0004, 32'h1234_5678);
        ahb_write(32'h0000_0010, 32'hCAFE_F00D);

        ahb_read (32'h0000_0000, rd);
        if (rd !== 32'hDEAD_BEEF) $display("  MISMATCH @0x00");
        ahb_read (32'h0000_0004, rd);
        if (rd !== 32'h1234_5678) $display("  MISMATCH @0x04");
        ahb_read (32'h0000_0010, rd);
        if (rd !== 32'hCAFE_F00D) $display("  MISMATCH @0x10");

        // --- back-to-back writes then reads ---
        ahb_write(32'h0000_0020, 32'hA5A5_A5A5);
        ahb_write(32'h0000_0024, 32'h5A5A_5A5A);
        ahb_read (32'h0000_0020, rd);
        ahb_read (32'h0000_0024, rd);

        // --- out-of-range access -> expect ERROR ---
        ahb_read (32'hFFFF_FF00, rd);

        repeat (5) @(posedge HCLK);
        $display("[%0t] Simulation complete.", $time);
        $finish;
    end

    // safety timeout
    initial begin
        #10000;
        $display("TIMEOUT");
        $finish;
    end

endmodule
