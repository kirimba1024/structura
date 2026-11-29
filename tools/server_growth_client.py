from dataclasses import dataclass
import io
import re
import socket
import struct
import threading
import time
import uuid
import zlib


FACE_OFFSETS = ((0, -1, 0), (0, 1, 0), (0, 0, -1), (0, 0, 1), (-1, 0, 0), (1, 0, 0))


@dataclass(frozen=True)
class GrowthProtocol:
    number: int
    configuration_finish: int = 0x03
    configuration_keep_alive: int = 0x04
    configuration_disconnect: int = 0x02
    known_packs: bool = True
    player_position: int = 0x40
    clientbound_keep_alive: int = 0x26
    serverbound_keep_alive: int = 0x18
    play_disconnect: int = 0x1D
    use_item_on: int = 0x38


PROTOCOLS = {
    "1.20.4": GrowthProtocol(765, configuration_finish=0x02, configuration_keep_alive=0x03,
                             configuration_disconnect=0x01, known_packs=False, player_position=0x3E,
                             clientbound_keep_alive=0x24, serverbound_keep_alive=0x15, play_disconnect=0x1B, use_item_on=0x35),
    "1.20.5": GrowthProtocol(766),
    "1.21.1": GrowthProtocol(767),
}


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

    def __init__(self, log, version="1.21.1"):
        self.log = log
        self.protocol = PROTOCOLS[version]
        self.connection = None
        self.stopped = threading.Event()
        self.error = None
        self.play = False
        self.compressed = False
        self.write_lock = threading.Lock()
        self.changed = threading.Condition()
        self.closed = False
        self.teleports = 0
        self.sequence = 0
        self.acknowledged = 0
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

    def send(self, kind, payload=b""):
        packet = varint(kind) + payload
        if self.compressed:
            packet = b"\0" + packet
        with self.write_lock:
            self.connection.sendall(varint(len(packet)) + packet)

    def wait_for(self, predicate):
        with self.changed:
            ready = self.changed.wait_for(lambda: predicate() or self.closed or self.error, timeout=5)
            if not ready or not predicate():
                raise ValueError(self.error or "The local player did not acknowledge its action within five seconds")

    def wait_teleport(self, previous):
        self.wait_for(lambda: self.teleports > previous)

    def use_on(self, point, count=1, face=1):
        if not self.play or self.closed or not 1 <= count <= 64 or not 0 <= face < len(FACE_OFFSETS):
            raise ValueError("Item use requires a connected player and a bounded action count")
        x, y, z = point
        position = ((x & 0x3ffffff) << 38) | ((z & 0x3ffffff) << 12) | (y & 0xfff)
        cursor = [0.5 + offset * 0.5 for offset in FACE_OFFSETS[face]]
        hit = b"\0" + struct.pack(">Q", position) + varint(face) + struct.pack(">fff?", *cursor, False)
        first = self.sequence + 1
        self.sequence += count
        for sequence in range(first, self.sequence + 1):
            self.send(self.protocol.use_item_on, hit + varint(sequence))
        self.wait_for(lambda: self.acknowledged >= self.sequence)
        return {"sent": count, "sequence": self.sequence, "acknowledged": self.acknowledged}

    def handle_play(self, kind, payload):
        if kind == self.protocol.player_position:
            teleport = read_varint(io.BytesIO(payload[33:]).read)
            self.send(0, varint(teleport))
            with self.changed:
                self.teleports += 1
                self.changed.notify_all()
        elif kind == self.protocol.clientbound_keep_alive:
            self.send(self.protocol.serverbound_keep_alive, payload)
        elif kind == 0x05:
            sequence = read_varint(io.BytesIO(payload).read)
            if not self.acknowledged <= sequence <= self.sequence:
                raise ValueError("The local server acknowledged an unexpected block-action sequence")
            with self.changed:
                self.acknowledged = sequence
                self.changed.notify_all()
        elif kind == self.protocol.play_disconnect and self.sequence and not self.stopped.is_set():
            raise ValueError("The local player was disconnected during play")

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
            host = b"localhost"
            self.send(0, varint(self.protocol.number) + varint(len(host)) + host + struct.pack(">H", int(port[1])) + varint(2))
            name = self.name.encode()
            self.send(0, varint(len(name)) + name + uuid.UUID(int=0).bytes)
            state = "login"
            while not self.stopped.is_set():
                length = read_varint(self.read)
                if not 0 < length <= 8 << 20:
                    raise ValueError("The local Minecraft packet exceeds its limit")
                packet = self.read(length)
                if self.compressed:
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
                        self.compressed = True
                    elif kind == 2:
                        self.send(3)
                        state = "configuration"
                    elif kind == 0:
                        raise ValueError("The local growth client was disconnected during login")
                elif state == "configuration":
                    if self.protocol.known_packs and kind == 0x0E:
                        self.send(7, varint(0))
                    elif kind == self.protocol.configuration_keep_alive:
                        self.send(kind, payload)
                    elif kind == self.protocol.configuration_finish:
                        self.send(kind)
                        state = "play"
                        self.play = True
                    elif kind == self.protocol.configuration_disconnect:
                        raise ValueError("The local growth client was disconnected during configuration")
                elif state == "play":
                    self.handle_play(kind, payload)
        except (EOFError, OSError) as error:
            if not self.stopped.is_set() and not self.play:
                self.error = str(error)
        except Exception as error:
            self.error = str(error)
        finally:
            with self.changed:
                self.closed = True
                self.changed.notify_all()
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
