import Foundation

enum WarmProtocolError: Error { case schema, sequence, timeout, reset }
struct WarmTurn: Equatable {
    let count: Int
    let cap: Int
    var closing: Bool { count == 0 && cap == 0 }
    init(count: Int, cap: Int) throws {
        guard (count == 0 && cap == 0) || (count >= 1 && count <= 320 && cap >= 1 && cap <= 128 && count + cap - 1 <= 320) else { throw WarmProtocolError.schema }
        self.count = count; self.cap = cap
    }
    init(_ payload: Data) throws {
        guard payload.count == 8 else { throw WarmProtocolError.schema }
        try self.init(count: Int(payload.prefix(4).withUnsafeBytes { $0.loadUnaligned(as: UInt32.self).bigEndian }),
                      cap: Int(payload.suffix(4).withUnsafeBytes { $0.loadUnaligned(as: UInt32.self).bigEndian }))
    }
    var payload: Data {
        [UInt32(count).bigEndian, UInt32(cap).bigEndian].withUnsafeBytes { Data($0) }
    }
}
struct WarmReset: Equatable {
    let baseline: UInt64
    let active: UInt64
    let cache: UInt64
    init(baseline: UInt64, active: UInt64, cache: UInt64) throws {
        guard baseline > 0, active == baseline, cache == 0 else { throw WarmProtocolError.reset }
        self.baseline = baseline; self.active = active; self.cache = cache
    }
    init(_ payload: Data) throws {
        guard payload.count == 24 else { throw WarmProtocolError.schema }
        let v = (0..<3).map { i in payload.subdata(in: 8*i..<8*(i+1)).withUnsafeBytes { $0.loadUnaligned(as: UInt64.self).bigEndian } }
        try self.init(baseline: v[0], active: v[1], cache: v[2])
    }
    var payload: Data { [baseline.bigEndian, active.bigEndian, cache.bigEndian].withUnsafeBytes { Data($0) } }
}
struct WarmTurnState {
    enum Phase: Equatable { case waiting, running, closing, closed }
    let first: WarmTurn
    let maxTurns: Int
    private(set) var completed = 0
    private(set) var phase: Phase = .waiting
    private(set) var baseline: UInt64?
    init(first: WarmTurn, maxTurns: Int) throws {
        guard !first.closing, (2...4).contains(maxTurns) else { throw WarmProtocolError.schema }
        self.first = first; self.maxTurns = maxTurns
    }
    var nextRequest: Int32 { Int32(2 + completed) }
    var lastRequest: Int32 { Int32(1 + completed) }
    mutating func command(_ turn: WarmTurn, request: Int32) throws {
        guard phase == .waiting, completed < maxTurns, request == nextRequest else { throw WarmProtocolError.sequence }
        if turn.closing {
            guard completed > 0 else { throw WarmProtocolError.sequence }
            phase = .closing
        } else {
            if completed == 0, turn != first { throw WarmProtocolError.sequence }
            phase = .running
        }
    }
    mutating func reset(_ proof: WarmReset, request: Int32) throws {
        guard phase == .running, request == nextRequest, baseline == nil || baseline == proof.baseline else { throw WarmProtocolError.sequence }
        baseline = proof.baseline
        completed += 1
        phase = completed == maxTurns ? .closing : .waiting
    }
    mutating func clean(active: UInt64, cache: UInt64, request: Int32) throws {
        guard phase == .closing, completed > 0, request == lastRequest, active == 0, cache == 0 else { throw WarmProtocolError.reset }
        phase = .closed
    }
}
