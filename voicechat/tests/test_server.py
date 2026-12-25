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
from types import SimpleNamespace
from unittest.mock import patch

from aiohttp import ClientSession, WSMsgType, web
from aiohttp.test_utils import TestClient, TestServer

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from server import (LOCATION_TTL, RECONNECT_TTL, Service, build_graph, ice_servers, load_config,
                    run, signaling_payload, topic_packet, write_callback_key)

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
            cfg.write_text(json.dumps({**CFG, "relay_only": "false"}))
            with self.assertRaises(ValueError):
                load_config(cfg)
            cfg.write_text(json.dumps({**CFG, "public_url": "https://voice.example.test:443/"}))
            self.assertEqual(load_config(cfg)["public_url"], CFG["public_url"])

    def test_callback_key_is_private_and_replaced(self):
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / "game.sock.auth"
            write_callback_key(path, "a" * 64)
            self.assertEqual(path.read_text(), "a" * 64)
            if os.name == "posix":
                self.assertEqual(path.stat().st_mode & 0o777, 0o600)
            write_callback_key(path, "b" * 64)
            self.assertEqual(path.read_text(), "b" * 64)

    def test_signaling_fields(self):
        for value in (None, {}, {"type": "offer", "sdp": []}, {"type": "answer", "sdp": "audio"},
                      {"type": "offer", "sdp": "a" * 50000}):
            self.assertIsNone(signaling_payload("offer", value))
        candidate = {"candidate": "candidate:1", "sdpMid": "0", "sdpMLineIndex": 0}
        self.assertEqual(signaling_payload("ice-candidate", {**candidate, "extra": 1}), candidate)
        self.assertIsNone(signaling_payload("ice-candidate", {"candidate": "a"}))
        self.assertIsNone(signaling_payload("ice-candidate", {**candidate, "sdpMLineIndex": -1}))
        self.assertIsNone(signaling_payload("ice-candidate", {**candidate, "candidate": "a" * 2049}))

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

    def test_admin_ghost_all_channels_are_proximity_only(self):
        # Ghost at (10,10,1): different voice rooms, global rooms, distance
        # boundary, different Z, absent physical position and muted speaker.
        codes = {G, A, B, C, "eeee", "ffff", "1111", "2222", "3333", "4444"}
        packet = {
            "cmd": "loc",
            "1_room_ghost": {G: [10, 10], "4444": [11, 10]},
            "1_room_common": {A: [20, 20], B: [21, 10]},
            "1_room_drone": {C: [12, 10], "3333": [11, 10]},
            "2_room_common": {"eeee": [10, 10]},
            "lobby_noprox": {"ffff": [1, 1], "1111": [1, 1], "2222": [1, 1]},
            "listeners": {G: [10, 10, 1]},
            "channel_positions": {G: [10, 10, 1], "4444": [11, 10, 1],
                                  A: [20, 20, 1], B: [21, 10, 1], C: [12, 10, 1],
                                  "eeee": [10, 10, 2], "ffff": [10, 12, 1],
                                  "1111": [10, 12, 2], "3333": [11, 10, 1]},
            "cant_speak": ["3333"],
        }
        graph = build_graph(packet, codes)
        self.assertEqual(graph[G]["peers"], {"4444": 1, A: 14.1, C: 2, "ffff": 2})
        self.assertEqual(graph[G]["falloff"], {A: 15, C: 15, "ffff": 15})
        self.assertGreater(1 - graph[G]["peers"][A] / graph[G]["falloff"][A], 0)
        for speaker in (A, C, "ffff"):
            self.assertEqual(graph[G]["modes"][speaker], "listen")
            self.assertEqual(graph[speaker]["modes"][G], "talk")
        self.assertNotIn(G, graph["4444"]["modes"])  # ordinary nearby ghost chat remains two-way
        # Turning off the toggle or opting out removes the new edges but not ghost-room peers.
        disabled = {k: v for k, v in packet.items() if k not in {"listeners", "channel_positions"}}
        graph = build_graph(disabled, codes)
        self.assertEqual(graph[G]["peers"], {"4444": 1})
        self.assertNotIn("falloff", graph[G])
        self.assertNotIn(G, graph[A].get("peers", {}))
        # An active listener who revives / switches out of the ghost room cannot retain access.
        packet["1_room_ghost"] = {"4444": [11, 10]}
        packet["1_room_common"][G] = [10, 10]
        revived = build_graph(packet, codes)
        self.assertNotIn("ffff", revived[G].get("peers", {}))

    def test_admin_ghost_range_does_not_change_normal_voice(self):
        packet = {"cmd": "loc", "1_room_ghost": {G: [10, 10], "eeee": [18, 10]},
                  "1_room_common": {A: [20, 10], B: [12, 10], C: [21, 10]},
                  "listeners": {G: [10, 10, 1], "eeee": [18, 10, 1]},
                  "channel_positions": {G: [10, 10, 1], "eeee": [18, 10, 1],
                                        A: [20, 10, 1], B: [12, 10, 1], C: [21, 10, 1]}}
        active = {A, B, C, G, "eeee"}
        enabled = build_graph(packet, active)
        self.assertEqual(enabled[G]["peers"], {A: 10, B: 2})
        self.assertEqual(enabled[G]["falloff"], {A: 15, B: 15})
        self.assertNotIn(B, enabled[A]["peers"])  # ordinary 8-tile pairs are out of range
        self.assertNotIn("falloff", enabled[A])
        disabled = build_graph({k: v for k, v in packet.items()
                                if k not in {"listeners", "channel_positions"}}, active)
        self.assertEqual(disabled[G], {"none": 1})
        self.assertEqual(disabled[A]["peers"], {C: 1})
        self.assertNotIn("falloff", disabled[A])

    def test_admin_ghost_listener_respects_deafness(self):
        packet = {"1_room_ghost": {G: [1, 1]}, "1_room_common": {A: [1, 2]},
                  "listeners": {G: [1, 1, 1]}, "channel_positions": {A: [1, 2, 1]},
                  "cant_hear": [G]}
        self.assertEqual(build_graph(packet, {G, A})[G], {"none": 1})

    def test_lobby_and_z_level_separation(self):
        graph = build_graph({"lobby_noprox": {A: [0, 0], B: [999, 999]},
                             "2_room_living": {C: [1, 1]}}, {A, B, C})
        self.assertEqual(graph[A]["peers"], {B: 0})
        self.assertEqual(graph[C], {"none": 1})


class SignalingTests(unittest.IsolatedAsyncioTestCase):
    async def asyncSetUp(self):
        self.callbacks = []
        self.resume_tokens = {}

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

    async def connect(self, token, has_microphone=True):
        ws = await self.client.ws_connect("/ws", headers={"Origin": CFG["public_url"]})
        await ws.send_json({"event": "join", "data": {"sessionId": token}})
        info = await self.read_event(ws, "session")
        self.assertEqual(info["relayOnly"], self.service.cfg.get("relay_only", False))
        self.resume_tokens[ws] = info["resumeToken"]
        await self.read_event(ws, "ice_servers")
        await ws.send_json({"event": "voice_ready", "data": {"has_microphone": has_microphone}})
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
        a2 = await self.connect(self.resume_tokens[a])
        self.assertEqual((await self.read_event(b, "loc"))["peers"], {A: 0})
        await self.service.game_command({"cmd": "disconnect", "userCode": A})
        self.assertNotIn(self.resume_tokens[a2], self.service.tokens)
        bad = await self.client.ws_connect("/ws", headers={"Origin": CFG["public_url"]})
        await bad.send_json({"event": "join", "data": {"sessionId": self.resume_tokens[a2]}})
        self.assertIn("invalid", (await self.read_event(bad, "update"))["data"])
        await bad.close()
        await a2.close()
        await b.close()

    async def test_replacing_live_tab_and_revoking_closes_socket(self):
        token = await self.register(A)
        old = await self.connect(token)
        replacement = await self.connect(self.resume_tokens[old])
        self.assertIn("another tab", (await self.read_event(old, "update"))["data"])
        closed = await asyncio.wait_for(old.receive(), 3)
        self.assertEqual(closed.type, WSMsgType.CLOSE)
        self.assertEqual(closed.data, 4001)
        self.assertIsNotNone(self.service.sessions[A].ws)
        await self.service.game_command({"cmd": "disconnect", "userCode": A})
        self.assertIn("BYOND", (await self.read_event(replacement, "update"))["data"])
        closed = await asyncio.wait_for(replacement.receive(), 3)
        self.assertEqual(closed.type, WSMsgType.CLOSE)
        self.assertEqual(closed.data, 4001)
        self.assertNotIn(self.resume_tokens[replacement], self.service.tokens)

    async def test_link_single_use_and_reconnect_deadline(self):
        self.service.cfg = {**CFG, "relay_only": True}
        token = await self.register(A)
        a = await self.connect(token)
        previous_servers = self.service.sessions[A].servers
        self.assertNotIn(token, self.service.tokens)
        duplicate = await self.client.ws_connect("/ws", headers={"Origin": CFG["public_url"]})
        await duplicate.send_json({"event": "join", "data": {"sessionId": token}})
        self.assertIn("already used", (await self.read_event(duplicate, "update"))["data"])
        self.assertEqual((await asyncio.wait_for(duplicate.receive(), 3)).data, 4001)
        self.assertTrue(self.service.sessions[A].ready)
        await a.close()
        a2 = await self.connect(self.resume_tokens[a])
        self.assertEqual(previous_servers, self.service.sessions[A].servers)
        self.assertNotIn(self.resume_tokens[a], self.service.tokens)
        self.assertNotEqual(self.resume_tokens[a2], self.resume_tokens[a])
        await a2.close()
        await self.service.expire(asyncio.get_running_loop().time() + RECONNECT_TTL + 1)
        self.assertNotIn(A, self.service.sessions)
        self.assertNotIn(self.resume_tokens[a2], self.service.tokens)

    async def test_stale_locations_remove_and_restore_peers(self):
        a, b = await self.connect(await self.register(A)), await self.connect(await self.register(B))
        packet = {"cmd": "loc", "1_room_living": {A: [1, 1], B: [1, 2]}}
        await self.service.game_command(packet)
        self.assertEqual((await self.read_event(a, "loc"))["peers"], {B: 1})
        await self.service.expire(self.service.last_location + LOCATION_TTL)
        self.assertEqual(await self.read_event(a, "loc"), {"none": 1})
        self.assertEqual(self.service.graph[B], {"none": 1})
        await self.service.game_command(packet)
        self.assertEqual((await self.read_event(a, "loc"))["peers"], {B: 1})
        await a.close()
        await b.close()

    async def test_browser_leave_revokes_session(self):
        a = await self.connect(await self.register(A))
        await a.send_json({"event": "disconnect_page"})
        self.assertIn("Disconnected", (await self.read_event(a, "update"))["data"])
        await a.close()
        self.assertNotIn(A, self.service.sessions)
        self.assertNotIn(self.resume_tokens[a], self.service.tokens)
        self.assertIn({"disconnect": A}, self.callbacks)

    async def test_in_game_mute_and_deafen_wait_for_reconnect(self):
        a = await self.connect(await self.register(A))
        await a.close()
        for control in ("deafen", "mute_mic", "mute_mic"):
            await self.service.game_command({"cmd": control, "userCode": A})
        self.assertEqual(self.service.sessions[A].pending_controls, {"mute_mic", "deafen"})
        ws = await self.client.ws_connect("/ws", headers={"Origin": CFG["public_url"]})
        await ws.send_json({"event": "join", "data": {"sessionId": self.resume_tokens[a]}})
        await self.read_event(ws, "ice_servers")
        await ws.send_json({"event": "voice_ready", "data": {"has_microphone": True}})
        await self.read_event(ws, "mute_mic")
        await self.read_event(ws, "deafen")
        await self.read_event(ws, "loc")
        self.assertFalse(self.service.sessions[A].pending_controls)
        await ws.close()

    async def test_browser_headers_and_asset_allowlist(self):
        async with self.client.get("/") as response:
            self.assertEqual(response.status, 200)
            policy = response.headers["Content-Security-Policy"]
            self.assertIn("wss://voice.example.test", policy)
            self.assertNotIn(" wss:;", policy)
            self.assertNotIn("unsafe-inline", policy)
            self.assertEqual(response.headers["Referrer-Policy"], "no-referrer")
            self.assertIn("camera=()", response.headers["Permissions-Policy"])
        for asset, status in (("voice-level.js", 200), ("server.py", 404), ("byond_node.sock.auth", 404)):
            async with self.client.get("/" + asset) as response:
                self.assertEqual(response.status, status)

    async def test_no_microphone_can_receive_in_both_peer_orderings(self):
        for listener, speaker in ((A, B), (B, A)):
            with self.subTest(listener=listener):
                token = await self.register(listener)
                listening = await self.connect(token, has_microphone=False)
                talking = await self.connect(await self.register(speaker))
                await self.service.game_command({"cmd": "loc", "1_room_living": {listener: [1, 1], speaker: [2, 1]}})
                self.assertEqual((await self.read_event(listening, "loc"))["modes"], {speaker: "listen"})
                self.assertEqual((await self.read_event(talking, "loc"))["modes"], {listener: "talk"})
                # The no-mic user can negotiate WebRTC in either code ordering.
                first, second = (listening, talking) if listener < speaker else (talking, listening)
                first_code, second_code = sorted((listener, speaker))
                await first.send_json({"event": "offer", "data": {"to": second_code, "offer": {"type": "offer", "sdp": "audio"}}})
                self.assertEqual((await self.read_event(second, "offer"))["from"], first_code)
                await second.send_json({"event": "answer", "data": {"to": first_code, "answer": {"type": "answer", "sdp": "audio"}}})
                self.assertEqual((await self.read_event(first, "answer"))["from"], second_code)
                await listening.close()
                self.assertEqual(await self.read_event(talking, "loc"), {"none": 1})
                # Reconnecting with no microphone restores listening, not speaking.
                listening = await self.connect(self.resume_tokens[listening], has_microphone=False)
                self.assertEqual((await self.read_event(talking, "loc"))["modes"], {listener: "talk"})
                self.assertEqual(self.service.graph[listener]["modes"], {speaker: "listen"})
                await listening.close()
                await talking.close()
                await self.service.game_command({"cmd": "loc"})

    async def test_enable_and_disable_microphone_without_rejoining(self):
        a = await self.connect(await self.register(A), has_microphone=False)
        b = await self.connect(await self.register(B), has_microphone=False)
        await self.service.game_command({"cmd": "loc", "room_noprox": {A: [1, 1], B: [1, 1]}})
        self.assertEqual(self.service.graph[A], {"none": 1})
        self.assertEqual(self.service.graph[B], {"none": 1})
        # A fake speaking notification from a microphone-free client is ignored.
        await a.send_json({"event": "voice_activity", "data": {"active": True}})
        await asyncio.sleep(.2)
        self.assertFalse(any(d.get("voice_activity") == A and d.get("active") for d in self.callbacks))
        await b.send_json({"event": "voice_ready", "data": {"has_microphone": True}})
        self.assertEqual((await self.read_event(a, "loc"))["modes"], {B: "listen"})
        self.assertEqual((await self.read_event(b, "loc"))["modes"], {A: "talk"})
        await a.send_json({"event": "voice_ready", "data": {"has_microphone": True}})
        self.assertEqual((await self.read_event(a, "loc"))["modes"], {})
        self.assertEqual((await self.read_event(b, "loc"))["modes"], {})
        await a.send_json({"event": "voice_activity", "data": {"active": True}})
        await asyncio.sleep(.2)
        self.assertTrue(any(d.get("voice_activity") == A and d.get("active") for d in self.callbacks))
        await a.send_json({"event": "voice_ready", "data": {"has_microphone": False}})
        self.assertEqual((await self.read_event(a, "loc"))["modes"], {B: "listen"})
        self.assertEqual((await self.read_event(b, "loc"))["modes"], {A: "talk"})
        await asyncio.sleep(.05)
        self.assertFalse(self.service.sessions[A].voice)
        self.assertEqual(sum(d.get("confirmed") == A for d in self.callbacks), 1)
        await a.close()
        await b.close()

    async def test_admin_ghost_toggle_refreshes_connected_clients(self):
        ghost, living = await self.connect(await self.register(G)), await self.connect(await self.register(A))
        base = {"cmd": "loc", "1_room_ghost": {G: [5, 5]}, "1_room_drone": {A: [15, 5]}}
        await self.service.game_command(base)
        await self.service.game_command({**base, "listeners": {G: [5, 5, 1]},
                                        "channel_positions": {A: [15, 5, 1], G: [5, 5, 1]}})
        enabled = await self.read_event(ghost, "loc")
        self.assertEqual(enabled["modes"], {A: "listen"})
        self.assertEqual(enabled["peers"], {A: 10})
        self.assertEqual(enabled["falloff"], {A: 15})
        self.assertEqual((await self.read_event(living, "loc"))["modes"], {G: "talk"})
        await self.service.game_command(base)
        self.assertEqual(await self.read_event(ghost, "loc"), {"none": 1})
        self.assertEqual(await self.read_event(living, "loc"), {"none": 1})
        await ghost.close()
        await living.close()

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


class LegacyWebSocketTests(SignalingTests):
    async def asyncSetUp(self):
        # aiohttp 3.8 (Debian 12 / TGS) derives truthiness from an empty
        # response metadata mapping, even when the WebSocket is connected.
        # Exercise that behavior on modern aiohttp as well.
        truthiness = patch.object(web.WebSocketResponse, "__bool__", lambda self: bool(len(self)), create=True)
        truthiness.start()
        self.addCleanup(truthiness.stop)
        await super().asyncSetUp()


class ProcessTests(unittest.IsolatedAsyncioTestCase):
    async def test_service_lifecycle_without_unix_socket_support(self):
        # Run real HTTP startup and key publication even on hosts that lack AF_UNIX.
        with tempfile.TemporaryDirectory() as directory:
            config = Path(directory) / "config.json"
            config.write_text(json.dumps(CFG))
            auth = Path(directory) / "game.sock.auth"
            args = SimpleNamespace(config=config, socket=Path(directory) / "game.sock",
                                   port=0, byond_pid=os.getpid(), byond_port=0)
            callbacks = []
            loop = asyncio.get_running_loop()
            pipe = None

            async def start_pipe(handler, path):
                nonlocal pipe
                self.assertEqual(path, args.socket)
                pipe = await asyncio.start_server(handler, "127.0.0.1", 0)
                return pipe

            async def notify(port, key, data):
                self.assertEqual(key, auth.read_text())
                self.assertEqual(len(key), 64)
                callbacks.append(data)
                if data.get("service_started"):
                    _, writer = await asyncio.open_connection("127.0.0.1", pipe.sockets[0].getsockname()[1])
                    writer.write(b'{"cmd":"stop_voicechat"}')
                    await writer.drain()
                    writer.close()
                    await writer.wait_closed()

            with (
                patch("server.asyncio.start_unix_server", start_pipe, create=True),
                patch("server.notify_game", notify),
                patch.object(loop, "add_signal_handler"),
            ):
                await asyncio.wait_for(run(args), 5)
            self.assertEqual(callbacks, [{"service_started": 1}, {"service_stopped": 1}])
            self.assertFalse(auth.exists())
            self.assertFalse(pipe.is_serving())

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
                started = await asyncio.wait_for(callbacks.get(), 5)
                self.assertEqual(started["service_started"], 1)
                auth_file = Path(str(pipe) + ".auth")
                self.assertEqual(started["callback_key"], auth_file.read_text())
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
                self.assertEqual(registered["callback_key"], started["callback_key"])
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
                self.assertFalse(auth_file.exists())
            finally:
                if process.returncode is None:
                    process.kill()
                    await process.wait()
                game.close()
                await game.wait_closed()


if __name__ == "__main__":
    unittest.main()
