import Foundation

/// Presentation context supplied by the host. Storage keys and model values
/// never depend on it; callers without resources retain the source messages.
public enum GymLocalization {
    private final class Context: @unchecked Sendable {
        let lock = NSLock()
        var bundle = Bundle.main
        var locale = Locale.autoupdatingCurrent
    }
    private static let context = Context()

    public static func configure(bundle: Bundle, locale: Locale) {
        context.lock.lock()
        defer { context.lock.unlock() }
        context.bundle = bundle
        context.locale = locale
    }

    public static var locale: Locale {
        context.lock.lock()
        defer { context.lock.unlock() }
        return context.locale
    }

    public static func string(_ value: String.LocalizationValue) -> String {
        context.lock.lock()
        let bundle = context.bundle
        let locale = context.locale
        context.lock.unlock()
        return String(localized: value, bundle: bundle, locale: locale)
    }

    /// OS error prose follows system preferences, so use its stable domain/code
    /// when embedding a diagnostic in an app-language message.
    public static func errorDescription(_ error: Error) -> String {
        if let error = error as? GymError { return error.errorDescription ?? string("操作未完成") }
        let error = error as NSError
        return string("系统错误：\(String(describing: error.domain))（代码：\(String(error.code))）")
    }
}
