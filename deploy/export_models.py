"""Export only public FCC model metadata for the mobile app. No redirects or keys."""
import http.client
import json
import os
from pathlib import Path
import tempfile
from urllib.parse import urlsplit

RUN = Path(__file__).resolve().parents[1] / 'run'


def catalog(data):
    models = {}
    for row in data:
        if row.get('owned_by') != 'free-claude-code':
            continue
        key = row.get('id')
        if not isinstance(key, str) or not key or len(key) > 512:
            continue
        label = row.get('display_name')
        models[key] = label if isinstance(label, str) and label else key
    if not models:
        raise ValueError('No FCC models returned; keeping previous catalog')
    return models


def main():
    with (RUN / 'provider.env').open() as config:
        raw = next(line.partition('=')[2].strip() for line in config
                   if line.startswith('LOCMAN_PROVIDER_URL='))
    url = urlsplit(raw)
    if (url.hostname not in ('127.0.0.1', '::1') or url.scheme != 'http'
            or url.path.rstrip('/') != '/v1' or url.username is not None
            or url.query or url.fragment):
        raise ValueError('Expected a local FCC /v1 endpoint')
    conn = http.client.HTTPConnection(url.hostname, url.port, timeout=10)
    try:
        conn.request('GET', '/v1/models')
        result = conn.getresponse()
        if result.status != 200:
            raise ValueError(f'FCC HTTP {result.status}')
        models = catalog(json.loads(result.read(4_000_000))['data'])
    finally:
        conn.close()
    with tempfile.NamedTemporaryFile('w', dir=RUN, delete=False) as out:
        json.dump(models, out, ensure_ascii=False)
    os.replace(out.name, RUN / 'fcc-models.json')
    print(f'FCC: {len(models)} models')


if __name__ == '__main__':
    main()
