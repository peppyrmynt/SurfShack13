"""Surf Shack WebRTC signaling. BYOND is authoritative for the peer graph.

No public API can register sessions or set player locations. The game supplies
these over a private Unix socket; audio itself is still WebRTC (direct or coturn).
"""
import argparse
import asyncio
import base64
import contextlib
import hashlib
import hmac
import json
import logging
import math
import os
from pathlib import Path
import re
import secrets
import signal
import stat
import struct
import time
from dataclasses import dataclass, field
from urllib.parse import urlsplit

from aiohttp import web, WSMsgType

ROOT = Path(__file__).resolve().parent
PUBLIC = ROOT / "public"
ASSETS = {"voicechat.html", "voicechat.js", "style.css", "stopclown.png", "megaphone.png", "fastclown.gif"}
MAX_GAME_PACKET = 256 * 1024
MAX_MESSAGE = 64 * 1024
PENDING_TTL = 120
TURN_TTL = 12 * 3600
HEARING_RANGE = 7
ADMIN_GHOST_HEARING_RANGE = 10
# A square radius of 10 has a diagonal distance of about 14.14.
# Keep the outermost tiles audible without changing ordinary volume falloff.
ADMIN_GHOST_FALLOFF = 15
CODE = re.compile(r"[a-f0-9]{4,32}\Z")
LOG = logging.getLogger("voicechat")


def load_config(path):
    cfg = json.loads(Path(path).read_text())
    url = urlsplit(cfg["public_url"])
    if url.scheme != "https" or not url.hostname or url.path not in ("", "/") or url.query or url.fragment or url.username or url.password:
        raise ValueError("public_url must be a bare HTTPS origin")
    cfg["public_url"] = cfg["public_url"].rstrip("/")
    if not isinstance(cfg["secret"], str) or len(cfg["secret"]) < 32 or cfg["secret"].startswith("REPLACE_WITH_"):
        raise ValueError("coturn shared secret must have at least 32 characters")
    urls = cfg["turn_urls"]
    if not isinstance(urls, list) or not urls or any(not isinstance(u, str) or not u.startswith(("turn:", "turns:")) for u in urls):
        raise ValueError("turn_urls must contain TURN URLs")
    if not any(u.startswith("turns:") for u in urls):
        LOG.warning("No TURN TLS endpoint configured; restrictive networks may fail")
    stun = cfg.get("stun_urls", [])
    if not isinstance(stun, list) or any(not isinstance(u, str) or not u.startswith("stun:") for u in stun):
        raise ValueError("stun_urls must contain STUN URLs")
    return cfg


def ice_servers(cfg, now=None):
    # RFC-compatible coturn REST credentials; never use a session token as TURN password.
    expiry = int(time.time() if now is None else now) + TURN_TTL
    username = f"{expiry}:{secrets.token_hex(12)}"
    credential = base64.b64encode(hmac.new(cfg["secret"].encode(), username.encode(), hashlib.sha1).digest()).decode()
    result = [{"urls": cfg["turn_urls"], "username": username, "credential": credential}]
    if cfg.get("stun_urls"):
        result.insert(0, {"urls": cfg["stun_urls"]})
    return result


def topic_packet(data):
    # BYOND's 0x83 world/Topic packet, with byte (not character) length.
    body = ("?" + json.dumps({"voicechat": 1, **data}, separators=(",", ":"))).encode()
    if len(body) + 6 > 65535:
        raise ValueError("BYOND topic too large")
    return b"\x00\x83" + struct.pack("!H", len(body) + 6) + b"\0" * 5 + body + b"\0"


async def notify_game(port, data):
    try:
        _, writer = await asyncio.wait_for(asyncio.open_connection("127.0.0.1", port), 2)
        try:
            writer.write(topic_packet(data))
            await asyncio.wait_for(writer.drain(), 2)
        finally:
            writer.close()
            await writer.wait_closed()
    except (OSError, asyncio.TimeoutError):
        LOG.warning("BYOND callback failed (%s)", next(iter(data)))


def build_graph(packet, active, without_microphone=()):
    """Return distances and one-way modes for connected users only."""
    peers = {code: {} for code in active}
    modes = {code: {} for code in active}
    falloff = {code: {} for code in active}
    cant_speak = set(packet.get("cant_speak") or []) | set(without_microphone)
    cant_hear = set(packet.get("cant_hear") or [])
    rooms = {key: {code: pos for code, pos in room.items()
                   if code in active and isinstance(pos, list) and len(pos) >= 2
                   and all(isinstance(v, (int, float)) and math.isfinite(v) for v in pos[:2])}
             for key, room in packet.items()
             if key not in {"cmd", "listeners", "channel_positions", "cant_speak", "cant_hear"} and isinstance(room, dict)}

    def distance(a, b, max_tiles=HEARING_RANGE):
        dx, dy = abs(a[0] - b[0]), abs(a[1] - b[1])
        return round(math.hypot(dx, dy), 1) if dx <= max_tiles and dy <= max_tiles else None

    def heard(speaker, listener):
        return speaker not in cant_speak and listener not in cant_hear

    def connect(a, b, dist, a_to_b, b_to_a):
        if dist is None or not (a_to_b or b_to_a):
            return
        peers[a][b] = peers[b][a] = dist
        if a_to_b != b_to_a:
            modes[a][b] = "talk" if a_to_b else "listen"
            modes[b][a] = "talk" if b_to_a else "listen"

    for room_name, room in rooms.items():
        codes = list(room)
        for i, a in enumerate(codes):
            for b in codes[i + 1:]:
                dist = 0 if room_name.endswith("_noprox") else distance(room[a], room[b])
                connect(a, b, dist, heard(a, b), heard(b, a))

    # BYOND supplies real positions for all room members when admin-enabled ghost
    # cross-channel hearing is active. Even global (non-proximity) rooms are heard
    # only at their player's physical position, never from another Z-level.
    listeners = packet.get("listeners") or {}
    channel_positions = packet.get("channel_positions") or {}
    ghost_members = {code for name, room in rooms.items() if name.endswith("_room_ghost") for code in room}

    def valid_position(pos):
        return (isinstance(pos, list) and len(pos) == 3
                and all(isinstance(v, (int, float)) and math.isfinite(v) for v in pos))

    if isinstance(listeners, dict) and isinstance(channel_positions, dict):
        for ghost, pos in listeners.items():
            if ghost not in ghost_members or not valid_position(pos):
                continue
            for room_name, room in rooms.items():
                # Keep ordinary same-room voice (including ghost chat) unchanged.
                if ghost in room:
                    continue
                for speaker, other in room.items():
                    if speaker == ghost or speaker in peers[ghost] or not heard(speaker, ghost):
                        continue
                    physical = channel_positions.get(speaker)
                    if valid_position(physical):
                        if physical[2] != pos[2]:
                            continue
                        dist = distance(pos, physical, ADMIN_GHOST_HEARING_RANGE)
                    elif not room_name.endswith("_noprox") and room_name.startswith(f"{pos[2]}_"):
                        # Backwards-compatible with older location packets for proximity rooms.
                        dist = distance(pos, other, ADMIN_GHOST_HEARING_RANGE)
                    else:
                        continue
                    # Never add a new speaking route out of the ghost's room.
                    if dist is not None:
                        connect(ghost, speaker, dist, False, True)
                        falloff[ghost][speaker] = ADMIN_GHOST_FALLOFF
    return {code: {"peers": peers[code], "own": code, "modes": modes[code],
                   **({"falloff": falloff[code]} if falloff[code] else {})} if peers[code] else {"none": 1}
            for code in active}


@dataclass
class Session:
    code: str
    token: str
    expires: float
    ws: web.WebSocketResponse | None = None
    ready: bool = False
    has_microphone: bool = False
    last_packet: dict | None = None
    last_voice: float = 0
    voice: bool = False
    pending_voice: bool = False
    voice_task: asyncio.Task | None = None
    last_failure: dict = field(default_factory=dict)
    last_ice: float = 0
    # Pending join expires; after authentication the session can reconnect until BYOND revokes it.


class Service:
    def __init__(self, cfg, notify):
        self.cfg, self.notify = cfg, notify
        self.sessions = {}
        self.tokens = {}
        self.locations = {}
        self.graph = {}
        self.lock = asyncio.Lock()
        self.stopped = asyncio.Event()
        self.socket_count = 0
        self.tasks = set()

    async def emit(self, ws, event, data=None):
        if ws is not None and not ws.closed:
            try:
                await asyncio.wait_for(ws.send_json({"event": event, "data": data}), 2)
            except (ConnectionError, RuntimeError, asyncio.TimeoutError):
                await ws.close()

    async def status(self, ws, message):
        await self.emit(ws, "update", {"type": "status", "data": message})

    def background(self, coro):
        task = asyncio.create_task(coro)
        self.tasks.add(task)
        task.add_done_callback(self.tasks.discard)
        return task

    async def reset_peer(self, code):
        # Only users who had a graph edge need a reset; don't reveal unrelated ghosts.
        for other, session in self.sessions.items():
            if other == code or code in self.graph.get(other, {}).get("peers", {}):
                session.last_packet = None
                await self.emit(session.ws, "peer-reset", {"userCode": code})

    async def publish(self):
        active = {s.code for s in self.sessions.values() if s.ws is not None and not s.ws.closed and s.ready}
        without_microphone = {code for code in active if not self.sessions[code].has_microphone}
        self.graph = build_graph(self.locations, active, without_microphone)
        for code, packet in self.graph.items():
            session = self.sessions[code]
            if packet != session.last_packet:
                session.last_packet = packet
                await self.emit(session.ws, "loc", packet)

    async def revoke(self, session, message):
        await self.reset_peer(session.code)
        self.sessions.pop(session.code, None)
        self.tokens.pop(session.token, None)
        if session.voice_task:
            session.voice_task.cancel()
        # Older aiohttp sessions are mappings and can be falsy while connected.
        if session.ws is not None:
            await self.status(session.ws, message)
            await session.ws.close(code=4001, message=b"session ended")
        await self.publish()

    async def game_command(self, data):
        if not isinstance(data, dict):
            return
        cmd, code = data.get("cmd"), data.get("userCode")
        async with self.lock:
            if cmd == "register" and isinstance(code, str) and CODE.fullmatch(code):
                if code in self.sessions:
                    await self.revoke(self.sessions[code], "Disconnected: new session")
                token = secrets.token_hex(32)
                s = Session(code, token, time.monotonic() + PENDING_TTL)
                self.sessions[code] = s
                self.tokens[token] = s
                self.background(self.notify({"registered": code, "sessionId": token, "public_url": self.cfg["public_url"]}))
            elif cmd == "loc":
                self.locations = data
                await self.publish()
            elif cmd == "disconnect" and isinstance(code, str) and code in self.sessions:
                await self.revoke(self.sessions[code], "Disconnected from BYOND")
            elif cmd in ("mute_mic", "deafen") and isinstance(code, str) and code in self.sessions:
                await self.emit(self.sessions[code].ws, cmd)
            elif cmd == "mute_userCode":
                source, target = data.get("userCodeFiring"), data.get("userCodeMuting")
                if isinstance(source, str) and source in self.sessions and isinstance(target, str):
                    await self.emit(self.sessions[source].ws, "mute_usercode", {"userCode": target, "mute": bool(data.get("muting"))})
            elif cmd == "stop_voicechat":
                self.stopped.set()
            elif cmd == "ping":
                self.background(self.notify({"pong": "voicechat", "time": data.get("time")}))

    async def game_socket(self, reader, writer):
        try:
            chunks = bytearray()
            while True:
                chunk = await asyncio.wait_for(reader.read(65536), 2)
                if not chunk:
                    break
                chunks.extend(chunk)
                if len(chunks) > MAX_GAME_PACKET:
                    return
            if chunks:
                await self.game_command(json.loads(chunks))
        except (ValueError, TypeError, OSError, asyncio.TimeoutError):
            LOG.warning("Rejected invalid game packet")
        finally:
            writer.close()
            with contextlib.suppress(OSError):
                await writer.wait_closed()

    async def flush_voice(self, session):
        await asyncio.sleep(max(0, .15 - (time.monotonic() - session.last_voice)))
        async with self.lock:
            if self.sessions.get(session.code) is not session or session.ws is None or session.ws.closed:
                return
            active = session.pending_voice
            if active != session.voice:
                session.voice, session.last_voice = active, time.monotonic()
                self.background(self.notify({"voice_activity": session.code, "active": active}))
            session.voice_task = None

    async def browser_event(self, session, ws, event, data):
        if session.ws is not ws:
            return
        code = session.code
        if event in ("voice_ready", "mic_access_granted"):
            # Hearing does not require microphone access. Keep the legacy event
            # for clients still running the previous voicechat page.
            has_microphone = True if event == "mic_access_granted" else data.get("has_microphone")
            if not isinstance(has_microphone, bool):
                return
            changed = not session.ready or session.has_microphone != has_microphone
            session.has_microphone = has_microphone
            if not session.ready:
                session.ready = True
                self.background(self.notify({"confirmed": code}))
            if not has_microphone:
                if session.voice_task:
                    session.voice_task.cancel()
                    session.voice_task = None
                session.pending_voice = False
                if session.voice:
                    session.voice = False
                    self.background(self.notify({"voice_activity": code, "active": False}))
            if changed:
                await self.publish()
        elif event == "disconnect_page":
            self.background(self.notify({"disconnect": code}))
            await self.revoke(session, "Disconnected")
        elif event in ("offer", "answer", "ice-candidate", "peer_failed"):
            target = data.get("to" if event != "peer_failed" else "userCode")
            # Do not allow arbitrary authenticated players to signal outside the current game graph.
            if not isinstance(target, str) or target not in self.graph.get(code, {}).get("peers", {}):
                return
            other = self.sessions.get(target)
            if other is None or other.ws is None or other.ws.closed:
                return
            if event == "peer_failed":
                now = time.monotonic()
                if now - session.last_failure.get(target, -100) < 5:
                    return
                session.last_failure[target] = now
                other.last_failure[code] = now
                await self.emit(ws, "peer-reset", {"userCode": target})
                await self.emit(other.ws, "peer-reset", {"userCode": code})
                session.last_packet = other.last_packet = None
                await self.publish()
            else:
                key = "candidate" if event == "ice-candidate" else event
                value = data.get(key)
                if isinstance(value, dict):
                    await self.emit(other.ws, event, {"from": code, key: value})
        elif event == "voice_activity":
            if not session.ready or not session.has_microphone or not isinstance(data.get("active"), bool):
                return
            session.pending_voice = data["active"]
            if session.voice_task is None:
                session.voice_task = self.background(self.flush_voice(session))
        elif event == "ice_failed":
            now = time.monotonic()
            if now - session.last_ice >= 10:
                session.last_ice = now
                self.background(self.notify({"ice_failed": code}))

    async def websocket(self, request):
        if request.headers.get("Origin") != self.cfg["public_url"]:
            raise web.HTTPForbidden()
        if self.socket_count >= 256:
            raise web.HTTPServiceUnavailable()
        self.socket_count += 1
        ws = web.WebSocketResponse(heartbeat=20, max_msg_size=MAX_MESSAGE, timeout=2)
        session = None
        try:
            await ws.prepare(request)
            first = await asyncio.wait_for(ws.receive(), 5)
            if first.type != WSMsgType.TEXT:
                return ws
            try:
                msg = json.loads(first.data)
                token = msg["data"]["sessionId"] if msg["event"] == "join" else None
            except (ValueError, KeyError, TypeError):
                return ws
            async with self.lock:
                session = self.tokens.get(token) if isinstance(token, str) else None
                if not session or time.monotonic() > session.expires:
                    await self.status(ws, "Disconnected: invalid or expired link; use Join in BYOND")
                    await ws.close(code=4001, message=b"invalid session")
                    return ws
                session.expires = math.inf
                old = session.ws
                session.ws, session.ready, session.last_packet = ws, False, None
                session.has_microphone = False
                if old is not None and old is not ws:
                    if session.voice_task:
                        session.voice_task.cancel()
                        session.voice_task = None
                    session.pending_voice = session.voice = False
                    self.background(self.notify({"voice_activity": session.code, "active": False}))
                    await self.status(old, "Disconnected: opened in another tab")
                    await old.close(code=4001)
                await self.reset_peer(session.code)
                await self.emit(ws, "ice_servers", ice_servers(self.cfg))
                await self.status(ws, "Connected successfully")
                await self.publish()
            window, count = time.monotonic(), 0
            async for message in ws:
                if message.type != WSMsgType.TEXT:
                    break
                now = time.monotonic()
                if now - window >= 1:
                    window, count = now, 0
                count += 1
                if count > 500:
                    await ws.close(code=4001, message=b"rate limit")
                    break
                try:
                    data = json.loads(message.data)
                    if not isinstance(data, dict) or not isinstance(data.get("event"), str):
                        continue
                    payload = data.get("data")
                    async with self.lock:
                        await self.browser_event(session, ws, data["event"], payload if isinstance(payload, dict) else {})
                except (ValueError, TypeError, KeyError):
                    continue
        except (asyncio.TimeoutError, ConnectionError):
            pass
        finally:
            async with self.lock:
                if session and session.ws is ws and self.sessions.get(session.code) is session:
                    session.ws, session.ready, session.last_packet = None, False, None
                    session.has_microphone = False
                    if session.voice_task:
                        session.voice_task.cancel()
                        session.voice_task = None
                    session.pending_voice = session.voice = False
                    self.background(self.notify({"voice_activity": session.code, "active": False}))
                    await self.reset_peer(session.code)
                    await self.publish()
            self.socket_count -= 1
            await ws.close()
        return ws

    async def serve_asset(self, request):
        name = request.match_info.get("name", "voicechat.html")
        if name not in ASSETS:
            raise web.HTTPNotFound()
        return web.FileResponse(PUBLIC / name, headers={
            "Cache-Control": "no-store",
            "Referrer-Policy": "no-referrer",
            "X-Content-Type-Options": "nosniff",
            "Content-Security-Policy": "default-src 'self'; script-src 'self'; style-src 'self' 'unsafe-inline'; connect-src 'self' wss:; media-src 'self' blob:; frame-ancestors 'none'; base-uri 'none'",
        })

    def app(self):
        app = web.Application(client_max_size=MAX_MESSAGE)
        app.router.add_get("/ws", self.websocket)
        app.router.add_get("/", self.serve_asset)
        app.router.add_get("/{name}", self.serve_asset)
        return app


async def run(args):
    cfg = load_config(args.config)
    service = Service(cfg, lambda data: notify_game(args.byond_port, data))
    path = Path(args.socket)
    # Never remove an active pipe or blindly unlink a non-socket path.
    if path.exists():
        if not stat.S_ISSOCK(path.lstat().st_mode):
            raise RuntimeError("Voicechat socket path is not a socket")
        try:
            _, existing = await asyncio.open_unix_connection(path)
        except ConnectionRefusedError:
            path.unlink()
        else:
            existing.close()
            await existing.wait_closed()
            raise RuntimeError("Voicechat service already running")
    old_umask = os.umask(0o077)
    try:
        server = await asyncio.start_unix_server(service.game_socket, path=path)
    finally:
        os.umask(old_umask)
    runner = web.AppRunner(service.app(), access_log=None)
    try:
        await runner.setup()
        await web.TCPSite(runner, "127.0.0.1", args.port).start()
        LOG.info("Voicechat signaling listening locally on %s; coturn configured", args.port)
        loop = asyncio.get_running_loop()
        for sig in (signal.SIGINT, signal.SIGTERM):
            loop.add_signal_handler(sig, service.stopped.set)

        async def maintenance():
            while not service.stopped.is_set():
                await asyncio.sleep(2)
                try:
                    os.kill(args.byond_pid, 0)
                except ProcessLookupError:
                    service.stopped.set()
                    return
                async with service.lock:
                    for session in list(service.sessions.values()):
                        if time.monotonic() > session.expires:
                            await service.revoke(session, "Expired link")
                            service.background(service.notify({"disconnect": session.code}))

        task = asyncio.create_task(maintenance())
        await service.notify({"service_started": 1})
        try:
            await service.stopped.wait()
        finally:
            task.cancel()
            with contextlib.suppress(asyncio.CancelledError):
                await task
    finally:
        server.close()
        await server.wait_closed()
        async with service.lock:
            for session in list(service.sessions.values()):
                await service.emit(session.ws, "server-shutdown")
                await service.revoke(session, "Voicechat stopping")
        await runner.cleanup()
        with contextlib.suppress(FileNotFoundError):
            path.unlink()
        await service.notify({"service_stopped": 1})


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("--port", type=int, required=True)
    parser.add_argument("--byond-port", type=int, required=True)
    parser.add_argument("--byond-pid", type=int, required=True)
    parser.add_argument("--config", default="config/voicechat-relay.json")
    parser.add_argument("--socket", default="byond_node.sock")
    logging.basicConfig(level=logging.INFO)
    asyncio.run(run(parser.parse_args()))
