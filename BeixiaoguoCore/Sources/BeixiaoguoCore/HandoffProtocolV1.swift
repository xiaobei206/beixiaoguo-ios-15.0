import Foundation

struct HandoffPlayRequestV1 {
    let transferID: String
    let targetDeviceID: String
    let seriesID: String
    let seriesTitle: String
    let episode: Int
    let positionMs: Int64
    let senderName: String
    let senderDeviceID: String
    let senderDeviceType: String
    let senderPlatform: String
}

struct HandoffDeviceInfoV1 {
    let accepted: Bool
    let deviceID: String
    let displayName: String
    let manufacturer: String
    let model: String
    let shortCode: String
    let deviceType: String
    let platform: String
    let appName: String
    let appVersion: String
    let capabilities: [String]
}

struct HandoffPlayAckV1 {
    let transferID: String
    let accepted: Bool
    let state: String
    let message: String
    let deviceID: String
    let displayName: String
    let deviceType: String
    let seriesID: String
    let seriesTitle: String
    let episode: Int
    let positionMs: Int64
}

/// Wire-level contract shared by Android, iOS, the N1 bridge and compatible TV receivers.
enum HandoffProtocolV1 {
    static let version = 1
    static let maxRequestBytes = 8 * 1024
    static let maxPositionMs: Int64 = 7 * 24 * 60 * 60 * 1000

    static func clampPositionSeconds(_ positionSeconds: Double, durationSeconds: Double) -> Double {
        guard positionSeconds.isFinite, positionSeconds > 0 else { return 0 }
        let maximum = Double(maxPositionMs) / 1000.0
        let safePosition = min(positionSeconds, maximum)
        guard durationSeconds.isFinite, durationSeconds > 0 else { return safePosition }
        if durationSeconds > 2.0, safePosition >= durationSeconds - 1.5 {
            return max(0, durationSeconds - 2.0)
        }
        if durationSeconds <= 2.0, safePosition >= durationSeconds {
            return max(0, durationSeconds - 0.1)
        }
        return safePosition
    }

    static func sanitizeTransferID(_ value: String) -> String {
        let filtered = String(value.unicodeScalars.filter { !CharacterSet.controlCharacters.contains($0) })
        return String(filtered.trimmingCharacters(in: .whitespacesAndNewlines).prefix(80))
    }

    static func parseDeviceInfoRequest(_ data: Data) -> String? {
        guard data.count <= maxRequestBytes,
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              object["protocol"] as? Int == version,
              object["type"] as? String == "device_info",
              let transferID = object["transferId"] as? String,
              isValidTransferID(transferID) else { return nil }
        return transferID
    }

    static func parsePlayRequest(_ data: Data, expectedDeviceID: String) -> HandoffPlayRequestV1? {
        guard data.count <= maxRequestBytes, !expectedDeviceID.isEmpty,
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              object["protocol"] as? Int == version,
              object["type"] as? String == "play",
              let transferID = object["transferId"] as? String, isValidTransferID(transferID),
              let targetDeviceID = object["targetDeviceId"] as? String, targetDeviceID == expectedDeviceID,
              let seriesID = object["seriesId"] as? String, !seriesID.isEmpty, seriesID.count <= 256,
              !seriesID.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }),
              let episode = object["episode"] as? Int, (1...100_000).contains(episode),
              let positionNumber = object["positionMs"] as? NSNumber else { return nil }
        let rawPosition = positionNumber.doubleValue
        guard rawPosition.isFinite, rawPosition.rounded(.towardZero) == rawPosition,
              rawPosition >= 0, rawPosition <= Double(maxPositionMs) else { return nil }
        return HandoffPlayRequestV1(
            transferID: transferID,
            targetDeviceID: targetDeviceID,
            seriesID: seriesID,
            seriesTitle: clean(object["seriesTitle"] as? String ?? "", limit: 120),
            episode: episode,
            positionMs: positionNumber.int64Value,
            senderName: clean(object["senderName"] as? String ?? "", limit: 80),
            senderDeviceID: clean(object["senderDeviceId"] as? String ?? "", limit: 96),
            senderDeviceType: normalizedDeviceType(object["senderDeviceType"] as? String ?? "phone"),
            senderPlatform: clean(object["senderPlatform"] as? String ?? "", limit: 24).lowercased()
        )
    }

    static func parseDeviceInfoAck(
        _ object: [String: Any],
        expectedTransferID: String,
        fallbackDeviceType: String = "phone"
    ) -> HandoffDeviceInfoV1? {
        guard object["protocol"] as? Int == version,
              object["type"] as? String == "device_info_ack",
              object["transferId"] as? String == expectedTransferID,
              let deviceID = object["deviceId"] as? String, !deviceID.isEmpty else { return nil }
        let rawType = (object["deviceType"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let effectiveType = rawType.isEmpty ? fallbackDeviceType : rawType
        return HandoffDeviceInfoV1(
            accepted: object["accepted"] as? Bool ?? true,
            deviceID: clean(deviceID, limit: 96),
            displayName: clean(object["displayName"] as? String ?? "", limit: 80),
            manufacturer: clean(object["manufacturer"] as? String ?? "", limit: 60),
            model: clean(object["model"] as? String ?? "", limit: 80),
            shortCode: clean(object["shortCode"] as? String ?? "", limit: 12),
            deviceType: normalizedDeviceType(effectiveType),
            platform: clean(object["platform"] as? String ?? "", limit: 24).lowercased(),
            appName: clean(object["appName"] as? String ?? "", limit: 60),
            appVersion: clean(object["appVersion"] as? String ?? "", limit: 32),
            capabilities: (object["capabilities"] as? [String] ?? []).prefix(16).map { clean($0, limit: 32) }
        )
    }

    static func parsePlayAck(
        _ object: [String: Any],
        expectedTransferID: String,
        expectedDeviceID: String?,
        requireDeviceIdentity: Bool = false
    ) -> HandoffPlayAckV1? {
        guard object["protocol"] as? Int == version,
              (object["type"] as? String).map({ $0.isEmpty || $0 == "play_ack" }) ?? true,
              object["transferId"] as? String == expectedTransferID else { return nil }
        let responderID = clean(object["deviceId"] as? String ?? "", limit: 96)
        if requireDeviceIdentity && responderID.isEmpty { return nil }
        if let expectedDeviceID, !expectedDeviceID.isEmpty,
           requireDeviceIdentity && responderID != expectedDeviceID { return nil }
        if let expectedDeviceID, !expectedDeviceID.isEmpty,
           !responderID.isEmpty, responderID != expectedDeviceID { return nil }
        let state = clean(object["state"] as? String ?? "", limit: 32).lowercased()
        var accepted = object["accepted"] as? Bool ?? false
        // An older v1 peer may omit state; if it supplies a state, only "playing" is a success.
        if accepted && !state.isEmpty && state != "playing" { accepted = false }
        let position = max(0, min(maxPositionMs, (object["positionMs"] as? NSNumber)?.int64Value ?? 0))
        return HandoffPlayAckV1(
            transferID: expectedTransferID,
            accepted: accepted,
            state: state.isEmpty ? (accepted ? "playing" : "rejected") : state,
            message: clean(object["message"] as? String ?? "", limit: 240),
            deviceID: responderID,
            displayName: clean(object["displayName"] as? String ?? "", limit: 80),
            deviceType: normalizedDeviceType(object["deviceType"] as? String ?? "phone"),
            seriesID: clean(object["seriesId"] as? String ?? "", limit: 256),
            seriesTitle: clean(object["seriesTitle"] as? String ?? "", limit: 120),
            episode: max(0, min(100_000, (object["episode"] as? NSNumber)?.intValue ?? 0)),
            positionMs: position
        )
    }

    static func encodeDeviceInfoAck(
        transferID: String,
        deviceID: String,
        shortCode: String,
        displayName: String,
        manufacturer: String,
        model: String,
        deviceType: String,
        appVersion: String
    ) -> Data? {
        encodeLine([
            "protocol": version,
            "type": "device_info_ack",
            "transferId": sanitizeTransferID(transferID),
            "accepted": true,
            "deviceId": deviceID,
            "displayName": displayName,
            "manufacturer": manufacturer,
            "model": model,
            "shortCode": shortCode,
            "deviceType": normalizedDeviceType(deviceType),
            "platform": "ios",
            "appName": "贝小果",
            "appVersion": appVersion,
            "capabilities": ["device_info", "play_ack_v2"]
        ])
    }

    static func encodePlayAck(
        transferID: String,
        accepted: Bool,
        state: String,
        message: String,
        deviceID: String,
        displayName: String,
        deviceType: String,
        request: HandoffPlayRequestV1?,
        resolvedSeriesTitle: String? = nil
    ) -> Data? {
        var object: [String: Any] = [
            "protocol": version,
            "type": "play_ack",
            "transferId": sanitizeTransferID(transferID),
            "accepted": accepted,
            "state": state,
            "message": clean(message, limit: 240),
            "deviceId": deviceID,
            "displayName": displayName,
            "deviceType": normalizedDeviceType(deviceType),
            "platform": "ios",
            "appName": "贝小果"
        ]
        if let request {
            object["seriesId"] = request.seriesID
            let resolvedTitle = clean(
                (resolvedSeriesTitle?.isEmpty == false ? resolvedSeriesTitle : nil) ?? request.seriesTitle,
                limit: 120
            )
            if !resolvedTitle.isEmpty { object["seriesTitle"] = resolvedTitle }
            object["episode"] = request.episode
            object["positionMs"] = request.positionMs
        }
        return encodeLine(object)
    }

    static func encodeLine(_ object: [String: Any]) -> Data? {
        guard JSONSerialization.isValidJSONObject(object),
              let body = try? JSONSerialization.data(withJSONObject: object),
              body.count <= maxRequestBytes else { return nil }
        var line = body
        line.append(0x0A)
        return line
    }

    private static func isValidTransferID(_ value: String) -> Bool {
        !value.isEmpty && value.count <= 80 &&
        !value.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) })
    }

    private static func normalizedDeviceType(_ value: String) -> String {
        switch value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "tv": return "tv"
        case "tablet", "ipad": return "tablet"
        default: return "phone"
        }
    }

    private static func clean(_ value: String, limit: Int) -> String {
        value.replacingOccurrences(of: "\r", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .prefix(limit).description
    }
}
