"""Mutation testing runner for axi4_lite_slave.v."""

from __future__ import annotations

import shutil
import subprocess
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
RTL_PATH = ROOT / "rtl" / "axi4_lite_slave.v"
TB_PATH = ROOT / "tb" / "axi4_lite_tb.sv"

MUTATIONS: list[tuple[str, str, str]] = [
    (
        "M1_drop_wstrb_masking",
        "apply_wstrb[ 7: 0] = strb[0] ? new_val[ 7: 0] : old_val[ 7: 0];",
        "apply_wstrb[ 7: 0] = new_val[ 7: 0];",
    ),
    (
        "M2_ignore_unaligned_slverr",
        "end else if (wr_addr_eff[1:0] != 2'b00) begin\n                    s_axi_bresp <= RESP_SLVERR;",
        "end else if (wr_addr_eff[1:0] != 2'b00) begin\n                    s_axi_bresp <= RESP_OKAY;",
    ),
    (
        "M3_drop_bvalid_under_backpressure",
        "if (s_axi_bvalid && s_axi_bready) begin\n                s_axi_bvalid <= 1'b0;",
        "if (s_axi_bvalid) begin\n                s_axi_bvalid <= 1'b0;",
    ),
]


def main() -> int:
    if shutil.which("iverilog") is None or shutil.which("vvp") is None:
        print("iverilog/vvp not found on PATH; skipping mutation execution.")
        return 0

    orig_src = RTL_PATH.read_text(encoding="utf-8")
    killed = 0

    with tempfile.TemporaryDirectory() as tmp:
        tmp_dir = Path(tmp)
        for name, target, replacement in MUTATIONS:
            if target not in orig_src:
                print(f"ERROR: Mutation target not found for {name}")
                return 2
            mutated = orig_src.replace(target, replacement, 1)
            mut_rtl = tmp_dir / f"{name}.v"
            vvp_out = tmp_dir / f"{name}.vvp"
            mut_rtl.write_text(mutated, encoding="utf-8")

            comp = subprocess.run(
                ["iverilog", "-g2012", "-o", str(vvp_out), str(mut_rtl), str(TB_PATH)],
                capture_output=True,
                text=True,
            )
            if comp.returncode != 0:
                print(f"KILLED {name} (compile error)")
                killed += 1
                continue

            sim = subprocess.run(["vvp", str(vvp_out)], capture_output=True, text=True)
            if sim.returncode != 0 or "FAIL" in sim.stdout:
                print(f"KILLED {name} (detected by testbench)")
                killed += 1
            else:
                print(f"SURVIVED {name}!")

    print(f"Mutation Score: {killed}/{len(MUTATIONS)}")
    return 0 if killed == len(MUTATIONS) else 1


if __name__ == "__main__":
    raise SystemExit(main())
