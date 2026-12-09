#!/usr/bin/env python3
"""Render genuine VCD simulation waveforms to a GTKWave-style PNG."""

import os
import sys
from vcdvcd import VCDVCD
import matplotlib
matplotlib.use("Agg")
import matplotlib.pyplot as plt
from matplotlib.patches import Polygon


def to_hex(val_str):
    if not val_str:
        return "x"
    s = val_str.strip().lower()
    if "x" in s or "z" in s:
        return s.upper()
    try:
        return f"0x{int(s, 2):X}"
    except ValueError:
        return s


def get_ns_scale(vcd):
    ts = str(getattr(vcd, "timescale", "")).lower()
    if "ps" in ts:
        return 1e-3
    if "fs" in ts:
        return 1e-6
    return 1.0


def get_clk_period(clk_tv, scale):
    rises = [t * scale for t, v in clk_tv if v == "1"]
    if len(rises) >= 2:
        return rises[1] - rises[0]
    return 10.0


def render_vcd(vcd_path, out_path, title, signals, t_start=None, t_end=None):
    vcd = VCDVCD(vcd_path)
    scale = get_ns_scale(vcd)

    resolved = []
    for label, path_candidates, is_bus in signals:
        sig_obj = None
        for cand in path_candidates:
            if cand in vcd.references_to_ids:
                sig_obj = vcd[cand]
                break
        if sig_obj is None:
            for ref in vcd.references_to_ids:
                if ref.endswith(path_candidates[0].split(".")[-1]):
                    sig_obj = vcd[ref]
                    break
        if sig_obj is None:
            raise KeyError(f"Signal not found in VCD: {path_candidates}")
        resolved.append((label, sig_obj, is_bus))

    clk_period = get_clk_period(resolved[0][1].tv, scale)

    if t_start is None or t_end is None:
        awv = resolved[2][1].tv
        t0 = next((t * scale for t, v in awv if v == "1"), 3 * clk_period)
        t_start = max(0.0, t0 - 2.0 * clk_period)
        t_end = t_start + 14.0 * clk_period

    n = len(resolved)
    fig_h = max(4.5, 0.55 * n + 1.4)
    fig, ax = plt.subplots(figsize=(14, fig_h), dpi=200)
    fig.patch.set_facecolor("#0d1117")
    ax.set_facecolor("#0d1117")

    for idx, (label, sig_obj, is_bus) in enumerate(resolved):
        y_base = n - 1 - idx
        if idx % 2 == 1:
            ax.axhspan(y_base - 0.15, y_base + 0.85, color="#161b22", zorder=0)

        tv = sig_obj.tv
        last_val = "0"
        pts = []
        for t_raw, val in tv:
            t = t_raw * scale
            if t <= t_start:
                last_val = val
            elif t < t_end:
                pts.append((t, val))
            else:
                break

        intervals = []
        cur_t = t_start
        cur_v = last_val
        for t, val in pts:
            if t > cur_t:
                intervals.append((cur_t, t, cur_v))
            cur_t = t
            cur_v = val
        if cur_t < t_end:
            intervals.append((cur_t, t_end, cur_v))

        if not is_bus:
            xs, ys = [], []
            for t0, t1, val in intervals:
                y = y_base + (0.65 if val == "1" else 0.05)
                xs.extend([t0, t1])
                ys.extend([y, y])
            color = "#58a6ff" if "clk" in label else ("#f0883e" if "rst" in label or "aresetn" in label else "#3fb950")
            ax.plot(xs, ys, color=color, linewidth=1.4, zorder=2)
            ax.fill_between(xs, y_base + 0.05, ys, color=color, alpha=0.12, zorder=1)
        else:
            slope = max(0.05, (t_end - t_start) * 0.005)
            for t0, t1, val in intervals:
                w = t1 - t0
                s = min(slope, w * 0.25)
                y_lo, y_hi, y_mid = y_base + 0.08, y_base + 0.62, y_base + 0.35
                poly_pts = [
                    (t0, y_mid),
                    (t0 + s, y_hi),
                    (t1 - s, y_hi),
                    (t1, y_mid),
                    (t1 - s, y_lo),
                    (t0 + s, y_lo),
                ]
                ax.add_patch(Polygon(poly_pts, closed=True, facecolor="#1f2937", edgecolor="#79c0ff", linewidth=1.1, zorder=2))
                if w >= (t_end - t_start) * 0.045:
                    ax.text(
                        (t0 + t1) / 2.0,
                        y_mid,
                        to_hex(val),
                        color="#e6edf3",
                        fontsize=7.2,
                        fontfamily="monospace",
                        ha="center",
                        va="center",
                        zorder=3,
                    )

    ax.set_xlim(t_start, t_end)
    ax.set_ylim(-0.3, n + 0.05)
    ax.set_yticks([n - 1 - i + 0.35 for i in range(n)])
    ax.set_yticklabels([lbl for lbl, _, _ in resolved], color="#e6edf3", fontsize=9, fontfamily="monospace")
    ax.tick_params(axis="x", colors="#8b949e", labelsize=8.5)
    ax.tick_params(axis="y", length=0)
    ax.set_xlabel("Simulation Time (ns)", color="#8b949e", fontsize=9.5, labelpad=6)
    ax.grid(axis="x", color="#30363d", linestyle="--", linewidth=0.6, alpha=0.7)
    for spine in ["top", "right", "left"]:
        ax.spines[spine].set_visible(False)
    ax.spines["bottom"].set_color("#30363d")

    ax.set_title(title, color="#f0f6fc", fontsize=11.5, fontweight="bold", pad=12, loc="left")
    os.makedirs(os.path.dirname(out_path), exist_ok=True)
    plt.tight_layout()
    plt.savefig(out_path, dpi=200, facecolor=fig.get_facecolor())
    plt.close(fig)
    print(f"Saved waveform to {out_path} (window {t_start:.1f}..{t_end:.1f} ns, clk_period={clk_period:.1f} ns)")


if __name__ == "__main__":
    vcd_file = sys.argv[1] if len(sys.argv) > 1 else "axi4_lite_tb.vcd"
    out_file = sys.argv[2] if len(sys.argv) > 2 else "docs/waveforms/axi4_write_transaction.png"
    signals = [
        ("aclk", ["axi4_lite_tb.aclk"], False),
        ("aresetn", ["axi4_lite_tb.aresetn"], False),
        ("awvalid", ["axi4_lite_tb.awvalid"], False),
        ("awready", ["axi4_lite_tb.awready"], False),
        ("awaddr[7:0]", ["axi4_lite_tb.awaddr[7:0]", "axi4_lite_tb.awaddr"], True),
        ("wvalid", ["axi4_lite_tb.wvalid"], False),
        ("wready", ["axi4_lite_tb.wready"], False),
        ("wdata[31:0]", ["axi4_lite_tb.wdata[31:0]", "axi4_lite_tb.wdata"], True),
        ("wstrb[3:0]", ["axi4_lite_tb.wstrb[3:0]", "axi4_lite_tb.wstrb"], True),
        ("bvalid", ["axi4_lite_tb.bvalid"], False),
        ("bready", ["axi4_lite_tb.bready"], False),
        ("bresp[1:0]", ["axi4_lite_tb.bresp[1:0]", "axi4_lite_tb.bresp"], True),
        ("arvalid", ["axi4_lite_tb.arvalid"], False),
        ("arready", ["axi4_lite_tb.arready"], False),
        ("araddr[7:0]", ["axi4_lite_tb.araddr[7:0]", "axi4_lite_tb.araddr"], True),
        ("rvalid", ["axi4_lite_tb.rvalid"], False),
        ("rready", ["axi4_lite_tb.rready"], False),
        ("rdata[31:0]", ["axi4_lite_tb.rdata[31:0]", "axi4_lite_tb.rdata"], True),
    ]
    render_vcd(
        vcd_file,
        out_file,
        "AXI4-Lite Slave Verification — Write & Read Handshake Transactions (Icarus Verilog)",
        signals,
    )
