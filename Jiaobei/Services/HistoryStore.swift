import Foundation
import Observation

@MainActor
@Observable
final class HistoryStore {
    private(set) var records: [TossRecord] = []

    private let storageKey = "com.yetone.jiaobei.history.v1"
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        load()
    }

    /// 当前连续圣筊次数（传统求大事常需连掷三圣筊）
    var currentShengjiaoStreak: Int {
        var count = 0
        for record in records {
            if record.outcome == .shengjiao {
                count += 1
            } else {
                break
            }
        }
        return count
    }

    var totalCount: Int { records.count }

    var shengjiaoCount: Int {
        records.filter { $0.outcome == .shengjiao }.count
    }

    func append(_ record: TossRecord) {
        records.insert(record, at: 0)
        if records.count > 200 {
            records.removeLast(records.count - 200)
        }
        save()
    }

    func clearAll() {
        records.removeAll()
        defaults.removeObject(forKey: storageKey)
    }

    private func load() {
        guard let data = defaults.data(forKey: storageKey) else { return }
        if let decoded = try? JSONDecoder().decode([TossRecord].self, from: data) {
            records = decoded
        }
    }

    private func save() {
        if let data = try? JSONEncoder().encode(records) {
            defaults.set(data, forKey: storageKey)
        }
    }
}
