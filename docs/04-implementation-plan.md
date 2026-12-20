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
| **Phase 4** | Session & Agent Memory (AgentCore Memory vs. `S3SessionManager`) | **Not started** | Design, deploy, A/B compare |
| **Phase 5** | AgentCore Runtime vs. Lambda hosting comparison | **Not started** | Parity test & latency/ops comparison |
| **Phase 6** | Transactional MCP tools (`reserve_ticket`, `cancel_ticket`) + DynamoDB | **Not started** | Identity binding, confirmation, idempotency |
| **Phase 7** | Web & API Layer (Cognito Human Auth, API Gateway JWT, S3/CloudFront) | **Not started** | End-to-end human auth & CORS/OAC hardening |
| **Phase 8** | FinOps, Benchmarking, Observability & Optional Dynamic Tool Discovery | **Partial** | Controlled benchmark suite, Budgets, alarms |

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
Enable multi-turn conversational continuity while comparing AWS managed **AgentCore Memory** against Strands' **`S3SessionManager`**.

### Proposed Changes
- **Infrastructure (`terraform/memory.tf`):**
  - Provision a private, encrypted S3 bucket (`aws_s3_bucket.sessions`) with lifecycle expiration (e.g., 7–14 days) and scoped agent IAM policy (`GetObject`, `PutObject`, `DeleteObject`, `ListBucket` under `agent-sessions/*`).
  - Check AWS provider `~> 6.0` support for `aws_bedrockagentcore_memory` (or equivalent AgentCore Memory resource) and provision a dedicated memory store with scoped agent IAM permissions.
- **Application (`src/agent/handler.py` & `src/agent/memory_factory.py`):**
  - Accept server-provided `actor_id` and `session_id` (validated; never allow the LLM to invent or switch session IDs).
  - Support a `MEMORY_BACKEND` env var (`none` | `s3` | `agentcore`) for apples-to-apples comparison.
- **Testing:**
  - Multi-turn continuity test (Turn 1: state budget & destination; Turn 2: ask for remaining budget & attractions without repeating context).
  - Cross-session isolation test (User A cannot read User B's session).
  - Compare cold/warm latency, token growth across turns, and deletion/retention ergonomics.

### Exit Criteria
- Both backends pass multi-turn and isolation tests; ADR-10 recorded with measured comparison and chosen default.

---

## 4. Phase 5 — Hosting Comparison (AWS Lambda vs. AgentCore Runtime)

### Objective
Evaluate whether **Amazon Bedrock AgentCore Runtime** provides measurable latency, streaming, or operational advantages over AWS Lambda for the same Strands agent.

### Proposed Changes
- **Container / Runtime Packaging:** Package the exact same `src/agent/` logic (same model, tools, KB, Gateway, Memory) for AgentCore Runtime.
- **Infrastructure (`terraform/runtime.tf`):** Provision AgentCore Runtime + least-privilege execution role matching the Lambda agent role.
- **Evaluation:** Run identical 10-prompt suite (cold + warm) against Lambda and AgentCore Runtime; compare p50/p95 latency, cold-start behavior, streaming support, deployment friction, and cost.

### Exit Criteria
- Documented comparison table; keep Lambda or adopt Runtime based on measured results (per ADR-01).

---

## 5. Phase 6 — Transactional MCP Tools & DynamoDB Persistence

### Objective
Graduate from read-only MCP (`list_attractions`) to safe state-mutating tools (`reserve_ticket`, `cancel_ticket`) with production-grade write controls.

### Proposed Changes
- **Infrastructure (`terraform/reservations.tf`):**
  - `aws_dynamodb_table.reservations` (PK: `actor_id`, SK: `reservation_id`, plus GSI/item for inventory & idempotency keys, PAY_PER_REQUEST billing).
  - Extend `src/attractions/handler.py` (or add a dedicated `reservations` Lambda target behind AgentCore Gateway) with least-privilege DynamoDB IAM policy.
  - Update `aws_bedrockagentcore_gateway_target` tool schemas for `reserve_ticket` and `cancel_ticket`.
- **Write-Safety Guardrails (Backend-Enforced):**
  - Require verified `actor_id` (bound from trusted caller context, never model-supplied).
  - Enforce explicit confirmation token/step before committing a reservation.
  - Enforce idempotency key + DynamoDB `ConditionExpression` to prevent double-booking, overselling, and duplicate cancellations.
- **Testing:**
  - Owner isolation (Actor B cannot cancel Actor A's ticket).
  - Duplicate request with same idempotency key returns original result without double-decrementing inventory.
  - Concurrent booking at capacity = 1 succeeds once and cleanly rejects the second.

### Exit Criteria
- All concurrency, idempotency, and ownership tests pass before exposing any write tool to a UI.

---

## 6. Phase 7 — Web & API Layer (Human Auth + API Gateway + Private Frontend)

### Objective
Expose the travel assistant safely to browser users while preserving strict separation between **human identity** and **M2M Gateway identity** (ADR-09).

### Proposed Changes
- **Infrastructure (`terraform/web.tf`):**
  - **Cognito Human User Pool** (`aws_cognito_user_pool.users`) + SPA app client (PKCE, no client secret).
  - **API Gateway HTTP API** (`aws_apigatewayv2_api`) with **JWT Authorizer** validating human tokens from `users` pool + throttling limits.
  - **Private S3 + CloudFront (OAC)** static frontend hosting a lightweight chat UI with citations, tool badges, and latency/token telemetry.
- **Backend Identity Propagation:**
  - Extract verified `sub` from API Gateway JWT claims (`event["requestContext"]["authorizer"]["jwt"]["claims"]["sub"]`) and pass as trusted `actor_id` to Memory and write tools.

### Exit Criteria
- Unauthenticated API calls return `401`.
- Authenticated user can chat end-to-end (RAG + MCP + Memory + Reservations) with full tenant isolation.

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

## 8. Execution Cadence & Safety Rules

- **One phase per branch/commit:** Keep every phase independently testable and reversible.
- **Never apply stale plans:** Always regenerate `terraform plan -out=...` after any code or config edit and review before `terraform apply`.
- **No secret leakage:** Never commit `.tfstate*`, `tfplan*`, `*.tfvars*`, or print OAuth tokens/secrets in logs or scripts.
- **Cost hygiene:** Run `./scripts/destroy.sh` (or teardown idle resources) when pausing the lab for extended periods.
