import CoreMotion
import WatchConnectivity

struct StreamStats: Sendable {
    var samples = 0
    var packetsSent = 0
    var packetsDropped = 0
}

/// Reads CMDeviceMotion on a background queue, batches samples and sends them to the phone.
/// All mutable state is only touched on `queue` (a serial OperationQueue).
final class MotionPipeline: @unchecked Sendable {
    private let motion = CMMotionManager()
    private let queue: OperationQueue = {
        let q = OperationQueue()
        q.name = "MotionPipeline"
        q.maxConcurrentOperationCount = 1
        q.qualityOfService = .userInitiated
        return q
    }()

    private var batch: [MotionSample] = []
    private var batchSize = 10
    private var stats = StreamStats()

    /// Called on a background queue after each packet.
    var onStats: (@Sendable (StreamStats) -> Void)?

    var isAvailable: Bool { motion.isDeviceMotionAvailable }

    func start(rateHz: Double, batchSize: Int) {
        queue.addOperation { [self] in
            self.batch.removeAll(keepingCapacity: true)
            self.stats = StreamStats()
            self.batchSize = max(1, batchSize)
        }
        motion.deviceMotionUpdateInterval = 1.0 / rateHz
        motion.startDeviceMotionUpdates(to: queue) { [weak self] deviceMotion, _ in
            guard let self, let deviceMotion else { return }
            self.handle(deviceMotion)
        }
    }

    func stop() {
        motion.stopDeviceMotionUpdates()
        queue.addOperation { [weak self] in self?.flush() }
    }

    private func handle(_ dm: CMDeviceMotion) {
        let sample = MotionSample(
            timestamp: dm.timestamp,
            accX: Float(dm.userAcceleration.x), accY: Float(dm.userAcceleration.y), accZ: Float(dm.userAcceleration.z),
            gravX: Float(dm.gravity.x), gravY: Float(dm.gravity.y), gravZ: Float(dm.gravity.z),
            gyroX: Float(dm.rotationRate.x), gyroY: Float(dm.rotationRate.y), gyroZ: Float(dm.rotationRate.z),
            roll: Float(dm.attitude.roll), pitch: Float(dm.attitude.pitch), yaw: Float(dm.attitude.yaw)
        )
        batch.append(sample)
        stats.samples += 1
        if batch.count >= batchSize { flush() }
    }

    private func flush() {
        guard !batch.isEmpty else { return }
        let data = MotionPacket.encode(batch)
        batch.removeAll(keepingCapacity: true)

        let session = WCSession.default
        if session.activationState == .activated && session.isReachable {
            session.sendMessageData(data, replyHandler: nil) { [weak self] _ in
                self?.queue.addOperation { self?.stats.packetsDropped += 1 }
            }
            stats.packetsSent += 1
        } else {
            stats.packetsDropped += 1
        }
        onStats?(stats)
    }
}
