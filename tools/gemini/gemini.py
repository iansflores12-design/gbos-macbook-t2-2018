#!/usr/bin/env python3
# gbOS Gemini client (Linux Toolbox). Keys stay in ~/.config/gbos-gemini/config.json.
#
#   gbos-gemini "pregunta"
#   gbos-gemini --prompt-file /ruta/prompt.txt --out /ruta/respuesta.json
#   echo "texto" | gbos-gemini --out respuesta.json
import json, os, sys, urllib.request, urllib.error

CONFIG = os.environ.get('GEMINI_CONFIG',
                        os.path.join(os.path.expanduser('~'), '.config/gbos-gemini/config.json'))
ENDPOINT = 'https://generativelanguage.googleapis.com/v1beta/models/{model}:generateContent'


def load():
    try:
        with open(CONFIG, 'r', encoding='utf-8') as f:
            c = json.load(f)
    except Exception:
        c = {}
    keys = []
    for name in ('GEMINI_API_KEYS', 'GEMINI_API_KEY', 'GOOGLE_API_KEY'):
        raw = os.environ.get(name, '')
        if raw:
            keys.extend([x.strip() for x in raw.split(',') if x.strip()])
    keys.extend(c.get('api_keys', []))
    models = c.get('models') or ['gemini-2.5-flash', 'gemini-2.5-flash-lite', 'gemini-2.0-flash']
    return list(dict.fromkeys(keys)), list(dict.fromkeys(models)), c


def ask(prompt, model=None, system=None):
    keys, models, c = load()
    if not keys:
        return {'ok': False, 'error': 'No API key configured', 'where': CONFIG}
    todo = [model] if model else models
    last = 'No model response'
    body = {
        'contents': [{'role': 'user', 'parts': [{'text': prompt}]}],
        'generationConfig': {
            'temperature': float(c.get('temperature', 0.2)),
            'maxOutputTokens': int(c.get('max_output_tokens', 2048)),
        },
    }
    if system:
        body['systemInstruction'] = {'parts': [{'text': system}]}
    for candidate in todo:
        for key in keys:
            req = urllib.request.Request(
                ENDPOINT.format(model=candidate),
                data=json.dumps(body, ensure_ascii=False).encode('utf-8'),
                headers={'Content-Type': 'application/json', 'x-goog-api-key': key},
                method='POST')
            try:
                with urllib.request.urlopen(req, timeout=60) as r:
                    d = json.load(r)
                text = ''.join(p.get('text', '')
                               for x in d.get('candidates', [])
                               for p in x.get('content', {}).get('parts', []))
                if text:
                    return {'ok': True, 'model': candidate, 'text': text}
                last = 'Empty response'
            except urllib.error.HTTPError as e:
                last = '{} {}'.format(e.code, e.read().decode('utf-8', 'replace')[:500])
            except Exception as e:
                last = str(e)
    return {'ok': False, 'error': last}


def parse(argv):
    opts, words = {}, []
    i = 0
    while i < len(argv):
        a = argv[i]
        if a in ('--model', '-m') and i + 1 < len(argv):
            opts['model'] = argv[i + 1]; i += 2
        elif a in ('--out', '-o') and i + 1 < len(argv):
            opts['out'] = argv[i + 1]; i += 2
        elif a in ('--prompt-file', '-f') and i + 1 < len(argv):
            opts['file'] = argv[i + 1]; i += 2
        elif a in ('--system', '-s') and i + 1 < len(argv):
            opts['system'] = argv[i + 1]; i += 2
        elif a in ('--help', '-h'):
            print('uso: gbos-gemini [--model M] [--system TEXTO] [--prompt-file F] [--out F] [TEXTO...]')
            sys.exit(0)
        else:
            words.append(a); i += 1
    return opts, words


def main():
    opts, words = parse(sys.argv[1:])
    try:
        if opts.get('file'):
            with open(opts['file'], 'r', encoding='utf-8') as f:
                text = f.read()
        else:
            text = ''
            if not sys.stdin.isatty():
                text = sys.stdin.read()
            if not text.strip():
                text = ' '.join(words)
    except Exception as e:
        text = ''
        res = {'ok': False, 'error': 'No pude leer el prompt: {}'.format(e)}
        out = json.dumps(res, ensure_ascii=False)
        if opts.get('out'):
            with open(opts['out'], 'w', encoding='utf-8') as f:
                f.write(out + '\n')
        else:
            print(out)
        return
    text = text.strip()
    res = ask(text, model=opts.get('model'), system=opts.get('system')) if text \
        else {'ok': False, 'error': 'Prompt vacío'}
    out = json.dumps(res, ensure_ascii=False)
    if opts.get('out'):
        p = opts['out']
        tmp = p + '.tmp'
        with open(tmp, 'w', encoding='utf-8') as f:
            f.write(out + '\n')
        os.replace(tmp, p)
    else:
        print(out)


if __name__ == '__main__':
    main()
