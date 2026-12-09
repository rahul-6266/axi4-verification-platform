// ============================================================================
// Module: axi4_full_slave
// Description: Separately scoped AMBA AXI4 burst-capable slave peripheral.
//   Supports FIXED (00), INCR (01), and WRAP (10) bursts for 32-bit transfers
//   (AWSIZE/ARSIZE = 3'b010), ID reflection (BID/RID), WLAST/RLAST framing,
//   backpressure, and OKAY/SLVERR/DECERR responses.
// ============================================================================
`timescale 1ns/1ps

module axi4_full_slave #(
    parameter integer ADDR_WIDTH = 10,
    parameter integer DATA_WIDTH = 32,
    parameter integer ID_WIDTH   = 4,
    parameter integer MEM_WORDS  = 64
) (
    input  wire                      aclk,
    input  wire                      aresetn,

    // Write Address Channel
    input  wire [ID_WIDTH-1:0]       s_axi_awid,
    input  wire [ADDR_WIDTH-1:0]     s_axi_awaddr,
    input  wire [7:0]                s_axi_awlen,
    input  wire [2:0]                s_axi_awsize,
    input  wire [1:0]                s_axi_awburst,
    input  wire                      s_axi_awvalid,
    output wire                      s_axi_awready,

    // Write Data Channel
    input  wire [DATA_WIDTH-1:0]     s_axi_wdata,
    input  wire [(DATA_WIDTH/8)-1:0] s_axi_wstrb,
    input  wire                      s_axi_wlast,
    input  wire                      s_axi_wvalid,
    output wire                      s_axi_wready,

    // Write Response Channel
    output reg  [ID_WIDTH-1:0]       s_axi_bid,
    output reg  [1:0]                s_axi_bresp,
    output reg                       s_axi_bvalid,
    input  wire                      s_axi_bready,

    // Read Address Channel
    input  wire [ID_WIDTH-1:0]       s_axi_arid,
    input  wire [ADDR_WIDTH-1:0]     s_axi_araddr,
    input  wire [7:0]                s_axi_arlen,
    input  wire [2:0]                s_axi_arsize,
    input  wire [1:0]                s_axi_arburst,
    input  wire                      s_axi_arvalid,
    output wire                      s_axi_arready,

    // Read Data Channel
    output reg  [ID_WIDTH-1:0]       s_axi_rid,
    output reg  [DATA_WIDTH-1:0]     s_axi_rdata,
    output reg  [1:0]                s_axi_rresp,
    output reg                       s_axi_rlast,
    output reg                       s_axi_rvalid,
    input  wire                      s_axi_rready
);
    localparam [1:0] BURST_FIXED = 2'b00,
                     BURST_INCR  = 2'b01,
                     BURST_WRAP  = 2'b10;

    localparam [1:0] RESP_OKAY   = 2'b00,
                     RESP_SLVERR = 2'b10,
                     RESP_DECERR = 2'b11;

    localparam [1:0] W_IDLE = 2'd0,
                     W_DATA = 2'd1,
                     W_RESP = 2'd2;

    localparam [1:0] R_IDLE = 2'd0,
                     R_DATA = 2'd1;

    localparam integer MAX_BYTE_ADDR = MEM_WORDS * 4;
    
    localparam integer WORD_IDX_W    = $clog2(MEM_WORDS);


    reg [31:0] mem [0:MEM_WORDS-1];

    // Write FSM state
    reg [1:0]            w_state;
    reg [ADDR_WIDTH-1:0] w_addr;
    reg [7:0]            w_len;
    reg [7:0]            w_beat;
    reg [1:0]            w_burst;
    reg [1:0]            w_err;

    // Read FSM state
    reg [1:0]            r_state;
    reg [ADDR_WIDTH-1:0] r_addr;
    reg [7:0]            r_len;
    reg [7:0]            r_beat;
    reg [1:0]            r_burst;
    reg                  r_cfg_err;

    assign s_axi_awready = aresetn && (w_state == W_IDLE);
    assign s_axi_wready  = aresetn && (w_state == W_DATA);
    assign s_axi_arready = aresetn && (r_state == R_IDLE);

    function automatic is_valid_wrap_len;
        input [7:0] len;
        begin
            is_valid_wrap_len = (len == 8'd1) || (len == 8'd3) || (len == 8'd7) || (len == 8'd15);
        end
    endfunction

    function automatic [ADDR_WIDTH-1:0] next_beat_addr;
        input [ADDR_WIDTH-1:0] cur_addr;
        input [1:0]            burst_type;
        input [7:0]            burst_len;
        reg   [ADDR_WIDTH-1:0] wrap_mask;
        reg   [ADDR_WIDTH-1:0] inc_addr;
        begin
            inc_addr = cur_addr + {{(ADDR_WIDTH-3){1'b0}}, 3'd4};
            case (burst_type)
                BURST_FIXED: next_beat_addr = cur_addr;
                BURST_INCR:  next_beat_addr = inc_addr;
                BURST_WRAP: begin
                    // Wrap boundary = (burst_len + 1) * 4 bytes
                    wrap_mask = (({{(ADDR_WIDTH-8){1'b0}}, burst_len} + {{(ADDR_WIDTH-1){1'b0}}, 1'b1}) << 2) - {{(ADDR_WIDTH-1){1'b0}}, 1'b1};
                    next_beat_addr = (cur_addr & ~wrap_mask) | (inc_addr & wrap_mask);
                end
                default: next_beat_addr = inc_addr;
            endcase
        end
    endfunction

    integer idx;

    // Write FSM
    always @(posedge aclk) begin
        if (!aresetn) begin
            w_state      <= W_IDLE;
            w_addr       <= {ADDR_WIDTH{1'b0}};
            w_len        <= 8'd0;
            w_beat       <= 8'd0;
            w_burst      <= BURST_INCR;
            w_err        <= RESP_OKAY;
            s_axi_bid    <= {ID_WIDTH{1'b0}};
            s_axi_bresp  <= RESP_OKAY;
            s_axi_bvalid <= 1'b0;
            for (idx = 0; idx < MEM_WORDS; idx = idx + 1) begin
                mem[idx] <= 32'h0000_0000;
            end
        end else begin
            case (w_state)
                W_IDLE: begin
                    s_axi_bvalid <= 1'b0;
                    if (s_axi_awvalid && s_axi_awready) begin
                        s_axi_bid <= s_axi_awid;
                        w_addr    <= s_axi_awaddr;
                        w_len     <= s_axi_awlen;
                        w_beat    <= 8'd0;
                        w_burst   <= s_axi_awburst;
                        if (s_axi_awsize != 3'b010 || s_axi_awburst == 2'b11 ||
                            s_axi_awaddr[1:0] != 2'b00 ||
                            (s_axi_awburst == BURST_WRAP && !is_valid_wrap_len(s_axi_awlen))) begin
                            w_err <= RESP_SLVERR;
                        end else begin
                            w_err <= RESP_OKAY;
                        end
                        w_state <= W_DATA;
                    end
                end

                W_DATA: begin
                    if (s_axi_wvalid && s_axi_wready) begin
                        if (w_addr >= MAX_BYTE_ADDR[ADDR_WIDTH-1:0]) begin
                            if (w_err == RESP_OKAY) w_err <= RESP_DECERR;
                        end else if (w_err == RESP_OKAY) begin
                            if (s_axi_wstrb[0]) mem[w_addr[WORD_IDX_W+1:2]][ 7: 0] <= s_axi_wdata[ 7: 0];
                            if (s_axi_wstrb[1]) mem[w_addr[WORD_IDX_W+1:2]][15: 8] <= s_axi_wdata[15: 8];
                            if (s_axi_wstrb[2]) mem[w_addr[WORD_IDX_W+1:2]][23:16] <= s_axi_wdata[23:16];
                            if (s_axi_wstrb[3]) mem[w_addr[WORD_IDX_W+1:2]][31:24] <= s_axi_wdata[31:24];
                        end

                        w_addr <= next_beat_addr(w_addr, w_burst, w_len);

                        if (w_beat == w_len) begin
                            if (!s_axi_wlast) w_err <= RESP_SLVERR;
                            s_axi_bvalid <= 1'b1;
                            s_axi_bresp  <= (!s_axi_wlast && w_err == RESP_OKAY) ? RESP_SLVERR : w_err;
                            w_state      <= W_RESP;
                        end else begin
                            if (s_axi_wlast) begin
                                // Premature WLAST
                                w_err        <= RESP_SLVERR;
                                s_axi_bvalid <= 1'b1;
                                s_axi_bresp  <= RESP_SLVERR;
                                w_state      <= W_RESP;
                            end else begin
                                w_beat <= w_beat + 8'd1;
                            end
                        end
                    end
                end

                W_RESP: begin
                    if (s_axi_bvalid && s_axi_bready) begin
                        s_axi_bvalid <= 1'b0;
                        w_state      <= W_IDLE;
                    end
                end

                default: w_state <= W_IDLE;
            endcase
        end
    end

    // Read FSM
    always @(posedge aclk) begin
        if (!aresetn) begin
            r_state      <= R_IDLE;
            r_addr       <= {ADDR_WIDTH{1'b0}};
            r_len        <= 8'd0;
            r_beat       <= 8'd0;
            r_burst      <= BURST_INCR;
            r_cfg_err    <= 1'b0;
            s_axi_rid    <= {ID_WIDTH{1'b0}};
            s_axi_rdata  <= {DATA_WIDTH{1'b0}};
            s_axi_rresp  <= RESP_OKAY;
            s_axi_rlast  <= 1'b0;
            s_axi_rvalid <= 1'b0;
        end else begin
            case (r_state)
                R_IDLE: begin
                    s_axi_rvalid <= 1'b0;
                    s_axi_rlast  <= 1'b0;
                    if (s_axi_arvalid && s_axi_arready) begin
                        s_axi_rid <= s_axi_arid;
                        r_addr    <= s_axi_araddr;
                        r_len     <= s_axi_arlen;
                        r_beat    <= 8'd0;
                        r_burst   <= s_axi_arburst;
                        r_cfg_err <= (s_axi_arsize != 3'b010) || (s_axi_arburst == 2'b11) ||
                                     (s_axi_araddr[1:0] != 2'b00) ||
                                     (s_axi_arburst == BURST_WRAP && !is_valid_wrap_len(s_axi_arlen));

                        // Drive beat 0 immediately
                        s_axi_rvalid <= 1'b1;
                        s_axi_rlast  <= (s_axi_arlen == 8'd0);
                        if ((s_axi_arsize != 3'b010) || (s_axi_arburst == 2'b11) ||
                            (s_axi_araddr[1:0] != 2'b00) ||
                            (s_axi_arburst == BURST_WRAP && !is_valid_wrap_len(s_axi_arlen))) begin
                            s_axi_rresp <= RESP_SLVERR;
                            s_axi_rdata <= 32'hDEAD_BEEF;
                        end else if (s_axi_araddr >= MAX_BYTE_ADDR[ADDR_WIDTH-1:0]) begin
                            s_axi_rresp <= RESP_DECERR;
                            s_axi_rdata <= 32'hDEAD_BEEF;
                        end else begin
                            s_axi_rresp <= RESP_OKAY;
                            s_axi_rdata <= mem[s_axi_araddr[WORD_IDX_W+1:2]];
                        end
                        r_state <= R_DATA;
                    end
                end

                R_DATA: begin
                    if (s_axi_rvalid && s_axi_rready) begin
                        if (r_beat == r_len) begin
                            s_axi_rvalid <= 1'b0;
                            s_axi_rlast  <= 1'b0;
                            r_state      <= R_IDLE;
                        end else begin
                            reg [ADDR_WIDTH-1:0] nxt_addr;
                            nxt_addr     = next_beat_addr(r_addr, r_burst, r_len);
                            r_addr       <= nxt_addr;
                            r_beat       <= r_beat + 8'd1;
                            s_axi_rvalid <= 1'b1;
                            s_axi_rlast  <= ((r_beat + 8'd1) == r_len);
                            if (r_cfg_err) begin
                                s_axi_rresp <= RESP_SLVERR;
                                s_axi_rdata <= 32'hDEAD_BEEF;
                            end else if (nxt_addr >= MAX_BYTE_ADDR[ADDR_WIDTH-1:0]) begin
                                s_axi_rresp <= RESP_DECERR;
                                s_axi_rdata <= 32'hDEAD_BEEF;
                            end else begin
                                s_axi_rresp <= RESP_OKAY;
                                s_axi_rdata <= mem[nxt_addr[WORD_IDX_W+1:2]];
                            end
                        end
                    end
                end

                default: r_state <= R_IDLE;
            endcase
        end
    end
endmodule
