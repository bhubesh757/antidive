import CoreGraphics
import Foundation

enum AntiDiveConstants {
    static let maxLabelLength = 120
    static let blockedRoles: Set<String> = ["AXSecureTextField"]
    static let secureSubroles: Set<String> = ["AXSecureTextField"]
    static let syntheticEventUserData: Int64 = 0x414E_5449_4449_5645 // "ANTIDIVE"
    static let defaultIPCHost = "127.0.0.1"
    static let defaultIPCPort = 8765

    static func isValidBounds(_ bounds: [Int]) -> Bool {
        bounds.count == 4 && bounds[2] > 0 && bounds[3] > 0
    }

    static func truncateLabel(_ raw: String?) -> String {
        guard let raw else { return "" }
        if raw.count <= maxLabelLength {
            return raw
        }
        return String(raw.prefix(maxLabelLength))
    }

    static func clampPoint(x: Int, y: Int, display: DisplayInfo) -> CGPoint {
        let clampedX = max(0, min(x, max(0, display.width - 1)))
        let clampedY = max(0, min(y, max(0, display.height - 1)))
        return CGPoint(x: clampedX, y: clampedY)
    }
}

struct DisplayInfo: Codable, Equatable {
    let width: Int
    let height: Int
    let scale: Double
}

struct AXNodeDTO: Codable, Equatable {
    let id: String
    let role: String
    let label: String
    let value: String?
    let bounds: [Int]
    let enabled: Bool
    let focused: Bool
    let actions: [String]?

    init(
        id: String,
        role: String,
        label: String = "",
        value: String? = nil,
        bounds: [Int],
        enabled: Bool,
        focused: Bool,
        actions: [String]? = nil
    ) {
        self.id = id
        self.role = role
        self.label = AntiDiveConstants.truncateLabel(label)
        // Drop sensitive field values at the OS edge before IPC serialization.
        if AntiDiveConstants.blockedRoles.contains(role) {
            self.value = nil
        } else {
            self.value = value.map { AntiDiveConstants.truncateLabel($0) }
        }
        self.bounds = bounds
        self.enabled = enabled
        self.focused = focused
        self.actions = actions
    }
}

struct SnapshotDTO: Codable, Equatable {
    let request_id: String
    let timestamp_ms: Int
    let active_app: String
    let window_title: String
    let display: DisplayInfo
    let screen_diff_pct: Double
    let image_path: String?
    let goal: String?
    let dry_run: Bool
    let ax_tree: [AXNodeDTO]
}

enum ActionRisk: String, Codable {
    case allow
    case confirm
    case block
}

enum JSONValue: Codable, Equatable {
    case string(String)
    case int(Int)
    case double(Double)
    case bool(Bool)
    case array([JSONValue])
    case object([String: JSONValue])
    case null

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            self = .null
        } else if let value = try? container.decode(Bool.self) {
            self = .bool(value)
        } else if let value = try? container.decode(Int.self) {
            self = .int(value)
        } else if let value = try? container.decode(Double.self) {
            self = .double(value)
        } else if let value = try? container.decode(String.self) {
            self = .string(value)
        } else if let value = try? container.decode([JSONValue].self) {
            self = .array(value)
        } else if let value = try? container.decode([String: JSONValue].self) {
            self = .object(value)
        } else {
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Unsupported JSON value")
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .string(let v): try container.encode(v)
        case .int(let v): try container.encode(v)
        case .double(let v): try container.encode(v)
        case .bool(let v): try container.encode(v)
        case .array(let v): try container.encode(v)
        case .object(let v): try container.encode(v)
        case .null: try container.encodeNil()
        }
    }

    var intValue: Int? {
        if case .int(let v) = self { return v }
        if case .double(let v) = self {
            guard v.isFinite, v >= Double(Int.min), v <= Double(Int.max) else { return nil }
            return Int(v)
        }
        return nil
    }

    var stringValue: String? {
        if case .string(let v) = self { return v }
        return nil
    }

    var intArrayValue: [Int]? {
        guard case .array(let items) = self else { return nil }
        let ints = items.compactMap { $0.intValue }
        return ints.count == items.count ? ints : nil
    }

    var stringArrayValue: [String]? {
        guard case .array(let items) = self else { return nil }
        let strings = items.compactMap { $0.stringValue }
        return strings.count == items.count ? strings : nil
    }
}

struct ActionCommandDTO: Codable, Equatable {
    let action: String
    let params: [String: JSONValue]
    let target_id: String?
    let reason: String?
    let dry_run: Bool
    let risk: ActionRisk
    /// Optional short, server-redacted step narration (<=120 chars). Older brains omit it.
    let narration: String?
}

struct HealthResponseDTO: Codable, Equatable {
    let status: String
    let service: String
    let default_dry_run: Bool
    let aborted: Bool?
    /// Which model adapter the brain runs ("mock", "openai_compat", ...). Older brains omit it.
    let adapter: String?
}

struct SafetyPolicyDTO: Codable, Equatable {
    let version: String
    let default_dry_run: Bool
    let max_steps: Int
    let action_timeout_ms: Int
    let llm_timeout_ms: Int
    let kill_switch_latency_target_ms: Int
    let blocked_roles: [String]
    let blocked_apps: [String]
    let blocked_command_patterns: [String]
    let confirm_keywords: [String]
    let confirm_apps: [String]
    let allow_overlay_without_confirm: Bool
}

struct StatusResponseDTO: Codable, Equatable {
    let status: String
    let aborted: Bool?
}
