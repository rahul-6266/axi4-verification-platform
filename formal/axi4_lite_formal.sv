// Formal verification wrapper for axi4_lite_slave (SymbiYosys)
module axi4_lite_formal (
    input wire        aclk,
    input wire        aresetn,
    input wire [7:0]  s_axi_awaddr,
    input wire [2:0]  s_axi_awprot,
    input wire        s_axi_awvalid,
    input wire [31:0] s_axi_wdata,
    input wire [3:0]  s_axi_wstrb,
    input wire        s_axi_wvalid,
    input wire        s_axi_bready,
    input wire [7:0]  s_axi_araddr,
    input wire [2:0]  s_axi_arprot,
    input wire        s_axi_arvalid,
    input wire        s_axi_rready
);
    wire        s_axi_awready, s_axi_wready, s_axi_bvalid;
    wire [1:0]  s_axi_bresp, s_axi_rresp;
    wire        s_axi_arready, s_axi_rvalid;
    wire [31:0] s_axi_rdata;

    axi4_lite_slave dut (.*);

    reg f_past_valid = 1'b0;
    always @(posedge aclk) f_past_valid <= 1'b1;

    always @(*) if (!f_past_valid) assume(!aresetn);

    always @(posedge aclk) begin
        if (f_past_valid && $past(aresetn) && aresetn) begin
            if ($past(s_axi_bvalid) && !$past(s_axi_bready)) begin
                assert(s_axi_bvalid);
                assert(s_axi_bresp == $past(s_axi_bresp));
            end
            if ($past(s_axi_rvalid) && !$past(s_axi_rready)) begin
                assert(s_axi_rvalid);
                assert(s_axi_rdata == $past(s_axi_rdata));
                assert(s_axi_rresp == $past(s_axi_rresp));
            end
        end
    end
endmodule
