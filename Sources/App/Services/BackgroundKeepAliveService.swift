import Foundation
import AVFoundation
import Network

/// Keeps the Mihomo SOCKS5/HTTP engine running 24/7 in the background on non-jailbroken iPhones
/// signed with a Free Apple ID (BariStore) or inside LiveContainer, without requiring VPN NetworkExtension entitlements.
public final class BackgroundKeepAliveService {
    public static let shared = BackgroundKeepAliveService()

    private var audioPlayer: AVAudioPlayer?
    private var pacListener: NWListener?
    private let pacQueue = DispatchQueue(label: "com.clashvninja.ios.pac", qos: .utility)
    public let pacPort: UInt16 = 7899

    private init() {}

    public func start(keepAliveAudio: Bool = true) {
        if keepAliveAudio {
            startSilentAudioLoop()
        }
        startLocalPACServer()
    }

    public func stop() {
        stopSilentAudioLoop()
        stopLocalPACServer()
    }

    // MARK: - Silent PCM Audio Loop (MixWithOthers, Zero Audible Output)

    private func startSilentAudioLoop() {
        guard audioPlayer == nil || audioPlayer?.isPlaying == false else { return }
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, mode: .default, options: [.mixWithOthers])
            try session.setActive(true)

            let wavData = Self.makeOneSecondSilentWAV()
            let player = try AVAudioPlayer(data: wavData, fileTypeHint: AVFileType.wav.rawValue)
            player.numberOfLoops = -1
            // Non-zero gain on all-zero PCM samples outputs mathematical silence while preventing CoreAudio idle suspension
            player.volume = 0.01
            player.prepareToPlay()
            player.play()
            self.audioPlayer = player
        } catch {
            // Ignore audio session error inside restricted containers
        }
    }

    private func stopSilentAudioLoop() {
        audioPlayer?.stop()
        audioPlayer = nil
        try? AVAudioSession.sharedInstance().setActive(false, options: [.notifyOthersOnDeactivation])
    }

    private static func makeOneSecondSilentWAV() -> Data {
        let sampleRate: UInt32 = 8000
        let numChannels: UInt16 = 1
        let bitsPerSample: UInt16 = 16
        let byteRate: UInt32 = sampleRate * UInt32(numChannels) * UInt32(bitsPerSample / 8)
        let blockAlign: UInt16 = numChannels * (bitsPerSample / 8)
        let pcmDataSize: UInt32 = byteRate // 1 second of 16-bit mono silence (16,000 zero bytes)
        let riffChunkSize: UInt32 = 36 + pcmDataSize

        var data = Data(capacity: Int(44 + pcmDataSize))
        data.append(contentsOf: Array("RIFF".utf8))
        data.appendUInt32LE(riffChunkSize)
        data.append(contentsOf: Array("WAVE".utf8))
        data.append(contentsOf: Array("fmt ".utf8))
        data.appendUInt32LE(16)            // Subchunk1Size (PCM)
        data.appendUInt16LE(1)             // AudioFormat = 1 (Linear PCM)
        data.appendUInt16LE(numChannels)
        data.appendUInt32LE(sampleRate)
        data.appendUInt32LE(byteRate)
        data.appendUInt16LE(blockAlign)
        data.appendUInt16LE(bitsPerSample)
        data.append(contentsOf: Array("data".utf8))
        data.appendUInt32LE(pcmDataSize)
        data.append(Data(count: Int(pcmDataSize))) // All 0x00 samples
        return data
    }

    // MARK: - Local PAC HTTP Server (http://127.0.0.1:7899/pac.js)

    private func startLocalPACServer() {
        guard pacListener == nil, let port = NWEndpoint.Port(rawValue: pacPort) else { return }
        do {
            let parameters = NWParameters.tcp
            parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: port)
            let listener = try NWListener(using: parameters)
            listener.newConnectionHandler = { [weak self] conn in
                self?.handlePACConnection(conn)
            }
            listener.start(queue: pacQueue)
            self.pacListener = listener
        } catch {
            // Port already bound or unavailable
        }
    }

    private func stopLocalPACServer() {
        pacListener?.cancel()
        pacListener = nil
    }

    private func handlePACConnection(_ connection: NWConnection) {
        connection.start(queue: pacQueue)
        connection.receive(minimumIncompleteLength: 1, maximumLength: 4096) { _, _, _, _ in
            let pacJS = """
            function FindProxyForURL(url, host) {
                if (isPlainHostName(host) ||
                    shExpMatch(host, "*.local") ||
                    shExpMatch(host, "*.lan") ||
                    host === "localhost" ||
                    /^127(?:[.][0-9]{1,3}){3}$/.test(host) ||
                    host === "::1" || host === "[::1]") {
                    return "DIRECT";
                }
                return "PROXY 127.0.0.1:7890; SOCKS5 127.0.0.1:1080; DIRECT";
            }
            """
            let bodyData = Data(pacJS.utf8)
            let header = """
            HTTP/1.1 200 OK\r
            Content-Type: application/x-ns-proxy-autoconfig; charset=utf-8\r
            Content-Length: \(bodyData.count)\r
            Cache-Control: no-cache\r
            Connection: close\r
            \r

            """
            var payload = Data(header.utf8)
            payload.append(bodyData)

            connection.send(content: payload, completion: .contentProcessed { _ in
                connection.cancel()
            })
        }
    }
}

private extension Data {
    mutating func appendUInt16LE(_ value: UInt16) {
        var le = value.littleEndian
        Swift.withUnsafeBytes(of: &le) { append(contentsOf: $0) }
    }

    mutating func appendUInt32LE(_ value: UInt32) {
        var le = value.littleEndian
        Swift.withUnsafeBytes(of: &le) { append(contentsOf: $0) }
    }
}
