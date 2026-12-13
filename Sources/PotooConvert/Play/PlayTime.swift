import Foundation
import PotooInterface

struct OldPlayRecord: Sendable {
    var title: String
    var seconds: Double
    var dailySeconds: [String: Double]
}

enum PlayHistoryFile {
    static func read(_ input: DeviceInput) -> [OldPlayRecord]? {
        let url = input.device.kind.isMac ? input.files.macSupport("NS Port Builder/play-sessions.json") : input.files.documents.appendingPathComponent("play-history.json")
        guard let data = Files.data(url), let file = try? JSONDecoder().decode(File.self, from: data) else { return nil }
        return file.games.map { OldPlayRecord(title: TitleIDs.normalized($0.key), seconds: $0.value.seconds ?? 0, dailySeconds: $0.value.dailySeconds ?? [:]) }.filter { TitleIDs.isValid($0.title) }.sorted { $0.title < $1.title }
    }

    private struct File: Decodable { var games: [String: Entry] }

    private struct Entry: Decodable {
        var seconds: Double?
        var dailySeconds: [String: Double]?

        private enum CodingKeys: String, CodingKey { case seconds, dailySeconds }

        init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            seconds = try? container.decodeIfPresent(Double.self, forKey: .seconds)
            dailySeconds = try? container.decodeIfPresent([String: Double].self, forKey: .dailySeconds)
        }
    }
}

struct PlayTimePlanner {
    let timeZone: TimeZone
    static let secondsPerDay: Double = 86_400

    struct Result {
        var plan: PlayPlan
        var questions: [PlanQuestion]
        var notes: [PlanNote]
    }

    func plan(person: String, devices: [(device: String, records: [OldPlayRecord])]) -> Result {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        var days: [String: [(device: String, title: String, seconds: Double)]] = [:]
        var totals: [PlayTotal] = []
        var questions: [PlanQuestion] = []
        var notes: [PlanNote] = []
        for entry in devices {
            for record in entry.records {
                let dated = record.dailySeconds.filter { $0.value > 0 }
                for (day, seconds) in dated { days[day, default: []].append((entry.device, record.title, seconds)) }
                let sum = dated.values.reduce(0, +)
                let undated = max(0, record.seconds - sum)
                totals.append(PlayTotal(title: record.title, device: entry.device, seconds: sum, days: dated.count, undatedSeconds: undated))
                if undated >= 1 {
                    questions.append(PlanQuestion(kind: .playTimeWithoutDays, person: person, device: entry.device, title: record.title, summary: "\(Int(undated)) seconds of play time on \(entry.device) have no day recorded and are not planned", details: ["total \(Int(record.seconds)) s, \(Int(sum)) s dated"]))
                }
            }
        }
        let order = Dictionary(uniqueKeysWithValues: devices.enumerated().map { ($1.device, $0) })
        var sessions: [PlannedPlaySession] = []
        var cursor = Date.distantPast
        for day in days.keys.sorted() {
            guard let start = Self.start(of: day, calendar: calendar) else {
                notes.append(PlanNote(path: day, message: "not a calendar day; its play time is not planned"))
                continue
            }
            let entries = days[day]!.sorted { (order[$0.device] ?? 0, $0.title) < (order[$1.device] ?? 0, $1.title) }
            cursor = max(cursor, start)
            for entry in entries {
                let begin = cursor
                cursor = begin.addingTimeInterval(entry.seconds)
                sessions.append(PlannedPlaySession(session: SessionID("converted-\(person)-\(entry.device)-\(entry.title)-\(day)"), title: TitleID(entry.title), oldDevice: entry.device, day: day, started: begin, ended: cursor))
            }
            if cursor.timeIntervalSince(start) > Self.secondsPerDay {
                questions.append(PlanQuestion(kind: .dayLongerThan24Hours, person: person, device: nil, title: nil, summary: "Play time laid out for \(day) runs past midnight", details: ["\(Int(cursor.timeIntervalSince(start))) s from the start of the day; the rest was moved into the next day so nothing overlaps"]))
            }
        }
        return Result(plan: PlayPlan(timeZone: timeZone.identifier, sessions: sessions, totals: totals.sorted { ($0.device, $0.title) < ($1.device, $1.title) }), questions: questions, notes: notes)
    }

    private static func start(of day: String, calendar: Calendar) -> Date? {
        let parts = day.split(separator: "-")
        guard parts.count == 3, parts[0].count == 4, parts[1].count == 2, parts[2].count == 2, let year = Int(parts[0]), let month = Int(parts[1]), let date = Int(parts[2]) else { return nil }
        guard let result = calendar.date(from: DateComponents(year: year, month: month, day: date)) else { return nil }
        let back = calendar.dateComponents([.year, .month, .day], from: result)
        return back.year == year && back.month == month && back.day == date ? calendar.startOfDay(for: result) : nil
    }
}
