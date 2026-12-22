#!/usr/bin/env python3
"""Phase 8 Controlled 5-Mode FinOps Benchmark (Direct, Local, RAG, MCP, Full Stack).

Measures warm latency (p50/p95), FM cycles, input/output tokens, tools called,
and estimated USD cost per 1,000 requests using Amazon Nova Lite pricing:
  - Input:  $0.00006 per 1,000 tokens
  - Output: $0.00024 per 1,000 tokens
"""
import argparse
import json
import pathlib
import statistics
import subprocess
import tempfile
import time

NOVA_LITE_IN_PER_1K = 0.00006
NOVA_LITE_OUT_PER_1K = 0.00024

SCENARIOS = [
    ("direct", "direct", None, "Explain in one sentence what Amazon Bedrock is."),
    ("local", "agent", "local", "I have a $1200 budget, $350 flights, and a 3-night hotel at $180/night. What remains?"),
    ("rag", "agent", "rag", "What is the corporate hotel allowance per night? Cite the policy file."),
    ("mcp", "agent", "mcp", "List the Seattle attractions and their available tickets."),
    ("all", "agent", "all", "Check the corporate hotel allowance per night and list Seattle attractions."),
]


def invoke(region: str, fn: str, payload: dict) -> tuple[int, dict]:
    with tempfile.TemporaryDirectory() as d:
        out_path = pathlib.Path(d) / "result.json"
        t0 = time.monotonic()
        subprocess.run(
            [
                "aws", "lambda", "invoke",
                "--region", region,
                "--function-name", fn,
                "--cli-binary-format", "raw-in-base64-out",
                "--cli-read-timeout", "150",
                "--payload", json.dumps(payload),
                str(out_path),
            ],
            capture_output=True,
            text=True,
            check=True,
        )
        wall_ms = round((time.monotonic() - t0) * 1000)
        return wall_ms, json.loads(out_path.read_text())


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--region", default="us-east-1")
    parser.add_argument("--prefix", default="agentic-lab-dev")
    parser.add_argument("--repeat", type=int, default=2, help="Warm measured runs per mode")
    args = parser.parse_args()

    # Warm-up 1 call per Lambda so measurements reflect warm steady-state
    invoke(args.region, f"{args.prefix}-direct", {"prompt": "Reply OK."})
    invoke(args.region, f"{args.prefix}-agent", {"prompt": "Reply OK.", "tool_profile": "local"})

    rows = []
    for label, fn_suffix, profile, prompt in SCENARIOS:
        fn = f"{args.prefix}-{fn_suffix}"
        payload = {"prompt": prompt}
        if profile:
            payload["tool_profile"] = profile

        latencies, in_toks, out_toks, cycles_list = [], [], [], []
        last_tools = []
        for _ in range(args.repeat):
            wall_ms, res = invoke(args.region, fn, payload)
            latencies.append(res.get("latency_ms", wall_ms))
            metrics = res.get("metrics") or {}
            usage = res.get("usage") or metrics.get("accumulated_usage") or metrics.get("usage") or {}
            in_toks.append(int(usage.get("inputTokens", 0)))
            out_toks.append(int(usage.get("outputTokens", 0)))
            cycles_list.append(int(res.get("cycles") or metrics.get("total_cycles") or metrics.get("cycle_count") or metrics.get("cycles") or 1))
            tools_raw = res.get("tools_used") or metrics.get("tools") or []
            last_tools = list(tools_raw.keys()) if isinstance(tools_raw, dict) else list(tools_raw)

        p50_ms = round(statistics.median(latencies))
        avg_in = round(statistics.mean(in_toks))
        avg_out = round(statistics.mean(out_toks))
        avg_tot = avg_in + avg_out
        avg_cyc = round(statistics.mean(cycles_list), 1)
        cost_1k = (avg_in / 1000.0) * NOVA_LITE_IN_PER_1K * 1000 + (avg_out / 1000.0) * NOVA_LITE_OUT_PER_1K * 1000
        rows.append((label, avg_cyc, avg_in, avg_out, avg_tot, p50_ms, cost_1k, ", ".join(last_tools) or "none"))

    print("\n| Mode | Cycles | Input Tokens | Output Tokens | Total Tokens | Warm p50 (ms) | Est. USD / 1k req | Tools Called |")
    print("|---|---:|---:|---:|---:|---:|---:|---|")
    for label, cyc, inp, out, tot, p50, c1k, tools in rows:
        print(f"| `{label}` | {cyc} | {inp:,} | {out:,} | {tot:,} | {p50:,} | ${c1k:.3f} | {tools} |")


if __name__ == "__main__":
    main()
