"""Render each browser install using the real Compose CLI, without starting containers."""
import json
import os
from pathlib import Path
import runpy
import subprocess
from tempfile import TemporaryDirectory

root = Path(__file__).resolve().parents[1]
wizard = runpy.run_path(str(root/'deploy/setup.py'))
api = wizard['providers']
hermes = {
    'openai':'openai-api', 'google':'gemini', 'moonshot':'kimi-coding',
    'anthropic':'anthropic', 'xai':'xai', 'zai':'zai', 'openrouter':'openrouter'
}
for model in [*api.MODELS, wizard['PLAN']]:
    provider, name = model.split('/',1)
    with TemporaryDirectory() as temp:
        folder = Path(temp)
        key = 'synthetic-credential-only'
        wizard['save_credentials'](folder, 'disposable-password', key if provider!='chatgpt' else '', model)
        result = subprocess.run(
            ['docker','compose','--env-file',str(folder/'.env'),'config','--format','json'],
            cwd=root, check=True, timeout=15, capture_output=True,
            env={k:os.environ[k] for k in ('PATH','HOME')})
        services = json.loads(result.stdout)['services']
        env = services['workspace']['environment']
        if provider == 'chatgpt':
            assert set(services) == {'workspace'} and env['SAT_CHATGPT_SECRET']
            assert not any(env.get(p.setting) for p in api.PROVIDERS.values())
            continue
        assert set(services) == {'workspace','openclaw','hermes'}
        assert env['SAT_LIGHTWEIGHT_MODEL']==model
        for service in services:
            settings=services[service]['environment']
            setting=api.PROVIDERS[provider].setting
            if service=='hermes':
                assert settings['SAT_HERMES_PROVIDER']==hermes[provider]
                assert settings['SAT_HERMES_MODEL']==name
                if provider=='moonshot':
                    setting='KIMI_API_KEY'
            if service=='openclaw':
                assert settings['SAT_GATEWAY_MODEL']==model
            assert settings[setting]==key and list(settings.values()).count(key)==1
print('Checked all API models across three services and the isolated ChatGPT plan configuration.')
