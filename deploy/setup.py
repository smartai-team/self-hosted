#!/usr/bin/env python3
"""One local setup session. No Docker socket in the app or public setup route."""
import errno
import hashlib
import stat
import hmac
import http.client
import json
import os
from pathlib import Path
import re
import secrets
import socket
import subprocess
import sys
import tempfile
import threading
import time
from http.server import BaseHTTPRequestHandler, HTTPServer
import webbrowser

ROOT = Path(__file__).resolve().parents[1]
# Python isolated mode excludes the script directory from sys.path.
import importlib.util
_provider_spec = importlib.util.spec_from_file_location('setup_providers', ROOT / 'deploy/setup/providers.py')
providers = importlib.util.module_from_spec(_provider_spec)
_provider_spec.loader.exec_module(providers)
check_key = providers.check_key
HOST = '127.0.0.1'
PORT = 3780
EXPIRES = 15 * 60
FULL = 'compose.yaml'
LIGHT = 'compose.lightweight.yaml'
PLAN = 'chatgpt/plan'
HERMES = {'openai': 'openai-api', 'google': 'gemini', 'moonshot': 'kimi-coding'}


def available_port():
    # Check immediately before saving. Never attach to or stop another project.
    with socket.socket() as sock:
        try:
            sock.bind((HOST, PORT))
        except OSError as error:
            if error.errno != errno.EADDRINUSE:
                raise
            sock.bind((HOST, 0))
        return sock.getsockname()[1]


def saved_port(value):
    if not re.fullmatch(r'[1-9][0-9]{3,4}', value) or not 1024 <= int(value) <= 65535:
        raise ValueError('Invalid local workspace port.')
    return int(value)


# Docker mounts each file individually. Container users can read the files
# without making the enclosing private directory accessible to other users.
ASSETS = ('deploy/init-openclaw.mjs', 'deploy/openclaw.json',
          'packages/workspace/runtime/chat-models.json',
          'deploy/hermes.yaml', 'deploy/hermes-plan.yaml')


def prepare_assets(folder, source=ROOT):
    target = folder / '.sat-bind'
    target.mkdir(mode=0o700, exist_ok=True)
    info = target.lstat()
    if not stat.S_ISDIR(info.st_mode) or info.st_uid != os.getuid() or info.st_mode & 0o077:
        raise OSError('Expected a private local directory for runtime files.')
    digest = hashlib.sha256()
    for relative in ASSETS:
        path = source / relative
        if path.resolve() != path or not path.is_file():
            raise OSError('Expected a bundled runtime file.')
        output = target / path.name
        data = path.read_bytes()
        digest.update(hashlib.sha256(data).digest())
        if output.is_symlink():
            raise OSError('Unexpected link in runtime files.')
        if output.is_file() and output.stat().st_mode & 0o777 == 0o444 and output.read_bytes() == data:
            continue
        with tempfile.TemporaryDirectory(dir=target) as scratch:
            staged = Path(scratch) / path.name
            staged.write_bytes(data)
            staged.chmod(0o444)
            os.replace(staged, output)
    return digest.hexdigest()


def save_credentials(folder, password, key, model_id, extras=None, port=PORT):
    provider = model_id.split('/', 1)[0]
    salt = secrets.token_bytes(16)
    result = hashlib.scrypt(password.encode(), salt=salt, n=32768, r=8, p=3,
                            maxmem=64 * 1024 * 1024, dklen=32)
    settings = {
        'COMPOSE_PROJECT_NAME': 'sat-' + secrets.token_hex(10),
        'SAT_DEPLOY_FILES': './.sat-bind', 'SAT_MODEL_FILES': './.sat-bind',
        'SAT_PORT': str(saved_port(str(port))),
        'SAT_OWNER_TOKEN': f'sat-scrypt-v1.{salt.hex()}.{result.hex()}',
    }
    if model_id == PLAN:
        settings.update(
            SAT_CHATGPT_SECRET=secrets.token_hex(32),
            SAT_PLAN_CLAW=secrets.token_hex(32), SAT_PLAN_HERMES=secrets.token_hex(32),
            SAT_GATEWAY_MODEL='sat/owner-plan', SAT_HERMES_CONFIG='hermes-plan.yaml',
            SAT_CLAW_KEY_NAME='SAT_PLAN_KEY', SAT_HERMES_KEY_NAME='SAT_PLAN_KEY',
            SAT_HERMES_PROVIDER='custom', SAT_HERMES_MODEL='owner-plan',
            OPENCLAW_GATEWAY_TOKEN=secrets.token_hex(32), HERMES_API_KEY=secrets.token_hex(32),
        )
    else:
        setting = providers.PROVIDERS[provider].setting
        settings[setting] = key
        settings.update(
            SAT_LIGHTWEIGHT_MODEL=model_id, SAT_GATEWAY_MODEL=model_id,
            SAT_GATEWAY_KEY='${' + setting + '}', SAT_CLAW_KEY_NAME=setting,
            SAT_HERMES_KEY_NAME='KIMI_API_KEY' if provider == 'moonshot' else setting,
            SAT_HERMES_PROVIDER=HERMES.get(provider, provider),
            SAT_HERMES_MODEL=model_id.split('/', 1)[1],
            OPENCLAW_GATEWAY_TOKEN=secrets.token_hex(32), HERMES_API_KEY=secrets.token_hex(32),
        )
    for secondary, credential in (extras or {}).items():
        if secondary==provider or not providers.valid_key(secondary,credential):
            raise ValueError('Invalid secondary provider')
        settings['SAT_AGENT_'+providers.PROVIDERS[secondary].setting]=credential
    # Publish the complete private file without ever replacing a prior install or symlink.
    with tempfile.NamedTemporaryFile(mode='w', dir=folder, prefix='.env.') as f:
        for name, value in settings.items():
            f.write(f'{name}={value}\n')
        f.flush()
        os.fsync(f.fileno())
        os.link(f.name, folder / '.env')
    return settings['COMPOSE_PROJECT_NAME']


def docker(args, timeout=20, assets=None):
    # Ignore shell overrides for model credentials, ports, project name and compose files.
    env = {k: os.environ[k] for k in ('PATH', 'HOME', 'USER', 'XDG_RUNTIME_DIR', 'TMPDIR', 'DOCKER_CONFIG')
           if k in os.environ}
    # Apply to existing browser installs on --resume as well. No changes to
    # the private .env or to manually managed Compose deployments.
    if assets:
        env.update(SAT_DEPLOY_FILES='./.sat-bind', SAT_MODEL_FILES='./.sat-bind', SAT_ASSET_DIGEST=assets)
    return subprocess.run(args, cwd=ROOT, env=env, stdin=subprocess.DEVNULL,
                          stdout=subprocess.PIPE, stderr=subprocess.DEVNULL,
                          timeout=timeout, check=True, text=True).stdout.strip()


def launch(project, endpoint, compose=FULL, port=PORT, assets=None):
    command = ['docker', '--host', endpoint, 'compose', '--env-file', '.env', '-f', compose,
               '--project-name', project]
    docker(command + ['up', '--build', '-d'], 1800, assets=assets)
    try:
        docker(command + ['exec', '-T', 'workspace', 'node', '-e',
                         "const fs=require('node:fs');fs.accessSync('/agent-workspace',fs.constants.R_OK|fs.constants.X_OK)"])
    except (OSError, subprocess.SubprocessError):
        print('Check the workspace container and read access to workspace/ for its node user.', file=sys.stderr)
        return False
    if docker(command + ['port', 'workspace', '3780']) != f'{HOST}:{port}':
        return False
    for _ in range(60):
        conn = http.client.HTTPConnection(HOST, port, timeout=2)
        try:
            conn.request('GET', '/chat')
            res = conn.getresponse()
            if res.status == 401 and 'Smart AI Teams' in (res.getheader('WWW-Authenticate') or ''):
                return True
        except (OSError, http.client.HTTPException):
            pass
        finally:
            conn.close()
        time.sleep(1)
    return False


def shared_folder(folder):
    shared = folder / 'workspace'
    try:
        # Create the bind source as the installer user before Docker can create
        # a root-owned directory. The container reads it as a different UID.
        shared.mkdir(mode=0o755)
    except FileExistsError:
        pass  # Preserve permissions and contents on every existing directory.
    else:
        fd = os.open(shared, os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW)
        try:
            os.fchmod(fd, 0o755)
        finally:
            os.close(fd)
    if (shared.is_symlink() or not shared.is_dir() or shared.resolve() != folder.resolve() / 'workspace'
            or not os.access(shared, os.R_OK | os.W_OK | os.X_OK)):
        raise OSError('Check the local workspace directory.')
    return shared


class Setup(HTTPServer):
    def __init__(self, folder, endpoint):
        super().__init__((HOST, 0), Request)
        self.origin = f'http://{HOST}:{self.server_port}'
        self.folder = folder
        self.endpoint = endpoint
        self.project = None
        self.port = PORT
        self.model = None
        self.compose = FULL
        self.token = secrets.token_urlsafe(32)
        self.deadline = time.monotonic() + EXPIRES
        self.state = 'new'
        self.timeout = 1

    def get_request(self):
        sock, address = super().get_request()
        sock.settimeout(4)
        return sock, address

    def handle_error(self, *args):
        # Never print a request, credential or provider response.
        print('Setup request interrupted.', file=sys.stderr)

    def start(self, project):
        self.project = project
        self.state = 'starting'
        self.deadline = time.monotonic() + 2000
        threading.Thread(target=self.start_stack).start()

    def start_stack(self):
        try:
            try:
                shared_folder(self.folder)
            except OSError:
                print('Check that workspace/ is a writable local directory without symbolic links.', file=sys.stderr)
                raise
            assets = prepare_assets(self.folder) if self.compose == FULL else None
            ok = launch(self.project, self.endpoint, self.compose, self.port, assets)
        except Exception:
            ok = False
        self.deadline = time.monotonic() + (180 if ok else EXPIRES)
        self.state = 'ready' if ok else 'failed'
        print(f'Workspace ready at http://{HOST}:{self.port}/chat' if ok else
              'Settings saved. Check Docker and retry in your browser or run python3 -I deploy/setup.py --resume.', flush=True)


class Request(BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass

    def reply(self, code, body=b'', mime='application/json'):
        self.send_response(code)
        self.send_header('Content-Type', mime)
        self.send_header('Cache-Control', 'no-store')
        self.send_header('Referrer-Policy', 'no-referrer')
        self.send_header('X-Content-Type-Options', 'nosniff')
        self.send_header('Cross-Origin-Resource-Policy', 'same-origin')
        self.send_header('Content-Security-Policy', "default-src 'none'; script-src 'self'; style-src 'self'; img-src 'self'; "
                         "connect-src 'self'; frame-ancestors 'none'; base-uri 'none'; form-action 'none'")
        self.send_header('Content-Length', str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def host_ok(self):
        return self.headers.get_all('Host') == [self.server.origin[7:]]

    def do_GET(self):
        assets = {'/': ('index.html', 'text/html; charset=utf-8'), '/setup.css': ('setup.css', 'text/css'),
                  '/setup.js': ('setup.js', 'text/javascript')}
        if self.host_ok() and self.path == '/logo.png':
            return self.reply(200, (ROOT / 'packages/ui/logo.png').read_bytes(), 'image/png')
        if not self.host_ok() or self.path not in assets:
            return self.reply(404)
        name, mime = assets[self.path]
        self.reply(200, (ROOT / 'deploy/setup' / name).read_bytes(), mime)

    def do_POST(self):
        s = self.server
        if (not self.host_ok() or self.headers.get_all('Origin') != [s.origin] or
                not hmac.compare_digest(self.headers.get('X-Setup', '').encode(), s.token.encode()) or
                self.headers.get('Content-Type') != 'application/json' or time.monotonic() >= s.deadline):
            return self.reply(403)
        if self.path == '/status':
            return self.reply(200, json.dumps({'state': s.state, 'model': s.model, 'port': s.port, 'providers': providers.options() if s.state == 'new' else []}).encode())
        if self.path == '/retry' and s.state == 'failed':
            s.start(s.project)
            return self.reply(202, b'{}')
        if self.path != '/install' or s.state != 'new':
            return self.reply(409)
        if (self.headers.get('Transfer-Encoding') or len(self.headers.get_all('Content-Length', [])) != 1
                or not re.fullmatch(r'[0-9]{1,4}', self.headers['Content-Length'])
                or int(self.headers['Content-Length']) > 6144):
            return self.reply(400)
        try:
            data = json.loads(self.rfile.read(int(self.headers['Content-Length'])))
            password, key, model = data['password'], data['key'], data['model']
            extra = data.get('extra', {})
            if (not isinstance(extra,dict) or not isinstance(model,str) or
                    any(p not in providers.PROVIDERS or p==model.split('/')[0] or not providers.valid_key(p,k)
                        for p,k in extra.items()) or len(set(extra.values()))!=len(extra) or key in extra.values()):
                return self.reply(400)
            if (not isinstance(password, str) or not 12 <= len(password) <= 128
                    or password.strip() != password or not password.isprintable()
                    or not (model == PLAN and key == '' or
                            model in providers.MODELS and providers.valid_key(model.split('/', 1)[0], key))):
                return self.reply(400)
        except (ValueError, KeyError, TypeError, RecursionError):
            return self.reply(400)
        error = None if model == PLAN else check_key(key, model)
        if error:
            return self.reply(422, json.dumps({'error': error}).encode())
        for secondary, credential in extra.items():
            if time.monotonic() >= s.deadline:
                return self.reply(403)
            selected=next(m for m in providers.MODELS if m.startswith(secondary+'/'))
            error=check_key(credential,selected)
            if error:
                return self.reply(422,json.dumps({'error':error,'provider':secondary}).encode())
        if time.monotonic() >= s.deadline:
            return self.reply(403)
        try:
            s.port = available_port()
            project = save_credentials(s.folder, password, key, model, extra, s.port)
            s.model = model
            s.compose = FULL
        except FileExistsError:
            return self.reply(409)
        except (ValueError, OSError, AttributeError):
            return self.reply(500)
        s.start(project)
        self.reply(202, b'{}')


def main():
    if sys.argv[1:] not in ([], ['--resume']):
        sys.exit('Usage: python3 -I deploy/setup.py [--resume]')
    path = ROOT / '.env'
    project = None
    if sys.argv[1:] == ['--resume']:
        if not path.is_file() or path.is_symlink() or path.stat().st_mode & 0o077:
            sys.exit('Resume needs the original private settings file.')
        with path.open() as stream:
            line = stream.readline(128).strip()
            values = dict(v.strip().split('=', 1) for v in stream if '=' in v)
            saved = PLAN if values.get('SAT_CHATGPT_SECRET') else values.get('SAT_LIGHTWEIGHT_MODEL', 'openai/gpt-4.1-mini')
            compose = values.get('COMPOSE_FILE', FULL)
            if compose not in (LIGHT, FULL) or saved not in [PLAN, *providers.MODELS]:
                sys.exit('Unrecognized setup model. Check your original installation settings.')
        if not re.fullmatch('COMPOSE_PROJECT_NAME=sat-[a-f0-9]{20}', line):
            sys.exit('Resume is only available for browser installations.')
        project = line.split('=', 1)[1]
    elif os.path.lexists(path):
        sys.exit('Existing .env preserved. For a browser installation, run python3 -I deploy/setup.py --resume.')
    if not hasattr(hashlib, 'scrypt'):
        sys.exit('Install Python 3 with OpenSSL support, then run python3 -I deploy/setup.py again.')
    try:
        if os.environ.get('DOCKER_HOST') or os.environ.get('DOCKER_CONTEXT'):
            sys.exit('Use a local Docker context without DOCKER_HOST or DOCKER_CONTEXT overrides.')
        endpoint = docker(['docker', 'context', 'inspect', '--format', '{{.Endpoints.docker.Host}}'])
        if not endpoint.startswith('unix:///'):
            sys.exit('Select a local Docker context first.')
        docker(['docker', '--host', endpoint, 'info', '--format', '{{.ServerVersion}}'])
        docker(['docker', '--host', endpoint, 'compose', 'version'])
    except (OSError, subprocess.SubprocessError):
        sys.exit('Start Docker Desktop or Docker Engine with Compose, then rerun python3 -I deploy/setup.py.')
    with Setup(ROOT, endpoint) as server:
        if project:
            try:
                server.port = saved_port(values.get('SAT_PORT', str(PORT)))
            except ValueError as error:
                sys.exit(str(error))
            server.model = saved
            server.compose = compose
            server.start(project)
        url = server.origin + '/#' + server.token
        print('Private setup link (expires in 15 minutes). Open on this computer and keep it private.\n' + url,
              flush=True)
        # A text-mode browser can block the request loop until it exits.
        threading.Thread(target=webbrowser.open, args=(url,), daemon=True).start()
        while time.monotonic() < server.deadline:
            server.handle_request()
        if server.state == 'new':
            sys.exit('Setup link expired. Run python3 -I deploy/setup.py to try again.')


if __name__ == '__main__':
    main()
