import AidesCore
import Foundation
import Testing
@testable import AidesDesktop

@Test func chatSearchShowsAllScopedChatsAndMatchesTitlesAndMessages() {
    let areaID = UUID()
    let project = Project(name: "Project", areaID: areaID)
    let otherArea = Chat(title: "Release notes", role: .task, areaID: UUID())
    let home = Chat(title: "Personal notes", role: .task)
    let titled = Chat(title: "Release notes", role: .task, areaID: areaID)
    var archived = Chat(title: "History", role: .task, projectID: project.id, areaID: areaID)
    archived.archivedAt = .now
    archived.messages = [Message("Draft release checklist", role: .user)]

    let scoped = [home, otherArea, titled, archived].filter {
        WorkspaceLocation.area(areaID).contains($0, projectIDs: [project.id])
    }
    #expect(matchingChats(scoped, query: " ").map(\.id) == [archived.id, titled.id])
    #expect(matchingChats(scoped, query: " RELEASE ").map(\.id) == [archived.id, titled.id])
    #expect(matchingChats(scoped, query: "checklist").map(\.id) == [archived.id])
    #expect(matchingChats(scoped, query: "personal").isEmpty)
}
