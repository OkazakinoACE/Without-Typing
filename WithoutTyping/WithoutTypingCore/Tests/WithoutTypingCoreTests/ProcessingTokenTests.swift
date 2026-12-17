import Testing
import Foundation
@testable import WithoutTypingCore

@Suite("ProcessingToken 世代記號（P0-2）")
struct ProcessingTokenTests {
    @Test("開始→完成→被接受")
    func acceptCurrent() {
        let gate = ProcessingGate()
        let id = gate.begin()
        #expect(gate.isCurrent(id))
    }

    @Test("開始→取消→舊結果被丟棄")
    func discardAfterCancel() {
        let gate = ProcessingGate()
        let id = gate.begin()
        gate.cancel()
        #expect(!gate.isCurrent(id))
    }

    @Test("連續兩次開始，只接受最新那次")
    func onlyLatestAccepted() {
        let gate = ProcessingGate()
        let first = gate.begin()
        let second = gate.begin()
        #expect(!gate.isCurrent(first))
        #expect(gate.isCurrent(second))
    }

    @Test("nil 記號一律不被接受")
    func nilNeverAccepted() {
        #expect(!ProcessingGate().isCurrent(UUID()))
        let gate = ProcessingGate()
        _ = gate.begin()
        #expect(!gate.isCurrent(UUID()))
    }

    @Test("純函式版本：current 為 nil 時回傳 false")
    func staticIsCurrent() {
        let id = UUID()
        #expect(!ProcessingToken.isCurrent(id, current: nil))
        #expect(!ProcessingToken.isCurrent(nil, current: id))
        #expect(ProcessingToken.isCurrent(id, current: id))
        #expect(!ProcessingToken.isCurrent(UUID(), current: id))
    }
}