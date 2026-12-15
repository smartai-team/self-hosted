#!/usr/bin/env python3
"""One local setup session. No Docker socket in the app or public setup route."""
import hashlib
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
MODEL = 'gpt-4.1-mini'
HOST = '127.0.0.1'
PORT = 3780
EXPIRES = 15 * 60
COMPOSE = ['docker', 'compose', '--env-file', '.env', '-f', 'compose.yaml']


def check_key(key):
    # Fixed HTTPS target. Do not follow redirects, expose response bodies or run inference.
    client = http.client.HTTPSConnection('api.openai.com', timeout=12)
    try:
        client.request('GET', '/v1/models/' + MODEL, headers={'Authorization': 'Bearer ' + key})
        response = client.getresponse()
        if response.status != 200:
            return {401: 'key', 403: 'access', 404: 'access', 429: 'limit'}.get(response.status, 'network')
        body = json.loads(response.read(16384))
        return None if isinstance(body, dict) and body.get('id') == MODEL else 'access'
    except (OSError, http.client.HTTPException, ValueError):
        return 'network'
    finally:
        client.close()


def save_credentials(folder, password, key):
    salt = secrets.token_bytes(16)
    result = hashlib.scrypt(password.encode(), salt=salt, n=32768, r=8, p=3,
                            maxmem=64 * 1024 * 1024, dklen=32)
    settings = {
        'COMPOSE_PROJECT_NAME': 'sat-' + secrets.token_hex(10),
        'SAT_OWNER_TOKEN': f'sat-scrypt-v1.{salt.hex()}.{result.hex()}',
        'OPENCLAW_GATEWAY_TOKEN': secrets.token_hex(32),
        'HERMES_API_KEY': secrets.token_hex(32),
        'OPENAI_API_KEY': key,
    }
    # Publish the complete private file without ever replacing a prior install or symlink.
    with tempfile.NamedTemporaryFile(mode='w', dir=folder, prefix='.env.') as f:
        for name, value in settings.items():
            f.write(f'{name}={value}\n')
        f.flush()
        os.fsync(f.fileno())
        os.link(f.name, folder / '.env')
    return settings['COMPOSE_PROJECT_NAME']


def docker(args, timeout=20):
    # Ignore shell overrides for model credentials, ports, project name and compose files.
    env = {k: os.environ[k] for k in ('PATH', 'HOME', 'USER', 'XDG_RUNTIME_DIR', 'TMPDIR', 'DOCKER_CONFIG')
           if k in os.environ}
    return subprocess.run(args, cwd=ROOT, env=env, stdin=subprocess.DEVNULL,
                          stdout=subprocess.PIPE, stderr=subprocess.DEVNULL,
                          timeout=timeout, check=True, text=True).stdout.strip()


def launch(project):
    docker(COMPOSE + ['--project-name', project, 'up', '--build', '-d'], 1800)
    for _ in range(60):
        conn = http.client.HTTPConnection(HOST, PORT, timeout=2)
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


class Setup(HTTPServer):
    def __init__(self, folder):
        super().__init__((HOST, 0), Request)
        self.origin = f'http://{HOST}:{self.server_port}'
        self.folder = folder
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

    def start_stack(self, project):
        try:
            ok = launch(project)
        except Exception:
            ok = False
        self.deadline = time.monotonic() + 180
        self.state = 'ready' if ok else 'failed'
        print('Workspace ready at http://127.0.0.1:3780/chat' if ok else
              'Settings were saved. Fix Docker, then run docker compose up --build -d here.', flush=True)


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
            return self.reply(200, json.dumps({'state': s.state}).encode())
        if self.path != '/install' or s.state != 'new':
            return self.reply(409)
        if (self.headers.get('Transfer-Encoding') or len(self.headers.get_all('Content-Length', [])) != 1
                or not re.fullmatch(r'[0-9]{1,4}', self.headers['Content-Length'])
                or int(self.headers['Content-Length']) > 4096):
            return self.reply(400)
        try:
            data = json.loads(self.rfile.read(int(self.headers['Content-Length'])))
            password, key = data['password'], data['key']
            if (not isinstance(password, str) or not 12 <= len(password) <= 128
                    or password.strip() != password or not password.isprintable()
                    or not isinstance(key, str) or not re.fullmatch(r'sk-[a-zA-Z0-9_-]{16,480}', key)):
                return self.reply(400)
        except (ValueError, KeyError, TypeError, RecursionError):
            return self.reply(400)
        error = check_key(key)
        if error:
            return self.reply(422, json.dumps({'error': error}).encode())
        if time.monotonic() >= s.deadline:
            return self.reply(403)
        try:
            project = save_credentials(s.folder, password, key)
        except FileExistsError:
            return self.reply(409)
        except (ValueError, OSError, AttributeError):
            return self.reply(500)
        s.state = 'starting'
        s.deadline = time.monotonic() + 2000
        threading.Thread(target=s.start_stack, args=(project,)).start()
        self.reply(202, b'{}')


def main():
    if os.path.lexists(ROOT / '.env'):
        sys.exit('Existing .env preserved. Start your existing installation with Docker Compose.')
    if not hasattr(hashlib, 'scrypt'):
        sys.exit('Install Python 3 with OpenSSL support, then run python3 -I deploy/setup.py again.')
    try:
        if os.environ.get('DOCKER_HOST') or os.environ.get('DOCKER_CONTEXT'):
            sys.exit('Use a local Docker context without DOCKER_HOST or DOCKER_CONTEXT overrides.')
        if not docker(['docker', 'context', 'inspect', '--format', '{{.Endpoints.docker.Host}}']).startswith('unix://'):
            sys.exit('Select a local Docker context first.')
        docker(['docker', 'info', '--format', '{{.ServerVersion}}'])
        docker(['docker', 'compose', 'version'])
    except (OSError, subprocess.SubprocessError):
        sys.exit('Start Docker Desktop or Docker Engine with Compose, then rerun python3 -I deploy/setup.py.')
    with socket.socket() as sock:
        try:
            sock.bind((HOST, PORT))
        except OSError:
            sys.exit('Port 3780 is already in use. Check your existing workspace before installing.')
    with Setup(ROOT) as server:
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
