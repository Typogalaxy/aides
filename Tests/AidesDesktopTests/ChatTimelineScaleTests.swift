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
