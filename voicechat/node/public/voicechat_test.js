// Runs the fake players of the "Add Voicechat Test Players" admin verb. They use the same VoiceConnection as real players
const BEEP_LENGTH = 500; // ms, followed by as much silence

const params = new URLSearchParams(window.location.search);
const address = params.get('socket_address');
const sessions = (params.get('sessions') || '').split(',').filter(Boolean);
const relayForm = document.getElementById('relay');
const startButton = document.getElementById('start');

function getRtcConfig() {
    const { urls, username, credential, only } = relayForm.elements;
    const turnUrls = urls.value.split(',').map((url) => url.trim()).filter(Boolean);
    const iceServers = [...VoiceConnection.ICE_SERVERS];
    if (turnUrls.length) {
        iceServers.push({ urls: turnUrls, username: username.value, credential: credential.value });
    }
    return { iceServers, iceTransportPolicy: only.checked ? 'relay' : 'all' };
}

function createTone(audioContext, frequency) {
    const oscillator = new OscillatorNode(audioContext, { frequency });
    const volume = new GainNode(audioContext, { gain: 0.2 });
    const destination = audioContext.createMediaStreamDestination();
    oscillator.connect(volume).connect(destination);
    oscillator.start();
    return destination.stream;
}

function startPlayers() {
    const audioContext = new AudioContext();
    const rtcConfig = getRtcConfig();
    const connections = sessions.map((sessionId, index) => {
        const connection = new VoiceConnection({ address, sessionId, rtcConfig });
        panel.watch(connection, `player ${index + 1}`);
        connection.connect();
        // a different pitch each, to tell them apart
        connection.setStream(createTone(audioContext, 220 * (1 + index / 4)));
        return connection;
    });
    let beeping = false;
    setInterval(() => {
        beeping = !beeping;
        for (const connection of connections) {
            if (!connection.connected) continue;
            connection.transmit(beeping);
            connection.sendVoiceActivity(beeping);
        }
    }, BEEP_LENGTH);
}

const panel = new DiagnosticsPanel(document.getElementById('diagnostics'), {
    address,
    getIceServers: () => getRtcConfig().iceServers,
});
relayForm.addEventListener('submit', (event) => event.preventDefault());
startButton.disabled = !sessions.length;
startButton.textContent = sessions.length ? `start ${sessions.length} test players` : 'not opened from the game, only the tests below work';
startButton.addEventListener('click', () => {
    try {
        startPlayers(); // on click, as browsers don't allow sound before one
        startButton.disabled = true;
    } catch (err) {
        panel.log(`Could not start: ${err.message}`, 'bad');
    }
});
