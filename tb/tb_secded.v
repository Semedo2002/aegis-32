// Exhaustive SECDED check: for many data words, every 1-bit error must be
// corrected and every 2-bit error must be flagged as uncorrectable.
`timescale 1ns/1ps
module tb_secded;
`include "secded32.vh"
    integer w, i, j, errors, singles, doubles, seed;
    reg [31:0] d;
    reg [38:0] c, e;
    reg [33:0] r;
    initial begin
        errors = 0; singles = 0; doubles = 0; seed = 7;
        for (w = 0; w < 2000; w = w + 1) begin
            d = (w < 4) ? (w == 0 ? 32'h0 : w == 1 ? 32'hFFFFFFFF :
                           w == 2 ? 32'hAAAAAAAA : 32'h55555555) : $random(seed);
            c = secded_enc(d);
            r = secded_dec(c);
            if (r !== {2'b00, d}) begin errors = errors + 1;
                $display("FAIL clean  d=%h r=%h", d, r); end
            for (i = 0; i < 39; i = i + 1) begin
                e = c; e[i] = ~e[i];
                r = secded_dec(e); singles = singles + 1;
                if (r !== {2'b01, d}) begin errors = errors + 1;
                    $display("FAIL single d=%h bit=%0d r=%h", d, i, r); end
                for (j = i + 1; j < 39; j = j + 1) begin
                    e = c; e[i] = ~e[i]; e[j] = ~e[j];
                    r = secded_dec(e); doubles = doubles + 1;
                    if (r[33] !== 1'b1) begin errors = errors + 1;
                        $display("FAIL double d=%h bits=%0d,%0d", d, i, j); end
                end
            end
        end
        $display("SECDED: %0d single-bit and %0d double-bit error patterns tested, %0d failures",
                 singles, doubles, errors);
        if (errors == 0) $display("SECDED PASS"); else $display("SECDED FAIL");
        $finish;
    end
endmodule
