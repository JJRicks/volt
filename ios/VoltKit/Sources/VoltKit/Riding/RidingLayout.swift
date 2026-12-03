// Port of RidingLayout.java: riding mode's layouts, designed frames with typed spots. The rider picks a frame, then what
// each spot shows, and switches the optional parts on or off; each frame keeps its own choices. Ids only: the names the
// screen shows come from the text catalog.
//
// Parsing is strict but never throws: an unknown frame falls back to the default frame, and an unknown content, or one the
// spot's kind can't hold, falls back to that spot's default, both ways across versions (as the Java). The catalog is
// Android's whole catalog, phone-GPS accuracy included, so a saved layout that names a content the iPhone can't show yet
// keeps it: the saved form is never rewritten because of an iPhone gap.
//
// Names: Java's RidingLayout.Frame is FrameDef here (Frame is VoltKit's Bluetooth frame).

public final class RidingLayout {
    /// What a spot is, which decides the contents it accepts.
    public enum Kind: String, Sendable, CaseIterable { case BIG, RING, HIGHLIGHT, TILE, STRIP, TRACE, CHIP, TOP }

    public static let FOCUS = "focus", HALO = "halo", TRACE = "trace"
    /// Shown order. Focus is the default.
    public static let FRAMES = [FOCUS, HALO, TRACE]
    public static let DEFAULT_FRAME = FOCUS

    public static let SPEED = "speed", POWER = "power", BATTERY = "battery", TRIP = "trip", ODOMETER = "odometer",
        RIDE_TIME = "ride_time", RECORDING_TIME = "recording_time", AVERAGE_SPEED = "average_speed",
        MAX_SPEED = "max_speed", EFFICIENCY = "efficiency", RIDE_ENERGY = "ride_energy", VOLTAGE = "voltage",
        CURRENT = "current", BATTERY_TEMPERATURE = "battery_temperature", DRIVE_MODE = "drive_mode", CLOCK = "clock"
    public static let RANGE_AT_PACE = "range_at_pace", RANGE_SCOOTER = "range_scooter", RANGE_VOLT = "range_volt"
    public static let GPS_ACCURACY = "gps_accuracy"
    public static let RING_SPEED = "ring_speed", TRACE_SPEED_POWER = "trace_speed_power", TRACE_POWER = "trace_power",
        TRACE_SPEED = "trace_speed", RECORD = "record", STATUS = "status"
    public static let POWER_BAR = "power_bar", CHIPS = "chips"
    /// An empty chip slot: no chip, and no room taken. Only a chip spot accepts it.
    public static let NONE = "none"
    public static let TENTHS = "tenths"

    /// One content item and the spot kinds that can hold it.
    public struct Content: Sendable {
        public let id: String
        public let accepts: Set<Kind>
    }

    /// The content catalog, live readings first.
    public static let CATALOG: [Content] = {
        let single: Set<Kind> = [.BIG, .HIGHLIGHT, .TILE, .STRIP]
        var all: [Content] = []
        for id in [SPEED, POWER, RANGE_AT_PACE, RANGE_SCOOTER, RANGE_VOLT, BATTERY, TRIP, RIDE_TIME, RECORDING_TIME, AVERAGE_SPEED,
                   MAX_SPEED, EFFICIENCY, RIDE_ENERGY, VOLTAGE, CURRENT, BATTERY_TEMPERATURE, DRIVE_MODE, CLOCK, ODOMETER] {
            var kinds = single
            if id == BATTERY || id == POWER { kinds.insert(.RING) }
            if id != SPEED { kinds.insert(.CHIP) }
            all.append(Content(id: id, accepts: kinds))
        }
        all.append(Content(id: GPS_ACCURACY, accepts: [.TILE, .CHIP]))
        all.append(Content(id: RING_SPEED, accepts: [.RING]))
        for id in [TRACE_SPEED_POWER, TRACE_POWER, TRACE_SPEED] { all.append(Content(id: id, accepts: [.TRACE])) }
        all.append(Content(id: STATUS, accepts: [.TOP]))
        return all
    }()
    private static let BY_ID: [String: Content] = Dictionary(uniqueKeysWithValues: CATALOG.map { ($0.id, $0) })

    public static func item(_ id: String?) -> Content? { id.flatMap { BY_ID[$0] } }
    public static func accepts(_ kind: Kind, _ contentId: String?) -> Bool {
        if contentId == NONE { return kind == .CHIP }
        guard let c = item(contentId) else { return false }
        return c.accepts.contains(kind)
    }
    /// True for a spot content that shows something: anything but an empty chip slot (or no content at all).
    public static func shows(_ contentId: String?) -> Bool { contentId != nil && contentId != NONE }
    /// The contents a spot of this kind can show, in catalog order.
    public static func choices(_ kind: Kind) -> [String] { CATALOG.filter { $0.accepts.contains(kind) }.map(\.id) }

    /// The icon a reading's name falls back to on a narrow label (and its chip's icon), or nil.
    public static func icon(_ contentId: String?) -> String? {
        guard let contentId else { return nil }
        switch contentId {
        case RANGE_AT_PACE, RANGE_SCOOTER, RANGE_VOLT: return "route"
        case TRIP: return "trip"
        case BATTERY: return "battery"
        case RIDE_TIME: return "stopwatch"
        case RECORDING_TIME: return "recording"
        case AVERAGE_SPEED: return "speed_average"
        case MAX_SPEED: return "speed_max"
        case RIDE_ENERGY: return "energy"
        case BATTERY_TEMPERATURE: return "temperature"
        case CLOCK: return "clock"
        case POWER: return "power"
        case SPEED: return "speed"
        case EFFICIENCY: return "efficiency"
        case VOLTAGE: return "voltage"
        case CURRENT: return "current"
        case DRIVE_MODE: return "mode"
        case ODOMETER: return "distance"
        case GPS_ACCURACY: return "gps_accuracy"
        default: return nil
        }
    }

    /// True for the chips whose value names itself: drive mode, battery temperature and the clock.
    public static func chipNamesItself(_ contentId: String?) -> Bool {
        contentId == DRIVE_MODE || contentId == BATTERY_TEMPERATURE || contentId == CLOCK
    }
    /// True for the chips sized from their usual values rather than their widest.
    public static func chipHasUsualRoom(_ contentId: String?) -> Bool {
        contentId == EFFICIENCY || contentId == BATTERY_TEMPERATURE || contentId == RANGE_VOLT || contentId == GPS_ACCURACY
    }

    /// A place in a frame. Its id is stable storage; its fallback is the shipped choice.
    public struct Spot: Sendable, Equatable {
        public let id, fallback: String
        public let kind: Kind
        init(_ id: String, _ kind: Kind, _ fallback: String) {
            let migrated = RidingLayout.migrated(fallback)!
            precondition(RidingLayout.accepts(kind, migrated), id)
            self.id = id; self.kind = kind; self.fallback = migrated
        }
    }

    /// A designed frame: its spots and its switches with their shipped values (RidingLayout.Frame).
    public struct FrameDef: Sendable {
        public let id: String
        public let spots: [Spot]
        /// Switch ids in order, with their shipped values.
        public let switchIds: [String]
        public let switchDefaults: [String: Bool]
        init(_ id: String, _ spots: [Spot], _ switchIds: [String], _ defaults: [Bool]) {
            self.id = id; self.spots = spots; self.switchIds = switchIds
            switchDefaults = Dictionary(uniqueKeysWithValues: zip(switchIds, defaults).map { ($0, $1) })
        }
        public func spot(_ spotId: String) -> Spot? { spots.first { $0.id == spotId } }
        public func hasSwitch(_ id: String) -> Bool { switchDefaults[id] != nil }
    }

    private static let FRAME_DEFS: [String: FrameDef] = [
        FOCUS: FrameDef(FOCUS, [Spot("top", .TOP, RECORD), Spot("big", .BIG, SPEED), Spot("highlight", .HIGHLIGHT, RANGE_AT_PACE),
                                Spot("tile_1", .TILE, BATTERY), Spot("tile_2", .TILE, TRIP), Spot("tile_3", .TILE, RIDE_TIME),
                                Spot("tile_4", .TILE, BATTERY_TEMPERATURE),
                                Spot("chip_1", .CHIP, NONE), Spot("chip_2", .CHIP, NONE), Spot("chip_3", .CHIP, NONE)],
                        [POWER_BAR, TENTHS], [true, true]),
        HALO: FrameDef(HALO, [Spot("top", .TOP, STATUS), Spot("big", .BIG, SPEED), Spot("ring", .RING, RING_SPEED),
                              Spot("highlight", .HIGHLIGHT, RANGE_AT_PACE), Spot("tile_1", .TILE, TRIP), Spot("tile_2", .TILE, BATTERY),
                              Spot("strip_1", .STRIP, AVERAGE_SPEED), Spot("strip_2", .STRIP, RIDE_TIME),
                              Spot("chip_1", .CHIP, DRIVE_MODE), Spot("chip_2", .CHIP, BATTERY_TEMPERATURE), Spot("chip_3", .CHIP, CLOCK)],
                       [POWER_BAR, CHIPS, TENTHS], [true, true, true]),
        TRACE: FrameDef(TRACE, [Spot("top", .TOP, STATUS), Spot("big", .BIG, SPEED), Spot("highlight", .HIGHLIGHT, RANGE_AT_PACE),
                                Spot("tile_1", .TILE, TRIP), Spot("tile_2", .TILE, BATTERY), Spot("trace", .TRACE, TRACE_SPEED_POWER),
                                Spot("chip_1", .CHIP, DRIVE_MODE), Spot("chip_2", .CHIP, BATTERY_TEMPERATURE), Spot("chip_3", .CHIP, NONE)],
                        [POWER_BAR, CHIPS, TENTHS], [true, true, true]),
    ]

    public static func frameDef(_ id: String?) -> FrameDef? { id.flatMap { FRAME_DEFS[$0] } }

    /// The JSON format version this class writes.
    public static let VERSION: Int64 = 1
    static let MAX_DEPTH = 5

    public private(set) var frame = DEFAULT_FRAME
    private var spots: [String: OrderedMap<String>] = [:]
    private var switches: [String: OrderedMap<Bool>] = [:]

    public init() {}

    /// Chooses a frame. An unknown id is refused and the current frame kept.
    @discardableResult
    public func setFrame(_ id: String?) -> Bool { guard RidingLayout.frameDef(id) != nil else { return false }; frame = id!; return true }

    /// What a frame's spot shows: the rider's choice, else the frame default. Nil for an unknown spot.
    public func content(_ frameId: String?, _ spotId: String) -> String? {
        guard let s = RidingLayout.frameDef(frameId)?.spot(spotId) else { return nil }
        return spots[frameId!]?[spotId] ?? s.fallback
    }
    public func content(_ spotId: String) -> String? { content(frame, spotId) }

    /// Sets a spot's content. Refused (false) when the frame or spot is unknown or the kind can't hold it.
    @discardableResult
    public func setContent(_ frameId: String?, _ spotId: String, _ contentId: String?) -> Bool {
        guard let s = RidingLayout.frameDef(frameId)?.spot(spotId), RidingLayout.accepts(s.kind, contentId), let contentId else { return false }
        if contentId == s.fallback { spots[frameId!]?.remove(spotId) }
        else { spots[frameId!, default: OrderedMap()].put(spotId, contentId) }
        return true
    }

    /// A switch's value; false for a switch the frame doesn't have.
    public func on(_ frameId: String?, _ switchId: String) -> Bool {
        guard let f = RidingLayout.frameDef(frameId), let fallback = f.switchDefaults[switchId] else { return false }
        return switches[frameId!]?[switchId] ?? fallback
    }
    public func on(_ switchId: String) -> Bool { on(frame, switchId) }

    @discardableResult
    public func setOn(_ frameId: String?, _ switchId: String, _ value: Bool) -> Bool {
        guard let f = RidingLayout.frameDef(frameId), let fallback = f.switchDefaults[switchId] else { return false }
        if value == fallback { switches[frameId!]?.remove(switchId) }
        else { switches[frameId!, default: OrderedMap()].put(switchId, value) }
        return true
    }

    /// Reset to default: the frame's shipped choices. Other frames keep theirs.
    public func reset(_ frameId: String) { spots[frameId] = nil; switches[frameId] = nil }
    /// True when the frame shows its shipped choices.
    public func isDefault(_ frameId: String) -> Bool { (spots[frameId]?.isEmpty ?? true) && (switches[frameId]?.isEmpty ?? true) }

    /// Compact JSON: the chosen frame and only the choices that differ from each frame's defaults (Android's bytes).
    public func toJson() -> String {
        var out = "{\"v\":" + String(RidingLayout.VERSION) + ",\"frame\":" + BackupJson.quote(frame) + ",\"frames\":{"
        var firstFrame = true
        for id in RidingLayout.FRAMES {
            let a = spots[id], b = switches[id]
            let hasA = a != nil && !a!.isEmpty, hasB = b != nil && !b!.isEmpty
            if !hasA && !hasB { continue }
            if !firstFrame { out += "," }
            firstFrame = false
            out += BackupJson.quote(id) + ":{"
            if hasA {
                out += "\"spots\":{" + a!.entries.map { BackupJson.quote($0.key) + ":" + BackupJson.quote($0.value) }.joined(separator: ",") + "}"
            }
            if hasB {
                if hasA { out += "," }
                out += "\"switches\":{" + b!.entries.map { BackupJson.quote($0.key) + ":" + ($0.value ? "true" : "false") }.joined(separator: ",") + "}"
            }
            out += "}"
        }
        return out + "}}"
    }

    /// A saved content id as this version names it: the retired Record choice is the status pill.
    public static func migrated(_ contentId: String?) -> String? { contentId == RECORD ? STATUS : contentId }

    /// Reads saved JSON. Nil, malformed or foreign text gives the shipped defaults; it never throws.
    public static func parse(_ json: String?) -> RidingLayout {
        let layout = RidingLayout()
        guard let json, !json.isEmpty else { return layout }
        guard let parsed = try? BackupJson.parse(json, MAX_DEPTH), let root = try? BackupJson.object(parsed) else { return layout }
        if case let .long(version)? = root["v"], version > VERSION { return layout }
        if case let .string(chosen)? = root["frame"] { layout.setFrame(chosen) }
        guard case let .object(frames)? = root["frames"] else { return layout }
        for (frameId, value) in frames.entries {
            guard frameDef(frameId) != nil, case let .object(body) = value else { continue }
            if case let .object(chosen)? = body["spots"] {
                for (spotId, content) in chosen.entries { if case let .string(id) = content { layout.setContent(frameId, spotId, migrated(id)) } }
            }
            if case let .object(chosen)? = body["switches"] {
                for (switchId, flag) in chosen.entries { if case let .bool(on) = flag { layout.setOn(frameId, switchId, on) } }
            }
        }
        return layout
    }
}
