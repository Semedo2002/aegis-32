# AEGIS-32: radiation hardening written into the RTL

> Make cheap commercial silicon trustworthy in space by building radiation
> tolerance into the Verilog, not into a special chip process.

## The problem: space computers are about 25 years behind

The flight computer on NASA's Perseverance rover and on many flagship spacecraft
is the **RAD750**, a PowerPC design from 1998. It runs at about 200 MHz and
costs on the order of **$200,000 per board**. A phone has thousands of times
more compute.

The cause is radiation. In orbit and in deep space, heavy ions and protons
hit transistors and flip stored bits. These are **single-event upsets (SEUs)**.
A flipped bit in a program counter, register or memory word can crash the
computer. Worse, it can let the computer keep running and **silently produce a
wrong answer** (silent data corruption, SDC). In guidance, navigation or
attitude control, a wrong answer with no warning is the worst outcome.

The traditional fix is **radiation-hardened processes**: special fabs, tiny
volumes, decade-long qualification and enormous prices. That fix is why space
compute stagnates. It also limits autonomy, on-board AI, optical comms
processing and the economics of mega-constellations.

## The alternative: radiation-hardening-by-design (RHBD) in RTL

If the reliability comes from the **logic itself**, any FPGA or commercial ASIC
process can fly. The protection travels with the Verilog. AEGIS-32 is a
complete, small, testable demonstration of that idea:

| Storage | Protection | Effect |
|---|---|---|
| Control state (PC, IR, phase, halt and trap flags) | **Self-correcting TMR**: 3 copies, a bitwise majority voter, and all copies reloaded from the voted value every cycle | An upset in one copy is outvoted at once and erased on the next clock |
| Register file, 16×32 | **SECDED Hamming(39,32)** and a **background scrubber** | 1-bit errors are corrected on every read and repaired in storage |
| Main memory, 256×32 | **SECDED Hamming(39,32)** and a **background scrubber** | Repairs are written back before a second hit can make the error uncorrectable |
| Any uncorrectable (2-bit) error | **Fail-safe trap** | The core freezes and says so, instead of lying |

One parameter (`HARDEN`) builds the same CPU either hardened or unprotected,
so the comparison is like for like.

```
                 +--------------------- aegis_soc (HARDEN=1) ---------------------+
                 |  +-------------+    voted     +--------------------------+     |
                 |  | tmr_reg x3  |------------->|  decode / execute logic  |     |
                 |  | PC IR phase |<-------------|  (2 cycles / instr)      |     |
                 |  +-------------+   next state +--------------------------+     |
                 |                                   |  ^        |  ^             |
                 |                         rs,rt,rd  v  | data   v  | data        |
                 |  +---------------------------+  +--------------------------+   |
 trap ---------- |  | ecc_array 16x39 (regfile) |  | ecc_array 256x39 (memory)|   |
 (DUE)           |  | SECDED + scrubber         |  | SECDED + scrubber        |   |
                 |  +---------------------------+  +--------------------------+   |
                 +----------------------------------------------------------------+
```

## The evidence: an accelerated radiation campaign

`tb/tb_seu_campaign.v` works like a beam test. The baseline core and the
hardened core run the same mission side by side: a fixed-point sensor-fusion
low-pass filter over 64 samples, 8 passes, with a rolling state signature,
about 8,300 cycles. Bit flips are injected at random.

**The test is fair.** Every physical storage bit, including ECC check bits and
all three TMR copies, has the same chance of being hit each cycle. The
hardened design has 23% more bits (10,737 vs 8,747), so it takes more hits,
as it would in a real particle flux.

Results (200 missions per rate, `results/campaign.csv`):

| Upset rate (×1e-9 per bit per cycle) | Baseline OK / SDC / DET / HANG | **Baseline success** | AEGIS OK / SDC / DET / HANG | **AEGIS success** | AEGIS repairs per run |
|---:|:---:|---:|:---:|---:|---:|
| 2    | 192 / 7 / 0 / 1     | 96.0% | 200 / 0 / 0 / 0   | **100.0%** | 0.25 |
| 10   | 151 / 46 / 0 / 3    | 75.5% | 200 / 0 / 0 / 0   | **100.0%** | 1.16 |
| 40   | 76 / 102 / 0 / 22   | 38.0% | 200 / 0 / 0 / 0   | **100.0%** | 4.77 |
| 160  | 7 / 132 / 0 / 61    | 3.5%  | 200 / 0 / 0 / 0   | **100.0%** | 19.3 |
| 640  | 0 / 78 / 3 / 119    | 0.0%  | 186 / 0 / 14 / 0  | **93.0%**  | 72.9 |
| 2560 | 0 / 107 / 6 / 87    | 0.0%  | 44 / 2 / 154 / 0  | 22.0%      | 159  |

At rate 160 the hardened core absorbs and repairs about 20 upsets per mission
and still gets 200 of 200 right. The baseline gets 7 of 200 right.

The few baseline "DET" results are upsets that happened to flip the trap flag
itself. At the higher rates the baseline averages more upsets per run because
its hung runs keep going until the timeout.

* **OK**: correct answer. **SDC**: wrong answer with no warning.
  **DET**: fail-safe trap. **HANG**: never finished, so a watchdog is needed.
* The rates are hugely accelerated so that statistics build up within one
  mission. The lowest rates already give the unprotected core a few upsets
  per run. For scale, real low-Earth-orbit SRAM sees roughly 1e-7 upsets per
  bit per **day**.

The pattern that matters is how the hardened core fails.

* **Zero silent corruptions in 1,000 missions** at rates 2 to 640. That is up
  to 320 times the flux at which the baseline already gives wrong answers.
* When the flux grows past what scrubbing can keep up with, it mostly
  **fails safe**: it traps and reports the problem instead of returning a
  wrong answer.
* At the extreme rate 2560, 2 of 200 missions still ended in SDC. Three or
  more upsets landed in one word between scrub passes, which is more than
  SECDED can handle. Interleaving and faster scrubbing would push that limit
  further out.

The SECDED codec is also proved exhaustively on 2,000 words: all 78,000
single-bit patterns are corrected and all 1,482,000 double-bit patterns are
detected (`results/secded.log`).

## Files

| File | Purpose |
|---|---|
| [rtl/secded32.vh](rtl/secded32.vh) | Hamming(39,32) SECDED encoder and decoder, built from parallel XOR trees |
| [rtl/ecc_array.v](rtl/ecc_array.v) | Self-healing storage array: ECC, 2 corrected read ports, background scrubber |
| [rtl/tmr_reg.v](rtl/tmr_reg.v) | Self-correcting TMR register, protected from synthesis merging |
| [rtl/aegis_soc.v](rtl/aegis_soc.v) | AEGIS-32 CPU, memory and fail-safe trap. `HARDEN=0/1` |
| [tb/tb_secded.v](tb/tb_secded.v) | Exhaustive codec proof |
| [tb/seu_harness.v](tb/seu_harness.v) | Radiation emulator, assembler and mission workload |
| [tb/tb_seu_campaign.v](tb/tb_seu_campaign.v) | Accelerated test campaign and CSV report |
| [run.sh](run.sh) | Builds and runs everything |

## Run it

You need [Icarus Verilog](https://steveicarus.github.io/iverilog/) 11 or later.

```bash
./run.sh                 # 100 missions per rate
TRIALS=300 ./run.sh      # more statistics
```

Without root on Ubuntu or WSL:
`apt-get download iverilog && dpkg -x iverilog_*.deb ~/eda/root`, then
`IVL_ROOT=~/eda/root ./run.sh`.

## Honest limitations and roadmap

TMR, EDAC and scrubbing are proven techniques. LEON3-FT and NASA's HPSC
efforts use them. The contribution here is an open, self-contained design
with a measurable, like-for-like proof, not a new law of physics.

What this does not yet cover:

* **Single-event transients in combinational logic and in the voter itself.**
  The next steps are triplicated voters (full "TMR with voter triplication")
  and temporal or clock-skewed sampling.
* **Multi-bit upsets** from one particle hitting neighbouring cells. These
  call for bit interleaving across words in the physical layout.
* **FPGA configuration-memory upsets.** On SRAM FPGAs, pair this design with
  configuration scrubbing (for example Xilinx SEM IP).
* **Recovery after a trap.** A supervisor should reload a golden image from
  protected non-volatile memory and resume from a checkpoint.
* **Real hardware validation.** The RTL is synthesizable and uses
  keep/dont_touch on the TMR copies, but it has not been run through a vendor
  flow or a proton or heavy-ion beam.
* **Scale-up.** Apply the same `ecc_array` and `tmr_reg` primitives to a
  RISC-V core (pipeline registers, CSRs, caches). That is how this becomes a
  practical "hardened COTS" flight computer.
