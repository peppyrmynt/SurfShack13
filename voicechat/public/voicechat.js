// Constants and Configuration

const DEFAULT_VOLUME_THRESHOLD = 0.01;
const VAD_DEBOUNCE_TIME = 200; // ms
const GAIN_SCALE_FACTOR = 50; // Slider 0-100 maps to gain 0-2

// Global State
let socket;
let localStream = null;
let rawMicTrack = null; // the real microphone, localStream only holds the gain-adjusted copy
let peerConnections = new Map();
let pendingCandidates = new Map();
let audioElements = new Map();
let audioSenders = new Map();
let distances = new Map();
// Optional per-listener falloff for the admin-enabled ghost hearing range.
let peerFalloff = new Map();
// one-way pairs from the server: 'listen' = I only hear them (I'm a ghost listening to the living),
// 'talk' = they only hear me, their audio stays silent here
let peerModes = new Map();
let mutedUsers = new Map();
let gainNode = null;
let gainAudioContext = null;
let vadAudioContext = null;
let vadAnalyser = null;
let vadSource = null;
let vadTimer = null;
let isVoiceActive = false;
let lastActiveTime = 0;
let isDeafened = false;
let isManuallyMuted = false;
let mutedBeforeDeafen = false;
let micError = null;
let micRequestId = 0; // discard permission requests that resolve after switching to listening mode
let isMicTesting = false;
let previousDeafenedState = false;
let testAudioContext = null;
let testSource = null;
let delayNode = null;
let volumeThreshold = DEFAULT_VOLUME_THRESHOLD;
let sinkId = null; // Output device ID
let selectedInput = null; // Keep a deliberate input choice only in this tab.
let darkMode = true;

// Consume the URL fragment once. A rotating reconnect credential lives only in this tab.
const linkParams = new URLSearchParams(window.location.hash.slice(1));
let sessionId = linkParams.get('sessionId');
const joinWithoutMicrophone = linkParams.get('listenOnly') === '1';
linkParams.delete('sessionId');
if (window.location.hash) {
    window.history.replaceState(null, '', window.location.pathname);
}
let ICE_SERVERS = [];
let relayOnly = false;
let micPending = false;
let requestMicOnJoin = !joinWithoutMicrophone;
let connectionState = 'connecting';
let settingsOpen = false;
const ui = id => document.getElementById(id);
const reconnectWindow = 90000;

class VoiceSocket {
    constructor() {
        this.handlers = new Map();
        this.connected = false;
        this.authenticated = false;
        this.stopped = false;
        this.retry = 1000;
        this.retryTimer = null;
        this.deadline = 0;
    }
    on(event, callback) { this.handlers.set(event, callback); }
    dispatch(event, data) { this.handlers.get(event)?.(data); }
    emit(event, data = {}) {
        if (this.connected && !this.stopped && this.ws.readyState === WebSocket.OPEN) {
            this.ws.send(JSON.stringify({event, data}));
        }
    }
    connect() {
        if (this.stopped) return;
        const url = new URL('/ws', window.location.href);
        url.protocol = 'wss:';
        const ws = this.ws = new WebSocket(url);
        this.handshakeTimer = setTimeout(() => {
            if (!this.authenticated && ws === this.ws) ws.close();
        }, 12000);
        ws.onopen = () => {
            if (this.stopped) return ws.close();
            this.connected = true;
            this.emit('join', { sessionId });
        };
        ws.onmessage = event => {
            if (this.stopped || ws !== this.ws) return;
            try {
                const message = JSON.parse(event.data);
                this.dispatch(message.event, message.data);
            } catch (error) { console.warn('Invalid voice message', error.name); }
        };
        ws.onclose = event => {
            if (this.stopped || ws !== this.ws) return;
            clearTimeout(this.handshakeTimer);
            this.connected = this.authenticated = false;
            if (event.code === 4001) {
                this.stop(this.endMessage || 'Session closed. Use ProxChat → Join in BYOND.');
                return;
            }
            if (!this.deadline) {
                this.deadline = setTimeout(() => this.stop('Unable to reconnect. Use ProxChat → Join in BYOND.'), reconnectWindow);
            }
            this.dispatch('disconnect');
            this.retryTimer = setTimeout(() => this.connect(), this.retry);
            this.retry = Math.min(this.retry * 2, 15000);
        };
    }
    stop(message) {
        if (this.stopped) return;
        if (this.authenticated) this.emit('disconnect_page');
        this.stopped = true;
        this.connected = this.authenticated = false;
        clearTimeout(this.retryTimer);
        clearTimeout(this.deadline);
        clearTimeout(this.handshakeTimer);
        sessionId = null;
        ICE_SERVERS = [];
        cleanupConnections();
        this.ws?.close();
        setConnection('disconnected', message);
    }
}

function setConnection(state, message = '') {
    connectionState = state;
    const online = state === 'connected';
    const names = { connecting: 'Connecting…', connected: 'Connected', reconnecting: 'Reconnecting…', disconnected: 'Disconnected' };
    ui('connection').innerText = names[state];
    ui('connection').dataset.state = state;
    ui('controls').hidden = !online;
    ui('room_summary').hidden = !online;
    ui('cancel').hidden = !['connecting', 'reconnecting'].includes(state);
    ui('enable_audio').hidden = true;
    updateStatus(message);
    toggleRoomStatus(false);
    if (online) renderControls();
}

function toggleDarkMode() {
    darkMode = !darkMode;
    document.documentElement.classList.toggle('light', !darkMode);
    ui('dark_mode_toggle').innerText = darkMode ? 'Light mode' : 'Dark mode';
    savePreference('theme', darkMode ? 'dark' : 'light');
}

function toggleRoomStatus(inRange) {
    const animated = inRange && !window.matchMedia?.('(prefers-reduced-motion: reduce)').matches;
    const asset = animated ? 'fastclown.gif' : 'stopclown.png';
    if (ui('room_status').getAttribute('src') !== asset) ui('room_status').src = asset;
    ui('room_summary').innerText = inRange ? 'Voice in range' : 'No one in earshot';
}

function updateStatus(message) {
    // Location updates can arrive several times a second. Avoid repeating a live announcement.
    if (ui('status').textContent !== message) ui('status').innerText = message;
}

function renderControls() {
    const hasMic = rawMicTrack?.readyState === 'live';
    ui('mic').hidden = hasMic || micPending;
    ui('listen_without_mic').hidden = !hasMic && !micPending;
    ui('mute_toggle').disabled = !hasMic || isDeafened || isMicTesting;
    ui('mute_toggle').innerText = isManuallyMuted ? 'Unmute mic' : 'Mute mic';
    ui('mute_toggle').setAttribute('aria-pressed', String(isManuallyMuted));
    ui('deafen_toggle').disabled = isMicTesting;
    ui('deafen_toggle').innerText = isDeafened ? 'Undeafen' : 'Deafen';
    ui('deafen_toggle').setAttribute('aria-pressed', String(isDeafened));
    ui('test_mic').disabled = !hasMic;
    ui('test_mic').innerText = isMicTesting ? 'Stop test' : 'Test microphone';
    ui('test_mic').setAttribute('aria-pressed', String(isMicTesting));
    ui('audioInput').disabled = !hasMic || micPending || isMicTesting;
    ui('input_slider').disabled = ui('sensitivity_slider').disabled = !hasMic;
    ui('mic_state').innerText = isMicTesting ? 'Private mic test' : micPending ? 'Waiting for mic…'
        : !hasMic ? 'Microphone off' : isManuallyMuted ? 'Mic muted' : isVoiceActive ? 'Speaking' : 'Mic ready';
    ui('voice_activity_status').classList.toggle('active', isVoiceActive);
    if (connectionState === 'connected') checkAudioBlocked();
}

// Both capture and incoming audio may need a user gesture. Start every play()
// during that gesture, before awaiting any one result.
function resumeAudio() {
    if (!socket?.authenticated) return;
    const jobs = [];
    [gainAudioContext, vadAudioContext, testAudioContext].forEach(ctx => {
        if (ctx?.state === 'suspended') jobs.push(ctx.resume());
    });
    audioElements.forEach(audio => {
        if (audio.paused && audio.srcObject && !audio.muted) jobs.push(audio.play());
    });
    if (jobs.length) Promise.allSettled(jobs).then(checkAudioBlocked);
}

function checkAudioBlocked() {
    if (connectionState !== 'connected') return;
    const suspended = [gainAudioContext, vadAudioContext, testAudioContext].some(ctx => ctx?.state === 'suspended');
    const blocked = [...audioElements.values()].some(audio => audio.srcObject && audio.paused && !audio.muted);
    ui('enable_audio').hidden = !suspended && !blocked;
    if (suspended || blocked) updateStatus('Select Enable audio to start playback.');
    else if (isMicTesting) updateStatus('Testing privately. Other voices are paused.');
    else if (isDeafened) updateStatus('Deafened. Your microphone and incoming voices are muted.');
    else if (micPending) updateStatus('You can hear others while you choose whether to allow your microphone.');
    else updateStatus(micError || '');
}

function reportVoiceReady() {
    if (socket?.authenticated) {
        socket.emit('voice_ready', { has_microphone: Boolean(localStream && rawMicTrack?.readyState === 'live') });
    }
}

// localStream's original microphone is swapped for the gain output. Stop both,
// remove any sender tracks, and shut down the capture-only audio processors.
function stopLocalStream() {
    if (localStream && isMicTesting) toggleMicTest();
    if (isVoiceActive) {
        isVoiceActive = false;
        handleVoiceActivityChange(false);
    }
    if (localStream) localStream.getTracks().forEach(track => track.stop());
    if (rawMicTrack) rawMicTrack.stop();
    localStream = null;
    rawMicTrack = null;
    if (vadTimer) clearInterval(vadTimer);
    vadTimer = null;
    if (vadAudioContext) vadAudioContext.close().catch(() => {});
    if (gainAudioContext) gainAudioContext.close().catch(() => {});
    vadAudioContext = gainAudioContext = null;
    vadSource = vadAnalyser = gainNode = null;
    ui('mic_test_visual_indicator').style.width = '0%';
    updateAudioSenders();
}

function listenWithoutMicrophone(message = 'Listening only. Enable your microphone whenever you want to talk.') {
    ++micRequestId;
    requestMicOnJoin = micPending = false;
    selectedInput = null;
    stopLocalStream();
    micError = message;
    reportVoiceReady();
    renderControls();
}

// Audio Device Management
async function populateDevices() {
    // enumerateDevices and mediaDevices are optional for receiving WebRTC audio.
    // Some browsers do not expose the capture API to users with no device.
    const canChooseOutput = typeof window.HTMLMediaElement?.prototype.setSinkId === 'function';
    ui('audioOutput').disabled = !canChooseOutput;
    ui('output_hint').hidden = canChooseOutput;
    if (!canChooseOutput) ui('output_hint').innerText = 'Choose your speakers in your system sound settings.';
    if (!navigator.mediaDevices?.enumerateDevices || !socket?.authenticated) return;
    try {
        const devices = await navigator.mediaDevices.enumerateDevices();
        const audioInputs = devices.filter(device => device.kind === 'audioinput');
        const audioOutputs = devices.filter(device => device.kind === 'audiooutput');
        fillDeviceSelect(document.getElementById('audioInput'), audioInputs, rawMicTrack && rawMicTrack.getSettings().deviceId, 'Default Input');
        if (canChooseOutput) fillDeviceSelect(ui('audioOutput'), audioOutputs, sinkId, 'Default output');
    } catch (err) {
        console.warn('Could not enumerate audio devices:', err);
    }
}

function fillDeviceSelect(select, devices, currentId, fallbackLabel) {
    select.replaceChildren();
    if (!devices.length) devices = [{ deviceId: '', label: 'System default' }];
    devices.forEach(device => {
        const option = document.createElement('option');
        option.value = device.deviceId;
        option.textContent = device.label || fallbackLabel;
        select.appendChild(option);
    });
    const ids = devices.map(device => device.deviceId);
    select.value = ids.includes(currentId) ? currentId : (ids.includes('default') ? 'default' : (ids[0] || ''));
}

async function handleInputChange(event) {
    if (event.target.value) await getMic(event.target.value);
}

async function handleOutputChange(event) {
    sinkId = event.target.value;
    ui('output_hint').hidden = true;
    await Promise.all([...audioElements.values()].map(applyOutput));
}

async function applyOutput(audio) {
    if (sinkId === null || !audio.setSinkId) return;
    try {
        await audio.setSinkId(sinkId);
    } catch {
        ui('output_hint').hidden = false;
        ui('output_hint').innerText = 'Could not switch speakers. Check your browser permissions or system output.';
    }
}

// Microphone Access
async function getMic(deviceId = null) {
    if (!socket?.authenticated || micPending || isMicTesting) return;
    micPending = true;
    renderControls();
    const requestId = ++micRequestId;
    let stream = null;
    try {
        if (!navigator.mediaDevices?.getUserMedia) throw new Error('Microphone access unavailable');
        const audio = { echoCancellation: true, noiseSuppression: true };
        if (deviceId) audio.deviceId = { exact: deviceId };
        stream = await navigator.mediaDevices.getUserMedia({ audio });
        // The user may have clicked Listen without microphone while the native
        // permission prompt was still pending, or closed/replaced this session.
        if (requestId !== micRequestId || !socket?.authenticated) {
            stream.getTracks().forEach(track => track.stop());
            return;
        }
        if (!stream.getAudioTracks().length) throw new Error('No audio track');
        stopLocalStream();
        localStream = stream;
        setupGainNode(localStream);
        setupVoiceActivityDetection();
        const inputTrack = rawMicTrack;
        selectedInput = deviceId;
        inputTrack.addEventListener('ended', () => {
            if (rawMicTrack === inputTrack) listenWithoutMicrophone('Microphone disconnected. Still listening.');
        });
        micPending = false;
        micError = null;
        reportVoiceReady();
        updateAudioSenders();
        renderControls();
    } catch (err) {
        if (requestId !== micRequestId || !socket?.authenticated) return;
        micPending = false;
        // A failed device switch can leave the previous mic working. Otherwise
        // close any partially initialized capture and continue receiving voice.
        if (!localStream || stream === localStream) {
            if (stream) stream.getTracks().forEach(track => track.stop());
            const reasons = {
                NotAllowedError: 'Allow microphone access in your browser’s site settings, then try again.',
                NotFoundError: 'No microphone found. Connect a microphone to talk.',
                NotReadableError: 'The microphone is busy. Close other recording apps and try again.',
                OverconstrainedError: 'Your selected microphone is unavailable. Enable the microphone to try the system default.',
            };
            listenWithoutMicrophone('Listening only. ' + (reasons[err.name] || 'Microphone unavailable. You can try again below.'));
        } else {
            if (stream) stream.getTracks().forEach(track => track.stop());
            renderControls();
            updateStatus('Could not switch microphones. Your previous microphone is still active.');
        }
    }
    // Device enumeration must never delay joining or prevent audio playback.
    await populateDevices();
}

// Gain and Volume Control
function setupGainNode(stream) {
    const audioTrack = stream.getAudioTracks()[0];
    if (!audioTrack) {
        console.error('No audio track found in stream');
        return;
    }

    if (gainAudioContext) gainAudioContext.close();
    const ctx = new AudioContext();
    gainAudioContext = ctx;
    rawMicTrack = audioTrack;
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
    const sliderValue = parseFloat(document.getElementById('input_slider').value);
    const gainValue = sliderValue / GAIN_SCALE_FACTOR;
    ui('gain_value').innerText = Math.round(gainValue * 100) + '%';
    if (gainNode) gainNode.gain.value = gainValue;
}

function updateSensitivity() {
    const sliderValue = parseFloat(document.getElementById('sensitivity_slider').value);
    if (!isNaN(sliderValue)) {
        volumeThreshold = sliderValue;
        ui('threshold_value').innerText = +(sliderValue * 100).toFixed(1) + '%';
    }
}

function updateVolumes() {
    const masterVolume = Number(ui('volume_slider').value);
    ui('volume_value').innerText = Math.round(masterVolume * 100) + '%';
    audioElements.forEach((audio, userCode) => {
        const dist = distances.get(userCode);
        const allowed = Number.isFinite(dist) && !mutedUsers.get(userCode) && peerModes.get(userCode) !== 'talk';
        audio.muted = isDeafened || !allowed;
        audio.volume = allowed ? Math.max(0, 1 - dist / (peerFalloff.get(userCode) || 10)) * masterVolume : 0;
    });
}

// Voice Activity Detection (VAD)
// Measures mic loudness inside the audio engine. Timers and animation frames get slowed or
// stopped when the tab is hidden (e.g. the browser behind the game window), which clipped or
// dropped the start of speech; the audio engine keeps running at full speed.
// Loudness is the RMS of the last 2048 samples, the same window the old AnalyserNode check used,
// so the sensitivity slider means the same thing.

let vadMode = null; // 'worklet' or 'timer', for troubleshooting

function setupVoiceActivityDetection() {
    if (vadTimer) {
        clearInterval(vadTimer);
        vadTimer = null;
    }
    if (vadAudioContext) {
        vadAudioContext.close();
    }

    const ctx = new (window.AudioContext || window.webkitAudioContext)();
    vadAudioContext = ctx;
    vadSource = ctx.createMediaStreamSource(localStream);

    startWorkletVad(ctx).catch(err => {
        if (vadAudioContext !== ctx) return; // replaced meanwhile (mic switched)
        console.warn('AudioWorklet voice detection unavailable, using a timer:', err);
        startTimerVad(ctx);
    });
}

async function startWorkletVad(ctx) {
    if (!ctx.audioWorklet || typeof AudioWorkletNode === 'undefined') throw new Error('AudioWorklet not supported');
    await ctx.audioWorklet.addModule('voice-level.js');
    if (vadAudioContext !== ctx) return;
    const node = new AudioWorkletNode(ctx, 'voice-level', { numberOfInputs: 1, numberOfOutputs: 1, outputChannelCount: [1] });
    // connected to the output through a silent gain so the browser keeps running it
    const silent = ctx.createGain();
    silent.gain.value = 0;
    vadSource.connect(node);
    node.connect(silent);
    silent.connect(ctx.destination);
    node.port.onmessage = (event) => {
        if (vadAudioContext === ctx) handleMicLevel(event.data);
    };
    vadMode = 'worklet';
}

// fallback for browsers without AudioWorklet: the previous timer-based check
function startTimerVad(ctx) {
    vadAnalyser = ctx.createAnalyser();
    vadAnalyser.fftSize = 2048;
    const bufferLength = vadAnalyser.frequencyBinCount;
    const dataArray = new Float32Array(bufferLength);
    vadSource.connect(vadAnalyser);
    vadTimer = setInterval(() => {
        vadAnalyser.getFloatTimeDomainData(dataArray);
        let sum = 0;
        for (let i = 0; i < bufferLength; i++) {
            sum += dataArray[i] * dataArray[i];
        }
        handleMicLevel(Math.sqrt(sum / bufferLength));
    }, 30);
    vadMode = 'timer';
}

function handleMicLevel(rms) {
    if (!socket?.authenticated || rawMicTrack?.readyState !== 'live') return;
    const now = Date.now();

    const indicator = document.getElementById('mic_test_visual_indicator');
    if (indicator) {
        const level = Math.min(1, rms / 0.5) * 100;
        const detected = rms > volumeThreshold;
        indicator.classList.toggle('active', detected);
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
}

function handleVoiceActivityChange(active) {
    if (socket?.authenticated) socket.emit('voice_activity', { active });
    updateAudioSenders();
    renderControls();
}

// Mute/deafen and microphone tests are independent. Testing always sends silence,
// even while a device is switching or a previous replaceTrack() is pending.
const requestedTracks = new WeakMap();
function updateAudioSenders() {
    const canSpeak = socket?.authenticated && !isManuallyMuted && !isDeafened && !isMicTesting;
    if (rawMicTrack) rawMicTrack.enabled = canSpeak || isMicTesting;
    const track = localStream?.getAudioTracks()[0] || null;
    if (track) track.enabled = canSpeak;
    audioSenders.forEach((sender, userCode) => {
        const allowed = canSpeak && isVoiceActive && distances.has(userCode) && peerModes.get(userCode) !== 'listen';
        const desired = allowed ? track : null;
        if (requestedTracks.get(sender) === desired) return;
        requestedTracks.set(sender, desired);
        sender.replaceTrack(desired).catch(() => {
            if (audioSenders.get(userCode) !== sender) return;
            removePeer(userCode);
            socket.emit('peer_failed', { userCode });
        });
    });
}

function syncMute() {
    if ((isManuallyMuted || isDeafened || isMicTesting) && isVoiceActive) {
        isVoiceActive = false;
        handleVoiceActivityChange(false);
    }
    updateAudioSenders();
    updateVolumes();
    renderControls();
}

function toggleMute(forceMute = false) {
    if (forceMute && isDeafened) mutedBeforeDeafen = true;
    if (isDeafened && !forceMute) return;
    isManuallyMuted = forceMute || !isManuallyMuted;
    syncMute();
}

function toggleDeafen(forceDeafen = false) {
    if (isMicTesting) {
        if (forceDeafen) previousDeafenedState = true;
        return;
    }
    if (!isDeafened) mutedBeforeDeafen = isManuallyMuted;
    isDeafened = forceDeafen || !isDeafened;
    isManuallyMuted = isDeafened || mutedBeforeDeafen;
    syncMute();
}

function stopMicTestPlayback() {
    testSource?.disconnect();
    delayNode?.disconnect();
    testAudioContext?.close().catch(() => {});
    testAudioContext = testSource = delayNode = null;
}

function toggleMicTest() {
    if (!localStream) return;
    if (isMicTesting) {
        stopMicTestPlayback();
        isMicTesting = false;
        if (!previousDeafenedState) toggleDeafen();
        else syncMute();
        return;
    }
    previousDeafenedState = isDeafened;
    toggleDeafen(true);
    isMicTesting = true;
    syncMute();
    try {
        testAudioContext = new AudioContext();
        // Monitor the source, not the WebRTC sender. No outgoing audio during a test.
        testSource = testAudioContext.createMediaStreamSource(new MediaStream([rawMicTrack]));
        delayNode = testAudioContext.createDelay(2);
        delayNode.delayTime.value = 2;
        testSource.connect(delayNode);
        delayNode.connect(testAudioContext.destination);
    } catch {
        toggleMicTest();
        updateStatus('Could not start the microphone test. Check your audio settings.');
    }
}

// Peer Connection Management
function createPeerConnection(userCode, sendOffer) {
    const pc = new RTCPeerConnection({
        iceServers: ICE_SERVERS,
        iceTransportPolicy: relayOnly ? 'relay' : 'all',
    });
    peerConnections.set(userCode, pc);

    const audio = document.createElement('audio');
    audio.autoplay = true;
    audio.playsInline = true;
    applyOutput(audio);
    audio.muted = true;
    audio.volume = 0;
    document.body.appendChild(audio);
    audioElements.set(userCode, audio);

    // The offer always includes one bidirectional audio transceiver, even on
    // machines without a capture device. An answerer uses the offered line
    // after setting the remote description. A mic can be attached later with
    // replaceTrack(), without negotiating a new media line or blocking playback.
    if (sendOffer) {
        audioSenders.set(userCode, pc.addTransceiver('audio', { direction: 'sendrecv' }).sender);
    }
    updateAudioSenders(); // Apply current state

    pc.onicecandidate = (event) => {
        if (event.candidate && peerConnections.get(userCode) === pc) {
            socket.emit('ice-candidate', { to: userCode, candidate: event.candidate });
        }
    };
    pc.onconnectionstatechange = () => {
        if (peerConnections.get(userCode) !== pc) return;
        if (pc.connectionState === 'failed') {
            console.error(`connection to ${userCode} failed, rebuilding`);
            socket.emit('ice_failed');
            updateStatus('Could not connect to a nearby player. Retrying…');
            // the server resets both ends and they reconnect on the next location update
            socket.emit('peer_failed', { userCode });
        } else if (pc.connectionState === 'connected') {
            checkAudioBlocked();
        }
    };
    pc.ontrack = (event) => {
        if (peerConnections.get(userCode) !== pc || event.track.kind !== 'audio') return;
        audio.onpause = () => {
            if (peerConnections.get(userCode) === pc) checkAudioBlocked();
        };
        audio.srcObject = new MediaStream([event.track]);
        updateVolumes();
        audio.play().catch(() => {
            if (peerConnections.get(userCode) === pc) checkAudioBlocked();
        });
    };

    if (sendOffer) {
        pc.createOffer()
            .then(offer => pc.setLocalDescription(offer))
            .then(() => {
                if (peerConnections.get(userCode) === pc) socket.emit('offer', { to: userCode, offer: pc.localDescription });
            })
            .catch(err => {
                console.error('Failed to create offer:', err);
                // updateStatus(`Failed to create WebRTC offer for ${userCode}: ${err.message}. Check microphone permissions, browser compatibility, or network stability.`);
            });
    }

    return pc;
}

function removePeer(userCode) {
    const pc = peerConnections.get(userCode);
    if (pc) {
        pc.close();
        peerConnections.delete(userCode);
    }
    const audio = audioElements.get(userCode);
    if (audio) {
        audio.onpause = null;
        audio.muted = true;
        audio.pause();
        audio.srcObject = null;
        audio.remove();
        audioElements.delete(userCode);
    }
    audioSenders.delete(userCode);
    distances.delete(userCode);
    peerModes.delete(userCode);
    peerFalloff.delete(userCode);
    pendingCandidates.delete(userCode);
    toggleRoomStatus([...peerConnections.keys()].some(code => peerModes.get(code) !== 'talk'));
    checkAudioBlocked();
}

// Socket Event Handlers
async function flushCandidates(code, pc) {
    const candidates = pendingCandidates.get(code) || [];
    pendingCandidates.delete(code);
    for (const candidate of candidates) {
        if (peerConnections.get(code) !== pc) return;
        try { await pc.addIceCandidate(candidate); } catch (err) { console.warn("ICE candidate rejected", err); }
    }
}

function setupSocketHandlers() {
    socket.on('update', update => {
        if (update.type !== 'status' || typeof update.data !== 'string') return;
        if (update.data.startsWith('Connected')) return;
        socket.endMessage = update.data;
        updateStatus(update.data);
    });

    socket.on('loc', (data) => {
        if (data.none === 1) {
            Array.from(peerConnections.keys()).forEach(removePeer);
            peerModes.clear();
            peerFalloff.clear();
            toggleRoomStatus(false);
        } else {
            const peers = data['peers']
            const myUserCode = data['own']
            // set before creating connections so new ones start with the right direction
            peerModes = new Map(Object.entries(data['modes'] || {}));
            const newUserCodes = new Set(Object.keys(peers));
            const currentUserCodes = new Set(peerConnections.keys());

            const added = [...newUserCodes].filter(code => !currentUserCodes.has(code));
            const removed = [...currentUserCodes].filter(code => !newUserCodes.has(code));

            removed.forEach(removePeer);

            distances = new Map(Object.entries(peers));
            peerFalloff = new Map(Object.entries(data.falloff || {}));
            added.forEach(code => createPeerConnection(code, myUserCode < code));
            updateVolumes();
            updateAudioSenders();
            // ghosts listening in don't count, the living shouldn't be able to tell they're there
            const audible = [...peerConnections.keys()].some(code => peerModes.get(code) !== 'talk');
            toggleRoomStatus(audible);
            checkAudioBlocked();
        }
    });

    socket.on('session', info => {
        sessionId = info.resumeToken;
        relayOnly = info.relayOnly === true;
        socket.authenticated = true;
        socket.endMessage = '';
        socket.retry = 1000;
        clearTimeout(socket.handshakeTimer);
        clearTimeout(socket.deadline);
        socket.deadline = 0;
    });

    socket.on('ice_servers', servers => {
        if (!socket.authenticated || !Array.isArray(servers) || !servers.length) return;
        ICE_SERVERS = servers;
        if (connectionState === 'connected') return;
        setConnection('connected');
        // Listening is ready before permission is requested. Never open a mic for an invalid link.
        reportVoiceReady();
        if (requestMicOnJoin) {
            requestMicOnJoin = false;
            getMic(selectedInput);
        } else {
            micError = micError || 'Listening only. Enable your microphone whenever you want to talk.';
            renderControls();
            populateDevices();
        }
    });

    socket.on('peer-reset', (data) => {
        if (data && data.userCode) removePeer(data.userCode);
    });

    socket.on('offer', (data) => {
        const { from, offer } = data;
        const pc = peerConnections.get(from);
        if (!pc || !distances.has(from) || pc.remoteDescription || pc.getTransceivers().length) return;
        pc.setRemoteDescription(new RTCSessionDescription(offer))
            .then(() => flushCandidates(from, pc))
            .then(() => {
                if (peerConnections.get(from) !== pc) return;
                // Attach only to this peer's currently authorized audio line.
                const transceiver = pc.getTransceivers().find(t => t.mid !== null && t.receiver.track.kind === 'audio');
                if (transceiver) {
                    transceiver.direction = 'sendrecv';
                    audioSenders.set(from, transceiver.sender);
                    updateAudioSenders();
                }
            })
            .then(() => pc.createAnswer())
            .then(answer => pc.setLocalDescription(answer))
            .then(() => {
                if (peerConnections.get(from) === pc) socket.emit('answer', { to: from, answer: pc.localDescription });
            })
            .catch(err => console.error('Error handling offer:', err));
    });

    socket.on('answer', (data) => {
        const { from, answer } = data;
        const pc = peerConnections.get(from);
        if (pc) {
            pc.setRemoteDescription(new RTCSessionDescription(answer))
                .then(() => flushCandidates(from, pc))
                .catch(err => console.error('Error setting remote description:', err));
        }
    });

    socket.on('ice-candidate', (data) => {
        const { from, candidate } = data;
        const pc = peerConnections.get(from);
        if (pc && candidate) {
            if (!pc.remoteDescription) {
                if (!pendingCandidates.has(from)) pendingCandidates.set(from, []);
                if (pendingCandidates.get(from).length < 128) pendingCandidates.get(from).push(candidate);
                return;
            }
            pc.addIceCandidate(new RTCIceCandidate(candidate))
                .catch(err => console.error('Error adding ICE candidate:', err));
        }
    });

    socket.on('server-shutdown', () => {
        socket.stop('Voice chat stopped. Wait for the server to restart, then use ProxChat → Join.');
    });

    socket.on('disconnect', () => {
        if (rawMicTrack?.readyState === 'live') requestMicOnJoin = true;
        // A dropped tab must never resume broadcasting a private mic test.
        if (isMicTesting) mutedBeforeDeafen = true;
        cleanupConnections();
        setConnection('reconnecting', 'Voice is paused. Retrying automatically for up to 90 seconds.');
    });

    socket.on('mute_mic', () => {
        toggleMute(true);
    });

    socket.on('deafen', () => {
        toggleDeafen(true);
    });

    // socket.emit('mute_usercode', {userCode: userCodeMuting, mute: muting})
    socket.on('mute_usercode', (data) => {
        const userCode = data['userCode']
        if(!userCode) return;
        const mute = data['mute']
        mutedUsers.set(userCode, mute)
        updateVolumes()
    })
}

function cleanupConnections() {
    ++micRequestId;
    micPending = false;
    Array.from(peerConnections.keys()).forEach(removePeer);
    stopLocalStream();
}

// Only non-sensitive preferences persist. Session identifiers, device IDs,
// microphone access, and playback state never go in browser storage.
function savePreference(name, value) {
    try { window.localStorage.setItem('surf-voice-' + name, value); } catch { /* Storage is optional. */ }
}

function readPreference(name) {
    try { return window.localStorage.getItem('surf-voice-' + name); } catch { return null; }
}

function setUpSlider(id, update) {
    const slider = ui(id);
    const saved = readPreference(id);
    if (saved !== null && Number.isFinite(Number(saved)) && Number(saved) >= Number(slider.min)
            && Number(saved) <= Number(slider.max)) slider.value = saved;
    slider.addEventListener('input', () => {
        update();
        savePreference(id, slider.value);
    });
    update();
}

function setupUIListeners() {
    document.addEventListener('click', resumeAudio);
    document.addEventListener('keydown', resumeAudio);
    ui('dark_mode_toggle').addEventListener('click', toggleDarkMode);
    if (readPreference('theme') === 'light') toggleDarkMode();
    ui('mic').addEventListener('click', () => getMic());
    ui('listen_without_mic').addEventListener('click', () => listenWithoutMicrophone());
    ui('mute_toggle').addEventListener('click', () => toggleMute());
    ui('deafen_toggle').addEventListener('click', () => toggleDeafen());
    ui('settings_button').addEventListener('click', toggleSettings);
    ui('test_mic').addEventListener('click', toggleMicTest);
    ui('audioInput').addEventListener('change', handleInputChange);
    ui('audioOutput').addEventListener('change', handleOutputChange);
    navigator.mediaDevices?.addEventListener?.('devicechange', populateDevices);
    setUpSlider('input_slider', updateGainFromSlider);
    setUpSlider('sensitivity_slider', updateSensitivity);
    setUpSlider('volume_slider', updateVolumes);

    const leave = () => socket?.stop('You left voice chat. Use ProxChat → Join in BYOND to return.');
    ui('leave').addEventListener('click', leave);
    ui('cancel').addEventListener('click', leave);
    window.addEventListener('pagehide', leave);
}

function toggleSettings() {
    if (settingsOpen && isMicTesting) toggleMicTest();
    settingsOpen = !settingsOpen;
    ui('settings').hidden = !settingsOpen;
    ui('settings_button').setAttribute('aria-expanded', String(settingsOpen));
    ui('settings_button').innerText = settingsOpen ? 'Close settings' : 'Settings';
    if (settingsOpen) populateDevices();
}

function init() {
    setupUIListeners();
    if (!sessionId) {
        setConnection('disconnected', 'In BYOND, open ProxChat and choose Join or Join Without Microphone.');
        return;
    }
    if (typeof RTCPeerConnection !== 'function' || typeof WebSocket !== 'function') {
        setConnection('disconnected', 'This browser cannot run voice chat. Open ProxChat → Join with URL in a browser with WebRTC.');
        return;
    }
    setConnection('connecting', 'Checking your voice link…');
    socket = new VoiceSocket();
    setupSocketHandlers();
    socket.connect();
}

init();
