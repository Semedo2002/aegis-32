// ============================================================================
// secded32.vh  --  Hamming(39,32) SECDED code (Single-Error-Correct,
//                  Double-Error-Detect). Included inside modules.
//
// Codeword layout (39 bits):
//   bit 0                     : overall parity (total parity is even)
//   bits 1,2,4,8,16,32        : Hamming check bits
//   bits 3,5-7,9-15,17-31,33-38 : data bits d[0]..d[31], in order
//
// Each syndrome bit is one XOR tree over a fixed mask: about 4 LUT levels
// in an FPGA, with no loops in hardware.
//
// Decode result: {due, ce, data[31:0]}
//   ce  = a single-bit error was found and corrected
//   due = Detected Uncorrectable Error (2-bit error) -> caller must fail safe
// ============================================================================

localparam [38:0] SECDED_M0 = 39'h2AAAAAAAAA;   // positions with bit0 set
localparam [38:0] SECDED_M1 = 39'h4CCCCCCCCC;
localparam [38:0] SECDED_M2 = 39'h70F0F0F0F0;
localparam [38:0] SECDED_M3 = 39'h00FF00FF00;
localparam [38:0] SECDED_M4 = 39'h00FFFF0000;
localparam [38:0] SECDED_M5 = 39'h7F00000000;

function [38:0] secded_enc;
    input [31:0] d;
    reg   [38:0] c;
    begin
        // scatter data into non-power-of-two positions
        c = {d[31:26], 1'b0, d[25:11], 1'b0, d[10:4], 1'b0, d[3:1], 1'b0, d[0], 2'b00, 1'b0};
        // check bit at position 2^i = parity of the data covered by mask i
        c[1]  = ^(c & SECDED_M0);
        c[2]  = ^(c & SECDED_M1);
        c[4]  = ^(c & SECDED_M2);
        c[8]  = ^(c & SECDED_M3);
        c[16] = ^(c & SECDED_M4);
        c[32] = ^(c & SECDED_M5);
        c[0]  = ^c[38:1];
        secded_enc = c;
    end
endfunction

function [33:0] secded_dec;
    input [38:0] c;
    reg   [38:0] f;
    reg   [5:0]  s;
    reg          p, ce, due;
    begin
        s = { ^(c & SECDED_M5), ^(c & SECDED_M4), ^(c & SECDED_M3),
              ^(c & SECDED_M2), ^(c & SECDED_M1), ^(c & SECDED_M0) };
        p   = ^c;
        f   = c;
        ce  = 1'b0;
        due = 1'b0;
        if (p) begin
            // odd number of flips: assume one and locate it by syndrome
            if (s < 6'd39) begin
                f  = c ^ (39'd1 << s);
                ce = 1'b1;
            end else
                due = 1'b1;              // syndrome points outside the word
        end else if (s != 6'd0)
            due = 1'b1;                  // even flips, nonzero syndrome: 2-bit
        secded_dec = {due, ce, f[38:33], f[31:17], f[15:9], f[7:5], f[3]};
    end
endfunction
