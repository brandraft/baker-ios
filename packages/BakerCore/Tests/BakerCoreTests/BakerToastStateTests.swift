import XCTest
@testable import BakerCore

@MainActor final class BakerToastStateTests: XCTestCase {
    func testReplacingToastPreservesNewUndoAfterOldDeadline() async throws {
        let state = BakerToastState()
        var undone: [String] = []
        state.post("First", duration: .milliseconds(20)) { undone.append("First") }
        let first = try XCTUnwrap(state.current?.id)
        state.post("Second", duration: .seconds(60)) { undone.append("Second") }
        let second = try XCTUnwrap(state.current?.id)
        try await Task.sleep(for: .milliseconds(60))
        state.undo(id: first)
        XCTAssertEqual(state.current?.id, second)
        state.undo(id: second)
        state.undo(id: second)
        XCTAssertNil(state.current)
        XCTAssertEqual(undone, ["Second"])
    }
}
