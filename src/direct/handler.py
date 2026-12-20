import os, time, boto3
client = boto3.client("bedrock-runtime")
def handler(event, context):
    prompt = event.get("prompt")
    if not isinstance(prompt, str) or not 1 <= len(prompt) <= 4000:
        raise ValueError("prompt must contain 1–4000 characters")
    start = time.monotonic()
    r = client.converse(modelId=os.environ["MODEL_ID"], system=[{"text":"You are a travel assistant. Do not invent live availability, weather or bookings. Clearly disclose missing data."}], messages=[{"role":"user","content":[{"text":prompt}]}], inferenceConfig={"maxTokens":1024,"temperature":0.1})
    return {"answer":"\n".join(x["text"] for x in r["output"]["message"]["content"] if "text" in x),"usage":r.get("usage",{}),"model_calls":1,"latency_ms":round((time.monotonic()-start)*1000)}
