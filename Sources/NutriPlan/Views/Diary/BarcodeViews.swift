import SwiftUI
import VisionKit
import NutriPlanCore

/// Barcode → exact label data: the user's catalog first, then Open Food Facts. The camera
/// scanner needs a real iPhone; the code can always be typed.
struct BarcodeView: View {
    @Environment(DiaryModel.self) private var diary
    var onFound: (DiaryItem) -> Void
    @State private var code = ""
    @State private var searching = false
    @State private var notFound: String?

    var body: some View {
        Form {
            if BarcodeScanner.isAvailable {
                Section {
                    BarcodeScanner { scanned in
                        guard !searching, scanned != code else { return }
                        code = scanned
                        search()
                    }
                    .frame(height: 220)
                    .listRowInsets(EdgeInsets())
                }
            }
            Section {
                HStack {
                    TextField(L("nutriplan.diary.barcodePlaceholder"), text: $code)
                        .keyboardType(.numberPad)
                    if searching { ProgressView() } else {
                        Button(L("nutriplan.diary.find")) { search() }
                            .disabled(code.filter(\.isNumber).count < 8)
                    }
                }
            } footer: {
                VStack(alignment: .leading, spacing: 4) {
                    if let notFound { Text(notFound).foregroundStyle(Color.nutriWarning) }
                    Text(L("nutriplan.diary.barcodeFooter"))
                }
            }
        }
        .navigationTitle(L("nutriplan.diary.barcode"))
        .navigationBarTitleDisplayMode(.inline)
    }

    private func search() {
        searching = true
        notFound = nil
        Task {
            let item = await diary.lookup(barcode: code)
            searching = false
            if let item {
                onFound(item)
            } else {
                notFound = L("nutriplan.diary.barcodeNotFound")
            }
        }
    }
}

/// VisionKit live barcode scanner (EAN/UPC), reporting the first code it recognizes.
struct BarcodeScanner: UIViewControllerRepresentable {
    var onCode: (String) -> Void

    static var isAvailable: Bool { DataScannerViewController.isSupported && DataScannerViewController.isAvailable }

    func makeUIViewController(context: Context) -> DataScannerViewController {
        let controller = DataScannerViewController(recognizedDataTypes: [.barcode(symbologies: [.ean13, .ean8, .upce, .code128])],
                                                   qualityLevel: .balanced, recognizesMultipleItems: false,
                                                   isHighFrameRateTrackingEnabled: false, isHighlightingEnabled: true)
        controller.delegate = context.coordinator
        try? controller.startScanning()
        return controller
    }

    func updateUIViewController(_ controller: DataScannerViewController, context: Context) {}

    static func dismantleUIViewController(_ controller: DataScannerViewController, coordinator: Coordinator) {
        controller.stopScanning()
    }

    func makeCoordinator() -> Coordinator { Coordinator(onCode: onCode) }

    final class Coordinator: NSObject, DataScannerViewControllerDelegate {
        let onCode: (String) -> Void
        init(onCode: @escaping (String) -> Void) { self.onCode = onCode }

        func dataScanner(_ dataScanner: DataScannerViewController, didAdd addedItems: [RecognizedItem], allItems: [RecognizedItem]) {
            for item in addedItems {
                if case .barcode(let barcode) = item, let value = barcode.payloadStringValue {
                    onCode(value)
                    return
                }
            }
        }
    }
}

/// A saved record opened from the day list.
struct DiaryEntryScreen: View {
    @Environment(DiaryModel.self) private var diary
    @Environment(\.dismiss) private var dismiss
    var entryID: Int64

    var body: some View {
        if let entry = diary.entries.first(where: { $0.id == entryID }) {
            EntryEditorView(entry: entry, pendingPhoto: nil) { dismiss() }
                .id(entry)
        } else {
            ContentUnavailableView(L("nutriplan.diary.entryMissing"), systemImage: "fork.knife")
        }
    }
}
