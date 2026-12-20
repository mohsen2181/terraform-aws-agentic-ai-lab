#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
FUNCTION=$(terraform -chdir=terraform output -json functions | python3 -c 'import json,sys; print(json.load(sys.stdin)["agent"])')
python3 - "$FUNCTION" <<'PYTEST'
import json, subprocess, tempfile, sys, re, os
cases=[('cancel','What is the FlexLab cancellation fee 80 hours before departure?'),('unknown','What is the FlexLab pet travel policy?'),('budget','My corporate flight costs USD 550 and my hotel is USD 170 per night before taxes for three nights. My budget is USD 1500. Check flight approval and hotel policy, and calculate remaining budget excluding taxes.'),('combined','My corporate flight costs USD 550 and my hotel is USD 170 per night before taxes for three nights. My budget is USD 1500. Check flight approval and hotel policy, calculate remaining budget excluding taxes, and retrieve Seattle weather. Cite the policy.')]
failed=[]
for name,prompt in cases:
    with tempfile.TemporaryDirectory() as tmp:
        path=tmp+'/result.json'
        meta=json.loads(subprocess.check_output(['aws','lambda','invoke','--region',os.getenv('AWS_REGION','us-east-1'),'--function-name',sys.argv[1],'--cli-binary-format','raw-in-base64-out','--cli-read-timeout','150','--payload',json.dumps({'prompt':prompt}),path]))
        with open(path) as f: r=json.load(f)
    a=r.get('answer','').lower(); tools=set(r.get('metrics',{}).get('tools',[]))
    ok=not meta.get('FunctionError') and bool(a) and not re.search(r'</?(thinking|finalanswer)\b',a) and 'retrieve_knowledge' in tools
    if name=='cancel': ok=ok and bool(re.search(r'\b25\b',a)) and 'cancellation-policy.md' in a
    elif name=='unknown': ok=ok and any(x in a for x in ('not available','not found','no information','no evidence','not provided','not contain','not specified','could not find'))
    else:
        ok=ok and 'calculate_budget' in tools and bool(re.search(r'\b440\b',a)) and not re.search(r'\b780\b',a) and 'corporate-travel-policy.md' in a and 'approval' in a and 'hotel' in a
        if name=='combined': ok=ok and 'get_weather' in tools and any(x in a for x in ('weather','forecast','rain','cloud','sunny'))
    print(name, 'PASS' if ok else 'FAIL', json.dumps(r,ensure_ascii=False),flush=True)
    if not ok: failed.append(name)
if failed: sys.exit('Failed checks: '+', '.join(failed))
PYTEST
