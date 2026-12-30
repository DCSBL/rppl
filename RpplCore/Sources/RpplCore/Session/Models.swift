import Foundation

public struct SessionManifest: Codable, Equatable, Sendable {
    public var schemaVersion: Int
    public var sessionId: String
    public var testerId: String
    public var appVersion: String
    public var buildNumber: String
    public var watchModel: String
    public var systemVersion: String
    public var startedAt: Date
    public var endedAt: Date?
    public var transferState: TransferState
    /// True when Watch had water-submersion hardware at session start (Ultra).
    public var waterTemperatureAvailable: Bool?
    /// Opaque activity code (`wakeboard`, …). Localized titles are display-only.
    public var activityCode: String?
    /// Watch settings wrist side at session start (`left` / `right`). Nil when unknown.
    public var wristLocation: String?
    /// Watch settings Digital Crown side at session start (`left` / `right`). Nil when unknown.
    public var crownOrientation: String?
    /// When set, session was imported from an export JSON on phone (not Watch WC transfer). No HealthKit.
    public var imported: Date?
    /// WeatherKit current conditions near the start of the session. Nil when unavailable.
    public var weather: SessionWeather?
    /// Estimated water temperature from the nearest park's monitoring station, fetched at session
    /// start. A stand-in until (or instead of) real Watch measurements. Nil when unavailable.
    public var waterTemperatureEstimate: ParkWaterTemperature?
    /// `Park.id` this session belongs to. Written by the phone after import; nil when unlinked.
    public var parkId: String?
    /// How `parkId` was set (`auto` / `manual`). `manual` is never overwritten by auto-matching,
    /// including a manual "no park" (`parkId` nil).
    public var parkIdSource: String?
    /// When the Watch stopped recording device motion early, and why
    /// (`MotionRecordingPolicy.Reason`). Nil when motion ran for the whole session.
    public var motionStoppedAt: Date?
    public var motionStoppedReason: String?
    /// Watch-side transfer bookkeeping: packages queued so far, earliest next attempt
    /// (`TransferRetryPolicy`), and the phone's last import error.
    public var transferAttempts: Int?
    public var nextTransferAttemptAt: Date?
    public var lastTransferError: String?
    /// Set for a session typed in by hand (no sensor streams); nil for tracked sessions.
    public var manual: ManualEntry?
    /// Self-notes per set (`SetFlags`), keyed by `SetSegmentStats.index`. Phone-written sidecar like
    /// the park link; raw streams and the derived view are never touched. Nil when none.
    public var setFlags: [String: [String]]?

    public enum TransferState: String, Codable, Equatable, Sendable {
        case recording
        case readyToTransfer
        case transferring
        case acknowledged
    }

    public init(
        schemaVersion: Int = SessionSchema.currentVersion,
        sessionId: String = UUID().uuidString,
        testerId: String,
        appVersion: String,
        buildNumber: String,
        watchModel: String,
        systemVersion: String,
        startedAt: Date = Date(),
        endedAt: Date? = nil,
        transferState: TransferState = .recording,
        waterTemperatureAvailable: Bool? = nil,
        activityCode: String? = nil,
        wristLocation: String? = nil,
        crownOrientation: String? = nil,
        imported: Date? = nil,
        weather: SessionWeather? = nil,
        waterTemperatureEstimate: ParkWaterTemperature? = nil,
        parkId: String? = nil,
        parkIdSource: String? = nil,
        motionStoppedAt: Date? = nil,
        motionStoppedReason: String? = nil,
        transferAttempts: Int? = nil,
        nextTransferAttemptAt: Date? = nil,
        lastTransferError: String? = nil,
        manual: ManualEntry? = nil,
        setFlags: [String: [String]]? = nil
    ) {
        self.schemaVersion = schemaVersion
        self.sessionId = sessionId
        self.testerId = testerId
        self.appVersion = appVersion
        self.buildNumber = buildNumber
        self.watchModel = watchModel
        self.systemVersion = systemVersion
        self.startedAt = startedAt
        self.endedAt = endedAt
        self.transferState = transferState
        self.waterTemperatureAvailable = waterTemperatureAvailable
        self.activityCode = activityCode
        self.wristLocation = wristLocation
        self.crownOrientation = crownOrientation
        self.imported = imported
        self.weather = weather
        self.waterTemperatureEstimate = waterTemperatureEstimate
        self.parkId = parkId
        self.parkIdSource = parkIdSource
        self.motionStoppedAt = motionStoppedAt
        self.motionStoppedReason = motionStoppedReason
        self.transferAttempts = transferAttempts
        self.nextTransferAttemptAt = nextTransferAttemptAt
        self.lastTransferError = lastTransferError
        self.manual = manual
        self.setFlags = setFlags
    }

    /// Whether the phone mirrors this session to the Watch logbook. Hand-entered sessions are not.
    public var mirrorsToWatch: Bool { manual == nil }
}

/// Current weather captured once per session (Watch, via WeatherKit). Wind + precipitation are
/// nil for sessions recorded before those fields existed, and so are cloud cover, condition + visibility.
public struct SessionWeather: Codable, Equatable, Sendable {
    public var temperatureCelsius: Double
    /// Relative humidity, 0–100.
    public var humidityPercent: Double
    public var windSpeedKmh: Double?
    /// Meteorological "wind from" bearing, degrees clockwise from true north.
    public var windDirectionDegrees: Double?
    public var precipitationMmPerHour: Double?
    /// Share of the sky covered by cloud, 0–100.
    public var cloudCoverPercent: Double?
    /// WeatherKit's condition (`partlyCloudy`, `foggy`, …). Opaque: unknown values round-trip.
    public var conditionCode: String?
    /// How far you could see.
    public var visibilityMeters: Double?

    public init(
        temperatureCelsius: Double,
        humidityPercent: Double,
        windSpeedKmh: Double? = nil,
        windDirectionDegrees: Double? = nil,
        precipitationMmPerHour: Double? = nil,
        cloudCoverPercent: Double? = nil,
        conditionCode: String? = nil,
        visibilityMeters: Double? = nil
    ) {
        self.temperatureCelsius = temperatureCelsius
        self.humidityPercent = humidityPercent
        self.windSpeedKmh = windSpeedKmh
        self.windDirectionDegrees = windDirectionDegrees
        self.precipitationMmPerHour = precipitationMmPerHour
        self.cloudCoverPercent = cloudCoverPercent
        self.conditionCode = conditionCode
        self.visibilityMeters = visibilityMeters
    }

    /// Only when you could not see far: under 5 km.
    public var poorVisibilityMeters: Double? { visibilityMeters.flatMap { $0 < 5_000 ? $0 : nil } }

    /// Everything a past hour can tell is there.
    public var isComplete: Bool {
        windSpeedKmh != nil && windDirectionDegrees != nil && precipitationMmPerHour != nil
            && cloudCoverPercent != nil && conditionCode != nil && visibilityMeters != nil
    }

    /// Far sight is claimed: worth asking once more, now that the air is read too. The stored humidity
    /// is a reading at the start, so it says little about the hour the fog sat in.
    public var mayHideFog: Bool {
        (visibilityMeters ?? 0) >= 5_000
    }

    /// What is missing comes from `past`; what was measured during the session stays as it is.
    public func filled(from past: SessionWeather) -> SessionWeather {
        SessionWeather(
            temperatureCelsius: temperatureCelsius,
            humidityPercent: humidityPercent,
            windSpeedKmh: windSpeedKmh ?? past.windSpeedKmh,
            windDirectionDegrees: windDirectionDegrees ?? past.windDirectionDegrees,
            precipitationMmPerHour: precipitationMmPerHour ?? past.precipitationMmPerHour,
            cloudCoverPercent: cloudCoverPercent ?? past.cloudCoverPercent,
            conditionCode: conditionCode ?? past.conditionCode,
            visibilityMeters: visibilityMeters ?? past.visibilityMeters
        )
    }

    /// Same weather with the visibility `past` found when that is worse.
    public func withWorseVisibility(from past: SessionWeather) -> SessionWeather {
        var copy = filled(from: past)
        if let new = past.visibilityMeters { copy.visibilityMeters = min(visibilityMeters ?? new, new) }
        return copy
    }
}

public struct LocationSample: Codable, Equatable, Sendable {
    public var timestamp: Date
    public var latitude: Double
    public var longitude: Double
    public var altitude: Double?
    public var horizontalAccuracy: Double
    public var verticalAccuracy: Double?
    public var speed: Double?
    public var course: Double?

    public init(
        timestamp: Date,
        latitude: Double,
        longitude: Double,
        altitude: Double? = nil,
        horizontalAccuracy: Double,
        verticalAccuracy: Double? = nil,
        speed: Double? = nil,
        course: Double? = nil
    ) {
        self.timestamp = timestamp
        self.latitude = latitude
        self.longitude = longitude
        self.altitude = altitude
        self.horizontalAccuracy = horizontalAccuracy
        self.verticalAccuracy = verticalAccuracy
        self.speed = speed
        self.course = course
    }
}

public struct MotionSample: Codable, Equatable, Sendable {
    public var timestamp: Date
    public var userAccelX: Double
    public var userAccelY: Double
    public var userAccelZ: Double
    public var rotationX: Double
    public var rotationY: Double
    public var rotationZ: Double
    public var pitch: Double
    public var roll: Double
    public var yaw: Double

    public init(
        timestamp: Date,
        userAccelX: Double,
        userAccelY: Double,
        userAccelZ: Double,
        rotationX: Double,
        rotationY: Double,
        rotationZ: Double,
        pitch: Double,
        roll: Double,
        yaw: Double
    ) {
        self.timestamp = timestamp
        self.userAccelX = userAccelX
        self.userAccelY = userAccelY
        self.userAccelZ = userAccelZ
        self.rotationX = rotationX
        self.rotationY = rotationY
        self.rotationZ = rotationZ
        self.pitch = pitch
        self.roll = roll
        self.yaw = yaw
    }

    /// Short keys + 4-decimal quantize — JSONL shrinks hard before zlib.
    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CompactCodingKeys.self)
        try container.encode(timestamp, forKey: .t)
        try container.encode(Self.quantize(userAccelX), forKey: .ax)
        try container.encode(Self.quantize(userAccelY), forKey: .ay)
        try container.encode(Self.quantize(userAccelZ), forKey: .az)
        try container.encode(Self.quantize(rotationX), forKey: .rx)
        try container.encode(Self.quantize(rotationY), forKey: .ry)
        try container.encode(Self.quantize(rotationZ), forKey: .rz)
        try container.encode(Self.quantize(pitch), forKey: .p)
        try container.encode(Self.quantize(roll), forKey: .r)
        try container.encode(Self.quantize(yaw), forKey: .y)
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CompactCodingKeys.self)
        timestamp = try container.decode(Date.self, forKey: .t)
        userAccelX = try container.decode(Double.self, forKey: .ax)
        userAccelY = try container.decode(Double.self, forKey: .ay)
        userAccelZ = try container.decode(Double.self, forKey: .az)
        rotationX = try container.decode(Double.self, forKey: .rx)
        rotationY = try container.decode(Double.self, forKey: .ry)
        rotationZ = try container.decode(Double.self, forKey: .rz)
        pitch = try container.decode(Double.self, forKey: .p)
        roll = try container.decode(Double.self, forKey: .r)
        yaw = try container.decode(Double.self, forKey: .y)
    }

    private enum CompactCodingKeys: String, CodingKey {
        case t, ax, ay, az, rx, ry, rz, p, r, y
    }

    private static func quantize(_ value: Double) -> Double {
        (value * 10_000).rounded() / 10_000
    }
}

public struct HealthMetricSample: Codable, Equatable, Sendable {
    public var timestamp: Date
    public var heartRateBPM: Double?
    public var activeEnergyKilocalories: Double?
    public var basalEnergyKilocalories: Double?

    public init(
        timestamp: Date,
        heartRateBPM: Double? = nil,
        activeEnergyKilocalories: Double? = nil,
        basalEnergyKilocalories: Double? = nil
    ) {
        self.timestamp = timestamp
        self.heartRateBPM = heartRateBPM
        self.activeEnergyKilocalories = activeEnergyKilocalories
        self.basalEnergyKilocalories = basalEnergyKilocalories
    }
}

/// Sparse Ultra water-temperature reading (persisted while submerged).
public struct WaterTemperatureSample: Codable, Equatable, Sendable {
    public var timestamp: Date
    public var celsius: Double

    public init(timestamp: Date, celsius: Double) {
        self.timestamp = timestamp
        self.celsius = celsius
    }
}

/// Barometric height from `CMAltimeter` (~1 Hz). Recorded only; nothing reads it yet.
/// Not always available: older Watches have no barometer, and the stream has gaps (product pause,
/// altimeter errors), so analysis must treat missing samples as normal.
public struct AltitudeSample: Codable, Equatable, Sendable {
    public var timestamp: Date
    /// Metres relative to where this altimeter run started — the zero resets whenever the Watch
    /// restarts updates (after a product pause), so only compare samples within one run.
    public var relativeAltitudeMeters: Double
    /// Barometric pressure in kilopascals.
    public var pressureKPa: Double

    public init(timestamp: Date, relativeAltitudeMeters: Double, pressureKPa: Double) {
        self.timestamp = timestamp
        self.relativeAltitudeMeters = relativeAltitudeMeters
        self.pressureKPa = pressureKPa
    }

    /// Short keys, cm / 0.001 kPa resolution (the sensor's own limit) — about 50 bytes a line.
    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CompactCodingKeys.self)
        try container.encode(timestamp, forKey: .t)
        try container.encode((relativeAltitudeMeters * 100).rounded() / 100, forKey: .a)
        try container.encode((pressureKPa * 1000).rounded() / 1000, forKey: .p)
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CompactCodingKeys.self)
        timestamp = try container.decode(Date.self, forKey: .t)
        relativeAltitudeMeters = try container.decode(Double.self, forKey: .a)
        pressureKPa = try container.decode(Double.self, forKey: .p)
    }

    private enum CompactCodingKeys: String, CodingKey {
        case t, a, p
    }
}

/// Sparse Watch battery reading (`WKInterfaceDevice.batteryLevel` / `batteryState`).
/// No public mV API — `level` is the raw 0…1 fraction (full Float precision as Double).
public struct BatterySample: Codable, Equatable, Sendable {
    public var timestamp: Date
    /// Fraction 0…1 from `WKInterfaceDevice.batteryLevel`.
    public var level: Double
    /// Opaque: `unplugged` | `charging` | `full` | `unknown`.
    public var state: String
    /// Low Power Mode makes GPS and heart rate sparse; logged so gaps in a session can be explained.
    /// Nil when the Watch did not report it.
    public var lowPowerMode: Bool?

    public init(timestamp: Date, level: Double, state: String, lowPowerMode: Bool? = nil) {
        self.timestamp = timestamp
        self.level = level
        self.state = state
        self.lowPowerMode = lowPowerMode
    }
}
