import SwiftUI
import PipelineBoundary

@main
struct BoundaryApp: App {
    var body: some Scene { WindowGroup { BoundaryView() } }
}
struct BoundaryView: View {
    @State private var local = ""
    @State private var peer = ""
    @State private var port = ""
    @State private var secret = ""
    @State private var busy = false
    @State private var status = "Idle — model-free"
    var body: some View {
        Form {
            TextField("iPad cable IPv4", text: $local)
            TextField("Mac cable IPv4", text: $peer)
            TextField("One-shot TCP port", text: $port)
                .keyboardType(.numberPad)
            SecureField("Fresh 64-digit hex key", text: $secret)
            Button("Listen once (15 s)") { start() }.disabled(busy)
            Text(status)
        }
    }
    private func start() {
        guard let p = UInt16(port) else { status = "Invalid port"; return }
        let localIP = local, peerIP = peer, hex = secret
        secret = ""
        busy = true; status = "Listening once"
        DispatchQueue.global(qos: .utility).async {
            let message: String
            do {
                let listener = try OneShotListener(localIP: localIP, peerIP: peerIP, port: p)
                let output = try listener.serve(key: SessionKey(hex: hex))
                message = "Authenticated synthetic result: \(output)"
            } catch { message = "STOP — timeout or failed admission/transport" }
            DispatchQueue.main.async { status = message; busy = false }
        }
    }
}
