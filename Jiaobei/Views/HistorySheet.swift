import SwiftUI

struct HistorySheet: View {
    let historyStore: HistoryStore
    @Environment(\.dismiss) private var dismiss
    @State private var confirmClear = false

    var body: some View {
        NavigationStack {
            Group {
                if historyStore.records.isEmpty {
                    ContentUnavailableView(
                        "尚无记录",
                        systemImage: "clock",
                        description: Text("完成两杯抛掷后，卦象会自动记录于此。")
                    )
                } else {
                    List {
                        Section {
                            LabeledContent("总掷次数", value: "\(historyStore.totalCount)")
                            LabeledContent("圣筊次数", value: "\(historyStore.shengjiaoCount)")
                            LabeledContent("当前连圣", value: "\(historyStore.currentShengjiaoStreak)")
                        }

                        Section("历次卦象") {
                            ForEach(historyStore.records) { record in
                                HStack {
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(record.question)
                                            .font(.body)
                                            .lineLimit(1)
                                        Text("\(record.firstFace.shortLabel) · \(record.secondFace.shortLabel) · \(record.date.formatted(date: .numeric, time: .shortened))")
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    Text(record.outcome.title)
                                        .font(.headline.weight(.semibold))
                                        .foregroundStyle(.primary)
                                }
                                .padding(.vertical, 2)
                            }
                        }
                    }
                }
            }
            .navigationTitle("掷筊记录")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if !historyStore.records.isEmpty {
                    ToolbarItem(placement: .topBarLeading) {
                        Button("清空", role: .destructive) {
                            confirmClear = true
                        }
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }
                }
            }
            .confirmationDialog("确定清空全部记录？", isPresented: $confirmClear, titleVisibility: .visible) {
                Button("全部清空", role: .destructive) {
                    historyStore.clearAll()
                }
            }
        }
    }
}
