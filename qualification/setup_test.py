"""Loopback tests. Never contact a provider, invoke Docker or use the owner's settings."""
import http.client
import importlib.util
import json
import os
from pathlib import Path
import tempfile
import threading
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
        self.data = {'key': 'sk-' + 'x'*34, 'password': 'my mock password'}
        self.check = self.mock('check_key', None)
        self.stack = self.mock('launch', True)

    def mock(self, name, result):
        helper = patch.object(wizard, name, return_value=result)
        self.addCleanup(helper.stop)
        return helper.start()

    def request(self, path='/install', headers=None):
        client = http.client.HTTPConnection(wizard.HOST, self.server.server_port, timeout=3)
        self.addCleanup(client.close)
        client.request('POST', path, json.dumps(self.data), self.headers | (headers or {}))
        response = client.getresponse()
        content = response.read()
        for secret in (*self.data.values(), self.server.token):
            self.assertNotIn(secret.encode(), content)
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
