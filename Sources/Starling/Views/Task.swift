extension View {
    /// Runs `action` while the view is shown, as SwiftUI's does: it starts when the view appears and is cancelled
    /// when the view goes. It runs on the main actor once the actor is free, which is after the frame that first
    /// shows the view is written, so work it starts never holds up that frame.
    public func task(priority: TaskPriority = .userInitiated,
                     _ action: @escaping @MainActor () async -> Void) -> some View {
        TaskHandler(id: true, priority: priority, action: action, content: self)
    }

    /// Runs `action` as above, and when `id` changes, cancels it and runs it again, as SwiftUI's does. With the
    /// environment's clock, it waits for a moment the way views do, which a test's clock moves:
    /// `.task(id: cursor) { try? await clock.sleep(for: .milliseconds(500)); … }`.
    public func task<ID: Equatable>(id: ID, priority: TaskPriority = .userInitiated,
                                    _ action: @escaping @MainActor () async -> Void) -> some View {
        TaskHandler(id: id, priority: priority, action: action, content: self)
    }
}

struct TaskHandler<ID: Equatable, Content: View>: View, Modifier, Stateless {
    let id: ID
    let priority: TaskPriority
    let action: @MainActor () async -> Void
    let content: Content

    // The node keeps the task, to cancel it, and the id it started for, to start it again when that changes.
    func children(of node: Node, in tree: ViewTree, into children: inout [ChildView]) {
        if (node.cache as? RunningTask<ID>)?.id != id {
            (node.cache as? RunningTask<ID>)?.task.cancel()
            let (priority, action) = (priority, action)
            node.cache = RunningTask(id: id, task: Task(priority: priority) { await action() })
        }
        collect(content, at: [], into: &children)
    }

    func unmount(_ node: Node, from tree: ViewTree) { (node.cache as? RunningTask<ID>)?.task.cancel() }
}

/// A task cancelled when the node holding it goes, so one still running when its whole tree goes is cancelled too.
private final class RunningTask<ID> {
    let id: ID
    let task: Task<Void, Never>

    init(id: ID, task: Task<Void, Never>) {
        self.id = id
        self.task = task
    }

    deinit { task.cancel() }
}
