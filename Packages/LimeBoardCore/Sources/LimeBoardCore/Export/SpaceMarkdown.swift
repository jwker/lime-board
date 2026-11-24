import Foundation

/// 把导出的看板渲染成 Markdown，给人读。
///
/// 一个看板一个文件。内容是完整的：结构、标题、描述、标签、清单、评论都写出来，
/// 封面与描述、评论里的图都引用 `images/` 里的相对路径，所以这个文件夹拷到别处也能看图。
public nonisolated enum SpaceMarkdownRenderer {
    /// 渲染一个看板。`imageFolder` 是图片目录在 Markdown 里的相对路径。
    public static func render(_ board: ExportBoard, imageFolder: String = "images") -> String {
        var lines: [String] = []
        lines.append("# \(board.name)")
        lines.append("")
        lines.append(backgroundLine(board.background))
        if board.isStarred {
            lines.append("星标：是")
        }
        lines.append("")

        if !board.labels.isEmpty {
            lines.append("## 标签")
            lines.append("")
            for label in board.labels {
                lines.append("- \(label.name.isEmpty ? "未命名标签" : label.name) `\(label.colorHex)`")
            }
            lines.append("")
        }

        for column in board.columns {
            lines.append("## \(column.name)")
            lines.append("")
            if column.cards.isEmpty {
                lines.append("（这一列没有卡片）")
                lines.append("")
                continue
            }
            for card in column.cards {
                lines.append(contentsOf: cardLines(card, board: board, imageFolder: imageFolder))
                lines.append("")
            }
        }
        return lines.joined(separator: "\n")
    }

    private static func cardLines(_ card: ExportCard, board: ExportBoard, imageFolder: String) -> [String] {
        var lines: [String] = []
        lines.append("### \(card.title)")
        lines.append("")

        var facts: [String] = []
        if card.isCompleted {
            facts.append("已完成")
        }
        if let due = card.dueDate {
            facts.append("到期 \(Self.dayFormatter.string(from: due))")
        }
        if !card.labelIDs.isEmpty {
            let names = card.labelIDs.compactMap { id in
                board.labels.first(where: { $0.id == id })?.name
            }
            if !names.isEmpty {
                facts.append("标签：\(names.joined(separator: "、"))")
            }
        }
        if !facts.isEmpty {
            lines.append(facts.joined(separator: " · "))
            lines.append("")
        }

        if let cover = card.coverImageName {
            lines.append("![封面](\(imageFolder)/\(cover))")
            lines.append("")
        }

        if !card.notes.isEmpty {
            lines.append("描述：")
            lines.append("")
            // 描述存的是 Markdown 源文，直接写出去。
            // 逐行包引用会破坏嵌套结构，块级内容也就看不出层级了。
            // 图片引用是唯一的例外：源文里是裸文件名，导出文件里要指向 images 目录。
            lines.append(rewritingAttachments(in: card.notes, imageFolder: imageFolder))
            lines.append("")
        }

        if !card.checklists.isEmpty {
            lines.append("清单：")
            lines.append("")
            for checklist in card.checklists {
                lines.append("- \(checklist.title)：\(doneCount(checklist))/\(checklist.items.count)")
                for item in checklist.items {
                    lines.append("  - [\(item.isCompleted ? "x" : " ")] \(item.text)")
                }
            }
            lines.append("")
        }

        if !card.comments.isEmpty {
            lines.append("评论：")
            lines.append("")
            for comment in card.comments {
                let edited = comment.isEdited ? "（已编辑）" : ""
                // 评论正文也是 Markdown 源文。多行内容接在列表项后面时要缩进，
                // 否则下一行会被当成新的列表项。
                let body = rewritingAttachments(in: comment.body, imageFolder: imageFolder)
                    .components(separatedBy: "\n")
                    .enumerated()
                    .map { index, line in index == 0 ? line : "  \(line)" }
                    .joined(separator: "\n")
                lines.append("- \(Self.stampFormatter.string(from: comment.createdAt))\(edited)：\(body)")
            }
            lines.append("")
        }
        return lines
    }

    /// 把源文里的附件引用改写成导出目录下的相对路径。外部地址与已经带目录的路径不动。
    static func rewritingAttachments(in source: String, imageFolder: String) -> String {
        MarkdownImageReferences.rewriting(in: source) { destination in
            guard let name = MarkdownParser.attachmentName(from: destination) else { return nil }
            return "\(imageFolder)/\(name)"
        }
    }

    private static func doneCount(_ checklist: ExportChecklist) -> Int {
        checklist.items.filter(\.isCompleted).count
    }

    private static func backgroundLine(_ background: ExportBackground) -> String {
        switch background.kind {
        case "image":
            let name = background.imageName ?? "未指定"
            return "背景：图片 `images/\(name)`"
        case "gradient":
            return "背景：渐变 \(background.gradientID ?? "未指定")"
        default:
            return "背景：纯色 \(background.colorHex ?? "未指定")"
        }
    }

    private static let dayFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_Hans_CN")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()

    private static let stampFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_Hans_CN")
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        return formatter
    }()
}
