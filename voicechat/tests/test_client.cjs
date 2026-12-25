// Browser API doubles for the actual voicechat.js. These exercise signaling/UI
// control flow without requiring an audio input, speaker, or browser in CI.
const assert = require('node:assert/strict');
const { readFileSync } = require('node:fs');
const { test } = require('node:test');
const vm = require('node:vm');
const path = require('node:path');
const source = readFileSync(path.join(__dirname, '../public/voicechat.js'), 'utf8');
const tick = () => new Promise(resolve => setImmediate(resolve));

class FakeTrack {
    kind = 'audio';
    readyState = 'live';
    stop() { this.readyState = 'ended'; }
    getSettings() { return {}; }
    addEventListener() {}
}
class FakeStream {
    constructor(tracks) { this.tracks = [...tracks]; }
    getTracks() { return [...this.tracks]; }
    getAudioTracks() { return this.getTracks(); }
    removeTrack(track) { this.tracks = this.tracks.filter(item => item !== track); }
    addTrack(track) { this.tracks.push(track); }
}
class FakeAudioContext {
    state = 'running';
    destination = {};
    audioWorklet = { addModule: async () => {} };
    createMediaStreamSource() { return { connect() {}, disconnect() {} }; }
    createDelay() { return { delayTime: {}, connect() {}, disconnect() {} }; }
    createMediaStreamDestination() { return { stream: new FakeStream([new FakeTrack()]) }; }
    createGain() { return { connect() {}, gain: { value: 1 } }; }
    async close() { this.state = 'closed'; }
}
class FakeAudioWorkletNode {
    port = {};
    connect() {}
}

function harness({ listenOnly = false, mediaDevices, accept = true, relayOnly = false, noLink = false } = {}) {
    const elements = new Map();
    const events = new Map();
    const sockets = [];
    const connections = [];
    const audioElements = [];
    const storage = new Map();
    let micRequests = 0;
    class Element {
        constructor(tag) {
            this.tag = tag;
            this.listeners = new Map();
            this.attributes = new Map();
            this.style = {};
            this.classList = { add() {}, remove() {}, toggle() {} };
            this.dataset = {};
            this.value = ({ input_slider: '50', sensitivity_slider: '0.01' })[tag] || '0.6';
            this.paused = true;
            this.muted = false;
            this.blocked = false;
            this.srcObject = null;
        }
        addEventListener(event, handler) { this.listeners.set(event, handler); }
        click() { if (!this.disabled) { this.listeners.get('click')?.(); events.get('click')?.(); } }
        getAttribute(name) { return this.attributes.get(name); }
        setAttribute(name, value) { this.attributes.set(name, value); }
        replaceChildren() {}
        pause() { this.paused = true; }
        appendChild() {}
        remove() {}
        play() {
            if (this.blocked) return Promise.reject(new Error('Autoplay blocked'));
            this.paused = false;
            return Promise.resolve();
        }
    }
    function byId(id) {
        if (!elements.has(id)) elements.set(id, new Element(id));
        return elements.get(id);
    }
    const document = {
        getElementById: byId,
        querySelector: byId,
        querySelectorAll: () => [],
        body: new Element('body'),
        documentElement: new Element('html'),
        addEventListener: (event, handler) => events.set(event, handler),
        createElement(tag) {
            const el = new Element(tag);
            if (tag === 'audio') audioElements.push(el);
            return el;
        },
    };
    class FakeSocket {
        static OPEN = 1;
        constructor() { this.messages = []; sockets.push(this); }
        send(data) { this.messages.push(JSON.parse(data)); }
        open() { this.readyState = 1; this.onopen(); }
        close(code = 1000) { this.readyState = 3; this.onclose({ code }); }
        receive(event, data) { this.onmessage({ data: JSON.stringify({ event, data }) }); }
    }
    class FakePeer {
        constructor(config) { this.config = config; this.transceivers = []; connections.push(this); }
        addTransceiver(kind, { direction }) {
            const sender = { track: null, replaceTrack: async track => { sender.track = track; } };
            const transceiver = { direction, sender, mid: null, receiver: { track: { kind } } };
            this.transceivers.push(transceiver);
            return transceiver;
        }
        getTransceivers() { return this.transceivers; }
        async createOffer() { return { type: 'offer', sdp: 'audio' }; }
        async createAnswer() { return { type: 'answer', sdp: 'audio' }; }
        async setLocalDescription(desc) { this.localDescription = desc; }
        async setRemoteDescription(desc) {
            this.remoteDescription = desc;
            if (desc.type === 'offer' && this.transceivers.length === 0) {
                this.addTransceiver('audio', { direction: 'recvonly' });
            }
            for (const transceiver of this.transceivers) transceiver.mid = '0';
        }
        async addIceCandidate() {}
        close() { this.closed = true; }
    }
    const location = new URL(`https://voice.example.test/voicechat.html#sessionId=test${listenOnly ? '&listenOnly=1' : ''}`);
    if (noLink) location.hash = '';
    const navigator = {};
    if (mediaDevices) {
        navigator.mediaDevices = {
            enumerateDevices: async () => [],
            addEventListener() {},
            ...mediaDevices,
            getUserMedia: (...args) => {
                ++micRequests;
                return mediaDevices.getUserMedia(...args);
            },
        };
    }
    const context = vm.createContext({
        window: { location, addEventListener: (event, handler) => events.set(event, handler), AudioContext: FakeAudioContext,
            history: { replaceState: (state, title, url) => { location.href = new URL(url, location).href; } },
            localStorage: { getItem: key => storage.get(key) ?? null, setItem: (key, value) => storage.set(key, value) },
        }, document, navigator,
        URL, URLSearchParams, WebSocket: FakeSocket, RTCPeerConnection: FakePeer,
        RTCSessionDescription: function(desc) { return desc; },
        MediaStream: FakeStream, AudioContext: FakeAudioContext, AudioWorkletNode: FakeAudioWorkletNode, Blob,
        console: { log() {}, warn() {}, error() {} },
        setTimeout, clearTimeout, setInterval, clearInterval,
    });
    vm.runInContext(source, context);
    const socket = sockets[0];
    function authenticate(ws, token = 'resume-token') {
        ws.receive('session', { resumeToken: token, relayOnly });
        ws.receive('ice_servers', [{ urls: 'stun:voice.example.test' }]);
        ws.receive('update', { type: 'status', data: 'Connected successfully' });
    }
    socket?.open();
    if (accept && socket) authenticate(socket);
    return { socket, sockets, location, storage, authenticate, byId, connections, audioElements, micRequests: () => micRequests,
        run: code => vm.runInContext(code, context) };
}

function readyMessages(socket) {
    return socket.messages.filter(message => message.event === 'voice_ready');
}

const readyWithoutMic = { event: 'voice_ready', data: { has_microphone: false } };

// Selecting the BYOND option skips the capture prompt completely.
test('Join Without Microphone does not request microphone permission', async () => {
    const h = harness({ listenOnly: true, mediaDevices: { getUserMedia: () => { throw Error('unexpected request'); } } });
    await tick();
    assert.equal(h.micRequests(), 0);
    assert.deepEqual(readyMessages(h.socket), [readyWithoutMic]);
});

test('missing capture API or a denied microphone still joins voice', async () => {
    for (const mediaDevices of [undefined, { getUserMedia: async () => { throw Error('NotFoundError'); } }]) {
        const h = harness({ mediaDevices });
        await tick();
        assert.ok(readyMessages(h.socket).length > 0);
        assert.ok(readyMessages(h.socket).every(m => m.data.has_microphone === false));
        assert.match(h.byId('status').innerText, /Listening only/);
    }
});

test('unanswered microphone prompt does not delay joining and a late grant is discarded', async () => {
    let grant;
    const prompt = new Promise(resolve => { grant = resolve; });
    const h = harness({ mediaDevices: { getUserMedia: () => prompt } });
    assert.deepEqual(readyMessages(h.socket), [readyWithoutMic]);
    h.byId('listen_without_mic').click();
    let stopped = false;
    grant({ getTracks: () => [{ stop: () => { stopped = true; } }] });
    await tick();
    assert.equal(stopped, true);
    assert.ok(readyMessages(h.socket).every(m => m.data.has_microphone === false));
});

test('microphone-free offerer negotiates an audio line and can unlock playback', async () => {
    const h = harness({ listenOnly: true });
    h.socket.receive('loc', { own: 'aaaa', peers: { bbbb: 1 }, modes: { bbbb: 'listen' } });
    await tick();
    const pc = h.connections[0];
    assert.equal(pc.transceivers.length, 1);
    assert.equal(pc.transceivers[0].direction, 'sendrecv');
    assert.equal(pc.transceivers[0].sender.track, null);
    assert.ok(h.socket.messages.some(m => m.event === 'offer'));
    const element = h.audioElements[0];
    element.blocked = true;
    pc.ontrack({ streams: [], track: { kind: 'audio' } });
    await tick();
    assert.match(h.byId('status').innerText, /Enable audio/);
    element.blocked = false;
    h.byId('enable_audio').click();
    await tick();
    assert.equal(element.paused, false);
    assert.ok(element.volume > 0);
});

test('microphone-free answerer uses the remote audio line without an input track', async () => {
    const h = harness({ listenOnly: true });
    h.socket.receive('loc', { own: 'bbbb', peers: { aaaa: 1 }, modes: { aaaa: 'listen' } });
    const pc = h.connections[0];
    assert.equal(pc.transceivers.length, 0);
    h.socket.receive('offer', { from: 'aaaa', offer: { type: 'offer', sdp: 'audio' } });
    await tick();
    assert.equal(pc.transceivers.length, 1);
    assert.equal(pc.transceivers[0].direction, 'sendrecv');
    assert.equal(pc.transceivers[0].sender.track, null);
    assert.ok(h.socket.messages.some(m => m.event === 'answer'));
    pc.ontrack({ streams: [], track: { kind: 'audio' } });
    await tick();
    assert.equal(h.audioElements[0].paused, false);
});


test('retrying and disabling the microphone updates existing senders without rejoining', async () => {
    const raw = new FakeTrack();
    const stream = new FakeStream([raw]);
    const h = harness({ listenOnly: true, mediaDevices: { getUserMedia: async () => stream } });
    h.socket.receive('loc', { own: 'aaaa', peers: { bbbb: 1 }, modes: { bbbb: 'listen' } });
    h.byId('mic').click();
    await tick();
    assert.equal(h.micRequests(), 1);
    assert.deepEqual(readyMessages(h.socket).at(-1).data, { has_microphone: true });
    h.socket.receive('loc', { own: 'aaaa', peers: { bbbb: 1 }, modes: {} });
    h.run('handleMicLevel(0.5)');
    await tick();
    const sender = h.connections[0].transceivers[0].sender;
    const gainedTrack = sender.track;
    assert.ok(gainedTrack);
    h.byId('listen_without_mic').click();
    await tick();
    assert.equal(raw.readyState, 'ended');
    assert.equal(gainedTrack.readyState, 'ended');
    assert.equal(sender.track, null);
    assert.deepEqual(readyMessages(h.socket).at(-1), readyWithoutMic);
    assert.equal(h.connections.length, 1);
});

test('authentication precedes capture and a rejected link never starts a microphone', () => {
    const mediaDevices = { getUserMedia: () => { throw Error('unexpected capture'); } };
    const h = harness({ accept: false, mediaDevices });
    assert.equal(h.location.hash, '');
    assert.equal(h.storage.size, 0);
    assert.deepEqual(h.socket.messages, [{ event: 'join', data: { sessionId: 'test' } }]);
    assert.equal(h.byId('controls').hidden, true);
    h.byId('mic').click();
    h.socket.receive('update', { type: 'status', data: 'Link expired. Use Join in BYOND.' });
    h.socket.close(4001);
    assert.equal(h.micRequests(), 0);
    assert.equal(h.byId('connection').innerText, 'Disconnected');
    assert.match(h.byId('status').innerText, /expired/);
    const empty = harness({ noLink: true, mediaDevices });
    assert.equal(empty.sockets.length, 0);
    assert.equal(empty.micRequests(), 0);
    assert.match(empty.byId('status').innerText, /Join Without Microphone/);
});

test('Leave stops capture and incoming audio, closes peers and does not reconnect', async () => {
    const raw = new FakeTrack();
    const h = harness({ mediaDevices: { getUserMedia: async () => new FakeStream([raw]) } });
    await tick();
    h.socket.receive('loc', { own: 'aaaa', peers: { bbbb: 1 }, modes: {} });
    const pc = h.connections[0];
    pc.ontrack({ track: new FakeTrack() });
    h.run('handleMicLevel(0.5)');
    const processed = pc.transceivers[0].sender.track;
    assert.ok(processed);
    h.byId('leave').click();
    await tick();
    assert.equal(raw.readyState, 'ended');
    assert.equal(processed.readyState, 'ended');
    assert.equal(pc.closed, true);
    assert.equal(h.audioElements[0].srcObject, null);
    assert.equal(h.audioElements[0].paused, true);
    assert.equal(h.run('socket.stopped'), true);
    assert.equal(h.run('sessionId'), null);
    assert.equal(h.socket.messages.at(-1).event, 'disconnect_page');
    assert.equal(h.byId('controls').hidden, true);
    assert.match(h.byId('status').innerText, /left voice chat/);
    pc.ontrack({ track: new FakeTrack() });
    assert.equal(h.audioElements[0].srcObject, null);
});

test('reconnect uses only the rotated credential and keeps the no-mic choice', async () => {
    const h = harness({ listenOnly: true, mediaDevices: { getUserMedia: async () => new FakeStream([new FakeTrack()]) } });
    h.socket.close(1006);
    assert.equal(h.byId('connection').innerText, 'Reconnecting…');
    h.run('clearTimeout(socket.retryTimer); socket.connect()');
    const next = h.sockets[1];
    next.open();
    assert.equal(next.messages[0].data.sessionId, 'resume-token');
    h.authenticate(next, 'second-token');
    await tick();
    assert.equal(h.run('sessionId'), 'second-token');
    assert.deepEqual(readyMessages(next), [readyWithoutMic]);
    assert.equal(h.micRequests(), 0);
    assert.equal(h.byId('connection').innerText, 'Connected');
    assert.equal(h.storage.size, 0);
    h.byId('leave').click();
});

test('private test, mute and deafen preserve the previous mute choice', async () => {
    const raw = new FakeTrack();
    const h = harness({ mediaDevices: { getUserMedia: async () => new FakeStream([raw]) } });
    await tick();
    h.socket.receive('loc', { own: 'aaaa', peers: { bbbb: 1 }, modes: {} });
    const sender = h.connections[0].transceivers[0].sender;
    h.run('handleMicLevel(0.5)');
    assert.ok(sender.track);
    h.byId('mute_toggle').click();
    assert.equal(raw.enabled, false);
    assert.equal(sender.track, null);
    h.byId('deafen_toggle').click();
    h.byId('mute_toggle').click();
    assert.ok(h.run('isDeafened'));
    h.byId('deafen_toggle').click();
    assert.equal(h.byId('mute_toggle').getAttribute('aria-pressed'), 'true');
    h.byId('settings_button').click();
    h.byId('test_mic').click();
    h.run('handleMicLevel(0.5)');
    assert.equal(h.run('isMicTesting'), true);
    assert.equal(sender.track, null);
    assert.equal(raw.enabled, true);
    assert.equal(h.audioElements[0].muted, true);
    h.byId('settings_button').click();
    assert.equal(h.run('isMicTesting'), false);
    assert.equal(raw.enabled, false);
    assert.equal(h.run('isManuallyMuted'), true);
    assert.equal(h.run('isDeafened'), false);
    assert.equal(h.byId('settings').hidden, true);
    assert.equal(h.byId('settings_button').getAttribute('aria-expanded'), 'false');
});

test('a disconnect during a private test restores the selected microphone muted', async () => {
    const devices = [];
    const h = harness({ mediaDevices: { getUserMedia: async ({ audio }) => {
        devices.push(audio.deviceId?.exact);
        return new FakeStream([new FakeTrack()]);
    } } });
    await tick();
    h.byId('settings_button').click();
    await h.byId('audioInput').listeners.get('change')({ target: { value: 'headset' } });
    h.byId('test_mic').click();
    assert.ok(h.run('isMicTesting'));
    h.socket.close(1006);
    assert.equal(h.run('rawMicTrack'), null);
    h.run('clearTimeout(socket.retryTimer); socket.connect()');
    const next = h.sockets[1];
    next.open();
    h.authenticate(next, 'second-token');
    await tick();
    assert.deepEqual(devices, [undefined, 'headset', 'headset']);
    assert.equal(h.run('isMicTesting'), false);
    assert.equal(h.run('rawMicTrack.enabled'), false);
    assert.equal(h.byId('mute_toggle').innerText, 'Unmute mic');
    assert.equal(h.storage.size, 0);
    h.byId('leave').click();
});

test('a missing selected microphone falls back to listening without opening another one', async () => {
    let unplugged = false;
    const h = harness({ mediaDevices: { getUserMedia: async ({ audio }) => {
        if (unplugged && audio.deviceId) throw Object.assign(new Error(), { name: 'OverconstrainedError' });
        return new FakeStream([new FakeTrack()]);
    } } });
    await tick();
    await h.byId('audioInput').listeners.get('change')({ target: { value: 'headset' } });
    h.socket.close(1006);
    unplugged = true;
    h.run('clearTimeout(socket.retryTimer); socket.connect()');
    const next = h.sockets[1];
    next.open();
    h.authenticate(next, 'second-token');
    await tick();
    assert.equal(h.micRequests(), 3);
    assert.equal(h.run('rawMicTrack'), null);
    assert.match(h.byId('status').innerText, /selected microphone is unavailable/);
    assert.ok(readyMessages(next).every(m => m.data.has_microphone === false));
    h.byId('leave').click();
});

test('one-way modes and room removal stop the corresponding audio immediately', async () => {
    const h = harness({ relayOnly: true, mediaDevices: { getUserMedia: async () => new FakeStream([new FakeTrack()]) } });
    await tick();
    const loc = { own: 'aaaa', peers: { bbbb: 2 }, modes: {} };
    h.socket.receive('loc', loc);
    const pc = h.connections[0];
    assert.equal(pc.config.iceTransportPolicy, 'relay');
    const sender = pc.transceivers[0].sender;
    pc.ontrack({ track: new FakeTrack() });
    const audio = h.audioElements[0];
    h.run('handleMicLevel(0.5)');
    assert.ok(sender.track);
    h.socket.receive('loc', { ...loc, modes: { bbbb: 'listen' } });
    assert.equal(sender.track, null);
    assert.ok(audio.volume > 0);
    h.socket.receive('loc', { ...loc, modes: { bbbb: 'talk' } });
    assert.equal(audio.muted, true);
    assert.equal(audio.volume, 0);
    assert.equal(h.byId('room_summary').innerText, 'No one in earshot');
    h.socket.receive('loc', { none: 1 });
    assert.equal(audio.srcObject, null);
    assert.equal(pc.closed, true);
    assert.equal(h.run('audioSenders.size'), 0);
});

test('volume can reach zero and only harmless slider and theme preferences persist', () => {
    const h = harness({ listenOnly: true });
    h.socket.receive('loc', { own: 'aaaa', peers: { bbbb: 2 }, modes: { bbbb: 'listen' } });
    const volume = h.byId('volume_slider');
    volume.value = '0';
    volume.listeners.get('input')();
    assert.equal(h.audioElements[0].volume, 0);
    assert.equal(h.byId('volume_value').innerText, '0%');
    h.byId('dark_mode_toggle').click();
    assert.deepEqual([...h.storage.entries()], [['surf-voice-volume_slider', '0'], ['surf-voice-theme', 'light']]);
});

test('the client uses controls actually present in the page with labels for all inputs', () => {
    const html = readFileSync(path.join(__dirname, '../public/voicechat.html'), 'utf8');
    const ids = [...html.matchAll(/\bid="([^"]+)"/g)].map(match => match[1]);
    assert.equal(ids.length, new Set(ids).size);
    for (const [, id] of source.matchAll(/(?:ui|document\.getElementById|setUpSlider)\('([^']+)'/g)) {
        assert.ok(ids.includes(id), 'Missing control ' + id);
    }
    for (const [, id] of html.matchAll(/<(?:select|input)\b[^>]*\bid="([^"]+)"/g)) {
        assert.ok(html.includes('<label for="' + id + '"'), 'Missing label for ' + id);
    }
    assert.ok(html.includes('width=device-width'));
    assert.doesNotMatch(html, /\s(?:style|on[a-z]+)=/i);
});
