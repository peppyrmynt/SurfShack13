// Constants and Configuration

const DEFAULT_VOLUME_THRESHOLD = 0.01;
const VAD_DEBOUNCE_TIME = 200; // ms
const GAIN_SCALE_FACTOR = 50; // Slider 0-100 maps to gain 0-2

// Global State
let connection;
let diagnosticsPanel;
let localStream = null;
let audioElements = new Map();
let distances = new Map();
let mutedUsers = new Map();
let gainNode = null;
let vadAudioContext = null;
let vadAnalyser = null;
let vadSource = null;
let isVoiceActive = false;
let lastActiveTime = 0;
let isDeafened = false;
let isManuallyMuted = false;
let isMicTesting = false;
let previousDeafenedState = false;
let testAudioContext = null;
let testSource = null;
let delayNode = null;
let volumeThreshold = DEFAULT_VOLUME_THRESHOLD;
let sinkId = null; // Output device ID
let darkMode = true;
let micError = ''; // why there is no microphone, if there isn't

// Extract sessionId from URL
const urlParams = new URLSearchParams(window.location.search);
const sessionId = urlParams.get('sessionId');
const socket_address = urlParams.get('socket_address');

function toggleDarkMode() {
	darkMode = !darkMode;
	let root = document.documentElement.style;
	//inb4 there is a way to just do it in css with templates or whatever
	if(darkMode) {
		root.setProperty('--background_mode', '#1a1a1a');
		root.setProperty('--bg-light', '#585858');
		root.setProperty('--bg-medium', '#404040');
		root.setProperty('--font_color', '#ffffff');
	} else {
		root.setProperty('--background_mode', '#ffffff');
		root.setProperty('--bg-light', '#ededed');
		root.setProperty('--bg-medium', '#cfcfcf');
		root.setProperty('--font_color', '#000');
	}
}

// Utility Functions
function toggleButton(buttonId, isActive) {
    const button = document.getElementById(buttonId);
    if (isActive) {
        button.classList.remove('toggled');
    } else {
        button.classList.add('toggled');
    }
}

function toggleRoomStatus(isConnected) {
    const roomStatus = document.getElementById('room_status');
    if (isConnected) {
        roomStatus.src = 'fastclown.gif';
        roomStatus.classList = 'active';
    } else {
        roomStatus.src = 'stopclown.png';
        roomStatus.classList = '';
    }
}

function updateStatus(message) {
    document.getElementById('status').innerText = message;
}

// Audio Device Management
async function populateDevices() {
    const devices = await navigator.mediaDevices.enumerateDevices();
    const audioInputs = devices.filter(device => device.kind === 'audioinput');
    const audioOutputs = devices.filter(device => device.kind === 'audiooutput');

    const inputSelect = document.getElementById('audioInput');
    inputSelect.innerHTML = audioInputs.map(device =>
        `<option value="${device.deviceId}" ${device.deviceId === 'default' ? 'selected' : ''}>${device.label || 'Default Input'}</option>`
    ).join('');

    const outputSelect = document.getElementById('audioOutput');
    outputSelect.innerHTML = audioOutputs.map(device =>
        `<option value="${device.deviceId}" ${device.deviceId === 'default' ? 'selected' : ''}>${device.label || 'Default Output'}</option>`
    ).join('');
}

async function handleInputChange(event) {
    const deviceId = event.target.value;
    if (localStream) {
        localStream.getTracks().forEach(track => track.stop());
    }

    localStream = await navigator.mediaDevices.getUserMedia({
        audio: { deviceId: { exact: deviceId } }
    });

    setupGainNode(localStream);
    setupVoiceActivityDetection();
    connection.setStream(localStream);

    if (isMicTesting) {
        stopMicTestPlayback();
        startMicTestPlayback();
    }
}

async function handleOutputChange(event) {
    sinkId = event.target.value;
    audioElements.forEach(audio => {
        audio.setSinkId(sinkId);
    });
}

// Microphone Access
async function getMic() {
    try {
        localStream = await navigator.mediaDevices.getUserMedia({ audio: true });
        await populateDevices();
        setupGainNode(localStream);
        setupVoiceActivityDetection();
        connection.setStream(localStream);
        if (micError) updateStatus('Connected successfully');
        micError = '';
    } catch (err) {
        micError = Diagnostics.explainMicError(err);
        diagnosticsPanel.log(micError, 'bad');
        // not being connected is the bigger problem
        if (connection.connected) updateStatus(micError);
    }
}

// Gain and Volume Control
function setupGainNode(stream) {
    const audioTrack = stream.getAudioTracks()[0];
    if (!audioTrack) {
        console.error('No audio track found in stream');
        return;
    }

    const ctx = new AudioContext();
    const src = ctx.createMediaStreamSource(new MediaStream([audioTrack]));
    const dst = ctx.createMediaStreamDestination();
    gainNode = ctx.createGain();

    src.connect(gainNode);
    gainNode.connect(dst);

    stream.removeTrack(audioTrack);
    stream.addTrack(dst.stream.getAudioTracks()[0]);

    updateGainFromSlider();
}

function updateGainFromSlider() {
    if (!gainNode) {
        console.warn('Gain node not initialized');
        return;
    }
    const sliderValue = parseFloat(document.getElementById('input_slider').value);
    const gainValue = sliderValue / GAIN_SCALE_FACTOR;
    gainNode.gain.value = gainValue;
}

function updateSensitivity() {
    const sliderValue = parseFloat(document.getElementById('sensitivity_slider').value);
    if (!isNaN(sliderValue)) {
        volumeThreshold = sliderValue;
    }
}

function updateVolumes() {
    const masterVolume = document.getElementById('volume_slider').value ;
    audioElements.forEach((audio, userCode) => {
        const isMuted = mutedUsers.get(userCode);
        if(!isMuted){
            const dist = distances.get(userCode) || 0;
            const linearBase = Math.max(0, 1 - dist / 10);
            // const baseVolume = Math.pow(linearBase, 2);
            const vol = linearBase * masterVolume
            audio.volume = vol
        }
        else {
            audio.volume = 0;
        }
    });
}

// Voice Activity Detection (VAD)
function setupVoiceActivityDetection() {
    if (vadAudioContext) {
        vadAudioContext.close();
    }

    vadAudioContext = new (window.AudioContext || window.webkitAudioContext)();
    vadSource = vadAudioContext.createMediaStreamSource(localStream);
    vadAnalyser = vadAudioContext.createAnalyser();
    vadAnalyser.fftSize = 2048;
    const bufferLength = vadAnalyser.frequencyBinCount;
    const dataArray = new Float32Array(bufferLength);

    vadSource.connect(vadAnalyser);

    function getRMS() {
        vadAnalyser.getFloatTimeDomainData(dataArray);
        let sum = 0;
        for (let i = 0; i < bufferLength; i++) {
            sum += dataArray[i] * dataArray[i];
        }
        return Math.sqrt(sum / bufferLength);
    }

    function monitorAudio() {
        const rms = getRMS();
        const now = Date.now();

        const indicator = document.getElementById('mic_test_visual_indicator');
        if (indicator) {
            const level = Math.min(1, rms / 0.5) * 100;
            const detected = rms > volumeThreshold;
            indicator.style.backgroundColor = detected ? 'green' : 'grey';
            indicator.style.width = `${level}%`;
        }

        if (!isManuallyMuted) {
            if (rms > volumeThreshold) {
                lastActiveTime = now;
                if (!isVoiceActive) {
                    isVoiceActive = true;
                    handleVoiceActivityChange(true);
                }
            } else if (isVoiceActive && now - lastActiveTime > VAD_DEBOUNCE_TIME) {
                isVoiceActive = false;
                handleVoiceActivityChange(false);
            }
        } else {
            if (isVoiceActive) {
                isVoiceActive = false;
                handleVoiceActivityChange(false);
            }
        }

        requestAnimationFrame(monitorAudio);
    }

    monitorAudio();
}

function handleVoiceActivityChange(active) {
    const voiceStatus = document.getElementById('voice_activity_status');
    voiceStatus.classList = active ? 'active' : '';
    connection.sendVoiceActivity(active);
    updateAudioSenders();
}

// Mute/Deafen Controls
function updateAudioSenders() {
    if (!localStream) return;
    connection.transmit(!isManuallyMuted && !isDeafened && isVoiceActive);
}

function toggleMute(forceMute = false) {
    if (!localStream) return;
    if (isDeafened && !forceMute) {
        toggleDeafen();
        return;
    }
    isManuallyMuted = forceMute ? true : !isManuallyMuted;
    if (isManuallyMuted && isVoiceActive) {
        isVoiceActive = false;
        handleVoiceActivityChange(false);
    }
    updateAudioSenders();
    toggleButton('mute_toggle', !isManuallyMuted);
}

function toggleDeafen(forceDeafen = false) {
    if (!localStream) return;
    isDeafened = forceDeafen ? true : !isDeafened;
    isManuallyMuted = isDeafened;
    audioElements.forEach(audio => {
        audio.muted = isDeafened;
    });
    if (isDeafened && isVoiceActive) {
        isVoiceActive = false;
        handleVoiceActivityChange(false);
    }
    updateAudioSenders();
    toggleButton('mute_toggle', !isManuallyMuted);
    toggleButton('deafen_toggle', !isDeafened);
}

// Mic Test Functions
function startMicTestPlayback() {
    testAudioContext = new AudioContext();
    testSource = testAudioContext.createMediaStreamSource(localStream);
    delayNode = new DelayNode(testAudioContext, {delayTime:2})
    testSource.connect(delayNode);
    delayNode.connect(testAudioContext.destination);
}

function stopMicTestPlayback() {
    if (testSource) testSource.disconnect();
    if (delayNode) delayNode.disconnect();
    if (testAudioContext) testAudioContext.close();
    testAudioContext = null;
    testSource = null;
    delayNode = null;
}

function toggleMicTest() {
    if (!localStream) return;
    isMicTesting = !isMicTesting;
    const button = document.querySelector('.mic_test_container button');
    const buttonsContainer = document.getElementById('buttons');

    if (isMicTesting) {
        previousDeafenedState = isDeafened;
        buttonsContainer.classList.add('hide');
        toggleDeafen(true);
        startMicTestPlayback();
        button.textContent = 'stop test';
        button.classList.add('toggled');
    } else {
        stopMicTestPlayback();
        if (!previousDeafenedState) toggleDeafen();
        button.textContent = 'test mic';
        button.classList.remove('toggled');
        buttonsContainer.classList.remove('hide');
    }
}

// Playing the audio of others
function playPeer(userCode, stream) {
    const audio = document.createElement('audio');
    audio.autoplay = true;
    if (sinkId) audio.setSinkId(sinkId);
    audio.muted = isDeafened;
    audio.srcObject = stream;
    document.body.appendChild(audio);
    audioElements.set(userCode, audio);
    updateVolumes();
    audio.play().catch((err) => {
        if (err.name !== 'NotAllowedError') return; // it was just removed again
        diagnosticsPanel.log('The browser blocked sound until you click the page', 'bad');
        updateStatus('Click anywhere on this page to hear others');
        document.addEventListener('click', () => {
            audioElements.forEach((element) => element.play().catch(() => {}));
            updateStatus('Connected successfully');
        }, { once: true });
    });
}

function stopPeer(userCode) {
    audioElements.get(userCode)?.remove();
    audioElements.delete(userCode);
}

// What the connection tells us
function setupConnectionHandlers() {
    const on = (name, handler) => connection.addEventListener(name, (event) => handler(event.detail));

    on('status', ({ message }) => {
        updateStatus(message === 'Connected successfully' && micError ? micError : message);
    });
    on('unreachable', ({ reason }) => updateStatus(`${reason}. Retrying...`));
    on('peers', (peers) => {
        distances = peers;
        updateVolumes();
        toggleRoomStatus(peers.size > 0);
    });
    on('track', ({ userCode, stream }) => playPeer(userCode, stream));
    on('peer_removed', ({ userCode }) => stopPeer(userCode));
    on('peer_failed', ({ userCode, reason }) => updateStatus(`Can't connect to ${userCode}: ${reason}`));
    on('closed', ({ reason }) => {
        toggleRoomStatus(false);
        if (localStream) localStream.getTracks().forEach(track => track.stop());
        // the server already said why if it disconnected us
        if (reason !== 'io server disconnect') {
            updateStatus(`Lost the connection to the server (${reason}). Join again from the game`);
        }
    });
    on('command', ({ name, data }) => {
        if (name === 'mute_mic') toggleMute(true);
        else if (name === 'deafen') toggleDeafen(true);
        else if (name === 'mute_usercode' && data.userCode) {
            mutedUsers.set(data.userCode, data.mute);
            updateVolumes();
        }
    });
}

// UI Event Listeners
function setupUIListeners() {
    // Tooltip handling
    const triggers = document.querySelectorAll('.tooltip');
    const tooltip = document.getElementById('tooltip_box');
    triggers.forEach(trigger => {
        trigger.addEventListener('mouseenter', () => {
            tooltip.innerHTML = trigger.dataset.tip;
        });
    });

    // Buttons
	document.getElementById('dark_mode_toggle').addEventListener('click', toggleDarkMode)
    document.getElementById('mic').addEventListener('click', getMic);
    document.getElementById('mute_toggle').addEventListener('click', () => toggleMute());
    document.getElementById('deafen_toggle').addEventListener('click', () => toggleDeafen());
    document.getElementById('settings_button').addEventListener('click', toggleSettings);
    document.querySelector('.mic_test_container button').addEventListener('click', toggleMicTest);

    // Device changes
    navigator.mediaDevices.addEventListener('devicechange', populateDevices);
    document.getElementById('audioInput').addEventListener('change', handleInputChange);
    document.getElementById('audioOutput').addEventListener('change', handleOutputChange);

    // Sliders
    document.getElementById('input_slider').addEventListener('input', updateGainFromSlider);
    document.getElementById('sensitivity_slider').addEventListener('input', updateSensitivity);
    document.getElementById('volume_slider').addEventListener('input', updateVolumes);


    // Cleanup on unload
    window.addEventListener('unload', () => {
        if (vadAudioContext) vadAudioContext.close();
        if (localStream) {
            localStream.getTracks().forEach(track => track.stop());
        }
    });
}

function toggleSettings() {
    const settingsMenu = document.getElementById('settings');
    const isOpen = settingsMenu.classList.toggle('open');
    toggleButton('settings_button', !isOpen);
}

// Initialization
async function init() {
    diagnosticsPanel = new DiagnosticsPanel(document.getElementById('diagnostics'), {
        address: socket_address,
        getIceServers: () => VoiceConnection.ICE_SERVERS,
    });
    if (!sessionId || !socket_address) {
        updateStatus('Not opened from the game, only the diagnostics below work');
        return;
    }
    connection = new VoiceConnection({ address: socket_address, sessionId });
    diagnosticsPanel.watch(connection);
    setupConnectionHandlers();
    setupUIListeners();
    connection.connect();
    await getMic();
}

init();
