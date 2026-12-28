// TSK-WHEEL R2/R8: what the floating wheel shows and when it comes and goes. The page (`ui/src/wheel/overlay.tsx`) draws it;
// the window it floats in is DSApp's `WheelPage`.
import DSConfig
import Foundation

/// Each moment plays its voice-coil event (CFG-WHEEL); a pick ticks on its side.
package final class WheelOverlay {
    /// The window's side, in points: room for the largest look (`look.size` 1.4) and the labels around it; the page draws
    /// the wheel in its middle.
    package static let size = 520.0
    private let show: (Configuration.Wheels.Position) -> Void, hide: () -> Void, update: ([String: Any]) -> Void
    private var fired = 0, hideTask: DispatchWorkItem?
    /// `images`: told to the page since the wheel opened; a path without a picture is `false`. `fresh`: to be told with the next state.
    private var previous: SkillWheel.Event?, images: [String: Bool] = [:], fresh: [String: String] = [:]
    /// The open wheel as the page was told last, for a page that starts over.
    private var last: (wheel: SkillWheel, cells: [SkillWheel.Slot: SkillWheel.Cell])?

    /// `update`: hand the state to `window.__dsWheel.update`.
    package init(show: @escaping (Configuration.Wheels.Position) -> Void, hide: @escaping () -> Void, update: @escaping ([String: Any]) -> Void) {
        self.show = show; self.hide = hide; self.update = update
    }

    /// From `InputCoordinator.onWheel`. `cells`: the open wheel's droplets for the app in front.
    package func handle(_ event: SkillWheel.Event, _ wheel: SkillWheel, _ cells: [SkillWheel.Slot: SkillWheel.Cell]) {
        // CFG-WHEEL: every moment has its event (`Names.wheel`), panned to the droplet where there is one.
        if let cue = SkillWheel.cue(for: event, after: previous) {
            var pan = 0.0
            if case .picked(let slot?) = event { pan = slot.pan(in: wheel.slots) }
            if case .entered(let slot) = event { pan = slot.pan(in: wheel.spec.slots) }
            HapticEvents.shared.emit(cue, pan: pan)
        }
        previous = event
        switch event {
        case .opened:
            hideTask?.cancel(); hideTask = nil; images = [:]; fresh = [:]   // a replaced picture shows on the next open
            show(wheel.spec.look.position)
        case .fired, .hopped: fired += 1
        case .closed:
            let task = DispatchWorkItem { [weak self] in self?.hide() }
            hideTask = task; AppEngine.loop.schedule(after: 0.32) { if !task.isCancelled { task.perform() } }
        case .picked, .entered, .left: break
        }
        push(wheel, cells)
    }

    /// The page has loaded, and knows nothing: the open wheel again, with its pictures.
    package func again() {
        guard let last else { return }
        images = [:]; fresh = [:]
        push(last.wheel, last.cells)
    }

    /// What the page knows an image droplet's picture by. The picture itself, a data URL, goes once each time the wheel opens:
    /// eight of 300 KB made every move of the stick 5 ms late. A broken asset shows the name only.
    private func image(_ path: String?) -> Any {
        guard let path else { return NSNull() }
        if let there = images[path] { return there ? path : NSNull() }
        fresh[path] = try? Assets.shared.imageURL(path)
        images[path] = fresh[path] != nil
        return fresh[path] != nil ? path : NSNull()
    }
    private func droplet(_ cell: SkillWheel.Cell) -> [String: Any] {
        ["symbol": cell.symbol ?? NSNull(), "name": cell.name, "image": image(cell.image), "folder": SkillWheel.opens(cell)]
    }

    private func push(_ wheel: SkillWheel, _ cells: [SkillWheel.Slot: SkillWheel.Cell]) {
        last = wheel.isOpen ? (wheel, cells) : nil
        var center: Any = NSNull(), level = wheel.level(cells).mapValues(droplet)
        if let slot = wheel.folders.last {
            var outside = wheel; outside.leaveLevel()
            if let cell = outside.level(cells)[slot] { center = droplet(cell) }
        }
        if wheel.showsComputers { for slot in wheel.computers.off { level[slot]?["off"] = true } }
        let look = wheel.spec.look
        var state: [String: Any] = [
            "open": wheel.isOpen,
            "cells": Dictionary(uniqueKeysWithValues: level.map { ($0.key.rawValue, $0.value) }),
            "center": center,
            "selected": wheel.selected?.rawValue ?? NSNull(),
            "level": wheel.folders.map(\.rawValue).joined(separator: "/"),
            "fired": fired,
            "slots": wheel.slots,
            "confirm": wheel.spec.confirm.rawValue,
            "look": ["color": look.color ?? NSNull(), "opacity": look.opacity, "size": look.size, "border": look.border,
                     "labels": look.labels.rawValue] as [String: Any],
        ]
        state["pictures"] = fresh; fresh = [:]
        update(state)
    }
}
