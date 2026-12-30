// Runs the fake players of the "Add Voicechat Test Players" admin verb. They use the same VoiceConnection as real players
const BEEP_LENGTH = 500; // ms, followed by as much silence

const params = new URLSearchParams(window.location.search);
const address = params.get('socket_address');
const sessions = (params.get('sessions') || '').split(',').filter(Boolean);
const relayOnly = document.getElementById('relay_only');
const startButton = document.getElementById('start');
let connections = [];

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
    const rtcConfig = { iceTransportPolicy: relayOnly.checked ? 'relay' : 'all' };
    connections = sessions.map((sessionId, index) => {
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
    // the relay can only be tested once the players are started, as only they get logins
    getIceServers: () => (connections[0]?.connected ? connections[0].getIceServers() : VoiceConnection.ICE_SERVERS),
});
startButton.disabled = !sessions.length;
startButton.textContent = sessions.length ? `start ${sessions.length} test players` : 'This page was not opened from the game, so only the tests below work.';
startButton.addEventListener('click', () => {
    try {
        startPlayers(); // on click, as browsers don't allow sound before one
        startButton.disabled = true;
    } catch (err) {
        panel.log(`The test players could not be started (${err.message}).`, 'bad');
    }
});
