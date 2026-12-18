import Foundation
import Darwin

/// Converts Apple hardware IDs and older peer model codes to readable relay names.
enum HandoffDeviceIdentity {
    private static let appleNames: [String: String] = [
        "iPhone12,1": "iPhone 11", "iPhone12,3": "iPhone 11 Pro",
        "iPhone12,5": "iPhone 11 Pro Max", "iPhone12,8": "iPhone SE (2nd generation)",
        "iPhone13,1": "iPhone 12 mini", "iPhone13,2": "iPhone 12",
        "iPhone13,3": "iPhone 12 Pro", "iPhone13,4": "iPhone 12 Pro Max",
        "iPhone14,2": "iPhone 13 Pro", "iPhone14,3": "iPhone 13 Pro Max",
        "iPhone14,4": "iPhone 13 mini", "iPhone14,5": "iPhone 13",
        "iPhone14,6": "iPhone SE (3rd generation)", "iPhone14,7": "iPhone 14",
        "iPhone14,8": "iPhone 14 Plus", "iPhone15,2": "iPhone 14 Pro",
        "iPhone15,3": "iPhone 14 Pro Max", "iPhone15,4": "iPhone 15",
        "iPhone15,5": "iPhone 15 Plus", "iPhone16,1": "iPhone 15 Pro",
        "iPhone16,2": "iPhone 15 Pro Max", "iPhone17,1": "iPhone 16 Pro",
        "iPhone17,2": "iPhone 16 Pro Max", "iPhone17,3": "iPhone 16",
        "iPhone17,4": "iPhone 16 Plus", "iPhone17,5": "iPhone 16e",
        "iPhone18,1": "iPhone 17 Pro", "iPhone18,2": "iPhone 17 Pro Max",
        "iPhone18,3": "iPhone 17", "iPhone18,4": "iPhone Air",
        "iPhone18,5": "iPhone 17e",
    ]
    private static let androidNames: [String: String] = [
        "22041211AC": "Redmi K50", "22011211C": "Redmi K50 Pro",
        "21121210C": "Redmi K50 Gaming", "22081212C": "Redmi K50 Ultra",
        "23013RK75C": "Redmi K60", "22127RK46C": "Redmi K60 Pro",
        "22122RK93C": "Redmi K60E", "23078RKD5C": "Redmi K60 Ultra",
        "23113RKC6C": "Redmi K70", "23117RK66C": "Redmi K70 Pro",
        "2311DRK48C": "Redmi K70E", "2407FRK8EC": "Redmi K70 Ultra",
        "24117RK2CC": "REDMI K80", "24122RKC7C": "REDMI K80 Pro",
        "24127RK2CC": "REDMI K80 Pro ALSC", "25060RK16C": "REDMI K80 Ultra",
        "2510DRK44C": "REDMI K90", "25102RKBEC": "REDMI K90 Pro Max",
        "25102RK69C": "REDMI K90 Pro Max ALSC", "2604FRK1EC": "REDMI K90 Max",
    ]

    static var currentModelName: String { modelName(for: hardwareIdentifier) }
    static var currentModelIdentifier: String { hardwareIdentifier }
    static var currentDeviceType: String { hardwareIdentifier.hasPrefix("iPad") ? "tablet" : "phone" }

    static func modelName(for identifier: String) -> String {
        if let name = appleNames[identifier] { return name }
        if identifier.hasPrefix("iPad") { return "iPad" }
        if identifier.hasPrefix("iPhone") { return "iPhone" }
        return "Apple 设备"
    }

    static func relayDisplayName(label: String, manufacturer: String, model: String, isPhone: Bool, serviceName: String) -> String {
        if !isPhone { return label.isEmpty ? serviceName : label }
        let genericLabels: Set<String> = [
            "", "开心果 Android", "贝小果 Android", "贝小果 iOS", "贝小果 iOS 15",
            "贝小果 iOS 16.1", "iPhone/iPad", "Android 手机", "手机"
        ]
        let trimmedLabel = label.trimmingCharacters(in: .whitespacesAndNewlines)
        if !genericLabels.contains(trimmedLabel) {
            if let mappedApple = appleName(for: trimmedLabel) { return mappedApple }
            return trimmedLabel
        }
        let trimmedModel = model.trimmingCharacters(in: .whitespacesAndNewlines)
        if let mappedApple = appleName(for: trimmedModel) { return mappedApple }
        let normalized = trimmedModel.uppercased()
        let code = normalized.split(separator: " ").last.map(String.init) ?? normalized
        if let mapped = androidNames[normalized] ?? androidNames[code] { return mapped }
        if !trimmedModel.isEmpty && !genericLabels.contains(trimmedModel) { return trimmedModel }
        if !trimmedLabel.isEmpty { return trimmedLabel }
        return manufacturer.isEmpty ? "手机" : "\(manufacturer) 手机"
    }

    private static func appleName(for raw: String) -> String? {
        guard !raw.isEmpty else { return nil }
        if let exact = appleNames[raw] { return exact }
        return appleNames.first(where: { $0.key.caseInsensitiveCompare(raw) == .orderedSame })?.value
    }

    static func relayDetail(displayName: String, manufacturer: String, model: String, shortCode: String, isPhone: Bool) -> String {
        if isPhone { return shortCode.isEmpty ? "" : "编号 \(shortCode)" }
        return [manufacturer, model == displayName ? "" : model, shortCode.isEmpty ? "" : "编号 \(shortCode)"]
            .filter { !$0.isEmpty }.joined(separator: " · ")
    }

    private static var hardwareIdentifier: String {
        var systemInfo = utsname()
        uname(&systemInfo)
        return withUnsafePointer(to: &systemInfo.machine) { pointer in
            pointer.withMemoryRebound(to: CChar.self, capacity: 1) { String(cString: $0) }
        }
    }
}
