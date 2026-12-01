import Foundation
import Testing
import HLAgent

@Test func retryRetainsOldHistoryAndRestoresOnlyTheChosenBranch() {
    let ids = (0..<7).map { _ in UUID() }
    func node(_ index: Int, _ parent: Int? = nil) -> SessionTree.Node {
        .init(id: ids[index], parent: parent.map { ids[$0] }, root: false, date: Date(timeIntervalSince1970: Double(index)))
    }
    // The first four nodes came from a linear store without parent fields.
    let tree = SessionTree([node(3), node(0), node(2), node(1), node(6, 5), node(4, 0), node(5, 4)])
    #expect(tree.leaves == [ids[3], ids[6]])
    #expect(tree.path(to: ids[3]) == Array(ids[0...3]))
    #expect(tree.path(to: ids[6]) == [ids[0], ids[4], ids[5], ids[6]])
    #expect(tree.selectedLeaf(saved: ids[3], matching: nil) == ids[3])
    #expect(tree.selectedLeaf(saved: ids[3], matching: ids[4]) == ids[6])
    #expect(tree.selectedLeaf(saved: ids[3], matching: ids[0]) == ids[3])
}

@Test func separateRootsAndDanglingParentsNeverMixBranchContext() {
    let old = UUID(), fresh = UUID(), missing = UUID(), orphan = UUID()
    let tree = SessionTree([
        .init(id: old, parent: nil, root: false, date: .distantPast),
        .init(id: fresh, parent: nil, root: true, date: .now),
        .init(id: orphan, parent: missing, root: false, date: .distantFuture)
    ])
    #expect(tree.path(to: fresh) == [fresh])
    #expect(tree.path(to: orphan) == [orphan])
    #expect(tree.path(to: missing).isEmpty)
}
