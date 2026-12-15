import Foundation
#if canImport(Network)
import Network
#endif

public enum RingFCMEndpoints {
    public static let gcmCheckinURL = "https://android.clients.google.com/checkin"
    public static let gcmRegisterURL = "https://android.clients.google.com/c2dm/register3"
    public static let fcmInstallationsURL = "https://firebaseinstallations.googleapis.com/v1/"
    public static let fcmRegistrationsURL = "https://fcmregistrations.googleapis.com/v1/"
    public static let mcsHost = "mtalk.google.com"
    public static let mcsPort = 5228
}

public struct AndroidCheckinCredentials: Sendable, Equatable {
    public var androidID: UInt64
    public var securityToken: UInt64

    public init(androidID: UInt64, securityToken: UInt64) {
        self.androidID = androidID
        self.securityToken = securityToken
    }
}

/// The two reference clients intentionally do not emit identical checkin
/// bytes. Keep both shapes explicit so the spike does not accidentally present
/// a hybrid as upstream evidence.
public enum AndroidCheckinReferenceShape: Sendable, Equatable {
    /// `@eneris/push-receiver` 4.4.0: PLATFORM_MAC, explicit empty/default
    /// optional fields, Europe/Prague time zone and fragment 0.
    case enerisPushReceiverJavaScript
    /// `firebase-messaging` 0.4.x: PLATFORM_LINUX and only the smaller set of
    /// fields assigned by `_get_checkin_payload`.
    case firebaseMessagingPython
}

/// `@eneris/push-receiver` prefixes the Chrome version in the MCS login id;
/// `firebase-messaging` uses the bare version.
public enum MCSLoginIDStyle: Sendable {
    case chromePrefixedVersion
    case bareVersion
}

public struct FCMDataMessage: Sendable, Equatable {
    public var appData: [String: String]
    public var persistentID: String?
    public var rawData: Data?

    public init(appData: [String: String], persistentID: String?, rawData: Data?) {
        self.appData = appData
        self.persistentID = persistentID
        self.rawData = rawData
    }
}

public enum MCSMessageTag: UInt8, Sendable {
    case heartbeatPing = 0
    case heartbeatAck = 1
    case loginRequest = 2
    case loginResponse = 3
    case close = 4
    case iqStanza = 7
    case dataMessageStanza = 8
    case streamErrorStanza = 10
}

/// Encoders/decoders for the subset of Google's MCS protocol exercised by
/// `@eneris/push-receiver` and `firebase-messaging`. The schemas are proto2,
/// but these messages use only varints, fixed64, strings, bytes and nested
/// length-delimited messages.
public enum FCMMCSWire {
    public static let mcsVersion: UInt8 = 41

    /// AndroidCheckinRequest for a Chrome-browser-style checkin. The caller
    /// must choose which reverse-engineered reference payload shape to mirror;
    /// this is compile/test evidence only and does not contact Google.
    public static func encodeAndroidCheckinRequest(
        chromeVersion: String,
        shape: AndroidCheckinReferenceShape,
        existingCredentials: AndroidCheckinCredentials? = nil
    ) -> Data {
        var chromeBuild = ProtoWriter()
        switch shape {
        case .enerisPushReceiverJavaScript:
            chromeBuild.writeVarintField(1, 2) // PLATFORM_MAC
        case .firebaseMessagingPython:
            chromeBuild.writeVarintField(1, 3) // PLATFORM_LINUX
        }
        chromeBuild.writeStringField(2, chromeVersion)
        chromeBuild.writeVarintField(3, 1) // CHANNEL_STABLE

        var checkin = ProtoWriter()
        if shape == .enerisPushReceiverJavaScript {
            checkin.writeVarintField(2, 0) // last_checkin_msec
            checkin.writeStringField(6, "") // cell_operator
            checkin.writeStringField(7, "") // sim_operator
            checkin.writeStringField(8, "") // roaming
            checkin.writeVarintField(9, 0) // user_number
        }
        checkin.writeVarintField(12, 3) // DEVICE_CHROME_BROWSER
        checkin.writeMessageField(13, chromeBuild)

        var request = ProtoWriter()
        if let existingCredentials {
            request.writeVarintField(2, existingCredentials.androidID)
        }
        if shape == .enerisPushReceiverJavaScript {
            request.writeStringField(3, "") // digest
        }
        request.writeMessageField(4, checkin)
        if shape == .enerisPushReceiverJavaScript {
            request.writeStringField(5, "") // desired_build
            request.writeStringField(6, "") // locale
            request.writeVarintField(7, 0) // logging_id
            request.writeStringField(8, "") // market_checkin
            request.writeStringField(12, "Europe/Prague") // reference default time zone
        }
        if let existingCredentials {
            request.writeFixed64Field(13, existingCredentials.securityToken)
        }
        request.writeVarintField(14, 3) // checkin protocol version
        if shape == .enerisPushReceiverJavaScript {
            request.writeVarintField(20, 0) // fragment
            request.writeStringField(21, "") // user_name
        }
        request.writeVarintField(22, 0) // user serial number
        return request.data
    }

    public static func decodeAndroidCheckinResponse(_ data: Data) throws -> AndroidCheckinCredentials {
        let fields = try ProtoReader.parse(data)
        guard let androidID = fields.firstFixed64(7),
              let securityToken = fields.firstFixed64(8) else {
            throw RingPushSpikeError.missingRequiredProtobufField
        }
        return AndroidCheckinCredentials(androidID: androidID, securityToken: securityToken)
    }

    public static func encodeLoginRequest(
        credentials: AndroidCheckinCredentials,
        chromeVersion: String,
        loginIDStyle: MCSLoginIDStyle,
        heartbeatIntervalMilliseconds: Int,
        receivedPersistentIDs: [String] = []
    ) -> Data {
        var heartbeatStat = ProtoWriter()
        heartbeatStat.writeStringField(1, "")
        heartbeatStat.writeBoolField(2, true)
        heartbeatStat.writeVarintField(3, UInt64(heartbeatIntervalMilliseconds))

        var setting = ProtoWriter()
        setting.writeStringField(1, "new_vc")
        setting.writeStringField(2, "1")

        var login = ProtoWriter()
        let loginID = switch loginIDStyle {
        case .chromePrefixedVersion:
            "chrome-\(chromeVersion)"
        case .bareVersion:
            chromeVersion
        }
        login.writeStringField(1, loginID)
        login.writeStringField(2, "mcs.android.com")
        let androidIDString = String(credentials.androidID)
        login.writeStringField(3, androidIDString)
        login.writeStringField(4, androidIDString)
        login.writeStringField(5, String(credentials.securityToken))
        login.writeStringField(6, "android-" + String(credentials.androidID, radix: 16))
        login.writeMessageField(8, setting)
        for persistentID in receivedPersistentIDs {
            login.writeStringField(10, persistentID)
        }
        // Field numbers come from the proto2 LoginRequest schema:
        // adaptive_heartbeat=12, heartbeat_stat=13, use_rmq2=14,
        // auth_service=16 and network_type=17. Both reference clients set
        // adaptiveHeartbeat/adaptive_heartbeat explicitly false and the schema
        // says use_rmq2 "Must be true".
        login.writeBoolField(12, false)
        login.writeMessageField(13, heartbeatStat)
        login.writeBoolField(14, true)
        login.writeVarintField(16, 2) // ANDROID_ID auth service
        login.writeVarintField(17, 1) // network type used by upstream clients
        return login.data
    }

    public static func frame(
        tag: MCSMessageTag,
        payload: Data,
        includeVersion: Bool
    ) -> Data {
        var frame = Data()
        if includeVersion {
            frame.append(mcsVersion)
        }
        frame.append(tag.rawValue)
        var length = ProtoWriter()
        length.writeRawVarint(UInt64(payload.count))
        frame.append(length.data)
        frame.append(payload)
        return frame
    }

    public static func decodeFramedPayloadMetadata(
        _ frame: Data,
        includesVersion: Bool
    ) throws -> (tag: UInt8, payloadLength: Int, payloadStartIndex: Data.Index) {
        var index = frame.startIndex
        if includesVersion {
            guard index < frame.endIndex else {
                throw RingPushSpikeError.truncatedProtobufMessage
            }
            index = frame.index(after: index)
        }
        guard index < frame.endIndex else {
            throw RingPushSpikeError.truncatedProtobufMessage
        }
        let tag = frame[index]
        index = frame.index(after: index)
        let length = try ProtoReader.varintLengthPrefixedPayloadLength(frame, startingAt: index)
        return (tag, length.length, length.nextIndex)
    }

    public static func decodeDataMessageStanza(_ data: Data) throws -> FCMDataMessage {
        let fields = try ProtoReader.parse(data)
        var appData: [String: String] = [:]
        for nested in fields.values(for: 7) {
            guard case let .lengthDelimited(appDataBytes) = nested,
                  let keyValue = try? ProtoReader.parse(appDataBytes),
                  let key = keyValue.firstString(1),
                  let value = keyValue.firstString(2) else {
                continue
            }
            appData[key] = value
        }
        return FCMDataMessage(
            appData: appData,
            persistentID: fields.firstString(9),
            rawData: fields.firstLengthDelimited(21)
        )
    }

    public static func encodeDataMessageStanzaForTesting(
        appData: [String: String],
        persistentID: String,
        rawData: Data
    ) -> Data {
        var message = ProtoWriter()
        for key in appData.keys.sorted() {
            var nested = ProtoWriter()
            nested.writeStringField(1, key)
            nested.writeStringField(2, appData[key] ?? "")
            message.writeMessageField(7, nested)
        }
        message.writeStringField(9, persistentID)
        message.writeLengthDelimitedField(21, rawData)
        return message.data
    }

    #if canImport(Network)
    /// Compile-level proof that iOS can open the TLS/TCP shape required by MCS.
    /// The returned connection is intentionally not started by the spike.
    public static func makeUnstartedMCSConnection() throws -> NWConnection {
        guard let port = NWEndpoint.Port(rawValue: UInt16(RingFCMEndpoints.mcsPort)) else {
            throw RingPushSpikeError.invalidNetworkPort
        }
        return NWConnection(
            host: NWEndpoint.Host(RingFCMEndpoints.mcsHost),
            port: port,
            using: .tls
        )
    }
    #endif
}
