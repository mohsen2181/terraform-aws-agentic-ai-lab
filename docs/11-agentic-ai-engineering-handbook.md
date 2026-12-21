# AWS Agentic AI Engineering & FinOps Handbook

> **Purpose:** A living, step-by-step learning guide for `terraform-aws-agentic-ai-lab` (**FlexLab**). It explains **every phase** of the project, demystifies **core Generative AI & AWS AgentCore terminology**, provides a **FinOps cost comparison** grounded in our live measurements, gives a **decision framework** for when to use Direct Bedrock vs. AgentCore, and curates **official AWS workshops and labs**.

---

## 1. Core Generative AI & AWS Agentic AI Glossary

### 1.1 Inference (and Amazon Bedrock Converse)
- **What it is:** **Inference** is the act of sending a prompt to a trained Foundation Model (FM) — like **Amazon Nova Lite** (`us.amazon.nova-lite-v1:0`) — and receiving a generated response.
- **Key parameters:**
  - **Tokens:** Sub-word chunks of text (~3–4 characters in English). You pay separately for **input tokens** (everything you send: system prompt + tool schemas + history + user prompt) and **output tokens** (what the model generates).
  - **Temperature:** Controls randomness (`0.0–0.1` = deterministic/factual; higher = more creative). Our agent uses `0.1`.
  - **`max_tokens`:** Hard cap on output length per model call (FinOps safety guardrail — we cap at `1024`).
  - **Inference Profile (`us.amazon.nova-lite-v1:0`):** Cross-region routing profile in AWS Bedrock that improves availability and throughput across US regions.
  - **Converse API:** Bedrock's unified chat & tool-calling API that works consistently across models (Nova, Claude, Llama, etc.).

### 1.2 Agent & Agent Loop (Strands Agents SDK)
- **What it is:** An **AI Agent** is a program that combines an LLM with **tools** and a **control loop**.
- **How the loop works (Strands):**
  1. Strands sends the user prompt + system prompt + **tool definitions** (names, descriptions, JSON input schemas — *never* your Python source code) to Bedrock.
  2. The model either returns a final answer (`end_turn`) **or** requests a tool (`toolUse(name, arguments, toolUseId)`).
  3. **Strands** (not the model!) executes the Python function or remote MCP call and sends back `toolResult(toolUseId, output)`.
  4. The model reads the result and either calls another tool or produces the final answer.
- **What Strands is NOT:** Strands (`strands-agents`) is an open-source Python orchestration SDK — it is **not** a managed AWS hosting service. You can run it on AWS Lambda, ECS, EC2, or AgentCore Runtime.

### 1.3 RAG, Embeddings & S3 Vectors (Bedrock Knowledge Bases)
- **RAG (Retrieval-Augmented Generation):** Instead of retraining a model or stuffing 100 documents into every prompt, RAG searches your private documents at query time and injects only the top matching passages into the prompt.
- **Embeddings:** Numerical vectors (1,024 floating-point numbers with **Titan Text Embeddings V2**) that capture semantic meaning so similar concepts match even with different wording.
- **S3 Vectors:** AWS's serverless, low-cost vector storage built into S3 — no always-on OpenSearch cluster required.
- **`Retrieve` vs. `RetrieveAndGenerate`:** Our agent uses `bedrock:Retrieve` (returns top 3 raw chunks + source filenames) because **Strands** already handles generation and multi-tool synthesis.

### 1.4 MCP (Model Context Protocol)
- **What it is:** An open standard (like "USB-C for AI tools") that defines how an AI client talks to external tool servers over **Streamable HTTP** (or stdio).
- **Two distinct MCP operations (crucial to separate!):**
  - **`tools/list` (Discovery):** Asks the MCP server *"what tools do you offer and what JSON inputs do they expect?"* — **does NOT execute any business logic.**
  - **`tools/call` (Execution):** Actually invokes a specific tool with arguments chosen by the model.
- **Why it matters:** Without MCP, every agent hardcodes custom REST/SDK glue for every backend. With MCP, teams expose tools once behind a standard protocol and any MCP-compatible agent (Strands, LangGraph, CrewAI, IDE agents) can use them.

---

## 1.5 Deep Dive: Strands, Tools, FM Interaction — Who Does What?

This is the single most important mental model in agentic AI engineering. When a user sends a prompt to FlexLab, **five different actors** collaborate — and each one has strict boundaries:

### What is AWS Strands Agents (`strands-agents`)?
- **Strands** is an open-source Python SDK built by AWS for **model-driven agents**.
- Instead of writing fragile `if/else` routing trees, you give Strands:
  1. A **Model** (`BedrockModel(model_id="us.amazon.nova-lite-v1:0")`)
  2. A **System Prompt** (rules, guardrails, citation requirements)
  3. A **List of Tools** (local Python functions wrapped with `tool(...)` + remote tools discovered from `MCPClient`)
- **How Strands turns Python into a Tool:** When you wrap `calculate_budget(budget: float, ...)` with `tool(calculate_budget)`, Strands inspects the **function name, Python type hints, and docstring** to automatically generate a JSON Schema. That JSON Schema — **never your Python source code** — is what gets sent to the Foundation Model.

### The "Who Does What?" Responsibility Matrix

| Question | Who Does It? | Exact Mechanism in FlexLab |
|---|---|---|
| **Who exposes local tools?** | Your Python code + **Strands `tool(...)`** | Reads function name, docstring, and type hints in `travel_tools.py` & `knowledge_tools.py` |
| **Who exposes remote tools?** | **AgentCore Gateway** | Configured in Terraform (`aws_bedrockagentcore_gateway_target.attractions`) with JSON `tool_schema` |
| **Who discovers remote tools?** | **Strands `MCPClient`** (inside Agent Lambda) | Calls `mcp_client.list_tools_sync()` → sends MCP `tools/list` to Gateway (**metadata only, zero execution**) |
| **Who sends schemas to the FM?** | **Strands `Agent`** | Calls Bedrock Converse API with `system_prompt` + user prompt + all tool JSON schemas |
| **Who chooses which tool to use?** | **Foundation Model (Bedrock Nova Lite)** | Reasons over prompt + tool descriptions and replies with structured `toolUse(name, arguments, toolUseId)` |
| **Who executes a local tool?** | **Strands** (inside Agent Lambda) | Dispatches `toolUse` to the Python function (`calculate_budget`, `get_weather`, `retrieve_knowledge`) |
| **Who executes a remote MCP tool?** | **Strands `MCPClient` → AgentCore Gateway → Attractions Lambda** | `MCPClient` sends MCP `tools/call` (Bearer JWT) → Gateway validates JWT & uses its IAM role (`lambda:InvokeFunction`) → Attractions Lambda runs business logic |
| **Who sends the tool result back to the FM?** | **Strands `Agent`** | Wraps tool output in `toolResult(toolUseId, output)` and starts the next Bedrock Converse cycle |
| **Who writes the final answer?** | **Foundation Model (Bedrock Nova Lite)** | Reads all `toolResult` payloads and returns final text (`stopReason: end_turn`) |
| **Who strips traces & returns metrics?** | **`src/agent/handler.py`** | Strips `<thinking>` tags and returns `{ answer, latency_ms, metrics }` to the caller |

### Visual Flow: Local Tool vs. Remote MCP Tool Interaction

```mermaid
sequenceDiagram
    participant U as User / CLI
    participant S as Strands Agent (in Agent Lambda)
    participant FM as Bedrock FM (Nova Lite)
    participant Local as Local Python Tool (e.g. calculate_budget)
    participant GW as AgentCore Gateway (MCP)
    participant Remote as Attractions Lambda

    Note over S,GW: 1. DISCOVERY (metadata only — Attractions Lambda does NOT run)
    S->>GW: MCP tools/list (Bearer Cognito JWT)
    GW-->>S: Tool schema for list_attractions

    Note over S,FM: 2. CYCLE 1 — FM receives prompt + local & remote tool schemas
    U->>S: Prompt
    S->>FM: System prompt + User prompt + 5 tool schemas
    FM-->>S: toolUse(calculate_budget) + toolUse(list_attractions)

    Note over S,Remote: 3. EXECUTION — Strands dispatches; FM NEVER executes code
    S->>Local: Run Python calculate_budget(...)
    Local-->>S: {"remaining_usd": "160"}
    S->>GW: MCP tools/call(list_attractions) + Bearer JWT
    GW->>GW: Validate JWT & assume Gateway IAM role
    GW->>Remote: lambda:InvokeFunction
    Remote-->>GW: Seattle attractions JSON
    GW-->>S: MCP toolResult

    Note over S,FM: 4. CYCLE 2 — FM synthesizes final answer from toolResults
    S->>FM: Conversation + both toolResults
    FM-->>S: Final grounded answer (end_turn)
    S-->>U: { answer, latency_ms, metrics }
```

### Local Python Tools vs. Remote MCP Tools (AgentCore Gateway)

A **Local Tool** is regular Python code running inside your Agent Lambda (or AgentCore Runtime), so it can make **REST/HTTP calls** (like `get_weather` calling `api.weather.gov`), **SOAP/XML**, **GraphQL/gRPC**, **AWS SDK (`boto3`)** calls (like `retrieve_knowledge`), or **deterministic math** (`calculate_budget`).

| Factor | Local Python Tool | Remote MCP Tool (AgentCore Gateway) |
|---|---|---|
| **Where it runs** | In-process inside `agentic-lab-dev-agent` Lambda | Separate backend Lambda (`agentic-lab-dev-agentcore-attractions`) behind AgentCore Gateway |
| **Ownership & decoupling** | Lives inside the agent's codebase & deployment ZIP | Owned and deployed independently by another backend team |
| **Reuse across agents** | Tied to this one agent repository | Expose once → reusable by **any** MCP agent (Strands, LangGraph, CrewAI, IDE copilots) |
| **Security blast radius** | Agent Lambda needs IAM/network access to every backend | **Strict isolation:** `agentic-lab-dev-agent` has **zero** DynamoDB IAM permissions — only `attractions` Lambda can touch DynamoDB |
| **FinOps & latency** | **Fastest & cheapest** (no extra HTTPS/Gateway hop) | Adds a small Gateway + JWT + Lambda hop |
| **UI badge pattern** | Plain name (e.g., `get_weather`, `calculate_budget`) | Prefixed with Gateway target (e.g., `attractions___list_attractions`) |

> [!TIP]
> **Rule of thumb:** Use **Local Tools** for small, agent-specific helpers (math, simple read-only lookups, single-team logic). Use **AgentCore Gateway (MCP)** when wrapping shared enterprise backends (databases, ERPs, legacy SOAP/REST services) that multiple agents need safely with centralized JWT auth and IAM isolation.

### Common Misconceptions (Myth vs. Reality)

| Myth | Reality |
|---|---|
| *"The Foundation Model executes my Lambda or Python tool."* | **False.** The FM only outputs structured JSON text (`toolUse`). **Strands** (for local tools) or **Gateway + Lambda** (for MCP tools) executes the code. |
| *"Calling `list_tools_sync()` runs the Attractions Lambda."* | **False.** `tools/list` only fetches tool names, descriptions, and input schemas from Gateway. The Attractions Lambda only runs on `tools/call`. |
| *"The FM can see my Python code, SSM secrets, or Cognito tokens."* | **False.** The FM only sees the system prompt, user prompt, tool schemas, and tool outputs. Secrets stay inside Lambda/SSM/MCPClient. |
| *"Registering a tool means it will always be called."* | **False.** Registering a tool only makes it *visible* to the FM. The FM may call 0, 1, or multiple tools depending on the prompt. |
| *"Strands is a managed AWS service like Bedrock."* | **False.** Strands is an open-source Python SDK running inside your compute (Lambda, ECS, or AgentCore Runtime). |
| *"A model-supplied argument (like `user_id`) is trusted."* | **False.** Treat LLM arguments and tool outputs as untrusted; always enforce identity and authorization in backend code. |

---

## 2. Amazon Bedrock AgentCore — All 7 Components Explained

**Amazon Bedrock AgentCore** is AWS's modular, framework-agnostic infrastructure platform for running agents in production. You **do not** have to adopt all 7 components at once — you can pick only the ones your project needs (as we do in this lab!).

```mermaid
flowchart TB
    Dev["Your Agent Code\n(Strands / LangGraph / CrewAI)"]
    subgraph AgentCore["Amazon Bedrock AgentCore (Modular Platform)"]
        RT["1. Runtime\nServerless microVM hosting"]
        GW["2. Gateway\nManaged MCP server + JWT auth"]
        MEM["3. Memory\nShort-term, long-term & episodic"]
        ID["4. Identity\nInbound/Outbound OAuth & IAM"]
        OBS["5. Observability\nOpenTelemetry traces & metrics"]
        CI["6. Code Interpreter\nSandboxed Python/data execution"]
        BR["7. Browser\nManaged cloud headless browser"]
    end
    Dev --- AgentCore
```

| # | Component | What It Does | Used in This Lab? |
|---|---|---|---|
| **1** | **AgentCore Runtime** | Serverless, microVM-isolated hosting purpose-built for agents: supports long-running workflows, streaming, VPC/PrivateLink, and Agent-to-Agent (A2A) protocols. | **Planned (Phase 5)** — compare against AWS Lambda |
| **2** | **AgentCore Gateway** | Managed MCP server endpoint that wraps AWS Lambdas and APIs as standardized MCP tools, enforcing JWT/OAuth authorization and IAM target invocation. | **Deployed (Phase 3)** — exposes `attractions` Lambda |
| **3** | **AgentCore Memory** | Managed short-term (session), long-term (user preferences/facts), and episodic memory without building custom DynamoDB/S3 state logic. | **Planned (Phase 4)** — compare against `S3SessionManager` |
| **4** | **AgentCore Identity** | Centralized inbound & outbound identity broker (OAuth 2.0, API keys, acting on behalf of end users across third-party tools like Slack, GitHub, Salesforce). | **Conceptually covered (Phase 3/7)** — Cognito M2M vs. Human Auth |
| **5** | **AgentCore Observability** | OpenTelemetry-compatible tracing across model cycles, tool calls, memory lookups, and latency — integrates with CloudWatch, Datadog, Dynatrace. | **Planned (Phase 8)** — alongside CloudWatch & custom metrics |
| **6** | **AgentCore Code Interpreter** | Isolated sandbox container pre-loaded with `pandas`, `numpy`, `matplotlib`, etc., so agents can safely write and run Python for data analysis and charts. | *Optional future extension* (currently using deterministic Python `calculate_budget`) |
| **7** | **AgentCore Browser** | Managed, isolated cloud browser allowing agents to navigate JS-heavy web pages safely without exposing your VPC or host machine. | *Optional future extension* |

---

## 3. Project Phases Explained (Step-by-Step)

| Phase | Status | What We Build | What You Learn |
|---|---|---|---|
| **Phase 1: Direct vs. Strands Agent** | **Deployed** | Two private ARM64 Python 3.12 Lambdas (`direct` & `agent`) calling Nova Lite; 3 local Python tools (`flight_search`, `get_weather`, `calculate_budget`). | Difference between raw inference and an agent tool-use loop; IAM least privilege; token/latency baseline. |
| **Phase 2: Managed RAG** | **Deployed** | Private encrypted S3 bucket (6 synthetic travel policies), Titan V2 embeddings, S3 Vectors index, Bedrock Knowledge Base (`H1WDG5T5IU`), `retrieve_knowledge` tool. | Grounding answers in private docs, filename citations, abstention on unsupported queries, prompt-injection hygiene. |
| **Phase 3: AgentCore Gateway (MCP) + Cognito M2M** | **Deployed** | Cognito M2M User Pool + custom scope (`agentic-lab/gateway.invoke`), SSM `SecureString` client secret, AgentCore Gateway (`CUSTOM_JWT`), Attractions Lambda (`list_attractions`). | Decoupling tools via MCP (`tools/list` vs `tools/call`), M2M OAuth vs IAM boundaries, preserving RAG alongside MCP. |
| **Phase 3.5: Verification & Regression Gate** | **Done** | Zero-drift Terraform check, `build.sh` parity for `attractions.zip`, 15 unit tests + 4 live E2E tests (`scripts/test-phase3-mcp.sh`). | Operational discipline: verifying live infra before adding complexity. |
| **Phase 4: Session & Agent Memory** | **Next** | Compare Strands `S3SessionManager` vs. **AgentCore Memory** with server-derived `actor_id` / `session_id`. | Multi-turn context, cross-user isolation, retention/TTL, token growth across turns. |
| **Phase 5: AgentCore Runtime vs. Lambda** | **Planned** | Run the exact same Strands agent on AgentCore Runtime and benchmark against Lambda. | Cold starts, streaming, long-running workflows, operational complexity vs. cost. |
| **Phase 6: Transactional MCP Tools + DynamoDB** | **Planned** | Add `reserve_ticket` & `cancel_ticket` backed by DynamoDB with conditional writes and idempotency keys. | Safe AI mutations: never trusting LLM-supplied user IDs, explicit confirmation, preventing double-bookings. |
| **Phase 7: Web & API Layer (Human Auth)** | **Planned** | Separate Cognito Human User Pool, API Gateway HTTP API (JWT authorizer), private S3 + CloudFront (OAC) UI. | Separating human identity from M2M workload identity end-to-end. |
| **Phase 8: Benchmarks, Discovery Scaling & FinOps** | **Planned** | Controlled benchmark suite, AWS Budgets alerts, CloudWatch alarms, optional selective/semantic tool discovery. | Measuring cost per successful task, optimizing tool schemas, production observability. |

---

## 4. FinOps Comparison & Cost Engineering

### 4.1 Live Measurements from Your Lab (20 December 2026)

| Workload Pattern | Model Cycles | Input Tokens | Output Tokens | Total Tokens | Latency | Relative Token Cost vs. Direct |
|---|---:|---:|---:|---:|---:|---:|
| **Direct Bedrock (`direct` Lambda)** | 1 | 31 | 22 | **53** | 584 ms | **1× (baseline)** |
| **Agent + RAG Abstention** | 2 | 2,150 | 59 | **2,209** | 2,655 ms | **~42×** |
| **Agent + Gateway MCP (`list_attractions`)** | 2 | 1,969 | 86 | **2,055** | 3,379 ms | **~39×** |
| **Agent + RAG + Budget + MCP (Combined)** | 3 | 4,064 | 448 | **4,512** | 4,906 ms | **~85×** |

> [!TIP]
> **Why did tokens jump 39×–85×?** On **every** agent cycle, Bedrock receives the full system prompt + all 5 tool schemas + previous tool outputs as **input tokens**. A 3-cycle agent pays for that context **3 times**.

### 4.2 Idle (Fixed) vs. Variable (Per-Request) Cost by Phase

| Phase / Architecture | Idle Cost (When Unused) | Main Variable Cost Drivers | FinOps Verdict |
|---|---|---|---|
| **Phase 1: Direct Bedrock + Lambda** | **~\$0/mo** (7-day logs only) | Bedrock input/output tokens + tiny Lambda GB-s | Cheapest possible pattern; ideal for simple Q&A, classification, summarization. |
| **Phase 1: Strands Agent on Lambda** | **~\$0/mo** | Multi-cycle input tokens (system prompt + tool schemas × cycles) + 1 GB Lambda duration | Great balance for 1–10 local tools with intermittent traffic. |
| **Phase 2: Bedrock KB + S3 Vectors** | **Near \$0/mo** (pennies for S3 + S3 Vectors storage) | Embedding ingestion (one-time per doc update) + `Retrieve` queries + extra retrieved tokens in prompt | **Huge FinOps win** over OpenSearch Serverless (which costs hundreds of \$/mo idle!). |
| **Phase 3: AgentCore Gateway + Cognito M2M + SSM** | **Near \$0/mo** (SSM Standard is free; Cognito M2M / Gateway pay-per-use) | Gateway MCP requests (`tools/list` + `tools/call`) + Cognito M2M token requests + remote tool schema tokens | Low overhead for lab; watch `tools/list` frequency and catalog size in high-volume prod. |
| **Phase 4: S3 Memory vs. AgentCore Memory** | **Near \$0/mo** (S3 storage + lifecycle expiry) | S3 GET/PUT vs. AgentCore Memory events/retrievals + **growing conversation history tokens** | Biggest hidden cost is **token growth per turn** — always summarize or window conversation history! |
| **Phase 5: Lambda vs. AgentCore Runtime** | Serverless pay-per-use (both scale to zero) | Lambda GB-seconds vs. Runtime active vCPU/memory session time | Lambda is cheaper/simpler for short (<60s) bursts; Runtime wins for long-running sessions, streaming, or heavy isolation. |

### 4.3 Five Golden FinOps Rules for Agentic AI
1. **Route before you reason:** Don't send a simple FAQ to a 5-tool MCP agent. Use a cheap classifier or direct Bedrock call when no tools are needed.
2. **Bound tool schemas & outputs:** Keep tool descriptions concise and cap returned payloads (e.g., top 3 RAG chunks, not 20). If a catalog exceeds ~15–20 tools, benchmark deterministic routing or semantic preselection.
3. **Cap cycles & tokens:** Always set `max_tokens`, Lambda timeouts, and a maximum tool-cycle budget to prevent runaway agent loops.
4. **Choose serverless vector storage:** S3 Vectors avoids ~\$350–\$700/month of idle OpenSearch Serverless OCU charges for dev/lab/small-scale RAG.
5. **Put guardrails on spend:** Configure **AWS Budgets** alerts (remember: alerts notify you, they do not hard-stop spending) and short CloudWatch log retention (7 days in dev).

---

## 5. Architecture Decision Guide: Direct Bedrock vs. Strands on Lambda vs. AgentCore

### Is AgentCore Recommended — and For Which Projects?

**Yes — selectively.** AgentCore is designed to eliminate undifferentiated heavy lifting when moving agents from prototype to **enterprise production**, *not* to replace simple API calls. Because AgentCore is modular, adopt each component only when its trigger condition is met:

| Scenario / Project Type | Recommended Pattern | Why? |
|---|---|---|
| Summarization, translation, classification, simple Q&A, structured JSON extraction | **Direct Bedrock API only** (Lambda / App → Bedrock Converse) | 1 model call, lowest latency (<1s), ~40–85× fewer tokens than an agent, simplest IAM. |
| Single-team assistant with 2–5 internal Python tools & short (<60s) requests | **Strands Agent on AWS Lambda** (no AgentCore needed yet) | Scales to zero, familiar Terraform/Lambda ops, zero extra gateway latency. |
| Multiple teams sharing tools, or exposing legacy APIs/Lambdas to multiple agents | **Add AgentCore Gateway (MCP)** | Standardized MCP discovery/invocation + centralized JWT auth + IAM isolation. |
| Multi-turn assistant needing long-term user preferences or cross-session recall | **Add AgentCore Memory** | Avoids hand-rolling summarization, vector memory, and session TTL tables. |
| Long-running (>15 min Lambda limit), streaming, multi-agent (A2A), or strict per-session microVM isolation | **Add AgentCore Runtime** | Lambda times out at 15 min and shares execution environments; Runtime gives isolated microVMs. |
| Agents acting on behalf of end users in SaaS tools (Jira, GitHub, Salesforce, Google) | **Add AgentCore Identity** | Manages complex 3-legged OAuth token vaults & scoped delegation safely. |
| Data-analysis agents writing code or web-research agents browsing live JS sites | **Add AgentCore Code Interpreter / Browser** | Never run LLM-generated code or headless browsers inside your main Lambda/VPC! |

> [!IMPORTANT]
> **Rule of Thumb:** Start with **Direct Bedrock** → upgrade to **Strands on Lambda** when you need dynamic tool selection → add **specific AgentCore modules** (Gateway, Memory, Runtime, Identity, Observability) as your security, multi-team, or session-duration requirements demand them.

---

## 6. Official AWS Workshops, Labs & Reference Repositories

### Official Documentation
- **Amazon Bedrock AgentCore Developer Guide:** https://docs.aws.amazon.com/bedrock-agentcore/latest/devguide/what-is-bedrock-agentcore.html
- **Strands Agents SDK Documentation:** https://strandsagents.com/
- **Amazon Bedrock Converse API Reference:** https://docs.aws.amazon.com/bedrock/latest/APIReference/API_runtime_Converse.html
- **Model Context Protocol (MCP) Specification:** https://modelcontextprotocol.io/
- **Amazon Bedrock Pricing:** https://aws.amazon.com/bedrock/pricing/
- **AWS Lambda Pricing:** https://aws.amazon.com/lambda/pricing/
- **Terraform AWS Provider Docs:** https://registry.terraform.io/providers/hashicorp/aws/latest/docs

### Official AWS Hands-On Workshops & GitHub Labs
1. **[aws-samples/sample-strands-agents-hands-on-workshop](https://github.com/aws-samples/sample-strands-agents-hands-on-workshop)**  
   Modular notebook-based workshop building a production customer-service agent layer by layer with Strands Agents SDK and deploying to AgentCore Runtime.
2. **[aws-samples/sample-aws-agentic-ai-workshop](https://github.com/aws-samples/sample-aws-agentic-ai-workshop)**  
   100/200-level workshop progressing from a basic single-agent loop with Strands to a managed, observable deployment on Bedrock AgentCore.
3. **[aws-samples/sample-getting-started-with-strands-agents-course](https://github.com/aws-samples/sample-getting-started-with-strands-agents-course)**  
   Structured learning course covering Bedrock integration, MCP/A2A protocols, and agent evaluation.
4. **[aws-samples/sample-strands-agent-with-agentcore](https://github.com/aws-samples/sample-strands-agent-with-agentcore)**  
   Enterprise end-to-end reference architecture using **Terraform** + Strands + AgentCore (Runtime, Memory, Gateway MCP, Code Interpreter, Browser, Identity).
5. **[awslabs/agentcore-samples](https://github.com/awslabs/agentcore-samples)**  
   Official granular code samples for every AgentCore service (Gateway, Runtime, Memory, Identity, Observability, Code Interpreter, Browser).
