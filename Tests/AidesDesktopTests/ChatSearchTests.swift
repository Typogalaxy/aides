import AidesCore
import Foundation
import Testing
@testable import AidesDesktop

@Test func chatSearchOnlyMatchesTitlesOfActiveScopedChats() {
    let areaID = UUID()
    let project = Project(name: "Project", areaID: areaID)
    let otherArea = Chat(title: "Release notes", role: .task, areaID: UUID())
    let home = Chat(title: "Personal notes", role: .task)
    var titled = Chat(title: "Release notes", role: .task, projectID: project.id, areaID: areaID)
    titled.messages = [Message("Draft checklist", role: .user)]
    var archived = Chat(title: "Release history", role: .task, areaID: areaID)
    archived.archivedAt = .now

    let scoped = [home, otherArea, titled, archived].filter {
        WorkspaceLocation.area(areaID).contains($0, projectIDs: [project.id])
    }
    #expect(matchingChats(scoped, query: " ").map(\.id) == [titled.id])
    #expect(matchingChats(scoped, query: " RELEASE ").map(\.id) == [titled.id])
    #expect(matchingChats(scoped, query: "history").isEmpty)
    #expect(matchingChats(scoped, query: "checklist").isEmpty)
    #expect(matchingChats(scoped, query: "personal").isEmpty)
}
