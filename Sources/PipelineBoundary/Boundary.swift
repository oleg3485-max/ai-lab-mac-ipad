import Foundation
import Darwin
import CryptoKit
import Security

public enum BoundaryError: Error { case invalid, io, timeout, authentication, protocolViolation }
public struct SessionKey {
    fileprivate let key: SymmetricKey
    public static func randomHex() throws -> String {
        var bytes = [UInt8](repeating: 0, count: 32)
        guard SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) == errSecSuccess else { throw BoundaryError.io }
        return bytes.map { String(format: "%02x", $0) }.joined()
    }
    public init(hex: String) throws {
        guard hex.utf8.count == 64, hex.utf8.allSatisfy({ (48...57).contains($0) || (65...70).contains($0) || (97...102).contains($0) }) else { throw BoundaryError.invalid }
        var data = Data()
        for _ in stride(from: 0, to: 64, by: 2) {
            let start = hex.index(hex.startIndex, offsetBy: data.count * 2)
            let end = hex.index(start, offsetBy: 2)
            guard let byte = UInt8(hex[start..<end], radix: 16) else { throw BoundaryError.invalid }
            data.append(byte)
        }
        guard data.count == 32 else { throw BoundaryError.invalid }
        key = SymmetricKey(data: data)
    }
}
private struct Envelope: Codable, Equatable {
    let kind: String
    let nonce: String
    let sequence: Int
    let vector: [Int]
}
private let maxFrame = 1024
private func encode(_ value: Envelope, _ key: SessionKey) throws -> Data {
    let body = try JSONEncoder().encode(value)
    guard body.count > 0, body.count + 32 <= maxFrame else { throw BoundaryError.invalid }
    let tag = Data(HMAC<SHA256>.authenticationCode(for: body, using: key.key))
    let count = UInt32(body.count + tag.count)
    var size = count.bigEndian
    var packet = Data(bytes: &size, count: 4)
    packet.append(body); packet.append(tag)
    return packet
}
private func decode(_ packet: Data, _ key: SessionKey) throws -> Envelope {
    guard packet.count > 32, packet.count <= maxFrame else { throw BoundaryError.protocolViolation }
    let body = packet.dropLast(32), tag = packet.suffix(32)
    guard HMAC<SHA256>.isValidAuthenticationCode(tag, authenticating: body, using: key.key) else { throw BoundaryError.authentication }
    return try JSONDecoder().decode(Envelope.self, from: body)
}
private struct Deadline {
    let end: UInt64
    init(seconds: Double) throws {
        guard seconds.isFinite, seconds > 0, seconds <= 30 else { throw BoundaryError.invalid }
        end = DispatchTime.now().uptimeNanoseconds + UInt64(seconds * 1_000_000_000)
    }
    func milliseconds() throws -> Int32 {
        let now = DispatchTime.now().uptimeNanoseconds
        guard now < end else { throw BoundaryError.timeout }
        return Int32(max(1, (end - now) / 1_000_000))
    }
}
private func wait(_ fd: Int32, _ events: Int16, _ deadline: Deadline) throws {
    while true {
        var descriptor = pollfd(fd: fd, events: events, revents: 0)
        let result = poll(&descriptor, 1, try deadline.milliseconds())
        if result < 0 && errno == EINTR { continue }
        guard result > 0 else { throw result == 0 ? BoundaryError.timeout : BoundaryError.io }
        guard descriptor.revents & events != 0 else { throw BoundaryError.io }
        return
    }
}
private func address(_ text: String, _ port: UInt16, allowLoopback: Bool) throws -> sockaddr_in {
    var a = sockaddr_in()
    a.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
    a.sin_family = sa_family_t(AF_INET)
    a.sin_port = port.bigEndian
    guard inet_pton(AF_INET, text, &a.sin_addr) == 1 else { throw BoundaryError.invalid }
    let host = UInt32(bigEndian: a.sin_addr.s_addr)
    let linkLocal = host & 0xffff0000 == 0xa9fe0000
    let loop = host == 0x7f000001
    guard linkLocal || (allowLoopback && loop) else { throw BoundaryError.invalid }
    return a
}
private func withAddress<T>(_ address: inout sockaddr_in, _ fn: (UnsafePointer<sockaddr>, socklen_t) -> T) -> T {
    withUnsafePointer(to: &address) { p in
        p.withMemoryRebound(to: sockaddr.self, capacity: 1) { fn($0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
    }
}
private func configure(_ fd: Int32) throws {
    let flags = fcntl(fd, F_GETFL)
    guard flags >= 0, fcntl(fd, F_SETFL, flags | O_NONBLOCK) == 0 else { throw BoundaryError.io }
    var one: Int32 = 1
    guard setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout<Int32>.size)) == 0 else { throw BoundaryError.io }
}
private func socketFD() throws -> Int32 {
    let fd = socket(AF_INET, SOCK_STREAM, IPPROTO_TCP)
    guard fd >= 0 else { throw BoundaryError.io }
    do { try configure(fd); return fd } catch { close(fd); throw error }
}
private func sendFrame(_ fd: Int32, _ value: Envelope, _ key: SessionKey, _ deadline: Deadline) throws {
    let packet = try encode(value, key)
    var offset = 0
    while offset < packet.count {
        try wait(fd, Int16(POLLOUT), deadline)
        let n = packet.withUnsafeBytes { p in send(fd, p.baseAddress!.advanced(by: offset), packet.count - offset, 0) }
        if n < 0 && (errno == EINTR || errno == EAGAIN) { continue }
        guard n > 0 else { throw BoundaryError.io }
        offset += n
    }
}
private func exact(_ fd: Int32, _ bytes: Int, _ deadline: Deadline) throws -> Data {
    guard bytes > 0, bytes <= maxFrame else { throw BoundaryError.protocolViolation }
    var result = Data(count: bytes)
    var offset = 0
    while offset < bytes {
        try wait(fd, Int16(POLLIN), deadline)
        let n = result.withUnsafeMutableBytes { p in recv(fd, p.baseAddress!.advanced(by: offset), bytes - offset, 0) }
        if n < 0 && (errno == EINTR || errno == EAGAIN) { continue }
        guard n > 0 else { throw BoundaryError.io }
        offset += n
    }
    return result
}
private func receiveFrame(_ fd: Int32, _ key: SessionKey, _ deadline: Deadline) throws -> Envelope {
    let header = try exact(fd, 4, deadline)
    let count = header.reduce(0) { ($0 << 8) | Int($1) }
    return try decode(exact(fd, count, deadline), key)
}
public final class OneShotListener {
    private var fd: Int32
    private let expected: sockaddr_in
    public let port: UInt16
    public init(localIP: String, peerIP: String, port: UInt16, allowLoopback: Bool = false) throws {
        guard port != 0 || allowLoopback else { throw BoundaryError.invalid }
        var local = try address(localIP, port, allowLoopback: allowLoopback)
        expected = try address(peerIP, 0, allowLoopback: allowLoopback)
        let newFD = try socketFD()
        fd = newFD
        do {
            guard withAddress(&local, { bind(newFD, $0, $1) }) == 0, listen(newFD, 1) == 0 else { throw BoundaryError.io }
            var size = socklen_t(MemoryLayout<sockaddr_in>.size)
            let result = withUnsafeMutablePointer(to: &local) { p in p.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(newFD, $0, &size) } }
            guard result == 0 else { throw BoundaryError.io }
            self.port = UInt16(bigEndian: local.sin_port)
        } catch { close(fd); fd = -1; throw error }
    }
    deinit { if fd >= 0 { close(fd) } }
    public func serve(key: SessionKey, timeout: Double = 15) throws -> [Int] {
        guard fd >= 0 else { throw BoundaryError.protocolViolation }
        let listener = fd; fd = -1
        defer { close(listener) }
        let deadline = try Deadline(seconds: timeout)
        try wait(listener, Int16(POLLIN), deadline)
        var peer = sockaddr_in(), size = socklen_t(MemoryLayout<sockaddr_in>.size)
        let connection = withUnsafeMutablePointer(to: &peer) { p in p.withMemoryRebound(to: sockaddr.self, capacity: 1) { accept(listener, $0, &size) } }
        guard connection >= 0 else { throw BoundaryError.io }
        defer { close(connection) }
        guard peer.sin_addr.s_addr == expected.sin_addr.s_addr else { throw BoundaryError.authentication }
        try configure(connection)
        let nonce = try SessionKey.randomHex()
        try sendFrame(connection, Envelope(kind: "challenge", nonce: nonce, sequence: 0, vector: []), key, deadline)
        let request = try receiveFrame(connection, key, deadline)
        guard request.kind == "activation", request.nonce == nonce, request.sequence == 1, request.vector.count == 2, request.vector.allSatisfy({ (-1000...1000).contains($0) }) else { throw BoundaryError.protocolViolation }
        // Synthetic layer boundary only, not a language-model forward.
        let result = zip(request.vector, [1, 2]).map(+)
        try sendFrame(connection, Envelope(kind: "result", nonce: nonce, sequence: 2, vector: result), key, deadline)
        let ack = try receiveFrame(connection, key, deadline)
        guard ack == Envelope(kind: "ack", nonce: nonce, sequence: 3, vector: result) else { throw BoundaryError.protocolViolation }
        return result
    }
}
public enum ProBoundary {
    public static func run(localIP: String, peerIP: String, port: UInt16, key: SessionKey, timeout: Double = 15, allowLoopback: Bool = false) throws -> [Int] {
        guard port != 0 else { throw BoundaryError.invalid }
        var local = try address(localIP, 0, allowLoopback: allowLoopback)
        var other = try address(peerIP, port, allowLoopback: allowLoopback)
        let fd = try socketFD(); defer { close(fd) }
        guard withAddress(&local, { bind(fd, $0, $1) }) == 0 else { throw BoundaryError.io }
        let deadline = try Deadline(seconds: timeout)
        let rc = withAddress(&other) { connect(fd, $0, $1) }
        if rc != 0 {
            guard errno == EINPROGRESS else { throw BoundaryError.io }
            try wait(fd, Int16(POLLOUT), deadline)
            var error: Int32 = 0, size = socklen_t(MemoryLayout<Int32>.size)
            guard getsockopt(fd, SOL_SOCKET, SO_ERROR, &error, &size) == 0, error == 0 else { throw BoundaryError.io }
        }
        let challenge = try receiveFrame(fd, key, deadline)
        guard challenge.kind == "challenge", challenge.sequence == 0, challenge.vector.isEmpty, challenge.nonce.utf8.count == 64 else { throw BoundaryError.protocolViolation }
        let vector = [1, 2].map { $0 * 2 }
        try sendFrame(fd, Envelope(kind: "activation", nonce: challenge.nonce, sequence: 1, vector: vector), key, deadline)
        let result = try receiveFrame(fd, key, deadline)
        guard result == Envelope(kind: "result", nonce: challenge.nonce, sequence: 2, vector: [3, 6]) else { throw BoundaryError.protocolViolation }
        try sendFrame(fd, Envelope(kind: "ack", nonce: challenge.nonce, sequence: 3, vector: result.vector), key, deadline)
        return result.vector
    }
}
