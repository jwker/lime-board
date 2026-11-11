import LimeBoardCore
import SwiftUI

/// 卡片正面：封面、标签色条、标题、元信息行。
/// 顺序固定，不随内容跳变（需求 5.1）。
public struct CardFace: View {
    public var card: CardSummary
    public var coverImage: Image?
    /// 卡片内容区宽度。封面高度由它算出来，避免在无高度约束的列表里用 aspectRatio。
    public var cardWidth: CGFloat?

    public init(card: CardSummary, coverImage: Image? = nil, cardWidth: CGFloat? = nil) {
        self.card = card
        self.coverImage = coverImage
        self.cardWidth = cardWidth
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // 封面通栏贴边，不参与卡片内边距；下面的文字区仍然按内边距缩进。
            if card.coverImageName != nil {
                cover
            }
            VStack(alignment: .leading, spacing: 6) {
                if !card.labelColors.isEmpty {
                    LabelBars(colors: card.labelColors)
                }
                titleRow
                if hasMeta {
                    metaRow
                }
            }
            .padding(Metrics.cardPadding)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.cardSurfaceElevated)
        // 卡片整体裁圆角，封面的上边两角因此跟着卡片走。
        .clipShape(RoundedRectangle(cornerRadius: Metrics.corner))
    }

    /// 标题行。完成时标题前压一个绿色对勾圆点，对齐第一行文字基线。
    private var titleRow: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            if card.isCompleted {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(Palette.completion)
            }
            Text(card.title)
                .font(.body)
                .lineLimit(2)
                .foregroundStyle(Color.primary)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    /// 封面按设定比例铺满卡片宽度。高度直接用宽度算，
    /// 不用 aspectRatio：列表里的高度提案是无限的，占位色块会把整列撑满。
    private var cover: some View {
        let ratio: CGFloat = card.coverAspect == .square ? 1 : 9.0 / 16.0
        // 封面通栏：宽度就是卡片外框宽度，不再减内边距。
        let width = max(0, cardWidth ?? 320)
        return Group {
            if let coverImage {
                coverImage.resizable().scaledToFill()
            } else {
                // 图片还没读到或还没生成时用中性占位，避免卡片高度跳动。
                Color(white: 0.85)
            }
        }
        .frame(width: width, height: width * ratio)
        .clipped()
        .clipShape(RoundedRectangle(cornerRadius: Metrics.corner - 2))
    }

    private var hasMeta: Bool {
        card.dueDate != nil || card.checklistTotal > 0 || card.commentCount > 0
    }

    private var metaRow: some View {
        HStack(spacing: 8) {
            if let dueDate = card.dueDate {
                // 日期不能被截断成 "20…"，空间不够时先挤掉后面的清单与评论标记。
                duePill(dueDate)
                    .fixedSize(horizontal: true, vertical: false)
                    .layoutPriority(1)
            }
            if card.checklistTotal > 0 {
                Label("\(card.checklistDone)/\(card.checklistTotal)", systemImage: "checklist")
                    .font(.caption)
                    .foregroundStyle(Palette.secondaryText)
                    .labelStyle(.titleAndIcon)
            }
            if card.commentCount > 0 {
                Label("\(card.commentCount)", systemImage: "bubble.left")
                    .font(.caption)
                    .foregroundStyle(Palette.secondaryText)
            }
            Spacer(minLength: 0)
        }
        .lineLimit(1)
    }

    /// 日期胶囊：完成或逾期时用实底色加白字，其余是普通文字。
    @ViewBuilder
    private func duePill(_ date: Date) -> some View {
        if let fill = dueFill {
            Label(CardDateFormat.pill(date), systemImage: "clock")
                .font(.caption)
                .monospacedDigit()
                .foregroundStyle(Color.white)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(fill)
        } else {
            Label(CardDateFormat.pill(date), systemImage: "clock")
                .font(.caption)
                .monospacedDigit()
                .foregroundStyle(Palette.secondaryText)
        }
    }

    private var dueFill: Color? {
        if card.isCompleted { return Palette.dueCompleteFill }
        guard let due = card.dueDate, due < .now else { return nil }
        return Palette.dueOverdueFill
    }
}

/// 卡片上的日期胶囊文案。区域格式固定中文，不跟随系统语言。
public enum CardDateFormat {
    public static let locale = Locale(identifier: "zh_Hans_CN")

    public static func pill(_ date: Date) -> String {
        date.formatted(
            Date.FormatStyle(date: .abbreviated, time: .omitted, locale: locale, calendar: .current)
                .month(.defaultDigits)
                .day(.defaultDigits)
        )
    }

    public static func relative(_ date: Date, now: Date = .now) -> String {
        let formatter = RelativeDateTimeFormatter()
        formatter.locale = locale
        formatter.unitsStyle = .short
        return formatter.localizedString(for: date, relativeTo: now)
    }
}
