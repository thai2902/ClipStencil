import CoreTransferable
import Foundation
import UniformTypeIdentifiers

struct ImportedVideo: Transferable {
    let url: URL

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .movie) { file in
            let url = URL.temporaryDirectory.appending(path: UUID().uuidString)
                .appendingPathExtension(file.file.pathExtension.isEmpty ? "mov" : file.file.pathExtension)
            try FileManager.default.copyItem(at: file.file, to: url)
            return ImportedVideo(url: url)
        }
    }
}
