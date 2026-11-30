// ============================================================================
// tmr_reg  --  Self-correcting Triple Modular Redundancy register.
//
// Three physical copies are written every cycle with the *same* next value,
// which is computed from the *voted* output. An upset in any single copy is
// outvoted immediately and overwritten on the next clock edge, so errors
// never persist longer than one cycle.
//
// The keep / dont_touch attributes stop synthesis from merging the copies.
// PROTECT=0 builds a single plain register (the baseline).
// ============================================================================
`timescale 1ns/1ps
module tmr_reg #(
    parameter W       = 8,
    parameter PROTECT = 1
)(
    input              clk,
    input              rst,
    input  [W-1:0]     d,
    output [W-1:0]     q,
    output             disagree     // telemetry: copies currently differ
);
    (* keep = "true", dont_touch = "true", syn_preserve = 1 *) reg [W-1:0] r0;
    (* keep = "true", dont_touch = "true", syn_preserve = 1 *) reg [W-1:0] r1;
    (* keep = "true", dont_touch = "true", syn_preserve = 1 *) reg [W-1:0] r2;

    generate
        if (PROTECT) begin : g_tmr
            assign q        = (r0 & r1) | (r0 & r2) | (r1 & r2);   // bitwise majority
            assign disagree = (r0 != r1) | (r1 != r2);
        end else begin : g_plain
            assign q        = r0;
            assign disagree = 1'b0;
        end
    endgenerate

    always @(posedge clk) begin
        if (rst) begin
            r0 <= {W{1'b0}};
            r1 <= {W{1'b0}};
            r2 <= {W{1'b0}};
        end else begin
            r0 <= d;
            r1 <= d;
            r2 <= d;
        end
    end

    // synthesis translate_off
    task inject;                 // flip bit b of physical copy c
        input integer c;
        input integer b;
        begin
            case (c)
                0: r0[b] = ~r0[b];
                1: r1[b] = ~r1[b];
                default: r2[b] = ~r2[b];
            endcase
        end
    endtask
    // synthesis translate_on
endmodule
