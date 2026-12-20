# Phase 2C — Agent reliability (proposed corrective release)

## Observations — 2026-12-12
Cancellation: correct $25 with citation, 1,959 tokens, 1,856 ms. Unknown pet policy: abstained but leaked finalAnswer wrapper, 3,383 tokens, 2,576 ms. Budget/policy: wrong $780, incomplete policy answer, 3,378 tokens, 2,502 ms. Combined weather/policy/budget: correct policy and forecast returned, wrong $780, 5,041 tokens (4,603 input, 438 output), 4,024 ms, 3 cycles. Expected $440. Different prompts, not controlled benchmarks.

## Decision
Keep four tools; extend calculator with hotel_nights (default 1 for backward compatibility), explicit nightly-rate instructions, Decimal arithmetic, validation and expense breakdown. Remove finalAnswer wrappers. Add functional smoke assertions and deterministic unit tests. No IAM or infrastructure additions. Actual failed tool arguments were not captured; nightly-rate confusion is a hypothesis, not a confirmed trace. Do not enable raw diagnostics in public responses. Future work: structured inputs, trusted validation, sanitized opt-in traces, structured response evaluation, repeated benchmarks. Smoke assertions are heuristic, not semantic proof. Gate Phase 3 on successful live tests and manual policy review.
