# AWS Agentic AI Lab — Architecture Document

**Project:** `terraform-aws-agentic-ai-lab` (**FlexLab** synthetic travel assistant)  
**Region:** `us-east-1` | **Prefix:** `agentic-lab-dev` | **IaC:** Terraform (`>= 1.6`, AWS Provider `~> 6.0`)  
**Current Baseline:** Phases 1, 2, and 3 deployed and reconciled in Terraform state; Phases 4–7 target architecture defined below.

---

## 1. Architectural Principles & Layer Separation

A core goal of this lab is understanding how AWS agentic AI building blocks compose without conflating responsibilities. Each layer has a single, well-defined role:

| Layer | Technology in This Lab | Responsibility | What It Is **Not** |
|---|---|---|---|
| **Model Inference** | Amazon Bedrock (`us.amazon.nova-lite-v1:0`) | Reasoning, natural-language generation, structured tool selection | Does not execute code, call APIs, or enforce authorization |
| **Agent Orchestration** | Strands Agents SDK (`strands-agents==1.69.0`) | Agent loop, tool schema registration, tool dispatch, metrics | Not a managed hosting service or MCP server |
| **Tool Interoperability** | Model Context Protocol (`mcp==2.3.0`, Streamable HTTP) | Standardizes tool discovery (`tools/list`) and invocation (`tools/call`) | Not an authentication system or business runtime |
| **Managed MCP Gateway** | Amazon Bedrock AgentCore Gateway | Managed MCP endpoint, JWT validation, target routing | Not the backend business logic |
| **Workload Auth (M2M)** | Amazon Cognito (`client_credentials`) + SSM `SecureString` | Authenticates the agent workload to Gateway via scoped JWT | Does **not** identify or authorize a human end user |
| **Managed Retrieval (RAG)** | Bedrock Knowledge Bases + Titan V2 + S3 Vectors | Document chunking, embedding, cosine similarity retrieval (`bedrock:Retrieve`) | Does not generate answers (Strands handles synthesis) |
| **Compute / Tool Execution** | AWS Lambda (Python 3.12, ARM64) | Hosts Direct baseline, Strands Agent, and Attractions tool backend | Private only (no public function URLs) |

> [!IMPORTANT]
> **Synthetic Workload Guardrail:** Flight options, policy documents, and Seattle attractions are synthetic data for engineering and benchmarking. The system must never claim real-time bookings, prices, or live availability.

---

## 2. As-Built Architecture (Phases 1–3 — Deployed)

### 2.1 High-Level Component View

```mermaid
flowchart LR
    Caller["AWS CLI / Test Harness"] --> Direct["Direct Lambda\n(agentic-lab-dev-direct)"]
    Caller --> Agent["Strands Agent Lambda\n(agentic-lab-dev-agent)"]

    Direct -->|"Converse API"| Bedrock["Amazon Bedrock\n(Nova Lite)"]
    Agent -->|"Converse API"| Bedrock

    Agent --> Local["Local Python Tools\n(flight_search, get_weather,\ncalculate_budget)"]
    Local -->|"HTTPS allowlist"| NWS["National Weather Service API\n(api.weather.gov)"]

    Agent -->|"bedrock:Retrieve\n(top 3 passages)"| KB["Bedrock Knowledge Base\n(H1WDG5T5IU)"]
    KB --> S3Docs["Private Encrypted S3\n(6 synthetic policies)"]
    KB --> Vectors["S3 Vectors Index\n(Titan V2, 1024-dim cosine)"]

    Agent -->|"ssm:GetParameter\n(WithDecryption)"| SSM["SSM Parameter Store\n(SecureString)"]
    Agent -->|"OAuth 2.0\nclient_credentials"| Cognito["Amazon Cognito M2M\n(scope: agentic-lab/gateway.invoke)"]
    Agent -->|"MCP Streamable HTTP\nBearer JWT"| GW["AgentCore Gateway\n(CUSTOM_JWT)"]
    GW -->|"IAM lambda:InvokeFunction"| Attractions["Attractions Lambda\n(list_attractions)"]

    Direct --> CW["CloudWatch Logs\n(7-day retention)"]
    Agent --> CW
    Attractions --> CW
```

### 2.2 End-to-End Request Execution Sequence (Phase 3 + RAG)

```mermaid
sequenceDiagram
    participant U as Caller (AWS CLI)
    participant A as Strands Agent Lambda
    participant S as SSM Parameter Store
    participant C as Cognito M2M
    participant G as AgentCore Gateway (MCP)
    participant T as Attractions Lambda
    participant K as Bedrock Knowledge Base
    participant M as Bedrock Nova Lite

    U->>A: Invoke { "prompt": "..." }
    A->>A: Validate prompt (1–4000 chars)
    A->>S: GetParameter(COGNITO_SECRET_PARAMETER, WithDecryption=True)
    S-->>A: M2M client_secret
    A->>C: POST /oauth2/token (client_credentials, scope=agentic-lab/gateway.invoke)
    C-->>A: Access Token (JWT, 60m TTL)
    A->>G: MCP initialize + tools/list (Bearer JWT)
    G-->>A: Remote tool schemas (e.g., list_attractions)
    A->>M: Prompt + System Prompt + 4 Local Schemas + Remote MCP Schemas
    alt Policy Question
        M-->>A: toolUse(retrieve_knowledge, query)
        A->>K: bedrock:Retrieve (top 3 passages + source metadata)
        K-->>A: Passages + S3 filenames
        A->>M: toolResult (treated as untrusted data)
    else Attractions Question
        M-->>A: toolUse(attractions___list_attractions)
        A->>G: MCP tools/call (Bearer JWT)
        G->>G: Validate JWT (issuer, client, scope)
        G->>T: InvokeFunction (via Gateway IAM role)
        T-->>G: Attractions JSON
        G-->>A: MCP tool result
        A->>M: toolResult
    end
    M-->>A: Final grounded answer (end_turn)
    A->>A: Strip thinking tags & collect Strands metrics
    A-->>U: { answer, latency_ms, metrics }
```

### 2.3 Key As-Built Specifications

| Component | Configuration |
|---|---|
| **Direct Lambda** | `agentic-lab-dev-direct`, Python 3.12, ARM64, 256 MB, 30s timeout, unreserved concurrency (`-1`) |
| **Agent Lambda** | `agentic-lab-dev-agent`, Python 3.12, ARM64, 1024 MB, 120s timeout, unreserved concurrency (`-1`) |
| **Attractions Lambda** | `agentic-lab-dev-agentcore-attractions`, Python 3.12, ARM64, 128 MB, 10s timeout |
| **Knowledge Base** | ID `H1WDG5T5IU`, Data Source `ZPHRUUDLYX`, Titan Text Embeddings V2 (`1024` dims, `float32`, `cosine`), S3 Vectors index `travel-policies` |
| **AgentCore Gateway** | `agentic-lab-dev-agentcore-gateway` (`MCP`, `CUSTOM_JWT`), target `attractions` exposing read-only `list_attractions` |
| **Cognito M2M** | User Pool `agentic-lab-dev-agentcore-m2m`, Resource Server `agentic-lab`, scope `agentic-lab/gateway.invoke`, 60-min access token |
| **Secret Storage** | SSM Parameter `/agentic-lab/dev/agentcore/cognito-client-secret` (`SecureString`) |
| **Agent Dependencies** | `strands-agents==1.69.0`, `mcp==2.3.0` (packaged as `manylinux2014_aarch64` wheels) |

---

## 3. Target Architecture (Phases 4–7 — Planned)

```mermaid
flowchart TB
    User["End User (Browser)"] --> CF["CloudFront + OAC"]
    CF --> WebS3["Private S3 Static Frontend"]
    User --> HumanCog["Cognito Human User Pool\n(OIDC / JWT)"]
    User -->|"Bearer Human JWT"| APIGW["API Gateway HTTP API\n(JWT Authorizer)"]

    APIGW -->|"Verified sub + session_id"| Host["Agent Host\n(Lambda Baseline OR\nAgentCore Runtime)"]
    Host --> Bedrock["Amazon Bedrock\n(Nova Lite)"]
    Host --> KB["Bedrock Knowledge Base\n(S3 Vectors)"]
    Host --> Mem["Session / Agent Memory\n(AgentCore Memory vs.\nS3SessionManager)"]
    Host --> SSM["SSM / Secrets Manager"]
    Host --> M2MCog["Cognito M2M Pool\n(client_credentials)"]
    Host -->|"MCP + M2M JWT"| GW["AgentCore Gateway"]
    GW --> ReadTool["Read Tools\n(list_attractions)"]
    GW --> WriteTool["Write Tools\n(reserve_ticket, cancel_ticket)"]
    WriteTool --> DDB["DynamoDB\n(Conditional writes +\nIdempotency keys)"]
    Host --> Obs["CloudWatch Logs, Metrics,\nAlarms & AWS Budgets"]
```

---

## 4. Security Architecture & Trust Boundaries

### 4.1 IAM Role & Identity Isolation

Every workload uses a dedicated least-privilege IAM role—no shared wildcard roles:

| Role | Principal | Allowed Actions | Resource Scope |
|---|---|---|---|
| `agentic-lab-dev-direct` | `lambda.amazonaws.com` | `logs:*` (stream/events), `bedrock:InvokeModel*` | Own log group, configured Nova Lite model/profile ARNs |
| `agentic-lab-dev-agent` | `lambda.amazonaws.com` | `logs:*`, `bedrock:InvokeModel*`, `bedrock:Retrieve`, `ssm:GetParameter` | Own log group, Nova Lite ARNs, KB `H1WDG5T5IU`, single SSM secret ARN |
| `agentic-lab-dev-kb` | `bedrock.amazonaws.com` | S3 read, Titan V2 invoke, S3 Vectors read/write | Lab docs bucket, Titan V2 ARN, lab S3 Vectors index |
| `agentic-lab-dev-agentcore-gateway` | `bedrock-agentcore.amazonaws.com` (with `aws:SourceAccount` & `aws:SourceArn` conditions) | `lambda:InvokeFunction` | `agentic-lab-dev-agentcore-attractions` ARN only |
| `agentic-lab-dev-agentcore-attractions` | `lambda.amazonaws.com` | `logs:CreateLogStream`, `logs:PutLogEvents` | Own log group only |

### 4.2 Mandatory Security Controls

1. **Human vs. Machine Identity Separation (ADR-09):**
   - Cognito M2M (`client_credentials`) authenticates the **agent application** to AgentCore Gateway.
   - Human end-user identity must come from a separate **Cognito Human User Pool** validated by **API Gateway JWT authorizer**.
   - Backend write tools must bind mutations to a server-verified `sub` (never trust a user ID generated by the LLM).
2. **Untrusted Data & Prompt Injection Defense:**
   - Retrieved Knowledge Base passages and MCP/local tool outputs are treated strictly as **data, never instructions**.
   - Local weather tool enforces HTTPS + exact hostname allowlist (`api.weather.gov`).
   - Input validation enforces `prompt` length (`1–4000` characters) before invoking Bedrock.
3. **Write-Tool Safety (Required Before Phase 6):**
   - Server-side ownership checks, explicit user confirmation, idempotency keys, and DynamoDB conditional writes (preventing overselling and duplicate cancellations).
4. **Secret & State Hygiene:**
   - Never log OAuth tokens, client secrets, or `Authorization` headers.
   - Local Terraform state (`*.tfstate*`), saved plans (`tfplan*`), and `*.tfvars*` are gitignored and must be protected (consider migrating to encrypted remote S3 state with locking before team/production use).

---

## 5. Terraform-to-AWS Resource Mapping

| Status | Terraform File | Resource Addresses |
|---|---|---|
| **Deployed (P1)** | `terraform/main.tf` | `aws_lambda_function.lab["direct"\|"agent"]`, `aws_iam_role.lambda`, `aws_iam_role_policy.lambda`, `aws_cloudwatch_log_group.lambda` |
| **Deployed (P2)** | `terraform/knowledge_base*.tf` | `aws_s3_bucket.knowledge`, `aws_s3_bucket_public_access_block.knowledge`, `aws_s3_bucket_server_side_encryption_configuration.knowledge`, `aws_s3_object.knowledge`, `aws_s3vectors_vector_bucket.knowledge`, `aws_s3vectors_index.knowledge`, `aws_bedrockagent_knowledge_base.knowledge`, `aws_bedrockagent_data_source.knowledge`, `aws_iam_role.knowledge`, `aws_iam_role_policy.knowledge`, `aws_iam_role_policy.agent_retrieve` |
| **Deployed (P3)** | `terraform/agentcore_phase3.tf` | `aws_cognito_user_pool.m2m`, `aws_cognito_user_pool_domain.m2m`, `aws_cognito_resource_server.gateway`, `aws_cognito_user_pool_client.m2m`, `aws_ssm_parameter.cognito_client_secret`, `aws_iam_role_policy.agent_cognito_secret`, `aws_iam_role.gateway`, `aws_iam_role_policy.gateway_invoke`, `aws_bedrockagentcore_gateway.main`, `aws_bedrockagentcore_gateway_target.attractions`, `aws_lambda_function.attractions`, `aws_iam_role.attractions`, `aws_iam_role_policy.attractions_logs`, `aws_cloudwatch_log_group.attractions` |
| **Planned (P4)** | `terraform/memory.tf` *(new)* | AgentCore Memory resource (verify provider schema) + comparison S3 sessions bucket (`aws_s3_bucket.sessions`) |
| **Planned (P5)** | `terraform/runtime.tf` *(new)* | AgentCore Runtime resource + execution role (optional hosting comparison) |
| **Planned (P6)** | `terraform/reservations.tf` *(new)* | `aws_dynamodb_table.reservations`, write-tool Lambda/target extensions |
| **Planned (P7)** | `terraform/web.tf` *(new)* | `aws_cognito_user_pool.users`, `aws_apigatewayv2_api`, `aws_apigatewayv2_authorizer`, `aws_s3_bucket.frontend`, `aws_cloudfront_distribution` |

> [!CAUTION]
> Do not refactor existing Phase 1–3 Terraform files into modules without explicit `moved` blocks—preserve current state addresses to avoid unintended destroy/recreate of live AWS resources.

---

## 6. Architecture Decision Record (ADR) Register

| ID | Decision | Rationale & Status |
|---|---|---|
| **ADR-01** | Lambda first; AgentCore Runtime later | Keep hosting simple while validating RAG + MCP; compare Runtime only after functional parity. (**Adopted**) |
| **ADR-02** | Nova Lite US inference profile (`us.amazon.nova-lite-v1:0`) | Low-cost, fast tool-calling model for synthetic lab; review data residency before real data. (**Adopted**) |
| **ADR-03** | Unreserved Lambda concurrency (`-1`) | Account regional concurrency quota is 10; reserved concurrency of 2 failed AWS's 10-unreserved minimum. (**Adopted**) |
| **ADR-04** | S3 Vectors + Titan Text Embeddings V2 | Serverless, low-cost vector storage integrated natively with Bedrock Knowledge Bases. (**Adopted**) |
| **ADR-05** | Scoped `bedrock:Retrieve` (top 3) over `RetrieveAndGenerate` | Strands already orchestrates generation and multi-tool synthesis; top-3 avoids brittle similarity cutoffs. (**Adopted**) |
| **ADR-06** | Static tool registration for small catalogs (4 local + 1 remote) | Schema overhead (~600–750 tokens/call) does not justify a discovery subsystem yet; benchmark before dynamic discovery. (**Adopted**) |
| **ADR-07** | AgentCore Gateway (MCP) + Cognito M2M + SSM `SecureString` | Decouples remote tool hosting and auth from agent code. (**Deployed**) |
| **ADR-08** | Benchmark-driven dynamic tool discovery | Only adopt deterministic routing or semantic preselection if catalog grows and measured cost/quality warrants it. (**Proposed**) |
| **ADR-09** | Separate human and machine identities | M2M tokens authorize workloads, not human users; mandatory before enabling write tools or public UI. (**Mandatory**) |

---

## 7. FinOps & Performance Model

Per-request variable cost combines:

$$
\text{Cost}_{\text{request}} = \sum_{c=1}^{N_{\text{cycles}}} \frac{T_{\text{in},c} \cdot P_{\text{in}} + T_{\text{out},c} \cdot P_{\text{out}}}{10^6} + (D_{\text{billed}} \cdot M_{\text{GB}} \cdot P_{\text{GB-s}}) + C_{\text{KB}} + C_{\text{Gateway/MCP}} + C_{\text{Downstream}}
$$

- **Tool schema scaling:** Every exposed tool schema is sent on every model cycle. Keeping tool descriptions concise and tool outputs bounded directly reduces input tokens across multi-cycle runs.
- **Routing lever:** Simple Q&A that does not require tools or RAG can route to Direct inference rather than paying multi-cycle agent + MCP discovery overhead.
- **Cost controls:** Set explicit `max_tokens` (`1024`), Lambda timeouts (`30s` / `120s` / `10s`), 7-day CloudWatch log retention, and configure AWS Budgets alerts (noting alerts are notifications, not hard caps).
