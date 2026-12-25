class VoiceLevel extends AudioWorkletProcessor {
    constructor() {
        super();
        this.window = new Float32Array(2048); // squared samples
        this.pos = 0;
        this.sum = 0;
        this.sinceReport = 0;
    }
    process(inputs) {
        const channel = inputs[0] && inputs[0][0];
        if (channel) {
            for (let i = 0; i < channel.length; i++) {
                const sq = channel[i] * channel[i];
                this.sum += sq - this.window[this.pos];
                this.window[this.pos] = sq;
                this.pos = (this.pos + 1) % this.window.length;
            }
            this.sinceReport += channel.length;
            // report roughly every 20ms
            if (this.sinceReport >= sampleRate / 50) {
                this.sinceReport = 0;
                this.port.postMessage(Math.sqrt(Math.max(0, this.sum) / this.window.length));
            }
        }
        return true;
    }
}
registerProcessor('voice-level', VoiceLevel);
