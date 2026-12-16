"""The browser chooses a model ID. Provider destinations and credential names are fixed here."""
import http.client
import json
import re
from pathlib import Path
from typing import NamedTuple


class Provider(NamedTuple):
    name: str
    setting: str
    keys: str
    host: str
    lookup: str


PROVIDERS = {
    'openai': Provider('OpenAI', 'OPENAI_API_KEY', 'https://platform.openai.com/api-keys',
                       'api.openai.com', '/v1/models/{}'),
    'anthropic': Provider('Anthropic · Claude', 'ANTHROPIC_API_KEY', 'https://platform.claude.com/settings/keys',
                          'api.anthropic.com', '/v1/models/{}'),
    'google': Provider('Google · Gemini', 'GEMINI_API_KEY', 'https://aistudio.google.com/apikey',
                       'generativelanguage.googleapis.com', '/v1beta/models/{}'),
    'moonshot': Provider('Moonshot · Kimi', 'MOONSHOT_API_KEY', 'https://platform.moonshot.ai/console/api-keys',
                         'api.moonshot.ai', '/v1/models'),
    'xai': Provider('xAI · Grok', 'XAI_API_KEY', 'https://console.x.ai/',
                    'api.x.ai', '/v1/models'),
    'zai': Provider('Z.ai · GLM', 'ZAI_API_KEY', 'https://z.ai/manage-apikey/apikey-list',
                    'api.z.ai', '/api/paas/v4/models'),
    'openrouter': Provider('OpenRouter', 'OPENROUTER_API_KEY', 'https://openrouter.ai/settings/keys',
                           'openrouter.ai', '/api/v1/key'),
}
CATALOG = json.loads((Path(__file__).resolve().parents[2] / 'packages/workspace/runtime/chat-models.json').read_text())
MODELS = ['openai/gpt-4.1-mini', *CATALOG]


def options():
    return [{'id': code, 'name': item.name, 'keys': item.keys,
             'models': [m for m in MODELS if m.startswith(code + '/')]}
            for code, item in PROVIDERS.items()]


def valid_key(provider, key):
    # No dotenv syntax. Reject recognizable keys pasted into another provider's field.
    if not isinstance(key, str) or not re.fullmatch(r'[A-Za-z0-9_.-]{16,480}', key):
        return False
    if key.startswith(('sk-ant-oat', 'sk-admin-', 'eyJ')):
        return False
    for prefix, owner in [('sk-proj-', 'openai'), ('sk-svcacct-', 'openai'),
                          ('sk-or-', 'openrouter'), ('sk-ant-', 'anthropic'),
                          ('xai-', 'xai'), ('AIza', 'google'), ('AQ.', 'google')]:
        if key.startswith(prefix):
            return provider == owner
    if key.startswith('sk-'):
        return provider in ('openai', 'moonshot')
    return provider == 'zai' if '.' in key else provider == 'google'


def check_key(key, model_id='openai/gpt-4.1-mini'):
    if model_id not in MODELS:
        return 'access'
    code, model = model_id.split('/', 1)
    spec = PROVIDERS[code]
    if not valid_key(code, key):
        return 'key'
    headers = {'Authorization': 'Bearer ' + key}
    if code == 'anthropic':
        headers = {'x-api-key': key, 'anthropic-version': '2023-06-01'}
    elif code == 'google':
        headers = {'x-goog-api-key': key}
    client = http.client.HTTPSConnection(spec.host, timeout=12)
    try:
        client.request('GET', spec.lookup.format(model), headers=headers)
        response = client.getresponse()
        if response.status != 200:
            return {401: 'key', 403: 'access', 404: 'access', 429: 'limit'}.get(response.status, 'network')
        body = json.loads(response.read(1024 * 1024))
        if not isinstance(body, dict):
            return 'access'
        if code == 'openrouter':
            # Key introspection verifies the account only. No generation or model entitlement check.
            info = body.get('data')
            if not isinstance(info, dict) or not isinstance(info.get('label'), str):
                return 'access'
            valid = bool(info['label'])
        elif code == 'google':
            valid = body.get('name') == 'models/' + model
        elif code in ('openai', 'anthropic'):
            valid = body.get('id') == model
        else:
            rows = body.get('data')
            valid = isinstance(rows, list) and any(isinstance(r, dict) and r.get('id') == model for r in rows)
        return None if valid else 'access'
    except (OSError, http.client.HTTPException, ValueError, RecursionError):
        return 'network'
    finally:
        client.close()
