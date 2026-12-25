# Surf Shack proximity voice chat

This replaces the Node/Socket.IO and node-turn services with Python 3.10+ / aiohttp and a dedicated coturn relay on the **same Linux host as DreamDaemon**. It incorporates the lobby, reconnect, proximity, mute/deaf/mime and ghost-hearing fixes from [Surf Shack PR #418](https://github.com/peppyrmynt/SurfShack13/pull/418). The game owns voice-room membership. WebRTC negotiates direct audio or relay candidates; the signaling service never receives audio. Browser JavaScript is still required; there is no Node.js voice runtime, though TGUI retains its own Node-based build toolchain.

## Joining voice chat

- In BYOND, choose **ProxChat → Join**. A browser tab opens. Keep it open while playing.
- **Join Without Microphone** skips capture entirely. Ordinary Join also lets you hear people while the microphone prompt is open, or when permission is denied. Use **Enable microphone** to talk later, or **Listen without microphone** to release the device.
- If the browser does not open, choose **Join with URL** and paste the private link into a WebRTC browser. The link is single-use and expires after two minutes. Do not share links or screenshots of them.
- **Enable audio** appears when the browser blocks audio. Check the volume and **Deafen** if you cannot hear people. **No one in earshot** means there is no incoming voice route in the current room.
- **Settings** includes speaker selection where supported, microphone selection, gain, voice threshold and a private two-second delayed mic test. The test pauses incoming and outgoing voice. Closing settings stops it and restores your prior mute and deafen choices.
- Your volume, gain, threshold and theme stay in this browser when local storage is available. The page never writes access tokens, device IDs or microphone permission to storage.
- **Leave voice** releases the microphone and ends the session. A brief network outage pauses capture and retries for up to 90 seconds. If the tab was refreshed, closed or disconnected permanently, use **Join** again.
- On reconnect, the tab retries the microphone you selected. If it is unavailable you keep listening until you choose to enable another mic. A disconnect during a private test leaves you muted. Mute and Deafen requests made in BYOND while offline apply before voice routes return.

## Install and run (operator)

1. On the BYOND box, install packages: `sudo apt install python3-aiohttp coturn nginx`. Compile the existing BYOND Unix socket library in `voicechat/pipes/unix` using the existing Makefile/TGS PreCompile procedure. Do not grant passwordless sudo to the game account.
2. Point DNS for `voice.example.com` and `turn.example.com` at the game host (replace examples). Use trusted certificates for both names. Prepare TLS certificate/key files readable by the coturn service account (e.g. copy via a protected certificate renewal deploy hook to `/etc/coturn/tls/`, owner root, group turnserver, mode 0640 for private key). Do not allow the game account to read the private keys.
3. Generate a secret with `openssl rand -hex 32`. Copy `deploy/turnserver.conf.example` to `/etc/turnserver.conf` after replacing the realm, cert paths and shared secret. Also set the listen/relay address and explicit external-ip mapping if behind NAT. Back up any previous coturn config; do not overwrite unrelated TURN services.
4. Copy `deploy/voicechat-relay.example.json` into the game instance's **config/voicechat-relay.json** (TGS static config), with the same shared secret, real HTTPS URL, STUN and TURN URLs. Set ownership to the DreamDaemon account and mode 0600. Never commit this file. Do not use the sample secret.
5. Configure nginx using `deploy/nginx.conf.example` and the real certificate. Test with `sudo nginx -t`; enable the site, reload nginx and run `sudo systemctl enable --now coturn`. Check `sudo systemctl status coturn` and `sudo journalctl -u coturn -n 50` for listener/certificate errors. On a distribution requiring a coturn enable flag, enable its service as documented. Verify both services are listening before enabling in-game voice.
6. Open the following ingress ports at host and provider firewall:
   - TCP 443 (HTTPS and WebSocket signaling).
   - TCP and UDP 3478 (TURN/STUN).
   - TCP 5349 (TURN/TLS, or TCP 443 on a separate IP as noted below).
   - UDP 49152–65535 (coturn relay range; configure and forward identical ports if using NAT).
   - Keep the BYOND port unchanged; do **not** expose TCP 3000 (local signaling).
7. Uncomment `enable_voicechat` in `config/voicechat.txt`. Keep `port_voicechat 3000` unless nginx uses another loopback port. Restart the game or use the Restart Voicechat admin verb when the subsystem has initialized. BYOND launches Python automatically and waits for an authenticated ready callback. Python creates a private, per-launch `byond_node.sock.auth` file (0600) next to the game socket. Both processes must run as the same dedicated account in a directory other users cannot write to. Keep the two runtime files out of backups and source control. Check `voicechat.log`. The service exits when the BYOND PID disappears; coturn/nginx keep running across round restarts.

### Restrictive networks including Russian ISPs

The old voice page used its own localhost hostname for TURN, and Google STUN plus an unreliable UDP-only node-turn server. #418 reports missing ChannelBind integrity, missing ChannelData forwarding and a broken Refresh lifetime. It fixed those defects, but still used public port 3000 for signaling. This implementation eliminates those dependencies: the browser loads its page and opens WSS on HTTPS 443, uses self-hosted STUN, and receives authenticated UDP/TCP/TLS TURN candidate URLs. ICE selects working paths; there is no guaranteed sequential fallback or universal country-specific connection fix. 

**TLS on 443** is preferable for networks that also block 5349. With a second public IP on the same physical box, bind nginx explicitly to IP A:443 and coturn to IP B:443, set `tls-listening-port=443`, point the turn DNS name to IP B, and change the turns URL to port 443. With only one IP, nginx and coturn cannot both bind TCP 443; use port 5349 initially or deploy a properly tested TCP/SNI-aware multiplexing proxy. TLS does not make TURN indistinguishable from HTTPS, and filtering can still block endpoints.

### Privacy and session controls

The game registers players through its private Unix socket. The service checks the browser Origin and exchanges a single-use link for a rotating reconnect token held in tab memory. The page clears the URL fragment and only requests capture after authentication. Leaving BYOND or the browser revokes the session. If the game stops sending positions, the service drops stale connections on the first maintenance check after six seconds and restores them on fresh positions. This can briefly pause voice during heavy game lag.

By default, WebRTC may connect peers directly, exposing network addresses to one another. To use only the operator's TURN relay in the shipped client, set `"relay_only": true` in the game config, restart voice, and verify that relay candidates work. This uses more server bandwidth and voice will fail if the relay is unreachable. The default `false` preserves direct connections and TURN fallback.

Coturn credentials are valid for 12 hours and are reused on a short reconnect. New credentials are issued before expiry for subsequent peer connections. Leaving does not instantly revoke an issued TURN credential. Monitor quotas and bandwidth, and keep internal network destinations blocked in coturn. Signaling is restricted to current pairs. One-way media and local mute still rely on clients respecting the game rules. Neither signaling nor coturn provides the media enforcement of a server-side audio mixer.

## Admin ghost all-channel hearing

Use **ProxChat.Admin → Toggle Ghost All-Channel Hearing** to allow dead players to listen to nearby speakers in every voice channel. The added cross-channel listening range is 10 tiles along either axis, on the same Z-level, with an extended volume falloff so even the edge of that range is audible. Normal voice chat (including ordinary ghost-room chat) retains its 7-tile proximity box and existing volume falloff. Global/lobby-room speakers are audible to ghosts only if they have a physical position within that range. The toggle defaults to off, is logged and announced to admins, and updates active peers without reconnecting. A second click immediately removes all extra listening routes and restores ordinary voice chat, including hearing solely within the regular ghost voice room. It never grants ghosts a speaking route into other channels. Players who opt out with **Toggle Hearing The Living** retain their ordinary ghost-room hearing. Muted speakers and deaf listeners remain restricted. This is proximity-based, not a separate line-of-sight/wall check.

## Tests / acceptance

Run `python3 -m unittest discover -s voicechat/tests -v` (requires aiohttp). Run `node --test voicechat/tests/test_client.cjs` for browser control-flow tests with mocked browser APIs (Node is a development/CI dependency only, not a voice service dependency). CI runs both test suites; actual WebRTC media, autoplay behavior and BYOND game behavior must be validated separately.

- With two live players, confirm nearby audio works and that leaving range closes each peer; lobby, round transitions, mute, deaf, mime, knocked out, ghost opt-out, admin ghost all-channel hearing on/off at 10 and 11 tiles in other rooms, no audio from other Z-levels, revive, no microphone, and reconnect should all be tested.
- Test a player without a microphone using Join Without Microphone, denying microphone permission, leaving the permission prompt unanswered, disconnecting a mic and retrying it; ensure audio is heard in both peer offer/answer orderings and after reconnect, and that clicking Enable audio resolves autoplay blocking. Check the controls at phone and desktop widths with keyboard navigation and both themes.
- In Chromium open `chrome://webrtc-internals` (Firefox: `about:webrtc`), inspect selected candidate pair and ICE states. Confirm direct/UDP works normally; use a controlled test network with UDP blocked to test TCP/TLS relay. Test at least 15 minutes to cover TURN Refresh.
- Have affected players in Russia try without changing their browser or ISP settings. Ask for browser version, ISP type, whether HTTPS loads, WSS status, ICE selected candidate type and relay protocol, and any ICE errors (redact IP addresses and secrets). If WSS fails, investigate DNS/TLS/proxy reachability first; if WSS succeeds but ICE fails, investigate relay configuration/firewall/network restrictions.
- Verify credentials with an actual coturn/Chrome relay-only test, including wrong secret rejection. Verify that a used link cannot replace a live tab, a brief drop reconnects with fresh credentials, and Leave revokes the session. Stop location updates and check that voices stop, then recover with fresh positions. No game-server deployment or player reachability is implied by unit tests.

## Rollback

Disable the enable_voicechat flag and stop voice via the admin verb before reverting. Keep nginx/coturn running only if other services use them. The legacy Node service is removed; to roll back to it, revert this PR and restore its own runtime/config explicitly.
