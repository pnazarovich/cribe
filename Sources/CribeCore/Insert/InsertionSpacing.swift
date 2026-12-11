import AppKit
import ApplicationServices
import Carbon
import Foundation

/// Что стоит в поле прямо перед курсором — ровно столько, сколько нужно, чтобы решить,
/// ставить ли пробел перед вставкой.
public enum CaretContext: Sendable, Equatable {
    /// Поле не ответило: прочитать курсор нельзя. Вставляем как есть — как было всегда.
    case unknown
    /// Курсор в самом начале поля (в том числе в пустом поле).
    case atStart
    /// Перед курсором этот символ.
    case after(Character)

    /// Для журнала: без самого символа — он кусок чужого текста.
    public var logName: String {
        switch self {
        case .unknown: return "не прочитан"
        case .atStart: return "начало поля"
        case .after(let character):
            return character.isWhitespace || character.isNewline ? "после пробела" : "после текста"
        }
    }
}

/// Пробел перед диктовкой, когда в поле уже есть текст.
///
/// Без него вторая фраза прилипала к первой: «…сообщением.А таблицы…». Решение принимается
/// по одному символу перед курсором, а при сомнении (поле не отвечает) текст идёт как
/// раньше — лишний пробел в начале пустого поля хуже, чем его отсутствие после текста,
/// который человек видит и поправит одним нажатием.
public enum InsertionSpacing {
    /// После них текст идёт вплотную: открывающие скобки и кавычки, а также слэш, после
    /// которого человек сам продолжает путь (`папка/`). Прямых кавычек `"` и `'` здесь нет:
    /// они бывают и закрывающими (`сказал "привет"` + диктовка), а лишний пробел после
    /// открывающей заметнее меньше, чем слипшееся слово. Дефиса нет по той же причине:
    /// в переписке им часто пишут тире — `Москва -` + «столица».
    private static let joinsWithoutSpace: Set<Character> = [
        "(", "[", "{", "«", "„", "‘", "/", "@", "#",
    ]

    /// Невидимые символы, которые веб-редакторы оставляют в «пустой» строке: для решения
    /// о пробеле это тот же пробел.
    private static let invisible: Set<Character> = ["\u{200B}", "\u{FEFF}", "\u{2060}"]

    /// Терминалы: позиция курсора, которую они отдают AX, не совпадает с курсором оболочки
    /// или TUI (Claude Code рисует свой), а пробел перед командой в zsh/bash с ignorespace
    /// ещё и выкидывает её из истории. Здесь вставляем как раньше.
    private static let terminals: Set<String> = [
        "com.apple.Terminal", "com.googlecode.iterm2", "com.mitchellh.ghostty",
        "dev.warp.Warp-Stable", "net.kovidgoyal.kitty", "org.alacritty", "com.github.wez.wezterm",
        "co.zeit.hyper",
    ]

    /// Знаки, с которых диктовка может начаться и которые сами прилипают к предыдущему.
    private static let attachesToPrevious: Set<Character> = [
        ".", ",", "!", "?", ";", ":", ")", "]", "}", "»", "…",
    ]

    /// Чистая функция: что вставить с учётом того, что стоит перед курсором.
    public static func prefixed(_ text: String, context: CaretContext) -> String {
        guard case .after(let previous) = context,
              let first = text.first,
              !first.isWhitespace, !first.isNewline,
              !attachesToPrevious.contains(first),
              !previous.isWhitespace, !previous.isNewline,
              !invisible.contains(previous),
              !joinsWithoutSpace.contains(previous)
        else { return text }
        return " " + text
    }

    /// Сколько ждём ответа приложения на один вопрос — как у детектора поля и наблюдателя
    /// правок: таймаут системного элемента общий на процесс, и разные значения перебивали бы
    /// друг друга.
    private static let messagingTimeout: Float = 0.25

    /// Символ перед курсором в сфокусированном поле. Блокирующий вызов — звать с фона.
    public static func currentContext() -> CaretContext {
        // Защищённый ввод — вставки всё равно не будет, текст уйдёт в буфер: пробел там лишний.
        guard AXIsProcessTrusted(), !IsSecureEventInputEnabled(),
              !terminals.contains(NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? ""),
              let element = focusedElement()
        else { return .unknown }
        AXUIElementSetMessagingTimeout(element, messagingTimeout)

        var rangeValue: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXSelectedTextRangeAttribute as CFString, &rangeValue) == .success,
              let rangeValue, CFGetTypeID(rangeValue) == AXValueGetTypeID()
        else { return .unknown }
        var range = CFRange()
        // swiftlint:disable:next force_cast
        guard AXValueGetValue(rangeValue as! AXValue, .cfRange, &range), range.location >= 0 else { return .unknown }
        if range.location == 0 { return .atStart }

        // Пустой редактор на contenteditable (ChatGPT, Claude, Slack) рисует подсказку
        // CSS-ом, и Chromium может отдать её как текст поля с курсором за ней. Поле, в котором
        // лежит ровно подсказка, — пустое.
        var placeholder: CFTypeRef?
        if AXUIElementCopyAttributeValue(element, kAXPlaceholderValueAttribute as CFString, &placeholder) == .success,
           let hint = placeholder as? String, !hint.isEmpty {
            var value: CFTypeRef?
            if AXUIElementCopyAttributeValue(element, kAXValueAttribute as CFString, &value) == .success,
               let text = value as? String,
               text.trimmingCharacters(in: .whitespacesAndNewlines) == hint.trimmingCharacters(in: .whitespacesAndNewlines) {
                return .atStart
            }
        }

        // Сначала просим один символ: так не тянем через AX весь документ.
        var previous = CFRange(location: range.location - 1, length: 1)
        if let pointer = AXValueCreate(.cfRange, &previous) {
            var piece: CFTypeRef?
            if AXUIElementCopyParameterizedAttributeValue(
                element,
                kAXStringForRangeParameterizedAttribute as CFString,
                pointer,
                &piece
            ) == .success, let string = piece as? String, string.count == 1, let last = string.last {
                return .after(last)
            }
        }

        // Не умеет — берём значение целиком. Диапазоны AX считаются в UTF-16.
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXValueAttribute as CFString, &value) == .success,
              let text = value as? String
        else { return .unknown }
        return context(in: text, utf16Location: range.location)
    }

    /// Символ перед позицией курсора, заданной в UTF-16 — как её отдаёт AX.
    static func context(in text: String, utf16Location location: Int) -> CaretContext {
        let utf16 = text.utf16
        guard location > 0 else { return .atStart }
        // Курсор дальше конца текста или посреди составного символа — поле врёт, не гадаем.
        guard let offset = utf16.index(utf16.startIndex, offsetBy: location, limitedBy: utf16.endIndex),
              let caret = offset.samePosition(in: text)
        else { return .unknown }
        guard caret > text.startIndex else { return .atStart }
        return .after(text[text.index(before: caret)])
    }

    /// Сфокусированный элемент: сначала системный вопрос, потом — само приложение впереди.
    /// Второй путь нужен голому Chromium (ChatGPT): системный вопрос у него пустой, а прямой
    /// отвечает полем — см. `FocusedFieldDetector.focusAfterOpening`.
    private static func focusedElement() -> AXUIElement? {
        let system = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(system, messagingTimeout)
        var focused: CFTypeRef?
        let status = AXUIElementCopyAttributeValue(system, kAXFocusedUIElementAttribute as CFString, &focused)
        if status != .success {
            // Только «фокуса не назвали»; зависшее приложение второй раз не спрашиваем.
            guard status == .noValue || status == .attributeUnsupported,
                  let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier else { return nil }
            let app = AXUIElementCreateApplication(pid)
            AXUIElementSetMessagingTimeout(app, messagingTimeout)
            focused = nil
            guard AXUIElementCopyAttributeValue(app, kAXFocusedUIElementAttribute as CFString, &focused) == .success
            else { return nil }
        }
        guard let focused, CFGetTypeID(focused) == AXUIElementGetTypeID() else { return nil }
        // swiftlint:disable:next force_cast
        return (focused as! AXUIElement)
    }
}
