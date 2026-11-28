import SwiftUI

/// 命中记录页。
struct HistoryView: View {
    @EnvironmentObject var app: AppModel
    @State private var showClearConfirm = false

    private static let timeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_CN")
        f.dateFormat = "M月d日 HH:mm"
        return f
    }()

    var body: some View {
        NavigationStack {
            Group {
                if app.history.records.isEmpty {
                    emptyState
                } else {
                    list
                }
            }
            .navigationTitle("记录")
            .toolbar {
                if !app.history.records.isEmpty {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("清空", role: .destructive) {
                            showClearConfirm = true
                        }
                    }
                }
            }
            .confirmationDialog(
                "清空全部命中记录？",
                isPresented: $showClearConfirm,
                titleVisibility: .visible
            ) {
                Button("清空", role: .destructive) {
                    app.history.clearAll()
                }
                Button("取消", role: .cancel) {}
            } message: {
                Text("记录里的照片也会一起删除。")
            }
        }
    }

    private var emptyState: some View {
        ContentUnavailableView {
            Label("还没有命中记录", systemImage: "shippingbox")
        } description: {
            Text("扫描时找到你的件，照片会自动存到这里。")
        }
    }

    private var list: some View {
        List {
            ForEach(app.history.records) { record in
                Button {
                    UIPasteboard.general.string = record.code
                    HapticsService.tick()
                } label: {
                    row(record)
                }
                .buttonStyle(.plain)
                // 再找一次：历史码直接变目标开扫（换目标会自动插队，旧目标不丢）
                .swipeActions(edge: .leading, allowsFullSwipe: true) {
                    Button {
                        HapticsService.tick()
                        if app.scan.applyTarget(record.code) {
                            app.scan.startScan()
                            app.selectedTab = 0
                        }
                    } label: {
                        Label("找这个", systemImage: "viewfinder")
                    }
                    .tint(Theme.accent)
                }
                .swipeActions(edge: .trailing) {
                    Button("删除", role: .destructive) {
                        app.history.delete(record)
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
    }

    private func row(_ record: HitRecord) -> some View {
        HStack(spacing: 14) {
            thumbnail(record)
            VStack(alignment: .leading, spacing: 4) {
                Text(record.code)
                    .font(Theme.codeFont(24))
                    .monospacedDigit()
                    .foregroundStyle(.primary)
                    .tracking(2)
                HStack(spacing: 6) {
                    Image(systemName: record.isShape ? "exclamationmark.circle.fill" : "checkmark.circle.fill")
                        .font(.caption)
                        .foregroundStyle(record.isShape ? Theme.warning : Theme.success)
                    Text(record.isShape ? "形近匹配" : "完全匹配")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                    Text("·")
                        .foregroundStyle(.secondary.opacity(0.5))
                    Text(Self.timeFormatter.string(from: record.timestamp))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 0)
            Image(systemName: "doc.on.doc")
                .font(.footnote)
                .foregroundStyle(.tertiary)
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
    }

    @ViewBuilder
    private func thumbnail(_ record: HitRecord) -> some View {
        if let img = app.history.image(for: record) {
            Image(uiImage: img)
                .resizable()
                .scaledToFill()
                .frame(width: 60, height: 60)
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        } else {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Color(.tertiarySystemFill))
                .frame(width: 60, height: 60)
                .overlay(
                    Image(systemName: "photo")
                        .foregroundStyle(.tertiary)
                )
        }
    }
}
