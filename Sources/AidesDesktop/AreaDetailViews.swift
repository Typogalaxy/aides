import AidesCore
import SwiftUI

struct AreaDashboard: View {
    var body: some View {
        Text(L10n.text("There is no widgets here yet"))
            .desktopUIFont(.title2, weight: .bold)
            .multilineTextAlignment(.center)
            .padding(24)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .accessibilityIdentifier("area-dashboard")
    }
}

struct AreaSettingsView: View {
    let workspace: Workspace
    let area: Area

    @ViewState private var form: Fields

    init(workspace: Workspace, area: Area) {
        self.workspace = workspace
        self.area = area
        _form = ViewState(initialValue: Fields(area))
    }

    var body: some View {
        Form {
            Section(L10n.text("General")) {
                AreaDetailsFields(name: $form.name, icon: $form.icon)
                HStack {
                    Spacer()
                    Button(L10n.text("Save")) {
                        Task {
                            if let updated = await workspace.updateArea(id: area.id, name: form.name.trimmed, icon: form.icon) {
                                form = Fields(updated)
                            }
                        }
                    }
                    .buttonStyle(.desktopFlatProminent)
                    .keyboardShortcut(.defaultAction)
                    .disabled(form.name.trimmed.isEmpty || form.name.trimmed.count > 80
                              || form == Fields(area) || workspace.isWorking || !workspace.isConnected)
                }
            }

            Section(L10n.text("Components")) {
                Label(L10n.text("Connectors"), systemImage: "point.3.connected.trianglepath.dotted")
                Label(L10n.text("Skills"), systemImage: "sparkles")
                Label(L10n.text("Views"), systemImage: "rectangle.on.rectangle")
                Text(L10n.text("No components added"))
                    .desktopUIFont(.callout)
                    .foregroundStyle(.secondary)
                Button(L10n.text("Add Components")) {}
                    .disabled(true)
            }
        }
        .formStyle(.grouped)
        .onChange(of: Fields(area)) { previous, updated in
            if form == previous { form = updated }
        }
        .accessibilityIdentifier("area-settings")
    }

    private struct Fields: Equatable {
        var name: String
        var icon: AreaIcon

        init(_ area: Area) {
            name = area.name
            icon = area.icon
        }
    }
}

#if DEBUG
#Preview("Area dashboard") {
    WorkspaceCanvas(location: .area(CanvasExamples.area.id))
}

#Preview("Area settings") {
    WorkspaceCanvas(location: .area(CanvasExamples.area.id), page: .areaSettings)
}
#endif
