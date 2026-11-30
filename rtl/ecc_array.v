// ============================================================================
// ecc_array  --  Self-healing storage array.
//
//  * Every word is stored as a 39-bit SECDED codeword (PROTECT=1).
//  * Two asynchronous read ports deliver corrected data on the fly and flag
//    uncorrectable (double-bit) errors.
//  * A background scrubber walks the array one word per clock. Whenever it
//    finds a correctable error it writes the repaired codeword back, so
//    single upsets cannot pile up into uncorrectable double upsets.
//    The functional write port always wins; a blocked repair is retried on
//    the next cycle.
//
//  PROTECT=0 builds the same array as plain 32-bit storage (the baseline).
// ============================================================================
`timescale 1ns/1ps
module ecc_array #(
    parameter AW         = 8,
    parameter PROTECT    = 1,
    parameter RESET_ZERO = 0          // clear contents on reset (register file)
)(
    input              clk,
    input              rst,
    // read port A
    input  [AW-1:0]    ra_addr,
    output [31:0]      ra_data,
    output             ra_due,
    // read port B
    input  [AW-1:0]    rb_addr,
    output [31:0]      rb_data,
    output             rb_due,
    // write port
    input              we,
    input  [AW-1:0]    wa,
    input  [31:0]      wd,
    // telemetry
    output reg [31:0]  scrub_fixes,
    output reg [31:0]  scrub_due
);
`include "secded32.vh"

    localparam CW = PROTECT ? 39 : 32;
    localparam N  = 1 << AW;

    (* ram_style = "distributed" *)
    reg [CW-1:0] mem [0:N-1];

    function [CW-1:0] pack;
        input [31:0] d;
        begin
            if (PROTECT) pack = secded_enc(d);
            else         pack = d;
        end
    endfunction

    function [33:0] unpack;
        input [CW-1:0] c;
        begin
            if (PROTECT) unpack = secded_dec(c);
            else         unpack = {2'b00, c[31:0]};
        end
    endfunction

    // ---------------- read ports ----------------
    wire [33:0] ua = unpack(mem[ra_addr]);
    wire [33:0] ub = unpack(mem[rb_addr]);
    assign ra_data = ua[31:0];
    assign ra_due  = ua[33];
    assign rb_data = ub[31:0];
    assign rb_due  = ub[33];

    // ---------------- scrubber + write ----------------
    reg  [AW-1:0] sa;
    wire [33:0]   us = unpack(mem[sa]);
    integer i;

    always @(posedge clk) begin
        if (rst) begin
            sa          <= {AW{1'b0}};
            scrub_fixes <= 32'd0;
            scrub_due   <= 32'd0;
            if (RESET_ZERO)
                for (i = 0; i < N; i = i + 1) mem[i] <= pack(32'd0);
        end else begin
            if (we)
                mem[wa] <= pack(wd);

            if (PROTECT && us[32]) begin
                if (!we) begin                     // port free: repair now
                    mem[sa]     <= pack(us[31:0]);
                    scrub_fixes <= scrub_fixes + 1;
                    sa          <= sa + 1'b1;
                end                                // else hold & retry
            end else begin
                if (PROTECT && us[33]) scrub_due <= scrub_due + 1;
                sa <= sa + 1'b1;
            end
        end
    end

    // ---------------- simulation-only access (fault injection / loading) ----
    // synthesis translate_off
    task inject;                 // flip one physical storage bit
        input integer a;
        input integer b;
        reg [CW-1:0] t;
        begin
            t    = mem[a];
            t[b] = ~t[b];
            mem[a] = t;
        end
    endtask

    task load;
        input integer a;
        input [31:0]  d;
        begin
            mem[a] = pack(d);
        end
    endtask
    // synthesis translate_on
endmodule
