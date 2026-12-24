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
    createMediaStreamSource() { return { connect() {} }; }
    createMediaStreamDestination() { return { stream: new FakeStream([new FakeTrack()]) }; }
    createGain() { return { connect() {}, gain: { value: 1 } }; }
    async close() { this.state = 'closed'; }
}
class FakeAudioWorkletNode {
    port = {};
    connect() {}
}

function harness({ listenOnly = false, mediaDevices } = {}) {
    const elements = new Map();
    const events = new Map();
    const sockets = [];
    const connections = [];
    const audioElements = [];
    let micRequests = 0;
    class Element {
        constructor(tag) {
            this.tag = tag;
            this.listeners = new Map();
            this.style = {};
            this.classList = { add() {}, remove() {}, toggle() {} };
            this.dataset = {};
            this.value = '0.6';
            this.paused = true;
            this.muted = false;
            this.blocked = false;
            this.srcObject = null;
        }
        addEventListener(event, handler) { this.listeners.set(event, handler); }
        click() { this.listeners.get('click')?.(); events.get('click')?.(); }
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
        addEventListener: (event, handler) => events.set(event, handler),
        createElement(tag) {
            const el = new Element(tag);
            if (tag === 'audio') audioElements.push(el);
            return el;
        },
    };
    class FakeSocket {
        constructor() { this.messages = []; sockets.push(this); }
        send(data) { this.messages.push(JSON.parse(data)); }
        open() { this.onopen(); }
        receive(event, data) { this.onmessage({ data: JSON.stringify({ event, data }) }); }
    }
    class FakePeer {
        constructor() { this.transceivers = []; connections.push(this); }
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
        window: { location, addEventListener() {}, AudioContext: FakeAudioContext }, document, navigator,
        URL, URLSearchParams, WebSocket: FakeSocket, RTCPeerConnection: FakePeer,
        RTCSessionDescription: function(desc) { return desc; },
        MediaStream: FakeStream, AudioContext: FakeAudioContext, AudioWorkletNode: FakeAudioWorkletNode, Blob,
        console: { log() {}, warn() {}, error() {} },
        setTimeout, clearTimeout, setInterval, clearInterval,
    });
    vm.runInContext(source, context);
    const socket = sockets[0];
    socket.open();
    socket.receive('ice_servers', [{ urls: 'stun:voice.example.test' }]);
    socket.receive('update', { type: 'status', data: 'Connected successfully' });
    return { socket, byId, connections, audioElements, micRequests: () => micRequests, run: code => vm.runInContext(code, context) };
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
