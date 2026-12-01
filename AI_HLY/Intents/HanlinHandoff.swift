import HLFoundation
import SwiftData
import SwiftUI

extension View {
    func hanlinHandoff(_ kind: HandoffTarget.Kind, id: UUID?, title: String) -> some View {
        userActivity(HandoffTarget.activityType, isActive: id != nil) { activity in
            if let id { HandoffTarget(kind, id: id).configure(activity, title: title) }
        }
    }
}

enum HandoffDestination {
    case chat(ChatRecords)
    case document(KnowledgeRecords)
    case output(WorkspaceOutputEntity)

    @MainActor static func resolve(_ target: HandoffTarget, context: ModelContext) async throws -> Self? {
        let id = target.id
        switch target.kind {
        case .chat:
            var request = FetchDescriptor<ChatRecords>(predicate: #Predicate { $0.id == id })
            request.fetchLimit = 1
            return try context.fetch(request).first.map(Self.chat)
        case .document:
            var request = FetchDescriptor<KnowledgeRecords>(predicate: #Predicate { $0.id == id })
            request.fetchLimit = 1
            return try context.fetch(request).first.map(Self.document)
        case .output:
            return try await WorkspaceOutputQuery().entities(for: [id]).first.map(Self.output)
        }
    }
}
