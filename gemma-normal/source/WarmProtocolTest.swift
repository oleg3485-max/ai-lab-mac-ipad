import Foundation
@main struct WarmProtocolTest {
 static func main() throws {
    func reject(_ block: () throws -> Void) { do { try block(); fatalError("accepted invalid") } catch {} }
    let a = try WarmTurn(count: 57, cap: 128), b = try WarmTurn(count: 91, cap: 64)
    let close = try WarmTurn(count: 0, cap: 0)
    let decodedTurn = try WarmTurn(a.payload); precondition(decodedTurn == a)
    reject { _ = try WarmTurn(count: 300, cap: 128) }
    reject { _ = try WarmTurn(count: 0, cap: 1) }
    reject { _ = try WarmTurn(Data([1])) }
    var s = try WarmTurnState(first: a, maxTurns: 4)
    reject { try s.command(b, request: 2) }
    reject { try s.command(close, request: 2) }
    reject { try s.command(a, request: 3) }
    try s.command(a, request: 2)
    reject { try s.command(b, request: 3) }
    let r = try WarmReset(baseline: 5_600_000_000, active: 5_600_000_000, cache: 0)
    let decodedReset = try WarmReset(r.payload); precondition(decodedReset == r)
    reject { _ = try WarmReset(baseline: 1, active: 1, cache: 1) }
    try s.reset(r, request: 2)
    try s.command(b, request: 3)
    reject { try s.reset(WarmReset(baseline: 1, active: 1, cache: 0), request: 3) }
    try s.reset(r, request: 3)
    try s.command(close, request: 4)
    reject { try s.clean(active: 1, cache: 0, request: 3) }
    try s.clean(active: 0, cache: 0, request: 3)
    precondition(s.phase == .closed && s.completed == 2)
    reject { try s.command(a, request: 4) }
    var f = try WarmTurnState(first: a, maxTurns: 2)
    try f.command(a, request: 2);try f.reset(r, request: 2)
    try f.command(b, request: 3);try f.reset(r, request: 3)
    precondition(f.phase == .closing);try f.clean(active: 0, cache: 0, request: 3)
    print("PASS WarmTurn model-free typed protocol and state transitions")
 }
}
