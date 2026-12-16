"""One explicitly paired, user-operated local Claude Code terminal. No SAT API access."""
import fcntl
import hashlib
import hmac
from http.server import BaseHTTPRequestHandler, HTTPServer
import io
import os
from pathlib import Path
import pty
import secrets
import select
import signal
import struct
import tarfile
import termios
import time
import urllib.request

HOST = '127.0.0.1'
PORT = 3781
def chat_origin():
    port=int(os.environ.get('SAT_PORT','3780'))
    if not 1024<=port<=65535 or port==PORT:
        raise SystemExit("Check SAT_PORT for this installation.")
    return 'http://127.0.0.1:'+str(port)
ASSETS = Path(__file__).resolve().parent / 'console'


def assets():
    # Pinned MIT-licensed xterm.js. Verify before reading. Never extract to disk.
    url = 'https://registry.npmjs.org/@xterm/xterm/-/xterm-5.5.0.tgz'
    with urllib.request.urlopen(url, timeout=20) as source:
        data = source.read(1_000_000)
    if hashlib.sha256(data).hexdigest() != 'bd954fa721872170188cc5d7e83e88db3c83c9a18a4e8d24c2783d26491f59d2':
        raise ValueError('Unexpected terminal renderer')
    with tarfile.open(fileobj=io.BytesIO(data), mode='r:gz') as package:
        return {**{'/'+name: (package.extractfile('package/'+name).read(),mime) for name,mime in [
            ('lib/xterm.js','text/javascript'),('css/xterm.css','text/css'),('LICENSE','text/plain')]},
            '/': ((ASSETS/'index.html').read_bytes(),'text/html; charset=utf-8'),
            '/client.js': ((ASSETS/'client.js').read_bytes(),'text/javascript')}


class Session(HTTPServer):
    def __init__(self, files, launch):
        super().__init__((HOST, PORT), Panel)
        self.files, self.launch = files, launch
        self.origin = 'http://%s:%d' % self.server_address
        self.timeout = 1
        self.until = self.contact = time.monotonic() + 180
        self.secret = self.fd = self.pid = None
        self.sequence = 0
        self.closed = False

    def get_request(self):
        sock, address = super().get_request()
        sock.settimeout(3)
        return sock, address

    def handle_error(self, *args):
        # Never log input, output, credentials, request paths or browser details.
        if self.fd is not None:
            self.closed = True

    def pair(self):
        if self.secret is not None or time.monotonic() >= self.until:
            return False
        self.secret = secrets.token_urlsafe(32)
        self.code = secrets.token_hex(4)
        return True

    def confirm(self):
        print('Only pair your own Chat tab. This gives it interactive access to Claude Code with your local permissions.')
        print('Enter the code shown inside your Chat panel, or press Return to cancel. ', end='', flush=True)
        import sys
        if not select.select([sys.stdin], [], [], max(0,self.until-time.monotonic()))[0]:
            return False
        value = sys.stdin.readline(32).strip()
        if not hmac.compare_digest(value.encode(),self.code.encode()) or time.monotonic() >= self.until:
            return False
        self.pid, self.fd = pty.fork()
        if self.pid == 0:
            try:
                # The browser has no control over the executable, flags, environment or cwd.
                os.close(self.socket.fileno())
                os.environ['TERM'] = 'xterm-256color'
                self.launch()
            finally:
                os._exit(1)
        os.set_blocking(self.fd, False)
        self.contact = time.monotonic()+30
        self.until = time.monotonic()+900
        return True

    def stop(self):
        if self.fd is not None:
            os.close(self.fd)
            self.fd = None
        if self.pid:
            for sig in (signal.SIGHUP,signal.SIGTERM,signal.SIGKILL):
                if os.waitpid(self.pid,os.WNOHANG)[0]:
                    return
                try:
                    os.kill(self.pid,sig)
                except ProcessLookupError:
                    break
                time.sleep(.12)
            os.waitpid(self.pid,0)


class Panel(BaseHTTPRequestHandler):
    def log_message(self,*args):
        pass

    def reply(self,status,data=b'',mime='application/octet-stream'):
        self.send_response(status)
        for name,value in {
            'Content-Security-Policy':"default-src 'none'; script-src 'self'; style-src 'self' 'unsafe-inline'; "
            "connect-src 'self'; base-uri 'none'; form-action 'none'; frame-ancestors "+chat_origin(),
            'Content-Type':mime,'Content-Length':str(len(data)), 'Cache-Control':'no-store',
            'X-Content-Type-Options':'nosniff','Referrer-Policy':'no-referrer',
            'Permissions-Policy':'camera=(), microphone=(), geolocation=()',
        }.items():
            self.send_header(name,value)
        self.end_headers()
        self.wfile.write(data)

    def local(self):
        return self.headers.get_all('Host') == [self.server.origin[7:]]

    def do_GET(self):
        if not self.local() or self.path not in self.server.files:
            return self.reply(404)
        return self.reply(200,*self.server.files[self.path])

    def do_POST(self):
        s = self.server
        if (not self.local() or self.headers.get_all('Origin') != [s.origin]
                or self.headers.get_all('Sec-Fetch-Site') != ['same-origin']
                or self.headers.get_all('Content-Type') != ['application/octet-stream']
                or self.headers.get_all('Transfer-Encoding') or len(self.headers.get_all('Content-Length',[])) != 1
                or not self.headers['Content-Length'].isdigit() or len(self.headers['Content-Length']) > 4
                or int(self.headers['Content-Length']) > 1024 or time.monotonic() >= min(s.until,s.contact)):
            return self.reply(403)
        length=int(self.headers['Content-Length'])
        if self.path == '/pair' and length==0 and s.pair():
            return self.reply(200,(s.code+' '+s.secret).encode())
        if (s.fd is None or not s.secret or
                not hmac.compare_digest(self.headers.get('X-Session','').encode(),s.secret.encode())):
            return self.reply(403)
        if self.path=='/end':
            s.closed=True
            return self.reply(204)
        if self.path!='/screen' or self.headers.get_all('X-Sequence') != [str(s.sequence)]:
            return self.reply(409)
        body = self.rfile.read(length)
        if len(body)!=length or time.monotonic()>=min(s.until,s.contact):
            return self.reply(408)
        rows,cols=int(self.headers['X-Rows']),int(self.headers['X-Cols'])
        if not (8<=rows<=160 and 32<=cols<=320):
            return self.reply(400)
        s.sequence+=1
        s.contact=time.monotonic()+30
        if getattr(s,'size',None)!=(rows,cols):
            fcntl.ioctl(s.fd,termios.TIOCSWINSZ,struct.pack('HHHH',rows,cols,0,0))
            s.size=(rows,cols)
        if body:
            s.until=time.monotonic()+900
            if os.write(s.fd,body)!=length:
                s.closed=True
                return self.reply(409)
        if select.select([s.fd],[],[],.15)[0]:
            try:
                output=os.read(s.fd,65536)
            except OSError:
                output=b''
            if not output:
                s.closed=True
                return self.reply(410)
            return self.reply(200,output)
        return self.reply(204)


def run(launch):
    try:
        files=assets()
    except Exception:
        raise SystemExit('Unable to verify xterm.js from npm. Check connectivity and retry.')
    try:
        server=Session(files,launch)
    except OSError:
        raise SystemExit('Port 3781 is busy. Stop the previous session before opening a new one.')
    with server:
        print('In '+chat_origin()+'/chat choose Interactive client and click Pair. This expires in three minutes.',flush=True)
        try:
            while not server.closed and time.monotonic()<min(server.contact,server.until):
                server.handle_request()
                if server.secret and server.fd is None and not server.confirm():
                    break
        except KeyboardInterrupt:
            pass
        finally:
            server.stop()
            print('Local session closed.')
