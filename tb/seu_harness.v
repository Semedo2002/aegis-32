// ============================================================================
// seu_harness  --  Radiation-environment emulator around one aegis_soc.
//
// Each cycle, every *physical* storage bit of the design has the same
// probability (rate x 1e-9) of being flipped. This is fair: the hardened
// design has MORE bits (ECC check bits, 3 TMR copies), so it also takes MORE
// hits, just as it would in a real particle flux.
//
// Workload: a fixed-point low-pass sensor-fusion filter over 64 sensor
// samples, repeated ITER passes, with a rolling signature of the filter state.
// It is a small stand-in for a guidance or attitude-estimation loop.
// ============================================================================
`timescale 1ns/1ps
module seu_harness #(
    parameter HARDEN = 1
)(
    input clk
);
    localparam CW         = HARDEN ? 39 : 32;
    localparam CTRL_BITS  = HARDEN ? 3 * 43 : 43;
    localparam RF_BITS    = 16 * CW;
    localparam MEM_BITS   = 256 * CW;
    localparam TOTAL_BITS = CTRL_BITS + RF_BITS + MEM_BITS;
    localparam ITER       = 8;
    localparam DATA       = 128, NSAMP = 64;

    reg         rst = 1'b1;
    wire [31:0] dbg_data, fixes_mem, fixes_rf;
    wire        halted, trap, tmr_dis;

    aegis_soc #(.HARDEN(HARDEN)) dut (
        .clk(clk), .rst(rst), .dbg_addr(8'd255), .dbg_data(dbg_data),
        .halted(halted), .trap(trap), .fixes_mem(fixes_mem),
        .fixes_rf(fixes_rf), .tmr_disagree(tmr_dis));

    // ---------------- results of last trial ----------------
    integer     seed;
    integer     cls;          // 0 correct, 1 silent corruption, 2 detected/trap, 3 hang
    integer     flips;
    integer     cycles;
    integer     tmr_masked;
    reg  [31:0] result;
    reg  [31:0] repaired;

    // ---------------- assembler ----------------
    function [31:0] I;
        input [3:0] op, rd, rs, rt;
        input [15:0] imm;
        I = {op, rd, rs, rt, imm};
    endfunction

    task load_image;
        integer a;
        reg [31:0] x;
        begin
            for (a = 0; a < 256; a = a + 1) dut.u_mem.load(a, 32'd0);
            //            op    rd    rs    rt    imm
            dut.u_mem.load( 0, I(4'h1, 4'd5, 4'd0, 4'd0, ITER));       // r5 = ITER
            dut.u_mem.load( 1, I(4'h1, 4'd1, 4'd0, 4'd0, 16'd0));      // r1 = y = 0
            dut.u_mem.load( 2, I(4'h1, 4'd2, 4'd0, 4'd0, DATA));       // outer: r2 = &x[0]
            dut.u_mem.load( 3, I(4'h1, 4'd3, 4'd0, 4'd0, DATA+NSAMP)); //        r3 = end
            dut.u_mem.load( 4, I(4'h7, 4'd4, 4'd2, 4'd0, 16'd0));      // inner: r4 = x[i]
            dut.u_mem.load( 5, I(4'h3, 4'd6, 4'd4, 4'd1, 16'd0));      // e  = x - y
            dut.u_mem.load( 6, I(4'h6, 4'd6, 4'd6, 4'd0, 16'd3));      // e >>>= 3
            dut.u_mem.load( 7, I(4'h2, 4'd1, 4'd1, 4'd6, 16'd0));      // y += e
            dut.u_mem.load( 8, I(4'h4, 4'd7, 4'd7, 4'd1, 16'd0));      // sig ^= y
            dut.u_mem.load( 9, I(4'h5, 4'd7, 4'd7, 4'd0, 16'd5));      // sig = rol(sig,5)
            dut.u_mem.load(10, I(4'h1, 4'd2, 4'd2, 4'd0, 16'd1));      // i++
            dut.u_mem.load(11, I(4'h9, 4'd0, 4'd2, 4'd3, 16'd4));      // bne inner
            dut.u_mem.load(12, I(4'h1, 4'd5, 4'd5, 4'd0, 16'hFFFF));   // r5--
            dut.u_mem.load(13, I(4'h9, 4'd0, 4'd5, 4'd0, 16'd2));      // bne outer
            dut.u_mem.load(14, I(4'h8, 4'd0, 4'd0, 4'd1, 16'd254));    // M[254] = y
            dut.u_mem.load(15, I(4'h8, 4'd0, 4'd0, 4'd7, 16'd255));    // M[255] = sig
            dut.u_mem.load(16, I(4'hF, 4'd0, 4'd0, 4'd0, 16'd0));      // halt
            for (a = 0; a < NSAMP; a = a + 1) begin                    // sensor samples
                x = (a * 32'h9E3779B9) ^ (a << 11);
                dut.u_mem.load(DATA + a, {{8{x[31]}}, x[31:8]});
            end
        end
    endtask

    // ---------------- single-event upset ----------------
    task inject_random;
        integer idx, r;
        begin
            r   = $random(seed);
            idx = (r & 32'h7FFFFFFF) % TOTAL_BITS;
            if (idx < CTRL_BITS)
                dut.u_ctrl.inject(idx / 43, idx % 43);
            else begin
                idx = idx - CTRL_BITS;
                if (idx < RF_BITS)
                    dut.u_rf.inject(idx / CW, idx % CW);
                else begin
                    idx = idx - RF_BITS;
                    dut.u_mem.inject(idx / CW, idx % CW);
                end
            end
        end
    endtask

    // ---------------- one mission ----------------
    task run_trial;
        input [31:0] rate;          // upsets per bit per cycle, x 1e-9
        input integer seed_in;
        input [31:0] golden;
        input integer tmo;
        integer r;
        begin
            seed = seed_in; flips = 0; tmr_masked = 0;
            @(negedge clk); rst = 1'b1; load_image;
            @(negedge clk);
            @(negedge clk); rst = 1'b0;
            cycles = 0;
            while (!(halted || trap) && cycles < tmo) begin
                @(negedge clk);
                cycles = cycles + 1;
                if (tmr_dis) tmr_masked = tmr_masked + 1;
                r = $random(seed);
                if (((r & 32'h7FFFFFFF) % 1000000000) < TOTAL_BITS * rate) begin
                    inject_random;
                    flips = flips + 1;
                end
            end
            #1;
            result   = dbg_data;
            repaired = fixes_mem + fixes_rf;
            if (trap)              cls = 2;
            else if (!halted)      cls = 3;
            else if (result == golden) cls = 0;
            else                   cls = 1;
        end
    endtask
endmodule
