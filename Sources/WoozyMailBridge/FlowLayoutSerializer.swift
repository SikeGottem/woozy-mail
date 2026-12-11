// Serializes WoozyMailCore's FlowLayout and FlowGeometry into JSON-RPC responses matching windows/src/types/models.ts FlowLayoutResult & FlowGeometryData 1:1.
#if canImport(CoreGraphics)
import CoreGraphics
#endif
import Foundation
import WoozyMailCore

/// Pure serializer wrapping `FlowLayout` and `FlowGeometry` for `projects.flowLayout`.
enum FlowLayoutSerializer {
    static func serialize(
        detail: ProjectDetail,
        axis: FlowAxis,
        labels: [Int: String],
        includeGeometry: Bool,
        availableWidth: Double = 1200,
        openStages: Set<String> = []
    ) -> AnyCodable {
        let layout = FlowLayout(detail: detail)
        let cardByID = Dictionary(uniqueKeysWithValues: layout.cards.map { ($0.id, $0) })
        let nodeByID = Dictionary(uniqueKeysWithValues: layout.nodes.map { ($0.id, $0) })

        // Build row indices per column for nodes, plus column-grouped and flat card arrays.
        var rowOfStep: [Int: Int] = [:]
        var columnsJSON: [AnyCodable] = []
        var flatCardsJSON: [AnyCodable] = []

        for (colIdx, slots) in layout.columns.enumerated() {
            var cardsJSON: [AnyCodable] = []
            var cardRow = 0
            for slot in slots {
                guard case .card(let cardID) = slot, let card = cardByID[cardID] else { continue }
                for stepID in card.stepIDs {
                    rowOfStep[stepID] = cardRow
                }
                let stageLabel: String? = switch card.kind {
                case .stage: StepLabels.stageLabel(members: card.stepIDs, labels: labels)
                case .step: card.stepIDs.first.flatMap { labels[$0] }
                case .outside: card.outside?.projectName
                }
                let standing: String = {
                    if card.isDone { return "done" }
                    if card.stepIDs.contains(where: { nodeByID[$0]?.state == .doingNow }) { return "doingNow" }
                    if card.stepIDs.contains(where: { nodeByID[$0]?.state == .canStart }) { return "canStart" }
                    return card.kind == .outside ? (card.isDone ? "done" : "waiting") : "waiting"
                }()
                let cardObj: AnyCodable = .object([
                    "id": .string(card.id),
                    "kind": .string(card.kind.rawValue),
                    "column": .int(card.column),
                    "stepIds": .array(card.stepIDs.map(AnyCodable.int)),
                    "label": .optString(stageLabel),
                    "standing": .string(standing),
                    "hasInput": .bool(card.hasInput),
                    "hasOutput": .bool(card.hasOutput),
                    "inputDone": .bool(card.inputDone),
                    "isDone": .bool(card.isDone),
                    "outside": card.outside.map { out in
                        AnyCodable.object([
                            "id": .int(out.id),
                            "title": .string(out.title),
                            "projectName": .optString(out.projectName),
                            "done": .bool(out.done),
                        ])
                    } ?? .null,
                ])
                cardsJSON.append(cardObj)
                flatCardsJSON.append(cardObj)
                cardRow += 1
            }
            columnsJSON.append(.object([
                "index": .int(colIdx),
                "cards": .array(cardsJSON),
            ]))
        }

        let nodesJSON: [AnyCodable] = layout.nodes.map { node in
            .object([
                "stepId": .int(node.id),
                "cardId": .string(node.cardID),
                "column": .int(node.column),
                "row": .int(rowOfStep[node.id] ?? 0),
                "standing": .string(standingString(node.state)),
                "isGoal": .bool(node.isGoal),
                "waitingOnNames": .array(node.waitingNames.map(AnyCodable.string)),
                "waitingText": .optString(node.waitingText),
                "isExternal": .bool(false),
            ])
        }

        var linksJSON: [AnyCodable] = []
        for link in layout.links {
            let fromCol = cardByID[link.from]?.column ?? 0
            let toCol = cardByID[link.to]?.column ?? 0
            let passThrough = toCol - fromCol > 1 ? Array((fromCol + 1)..<toCol) : []
            for stepLink in link.steps {
                linksJSON.append(.object([
                    "id": .string(link.id),
                    "fromCardId": .string(link.from),
                    "toCardId": .string(link.to),
                    "fromStepId": .int(stepLink.after),
                    "toStepId": .int(stepLink.task),
                    "done": .bool(link.done),
                    "isGhost": .bool(link.isGhost),
                    "isImplied": .bool(false),
                    "isIgnored": .bool(false),
                    "passThroughColumns": .array(passThrough.map(AnyCodable.int)),
                ]))
            }
        }
        for implied in layout.impliedLinks {
            linksJSON.append(.object([
                "fromStepId": .int(implied.after),
                "toStepId": .int(implied.task),
                "isGhost": .bool(false),
                "isImplied": .bool(true),
                "isIgnored": .bool(false),
                "passThroughColumns": .array([]),
            ]))
        }
        for ignored in layout.ignoredLinks {
            linksJSON.append(.object([
                "fromStepId": .int(ignored.after),
                "toStepId": .int(ignored.task),
                "isGhost": .bool(false),
                "isImplied": .bool(false),
                "isIgnored": .bool(true),
                "passThroughColumns": .array([]),
            ]))
        }

        let outsideStubsJSON: [AnyCodable] = detail.external.map { BridgeWire.externalStep($0) }

        let geometryJSON: AnyCodable
        if includeGeometry {
            let geometry = FlowGeometry(
                layout: layout,
                availableWidth: CGFloat(max(availableWidth, 320)),
                axis: axis,
                openStages: openStages
            ) { card, cardWidth in
                estimateCardHeight(card: card, cardWidth: cardWidth, nodeByID: nodeByID)
            }
            var cardRects: [String: AnyCodable] = [:]
            var frames: [String: AnyCodable] = [:]
            for (cardID, rect) in geometry.frames {
                let inPt = geometry.inPort(cardID) ?? CGPoint(x: rect.minX, y: rect.minY)
                let outPt = geometry.outPort(cardID) ?? CGPoint(x: rect.maxX, y: rect.minY)
                cardRects[cardID] = .object([
                    "x": .double(Double(rect.minX)),
                    "y": .double(Double(rect.minY)),
                    "width": .double(Double(rect.width)),
                    "height": .double(Double(rect.height)),
                ])
                frames[cardID] = .object([
                    "cardId": .string(cardID),
                    "x": .double(Double(rect.minX)),
                    "y": .double(Double(rect.minY)),
                    "width": .double(Double(rect.width)),
                    "height": .double(Double(rect.height)),
                    "inPort": .object(["x": .double(Double(inPt.x)), "y": .double(Double(inPt.y))]),
                    "outPort": .object(["x": .double(Double(outPt.x)), "y": .double(Double(outPt.y))]),
                ])
            }
            var passesJSON: [String: AnyCodable] = [:]
            for (linkID, colMap) in geometry.passes {
                var inner: [String: AnyCodable] = [:]
                for (col, coord) in colMap {
                    inner[String(col)] = .double(Double(coord))
                }
                passesJSON[linkID] = .object(inner)
            }
            let linkPaths: [AnyCodable] = geometry.wires.map { wire in
                let busesObj = Dictionary(uniqueKeysWithValues: wire.buses.map { (String($0.key), AnyCodable.int($0.value)) })
                return .object([
                    "id": .string(wire.id),
                    "from": .string(wire.link.from),
                    "to": .string(wire.link.to),
                    "done": .bool(wire.link.done),
                    "isGhost": .bool(wire.link.isGhost),
                    "points": .array(wire.points.map { pt in
                        .object(["x": .double(Double(pt.x)), "y": .double(Double(pt.y))])
                    }),
                    "buses": .object(busesObj),
                ])
            }
            geometryJSON = .object([
                "width": .double(Double(geometry.size.width)),
                "height": .double(Double(geometry.size.height)),
                "cardWidth": .double(Double(geometry.cardWidth)),
                "cardRects": .object(cardRects),
                "frames": .object(frames),
                "linkPaths": .array(linkPaths),
                "passes": .object(passesJSON),
                "levelStart": .array(geometry.levelStart.map { .double(Double($0)) }),
                "levelEnd": .array(geometry.levelEnd.map { .double(Double($0)) }),
            ])
        } else {
            geometryJSON = .null
        }

        return .object([
            "projectId": .int(detail.project.id),
            "axis": .string(axis.rawValue),
            "goalId": .optInt(layout.goalID),
            "columns": .array(columnsJSON),
            "cards": .array(flatCardsJSON),
            "nodes": .array(nodesJSON),
            "links": .array(linksJSON),
            "outsideStubs": .array(outsideStubsJSON),
            "readingOrder": .array(layout.readingOrder.map(AnyCodable.int)),
            "whereItsAt": .string(layout.whereItsAt),
            "doneCount": .int(layout.doneCount),
            "canStartCount": .int(layout.canStartCount),
            "geometry": geometryJSON,
        ])
    }

    private static func standingString(_ state: StepState) -> String {
        switch state {
        case .doingNow: "doingNow"
        case .canStart: "canStart"
        case .waiting: "waiting"
        case .done: "done"
        }
    }

    private static func estimateCardHeight(card: FlowLayout.Card, cardWidth: CGFloat, nodeByID: [Int: FlowLayout.Node]) -> CGFloat {
        switch card.kind {
        case .outside:
            return 56
        case .stage:
            return 88
        case .step:
            guard let id = card.stepIDs.first, let node = nodeByID[id] else { return 64 }
            let charsPerLine = max(18, Int((Double(cardWidth) - 44) / 7.5))
            let titleLines = max(1, (node.step.title.count + charsPerLine - 1) / charsPerLine)
            let hasMeta = node.step.dueDate != nil || node.isGoal || node.state == .doingNow || !node.waitingNames.isEmpty
            return CGFloat(34 + titleLines * 20 + (hasMeta ? 20 : 0))
        }
    }
}
