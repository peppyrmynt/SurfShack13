// One player's connection to voicechat: the server that says who is in range, and the audio connections to them.
// Knows nothing about the page. It dispatches these events, with their data in event.detail:
// Every reason is one or more full sentences, except for closed, where it is a short code of socket.io.
//
//   status          { message }            something to show the player
//   unreachable     { reason }             the server can't be reached, keeps retrying
//   peers           Map of userCode to distance, whenever that changes
//   track           { userCode, stream }   audio of a peer
//   peer_connected  { userCode, route }
//   peer_failed     { userCode, reason }
//   peer_removed    { userCode }
//   command         { name, data }         the game asks to mute or deafen
//   closed          { reason }             the session is over, a new one is needed
class VoiceConnection extends EventTarget {
    static ICE_SERVERS = [{
        urls: [
            'stun:stun.l.google.com:19302',
            'stun:stun.cloudflare.com:3478', // in case Google is blocked or down
        ],
    }];
    static NO_ANSWER_TIMEOUT = 10000; // ms

    /** rtcConfig has extra options for RTCPeerConnection */
    constructor({ address, sessionId, rtcConfig = {} }) {
        super();
        this.address = address;
        this.sessionId = sessionId;
        this.rtcConfig = rtcConfig;
        this.stream = null;
        this.transmitting = false;
        this.peers = new Map(); // userCode to { pc, sender }
        this.socket = null;
        this.turnLogin = null; // for the relay, expires soon after we get it
    }

    get connected() {
        return Boolean(this.socket?.connected);
    }

    connect() {
        this.socket = io(this.address, { timeout: 8000 });
        this.socket.emit('join', { sessionId: this.sessionId });
        this.#listen();
    }

    /** Sets the audio to send, and tells the game that we are ready to talk */
    setStream(stream) {
        this.stream = stream;
        this.#updateSenders();
        this.socket.emit('mic_access_granted');
    }

    /** Starts or stops sending our audio */
    transmit(active) {
        this.transmitting = active;
        this.#updateSenders();
    }

    /** Shows or hides the talking overlay in game */
    sendVoiceActivity(active) {
        this.socket.emit('voice_activity', { active });
    }

    /** The servers used to connect to others, with a new login for the TURN relay if there is one */
    async getIceServers() {
        this.turnLogin = await this.socket.timeout(5000).emitWithAck('turn_login', {}).catch(() => null);
        return this.#iceServers();
    }

    // The relay runs on the same machine as the voicechat server
    #iceServers() {
        if (!this.turnLogin) return VoiceConnection.ICE_SERVERS;
        const { port, username, credential } = this.turnLogin;
        const relay = `turn:${new URL(`http://${this.address}`).hostname}:${port}`;
        const urls = [`${relay}?transport=udp`, `${relay}?transport=tcp`];
        return [...VoiceConnection.ICE_SERVERS, { urls, username, credential }];
    }

    #dispatch(name, detail) {
        this.dispatchEvent(new CustomEvent(name, { detail }));
    }

    #updateSenders() {
        const track = this.transmitting && this.stream ? this.stream.getAudioTracks()[0] : null;
        for (const { sender } of this.peers.values()) sender?.replaceTrack(track);
    }

    #listen() {
        const { socket } = this;
        let explained = false;
        socket.on('connect', () => { explained = false; });
        socket.on('connect_error', async (err) => {
            if (explained) return; // it keeps retrying, once is enough
            explained = true;
            const reason = await Diagnostics.explainUnreachable(this.address, err);
            if (!socket.connected) this.#dispatch('unreachable', { reason });
        });
        socket.on('disconnect', (reason) => {
            socket.disconnect(); // a session only works once, so reconnecting can't work
            [...this.peers.keys()].forEach((userCode) => this.#removePeer(userCode));
            this.#dispatch('closed', { reason });
        });
        socket.on('update', ({ type, data }) => {
            if (type === 'status') this.#dispatch('status', { message: data });
        });
        for (const name of ['mute_mic', 'deafen', 'mute_usercode']) {
            socket.on(name, (data) => this.#dispatch('command', { name, data }));
        }

        // turn is a login for the relay, if the server has one
        socket.on('loc', ({ peers = {}, own, turn = null }) => {
            this.turnLogin = turn;
            for (const userCode of [...this.peers.keys()]) {
                if (!(userCode in peers)) this.#removePeer(userCode);
            }
            for (const userCode of Object.keys(peers)) {
                if (this.peers.has(userCode)) continue;
                this.#addPeer(userCode);
                if (own < userCode) this.#call(userCode);
            }
            this.#dispatch('peers', new Map(Object.entries(peers)));
        });
        socket.on('offer', async ({ from, offer }) => {
            const { pc } = this.peers.get(from) || this.#addPeer(from);
            try {
                await pc.setRemoteDescription(offer);
                await pc.setLocalDescription(await pc.createAnswer());
                socket.emit('answer', { to: from, answer: pc.localDescription });
            } catch (err) {
                this.#failPeer(from, pc, `Their call could not be answered (${err.message}).`);
            }
        });
        socket.on('answer', async ({ from, answer }) => {
            const pc = this.peers.get(from)?.pc;
            try {
                await pc?.setRemoteDescription(answer);
            } catch (err) {
                this.#failPeer(from, pc, `Their answer could not be used (${err.message}).`);
            }
        });
        socket.on('ice-candidate', ({ from, candidate }) => {
            this.peers.get(from)?.pc.addIceCandidate(candidate)
                .catch((err) => console.error('Error adding ICE candidate:', err));
        });
    }

    #addPeer(userCode) {
        const pc = new RTCPeerConnection({ iceServers: this.#iceServers(), ...this.rtcConfig });
        const peer = { pc, sender: null };
        this.peers.set(userCode, peer);
        if (this.stream) {
            peer.sender = pc.addTrack(this.stream.getAudioTracks()[0], this.stream);
            this.#updateSenders();
        }
        const noAnswer = setTimeout(() => {
            if (pc.signalingState === 'have-local-offer') {
                this.#failPeer(userCode, pc, 'They never answered. Their page may be closed or frozen.');
            } else if (!pc.remoteDescription) {
                this.#failPeer(userCode, pc, 'They never called. Their page may be closed or frozen.');
            }
        }, VoiceConnection.NO_ANSWER_TIMEOUT);

        pc.onicecandidate = ({ candidate }) => {
            if (candidate) this.socket.emit('ice-candidate', { to: userCode, candidate });
        };
        pc.ontrack = ({ streams }) => this.#dispatch('track', { userCode, stream: streams[0] });
        pc.oniceconnectionstatechange = async () => {
            if (pc.iceConnectionState === 'connected') {
                clearTimeout(noAnswer);
                const { route } = await Diagnostics.inspectPeer(pc);
                this.#dispatch('peer_connected', { userCode, route });
            } else if (pc.iceConnectionState === 'failed') {
                clearTimeout(noAnswer);
                this.#failPeer(userCode, pc, await Diagnostics.explainFailedPeer(pc));
            }
        };
        return peer;
    }

    async #call(userCode) {
        const { pc } = this.peers.get(userCode);
        try {
            await pc.setLocalDescription(await pc.createOffer());
            this.socket.emit('offer', { to: userCode, offer: pc.localDescription });
        } catch (err) {
            this.#failPeer(userCode, pc, `The call could not be started (${err.message}).`);
        }
    }

    #failPeer(userCode, pc, reason) {
        if (this.peers.get(userCode)?.pc !== pc) return; // they left in the meantime
        this.socket.emit('ice_failed', { peer: userCode, reason });
        this.#dispatch('peer_failed', { userCode, reason });
    }

    #removePeer(userCode) {
        this.peers.get(userCode).pc.close();
        this.peers.delete(userCode);
        this.#dispatch('peer_removed', { userCode });
    }
}
