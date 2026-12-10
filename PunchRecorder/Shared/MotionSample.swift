import Foundation

/// One fused motion sample from the watch (CMDeviceMotion).
///
/// - `acc*`  : user acceleration (gravity removed), in g
/// - `grav*` : gravity vector, in g  (raw accelerometer = acc + grav)
/// - `gyro*` : rotation rate (gyroscope), in rad/s
/// - `roll/pitch/yaw` : attitude, in radians
struct MotionSample: Sendable {
    var timestamp: Double            // seconds since watch boot
    var accX: Float, accY: Float, accZ: Float
    var gravX: Float, gravY: Float, gravZ: Float
    var gyroX: Float, gyroY: Float, gyroZ: Float
    var roll: Float, pitch: Float, yaw: Float

    static let floatCount = 12

    /// Everything sent over the wire (includes attitude, which the CSV leaves out).
    var floats: [Float] {
        [accX, accY, accZ, gravX, gravY, gravZ, gyroX, gyroY, gyroZ, roll, pitch, yaw]
    }

    // MARK: CSV
    // Attitude (roll/pitch/yaw) is deliberately not exported: yaw's reference changes every
    // session and roll/pitch are redundant with gravity.

    static let csvHeader = "timestamp,accX,accY,accZ,gravX,gravY,gravZ,gyroX,gyroY,gyroZ"

    private var csvFloats: [Float] {
        [accX, accY, accZ, gravX, gravY, gravZ, gyroX, gyroY, gyroZ]
    }

    /// CSV row with the timestamp expressed relative to `t0` (start of the recording).
    func csvRow(relativeTo t0: Double) -> String {
        var fields = [String(format: "%.4f", timestamp - t0)]
        fields.reserveCapacity(10)
        for value in csvFloats { fields.append(String(format: "%.6f", value)) }
        return fields.joined(separator: ",")
    }
}

extension MotionSample {
    init(timestamp: Double, floats f: [Float]) {
        self.init(timestamp: timestamp,
                  accX: f[0], accY: f[1], accZ: f[2],
                  gravX: f[3], gravY: f[4], gravZ: f[5],
                  gyroX: f[6], gyroY: f[7], gyroZ: f[8],
                  roll: f[9], pitch: f[10], yaw: f[11])
    }
}

/// Compact binary encoding for a batch of samples sent over WatchConnectivity.
/// Layout: [version: UInt8] then per sample [timestamp: Float64][12 x Float32], little-endian.
enum MotionPacket {
    static let version: UInt8 = 1
    private static let sampleStride = 8 + MotionSample.floatCount * 4

    static func encode(_ samples: [MotionSample]) -> Data {
        var data = Data(capacity: 1 + samples.count * sampleStride)
        data.append(version)
        for sample in samples {
            append(sample.timestamp.bitPattern, to: &data)
            for value in sample.floats { append(value.bitPattern, to: &data) }
        }
        return data
    }

    static func decode(_ data: Data) -> [MotionSample]? {
        guard data.first == version else { return nil }
        let body = data.dropFirst()
        guard body.count % sampleStride == 0 else { return nil }

        var samples: [MotionSample] = []
        samples.reserveCapacity(body.count / sampleStride)
        body.withUnsafeBytes { raw in
            var offset = 0
            var floats = [Float](repeating: 0, count: MotionSample.floatCount)
            while offset < raw.count {
                let t = Double(bitPattern: UInt64(littleEndian: raw.loadUnaligned(fromByteOffset: offset, as: UInt64.self)))
                offset += 8
                for i in 0..<MotionSample.floatCount {
                    floats[i] = Float(bitPattern: UInt32(littleEndian: raw.loadUnaligned(fromByteOffset: offset, as: UInt32.self)))
                    offset += 4
                }
                samples.append(MotionSample(timestamp: t, floats: floats))
            }
        }
        return samples
    }

    private static func append<T: FixedWidthInteger>(_ value: T, to data: inout Data) {
        withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) }
    }
}

/// Keys for small control messages exchanged over WatchConnectivity.
enum LinkMessage {
    static let event = "event"
    static let rate = "rate"
    static let kind = "kind"

    // watch -> phone
    static let streamStarted = "streamStarted"
    static let streamStopped = "streamStopped"

    // phone -> watch
    static let haptic = "haptic"
    enum Haptic {
        static let tick = "tick"
        static let start = "start"
        static let stop = "stop"
    }
}
