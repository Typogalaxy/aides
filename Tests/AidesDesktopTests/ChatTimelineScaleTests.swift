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
    #expect(scale.drawingStride > 1)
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
