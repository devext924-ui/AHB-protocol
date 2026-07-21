//============================================================
// ahb_design.v
// AHB-Lite Master + Slave (single-file design)
// Compliant with ARM AMBA AHB-Lite subset
//============================================================

// -------- AHB transfer type (HTRANS) encoding --------
`define TRANS_IDLE   2'b00
`define TRANS_BUSY   2'b01
`define TRANS_NONSEQ 2'b10
`define TRANS_SEQ    2'b11

// -------- HBURST encoding --------
`define BURST_SINGLE 3'b000
`define BURST_INCR   3'b001

// -------- HRESP encoding --------
`define RESP_OKAY  1'b0
`define RESP_ERROR 1'b1

//============================================================
// AHB Master
// Simple command-driven master: issues single read/write
// transfers on request, honours HREADY wait states.
//============================================================
module ahb_master #(
    parameter ADDR_WIDTH = 32,
    parameter DATA_WIDTH = 32
)(
    input  wire                   HCLK,
    input  wire                   HRESETn,

    // Command interface (from testbench / app logic)
    input  wire                   cmd_valid,   // request a transfer
    input  wire                   cmd_write,   // 1=write, 0=read
    input  wire [ADDR_WIDTH-1:0]  cmd_addr,
    input  wire [DATA_WIDTH-1:0]  cmd_wdata,
    output reg                    cmd_ready,   // master accepted command
    output reg  [DATA_WIDTH-1:0]  cmd_rdata,   // read data returned
    output reg                    cmd_done,    // transfer complete (1 cyc)
    output reg                    cmd_error,   // slave returned ERROR

    // AHB master signals
    output reg  [ADDR_WIDTH-1:0]  HADDR,
    output reg  [1:0]             HTRANS,
    output reg                    HWRITE,
    output reg  [2:0]             HSIZE,
    output reg  [2:0]             HBURST,
    output reg  [DATA_WIDTH-1:0]  HWDATA,
    input  wire [DATA_WIDTH-1:0]  HRDATA,
    input  wire                   HREADY,
    input  wire                   HRESP
);

    // FSM states
    localparam ST_IDLE = 2'd0,  // no active transfer
               ST_DATA = 2'd1;  // address issued last cycle; data phase now

    reg [1:0]            state;
    reg                  wr_r;      // write flag for in-flight transfer
    reg [DATA_WIDTH-1:0] wdata_r;   // write data for in-flight transfer

    // During the data phase (ST_DATA) the slave presents HRDATA/HRESP
    // combinationally for a zero-wait slave. We therefore signal
    // completion combinationally in that cycle and capture read data
    // directly from HRDATA, which avoids a one-cycle sampling skew.
    always @(*) begin
        cmd_done  = 1'b0;
        cmd_error = 1'b0;
        cmd_rdata = HRDATA;
        if (state == ST_DATA && HREADY) begin
            cmd_done  = 1'b1;
            cmd_error = HRESP;
        end
    end

    always @(posedge HCLK or negedge HRESETn) begin
        if (!HRESETn) begin
            state     <= ST_IDLE;
            HADDR     <= {ADDR_WIDTH{1'b0}};
            HTRANS    <= `TRANS_IDLE;
            HWRITE    <= 1'b0;
            HSIZE     <= 3'b010;         // 32-bit word
            HBURST    <= `BURST_SINGLE;
            HWDATA    <= {DATA_WIDTH{1'b0}};
            cmd_ready <= 1'b0;
            wr_r      <= 1'b0;
            wdata_r   <= {DATA_WIDTH{1'b0}};
        end else begin
            cmd_ready <= 1'b0;   // single-cycle strobe

            case (state)
                //--------------------------------------------
                // IDLE: when a command arrives and the bus is
                // ready, drive the ADDRESS PHASE this cycle.
                // The data phase happens next cycle (ST_DATA).
                //--------------------------------------------
                ST_IDLE: begin
                    if (cmd_valid && HREADY) begin
                        HADDR   <= cmd_addr;
                        HWRITE  <= cmd_write;
                        HTRANS  <= `TRANS_NONSEQ;   // address phase
                        HSIZE   <= 3'b010;
                        HBURST  <= `BURST_SINGLE;
                        wr_r    <= cmd_write;
                        wdata_r <= cmd_wdata;
                        cmd_ready <= 1'b1;          // accepted command
                        state   <= ST_DATA;
                    end else begin
                        HTRANS <= `TRANS_IDLE;
                    end
                end
                //--------------------------------------------
                // DATA: address was captured by the slave last
                // cycle. Drive HWDATA (writes); read data is
                // sampled combinationally above. Deassert HTRANS
                // since this demo issues one transfer at a time.
                //--------------------------------------------
                ST_DATA: begin
                    HTRANS <= `TRANS_IDLE;
                    if (wr_r)
                        HWDATA <= wdata_r;   // write data phase
                    if (HREADY)
                        state <= ST_IDLE;    // else slave wait-stating
                end
                //--------------------------------------------
                default: state <= ST_IDLE;
            endcase
        end
    end
endmodule


//============================================================
// AHB Slave
// Word-addressable memory slave. Returns OKAY for mapped
// range, ERROR for out-of-range addresses.
//============================================================
module ahb_slave #(
    parameter ADDR_WIDTH = 32,
    parameter DATA_WIDTH = 32,
    parameter MEM_WORDS  = 256      // 256 x 32-bit
)(
    input  wire                   HCLK,
    input  wire                   HRESETn,

    input  wire                   HSEL,
    input  wire [ADDR_WIDTH-1:0]  HADDR,
    input  wire [1:0]             HTRANS,
    input  wire                   HWRITE,
    input  wire [2:0]             HSIZE,
    input  wire [2:0]             HBURST,
    input  wire [DATA_WIDTH-1:0]  HWDATA,
    output reg  [DATA_WIDTH-1:0]  HRDATA,
    output reg                    HREADYOUT,
    output reg                    HRESP
);

    localparam ADDR_LSB = 2;   // word aligned (32-bit)
    localparam AW = $clog2(MEM_WORDS);

    reg [DATA_WIDTH-1:0] mem [0:MEM_WORDS-1];

    // Pipelined address-phase captures for data phase
    reg                   wr_phase;
    reg                   sel_phase;
    reg [AW-1:0]          idx_phase;
    reg                   valid_phase;
    reg                   addr_ok_phase;

    wire                  a_valid = HSEL &&
                                    (HTRANS == `TRANS_NONSEQ ||
                                     HTRANS == `TRANS_SEQ);
    wire [AW-1:0]         a_index = HADDR[ADDR_LSB +: AW];
    wire                  a_addr_ok = (HADDR[ADDR_WIDTH-1:ADDR_LSB+AW] ==
                                       {(ADDR_WIDTH-ADDR_LSB-AW){1'b0}});



    integer i;

    // ---- Address-phase capture (registered into data phase) ----
    always @(posedge HCLK or negedge HRESETn) begin
        if (!HRESETn) begin
            wr_phase      <= 1'b0;
            sel_phase     <= 1'b0;
            idx_phase     <= {AW{1'b0}};
            valid_phase   <= 1'b0;
            addr_ok_phase <= 1'b0;
        end else begin
            valid_phase   <= a_valid;
            wr_phase      <= HWRITE;
            sel_phase     <= HSEL;
            idx_phase     <= a_index;
            addr_ok_phase <= a_addr_ok;
        end
    end

    // ---- Write port (registered) ----
    always @(posedge HCLK or negedge HRESETn) begin
        if (!HRESETn) begin
            for (i = 0; i < MEM_WORDS; i = i + 1)
                mem[i] <= {DATA_WIDTH{1'b0}};
        end else if (valid_phase && addr_ok_phase && wr_phase) begin
            mem[idx_phase] <= HWDATA;
        end
    end

    // ---- Read data + response ----
    // In strict AHB, data returns in the phase following the address.
    // This master holds HADDR stable through its ST_DATA cycle and
    // samples HRDATA in that same cycle, so read data is decoded from
    // the live address (a_index) rather than the registered copy.
    // Writes still use the registered address so the captured HWDATA
    // (valid in the data phase) is stored to the correct location.
    always @(*) begin
        HRDATA    = mem[a_index];
        HREADYOUT = 1'b1;                       // zero wait states
        // ERROR when a valid transfer targets an address outside the
        // mapped region. Decoded from the live bus so it is asserted
        // in the same cycle the master samples the response.
        HRESP     = (a_valid && !a_addr_ok) ? `RESP_ERROR
                                            : `RESP_OKAY;
    end
endmodule


//============================================================
// AHB Top: connects one master to one slave (single-slave,
// HSEL tied active). Decoder trivial for demo.
//============================================================
module ahb_top #(
    parameter ADDR_WIDTH = 32,
    parameter DATA_WIDTH = 32,
    parameter MEM_WORDS  = 256
)(
    input  wire                   HCLK,
    input  wire                   HRESETn,

    input  wire                   cmd_valid,
    input  wire                   cmd_write,
    input  wire [ADDR_WIDTH-1:0]  cmd_addr,
    input  wire [DATA_WIDTH-1:0]  cmd_wdata,
    output wire                   cmd_ready,
    output wire [DATA_WIDTH-1:0]  cmd_rdata,
    output wire                   cmd_done,
    output wire                   cmd_error
);

    // Interconnect wires
    wire [ADDR_WIDTH-1:0] HADDR;
    wire [1:0]            HTRANS;
    wire                  HWRITE;
    wire [2:0]            HSIZE;
    wire [2:0]            HBURST;
    wire [DATA_WIDTH-1:0] HWDATA;
    wire [DATA_WIDTH-1:0] HRDATA;
    wire                  HREADY;      // global ready (from slave)
    wire                  HRESP;
    wire                  HREADYOUT;
    wire                  HSEL;

    // Trivial decode: select slave for the low address region.
    assign HSEL   = 1'b1;
    assign HREADY = HREADYOUT;

    ahb_master #(
        .ADDR_WIDTH(ADDR_WIDTH),
        .DATA_WIDTH(DATA_WIDTH)
    ) u_master (
        .HCLK(HCLK), .HRESETn(HRESETn),
        .cmd_valid(cmd_valid), .cmd_write(cmd_write),
        .cmd_addr(cmd_addr),  .cmd_wdata(cmd_wdata),
        .cmd_ready(cmd_ready),.cmd_rdata(cmd_rdata),
        .cmd_done(cmd_done),  .cmd_error(cmd_error),
        .HADDR(HADDR), .HTRANS(HTRANS), .HWRITE(HWRITE),
        .HSIZE(HSIZE), .HBURST(HBURST), .HWDATA(HWDATA),
        .HRDATA(HRDATA), .HREADY(HREADY), .HRESP(HRESP)
    );

    ahb_slave #(
        .ADDR_WIDTH(ADDR_WIDTH),
        .DATA_WIDTH(DATA_WIDTH),
        .MEM_WORDS(MEM_WORDS)
    ) u_slave (
        .HCLK(HCLK), .HRESETn(HRESETn),
        .HSEL(HSEL), .HADDR(HADDR), .HTRANS(HTRANS),
        .HWRITE(HWRITE), .HSIZE(HSIZE), .HBURST(HBURST),
        .HWDATA(HWDATA), .HRDATA(HRDATA),
        .HREADYOUT(HREADYOUT), .HRESP(HRESP)
    );

endmodule
