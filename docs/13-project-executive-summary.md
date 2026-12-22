# AWS Agentic AI Lab (`FlexLab`) — Executive & Engineering Summary

> [!NOTE]
> **Project:** `terraform-aws-agentic-ai-lab` (**FlexLab** Synthetic Travel Assistant)  
> **Region & IaC:** AWS `us-east-1` · 100% Terraform (`aws ~> 6.0`) · Python 3.12 ARM64  
> **Live Studio:** `https://awsagenticai.mycloudhomelab.click`  
> **Repository:** `https://github.com/mohsen2181/terraform-aws-agentic-ai-lab`

---

## 1. The Core Mental Model — "Who Does What?"

The most important architectural lesson in Agentic AI is drawing a hard boundary between **probabilistic AI reasoning** and **deterministic application engineering**:

> [!IMPORTANT]
> **Deterministic vs. Probabilistic — Rule of Thumb:**
> - **Deterministic** *(Python code, IAM, API Gateway JWT checks, DynamoDB `TransactWriteItems`)*: Same input → **100% identical, guaranteed output** every time. Use it for **security, identity, math, routing, and state mutations**.
> - **Probabilistic** *(Foundation Models like Amazon Nova Lite)*: Predicts the *most likely next token* statistically — flexible and intelligent, but can hallucinate, miscalculate, repeat text, or be tricked by prompt injection. Use it for **understanding intent, choosing tools, and communicating**.
> - **Hard Boundary:** Never rely on a system prompt (probabilistic) to enforce rules that must never fail (deterministic).

| Layer | Component in FlexLab | Exact Responsibility | What It NEVER Does |
|---|---|---|---|
| **Brain (Reasoning)** | **Amazon Bedrock (`us.amazon.nova-lite-v1:0`)** | Reads system prompt + memory + user prompt + tool JSON schemas; decides *which* tool to invoke; generates structured JSON arguments (`toolUse`); synthesizes the final human answer (`end_turn`). | Never executes Python/HTTP/DB code, never holds credentials, never calls AWS APIs directly. |
| **Orchestrator Loop** | **Strands Agents SDK (`strands-agents==1.69.0`)** | Exposes Python & MCP tool JSON schemas; drives the multi-cycle `Converse` loop (`Cycle 1 → toolUse → execute → toolResult → Cycle 2 → end_turn`); manages conversation memory & sliding windows. | Not a hosting platform — it is a Python library running *inside* Lambda or AgentCore Runtime. |
| **Compute Host** | **AWS Lambda** vs. **Bedrock AgentCore Runtime** | Hosts the Python/Strands process. **Lambda** = fast deploys (~39s), stateless, 15-min max. **AgentCore Runtime** = dedicated Firecracker microVM per session, up to 8-hour execution. | AgentCore Runtime **does not replace Strands** — it replaces Lambda as the compute host running the exact same Strands code. |
| **Tooling Layer** | **Local Python Tools** vs. **AgentCore Gateway (MCP)** | **Local tools** run in-process (math, external HTTP/SOAP calls, Bedrock KB RAG). **AgentCore Gateway** centralizes shared/enterprise tools behind OAuth 2.0 M2M, `tools/list` discovery, and `tools/call` routing. | Gateway never runs business logic itself — it authenticates, discovers schemas, and invokes target Lambdas/APIs. |
| **Memory Layer** | **AgentCore Memory (STM)** vs. **`S3SessionManager`** | Persists multi-turn conversational context scoped strictly to `(actor_id, session_id)` with 7-day automatic expiry. | Never determines who the user is — identity is always injected by deterministic backend code. |
| **Identity & Security** | **Cognito (Human + M2M) + API Gateway v2 + DynamoDB** | API Gateway verifies Human Cognito JWT before Lambda runs; Lambda binds `actor_id = claims.sub`; separate Cognito M2M authenticates Gateway; DynamoDB enforces atomic writes. | Never trusts `actor_id`, `confirmed`, or prices coming from the LLM or browser request body. |

---

## 2. End-to-End Architecture

```mermaid
flowchart LR
    U["Browser SPA<br/>(CloudFront OAC + Private S3<br/>ACM TLS + Route 53)"] -->|"1. Human Cognito JWT"| APIGW["API Gateway HTTP API v2<br/>(JWT Authorizer + Rate Limit)"]
    APIGW -->|"POST /direct"| D["Direct Bedrock Lambda<br/>(256 MB · No Strands)"]
    APIGW -->|"POST /chat<br/>(verified claims.sub)"| A["Strands Agent Lambda<br/>(1024 MB · ARM64)<br/>or AgentCore Runtime"]
    D -->|"Single Converse Call"| FM["Amazon Bedrock<br/>Nova Lite"]
    A <-->|"Cycle 1 (toolUse)<br/>Cycle 2 (end_turn)"| FM
    A <-->|"STM Events (7d)"| MEM["AgentCore Memory<br/>or S3SessionManager"]
    A -->|"Local Tools"| LT["flight_search · get_weather<br/>calculate_budget"]
    A -->|"RAG Retrieve"| KB["Bedrock Knowledge Base<br/>(Titan V2 + S3 Vectors)"]
    A -->|"SSM Secret + Cognito M2M<br/>MCP tools/list & tools/call"| GW["AgentCore Gateway<br/>(MCP + CUSTOM_JWT)"]
    GW -->|"Invoke"| AL["Attractions MCP Lambda"]
    AL <-->|"TransactWriteItems"| DDB["Amazon DynamoDB<br/>(Reservations · On-Demand)"]
```

---

## 3. What We Built Across All 8 Phases

| Phase | Capability Delivered | Key AWS Resources (Terraform) | Core Learning |
|---|---|---|---|
| **Phase 1** | Direct Bedrock vs. Strands Agent + Local Tools | 2× ARM64 Lambdas (`direct` 256 MB, `agent` 1024 MB), IAM least-privilege | Measured the exact baseline vs. agentic token & latency overhead. |
| **Phase 2** | Serverless RAG & Grounded Policy Citations | Bedrock Knowledge Base, Titan Embeddings V2, **S3 Vectors**, private policy S3 bucket | Replaced ~\$350+/mo OpenSearch Serverless with near-\$0 idle **S3 Vectors**; proved citations & abstention. |
| **Phase 3** | Enterprise MCP & AgentCore Gateway | `aws_bedrockagentcore_gateway`, Cognito M2M pool, SSM SecureString, Attractions Lambda | Separated Human Auth from M2M Auth; proved standardized MCP `tools/list` and `tools/call`. |
| **Phase 4** | Multi-Turn Session & Agent Memory | Private S3 sessions bucket (7d lifecycle) + `aws_bedrockagentcore_memory` (7d STM) | Compared `S3SessionManager` vs. managed **AgentCore Memory** with strict tenant isolation & sliding windows. |
| **Phase 5** | AgentCore Runtime vs. Lambda | `aws_bedrockagentcore_agent_runtime` (direct S3 ZIP, Python 3.12, zero Docker/ECR) | Proved identical warm handler latency (~2.2s) and identical tokens, vs. Lambda's 6× faster deploy cycle. |
| **Phase 6** | Transactional MCP Write Tools | DynamoDB (`PAY_PER_REQUEST`, encrypted, TTL) + `reserve_ticket` & `cancel_ticket` | Enforced 4 deterministic backend write guards: `confirmed=true`, `actor_id` ownership, `idempotency_key`, atomic anti-oversell. |
| **Phase 7** | Production Web Layer & Interactive Learning Studio | Human Cognito Pool, API Gateway v2, ACM TLS, Route 53, CloudFront OAC, SSM system prompt | Built a live educational SPA with mode/memory isolation, tool discovery (0 FM tokens), animated multi-cycle SVG flow, and FinOps telemetry. |
| **Phase 8** | FinOps Guardrails & Observability *(Complete)* | AWS Budgets (\$10/mo), SNS topic, 7 CloudWatch Alarms (incl. `p95 > 15s` loop guard), Dashboard | Added free-tier cost & runaway-loop alerting, verified 0-leak log hygiene, and ran 5-mode benchmarking. |

---

## 4. Real-World FinOps & Performance Findings (Measured in This Lab)

### A. Controlled 5-Mode FinOps Benchmark (Measured Live — Warm Runs on Amazon Nova Lite)

| Mode | FM Cycles | Input Tokens | Output Tokens | Total Tokens | Warm p50 (ms) | Est. USD / 1k req | Tools Called |
|---|---:|---:|---:|---:|---:|---:|---|
| `direct` | 1 | 31 | 23 | 54 | 828 | \$0.007 | none |
| `local` | 2 | 2,143 | 144 | 2,287 | 1,604 | \$0.163 | `calculate_budget` |
| `rag` | 2 | 2,378 | 133 | 2,511 | 1,927 | \$0.175 | `retrieve_knowledge` |
| `mcp` | 2 | 2,023 | 134 | 2,157 | 2,859 | \$0.154 | `attractions___list_attractions` |
| `all` | 3 | 5,002 | 193 | 5,195 | 4,276 | \$0.346 | `retrieve_knowledge`, `attractions___list_attractions` |

- **Engineering Rule:** Never put an agentic framework in front of a task that a single Direct Bedrock `Converse` call can solve — `local` uses **42× more tokens** than `direct`, and `all` (3 cycles) uses **96× more tokens**, yet still costs only **\$0.346 per 1,000 full-stack requests** on Nova Lite.

### B. The "Tool Schema Tax"
- Every registered tool's JSON schema is re-sent to Bedrock on **every FM cycle**.
- Expanding from 5 tools → 7 tools (adding `reserve_ticket` & `cancel_ticket`) added **+699 input tokens** across 2 cycles (~+350 tokens/cycle).
- **Scaling Rule:** Eager `tools/list` works well up to ~10–15 tools; beyond that, enable **AgentCore Gateway Semantic Tool Search** so the FM searches for tools dynamically instead of loading every schema upfront.

### C. Memory FinOps — AgentCore Memory vs. `S3SessionManager`

| Metric (Measured Live on Turn 2) | `S3SessionManager` | **AgentCore Memory (STM)** | Takeaway |
|---|---|---|---|
| **Turn 2 Total Tokens** | `5,060` | **`2,281` (−55%)** | Storage is pennies; **input token replay** is the real cost driver. |
| **What Gets Replayed** | Raw Strands JSON including intermediate `toolUse`/`toolResult` blocks (18 S3 files for 3 turns) | Clean conversational `USER` / `ASSISTANT` turns | Managed AgentCore Memory avoids re-sending noisy tool traces on every subsequent turn. |

### D. Compute Hosting — AWS Lambda vs. AgentCore Runtime

| Dimension (Measured Live) | AWS Lambda (`1024 MB`) | **AgentCore Runtime** |
|---|---|---|
| **Warm Handler Latency** | `2.19s` | `2.25s` (virtually identical) |
| **Bedrock Token Usage** | `2,418` tokens | `2,418` tokens (identical) |
| **Terraform Deploy Time** | ~39 seconds | ~4 min 20 seconds |
| **Best Fit** | Short request/response APIs (<15 min), rapid iteration | Long-running agents (up to 8h), strict per-session Firecracker microVM isolation |

---

## 5. Security & Reliability Guardrails Verified

1. **Zero-Trust Identity Propagation:** API Gateway validates the Human Cognito JWT *before* Lambda executes; `http_adapter.py` forces `actor_id = claims.sub`, ignoring any `actor_id` supplied in the JSON body.
2. **Strict Tenant Isolation:** Both `S3SessionManager` (`agent-sessions/<actor_id>/...`) and AgentCore Memory (`(actor_id, session_id)`) reject invalid characters and path traversal (`../`).
3. **Separate M2M Auth for Tools:** AgentCore Gateway uses its own Cognito M2M pool (`client_credentials`), with the client secret stored as an encrypted SSM `SecureString` and never logged.
4. **Deterministic Write Safety:** Mutations (`reserve_ticket` / `cancel_ticket`) are never protected by prompts alone — backend DynamoDB code enforces explicit confirmation, owner matching (`PK = ACTOR#<actor_id>`), idempotency keys, and atomic `TransactWriteItems`.
5. **Externalized & Resilient Prompting:** The system prompt lives in SSM Parameter Store (`/agentic-lab/dev/agent/system-prompt`) with 60s caching, and `clean_answer()` strips `<thinking>` traces and deduplicates repeated paragraphs.
6. **Agentic Observability:** Monitoring isn't just HTTP 5xx — tracking **Lambda `p95` duration** catches prompt-induced runaway tool loops ("denial-of-wallet") before they inflate Bedrock spend.

---

## 6. Reference Documentation in Repository

- **Architecture:** `docs/02-architecture.md`
- **Implementation Plan & Live Benchmarks:** `docs/04-implementation-plan.md`
- **Testing Playbook (All Use Cases & Prompts):** `docs/07-testing.md`
- **Agentic AI Engineering Handbook (Deep-Dive Concepts & FinOps):** `docs/11-agentic-ai-engineering-handbook.md`
- **Executive & Engineering Summary:** `docs/13-project-executive-summary.md`
