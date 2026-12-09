import Foundation
import SwiftData

// MARK: - Detection method

/// How a session was started. Per spec: gesture is the fast path, manual is the in-hand path,
/// auto is reserved for future automatic detection (not in MVP).
enum DetectionMethod: String, Codable {
    case gesture
    case manual
    case auto
}

/// Why a session ended. Distinguishes a clean stop from one the app never got to close —
/// the latter means capture died mid-night and the end time is a backdated estimate, not a
/// real wake time. Without this the two are indistinguishable in history, so a truncated
/// night silently reads as a real one.
enum EndReason: String, Codable {
    /// User tapped Stop in the app.
    case manualStop = "manual_stop"
    /// Stopped by the Shortcuts/Siri intent (e.g. an alarm automation).
    case intent
    /// The phone was picked up after sleep (`PickupDetector`); the end is the pickup.
    case pickup
    /// Never cleanly stopped — capture died (crash, or the app suspended) and the session was
    /// closed later: at the next launch, or once the app saw its windows had stopped. End time is
    /// the last window's, so the session is truncated at whatever point capture died.
    case recovered
}

/// Three-class staging target. N1/N2 are collapsed into light+wake (undetectable without EEG).
/// `unknown` is the honest default before/without a confident classification.
enum SleepStage: String, Codable {
    case deep
    case rem
    case lightWake = "light_wake"
    case unknown
}

// MARK: - SleepDay

/// Groups a primary sleep session plus any naps into one "sleep day".
/// Day boundary is configurable (default 6pm) so a 2am bedtime belongs to the prior day.
@Model
final class SleepDay {
    /// The calendar day this group represents (normalized to the day boundary).
    var date: Date
    @Relationship(deleteRule: .cascade, inverse: \SleepSession.day)
    var sessions: [SleepSession]

    init(date: Date) {
        self.date = date
        self.sessions = []
    }
}

// MARK: - SleepSession

/// One sleep event (a night, or a nap). Writes are incremental at the window level so a
/// crash loses at most one 30s window.
@Model
final class SleepSession {
    var startTime: Date
    var endTime: Date?
    var detectionMethodRaw: String
    /// Initial mic noise-floor baseline (dB-relative); refined adaptively during the session.
    var noiseFloorBaseline: Double?
    /// Optional user tags: e.g. "nap", "alcohol", "bad night".
    var tags: [String]
    var notes: String?
    /// Optional subjective restedness (1-3 faces). A *correlate* only — never training data.
    var restednessRating: Int?
    /// When this session was last exported to JSON. nil = never exported. Drives "export new" so a
    /// batch export skips nights already pulled to the Mac. It's the app's belief, not a Mac receipt —
    /// if the files are lost on the Mac, "export all" re-exports regardless of this stamp.
    var exportedAt: Date?
    /// How the session ended. nil on sessions recorded before this was added (they predate the
    /// distinction and can't be reclassified retroactively).
    var endReasonRaw: String?
    /// The device's UTC offset (seconds) at capture, e.g. -18000 for UTC-5. Stored so timestamps —
    /// which are written as UTC — can be shown in the LOCAL clock the night was actually recorded in.
    /// Captured automatically from TimeZone.current; nil on sessions recorded before this was added.
    var utcOffsetSeconds: Int?
    /// When the phone fell off the bed (`FallDetector`) and when it was next picked up; nil end if
    /// the night ended with it still on the floor. A phone on the floor can't feel the sleeper, so
    /// the windows in between measure nothing and the night's analyses leave them out.
    var floorStart: Date?
    var floorEnd: Date?

    @Relationship var day: SleepDay?
    @Relationship(deleteRule: .cascade, inverse: \SensorWindow.session)
    var windows: [SensorWindow]
    @Relationship(deleteRule: .cascade, inverse: \SleepPhase.session)
    var phases: [SleepPhase]
    /// Cached derived analyses (onset + HR track) so reopening a finished night is instant. Cascade so
    /// deleting the session removes its snapshot; recomputed automatically when the algorithm version bumps.
    @Relationship(deleteRule: .cascade, inverse: \SessionAnalysisCache.session)
    var analysisCache: SessionAnalysisCache?

    var detectionMethod: DetectionMethod {
        get { DetectionMethod(rawValue: detectionMethodRaw) ?? .manual }
        set { detectionMethodRaw = newValue.rawValue }
    }

    /// nil for sessions that predate end-reason tracking, or for one still recording.
    var endReason: EndReason? {
        get { endReasonRaw.flatMap(EndReason.init(rawValue:)) }
        set { endReasonRaw = newValue?.rawValue }
    }

    /// True when this session was closed by crash recovery rather than a real stop — its end
    /// time is an estimate and the night is cut short at whatever point capture died.
    var wasRecovered: Bool { endReason == .recovered }

    var isActive: Bool { endTime == nil }

    /// The windows that measured the sleeper, in order: all of them but those from the fall until
    /// the phone was picked up off the floor. Every analysis of the night reads these.
    var measuredWindows: [SensorWindow] {
        let sorted = windows.sorted { $0.startTime < $1.startTime }
        guard let from = floorStart else { return sorted }
        let to = floorEnd ?? .distantFuture
        return sorted.filter { $0.startTime.addingTimeInterval($0.windowSeconds) <= from || $0.startTime >= to }
    }

    var duration: TimeInterval {
        (endTime ?? Date()).timeIntervalSince(startTime)
    }

    init(startTime: Date = Date(), detectionMethod: DetectionMethod) {
        self.startTime = startTime
        self.endTime = nil
        self.detectionMethodRaw = detectionMethod.rawValue
        self.noiseFloorBaseline = nil
        self.tags = []
        self.notes = nil
        self.restednessRating = nil
        self.exportedAt = nil
        self.endReasonRaw = nil
        self.utcOffsetSeconds = TimeZone.current.secondsFromGMT(for: startTime)
        self.windows = []
        self.phases = []
        self.analysisCache = nil
    }
}

// MARK: - SleepPhase

/// A classified segment within a session. Confidence comes from the model, not a hand-set
/// ceiling. No user-correction field — corrections are not a training source.
@Model
final class SleepPhase {
    var startTime: Date
    var endTime: Date
    var stageRaw: String
    var confidence: Double
    /// Which classifier version produced this — so old phases can be re-evaluated.
    var classifierVersion: String

    @Relationship var session: SleepSession?

    var stage: SleepStage {
        get { SleepStage(rawValue: stageRaw) ?? .unknown }
        set { stageRaw = newValue.rawValue }
    }

    init(startTime: Date, endTime: Date, stage: SleepStage, confidence: Double, classifierVersion: String) {
        self.startTime = startTime
        self.endTime = endTime
        self.stageRaw = stage.rawValue
        self.confidence = confidence
        self.classifierVersion = classifierVersion
    }
}

// MARK: - SensorWindow

/// One 30-second analysis window. Holds all computed features from active sensors plus an
/// optional raw buffer. These feature vectors are the input a future GMM/HSMM is fit on.
@Model
final class SensorWindow {
    var startTime: Date
    /// Window length in seconds (normally 30; stored so it's explicit, not assumed).
    var windowSeconds: Double

    // Accelerometer features (computed per spec: jerk + activity count are day-one).
    var accelRMS: Double
    var accelJerkRMS: Double
    var accelActivityCount: Double
    var accelENMOMean: Double
    var immobilityRunLength: Int
    /// Smoothed tilt angle (van Hees z-angle), discretized posture, and posture changes.
    var tiltAngle: Double
    var postureChangeCount: Int
    /// Dense accel-magnitude envelope (`SomnyaConfig.accelEnvelopeHz`, gravity-removed) for this window. Captured so the
    /// breathing estimator can run on BED MOTION offline (ballistocardiography) — a silent,
    /// emission-free alternative to the mic when the phone rests on the mattress. Same "capture
    /// dense, re-slice forever" rationale as the audio envelope. Read it through `accelSamples`.
    /// This attribute holds nights recorded before Nov 2026; new ones use `accelEnvelopePacked`.
    var accelEnvelope: [Double]?
    /// The same envelope as raw Float32 bytes: 3.8 KB a window where the [Double] above is archived
    /// at 19 KB, and on seven real nights rounding to Float32 left the heart-rate track unchanged.
    var accelEnvelopePacked: Data?
    /// Dense gyro-magnitude envelope, recorded until Nov 2026. Fusing it with accel for heart rate
    /// was tested on five nights and made the track worse, so new windows keep only `gyroMean`.
    var gyroEnvelope: [Double]?
    /// Mean gyro magnitude over the window (rad/s): how busy the phone was turning. Pickup
    /// detection reads it to tell a phone in the hand from one on the bed.
    var gyroMean: Double?
    /// Gravity vector at `SomnyaConfig.gravityEnvelopeHz`, as Float32 x,y,z triples: the phone's
    /// tilt through the window, for breathing from mattress motion. Raw bytes rather than [Double],
    /// which the store archives at ~2.5× the size.
    var gravityEnvelope: Data?
    /// User acceleration along gravity at `SomnyaConfig.gravityEnvelopeHz`, signed (g), as Float32:
    /// the mattress rising and falling, recorded to test for breathing since tilt showed none.
    var verticalAccel: Data?
    /// Heart-band segments made while recording (`Heartbeat.encode`), so the night's heart rate is
    /// one cheap pass at stop. Not a raw stream: a few hundred bytes, kept after pruning, and enough
    /// to recompute the track forever. nil on nights recorded before Nov 2026.
    var heartSegments: Data?
    /// Mean gravity vector (g) over the window — sleep POSTURE (back / left / right side). Drift-free.
    var gravityX: Double?
    var gravityY: Double?
    var gravityZ: Double?
    /// Ambient pressure (kPa) and relative altitude (m) from the barometer, sampled per window.
    /// Tracks weather fronts that affect sleep; possibly breathing micro-pressure. nil if no barometer.
    var pressureKPa: Double?
    var relativeAltitudeM: Double?

    // Microphone features (nil until the mic analyzer lands; persisted alongside accel).
    var audioRMS: Double?
    var audioFloor: Double?
    var breathingRate: Double?
    var breathingRateVariability: Double?
    /// Autocorrelation peak height [0...1] for the breathing estimate — exported so the offline
    /// tool can sweep the confidence threshold and tune it against real nights.
    var breathingConfidence: Double?
    /// The raw ~10 Hz loudness envelope for this window (~300 floats). Stored so window size and
    /// thresholds can be re-experimented OFFLINE from the same capture — record dense once,
    /// re-slice forever — instead of baking the 30s choice into the device.
    var audioEnvelope: [Double]?
    /// The band-passed envelope — what breathing detection runs on. Kept alongside the raw one so
    /// the before/after effect of the filter is inspectable, not assumed.
    var audioEnvelopeFiltered: [Double]?
    /// Mel-band energies (~10-20 bins over the breathing band) — future-proofing for a learned model.
    var melBandEnergies: [Double]?

    /// Stage assigned to this window by the current classifier (may be .unknown).
    var assignedStageRaw: String
    var assignedConfidence: Double

    @Relationship var session: SleepSession?

    var assignedStage: SleepStage {
        get { SleepStage(rawValue: assignedStageRaw) ?? .unknown }
        set { assignedStageRaw = newValue.rawValue }
    }

    init(startTime: Date,
         windowSeconds: Double,
         accelRMS: Double,
         accelJerkRMS: Double,
         accelActivityCount: Double,
         accelENMOMean: Double,
         immobilityRunLength: Int,
         tiltAngle: Double,
         postureChangeCount: Int,
         accelEnvelope: [Double]? = nil,
         gyroMean: Double? = nil,
         gravityEnvelope: Data? = nil,
         gravityX: Double? = nil,
         gravityY: Double? = nil,
         gravityZ: Double? = nil,
         pressureKPa: Double? = nil,
         relativeAltitudeM: Double? = nil,
         audioRMS: Double? = nil,
         audioFloor: Double? = nil,
         breathingRate: Double? = nil,
         breathingRateVariability: Double? = nil,
         breathingConfidence: Double? = nil,
         audioEnvelope: [Double]? = nil,
         audioEnvelopeFiltered: [Double]? = nil,
         melBandEnergies: [Double]? = nil) {
        self.startTime = startTime
        self.windowSeconds = windowSeconds
        self.accelRMS = accelRMS
        self.accelJerkRMS = accelJerkRMS
        self.accelActivityCount = accelActivityCount
        self.accelENMOMean = accelENMOMean
        self.immobilityRunLength = immobilityRunLength
        self.tiltAngle = tiltAngle
        self.postureChangeCount = postureChangeCount
        self.accelEnvelopePacked = accelEnvelope.map { Data(float32s: $0.map { Float32($0) }) }
        self.gyroMean = gyroMean
        self.gravityEnvelope = gravityEnvelope
        self.gravityX = gravityX
        self.gravityY = gravityY
        self.gravityZ = gravityZ
        self.pressureKPa = pressureKPa
        self.relativeAltitudeM = relativeAltitudeM
        self.audioRMS = audioRMS
        self.audioFloor = audioFloor
        self.breathingRate = breathingRate
        self.breathingRateVariability = breathingRateVariability
        self.breathingConfidence = breathingConfidence
        self.audioEnvelope = audioEnvelope
        self.audioEnvelopeFiltered = audioEnvelopeFiltered
        self.melBandEnergies = melBandEnergies
        self.assignedStageRaw = SleepStage.unknown.rawValue
        self.assignedConfidence = 0
    }
}

extension SensorWindow {
    /// Whether this window still holds the raw streams `RawRetention` drops.
    var hasRawStreams: Bool {
        accelEnvelope != nil || accelEnvelopePacked != nil || gyroEnvelope != nil || gravityEnvelope != nil || verticalAccel != nil || audioEnvelope != nil || audioEnvelopeFiltered != nil
    }

    func dropRawStreams() {
        accelEnvelope = nil
        accelEnvelopePacked = nil
        gyroEnvelope = nil
        gravityEnvelope = nil
        verticalAccel = nil
        audioEnvelope = nil
        audioEnvelopeFiltered = nil
    }

    /// The accel envelope, however this night stored it.
    var accelSamples: [Double]? {
        accelEnvelopePacked.map { $0.float32s.map { Double($0) } } ?? accelEnvelope
    }

    /// `gravityEnvelope` unpacked into (x, y, z) samples.
    var gravitySamples: [(x: Double, y: Double, z: Double)] {
        guard let data = gravityEnvelope else { return [] }
        let floats = data.float32s
        return stride(from: 0, to: floats.count - 2, by: 3).map {
            (Double(floats[$0]), Double(floats[$0 + 1]), Double(floats[$0 + 2]))
        }
    }
}

extension Data {
    /// Raw Float32 bytes, the compact form for streams: the store archives [Double] at ~2.5× its size.
    init(float32s: [Float32]) {
        self = float32s.withUnsafeBufferPointer { Data(buffer: $0) }
    }

    /// Copied out rather than bound in place: bytes read back from the store needn't be aligned.
    var float32s: [Float32] {
        var out = [Float32](repeating: 0, count: count / MemoryLayout<Float32>.size)
        _ = out.withUnsafeMutableBytes { copyBytes(to: $0) }
        return out
    }
}
