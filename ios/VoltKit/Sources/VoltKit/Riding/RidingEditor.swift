// Port of RidingEditor.java: the riding layout editor's choices. It works on a copy of the saved layout; nothing is
// saved until Done. Each frame keeps its own choices, and Reset restores only the frame on show. The top bar's spot isn't
// offered.

public final class RidingEditor {
    /// The switches in the order the editor lists them; a frame shows the ones it has.
    public static let SWITCHES = [RidingLayout.POWER_BAR, RidingLayout.CHIPS, RidingLayout.TENTHS]

    private let savedJson: String
    public let working: RidingLayout

    /// Starts from the saved layout; the saved one itself is never changed.
    public init(_ saved: RidingLayout) { savedJson = saved.toJson(); working = RidingLayout.parse(savedJson) }

    public var frame: String { working.frame }
    @discardableResult public func showFrame(_ frameId: String) -> Bool { working.setFrame(frameId) }

    /// The spots the editor lists for a frame: every spot but the top bar; chips only while the frame's chips are on.
    public func spots(_ frameId: String) -> [RidingLayout.Spot] {
        guard let f = RidingLayout.frameDef(frameId) else { return [] }
        let chips = f.hasSwitch(RidingLayout.CHIPS) && working.on(frameId, RidingLayout.CHIPS)
        return f.spots.filter { $0.kind != .TOP && ($0.kind != .CHIP || chips) }
    }

    /// A frame's chips listed in a group of their own: the chip spots of a frame without a Chips switch (Focus).
    public static func besideChips(_ frameId: String) -> [RidingLayout.Spot] {
        guard let f = RidingLayout.frameDef(frameId), !f.hasSwitch(RidingLayout.CHIPS) else { return [] }
        return f.spots.filter { $0.kind == .CHIP }
    }

    /// What a spot can show, in catalog order; never the top bar's contents.
    public static func choices(_ spot: RidingLayout.Spot?) -> [String] {
        guard let spot, spot.kind != .TOP else { return [] }
        return RidingLayout.choices(spot.kind)
    }
    /// What the editor offers: a chip spot's None first, then its readings.
    public static func options(_ spot: RidingLayout.Spot?) -> [String] {
        let readings = choices(spot)
        guard let spot, spot.kind == .CHIP else { return readings }
        return [RidingLayout.NONE] + readings
    }
    /// The switches a frame has, in the editor's order.
    public static func switches(_ frameId: String) -> [String] {
        guard let f = RidingLayout.frameDef(frameId) else { return [] }
        return SWITCHES.filter { f.hasSwitch($0) }
    }

    public func content(_ spotId: String) -> String? { working.content(spotId) }
    public func on(_ switchId: String) -> Bool { working.on(switchId) }

    /// Chooses what a spot of the frame on show displays; refused for the top bar or a content it can't hold.
    @discardableResult
    public func choose(_ spotId: String, _ contentId: String?) -> Bool {
        guard let s = RidingLayout.frameDef(frame)?.spot(spotId), s.kind != .TOP else { return false }
        return working.setContent(frame, spotId, contentId)
    }
    @discardableResult public func set(_ switchId: String, _ value: Bool) -> Bool { working.setOn(frame, switchId, value) }

    public var canReset: Bool { !working.isDefault(frame) }
    public func reset() { working.reset(frame) }
    /// True when Done has something to save.
    public var changed: Bool { working.toJson() != savedJson }

    /// A spot's number among the frame's spots of its kind (the second tile is 2), or 0 for a spot that's alone.
    public static func number(_ frameId: String, _ spot: RidingLayout.Spot?) -> Int {
        guard let f = RidingLayout.frameDef(frameId), let spot else { return 0 }
        var count = 0, at = 0
        for s in f.spots where s.kind == spot.kind { count += 1; if s.id == spot.id { at = count } }
        return count > 1 ? at : 0
    }
}
