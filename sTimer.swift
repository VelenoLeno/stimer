// sTimer — una finestra da condividere (solo timer) e un pannello di controllo.
// Compila con "Crea sTimer.command" (stessa cartella).

import SwiftUI
import AppKit
import Combine

// MARK: - Dati

struct Step: Identifiable, Codable, Equatable {
    var id = UUID()
    var name: String
    var seconds: Int
}

enum Ratio: String, CaseIterable, Identifiable, Codable {
    case wide = "16:9"
    case mac = "16:10"
    case ultra = "21:9"
    case classic = "4:3"
    case square = "1:1"
    case vertical = "9:16"

    var id: String { rawValue }

    var size: CGSize {
        switch self {
        case .wide: return CGSize(width: 16, height: 9)
        case .mac: return CGSize(width: 16, height: 10)
        case .ultra: return CGSize(width: 21, height: 9)
        case .classic: return CGSize(width: 4, height: 3)
        case .square: return CGSize(width: 1, height: 1)
        case .vertical: return CGSize(width: 9, height: 16)
        }
    }
}

// Finestra condivisa: Apple neutro.
enum Palette {
    static let ink = Color(red: 0.114, green: 0.114, blue: 0.122)       // #1D1D1F
    static let secondaryInk = Color(red: 0.525, green: 0.525, blue: 0.545) // #86868B
    static let accent = Color(red: 0.0, green: 0.478, blue: 1.0)        // #007AFF
    static let track = Color(red: 0.898, green: 0.898, blue: 0.918)     // #E5E5EA
}

// Pannello di controllo: colori di Simone (base Nothing).
enum Brand {
    static let ink = Color(red: 0.067, green: 0.067, blue: 0.067)        // #111111
    static let paper = Color(red: 0.961, green: 0.961, blue: 0.961)      // #F5F5F5
    static let signal = Color(red: 0.843, green: 0.098, blue: 0.129)     // #D71921
    static let neutral = Color(red: 0.533, green: 0.529, blue: 0.502)    // #888780
    static let soft = Color(red: 0.067, green: 0.067, blue: 0.067).opacity(0.08)
    static let nsPaper = NSColor(red: 0.961, green: 0.961, blue: 0.961, alpha: 1)
}

enum TimeText {
    static func format(_ time: TimeInterval) -> String {
        let total = Int(max(0, time).rounded(.up))
        return String(format: "%02d:%02d", total / 60, total % 60)
    }

    // "25" = 25 minuti · "1:30" o "1.30" = 1 minuto e 30 secondi
    static func parse(_ raw: String) -> Int? {
        let text = raw.trimmingCharacters(in: .whitespaces)
            .replacingOccurrences(of: ".", with: ":")
            .replacingOccurrences(of: ",", with: ":")
        guard !text.isEmpty else { return nil }
        let parts = text.split(separator: ":", omittingEmptySubsequences: false).map(String.init)
        if parts.count == 1, let minutes = Int(parts[0]), minutes >= 0 {
            return minutes * 60
        }
        if parts.count == 2,
           let minutes = Int(parts[0].isEmpty ? "0" : parts[0]),
           let seconds = Int(parts[1]),
           minutes >= 0, (0..<60).contains(seconds) {
            return minutes * 60 + seconds
        }
        return nil
    }
}

// MARK: - Motore

final class Engine: ObservableObject {
    @Published var steps: [Step] {
        didSet { stepsDidChange() }
    }
    @Published var ratio: Ratio {
        didSet { UserDefaults.standard.set(ratio.rawValue, forKey: "ratio") }
    }
    @Published private(set) var index = 0
    @Published private(set) var now = Date()
    @Published private(set) var endDate: Date?
    @Published private(set) var pausedRemaining: TimeInterval = 0
    @Published private(set) var started = false

    private var ticker: Timer?

    init() {
        if let data = UserDefaults.standard.data(forKey: "steps"),
           let saved = try? JSONDecoder().decode([Step].self, from: data), !saved.isEmpty {
            steps = saved
        } else {
            steps = [Step(name: "Studio", seconds: 25 * 60), Step(name: "Pausa", seconds: 5 * 60)]
        }
        ratio = Ratio(rawValue: UserDefaults.standard.string(forKey: "ratio") ?? "") ?? .wide
        load(0, autostart: false)
    }

    // Stato

    var current: Step { steps[min(index, steps.count - 1)] }
    var total: TimeInterval { TimeInterval(current.seconds) }
    var isRunning: Bool { endDate != nil }
    var hasNext: Bool { index < steps.count - 1 }
    var isFinished: Bool { started && !isRunning && pausedRemaining <= 0 }

    var remaining: TimeInterval {
        guard let endDate else { return pausedRemaining }
        return max(0, endDate.timeIntervalSince(now))
    }

    var progress: Double {
        guard total > 0 else { return 0 }
        return min(1, max(0, 1 - remaining / total))
    }

    // Azioni

    func playPause() {
        if isRunning { pause() } else { start() }
    }

    func next() {
        guard hasNext else { return }
        load(index + 1, autostart: true)
    }

    func restart() {
        load(0, autostart: false)
    }

    func select(_ id: Step.ID) {
        guard let i = steps.firstIndex(where: { $0.id == id }) else { return }
        load(i, autostart: false)
    }

    func addStep() {
        let last = steps.last
        steps.append(Step(name: "", seconds: last?.seconds ?? 25 * 60))
    }

    func duplicate(_ id: Step.ID) {
        guard let i = steps.firstIndex(where: { $0.id == id }) else { return }
        var copy = steps[i]
        copy.id = UUID()
        var updated = steps
        updated.insert(copy, at: i + 1)
        replaceSteps(updated)
    }

    func move(_ id: Step.ID, by offset: Int) {
        guard let i = steps.firstIndex(where: { $0.id == id }) else { return }
        let target = i + offset
        guard steps.indices.contains(target) else { return }
        var updated = steps
        updated.swapAt(i, target)
        replaceSteps(updated)
    }

    func remove(_ id: Step.ID) {
        guard steps.count > 1, let i = steps.firstIndex(where: { $0.id == id }) else { return }
        var updated = steps
        updated.remove(at: i)
        if i == index {
            index = min(i, updated.count - 1)
            steps = updated
            load(index, autostart: false)
        } else {
            replaceSteps(updated)
        }
    }

    // Cambia l'elenco tenendo selezionato lo stesso timer.
    private func replaceSteps(_ updated: [Step]) {
        let currentID = current.id
        if let newIndex = updated.firstIndex(where: { $0.id == currentID }) { index = newIndex }
        steps = updated
    }

    // Interno

    private func load(_ i: Int, autostart: Bool) {
        stopTicker()
        index = max(0, min(i, steps.count - 1))
        endDate = nil
        started = false
        pausedRemaining = TimeInterval(steps[index].seconds)
        now = Date()
        if autostart { start() }
    }

    private func start() {
        guard !isRunning, pausedRemaining > 0 else { return }
        started = true
        now = Date()
        endDate = now.addingTimeInterval(pausedRemaining)
        let timer = Timer(timeInterval: 1.0 / 60.0, repeats: true) { [weak self] _ in
            self?.tick()
        }
        RunLoop.main.add(timer, forMode: .common)
        ticker = timer
    }

    private func pause() {
        guard isRunning else { return }
        now = Date()
        pausedRemaining = remaining
        endDate = nil
        stopTicker()
    }

    private func tick() {
        now = Date()
        if let endDate, endDate <= now {
            // Fine: nessun suono, resta a 00:00 finché non premi Avanti.
            pausedRemaining = 0
            self.endDate = nil
            stopTicker()
        }
    }

    private func stopTicker() {
        ticker?.invalidate()
        ticker = nil
    }

    private func stepsDidChange() {
        if let data = try? JSONEncoder().encode(steps) {
            UserDefaults.standard.set(data, forKey: "steps")
        }
        if index >= steps.count { index = steps.count - 1 }
        // Se il timer attuale non è ancora partito, prende subito la nuova durata.
        if !started && !isRunning {
            pausedRemaining = TimeInterval(steps[index].seconds)
        }
    }
}

// MARK: - Finestra da condividere

struct DisplayView: View {
    @ObservedObject var engine: Engine

    var body: some View {
        GeometryReader { geo in
            let size = min(geo.size.width * 0.24, geo.size.height * 0.36)
            let barWidth = min(geo.size.width * 0.72, size * 3.2)
            VStack(spacing: 0) {
                if !engine.current.name.isEmpty {
                    Text(engine.current.name)
                        .font(.system(size: max(12, size * 0.2), weight: .medium))
                        .foregroundColor(Palette.secondaryInk)
                        .lineLimit(1)
                        .padding(.bottom, size * 0.08)
                }
                Text(TimeText.format(engine.remaining))
                    .font(.system(size: size, weight: .light).monospacedDigit())
                    .foregroundColor(Palette.ink)
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                ProgressBar(progress: engine.progress)
                    .frame(width: barWidth, height: max(4, size * 0.045))
                    .padding(.top, size * 0.22)
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .background(Color.white)
        .ignoresSafeArea()
    }
}

struct ProgressBar: View {
    var progress: Double
    var fill: Color = Palette.accent
    var track: Color = Palette.track

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(track)
                Capsule().fill(fill)
                    .frame(width: geo.size.width * progress)
            }
        }
    }
}

// MARK: - Pannello di controllo

struct PanelView: View {
    @ObservedObject var engine: Engine

    var body: some View {
        GeometryReader { geo in
            // top = altezza reale della barra con i pallini; logo e nome vanno su quella riga.
            let top = geo.safeAreaInsets.top
            let w = geo.size.width
            let h = geo.size.height
            let mini = w < 300 || h < 270
            VStack(spacing: 0) {
                header(width: w)
                    .frame(height: max(top, 28))
                if mini {
                    miniControls(width: w, height: h)
                } else if w >= 660 {
                    wideControls(width: w)
                } else {
                    stackedControls(width: w)
                }
            }
            .frame(width: w, height: h + top, alignment: .top)
            .ignoresSafeArea(.container, edges: .top)
        }
        .background(Brand.paper.ignoresSafeArea())
        .tint(Brand.signal)
        .accentColor(Brand.signal)
        .frame(minWidth: 220, minHeight: 110)
    }

    // Logo nella riga dei tasti della finestra: non ruba spazio.
    private func header(width: CGFloat) -> some View {
        HStack(spacing: 7) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 18, height: 18)
            if width >= 230 {
                Text("sTimer")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(Brand.ink)
            }
            Spacer(minLength: 0)
        }
        .padding(.leading, 84)
    }

    // Finestra larga: sezioni affiancate.
    // Da 920 punti: timer | sequenza | formato. Sotto: timer a sinistra, sequenza e formato a destra.
    private func wideControls(width: CGFloat) -> some View {
        let threeColumns = width >= 920
        return HStack(alignment: .top, spacing: 0) {
            statusCard(width: 300)
                .padding(.top, 6)
                .frame(width: 340)
            Form {
                Section("Sequenza") { sequenceRows }
                if !threeColumns { formatSection }
            }
            .formStyle(.grouped)
            .scrollContentBackground(.hidden)
            .frame(minWidth: 300, maxWidth: 520)
            if threeColumns {
                Form { formatSection }
                    .formStyle(.grouped)
                    .scrollContentBackground(.hidden)
                    .frame(width: 260)
            }
        }
        .frame(maxWidth: .infinity)
    }

    private var formatSection: some View {
        Section("Finestra condivisa") {
            RatioSelector(selection: $engine.ratio)
        }
    }

    // Finestra stretta: timer fisso in alto, sequenza e formato scorrono sotto.
    private func stackedControls(width: CGFloat) -> some View {
        VStack(spacing: 0) {
            statusCard(width: min(width - 40, 380))
                .padding(.top, 6)
            Form {
                Section("Sequenza") { sequenceRows }
                formatSection
            }
            .formStyle(.grouped)
            .scrollContentBackground(.hidden)
        }
    }

    @ViewBuilder
    private var sequenceRows: some View {
        ForEach($engine.steps) { $step in
            StepRow(engine: engine, step: $step)
        }
        Button {
            engine.addStep()
        } label: {
            Label("Aggiungi timer", systemImage: "plus")
        }
        .buttonStyle(.borderless)
        .foregroundColor(Brand.ink)
    }

    // Il riquadro del timer ha una larghezza fissa: non si allunga con la finestra.
    private func statusCard(width: CGFloat) -> some View {
        status(width: width)
            .frame(width: width)
            .background(RoundedRectangle(cornerRadius: 10).fill(Color.white))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(Brand.ink.opacity(0.08), lineWidth: 1))
    }

    private func status(width: CGFloat) -> some View {
        VStack(spacing: 10) {
            Text(statusLine)
                .font(.callout)
                .foregroundColor(Brand.neutral)
                .lineLimit(1)
            Text(TimeText.format(engine.remaining))
                .font(.system(size: min(46, width * 0.16), weight: .light).monospacedDigit())
                .foregroundColor(Brand.ink)
                .lineLimit(1)
            ProgressBar(progress: engine.progress, fill: Brand.signal, track: Brand.soft)
                .frame(height: 5)
                .padding(.horizontal, 20)
            transport(play: 52, side: 40, spacing: 30, showRestart: true)
                .padding(.top, 4)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 16)
    }

    // Finestra piccola: una riga sola con tempo e tasti, più la barra.
    private func miniControls(width: CGFloat, height: CGFloat) -> some View {
        VStack(spacing: 8) {
            Spacer(minLength: 0)
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 1) {
                    if height >= 150 && width >= 240 {
                        Text(statusLine)
                            .font(.caption)
                            .foregroundColor(Brand.neutral)
                            .lineLimit(1)
                    }
                    Text(TimeText.format(engine.remaining))
                        .font(.system(size: max(20, min(34, width * 0.13, height * 0.3)), weight: .light).monospacedDigit())
                        .foregroundColor(Brand.ink)
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                }
                .layoutPriority(1)
                Spacer(minLength: 4)
                transport(play: 36, side: 30, spacing: 8, showRestart: width >= 290)
            }
            ProgressBar(progress: engine.progress, fill: Brand.signal, track: Brand.soft)
                .frame(height: 4)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14)
        .padding(.bottom, 12)
    }

    private func transport(play: CGFloat, side: CGFloat, spacing: CGFloat, showRestart: Bool) -> some View {
        HStack(spacing: spacing) {
            if showRestart {
                RoundIcon(symbol: "arrow.counterclockwise", help: "Ricomincia dal primo timer", size: side) {
                    engine.restart()
                }
            }
            Button(action: engine.playPause) {
                Image(systemName: engine.isRunning ? "pause.fill" : "play.fill")
                    .font(.system(size: play * 0.38, weight: .semibold))
                    .foregroundColor(Brand.paper)
                    .frame(width: play, height: play)
                    .background(Circle().fill(Brand.ink))
            }
            .buttonStyle(PressStyle())
            .disabled(engine.remaining <= 0)
            .opacity(engine.remaining <= 0 ? 0.35 : 1)
            .help(engine.isRunning ? "Pausa" : "Avvia")
            RoundIcon(symbol: "forward.end.fill",
                      help: "Avanti: passa al prossimo timer",
                      highlighted: engine.isFinished && engine.hasNext,
                      size: side) {
                engine.next()
            }
            .disabled(!engine.hasNext)
            .opacity(engine.hasNext ? 1 : 0.35)
        }
    }

    private var statusLine: String {
        let name = engine.current.name.isEmpty ? "Timer" : engine.current.name
        return "\(name) · \(engine.index + 1) di \(engine.steps.count)"
    }
}

struct StepRow: View {
    @ObservedObject var engine: Engine
    @Binding var step: Step

    private var position: Int { (engine.steps.firstIndex(where: { $0.id == step.id }) ?? 0) + 1 }
    private var isCurrent: Bool { engine.current.id == step.id }

    var body: some View {
        HStack(spacing: 10) {
            Button {
                engine.select(step.id)
            } label: {
                Text("\(position)")
                    .font(.system(size: 11, weight: .semibold).monospacedDigit())
                    .foregroundColor(isCurrent ? .white : Brand.neutral)
                    .frame(width: 20, height: 20)
                    .background(Circle().fill(isCurrent ? Brand.signal : Brand.soft))
            }
            .buttonStyle(PressStyle())
            .help("Vai a questo timer")

            TextField("Nome", text: $step.name, prompt: Text("Senza nome"))
                .textFieldStyle(.plain)
                .labelsHidden()
                .foregroundColor(Brand.ink)

            DurationField(seconds: $step.seconds)
                .frame(width: 64)
                .foregroundColor(Brand.ink)

            Button {
                engine.remove(step.id)
            } label: {
                Image(systemName: "minus.circle.fill")
                    .foregroundColor(Brand.neutral)
            }
            .buttonStyle(.borderless)
            .disabled(engine.steps.count == 1)
            .opacity(engine.steps.count == 1 ? 0.3 : 1)
            .help("Elimina")
        }
        .contextMenu {
            Button("Duplica") { engine.duplicate(step.id) }
            Button("Sposta su") { engine.move(step.id, by: -1) }
            Button("Sposta giù") { engine.move(step.id, by: 1) }
            Divider()
            Button("Elimina") { engine.remove(step.id) }
                .disabled(engine.steps.count == 1)
        }
    }
}

struct DurationField: View {
    @Binding var seconds: Int
    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        TextField("Durata", text: $text, prompt: Text("00:00"))
            .textFieldStyle(.plain)
            .labelsHidden()
            .multilineTextAlignment(.trailing)
            .font(.body.monospacedDigit())
            .focused($focused)
            .onSubmit(commit)
            .onAppear { text = TimeText.format(TimeInterval(seconds)) }
            .onChange(of: focused) { isFocused in
                if !isFocused { commit() }
            }
            .onChange(of: seconds) { newValue in
                if !focused { text = TimeText.format(TimeInterval(newValue)) }
            }
    }

    private func commit() {
        if let value = TimeText.parse(text), value > 0 {
            seconds = value
        }
        text = TimeText.format(TimeInterval(seconds))
    }
}

// Tasti dei formati in griglia: righe e colonne si adattano allo spazio.
// Ogni tasto mostra la forma del formato. Quello scelto è nero.
struct RatioSelector: View {
    @Binding var selection: Ratio

    private let columns = [GridItem(.adaptive(minimum: 62, maximum: 120), spacing: 6)]

    var body: some View {
        LazyVGrid(columns: columns, spacing: 6) {
            ForEach(Ratio.allCases) { ratio in
                RatioTile(ratio: ratio, selected: ratio == selection) {
                    selection = ratio
                }
            }
        }
        .padding(.vertical, 2)
    }
}

struct RatioTile: View {
    var ratio: Ratio
    var selected: Bool
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 6) {
                shape
                    .frame(width: 26, height: 26)
                Text(ratio.rawValue)
                    .font(.system(size: 12, weight: .medium).monospacedDigit())
            }
            .foregroundColor(selected ? Brand.paper : Brand.ink)
            .frame(maxWidth: .infinity, minHeight: 58)
            .background(RoundedRectangle(cornerRadius: 8).fill(selected ? Brand.ink : Brand.soft))
            .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
        .help("Finestra condivisa in \(ratio.rawValue)")
    }

    // Rettangolo con le proporzioni del formato, dentro un quadrato di 26 punti.
    private var shape: some View {
        let s = ratio.size
        let box: CGFloat = 24
        let w = s.width >= s.height ? box : box * s.width / s.height
        let h = s.width >= s.height ? box * s.height / s.width : box
        return RoundedRectangle(cornerRadius: 2.5)
            .stroke(lineWidth: 1.5)
            .frame(width: w, height: h)
    }
}

struct RoundIcon: View {
    var symbol: String
    var help: String
    var highlighted = false
    var size: CGFloat = 40
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: size * 0.38, weight: .semibold))
                .foregroundColor(highlighted ? .white : Brand.ink)
                .frame(width: size, height: size)
                .background(Circle().fill(highlighted ? Brand.signal : Brand.soft))
        }
        .buttonStyle(PressStyle())
        .help(help)
    }
}

struct PressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.opacity(configuration.isPressed ? 0.55 : 1)
    }
}

// MARK: - App e finestre

final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private let engine = Engine()
    private var displayWindow: NSWindow?
    private var panelWindow: NSWindow?
    private var ratioObserver: AnyCancellable?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.appearance = NSAppearance(named: .aqua) // sempre chiara
        NSApp.mainMenu = makeMenu()

        let display = makeDisplayWindow()
        displayWindow = display
        let panel = makePanelWindow()
        panelWindow = panel

        apply(engine.ratio, animate: false)
        // Ridimensiona dopo che il clic è finito, senza bloccare il pannello.
        ratioObserver = engine.$ratio.dropFirst().removeDuplicates().sink { [weak self] ratio in
            DispatchQueue.main.async { self?.apply(ratio, animate: true) }
        }

        display.orderFront(nil)
        panel.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    // Chiudere il pannello chiude l'app: la finestra condivisa non ha tasti.
    func windowWillClose(_ notification: Notification) {
        if (notification.object as? NSWindow) === panelWindow {
            NSApp.terminate(nil)
        }
    }

    private func makeDisplayWindow() -> NSWindow {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 768, height: 432),
            styleMask: [.titled, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.title = "sTimer"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isMovableByWindowBackground = true
        window.backgroundColor = .white
        window.isReleasedWhenClosed = false
        for kind in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
            window.standardWindowButton(kind)?.isHidden = true
        }
        let hosting = NSHostingView(rootView: DisplayView(engine: engine))
        if #available(macOS 13.0, *) { hosting.sizingOptions = [] }
        window.contentView = hosting
        window.center()
        window.setFrameAutosaveName("sTimerDisplay")
        return window
    }

    private func makePanelWindow() -> NSWindow {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 400, height: 640),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.title = "Controlli sTimer"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.backgroundColor = Brand.nsPaper
        window.isReleasedWhenClosed = false
        window.delegate = self
        let hosting = NSHostingView(rootView: PanelView(engine: engine))
        if #available(macOS 13.0, *) { hosting.sizingOptions = [] }
        window.contentView = hosting
        window.contentMinSize = NSSize(width: 220, height: 110)
        if let display = displayWindow {
            let f = display.frame
            window.setFrameTopLeftPoint(NSPoint(x: f.maxX + 24, y: f.maxY))
        } else {
            window.center()
        }
        window.setFrameAutosaveName("sTimerPanel")
        return window
    }

    // Cambia il rapporto della finestra condivisa tenendo uguale il lato lungo.
    // La finestra non ha barra del titolo visibile: le proporzioni valgono per tutta la finestra,
    // cioè esattamente per quello che si vede in condivisione.
    private func apply(_ ratio: Ratio, animate: Bool) {
        guard let window = displayWindow else { return }
        let shape = ratio.size
        let landscape = shape.width >= shape.height
        let old = window.frame
        var long = max(old.width, old.height)
        if let visible = (window.screen ?? NSScreen.main)?.visibleFrame {
            long = min(long, landscape ? visible.width * 0.9 : visible.height * 0.9)
        }
        let size = landscape
            ? NSSize(width: long.rounded(), height: (long * shape.height / shape.width).rounded())
            : NSSize(width: (long * shape.width / shape.height).rounded(), height: long.rounded())

        window.aspectRatio = NSSize(width: shape.width, height: shape.height)
        let minLong: CGFloat = 320
        window.minSize = landscape
            ? NSSize(width: minLong, height: minLong * shape.height / shape.width)
            : NSSize(width: minLong * shape.width / shape.height, height: minLong)

        let frame = NSRect(x: (old.midX - size.width / 2).rounded(),
                           y: (old.midY - size.height / 2).rounded(),
                           width: size.width, height: size.height)
        guard frame != old else { return }
        if animate {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.2
                window.animator().setFrame(frame, display: true)
            }
        } else {
            window.setFrame(frame, display: true)
        }
    }

    @objc private func showDisplay() { displayWindow?.orderFront(nil) }
    @objc private func showPanel() { panelWindow?.makeKeyAndOrderFront(nil) }

    private func makeMenu() -> NSMenu {
        let main = NSMenu()

        let appItem = NSMenuItem()
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "Esci da sTimer", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu
        main.addItem(appItem)

        let editItem = NSMenuItem()
        let editMenu = NSMenu(title: "Modifica")
        editMenu.addItem(withTitle: "Annulla", action: Selector(("undo:")), keyEquivalent: "z")
        editMenu.addItem(NSMenuItem.separator())
        editMenu.addItem(withTitle: "Taglia", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "Copia", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "Incolla", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "Seleziona tutto", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = editMenu
        main.addItem(editItem)

        let windowItem = NSMenuItem()
        let windowMenu = NSMenu(title: "Finestra")
        let panelItem = NSMenuItem(title: "Pannello di controllo", action: #selector(showPanel), keyEquivalent: "1")
        panelItem.target = self
        let displayItem = NSMenuItem(title: "Finestra del timer", action: #selector(showDisplay), keyEquivalent: "2")
        displayItem.target = self
        windowMenu.addItem(panelItem)
        windowMenu.addItem(displayItem)
        windowMenu.addItem(NSMenuItem.separator())
        windowMenu.addItem(withTitle: "Chiudi", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        windowItem.submenu = windowMenu
        main.addItem(windowItem)

        return main
    }
}

@main
enum STimerApp {
    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.regular)
        app.run()
    }
}
