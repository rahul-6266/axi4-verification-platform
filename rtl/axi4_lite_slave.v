// ============================================================================
// Module: axi4_lite_slave
// Description: Synthesizable 32-bit AMBA AXI4-Lite slave peripheral with
//   independent AW/W channel capture, backpressure support, WSTRB masking,
//   address alignment checks, and OKAY/SLVERR/DECERR responses.
// ============================================================================
`timescale 1ns/1ps

module axi4_lite_slave #(
    parameter integer ADDR_WIDTH = 8,
    parameter integer DATA_WIDTH = 32
) (
    input  wire                      aclk,
    input  wire                      aresetn,

    // Write Address Channel
    input  wire [ADDR_WIDTH-1:0]     s_axi_awaddr,
    input  wire [2:0]                s_axi_awprot,
    input  wire                      s_axi_awvalid,
    output wire                      s_axi_awready,

    // Write Data Channel
    input  wire [DATA_WIDTH-1:0]     s_axi_wdata,
    input  wire [(DATA_WIDTH/8)-1:0] s_axi_wstrb,
    input  wire                      s_axi_wvalid,
    output wire                      s_axi_wready,

    // Write Response Channel
    output reg  [1:0]                s_axi_bresp,
    output reg                       s_axi_bvalid,
    input  wire                      s_axi_bready,

    // Read Address Channel
    input  wire [ADDR_WIDTH-1:0]     s_axi_araddr,
    input  wire [2:0]                s_axi_arprot,
    input  wire                      s_axi_arvalid,
    output wire                      s_axi_arready,

    // Read Data Channel
    output reg  [DATA_WIDTH-1:0]     s_axi_rdata,
    output reg  [1:0]                s_axi_rresp,
    output reg                       s_axi_rvalid,
    input  wire                      s_axi_rready
);
    localparam [1:0] RESP_OKAY   = 2'b00,
                     RESP_SLVERR = 2'b10,
                     RESP_DECERR = 2'b11;

    localparam [31:0] STATUS_RESET_VAL = 32'hA5A5_0001;

    // 3 writable registers + 1 read-only status register at 0x04
    reg [31:0] reg_ctrl;
    reg [31:0] reg_data0;
    reg [31:0] reg_data1;

    // Independent AW and W capture state
    reg                  aw_captured;
    reg [ADDR_WIDTH-1:0] aw_addr_latched;
    reg                  w_captured;
    reg [DATA_WIDTH-1:0] w_data_latched;
    reg [3:0]            w_strb_latched;

    wire aw_handshake = s_axi_awvalid && s_axi_awready;
    wire w_handshake  = s_axi_wvalid  && s_axi_wready;
    
    wire _unused_prot = &{1'b0, s_axi_awprot, s_axi_arprot};


    // Ready when channel not yet captured and no pending unaccepted BRESP
    assign s_axi_awready = aresetn && !aw_captured && !s_axi_bvalid;
    assign s_axi_wready  = aresetn && !w_captured  && !s_axi_bvalid;
    assign s_axi_arready = aresetn && !s_axi_rvalid;

    wire                  wr_ready_now = (aw_captured || aw_handshake) && (w_captured || w_handshake) && !s_axi_bvalid;
    wire [ADDR_WIDTH-1:0] wr_addr_eff  = aw_captured ? aw_addr_latched : s_axi_awaddr;
    wire [DATA_WIDTH-1:0] wr_data_eff  = w_captured  ? w_data_latched  : s_axi_wdata;
    wire [3:0]            wr_strb_eff  = w_captured  ? w_strb_latched  : s_axi_wstrb;

    function [31:0] apply_wstrb;
        input [31:0] old_val;
        input [31:0] new_val;
        input [3:0]  strb;
        begin
            apply_wstrb[ 7: 0] = strb[0] ? new_val[ 7: 0] : old_val[ 7: 0];
            apply_wstrb[15: 8] = strb[1] ? new_val[15: 8] : old_val[15: 8];
            apply_wstrb[23:16] = strb[2] ? new_val[23:16] : old_val[23:16];
            apply_wstrb[31:24] = strb[3] ? new_val[31:24] : old_val[31:24];
        end
    endfunction

    // Write path
    always @(posedge aclk) begin
        if (!aresetn) begin
            aw_captured     <= 1'b0;
            aw_addr_latched <= {ADDR_WIDTH{1'b0}};
            w_captured      <= 1'b0;
            w_data_latched  <= {DATA_WIDTH{1'b0}};
            w_strb_latched  <= 4'b0000;
            s_axi_bvalid    <= 1'b0;
            s_axi_bresp     <= RESP_OKAY;
            reg_ctrl        <= 32'h0000_0000;
            reg_data0       <= 32'h0000_0000;
            reg_data1       <= 32'h0000_0000;
        end else begin
            // Clear BVALID once master accepts response
            if (s_axi_bvalid && s_axi_bready) begin
                s_axi_bvalid <= 1'b0;
            end

            // Latch AW / W if arriving before partner channel
            if (aw_handshake && !wr_ready_now) begin
                aw_captured     <= 1'b1;
                aw_addr_latched <= s_axi_awaddr;
            end
            if (w_handshake && !wr_ready_now) begin
                w_captured     <= 1'b1;
                w_data_latched <= s_axi_wdata;
                w_strb_latched <= s_axi_wstrb;
            end

            // Execute write when both AW and W are available
            if (wr_ready_now) begin
                aw_captured  <= 1'b0;
                w_captured   <= 1'b0;
                s_axi_bvalid <= 1'b1;

                if (wr_addr_eff >= {{(ADDR_WIDTH-5){1'b0}}, 5'h10}) begin
                    s_axi_bresp <= RESP_DECERR;
                end else if (wr_addr_eff[1:0] != 2'b00) begin
                    s_axi_bresp <= RESP_SLVERR;
                end else begin
                    case (wr_addr_eff[3:2])
                        2'd0: begin
                            reg_ctrl    <= apply_wstrb(reg_ctrl, wr_data_eff, wr_strb_eff);
                            s_axi_bresp <= RESP_OKAY;
                        end
                        2'd1: begin
                            // 0x04 REG_STATUS is read-only
                            s_axi_bresp <= RESP_SLVERR;
                        end
                        2'd2: begin
                            reg_data0   <= apply_wstrb(reg_data0, wr_data_eff, wr_strb_eff);
                            s_axi_bresp <= RESP_OKAY;
                        end
                        2'd3: begin
                            reg_data1   <= apply_wstrb(reg_data1, wr_data_eff, wr_strb_eff);
                            s_axi_bresp <= RESP_OKAY;
                        end
                    endcase
                end
            end
        end
    end

    // Read path (completely independent of write path)
    always @(posedge aclk) begin
        if (!aresetn) begin
            s_axi_rvalid <= 1'b0;
            s_axi_rresp  <= RESP_OKAY;
            s_axi_rdata  <= {DATA_WIDTH{1'b0}};
        end else begin
            if (s_axi_rvalid && s_axi_rready) begin
                s_axi_rvalid <= 1'b0;
            end

            if (s_axi_arvalid && s_axi_arready) begin
                s_axi_rvalid <= 1'b1;
                if (s_axi_araddr >= {{(ADDR_WIDTH-5){1'b0}}, 5'h10}) begin
                    s_axi_rresp <= RESP_DECERR;
                    s_axi_rdata <= 32'hDEAD_BEEF;
                end else if (s_axi_araddr[1:0] != 2'b00) begin
                    s_axi_rresp <= RESP_SLVERR;
                    s_axi_rdata <= 32'hDEAD_BEEF;
                end else begin
                    s_axi_rresp <= RESP_OKAY;
                    case (s_axi_araddr[3:2])
                        2'd0: s_axi_rdata <= reg_ctrl;
                        2'd1: s_axi_rdata <= STATUS_RESET_VAL;
                        2'd2: s_axi_rdata <= reg_data0;
                        2'd3: s_axi_rdata <= reg_data1;
                    endcase
                end
            end
        end
    end
endmodule
