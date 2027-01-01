import Foundation

actor TapoSmartProtocol {
    private let transport: any TapoTransport
    private let terminalUUID: String
    private let querySemaphore = AsyncSemaphore(value: 1)
    private var batchSize = 5

    init(transport: any TapoTransport) {
        self.transport = transport
        let uuid = UUID()
        let uuidBytes = withUnsafeBytes(of: uuid.uuid) { Data($0) }
        terminalUUID = TapoCrypto.md5(uuidBytes).base64EncodedString()
    }


    func reset() async {
        await transport.reset()
    }

    func query(method: String, params: JSONValue? = nil) async throws -> JSONValue? {
        let responses = try await query([method: params ?? .null])
        return responses[method] ?? nil
    }

    func query(_ requests: [String: JSONValue]) async throws -> [String: JSONValue?] {
        await querySemaphore.wait()
        do {
            let result = try await performQueryWithRetries(requests)
            await querySemaphore.signal()
            return result
        } catch {
            await querySemaphore.signal()
            throw error
        }
    }

    func queryChild(deviceID: String, method: String, params: JSONValue? = nil) async throws -> JSONValue? {
        let responses = try await queryChild(deviceID: deviceID, requests: [method: params ?? .null])
        return responses[method] ?? nil
    }

    func queryChild(deviceID: String, requests: [String: JSONValue]) async throws -> [String: JSONValue?] {
        let method: String
        let params: JSONValue
        if requests.count == 1, let singleMethod = requests.keys.first {
            method = singleMethod
            params = requests[singleMethod] ?? .null
        } else {
            method = "multipleRequest"
            let requestObjects: [JSONValue] = requests.keys.sorted().map { childMethod in
                var object: [String: JSONValue] = ["method": .string(childMethod)]
                if let childParams = requests[childMethod], childParams != .null {
                    object["params"] = childParams
                }
                return .object(object)
            }
            params = .object(["requests": .array(requestObjects)])
        }

        let response = try await query([
            "control_child": .object([
                "device_id": .string(deviceID),
                "requestData": .object([
                    "method": .string(method),
                    "params": params
                ])
            ])
        ])
        guard let controlResult = response["control_child"] ?? nil else {
            throw TapoTransportError.invalidResponse("control_child response did not return control_child")
        }
        guard let responseData = controlResult["responseData"] else {
            throw TapoTransportError.invalidResponse("control_child response did not return responseData")
        }
        try TapoTransportErrorMapper.validateResponse(responseData, context: "control_child")

        guard let result = responseData["result"] else {
            return [method: nil]
        }
        guard method == "multipleRequest" else {
            return [method: result]
        }
        guard let childResponses = result["responses"]?.arrayValue else {
            throw TapoTransportError.invalidResponse("control_child multipleRequest response did not contain responses")
        }
        var output: [String: JSONValue?] = [:]
        for item in childResponses {
            guard let childMethod = item["method"]?.stringValue else { continue }
            if let errorCode = item["error_code"]?.intValue, errorCode != TapoSmartErrorCode.success {
                output[childMethod] = nil
            } else {
                output[childMethod] = item["result"]
            }
        }
        return output
    }

    private func performQueryWithRetries(_ requests: [String: JSONValue], retryCount: Int = 3) async throws -> [String: JSONValue?] {
        // Add operations are not idempotent: if the response is lost the device
        // may already have created the rule, so replaying could duplicate it.
        // Callers must re-read rules to reconcile an ambiguous failure instead.
        let nonIdempotent = requests.keys.contains { $0.hasPrefix("add_") }
        var attempt = 0
        while true {
            do {
                return try await execute(requests)
            } catch TapoTransportError.authentication(let code, let message) {
                await transport.reset()
                throw TapoTransportError.authentication(code: code, message: message)
            } catch TapoTransportError.retryable(let message) {
                await transport.reset()
                guard !nonIdempotent, attempt < retryCount else { throw TapoTransportError.retryable(message) }
                attempt += 1
                try await Task.sleep(nanoseconds: 1_000_000_000)
            } catch TapoTransportError.timeout(let message) {
                await transport.reset()
                guard !nonIdempotent, attempt < retryCount else { throw TapoTransportError.timeout(message) }
                attempt += 1
                try await Task.sleep(nanoseconds: 1_000_000_000)
            } catch TapoTransportError.deviceError(let code, let message) {
                await transport.reset()
                throw TapoTransportError.deviceError(code: code, message: message)
            } catch TapoTransportError.invalidResponse(let message) {
                await transport.reset()
                throw TapoTransportError.invalidResponse(message)
            } catch TapoTransportError.unsupported(let message) {
                await transport.reset()
                throw TapoTransportError.unsupported(message)
            } catch TapoTransportError.transport(let message) {
                await transport.reset()
                guard !nonIdempotent, attempt < retryCount else { throw TapoTransportError.transport(message) }
                attempt += 1
            }
        }
    }

    private func execute(_ requests: [String: JSONValue]) async throws -> [String: JSONValue?] {
        if requests.count == 1, let method = requests.keys.first {
            return try await executeSingle(method: method, params: requests[method])
        }
        return try await executeMultiple(requests)
    }

    private func executeSingle(method: String, params: JSONValue?, iterateListPages: Bool = true) async throws -> [String: JSONValue?] {
        let request = smartRequest(method: method, params: params)
        let response = try await transport.send(request)
        try TapoTransportErrorMapper.validateResponse(response, context: method)
        var result = response["result"]
        if iterateListPages {
            result = try await expandingListPages(result, method: method)
        }
        return [method: result]
    }

    private func expandingListPages(_ result: JSONValue?, method: String) async throws -> JSONValue? {
        guard var object = result?.objectValue,
              object["start_index"]?.intValue != nil,
              let totalCount = object["sum"]?.intValue,
              let listKey = object.first(where: { $0.value.arrayValue != nil })?.key,
              var list = object[listKey]?.arrayValue else {
            return result
        }

        while list.count < totalCount {
            let pageResponses = try await executeSingle(
                method: method,
                params: .object(["start_index": .number(Double(list.count))]),
                iterateListPages: false
            )
            guard let pageObject = pageResponses[method]??.objectValue,
                  let nextPage = pageObject[listKey]?.arrayValue else {
                throw TapoTransportError.invalidResponse("Paginated \(method) response did not contain \(listKey)")
            }
            if nextPage.isEmpty { break }
            list.append(contentsOf: nextPage)
            object[listKey] = .array(list)
        }
        return .object(object)
    }

    private func executeMultiple(_ requests: [String: JSONValue]) async throws -> [String: JSONValue?] {
        var result: [String: JSONValue?] = [:]
        let forceSingle: Set<String> = ["connectAp", "getConnectStatus", "scanApList"]
        let batchable = requests.filter { !forceSingle.contains($0.key) }
        let methods = batchable.keys.sorted()
        var missing = Set(requests.keys)

        if batchSize == 1 {
            for method in missing.sorted() {
                let single = try await executeSingle(method: method, params: requests[method])
                result[method] = single[method] ?? nil
            }
            return result
        }

        for start in stride(from: 0, to: methods.count, by: batchSize) {
            let batchMethods = Array(methods[start..<min(start + batchSize, methods.count)])
            let requestObjects: [JSONValue] = batchMethods.map { method in
                var object: [String: JSONValue] = ["method": .string(method)]
                if let params = batchable[method], params != .null {
                    object["params"] = params
                }
                return .object(object)
            }
            guard !requestObjects.isEmpty else { break }
            let payload = JSONValue.object([
                "method": .string("multipleRequest"),
                "request_time_milis": .number((Date().timeIntervalSince1970 * 1000).rounded()),
                "terminal_uuid": .string(terminalUUID),
                "params": .object(["requests": .array(requestObjects)])
            ])
            let response: JSONValue
            do {
                response = try await transport.send(try payload.encodedString())
            } catch TapoTransportError.timeout(let message) where batchSize != 1 {
                batchSize = 1
                throw TapoTransportError.retryable("Batching disabled after batched request timeout: \(message)")
            }
            do {
                try TapoTransportErrorMapper.validateResponse(response, context: "multipleRequest")
            } catch TapoTransportError.deviceError(let code, let message) where (code == TapoSmartErrorCode.jsonDecodeFail || code == TapoSmartErrorCode.internalUnknown) && batchSize != 1 {
                batchSize = 1
                throw TapoTransportError.retryable("Batching disabled after device error: \(message)")
            }
            guard let responses = response["result"]?["responses"]?.arrayValue else {
                throw TapoTransportError.invalidResponse("multipleRequest response did not contain responses")
            }
            for item in responses {
                guard let method = item["method"]?.stringValue else { continue }
                missing.remove(method)
                if let errorCode = item["error_code"]?.intValue, errorCode != TapoSmartErrorCode.success {
                    if requests.count == 1, let error = TapoTransportErrorMapper.error(for: errorCode, context: method) {
                        throw error
                    }
                    result[method] = nil
                } else {
                    result[method] = try await expandingListPages(item["result"], method: method)
                }
            }
        }

        for method in missing.sorted() {
            let single = try await executeSingle(method: method, params: requests[method])
            result[method] = single[method] ?? nil
        }
        return result
    }

    private func smartRequest(method: String, params: JSONValue?) -> String {
        var object: [String: JSONValue] = [
            "method": .string(method),
            "request_time_milis": .number((Date().timeIntervalSince1970 * 1000).rounded()),
            "terminal_uuid": .string(terminalUUID)
        ]
        if let params, params != .null {
            object["params"] = params
        }
        return (try? JSONValue.object(object).encodedString()) ?? "{}"
    }
}
