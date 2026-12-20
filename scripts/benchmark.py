import argparse,json,subprocess,time,tempfile,pathlib
p=argparse.ArgumentParser();p.add_argument('--region',default='us-east-1');p.add_argument('--prefix',default='agentic-lab-dev');p.add_argument('--repeat',type=int,default=1);a=p.parse_args()
scenarios=['What airlines serve Seattle in the demo catalog?','What is the weather in Seattle?','I have $800, flights cost $350 and accommodation $250. What remains?','Find Seattle flights, weather and remaining budget from $800 after $350 flights and $250 accommodation.']
for prompt in scenarios:
 for mode in ('direct','agent'):
  for _ in range(a.repeat):
   with tempfile.TemporaryDirectory() as d:
    path=pathlib.Path(d)/'result.json';start=time.monotonic()
    meta=subprocess.run(['aws','lambda','invoke','--region',a.region,'--function-name',a.prefix+'-'+mode,'--cli-binary-format','raw-in-base64-out','--cli-read-timeout','150','--payload',json.dumps({'prompt':prompt}),str(path)],capture_output=True,text=True,check=True)
    print(json.dumps({'mode':mode,'prompt':prompt,'wall_ms':round((time.monotonic()-start)*1000),'metadata':json.loads(meta.stdout),'result':json.loads(path.read_text())},default=str),flush=True)
