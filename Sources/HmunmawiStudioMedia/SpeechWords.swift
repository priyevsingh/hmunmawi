import AVFoundation
import Foundation
import HmunmawiStudio
import Speech

/// Spoken words of a clip, recognised on this Mac. Uses only a language that is already installed, never downloads one
/// and never asks for a permission. Nil means "not checked".
enum SpeechWords {
    static func heard(in file: URL, language: String) async -> [HeardWord]? {
        guard SpeechTranscriber.isAvailable,
              let locale = await SpeechTranscriber.supportedLocale(equivalentTo: Locale(identifier: language)) else { return nil }
        let wanted = locale.identifier(.bcp47)
        guard await SpeechTranscriber.installedLocales.contains(where: { $0.identifier(.bcp47) == wanted }) else { return nil }
        do {
            let transcriber = SpeechTranscriber(locale: locale, transcriptionOptions: [], reportingOptions: [],
                                                attributeOptions: [.audioTimeRange])
            let analyzer = SpeechAnalyzer(modules: [transcriber])
            let collect = Task { () -> [HeardWord] in
                var words: [HeardWord] = []
                for try await result in transcriber.results {
                    for run in result.text.runs {
                        guard let range = run.audioTimeRange else { continue }
                        let text = String(result.text[run.range].characters).trimmingCharacters(in: .whitespaces)
                        if !text.isEmpty { words.append(HeardWord(start: range.start.seconds, end: range.end.seconds, text: text)) }
                    }
                }
                return words
            }
            let audio = try AVAudioFile(forReading: file)
            if let last = try await analyzer.analyzeSequence(from: audio) {
                try await analyzer.finalizeAndFinish(through: last)
            } else {
                await analyzer.cancelAndFinishNow()
            }
            return try await collect.value
        } catch {
            return nil
        }
    }

    /// Writes one clip's sound the way the recogniser likes it (16 kHz, one channel).
    static func write(_ sound: Sound, to url: URL) throws {
        guard let from = AVAudioFormat(standardFormatWithSampleRate: Double(Sound.rate), channels: 1),
              let buffer = AVAudioPCMBuffer(pcmFormat: from, frameCapacity: AVAudioFrameCount(sound.count)) else { throw StudioError("The sound can't be read.") }
        buffer.frameLength = AVAudioFrameCount(sound.count)
        for i in 0..<sound.count { buffer.floatChannelData![0][i] = (sound.left[i] + sound.right[i]) / 2 }
        let file = try AVAudioFile(forWriting: url, settings: [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 16_000,
                                                               AVNumberOfChannelsKey: 1, AVLinearPCMBitDepthKey: 16,
                                                               AVLinearPCMIsFloatKey: false])
        guard let to = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(sound.count / 3 + 1_024)),
              let converter = AVAudioConverter(from: from, to: file.processingFormat) else { throw StudioError("The sound can't be read.") }
        nonisolated(unsafe) var given = false
        nonisolated(unsafe) let source = buffer
        var problem: NSError?
        converter.convert(to: to, error: &problem) { _, status in
            if given { status.pointee = .endOfStream; return nil }
            given = true; status.pointee = .haveData; return source
        }
        if let problem { throw problem }
        try file.write(from: to)
    }
}
