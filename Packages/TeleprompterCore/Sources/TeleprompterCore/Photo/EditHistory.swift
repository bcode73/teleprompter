import Foundation

/// Undo and redo for an editor's state.
///
/// Each `record` is one undo step, except that consecutive records with the
/// same merge key (one slider drag, say) collapse into a single step.
public struct EditHistory<State: Equatable & Sendable>: Sendable {
    public private(set) var current: State
    private var undoStack: [State] = []
    private var redoStack: [State] = []
    private var mergeKey: String?
    public let limit: Int

    public init(_ initial: State, limit: Int = 100) {
        current = initial
        self.limit = max(1, limit)
    }

    public var canUndo: Bool { !undoStack.isEmpty }
    public var canRedo: Bool { !redoStack.isEmpty }
    public var undoCount: Int { undoStack.count }

    /// Makes `state` current. With the same non-nil `mergeKey` as the
    /// previous record, it replaces that step instead of adding one.
    public mutating func record(_ state: State, mergeKey key: String? = nil) {
        guard state != current else { return }
        if let key, key == mergeKey, !undoStack.isEmpty {
            current = state
            redoStack.removeAll()
            if undoStack.last == current {
                // The merged changes returned to where the step began.
                undoStack.removeLast()
                mergeKey = nil
            }
            return
        }
        undoStack.append(current)
        if undoStack.count > limit {
            undoStack.removeFirst(undoStack.count - limit)
        }
        current = state
        redoStack.removeAll()
        mergeKey = key
    }

    /// Ends the current merge, so the next record starts a new step.
    public mutating func endMerging() {
        mergeKey = nil
    }

    public mutating func undo() {
        guard let previous = undoStack.popLast() else { return }
        redoStack.append(current)
        current = previous
        mergeKey = nil
    }

    public mutating func redo() {
        guard let next = redoStack.popLast() else { return }
        undoStack.append(current)
        current = next
        mergeKey = nil
    }

    /// Replaces the state and forgets all history.
    public mutating func reset(to state: State) {
        current = state
        undoStack.removeAll()
        redoStack.removeAll()
        mergeKey = nil
    }
}
