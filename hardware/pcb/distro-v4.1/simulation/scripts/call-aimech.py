import json,urllib.request,pathlib,sys
p=json.loads((pathlib.Path.home()/'Library/Application Support/AIMech/mcp-endpoint.json').read_text())['port']
r=urllib.request.Request(f'http://127.0.0.1:{p}/mcp',json.dumps({'jsonrpc':'2.0','id':1,'method':'tools/call','params':{'name':sys.argv[1],'arguments':json.loads(sys.argv[2]) if len(sys.argv)>2 else {}}}).encode(),{'Content-Type':'application/json'})
x=json.load(urllib.request.urlopen(r,timeout=240));print(json.dumps(x,ensure_ascii=False))
