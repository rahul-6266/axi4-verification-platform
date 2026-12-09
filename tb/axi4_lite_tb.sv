// ============================================================================
// Testbench: axi4_lite_tb
// Description: Portable SystemVerilog-2012 self-checking verification
//   environment for axi4_lite_slave with Driver, Monitor, Reference Model,
//   Scoreboard, Constrained-Random Generator, Protocol Checks, and Coverage.
// ============================================================================
`timescale 1ns/1ps

module axi4_lite_tb;
    localparam integer ADDR_WIDTH = 8;
    localparam integer DATA_WIDTH = 32;

    reg                   aclk = 1'b0;
    reg                   aresetn = 1'b0;

    reg  [ADDR_WIDTH-1:0] awaddr = 8'h00;
    reg  [2:0]            awprot = 3'b000;
    reg                   awvalid = 1'b0;
    wire                  awready;

    reg  [DATA_WIDTH-1:0] wdata = 32'h0;
    reg  [3:0]            wstrb = 4'hF;
    reg                   wvalid = 1'b0;
    wire                  wready;

    wire [1:0]            bresp;
    wire                  bvalid;
    reg                   bready = 1'b1;

    reg  [ADDR_WIDTH-1:0] araddr = 8'h00;
    reg  [2:0]            arprot = 3'b000;
    reg                   arvalid = 1'b0;
    wire                  arready;

    wire [DATA_WIDTH-1:0] rdata;
    wire [1:0]            rresp;
    wire                  rvalid;
    reg                   rready = 1'b1;

    always #5 aclk = ~aclk;

    axi4_lite_slave #(
        .ADDR_WIDTH(ADDR_WIDTH),
        .DATA_WIDTH(DATA_WIDTH)
    ) dut (
        .aclk(aclk), .aresetn(aresetn),
        .s_axi_awaddr(awaddr), .s_axi_awprot(awprot), .s_axi_awvalid(awvalid), .s_axi_awready(awready),
        .s_axi_wdata(wdata), .s_axi_wstrb(wstrb), .s_axi_wvalid(wvalid), .s_axi_wready(wready),
        .s_axi_bresp(bresp), .s_axi_bvalid(bvalid), .s_axi_bready(bready),
        .s_axi_araddr(araddr), .s_axi_arprot(arprot), .s_axi_arvalid(arvalid), .s_axi_arready(arready),
        .s_axi_rdata(rdata), .s_axi_rresp(rresp), .s_axi_rvalid(rvalid), .s_axi_rready(rready)
    );

    // Independent Reference Model
    reg [31:0] ref_ctrl;
    reg [31:0] ref_data0;
    reg [31:0] ref_data1;
    localparam [31:0] REF_STATUS = 32'hA5A5_0001;

    // Functional Coverage Counters
    integer cov_aw_first = 0;
    integer cov_w_first  = 0;
    integer cov_simul_aw_w = 0;
    integer cov_partial_strb = 0;
    integer cov_okay = 0;
    integer cov_slverr = 0;
    integer cov_decerr = 0;
    integer cov_b_stall = 0;
    integer cov_r_stall = 0;
    integer cov_simul_rw = 0;
    integer total_txns = 0;

    // Passive Monitor: VALID stability under backpressure & reset invariants
    reg        reset_seen  = 1'b0;    
    reg        prev_bvalid = 1'b0;
    reg [1:0]  prev_bresp  = 2'b00;
    reg        prev_rvalid = 1'b0;
    reg [31:0] prev_rdata  = 32'h0;
    reg [1:0]  prev_rresp  = 2'b00;

    always @(posedge aclk) begin
        if (!aresetn) begin
        
            reset_seen <= 1'b1;
            prev_bvalid <= 1'b0;
            prev_rvalid <= 1'b0;
            if (reset_seen && (bvalid !== 1'b0 || rvalid !== 1'b0)) begin
                $display("FAIL [PROTOCOL]: VALID high during reset");
                $fatal(1);
            end
        end else begin
            if (prev_bvalid && !bvalid) begin
                $display("FAIL [PROTOCOL]: BVALID dropped without BREADY");
                $fatal(1);
            end
            if (prev_bvalid && (bresp !== prev_bresp)) begin
                $display("FAIL [PROTOCOL]: BRESP changed while BVALID stalled");
                $fatal(1);
            end
            if (prev_rvalid && !rvalid) begin
                $display("FAIL [PROTOCOL]: RVALID dropped without RREADY");
                $fatal(1);
            end
            if (prev_rvalid && (rdata !== prev_rdata || rresp !== prev_rresp)) begin
                $display("FAIL [PROTOCOL]: RDATA/RRESP changed while RVALID stalled");
                $fatal(1);
            end
            prev_bvalid <= bvalid && !bready;
            prev_bresp  <= bresp;
            prev_rvalid <= rvalid && !rready;
            prev_rdata  <= rdata;
            prev_rresp  <= rresp;
        end
    end

    function [31:0] ref_apply_strb(input [31:0] old_v, input [31:0] new_v, input [3:0] s);
        begin
            ref_apply_strb[ 7: 0] = s[0] ? new_v[ 7: 0] : old_v[ 7: 0];
            ref_apply_strb[15: 8] = s[1] ? new_v[15: 8] : old_v[15: 8];
            ref_apply_strb[23:16] = s[2] ? new_v[23:16] : old_v[23:16];
            ref_apply_strb[31:24] = s[3] ? new_v[31:24] : old_v[31:24];
        end
    endfunction

    task reset_dut;
        begin
            aresetn   = 1'b0;
            awvalid   = 1'b0;
            wvalid    = 1'b0;
            arvalid   = 1'b0;
            bready    = 1'b1;
            rready    = 1'b1;
            ref_ctrl  = 32'h0;
            ref_data0 = 32'h0;
            ref_data1 = 32'h0;
            repeat (3) @(posedge aclk);
            @(negedge aclk);
            aresetn = 1'b1;
        end
    endtask

    // mode: 0 = simultaneous, 1 = AW first, 2 = W first
    task axi_write(
        input [7:0]  addr,
        input [31:0] data,
        input [3:0]  strb,
        input integer mode,
        input integer b_stall_cycles
    );
        reg [1:0] exp_resp;
        begin
            total_txns = total_txns + 1;
            if (strb != 4'hF) cov_partial_strb = cov_partial_strb + 1;
            if (b_stall_cycles > 0) cov_b_stall = cov_b_stall + 1;

            if (addr >= 8'h10) exp_resp = 2'b11;
            else if (addr[1:0] != 2'b00 || addr[3:2] == 2'd1) exp_resp = 2'b10;
            else exp_resp = 2'b00;

            @(negedge aclk);
            bready = (b_stall_cycles == 0);

            if (mode == 0) begin
                cov_simul_aw_w = cov_simul_aw_w + 1;
                awaddr = addr; awvalid = 1'b1;
                wdata = data; wstrb = strb; wvalid = 1'b1;
                @(posedge aclk);
                while (!(awready && wready)) @(posedge aclk);
                @(negedge aclk);
                awvalid = 1'b0; wvalid = 1'b0;
            end else if (mode == 1) begin
                cov_aw_first = cov_aw_first + 1;
                awaddr = addr; awvalid = 1'b1;
                @(posedge aclk);
                while (!awready) @(posedge aclk);
                @(negedge aclk);
                awvalid = 1'b0;
                wdata = data; wstrb = strb; wvalid = 1'b1;
                @(posedge aclk);
                while (!wready) @(posedge aclk);
                @(negedge aclk);
                wvalid = 1'b0;
            end else begin
                cov_w_first = cov_w_first + 1;
                wdata = data; wstrb = strb; wvalid = 1'b1;
                @(posedge aclk);
                while (!wready) @(posedge aclk);
                @(negedge aclk);
                wvalid = 1'b0;
                awaddr = addr; awvalid = 1'b1;
                @(posedge aclk);
                while (!awready) @(posedge aclk);
                @(negedge aclk);
                awvalid = 1'b0;
            end

            while (!bvalid) @(posedge aclk);
            if (b_stall_cycles > 0) begin
                repeat (b_stall_cycles) @(posedge aclk);
                @(negedge aclk);
                bready = 1'b1;
            end

            if (bresp !== exp_resp) begin
                $display("FAIL [SCOREBOARD WR] addr=0x%02h bresp=%b expected=%b", addr, bresp, exp_resp);
                $fatal(1);
            end
            @(posedge aclk);

            if (exp_resp == 2'b00) begin
                cov_okay = cov_okay + 1;
                case (addr[3:2])
                    2'd0: ref_ctrl  = ref_apply_strb(ref_ctrl,  data, strb);
                    2'd2: ref_data0 = ref_apply_strb(ref_data0, data, strb);
                    2'd3: ref_data1 = ref_apply_strb(ref_data1, data, strb);
                endcase
            end else if (exp_resp == 2'b10) cov_slverr = cov_slverr + 1;
            else cov_decerr = cov_decerr + 1;
        end
    endtask

    task axi_read(input [7:0] addr, input integer r_stall_cycles);
        reg [1:0]  exp_resp;
        reg [31:0] exp_data;
        begin
            total_txns = total_txns + 1;
            if (r_stall_cycles > 0) cov_r_stall = cov_r_stall + 1;

            if (addr >= 8'h10) begin
                exp_resp = 2'b11; exp_data = 32'hDEAD_BEEF;
            end else if (addr[1:0] != 2'b00) begin
                exp_resp = 2'b10; exp_data = 32'hDEAD_BEEF;
            end else begin
                exp_resp = 2'b00;
                case (addr[3:2])
                    2'd0: exp_data = ref_ctrl;
                    2'd1: exp_data = REF_STATUS;
                    2'd2: exp_data = ref_data0;
                    2'd3: exp_data = ref_data1;
                endcase
            end

            @(negedge aclk);
            rready  = (r_stall_cycles == 0);
            araddr  = addr;
            arvalid = 1'b1;
            @(posedge aclk);
            while (!arready) @(posedge aclk);
            @(negedge aclk);
            arvalid = 1'b0;

            while (!rvalid) @(posedge aclk);
            if (r_stall_cycles > 0) begin
                repeat (r_stall_cycles) @(posedge aclk);
                @(negedge aclk);
                rready = 1'b1;
            end

            if (rresp !== exp_resp || rdata !== exp_data) begin
                $display("FAIL [SCOREBOARD RD] addr=0x%02h rresp=%b (exp %b) rdata=0x%08h (exp 0x%08h)",
                         addr, rresp, exp_resp, rdata, exp_data);
                $fatal(1);
            end
            @(posedge aclk);

            if (exp_resp == 2'b00) cov_okay = cov_okay + 1;
            else if (exp_resp == 2'b10) cov_slverr = cov_slverr + 1;
            else cov_decerr = cov_decerr + 1;
        end
    endtask

    integer seed = 32'h1357_2468;
    integer i;
    reg [7:0]  rand_addr;
    reg [31:0] rand_data;
    reg [3:0]  rand_strb;
    integer    rand_mode;
    integer    rand_stall;

    initial begin
        $dumpfile("axi4_lite_tb.vcd");
        $dumpvars(0, axi4_lite_tb);

        reset_dut();

        // 1. Directed Register & Error Tests
        axi_read (8'h04, 0);
        axi_write(8'h00, 32'h1234_5678, 4'hF, 0, 0);
        axi_read (8'h00, 2);
        axi_write(8'h08, 32'hAABB_CCDD, 4'b0011, 1, 2); // AW first + partial strb + B stall
        axi_read (8'h08, 0);
        axi_write(8'h0C, 32'hCAFE_BABE, 4'b1100, 2, 0); // W first + partial strb
        axi_read (8'h0C, 3);
        axi_write(8'h04, 32'hFFFF_FFFF, 4'hF, 0, 0);    // RO write -> SLVERR
        axi_write(8'h02, 32'h1111_2222, 4'hF, 0, 0);    // Unaligned -> SLVERR
        axi_read (8'h01, 0);                            // Unaligned -> SLVERR
        axi_write(8'h10, 32'h3333_4444, 4'hF, 0, 0);    // Out of range -> DECERR
        axi_read (8'h14, 0);                            // Out of range -> DECERR

        // 2. Simultaneous Read and Write Test
        cov_simul_rw = cov_simul_rw + 1;
        @(negedge aclk);
        awaddr = 8'h08; awvalid = 1'b1;
        wdata = 32'hDEAD_C0DE; wstrb = 4'hF; wvalid = 1'b1;
        araddr = 8'h04; arvalid = 1'b1;
        @(posedge aclk);
        @(negedge aclk);
        awvalid = 1'b0; wvalid = 1'b0; arvalid = 1'b0;
        while (!bvalid || !rvalid) @(posedge aclk);
        if (bresp !== 2'b00 || rresp !== 2'b00 || rdata !== REF_STATUS) begin
            $display("FAIL [SIMUL RW]");
            $fatal(1);
        end
        ref_data0 = 32'hDEAD_C0DE;
        @(posedge aclk);

        // 3. Mid-transaction Reset Test
        @(negedge aclk);
        awaddr = 8'h00; awvalid = 1'b1;
        @(posedge aclk);
        reset_dut();
        axi_read(8'h00, 0); // Must be 0 after reset

        // 4. Constrained-Random Stress (120 transactions)
        for (i = 0; i < 120; i = i + 1) begin
            seed = seed * 32'h41C6_4E6D + 32'h3039;
            case (seed[3:0] % 6)
                0: rand_addr = 8'h00;
                1: rand_addr = 8'h04;
                2: rand_addr = 8'h08;
                3: rand_addr = 8'h0C;
                4: rand_addr = 8'h02; // unaligned
                default: rand_addr = 8'h10; // out of range
            endcase
            rand_data  = {seed[15:0], ~seed[31:16]};
            rand_strb  = (seed[7:4] == 4'h0) ? 4'hF : seed[7:4];
            rand_mode  = (seed[9:8] % 3);
            rand_stall = (seed[11:10] == 2'b11) ? 2 : 0;

            if (seed[12]) axi_write(rand_addr, rand_data, rand_strb, rand_mode, rand_stall);
            else          axi_read(rand_addr, rand_stall);
        end

        $display("=== AXI4-LITE COVERAGE SUMMARY ===");
        $display("Total Txns: %0d | AW_FIRST=%0d W_FIRST=%0d SIMUL_AW_W=%0d",
                 total_txns, cov_aw_first, cov_w_first, cov_simul_aw_w);
        $display("Partial_STRB=%0d B_STALL=%0d R_STALL=%0d SIMUL_RW=%0d",
                 cov_partial_strb, cov_b_stall, cov_r_stall, cov_simul_rw);
        $display("Responses: OKAY=%0d SLVERR=%0d DECERR=%0d", cov_okay, cov_slverr, cov_decerr);

        if (cov_aw_first == 0 || cov_w_first == 0 || cov_okay == 0 || cov_slverr == 0 || cov_decerr == 0) begin
            $display("FAIL: Coverage hole detected");
            $fatal(1);
        end

        $display("ALL AXI4-LITE TESTS PASSED");
        $finish;
    end
endmodule
