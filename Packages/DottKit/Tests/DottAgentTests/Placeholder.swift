import Testing
import DottMCP

struct SocketPathTests {
    @Test func resolution() {
        #expect(DottMCP.socketPath(environment: [:], home: "/Users/a") == "/Users/a/Library/Application Support/Dott/agent.sock")
        #expect(DottMCP.socketPath(environment: ["DOTT_SUPPORT_DIR": "/tmp/x/"], home: "/Users/a") == "/tmp/x/agent.sock")
        #expect(DottMCP.socketPath(environment: ["DOTT_AGENT_SOCKET": "~/s.sock", "DOTT_SUPPORT_DIR": "/tmp/x"], home: "/Users/a") == "/Users/a/s.sock")
        #expect(DottMCP.socketPath(environment: ["DOTT_AGENT_SOCKET": ""], home: "/Users/a").hasSuffix("Dott/agent.sock"))
        #expect(DottMCP.negotiate("2024-11-05") == "2024-11-05")
        #expect(DottMCP.negotiate("1999") == DottMCP.protocolVersions[0])
    }
}
