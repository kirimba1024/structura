import re
import socket
import struct
import threading
import time
import uuid
import zlib


def varint(value):
    result = bytearray()
    while value > 127:
        result.append((value & 127) | 128)
        value >>= 7
    return bytes(result + bytes([value]))


def read_varint(read):
    value = 0
    for index in range(5):
        byte = read(1)[0]
        value |= (byte & 127) << (index * 7)
        if byte < 128:
            return value
    raise ValueError("Invalid local Minecraft packet length")


class GrowthClient:
    name = "StructuraGrowth"

    def __init__(self, log):
        self.log = log
        self.connection = None
        self.stopped = threading.Event()
        self.error = None
        self.play = False
        self.thread = threading.Thread(target=self.run, name="Vanilla growth client", daemon=True)

    def start(self):
        self.thread.start()

    def read(self, size):
        data = bytearray()
        while len(data) < size:
            value = self.connection.recv(size - len(data))
            if not value:
                raise EOFError("The local Minecraft connection closed")
            data.extend(value)
        return bytes(data)

    def run(self):
        try:
            deadline = time.monotonic() + 30
            while not self.stopped.is_set():
                text = self.log.read_text(errors="replace") if self.log.is_file() else ""
                port = re.search(r"Starting Minecraft server on 127\.0\.0\.1:(\d+)", text)
                if port and "StructuraGrowthReady" in text:
                    break
                if time.monotonic() >= deadline:
                    raise TimeoutError("The local growth server did not become ready")
                self.stopped.wait(0.05)
            if self.stopped.is_set():
                return
            self.connection = socket.create_connection(("127.0.0.1", int(port[1])), timeout=30)
            compressed = False

            def send(kind, payload=b""):
                packet = varint(kind) + payload
                if compressed:
                    packet = b"\0" + packet
                self.connection.sendall(varint(len(packet)) + packet)

            host = b"localhost"
            send(0, varint(767) + varint(len(host)) + host + struct.pack(">H", int(port[1])) + varint(2))
            name = self.name.encode()
            send(0, varint(len(name)) + name + uuid.UUID(int=0).bytes)
            state = "login"
            while not self.stopped.is_set():
                length = read_varint(self.read)
                if not 0 < length <= 8 << 20:
                    raise ValueError("The local Minecraft packet exceeds its limit")
                packet = self.read(length)
                if compressed:
                    stream = iter(packet)
                    decoded = read_varint(lambda count: bytes(next(stream) for _ in range(count)))
                    payload = bytes(stream)
                    if decoded:
                        if decoded > 8 << 20:
                            raise ValueError("The local Minecraft payload exceeds its limit")
                        packet = zlib.decompress(payload)
                        if len(packet) != decoded:
                            raise ValueError("The local Minecraft payload has a different length")
                    else:
                        packet = payload
                stream = iter(packet)
                kind = read_varint(lambda count: bytes(next(stream) for _ in range(count)))
                payload = bytes(stream)
                if state == "login":
                    if kind == 3:
                        compressed = True
                    elif kind == 2:
                        send(3)
                        state = "configuration"
                    elif kind == 0:
                        raise ValueError("The local growth client was disconnected during login")
                elif state == "configuration":
                    if kind == 14:
                        send(7, varint(0))
                    elif kind == 4:
                        send(4, payload)
                    elif kind == 3:
                        send(3)
                        state = "play"
                        self.play = True
                    elif kind == 2:
                        raise ValueError("The local growth client was disconnected during configuration")
        except (EOFError, OSError) as error:
            if not self.stopped.is_set() and not self.play:
                self.error = str(error)
        except Exception as error:
            self.error = str(error)
        finally:
            if self.connection:
                self.connection.close()

    def finish(self):
        self.stopped.set()
        if self.connection:
            try:
                self.connection.shutdown(socket.SHUT_RDWR)
            except OSError:
                pass
        self.thread.join(timeout=2)
        if self.thread.is_alive() or self.error or not self.play:
            raise ValueError(self.error or "The local growth client did not enter play and finish")
