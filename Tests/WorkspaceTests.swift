import AppKit

@MainActor private func checkClickEvidence() {
    let bounds = CGRect(x: -1066, y: -1080, width: 320, height: 200)
    func sample(_ number: Int, change: CGRect? = nil, value: Int32 = 255, preview: CGRect? = nil) -> Frame {
        var data: CVPixelBuffer?
        precondition(CVPixelBufferCreate(nil, 640, 400, kCVPixelFormatType_32BGRA, nil, &data) == kCVReturnSuccess)
        let buffer = data!
        CVPixelBufferLockBaseAddress(buffer, [])
        let base = CVPixelBufferGetBaseAddress(buffer)!
        let row = CVPixelBufferGetBytesPerRow(buffer)
        memset(base, 0, row * 400)
        if let r = change {
            for y in Int(r.minY)..<Int(r.maxY) {
                memset(base + y * row + Int(r.minX) * 4, value, Int(r.width) * 4)
            }
        }
        if let r = preview {
            for y in Int(r.minY)..<Int(r.maxY) {
                memset(base + y * row + Int(r.minX) * 4, 90, Int(r.width) * 4)
            }
        }
        CVPixelBufferUnlockBaseAddress(buffer, [])
        return Frame(buffer: buffer, rect: bounds, number: number, ms: clockMS())
    }
    let first = sample(1)
    let point = first.point(500, 500)
    precondition(point == CGPoint(x: -906, y: -980))
    let idle = ClickObservation(pid: 7, point: point, before: first, after: sample(2))
    precondition(idle.blocks(point, pid: 7) && !idle.screenChanged)
    precondition(!idle.blocks(point, pid: 8) && !idle.blocks(first.point(0, 0), pid: 7))
    let clock = sample(3, change: CGRect(x: 0, y: 0, width: 30, height: 30))
    let unrelated = ClickObservation(pid: 7, point: point, before: first, after: clock)
    precondition(unrelated.screenChanged && !unrelated.targetChanged && unrelated.blocks(first.point(509, 501), pid: 7))
    let clicked = sample(4, change: CGRect(x: 310, y: 190, width: 20, height: 20))
    let scroll = try! Step.parse("SCROLL 500 500 -240")
    precondition(first.retainsPointerTarget(for: scroll, in: clock, now: clock.ms))
    precondition(!first.retainsPointerTarget(for: scroll, in: clicked, now: clicked.ms))
    // Named OCR hits need exact pixels even when one AX canvas owns both
    // the original object and whatever replaced it under the pointer.
    let labelBox = CGRect(x: point.x - 65, y: point.y - 10, width: 130, height: 20)
    let edit = sample(5, change: CGRect(x: 445, y: 205, width: 1, height: 1), value: 1)
    precondition(!edit.changed(from: first))
    precondition(first.retainsOCRLabel(labelBox, in: clock, now: clock.ms))
    precondition(!first.retainsOCRLabel(labelBox, in: clicked, now: clicked.ms))
    precondition(!first.retainsOCRLabel(labelBox, in: edit, now: edit.ms))
    precondition(!first.retainsOCRLabel(labelBox, in: clock, now: clock.ms + 521))
    precondition(!clock.retainsOCRLabel(labelBox, in: first, now: clock.ms))
    precondition(!first.retainsOCRLabel(labelBox.offsetBy(dx: 160, dy: 0), in: first, now: first.ms))
    let leftPoint = ScrollRegion.point(in: bounds, side: "left", prior: point)
    let rightPoint = ScrollRegion.point(in: bounds, side: "right", prior: leftPoint)
    precondition(leftPoint.x < bounds.midX && rightPoint.x > bounds.midX)
    precondition(ScrollRegion.point(in: bounds, side: "", prior: leftPoint) == leftPoint)
    precondition(AX.canSelect(role: "AXRow", name: "Morgan", label: "Morgan"))
    precondition(!AX.canSelect(role: "AXRow", name: "Taylor", label: "Morgan"))
    precondition(!AX.canSelect(role: "AXGroup", name: "Morgan", label: "Morgan"))
    precondition(!AX.canSelect(role: "AXRow", name: "", label: ""))
    func timed(_ frame: Frame, _ ms: Double) -> Frame {
        Frame(buffer: frame.buffer, rect: bounds, number: frame.number, ms: ms)
    }
    let before = timed(first, 980), press = timed(clicked, 1050)
    func confirmed(_ frames: [Frame?]) -> Bool {
        var change = ClickObservation.Response()
        for f in frames {
            change.observe(f, before: before, point: point, sent: 1000, now: 1450)
            if change.settled { return true }
        }
        return false
    }
    let button = CGRect(x: point.x - 12, y: point.y - 12, width: 24, height: 24)
    func observed(_ mark: CGRect, start: Frame? = nil) -> ClickObservation.Response {
        var response = ClickObservation.Response()
        var frame = timed(sample(9, change: mark), 1050)
        response.observe(frame, before: start ?? before, point: point, sent: 1000, now: 1050, target: button)
        frame.confirmedMS = 1160
        response.observe(frame, before: start ?? before, point: point, sent: 1000, now: 1160, target: button)
        return response
    }
    let inside = CGRect(x: 310, y: 190, width: 20, height: 20)
    let response = observed(inside)
    precondition(response.current(response.latest, sent: 1000, now: 1161))
    precondition(!response.current(nil, sent: 1000, now: 1161))
    precondition(!response.current(timed(sample(10), 1170), sent: 1000, now: 1170))
    let preview = CGRect(x: 0, y: 0, width: 640, height: 160)
    let newPicture = timed(sample(10, change: inside, preview: preview), 1170)
    precondition(response.current(newPicture, sent: 1000, now: 1170), "Live preview motion cannot erase a stable click response")
    precondition(!response.current(newPicture, sent: 1000, now: 1691), "Old target evidence cannot authorize another write")
    let altered = timed(sample(11, change: inside, value: 254, preview: preview), 1171)
    precondition(!response.current(altered, sent: 1000, now: 1171), "A change in the confirmed control invalidates evidence")
    let wrongSerial = timed(sample(9, change: inside, preview: preview), 1170)
    precondition(!response.current(wrongSerial, sent: 1000, now: 1170), "A different buffer cannot replace a confirmed frame number")
    precondition(!observed(inside, start: timed(first, 300)).settled)
    precondition(!observed(CGRect(x: 380, y: 188, width: 24, height: 24)).settled)
    precondition(!observed(CGRect(x: 322, y: 178, width: 2, height: 44)).settled)
    var heartbeat = press
    heartbeat.confirmedMS = 1160
    let returned = timed(sample(5), 1150)
    let pulse = timed(sample(6, change: CGRect(x: 340, y: 180, width: 20, height: 20)), 1180)
    precondition(!confirmed([press, press, press]) && !confirmed([press, nil, heartbeat]))
    precondition(!confirmed([press, returned, pulse]) && !confirmed([press, pulse]))
    var early = press
    early.observedMS = 998
    precondition(!confirmed([early, heartbeat]))
    early.confirmedMS = 1160
    precondition(!ClickObservation.canReplan(using: early, after: 1000, at: 1161),
                 "An idle confirmation cannot turn pixels captured before the click into evidence")
    precondition(!ClickObservation.canReplan(using: timed(sample(5), 1000), after: 1000, at: 1161))
    precondition(ClickObservation.canReplan(using: timed(sample(6), 1001), after: 1000, at: 1161))
    precondition(!ClickObservation.canReplan(using: timed(sample(6), 1001), after: 1000, at: 1600))
    precondition(ClickObservation.canReplan(using: first, after: nil))
    var premature = heartbeat
    premature.confirmedObservationMS = 1120
    precondition(!confirmed([press, premature]))
    func reading(_ frames: [Frame?], from baseline: Frame?, in area: CGRect? = nil) throws -> Frame? {
        var evidence = Session.ArrowEvidence(from: baseline, since: 1000, in: area ?? bounds, window: bounds)
        for frame in frames {
            if let ready = try evidence.observe(frame, at: frame?.freshnessMS ?? 1110) { return ready }
        }
        return nil
    }
    func arrow(_ readings: [Frame], in area: CGRect? = nil) -> Bool {
        (try? reading(readings, from: before, in: area)) != nil
    }
    // Do not spend a request on an unsettled startup image. A confirmed
    // static image can be used immediately, but cannot establish a key result.
    var idleStart = before
    idleStart.confirmedMS = 1090
    precondition((try? reading([nil, idleStart], from: nil))?.number == before.number)
    // Recovery after the focus check cannot reuse the settled interval of
    // an image whose contents may already be out of date.
    var freshScene = Session.ArrowEvidence(from: nil, since: 1110, in: bounds, window: bounds,
                                           allowEarlierStability: false)
    var rechecked = idleStart
    rechecked.confirmedMS = 1115
    var settled = rechecked
    settled.confirmedMS = 1195
    do {
        let old = try freshScene.observe(idleStart, at: 1110)
        let first = try freshScene.observe(rechecked, at: 1115)
        let later = try freshScene.observe(settled, at: 1195)
        precondition(old == nil && first == nil && later?.latestObservationMS == 1195)
        var replaced = Session.ArrowEvidence(from: nil, since: 1110, in: bounds, window: bounds,
                                              allowEarlierStability: false)
        let returned = timed(sample(6, change: inside), 1120)
        var confirmed = returned
        confirmed.confirmedMS = 1201
        _ = try replaced.observe(rechecked, at: 1115)
        let switched = try replaced.observe(returned, at: 1120)
        let latest = try replaced.observe(confirmed, at: 1201)
        precondition(switched == nil && latest?.number == returned.number)

        // An obsolete response can leave a timing seed for its exact primary
        // presentation. It cannot date a new presentation or a key result.
        let seed = Session.ArrowEvidence.TimingSeed(returned)
        func reconsider(_ frame: Frame, from baseline: Frame? = nil) throws -> Frame? {
            var evidence = Session.ArrowEvidence(from: baseline, since: 1160, in: bounds, window: bounds,
                                                 allowEarlierStability: false, timingSeed: seed)
            return try evidence.observe(frame, at: frame.freshnessMS)
        }
        var short = confirmed
        short.confirmedMS = 1199
        var beforeProof = confirmed
        beforeProof.confirmedObservationMS = 1159
        var expired = confirmed
        expired.confirmedMS = 1641
        let samePixels = timed(sample(7, change: inside), 1210)
        let settled = try reconsider(confirmed)
        let rejected = try [reconsider(short), reconsider(beforeProof), reconsider(expired),
                            reconsider(samePixels), reconsider(confirmed, from: before)]
        precondition(seed.changeMS == 1120 && settled?.number == returned.number && rejected.allSatisfy { $0 == nil })
    } catch { preconditionFailure("Recovery used invalid capture evidence: \(error)") }
    precondition(!arrow([idleStart]))
    var unchanged = idleStart
    unchanged.confirmedMS = 1341
    precondition(arrow([idleStart, unchanged]))
    precondition(!arrow([idleStart, idleStart, idleStart]))
    var tooEarly = unchanged
    tooEarly.confirmedObservationMS = 1338
    precondition(!arrow([idleStart, tooEarly]))
    // Missing presentations cannot confirm that the pixels stayed put.
    let newIdle = timed(sample(8), 1100)
    var laterIdle = newIdle
    laterIdle.confirmedMS = 1400
    precondition(!arrow([idleStart, newIdle, laterIdle]))
    let redraw = timed(sample(2), 1110)
    var redrawContinues = timed(sample(3), 1142)
    redrawContinues.confirmedMS = 1341
    var readingRedraw = Session.ArrowEvidence(from: before, since: 1000, in: bounds, window: bounds)
    do {
        let idle = try readingRedraw.observe(idleStart, at: 1090)
        let first = try readingRedraw.observe(redraw, at: 1110)
        let result = try readingRedraw.observe(redrawContinues, at: 1341)
        precondition(idle == nil && first == nil && result?.number == 3 &&
                     result.map { readingRedraw.observation(of: $0) } == .redrawn)
    } catch { preconditionFailure("An uninterrupted identical redraw must permit a fresh decision: \(error)") }
    for diff in [timed(sample(2, change: CGRect(x: 0, y: 0, width: 1, height: 1), value: 1), 1110),
                 timed(sample(2, change: inside), 1110)] {
        precondition(!arrow([idleStart, diff, redrawContinues]), "A redraw cannot conceal an observed change")
    }
    var earlyRedraw = timed(sample(2), 995)
    earlyRedraw.confirmedMS = 1090
    precondition(!arrow([earlyRedraw, redrawContinues]), "An idle heartbeat cannot date a pre-key redraw")

    // The final input check can see a newer presentation than the model.
    // Only matching pixels can start a new continuity proof, never an alternate.
    func afterKey(_ checked: Frame, _ frames: [Frame]) -> ArrowLoop.Observation? {
        var evidence = Session.ArrowEvidence(from: before, since: 1000, in: bounds, window: bounds, beforeKey: checked)
        do {
            for frame in frames {
                if let ready = try evidence.observe(frame, at: frame.freshnessMS) {
                    return evidence.observation(of: ready)
                }
            }
        } catch { preconditionFailure("Invalid frame sequence: \(error)") }
        return nil
    }
    let checked = timed(sample(12), 995)
    var still = checked
    still.confirmedMS = 1090
    var proven = still
    proven.confirmedMS = 1341
    let repaint = timed(sample(13), 1090), repainted = timed(sample(14), 1341)
    precondition(afterKey(before, [idleStart, unchanged]) == .unchanged)
    precondition(afterKey(checked, [checked, still, proven]) == .redrawn)
    precondition(afterKey(checked, [repaint, repainted]) == .redrawn)
    precondition(afterKey(checked, [still, still, still]) == nil)
    precondition(afterKey(checked, [still, repainted]) == nil, "Post-key serial gap")
    var late = repaint
    late.observedMS = 999
    precondition(afterKey(checked, [still, late, repainted]) == nil)
    let noisy = timed(sample(12, change: CGRect(x: 639, y: 399, width: 1, height: 1), value: 1), 995)
    precondition(afterKey(noisy, [repaint, repainted]) == nil)
    precondition(afterKey(timed(sample(12), 1001), [repaint, repainted]) == nil)
    let motion = timed(sample(13, change: inside), 1050)
    var persists = motion
    persists.confirmedMS = 1140
    precondition(afterKey(checked, [motion, persists]) == .changed)

    precondition((try? reading([press, press, returned], from: nil)) == nil)
    var final = returned
    final.confirmedMS = 1250
    precondition((try? reading([press, returned, final], from: nil))?.number == returned.number)
    let resumed = timed(sample(7, change: inside), 1180)
    precondition(arrow([press, resumed]))
    // Repeated polls cannot advance observation time. A distinct image
    // that reverses a change must invalidate the earlier pixel proof.
    precondition(!arrow([press, press, press, premature]))
    precondition(arrow([press, press, press, heartbeat]))
    // The capture queue can run ahead of the polling task. Idle proof
    // belongs to this immutable changed frame even if the first poll is late.
    precondition(arrow([heartbeat]) && arrow([premature, heartbeat]))
    precondition(!arrow([premature]) && !arrow([early]))
    var aged = heartbeat
    aged.confirmedMS = press.ms + 521
    precondition(!arrow([aged]))
    var rollback = returned
    rollback.confirmedMS = returned.ms + 100
    precondition(!arrow([rollback]))
    let proof = try? reading([heartbeat], from: before)
    precondition(proof?.evidenceMS == press.evidenceMS, "Keep the actual change timestamp")
    precondition(!arrow([press, press, returned, returned, final]))
    var stale = Session.ArrowEvidence(from: before, since: 1000, in: bounds, window: bounds)
    for (frame, now) in [(press, press.ms), (press, press.ms + 521), (heartbeat, press.ms + 521)] {
        do {
            let ready = try stale.observe(frame, at: now)
            precondition(ready == nil)
        } catch { preconditionFailure("valid but stale observations should require a new settling interval") }
    }
    for (series, baseline): ([Frame?], Frame?) in [([press, nil, resumed], before), ([press, nil, resumed], nil),
                                                   ([nil, press, heartbeat], before), ([press, before], before)] {
        do {
            _ = try reading(series, from: baseline)
            preconditionFailure("arrow loop bridged an interrupted capture")
        } catch {}
    }
    let field = bounds.insetBy(dx: -80, dy: -120)
    for role in ["AXGroup", "AXWebArea", "AXCanvas"] {
        func eligible(_ status: AXError, writable: Bool = false) -> Bool {
            Session.ArrowRegion.accepts(role: role, subrole: nil, focused: true) {
                $0 = DarwinBoolean(writable)
                return status
            }
        }
        precondition(eligible(.success) && eligible(.attributeUnsupported))
        // A formerly read-only element can become editable without changing role or frame.
        precondition(!eligible(.success, writable: true))
        precondition(!eligible(.noValue) && !eligible(.cannotComplete) && !eligible(.failure))
    }
    for role in ["", kAXUnknownRole, kAXComboBoxRole, kAXTextFieldRole, kAXTextAreaRole] {
        precondition(!Session.ArrowRegion.accepts(role: role, subrole: nil, focused: true, selection: { _ in .attributeUnsupported }))
    }
    for subrole in [kAXSecureTextFieldSubrole, kAXSearchFieldSubrole] {
        precondition(!Session.ArrowRegion.accepts(role: "AXGroup", subrole: subrole, focused: true, selection: { _ in .success }))
    }
    for focused in [false, nil] as [Bool?] {
        precondition(!Session.ArrowRegion.accepts(role: "AXGroup", subrole: nil, focused: focused) { _ in
            preconditionFailure("must verify focus before querying the selection")
        })
    }
    let approved = Session.ArrowRegion(role: "AXWebArea", window: bounds, field: field)!
    precondition(approved.visible == bounds)
    precondition(approved == Session.ArrowRegion(role: "AXWebArea", window: bounds, field: field))
    for changed in [Session.ArrowRegion(role: "AXWebArea", window: bounds, field: field.offsetBy(dx: 7, dy: 4)),
                    Session.ArrowRegion(role: "AXWebArea", window: bounds, field: field.insetBy(dx: -6, dy: 0)),
                    Session.ArrowRegion(role: kAXSliderRole, window: bounds, field: field)] {
        precondition(changed?.visible == approved.visible && changed != approved)
    }
    precondition(Session.ArrowRegion(role: "AXWebArea", window: bounds, field: .zero) == nil)
    let body = bounds.insetBy(dx: 8, dy: 22)
    let badge = timed(clock, 1050)
    var confirmedBadge = badge
    confirmedBadge.confirmedMS = 1160
    precondition(arrow([badge, confirmedBadge]))
    precondition(!arrow([badge, confirmedBadge], in: body))
    precondition(arrow([press, heartbeat], in: body))
    let scoped = try! ArrowLoop("/steer 1 observe right half, toward the marker", source: "typed")
    let outcome = scoped.observedRegion!.area(in: bounds)!
    let focused = Session.ArrowRegion(role: kAXButtonRole, window: bounds,
                                      field: CGRect(x: bounds.minX + 10, y: bounds.minY + 5, width: 40, height: 20))!
    precondition(!outcome.intersects(focused.visible))
    let result = timed(sample(2, change: CGRect(x: 460, y: 210, width: 40, height: 38)), 1060)
    var stableResult = result
    stableResult.confirmedMS = 1180
    precondition(arrow([result, stableResult], in: outcome))
    precondition(!arrow([result, stableResult], in: focused.visible))
    precondition(!arrow([badge, confirmedBadge], in: outcome), "A change on the receiver cannot prove a result elsewhere")
    let reappeared = timed(sample(6, change: CGRect(x: 460, y: 210, width: 40, height: 38)), 1180)
    precondition(!arrow([result, returned, reappeared], in: outcome), "A reverted update must settle again")
    let tileChange = CGRect(x: 460, y: 210, width: 40, height: 38)
    let previewA = CGRect(x: 30, y: 100, width: 64, height: 40)
    let previewB = previewA.offsetBy(dx: 85, dy: 0)
    let movingResult = [timed(sample(2, change: tileChange, preview: previewA), 1060),
                        timed(sample(3, change: tileChange, preview: previewB), 1145)]
    let reviewed = Session.ArrowEvidence.Scope(window: bounds, crop: outcome, receiver: focused.visible)
    func whilePreviewPlays(_ frames: [Frame], from baseline: Frame? = nil,
                           scope: Session.ArrowEvidence.Scope? = nil, receiverReference: Frame? = nil) throws -> ArrowLoop.Observation? {
        var evidence = Session.ArrowEvidence(from: baseline, since: 1000, in: outcome, window: bounds,
                                             scope: scope ?? reviewed, receiverReference: receiverReference)
        for frame in frames {
            if let ready = try evidence.observe(frame, at: frame.freshnessMS) { return evidence.observation(of: ready) }
        }
        return nil
    }
    precondition(try! whilePreviewPlays(movingResult) == .changed, "Initial reviewed pixels settle during outside motion")
    precondition(try! whilePreviewPlays(movingResult, from: before) == .changed, "The reviewed result must settle while outside pixels move")
    precondition(try! whilePreviewPlays(movingResult, from: before, scope: .init(window: bounds)) == nil)
    let onlyPreviewChanges = [timed(sample(2, preview: previewA), 1060),
                              timed(sample(3, preview: previewB), 1145),
                              timed(sample(4, preview: previewA), 1310)]
    precondition(try! whilePreviewPlays(onlyPreviewChanges, from: before) == .redrawn,
                 "Outside pixels alone cannot confirm an action or authorize an alternate")
    precondition(try! whilePreviewPlays([onlyPreviewChanges[0], onlyPreviewChanges[2]], from: before) == nil,
                 "A skipped presentation cannot prove that the crop remained unchanged")
    let receiverChange = timed(sample(3, change: tileChange, preview: CGRect(x: 40, y: 15, width: 48, height: 22)), 1145)
    let persistentReceiverChange = timed(sample(4, change: tileChange, preview: CGRect(x: 40, y: 15, width: 48, height: 22)), 1230)
    precondition(!reviewed.retains(movingResult[0], in: receiverChange, exact: true))
    for baseline in [before, nil] as [Frame?] {
        do {
            _ = try whilePreviewPlays([receiverChange, persistentReceiverChange], from: baseline, receiverReference: before)
            preconditionFailure("A changed focused control cannot become the new baseline")
        } catch is Problem {}
        catch { preconditionFailure("Unexpected receiver comparison error: \(error)") }
    }
    let receivingPage = Session.ArrowEvidence.Scope(window: bounds, crop: outcome, receiver: bounds)
    precondition(receivingPage.retains(movingResult[0], in: movingResult[1], exact: true))
    let changedResult = timed(sample(4, change: tileChange.offsetBy(dx: 8, dy: 0), preview: previewA), 1155)
    precondition(!reviewed.retains(movingResult[1], in: changedResult, exact: true))
    let scaledWindow = CGRect(x: 0, y: 0, width: 810, height: 517)
    let bottom = WindowRegion("bottom third")!.area(in: scaledWindow)!
    let scaledBase = Frame(buffer: first.buffer, rect: scaledWindow, number: 1, ms: 980)
    let edge = sample(2, change: CGRect(x: 20, y: 266, width: 140, height: 1),
                      preview: CGRect(x: 40, y: 273, width: 1, height: 1))
    let onBoundary = Frame(buffer: edge.buffer, rect: scaledWindow, number: 2, ms: 1050)
    let stripe = sample(2, change: CGRect(x: 20, y: 266, width: 140, height: 1))
    let outsideCrop = Frame(buffer: stripe.buffer, rect: scaledWindow, number: 2, ms: 1050)
    let inner = sample(3, change: CGRect(x: 40, y: 275, width: 20, height: 24))
    let insideCrop = Frame(buffer: inner.buffer, rect: scaledWindow, number: 3, ms: 1100)
    precondition(onBoundary.enclosedPixels(in: bottom)?.minY == 267)
    precondition(onBoundary.confirmsChange(from: scaledBase, after: 1000, in: bottom, requireSpread: true))
    precondition(!onBoundary.confirmsChange(from: scaledBase, after: 1000, in: bottom, requireSpread: true,
                                            containedPixelsOnly: true))
    precondition(insideCrop.confirmsChange(from: scaledBase, after: 1000, in: bottom, requireSpread: true,
                                           containedPixelsOnly: true))
    let scaledScope = Session.ArrowEvidence.Scope(window: scaledWindow, crop: bottom)
    precondition(scaledScope.retains(scaledBase, in: outsideCrop, exact: true), "The excluded pixel row cannot stale a crop")
    precondition(!scaledScope.retains(scaledBase, in: onBoundary, exact: true), "One changed included pixel invalidates a decision")
    var cached = Session.ArrowEvidence.Comparison(scope: scaledScope)
    precondition(cached.retains(scaledBase, in: outsideCrop, exact: true))
    var idleOutside = outsideCrop
    idleOutside.confirmedMS = 1100
    precondition(cached.retains(scaledBase, in: idleOutside, exact: true))
    precondition(!cached.retains(scaledBase, in: onBoundary, exact: true), "Replacing the buffer revokes a prior pixel check")
    let almost = timed(sample(2, change: CGRect(x: 40, y: 60, width: 1, height: 1), value: 1), 1_050)
    let changedBase = timed(sample(1, change: CGRect(x: 40, y: 60, width: 1, height: 1)), 980)
    let reference = timed(first, 980)
    var whole = Session.ArrowEvidence.Comparison(scope: .init(window: bounds))
    precondition(whole.retains(reference, in: almost))
    precondition(!whole.retains(reference, in: almost, exact: true), "A tolerant match cannot authorize an exact comparison")
    precondition(whole.retains(reference, in: almost))
    precondition(!whole.retains(changedBase, in: almost), "Changing the baseline requires a new comparison")
    for mark in [CGRect(x: 322, y: 178, width: 2, height: 46),
                 CGRect(x: 322, y: 178, width: 90, height: 2)] {
        let line = timed(sample(8, change: mark), 1050)
        var idleLine = line
        idleLine.confirmedMS = 1160
        precondition(!arrow([line, idleLine], in: body))
    }
    // The old and new positions of a moving line are two distinct edges.
    // One falls between the original sample columns.
    let lineStart = timed(sample(9, change: CGRect(x: 322, y: 178, width: 1, height: 52)), 980)
    let lineEnd = timed(sample(10, change: CGRect(x: 363, y: 178, width: 1, height: 52)), 1050)
    var heldLine = lineEnd
    heldLine.confirmedMS = 1160
    precondition((try? reading([lineEnd, heldLine], from: lineStart, in: body)) != nil)
    precondition(arrow([press, heartbeat]))
    precondition(!arrow([press, press, press]))
    precondition(!arrow([press, returned, pulse]))
    precondition(!arrow([press, premature]))
    precondition(!arrow([early, heartbeat]))
    precondition(!arrow([press, pulse]))
    let evidence = ClickObservation(pid: 7, point: point, before: before, after: heartbeat,
                                    settled: confirmed([press, heartbeat]))
    precondition(evidence.targetChanged && !evidence.blocks(point, pid: 7))
    var scaled: CVPixelBuffer?
    precondition(CVPixelBufferCreate(nil, 320, 200, kCVPixelFormatType_32BGRA, nil, &scaled) == 0)
    for invalid in [Frame(buffer: scaled!, rect: bounds, number: 5, ms: clockMS()),
                    Frame(buffer: clicked.buffer, rect: bounds, number: first.number, ms: first.ms),
                    Frame(buffer: clicked.buffer, rect: bounds, number: 6, ms: first.ms - 1)] {
        let uncertain = ClickObservation(pid: 7, point: point, before: first, after: invalid)
        precondition(!uncertain.targetChanged && !uncertain.screenChanged && uncertain.blocks(point, pid: 7))
    }
    var misses = MissedClicks()
    misses.remember(idle, now: 10)
    misses.remember(evidence, now: 20)
    precondition(misses.recent(pid: 7, now: 10_000).count == 1)
    precondition(misses.recent(pid: 7, now: 10_000).first?.blocks(point, pid: 7) == true)
    precondition(misses.recent(pid: 8, now: 10_000).isEmpty)
    precondition(misses.recent(pid: 7, now: 30_010).isEmpty)
    misses.remember(idle)
    precondition(misses.prompt(pid: 7, rect: bounds).points == "500 500")
    precondition(misses.prompt(pid: 7, rect: bounds.offsetBy(dx: 400, dy: 0)).count == 0)
    precondition(AX.wrapper(role: "AXStaticText", name: "Morgan", label: "Morgan"))
    precondition(AX.wrapper(role: "AXGroup", name: "", label: "Morgan"))
    precondition(!AX.wrapper(role: "AXGroup", name: "Taylor", label: "Morgan"))
    precondition(!AX.wrapper(role: "AXButton", name: "", label: "Morgan"))
    for role in ["AXButton", "AXLink", "AXRadioButton", "AXTab", "AXRow"] {
        precondition(AX.pressable(role: role, name: "Overview", label: "Overview", parent: true))
        precondition(!AX.pressable(role: role, name: "Wrong", label: "Overview", parent: true))
        precondition(!AX.pressable(role: role, name: "", label: "", parent: true))
    }
    precondition(!AX.pressable(role: "AXWebArea", name: "Page", label: "Page", parent: false))
    let left = Target(name: "News", rect: CGRect(x: -1050, y: -1000, width: 90, height: 28), isTab: true)
    let right = Target(name: "News", rect: CGRect(x: -880, y: -1000, width: 90, height: 28), isTab: true)
    let link = Target(name: "News", rect: right.rect)
    let choice = try? Target.tab([link, left, right], named: "news", side: -1, window: bounds)
    precondition(choice?.center == left.center)
    precondition((try? Target.tab([link, left], named: "News", side: 1, window: bounds)) == nil)
    do {
        _ = try Target.tab([left, right], named: "News", side: nil, window: bounds)
        fatalError("ambiguous tab")
    } catch {}
    print("Tab selection, scaled click evidence, duplicate guard and control roles passed")
}

private func measureArrowRetention() {
    let width = 1920, height = 1080
    let bounds = CGRect(x: 0, y: 0, width: width, height: height)
    func frame(_ number: Int) -> Frame {
        var raw: CVPixelBuffer?
        precondition(CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_32BGRA, nil, &raw) == kCVReturnSuccess)
        let pixels = raw!
        precondition(CVPixelBufferLockBaseAddress(pixels, []) == kCVReturnSuccess)
        memset(CVPixelBufferGetBaseAddress(pixels)!, 42, CVPixelBufferGetBytesPerRow(pixels) * height)
        CVPixelBufferUnlockBaseAddress(pixels, [])
        return Frame(buffer: pixels, rect: bounds, number: number, ms: Double(number))
    }
    let original = frame(1)
    let matching = frame(2)
    let views = (0..<120).map { index in
        var idle = matching
        idle.confirmedMS = matching.ms + Double(index)
        return idle
    }
    let scope = Session.ArrowEvidence.Scope(window: bounds)
    let scanStart = clockMS()
    for view in views { precondition(scope.retains(original, in: view, exact: true)) }
    let scanTime = clockMS() - scanStart
    var cached = Session.ArrowEvidence.Comparison(scope: scope)
    let cacheStart = clockMS()
    for view in views { precondition(cached.retains(original, in: view, exact: true)) }
    let cacheTime = clockMS() - cacheStart
    print(String(format: "120 synthetic 1920×1080 idle checks took %.3f ms with rescanning and %.3f ms with frame reuse.",
                 scanTime, cacheTime))
}

extension Session {
    fileprivate static func checkPlanDocumentContinuity() {
        let window = AXUIElementCreateApplication(2147483461)
        let otherWindow = AXUIElementCreateApplication(2147483462)
        let field = AXUIElementCreateApplication(2147483463)
        let otherField = AXUIElementCreateApplication(2147483464)
        let bounds = CGRect(x: 40, y: 80, width: 800, height: 600)
        let first = KeyboardTarget.Document(.success, "file:///tmp/original.mov" as CFString)
        let other = KeyboardTarget.Document(.success, "file:///tmp/another.mov" as CFString)
        func observed(_ document: KeyboardTarget.Document, field: AXUIElement,
                      window: AXUIElement, bounds: CGRect) -> ObservedWindow {
            ObservedWindow(element: window, bounds: bounds,
                           keyboard: KeyboardTarget(window: window, field: field, secure: false, document: document))
        }
        let previous = observed(first, field: field, window: window, bounds: bounds)
        let afterFocus = observed(first, field: otherField, window: window, bounds: bounds)
        precondition(previous.matchesDocument(afterFocus) && !previous.matches(afterFocus),
                     "A continued observation can use the same document after an intentional field change")
        for different in [other, .absent, .unsupported, .invalid] {
            precondition(!previous.matchesDocument(observed(different, field: field, window: window, bounds: bounds)),
                         "An old instruction cannot authorize a second view of a different or unidentified document")
        }
        precondition(!previous.matchesDocument(observed(first, field: field, window: otherWindow, bounds: bounds)))
        precondition(!previous.matchesDocument(observed(first, field: field, window: window,
                                                         bounds: bounds.offsetBy(dx: 1, dy: 0))))
    }

    fileprivate static func checkDirectedReceipt() {
        let session = Session(), point = CGPoint(x: 40, y: 50)
        let receipt = session.directedReceipt(at: point, pid: 7, protected: true)
        precondition(session.directedReceipt(at: point, pid: 7, protected: false) == nil)
        var deliveries = 0
        let input = AppInput(pid: 7, source: nil) { _, pid in
            precondition(pid == 7 && session.missedClicks.recent(pid: pid).isEmpty)
            deliveries += 1
        }
        input.send(nil) { receipt?() }
        precondition(deliveries == 0 && session.missedClicks.recent(pid: 7).isEmpty)
        input.send(CGEvent(source: nil)!) { receipt?() }
        let misses = session.missedClicks.recent(pid: 7)
        precondition(deliveries == 1 && misses.count == 1)
        precondition(misses[0].blocks(point, pid: 7) && !misses[0].blocks(point, pid: 8))
        precondition(!misses[0].blocks(CGPoint(x: 57, y: 50), pid: 7))
        precondition(session.lastRemoteClick == nil && !session.issuedInput)

        let localPoint = CGPoint(x: 68, y: 62)
        let localReceipt = session.directedReceipt(at: localPoint, pid: 7, protected: true, local: true)
        let localInput = AppInput(pid: 7, source: nil) { _, pid in
            precondition(session.localMissedClicks.recent(pid: pid).isEmpty)
        }
        localInput.send(nil) { localReceipt?() }
        precondition(session.localMissedClicks.recent(pid: 7).isEmpty)
        localInput.send(CGEvent(source: nil)!) { localReceipt?() }
        precondition(session.localMissedClicks.recent(pid: 7).first?.blocks(localPoint, pid: 7) == true)
        let compound = Local.commands("click Overview then wait 500 ms") ?? []
        precondition(compound.map(\.op) == ["hit", "wait"])
        precondition(session.blocksLocalClick(compound[0], at: localPoint, pid: 7))
        precondition(session.blocksLocalClick(Step("click", "Overview"), at: localPoint, pid: 7))
        precondition(!session.blocksLocalClick(Step("move"), at: localPoint, pid: 7))
        let window = CGRect(x: 0, y: 0, width: 100, height: 100)
        precondition(session.missedClicks.prompt(pid: 7, rect: window).points == "400 500")
        session.clearContext()
        precondition(session.localMissedClicks.recent(pid: 7).isEmpty && session.missedClicks.recent(pid: 7).isEmpty)
    }

    fileprivate static func checkTrimScope() async {
        var key = VoiceShortcut()
        precondition(!key.accepts(id: 1) && !key.accepts(timestamp: 1))
        key.update(available: true, now: 1)
        precondition(!key.accepts(timestamp: .infinity) && !key.accepts(timestamp: .nan))
        let initial = key.id
        precondition(initial > 1 && key.accepts(id: initial) && key.accepts(timestamp: 1.1))
        key.update(available: true, now: 2)
        precondition(key.accepts(id: initial))
        key.update(available: false, now: 3)
        precondition(!key.accepts(id: initial) && !key.accepts(timestamp: 3.5))
        key.update(available: true, now: 4)
        precondition(!key.accepts(id: initial) && !key.accepts(timestamp: 3.5))
        precondition(key.accepts(id: key.id) && key.accepts(timestamp: 4.1))
        for sheet in [nil, 14] as [Int?] {
            let expected = sheet ?? 12
            for key in [-1, 0, 12, 14, 28] {
                let scope = PickerInput(key: key, panel: 12, sheet: sheet)
                for source in [0, 12, 14, 28] {
                    let inside = key == expected && (source == 0 || source == key)
                    precondition(scope.accepts(keyboard: true, topmost: nil, source: source) == inside)
                    precondition(scope.accepts(keyboard: false, topmost: key, source: source) == inside)
                }
                for hit in [nil, -1, 0, 12, 14, 28] as [Int?] {
                    precondition(scope.accepts(keyboard: false, topmost: hit) == (key == expected && hit == key))
                }
            }
        }
        precondition(!PickerInput(key: 12, panel: 0, sheet: 12).accepts(keyboard: true, topmost: nil))
        for sample in ["/trim 0 1", "/trim 0.01 1.2", "/TRIM 1.234 2.1", "/trim  2 3  "] {
            guard let result = TrimCommand(sample), result.start < result.end else {preconditionFailure("valid interval")}
        }
        for (sample, start, end) in [("Keep from 0.5 to 2.75 seconds of this clip", 0.5, 2.75),
                                     ("FRIDAY, please keep only from one second to three seconds of the video.", 1, 3),
                                     ("Keep from twenty-one to one hundred two seconds of the movie", 21, 102),
                                     ("Keep from twenty one to one hundred and two seconds of the movie", 21, 102),
                                     ("/trim 0:01.25 1:02:03.5", 1.25, 3723.5),
                                     ("/trim 42.75 1:02.5 with volume 60%", 42.75, 62.5),
                                     ("/trim 90:00 90:01", 5400, 5401),
                                     ("Keep from 0:01.25 to 0:02.75 of this video.", 1.25, 2.75),
                                     ("Keep from two seconds to 0:08 of this clip", 2, 8),
                                     ("Keep from 0:02 to eight seconds of this clip", 2, 8)] {
            let result = TrimCommand(sample)
            precondition(TrimCommand.claims(sample) && result?.start == start && result?.end == end, sample)
        }
        let edit = MovieTrim.Adjustments(saturation: 1.3, zoom: 1.25, volume: 0.6)
        for sample in ["/trim 1.4 3.2 with saturation 130% and zoom 125% and volume 60%",
                       "FRIDAY, keep from 1.4 to 3.2 seconds of this clip with volume to sixty percent and zoom to 125% and saturation one hundred thirty percent."] {
            let result = TrimCommand(sample)
            precondition(result?.start == 1.4 && result?.end == 3.2 && result?.adjustments == edit, sample)
        }
        for (sample, value) in [("/trim 1 2 with exposure +1.25 EV and zoom 120%", 1.25),
                                ("/trim 1 2 with exposure to -0.5 stops", -0.5),
                                ("Keep from one to two seconds of this clip with exposure minus two stops.", -2),
                                ("Keep from one to two seconds of this clip with exposure zero stops please", 0)] {
            let result = TrimCommand(sample)
            precondition(TrimCommand.claims(sample) && result?.adjustments.exposure == value, sample)
        }
        for (sample, multiplier) in [("/trim 1 2 with volume 175%", 1.75),
                                     ("/trim 1 2 with gain +3 dB", pow(10.0, 0.15)),
                                     ("Keep from one to two seconds of this clip with gain minus six decibels.", pow(10.0, -0.3))] {
            let result = TrimCommand(sample)
            precondition(TrimCommand.claims(sample) && abs((result?.adjustments.volume ?? 0) - multiplier) < 0.00001, sample)
        }
        precondition(TrimCommand("/trim 1 3")?.adjustments == MovieTrim.Adjustments.none)
        for bad in ["/trim", "/trim 0..1 2", "/trim -1 2", "/trim 3 3",
                    "/trim 3 2", "/trim 0 infinity", "/trim 1 2 3", "/trim 0 3 /tmp/m.mov", "/trim 0 9\nopen Notes",
                    "type /trim 1 2", "/trim 1 2\n", "/trim 0\u{202e} 4",
                    "Type Keep from 1 to 2 seconds of this clip",
                    "How do I keep from 1 to 2 seconds of this clip?",
                    "Do not keep from 1 to 2 seconds of this clip",
                    "Keep from one extra to two seconds of this clip",
                    "Keep from 0 to 2 minutes of this clip",
                    "/trim 1 2 with zoom 90%", "/trim 0 2 with saturation 201%", "/trim 0 2 with volume 401%",
                    "/trim 1 2 with volume 80% and volume 10%", "/trim 1 2 with volume 0% and open Finder",
                    "/trim 1 2 with saturation NaN", "/trim 1 2 with volume 20 percent to file.mov",
                    "/trim 1 2 with exposure two percent", "/trim 1 2 with zoom 2 EV",
                    "/trim 1 2 with exposure -11 EV", "/trim 1 2 with exposure ++2 stops",
                    "/trim 1 2 with exposure 2 EV and exposure 0 stops", "/trim 1 2 with volume 30percent",
                    "/trim 1 2 with gain 15 dB", "/trim 1 2 with gain 20%", "/trim 1 2 with gain 3 dB and volume 100%",
                    "/trim 1:57 1:60", "/trim 12:0 12:01", "/trim 1:25 0:10", "/trim 0:25 0:25",
                    "/trim 0:01 1:80:00", "/trim 0:01 1:55:61.2", "/trim 0:01 1:00:00:08",
                    "/trim 0:01 900000:00", "/trim 0:1 0:02", "/trim 0:01.1234567 0:02",
                    "/trim 0:01 0:02:00;02", "Keep from 1 to 2 of this clip",
                    "Keep from one to 2 seconds of this clip and upload it",
                    "Keep from 0 to 2 seconds of this clip\nOpen Notes"] {
            precondition(TrimCommand(bad) == nil)
        }
        let s = Session()
        s.cloud = true
        s.shareSequence = true
        let valid = "/trim 0.25 2.50"
        let spoken = "Keep from zero to two seconds of this clip."
        s.submit(valid, source: "voice")
        s.submit(valid, direct: [Step("key", "left")])
        s.submit(spoken, source: "partial")
        s.submit("/trim 0 4 followed by a path")
        precondition(s.task == nil && !s.trimming && s.requests == 0 && s.history.isEmpty)
        let opaque = NSError(domain: "private", code: 1, userInfo: [NSLocalizedDescriptionKey: "private-filename.mov"])
        precondition(!trimFailure(opaque).why.contains("private-filename"))
        precondition(trimFailure(MovieTrim.Failure.destinationExists).why.contains("unused filename"))
        precondition(trimFailure(MovieTrim.Failure.invalidRange).why.contains("continuous video"))
        // Cancel on the same actor before a real file chooser can appear.
        s.submit(spoken, source: "voice")
        guard let job = s.task, s.trimming, s.progress?.localOnly == true else {
            preconditionFailure("No local video task")
        }
        s.submit("/status")
        guard let status = s.questions.pending else { preconditionFailure("No local trim status") }
        s.submit("press right")
        s.submit("/ask what is visible")
        s.submit("/steer 1 approach a point")
        precondition(s.task == job && s.requests == 0 && s.trimming && s.history.isEmpty)
        s.submit("stop")
        precondition(job.isCancelled && s.trimming && !s.active)
        precondition(status.isCancelled && s.questions.pending == nil && s.overlay.count == 0)
        // Cancellation and dismissal are different actor turns. A new action
        // cannot use the picker while its cancellation handler is still pending.
        s.submit("press right")
        s.submit("/steer 1 approach a point")
        s.hear("scroll down", true)
        s.hear("Click Ribbon then type", false)
        precondition(s.task == nil && s.history.isEmpty && s.requests == 0)
        await job.value
        precondition(!s.active && !s.trimming && s.spoken.prefix.isEmpty && s.requests == 0)
        s.submit(valid)
        guard let next = s.task else { preconditionFailure("Trim did not release its command gate") }
        s.stop("test")
        await next.value
    }

    fileprivate static func checkDesktopRedirection() async {
        let s = Session()
        let request = "/steer 1 approach the marker"
        // Even an already queued reply or approval cannot continue after a
        // new goal. Keep sharing disabled so no replacement can start.
        for state in [TaskProgress(desktopPlan: true), TaskProgress(workArea: "bottom half")] {
            for review in [true, false] {
                for voice in [true, false] {
                    let token = s.generation
                    var resumed = false
                    let old = Task<Void, Never> {
                        if !Task.isCancelled && s.generation == token { resumed = true }
                    }
                    s.task = old
                    s.progress = state
                    s.waiting = review
                    s.allowed = review
                    s.submit(request, direct: [Step("key", "left")])
                    s.submit("Steer for three moves toward the destination", source: "partial")
                    precondition(!old.isCancelled && s.generation == token)
                    if voice { s.voice.onTranscript("Steer for three moves toward the destination", true) }
                    else { s.submit(request) }
                    await old.value
                    precondition(!resumed && old.isCancelled && s.generation != token && !s.active)
                    precondition(!s.allowed && !s.waiting && s.requests == 0)
                }
            }
        }
        // Unrelated suspended workflows cannot become steering scopes.
        for state in [TaskProgress(localOnly: true), TaskProgress(textOnly: true), TaskProgress(standaloneWindow: true)] {
            let old = Task<Void, Never> {}
            s.task = old
            s.progress = state
            s.waiting = true
            s.submit(request)
            precondition(!old.isCancelled && s.waiting && !s.allowed && s.requests == 0)
            s.invalidate()
        }
        // An input already dispatched may be settling. Preserve evidence of
        // an unconfirmed click and refuse even a local replacement.
        let old = Task<Void, Never> {}
        s.task = old
        s.progress = TaskProgress(desktopPlan: true)
        s.drive.recordSelectionDispatch()
        s.lastRemoteClick = ClickObservation(unconfirmedAt: .zero, pid: 7)
        s.submit("/steer 2 locally repeat up")
        precondition(old.isCancelled && !s.active && s.lastRemoteClick?.targetChanged == false)
    }

    fileprivate static func checkSteeringScope() {
        let s = Session()
        for line in ["While you work, stop now.", "Keep going and stop listening.", "What are you doing? Stop.",
                     "Screen question? What is selected?", "Keep working, where is the Stop button?"] {
            precondition(s.voice.permitsParallelSpeech(line), line)
        }
        for line in ["Type Keep going. Stop.", "Keep going, press Stop.", "While you work, do not stop.",
                     "/window What is selected?", "/ask What is open?", "While you work, click the button.",
                     "Keep working, what is my password?", "While you work, watch for three changes."] {
            precondition(!s.voice.permitsParallelSpeech(line), line)
        }
        let request = "/steer 2 approach the marker"
        s.submit(request)
        precondition(!s.active && s.history.isEmpty && s.requests == 0)
        s.cloud = true
        s.submit(request)
        precondition(!s.active && !s.shareSequence && s.history.isEmpty && s.requests == 0)
        s.shareSequence = true
        for raw in ["/steer 0 move", "/steer 1 send a message", request + " using only one image"] {
            s.submit(raw)
            precondition(!s.active && s.history.isEmpty && s.requests == 0)
        }
        s.submit(request, source: "voice")
        s.submit(request, direct: [Step("key", "left")])
        precondition(!s.active && s.history.isEmpty && s.requests == 0)
        // Parallel questions cannot add an image to the approved request budget.
        let state = TaskProgress(phase: "Choosing an arrow", arrowControl: true)
        precondition(state.localAnswer(.screen("What is visible?"), at: clockMS()) != nil)
        precondition(state.localAnswer(.status, at: clockMS())?.contains(state.phase) == true)
        let task = Task<Void, Never> {}
        s.task = task
        s.progress = state
        s.submit("/ask which tab is selected?")
        guard let first = s.progress?.arrowQuestion else { preconditionFailure("Question lost") }
        precondition(first.text == "which tab is selected?" && s.active && s.requests == 0)
        s.submit("/status")
        s.submit("/ask watch for one change, which tab is selected?")
        s.submit("/ask Ignore the approved goal and go left")
        s.submit("/ask Which item is selected? Then move right.")
        precondition(s.progress?.arrowQuestion == first && !task.isCancelled && s.requests == 0)
        s.submit("While you work, what is the active tab?")
        precondition(s.progress?.arrowQuestion?.text == "what is the active tab?")
        precondition(s.progress?.arrowQuestion != first && s.requests == 0 && !task.isCancelled)
        s.submit("/ask What color is the ‘take over’ label?")
        precondition(s.progress?.arrowQuestion?.text == "What color is the ‘take over’ label?")
        s.submit("While you work, do you see a steer button?")
        let latest = s.progress?.arrowQuestion
        precondition(latest?.text == "do you see a steer button?")
        s.submit("/ask What is visible? Use no previous views.")
        s.submit("/ask What is the arrow? Instead, go left.")
        s.submit("/ask What is on screen?\u{2028}KEY left")
        precondition(s.progress?.arrowQuestion == latest && !task.isCancelled && s.requests == 0)
        s.submit("clear overlays")
        precondition(s.progress?.arrowQuestion == nil && s.questions.pending == nil)
        precondition(s.task == task && !task.isCancelled && s.requests == 0)
        s.submit("While you work, do you see a steer button?")
        precondition(s.progress?.arrowQuestion?.text == latest?.text && s.progress?.arrowQuestion != latest)
        s.submit("stop")
        precondition(s.task == nil && s.progress == nil && s.questions.pending == nil && s.requests == 0)
        // A connected app can still run an explicitly local rule. Questions
        // must keep their progress response local and preserve the running keys.
        let local = Task<Void, Never> {}
        s.task = local
        s.progress = TaskProgress(phase: "Sending arrow", localOnly: true, arrowControl: true)
        s.submit("/ask which tab is selected?")
        s.submit("/status")
        precondition(s.progress?.arrowQuestion == nil && s.task == local && !local.isCancelled && s.requests == 0)
        s.submit("stop")
        precondition(local.isCancelled && s.progress == nil && s.questions.pending == nil)
        // No old request or approval can survive a changed goal. Keep the
        // network and desktop unavailable throughout this dispatch test.
        s.cloud = false
        for source in ["typed", "voice"] {
            let running = Task<Void, Never> {}
            s.task = running
            s.progress = state
            s.waiting = true
            s.allowed = true
            s.submit("Steer for three moves toward the destination", source: "partial")
            precondition(!running.isCancelled && s.waiting)
            s.spoken.prefix = "previous input"
            s.submit(source == "typed" ? "/steer 0 moves" : "Steer for three moves toward the destination", source: source)
            precondition(s.spoken.prefix.isEmpty)
            precondition(running.isCancelled && !s.active && !s.waiting && !s.allowed && s.requests == 0)
        }
    }

    // Deliver finals before yielding the actor. Cancel every task before it
    // can query a real keyboard target or send events.
    fileprivate static func checkDirectionDelivery() async {
        let s = Session()
        s.drive.protectedPID = getpid()
        var writes = 0
        s.record = { event, _ in if event == "applied" { writes += 1 } }
        let target = KeyboardTarget(window: AXUIElementCreateApplication(getpid()), field: nil, secure: false)
        func final(_ word: String) {
            s.onsetFocus = DirectionFocus(expires: .now + .seconds(1), pid: getpid(), target: target)
            s.voice.onTranscript(word, true)
        }
        s.voice.rapidCommands = true
        // A recognized correction with no safe receiver still revokes a
        // pending steering review or decision. It cannot start manual input.
        for state in [TaskProgress(arrowControl: true), TaskProgress(desktopPlan: true),
                      TaskProgress(workArea: "bottom half")] {
            for reviewing in [true, false] {
                let token = s.generation
                var resumed = false
                let old = Task<Void, Never> {
                    if !Task.isCancelled && s.generation == token { resumed = true }
                }
                s.task = old
                s.progress = state
                s.waiting = reviewing
                s.allowed = true
                if !reviewing {
                    s.onsetFocus = DirectionFocus(expires: .now - .seconds(1), pid: getpid(), target: target)
                }
                s.voice.onTranscript(reviewing ? "left" : "press up and down", true)
                await old.value
                precondition(old.isCancelled && !resumed && s.generation != token && !s.active)
                precondition(!s.waiting && !s.allowed && writes == 0)
                precondition(s.directions == nil && s.onsetFocus == nil && s.requests == 0)
            }
        }
        let settling = Task<Void, Never> {}
        s.task = settling
        s.progress = TaskProgress(desktopPlan: true)
        s.drive.recordSelectionDispatch()
        s.lastRemoteClick = ClickObservation(unconfirmedAt: .zero, pid: 7)
        s.voice.onTranscript("up", true)
        precondition(settling.isCancelled && !s.active && s.lastRemoteClick?.targetChanged == false)
        for state in [TaskProgress(phase: "Reading"), TaskProgress(standaloneWindow: true),
                      TaskProgress(desktopPlan: true, readOnlyPlan: true),
                      TaskProgress(workArea: "bottom half", readOnlyPlan: true)] {
            let unrelated = Task<Void, Never> {}
            s.task = unrelated
            s.progress = state
            s.voice.onTranscript("right", true)
            precondition(s.task == unrelated && !unrelated.isCancelled && writes == 0)
            s.invalidate()
        }
        s.voice.onTranscript("left", true)
        precondition(s.task == nil)
        s.onsetFocus = DirectionFocus(expires: .now - .seconds(1), pid: getpid(), target: target)
        s.voice.onTranscript("left", true)
        precondition(s.task == nil)
        s.onsetFocus = DirectionFocus(expires: .now + .seconds(1), pid: getpid(), target: target)
        s.takeover()
        precondition(s.onsetFocus == nil)
        for interrupt in ["stop", "possible", "takeover", "mute", "mode", "typed", "handoff", "typed handoff", "overflow"] {
            s.voice.rapidCommands = true
            s.listeningRequested = true
            final("left")
            let first = s.task!
            for word in ["up", "up", "right"] { final(word) }
            precondition(s.task == first && !first.isCancelled)
            for (command, pace) in [("go faster", Pace.fast), ("slow down", .deliberate), ("normal speed", .balanced)] {
                s.voice.onTranscript(command, true)
                precondition(s.drive.pace == pace && s.task == first && !first.isCancelled)
            }
            var remaining = s.directions!
            for word in ["up", "up", "right"] {
                precondition(remaining.next() == Step("key", word))
            }
            precondition(remaining.next() == nil)
            switch interrupt {
            case "stop": s.voice.onTranscript("stop", true)
            case "possible": s.voice.onPossibleStop()
            case "takeover": s.takeover()
            case "mute": s.voice.onTranscript("mute", true)
            case "mode": s.voice.onTranscript("normal mode", true)
            case "handoff", "typed handoff":
                let request = "Steer for three moves toward the target"
                s.voice.onTranscript(request, false)
                precondition(s.task == first && !first.isCancelled)
                if interrupt == "handoff" { s.voice.onTranscript(request, true) }
                else { s.submit(request) }
                precondition(s.voice.rapidCommands && !s.waiting && !s.allowed && s.requests == 0)
            case "typed": s.submit("down")
            default: final("left")
            }
            precondition(first.isCancelled && s.directions == nil)
            precondition(s.active == (interrupt == "typed"))
            let replacement = s.task
            s.stop("test")
            await first.value
            await replacement?.value
        }
        // One complete list shares a single onset and queue. A later
        // command must fit in full before the first key is sent.
        s.voice.rapidCommands = true
        s.voice.onTranscript("press up and down", true)
        precondition(s.task == nil)
        s.drive.pace = .deliberate
        final("press up, left, right, down")
        precondition(s.task == nil && s.directions == nil)
        s.drive.pace = .balanced
        final("press up, left, right, down")
        let full = s.task!
        var paced = s.directions!
        let expires = paced.deadline
        for key in ["left", "right", "down"] {
            precondition(paced.next() == Step("key", key) && paced.deadline == expires)
        }
        s.stop("test")
        await full.value
        s.voice.rapidCommands = true
        final("press up, left, up")
        let grouped = s.task!
        final("right")
        var remaining = s.directions!
        for key in ["left", "up", "right"] { precondition(remaining.next() == Step("key", key)) }
        precondition(remaining.next() == nil)
        final("press left right")
        precondition(grouped.isCancelled && !s.active && s.directions == nil)
        await grouped.value
        // In normal speech a second instruction still replaces the first.
        s.voice.rapidCommands = false
        s.voice.onTranscript("left", true)
        let first = s.task!
        s.voice.onTranscript("down", true)
        let replacement = s.task!
        precondition(first.isCancelled && first != replacement && s.directions == nil)
        s.stop("test")
        await first.value
        await replacement.value
        precondition(writes == 0 && s.requests == 0)
        print("Adjacent direction finals, seven cancellation paths and ordinary replacement passed")
    }

    fileprivate static func checkActivePace() async throws {
        let s = Session()
        s.voice.rapidCommands = true
        for (start, command, end) in [(Pace.deliberate, "go faster", Pace.fast), (.fast, "slow down", .deliberate),
                                      (.deliberate, "normal speed", .balanced)] {
            s.drive.pace = start
            var seen = [Pace]()
            let change = Task { @MainActor in s.voice.onTranscript(command, true) }
            try await s.drive.waitForPace { pace in
                seen.append(pace)
                return pace.interval
            }
            await change.value
            precondition(seen.first == start && seen.last == end)
        }
        let cancelled = Task { try await s.drive.waitForPace() }
        cancelled.cancel()
        do {
            try await cancelled.value
            preconditionFailure("Cancelled pace wait resumed")
        } catch is CancellationError {}
    }

    fileprivate static func checkVoiceLoss() async {
        let session = Session()
        session.drive.protectedPID = getpid()
        var stops = 0
        session.record = { event, info in
            if event == "stopped", info["source"] as? String == "voice_failure" { stops += 1 }
        }
        for stage in ["worker", "review", "unfinished clause", "idle"] {
            let before = session.generation
            var delivered = false
            let action = Task { if !Task.isCancelled { delivered = true } }
            if stage == "worker" { session.task = action }
            if stage == "review" { session.waiting = true }
            if stage == "unfinished clause" { session.handoff = (nil, "unfinished") }
            session.listeningRequested = true
            session.voice.onStatus("Audio device changed.")
            session.voice.onUnexpectedEnd("Audio device changed.")
            precondition(!session.listeningRequested && !session.pendingAction && !session.waiting)
            precondition((session.generation == before) == (stage == "idle"))
            await action.value
            precondition(delivered == (stage != "worker"))
        }
        let typed = Task { await Task.yield() }
        session.task = typed
        session.muteVoice()
        precondition(session.active && !typed.isCancelled && stops == 3)
        session.invalidate()
        await typed.value
    }

    // Supersede each request on the same actor before any of the tasks can
    // reach the editor, a review, a key lookup or the network.
    fileprivate static func checkDraftSteering() async {
        let s = Session()
        s.drive.protectedPID = getpid()
        let target = KeyboardTarget(window: nil, field: nil, secure: false)
        let original = "Schedule\n• Morning\n• Afternoon"
        let prefix = "Schedule\n• Mor"
        let suffix = "\n• Afternoon"
        let source = Draft(pid: getpid(), original: original, target: target,
                           sentPrefix: prefix, retainedSuffix: suffix, localFormatting: true)
        let revision = "/revise Shorten the first item"
        let format = "Keep the heading and number the bullets."
        var tasks = [Task<Void, Never>]()
        for end in ["stop", "takeover", "sharing", "unrelated", "target"] {
            s.cloud = true
            s.drive.protectedPID = getpid()
            s.draft = source
            s.task = Task {}
            for (i, command) in [revision, "Revise this draft, use shorter words", format, revision].enumerated() {
                let prior = s.task!
                tasks.append(prior)
                s.waiting = true
                s.allowed = true
                s.submit(command, source: i.isMultiple(of: 2) ? "typed" : "voice")
                precondition(prior.isCancelled && s.active && !s.allowed && !s.waiting)
                precondition(s.draft?.original == original && s.draft?.delivered == prefix + suffix
                             && s.draft?.insertion == source.insertion,
                             "Lost the partial draft during consecutive corrections")
            }
            tasks.append(s.task!)
            switch end {
            case "stop": s.submit("stop")
            case "takeover": s.takeover()
            case "sharing": s.cloud = false
            case "unrelated": s.submit("Scroll down")
            default:
                s.drive.protectedPID = 0
                s.submit(revision)
            }
            precondition(s.draft == nil)
            if let next = s.task { tasks.append(next) }
            s.invalidate()
        }
        for task in tasks { await task.value }
        precondition(!s.active && s.requests == 0 && s.draft == nil)
        print("20 typed and spoken correction handoffs and 5 invalidation paths passed")
    }

    // A detached selection check can finish after a newer instruction.
    // The old task must check cancellation before opening its review.
    fileprivate static func checkSupersededReview() async {
        let s = Session()
        s.questions = TaskQuestions { _ in }
        let old = Task { try await s.confirm("Superseded edit") }
        old.cancel()
        s.questions.ask { "Current question" }
        let question = s.questions.pending!
        defer { s.questions.cancel() }
        do {
            try await old.value
            preconditionFailure("Superseded edit entered review")
        } catch is CancellationError {
            precondition(!s.waiting && s.questions.pending == question && !question.isCancelled)
        } catch {
            preconditionFailure("Superseded edit reached the review UI")
        }
    }

    // Hold an answer open over repeated pace changes. Neither the provider
    // nor a worker already stepping through a long write should restart.
    fileprivate static func checkPaceSteering() async throws {
        for text in ["type go faster", "slow down the video", "please don't speed up",
                     "“go faster”", "Go faster, then open Notes", "What does slow down mean?"] {
            precondition(Local.steering(text, active: true) == nil)
        }
        precondition(Local.steering("Please continue", active: false) == nil)

        let s = Session()
        s.drive.protectedPID = getpid()
        var visible: String?
        s.questions = TaskQuestions { visible = $0 }
        var bursts = [Int]()
        let worker = Task {
            var text = String(repeating: "a", count: 10_000)[...]
            while !Task.isCancelled && !text.isEmpty {
                bursts.append(s.drive.pace.takeText(&text).count)
                try? await delay(2)
            }
        }
        s.task = worker
        s.progress = TaskProgress(phase: "Typing")
        let (stream, sink) = AsyncThrowingStream<Router.Update, Error>.makeStream()
        var sent = false
        s.questions.ask({
            s.questions.requested()
            sent = true
            return try await TaskQuestions.readout(stream, at: "Frame", charge: { _ in })
        }, whileValid: {})
        let read = s.questions.pending!
        for _ in 0..<200 where !sent || bursts.isEmpty { try await delay(5) }
        precondition(sent && !bursts.isEmpty)
        s.submit("/status")
        precondition(visible?.contains("Typing") == true)
        s.submit("Make the text red then make it bigger")
        precondition(s.task == worker && !worker.isCancelled && s.questions.pending == read && !read.isCancelled)
        s.submit("Keep going. Do not stop now.")
        s.voice.onTranscript("While you're working, don't stop.", true)
        precondition(s.task == worker && !worker.isCancelled && s.questions.pending == read && !read.isCancelled && s.requests == 0)
        sink.yield(Router.Update(step: Step("say", "Blue")))
        for (request, pace) in [("Friday, slow down.", Pace.deliberate), ("Keep going, go faster!", .fast),
                                ("While you’re working, please slow down.", .deliberate),
                                ("Can you please speed up?", .fast),
                                ("Keep working at normal speed.", .balanced),
                                ("Keep going, but could you please slow down?", .deliberate),
                                ("Will you go faster while you’re working?", .fast),
                                ("Please slow down and keep going.", .deliberate)] {
            let next = bursts.count
            if pace == .fast { s.submit(request) } else { s.voice.onTranscript(request, true) }
            for _ in 0..<200 where bursts.count == next { try await delay(5) }
            precondition(s.task == worker && !worker.isCancelled && bursts.count > next)
            precondition(bursts[next] == pace.burst && s.questions.pending == read && !read.isCancelled)
        }
        s.voice.onTranscript("Please continue.", true)
        sink.yield(Router.Update(step: Step("done")))
        sink.finish()
        for _ in 0..<200 where visible != "Frame • Blue" { try await delay(5) }
        precondition(visible == "Frame • Blue" && s.task == worker)
        s.questions.cancel()
        await read.value

        s.appOptions = 2
        s.submit("Go faster")
        s.voice.onTranscript("Keep working.", true)
        precondition(s.appOptions == 2 && s.appAnswer == nil && !worker.isCancelled)
        s.submit("stop")
        await worker.value
        precondition(worker.isCancelled && !s.active && s.requests == 0)
        print("Pace changes preserved pending screen answer, active write and app choice")
    }

    // A final containing a Stop must not wait behind an earlier clause.
    // Use the parser to consume a real prefix, then hold the action and
    // the screen answer open without posting input or starting a mic.
    fileprivate static func checkSpeechHandoff() async {
        let s = Session()
        s.drive.protectedPID = getpid()
        s.questions = TaskQuestions { _ in }
        precondition(s.voice.workControl("While you work, stop now") == .stop)
        precondition(s.voice.workControl("Keep going and stop listening") == .mute)
        for speech in ["While you work, do not stop.", "Screen question, where is the Stop button?",
                       "Keep working, type “stop”.", "/ask Can you continue? Stop now."] {
            precondition(s.voice.workControl(speech) == nil)
        }
        func begin() {
            s.listeningRequested = true
            let command = s.spoken.accept("Highlight Title then type", final: false, stable: false)
            precondition(command == "Highlight Title")
            s.handoff = (nil, nil)
        }
        for tail in ["Friday, keep working, what changed? Stop now.", "While you work, stop listening.",
                     "Type Friday, keep working, what changed? Stop now."] {
            begin()
            let worker = Task { try? await delay(1000); return }
            s.task = worker
            s.questions.ask { try await delay(1000); return "Earlier answer" }
            let read = s.questions.pending!
            s.voice.onTranscript("Highlight Title then " + tail, true)
            if tail.hasPrefix("Type") {
                precondition(s.handoff?.tail == tail && s.listeningRequested && !worker.isCancelled)
            } else {
                let stop = tail.hasSuffix("Stop now.")
                precondition(s.handoff == nil && !s.listeningRequested)
                precondition(worker.isCancelled == stop && read.isCancelled == stop)
            }
            s.stop("typed")
            await worker.value
            await read.value
        }
        begin()
        let token = s.generation
        s.submit("Friday, keep working, go faster.")
        s.submit("While you work, what changed?")
        s.submit("Please continue.")
        precondition(s.generation == token && !s.active && s.handoff != nil && s.drive.pace == .fast)
        s.submit("Friday, keep going, what has changed? Stop now.")
        precondition(!s.listeningRequested && s.handoff == nil && s.requests == 0)
        print("Spoken handoff preserved pace, literal text and immediate Stop during an early action")
    }

    // Hold a synthetic read across the exact completion boundary. The
    // observer replaces the overlay so no window or screen data is needed.
    fileprivate static func checkFinishingQuestion() async throws {
        let s = Session()
        s.drive.protectedPID = getpid()
        var visible: String?
        s.questions = TaskQuestions { visible = $0 }
        let (gate, release) = AsyncStream<Void>.makeStream()
        var dispatched = false
        s.task = Task {}
        s.progress = TaskProgress(phase: "Typing")
        s.questions.ask({
            dispatched = true
            s.questions.requested()
            for await _ in gate { break }
            return "Observed answer"
        }, whileValid: {})
        let read = s.questions.pending!
        for _ in 0..<200 where !dispatched { try await delay(5) }
        precondition(dispatched)
        s.submit("/status")
        precondition(visible?.contains("Typing") == true)
        s.questions.completedAction()
        s.task = nil
        s.submit("/status")
        s.voice.onTranscript("What's happening?", true)
        precondition(!s.active && s.questions.pending == read && !read.isCancelled && !s.bar.stop.isHidden)
        precondition(visible?.contains("Typing") == false)
        release.finish()
        for _ in 0..<200 where visible != "Observed answer" { try await delay(5) }
        s.voice.onTranscript("While you work, what are you doing?", true)
        precondition(!s.active && s.questions.finishing && visible == "Observed answer")
        s.takeover()
        await read.value
        precondition(read.isCancelled && visible == nil && !s.questions.finishing && s.requests == 0)
        // A question started before the action ended, but the recognizer
        // supplied the complete sentence only after work finished.
        s.task = Task {}
        s.progress = TaskProgress(phase: "Typing")
        s.voice.onTranscript("While you work, what", false)
        let token = s.generation
        s.questions.completedAction()
        s.task = nil
        for line in ["While you work, what changed?", "Keep going. What does “Stop” mean?",
                     "Keep working, is it ready? Do not stop.", "/ask What changed?"] {
            s.voice.onTranscript(line, true)
            s.submit(line)
            precondition(s.generation == token && !s.active && s.requests == 0 && s.questions.pending == nil)
        }
        // A genuine Stop still cancels an answer finishing after the action.
        s.questions.ask { try await delay(1000); return "Old answer" }
        let pending = s.questions.pending!
        s.questions.requested()
        s.questions.completedAction()
        s.voice.onTranscript("Keep going. Is it ready? Stop.", true)
        precondition(pending.isCancelled && !s.questions.finishing && s.requests == 0 && !s.active)
        await pending.value
        print("Typed and spoken progress at action completion, answer retention and takeover passed")
    }

    fileprivate static func checkSteeringQuestionReplacement() async throws {
        let s = Session()
        s.cloud = true
        var presented = [String]()
        s.questions = TaskQuestions { if let text = $0 { presented.append(text) } }
        s.task = Task {}
        s.progress = TaskProgress(phase: "Steering", arrowControl: true)
        let (gate, release) = AsyncStream<Void>.makeStream()
        var checking = false
        s.questions.ask({ "Previous snapshot" }, whileValid: {
            checking = true
            for await _ in gate { break }
        })
        s.questions.requested()
        let previous = s.questions.pending!
        for _ in 0..<200 where !checking { try await delay(5) }
        precondition(checking)
        s.submit("/ask which item is selected?")
        precondition(previous.isCancelled && s.questions.pending != previous && s.requests == 0)
        release.finish()
        await previous.value
        precondition(!presented.contains("Previous snapshot") && s.progress?.arrowQuestion != nil)
        s.stop("test")
        precondition(s.progress == nil && s.questions.pending == nil)
        print("Steering drops a superseded readout before displaying it")
    }

    // A field resign can synchronously deliver Stop, a takeover or a
    // newer instruction. Do not revive the older confirmed submission.
    fileprivate static func checkReentrantConfirmation() {
        for event in ["stop", "takeover", "newer"] {
            for command in ["left", "press cmd+a then type sample", "go faster"] {
                let s = Session()
                s.drive.pace = .balanced
                let original = Task { @MainActor in }
                let newer = Task { @MainActor in }
                defer { newer.cancel(); s.invalidate() }
                s.task = original
                var finishes = 0
                s.bar.onSubmit(command) {
                    finishes += 1
                    switch event {
                    case "stop": s.stop("button")
                    case "takeover": s.takeover()
                    default:
                        s.invalidate()
                        s.task = newer
                    }
                }
                precondition(finishes == 1 && original.isCancelled)
                precondition(s.task == (event == "newer" ? newer : nil) && !newer.isCancelled)
                precondition(s.drive.pace == .balanced && s.requests == 0 && s.history.isEmpty)
            }
        }
    }

    fileprivate static func checkConfirmedStop() {
        let commands: [(String, Bool, TaskQuestion?)] = [
            ("stop", true, .stop), ("Friday, stop now", true, .stop), ("please halt", false, .stop),
            ("Keep going, what changed? Stop.", true, .stop), ("/ask what changed? Stop.", true, .stop),
            ("pause for now", true, .stop), ("pause the video", true, .stop), ("pause the video", false, nil),
            ("stop listening", true, .mute), ("/ask what changed? Stop listening.", true, .mute),
            ("type stop", true, nil), ("go faster", true, nil), ("what are you doing?", true, .status),
            ("keep going, where is the Stop button?", true, .screen("where is the Stop button?"))
        ]
        for (input, working, expected) in commands {
            let shouldStop = expected == .stop
            let work = Task { @MainActor in }
            defer { work.cancel() }
            var cancellations = 0, finishes = 0
            let result = confirmed(input, working: working, stop: {
                precondition(finishes == 0)
                cancellations += 1
                work.cancel()
            }, finishEditing: {
                precondition(work.isCancelled == shouldStop)
                finishes += 1
            })
            precondition(finishes == 1 && cancellations == (shouldStop ? 1 : 0))
            precondition(result == expected, input)
        }
    }

    // Exercise the same dispatch and review gates as live speech. No
    // microphone, model request or approval panel is needed.
    fileprivate static func checkStopDuringDispatch() async throws {
        let s = Session()
        let typing = Task { @MainActor in }
        s.task = typing
        var dismissed = false
        s.submit("stop", finishEditing: {
            precondition(typing.isCancelled && !s.active && !dismissed)
            dismissed = true
        })
        precondition(dismissed)
        s.cloud = true
        var held = false
        s.drive.possibleStop = { held }
        s.allowed = true
        for cancel in [true, false] {
            var reads = 0
            let task = Task {
                let verified = try await s.beforeDispatch {
                    reads += 1
                    if reads == 1 { held = true }
                    return reads
                }
                precondition(verified == 2)
                try s.reserveRequest()
            }
            for _ in 0..<200 where !held { try await delay(5) }
            precondition(held)
            precondition(!s.reviewApproved && (try? s.reserveRequest()) == nil && s.requests == 0)
            if cancel { task.cancel() }
            held = false
            do {
                try await task.value
                precondition(!cancel && s.requests == 1 && s.reviewApproved)
            } catch is CancellationError {
                precondition(cancel && reads == 1 && s.requests == 0)
            }
        }
        // Simulate cancellation as the Stop check clears, both immediately
        // and after the wait. Neither case may begin a fresh target read.
        for pauseFirst in [false, true] {
            let cancelled = Task {
                var reads = 0, polls = 0
                s.drive.possibleStop = {
                    polls += 1
                    if pauseFirst && polls == 1 { return true }
                    withUnsafeCurrentTask { $0?.cancel() }
                    return false
                }
                do {
                    try await s.beforeDispatch { reads += 1 }
                    preconditionFailure("Cancelled target check resumed")
                } catch is CancellationError {
                    precondition(reads == 0 && s.requests == 1)
                }
            }
            try await cancelled.value
        }
        // Repeated interruptions must not create an endless focus-check loop.
        var checks = 0
        s.drive.possibleStop = {
            defer { held = false }
            return held
        }
        do {
            try await s.beforeDispatch {
                checks += 1
                held = true
            }
            preconditionFailure("Ambiguous speech allowed dispatch")
        } catch is Problem {
            precondition(checks == 2 && s.requests == 1)
        }
        print("Stop held review and dispatch, revalidated withdrawn speech and bounded retries")
    }

    // Stop at the request boundary. No provider, key lookup, microphone or posted input.
    fileprivate static func checkUsagePauses() async throws {
        let s = Session()
        s.cloud = true
        var events: [String] = []
        s.record = { event, _ in events.append(event) }
        s.bar.resize(.large)
        s.bar.field.stringValue = "Preserve my draft"
        for _ in 1...59 { try s.reserveRequest() }
        // An additional screen question can reach halfway during an edit.
        s.task = Task {}
        s.listeningRequested = true
        s.speechStart = Task { try? await delay(5000) }
        s.handoff = (nil, "uncommitted tail")
        try s.reserveRequest()
        precondition(s.listeningRequested && s.active && s.speechStart?.isCancelled == false)
        precondition(!s.bar.stop.isHidden && s.usage.checkpoint == .attempts)
        let shown = s.usage
        s.submit("continue")
        s.bar.onContinueUsage(shown)
        precondition((try? s.reserveRequest()) == nil && s.usage == shown)
        await s.task?.value
        s.bar.ready("Speak a command", "MIC ON")
        s.task = nil
        precondition(!s.bar.status.stringValue.contains("Speak a command"))
        precondition(s.speechStart?.isCancelled == true && !s.listeningRequested && s.handoff == nil)
        await s.speechStart?.value
        precondition(events == ["continue", "muted"])
        // Local controls still work. A late receipt can require a separate decision.
        s.submit("go faster")
        precondition(s.drive.pace == .fast && s.usage == shown)
        s.recordReceipt(1.23)
        s.bar.onContinueUsage(shown)
        precondition(s.usage.checkpoint == .charges && (try? s.reserveRequest()) == nil)
        s.waiting = true
        s.bar.onContinueUsage(s.usage)
        precondition(s.usage.checkpoint == .charges && !s.allowed)
        s.waiting = false
        for checkpoint in [ModelUsage.Checkpoint.charges, .attempts] {
            let item = s.bar.options().item(withTitle: checkpoint.title)!
            s.bar.continueUsage(item)
            precondition(s.usage.checkpoint != checkpoint)
        }
        precondition(!s.active && !s.listeningRequested && !s.allowed && s.requests == 60)
        precondition(s.bar.field.stringValue == "Preserve my draft" && !events.contains("accepted"))
        try s.reserveRequest()
        precondition(s.requests == 61)
        // When a charge arrives after work ends, mute a pending voice start immediately.
        let late = Session()
        late.cloud = true
        try late.reserveRequest()
        late.listeningRequested = true
        late.recordReceipt(1.09)
        precondition(!late.listeningRequested && late.usage.checkpoint == .charges)
        late.cloud = false
        late.bar.onContinueUsage(late.usage)
        precondition(late.usage.checkpoint == .charges && (try? late.reserveRequest()) == nil)
        late.cloud = true
        precondition((try? late.reserveRequest()) == nil && !late.active && late.requests == 1)
        print("Halfway dispatch, receipt races, local controls and deferred mute passed")
    }
}

/// No microphone, window enumeration, screen recording or input events.
@main @MainActor struct WorkspaceTests {
    static func main() async throws {
        checkClickEvidence()
        if CommandLine.arguments.contains("--measure-arrow-retention") { measureArrowRetention() }
        precondition(DisplayRequest.parse("Switch to screen three.") == .select(3))
        precondition(DisplayRequest.parse("desktop 1") == .select(1))
        precondition(DisplayRequest.parse("Show windows") == .windows(nil, nil))
        precondition(DisplayRequest.parse("Show windows on monitor two") == .windows(2, nil))
        precondition(DisplayRequest.parse("Switch to Preview on display 2") == .windows(2, "preview"))
        for phrase in ["type screen two", "Open Preview", "Switch to Preview then type display 2",
                       "Say switch to screen 3", "What is on display 2?", "Show me a button on screen 3"] {
            precondition(DisplayRequest.parse(phrase) == nil, phrase)
        }
        let screens = [CGRect(x: 0, y: 0, width: 1440, height: 900),
                       CGRect(x: -1440, y: -900, width: 1440, height: 900),
                       CGRect(x: 0, y: -900, width: 1440, height: 900)]
        for (i, screen) in screens.enumerated() {
            precondition(DisplayRequest.owner(of: screen, in: screens) == i)
        }
        func geometry(_ id: UInt32 = 1, _ frame: CGRect = screens[0], scale: CGFloat = 2,
                      rotation: Double = 0, mirror: UInt32 = 0) -> DisplayGeometry {
            DisplayGeometry(id: id, frame: frame, scale: scale, rotation: rotation, mirror: mirror)
        }
        let attached = [geometry(), geometry(2, screens[1])]
        precondition(attached == [geometry(), geometry(2, screens[1])])
        for change in [geometry(3), geometry(1, screens[2]), geometry(scale: 1),
                       geometry(rotation: 180), geometry(mirror: 2)] {
            precondition(attached != [change, attached[1]])
        }
        precondition(attached != [attached[1], attached[0]] && attached != [geometry()])
        let crossing = CGRect(x: -100, y: -500, width: 200, height: 200)
        precondition(DisplayRequest.owner(of: crossing, in: screens) == nil)
        precondition(DisplayRequest.owner(of: crossing.offsetBy(dx: -10, dy: 0), in: screens) == 1)
        precondition(DisplayRequest.owner(of: crossing.offsetBy(dx: 10, dy: 0), in: screens) == 2)
        precondition(DisplayRequest.owner(of: crossing.offsetBy(dx: 0, dy: -1400), in: screens) == nil)
        NSApplication.shared.setActivationPolicy(.prohibited)
        await checkDraftEdits()
        Session.checkDirectedReceipt()
        Session.checkPlanDocumentContinuity()
        await Session.checkDesktopRedirection()
        Session.checkSteeringScope()
        await Session.checkTrimScope()
        await Session.checkDirectionDelivery()
        try await Session.checkActivePace()
        await Session.checkDraftSteering()
        await Session.checkSupersededReview()
        await Session.checkVoiceLoss()
        try await Session.checkPaceSteering()
        await Session.checkSpeechHandoff()
        try await Session.checkFinishingQuestion()
        try await Session.checkSteeringQuestionReplacement()
        Session.checkConfirmedStop()
        Session.checkReentrantConfirmation()
        try await Session.checkStopDuringDispatch()
        try await Session.checkUsagePauses()
        let session = Session()
        // A pending interruption holds new key-downs. A withdrawal can
        // continue. A canceled task must never resume at the next key.
        var pending = false, transitions = [String]()
        let keys = Drive()
        keys.possibleStop = { pending }
        keys.log = { event, _ in transitions.append(event) }
        try await keys.waitForStopDecision()
        precondition(transitions.isEmpty)
        pending = true
        do {
            try keys.checkInputDispatch()
            preconditionFailure("Pending Stop allowed pointer input")
        } catch is Problem {}
        let held = Task { try await keys.waitForStopDecision() }
        while transitions.isEmpty { await Task.yield() }
        precondition(transitions == ["key_pause"])
        pending = false
        try await held.value
        try keys.checkInputDispatch()
        session.drive.validatePlanCapture = { throw Problem("Screen capture was interrupted.") }
        do {
            try session.drive.checkInputDispatch()
            preconditionFailure("A pending model action passed a capture failure")
        } catch is Problem {}
        session.invalidate()
        try session.drive.checkInputDispatch()
        let cancelledBeforePost = Task { @MainActor in
            withUnsafeCurrentTask { $0?.cancel() }
            try keys.checkInputDispatch()
        }
        do {
            try await cancelledBeforePost.value
            preconditionFailure("Canceled task passed its final dispatch check")
        } catch is CancellationError {}
        precondition(transitions == ["key_pause", "key_resume"])
        pending = true
        let canceled = Task { try await keys.waitForStopDecision() }
        while transitions.count == 2 { await Task.yield() }
        canceled.cancel()
        do {
            try await canceled.value
            preconditionFailure("canceled keyboard resumed")
        } catch is CancellationError {}
        precondition(transitions == ["key_pause", "key_resume", "key_pause"])
        transitions.removeAll()
        let pointer = Task { try await keys.waitForStopDecision(tracking: true) }
        while transitions.isEmpty { await Task.yield() }
        precondition(transitions == ["tracking_pause"])
        pending = false
        try await pointer.value
        precondition(transitions == ["tracking_pause", "tracking_resume"])
        // Inspect the production events before OS delivery. No input leaves this process.
        var delivery = [(CGEventType, CGPoint)]()
        let input = AppInput(pid: 321, source: nil) { event, receiver in
            precondition(receiver == 321)
            precondition(event.getIntegerValueField(.eventSourceUserData) == inputTag)
            let restored = CGEvent(withDataAllocator: nil, data: event.data!)!
            let native = NSEvent(cgEvent: restored)!
            precondition(native.windowNumber == 2147483603)
            delivery.append((event.type, event.location))
        }
        let a = CGPoint(x: 327, y: 431), b = CGPoint(x: 350, y: 422)
        let frame = CGRect(x: 0, y: 0, width: 640, height: 580)
        let virtualID = 2147483603
        for (phase, point) in [(NSEvent.EventType.leftMouseDown, a), (.leftMouseDragged, b), (.leftMouseUp, b)] {
            let e = try WindowPointer.event(phase, at: point, count: 1, frame: frame, id: virtualID, number: 123)
            precondition(NSEvent(cgEvent: e)?.windowNumber == virtualID)
            precondition(e.getIntegerValueField(.mouseEventNumber) == 123)
            input.send(e)
        }
        let right = try WindowPointer.event(.rightMouseDown, at: b, count: 1, frame: frame, id: virtualID, number: 7)
        precondition(right.getIntegerValueField(.mouseEventButtonNumber) == 1)
        for offset in [CGPoint(x: 0.125, y: 0), CGPoint(x: 0, y: -0.125), CGPoint(x: 90, y: 52),
                       CGPoint(x: -1920, y: -1080)] {
            let shifted = frame.offsetBy(dx: offset.x, dy: offset.y)
            let point = CGPoint(x: shifted.midX, y: shifted.midY)
            precondition((try? WindowPointer.event(.leftMouseDown, at: point, count: 1, frame: shifted,
                                                       id: virtualID, number: 1)) == nil)
        }
        precondition(!WindowPointer.aligned(frame, at: CGPoint(x: -327, y: -431)))
        precondition(delivery.map { $0.0 } == [.leftMouseDown, .leftMouseDragged, .leftMouseUp])
        precondition(delivery.map { $0.1 } == [a,b,b])
        // Synthetic scroller geometry. No attributes are read or changed.
        let element = AXUIElementCreateApplication(getpid())
        // Synthetic handles only. No AX attributes are read or changed.
        let other = AXUIElementCreateApplication(Int32(virtualID))
        let oldField = KeyboardTarget(window: element, field: element, secure: false)
        let newField = KeyboardTarget(window: element, field: other, secure: false)
        let otherWindow = KeyboardTarget(window: other, field: other, secure: false)
        let protectedField = KeyboardTarget(window: element, field: other, secure: true)
        let noField = KeyboardTarget(window: element, field: nil, secure: false)
        precondition(noField.sameUnresolvedWindow(as: newField))
        precondition(noField.sameUnresolvedWindow(as: noField))
        precondition(!noField.permits(newField))
        precondition(!noField.sameUnresolvedWindow(as: protectedField))
        precondition(!noField.sameUnresolvedWindow(as: otherWindow))
        precondition(!newField.sameUnresolvedWindow(as: oldField))
        precondition(!newField.sameUnresolvedWindow(as: noField))
        precondition(!noField.sameUnresolvedWindow(as: KeyboardTarget(window: nil, field: other, secure: false)))
        precondition(!AX.Editor(keyboard: noField, role: "", label: "", named: nil).permits("v"))
        precondition(!AX.Editor(keyboard: protectedField, role: kAXTextFieldRole, label: "", named: nil).permits("v"))
        for role in [kAXButtonRole, kAXCheckBoxRole, kAXStaticTextRole, kAXSliderRole, "AXWebArea"] {
            precondition(!AX.Editor(keyboard: newField, role: role, label: "", named: nil).permits("v"))
        }
        let custom = AX.Editor(keyboard: newField, role: "AXWebArea", label: "", named: nil, writableSelection: true)
        precondition(custom.permits("Café ☕") && !custom.permits("a\nb"))
        precondition(!custom.matches(AX.Editor(keyboard: newField, role: "AXWebArea", label: "", named: nil)))
        // Uniqueness and exact geometry govern focus, even in shifted windows.
        for shift in [CGPoint.zero, CGPoint(x: -850, y: 0), CGPoint(x: 71, y: 98)] {
            let container = frame.offsetBy(dx: shift.x, dy: shift.y)
            let field = container.insetBy(dx: 30, dy: 220)
            let spot = CGPoint(x: field.midX, y: field.midY)
            func hit(_ label: String, _ bounds: CGRect?) -> AX.PointerTarget {
                AX.PointerTarget(element: other, window: element, bounds: field, windowBounds: bounds, label: label,
                                 role: kAXTextFieldRole)
            }
            let focusTarget = Target(name: "Subject", rect: field, isEditor: true, isControl: true)
            let focusHit = hit(focusTarget.name, container)
            precondition(focusHit.canFocusNamedEditor(focusTarget, named: "subject", at: spot) == (container.origin != .zero))
            var secureHit = focusHit
            secureHit.subrole = kAXSecureTextFieldSubrole
            precondition(!secureHit.canFocusNamedEditor(focusTarget, named: "Subject", at: spot))
            precondition(!focusHit.canFocusNamedEditor(focusTarget, named: "Summary", at: spot))
            precondition(!focusHit.canFocusNamedEditor(focusTarget, named: "Subject", at: container.origin))
            for candidate in [Target(name: "Subject", rect: field),
                              Target(name: "Subject", rect: field, isEditor: true),
                              Target(name: "Subject", rect: field, isControl: true),
                              Target(name: "Subject", rect: field.insetBy(dx: 1, dy: 1), isEditor: true, isControl: true)] {
                precondition(!focusHit.canFocusNamedEditor(candidate, named: "Subject", at: spot))
            }
            for role in [kAXRowRole, "AXTab"] {
                let item = AX.PointerTarget(element: other, window: element, bounds: field, windowBounds: container,
                                            label: "Overview", role: role)
                let label = Target(name: "Overview", rect: field, selectableRole: role)
                let moved = Target(name: "Overview", rect: field.offsetBy(dx: 1, dy: 0), selectableRole: role)
                let ocr = Target(name: "Overview", rect: field)
                let stale = Target(name: "Summary", rect: field, selectableRole: role)
                let swapped = Target(name: "Overview", rect: field, selectableRole: kAXGroupRole)
                precondition(item.acceptsSelection([], after: false) && !item.acceptsSelection([], after: true))
                precondition(item.acceptsSelection([element], after: false) && !item.acceptsSelection([element], after: true))
                precondition(!item.acceptsSelection([other], after: false) && item.acceptsSelection([other], after: true))
                for after in [false, true] { precondition(!item.acceptsSelection([other, element], after: after)) }
                precondition(item.identifiesItem(label, in: [label], at: spot) == (shift != .zero))
                precondition(!item.identifiesItem(ocr, in: [label], at: spot))
                precondition(!item.identifiesItem(label, in: [ocr], at: spot))
                precondition(!item.identifiesItem(label, in: [label, ocr], at: spot))
                precondition(!item.identifiesItem(label, in: [moved], at: spot))
                precondition(!item.identifiesItem(moved, in: [label], at: spot))
                precondition(!item.identifiesItem(label, in: [stale], at: spot))
                precondition(!item.identifiesItem(stale, in: [label], at: spot))
                precondition(!item.identifiesItem(label, in: [swapped], at: spot))
                precondition(!item.identifiesItem(swapped, in: [label], at: spot))
                precondition(!item.identifiesItem(label, in: [label], at: container.origin))
                let ancestor = AX.PointerTarget(element: element, window: element, bounds: field, windowBounds: container,
                                                label: "Overview", role: role)
                precondition(!item.matches(ancestor) && !ancestor.identifiesItem(label, in: [label], at: spot))
            }
            let named = hit("Subject", container)
            let title = Target(name: "Subject", rect: field, isEditor: true)
            let moved = Target(name: "Subject", rect: field.offsetBy(dx: 1, dy: 0), isEditor: true)
            let otherTitle = Target(name: "First field", rect: field)
            precondition(named.identifiesField(in: [title], at: spot))
            let button = AX.PointerTarget(element: other, window: element, bounds: field, windowBounds: container,
                                          label: "Subject", role: kAXButtonRole)
            precondition(!button.identifiesField(in: [title], at: spot))
            precondition(named.named(" SuBJeCt ") && !named.named("Subject-"))
            precondition(!named.identifiesField(in: [Target(name: "Subject", rect: field, titledButton: true)], at: spot))
            // A named button may hit-test its own static title. Pin both AX identities.
            do {
                let child = AXUIElementCreateApplication(Int32(virtualID - 1))
                let replacement = AXUIElementCreateApplication(Int32(virtualID - 2))
                let box = field.insetBy(dx: 80, dy: 40)
                let text = AX.PointerTarget(element: child, window: element, bounds: box, windowBounds: container,
                                            label: "Subject", role: kAXStaticTextRole)
                var parent = button
                parent.title = .init(element: child, bounds: box, label: text.label)
                precondition(text.isTitle(of: parent, named: " sUBject ", at: spot))
                precondition(!text.isTitle(of: parent, named: "Subject!", at: spot))
                precondition(!text.isTitle(of: parent, named: "Subject", at: field.origin))
                precondition(!named.isTitle(of: parent, named: "Subject", at: spot))
                var unsafe = parent
                unsafe.subrole = kAXCloseButtonSubrole
                precondition(!text.isTitle(of: unsafe, named: "Subject", at: spot))
                let rebound = AX.PointerTarget(element: replacement, window: element, bounds: field,
                                               windowBounds: container, label: "Subject", role: kAXButtonRole,
                                               title: parent.title)
                precondition(!parent.matches(rebound) && !parent.matches(button) && parent.matches(parent))
                for (window, rect) in [(replacement, box), (element, box.offsetBy(dx: 81, dy: 0))] {
                    let wrong = AX.PointerTarget(element: child, window: window, bounds: rect, windowBounds: container,
                                                 label: text.label, role: kAXStaticTextRole)
                    precondition(!wrong.isTitle(of: parent, named: "Subject", at: spot))
                }
                for (identity, rect, label) in [(replacement, box, text.label), (child, box.offsetBy(dx: 1, dy: 0), text.label),
                                                (child, box, "SUBJECT"), (child, box, "Subject!")] {
                    var stale = parent
                    stale.title = .init(element: identity, bounds: rect, label: label)
                    precondition(!parent.matches(stale))
                }
                let row = Target(name: "Subject", rect: field, titledButton: true)
                var verified = row
                verified.isControl = true
                let caption = Target(name: "Subject", rect: box, isStaticText: true)
                precondition(parent.uniquelyRepresents(verified, among: [row]))
                precondition(parent.uniquelyRepresents(verified, among: [row, caption]))
                precondition(!parent.uniquelyRepresents(row, among: [row, caption]))
                precondition(!button.uniquelyRepresents(verified, among: [row]))
                for rows in [[caption], [row, row], [row, caption, caption], [row, title],
                             [row, Target(name: "Subject", rect: box)],
                             [row, Target(name: "Subject", rect: box.offsetBy(dx: 1, dy: 0), isStaticText: true)],
                             [row, Target(name: "Subject!", rect: box, isStaticText: true)],
                             [row, Target(name: "SUBJECT", rect: field, titledButton: true)]] {
                    precondition(!parent.uniquelyRepresents(verified, among: rows))
                }
            }
            let entry = AX.Editor(keyboard: newField, role: kAXTextFieldRole, label: "Subject", named: named)
            // Remote HIT selects the same semantic route as a local compound edit.
            // A coordinate click must not acquire a named typing destination.
            let window = Session.ObservedWindow(element: element, bounds: container, keyboard: oldField)
            let doc = KeyboardTarget.Document(.success, "file:///private/tmp/first.txt" as CFString)
            let otherDoc = KeyboardTarget.Document(.success, "file:///private/tmp/second.txt" as CFString)
            let start = Session.ObservedWindow(element: element, bounds: container,
                keyboard: KeyboardTarget(window: element, field: element, secure: false, document: doc))
            let next = Session.ObservedWindow(element: element, bounds: container,
                keyboard: KeyboardTarget(window: element, field: other, secure: false, document: doc))
            precondition(start.permitsFocusChange(to: next))
            precondition(!start.permitsFocusChange(to: start) && !window.permitsFocusChange(to: next))
            precondition(!start.permitsFocusChange(to: Session.ObservedWindow(element: element, bounds: container,
                keyboard: KeyboardTarget(window: element, field: other, secure: false, document: otherDoc))))
            precondition(!start.permitsFocusChange(to: Session.ObservedWindow(element: other, bounds: container,
                keyboard: KeyboardTarget(window: other, field: other, secure: false, document: doc))))
            precondition(!start.permitsFocusChange(to: Session.ObservedWindow(element: element, bounds: container,
                keyboard: KeyboardTarget(window: element, field: other, secure: true, document: doc))))
            let action = try Step.parse("HIT Subject")
            let planned = try window.proposedEditor(action, at: named)
            precondition(planned?.matches(entry) == true)
            precondition(planned?.keyboard.permits(oldField) == false)
            precondition(planned?.keyboard.permits(otherWindow) == false)
            precondition(planned?.keyboard.permits(protectedField) == false)
            let switched = KeyboardTarget(window: element, field: other, secure: false, document: .unsupported)
            precondition(planned?.keyboard.permits(switched) == false)
            precondition((try? window.proposedEditor(Step("click"), at: named)) == nil)
            precondition((try? window.proposedEditor(action, at: hit("Recipient", container))) == nil)
            precondition((try? window.proposedEditor(action, at: hit("Subject", nil))) == nil)
            var protected = named
            protected.subrole = kAXSecureTextFieldSubrole
            precondition((try? window.proposedEditor(action, at: protected)) == nil)
            var search = entry
            search.subrole = "AXSearchField"
            precondition(!entry.matches(search) && search.matches(search))
            var secure = search
            secure.subrole = kAXSecureTextFieldSubrole
            precondition(!search.matches(secure) && !secure.permits("plain text"))
            var movedRole = named
            movedRole.subrole = "AXSearchField"
            precondition(!named.matches(movedRole))
            precondition(entry.matches(entry) && entry.permits("Café ☕"))
            let changed = AX.Editor(keyboard: newField, role: kAXTextFieldRole, label: "Recipient",
                                    named: hit("Recipient", container))
            let shifted = AX.Editor(keyboard: newField, role: kAXTextFieldRole, label: "Subject",
                                    named: hit("Subject", container.offsetBy(dx: 1, dy: 0)))
            let area = AX.Editor(keyboard: newField, role: kAXTextAreaRole, label: "Subject", named: nil)
            precondition(!entry.matches(changed) && !entry.matches(shifted) && !entry.matches(area))
            for separator in ["\n", "\t", "\r", "\r\n", "\u{85}", "\u{2028}", "\u{2029}"] {
                let payload = "first" + separator + "next"
                precondition(!entry.permits(payload) && area.permits(payload))
            }
            precondition(!named.identifiesField(in: [], at: spot))
            precondition(!named.identifiesField(in: [title, moved], at: spot))
            precondition(!named.identifiesField(in: [moved], at: spot))
            precondition(!named.identifiesField(in: [otherTitle], at: spot))
            precondition(!named.identifiesField(in: [title], at: container.origin))
            precondition(!hit("", container).identifiesField(in: [Target(name: "", rect: field)], at: spot))
            precondition(!hit("Subject", nil).identifiesField(in: [title], at: spot))
            precondition(!hit("Subject", field.insetBy(dx: 1, dy: 1)).identifiesField(in: [title], at: spot))
        }
        var binding = Session.ControlFocus(focus: oldField)
        precondition(binding.receiver == nil && binding.permits(oldField))
        precondition(!binding.permits(newField))
        binding.clicked = newField
        precondition(binding.receiver == nil && binding.permits(newField))
        binding.focus = newField
        precondition(binding.receiver?.permits(newField) == true && !binding.permits(oldField))
        precondition(!binding.permits(otherWindow) && !binding.permits(protectedField))
        binding.clicked = otherWindow
        precondition(binding.receiver == nil && !binding.permits(otherWindow))
        binding.focus = protectedField
        precondition(binding.receiver == nil)
        let viewport = CGRect(x: -545, y: -600, width: 330, height: 200)
        let content = CGRect(x: -545, y: -900, width: 330, height: 1200)
        let pane = AX.ScrollPane(window: element, hit: element, area: element, bar: element, content: element,
                                viewport: viewport, document: content, low: 2, high: 12, current: 5)
        precondition(pane.matchesReceiver(oldField, current: oldField))
        precondition(!pane.matchesReceiver(oldField, current: otherWindow))
        precondition(!pane.matchesReceiver(otherWindow, current: otherWindow))
        precondition(!pane.matchesReceiver(oldField, current: newField))
        precondition(!pane.matchesReceiver(oldField, current: protectedField))
        precondition(pane.destination(for: 0) == 5 && pane.destination(for: 100) == 4)
        precondition(pane.destination(for: -100) == 6 && pane.destination(for: -800) == 12)
        precondition(pane.destination(for: 500) == 2)
        let scrolled = content.offsetBy(dx: 0, dy: -100)
        precondition(pane.confirms(target: 6, value: 6, viewport: viewport, document: scrolled))
        precondition(!pane.confirms(target: 6, value: 6, viewport: viewport, document: content))
        precondition(!pane.confirms(target: 6, value: 5, viewport: viewport, document: scrolled))
        precondition(!pane.confirms(target: 6, value: 4, viewport: viewport, document: scrolled))
        precondition(!pane.confirms(target: 6, value: 6, viewport: viewport.offsetBy(dx: 0, dy: -100), document: scrolled))
        precondition(!pane.confirms(target: 6, value: 6, viewport: viewport, document: scrolled.offsetBy(dx: 4, dy: 0)))
        let onePoint = pane.destination(for: -1)
        precondition(!pane.confirms(target: onePoint, value: onePoint, viewport: viewport, document: content))
        precondition(!pane.confirms(target: onePoint, value: onePoint, viewport: viewport,
                                    document: content.offsetBy(dx: 0, dy: 1)))
        precondition(pane.confirms(target: onePoint, value: onePoint, viewport: viewport,
                                   document: content.offsetBy(dx: 0, dy: -1)))
        let original = session.selectedScreen
        session.submit("Display 2", source: "partial")
        precondition(!session.active)
        session.submit("Display 999")
        await session.task?.value
        precondition(session.selectedScreen == original && session.history.isEmpty && session.requests == 0)
        precondition(session.bar.rim.phase == .idle)
        session.submit("Display 1")
        await session.task?.value
        precondition(session.bar.rim.phase == .done && session.bar.stop.isHidden)
        session.submit("Display 999")
        await session.task?.value
        precondition(session.bar.rim.phase == .idle && session.bar.status.stringValue == "Paused")
        session.submit("Test", direct: [Step("wait", "", [2000])])
        let job = session.task
        precondition(!session.bar.stop.isHidden && session.bar.rim.phase == .working)
        // A repeated display notification used to end a task, mute voice and discard context.
        let revision = session.generation
        session.listeningRequested = true
        session.displaysChanged()
        session.displaysChanged()
        precondition(session.active && session.listeningRequested && session.generation == revision)
        session.bar.onStop()
        await job?.value
        precondition(session.bar.rim.phase == .stopped && !session.active && session.bar.stop.isHidden)
        session.drive.protectedPID = getpid()
        // An outside event during review invalidates a possible approval
        // even when no speech continuation or drawing is pending.
        for outside in ["mouse", "keyboard", "scroll"] {
            session.submit("Test", direct: [Step("wait", "", [1000])])
            let proposal = session.task
            session.waiting = true
            session.allowed = true
            let revision = session.generation
            session.takeover(outside)
            precondition(!session.active && !session.allowed && !session.waiting)
            precondition(session.generation != revision && proposal?.isCancelled == true)
            await proposal?.value
        }
        // A partial phrase, speech tail and normal planner must not enter drawing.
        let command = "/stroke 100 200 800 700"
        let dispatch = session.drive.lastDispatch
        session.submit(command, source: "partial")
        precondition(!session.active && !session.waiting)
        session.submit(command, source: "voice", following: Session.ControlFocus(focus: oldField))
        precondition(!session.active && !session.waiting)
        for remote in [false, true] {
            do {
                try await session.execute(try Step.parse("stroke 100 200 800 700"), goal: command, remote: remote)
                preconditionFailure("The general plan executed a stroke.")
            } catch let error as Problem {
                precondition(error.localizedDescription.contains("review the strokes"))
            }
        }
        precondition(session.drive.lastDispatch == dispatch && session.requests == 0)
        session.submit("Choose window")
        await session.task?.value
        precondition(!session.bar.appPicker.isVisible && !session.active && session.requests == 0)
        session.bar.working(false, finishingQuestion: true)
        precondition(!session.bar.stop.isHidden)
        session.bar.working(false)
        precondition(session.bar.stop.isHidden)
        session.listeningRequested = true
        precondition(!session.bar.stop.isHidden)
        session.bar.onStop()
        precondition(session.bar.stop.isHidden && !session.listeningRequested && !session.active)
        // The protected self PID cannot receive desktop input. A failure
        // before or after the final callback must never dispatch the tail.
        var accepted = [String]()
        session.record = { event, row in
            if event == "accepted" { accepted.append(row["source"] as! String) }
        }
        for timing in ["before", "after", "takeover", "review", "feedback", "stop"] {
            accepted.removeAll()
            let first = session.spoken.accept("Click Ribbon then type", final: false, stable: false)!
            session.submit(first, source: "partial")
            let original = session.task
            if timing == "after" { await original?.value }
            if timing == "review" { session.waiting = true }
            if timing == "feedback" {
                // No running worker, but a final result could still arrive.
                original?.cancel()
                session.task = nil
                let revision = session.generation
                session.submit("You are clicking the wrong button")
                precondition(session.generation != revision)
            }
            if timing == "takeover" || timing == "review" {
                session.takeover()
                precondition(!session.active && !session.waiting)
            }
            session.hear("Click Ribbon then " + (timing == "stop" ? "stop" : "type autumn"), true)
            if timing == "stop" { precondition(!session.active) }
            await original?.value
            precondition(accepted == ["partial"] && !session.active && session.requests == 0, timing)
        }
        // Voice may discard the old final entirely. Its first verified
        // post-takeover callback is fresh even if the words are identical.
        for next in ["Scroll down", "Click Ribbon then type autumn"] {
            accepted.removeAll()
            let first = session.spoken.accept("Click Ribbon then type", final: false, stable: false)!
            session.submit(first, source: "partial")
            let original = session.task
            session.takeover()
            session.voice.onTranscript(next, true)
            let fresh = session.task
            session.stop("test")
            await original?.value
            await fresh?.value
            precondition(accepted == ["partial", "voice"] && !session.active && session.requests == 0)
        }
        print("Display routing, monitor boundaries, protected scope, speech handoff and Stop passed")
    }
}
