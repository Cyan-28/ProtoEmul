"""17-byte SPI exchanges with an interactive Icarus pin-level bench.

The simulator advances only during exchange()/advance(), not with wall time.
Timeout or malformed output poisons this transport: later requests are refused.
"""
from pathlib import Path
import queue
import subprocess
import threading
import time


class SimSpi:
    def __init__(self, runtime, executable, *, timeout=60, env=None, log=None):
        if timeout <= 0:
            raise ValueError('timeout must be positive')
        self.timeout, self.events, self.failed = timeout, [], False
        self.uart_frames = []
        self.lines = queue.Queue()
        self.log = Path(log).open('w', encoding='utf-8') if log else None
        try:
            self.process = subprocess.Popen([str(runtime), str(executable)], stdin=subprocess.PIPE,
                stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, bufsize=1, env=env)
        except BaseException:
            if self.log:
                self.log.close()
            raise
        self.reader = threading.Thread(target=self._reader, daemon=True)
        self.reader.start()
        try:
            ready = self._response('READY ').split()
            if len(ready) != 3:
                raise RuntimeError('bad simulator greeting')
            self.depth, self.latches = int(ready[1]), int(ready[2])
        except BaseException:
            self.close()
            raise

    def _reader(self):
        for line in self.process.stdout:
            self.lines.put(line.rstrip('\r\n'))
        self.lines.put(None)

    def _response(self, prefix):
        deadline = time.monotonic()+self.timeout
        try:
            while True:
                line = self.lines.get(timeout=max(0, deadline-time.monotonic()))
                if line is None:
                    raise RuntimeError('simulator closed output')
                if self.log:
                    self.log.write(line+'\n'); self.log.flush()
                if line.startswith('UART '):
                    parts = line.split()
                    if len(parts)!=5:
                        raise RuntimeError('malformed UART observation')
                    self.events.append((int(parts[1]), int(parts[2],16), int(parts[3])))
                    self.uart_frames.append((*self.events[-1], int(parts[4])))
                elif line.startswith(prefix):
                    return line
                else:
                    raise RuntimeError('unexpected simulator output: '+line)
        except BaseException:
            self.failed = True
            raise

    def _request(self, command, prefix):
        if self.failed or self.process.poll() is not None:
            raise RuntimeError('simulator transport is unavailable; no command sent')
        try:
            self.process.stdin.write(command+'\n'); self.process.stdin.flush()
        except (OSError, ValueError):
            self.failed = True
            raise
        return self._response(prefix)

    def exchange(self, frame):
        if not isinstance(frame, bytes) or len(frame)!=17:
            raise ValueError('need exactly 17 transmitted bytes')
        response = self._request('X '+frame.hex(), 'SPI ')
        try:
            data = bytes.fromhex(response[4:])
            if len(data)!=17:
                raise ValueError('wrong simulator response length')
            return data
        except ValueError:
            self.failed = True
            raise

    def advance(self, cycles):
        if type(cycles) is not int or not 1<=cycles<=1000000:
            raise ValueError('cycles must be 1..1000000')
        self._request(f'W {cycles}', 'WAIT')

    def time_ns(self):
        """Read simulator time without advancing it; not a device command."""
        return int(self._request('T', 'TIME ').split()[1])

    def monitor_uart(self, channel, period):
        if type(channel) is not int or channel not in (0,1) or type(period) is not int or not 0<=period<=65535:
            raise ValueError('invalid monitor configuration')
        self._request(f'U {channel} {period}', 'MONITOR')

    def close(self):
        if self.process.poll() is None:
            self.process.terminate()
        try:
            self.process.wait(timeout=5)
        except subprocess.TimeoutExpired:
            self.process.kill(); self.process.wait(timeout=5)
        self.reader.join(timeout=5)
        self.process.stdin.close(); self.process.stdout.close()
        if self.log:
            self.log.close()

    def __enter__(self): return self
    def __exit__(self, *args): self.close()
