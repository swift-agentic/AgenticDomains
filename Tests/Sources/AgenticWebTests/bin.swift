import AgenticWeb
import Foundation
import Testing

// Security scan 2026-12-12, F6: the private-network guard checked only the host
// string. plans/code/agentic/issues/security/2026-12-12-web-fetch-ssrf-host-string.md

private enum AgenticWebTestingFailure: Error {
    case failed
}

@main
struct AgenticWebTestingMain {
    static func main() async throws {
        let reporter = PlainTextTestReporter(
            output: ClosureTestTextOutput { text in
                FileHandle.standardOutput.write(Data(text.utf8))
            }
        )
        let result = await TestRunner.run(
            AgenticWebTestSuite.suite,
            sink: reporter
        )
        if result.isFailure {
            throw AgenticWebTestingFailure.failed
        }
    }
}

enum AgenticWebTestSuite {
    static let policy = WebAccessPolicy.default

    static let suite = TestSuite(
        "agentic-web",
        title: "AgenticWeb"
    ) {
        Test("every spelling of a private address is refused") {
            for url in [
                "https://localhost/",
                "https://localhost./",
                "https://api.localhost/",
                "https://127.0.0.1/",
                "https://127.1/",
                "https://2130706433/",
                "https://0x7f.0.0.1/",
                "https://0177.0.0.1/",
                "https://10.0.0.5/",
                "https://100.64.1.1/",
                "https://172.20.0.1/",
                "https://192.168.1.1./",
                "https://169.254.169.254/",
                "https://0.0.0.0/",
                "https://[::1]/",
                "https://[::ffff:127.0.0.1]/",
                "https://[::ffff:7f00:1]/",
                "https://[fc00::1]/",
                "https://[fd12:3456::1]/",
                "https://[fe80::1]/",
                "https://[64:ff9b::a00:1]/",
                "https://[2002:c0a8:101::1]/",
                "https://printer.local/",
            ] {
                try Expect.false(
                    policy.allows(urlString: url),
                    "refused: \(url)"
                )
            }
        }

        Test("public addresses and names pass the string check") {
            for url in [
                "https://example.com/",
                "https://example.com./",
                "https://93.184.216.34/",
                "https://[2606:2800:220:1:248:1893:25c8:1946]/",
            ] {
                try Expect.true(
                    policy.allows(urlString: url),
                    "allowed: \(url)"
                )
            }
        }

        Test("a name that resolves to a private address is refused") {
            let resolver: (String) throws -> [WebNetworkAddress] = { host in
                switch host {
                case "jenkins.corp.internal":
                    return [WebNetworkAddress(literal: "10.1.2.3")!]
                case "mixed.example":
                    return [WebNetworkAddress(literal: "93.184.216.34")!, WebNetworkAddress(literal: "127.0.0.1")!]
                case "rebind.example":
                    return [WebNetworkAddress(literal: "::ffff:192.168.0.1")!]
                default:
                    return [WebNetworkAddress(literal: "93.184.216.34")!]
                }
            }

            for host in ["jenkins.corp.internal", "mixed.example", "rebind.example"] {
                var refused = false
                do {
                    try policy.requirePublicAddresses(of: host, resolve: resolver)
                } catch WebToolError.privateNetworkHost {
                    refused = true
                }
                try Expect.true(refused, "refused after resolving: \(host)")
            }

            try policy.requirePublicAddresses(of: "example.com", resolve: resolver)
        }

        Test("the connected address is checked too") {
            try Expect.false(policy.allowsConnected(address: "127.0.0.1"), "loopback peer")
            try Expect.false(policy.allowsConnected(address: "fd00::1"), "unique-local peer")
            try Expect.true(policy.allowsConnected(address: "93.184.216.34"), "public peer")

            var open = WebAccessPolicy.default
            open.allowPrivateNetworks = true
            try Expect.true(open.allowsConnected(address: "127.0.0.1"), "allowPrivateNetworks")
            try Expect.true(open.allows(urlString: "https://127.1/"), "allowPrivateNetworks keeps literals")
        }
    }
}
