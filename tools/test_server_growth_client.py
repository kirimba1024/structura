import io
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
        connection = mock.Mock()
        connection.recv = io.BytesIO(b"\x03\x03\x80\x02\x02\x00\x02\x03\x00\x0e\x00\x02\x00\x03").read
        log = mock.Mock()
        log.is_file.return_value = True
        log.read_text.return_value = "Starting Minecraft server on 127.0.0.1:12345\nStructuraGrowthReady\n"
        client = GrowthClient(log)
        with mock.patch("server_growth_client.socket.create_connection", return_value=connection) as connect:
            client.run()
        connect.assert_called_once_with(("127.0.0.1", 12345), timeout=30)
        self.assertTrue(client.play)
        self.assertIsNone(client.error)
        self.assertEqual([call.args[0] for call in connection.sendall.call_args_list[-3:]],
                         [b"\x02\x00\x03", b"\x03\x00\x07\x00", b"\x02\x00\x03"])
        connection.close.assert_called_once()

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


if __name__ == "__main__":
    unittest.main()
