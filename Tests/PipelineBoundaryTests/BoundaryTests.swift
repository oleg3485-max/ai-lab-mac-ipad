import XCTest
@testable import PipelineBoundary

final class BoundaryTests: XCTestCase {
    func testLoopbackPipeline() throws {
        let key = try SessionKey(hex: SessionKey.randomHex())
        let listener = try OneShotListener(localIP: "127.0.0.1", peerIP: "127.0.0.1", port: 0, allowLoopback: true)
        let done = expectation(description: "server completed")
        DispatchQueue.global().async {
            do { let actual = try listener.serve(key: key, timeout: 3); XCTAssertEqual(actual, [3, 6]) }
            catch { XCTFail("server error: \(error)") }
            done.fulfill()
        }
        XCTAssertEqual(try ProBoundary.run(localIP: "127.0.0.1", peerIP: "127.0.0.1", port: listener.port, key: key, timeout: 3, allowLoopback: true), [3, 6])
        wait(for: [done], timeout: 4)
        XCTAssertThrowsError(try listener.serve(key: key, timeout: 1))
    }
    func testWrongKey() throws {
        let key = try SessionKey(hex: SessionKey.randomHex()), other = try SessionKey(hex: SessionKey.randomHex())
        let listener = try OneShotListener(localIP: "127.0.0.1", peerIP: "127.0.0.1", port: 0, allowLoopback: true)
        let done = expectation(description: "server rejected")
        DispatchQueue.global().async {
            do { _ = try listener.serve(key: key, timeout: 2); XCTFail("wrong key accepted") } catch { }
            done.fulfill()
        }
        XCTAssertThrowsError(try ProBoundary.run(localIP: "127.0.0.1", peerIP: "127.0.0.1", port: listener.port, key: other, timeout: 2, allowLoopback: true))
        wait(for: [done], timeout: 3)
    }
    func testTimeoutAndInvalid() throws {
        XCTAssertThrowsError(try SessionKey(hex: ""))
        XCTAssertThrowsError(try OneShotListener(localIP: "127.0.0.1", peerIP: "127.0.0.1", port: 50000))
        let listener = try OneShotListener(localIP: "127.0.0.1", peerIP: "127.0.0.1", port: 0, allowLoopback: true)
        XCTAssertThrowsError(try listener.serve(key: SessionKey(hex: SessionKey.randomHex()), timeout: 0.1))
    }
}
