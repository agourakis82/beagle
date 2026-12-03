import Foundation
import Testing
@testable import BeagleCore

/// The P0 `/pty/<agent>` gateway is dead (Rust, source lost). The live transport is the Loom
/// broker: ONE multiplexed socket, JSON frames, lane chosen by `subscribe` rather than by path.
@Suite
struct FleetEndpointTests {
    @Test func loomURLIsASingleMultiplexedSocket() {
        let ep = FleetEndpoint(host: "sounio-cockpit.tail21cbc4.ts.net")
        #expect(ep.loomURL()?.absoluteString == "ws://sounio-cockpit.tail21cbc4.ts.net/ws/loom")
    }

    @Test func terminalRosterIsDistinctFromActionableAllowlist() {
        #expect(FleetEndpoint.terminalAgents.count == 22)
        #expect(FleetEndpoint.terminalAgents.first == "claude-1")
        #expect(FleetEndpoint.terminalAgents.last == "repo")
        #expect(!FleetEndpoint.terminalAgents.contains("loom-1"),
                "lane do loomd não tem pty: não pode estar no roster de terminais")

        #expect(FleetEndpoint.actionableLanes.count ==
                FleetEndpoint.terminalAgents.count + FleetEndpoint.loomdLanes.count)
        for t in FleetEndpoint.terminalAgents {
            #expect(FleetEndpoint.isKnownAgent(t), "quem tem terminal também é acionável: \(t)")
        }
        let terminalSet = Set(FleetEndpoint.terminalAgents)
        for l in FleetEndpoint.loomdLanes {
            #expect(FleetEndpoint.isKnownAgent(l),
                    "sem allowlist a lane do loomd é descartada em silêncio nas ações: \(l)")
            if !terminalSet.contains(l) {
                #expect(!FleetEndpoint.hasTerminal(l), "lane de protocolo puro não tem pty: \(l)")
            }
        }
        #expect(!FleetEndpoint.hasTerminal("loom-1"))
        #expect(!FleetEndpoint.hasTerminal("codex-4"))
        #expect(FleetEndpoint.hasTerminal("claude-1"))

        let ep = FleetEndpoint(host: "h", scheme: "wss", token: "t")
        #expect(ep.laneKeyRequest(sid: "loom-1", key: .y) != nil)

        for ghost in ["minimax", "cursor", "grok", "kimi"] {
            #expect(!FleetEndpoint.isKnownAgent(ghost), "\(ghost) is not a real lane")
            #expect(!FleetEndpoint.hasTerminal(ghost))
        }
        for real in ["claude-3", "codex-2", "kimi-cli1", "grok-cli2", "repo"] {
            #expect(FleetEndpoint.isKnownAgent(real))
            #expect(FleetEndpoint.hasTerminal(real))
        }
    }

    @Test func tokenIsSentAsAHeaderNotAQueryParameter() {
        let withToken = FleetEndpoint(host: "h", scheme: "wss", token: "s3cr3t")
        let req = withToken.loomRequest()
        #expect(req?.value(forHTTPHeaderField: "x-cockpit-token") == "s3cr3t")
        #expect(!(req?.url?.absoluteString.contains("s3cr3t") ?? true),
                "a token in the URL leaks into logs")

        let ambient = FleetEndpoint(host: "h").loomRequest()?.value(forHTTPHeaderField: "x-cockpit-token")
        #expect(ambient != "", "an empty token must stay absent, not become an empty header")
        #expect(FleetEndpoint(host: "h").loomURL()?.absoluteString == "ws://h/ws/loom")
    }

    @Test func httpReadsUseHTTPSWhenTheSocketIsSecure() {
        #expect(FleetEndpoint(host: "h", scheme: "wss").workshopRequest()?.url?.scheme == "https")
        #expect(FleetEndpoint(host: "h", scheme: "ws").workshopRequest()?.url?.scheme == "http")
        #expect(FleetEndpoint(host: "h").coordRequest()?.url?.path == "/api/mobile/v1/coord")
        #expect(FleetEndpoint(host: "h").workshopRequest()?.url?.path == "/api/mobile/v1/oficina")
    }

    @Test func framesMatchTheBrokerProtocol() {
        #expect(FleetEndpoint.subscribeFrame(sid: "claude-1") ==
                #"{"sid":"claude-1","t":"subscribe"}"#)
        #expect(FleetEndpoint.resizeFrame(sid: "repo", cols: 120, rows: 40) ==
                #"{"cols":120,"rows":40,"sid":"repo","t":"resize"}"#)
        #expect(FleetEndpoint.listFrame() == #"{"t":"list"}"#)
    }

    @Test func keystrokesAreJSONEscapedSoTheyCannotCorruptTheFrame() {
        let frame = FleetEndpoint.inputFrame(sid: "claude-1", data: "echo \"hi\"\n")
        let obj = try? JSONSerialization.jsonObject(with: Data(frame.utf8)) as? [String: Any]
        #expect(obj?["data"] as? String == "echo \"hi\"\n")
        #expect(obj?["t"] as? String == "input")
    }

    // MARK: - Session: prompt and turns

    @Test func turnsRequestUsesQueryItemsWithoutPercentEncodingQuestionMark() {
        let ep = FleetEndpoint(host: "cockpit.exemplo", token: "t")
        let url = ep.laneTurnsRequest(sid: "loom-1", since: 42)?.url
        #expect(url?.path == "/api/mobile/v1/lanes/loom-1/turns",
                "o caminho não pode carregar a query")
        #expect(url?.query == "since=42", "a query tem que ser query")
        #expect(!(url?.absoluteString.contains("%3F") ?? true),
                "um `?` encodado no caminho é exatamente o 404 que apareceu na tela")
        #expect(url?.absoluteString ==
                "http://cockpit.exemplo/api/mobile/v1/lanes/loom-1/turns?since=42")
    }

    @Test func sessionRequestsSendTokenInHeaderNeverInURL() {
        let ep = FleetEndpoint(host: "cockpit.exemplo", token: "segredo-do-cockpit")
        for req in [ep.laneTurnsRequest(sid: "loom-1", since: 0),
                    ep.lanePromptRequest(sid: "loom-1", text: "oi")] {
            #expect(req?.value(forHTTPHeaderField: "x-cockpit-token") == "segredo-do-cockpit")
            #expect(!(req?.url?.absoluteString.contains("segredo") ?? true))
        }
    }

    @Test func promptTravelsInSerializedJSONBody() {
        let ep = FleetEndpoint(host: "cockpit.exemplo", token: "t")
        let poison = "oi\"; rm -rf /workspace; echo $(whoami)"
        let req = ep.lanePromptRequest(sid: "loom-1", text: poison)
        #expect(req?.httpMethod == "POST")
        #expect(!(req?.url?.absoluteString.contains("rm -rf") ?? true))
        let body = (try? JSONSerialization.jsonObject(with: req?.httpBody ?? Data())) as? [String: String]
        #expect(body?["text"] == poison, "o corpo é JSON serializado, com o texto intacto")
    }

    @Test func hostileLaneNameIsRejectedBeforeBuildingRequest() {
        let ep = FleetEndpoint(host: "cockpit.exemplo", token: "t")
        for invalid in ["", "../admin", "loom 1", "loom/1", String(repeating: "x", count: 65)] {
            #expect(ep.laneTurnsRequest(sid: invalid, since: 0) == nil, "aceitou sid ruim: \(invalid)")
            #expect(ep.lanePromptRequest(sid: invalid, text: "oi") == nil, "aceitou sid ruim: \(invalid)")
        }
        #expect(ep.laneTurnsRequest(sid: "loom-1", since: -1) == nil, "cursor negativo não é cursor")
    }
}
