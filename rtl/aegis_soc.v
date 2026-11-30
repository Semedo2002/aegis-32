// ============================================================================
// aegis_soc  --  AEGIS-32: a radiation-hardened-by-design flight computer.
//
// A small 32-bit load/store CPU plus 256 words of unified memory. Setting
// HARDEN=1 adds radiation hardening inside the RTL itself:
//
//   * Control state (PC, instruction register, phase, halt/trap flags):
//     self-correcting TMR.
//   * Register file (16 x 32): SECDED ECC with a background scrubber.
//   * Main memory (256 x 32): SECDED ECC with a background scrubber.
//   * Any Detected Uncorrectable Error raises TRAP and freezes the core, so it
//     stops safely instead of silently producing a wrong result. A
//     supervisor/watchdog then reboots it.
//
// HARDEN=0 builds the identical, unprotected machine as the baseline.
//
// ISA (32-bit):  [31:28] op | [27:24] rd | [23:20] rs | [19:16] rt | [15:0] imm
//   0 NOP            5 ROL  rd = rs rotl imm[4:0]   9 BNE  if rs!=rt pc=imm
//   1 ADDI rd=rs+imm 6 SRA  rd = rs >>> imm[4:0]    A BEQ  if rs==rt pc=imm
//   2 ADD  rd=rs+rt  7 LW   rd = M[rs+imm]          F HALT
//   3 SUB  rd=rs-rt  8 SW   M[rs+imm] = rt
//   4 XOR  rd=rs^rt
// Two cycles per instruction: FETCH, then EXECUTE (incl. memory and writeback).
// ============================================================================
`timescale 1ns/1ps
module aegis_soc #(
    parameter HARDEN = 1
)(
    input         clk,
    input         rst,
    input  [7:0]  dbg_addr,       // debug / telemetry read port
    output [31:0] dbg_data,
    output        halted,
    output        trap,           // fail-safe: uncorrectable error detected
    output [31:0] fixes_mem,      // errors repaired by memory scrubber
    output [31:0] fixes_rf,       // errors repaired by register-file scrubber
    output        tmr_disagree
);
    localparam OP_NOP=4'h0, OP_ADDI=4'h1, OP_ADD=4'h2, OP_SUB=4'h3, OP_XOR=4'h4,
               OP_ROL=4'h5, OP_SRA=4'h6, OP_LW=4'h7,  OP_SW=4'h8,  OP_BNE=4'h9,
               OP_BEQ=4'hA, OP_HALT=4'hF;

    // ---------------- control state (TMR) ----------------
    //  [7:0] pc | [39:8] ir | [40] phase | [41] halted | [42] trap
    wire [42:0] st;
    reg  [42:0] st_n;
    tmr_reg #(.W(43), .PROTECT(HARDEN)) u_ctrl (
        .clk(clk), .rst(rst), .d(st_n), .q(st), .disagree(tmr_disagree));

    wire [7:0]  pc    = st[7:0];
    wire [31:0] ir    = st[39:8];
    wire        phase = st[40];
    assign halted = st[41];
    assign trap   = st[42];

    wire [3:0]  op   = ir[31:28];
    wire [3:0]  rd   = ir[27:24];
    wire [3:0]  rs   = ir[23:20];
    wire [3:0]  rt   = ir[19:16];
    wire [15:0] imm  = ir[15:0];
    wire [31:0] simm = {{16{imm[15]}}, imm};
    wire [4:0]  sh   = imm[4:0];

    // ---------------- register file (ECC + scrub) ----------------
    wire [31:0] rs_v, rt_v;
    wire        rs_due, rt_due;
    reg         rf_we;
    reg  [31:0] rf_wd;
    ecc_array #(.AW(4), .PROTECT(HARDEN), .RESET_ZERO(1)) u_rf (
        .clk(clk), .rst(rst),
        .ra_addr(rs), .ra_data(rs_v), .ra_due(rs_due),
        .rb_addr(rt), .rb_data(rt_v), .rb_due(rt_due),
        .we(rf_we), .wa(rd), .wd(rf_wd),
        .scrub_fixes(fixes_rf), .scrub_due());

    // ---------------- unified memory (ECC + scrub) ----------------
    wire [31:0] ea    = rs_v + simm;
    wire [7:0]  maddr = phase ? ea[7:0] : pc;
    wire [31:0] m_data;
    wire        m_due;
    reg         m_we;
    ecc_array #(.AW(8), .PROTECT(HARDEN), .RESET_ZERO(0)) u_mem (
        .clk(clk), .rst(rst),
        .ra_addr(maddr), .ra_data(m_data), .ra_due(m_due),
        .rb_addr(dbg_addr), .rb_data(dbg_data), .rb_due(),
        .we(m_we), .wa(ea[7:0]), .wd(rt_v),
        .scrub_fixes(fixes_mem), .scrub_due());

    // ---------------- next-state logic ----------------
    always @* begin
        st_n  = st;
        rf_we = 1'b0;
        rf_wd = 32'd0;
        m_we  = 1'b0;
        if (!halted && !trap) begin
            if (!phase) begin                                   // FETCH
                if (m_due) st_n[42] = 1'b1;
                else begin
                    st_n[39:8] = m_data;
                    st_n[40]   = 1'b1;
                end
            end else begin                                      // EXECUTE
                st_n[40]  = 1'b0;
                st_n[7:0] = pc + 8'd1;
                if (rs_due || rt_due) st_n[42] = 1'b1;
                else case (op)
                    OP_ADDI: begin rf_we = 1'b1; rf_wd = rs_v + simm; end
                    OP_ADD:  begin rf_we = 1'b1; rf_wd = rs_v + rt_v; end
                    OP_SUB:  begin rf_we = 1'b1; rf_wd = rs_v - rt_v; end
                    OP_XOR:  begin rf_we = 1'b1; rf_wd = rs_v ^ rt_v; end
                    OP_ROL:  begin rf_we = 1'b1;
                                   rf_wd = (rs_v << sh) | (rs_v >> (6'd32 - {1'b0, sh})); end
                    OP_SRA:  begin rf_we = 1'b1; rf_wd = $signed(rs_v) >>> sh; end
                    OP_LW:   if (m_due) st_n[42] = 1'b1;
                             else begin rf_we = 1'b1; rf_wd = m_data; end
                    OP_SW:   m_we = 1'b1;
                    OP_BNE:  if (rs_v != rt_v) st_n[7:0] = imm[7:0];
                    OP_BEQ:  if (rs_v == rt_v) st_n[7:0] = imm[7:0];
                    OP_HALT: begin st_n[41] = 1'b1; st_n[7:0] = pc; end
                    default: ;                                  // NOP
                endcase
            end
        end
    end
endmodule
