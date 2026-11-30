// ============================================================================
// tb_seu_campaign  --  Accelerated radiation test, run like a beam test.
//
// Runs the baseline core (HARDEN=0) and the AEGIS hardened core (HARDEN=1)
// side by side over the same missions at increasing upset rates. Each run is
// classified as:
//   CORRECT  - finished with the right answer
//   SDC      - finished with a WRONG answer and no warning (silent data
//              corruption, the catastrophic case for guidance/navigation)
//   DETECTED - core trapped on an uncorrectable error (fail-safe, reboot)
//   HANG     - never finished (caught by a watchdog, mission time lost)
//
// Plusargs: +trials=N (default 100)
// Output:   console table and results/campaign.csv
// ============================================================================
`timescale 1ns/1ps
module tb_seu_campaign;
    reg clk = 1'b0;
    always #5 clk = ~clk;                      // 100 MHz

    seu_harness #(.HARDEN(0)) h0 (.clk(clk));
    seu_harness #(.HARDEN(1)) h1 (.clk(clk));

    localparam NRATES = 6;
    integer rates [0:NRATES-1];
    integer trials, ri, t, k, fd, tmo, gold_cycles;
    reg [31:0] golden;
    integer c0 [0:3];
    integer c1 [0:3];
    integer fl0, fl1, rep1;

    initial begin
        rates[0] = 2;   rates[1] = 10;  rates[2] = 40;
        rates[3] = 160; rates[4] = 640; rates[5] = 2560;
        if (!$value$plusargs("trials=%d", trials)) trials = 100;

        // ---- golden reference: fault-free run ----
        fork
            h0.run_trial(0, 1, 32'd0, 1000000);
            h1.run_trial(0, 1, 32'd0, 1000000);
        join
        if (!h0.halted || !h1.halted || h0.result !== h1.result) begin
            $display("FATAL: golden runs disagree (%h vs %h)", h0.result, h1.result);
            $finish;
        end
        golden      = h0.result;
        gold_cycles = h0.cycles;
        tmo         = 2 * gold_cycles + 200;
        $display("");
        $display("Golden signature = %h, mission length = %0d cycles", golden, gold_cycles);
        $display("Physical storage bits: baseline = %0d, AEGIS = %0d",
                 h0.TOTAL_BITS, h1.TOTAL_BITS);
        $display("Trials per rate = %0d", trials);
        $display("");
        $display(" rate     | avg upsets/run |        BASELINE (unprotected)       |          AEGIS-32 (hardened)        | AEGIS avg");
        $display(" 1e-9/b/c |  base   aegis  | OK    SDC   DET   HANG   success    | OK    SDC   DET   HANG   success    | repairs");
        $display("----------+----------------+-------------------------------------+-------------------------------------+---------");

        fd = $fopen("results/campaign.csv", "w");
        $fdisplay(fd, "rate_e9,trials,base_flips_avg,aegis_flips_avg,base_ok,base_sdc,base_det,base_hang,aegis_ok,aegis_sdc,aegis_det,aegis_hang,aegis_repairs_avg");

        for (ri = 0; ri < NRATES; ri = ri + 1) begin
            for (k = 0; k < 4; k = k + 1) begin c0[k] = 0; c1[k] = 0; end
            fl0 = 0; fl1 = 0; rep1 = 0;
            for (t = 0; t < trials; t = t + 1) begin
                fork
                    h0.run_trial(rates[ri], 1000 * ri + 2 * t + 11, golden, tmo);
                    h1.run_trial(rates[ri], 1000 * ri + 2 * t + 12, golden, tmo);
                join
                c0[h0.cls] = c0[h0.cls] + 1;
                c1[h1.cls] = c1[h1.cls] + 1;
                fl0  = fl0 + h0.flips;
                fl1  = fl1 + h1.flips;
                rep1 = rep1 + h1.repaired;
            end
            $display(" %6d   | %6.2f %6.2f  | %4d  %4d  %4d  %4d   %6.1f%%    | %4d  %4d  %4d  %4d   %6.1f%%    | %6.2f",
                     rates[ri], 1.0*fl0/trials, 1.0*fl1/trials,
                     c0[0], c0[1], c0[2], c0[3], 100.0*c0[0]/trials,
                     c1[0], c1[1], c1[2], c1[3], 100.0*c1[0]/trials,
                     1.0*rep1/trials);
            $fdisplay(fd, "%0d,%0d,%0.3f,%0.3f,%0d,%0d,%0d,%0d,%0d,%0d,%0d,%0d,%0.3f",
                      rates[ri], trials, 1.0*fl0/trials, 1.0*fl1/trials,
                      c0[0], c0[1], c0[2], c0[3], c1[0], c1[1], c1[2], c1[3],
                      1.0*rep1/trials);
        end
        $fclose(fd);
        $display("");
        $display("SDC = silent data corruption (wrong answer, no warning). DET = fail-safe trap.");
        $finish;
    end
endmodule
