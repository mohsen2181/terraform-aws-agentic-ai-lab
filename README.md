# AWS Agentic AI Lab (`terraform-aws-agentic-ai-lab`)

An end-to-end, Terraform-managed **AWS Agentic AI engineering lab** using a synthetic travel assistant (**FlexLab**) to build, test, and benchmark modern agentic architectures on AWS:

- **Phase 1 — Direct Bedrock vs. Strands Agent:** Compare direct Amazon Bedrock Converse inference against a Strands Agents SDK Lambda with local Python tools (`flight_search`, `get_weather`, `calculate_budget`).
- **Phase 2 — Managed RAG (Bedrock Knowledge Bases + S3 Vectors):** Add synthetic travel policy documents in private encrypted S3, Titan Text Embeddings V2, S3 Vectors, and a scoped `retrieve_knowledge` tool (`bedrock:Retrieve`).
- **Phase 3 — AgentCore Gateway (MCP) + Cognito M2M:** Expose a backend `attractions` Lambda as a remote MCP server via **Amazon Bedrock AgentCore Gateway**, secured with **Amazon Cognito OAuth 2.0 `client_credentials`** (`CUSTOM_JWT`) and **SSM Parameter Store** (`SecureString`).

> **Note:** Flight data, travel policies, and attractions are intentionally synthetic learning examples—not live booking services or real travel advice.

---

## Architecture (Phases 1–3)

```mermaid
flowchart LR
    Caller[AWS CLI / Test Harness] --> Direct[Direct Inference Lambda]
    Caller --> Agent[Strands Agent Lambda]

    Direct --> Bedrock[Amazon Bedrock<br/>Nova Lite]
    Agent --> Bedrock

    Agent --> Local[Local Python Tools<br/>flights, NWS weather, budget]
    Agent --> KB[Bedrock Knowledge Base<br/>S3 + Titan V2 + S3 Vectors]
    Agent --> SSM[SSM Parameter Store<br/>SecureString client secret]
    Agent --> Cognito[Amazon Cognito<br/>OAuth 2.0 M2M JWT]
    Agent -->|MCP Streamable HTTP<br/>tools/list & tools/call| GW[AgentCore Gateway<br/>CUSTOM_JWT Authorizer]
    GW -->|IAM lambda:InvokeFunction| Attractions[Attractions Lambda<br/>list_attractions]
```

### Interactive Walkthrough
Open [`docs/mcp-execution-flow.html`](docs/mcp-execution-flow.html) in any browser for a self-contained, 13-step interactive walkthrough of the Phase 3 MCP request lifecycle (SSM secret retrieval → Cognito OAuth → MCP `initialize` & `tools/list` → Bedrock tool selection → `tools/call` → Gateway IAM routing → Attractions Lambda → final metrics).

---

## Deployed Phases & Terraform Mapping

| Phase | Capability | Key AWS Services | Terraform Files |
|---|---|---|---|
| **Phase 1** | Direct vs. Strands Agent baseline | AWS Lambda (Python 3.12, ARM64), Amazon Bedrock (`us.amazon.nova-lite-v1:0`), IAM, CloudWatch Logs (7-day retention) | [`terraform/main.tf`](terraform/main.tf) |
| **Phase 2** | Managed RAG over synthetic travel policies | Bedrock Knowledge Bases, S3 (private, encrypted), Titan Text Embeddings V2, S3 Vectors | [`terraform/knowledge_base.tf`](terraform/knowledge_base.tf), [`terraform/knowledge_base_iam.tf`](terraform/knowledge_base_iam.tf), [`terraform/knowledge_base_access.tf`](terraform/knowledge_base_access.tf) |
| **Phase 3** | Remote MCP tools via AgentCore Gateway | Bedrock AgentCore Gateway & Target, Cognito User Pool/Domain/Resource Server/M2M Client, SSM Parameter Store (`SecureString`), Attractions Lambda | [`terraform/agentcore_phase3.tf`](terraform/agentcore_phase3.tf) |

---

## Repository Structure

```text
terraform-aws-agentic-ai-lab/
├── terraform/
│   ├── main.tf                       # Phase 1: direct & agent Lambdas, IAM, CloudWatch
│   ├── knowledge_base.tf             # Phase 2: S3 docs, S3 Vectors, Bedrock KB & data source
│   ├── knowledge_base_iam.tf         # Phase 2: KB service role & permissions
│   ├── knowledge_base_access.tf      # Phase 2: scoped bedrock:Retrieve policy for agent
│   ├── agentcore_phase3.tf           # Phase 3: AgentCore Gateway, Cognito M2M, SSM, attractions Lambda
│   ├── terraform.tfvars.example      # Example Terraform variables (never commit real tfvars/secrets)
│   └── .terraform.lock.hcl           # Locked provider versions (AWS provider ~> 6.0)
├── src/
│   ├── direct/handler.py             # Direct Bedrock Converse baseline Lambda
│   ├── agent/
│   │   ├── handler.py                # Strands Agent + local tools + KB retrieval + MCPClient
│   │   ├── travel_tools.py           # flight_search, get_weather (NWS), calculate_budget
│   │   ├── knowledge_tools.py        # Bedrock Knowledge Base Retrieve tool
│   │   └── requirements.txt          # Pinned dependencies (strands-agents, mcp)
│   └── attractions/handler.py        # Backend Lambda exposed via AgentCore Gateway MCP
├── knowledge/                        # Synthetic travel policy Markdown documents for RAG
├── scripts/                          # Build, deploy, ingest, test, benchmark, and destroy scripts
├── tests/                            # Python unit tests (local tools, retrieval, budget)
├── docs/
│   ├── 02-architecture.md            # Full as-built (P1-P3) & target (P4-P7) architecture
│   ├── 04-implementation-plan.md     # Phased end-to-end implementation plan
│   ├── 07-testing.md                 # End-to-end testing & prompt playbook (all memory modes)
│   ├── mcp-execution-flow.html       # Interactive 13-step MCP execution flow diagram
│   ├── 09-knowledge-base.md          # Phase 2 Knowledge Base notes
│   ├── 10-agent-rag.md               # Agent RAG integration notes
│   ├── 11-agentic-ai-engineering-handbook.md # Concepts, AgentCore, FinOps & AWS labs guide
│   └── 12-agent-reliability.md       # Agent reliability & evaluation notes
└── Makefile                          # Convenience targets (build, test, plan, benchmark)
```

---

## Prerequisites

- **AWS CLI v2** (`aws --version`) authenticated to your target AWS account and region (`us-east-1`).
- **Terraform >= 1.6** with AWS provider `~> 6.0`.
- **Python 3.12** (or Python 3 with `pip` capable of fetching `manylinux2014_aarch64` wheels for ARM64 Lambda packaging).
- Bedrock model access enabled for **Amazon Nova Lite** (`us.amazon.nova-lite-v1:0`) and **Titan Text Embeddings V2** in `us-east-1`.

---

## Quick Start

### 1. Configure variables & verify AWS identity
```bash
aws sts get-caller-identity
aws configure get region
cp terraform/terraform.tfvars.example terraform/terraform.tfvars
# Edit terraform/terraform.tfvars as needed (ignored by git)
```

### 2. Run unit tests & build Lambda packages
```bash
./scripts/test.sh
./scripts/build.sh
```

### 3. Plan & apply Terraform
Always inspect the plan before applying:
```bash
cd terraform
terraform fmt -check
terraform validate
terraform plan -out=tfplan-review
terraform apply tfplan-review
```

### 4. Ingest Knowledge Base documents & run end-to-end tests
```bash
./scripts/ingest-knowledge.sh
./scripts/test-rag.sh
./scripts/test-agent-rag.sh
```

### 5. Run benchmarks
```bash
python3 scripts/benchmark.py | tee benchmark.jsonl
```

---

## Security & FinOps Guardrails

- **Least-privilege IAM:** Separate execution roles for Direct Lambda, Agent Lambda, Knowledge Base, AgentCore Gateway, and Attractions Lambda.
- **No secrets in Git:** Cognito M2M client secret is stored in SSM Parameter Store (`SecureString`) and decrypted at runtime. Local Terraform state (`*.tfstate*`), saved plans (`tfplan*`), and `*.tfvars` / `*.tfvars.json` are excluded in `.gitignore`.
- **Identity separation:** Cognito M2M (`client_credentials`) authenticates the **agent workload** to the Gateway; end-user authentication and authorization must remain separate before adding any state-mutating tools.
- **No public endpoints yet:** All Lambda functions are private (invoked via AWS CLI / IAM).
- **Cost awareness:** Calls incur Bedrock, Lambda, S3/S3 Vectors, Knowledge Base, and AgentCore Gateway charges. Configure an AWS Budgets alert in your account; CloudWatch log retention is set to 7 days.

---

## Cleanup

Review the destroy plan carefully and verify your AWS account and region before tearing down:
```bash
./scripts/destroy.sh
```

---

## Roadmap (Next Phases)

- **AgentCore Memory vs. S3 Session Manager:** Compare managed AgentCore Memory against `S3SessionManager` with server-side session/actor isolation.
- **AgentCore Runtime:** Benchmark hosting the Strands agent on AgentCore Runtime vs. AWS Lambda.
- **Transactional MCP Tools:** Add DynamoDB persistence with `reserve_ticket` / `cancel_ticket` tools enforcing verified user identity, explicit confirmation, and idempotency.
- **Web & API Layer:** Add Amazon API Gateway (JWT authorizer), Cognito human user pool, and a private S3 + CloudFront frontend.
- **Selective Tool Discovery & FinOps Benchmarks:** Compare static registration vs. selective/semantic tool discovery for latency, token usage, and answer quality.
