import Foundation
import Observation

/// The values typed in a page's session, observed one block at a time: changing one value only redraws the views
/// that read that block, not the whole page.
@Observable
public final class SessionValues {
    @Observable
    final class Box {
        var value: BlockValue?
        init(_ value: BlockValue?) { self.value = value }
    }

    /// Everything about the session except its values.
    private var head: PageSession
    /// Bumped when a value appears where there was none, so readers of the whole session notice it.
    private var structure = 0
    @ObservationIgnored private var boxes: [String: Box] = [:]

    public init(_ session: PageSession) {
        head = session
        head.values = [:]
        boxes = session.values.mapValues { Box($0) }
    }

    public var id: UUID { head.id }
    public var pageID: UUID { head.pageID }
    public var tabID: UUID { head.tabID }
    public var isFinished: Bool { head.isFinished }

    /// The whole session as plain data. Reading it depends on every value.
    public var session: PageSession {
        _ = structure
        var result = head
        result.values = boxes.compactMapValues(\.value)
        return result
    }

    public func value(for blockID: UUID) -> BlockValue? { box(blockID.uuidString).value }

    public func set(_ value: BlockValue?, for blockID: UUID) { set(value, key: blockID.uuidString) }

    /// Shows another session (or an edited copy of this one).
    public func replace(with session: PageSession) {
        var newHead = session
        newHead.values = [:]
        if newHead != head { head = newHead }
        for key in Set(boxes.keys).union(session.values.keys) { set(session.values[key], key: key) }
    }

    private func set(_ value: BlockValue?, key: String) {
        let box = box(key)
        guard box.value != value else { return }
        let appeared = box.value == nil
        box.value = value
        if appeared { structure += 1 }
    }

    private func box(_ key: String) -> Box {
        if let box = boxes[key] { return box }
        let box = Box(nil)
        boxes[key] = box
        return box
    }
}
