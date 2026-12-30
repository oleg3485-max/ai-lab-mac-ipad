import Foundation
import PipelineBoundary
let args = CommandLine.arguments
do {
    if args.count == 2 && args[1] == "--new-key" {
        // Explicitly display a new transient key for manual local transfer only.
        print(try SessionKey.randomHex())
    } else {
        guard args.count == 4, let port = UInt16(args[3]) else {
            print("Usage: ailab-pro LOCAL_CABLE_IP IPAD_CABLE_IP PORT")
            print("Create a fresh manual key: ailab-pro --new-key")
            exit(2)
        }
        guard let text = readLine(), !text.isEmpty else { throw BoundaryError.invalid }
        let result = try ProBoundary.run(localIP: args[1], peerIP: args[2], port: port, key: try SessionKey(hex: text))
        print("Authenticated synthetic pipeline result: \(result)")
    }
} catch { print("STOP: synthetic boundary failed"); exit(1) }
