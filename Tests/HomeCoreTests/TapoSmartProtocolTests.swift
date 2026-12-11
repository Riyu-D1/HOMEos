import Foundation
import Testing
@testable import HomeCore

actor ScriptedTapoTransport: TapoTransport {
    let host = "fixture"
    private let handler: @Sendable (String) async throws -> JSONValue
    private(set) var plaintexts: [String] = []
    private(set) var resetCount = 0

    init(handler: @escaping @Sendable (String) async throws -> JSONValue) {
        self.handler = handler
    }

    func send(_ plaintext: String) async throws -> JSONValue {
        plaintexts.append(plaintext)
        return try await handler(plaintext)
    }

    func reset() async {
        resetCount += 1
    }
}

struct TapoSmartProtocolTests {
    @Test func multipleRequestsAreBatchedInGroupsOfFive() async throws {
        let transport = ScriptedTapoTransport { plaintext in
            let request = try JSONValue.decode(string: plaintext)
            guard request["method"]?.stringValue == "multipleRequest" else {
                throw TapoTransportError.invalidResponse("Expected multipleRequest")
            }
            let children = request["params"]?["requests"]?.arrayValue ?? []
            let responses: [JSONValue] = children.compactMap { child in
                guard let method = child["method"]?.stringValue else { return nil }
                return .object([
                    "method": .string(method),
                    "error_code": .number(0),
                    "result": .object(["methodEcho": .string(method)])
                ])
            }
            return .object([
                "error_code": .number(0),
                "result": .object(["responses": .array(responses)])
            ])
        }
        let smartProtocol = TapoSmartProtocol(transport: transport)
        let methods = (1...7).map { "method\($0)" }
        let requests = Dictionary(uniqueKeysWithValues: methods.map { ($0, JSONValue.null) })
        let responses = try await smartProtocol.query(requests)

        #expect(responses.count == 7)
        #expect(responses["method1"]??["methodEcho"]?.stringValue == "method1")
        let plaintexts = await transport.plaintexts
        #expect(plaintexts.count == 2)
        let first = try JSONValue.decode(string: plaintexts[0])
        let second = try JSONValue.decode(string: plaintexts[1])
        #expect(first["params"]?["requests"]?.arrayValue?.count == 5)
        #expect(second["params"]?["requests"]?.arrayValue?.count == 2)
    }

    @Test func singleRequestUsesUnbatchedSmartEnvelope() async throws {
        let transport = ScriptedTapoTransport { plaintext in
            let request = try JSONValue.decode(string: plaintext)
            #expect(request["method"]?.stringValue == "get_device_info")
            #expect(request["terminal_uuid"]?.stringValue != nil)
            #expect(request["request_time_milis"]?.intValue != nil)
            return .object([
                "error_code": .number(0),
                "result": .object(["device_on": .bool(true)])
            ])
        }
        let smartProtocol = TapoSmartProtocol(transport: transport)
        let result = try await smartProtocol.query(method: "get_device_info")
        #expect(result?["device_on"]?.boolValue == true)
    }

    @Test func authenticationDeviceErrorIsMappedWithoutRetry() async throws {
        let transport = ScriptedTapoTransport { _ in
            .object(["error_code": .number(-1501)])
        }
        let smartProtocol = TapoSmartProtocol(transport: transport)
        do {
            _ = try await smartProtocol.query(method: "get_device_info")
            Issue.record("Expected authentication error")
        } catch TapoTransportError.authentication(let code, _) {
            #expect(code == -1501)
        } catch {
            Issue.record("Unexpected error: \(error)")
        }
        #expect(await transport.plaintexts.count == 1)
        #expect(await transport.resetCount == 1)
    }

    @Test func nonRetryableDeviceErrorIsNotRetried() async throws {
        let transport = ScriptedTapoTransport { _ in
            .object(["error_code": .number(-1003)])
        }
        let smartProtocol = TapoSmartProtocol(transport: transport)
        do {
            _ = try await smartProtocol.query(method: "get_device_info")
            Issue.record("Expected device error")
        } catch TapoTransportError.deviceError(let code, _) {
            #expect(code == -1003)
        } catch {
            Issue.record("Unexpected error: \(error)")
        }
        #expect(await transport.plaintexts.count == 1)
    }

    @Test func childQueryUsesControlChildEnvelopeAndUnwrapsResponseData() async throws {
        let transport = ScriptedTapoTransport { plaintext in
            let request = try JSONValue.decode(string: plaintext)
            #expect(request["method"]?.stringValue == "control_child")
            #expect(request["params"]?["device_id"]?.stringValue == "child-device-id")
            let requestData = try #require(request["params"]?["requestData"])
            #expect(requestData["method"]?.stringValue == "set_device_info")
            #expect(requestData["params"]?["device_on"]?.boolValue == false)
            return .object([
                "error_code": .number(0),
                "result": .object([
                    "responseData": .object(["error_code": .number(0)])
                ])
            ])
        }
        let smartProtocol = TapoSmartProtocol(transport: transport)
        let result = try await smartProtocol.queryChild(
            deviceID: "child-device-id",
            method: "set_device_info",
            params: .object(["device_on": .bool(false)])
        )
        #expect(result == nil)
    }
    @Test func singleListResponseFetchesRemainingPages() async throws {
        let transport = ScriptedTapoTransport { plaintext in
            let request = try JSONValue.decode(string: plaintext)
            #expect(request["method"]?.stringValue == "get_child_device_list")
            let startIndex = request["params"]?["start_index"]?.intValue ?? 0
            return .object([
                "error_code": .number(0),
                "result": .object([
                    "child_device_list": .array([.object(["device_id": .string("child-\(startIndex + 1)")])]),
                    "start_index": .number(Double(startIndex)),
                    "sum": .number(3)
                ])
            ])
        }
        let smartProtocol = TapoSmartProtocol(transport: transport)
        let result = try await smartProtocol.query(method: "get_child_device_list")

        let ids = result?["child_device_list"]?.arrayValue?.compactMap { $0["device_id"]?.stringValue }
        #expect(ids == ["child-1", "child-2", "child-3"])
        let plaintexts = await transport.plaintexts
        #expect(plaintexts.count == 3)
        let second = try JSONValue.decode(string: plaintexts[1])
        let third = try JSONValue.decode(string: plaintexts[2])
        #expect(second["params"]?["start_index"]?.intValue == 1)
        #expect(third["params"]?["start_index"]?.intValue == 2)
    }

    @Test func batchedListResponseFetchesRemainingPagesIndividually() async throws {
        let transport = ScriptedTapoTransport { plaintext in
            let request = try JSONValue.decode(string: plaintext)
            if request["method"]?.stringValue == "multipleRequest" {
                return .object([
                    "error_code": .number(0),
                    "result": .object(["responses": .array([
                        .object(["method": .string("get_device_info"), "error_code": .number(0), "result": .object(["device_on": .bool(true)])]),
                        .object(["method": .string("get_child_device_list"), "error_code": .number(0), "result": .object([
                            "child_device_list": .array([.object(["device_id": .string("child-1")])]),
                            "start_index": .number(0),
                            "sum": .number(2)
                        ])])
                    ])])
                ])
            }
            #expect(request["method"]?.stringValue == "get_child_device_list")
            #expect(request["params"]?["start_index"]?.intValue == 1)
            return .object([
                "error_code": .number(0),
                "result": .object([
                    "child_device_list": .array([.object(["device_id": .string("child-2")])]),
                    "start_index": .number(1),
                    "sum": .number(2)
                ])
            ])
        }
        let smartProtocol = TapoSmartProtocol(transport: transport)
        let responses = try await smartProtocol.query([
            "get_device_info": .null,
            "get_child_device_list": .null
        ])

        #expect(responses["get_device_info"]??["device_on"]?.boolValue == true)
        let ids = responses["get_child_device_list"]??["child_device_list"]?.arrayValue?.compactMap { $0["device_id"]?.stringValue }
        #expect(ids == ["child-1", "child-2"])
        #expect(await transport.plaintexts.count == 2)
    }

    @Test func emptyListPageStopsPaginationWithoutLooping() async throws {
        let transport = ScriptedTapoTransport { plaintext in
            let request = try JSONValue.decode(string: plaintext)
            let startIndex = request["params"]?["start_index"]?.intValue ?? 0
            let entries: [JSONValue] = startIndex == 0 ? [.object(["device_id": .string("child-1")])] : []
            return .object([
                "error_code": .number(0),
                "result": .object([
                    "child_device_list": .array(entries),
                    "start_index": .number(Double(startIndex)),
                    "sum": .number(2)
                ])
            ])
        }
        let smartProtocol = TapoSmartProtocol(transport: transport)
        let result = try await smartProtocol.query(method: "get_child_device_list")

        #expect(result?["child_device_list"]?.arrayValue?.count == 1)
        #expect(await transport.plaintexts.count == 2)
    }
}
