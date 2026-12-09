# AXI4 Bus Controller & Verification Platform

**Project 01 of the Advanced VLSI Engineering Portfolio 2027**

A clean, interview-ready implementation and self-checking verification environment for **AMBA AXI4-Lite** (`axi4_lite_slave.v`) and a separately scoped **AMBA AXI4 Burst** extension (`axi4_full_slave.v`).

## Repository Structure

| Path | Description |
| :--- | :--- |
| `rtl/axi4_lite_slave.v` | Synthesizable 32-bit AXI4-Lite slave with independent `AW`/`W` capture, `WSTRB`, alignment checks, and `OKAY`/`SLVERR`/`DECERR` |
| `rtl/axi4_full_slave.v` | Separately scoped AXI4 burst slave (`FIXED`, `INCR`, `WRAP`, `BID`/`RID`, `WLAST`/`RLAST`) |
| `tb/axi4_lite_tb.sv` | Self-checking testbench (driver, monitor, reference model, scoreboard, 120 constrained-random txns, functional coverage) |
| `tb/axi4_full_tb.sv` | Self-checking burst testbench verifying `FIXED`, `INCR`, `WRAP`, `RLAST`, and `RREADY` stalls |
| `assertions/axi4_protocol_sva.sv` | Concurrent SystemVerilog Assertions (SVA) for `VALID`/`READY` stability and reset |
| `formal/axi4_lite_formal.sby` | SymbiYosys formal verification configuration and wrapper (`axi4_lite_formal.sv`) |
| `scripts/mutate_rtl.py` | Mutation testing script injecting 3 protocol/data bugs into temporary RTL copies |

## Running Simulation & Regression

```bash
iverilog -g2012 -Wall -o sim_lite.vvp rtl/axi4_lite_slave.v tb/axi4_lite_tb.sv && vvp sim_lite.vvp
iverilog -g2012 -Wall -o sim_full.vvp rtl/axi4_full_slave.v tb/axi4_full_tb.sv && vvp sim_full.vvp
python3 scripts/mutate_rtl.py
```

## License

MIT — see [LICENSE](LICENSE).
