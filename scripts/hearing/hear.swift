// SPDX-License-Identifier: GPL-3.0-only
// How many sung words macOS's own speech recognition makes out, on songs with free licences. Used by the workflow "Hearing".
// hear <folder of .wav and .csv>
import AVFoundation
import Foundation
import Speech

struct Word { var time: Double; var text: String; var sure: Double }

func plain(_ text: String) -> [String] {
    text.lowercased().replacingOccurrences(of: "'", with: "").replacingOccurrences(of: "’", with: "")
        .components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }
}

/// The longest run of words both have in the same order.
func common(_ a: [String], _ b: [String]) -> Int {
    var row = [Int](repeating: 0, count: b.count + 1)
    for x in a {
        var corner = 0
        for (j, y) in b.enumerated() {
            let old = row[j + 1]
            row[j + 1] = x == y ? corner + 1 : max(row[j + 1], row[j])
            corner = old
        }
    }
    return row[b.count]
}

func older(_ file: URL) async -> [Word]? {
    guard let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "en-US")) else { print("SF none"); return nil }
    print("SF authorized:", SFSpeechRecognizer.authorizationStatus().rawValue, "available:", recognizer.isAvailable, "on device:", recognizer.supportsOnDeviceRecognition)
    guard recognizer.supportsOnDeviceRecognition, let sound = try? AVAudioFile(forReading: file) else { return nil }
    var out: [Word] = []
    let rate = sound.processingFormat.sampleRate
    var at = 0.0
    while sound.framePosition < sound.length {
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.requiresOnDeviceRecognition = true
        request.shouldReportPartialResults = false
        let size = AVAudioFrameCount(min(rate * 40, Double(sound.length - sound.framePosition)))
        guard let buffer = AVAudioPCMBuffer(pcmFormat: sound.processingFormat, frameCapacity: size), (try? sound.read(into: buffer, frameCount: size)) != nil else { break }
        request.append(buffer); request.endAudio()
        let words: [Word] = await withCheckedContinuation { done in
            var isOver = false
            recognizer.recognitionTask(with: request) { result, problem in
                guard !isOver else { return }
                if let result, result.isFinal {
                    isOver = true
                    done.resume(returning: result.bestTranscription.segments.map { Word(time: at + $0.timestamp, text: $0.substring, sure: Double($0.confidence)) })
                } else if let problem { isOver = true; print("SF:", problem.localizedDescription); done.resume(returning: []) }
            }
        }
        out += words
        at += 40
    }
    return out
}

#if compiler(>=6.2)
@available(macOS 26, *)
func newer(_ file: URL) async throws -> [Word]? {
    print("ST available:", SpeechTranscriber.isAvailable, "installed:", await SpeechTranscriber.installedLocales.map(\.identifier))
    guard let locale = await SpeechTranscriber.supportedLocale(equivalentTo: Locale(identifier: "en-US")) else { print("ST no locale"); return nil }
    let writer = SpeechTranscriber(locale: locale, transcriptionOptions: [], reportingOptions: [], attributeOptions: [.audioTimeRange, .transcriptionConfidence])
    if let fetch = try await AssetInventory.assetInstallationRequest(supporting: [writer]) { print("ST fetching"); try await fetch.downloadAndInstall() }
    let analyzer = SpeechAnalyzer(modules: [writer])
    let listening = Task { () throws -> [Word] in
        var out: [Word] = []
        for try await result in writer.results {
            for run in result.text.runs {
                guard let range = run.audioTimeRange else { continue }
                out.append(Word(time: range.start.seconds, text: String(result.text[run.range].characters), sure: run.transcriptionConfidence ?? 0))
            }
        }
        return out
    }
    if let last = try await analyzer.analyzeSequence(from: AVAudioFile(forReading: file)) { try await analyzer.finalizeAndFinish(through: last) } else { await analyzer.cancelAndFinishNow() }
    return try await listening.value
}
#endif

func report(_ name: String, _ words: [Word]?, _ sung: [String], _ began: Date) {
    guard let words else { print("HEARD", name, "nothing"); return }
    let heard = words.flatMap { plain($0.text) }
    let sure = words.map(\.sure).sorted()
    print("HEARD", name, "sung", sung.count, "heard", heard.count, "right", common(sung, heard), "confidence", sure.isEmpty ? 0 : sure[sure.count / 2], String(format: "%.0f s", Date().timeIntervalSince(began)))
    for cut in [0.3, 0.5, 0.7, 0.85] {
        let kept = words.filter { $0.sure >= cut }.flatMap { plain($0.text) }
        print("   above", cut, "heard", kept.count, "right", common(sung, kept))
    }
}

let folder = URL(fileURLWithPath: CommandLine.arguments[1])
let files = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil).filter { $0.pathExtension == "wav" }.sorted { $0.path < $1.path }
Task {
    for file in files {
        let rows = (try? String(contentsOf: file.deletingPathExtension().appendingPathExtension("csv"), encoding: .utf8))?.split(whereSeparator: \.isNewline).dropFirst() ?? []
        let sung = rows.flatMap { plain($0.split(separator: ",", maxSplits: 2).last.map(String.init) ?? "") }
        var began = Date()
        report(file.lastPathComponent + " older", await older(file), sung, began)
        #if compiler(>=6.2)
        if #available(macOS 26, *) {
            began = Date()
            do { report(file.lastPathComponent + " newer", try await newer(file), sung, began) } catch { print("ST:", error) }
        }
        #endif
    }
    exit(0)
}
RunLoop.main.run()
