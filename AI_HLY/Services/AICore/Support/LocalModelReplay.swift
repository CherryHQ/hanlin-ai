import Foundation
import HLModels

enum LocalModelReplay {
    static let store = ModelReplayStore(directory: URL.applicationSupportDirectory.appending(component: "ModelTurnReplay"))

    static func remove(_ message: ChatMessages) {
        store.remove(message: message.id)
    }

    static func remove(_ record: ChatRecords) {
        for message in record.messages ?? [] { remove(message) }
    }
}
