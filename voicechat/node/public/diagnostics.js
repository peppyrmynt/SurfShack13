// Finds out why voicechat fails. Browsers hide most reasons, so some of these are educated guesses and say "probably".
const Diagnostics = (() => {
    const PROBE_TIMEOUT = 6000; // ms, a refused port fails faster than this, a blocked one doesn't answer at all
    const GATHER_TIMEOUT = 8000;

    const MIC_ERRORS = {
        NotAllowedError: 'The microphone is blocked. Allow it in the address bar, and in the privacy settings of your OS.',
        NotFoundError: 'No microphone was found. Plug one in, then try again.',
        NotReadableError: 'The microphone is in use by another program, or its driver failed.',
        OverconstrainedError: 'The selected microphone is gone. Pick another one in the settings.',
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
            open: `TCP port ${port} answers, so it is not blocked.`,
            refused: `TCP port ${port} refused the connection. Voicechat is probably not running, or a browser extension blocked it.`,
            timeout: `TCP port ${port} did not answer. It is probably blocked by a firewall (yours or the server's), or the server address is wrong.`,
        }[result];
    }

    async function explainUnreachable(address, err) {
        const result = await probePort(address);
        if (result !== 'open') return explainProbe(result, address);
        return `The voicechat server can be reached, but it did not accept the connection (${err.message}).`;
    }

    function explainMicError(err) {
        return MIC_ERRORS[err.name] || `The microphone failed for an unknown reason (${err.name}: ${err.message}).`;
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
        if (!remoteTypes.size) return 'They never sent any addresses to connect to. Their page may be closed, or their browser may be hiding the addresses.';
        if (!localTypes.size) return 'Your browser found no address to connect from. A VPN, extension or privacy setting may be blocking WebRTC.';
        if (localTypes.has('relay') || remoteTypes.has('relay')) {
            return 'The connection failed even with the TURN relay. The UDP relay ports are probably blocked by the firewall of the server.';
        }
        if (!localTypes.has('srflx') && !remoteTypes.has('srflx')) {
            return 'Neither side could find its public address, so a firewall is probably blocking UDP. No TURN relay was available either.';
        }
        return 'A firewall or strict NAT on either side blocked the direct connection, and no TURN relay was available.';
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
        if (!error) return 'The relay did not answer. The port is probably blocked, or coturn is not running.';
        if (error.code === 401) return 'The relay refused the login. Its secret may not match the voicechat server, or the clock of the server may be wrong.';
        if (error.code === 701) return 'The relay could not be reached. The port is probably blocked, or coturn is not running.';
        return `The relay answered with an error (${error.code}: ${error.text}).`;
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

    /**
     * Tests everything voicechat needs. Calls onResult with { level, name, message } for each test, level is good, bad or info.
     * connected is whether we joined the voicechat server, as it only tells us about its relay then.
     * getIceServers is called for every relay test, as TURN logins expire quickly.
     */
    async function runTests({ address, connected, getIceServers, onResult }) {
        const add = (level, name, message) => onResult({ level, name, message });
        const urlsOf = (server) => [server.urls].flat();
        const urls = (await getIceServers()).flatMap(urlsOf);
        const stunUrls = urls.filter((url) => url.startsWith('stun'));
        const turnUrls = urls.filter((url) => url.startsWith('turn'));

        if (!window.isSecureContext) {
            add('bad', 'Browser', 'This page is not on localhost, so the browser will not allow it to use the microphone.');
        } else if (!window.RTCPeerConnection) {
            add('bad', 'Browser', 'The browser does not support WebRTC, or it is turned off.');
            return;
        } else {
            add('good', 'Browser', 'The browser supports voicechat.');
        }

        try {
            const devices = await navigator.mediaDevices.enumerateDevices();
            const mics = devices.filter((device) => device.kind === 'audioinput').length;
            const permission = await navigator.permissions.query({ name: 'microphone' }).then((p) => p.state, () => 'unknown');
            if (permission === 'denied') add('bad', 'Microphone', MIC_ERRORS.NotAllowedError);
            else if (!mics) add('bad', 'Microphone', MIC_ERRORS.NotFoundError);
            else if (permission === 'granted') add('good', 'Microphone', 'A microphone was found, and this page is allowed to use it.');
            else add('good', 'Microphone', 'A microphone was found, but the browser may still ask you to allow it.');
        } catch (err) {
            add('bad', 'Microphone', `The microphone could not be checked (${err.message}).`);
        }

        if (address) {
            const result = await probePort(address);
            add(result === 'open' ? 'good' : 'bad', 'Voicechat server', explainProbe(result, address));
        } else {
            add('info', 'Voicechat server', 'This was not tested, because the page was not opened from the game.');
        }

        const stun = await gather({ urls: stunUrls }, 'srflx');
        add(stun.found ? 'good' : 'bad', 'UDP', stun.found
            ? 'UDP works, so direct connections are possible.'
            : 'Your public address could not be found. A firewall or VPN is probably blocking UDP, so you need a TURN relay.');

        if (!turnUrls.length) {
            if (!address) {
                add('info', 'TURN relay', 'This was not tested, because the page was not opened from the game.');
            } else if (!connected) {
                add('info', 'TURN relay', 'This was not tested, because the page is not connected to the voicechat server. Run the tests again once it is.');
            } else {
                add('info', 'TURN relay', 'The voicechat server did not offer a relay, so coturn is probably not set up on it. Players who can\'t connect directly won\'t hear each other.');
            }
        }
        for (const url of turnUrls) {
            const [, port, protocol] = url.match(/:(\d+)\?transport=(\w+)$/);
            const name = `TURN relay (${protocol.toUpperCase()} port ${port})`;
            const login = (await getIceServers()).find((server) => urlsOf(server).includes(url));
            if (!login) {
                add('bad', name, 'This was not tested, because the voicechat server did not send a login for the relay.');
                continue;
            }
            const server = { ...login, urls: url };
            const { found, error } = await gather(server, 'relay');
            if (!found) {
                add('bad', name, explainTurnError(error));
            } else if (await testRelayTraffic(server)) {
                add('good', name, 'The login works, and traffic passes through the relay.');
            } else {
                add('bad', name, 'The login works, but no traffic passes through the relay. The firewall or router of the server is probably blocking the UDP relay ports, see min-port and max-port in config/turnserver.conf.');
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
        on('closed', 'bad', ({ reason }) => `The connection to the voicechat server was closed (${reason}).`);
        on('peer_connected', 'good', ({ userCode, route }) => `Connected to ${userCode}. The route is ${route}.`);
        on('peer_failed', 'bad', ({ userCode, reason }) => `Can't connect to ${userCode}. ${reason}`);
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
                    message: `state: ${pc.iceConnectionState}, route: ${route}, ping: ${ping}, audio packets: ${received} received and ${lost} lost`,
                });
            }
        }
        return entries.length ? entries : [{ level: 'info', message: 'Nobody is in range.' }];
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
            await Diagnostics.runTests({
                address: this.address,
                connected: [...this.connections.keys()].some((connection) => connection.connected),
                getIceServers: this.getIceServers,
                onResult: add,
            });
        } catch (err) {
            add({ level: 'bad', name: 'Tests', message: `The tests stopped early because of an error (${err.message}).` });
        } finally {
            this.runButton.disabled = false;
        }
    }

    // Plain text for bug reports. Has no IP addresses or session ids
    async #copyReport() {
        const format = (entry) => `[${entry.level}] ${DiagnosticsPanel.#text(entry)}`;
        const report = [
            navigator.userAgent,
            '', 'Tests', ...this.results.map(format),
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
