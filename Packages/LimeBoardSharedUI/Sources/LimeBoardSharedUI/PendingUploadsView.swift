import LimeBoardCore
import SwiftUI

/// 待上传清单：哪些本机改动还没被一次成功的上传带走。
///
/// 只读。每一行给对象类型、名字与最后修改时间；已经删掉的对象显示「已删除」，
/// 因为账本里还记着一条「这条删除还没上去」。
public struct PendingUploadsView: View {
    public let items: [PendingUploadItem]
    /// 账本里的总条数。清单只显示前若干条时，用来说明还有多少条没列出来。
    public let totalCount: Int

    public init(items: [PendingUploadItem], totalCount: Int? = nil) {
        self.items = items
        self.totalCount = totalCount ?? items.count
    }

    public var body: some View {
        List {
            if items.isEmpty {
                Section {
                    Text("没有待上传的改动。本机改过的内容都已经上传成功。")
                        .foregroundStyle(.secondary)
                }
            } else {
                Section {
                    ForEach(items) { item in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.displayText)
                            Text(subtitle(for: item))
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                    }
                } footer: {
                    Text(footerText)
                }
            }
        }
        .navigationTitle("待上传")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func subtitle(for item: PendingUploadItem) -> String {
        let time = SyncRelativeTime.text(for: item.changedAt)
        return item.isDeletion ? "删除 · \(time)" : "修改于 \(time)"
    }

    private var footerText: String {
        let hidden = totalCount - items.count
        let base = "这里的每一条都是本机已经改过、但还没有被一次成功的上传带走的内容。只有确认上传成功才会从这里消失；长时间不消失的条目，回设置页按「立即同步」让它重新同步一次。"
        return hidden > 0 ? "\(base)另有 \(hidden) 条较早的改动没有列出。" : base
    }
}
