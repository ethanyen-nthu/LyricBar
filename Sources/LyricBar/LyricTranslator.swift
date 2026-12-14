// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Ethanyen-nthu

import AppKit
import Combine
import LyricBarCore
import NaturalLanguage
import SwiftUI
#if canImport(Translation)
import Translation
#endif

/// What lyric translation is doing, for the Settings page.
enum LyricTranslationState: Equatable {
    case off
    /// macOS is older than 15, which is where Apple's Translation starts.
    case notAvailable
    /// On, with no lyrics to translate yet.
    case idle
    case sameLanguage
    case unknownLanguage
    case working
    case ready
    /// The pair is supported but its language data isn't on this Mac yet.
    case needsDownload(source: String, target: String)
    case unsupportedPair
    case failed
}

/// Translates the lyrics of the current song with Apple's on-device Translation framework
/// and hands the result to the controller. Everything stays on the Mac. Where the framework
/// doesn't exist (before macOS 15) it does nothing, and Settings hides the option.
@MainActor
final class LyricTranslator {
    private unowned let controller: LyricsController
    private let store: PreferencesStore
    private var cancellables = Set<AnyCancellable>()
    private var refreshTask: Task<Void, Never>?
    private var memo: [String: [Int: String]] = [:]
    private var memoOrder: [String] = []
    private var announcedDownloads = Set<String>()
    /// Gives a job up if the engine never answers, so Settings isn't left saying "Translating…".
    private var watchdog: Task<Void, Never>?
    private var watchdogKey: String?
    /// The engine and its hidden window, once there is something to translate (macOS 15+).
    private var engineBox: AnyObject?
    private var hostWindow: NSWindow?

    struct Job {
        let key: String
        let source: String
        let target: String
        let items: [(index: Int, text: String)]
    }

    enum Outcome {
        case translated([Int: String])
        case needsDownload
        case unsupported
        case failed
    }

    init(controller: LyricsController, store: PreferencesStore) {
        self.controller = controller
        self.store = store
    }

    func start() {
        controller.$lines
            .map { $0.map(\.text) }
            .removeDuplicates()
            .sink { [weak self] _ in
                guard let self else { return }
                // Translations are by line number, so a different song's must go at once.
                if !self.controller.translations.isEmpty {
                    self.controller.setTranslations([:], state: self.controller.translationState)
                }
                self.scheduleRefresh()
            }
            .store(in: &cancellables)

        struct Setting: Equatable { var on: Bool; var target: String }
        store.$prefs
            .map { Setting(on: $0.translateLyrics, target: Self.resolvedTarget($0)) }
            .removeDuplicates()
            .dropFirst()
            .sink { [weak self] _ in self?.scheduleRefresh() }
            .store(in: &cancellables)
    }

    static func resolvedTarget(_ prefs: Preferences) -> String {
        prefs.translationTarget.isEmpty ? LyricTranslation.defaultTarget(for: prefs.language) : prefs.translationTarget
    }

    private func scheduleRefresh() {
        refreshTask?.cancel()
        refreshTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 350_000_000)
            guard !Task.isCancelled else { return }
            self?.refresh()
        }
    }

    /// Works out what to do for the lines on screen and, where a translation is wanted,
    /// asks the engine for it.
    func refresh() {
        guard store.prefs.translateLyrics else { publish([:], .off); return }
        #if canImport(Translation)
        guard #available(macOS 15, *) else { publish([:], .notAvailable); return }
        run()
        #else
        publish([:], .notAvailable)
        #endif
    }

    #if canImport(Translation)
    @available(macOS 15.0, *)
    private func run() {
        let texts = controller.lines.map(\.text)
        let items = LyricTranslation.translatable(texts)
        guard !items.isEmpty else { publish([:], .idle); return }

        let target = Self.resolvedTarget(store.prefs)
        guard let source = Self.detectLanguage(items.map(\.text)) else { publish([:], .unknownLanguage); return }
        if LyricTranslation.isSameLanguage(source, target) { publish([:], .sameLanguage); return }

        let key = LyricTranslation.cacheKey(texts: texts, target: target)
        if let hit = memo[key] { publish(hit, .ready); return }

        publish([:], .working)
        startTranslation(Job(key: key, source: source, target: target, items: items))
    }
    #endif

    private func publish(_ translations: [Int: String], _ state: LyricTranslationState) {
        controller.setTranslations(translations, state: state)
    }

    /// The song's language, when it is clear enough to be worth acting on.
    static func detectLanguage(_ texts: [String]) -> String? {
        let sample = LyricTranslation.detectionSample(texts)
        guard !sample.isEmpty else { return nil }
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(sample)
        guard let dominant = recognizer.dominantLanguage, dominant != .undetermined else { return nil }
        let confidence = recognizer.languageHypotheses(withMaximum: 1)[dominant] ?? 0
        return confidence >= 0.5 ? dominant.rawValue : nil
    }

    fileprivate func finished(_ job: Job, _ outcome: Outcome) {
        if watchdogKey == job.key {
            watchdog?.cancel()
            watchdogKey = nil
        }
        // The song may have changed while the engine worked.
        let current = LyricTranslation.cacheKey(texts: controller.lines.map(\.text), target: Self.resolvedTarget(store.prefs))
        guard current == job.key, store.prefs.translateLyrics else { return }
        switch outcome {
        case .translated(let result):
            memo[job.key] = result
            memoOrder.removeAll { $0 == job.key }
            memoOrder.append(job.key)
            while memoOrder.count > 12 { memo[memoOrder.removeFirst()] = nil }
            publish(result, .ready)
        case .needsDownload:
            publish([:], .needsDownload(source: job.source, target: job.target))
            let pair = job.source + ">" + job.target
            if announcedDownloads.insert(pair).inserted {
                controller.announce(tr("Translation needs a one-time language download. Open Settings › Lyrics."))
            }
        case .unsupported:
            publish([:], .unsupportedPair)
        case .failed:
            publish([:], .failed)
        }
    }

    // MARK: The engine (macOS 15 and later)

    #if canImport(Translation)
    @available(macOS 15.0, *)
    private func startTranslation(_ job: Job) {
        let engine: TranslationEngine
        if let existing = engineBox as? TranslationEngine {
            engine = existing
        } else {
            engine = TranslationEngine()
            makeHostWindow(for: engine)
            engineBox = engine
        }
        watchdog?.cancel()
        watchdogKey = job.key
        watchdog = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 30_000_000_000)
            guard !Task.isCancelled else { return }
            self?.finished(job, .failed)
        }
        engine.start(job) { [weak self] outcome in self?.finished(job, outcome) }
    }

    /// Apple's translation runs from a view, so the engine gets a window of its own: one
    /// point across, fully transparent and ignoring the mouse.
    @available(macOS 15.0, *)
    private func makeHostWindow(for engine: TranslationEngine) {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1, height: 1), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.alphaValue = 0
        window.ignoresMouseEvents = true
        window.level = .normal
        window.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]
        window.contentView = NSHostingView(rootView: TranslationHost(engine: engine))
        window.orderFrontRegardless()
        hostWindow = window
    }
    #endif
}

#if canImport(Translation)

/// Runs one translation job at a time for the hidden window's view.
@available(macOS 15.0, *)
@MainActor
final class TranslationEngine: ObservableObject {
    @Published var configuration: TranslationSession.Configuration?
    private var job: LyricTranslator.Job?
    private var finish: ((LyricTranslator.Outcome) -> Void)?

    func start(_ job: LyricTranslator.Job, finish: @escaping (LyricTranslator.Outcome) -> Void) {
        self.job = job
        self.finish = finish
        let source = Locale.Language(identifier: job.source)
        let target = Locale.Language(identifier: job.target)
        if var existing = configuration, existing.source == source, existing.target == target {
            // The same pair again: ask the view to run its task once more.
            existing.invalidate()
            configuration = existing
        } else {
            configuration = TranslationSession.Configuration(source: source, target: target)
        }
    }

    func perform(_ session: TranslationSession) async {
        guard let job, let finish else { return }
        self.job = nil
        let source = Locale.Language(identifier: job.source)
        let target = Locale.Language(identifier: job.target)
        switch await LanguageAvailability().status(from: source, to: target) {
        case .installed:
            break
        case .supported:
            // Downloading needs a window the person can see; Settings has the button for it.
            finish(.needsDownload)
            return
        default:
            finish(.unsupported)
            return
        }
        do {
            let requests = job.items.map {
                TranslationSession.Request(sourceText: $0.text, clientIdentifier: String($0.index))
            }
            let responses = try await session.translations(from: requests)
            var result: [Int: String] = [:]
            for response in responses {
                guard let id = response.clientIdentifier, let index = Int(id) else { continue }
                let text = response.targetText.trimmingCharacters(in: .whitespacesAndNewlines)
                if !text.isEmpty { result[index] = text }
            }
            finish(.translated(result))
        } catch {
            finish(.failed)
        }
    }
}

@available(macOS 15.0, *)
private struct TranslationHost: View {
    @ObservedObject var engine: TranslationEngine

    var body: some View {
        Color.clear
            .frame(width: 1, height: 1)
            .translationTask(engine.configuration) { session in
                await engine.perform(session)
            }
    }
}

/// The Translation part of the Lyrics settings page.
@available(macOS 15.0, *)
struct TranslationSettings: View {
    @ObservedObject var store: PreferencesStore
    @ObservedObject var controller: LyricsController
    @State private var download: TranslationSession.Configuration?

    var body: some View {
        CollapsibleSection(
            tr("Translation"),
            footnote: tr("Translated by Apple's Translation on this Mac, so the lyrics stay on it. Works best when the song's language is clear from its lyrics.")
        ) {
            ToggleRow(
                title: tr("Translate lyrics"),
                detail: tr("Show a translated line under each lyric."),
                isOn: $store.prefs.translateLyrics
            )
            if store.prefs.translateLyrics {
                Row(tr("Translate into")) {
                    MenuPicker(
                        selection: $store.prefs.translationTarget,
                        options: [(value: "", title: tr("Same as the interface"))] + LyricTranslation.targets.map { (value: $0.code, title: $0.name) },
                        width: 200
                    )
                }
                ToggleRow(
                    title: tr("Show in the floating window"),
                    detail: tr("Full-screen lyrics have their own switch."),
                    isOn: $store.prefs.translationInOverlay
                )
                Row(tr("Status"), detail: statusText) {
                    if case .needsDownload(let source, let target) = controller.translationState {
                        Button(tr("Download…")) { askToDownload(source: source, target: target) }
                        .buttonStyle(PillButtonStyle())
                    }
                }
            }
        }
        .translationTask(download) { session in
            // macOS shows its own download sheet over this window.
            try? await session.prepareTranslation()
            await MainActor.run { controller.translator?.refresh() }
        }
    }

    private func askToDownload(source: String, target: String) {
        let from = Locale.Language(identifier: source)
        let to = Locale.Language(identifier: target)
        if var existing = download, existing.source == from, existing.target == to {
            // The same pair again, after the sheet was closed: run the task once more.
            existing.invalidate()
            download = existing
        } else {
            download = TranslationSession.Configuration(source: from, target: to)
        }
    }

    private var statusText: String {
        switch controller.translationState {
        case .off, .notAvailable, .idle: return tr("Waiting for a song with lyrics.")
        case .working: return tr("Translating…")
        case .ready: return tr("Translated.")
        case .sameLanguage: return tr("These lyrics are already in that language.")
        case .unknownLanguage: return tr("Couldn't tell which language these lyrics are in.")
        case .needsDownload: return tr("This language pair needs a one-time download.")
        case .unsupportedPair: return tr("Apple's Translation can't do this language pair.")
        case .failed: return tr("Translation didn't work for this song.")
        }
    }
}

#endif
