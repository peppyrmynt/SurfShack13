import asyncio
import base64
import hashlib
import hmac
import json
import os
import socket
import struct
import sys
import tempfile
import unittest
from pathlib import Path

from aiohttp import ClientSession, WSMsgType
from aiohttp.test_utils import TestClient, TestServer

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from server import Service, build_graph, ice_servers, load_config, topic_packet

CFG = {
    "public_url": "https://voice.example.test",
    "secret": "test-only-secret-1234567890123456789012",
    "turn_urls": ["turn:turn.example.test:3478?transport=udp",
                  "turn:turn.example.test:3478?transport=tcp",
                  "turns:turn.example.test:443?transport=tcp"],
    "stun_urls": ["stun:turn.example.test:3478"],
}
A, B, G, C = "aaaa", "bbbb", "cccc", "dddd"


class ProtocolTests(unittest.TestCase):
    def test_coturn_credential(self):
        relay = ice_servers(CFG, 100)[1]
        self.assertEqual(relay["username"].split(":")[0], str(100 + 12 * 3600))
        self.assertEqual(relay["credential"], base64.b64encode(
            hmac.new(CFG["secret"].encode(), relay["username"].encode(), hashlib.sha1).digest()).decode())
        self.assertEqual(relay["urls"], CFG["turn_urls"])

    def test_no_insecure_configuration(self):
        with tempfile.TemporaryDirectory() as directory:
            cfg = Path(directory) / "config.json"
            cfg.write_text(json.dumps({**CFG, "public_url": "http://voice.example.test"}))
            with self.assertRaises(ValueError):
                load_config(cfg)
            cfg.write_text(json.dumps(CFG))
            self.assertEqual(load_config(cfg), CFG)

    def test_topic_length_and_marker(self):
        packet = topic_packet({"confirmed": A})
        self.assertEqual(packet[:2], b"\0\x83")
        self.assertEqual(struct.unpack("!H", packet[2:4])[0], len(packet) - 4)
        self.assertEqual(packet[9:-1], b'?{"voicechat":1,"confirmed":"aaaa"}')

    def test_proximity_ghosts_mute_deaf_and_nullspace(self):
        packet = {"cmd": "loc", "1_room_living": {A: [10, 10], B: [12, 10], C: [19, 10]},
                  "1_room_ghost": {G: [11, 10]}, "listeners": {G: [11, 10, 1]},
                  "cant_speak": [B], "cant_hear": [A]}
        graph = build_graph(packet, {A, B, C, G})
        self.assertEqual(graph[A]["modes"][B], "talk")
        self.assertEqual(graph[B]["modes"][A], "listen")
        self.assertEqual(graph[G]["modes"][A], "listen")
        self.assertNotIn(B, graph[G]["peers"])
        self.assertNotIn(C, graph[A]["peers"])
        self.assertEqual(build_graph({"cmd": "loc"}, {A, B})[A], {"none": 1})

    def test_lobby_and_z_level_separation(self):
        graph = build_graph({"lobby_noprox": {A: [0, 0], B: [999, 999]},
                             "2_room_living": {C: [1, 1]}}, {A, B, C})
        self.assertEqual(graph[A]["peers"], {B: 0})
        self.assertEqual(graph[C], {"none": 1})


class SignalingTests(unittest.IsolatedAsyncioTestCase):
    async def asyncSetUp(self):
        self.callbacks = []

        async def notify(data):
            self.callbacks.append(data)

        self.service = Service(CFG, notify)
        self.client = TestClient(TestServer(self.service.app()))
        await self.client.start_server()

    async def asyncTearDown(self):
        await self.client.close()
        if self.service.tasks:
            await asyncio.gather(*self.service.tasks, return_exceptions=True)

    async def read_event(self, ws, event):
        async def receive():
            while True:
                message = await ws.receive()
                self.assertEqual(message.type, WSMsgType.TEXT)
                value = json.loads(message.data)
                if value["event"] == event:
                    return value["data"]
        return await asyncio.wait_for(receive(), 3)

    async def register(self, code):
        await self.service.game_command({"cmd": "register", "userCode": code})
        return self.service.sessions[code].token

    async def connect(self, token):
        ws = await self.client.ws_connect("/ws", headers={"Origin": CFG["public_url"]})
        await ws.send_json({"event": "join", "data": {"sessionId": token}})
        await self.read_event(ws, "ice_servers")
        await ws.send_json({"event": "mic_access_granted"})
        await self.read_event(ws, "loc")
        return ws

    async def test_reconnect_pairing_and_revocation(self):
        token_a, token_b = await self.register(A), await self.register(B)
        a, b = await self.connect(token_a), await self.connect(token_b)
        await self.service.game_command({"cmd": "loc", "room_noprox": {A: [1, 1], B: [1, 1]}})
        self.assertEqual((await self.read_event(a, "loc"))["peers"], {B: 0})
        self.assertEqual((await self.read_event(b, "loc"))["peers"], {A: 0})
        await a.send_json({"event": "offer", "data": {"to": B, "offer": {"type": "offer", "sdp": "test"}}})
        self.assertEqual((await self.read_event(b, "offer"))["from"], A)
        await a.close()
        self.assertEqual(await self.read_event(b, "loc"), {"none": 1})
        a2 = await self.connect(token_a)
        self.assertEqual((await self.read_event(b, "loc"))["peers"], {A: 0})
        await self.service.game_command({"cmd": "disconnect", "userCode": A})
        self.assertNotIn(token_a, self.service.tokens)
        bad = await self.client.ws_connect("/ws", headers={"Origin": CFG["public_url"]})
        await bad.send_json({"event": "join", "data": {"sessionId": token_a}})
        self.assertIn("invalid", (await self.read_event(bad, "update"))["data"])
        await bad.close()
        await a2.close()
        await b.close()

    async def test_reject_out_of_graph_and_malformed_messages(self):
        a, b = await self.connect(await self.register(A)), await self.connect(await self.register(B))
        await a.send_json({"event": "offer", "data": {"to": B, "offer": {"type": "offer"}}})
        await a.send_str("not json")
        await a.send_json({"event": "offer", "data": {"to": []}})
        # The forbidden offer never reaches B; server remains functional.
        with self.assertRaises(asyncio.TimeoutError):
            await asyncio.wait_for(b.receive(), .15)
        await self.service.game_command({"cmd": "loc", "lobby_noprox": {A: [0, 0], B: [0, 0]}})
        self.assertEqual((await self.read_event(b, "loc"))["peers"], {A: 0})
        await a.close()
        await b.close()

    async def test_wrong_origin_no_connection(self):
        with self.assertRaises(Exception) as error:
            await self.client.ws_connect("/ws", headers={"Origin": "https://evil.example"})
        self.assertEqual(error.exception.status, 403)

    async def test_listener_and_voice_activity_rate(self):
        a = await self.connect(await self.register(A))
        for i in range(20):
            await a.send_json({"event": "voice_activity", "data": {"active": bool(i % 2)}})
        await asyncio.sleep(.25)
        voice = [data for data in self.callbacks if "voice_activity" in data]
        self.assertLessEqual(len(voice), 2)
        self.assertTrue(voice[-1]["active"])
        await a.close()


class ProcessTests(unittest.IsolatedAsyncioTestCase):
    async def test_real_unix_socket_and_byond_callbacks(self):
        try:
            with socket.socket(socket.AF_UNIX):
                pass
        except (AttributeError, PermissionError, OSError):
            self.skipTest("Unix-domain socket creation is unavailable in this environment")
        callbacks = asyncio.Queue()

        async def topic(reader, writer):
            data = await reader.read()
            if data.startswith(b"\0\x83"):
                await callbacks.put(json.loads(data[10:-1]))
            writer.close()
            await writer.wait_closed()

        game = await asyncio.start_server(topic, "127.0.0.1", 0)
        byond_port = game.sockets[0].getsockname()[1]
        with socket.socket() as sock:
            sock.bind(("127.0.0.1", 0))
            port = sock.getsockname()[1]
        with tempfile.TemporaryDirectory() as directory:
            config = Path(directory) / "config.json"
            config.write_text(json.dumps(CFG))
            pipe = Path(directory) / "game.sock"
            process = await asyncio.create_subprocess_exec(
                sys.executable, str(Path(__file__).resolve().parents[1] / "server.py"),
                "--port", str(port), "--byond-port", str(byond_port),
                "--byond-pid", str(os.getpid()), "--config", str(config), "--socket", str(pipe),
                stdout=asyncio.subprocess.DEVNULL, stderr=None)
            try:
                self.assertEqual((await asyncio.wait_for(callbacks.get(), 5))["service_started"], 1)
                self.assertEqual(pipe.stat().st_mode & 0o777, 0o700)
                # Simulate the BYOND native library splitting a JSON stream across writes.
                _, writer = await asyncio.open_unix_connection(pipe)
                writer.write(b'{"cmd":"reg')
                await writer.drain()
                await asyncio.sleep(.03)
                writer.write(b'ister","userCode":"aaaa"}')
                await writer.drain()
                writer.close()
                await writer.wait_closed()
                registered = await asyncio.wait_for(callbacks.get(), 5)
                self.assertEqual(registered["registered"], A)
                self.assertEqual(len(registered["sessionId"]), 64)
                async with ClientSession() as client:
                    async with client.get(f"http://127.0.0.1:{port}/voicechat.html") as response:
                        self.assertEqual(response.status, 200)
                        self.assertIn("Voice Chat", await response.text())
                    async with client.get(f"http://127.0.0.1:{port}/server.py") as response:
                        self.assertEqual(response.status, 404)
                _, writer = await asyncio.open_unix_connection(pipe)
                writer.write(b'{"cmd":"stop_voicechat"}')
                await writer.drain()
                writer.close()
                await writer.wait_closed()
                self.assertEqual(await asyncio.wait_for(process.wait(), 5), 0)
                self.assertFalse(pipe.exists())
            finally:
                if process.returncode is None:
                    process.kill()
                    await process.wait()
                game.close()
                await game.wait_closed()


if __name__ == "__main__":
    unittest.main()
