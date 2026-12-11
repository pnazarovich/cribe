import AppKit
import Combine
import KeyboardShortcuts
import OSLog
import SwiftUI
import CribeCore

extension KeyboardShortcuts.Name {
    static let toggleDictation = Self("toggleDictation", initial: .init(.backtick, modifiers: [.option]))
    static let switchLanguage = Self("switchLanguage", initial: .init(.backtick, modifiers: [.option, .shift]))
    /// Диктовка с переводом. Без значения по умолчанию: в режиме правого ⌘ эту диктовку
    /// запускает правый ⌥, а свой шорткат назначает тот, кому он нужен.
    static let toggleTranslateDictation = Self("toggleTranslateDictation")
}

/// Идентификаторы окон-сцен для `openWindow(id:)`.
enum WindowID {
    static let dictionary = "dictionary"
    static let onboarding = "onboarding"
    static let history = "history"
    static let modelUpdate = "modelUpdate"
}

/// Долгоживущие объекты приложения: движок, словарь, конвейер, живая панель.
/// Создаются один раз и живут до выхода — пересоздание сбросило бы прогретые модели.
@MainActor
final class AppCore: ObservableObject {
    static let shared = AppCore()

    let settings = AppSettings.shared
    let history = HistoryStore.shared
    let learner = EditLearner.shared
    let engine = ParakeetEngine()
    let gigaam = GigaAMEngine()
    /// Конвейер видит один движок; какой из двух распознаёт — решает маршрутизатор.
    let router: RecognitionRouter
    let dictionary = UserDictionary(url: UserDictionary.defaultURL)
    let controller: DictationController
    /// Свёрнутый до двух величин срез конвейера для меню — чтобы поток уровня микрофона
    /// не будил его двенадцать раз в секунду.
    let menu: MenuState

    /// Онбординг показываем один раз; флаг ставим сразу при открытии, иначе окно,
    /// закрытое крестиком, возвращалось бы на каждом старте.
    @Published private(set) var needsOnboarding: Bool

    /// Модели распознавания на диске нет, а онбординг человек уже проходил — значит, это
    /// обновление, сменившее движок. Экран загрузки показываем на каждом запуске, пока
    /// модель не приедет: без неё диктовка не работает вовсе, и молчать об этом нельзя.
    @Published private(set) var needsModelUpdate: Bool

    /// Зачем открыли редактор словаря из меню. Редактор разворачивает нужный блок
    /// и сбрасывает значение — это разовый сигнал, а не состояние.
    @Published var dictionaryFocus: DictionaryFocus?

    /// Чью диктовку разбирать в панели «Из последней диктовки». nil — последнюю, как её
    /// и зовут из меню; окно истории кладёт сюда текст той строки, которую открыли.
    @Published var dictionaryDictation: String?

    /// Текст диктовки, которую надо раскрыть в окне истории. Разовый сигнал: окно его гасит,
    /// открыв строку.
    ///
    /// Именно текст, а не id: карточка появляется РАНЬШЕ, чем конвейер запишет строку в
    /// историю (доставка идёт перед `history.add`), так что id ей взять неоткуда. Текст же
    /// у карточки и у строки один и тот же — по нему окно строку и находит.
    @Published var historyFocus: String?

    /// Перевод. Один и тот же путь у кнопки на карточке и у окна истории:
    /// про GPT-настройки и словарь знает только приложение, а второго переводчика в нём
    /// заводить незачем.
    var translator: CardTranslator {
        CardTranslator(
            isAvailable: { [settings] in settings.gptEnabled },
            targetName: settings.translationTarget.afterOn,
            translate: { [settings, dictionary] text in
                try await PostProcessor.cleanup(
                    text: text,
                    entries: dictionary.entries,
                    // Язык чужого текста с карточки — по самому тексту, как и у диктовки.
                    language: Language.resolve(text, among: settings.languages),
                    config: settings.translateGPTConfig,
                    translateTo: settings.translationTarget
                )
            }
        )
    }

    private static let onboardingKey = "onboardingShown"

    private var panel: LivePanel?
    private var notices: NoticePanel?
    private var asks: AskPanel?
    private var cards: CardStackController?
    private var rightCommandTap: ModifierKeyTap?
    private var rightOptionTap: ModifierKeyTap?
    private var leftCommandTap: ModifierKeyTap?
    private var leftOptionTap: ModifierKeyTap?
    private var escTap: KeyDownTap?
    private var hotkeyModeSubscription: AnyCancellable?
    private var escTapSubscription: AnyCancellable?
    /// Об отсутствии разрешения пишем один раз на серию попыток, а не на каждую активацию.
    private var loggedEscFailure = false
    /// Состояние хоткей-тапов, уже записанное в журнал. Строку пишем только на его смену:
    /// `retryHotkeyTapIfNeeded` зовётся на каждой активации приложения.
    private var loggedTapState: Bool?
    private let logger = Logger(subsystem: "online.nazarovych.cribe", category: "Hotkey")

    private init() {
        // Из локальных копий, а не через `self`: до конца инициализации свойства читать нельзя.
        let router = RecognitionRouter(parakeet: engine, gigaam: gigaam, settings: settings)
        self.router = router
        let controller = DictationController(engine: router, dictionary: dictionary, settings: settings)
        self.controller = controller
        menu = MenuState(controller: controller, settings: settings)
        let seenOnboarding = UserDefaults.standard.bool(forKey: Self.onboardingKey)
        needsOnboarding = !seenOnboarding
        needsModelUpdate = seenOnboarding && !ParakeetEngine.isInstalled
        // Чаймы синтезируются заранее: на первом хоткее звук иначе опаздывал.
        SoundPlayer.preload()
    }

    /// Модель поднимается в память сразу после запуска, а не при первом ⌘.
    ///
    /// Загрузка занимает секунды, и раньше человек платил их ожиданием ровно тогда, когда
    /// уже начал говорить: надпись «Готовлю модель…» появлялась на самой первой диктовке.
    /// Приложение живёт в строке состояния и стартует вместе с системой — время на прогрев
    /// у него есть, и тратить его лучше заранее.
    ///
    /// Молча и без последствий: если модели ещё нет на диске, не делаем ничего — качать
    /// полгигабайта без спроса нельзя, об этом спрашивает отдельный экран. Ошибку тоже
    /// глотаем: это прогрев, а не работа, и настоящая диктовка сообщит о беде сама.
    private func warmUpModel() {
        guard ParakeetEngine.isInstalled else { return }
        // Через маршрутизатор: прогревать надо тот движок, которым пойдёт первая диктовка.
        let engine = self.router
        let language = Language.recognition(for: settings.languages)
        Task.detached(priority: .utility) {
            try? await engine.prepare(language: language) { _ in }
        }
        // VAD — тем же заходом: запись стартует только после него, и первая диктовка после
        // запуска иначе ждала бы его с закрытым микрофоном уже после чайма старта.
        let controller = self.controller
        Task { await controller.prewarmVad() }
    }

    /// Панель и глобальные хоткеи поднимаются после старта NSApplication.
    func start() {
        guard panel == nil else { return }
        // Расписание проверок обновлений заводится здесь же: до старта NSApplication
        // показывать найденное обновление было бы нечем.
        UpdateController.shared.start()
        warmUpModel()
        panel = LivePanel(controller: controller, settings: settings)
        // Записка рядом с панелью: пилюля показывает одно дело, а с наложением их бывает
        // два сразу. Всё, что в неё не влезло, ядро отдаёт сюда поводом, а слова к поводу
        // подбирает `NoticeText`.
        let notices = NoticePanel()
        self.notices = notices
        controller.onNotice = { [settings] notice in
            notices.show(NoticeText.line(for: notice, hotkey: settings.dictationHotkeyMode))
        }
        // Словарь не пополняется молча: замеченную правку показывают человеку, и добавляет
        // её он сам. Ядро только называет пару — спрашивает уже приложение.
        let asks = AskPanel()
        self.asks = asks
        controller.onLearnRequest = { correction, reply in asks.ask(correction, reply: reply) }
        // Чистка не удалась, а текст уже в поле: предлагаем сделать её ещё раз. Осечка
        // тут почти всегда сетевая, и второй заход обычно проходит — но решает человек,
        // потому что заменять текст в чужом поле без спроса нельзя.
        // Повод один на все неудачи: новая заменяет висящее предложение, а не теряется за ним.
        controller.onCleanupFailed = { [weak self] retry in
            guard let self else { return }
            asks.ask(.retry(translating: retry.translating), replacing: AskPrompt.retrySlot) { accepted in
                guard accepted else { return }
                Task { @MainActor in
                    let outcome = await self.controller.retryCleanup(retry)
                    self.notices?.show(NoticeText.line(for: outcome))
                }
            }
        }
        // Ядро остаётся без UI: оно только сообщает, что вставлять было некуда, а карточку
        // из этого делает уже приложение. Перевод карточки — тоже дело приложения: только
        // здесь есть и настройки GPT, и словарь.
        let cards = CardStackController(
            translator: translator,
            // Текст целиком показывает окно истории — там та же диктовка лежит строкой,
            // с длительностью записи и повторным распознаванием. Третьего окна не заводим.
            onExpand: { [weak self] text in self?.historyFocus = text }
        )
        self.cards = cards
        // Текст уехал в карточку — значит, капсула не «вставила», а донесла: она улетает
        // вниз-влево и там становится карточкой. Порядок важен: сначала запускаем перелёт
        // (он стартует ровно в кадре капсулы), и только потом убираем саму капсулу.
        controller.onCardText = { [weak self] text in
            guard let self, let cards = self.cards else { return false }
            // Пилюлю могла занять СЛЕДУЮЩАЯ запись: при наложении текст доезжает, пока
            // человек уже говорит дальше. Тогда лететь из пилюли нельзя — это было бы
            // враньём, а `handOffToCard` вдобавок сдёрнул бы её с экрана посреди живой
            // диктовки. Карточка в таком случае приезжает обычным выездом слева.
            var source = panel?.pillFrame
            if case .recording = self.controller.state { source = nil }
            guard cards.push(text, flyingFrom: source) else { return false }
            // Капсула замолкает, только если эстафету и правда приняла летящая фигура:
            // перелёт САМ показывает, куда уехал текст, и вспышка «⤷ В карточку» следом —
            // второй раз про то же самое. При «Уменьшить движение» перелёта нет, и эта
            // вспышка остаётся единственным ответом — тогда капсула договаривает.
            if source != nil, CardFlight.flies { panel?.handOffToCard() }
            return true
        }
        // Шорткат живёт в обоих режимах: параллельный путь к той же диктовке никому не мешает.
        KeyboardShortcuts.onKeyUp(for: .toggleDictation) { [controller] in controller.toggle() }
        KeyboardShortcuts.onKeyUp(for: .switchLanguage) { [controller] in controller.switchLanguage() }
        KeyboardShortcuts.onKeyUp(for: .toggleTranslateDictation) { [controller] in
            controller.toggle(translating: true)
        }

        // Каждый тап знает device-бит соседа: аккорд «⌘ удержан + тап ⌥» (и наоборот)
        // диктовку не запускает — это две хоткей-клавиши друг с другом, а не тап.
        rightCommandTap = ModifierKeyTap(
            blockingFlags: ModifierTapDetector.rightOptionFlag
        ) { [controller] in controller.toggle() }
        // Правый ⌥ — та же диктовка, но переводящая: решение принимается на старте сессии,
        // а остановить запись вправе любая из двух клавиш.
        rightOptionTap = ModifierKeyTap(
            keyCode: ModifierTapDetector.rightOptionKeyCode,
            deviceFlag: ModifierTapDetector.rightOptionFlag,
            blockingFlags: ModifierTapDetector.rightCommandFlag
        ) { [controller] in controller.toggle(translating: true) }
        // Та же пара слева. Голый тап левым ⌘ не конфликтует с ⌘C и прочими сочетаниями:
        // любая клавиша между нажатием и отпусканием тап отменяет (см. `ModifierTapDetector`).
        leftCommandTap = ModifierKeyTap(
            keyCode: ModifierTapDetector.leftCommandKeyCode,
            deviceFlag: ModifierTapDetector.leftCommandFlag,
            blockingFlags: ModifierTapDetector.leftOptionFlag
        ) { [controller] in controller.toggle() }
        leftOptionTap = ModifierKeyTap(
            keyCode: ModifierTapDetector.leftOptionKeyCode,
            deviceFlag: ModifierTapDetector.leftOptionFlag,
            blockingFlags: ModifierTapDetector.leftCommandFlag
        ) { [controller] in controller.toggle(translating: true) }
        // `@Published` отдаёт текущее значение при подписке — режим применится и на старте.
        hotkeyModeSubscription = settings.$dictationHotkeyMode
            .receive(on: DispatchQueue.main)
            .sink { [weak self] mode in
                MainActor.assumeIsolated { self?.applyHotkeyMode(mode) }
            }

        // Esc отменяет диктовку — это выход из идущей сессии, а не второй способ её запустить,
        // поэтому от режима хоткеев он не зависит и живёт в обоих.
        escTap = KeyDownTap(keyCode: KeyDownTap.escapeKeyCode) { [controller] in
            controller.cancelDictation()
        }
        // Тап поднимаем только на живой сессии: слушать всю клавиатуру, когда отменять нечего,
        // незачем. Поток уровня записи (~12 обновлений в секунду) до тапа не доходит —
        // состояние свёрнуто в один флаг.
        escTapSubscription = controller.$state
            .map(Self.sessionIsLive)
            .removeDuplicates()
            .sink { [weak self] live in
                // `state` мутируется только на MainActor (DictationController — @MainActor).
                MainActor.assumeIsolated { self?.applyEscTap(live: live) }
            }
    }

    /// Запись, которую есть что отменять. Обработка сюда НЕ входит: Esc отменяет только то,
    /// что пишется прямо сейчас, а уже записанные диктовки он не трогает (см.
    /// `DictationController.cancelDictation`). Терминальные состояния — тем более.
    private static func sessionIsLive(_ state: DictationState) -> Bool {
        switch state {
        case .preparingModel, .recording: return true
        case .transcribing, .cleaning, .idle, .inserted, .carded, .cancelled, .degraded, .error:
            return false
        }
    }

    private func applyEscTap(live: Bool) {
        guard let escTap else { return }
        guard live else {
            escTap.stop()
            return
        }
        // Разрешение то же, что у остальных тапов и у вставки, — пишем о его отсутствии
        // один раз на серию сессий, а не на каждую.
        if escTap.start() {
            loggedEscFailure = false
        } else if !loggedEscFailure {
            loggedEscFailure = true
            logger.error("Esc не отменяет диктовку: нет разрешения Accessibility")
        }
    }

    /// Повторная попытка после выдачи Accessibility: разрешение дают в System Settings уже
    /// после старта, а `start()` идемпотентна — на работающем тапе вызов ничего не делает.
    func retryHotkeyTapIfNeeded() {
        applyHotkeyMode(settings.dictationHotkeyMode)
    }

    private func applyHotkeyMode(_ mode: HotkeyMode) {
        guard let rightCommandTap, let rightOptionTap, let leftCommandTap, let leftOptionTap else { return }
        let (active, idle) = mode == .leftCommand
            ? ([leftCommandTap, leftOptionTap], [rightCommandTap, rightOptionTap])
            : ([rightCommandTap, rightOptionTap], [leftCommandTap, leftOptionTap])
        idle.forEach { $0.stop() }
        guard mode.usesModifiers else {
            active.forEach { $0.stop() }
            loggedTapState = nil
            return
        }
        // Оба тапа пары поднимаем всегда: `allSatisfy` пропустил бы второй вызов, а состояния
        // тапов должны совпадать. Разрешение у них общее — падают и поднимаются они вместе.
        let started = active.map { $0.start() }
        logTapState(started: !started.contains(false))
    }

    /// Единственная запись о хоткее в журнале: без неё «правый ⌘ не работает» неотличимо от
    /// «тап не поднялся», а причина почти всегда одна — не выдан Accessibility.
    /// Смотреть так: `log show --predicate 'subsystem == "online.nazarovych.cribe"' --last 1h`
    private func logTapState(started: Bool) {
        guard loggedTapState != started else { return }
        loggedTapState = started
        let state = started
            ? "подключены"
            : (TextInserter.hasAccessibility
                ? "не подключены: Accessibility выдан, но тап не создался"
                : "не подключены: нет разрешения Accessibility")
        logger.notice("Правые ⌘/⌥ \(state, privacy: .public)")
    }

    func markOnboardingShown() {
        needsOnboarding = false
        UserDefaults.standard.set(true, forKey: Self.onboardingKey)
    }

    /// Экран загрузки закрыт. Второй раз в этом запуске он не появится — даже если модель
    /// так и не доехала: человек его видел и решение принял.
    func markModelUpdateShown() {
        needsModelUpdate = false
    }
}

/// Единственная задача делегата — точка «приложение стартовало».
final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        MainActor.assumeIsolated { AppCore.shared.start() }
    }

    /// Возврат в приложение — обычный момент после выдачи Accessibility в System Settings.
    func applicationDidBecomeActive(_ notification: Notification) {
        MainActor.assumeIsolated { AppCore.shared.retryHotkeyTapIfNeeded() }
    }
}

@main
struct CribeApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    init() {
        // Продукт переименовали, а данные владельца остались под старым именем. Переезд —
        // самым первым делом: `body` ниже трогает `AppCore.shared`, а тот на своём создании
        // читает настройки и путь к моделям, и читать они должны уже переехавшее.
        LegacyRename.run()
    }

    var body: some Scene {
        MenuBarScene(core: AppCore.shared, controller: AppCore.shared.controller)

        Settings {
            SettingsView(settings: AppCore.shared.settings, dictionaryURL: UserDictionary.defaultURL)
        }

        Window("Словарь", id: WindowID.dictionary) {
            DictionaryWindow(
                core: AppCore.shared,
                controller: AppCore.shared.controller,
                history: AppCore.shared.history
            )
        }
        .defaultSize(width: 680, height: 560)

        // История — единственная дверь и к сохранённым записям, и к тексту диктовки целиком:
        // только отсюда её можно поправить или разобрать заново.
        Window("История диктовок", id: WindowID.history) {
            HistoryView(
                history: AppCore.shared.history,
                controller: AppCore.shared.controller,
                settings: AppCore.shared.settings,
                core: AppCore.shared
            )
        }
        .defaultSize(width: 680, height: 560)

        Window("Модель распознавания", id: WindowID.modelUpdate) {
            ModelUpdateView(
                install: ModelInstall.shared,
                settings: AppCore.shared.settings,
                onDone: { AppCore.shared.markModelUpdateShown() }
            )
        }
        .windowResizability(.contentSize)

        Window("Настройка Cribe", id: WindowID.onboarding) {
            OnboardingView(
                settings: AppCore.shared.settings,
                // Флаг первого запуска гасим отсюда: только появление окна доказывает,
                // что онбординг пользователь действительно увидел.
                onShown: { AppCore.shared.markOnboardingShown() },
                // Accessibility выдают в System Settings, не выходя из онбординга: тапы
                // правых ⌘/⌥ обязаны подняться сразу, а не после возврата в приложение.
                onAccessibilityGranted: { AppCore.shared.retryHotkeyTapIfNeeded() }
            )
        }
        .windowResizability(.contentSize)
    }
}

/// Единственное место, где редактор словаря встречается с общим состоянием приложения:
/// сам он про `AppCore` не знает и живёт на переданных ему словаре, настройках и тексте
/// последней диктовки.
private struct DictionaryWindow: View {
    @ObservedObject var core: AppCore
    @ObservedObject var controller: DictationController
    @ObservedObject var history: HistoryStore

    var body: some View {
        DictionaryEditorView(
            dictionary: core.dictionary,
            settings: core.settings,
            learner: core.learner,
            // Последняя диктовка живёт в конвейере, но после перезапуска её там нет —
            // тогда берём свежайшую из истории. Окно истории приводит сюда СВОЮ строку,
            // и она сильнее: разбирают ту диктовку, которую открыли, а не свежайшую.
            lastDictation: core.dictionaryDictation ?? controller.lastOriginal ?? history.items.first?.text,
            focus: $core.dictionaryFocus
        )
    }
}

/// Меню-бар вынесен в отдельную сцену ради `openWindow`: это значение окружения
/// доступно во вью и сценах, но не в теле `App`. Отсюда же открывается онбординг.
private struct MenuBarScene: Scene {
    @ObservedObject var core: AppCore
    @ObservedObject var controller: DictationController

    @Environment(\.openWindow) private var openWindow

    var body: some Scene {
        MenuBarExtra {
            MenuBarView(
                core: core,
                controller: controller,
                menu: core.menu,
                settings: core.settings,
                history: core.history,
                learner: core.learner,
                updates: UpdateController.shared
            )
        } label: {
            CrabGlyph(recording: isRecording, height: CrabGlyph.menuBarHeight)
        }
        .menuBarExtraStyle(.menu)
        // Карточка попросила показать текст целиком. Открыть окно сцены умеет только вью
        // (у `openWindow` нет другого дома), поэтому заявка едет сюда — и тем же путём,
        // что и остальные окна, иначе она всплывёт позади чужих. Гасит заявку само окно.
        .onChange(of: core.historyFocus) { _, text in
            guard text != nil else { return }
            WindowPresenter.shared.present(WindowID.history) {
                openWindow(id: WindowID.history)
            }
        }
        // Обновление сменило движок распознавания, и новую модель надо скачать. Окно
        // открывается тем же путём, что и онбординг, и по тем же причинам: сцены к первому
        // тику ещё только собираются, а всплыть позади чужих окон оно не должно.
        .onChange(of: core.needsModelUpdate, initial: true) { _, needs in
            guard needs else { return }
            Task { @MainActor in
                WindowPresenter.shared.present(WindowID.modelUpdate) {
                    openWindow(id: WindowID.modelUpdate)
                }
            }
        }
        .onChange(of: core.needsOnboarding, initial: true) { _, needs in
            guard needs else { return }
            // Следующим тиком: сцены окон к этому моменту зарегистрированы.
            // Флаг гасит сам онбординг при появлении — если окно почему-то не открылось,
            // попытка повторится на следующем запуске, а вручную его зовёт пункт меню.
            Task { @MainActor in
                WindowPresenter.shared.present(WindowID.onboarding) {
                    openWindow(id: WindowID.onboarding)
                }
            }
        }
    }

    private var isRecording: Bool {
        if case .recording = controller.state { return true }
        return false
    }
}
