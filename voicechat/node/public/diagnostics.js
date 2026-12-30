// Finds out why voicechat fails. Browsers hide most reasons, so some of these are educated guesses and say "probably".
const Diagnostics = (() => {
    const PROBE_TIMEOUT = 6000; // ms, a refused port fails faster than this, a blocked one doesn't answer at all
    const GATHER_TIMEOUT = 8000;

    const MIC_ERRORS = {
        NotAllowedError: 'Microphone blocked. Allow it in the address bar, and in the privacy settings of your OS',
        NotFoundError: 'No microphone found. Plug one in, then try again',
        NotReadableError: 'Microphone is in use by another program, or its driver failed',
        OverconstrainedError: 'The selected microphone is gone. Pick another one in settings',
    };

    // Says whether anything answers on the port: 'open', 'refused' or 'timeout'
    async function probePort(address) {
        const abort = new AbortController();
        const timer = setTimeout(() => abort.abort(), PROBE_TIMEOUT);
        try {
            // Not a valid handshake, any response at all means the port is reachable
            await fetch(`http://${address}/socket.io/?EIO=1`, { mode: 'no-cors', cache: 'no-store', signal: abort.signal });
            return 'open';
        } catch {
            return abort.signal.aborted ? 'timeout' : 'refused';
        } finally {
            clearTimeout(timer);
        }
    }

    function explainProbe(result, address) {
        const port = address.split(':').pop();
        return {
            open: `TCP port ${port} answers, so it is not blocked`,
            refused: `TCP port ${port} refused the connection. Voicechat is probably not running, or a browser extension blocked it`,
            timeout: `TCP port ${port} did not answer. It is probably blocked by a firewall (yours or the server's), or the server address is wrong`,
        }[result];
    }

    async function explainUnreachable(address, err) {
        const result = await probePort(address);
        const reason = explainProbe(result, address);
        return result === 'open' ? `${reason}, but the voicechat connection failed (${err.message})` : reason;
    }

    function explainMicError(err) {
        return MIC_ERRORS[err.name] || `Microphone failed: ${err.name} ${err.message}`;
    }

    async function inspectPeer(pc) {
        const stats = await pc.getStats();
        const byId = new Map();
        stats.forEach((stat) => byId.set(stat.id, stat));
        const all = [...byId.values()];
        const typesOf = (type) => new Set(all.filter((s) => s.type === type).map((s) => s.candidateType));

        // Firefox has no transport stats, but marks the pair as selected
        const transport = all.find((s) => s.type === 'transport' && s.selectedCandidatePairId);
        const pair = transport
            ? byId.get(transport.selectedCandidatePairId)
            : all.find((s) => s.type === 'candidate-pair' && s.selected);
        const local = pair && byId.get(pair.localCandidateId);
        const remote = pair && byId.get(pair.remoteCandidateId);
        const audio = all.find((s) => s.type === 'inbound-rtp' && s.kind === 'audio');

        let route = '-';
        if (local && remote) {
            const relayed = local.candidateType === 'relay' || remote.candidateType === 'relay';
            // For our own relay this is how we reach the TURN server, the relayed part is always udp
            const protocol = local.relayProtocol || local.protocol;
            route = `${relayed ? 'relay' : 'direct'} (${local.candidateType} to ${remote.candidateType}, ${protocol})`;
        }
        return {
            localTypes: typesOf('local-candidate'),
            remoteTypes: typesOf('remote-candidate'),
            route,
            rtt: pair?.currentRoundTripTime,
            received: audio?.packetsReceived ?? 0,
            lost: audio?.packetsLost ?? 0,
        };
    }

    async function explainFailedPeer(pc) {
        const { localTypes, remoteTypes } = await inspectPeer(pc);
        if (!remoteTypes.size) return 'they never sent any addresses to connect to. Their page may be closed, or their browser hides them';
        if (!localTypes.size) return 'your browser found no address to connect from. A VPN, extension or privacy setting may be blocking WebRTC';
        if (localTypes.has('relay') || remoteTypes.has('relay')) {
            return 'even the TURN relay did not work. Check the UDP relay port range in the firewall of the server';
        }
        if (!localTypes.has('srflx') && !remoteTypes.has('srflx')) {
            return 'neither side could find its public address, so UDP is probably blocked by a firewall. The TURN relay could not be reached either';
        }
        return 'a direct connection was blocked by a firewall or strict NAT on either side, and the TURN relay could not be reached';
    }

    // --- Tests

    // Asks a STUN or TURN server for an address. Resolves to { found, error }
    function gather(server, type) {
        return new Promise((resolve) => {
            const pc = new RTCPeerConnection({
                iceServers: [server],
                iceTransportPolicy: type === 'relay' ? 'relay' : 'all',
            });
            let error = null;
            const finish = (found) => {
                clearTimeout(timer);
                pc.close();
                resolve({ found, error });
            };
            const timer = setTimeout(() => finish(false), GATHER_TIMEOUT);
            pc.onicecandidate = ({ candidate }) => {
                if (candidate?.type === type) finish(true);
                else if (!candidate) finish(false);
            };
            // One of these per network adapter, so it only matters if nothing was found. Keep the most specific one
            pc.onicecandidateerror = (event) => {
                if (!error || error.code === 701) error = { code: event.errorCode, text: event.errorText };
            };
            pc.createDataChannel('test');
            pc.createOffer().then((offer) => pc.setLocalDescription(offer));
        });
    }

    function explainTurnError(error) {
        if (!error) return 'no answer. The port is probably blocked, or coturn is not running';
        if (error.code === 401) return 'wrong username or password';
        if (error.code === 701) return 'cannot be reached. The port is probably blocked, or coturn is not running';
        return `error ${error.code} ${error.text}`;
    }

    // Sends a message to ourselves through the relay, as getting an address doesn't prove that traffic passes
    async function testRelayTraffic(server) {
        const config = { iceServers: [server], iceTransportPolicy: 'relay' };
        const a = new RTCPeerConnection(config);
        const b = new RTCPeerConnection(config);
        a.onicecandidate = ({ candidate }) => candidate && b.addIceCandidate(candidate).catch(() => {});
        b.onicecandidate = ({ candidate }) => candidate && a.addIceCandidate(candidate).catch(() => {});
        try {
            const received = new Promise((resolve) => {
                b.ondatachannel = ({ channel }) => { channel.onmessage = () => resolve(true); };
                setTimeout(() => resolve(false), GATHER_TIMEOUT * 1.5);
            });
            const channel = a.createDataChannel('test');
            channel.onopen = () => channel.send('hello');
            await a.setLocalDescription(await a.createOffer());
            await b.setRemoteDescription(a.localDescription);
            await b.setLocalDescription(await b.createAnswer());
            await a.setRemoteDescription(b.localDescription);
            return await received;
        } finally {
            a.close();
            b.close();
        }
    }

    /** Tests everything voicechat needs. getIceServers is called for every relay test, as TURN logins expire quickly. Calls onResult with { level, name, message } for each, level is good, bad or info */
    async function runTests(address, getIceServers, onResult) {
        const add = (level, name, message) => onResult({ level, name, message });
        const urlsOf = (server) => [server.urls].flat();
        const urls = (await getIceServers()).flatMap(urlsOf);
        const stunUrls = urls.filter((url) => url.startsWith('stun'));
        const turnUrls = urls.filter((url) => url.startsWith('turn'));

        if (!window.isSecureContext) {
            add('bad', 'Browser', 'This page is not on localhost, so the browser will not allow the microphone');
        } else if (!window.RTCPeerConnection) {
            add('bad', 'Browser', 'WebRTC is missing or turned off');
            return;
        } else {
            add('good', 'Browser', 'Supports voicechat');
        }

        try {
            const devices = await navigator.mediaDevices.enumerateDevices();
            const mics = devices.filter((device) => device.kind === 'audioinput').length;
            const permission = await navigator.permissions.query({ name: 'microphone' }).then((p) => p.state, () => 'unknown');
            if (permission === 'denied') add('bad', 'Microphone', MIC_ERRORS.NotAllowedError);
            else if (!mics) add('bad', 'Microphone', MIC_ERRORS.NotFoundError);
            else add('good', 'Microphone', `Found, permission: ${permission}`);
        } catch (err) {
            add('bad', 'Microphone', `Could not check: ${err.message}`);
        }

        if (address) {
            const result = await probePort(address);
            add(result === 'open' ? 'good' : 'bad', 'Voicechat server', explainProbe(result, address));
        } else {
            add('info', 'Voicechat server', 'Skipped, this page was not opened from the game');
        }

        const stun = await gather({ urls: stunUrls }, 'srflx');
        add(stun.found ? 'good' : 'bad', 'UDP', stun.found
            ? 'Works, direct connections are possible'
            : 'Could not find your public address. UDP is probably blocked by a firewall or VPN, so you need a TURN relay');

        if (!turnUrls.length) {
            add('info', 'TURN relay', address ? 'Not tested. The voicechat server has none, or this page is not connected to it' : 'Skipped, this page was not opened from the game');
        }
        for (const url of turnUrls) {
            const login = (await getIceServers()).find((server) => urlsOf(server).includes(url));
            if (!login) {
                add('bad', url, 'Lost the connection to the voicechat server, so there is no login to test it with');
                continue;
            }
            const server = { ...login, urls: url };
            const { found, error } = await gather(server, 'relay');
            if (!found) {
                add('bad', server.urls, explainTurnError(error));
            } else if (await testRelayTraffic(server)) {
                add('good', server.urls, 'Login works and traffic passes through the relay');
            } else {
                add('bad', server.urls, 'Login works but no traffic passes. Check the UDP relay port range in the firewall, external-ip if it is behind NAT, and denied-peer-ip');
            }
        }
    }

    return { explainUnreachable, explainMicError, inspectPeer, explainFailedPeer, runTests };
})();

/** Shows what VoiceConnections are doing, and lets the user run the tests. Fills a <details> element */
class DiagnosticsPanel {
    static MAX_EVENTS = 200;

    /** getIceServers may return a promise, see runTests */
    constructor(root, { address, getIceServers }) {
        this.root = root;
        this.address = address;
        this.getIceServers = getIceServers;
        this.connections = new Map(); // VoiceConnection to { label, problems }
        this.events = [];
        this.results = [];

        const make = DiagnosticsPanel.#make;
        this.runButton = make('button', { type: 'button', textContent: 'run tests', onclick: () => this.#runTests() });
        this.copyButton = make('button', { type: 'button', textContent: 'copy report', onclick: () => this.#copyReport() });
        this.resultsElement = make('div');
        this.peersElement = make('div');
        this.eventsElement = make('div', { className: 'diag_events' });
        root.append(
            make('div', {}, this.runButton, this.copyButton), this.resultsElement,
            make('h4', { textContent: 'Peers' }), this.peersElement,
            make('h4', { textContent: 'Events' }), this.eventsElement,
        );
        root.addEventListener('toggle', () => this.#renderPeers());
        setInterval(() => this.#renderPeers(), 1000);
    }

    /** label tells connections apart if the page has more than one */
    watch(connection, label = '') {
        const problems = new Map(); // userCode to why it failed
        const prefix = label && `${label}: `;
        this.connections.set(connection, { prefix, problems });
        const on = (name, level, describe) => connection.addEventListener(name, ({ detail }) => {
            this.log(prefix + describe(detail), level);
        });
        connection.addEventListener('peer_connected', ({ detail }) => problems.delete(detail.userCode));
        connection.addEventListener('peer_removed', ({ detail }) => problems.delete(detail.userCode));
        connection.addEventListener('peer_failed', ({ detail }) => problems.set(detail.userCode, detail.reason));
        on('status', 'info', ({ message }) => message);
        on('unreachable', 'bad', ({ reason }) => reason);
        on('closed', 'bad', ({ reason }) => `Disconnected from the voicechat server: ${reason}`);
        on('peer_connected', 'good', ({ userCode, route }) => `${userCode}: connected, ${route}`);
        on('peer_failed', 'bad', ({ userCode, reason }) => `${userCode}: ${reason}`);
    }

    /** level is good, bad or info. A bad one opens the panel */
    log(message, level = 'info') {
        this.events.unshift({ time: new Date().toLocaleTimeString(), level, message });
        this.events.length = Math.min(this.events.length, DiagnosticsPanel.MAX_EVENTS);
        this.eventsElement.replaceChildren(...this.events.map(DiagnosticsPanel.#line));
        if (level === 'bad') this.root.open = true;
    }

    static #make(tag, props = {}, ...children) {
        const element = Object.assign(document.createElement(tag), props);
        element.append(...children);
        return element;
    }

    static #text({ name, time, message }) {
        return `${time ? `${time} ` : ''}${name ? `${name}: ` : ''}${message}`;
    }

    static #line(entry) {
        return DiagnosticsPanel.#make('div', { className: `diag_${entry.level}` }, DiagnosticsPanel.#text(entry));
    }

    async #describePeers() {
        const entries = [];
        for (const [connection, { prefix, problems }] of this.connections) {
            for (const [userCode, { pc }] of [...connection.peers]) {
                const name = prefix + userCode;
                if (problems.has(userCode)) {
                    entries.push({ level: 'bad', name, message: problems.get(userCode) });
                    continue;
                }
                const { route, rtt, received, lost } = await Diagnostics.inspectPeer(pc);
                const ping = rtt === undefined ? '-' : `${Math.round(rtt * 1000)} ms`;
                entries.push({
                    level: ['connected', 'completed'].includes(pc.iceConnectionState) ? 'good' : 'info',
                    name,
                    message: `${pc.iceConnectionState}, ${route}, ping ${ping}, audio packets ${received} (${lost} lost)`,
                });
            }
        }
        return entries.length ? entries : [{ level: 'info', message: 'Nobody in range' }];
    }

    async #renderPeers() {
        if (!this.root.open) return;
        this.peersElement.replaceChildren(...(await this.#describePeers()).map(DiagnosticsPanel.#line));
    }

    async #runTests() {
        this.runButton.disabled = true;
        this.results = [];
        this.resultsElement.replaceChildren();
        const add = (result) => {
            this.results.push(result);
            this.resultsElement.append(DiagnosticsPanel.#line(result));
        };
        try {
            await Diagnostics.runTests(this.address, this.getIceServers, add);
        } catch (err) {
            add({ level: 'bad', name: 'Tests stopped', message: err.message });
        } finally {
            this.runButton.disabled = false;
        }
    }

    // Plain text for bug reports. Has no IP addresses or session ids
    async #copyReport() {
        const format = (entry) => `[${entry.level}] ${DiagnosticsPanel.#text(entry)}`;
        const results = this.results.map((result) => ({ ...result, name: result.name.replace(/^turns?:.*/, 'TURN') }));
        const report = [
            navigator.userAgent,
            '', 'Tests', ...results.map(format),
            '', 'Peers', ...(await this.#describePeers()).map(format),
            '', 'Events', ...this.events.map(format),
        ].join('\n');
        try {
            await navigator.clipboard.writeText(report);
            this.copyButton.textContent = 'copied';
        } catch {
            this.copyButton.textContent = 'copy failed';
        }
        setTimeout(() => { this.copyButton.textContent = 'copy report'; }, 2000);
    }
}
