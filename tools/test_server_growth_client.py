import io
import struct
import unittest
from unittest import mock

from server_growth_client import GrowthClient, read_varint, varint


class GrowthClientTests(unittest.TestCase):
    def test_varint_matches_protocol_bytes_and_rejects_unbounded_lengths(self):
        for value, wire in [(0, b"\0"), (127, b"\x7f"), (128, b"\x80\x01"), (767, b"\xff\x05"), (2097151, b"\xff\xff\x7f")]:
            self.assertEqual(varint(value), wire)
            self.assertEqual(read_varint(io.BytesIO(wire).read), value)
        with self.assertRaises(ValueError):
            read_varint(io.BytesIO(b"\x80" * 6).read)

    def test_local_offline_login_acknowledges_compression_configuration_and_known_packs(self):
        log = mock.Mock()
        log.is_file.return_value = True
        log.read_text.return_value = "Starting Minecraft server on 127.0.0.1:12345\nStructuraGrowthReady\n"
        login = b"\x03\x03\x80\x02\x02\x00\x02"
        for version, handshake in (("1.20.5", b"\x10\x00\xfe\x05"), ("1.21.1", b"\x10\x00\xff\x05")):
            with self.subTest(version=version):
                connection = mock.Mock()
                connection.recv = io.BytesIO(login + b"\x03\x00\x0e\x00\x02\x00\x03").read
                client = GrowthClient(log, version)
                with mock.patch("server_growth_client.socket.create_connection", return_value=connection) as connect:
                    client.run()
                connect.assert_called_once_with(("127.0.0.1", 12345), timeout=30)
                self.assertTrue(client.play)
                self.assertIsNone(client.error)
                self.assertEqual(connection.sendall.call_args_list[0].args[0][:4], handshake)
                self.assertEqual([call.args[0] for call in connection.sendall.call_args_list[-3:]],
                                 [b"\x02\x00\x03", b"\x03\x00\x07\x00", b"\x02\x00\x03"])
                connection.close.assert_called_once()

    def test_765_configuration_replies_to_keepalive_and_finishes_without_known_packs(self):
        connection = mock.Mock()
        token = struct.pack(">q", 765)
        keep_alive = b"\x0a\x00\x03" + token
        connection.recv = io.BytesIO(b"\x03\x03\x80\x02\x02\x00\x02" + keep_alive + b"\x02\x00\x02").read
        log = mock.Mock()
        log.is_file.return_value = True
        log.read_text.return_value = "Starting Minecraft server on 127.0.0.1:12345\nStructuraGrowthReady\n"
        client = GrowthClient(log, "1.20.4")
        with mock.patch("server_growth_client.socket.create_connection", return_value=connection):
            client.run()
        self.assertTrue(client.play)
        self.assertIsNone(client.error)
        messages = [call.args[0] for call in connection.sendall.call_args_list]
        self.assertEqual(messages[0][:4], b"\x10\x00\xfd\x05")
        self.assertEqual(messages[2:], [b"\x02\x00\x03", keep_alive, b"\x02\x00\x02"])

    def test_disconnect_before_play_remains_an_explicit_failure(self):
        connection = mock.Mock()
        connection.recv = io.BytesIO(b"\x01\x00").read
        log = mock.Mock()
        log.is_file.return_value = True
        log.read_text.return_value = "Starting Minecraft server on 127.0.0.1:12345\nStructuraGrowthReady\n"
        client = GrowthClient(log)
        with mock.patch("server_growth_client.socket.create_connection", return_value=connection):
            client.run()
        self.assertFalse(client.play)
        self.assertIn("disconnected during login", client.error)

    def test_item_use_matches_the_native_codec_and_waits_for_its_sequence_acknowledgement(self):
        for version, packet_id in (("1.20.4", 0x35), ("1.20.5", 0x38), ("1.21.1", 0x38)):
            payload = bytes([packet_id]) + bytes.fromhex("000000004000001040013f0000003f8000003f0000000001")
            for compressed in (False, True):
                with self.subTest(version=version, compressed=compressed):
                    client = GrowthClient(mock.Mock(), version)
                    client.play = True
                    client.compressed = compressed
                    client.connection = mock.Mock()
                    client.connection.sendall.side_effect = lambda _: client.handle_play(0x05, b"\x01")
                    result = client.use_on((1, 64, 1))
                    expected = bytes([len(payload) + int(compressed)]) + (b"\0" if compressed else b"") + payload
                    client.connection.sendall.assert_called_once_with(expected)
                    self.assertEqual(result, {"sent": 1, "sequence": 1, "acknowledged": 1})

    def test_play_teleports_and_keepalives_receive_the_native_protocol_acknowledgements(self):
        token = struct.pack(">q", 9007199254740993)
        for version, position, keep_in, keep_out in (("1.20.4", 0x3E, 0x24, 0x15), ("1.20.5", 0x40, 0x26, 0x18),
                                                    ("1.21.1", 0x40, 0x26, 0x18)):
            with self.subTest(version=version):
                client = GrowthClient(mock.Mock(), version)
                client.connection = mock.Mock()
                client.handle_play(position, bytes(33) + b"\xac\x02")
                self.assertEqual(client.teleports, 1)
                client.wait_teleport(0)
                client.connection.sendall.assert_called_with(b"\x03\x00\xac\x02")
                client.handle_play(keep_in, token)
                client.connection.sendall.assert_called_with(bytes([9, keep_out]) + token)

    def test_each_horizontal_face_encodes_its_surface_hit_coordinates(self):
        for face, cursor in [(2, (0.5, 0.5, 0.0)), (3, (0.5, 0.5, 1.0)), (4, (0.0, 0.5, 0.5)), (5, (1.0, 0.5, 0.5))]:
            client = GrowthClient(mock.Mock())
            client.play = True
            client.connection = mock.Mock()
            client.connection.sendall.side_effect = lambda _, value=client: value.handle_play(0x05, b"\x01")
            client.use_on((1, 64, 1), face=face)
            wire = client.connection.sendall.call_args.args[0]
            self.assertEqual(wire[11], face)
            self.assertEqual(struct.unpack(">fff", wire[12:24]), cursor)

    def test_an_unexpected_action_acknowledgement_or_closed_player_cannot_look_ready(self):
        client = GrowthClient(mock.Mock())
        with self.assertRaisesRegex(ValueError, "unexpected block-action sequence"):
            client.handle_play(0x05, b"\x01")
        client.closed = True
        with self.assertRaisesRegex(ValueError, "did not acknowledge"):
            client.wait_teleport(0)
        with self.assertRaisesRegex(ValueError, "connected player"):
            client.use_on((1, 64, 1))


if __name__ == "__main__":
    unittest.main()
