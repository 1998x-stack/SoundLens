import Foundation

#if GATEWAY_CHECK
enum Failure: Error { case expectedFailure }
func refused(_ expected: GatewayError, _ run: @Sendable () async throws -> Void) async throws {
    do {
        try await run()
        throw Failure.expectedFailure
    } catch let error as GatewayError where error == expected {}
}

@main enum Exercise {
    nonisolated static func local(_ base: String, _ path: String) -> Provider {
        Provider(mode: .local, endpoint: base + path, model: "fixture")
    }

    static func main() async throws {
        let gateway = PrivacyGateway()
        let base = CommandLine.arguments[1]
        let secret = local(base, "/credential-" + CommandLine.arguments[2])
        switch CommandLine.arguments[3] {
        case "save":
            let key = UUID().uuidString
            _ = try await gateway.configure(secret, key: key)
            guard try Credentials.load(secret.endpoint) == key else { throw Failure.expectedFailure }
            return
        case "load":
            _ = try await gateway.configure(secret)
            guard try Credentials.load(secret.endpoint) != nil,
                  try Credentials.load(secret.endpoint + "-other") == nil else { throw Failure.expectedFailure }
            try await refused(.rejected(307)) { try await gateway.test() }
            return
        case "clean":
            try await gateway.forgetKey(for: secret)
            guard try Credentials.load(secret.endpoint) == nil else { throw Failure.expectedFailure }
            return
        default: break
        }
        try await exercise(gateway, base)
    }

    nonisolated static func exercise(_ gateway: PrivacyGateway, _ base: String) async throws {
        try await refused(.disabled) { try await gateway.test() }
        for address in ["http://localhost", "http://127.0.0.1.evil.invalid", "http://127.1",
                        "http://127.0.0.1@evil.invalid", base + "/?key=value", base + "/%2E",
                        base + "/#fragment", "file:///private", "http://2130706433"] {
            try await refused(.endpoint) {
                _ = try await gateway.configure(Provider(mode: .local, endpoint: address, model: "x"))
            }
        }
        _ = try Provider.deepSeek.checkedURL()
        let current = try await gateway.configure(local(base, "/ok"))
        try await gateway.test()
        let privateInput = Input(id: "A", session: "only", thought: true, text: "private-canary")
        let otherInput = Input(id: "A", session: "other", thought: false, text: "other-canary")
        let unit = Input(id: "A", session: "only", thought: false, text: "authorized")
        for input in [privateInput, otherInput] {
            let token = try await gateway.grant(generation: current, session: "only", ids: ["A"], thoughts: false)
            try await refused(.permission) {
                _ = try await gateway.analyze(grant: token, inputs: [input], instruction: "Summarize")
            }
        }
        for input in [unit, privateInput] {
            let token = try await gateway.grant(generation: current, session: "only", ids: ["A"], thoughts: input.thought)
            _ = try await gateway.analyze(grant: token, inputs: [input], instruction: "Summarize")
            try await refused(.permission) {
                _ = try await gateway.analyze(grant: token, inputs: [input], instruction: "Summarize")
            }
        }
        let revoked = try await gateway.grant(generation: current, session: "only", ids: ["A"], thoughts: true)
        await gateway.disable()
        try await refused(.permission) {
            _ = try await gateway.analyze(grant: revoked, inputs: [privateInput], instruction: "Summarize")
        }
        for (path, error) in [("/auth", GatewayError.rejected(401)), ("/redirect", .rejected(307)),
                              ("/bad", .invalidResponse), ("/large", .limit)] {
            _ = try await gateway.configure(local(base, path))
            try await refused(error) { try await gateway.test() }
        }
        _ = try await gateway.configure(local(base, "/retry"))
        try await gateway.test()
        _ = try await gateway.configure(local(base, "/cancel"))
        let request = Task { try await gateway.test() }
        try await Task.sleep(for: .milliseconds(250))
        await gateway.disable()
        try await refused(.permission) { try await request.value }
    }
}
#else
import Testing
@testable import Intelligence

@Test func strictEndpoints() throws {
    for endpoint in ["http://example.org", "file:///tmp", "http://localhost", "http://127.0.0.1@evil.invalid"] {
        #expect(throws: GatewayError.endpoint) {
            try Provider(mode: .local, endpoint: endpoint, model: "x").checkedURL()
        }
    }
    #expect(try Provider.deepSeek.checkedURL().scheme == "https")
    #expect(try Provider(mode: .local, endpoint: "http://[::1]/chat", model: "x").checkedURL().absoluteString == "http://[::1]/chat")
}

@Test func deniedBeforeTransport() async throws {
    let gateway = PrivacyGateway()
    await #expect(throws: GatewayError.disabled) { try await gateway.test() }
    let provider = Provider(mode: .local, endpoint: "http://127.0.0.1/chat", model: "x")
    let generation = try await gateway.configure(provider)
    let grant = try await gateway.grant(generation: generation, session: "s", ids: ["a"], thoughts: false)
    let thought = Input(id: "a", session: "s", thought: true, text: "private")
    await #expect(throws: GatewayError.permission) {
        try await gateway.analyze(grant: grant, inputs: [thought], instruction: "test")
    }
    await gateway.disable()
    _ = try await gateway.configure(provider)
    await #expect(throws: GatewayError.permission) {
        try await gateway.grant(generation: generation, session: "s", ids: ["a"], thoughts: true)
    }
}
#endif
