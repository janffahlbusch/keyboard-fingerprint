import Carbon
import Foundation

/// macOS virtual key codes -> JavaScript keyCodes (the code space of the Aalto dataset),
/// matching research/src/demo.py's tk_to_keycode.
///
/// Privacy: the character a key produces is only used transiently to pick the code.
/// It is never stored, cached or logged (the cache holds key code -> JS code only).
public enum KeyCodeMap {
    public static let unknown = 256

    /// Keys whose code does not depend on the keyboard layout.
    static let fixed: [UInt16: Int] = [
        49: 32,                 // space
        36: 13, 76: 13,         // return, keypad enter
        51: 8,                  // delete (backspace)
        48: 9,                  // tab
        53: 27,                 // escape
        57: 20,                 // caps lock
        56: 16, 60: 16,         // shift L/R
        59: 17, 62: 17,         // control L/R
        58: 18, 61: 18,         // option L/R
        55: 91, 54: 91,         // command L/R
        123: 37, 124: 39, 125: 40, 126: 38,   // left, right, down, up
        117: 46,                // forward delete
    ]

    /// demo.py SPECIAL table, keyed by the character instead of the Tk keysym name.
    static let special: [Character: Int] = [
        ",": 188, ".": 190, "-": 189, "=": 187, "/": 191, ";": 186,
        "'": 222, "[": 219, "]": 221, "\\": 220, "`": 192,
        // German layout
        "ö": 192, "Ö": 192, "ä": 222, "Ä": 222, "ü": 186, "Ü": 186, "ß": 219,
    ]

    /// macOS virtual key code -> JavaScript keyCode for the same physical key on the CURRENT layout.
    /// Letters/digits: uppercase ASCII code. Unknown -> 256.
    public static func jsKeyCode(forMacKeyCode code: UInt16) -> Int {
        if let f = fixed[code] { return f }
        return LayoutCache.shared.jsKeyCode(for: code)
    }

    /// Pure, layout-free variant: `character` is what the key produces without modifiers on the
    /// current layout (nil if unknown).
    public static func jsKeyCode(forMacKeyCode code: UInt16, character: String?) -> Int {
        if let f = fixed[code] { return f }
        guard let character, character.count == 1, let c = character.first else { return unknown }
        if c.isASCII, c.isLetter || c.isNumber, let ascii = c.uppercased().unicodeScalars.first?.value {
            return Int(ascii)
        }
        return special[c] ?? unknown
    }

    /// Re-read the current keyboard layout and clear the cache. Call on the main thread
    /// (the agent does this automatically when the input source changes).
    public static func refreshLayout() {
        LayoutCache.shared.refresh()
    }
}

/// Caches key code -> JS code for the current layout. The layout data is copied on the main thread
/// (Text Input Source APIs are main-thread only); UCKeyTranslate on the copy is safe from any thread.
final class LayoutCache: @unchecked Sendable {
    static let shared = LayoutCache()

    private let lock = NSLock()
    private var layoutData: Data?
    private var codes: [UInt16: Int] = [:]
    private var observer: NSObjectProtocol?
    private var refreshScheduled = false

    private init() {
        let name = Notification.Name(kTISNotifySelectedKeyboardInputSourceChanged as String)
        observer = DistributedNotificationCenter.default().addObserver(forName: name, object: nil, queue: .main) { _ in
            LayoutCache.shared.refresh()
        }
    }

    func jsKeyCode(for code: UInt16) -> Int {
        lock.lock()
        if let cached = codes[code] { lock.unlock(); return cached }
        let data = layoutData
        lock.unlock()

        guard let data else {
            if Thread.isMainThread {
                refresh()
                return jsKeyCode(for: code)
            }
            scheduleRefresh()
            return KeyCodeMap.unknown   // not cached: retried once the layout is loaded
        }
        let result = KeyCodeMap.jsKeyCode(forMacKeyCode: code, character: Self.character(for: code, layout: data))
        lock.lock(); codes[code] = result; lock.unlock()
        return result
    }

    func refresh() {
        guard Thread.isMainThread else { scheduleRefresh(); return }
        let data = Self.currentLayoutData()
        lock.lock()
        layoutData = data
        codes = [:]
        refreshScheduled = false
        lock.unlock()
    }

    private func scheduleRefresh() {
        lock.lock()
        let already = refreshScheduled
        refreshScheduled = true
        lock.unlock()
        if !already { DispatchQueue.main.async { LayoutCache.shared.refresh() } }
    }

    private static func currentLayoutData() -> Data? {
        var source = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue()
        if source == nil || TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) == nil {
            // Input methods (e.g. CJK) have no layout data; use the ASCII-capable layout behind them.
            source = TISCopyCurrentASCIICapableKeyboardLayoutInputSource()?.takeRetainedValue()
        }
        guard let source, let ptr = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else {
            return nil
        }
        let cfData = Unmanaged<CFData>.fromOpaque(ptr).takeUnretainedValue()
        return cfData as Data
    }

    /// The character the key produces with no modifiers. Used transiently, never stored.
    private static func character(for code: UInt16, layout: Data) -> String? {
        layout.withUnsafeBytes { raw -> String? in
            guard let base = raw.baseAddress else { return nil }
            let keyLayout = base.assumingMemoryBound(to: UCKeyboardLayout.self)
            var deadKeyState: UInt32 = 0
            var length = 0
            var chars = [UniChar](repeating: 0, count: 4)
            let status = UCKeyTranslate(keyLayout, code, UInt16(kUCKeyActionDown), 0,
                                        UInt32(LMGetKbdType()), OptionBits(kUCKeyTranslateNoDeadKeysMask),
                                        &deadKeyState, chars.count, &length, &chars)
            guard status == noErr, length > 0 else { return nil }
            return String(utf16CodeUnits: chars, count: length)
        }
    }
}
