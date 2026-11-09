import Foundation
import Testing
@testable import LimeBoardCore

@Suite("标签")
struct LabelTests {

    @Test("每块看板的标签上限")
    func boardLimit() throws {
        let fixture = try Fixture()
        let repository = fixture.repository
        for index in 0..<RepositoryLimits.labelsPerBoard {
            _ = try repository.createLabel(in: fixture.boardID, colorHex: "#00\(String(format: "%02d", index))00", name: "")
        }
        #expect(isLimitReached {
            try repository.createLabel(in: fixture.boardID, colorHex: "#FFFFFF", name: "")
        })
    }

    @Test("卡片上的标签上限与色条数量")
    func cardLimitAndBars() throws {
        let fixture = try Fixture()
        let repository = fixture.repository
        var labelIDs: [UUID] = []
        for index in 0..<7 {
            labelIDs.append(try repository.createLabel(
                in: fixture.boardID,
                colorHex: String(format: "#0000%02X", index),
                name: "L\(index)"
            ))
        }
        let cardID = fixture.cards[0]
        for id in labelIDs.prefix(6) {
            try repository.toggleLabel(id, on: cardID)
        }
        #expect(isLimitReached {
            try repository.toggleLabel(labelIDs[6], on: cardID)
        })

        let card = try #require(try repository.cards(inColumn: fixture.todoID).first { $0.id == cardID })
        let labels = try repository.labelList(in: fixture.boardID)
        #expect(card.labelCount == 6)
        #expect(card.labelColors.count == RepositoryLimits.visibleLabelBars)
        #expect(card.labelColors == Array(labels.prefix(3)).map(\.colorHex))
    }

    @Test("再次切换同一个标签会移除")
    func toggleOff() throws {
        let fixture = try Fixture()
        let repository = fixture.repository
        let labelID = try repository.createLabel(in: fixture.boardID, colorHex: "#FF0000", name: "红")
        try repository.toggleLabel(labelID, on: fixture.cards[0])
        try repository.toggleLabel(labelID, on: fixture.cards[0])
        let card = try #require(try repository.cards(inColumn: fixture.todoID).first { $0.id == fixture.cards[0] })
        #expect(card.labelCount == 0)
    }

    @Test("修改颜色后卡片色条SYNC变化")
    func colorPropagation() throws {
        let fixture = try Fixture()
        let repository = fixture.repository
        let labelID = try repository.createLabel(in: fixture.boardID, colorHex: "#111111", name: "a")
        try repository.toggleLabel(labelID, on: fixture.cards[0])
        try repository.updateLabel(labelID, colorHex: "#ABCDEF", name: "a")

        let card = try #require(try repository.cards(inColumn: fixture.todoID).first { $0.id == fixture.cards[0] })
        #expect(card.labelColors == ["#ABCDEF"])
    }

    @Test("归档标签后卡片不再显示，恢复后回来")
    func archiveLabel() throws {
        let fixture = try Fixture()
        let repository = fixture.repository
        let labelID = try repository.createLabel(in: fixture.boardID, colorHex: "#123456", name: "x")
        try repository.toggleLabel(labelID, on: fixture.cards[0])

        try repository.archiveLabel(labelID)
        let hidden = try #require(try repository.cards(inColumn: fixture.todoID).first { $0.id == fixture.cards[0] })
        #expect(hidden.labelCount == 0)
        #expect(try repository.labelList(in: fixture.boardID).isEmpty)
        #expect(try repository.archivedLabels(in: fixture.boardID).count == 1)

        try repository.restore(ObjectRef(.label, labelID))
        let shown = try #require(try repository.cards(inColumn: fixture.todoID).first { $0.id == fixture.cards[0] })
        #expect(shown.labelColors == ["#123456"])
    }

    @Test("标签顺序决定色条取哪三个")
    func labelOrder() throws {
        let fixture = try Fixture()
        let repository = fixture.repository
        let first = try repository.createLabel(in: fixture.boardID, colorHex: "#000001", name: "1")
        let second = try repository.createLabel(in: fixture.boardID, colorHex: "#000002", name: "2")
        let third = try repository.createLabel(in: fixture.boardID, colorHex: "#000003", name: "3")
        let fourth = try repository.createLabel(in: fixture.boardID, colorHex: "#000004", name: "4")
        for id in [first, second, third, fourth] {
            try repository.toggleLabel(id, on: fixture.cards[0])
        }
        try repository.moveLabel(fourth, to: 0)

        let card = try #require(try repository.cards(inColumn: fixture.todoID).first { $0.id == fixture.cards[0] })
        #expect(card.labelColors == ["#000004", "#000001", "#000002"])
    }
}
