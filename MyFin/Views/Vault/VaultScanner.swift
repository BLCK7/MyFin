import SwiftUI
import VisionKit
import Vision
import PhotosUI

enum VaultScanTarget {
    case card, document

    init?(kind: VaultKind) {
        switch kind {
        case .bankCard: self = .card
        case .idCard, .passport: self = .document
        default: return nil
        }
    }
}

struct ScannedField: Identifiable, Equatable {
    var label: String
    var value: String
    var id: String { label }
}

/// What a scan found, ready to drop into the editor's fields (by label prefix).
struct VaultScanOutcome {
    var fields: [ScannedField] = []
    var title: String?
    var expiry: Date?
    var images: [Data] = []

    var isEmpty: Bool { fields.isEmpty }

    static func from(card r: CardScanResult) -> VaultScanOutcome {
        var o = VaultScanOutcome()
        if let n = r.number {
            o.fields.append(ScannedField(label: "Karta raqami", value: VaultText.grouped(n)))
            o.title = "\(r.bank ?? r.network ?? "Karta") ·\(n.suffix(4))"
        }
        if let e = r.expiry {
            o.fields.append(ScannedField(label: "Amal qilish muddati", value: e))
            o.expiry = cardExpiryDate(e)
        }
        if let h = r.holder { o.fields.append(ScannedField(label: "Karta egasi", value: h)) }
        if let b = r.bank { o.fields.append(ScannedField(label: "Bank", value: b)) }
        if let n = r.network { o.fields.append(ScannedField(label: "To'lov tizimi", value: n)) }
        return o
    }

    static func from(document r: DocumentScanResult, kind: VaultKind) -> VaultScanOutcome {
        var o = VaultScanOutcome()
        if let n = r.fullName {
            o.fields.append(ScannedField(label: "F.I.Sh.", value: n))
            o.title = "\(kind.title) — \(r.surname ?? n)"
        }
        if let n = r.documentNumber { o.fields.append(ScannedField(label: "Seriya va raqam", value: n)) }
        if let p = r.pinfl { o.fields.append(ScannedField(label: "JShShIR", value: p)) }
        if let b = r.birthDate { o.fields.append(ScannedField(label: "Tug'ilgan sana", value: b)) }
        if let i = r.issueDate { o.fields.append(ScannedField(label: "Berilgan sana", value: i)) }
        if let e = r.expiryDate {
            o.fields.append(ScannedField(label: "Amal qilish muddati", value: e))
            let f = DateFormatter()
            f.locale = Locale(identifier: "en_US_POSIX")
            f.dateFormat = "dd.MM.yyyy"
            o.expiry = f.date(from: e)
        }
        return o
    }

    /// "12/28" → 31 Dec 2028: a card works to the end of its month.
    static func cardExpiryDate(_ mmyy: String) -> Date? {
        let p = mmyy.split(separator: "/")
        guard p.count == 2, let m = Int(p[0]), let y = Int(p[1]) else { return nil }
        var c = DateComponents()
        c.year = 2000 + y; c.month = m; c.day = 1
        let cal = Calendar(identifier: .gregorian)
        guard let first = cal.date(from: c), let next = cal.date(byAdding: .month, value: 1, to: first) else { return nil }
        return cal.date(byAdding: .day, value: -1, to: next)
    }
}

enum VaultOCR {
    /// Reads a still photo carefully (accurate Vision, rows rebuilt) and returns its lines.
    static func lines(from data: Data) async -> [String] {
        let r = await ImageReader.read(data)
        return r.text.components(separatedBy: "\n").filter { !$0.isEmpty }
    }

    static func outcome(fromPhoto data: Data, kind: VaultKind) async -> VaultScanOutcome {
        let lines = await lines(from: data)
        switch VaultScanTarget(kind: kind) {
        case .card:
            var v = CardScanVoter()
            v.add(lines, weight: 2)
            return .from(card: v.result)
        case .document:
            var v = DocumentScanVoter()
            v.add(lines)
            return .from(document: v.result(minVotes: 1), kind: kind)
        case nil:
            return VaultScanOutcome()
        }
    }
}

struct VaultScanSheet: View {
    let kind: VaultKind
    var onDone: (VaultScanOutcome) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var cardVoter = CardScanVoter()
    @State private var docVoter = DocumentScanVoter()
    @State private var outcome = VaultScanOutcome()
    @State private var captured: [Data] = []
    @State private var captureTick = 0
    @State private var reading = false

    private var target: VaultScanTarget { VaultScanTarget(kind: kind) ?? .card }

    var body: some View {
        NavigationStack {
            ZStack(alignment: .bottom) {
                Color.black.ignoresSafeArea()
                LiveTextScanner(captureTick: captureTick, onLines: add, onPhoto: addPhoto)
                    .ignoresSafeArea()
                panel
            }
            .navigationTitle(target == .card ? "Kartani skanerlash" : "Hujjatni skanerlash")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Bekor") { dismiss() } }
            }
        }
    }

    private var hint: String {
        switch target {
        case .card:
            return "Kartani ramkaga to'liq sig'diring. Raqam orqa tomonda bo'lsa, kartani aylantiring — ikki tomon birlashtiriladi."
        case .document:
            return kind == .passport
                ? "Pasportning rasmli sahifasini, ayniqsa pastdagi ikki qatorli kodni ko'rsating."
                : "ID kartaning orqa tomonidagi uch qatorli kodni (MRZ) ko'rsating, so'ng old tomonini."
        }
    }

    private var panel: some View {
        VStack(alignment: .leading, spacing: 10) {
            if outcome.isEmpty {
                Label(hint, systemImage: "viewfinder").font(.footnote)
            } else {
                ForEach(outcome.fields) { f in
                    HStack {
                        Image(systemName: "checkmark.circle.fill").foregroundStyle(Palette.income)
                        Text(f.label).font(.caption).foregroundStyle(.secondary)
                        Spacer()
                        Text(f.value).font(.callout.monospaced().weight(.semibold)).lineLimit(1).minimumScaleFactor(0.7)
                    }
                }
            }
            HStack(spacing: 10) {
                Button {
                    captureTick += 1
                } label: {
                    Label(reading ? "O'qilmoqda…" : "Suratga olish", systemImage: "camera.fill").frame(maxWidth: .infinity)
                }
                .buttonStyle(.glass)
                .disabled(reading)
                Button {
                    var o = outcome
                    o.images = captured
                    onDone(o)
                    dismiss()
                } label: {
                    Label("Qo'llash", systemImage: "checkmark").frame(maxWidth: .infinity)
                }
                .buttonStyle(.glassProminent)
                .disabled(outcome.isEmpty)
            }
            .controlSize(.large)
        }
        .padding(16)
        .glassEffect(.regular, in: .rect(cornerRadius: 24))
        .padding()
    }

    private func add(_ lines: [String]) {
        switch target {
        case .card:
            cardVoter.add(lines)
            outcome = .from(card: cardVoter.result)
        case .document:
            docVoter.add(lines)
            outcome = .from(document: docVoter.result(), kind: kind)
        }
    }

    private func addPhoto(_ data: Data) {
        reading = true
        Task {
            let lines = await VaultOCR.lines(from: data)
            switch target {
            case .card:
                cardVoter.add(lines, weight: 2)
                outcome = .from(card: cardVoter.result)
            case .document:
                docVoter.add(lines)
                docVoter.add(lines)
                outcome = .from(document: docVoter.result(), kind: kind)
            }
            if let jpg = ImageTools.compress(data) { captured.append(jpg) }
            reading = false
            Haptics.tap()
        }
    }
}

/// Live camera text: every update is turned into rows (top to bottom, left to right) and handed on.
struct LiveTextScanner: UIViewControllerRepresentable {
    var captureTick: Int
    var onLines: ([String]) -> Void
    var onPhoto: (Data) -> Void

    static var isAvailable: Bool { DataScannerViewController.isSupported && DataScannerViewController.isAvailable }

    func makeCoordinator() -> Coordinator { Coordinator(onLines: onLines, onPhoto: onPhoto) }

    func makeUIViewController(context: Context) -> DataScannerViewController {
        let vc = DataScannerViewController(recognizedDataTypes: [.text()],
                                           qualityLevel: .accurate,
                                           recognizesMultipleItems: true,
                                           isHighFrameRateTrackingEnabled: false,
                                           isHighlightingEnabled: true)
        vc.delegate = context.coordinator
        return vc
    }

    func updateUIViewController(_ vc: DataScannerViewController, context: Context) {
        let c = context.coordinator
        if !c.started {
            c.started = true
            try? vc.startScanning()
        }
        if captureTick != c.lastTick {
            c.lastTick = captureTick
            Task { @MainActor in
                if let image = try? await vc.capturePhoto(), let data = image.jpegData(compressionQuality: 0.92) {
                    c.onPhoto(data)
                }
            }
        }
    }

    static func dismantleUIViewController(_ vc: DataScannerViewController, coordinator: Coordinator) {
        vc.stopScanning()
    }

    @MainActor
    final class Coordinator: NSObject, DataScannerViewControllerDelegate {
        let onLines: ([String]) -> Void
        let onPhoto: (Data) -> Void
        var started = false
        var lastTick = 0
        private var last = Date.distantPast

        init(onLines: @escaping ([String]) -> Void, onPhoto: @escaping (Data) -> Void) {
            self.onLines = onLines
            self.onPhoto = onPhoto
        }

        func dataScanner(_ dataScanner: DataScannerViewController, didAdd addedItems: [RecognizedItem], allItems: [RecognizedItem]) {
            emit(allItems)
        }

        func dataScanner(_ dataScanner: DataScannerViewController, didUpdate updatedItems: [RecognizedItem], allItems: [RecognizedItem]) {
            emit(allItems)
        }

        private func emit(_ items: [RecognizedItem]) {
            // A frame every quarter second is plenty for voting and keeps the UI calm.
            guard Date().timeIntervalSince(last) > 0.25 else { return }
            last = Date()
            var boxes: [(text: String, x: CGFloat, y: CGFloat, h: CGFloat)] = []
            for item in items {
                guard case .text(let t) = item else { continue }
                let b = t.bounds
                let minY = min(b.topLeft.y, b.topRight.y), maxY = max(b.bottomLeft.y, b.bottomRight.y)
                let parts = t.transcript.components(separatedBy: .newlines).filter { !$0.isEmpty }
                let h = max((maxY - minY) / CGFloat(max(parts.count, 1)), 1)
                for (i, p) in parts.enumerated() {
                    boxes.append((p, min(b.topLeft.x, b.bottomLeft.x), minY + h * (CGFloat(i) + 0.5), h))
                }
            }
            boxes.sort { $0.y < $1.y }
            var rows: [[(text: String, x: CGFloat, y: CGFloat, h: CGFloat)]] = []
            for b in boxes {
                if let ref = rows.last?.first, abs(ref.y - b.y) < min(ref.h, b.h) * 0.6 {
                    rows[rows.count - 1].append(b)
                } else {
                    rows.append([b])
                }
            }
            let lines = rows.map { $0.sorted { $0.x < $1.x }.map(\.text).joined(separator: " ") }
            onLines(lines)
        }
    }
}
