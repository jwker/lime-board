import LimeBoardCore
import SwiftUI

/// 卡片正面：封面、标签色条、标题、元信息行。
/// 顺序固定，不随内容跳变（需求 5.1）。
public struct CardFace: View {
    public var card: CardSummary
    public var coverImage: Image?

    public init(card: CardSummary, coverImage: Image? = nil) {
        self.card = card
        self.coverImage = coverImage
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if card.coverImageName != nil {
                cover
            }
            if !card.labelColors.isEmpty {
                LabelBars(colors: card.labelColors)
            }
            Text(card.title)
                .font(.body)
                .lineLimit(2)
                .foregroundStyle(Color.primary)
                .frame(maxWidth: .infinity, alignment: .leading)

            if hasMeta {
                metaRow
            }
        }
        .padding(Metrics.cardPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.cardSurfaceElevated, in: RoundedRectangle(cornerRadius: Metrics.cardCorner))
    }

    @ViewBuilder
    private var cover: some View {
        let ratio: CGFloat = card.coverAspect == .square ? 1 : 9.0 / 16.0
        Group {
            if let coverImage {
                coverImage.resizable().scaledToFill()
            } else {
                // 图片还没加载时用中性占位，避免卡片高度跳动。
                Color(white: 0.85)
            }
        }
        .aspectRatio(ratio, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: Metrics.cardCorner - 4))
    }

    private var hasMeta: Bool {
        card.isCompleted || card.dueDate != nil || card.checklistTotal > 0 || card.commentCount > 0
    }

    private var metaRow: some View {
        HStack(spacing: 8) {
            if card.isCompleted {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(Palette.completion)
            }
            if let dueDate = card.dueDate {
                Text(CardDateFormat.pill(dueDate))
                    .font(.caption)
                    .monospacedDigit()
                    .foregroundStyle(dueTint)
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

    private var dueTint: Color {
        if card.isCompleted { return Palette.completion }
        guard let due = card.dueDate else { return Palette.secondaryText }
        return due < .now ? Palette.overdue : Palette.secondaryText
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
