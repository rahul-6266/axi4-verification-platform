// ============================================================================
// Concurrent SystemVerilog Assertions (SVA) for AXI4-Lite Protocol
// Compatible with Vivado XSIM, Questa, VCS, Xcelium, and SymbiYosys.
// ============================================================================
module axi4_protocol_sva #(
    parameter integer ADDR_WIDTH = 8,
    parameter integer DATA_WIDTH = 32
) (
    input wire                  aclk,
    input wire                  aresetn,
    input wire                  awvalid,
    input wire                  awready,
    input wire                  wvalid,
    input wire                  wready,
    input wire [1:0]            bresp,
    input wire                  bvalid,
    input wire                  bready,
    input wire                  arvalid,
    input wire                  arready,
    input wire [DATA_WIDTH-1:0] rdata,
    input wire [1:0]            rresp,
    input wire                  rvalid,
    input wire                  rready
);
    // 1. Reset clears response valid signals
    property p_reset_valids_low;
        @(posedge aclk) !aresetn |-> (!bvalid && !rvalid);
    endproperty
    a_reset_valids_low: assert property (p_reset_valids_low);

    // 2. BVALID remains stable until BREADY
    property p_bvalid_stable;
        @(posedge aclk) disable iff (!aresetn)
        (bvalid && !bready) |=> (bvalid && $stable(bresp));
    endproperty
    a_bvalid_stable: assert property (p_bvalid_stable);

    // 3. RVALID, RDATA, RRESP remain stable until RREADY
    property p_rvalid_stable;
        @(posedge aclk) disable iff (!aresetn)
        (rvalid && !rready) |=> (rvalid && $stable(rdata) && $stable(rresp));
    endproperty
    a_rvalid_stable: assert property (p_rvalid_stable);
endmodule
