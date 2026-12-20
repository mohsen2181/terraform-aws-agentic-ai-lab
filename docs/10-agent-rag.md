# Phase 2B — Agent RAG integration
Status: standalone retrieval validated (5/5 rank-one results); agent integration pending deployment.

Strands calls Bedrock Retrieve using the existing agent role with an additional policy scoped to one KB. The direct Lambda is unchanged. The retrieval tool returns up to three passages with filenames; scores are not confidence probabilities. The model generates source references, which must be checked against evidence; they are not independently verified citations. No raw tool traces are returned. The thinking-tag filter is defense in depth, not a guarantee of output safety. No hard model-cycle cap is implemented; Lambda timeout remains the outer bound.

Acceptance: cancellation USD 25, missing pet policy acknowledged, hotel USD 170 below USD 180 before taxes, flight USD 550 below approval threshold USD 650, remaining USD 440 excluding taxes. Verify tool names and sources. Reconcile Terraform. No public endpoint is introduced.

Rollback: restore previous handler and main.tf and agent ZIP from private backup, remove added IAM policy file, review Terraform plan and apply only approved changes. Retain KB and documents.
