import Foundation
import Intelligence
import Storage
import SwiftUI

@MainActor @Observable final class Assistant {
    private let gateway = PrivacyGateway()
    private let library: Library
    private let preferences: UserDefaults
    private var revision: UInt64 = 0
    private var generation: UInt64 = 0
    private var task: Task<Void, Never>?
    private var pending = false
    private var enabled: Provider?
    private(set) var automatic: String?
    private(set) var busy = false
    private(set) var result: (id: String, quote: String)?
    var status = "Disabled. No model requests."
    var draft = Provider.deepSeek
    var question = ""
    var thoughts = false
    var pressure = false
    var active: Bool { enabled != nil }
    var refresh: (() -> Void)?

    init(library: Library, preferences: UserDefaults = .standard) {
        self.preferences = preferences
        self.library = library
        if let data = preferences.data(forKey: "provider"),
           let provider = try? JSONDecoder().decode(Provider.self, from: data) {
            draft = provider
        }
        do { try library.revokeAnalysis() }
        catch { status = "Could not clear prior grants. AI remains disabled." }
    }

    func disable(forget: Bool = false) {
        revision &+= 1
        let expected = revision
        enabled = nil
        automatic = nil
        result = nil
        thoughts = false
        pending = false
        task?.cancel()
        busy = true
        status = "Cancelling…"
        task = Task { [draft] in
            await gateway.disable()
            do {
                try library.revokeAnalysis()
                if forget { try await gateway.forgetKey(for: draft) }
                guard revision == expected else { return }
                status = forget ? "Credential removed." : "Disabled. Previously sent text cannot be recalled."
            } catch { status = "Check Keychain and library access. AI is off." }
            if revision == expected { busy = false }
        }
    }

    func configure(key: String?) {
        guard !busy && enabled == nil && draft.mode != .disabled else { return }
        revision &+= 1
        let expected = revision, provider = draft
        busy = true
        task = Task {
            defer { if revision == expected { busy = false } }
            do {
                try library.revokeAnalysis()
                let stamp = try await gateway.configure(provider, key: key)
                guard revision == expected else { return }
                generation = stamp
                enabled = provider
                preferences.set(try JSONEncoder().encode(provider), forKey: "provider")
                status = "Enabled for this launch. Choose text before sending."
            } catch { if revision == expected { status = message(error) } }
        }
    }

    private func message(_ error: Error) -> String {
        (error as? GatewayError)?.errorDescription ?? "Analysis stopped. Check authorization and the local library."
    }

    func resultReset() { if !busy { result = nil } }

    func test() {
        guard enabled != nil, !busy, !pressure else { return }
        let expected = revision
        busy = true
        task = Task {
            do {
                try await gateway.test()
                if revision == expected { status = "Synthetic connection test succeeded." }
            } catch { if revision == expected { status = message(error) } }
            if revision == expected { busy = false }
        }
    }

    func follow(_ session: String) {
        guard active, !busy else { return }
        automatic = session
        changed(session)
    }

    func changed(_ session: String?) {
        guard let session, automatic == session, active else { return }
        pending = true
        if !busy && !pressure { analyze(session, id: nil) }
    }

    struct Review {
        let window: AnalysisWindow
        let provider: Provider
        fileprivate let authorization: UInt64
    }

    func review(_ session: String, segment: String, start: Int64, end: Int64) throws -> Review {
        guard let enabled, automatic == nil, !busy, !pressure else { throw GatewayError.permission }
        return Review(window: try library.analysisWindow(session: session, segment: segment, start: start, end: end),
                      provider: enabled, authorization: revision)
    }

    func confirm(_ review: Review, currentSession: String?) {
        guard review.authorization == revision, review.provider == enabled, !review.window.ids.isEmpty,
              currentSession == review.window.session, automatic == nil else { return }
        process(review.window.session, id: nil, window: review.window)
    }

    func analyze(_ session: String, id: String?) {
        process(session, id: id, window: nil)
    }

    private func process(_ session: String, id: String?, window: AnalysisWindow?) {
        guard let provider = enabled, !busy, !pressure else { return }
        busy = true
        pending = false
        let expected = revision, allow = window == nil && thoughts
        status = "Analyzing authorized text…"
        task = Task {
            // Keep each provider grant single-use and per source. Pair only
            // explicitly reviewed range results; never hold live deltas or
            // thoughts while waiting for an unrelated request.
            var staged: (job: AnalysisJob, refined: String?, items: [String])?
            do {
                var saved = 0
                var ids = try window?.ids ?? id.map { [$0] } ?? library.pendingAnalysis(session: session,
                    provider: provider.endpoint, model: provider.model, thoughts: allow)
                while let next = ids.first {
                    guard expected == revision else { throw CancellationError() }
                    if pressure {
                        if let staged { try library.cancelAnalysis(staged.job) }
                        pending = automatic != nil
                        status = pending ? "Waiting for resources." : "Analysis interrupted. Review any remaining sources."
                        busy = false
                        return
                    }
                    ids.removeFirst()
                    if let job = try library.beginAnalysis(session: session, id: next, provider: provider.endpoint,
                            model: provider.model, thoughts: allow, manual: id != nil) {
                        do {
                            let input = Input(id: next, session: session, thought: job.thought, text: job.text)
                            let token = try await gateway.grant(generation: generation, session: session, ids: [next], thoughts: allow)
                            guard expected == revision else { throw CancellationError() }
                            if let window { try library.validateWindow(window, job: job) }
                            try library.validateAnalysis(job)
                            let response = try await gateway.analyze(grant: token, inputs: [input], instruction: Grounded.instruction)
                            guard expected == revision else { throw CancellationError() }
                            let verified = try Grounded.parse(response, input: input)
                            if let prior = staged {
                                try library.commitAnalysisSet([prior, (job, verified.revision, verified.items)])
                                staged = nil
                                saved += 2
                                refresh?()
                            } else if window != nil && !ids.isEmpty {
                                staged = (job, verified.revision, verified.items)
                            } else {
                                try library.commitAnalysis(job, refined: verified.revision, items: verified.items)
                                saved += 1
                                refresh?()
                            }
                        } catch {
                            try library.cancelAnalysis(job)
                            throw error
                        }
                    }
                    if window == nil && id == nil && ids.isEmpty && automatic == session {
                        ids = try library.pendingAnalysis(session: session, provider: provider.endpoint,
                                                          model: provider.model, thoughts: allow)
                    }
                }
                if let last = staged {
                    try library.commitAnalysis(last.job, refined: last.refined, items: last.items)
                    staged = nil
                    saved += 1
                    refresh?()
                }
                if expected == revision {
                    if let window {
                        status = "Saved \(saved) of \(window.ids.count) sources. Earlier or unavailable jobs are skipped."
                    } else {
                        status = automatic == nil ? "Analysis saved." : "Following the authorized session."
                    }
                }
            } catch {
                var failure = error
                if let staged {
                    do { try library.cancelAnalysis(staged.job) }
                    catch { failure = error }
                }
                if expected == revision {
                    status = message(failure)
                    automatic = nil
                    pending = false
                }
            }
            if expected == revision {
                busy = false
                if pending { changed(automatic) }
            }
        }
    }

    func ask(_ session: String) {
        guard enabled != nil, !busy, !pressure, !question.isEmpty else { return }
        let expected = revision, allow = thoughts, query = question
        result = nil
        busy = true
        status = "Searching…"
        task = Task {
            defer { if revision == expected { busy = false } }
            do {
                let matches = try library.search(query, session: session, limit: 32)
                var remaining = 12_000
                var inputs = [Input]()
                for row in matches where inputs.count < 6 && row.session == session {
                    guard ["mic","external"].contains(row.kind) || (allow && row.kind == "thought" && row.source == row.id),
                          row.text.utf8.count <= remaining else { continue }
                    remaining -= row.text.utf8.count
                    inputs.append(Input(id: row.id, session: session, thought: row.kind == "thought", text: row.text))
                }
                guard !inputs.isEmpty else { status = "No matching source. Try a shorter keyword phrase."; return }
                let token = try await gateway.grant(generation: generation, session: session,
                                                    ids: Set(inputs.map(\.id)), thoughts: allow)
                guard expected == revision else { return }
                let raw = try await gateway.analyze(grant: token, inputs: inputs,
                                                    instruction: Grounded.question, question: query)
                guard expected == revision else { return }
                result = try Grounded.answer(raw, inputs: inputs)
                status = result == nil ? "No supported answer." : "Quoted from the selected session."
            } catch { if expected == revision { status = message(error) } }
        }
    }
}
