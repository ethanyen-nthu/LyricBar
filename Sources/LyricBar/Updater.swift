// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Ethanyen-nthu

import AppKit
import LyricBarCore

/// Replaces the app bundle on disk and starts it again. A small shell script does
/// the swap after this process has quit, because an app can't overwrite itself
/// while it is running.
enum AppReplacer {
    static let bundleID = "io.github.ethanyen-nthu.LyricBar"
    static let applicationsCopy = URL(fileURLWithPath: "/Applications/LyricBar.app")

    /// Where an update should be installed: the running app, unless it is running from a
    /// disk image or Gatekeeper's temporary location, in which case the Applications folder.
    static func installLocation() -> URL {
        let running = Bundle.main.bundleURL
        if running.path.contains("/AppTranslocation/") || running.path.hasPrefix("/Volumes/") {
            return applicationsCopy
        }
        return running
    }

    static var isRealBundle: Bool {
        Bundle.main.bundleURL.pathExtension == "app" && Bundle.main.bundleIdentifier == bundleID
    }

    static func version(ofAppAt url: URL) -> String? {
        Bundle(url: url)?.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
    }

    /// Quits any other copy of LyricBar that is running, so two menu bar icons don't stack up.
    static func quitOtherCopies() {
        let me = ProcessInfo.processInfo.processIdentifier
        for app in NSRunningApplication.runningApplications(withBundleIdentifier: bundleID) where app.processIdentifier != me {
            app.terminate()
        }
    }

    /// Starts the swap and returns; the caller should quit the app right after.
    static func replaceAndRelaunch(destination: URL, with source: URL, cleanup: URL?) throws {
        let parent = destination.deletingLastPathComponent().path
        guard FileManager.default.isWritableFile(atPath: parent) else {
            throw CocoaError(.fileWriteNoPermission, userInfo: [NSLocalizedDescriptionKey: String(format: tr("LyricBar can't write to %@."), "\(parent)")])
        }
        quitOtherCopies()

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        try? FileManager.default.removeItem(at: UpdateOutcome.stateFile)
        process.arguments = ["-c", AppSwap.script, "sh", String(ProcessInfo.processInfo.processIdentifier), source.path, destination.path, cleanup?.path ?? "",
                             UpdateOutcome.logFile.path, UpdateOutcome.stateFile.path]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
    }
}

/// What the swap script left behind, read when the app starts again: an update that could not replace the
/// app used to look like nothing had happened.
enum UpdateOutcome {
    static var logFile: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/LyricBar-update.log")
    }

    static var stateFile: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")
        return base.appendingPathComponent("LyricBar/update-result")
    }

    /// The last lines the script logged, for the diagnostics and the message.
    static func logTail(lines: Int = 8) -> String {
        guard let text = try? String(contentsOf: logFile, encoding: .utf8) else { return "" }
        return text.split(separator: "\n").suffix(lines).joined(separator: "\n")
    }

    /// True once, after an update that failed to replace the app. The note is for the log and the diagnostics.
    @MainActor
    static func takeFailure() -> Bool {
        guard let text = try? String(contentsOf: stateFile, encoding: .utf8) else { return false }
        try? FileManager.default.removeItem(at: stateFile)
        let result = text.trimmingCharacters(in: .whitespacesAndNewlines)
        EventLog.shared.note("update: the swap script said \(result)")
        let tail = logTail()
        if !tail.isEmpty { EventLog.shared.note("update log: " + tail.replacingOccurrences(of: "\n", with: " | ")) }
        return result == "failed"
    }

    @MainActor
    static func explainFailure() {
        let alert = NSAlert()
        alert.messageText = tr("LyricBar couldn't replace itself")
        alert.informativeText = tr("The new version was downloaded, but macOS wouldn't let this copy be swapped. You are still on the old version. Allow LyricBar under System Settings, Privacy & Security, App Management and try again, or update with Homebrew (brew upgrade --cask lyricbar), or download the new version from the releases page.")
        alert.addButton(withTitle: tr("Open App Management Settings"))
        alert.addButton(withTitle: tr("Open download page"))
        alert.addButton(withTitle: tr("Close"))
        NSApp.activate(ignoringOtherApps: true)
        switch alert.runModal() {
        case .alertFirstButtonReturn:
            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AppBundles") { NSWorkspace.shared.open(url) }
        case .alertSecondButtonReturn:
            if let url = URL(string: "https://github.com/ethanyen-nthu/LyricBar/releases/latest") { NSWorkspace.shared.open(url) }
        default:
            break
        }
    }
}

/// Checks GitHub for a newer release, downloads it, and swaps it in.
@MainActor
final class Updater: ObservableObject {
    static let shared = Updater()

    enum State: Equatable {
        case idle
        case checking
        case upToDate
        case available(version: String)
        case downloading
        case installing
        case failed(String)
    }

    @Published private(set) var state: State = .idle

    private var release: GitHubRelease?
    private let session = URLSession(configuration: .ephemeral)
    private static let latestURL = URL(string: "https://api.github.com/repos/ethanyen-nthu/LyricBar/releases/latest")!
    private static let lastCheckKey = "LyricBar.lastUpdateCheck"
    private static let promptedKey = "LyricBar.lastPromptedVersion"
    /// The version an update was started from, kept so the new copy can say it updated.
    static let updatedFromKey = "LyricBar.updatedFromVersion"

    private init() {}

    var currentVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev"
    }

    /// Development builds are labelled "dev" and never update themselves.
    var canUpdate: Bool { AppReplacer.isRealBundle && AppVersion(currentVersion) != nil }

    var availableVersion: String? {
        if case .available(let version) = state { return version }
        return nil
    }

    var releaseNotes: String? { release?.body }

    // MARK: Checking

    /// Looks for an update if it has been a few hours since the last look.
    func checkIfDue() async {
        guard canUpdate else { return }
        let last = UserDefaults.standard.double(forKey: Self.lastCheckKey)
        guard Date().timeIntervalSince1970 - last > 3 * 3600 else { return }
        await check(userInitiated: false)
    }

    func check(userInitiated: Bool) async {
        guard canUpdate else {
            if userInitiated { state = .failed(tr("Updates are only available in the released app.")) }
            return
        }
        switch state {
        case .checking, .downloading, .installing: return
        default: break
        }
        state = .checking

        var request = URLRequest(url: Self.latestURL)
        request.timeoutInterval = 15
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("LyricBar/\(currentVersion)", forHTTPHeaderField: "User-Agent")

        do {
            let (data, response) = try await session.data(for: request)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else {
                throw URLError(.badServerResponse)
            }
            let latest = try JSONDecoder().decode(GitHubRelease.self, from: data)
            UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: Self.lastCheckKey)
            if let newer = UpdateCheck.newer(than: currentVersion, release: latest), let version = newer.version {
                release = newer
                state = .available(version: version.description)
            } else {
                release = nil
                state = .upToDate
            }
        } catch {
            // A background check that fails (offline, rate limited) stays quiet.
            state = userInitiated ? .failed(tr("Couldn't reach GitHub. Check your connection and try again.")) : .idle
        }
    }

    /// True the first time a given new version is found, so the automatic prompt
    /// doesn't repeat itself every day for the same release.
    func shouldPromptForAvailableVersion() -> Bool {
        guard let version = availableVersion else { return false }
        if UserDefaults.standard.string(forKey: Self.promptedKey) == version { return false }
        UserDefaults.standard.set(version, forKey: Self.promptedKey)
        return true
    }

    // MARK: Installing

    func installUpdate() async {
        guard case .available(let version) = state, let asset = release?.zipAsset else { return }
        state = .downloading

        let work = FileManager.default.temporaryDirectory.appendingPathComponent("LyricBarUpdate-\(UUID().uuidString)", isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
            let (downloaded, response) = try await session.download(from: asset.downloadURL)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
            let zip = work.appendingPathComponent("update.zip")
            try FileManager.default.moveItem(at: downloaded, to: zip)

            // The download must match the fingerprint published with the release. A truncated
            // or damaged file is refused here, before anything is unpacked.
            if let expected = await expectedChecksum(for: asset, release: release) {
                let actual = try Checksum.sha256(ofFileAt: zip)
                guard actual == expected else {
                    EventLog.shared.note("update: checksum mismatch (expected \(expected.prefix(12))…, got \(actual.prefix(12))…)")
                    throw CocoaError(.fileReadCorruptFile, userInfo: [NSLocalizedDescriptionKey: tr("The download didn't match its checksum, so it wasn't installed. Try again, or download it from the releases page.")])
                }
                EventLog.shared.note("update: checksum matched")
            } else {
                EventLog.shared.note("update: this release has no checksum to compare against")
            }

            state = .installing
            let unpacked = work.appendingPathComponent("unpacked", isDirectory: true)
            try await Self.unzip(zip, to: unpacked)

            // Only install something that really is this app, at the version we were told about.
            let newApp = unpacked.appendingPathComponent("LyricBar.app")
            guard Bundle(url: newApp)?.bundleIdentifier == AppReplacer.bundleID,
                  AppReplacer.version(ofAppAt: newApp) == version
            else {
                throw CocoaError(.fileReadCorruptFile, userInfo: [NSLocalizedDescriptionKey: String(format: tr("The download wasn't the LyricBar %@ app."), "\(version)")])
            }

            // And that its code signature is whole and names this app, so a copy that was changed
            // after it was built, or a different app in its place, is not installed.
            try await Self.verifySignature(of: newApp)
            EventLog.shared.note("update: the new app's signature is intact")
            UserDefaults.standard.set(currentVersion, forKey: Self.updatedFromKey)

            try AppReplacer.replaceAndRelaunch(destination: AppReplacer.installLocation(), with: newApp, cleanup: work)
            NSApp.terminate(nil)
        } catch {
            try? FileManager.default.removeItem(at: work)
            state = .failed(error.localizedDescription)
        }
    }

    /// GitHub's digest for the zip if the release has one, otherwise the `.sha256` file
    /// beside it. Nil for older releases that have neither.
    private func expectedChecksum(for asset: GitHubRelease.Asset, release: GitHubRelease?) async -> String? {
        if let fromDigest = Checksum.parseDigest(asset.digest) { return fromDigest }
        guard let sumAsset = release?.checksumAsset,
              let (data, response) = try? await session.data(from: sumAsset.downloadURL),
              (response as? HTTPURLResponse)?.statusCode == 200,
              data.count < 4096,
              let text = String(data: data, encoding: .utf8)
        else { return nil }
        return Checksum.parseSumFile(text)
    }

    /// Refuses an app whose code signature is broken or does not name LyricBar. The same check a
    /// build runs on itself before it is zipped.
    static func verifySignature(of app: URL) async throws {
        let ok: Bool = await Task.detached { () -> Bool in
            func run(_ arguments: [String]) -> (status: Int32, text: String)? {
                let process = Process()
                process.executableURL = URL(fileURLWithPath: "/usr/bin/codesign")
                process.arguments = arguments
                let pipe = Pipe()
                process.standardError = pipe
                process.standardOutput = pipe
                do { try process.run() } catch { return nil }
                let data = pipe.fileHandleForReading.readDataToEndOfFile()
                process.waitUntilExit()
                return (process.terminationStatus, String(decoding: data, as: UTF8.self))
            }
            guard let verified = run(["--verify", "--deep", "--strict", app.path]), verified.status == 0 else { return false }
            guard let described = run(["--display", "--verbose=2", app.path]) else { return false }
            return described.text.contains("Identifier=\(AppReplacer.bundleID)")
        }.value
        guard ok else {
            throw CocoaError(.fileReadCorruptFile, userInfo: [NSLocalizedDescriptionKey: tr("The new version's signature didn't check out, so it wasn't installed.")])
        }
    }

    static func unzip(_ zip: URL, to folder: URL) async throws {
        try await Task.detached {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
            process.arguments = ["-x", "-k", zip.path, folder.path]
            try process.run()
            process.waitUntilExit()
            guard process.terminationStatus == 0 else {
                throw CocoaError(.fileReadCorruptFile, userInfo: [NSLocalizedDescriptionKey: tr("The update couldn't be unpacked.")])
            }
        }.value
    }
}

// MARK: - Replace an older copy when this one is opened from Downloads or a disk image

enum MoveToApplications {
    private static let skipKey = "LyricBar.skipMoveToApplications"

    /// If this copy of LyricBar isn't in an Applications folder, offers to put it
    /// there, replacing an older copy if one is installed. Returns true if it started
    /// moving, in which case the app is about to quit.
    @MainActor
    static func offerIfNeeded() -> Bool {
        guard AppReplacer.isRealBundle else { return false }
        let here = Bundle.main.bundleURL
        if here.path.contains("/Applications/") { return false }
        if UserDefaults.standard.bool(forKey: skipKey) { return false }

        let thisVersion = Updater.shared.currentVersion
        let existing = FileManager.default.fileExists(atPath: AppReplacer.applicationsCopy.path)
            ? (AppReplacer.version(ofAppAt: AppReplacer.applicationsCopy) ?? "an older version")
            : nil

        let alert = NSAlert()
        if let existing {
            alert.messageText = tr("Replace LyricBar in Applications?")
            alert.informativeText = String(format: tr("Version %@ is already in your Applications folder. Replace it with version %@ and relaunch?"), "\(existing)", "\(thisVersion)")
            alert.addButton(withTitle: tr("Replace and Relaunch"))
        } else {
            alert.messageText = tr("Move LyricBar to Applications?")
            alert.informativeText = tr("LyricBar can keep itself up to date once it lives in your Applications folder.")
            alert.addButton(withTitle: tr("Move and Relaunch"))
        }
        alert.addButton(withTitle: tr("Not Now"))
        alert.showsSuppressionButton = true
        alert.suppressionButton?.title = tr("Don't ask again")

        NSApp.activate(ignoringOtherApps: true)
        let response = alert.runModal()
        if alert.suppressionButton?.state == .on { UserDefaults.standard.set(true, forKey: skipKey) }
        guard response == .alertFirstButtonReturn else { return false }

        do {
            try AppReplacer.replaceAndRelaunch(destination: AppReplacer.applicationsCopy, with: here, cleanup: nil)
            NSApp.terminate(nil)
            return true
        } catch {
            let failure = NSAlert(error: error)
            failure.messageText = tr("Couldn't move LyricBar")
            failure.informativeText = String(format: tr("Drag LyricBar into your Applications folder yourself. (%@)"), error.localizedDescription)
            failure.runModal()
            return false
        }
    }
}
