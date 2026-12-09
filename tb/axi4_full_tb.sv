`timescale 1ns/1ps

module axi4_full_tb;
    localparam integer ADDR_WIDTH = 10;
    localparam integer DATA_WIDTH = 32;
    localparam integer ID_WIDTH   = 4;
    localparam integer MEM_WORDS  = 64;

    reg                   aclk = 1'b0;
    reg                   aresetn = 1'b0;

    reg  [ID_WIDTH-1:0]   awid = 4'h0;
    reg  [ADDR_WIDTH-1:0] awaddr = 10'h0;
    reg  [7:0]            awlen = 8'd0;
    reg  [2:0]            awsize = 3'b010;
    reg  [1:0]            awburst = 2'b01;
    reg                   awvalid = 1'b0;
    wire                  awready;

    reg  [DATA_WIDTH-1:0] wdata = 32'h0;
    reg  [3:0]            wstrb = 4'hF;
    reg                   wlast = 1'b0;
    reg                   wvalid = 1'b0;
    wire                  wready;

    wire [ID_WIDTH-1:0]   bid;
    wire [1:0]            bresp;
    wire                  bvalid;
    reg                   bready = 1'b1;

    reg  [ID_WIDTH-1:0]   arid = 4'h0;
    reg  [ADDR_WIDTH-1:0] araddr = 10'h0;
    reg  [7:0]            arlen = 8'd0;
    reg  [2:0]            arsize = 3'b010;
    reg  [1:0]            arburst = 2'b01;
    reg                   arvalid = 1'b0;
    wire                  arready;

    wire [ID_WIDTH-1:0]   rid;
    wire [DATA_WIDTH-1:0] rdata;
    wire [1:0]            rresp;
    wire                  rlast;
    wire                  rvalid;
    reg                   rready = 1'b1;

    always #5 aclk = ~aclk;

    initial begin
        #200000;
        $display("FAIL [TIMEOUT]: axi4_full_tb exceeded 200us");
        $fatal(1);
    end

    axi4_full_slave #(
        .ADDR_WIDTH(ADDR_WIDTH),
        .DATA_WIDTH(DATA_WIDTH),
        .ID_WIDTH(ID_WIDTH),
        .MEM_WORDS(MEM_WORDS)
    ) dut (
        .aclk(aclk), .aresetn(aresetn),
        .s_axi_awid(awid), .s_axi_awaddr(awaddr), .s_axi_awlen(awlen),
        .s_axi_awsize(awsize), .s_axi_awburst(awburst), .s_axi_awvalid(awvalid), .s_axi_awready(awready),
        .s_axi_wdata(wdata), .s_axi_wstrb(wstrb), .s_axi_wlast(wlast), .s_axi_wvalid(wvalid), .s_axi_wready(wready),
        .s_axi_bid(bid), .s_axi_bresp(bresp), .s_axi_bvalid(bvalid), .s_axi_bready(bready),
        .s_axi_arid(arid), .s_axi_araddr(araddr), .s_axi_arlen(arlen),
        .s_axi_arsize(arsize), .s_axi_arburst(arburst), .s_axi_arvalid(arvalid), .s_axi_arready(arready),
        .s_axi_rid(rid), .s_axi_rdata(rdata), .s_axi_rresp(rresp), .s_axi_rlast(rlast),
        .s_axi_rvalid(rvalid), .s_axi_rready(rready)
    );

    reg [31:0] ref_mem [0:MEM_WORDS-1];
    integer idx;

    task reset_all;
        begin
            aresetn = 1'b0;
            awvalid = 1'b0; wvalid = 1'b0; wlast = 1'b0;
            arvalid = 1'b0; bready = 1'b1; rready = 1'b1;
            for (idx = 0; idx < MEM_WORDS; idx = idx + 1) ref_mem[idx] = 32'h0;
            repeat (3) @(posedge aclk);
            @(negedge aclk);
            aresetn = 1'b1;
        end
    endtask

    task burst_write(
        input [3:0]  id,
        input [9:0]  start_addr,
        input [7:0]  len,
        input [1:0]  burst,
        input [31:0] base_val
    );
        integer b;
        reg [9:0] cur_addr;
        reg [9:0] wrap_mask;
        begin
            @(negedge aclk);
            awid = id; awaddr = start_addr; awlen = len;
            awsize = 3'b010; awburst = burst; awvalid = 1'b1;
            #1;
            while (!awready) @(negedge aclk);
            @(posedge aclk);
            @(negedge aclk);
            awvalid = 1'b0;

            cur_addr = start_addr;
            wrap_mask = (({2'b00, len} + 10'd1) << 2) - 10'd1;

            for (b = 0; b <= len; b = b + 1) begin
                wdata  = base_val + b;
                wstrb  = 4'hF;
                wlast  = (b == len);
                wvalid = 1'b1;
                #1;
                while (!wready) @(negedge aclk);
                if (cur_addr < MEM_WORDS * 4) ref_mem[cur_addr[9:2]] = wdata;
                @(posedge aclk);
                @(negedge aclk);
                if (burst == 2'b01) cur_addr = cur_addr + 10'd4;
                else if (burst == 2'b10) cur_addr = (cur_addr & ~wrap_mask) | ((cur_addr + 10'd4) & wrap_mask);
            end
            wvalid = 1'b0; wlast = 1'b0;

            #1;
            while (!bvalid) @(negedge aclk);
            if (bid !== id || bresp !== 2'b00) begin
                $display("FAIL [FULL WR] bid=%0d (exp %0d) bresp=%b", bid, id, bresp);
                $fatal(1);
            end
            @(posedge aclk);
        end
    endtask

    task burst_read_check(
        input [3:0] id,
        input [9:0] start_addr,
        input [7:0] len,
        input [1:0] burst,
        input integer stall_beat
    );
        integer b;
        reg [9:0] cur_addr;
        reg [9:0] wrap_mask;
        begin
            @(negedge aclk);
            arid = id; araddr = start_addr; arlen = len;
            arsize = 3'b010; arburst = burst; arvalid = 1'b1;
            #1;
            while (!arready) @(negedge aclk);
            @(posedge aclk);
            @(negedge aclk);
            arvalid = 1'b0;

            cur_addr = start_addr;
            wrap_mask = (({2'b00, len} + 10'd1) << 2) - 10'd1;

            for (b = 0; b <= len; b = b + 1) begin
                if (b == stall_beat) begin
                    rready = 1'b0;
                    repeat (2) @(posedge aclk);
                    @(negedge aclk);
                    rready = 1'b1;
                end
                #1;
                while (!rvalid) @(negedge aclk);
                if (rid !== id || rresp !== 2'b00 || rlast !== (b == len) || rdata !== ref_mem[cur_addr[9:2]]) begin
                    $display("FAIL [FULL RD] beat=%0d rid=%0d rlast=%b rdata=0x%08h (exp 0x%08h)",
                             b, rid, rlast, rdata, ref_mem[cur_addr[9:2]]);
                    $fatal(1);
                end
                @(posedge aclk);
                @(negedge aclk);
                if (burst == 2'b01) cur_addr = cur_addr + 10'd4;
                else if (burst == 2'b10) cur_addr = (cur_addr & ~wrap_mask) | ((cur_addr + 10'd4) & wrap_mask);
            end
        end
    endtask

    initial begin
        $dumpfile("axi4_full_tb.vcd");
        $dumpvars(0, axi4_full_tb);

        reset_all();
        burst_write(4'h3, 10'h010, 8'd3, 2'b01, 32'h1000_0000);
        burst_read_check(4'h3, 10'h010, 8'd3, 2'b01, 2);
        burst_write(4'h5, 10'h020, 8'd2, 2'b00, 32'hAAAA_0000);
        burst_read_check(4'h5, 10'h020, 8'd2, 2'b00, -1);
        burst_write(4'h7, 10'h048, 8'd3, 2'b10, 32'hBEEF_0000);
        burst_read_check(4'h7, 10'h048, 8'd3, 2'b10, 1);

        // 4. Error response check: out-of-range read -> DECERR (2'b11)
        @(negedge aclk);
        arid = 4'h9; araddr = 10'h300; arlen = 8'd0; arsize = 3'b010; arburst = 2'b01; arvalid = 1'b1;
        #1; while (!arready) @(negedge aclk);
        @(posedge aclk); @(negedge aclk); arvalid = 1'b0;
        #1; while (!rvalid) @(negedge aclk);
        if (rresp !== 2'b11 || !rlast) begin
            $display("FAIL [DECERR] rresp=%b rlast=%b", rresp, rlast);
            $fatal(1);
        end
        @(posedge aclk);

        // 5. Error response check: unaligned read -> SLVERR (2'b10)
        @(negedge aclk);
        arid = 4'hA; araddr = 10'h012; arlen = 8'd0; arsize = 3'b010; arburst = 2'b01; arvalid = 1'b1;
        #1; while (!arready) @(negedge aclk);
        @(posedge aclk); @(negedge aclk); arvalid = 1'b0;
        #1; while (!rvalid) @(negedge aclk);
        if (rresp !== 2'b10 || !rlast) begin
            $display("FAIL [SLVERR] rresp=%b rlast=%b", rresp, rlast);
            $fatal(1);
        end
        @(posedge aclk);

        $display("ALL AXI4-FULL BURST TESTS PASSED");
        $finish;
    end
endmodule
