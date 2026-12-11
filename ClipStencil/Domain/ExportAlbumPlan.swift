import Foundation

enum ExportAlbumMode: String, CaseIterable, Identifiable, Sendable {
    case daily
    case newAlbum

    var id: Self { self }
    var title: String {
        switch self {
        case .daily: "Album theo ngày"
        case .newAlbum: "Tạo album mới"
        }
    }
}

enum ExportAlbumPlanError: LocalizedError {
    case invalidCount
    case invalidDate

    var errorDescription: String? {
        switch self {
        case .invalidCount: "Số video mỗi album phải lớn hơn 0."
        case .invalidDate: "Không thể xác định ngày cho album xuất."
        }
    }
}

struct OpeningVideoTitle: Sendable {
    let date: String
    let projectName: String
    let number: Int

    var numberLabel: String { "#\(number)" }
}

struct ExportAlbumPlan: Sendable {
    let mode: ExportAlbumMode
    let startDate: Date
    let videosPerAlbum: Int?
    private let calendar: Calendar

    init(mode: ExportAlbumMode, startDate: Date, videosPerAlbum: Int? = nil,
         timeZone: TimeZone = .current) throws {
        if let videosPerAlbum, videosPerAlbum <= 0 { throw ExportAlbumPlanError.invalidCount }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        self.calendar = calendar
        self.mode = mode
        self.startDate = calendar.startOfDay(for: startDate)
        self.videosPerAlbum = videosPerAlbum
    }

    func albumTitle(for outputIndex: Int) throws -> String {
        let parts = try dateParts(for: outputIndex)
        return String(format: "OUT-%02d-%02d-%02d", parts.year % 100, parts.month, parts.day)
    }

    func openingTitle(projectName: String, for outputIndex: Int) throws -> OpeningVideoTitle {
        guard outputIndex < Int.max else { throw ExportAlbumPlanError.invalidCount }
        let parts = try dateParts(for: outputIndex)
        return OpeningVideoTitle(
            date: String(format: "%02d/%02d/%04d", parts.day, parts.month, parts.year),
            projectName: projectName.split(whereSeparator: \.isWhitespace).joined(separator: " "),
            number: outputIndex + 1
        )
    }

    private func dateParts(for outputIndex: Int) throws -> (year: Int, month: Int, day: Int) {
        guard outputIndex >= 0 else { throw ExportAlbumPlanError.invalidCount }
        let offset = videosPerAlbum.map { outputIndex / $0 } ?? 0
        guard let date = calendar.date(byAdding: .day, value: offset, to: startDate) else {
            throw ExportAlbumPlanError.invalidDate
        }
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        guard let year = parts.year, let month = parts.month, let day = parts.day else {
            throw ExportAlbumPlanError.invalidDate
        }
        return (year, month, day)
    }

    func albumCount(for outputCount: Int) -> Int {
        guard outputCount > 0 else { return 0 }
        return videosPerAlbum.map { (outputCount - 1) / $0 + 1 } ?? 1
    }
}
