import Foundation
import Darwin

public enum TapoEncryptionType: String, Codable, Sendable {
    case aes = "AES"
    case klap = "KLAP"
    case tpap = "TPAP"
    case xor = "XOR"
}

public struct TapoDiscoveredDevice: Hashable, Sendable {
    public var host: String
    public var discoveryPort: Int
    public var deviceType: String
    public var deviceModel: String?
    public var deviceID: String?
    public var mac: String?
    public var encryptionType: TapoEncryptionType?
    public var loginVersion: Int
    public var supportsHTTPS: Bool
    public var httpPort: Int
    public var decryptedData: JSONValue?
    public var tpap: TapoTPAPInfo?

    public init(host: String, discoveryPort: Int, deviceType: String, deviceModel: String? = nil, deviceID: String? = nil, mac: String? = nil, encryptionType: TapoEncryptionType? = nil, loginVersion: Int = 1, supportsHTTPS: Bool = false, httpPort: Int = 80, decryptedData: JSONValue? = nil, tpap: TapoTPAPInfo? = nil) {
        self.host = host
        self.discoveryPort = discoveryPort
        self.deviceType = deviceType
        self.deviceModel = deviceModel
        self.deviceID = deviceID
        self.mac = mac
        self.encryptionType = encryptionType
        self.loginVersion = loginVersion
        self.supportsHTTPS = supportsHTTPS
        self.httpPort = httpPort
        self.decryptedData = decryptedData
        self.tpap = tpap
    }
}

public enum TapoDiscoveryError: Error, Sendable, CustomStringConvertible {
    case socket(String)
    case invalidResponse(String)
    case unsupported(String)

    public var description: String {
        switch self {
        case .socket(let message): return "Discovery socket error: \(message)"
        case .invalidResponse(let message): return "Invalid discovery response: \(message)"
        case .unsupported(let message): return "Unsupported discovery result: \(message)"
        }
    }
}

public struct TapoDiscoveryService: Sendable {
    public var target: String
    public var timeout: TimeInterval
    public var packetCount: Int

    public init(target: String = "255.255.255.255", timeout: TimeInterval = 5, packetCount: Int = 3) {
        self.target = target
        self.timeout = timeout
        self.packetCount = packetCount
    }

    public func discover() async throws -> [TapoDiscoveredDevice] {
        #if canImport(Security)
        let keyPair = try TapoRSAKeyPair.generate(bits: 2048)
        let publicKey = try keyPair.publicKeyWrappedPEM()
        let target = self.target
        let timeout = self.timeout
        let packetCount = self.packetCount
        return try await Task.detached(priority: .utility) {
            try Self.discoverBlocking(target: target, timeout: timeout, packetCount: packetCount, publicKeyPEM: publicKey, keyPair: keyPair)
        }.value
        #else
        throw TapoDiscoveryError.unsupported("Tapo discovery requires Security.framework for RSA OAEP")
        #endif
    }

    private static func discoverBlocking(target: String, timeout: TimeInterval, packetCount: Int, publicKeyPEM: String, keyPair: TapoRSAKeyPair) throws -> [TapoDiscoveredDevice] {
        let fd = socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP)
        guard fd >= 0 else {
            throw TapoDiscoveryError.socket(String(cString: strerror(errno)))
        }
        defer { close(fd) }

        var yes: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_BROADCAST, &yes, socklen_t(MemoryLayout<Int32>.size))
        setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &yes, socklen_t(MemoryLayout<Int32>.size))

        var bindAddress = sockaddr_in()
        bindAddress.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        bindAddress.sin_family = sa_family_t(AF_INET)
        bindAddress.sin_port = in_port_t(0).bigEndian
        bindAddress.sin_addr = in_addr(s_addr: INADDR_ANY)
        let bindResult = withUnsafePointer(to: &bindAddress) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { address in
                bind(fd, address, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard bindResult == 0 else {
            throw TapoDiscoveryError.socket(String(cString: strerror(errno)))
        }

        let xorPayload = Data(#"{"system":{"get_sysinfo":{}}}"#.utf8)
        let xorQuery = TapoXorEncryption.encrypt(xorPayload, includeLengthPrefix: false)
        let aesQuery = try TapoDiscoveryQuery.aesQuery(publicKeyPEM: publicKeyPEM, secret: UInt32.random(in: UInt32.min...UInt32.max))

        var discovered: [String: TapoDiscoveredDevice] = [:]
        let passes = target == "255.255.255.255" ? 2 : 1
        let totalPackets = max(packetCount, 1) * passes
        let deadline = Date().addingTimeInterval(timeout * Double(passes))
        let interval = timeout / Double(max(packetCount, 1))
        var packetsSent = 0
        var nextSend = Date.distantPast

        while Date() < deadline {
            let now = Date()
            if packetsSent < totalPackets && now >= nextSend {
                send(xorQuery, to: target, port: 9999, fd: fd)
                send(aesQuery, to: target, port: 20002, fd: fd)
                send(aesQuery, to: target, port: 20004, fd: fd)
                packetsSent += 1
                nextSend = now.addingTimeInterval(interval)
            }

            let waitUntil = packetsSent < totalPackets ? min(nextSend, deadline) : deadline
            let waitMilliseconds = max(0, Int(waitUntil.timeIntervalSinceNow * 1000))
            var pollDescriptor = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
            let pollResult = poll(&pollDescriptor, 1, Int32(min(waitMilliseconds, 1000)))
            guard pollResult >= 0 else {
                throw TapoDiscoveryError.socket(String(cString: strerror(errno)))
            }
            if pollResult > 0, (pollDescriptor.revents & Int16(POLLIN)) != 0 {
                if let response = receive(fd: fd), let parsed = try? parseResponse(response.data, host: response.host, port: response.port, keyPair: keyPair) {
                    if discovered[parsed.host] == nil || (discovered[parsed.host]?.encryptionType == .xor && parsed.encryptionType != .xor) {
                        discovered[parsed.host] = parsed
                    }
                }
            }
        }
        return discovered.values.sorted { $0.host < $1.host }
    }

    private static func send(_ data: Data, to target: String, port: UInt16, fd: Int32) {
        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = port.bigEndian
        address.sin_addr = in_addr(s_addr: inet_addr(target))
        data.withUnsafeBytes { buffer in
            guard let baseAddress = buffer.baseAddress else { return }
            withUnsafePointer(to: &address) { pointer in
                pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { socketAddress in
                    _ = sendto(fd, baseAddress, data.count, 0, socketAddress, socklen_t(MemoryLayout<sockaddr_in>.size))
                }
            }
        }
    }

    private static func receive(fd: Int32) -> (data: Data, host: String, port: Int)? {
        var buffer = [UInt8](repeating: 0, count: 4096)
        let bufferCapacity = buffer.count
        var address = sockaddr_in()
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        let count = buffer.withUnsafeMutableBytes { bufferPointer in
            withUnsafeMutablePointer(to: &address) { pointer in
                pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { socketAddress in
                    recvfrom(fd, bufferPointer.baseAddress, bufferCapacity, 0, socketAddress, &length)
                }
            }
        }
        guard count > 0 else { return nil }
        var hostBuffer = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
        var sourceAddress = address.sin_addr
        inet_ntop(AF_INET, &sourceAddress, &hostBuffer, socklen_t(INET_ADDRSTRLEN))
        let hostBytes = hostBuffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }
        let host = String(decoding: hostBytes, as: UTF8.self)
        let port = Int(UInt16(bigEndian: address.sin_port))
        return (Data(buffer.prefix(count)), host, port)
    }

    static func parseResponse(_ data: Data, host: String, port: Int, keyPair: TapoRSAKeyPair) throws -> TapoDiscoveredDevice {
        if port == 9999 {
            let plaintext = TapoXorEncryption.decrypt(data)
            guard let json = try? JSONValue.decode(data: plaintext) else {
                throw TapoDiscoveryError.invalidResponse("Legacy response is not valid JSON")
            }
            let system = json["system"]?["get_sysinfo"]
            let deviceType = system?["type"]?.stringValue ?? system?["mic_type"]?.stringValue ?? "unknown"
            return TapoDiscoveredDevice(
                host: host,
                discoveryPort: port,
                deviceType: deviceType,
                deviceModel: system?["model"]?.stringValue,
                deviceID: system?["deviceId"]?.stringValue ?? system?["device_id"]?.stringValue,
                mac: system?["mac"]?.stringValue,
                encryptionType: .xor,
                loginVersion: 1,
                supportsHTTPS: deviceType == "IOT.IPCAMERA",
                httpPort: deviceType == "IOT.IPCAMERA" ? 443 : 80
            )
        }

        guard port == 20002 || port == 20004 else {
            throw TapoDiscoveryError.invalidResponse("Unexpected discovery port \(port)")
        }
        guard data.count > 16 else {
            throw TapoDiscoveryError.invalidResponse("Discovery datagram too short")
        }
        let json = try JSONValue.decode(data: data.dropFirst(16))
        guard let result = json["result"] else {
            throw TapoDiscoveryError.invalidResponse("Discovery response missing result")
        }
        let deviceType = result["device_type"]?.stringValue ?? "unknown"
        let scheme = result["mgt_encrypt_schm"]
        var encryptionTypeString = scheme?["encrypt_type"]?.stringValue
        if encryptionTypeString?.isEmpty != false {
            encryptionTypeString = result["encrypt_info"]?["sym_schm"]?.stringValue
        }
        var loginVersion = scheme?["lv"]?.intValue ?? 0
        if loginVersion == 0, let encryptTypes = result["encrypt_type"]?.arrayValue {
            loginVersion = encryptTypes.compactMap { $0.stringValue.flatMap(Int.init) }.max() ?? 0
        }
        let supportsHTTPS = scheme?["is_support_https"]?.boolValue ?? false
        if (encryptionTypeString?.isEmpty ?? true), supportsHTTPS, loginVersion == 3 {
            encryptionTypeString = TapoEncryptionType.aes.rawValue
        }
        let encryptionType = encryptionTypeString.flatMap(TapoEncryptionType.init(rawValue:))

        var decryptedData: JSONValue?
        if result["encrypt_info"]?["sym_schm"]?.stringValue == "AES",
           let encryptedKeyString = result["encrypt_info"]?["key"]?.stringValue,
           let encryptedDataString = result["encrypt_info"]?["data"]?.stringValue,
           let encryptedKey = Data(base64Encoded: encryptedKeyString),
           let keyAndIV = try? keyPair.decryptOAEPSHA1(encryptedKey),
           keyAndIV.count >= 32,
           let decrypted = try? TapoCrypto.aesCBCDecrypt(Data(base64Encoded: encryptedDataString) ?? Data(), key: keyAndIV.prefix(16), iv: keyAndIV.dropFirst(16).prefix(16)) {
            decryptedData = try? JSONValue.decode(data: decrypted)
        }

        return TapoDiscoveredDevice(
            host: result["ip"]?.stringValue ?? host,
            discoveryPort: port,
            deviceType: deviceType,
            deviceModel: result["device_model"]?.stringValue,
            deviceID: result["device_id"]?.stringValue,
            mac: result["mac"]?.stringValue,
            encryptionType: encryptionType,
            loginVersion: max(loginVersion, 1),
            supportsHTTPS: supportsHTTPS,
            httpPort: scheme?["http_port"]?.intValue ?? 80,
            decryptedData: decryptedData,
            tpap: TapoTPAPInfo(announcement: result["tpap"])
        )
    }
}
