// Measures how loud the microphone is, and posts the RMS of every WINDOW samples to the page.
// This is an AudioWorklet because browsers keep those running while the tab is hidden, unlike requestAnimationFrame.
class VoiceDetector extends AudioWorkletProcessor {
    static WINDOW = 2048; // samples, 43 ms at 48 kHz

    constructor() {
        super();
        this.sum = 0;
        this.count = 0;
    }

    process([[samples]]) {
        if (!samples) return true; // nothing connected
        for (const sample of samples) this.sum += sample * sample;
        this.count += samples.length;
        if (this.count >= VoiceDetector.WINDOW) {
            this.port.postMessage(Math.sqrt(this.sum / this.count));
            this.sum = 0;
            this.count = 0;
        }
        return true;
    }
}

registerProcessor('voice-detector', VoiceDetector);
