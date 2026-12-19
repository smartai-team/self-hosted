"""One directly operated, unmodified client. No shell or remote command arguments."""
import fcntl
import os
import pty
import select
import signal
import struct
import sys
import termios
import time

def write_all(fd, data):
    while data:
        data = data[os.write(fd, data):]

def run():
    pid, fd = pty.fork()
    if pid == 0:
        os.close(3)
        os.environ["TERM"] = "xterm-256color"
        os.execv(sys.argv[1], [sys.argv[1]])
    signal.signal(signal.SIGTERM, lambda *_: sys.exit(0))
    try:
        sizes = b""
        while True:
            ready, _, _ = select.select([0, fd, 3], [], [])
            for source in ready:
                data = os.read(source, 16384)
                if not data:
                    return
                if source == 3:
                    sizes += data
                    while len(sizes) >= 4:
                        rows, cols = struct.unpack(">HH", sizes[:4])
                        sizes = sizes[4:]
                        if not (8 <= rows <= 160 and 32 <= cols <= 320):
                            return
                        fcntl.ioctl(fd, termios.TIOCSWINSZ, struct.pack("HHHH", rows, cols, 0, 0))
                else:
                    write_all(1 if source == fd else fd, data)
    finally:
        os.close(fd)
        for sig in (signal.SIGHUP, signal.SIGTERM, signal.SIGKILL):
            if os.waitpid(pid, os.WNOHANG)[0]:
                return
            try:
                os.killpg(pid, sig)
            except ProcessLookupError:
                break
            time.sleep(.15)
        os.waitpid(pid, 0)

if __name__ == "__main__":
    try:
        run()
    except OSError:
        sys.exit(1)
