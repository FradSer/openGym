import Foundation

/// Preserves JSON fields that this first migration slice does not understand.
/// Semantic JSON round-trip, not byte-for-byte formatting or arbitrary-precision numbers.
public enum JSONValue: Codable, Equatable, Sendable {
    case object([String: JSONValue]), array([JSONValue]), string(String), number(Double), bool(Bool), null

    public init(from decoder: any Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() { self = .null }
        else if let value = try? c.decode(Bool.self) { self = .bool(value) }
        else if let value = try? c.decode(String.self) { self = .string(value) }
        else if let value = try? c.decode(Double.self) {
            // Refuse numbers whose decimal value would silently change through Double.
            guard value.isFinite, let original = try? c.decode(Decimal.self),
                  let represented = Decimal(string: String(value), locale: Locale(identifier: "en_US_POSIX")),
                  original == represented,
                  abs(value) <= 9_007_199_254_740_991 else {
                throw DecodingError.dataCorruptedError(in: c, debugDescription: "Number exceeds supported precision/range")
            }
            self = .number(value)
        }
        else if let value = try? c.decode([JSONValue].self) { self = .array(value) }
        else { self = .object(try c.decode([String: JSONValue].self)) }
    }
    public func encode(to encoder: any Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .object(let value): try c.encode(value)
        case .array(let value): try c.encode(value)
        case .string(let value): try c.encode(value)
        case .number(let value): try c.encode(value)
        case .bool(let value): try c.encode(value)
        case .null: try c.encodeNil()
        }
    }
    public var object: [String: JSONValue]? { if case .object(let v) = self { return v }; return nil }
    public var array: [JSONValue]? { if case .array(let v) = self { return v }; return nil }
    public var string: String? { if case .string(let v) = self { return v }; return nil }
    public var number: Double? { if case .number(let v) = self { return v }; return nil }
    public var bool: Bool? { if case .bool(let v) = self { return v }; return nil }
}

public enum GymError: Error, LocalizedError, Equatable {
    case invalidBackup(String), activeWorkoutExists, noActiveWorkout, invalidInput(String), unsupportedWorkout, noCompletedSets, corruptStore
    public var errorDescription: String? {
        switch self {
        case .invalidBackup(let reason): GymLocalization.string("备份无效：\(String(describing: reason))")
        case .activeWorkoutExists: GymLocalization.string("已有进行中的训练，请先完成或取消。")
        case .noActiveWorkout: GymLocalization.string("没有进行中的训练。")
        case .invalidInput(let reason): GymLocalization.string("输入无效：\(String(describing: reason))")
        case .unsupportedWorkout: GymLocalization.string("本阶段只支持普通次数组；此训练含尚未支持的类型，请在原 openGym 中继续。")
        case .noCompletedSets: GymLocalization.string("至少完成一组后才能保存训练。")
        case .corruptStore: GymLocalization.string("本地存档损坏或版本不受支持；原文件未被覆盖。")
        }
    }
}
