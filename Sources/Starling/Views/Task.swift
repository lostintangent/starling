extension View {
    /// Runs `action` while the view is shown, as SwiftUI's does: it starts when the view appears and is cancelled
    /// when the view goes. It runs on the main actor once the actor is free, which is after the frame that first
    /// shows the view is written, so work it starts never holds up that frame.
    public func task(priority: TaskPriority = .userInitiated,
                     _ action: @escaping @MainActor () async -> Void) -> some View {
        TaskHandler(priority: priority, action: action, content: self)
    }
}

struct TaskHandler<Content: View>: View, Modifier {
    let priority: TaskPriority
    let action: @MainActor () async -> Void
    let content: Content

    func mount(_ node: Node, in tree: ViewTree) {
        node.cache = ViewTask(Task(priority: priority) { await action() })
    }

    func unmount(_ node: Node, from tree: ViewTree) {
        (node.cache as? ViewTask)?.task.cancel()
    }
}

/// The task a view runs while it's shown.
final class ViewTask {
    let task: Task<Void, Never>
    init(_ task: Task<Void, Never>) { self.task = task }
}
