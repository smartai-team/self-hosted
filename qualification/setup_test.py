"""Loopback tests. Never contact a provider, invoke Docker or use the owner's settings."""
import http.client
import importlib.util
import json
import os
from pathlib import Path
import tempfile
import threading
import time
import unittest
from unittest.mock import patch

spec = importlib.util.spec_from_file_location("wizard", Path(__file__).resolve().parents[1] / "deploy/setup.py")
wizard = importlib.util.module_from_spec(spec)
spec.loader.exec_module(wizard)


class SetupTests(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.folder = Path(folder.name)
        self.file = self.folder / '.env'
        self.server = wizard.Setup(self.folder, 'unix:///private/test.sock')
        thread = threading.Thread(target=self.server.serve_forever, args=(0.01,), daemon=True)
        thread.start()
        self.addCleanup(self.server.server_close)
        self.addCleanup(self.server.shutdown)
        self.headers = {'Content-Type': 'application/json', 'Origin': self.server.origin, 'X-Setup': self.server.token}
        self.data = {'model': 'openai/gpt-4.1-mini', 'key': 'sk-' + 'x'*34, 'password': 'my mock password'}
        self.check = self.mock('check_key', None)
        self.stack = self.mock('launch', True)

    def mock(self, name, result):
        helper = patch.object(wizard, name, return_value=result)
        self.addCleanup(helper.stop)
        return helper.start()

    def test_unknown_arguments_cannot_start_setup(self):
        with patch('sys.argv', ['setup.py', '--unknown']), patch.object(wizard, 'docker') as docker:
            with self.assertRaisesRegex(SystemExit, 'Usage'):
                wizard.main()
            docker.assert_not_called()
        self.assertFalse(self.file.exists())

    def test_host_folder_before_compose(self):
        shared = self.folder / 'workspace'
        self.server.start_stack()
        self.stack.assert_called_once()
        self.assertEqual(shared.stat().st_mode & 0o777, 0o755)
        shared.chmod(0o700)
        (shared / 'brief.md').write_text('preserve')
        self.server.start_stack()
        self.assertEqual(shared.stat().st_mode & 0o777, 0o700)
        self.assertEqual((shared / 'brief.md').read_text(), 'preserve')
        with patch.object(os, 'access', return_value=False):
            self.server.start_stack()
        self.assertEqual(self.stack.call_count, 2)
        self.assertEqual(self.server.state, 'failed')

    def test_unreadable_container_mount_does_not_report_ready(self):
        module = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(module)
        with patch.object(module, 'docker', side_effect=['', OSError()]) as command:
            self.assertFalse(module.launch('project','unix:///test'))
            self.assertIn('exec', command.call_args.args[0])
            self.assertIn('workspace', command.call_args.args[0])

    def test_multiple_keys_stay_on_the_workspace_and_reject_duplicate_destinations(self):
        self.data['extra']={'openai':self.data['key']}
        self.assertEqual(self.request()[0],400)
        self.data['extra']={'anthropic':self.data['key']}
        self.assertEqual(self.request()[0],400)
        self.data['extra']={'not-a-provider':'x'*30}
        self.assertEqual(self.request()[0],400)
        self.check.assert_not_called()
        self.data['extra']={'anthropic':'sk-ant-'+'a'*34,'google':'AIza'+'b'*32}
        self.assertEqual(self.request()[0],202)
        text=self.file.read_text()
        self.assertEqual(self.check.call_count,3)
        self.assertIn('SAT_AGENT_ANTHROPIC_API_KEY=',text)
        self.assertIn('SAT_AGENT_GEMINI_API_KEY=',text)
        self.assertNotIn('\nANTHROPIC_API_KEY=',text)
        self.assertIn('SAT_GATEWAY_MODEL=openai/gpt-4.1-mini',text)

    def request(self, path='/install', headers=None):
        client = http.client.HTTPConnection(wizard.HOST, self.server.server_port, timeout=3)
        self.addCleanup(client.close)
        client.request('POST', path, json.dumps(self.data), self.headers | (headers or {}))
        response = client.getresponse()
        content = response.read()
        if response.status == 202:
            deadline = time.monotonic() + 3
            while self.server.state == 'starting' and time.monotonic() < deadline:
                time.sleep(.01)
            self.assertNotEqual(self.server.state, 'starting')
        for secret in (self.data['key'], self.data['password'], self.server.token):
            if secret: self.assertNotIn(secret.encode(), content)
        return response.status, content

    def test_boundary(self):
        for change in ({'Host':'other.test'}, {'X-Setup':'wrong'}, {'Origin':'https://other.test'},
                       {'Content-Type':'text/plain'}):
            self.assertEqual(self.request(headers=change)[0], 403)
        self.server.deadline = 0
        self.assertEqual(self.request()[0], 403)
        self.assertFalse(self.file.exists())
        self.check.assert_not_called()

    def test_one_install(self):
        self.assertEqual(self.request()[0], 202)
        contents = self.file.read_text()
        self.assertEqual(os.stat(self.file).st_mode & 0o777, 0o600)
        self.assertNotIn(self.data['password'], contents)
        self.assertIn('SAT_OWNER_TOKEN=sat-scrypt-v1.', contents)
        self.assertIn('OPENAI_API_KEY=' + self.data['key'], contents)
        self.assertEqual(self.request()[0], 409)
        self.assertEqual(json.loads(self.request('/status')[1])['state'], 'ready')
        self.stack.assert_called_once()
        self.check.assert_called_once()

    def test_busy_port_and_retry_keep_same_project_and_private_settings(self):
        import socket
        with socket.socket() as busy:
            busy.bind((wizard.HOST, 0))
            busy.listen()
            current = busy.getsockname()[1]
            with patch.object(wizard, 'PORT', current):
                self.stack.return_value = False
                self.assertEqual(self.request()[0], 202)
                port = json.loads(self.request('/status')[1])['port']
                self.assertNotEqual(port, current)
                saved = self.file.read_bytes()
                self.assertTrue(f'SAT_PORT={port}'.encode() in saved.splitlines())
                self.stack.return_value = True
                self.assertEqual(self.request('/retry')[0], 202)
                self.assertEqual(json.loads(self.request('/status')[1])['port'], port)
                self.assertEqual(self.stack.call_args.args[3], port)
                self.assertEqual(self.file.read_bytes(), saved)
                self.assertEqual(busy.getsockname()[1], current)
        for bad in ('', '0', '80', '3780:42', '65536', '03780', '3780/tcp'):
            with self.assertRaises(ValueError):
                wizard.saved_port(bad)

    def test_restricted_checkout_keeps_original_modes_and_credentials_private(self):
        root = self.folder.resolve()
        private = root / '.env'
        private.write_text('must stay private')
        private.chmod(0o600)
        for relative in wizard.ASSETS:
            path = root / relative
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_text(relative)
            path.chmod(0o600)
        before = os.umask(0o077)
        try:
            first = wizard.prepare_assets(root, root)
            self.assertEqual(first, wizard.prepare_assets(root, root))
            path.write_text('updated')
            self.assertNotEqual(first, wizard.prepare_assets(root, root))
            path.write_text(relative)
            self.assertEqual(first, wizard.prepare_assets(root, root))
        finally:
            os.umask(before)
        bind = root / '.sat-bind'
        self.assertEqual(bind.stat().st_mode & 0o777, 0o700)
        self.assertEqual(len(list(bind.iterdir())), len(wizard.ASSETS))
        for relative in wizard.ASSETS:
            path = root / relative
            self.assertEqual(path.stat().st_mode & 0o777, 0o600)
            self.assertEqual((bind / path.name).stat().st_mode & 0o777, 0o444)
            self.assertEqual((bind / path.name).read_text(), relative)
        path.unlink()
        path.symlink_to(private)
        with self.assertRaises(OSError):
            wizard.prepare_assets(root, root)
        self.assertEqual(private.stat().st_mode & 0o777, 0o600)
        self.assertEqual(private.read_text(), 'must stay private')

    def test_reject_external_asset_directory(self):
        (self.folder / '.sat-bind').symlink_to(self.folder)
        with self.assertRaises(OSError):
            wizard.prepare_assets(self.folder)

    def test_no_overwrite(self):
        self.file.symlink_to(self.folder / 'not-created')
        self.assertEqual(self.request()[0], 409)
        self.assertTrue(self.file.is_symlink())
        self.assertFalse(self.file.exists())
        self.stack.assert_not_called()

    def test_no_injection(self):
        self.data['key'] += '\nSAT_PORT=3999'
        self.assertEqual(self.request()[0], 400)
        self.assertFalse(self.file.exists())
        self.check.assert_not_called()

    def test_denied_key_can_be_replaced(self):
        self.check.return_value = 'access'
        self.assertEqual(self.request()[0], 422)
        self.assertFalse(self.file.exists())
        self.stack.assert_not_called()
        self.check.return_value = None
        self.stack.return_value = False
        self.assertEqual(self.request()[0], 202)
        self.assertEqual(json.loads(self.request('/status')[1])['state'], 'failed')
        self.assertEqual(self.request()[0], 409)
        self.stack.assert_called_once()

    def test_retry_uses_original_endpoint_and_project(self):
        self.stack.return_value = False
        self.assertEqual(self.request()[0], 202)
        self.assertEqual(json.loads(self.request('/status')[1])['state'], 'failed')
        saved = self.file.read_bytes()
        self.stack.return_value = True
        self.assertEqual(self.request('/retry')[0], 202)
        self.assertEqual(json.loads(self.request('/status')[1])['state'], 'ready')
        self.assertEqual(self.stack.call_args_list[0], self.stack.call_args_list[1])
        self.assertEqual(self.stack.call_args.args[1], 'unix:///private/test.sock')
        self.assertEqual(self.request('/retry')[0], 409)
        self.assertEqual(self.file.read_bytes(), saved)

    def test_docker_command_keeps_local_socket_and_ignores_exported_settings(self):
        with patch.dict(os.environ, {'OPENAI_API_KEY':'wrong', 'COMPOSE_PROJECT_NAME':'other',
                                     'DOCKER_CONTEXT':'another'}), patch.object(wizard.subprocess, 'run') as run:
            run.side_effect = OSError
            module = importlib.util.module_from_spec(spec)
            spec.loader.exec_module(module)
            with self.assertRaises(OSError):
                module.launch('sat-test', 'unix:///private/test.sock')
            cmd = run.call_args.args[0]
            self.assertEqual(cmd[:4], ['docker', '--host', 'unix:///private/test.sock', 'compose'])
            self.assertEqual(cmd[cmd.index('--project-name')+1], 'sat-test')
            self.assertFalse({'DOCKER_CONTEXT','OPENAI_API_KEY','COMPOSE_PROJECT_NAME'} & run.call_args.kwargs['env'].keys())

    def test_cross_provider_keys_and_unlisted_models_never_leave_device(self):
        for model, key in [('openai/gpt-4.1-mini', 'sk-ant-'), ('openai/gpt-4.1-mini', 'sk-or-'),
                           ('google/gemini-4-neon', 'sk-'), ('https://example.com', 'sk-'),
                           ('moonshot/kimi-k3', 'sk-proj-'), ('google/gemini-4-neon', 'abcd.'),
                           ('anthropic/claude-sonnet-5-5', 'sk-ant-oat01-'),
                           ('openrouter/other/unknown', 'sk-or-')]:
            self.data.update(model=model, key=key+'x'*24)
            self.assertEqual(self.request()[0], 400)
        self.check.assert_not_called()
        self.assertFalse(self.file.exists())

    def test_non_openai_selects_all_three(self):
        self.data.update(model='google/gemini-4-neon', key='AIza'+'x'*26)
        self.assertEqual(self.request()[0], 202)
        self.assertEqual(json.loads(self.request('/status')[1])['model'], self.data['model'])
        self.assertEqual(self.stack.call_args.args[2], 'compose.yaml')
        saved = self.file.read_text()
        self.assertIn('GEMINI_API_KEY='+self.data['key'], saved)
        self.assertIn('SAT_HERMES_PROVIDER=gemini', saved)
        self.assertIn('SAT_GATEWAY_MODEL=google/gemini-4-neon', saved)
        self.assertIn('SAT_CLAW_KEY_NAME=GEMINI_API_KEY', saved)
        self.assertIn('HERMES_API_KEY', saved)
        self.assertIn('OPENCLAW_GATEWAY_TOKEN', saved)
        self.assertNotIn('OPENAI_API_KEY', saved)

    def test_plan_has_gateways_without_provider_keys(self):
        self.data.update(model='chatgpt/plan')
        self.assertEqual(self.request()[0],400)
        self.data['key']=''
        self.assertEqual(self.request()[0],202)
        self.check.assert_not_called()
        self.assertEqual(self.stack.call_args.args[2],'compose.yaml')
        saved=self.file.read_text()
        self.assertIn('SAT_CHATGPT_SECRET=',saved)
        self.assertIn('SAT_GATEWAY_MODEL=sat/owner-plan',saved)
        self.assertNotIn('OPENAI_API_KEY', saved)
        self.assertIn('HERMES_API_KEY', saved)
        self.assertIn('OPENCLAW_GATEWAY_TOKEN', saved)

    def test_catalog_destinations_and_headers(self):
        cases = {
            'google': ('AIza', 'generativelanguage.googleapis.com', 'x-goog-api-key'),
            'anthropic': ('sk-ant-', 'api.anthropic.com', 'x-api-key'),
            'openai': ('sk-', 'api.openai.com', 'Authorization'),
            'moonshot': ('sk-', 'api.moonshot.ai', 'Authorization'),
            'zai': ('abcd.', 'api.z.ai', 'Authorization'),
            'xai': ('xai-', 'api.x.ai', 'Authorization'),
            'openrouter': ('sk-or-', 'openrouter.ai', 'Authorization'),
        }
        opts = wizard.providers.options()
        self.assertEqual({p['id'] for p in opts}, set(cases))
        for item in opts:
            provider = item['id']
            prefix, host, header = cases[provider]
            key = prefix + 'a'*32
            self.assertTrue(item['models'])
            for model_id in item['models']:
                name = model_id.split('/', 1)[1]
                with self.subTest(model=model_id), patch.object(wizard.http.client, 'HTTPSConnection') as conn:
                    client = conn.return_value
                    reply = client.getresponse.return_value
                    reply.status = 200
                    body = {'data': [{'id': name}]}
                    if provider == 'google':
                        body = {'name': 'models/'+name}
                    elif provider == 'openrouter':
                        body = {'data': {'label': 'test'}}
                    elif provider in ('openai','anthropic'):
                        body = {'id': name}
                    reply.read.return_value = json.dumps(body).encode()
                    self.assertIsNone(wizard.providers.check_key(key, model_id))
                    conn.assert_called_once_with(host, timeout=12)
                    method, path = client.request.call_args.args
                    self.assertEqual(method, 'GET')
                    self.assertNotIn(key, path)
                    self.assertEqual(client.request.call_args.kwargs['headers'][header],
                                     ('Bearer ' if header == 'Authorization' else '') + key)
                    reply.read.return_value = b'{}'
                    self.assertEqual(wizard.providers.check_key(key, model_id), 'access')

    def test_no_redirect_or_inference(self):
        with patch.object(wizard.http.client, 'HTTPSConnection') as connection:
            # Use the unmocked function from a clean module.
            module = importlib.util.module_from_spec(spec)
            spec.loader.exec_module(module)
            client = connection.return_value
            response = client.getresponse.return_value
            response.status = 302
            self.assertEqual(module.check_key(self.data['key']), 'network')
            connection.assert_called_once_with('api.openai.com', timeout=12)
            client.request.assert_called_once()
            self.assertEqual(client.request.call_args.args, ('GET', '/v1/models/gpt-4.1-mini'))
            response.status = 200
            response.read.return_value = b'{"id": "another-model"}'
            self.assertEqual(module.check_key(self.data['key']), 'access')
            response.read.return_value = b'{"id": "gpt-4.1-mini"}'
            self.assertIsNone(module.check_key(self.data['key']))


if __name__ == '__main__':
    unittest.main()
