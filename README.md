# AXI4 Bus Controller & Verification Platform

## 1. Project Overview
A synthesizable **AMBA AXI4-Lite** slave peripheral (`axi4_lite_slave.v`) paired with a separately scoped **AMBA AXI4-Full** burst slave extension (`axi4_full_slave.v`) and a self-checking SystemVerilog verification platform.

## 2. Problem Statement
AXI4 slaves must handle five independent channels (`AW`, `W`, `B`, `AR`, `R`), arbitrary `AW`/`W` arrival ordering, downstream `BREADY`/`RREADY` backpressure, byte-strobe masking (`WSTRB`), and address/alignment error reporting without deadlocking or corrupting payloads.

## 3. Architecture
- **`axi4_lite_slave.v`:** Captures `AW` and `W` independently using `aw_captured` and `w_captured` flags, executes register writes (`0x00` `REG_CTRL`, `0x08` `REG_DATA0`, `0x0C` `REG_DATA1`; `0x04` `REG_STATUS` read-only) once both are present, and runs the `AR`→`R` read path concurrently.
- **`axi4_full_slave.v`:** Implements separate Write (`W_IDLE`→`W_DATA`→`W_RESP`) and Read (`R_IDLE`→`R_DATA`) FSMs supporting `FIXED`, `INCR`, and `WRAP` bursts, `BID`/`RID` reflection, `WLAST`/`RLAST` framing, and a 64-word memory array.

## 4. Block Diagram

```mermaid
flowchart LR
    DRV["SV Driver & Constrained-Random"] -->|"AW / W / AR"| LITE["axi4_lite_slave.v (4x32-bit Regs)"]
    DRV -->|"AXI4 Bursts (FIXED/INCR/WRAP)"| FULL["axi4_full_slave.v (64-Word Mem)"]
    LITE -->|"B / R Channels"| MON["Passive Protocol Monitor & Scoreboard"]
    FULL -->|"B / R Channels"| MON
```

## 5. RTL Module Descriptions
- `rtl/axi4_lite_slave.v` — 32-bit AXI4-Lite slave (`ADDR_WIDTH=8`, `DATA_WIDTH=32`).
- `rtl/axi4_full_slave.v` — Scoped AXI4 burst slave (`ADDR_WIDTH=10`, `DATA_WIDTH=32`, `ID_WIDTH=4`, `MEM_WORDS=64`).

## 6. Design Methodology
- Synchronous active-low reset (`aresetn`), independent read/write datapaths, strict `VALID` stability until `READY`, and Verilator `-Wall` clean RTL.

## 7. Verification Methodology
- Transaction-level driver, passive `VALID`-stability monitor, golden reference register/memory models, self-checking scoreboards (`$fatal(1)` on mismatch), constrained-random stimulus, functional coverage counters, concurrent SVA (`assertions/axi4_protocol_sva.sv`), SymbiYosys formal wrapper (`formal/`), and RTL mutation testing (`scripts/mutate_rtl.py`).

## 8. Test Scenarios
- **AXI4-Lite (`tb/axi4_lite_tb.sv`):** `AW`-first, `W`-first, simultaneous `AW+W`, `WSTRB` partial writes, simultaneous R/W, `BREADY`/`RREADY` stalls, `SLVERR` (unaligned / RO write), `DECERR` (out-of-range), mid-transaction reset, and 120 constrained-random transactions.
- **AXI4-Full (`tb/axi4_full_tb.sv`):** `INCR`, `FIXED`, and `WRAP` bursts, `RREADY` backpressure, `BID`/`RID` & `RLAST` checks, plus `SLVERR` (unaligned burst) and `DECERR` (out-of-range burst) error tests.
- **Mutation Testing (`scripts/mutate_rtl.py`):** Injects 3 faults into temporary RTL copies (`M1_drop_wstrb_masking`, `M2_ignore_unaligned_slverr`, `M3_drop_bvalid_under_backpressure`).

## 9. Simulation Instructions

```bash
verilator --lint-only -Wall rtl/axi4_lite_slave.v
verilator --lint-only -Wall rtl/axi4_full_slave.v
iverilog -g2012 -Wall -o sim_lite.vvp rtl/axi4_lite_slave.v tb/axi4_lite_tb.sv && vvp sim_lite.vvp
iverilog -g2012 -Wall -o sim_full.vvp rtl/axi4_full_slave.v tb/axi4_full_tb.sv && vvp sim_full.vvp
python3 scripts/mutate_rtl.py
```

## 10. Actual Results
- **Verilator Lint:** 0 warnings/errors on both RTL modules.
- **AXI4-Lite Simulation:** `133` transactions (`AW_FIRST=23`, `W_FIRST=18`, `SIMUL_AW_W=38`, `Partial_STRB=71`, `B_STALL=17`, `R_STALL=15`, `SIMUL_RW=1`, `OKAY=86`, `SLVERR=31`, `DECERR=16`) — `ALL AXI4-LITE TESTS PASSED`.
- **AXI4-Full Simulation:** `ALL AXI4-FULL BURST TESTS PASSED`.
- **Mutation Testing:** `Mutation Score: 3/3` killed.

## Simulation Waveforms

![AXI4-Lite Write and Read Handshake Waveform](docs/waveforms/axi4_write_transaction.png)

*Captured from genuine Icarus Verilog simulation (`axi4_lite_tb.vcd`, `40.0–180.0 ns` window):*
- **Write Transaction (`60–70 ns`):** Simultaneous `awvalid`/`awready` (`awaddr = 0x0`) and `wvalid`/`wready` (`wdata = 0x12345678`, `wstrb = 0xF`) handshakes followed by `bvalid`/`bready` with `bresp = 0x0` (`OKAY`).
- **Read Transaction with Backpressure (`80–115 ns`):** `arvalid`/`arready` (`araddr = 0x0`) asserts `rvalid` with `rdata = 0x12345678`, held stable while `rready` is low (`80–110 ns`) before completing.
- **Partial-Strobe Write (`120–145 ns`):** Write to `awaddr = 0x8` with `wdata = 0xAABBCCDD` and `wstrb = 0x3`, completing with `bresp = 0x0`.


## 11. Known Limitations
- `axi4_full_slave` supports 1 outstanding transaction per channel (`AxSIZE = 3'b010` 4-byte word only) and does not implement `AxLOCK`, `AxCACHE`, or out-of-order ID interleaving. Full UVM is not claimed because Icarus Verilog does not support UVM.

## 12. Future Improvements
- Add multi-outstanding ID interleaving and narrow-transfer (`AxSIZE < 3'b010`) support.

## 13. Tools and Versions
- **Verilator:** `5.032`
- **Icarus Verilog:** `-g2012 -Wall` (Ubuntu CI)
- **Python:** `3.x` (`scripts/mutate_rtl.py`)

## 14. License
MIT — see [LICENSE](LICENSE).
