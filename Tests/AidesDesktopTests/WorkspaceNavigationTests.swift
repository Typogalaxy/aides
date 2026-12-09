import AidesCore
import Testing
@testable import AidesDesktop

@Test func areasKeepTheirOwnChatAndSettingsTabs() {
    let first = Area(name: "First", icon: .folder, sortOrder: 0)
    let second = Area(name: "Second", icon: .star, sortOrder: 1)
    let homeChat = Chat(title: "Home", role: .task)
    let areaChat = Chat(title: "First chat", role: .task, areaID: first.id)
    var navigation = WorkspaceNavigation()

    navigation.select(.chat(homeChat.id))
    navigation.navigate(to: .area(first.id))
    #expect(navigation.selection == .dashboard)
    navigation.select(.chat(areaChat.id))
    navigation.select(.areaSettings)

    navigation.navigate(to: .area(second.id))
    #expect(navigation.tabs == [.dashboard])
    #expect(navigation.selection == .dashboard)
    navigation.navigate(to: .home)
    #expect(navigation.tabs == [.chat(homeChat.id)])
    #expect(navigation.selection == .chat(homeChat.id))
    navigation.navigate(to: .area(first.id))
    #expect(navigation.tabs == [.dashboard, .chat(areaChat.id), .areaSettings])
    #expect(navigation.selection == .dashboard)
}

@Test func reconciliationClosesOutOfScopeTabsAfterMembershipChanges() {
    let first = Area(name: "First", icon: .folder, sortOrder: 0)
    let second = Area(name: "Second", icon: .star, sortOrder: 1)
    var project = Project(name: "Existing project", areaID: first.id)
    var chat = Chat(title: "Project chat", role: .task, projectID: project.id, areaID: first.id)
    var navigation = WorkspaceNavigation()
    navigation.navigate(to: .area(first.id))
    navigation.select(.chat(chat.id))

    project.areaID = second.id
    chat.areaID = second.id
    navigation.reconcile(areas: [first, second], projects: [project], chats: [chat])
    #expect(navigation.tabs == [.dashboard])
    #expect(navigation.selection == .dashboard)
    #expect(!WorkspaceLocation.home.contains(chat, projectIDs: [project.id]))
    #expect(WorkspaceLocation.area(second.id).contains(chat, projectIDs: [project.id]))

    chat.areaID = nil
    #expect(!WorkspaceLocation.home.contains(chat, projectIDs: [project.id]))
    #expect(WorkspaceLocation.home.contains(chat, projectIDs: []))
}
