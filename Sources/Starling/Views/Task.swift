extension View {
    /// Runs `action` while the view is shown, as SwiftUI's does: it starts when the view appears and is cancelled
    /// when the view goes. It runs on the main actor once the actor is free, which is after the frame that first
    /// shows the view is written, so work it starts never holds up that frame.
    public func task(priority: TaskPriority = .userInitiated,
                     _ action: @escaping @MainActor () async -> Void) -> some View {
        TaskHandler(priority: priority, action: action, content: self)
    }
}

struct TaskHandler<Content: View>: View, Modifier, Stateless {
    let priority: TaskPriority
    let action: @MainActor () async -> Void
    let content: Content

    // The node keeps the task, to cancel it.
    func mount(_ node: Node, in tree: ViewTree) { node.cache = RunningTask(Task(priority: priority) { await action() }) }
    func unmount(_ node: Node, from tree: ViewTree) { (node.cache as? RunningTask)?.task.cancel() }
}

/// A task cancelled when the node holding it goes, so one still running when its whole tree goes is cancelled too.
private final class RunningTask {
    let task: Task<Void, Never>
    init(_ task: Task<Void, Never>) { self.task = task }
    deinit { task.cancel() }
}
