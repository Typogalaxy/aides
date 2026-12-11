import AidesCore
import Testing
@testable import AidesDesktop

@Test func timelinePositionsAreInvertibleAndClampToTheChat() {
    let scale = ChatTimelineScale(count: 14, height: 170)
    for index in 0..<14 {
        #expect(scale.nearest(to: scale.position(of: index)) == index)
    }
    #expect(scale.nearest(to: -1_000) == 0)
    #expect(scale.nearest(to: 1_000) == 13)
    #expect(!scale.contains(-1_000))
}

@Test func denseTimelinesThinTheDrawingWithoutDroppingJumpTargets() {
    let scale = ChatTimelineScale(count: 1_000, height: 190)
    #expect(scale.tickCount < scale.count)
    #expect(scale.position(ofTick: 1) - scale.position(ofTick: 0) >= 8)
    let ticksFromReadingRange = Set((552...576).map { scale.tick(for: $0) })
    #expect(ticksFromReadingRange.count < 25)
    #expect(ticksFromReadingRange.contains(scale.tick(for: 576)))
    #expect(scale.nearest(to: scale.position(of: 576)) == 576)
}

@Test func timelineScrubProgressIsContinuousBetweenMarkersAndClamped() {
    let scale = ChatTimelineScale(count: 3, height: 100)
    let start = scale.position(of: 0)
    let middle = scale.position(of: 1)
    let end = scale.position(of: 2)

    #expect(scale.fraction(at: start - 20) == 0)
    #expect(scale.fraction(at: (start + middle) / 2) == 0.25)
    #expect(scale.fraction(at: middle) == 0.5)
    #expect(scale.fraction(at: end + 20) == 1)
}

@Test func timelineMarksOnlyUserMessagesAndHighlightsTheTurnBeingRead() {
    let intro = Message("App notice", role: .system)
    let first = Message("First question", role: .user)
    let firstAnswer = Message("First answer", role: .assistant)
    let second = Message("Follow-up question", role: .user)
    let secondAnswer = Message("Follow-up answer", role: .assistant)
    let turns = ChatTimelineTurns([intro, first, firstAnswer, second, secondAnswer])

    #expect(turns.userMessages.map(\.id) == [first.id, second.id])
    #expect(turns.visibleUserIDs(for: [intro.id]).isEmpty)
    #expect(turns.visibleUserIDs(for: [firstAnswer.id]) == [first.id])
    #expect(turns.visibleUserIDs(for: [firstAnswer.id, secondAnswer.id]) == [first.id, second.id])
}
