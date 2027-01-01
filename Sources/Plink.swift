import AVFoundation

/// Water-drop notes, made on the spot. Each bead has its own pitch, so running along the strand plays it.
@MainActor
final class Plink {
    private var engine: AVAudioEngine?
    private var players: [AVAudioPlayerNode] = []
    private var notes: [AVAudioPCMBuffer] = []
    private var next = 0

    private func prepare() {
        guard engine == nil, let format = AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 1) else { return }
        let e = AVAudioEngine()
        for _ in 0..<5 { let p = AVAudioPlayerNode(); e.attach(p); e.connect(p, to: e.mainMixerNode, format: format); players.append(p) }
        let scale: [Double] = [0, 2, 4, 7, 9]
        for i in 0..<15 {
            let f = 440 * pow(2, (scale[i % 5] + Double(i / 5) * 12 + 3) / 12)
            let n = AVAudioFrameCount(44_100 * 0.42)
            guard let b = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: n), let d = b.floatChannelData?[0] else { continue }
            b.frameLength = n
            var phase = 0.0
            for s in 0..<Int(n) {
                let t = Double(s) / 44_100
                phase += 2 * .pi * f * (1 + 0.35 * exp(-t * 55)) / 44_100      // the little upward "bloop"
                let body = sin(phase) * exp(-t * 13) + 0.18 * sin(phase * 2.76) * exp(-t * 34)
                d[s] = Float(body * min(1, t * 700) * 0.16)
            }
            notes.append(b)
        }
        e.mainMixerNode.outputVolume = 0.55
        engine = e
    }

    func play(_ i: Int) {
        guard UserDefaults.standard.bool(forKey: "sound") else { return }
        prepare()
        guard let engine, !notes.isEmpty else { return }
        if !engine.isRunning { try? engine.start() }
        guard engine.isRunning else { return }
        let p = players[next % players.count]; next += 1
        p.scheduleBuffer(notes[abs(i) % notes.count], at: nil, options: .interrupts)
        p.play()
    }
    func rest() { engine?.pause() }
}
