import Photos
import SwiftUI
import UIKit

/// What happened to a finished file. Each ending is reported for what it is.
enum Delivery: Equatable {
    case savedToPhotos, savedToFiles, handedTo(String?), cancelled, refused, failed
}

enum PhotoSaver {
    /// Asks only to add videos, never to see the library.
    static func save(_ url: URL) async -> Delivery {
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard status == .authorized || status == .limited else { return .refused }
        do {
            try await PHPhotoLibrary.shared().performChanges {
                let options = PHAssetResourceCreationOptions()
                options.originalFilename = url.lastPathComponent
                PHAssetCreationRequest.forAsset().addResource(with: .video, fileURL: url, options: options)
            }
            return .savedToPhotos
        } catch { return .failed }
    }
}

struct ShareSheet: UIViewControllerRepresentable {
    let url: URL
    let done: (Delivery) -> Void

    func makeUIViewController(context: Context) -> UIActivityViewController {
        let controller = UIActivityViewController(activityItems: [url], applicationActivities: nil)
        controller.completionWithItemsHandler = { activity, isDone, _, error in
            if error != nil {
                done(.failed)
            } else if !isDone {
                done(.cancelled)
            } else {
                done(activity == .saveToCameraRoll ? .savedToPhotos : .handedTo(activity.flatMap(Self.name)))
            }
        }
        return controller
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}

    private static func name(of activity: UIActivity.ActivityType) -> String? {
        switch activity {
        case .airDrop: "AirDrop"
        case .message: "Messages"
        case .mail: "Mail"
        default: nil
        }
    }
}

struct FileSaver: UIViewControllerRepresentable {
    let url: URL
    let done: (Delivery) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(done: done) }

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let picker = UIDocumentPickerViewController(forExporting: [url], asCopy: true)
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ picker: UIDocumentPickerViewController, context: Context) {}

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        let done: (Delivery) -> Void
        init(done: @escaping (Delivery) -> Void) { self.done = done }
        func documentPicker(_ picker: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) { done(.savedToFiles) }
        func documentPickerWasCancelled(_ picker: UIDocumentPickerViewController) { done(.cancelled) }
    }
}
