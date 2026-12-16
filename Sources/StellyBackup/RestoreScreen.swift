import AppKit
import StellyCore
import SwiftUI

@MainActor
final class RestoreScreen: ObservableObject {
    @Published var taskID: UUID?
    @Published var snapshots: [Snapshot] = []
    @Published var snapshot: Snapshot?
    /// Folders opened so far; empty means the list of saved sources.
    @Published var path: [String] = []
    @Published var nodes: [Node] = []
    @Published var selection: Set<String> = []
    @Published var busy = false
    @Published var confirmOverwrite = false
    private var repo: ResticRepo?

    func selectTask(_ id: UUID?, model: AppModel) {
        (taskID, snapshots, snapshot, path, nodes, selection, repo) = (id, [], nil, [], [], [], nil)
        guard let task = model.tasks.first(where: { $0.id == id }) else { return }
        work(model) { restorer in
            guard let password = try model.secrets.get(task.id) else { throw RunError.noPassword }
            let repo = try Repository.resolve(task.destination, volumes: model.volumes, password: password)
            let found = try await restorer.snapshots(repo)
            (self.repo, self.snapshots) = (repo, found)
            self.snapshot = found.first
            try await self.load(restorer)
        }
    }

    func show(_ chosen: Snapshot?, model: AppModel) {
        (snapshot, path, selection) = (chosen, [], [])
        work(model) { try await self.load($0) }
    }

    func open(_ folder: String?, model: AppModel) {
        if let folder { path.append(folder) } else { _ = path.popLast() }
        work(model) { try await self.load($0) }
    }

    func restore(to target: RestoreTarget, model: AppModel) {
        guard let repo, let snapshot else { return }
        // Items inside a ticked folder are already included by it.
        let paths = selection.filter { coveringFolder($0, in: selection) == nil }
        work(model) { restorer in
            let folder = try await restorer.restore(
                repo, snapshot: snapshot.id, paths: Array(paths), to: target, now: Date())
            self.selection = []
            NSWorkspace.shared.open(folder)
            model.message = "Restauration terminée."
        }
    }

    private func load(_ restorer: Restorer) async throws {
        nodes = []
        guard let repo, let snapshot else { return }
        if let folder = path.last {
            nodes = try await restorer.list(repo, snapshot: snapshot.id, path: folder)
        } else {
            for source in snapshot.paths {
                let parent = (source as NSString).deletingLastPathComponent
                nodes += try await restorer.list(repo, snapshot: snapshot.id, path: parent)
                    .filter { $0.path == source }
            }
        }
    }

    private func work(_ model: AppModel, _ body: @escaping @MainActor (Restorer) async throws -> Void) {
        busy = true
        Task {
            defer { busy = false }
            do { try await body(Restorer(client: model.client)) } catch { model.message = describe(error) }
        }
    }
}
