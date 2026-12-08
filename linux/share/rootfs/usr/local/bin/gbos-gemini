#!/usr/bin/env python3
import json, os, sys, urllib.request, urllib.error

CONFIG=os.environ.get('GEMINI_CONFIG',os.path.join(os.path.expanduser('~'),'.config/gbos-gemini/config.json'))
ENDPOINT='https://generativelanguage.googleapis.com/v1beta/models/{model}:generateContent'

def load():
    try:
        with open(CONFIG,'r',encoding='utf-8') as f:
            c=json.load(f)
    except Exception:
        c={}
    keys=[]
    for name in ('GEMINI_API_KEYS','GEMINI_API_KEY','GOOGLE_API_KEY'):
        raw=os.environ.get(name,'')
        if raw:
            keys.extend([x.strip() for x in raw.split(',') if x.strip()])
    keys.extend(c.get('api_keys',[]))
    models=c.get('models') or ['gemini-2.5-flash','gemini-2.5-flash-lite','gemini-2.0-flash']
    return list(dict.fromkeys(keys)), list(dict.fromkeys(models)), c

def ask(prompt, model=None):
    keys, models, c=load()
    if not keys:
        return {'ok':False,'error':'No API key configured','where':CONFIG}
    todo=[model] if model else models
    last='No model response'
    body={'contents':[{'role':'user','parts':[{'text':prompt}]}],
          'generationConfig':{'temperature':float(c.get('temperature',0.2))}}
    for candidate in todo:
        for key in keys:
            req=urllib.request.Request(ENDPOINT.format(model=candidate),data=json.dumps(body).encode(),headers={'Content-Type':'application/json','x-goog-api-key':key},method='POST')
            try:
                with urllib.request.urlopen(req,timeout=45) as r:
                    d=json.load(r)
                text=''.join(p.get('text','') for x in d.get('candidates',[]) for p in x.get('content',{}).get('parts',[]))
                if text:
                    return {'ok':True,'model':candidate,'text':text}
                last='Empty response'
            except urllib.error.HTTPError as e:
                last='{} {}'.format(e.code,e.read().decode('utf-8','replace')[:500])
            except Exception as e:
                last=str(e)
    return {'ok':False,'error':last}

if __name=='__main__':
    prompt=' '.join(sys.argv[1:]).strip()
    print(json.dumps(ask(prompt),ensure_ascii=False))
