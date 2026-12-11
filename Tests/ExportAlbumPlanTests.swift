import Foundation

// Run: swiftc -parse-as-library ClipStencil/Domain/ExportAlbumPlan.swift Tests/ExportAlbumPlanTests.swift -o /tmp/ExportAlbumPlanTests && /tmp/ExportAlbumPlanTests
@main
struct ExportAlbumPlanTests {
    static func date(_ text: String) -> Date { ISO8601DateFormatter().date(from: text)! }

    static func main() throws {
        let saigon = TimeZone(identifier: "Asia/Ho_Chi_Minh")!
        let plan = try ExportAlbumPlan(mode: .daily, startDate: date("2026-12-31T08:00:00Z"),
                                       videosPerAlbum: 3, timeZone: saigon)
        let actual = try (0..<7).map { try plan.albumTitle(for: $0) }
        precondition(actual == ["OUT-26-12-31", "OUT-26-12-31", "OUT-26-12-31",
                                "OUT-27-01-01", "OUT-27-01-01", "OUT-27-01-01", "OUT-27-01-02"])
        precondition(plan.albumCount(for: 7) == 3)
        precondition(plan.albumCount(for: 6) == 2)
        precondition(plan.albumCount(for: 0) == 0)
        let firstOpening = try plan.openingTitle(projectName: "Cà phê sáng", for: 0)
        precondition(firstOpening.date == "31/12/2026")
        precondition(firstOpening.projectName == "Cà phê sáng" && firstOpening.numberLabel == "#1")
        let nextOpening = try plan.openingTitle(projectName: " Cà phê\nsáng ", for: 3)
        precondition(nextOpening.date == "01/01/2027")
        precondition(nextOpening.projectName == "Cà phê sáng" && nextOpening.numberLabel == "#4")

        let localDay = try ExportAlbumPlan(mode: .newAlbum, startDate: date("2026-12-08T18:00:00Z"), timeZone: saigon)
        let singleTitles = try [0, 99].map { try localDay.albumTitle(for: $0) }
        precondition(singleTitles == ["OUT-26-12-09", "OUT-26-12-09"])
        precondition(localDay.albumCount(for: 100) == 1)

        let leap = try ExportAlbumPlan(mode: .daily, startDate: date("2028-02-28T08:00:00Z"),
                                       videosPerAlbum: 1, timeZone: saigon)
        let leapTitles = try (0..<3).map { try leap.albumTitle(for: $0) }
        precondition(leapTitles == ["OUT-28-02-28", "OUT-28-02-29", "OUT-28-03-01"])

        let dst = try ExportAlbumPlan(mode: .daily, startDate: date("2026-10-31T16:00:00Z"),
                                      videosPerAlbum: 1, timeZone: TimeZone(identifier: "America/New_York")!)
        let dstTitles = try (0..<4).map { try dst.albumTitle(for: $0) }
        precondition(dstTitles == ["OUT-26-10-31", "OUT-26-11-01", "OUT-26-11-02", "OUT-26-11-03"])

        for invalid in [0, -1] {
            do {
                _ = try ExportAlbumPlan(mode: .daily, startDate: Date(), videosPerAlbum: invalid)
                preconditionFailure("Invalid quota accepted")
            } catch ExportAlbumPlanError.invalidCount { }
        }
        do {
            _ = try plan.albumTitle(for: -1)
            preconditionFailure("Negative index accepted")
        } catch ExportAlbumPlanError.invalidCount { }
        print("PASS: daily quotas, date boundaries, opening title fields, single album, and invalid input")
    }
}
