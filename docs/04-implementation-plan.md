# AWS Agentic AI Lab — End-to-End Implementation Plan

**Project:** `terraform-aws-agentic-ai-lab`  
**Repository:** `~/terraform-projects/terraform-aws-agentic-ai-lab` ([GitHub](https://github.com/mohsen2181/terraform-aws-agentic-ai-lab))  
**AWS Account / Region:** `727742746869` / `us-east-1`

---

## 1. Current Baseline & Readiness Matrix

| Phase | Scope | Live Status | Key Verification Needed |
|---|---|---|---|
| **Phase 1** | Direct & Strands Agent Lambdas + 3 local tools | **Deployed** | Controlled benchmark parity |
| **Phase 2** | Bedrock KB (`H1WDG5T5IU`) + S3 Vectors + `retrieve_knowledge` | **Deployed** | Full positive/negative/injection RAG regression |
| **Phase 3** | AgentCore Gateway (`READY`) + Cognito M2M + SSM + `attractions` Lambda + MCP integration in `handler.py` | **Deployed** | Clean `terraform plan` drift check + E2E MCP/auth regression |
| **Phase 4** | Session & Agent Memory (AgentCore Memory vs. `S3SessionManager`) | **Deployed & Verified** | Live 3-turn continuity, isolation & FinOps comparison passed (see Section 3) |
| **Phase 5** | AgentCore Runtime vs. Lambda hosting comparison | **Deployed & Verified** | Live cold/warm benchmark & FinOps verdict recorded (see Section 4) |
| **Phase 6** | Transactional MCP tools (`reserve_ticket`, `cancel_ticket`) + DynamoDB | **Deployed & Verified** | Live confirmation, idempotency, anti-oversell & owner isolation passed (see Section 5) |
| **Phase 7** | Web & API Layer (Cognito Human Auth, API Gateway JWT, S3/CloudFront, Custom Domain + ACM) | **Deployed & Verified** | Live at `https://awsagenticai.mycloudhomelab.click` (`401` unauth / `200` Human JWT passed; see Section 6) |
| **Phase 8** | FinOps, Benchmarking, Observability & Optional Dynamic Tool Discovery | **Complete** | AWS Budget ($10/mo), 7 CloudWatch alarms, Dashboard, 5-mode benchmark, 0-leak log audit |

---

## 2. Phase 3.5 — Verification, Packaging Parity & Regression Gate *(Immediate Next Step)*

Before adding new AWS services, establish a verified green baseline for Phases 1–3.

### Tasks
1. **Terraform drift & formatting check:**
   - Run `terraform -chdir=terraform fmt -check`, `terraform -chdir=terraform validate`, and `terraform -chdir=terraform plan` (read-only) to confirm **0 unexpected changes**.
2. **Build script parity (`scripts/build.sh`):**
   - Inspect `scripts/build.sh` to verify it packages `build/attractions.zip` alongside `direct.zip` and `agent.zip` so fresh builds never fail on a missing Phase 3 artifact.
3. **Independent OAuth & MCP Gateway tests:**
   - Request a Cognito M2M token (never printing the secret or raw token) and verify:
     - `tools/list` returns `list_attractions` only.
     - `tools/call` invokes `agentic-lab-dev-agentcore-attractions` and returns the 3 Seattle attractions.
     - Negative tests: missing/wrong scope or invalid token returns HTTP `401`/`403`.
4. **Full End-to-End Agent Regression:**
   - **Direct baseline:** valid prompt, empty/oversized prompt rejection.
   - **Local tools:** `flight_search`, `get_weather` (valid/invalid city), `calculate_budget` (nightly vs. total accommodation).
   - **RAG:** 5 positive policy queries (verify filename citations), 1 unsupported/negative query (verify abstention), 1 prompt-injection test in retrieved text.
   - **Combined multi-tool:** single prompt requiring Policy RAG + `calculate_budget` + Gateway `list_attractions`.
   - **Log hygiene:** inspect CloudWatch logs to confirm zero leaked secrets, tokens, or raw `<thinking>` tags.

### Exit Criteria
- `terraform plan` shows clean state.
- Unit tests (`./scripts/test.sh`) and E2E scripts (`test-rag.sh`, `test-agent-rag.sh`, plus a new `scripts/test-phase3-mcp.sh`) pass 100%.

---

## 3. Phase 4 — Conversation & Agent Memory (AgentCore Memory vs. `S3SessionManager`)

### Objective
Enable multi-turn conversational continuity while comparing Strands' **`S3SessionManager`** against AWS managed **AgentCore Memory** (`aws_bedrockagentcore_memory`) across architecture, security, and FinOps.

### Why Two Sub-Steps (4A → 4B)?
1. **Step 4A (`S3SessionManager` first):** Built directly into pinned `strands-agents==1.69.0` (zero extra dependencies). High transparency — you can open the S3 JSON files to see exactly how Strands persists messages and tool calls, and measure Turn 1 vs. Turn 2 vs. Turn 3 input-token growth.
2. **Step 4B (`AgentCore Memory` second):** Add `aws_bedrockagentcore_memory` + optional Long-Term Memory strategies (`aws_bedrockagentcore_memory_strategy`) behind the same `MEMORY_BACKEND` toggle (`none` | `s3` | `agentcore`) and run an apples-to-apples latency, token, and FinOps comparison.

### Mandatory Security & Tenant Isolation Rules
- **Never trust the LLM for identity:** `actor_id` and `session_id` must come from validated caller metadata (and later from API Gateway JWT `sub` in Phase 7) — never from prompt text or model arguments.
- **Strict key namespacing:** Prefix every session by **both** `actor_id` and `session_id` (`agent-sessions/<actor_id>/...`), validating allowed characters (`^[a-zA-Z0-9_-]{1,64}$`) to prevent path traversal (`../`) or cross-user reads.
- **Automatic expiration:** Enforce a **7-day retention/TTL** (`aws_s3_bucket_lifecycle_configuration` in 4A; `event_expiry_duration = 7` in 4B).

### FinOps View of Memory (Token-Growth Control)
- **Storage is cheap** (pennies/month in S3 or pay-per-use in AgentCore Memory).
- **The real cost driver is Input Token Growth:** Every new turn re-sends prior turns + system prompt + tool schemas on *every* Bedrock cycle.
- **Mitigation:** Pair memory with a bounded **sliding window** (`SlidingWindowConversationManager(window_size=...)`) in 4A, and compare against managed summarization in 4B. Measure and log input tokens across Turn 1, Turn 2, and Turn 3.

### Step 4A — `S3SessionManager` Proposed Changes
- **Infrastructure (`terraform/memory.tf` + `terraform/main.tf`):**
  - `aws_s3_bucket.sessions` (`${var.prefix}-sessions-${account_id}-${region}`), public access block, AES256 server-side encryption, and 7-day lifecycle expiration rule.
  - `aws_iam_role_policy.agent_sessions`: scoped `s3:GetObject`, `s3:PutObject`, `s3:DeleteObject` on `arn:.../*` and `s3:ListBucket` on the sessions bucket only.
  - Agent Lambda env vars: `SESSIONS_BUCKET` and `MEMORY_BACKEND` (default `"s3"`, or `"none"` when `session_id` is omitted so existing stateless tests remain 100% backward-compatible).
- **Application (`src/agent/memory_factory.py` + `src/agent/handler.py`):**
  - Validate optional `actor_id` and `session_id` from `event`.
  - Instantiate `S3SessionManager(session_id=..., bucket=..., prefix=f"agent-sessions/{actor_id}")` when both are provided and `MEMORY_BACKEND == "s3"`.
  - Apply `SlidingWindowConversationManager(window_size=12)` to bound input-token growth.
- **Tests (`tests/test_memory_factory.py` + `scripts/test-phase4a-memory.sh`):**
  - Unit tests: valid/invalid `actor_id`/`session_id`, path-traversal rejection (`../`), backend toggle (`none` vs `s3`).
  - Live tests: 3-turn budget & Seattle trip continuity test (recording Turn 1/2/3 tokens & latency) + cross-user isolation test (User B with same `session_id` cannot see User A's budget).

### Step 4B — `AgentCore Memory` Proposed Changes
- **Infrastructure (`terraform/memory.tf`):**
  - Provision `aws_bedrockagentcore_memory` (7-day event expiry) + optional `aws_bedrockagentcore_memory_strategy` + scoped agent IAM policy.
- **Application:** Add `agentcore` branch to `src/agent/memory_factory.py` and benchmark Turn 1–3 latency, tokens, and recall quality against Step 4A.

### Exit Criteria & Live Verification Results (20 December 2026 — Passed)
- **Deployed resources:**
  - S3 sessions bucket: `agentic-lab-dev-sessions-727742746869-us-east-1` (encrypted, private, 7-day lifecycle expiry)
  - AgentCore Memory: `agentic_lab_dev_memory-sFqzNYDHTR` (7-day event expiry)
  - Unit tests: **22/22 passed** (`./scripts/test.sh`); Live test script: `./scripts/test-phase4-compare.sh`

#### Live Side-by-Side Comparison (`S3SessionManager` vs. `AgentCore Memory`)

| Turn / Test | `S3SessionManager` (`s3`) | `AgentCore Memory` (`agentcore`) | Functional Result |
|---|---|---|---|
| **Turn 1 (Alice):** *"Budget \$1200, 3 nights Seattle"* | `8,472 ms` · `5` cycles · **9,153 tokens** | `4,759 ms` · `4` cycles · **5,487 tokens** | Both stored budget + destination |
| **Turn 2 (Alice):** *"Flights \$350, hotel \$180/night — how much remains?"* | `2,649 ms` · `2` cycles · **5,060 tokens** (`4,958 in`) | `2,259 ms` · `2` cycles · **2,281 tokens** (`2,164 in`) | Both remembered \$1,200 & 3 nights → **\$310 remaining** |
| **Turn 3 (Alice):** *"List Seattle attractions from Gateway"* | `2,650 ms` · `2` cycles · **2,462 tokens** | `2,138 ms` · `2` cycles · **2,361 tokens** | Both called MCP `list_attractions` |
| **Isolation (Bob, same `session_id`):** *"What is my budget & destination?"* | `1,859 ms` · `1` cycle · **960 tokens** | `1,401 ms` · `1` cycle · **961 tokens** | **Zero leak** — both asked Bob for his budget & destination |

#### Engineering & FinOps Takeaways (ADR-10)
1. **Why `AgentCore Memory` used 55% fewer tokens on Turn 2 (`2,281` vs. `5,060`) and ran faster:**
   - `S3SessionManager` persisted **18 separate S3 JSON files** (`message_0.json` … `message_17.json`) for Alice's 3 turns because it stores every raw intermediate `toolUse` and `toolResult` JSON blob — requiring multiple S3 `GetObject` calls and re-sending bulky tool payloads to Bedrock on Turn 2.
   - `AgentCoreMemoryAdapter` made **1 single `ListEvents` call** and persisted only clean `(USER, ASSISTANT)` conversational turns (`CreateEvent`), cutting Turn 2 tokens by more than half.
   - `SlidingWindowConversationManager(window_size=12)` proved its FinOps value on `s3` Turn 3 by trimming old Turn 1 tool blobs back down from `4,958` to `2,377` input tokens.
2. **Tenant Isolation Verified:** Even when Bob reused Alice's exact `session_id`, namespacing by `actor_id` (`agent-sessions/alice/...` vs. `agent-sessions/bob/...` in S3; `actorId` in AgentCore Memory) enforced zero cross-user data leakage.
3. **ADR-10 Decision:** Keep both backends toggleable (`MEMORY_BACKEND=s3|agentcore|none`) for lab learning; prefer **AgentCore Memory** (storing clean conversational turns) for production multi-turn efficiency and lower per-turn token spend.

---

## 4. Phase 5 — Hosting Comparison (AWS Lambda vs. AgentCore Runtime)

### Objective
Evaluate whether **Amazon Bedrock AgentCore Runtime** provides measurable latency, streaming, isolation, or operational advantages over AWS Lambda for the exact same Strands agent (per ADR-01).

### Crucial Architectural Distinction: AgentCore Runtime Does **Not** Replace Strands
- **Strands Agents SDK** = your **agent orchestration code** (the agent loop, system prompt, local Python tools, MCP client, Bedrock Converse calls).
- **AWS Lambda vs. AgentCore Runtime** = the **compute host where your Strands code runs**.
- AgentCore Runtime is **framework-agnostic** (it can host Strands, LangGraph, CrewAI, LlamaIndex, or custom Python). Moving from Lambda to AgentCore Runtime changes **only the outer entry point**, not your Strands agent:

```text
Option 1 (Lambda):            AWS Lambda        ──▶ calls handler()       ──▶ Strands Agent ──▶ Bedrock / KB / Gateway / Memory
Option 2 (AgentCore Runtime): AgentCore Runtime ──▶ HTTP POST /invocations ──▶ Strands Agent ──▶ Bedrock / KB / Gateway / Memory
                              (per-session microVM)   (runtime_server.py)
```

In this lab, `src/agent/runtime_server.py` is a thin ~35-line Starlette/Uvicorn HTTP wrapper (`GET /ping` + `POST /invocations`) that delegates directly to the exact same `handler()` function in `src/agent/handler.py`.

### Deep Dive: MicroVM Technology (Why AgentCore Runtime Matters)
- **What is a microVM?** A **microVM** (pioneered by AWS via **Firecracker**, an open-source Rust Virtual Machine Monitor built on Linux KVM) combines:
  - **VM-grade hardware isolation:** Each microVM runs its own dedicated Linux kernel, isolated virtual CPU, memory space, and root filesystem — unlike standard Docker containers, which share the host OS kernel.
  - **Container-like speed & density:** Minimal virtual device model allows millisecond boot times and single-digit megabyte memory overhead.
- **How Lambda vs. AgentCore Runtime use microVMs differently:**
  - **AWS Lambda** runs inside Firecracker microVMs, **but reuses warm microVMs across different callers/requests** to reduce cold starts. Therefore, global Python state or `/tmp` files can persist across invocations and must never hold tenant-specific data.
  - **AgentCore Runtime** dedicates a **separate, isolated microVM per `runtimeSessionId`**. A session's memory, filesystem, and Python process are never shared with another session. When the session exceeds `idle_runtime_session_timeout` or `max_lifetime`, AWS terminates and wipes the microVM.
- **Security & FinOps trade-off:**
  - **Security:** Strongest boundary against cross-session memory/filesystem leaks for multi-step or stateful agents.
  - **FinOps:** Unlike Lambda (which stops billing the millisecond a handler returns), a session microVM remains warm until `idle_runtime_session_timeout`. Setting a short dev timeout (e.g., `60–300` seconds) is essential to prevent paying for idle memory.

### AWS Lambda vs. AgentCore Runtime Comparison

| Dimension | AWS Lambda (`agentic-lab-dev-agent`) | Amazon Bedrock AgentCore Runtime |
|---|---|---|
| **Invocation model** | `aws lambda invoke` → `handler(event, context)` | `bedrock-agentcore:InvokeAgentRuntime` → HTTP `POST /invocations` + `GET /ping` on port `8080` |
| **MicroVM isolation** | Warm microVM reused across callers | Dedicated **microVM per `runtimeSessionId`** |
| **Max execution time** | 15 minutes (lab: 120s) | Hours (configurable `max_lifetime`) |
| **Packaging** | `build/agent.zip` (Python 3.12 ARM64) | **`code_configuration` (S3 ZIP)** — reuses `build/agent.zip` with zero Docker/ECR cost! |
| **Idle FinOps cost** | **\$0/mo** immediately after request | **\$0/mo** when no sessions active; controlled via `idle_runtime_session_timeout` |
| **Best fit** | Short (<60s), bursty request/response agents | Streaming chat, multi-hour research agents, strict per-session isolation, or A2A multi-agent systems |

### Proposed Changes (When Ready to Deploy)
- **Thin HTTP Adapter (`src/agent/runtime_server.py`):** Expose `GET /ping` and `POST /invocations` on port `8080` using `starlette` + `uvicorn` (already packaged inside `agent.zip` via `mcp`), delegating directly to the existing Strands agent logic (same model, local tools, KB RAG, Gateway MCP, and Memory).
- **Infrastructure (`terraform/runtime.tf`):**
  - Upload `build/agent.zip` to a private S3 deployment prefix and provision `aws_bedrockagentcore_agent_runtime` using `agent_runtime_artifact.code_configuration` (`runtime = "PYTHON_3_12"`).
  - Configure `lifecycle_configuration` with a short dev `idle_runtime_session_timeout` (e.g., `300s`) for FinOps safety.
  - Dedicated IAM role (`agentic-lab-dev-runtime`) trusted by `bedrock-agentcore.amazonaws.com` (with `aws:SourceAccount` and `aws:SourceArn` confused-deputy conditions) and least-privilege policies matching the Agent Lambda.
  - Private IAM (`SigV4`) auth only — no public endpoint.
- **Evaluation:** Run identical prompts (cold + warm, stateless + multi-turn) against Lambda and AgentCore Runtime; compare p50/p95 latency, cold starts, token parity, and cost.

### Exit Criteria & Live Verification Results (20 December 2026 — Passed)
- **Deployed resource:** `agentic_lab_dev_runtime-kJdNa8D2g3` (direct S3 ZIP `code_configuration`, `PYTHON_3_12`, `idle_runtime_session_timeout = 300s`, `max_lifetime = 3600s`, zero Docker/ECR).
- **Benchmark script:** `./scripts/test-phase5-runtime-vs-lambda.sh`

#### Live Side-by-Side Benchmark (`AWS Lambda` vs. `AgentCore Runtime`)

| Test Run | AWS Lambda (`agentic-lab-dev-agent`) | AgentCore Runtime (`agentic_lab_dev_runtime`) | Functional Output |
|---|---|---|---|
| **Deploy time** | **~39s** | **4m 20s** | Runtime builds an internal Firecracker microVM image from S3 ZIP |
| **Run 1 (Cold):** Policy RAG + Gateway MCP | `wall=11,001 ms` · `handler=4,314 ms` · `2` cycles · **2,418 tokens** | `wall=11,289 ms` · `handler=7,431 ms` · `2` cycles · **2,418 tokens** | Both cited `corporate-travel-policy.md` (\$180/night) + Seattle attractions |
| **Run 2 (Warm):** Budget (`$1000 - $300 - 3×$180`) | `wall=4,250 ms` · `handler=2,193 ms` · `2` cycles · **2,150 tokens** | `wall=4,574 ms` · `handler=2,246 ms` · `2` cycles · **2,172 tokens** | Both computed **\$160 remaining** |

#### Engineering & FinOps Takeaways (ADR-01 Validated)
1. **Identical warm performance & token usage:** Warm handler latency (`2.19s` vs. `2.25s`) and token counts (`2,418` tokens on Run 1) match across both hosts.
2. **Packaging lesson learned:** AgentCore Runtime strictly rejects mismatched `.pyc` bytecode generated by Python 3.10 on the build host; adding `--no-compile` and stripping `__pycache__`/`*.pyc` in `scripts/build.sh` ensures clean Python 3.12 deployment.
3. **FinOps & velocity verdict:** For short (<60s), bursty request/response agents, **AWS Lambda** is faster to deploy (~39s vs. 4m 20s) and stops billing immediately after each call. Adopt **AgentCore Runtime** when workloads genuinely require **per-session microVM isolation, streaming, >15-minute execution, or A2A multi-agent workflows**.

---

## 5. Phase 6 — Transactional MCP Tools & DynamoDB Persistence

### Objective
Graduate from read-only MCP (`list_attractions`) to safe state-mutating tools (`reserve_ticket`, `cancel_ticket`) exposed through **AgentCore Gateway** and backed by **Amazon DynamoDB** with backend-enforced safety invariants.

### 4 Mandatory Backend Write-Safety Controls (Never Rely on LLM Prompts Alone)
1. **Verified Ownership (Tenant Isolation):** Reservations are partitioned under `PK = ACTOR#<actor_id>`, `SK = RES#<reservation_id>`. `cancel_ticket` enforces via DynamoDB `ConditionExpression` that the item exists under that exact `actor_id` (Bob cannot cancel Alice's ticket even with her `reservation_id`).
2. **Explicit Confirmation:** `reserve_ticket` requires `confirmed = true` and rejects unconfirmed calls with `CONFIRMATION_REQUIRED`.
3. **Idempotency (Safe Retries):** Every `reserve_ticket` takes an `idempotency_key`. A DynamoDB lock (`PK = IDEMP#<actor_id>#<key>`, `SK = LOCK` with `attribute_not_exists(PK)`) detects retries and returns the original reservation (`idempotent_replay = true`) instead of double-booking.
4. **Atomic Conditional Inventory (No Overselling):** `TransactWriteItems` atomically decrements `available_tickets` only when `available_tickets >= :qty`, inserts the reservation, and writes the idempotency lock. Cancellations atomically mark `status = CANCELLED` (only if currently `CONFIRMED`) and restore inventory.

### Single-Table DynamoDB Schema (`agentic-lab-dev-reservations`, `PAY_PER_REQUEST`)

| Entity | Partition Key (`PK`) | Sort Key (`SK`) | Key Attributes |
|---|---|---|---|
| **Attraction Inventory** | `ATTRACTION#<slug>` | `INVENTORY` | `name`, `city`, `category`, `available_tickets` |
| **User Reservation** | `ACTOR#<actor_id>` | `RES#<reservation_id>` | `attraction_slug`, `quantity`, `status` (`CONFIRMED` / `CANCELLED`), `idempotency_key`, `ttl` |
| **Idempotency Lock** | `IDEMP#<actor_id>#<key>` | `LOCK` | `reservation_id`, `ttl` |

### FinOps View of Phase 6
- **DynamoDB `PAY_PER_REQUEST` (On-Demand):** **\$0/mo idle** (no provisioned capacity charges) + TTL auto-expiry on test reservations/locks.
- **MCP Tool Schema Overhead:** Expanding from 5 → 7 tools adds ~250–300 input tokens per cycle — still well below the ~15–20 tool threshold where dynamic discovery is warranted.

### Proposed Changes
- **Infrastructure (`terraform/reservations.tf` + `terraform/agentcore_phase3.tf`):**
  - Provision `aws_dynamodb_table.reservations` (`PAY_PER_REQUEST`, encrypted, TTL enabled) + seed initial Seattle attraction inventory (`space-needle`, `pike-place-market`, `museum-of-pop-culture`).
  - Add scoped `aws_iam_role_policy.attractions_dynamodb` on `aws_iam_role.attractions` (`GetItem`, `PutItem`, `UpdateItem`, `Query`, `TransactWriteItems` permissions via DynamoDB actions on table ARN only).
  - Pass `RESERVATIONS_TABLE` to `aws_lambda_function.attractions` and register `reserve_ticket` and `cancel_ticket` schemas on `aws_bedrockagentcore_gateway_target.attractions`.
- **Application (`src/attractions/handler.py`):** Implement `list_attractions` (reading live inventory), `reserve_ticket`, and `cancel_ticket` routing via AgentCore Gateway's `bedrockAgentCoreToolName` context.
- **Tests (`tests/test_reservations.py` + `scripts/test-phase6-reservations.sh`):**
  - Unit & live tests for confirmation guard, atomic booking, idempotent replay, insufficient inventory, owner isolation (Bob cannot cancel Alice), and duplicate cancellation rejection.

### Exit Criteria & Live Verification Results (20 December 2026 — Passed)
- **Deployed resources:** `aws_dynamodb_table.reservations` (`agentic-lab-dev-reservations`, `PAY_PER_REQUEST`), 3 seeded attractions (`10` tickets each), scoped `attractions_dynamodb` IAM policy, and `reserve_ticket` + `cancel_ticket` schemas on `aws_bedrockagentcore_gateway_target.attractions`.
- **Unit tests:** **26/26 passed** (`./scripts/test.sh`); **Live test script:** `./scripts/test-phase6-reservations.sh`.
- **Live Write-Safety Verification (8/8 checks passed):**
  1. `confirmed=false` → rejected with `CONFIRMATION_REQUIRED`.
  2. Alice books 2 Space Needle tickets (`confirmed=true`) → `CONFIRMED` (`res-23b2b04bab32`, `idempotent_replay=false`).
  3. Retry with same `idempotency_key` → `CONFIRMED` (`res-23b2b04bab32`, `idempotent_replay=true`, zero double-booking).
  4. Bob attempts to cancel Alice's `res-23b2b04bab32` → rejected with `NOT_FOUND_OR_UNAUTHORIZED`.
  5. Alice cancels `res-23b2b04bab32` → `CANCELLED`, `restored_tickets=2` (inventory back to `10`).
  6. Duplicate cancel by Alice → `ALREADY_CANCELLED` (no double inventory restore).
- **Live FinOps Schema-Scaling Measurement:**
  - Expanding from **5 tools → 7 tools** (adding `reserve_ticket` & `cancel_ticket` MCP schemas) increased `list_attractions` input tokens from **1,969 → 2,668** across 2 cycles (**~+350 input tokens per cycle**, matching our FinOps model). DynamoDB `PAY_PER_REQUEST` remains **\$0/mo idle**.

---

## 6. Phase 7 — Web & API Layer (Human Auth + API Gateway JWT + Custom Domain CloudFront/S3)

### Objective
Expose FlexLab safely to browser users at **`https://awsagenticai.mycloudhomelab.click`** while enforcing strict separation between **Human Identity** (inbound Cognito User Pool + API Gateway JWT) and **Machine Identity** (outbound Cognito M2M `client_credentials` to AgentCore Gateway) per ADR-09.

### Security Architecture
- **Inbound Human Auth:** Separate Cognito Human User Pool (`agentic-lab-dev-users`) + public SPA client (no client secret).
- **Edge JWT Verification & Throttling:** API Gateway HTTP API (`POST /chat`) validates the Cognito JWT signature/audience/expiry *before Lambda runs* (unauthenticated requests rejected with `401`, saving Lambda & Bedrock spend) and enforces rate throttling (`2 req/s`, burst `5`).
- **Verified `actor_id` Binding:** `src/agent/handler.py` extracts `claims.sub` from `event["requestContext"]["authorizer"]["jwt"]["claims"]["sub"]` and forces `actor_id = sub` — ignoring any `actor_id` sent in the HTTP request body.
- **Private Frontend Delivery:** Private encrypted S3 bucket (all 4 public blocks enabled) served exclusively through **CloudFront Origin Access Control (OAC)** over HTTPS using a DNS-validated **ACM certificate** (`us-east-1`, `TLSv1.2_2021`) and Route 53 alias record (`awsagenticai.mycloudhomelab.click` in Hosted Zone `Z09846627Y11XD5N543Z`).

### FinOps View of Phase 7
- **Public ACM Certificate:** **\$0/mo** (free for CloudFront/API Gateway).
- **Cognito Human User Pool:** Free tier up to 10,000 MAUs (**\$0/mo** in lab).
- **API Gateway HTTP API (v2):** Pay-per-request (**\$0/mo idle**), ~70% cheaper than REST API v1, with edge `401` + throttling protecting Bedrock costs.
- **CloudFront + Private S3:** Covered by AWS Free Tier (**\$0/mo** in lab).

### Proposed Changes
- **Infrastructure (`terraform/web.tf`):**
  - `aws_cognito_user_pool.users` + `aws_cognito_user_pool_client.spa`
  - `aws_apigatewayv2_api.chat` + `aws_apigatewayv2_authorizer.cognito` + `aws_apigatewayv2_integration.agent` + `aws_apigatewayv2_route.chat` + `aws_apigatewayv2_stage.default` + `aws_lambda_permission.apigw_agent`
  - `aws_acm_certificate.frontend` + `aws_route53_record.frontend_cert_validation` + `aws_acm_certificate_validation.frontend`
  - `aws_s3_bucket.frontend` (private, AES256, OAC bucket policy) + `aws_s3_object.frontend_index` + `aws_s3_object.frontend_config`
  - `aws_cloudfront_origin_access_control.frontend` + `aws_cloudfront_distribution.frontend` + `aws_route53_record.frontend_a` & `frontend_aaaa`
- **Backend (`src/agent/handler.py` + `tests/test_apigw_handler.py`):** Support API Gateway HTTP API v2 events with verified `claims.sub` extraction while preserving 100% backward compatibility with direct CLI invokes.
- **Frontend (`frontend/index.html`):** Self-contained SPA chat UI with Cognito login, grounded answers, tool badges, and live token/latency FinOps telemetry.

### Exit Criteria & Live Verification Results (20 December 2026 — Passed)
- **Live Frontend URL:** **`https://awsagenticai.mycloudhomelab.click`** (CloudFront `E7Z40629U26BY`, ACM TLS `TLSv1.2_2021`, private S3 OAC `agentic-lab-dev-web-727742746869-us-east-1`, Route 53 `A` + `AAAA` in `Z09846627Y11XD5N543Z`).
- **Live API URL:** `https://1wmf452rn4.execute-api.us-east-1.amazonaws.com` (`POST /chat`, throttling `2 req/s`, burst `5`).
- **Human User Pool:** `us-east-1_9TavwDT0j` (strictly separate from M2M pool `us-east-1_FupcwAC6L`).
- **Unit tests:** **31/31 passed** (`./scripts/test.sh`); **Live test script:** `./scripts/test-phase7-web.sh`.
- **Live E2E Checks Passed:**
  1. `GET https://awsagenticai.mycloudhomelab.click/` → HTTP **`200`** over valid ACM TLS + `/config.json` served cleanly.
  2. Unauthenticated `POST /chat` → HTTP **`401`** blocked at API Gateway edge (zero Lambda/Bedrock cost).
  3. Authenticated `POST /chat` with Human Cognito JWT → HTTP **`200`**, verified `claims.sub` bound as `actor_id` for AgentCore Memory, called AgentCore Gateway MCP (`attractions___list_attractions`), and returned live DynamoDB inventory (`2` cycles, `2,803` tokens).

---

## 7. Phase 8 — Benchmarking, Tool Discovery Scaling & FinOps Hardening

### Objective
Produce controlled cost/quality/latency benchmarks and operational guardrails.

### Tasks
1. **Controlled Benchmark Suite (`scripts/benchmark.py`):**
   - Run identical prompts across: (a) Direct Bedrock, (b) Strands local tools, (c) Strands + static MCP tools, and (d) optional selective/semantic MCP discovery (if catalog expands beyond ~10–15 tools).
   - Separate cold vs. warm runs; record p50/p95 latency, input/output tokens, cycles, tool calls, answer quality score, and estimated cost per successful task.
2. **FinOps & Observability (`terraform/observability.tf`):**
   - Provision **AWS Budgets** monthly alert (`aws_budgets_budget`).
   - Add CloudWatch alarms for Lambda errors, throttles, high duration, and Gateway `4xx`/`5xx` spikes.
   - Verify PII/prompt/secret redaction in structured JSON logs.
3. **Optional Remote State Migration:**
   - Migrate local `terraform.tfstate` to an encrypted, versioned S3 backend if moving beyond single-VM lab usage.

---

### Phase 8 — Completed Live Verification & 5-Mode FinOps Benchmark
- **Terraform (`terraform/observability.tf`):** Deployed `agentic-lab-dev-monthly-budget` ($10/mo USD; 80% actual, 100% actual, 100% forecasted), SNS topic `agentic-lab-dev-alerts` (least-privilege policy), **7 CloudWatch Standard Alarms** (all verified `OK`, including `agent-lambda-high-duration` `p95 > 15s` runaway-loop guardrail), and CloudWatch Dashboard `agentic-lab-dev-observability` — **$0.00/month** in AWS Free Tier.
- **Log Hygiene Audit (`./scripts/test-phase8-observability.sh`):** Verified **0** sensitive token/secret matches across `agentic-lab-dev-agent`, `agentic-lab-dev-direct`, and `agentic-lab-dev-agentcore-attractions` CloudWatch log groups.
- **Controlled 5-Mode Warm Benchmark (`python3 scripts/benchmark.py --repeat 1`):**

| Mode | FM Cycles | Input Tokens | Output Tokens | Total Tokens | Warm p50 (ms) | Est. USD / 1k req | Tools Called |
|---|---:|---:|---:|---:|---:|---:|---|
| `direct` | 1 | 31 | 23 | 54 | 828 | $0.007 | none |
| `local` | 2 | 2,143 | 144 | 2,287 | 1,604 | $0.163 | `calculate_budget` |
| `rag` | 2 | 2,378 | 133 | 2,511 | 1,927 | $0.175 | `retrieve_knowledge` |
| `mcp` | 2 | 2,023 | 134 | 2,157 | 2,859 | $0.154 | `attractions___list_attractions` |
| `all` | 3 | 5,002 | 193 | 5,195 | 4,276 | $0.346 | `retrieve_knowledge`, `attractions___list_attractions` |

---

## 8. Execution Cadence & Safety Rules

- **One phase per branch/commit:** Keep every phase independently testable and reversible.
- **Never apply stale plans:** Always regenerate `terraform plan -out=...` after any code or config edit and review before `terraform apply`.
- **No secret leakage:** Never commit `.tfstate*`, `tfplan*`, `*.tfvars*`, or print OAuth tokens/secrets in logs or scripts.
- **Cost hygiene:** Run `./scripts/destroy.sh` (or teardown idle resources) when pausing the lab for extended periods.
