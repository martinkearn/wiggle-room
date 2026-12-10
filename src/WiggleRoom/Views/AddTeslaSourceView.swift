//
//  AddTeslaSourceView.swift
//  WiggleRoom
//

import SwiftUI
import SwiftData

/// Add Source → Tesla, and the editor for one that already exists.
///
/// The owner pastes a MyTeslaMate API token, issued on myteslamate.com after
/// they sign in with Tesla there. The token is checked by listing the
/// account's cars before anything is saved, and must reach at least one,
/// since a Tesla source with no car can't back a tracker. In edit mode the
/// same Save renames the source and, if the token changed, validates and
/// replaces it in place so trackers keep pointing at the same record.
///
/// **Observes nothing from SwiftData in `body`**, for the same reason as
/// `AddSourceView`: it is pushed from `ConnectedSourcesView`'s live `@Query`.
/// Fields are seeded in `init`, tracker names are read once in `.task`, and
/// store reads happen only inside `save()`. See
/// `docs/swiftdata-update-loops.md`.
struct AddTeslaSourceView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss

    /// Read in `init`, `.task` and `save()`, never in `body`.
    var existingSource: ConnectedSource?

    @State private var displayName: String
    @State private var token: String
    @State private var isSaving = false
    @State private var errorMessage: String?
    @State private var trackerNames: [String] = []

    private let isEditing: Bool
    private let isConnected: Bool
    private let storedToken: String

    /// The step-by-step guide to getting a token. Kept in the repository so
    /// it can change without an app release.
    static let setupGuideURL = URL(string: "https://github.com/martinkearn/wiggle-room/blob/main/docs/tesla-setup.md")!

    init(existingSource: ConnectedSource? = nil) {
        self.existingSource = existingSource
        self.isEditing = existingSource != nil
        self.storedToken = existingSource?.credentialToken ?? ""
        self.isConnected = !storedToken.isEmpty
        _displayName = State(initialValue: existingSource?.displayName ?? "My Tesla")
        _token = State(initialValue: existingSource?.credentialToken ?? "")
    }

    var body: some View {
        Form {
            Section {
                TextField("Name", text: $displayName)
                if isEditing {
                    Label(
                        isConnected ? "Connected" : "Not Connected",
                        systemImage: isConnected ? "checkmark.circle.fill" : "exclamationmark.circle"
                    )
                    .font(.wiggleText(.subheadline, weight: .medium))
                    .foregroundStyle(isConnected ? WiggleRoomColors.good : WiggleRoomColors.warning)
                }
                TextField("Paste a MyTeslaMate API token", text: $token, axis: .vertical)
                    .font(.system(.body, design: .monospaced))
                    .lineLimit(2...6)
                    #if !os(macOS)
                    .textInputAutocapitalization(.never)
                    #endif
                    .autocorrectionDisabled()
            } header: {
                Text("Details")
                    .font(WiggleRoomFont.headline(15, weight: 650))
            } footer: {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Sign in with Tesla at myteslamate.com, add pay-as-you-go API credits, and copy your API token. Each mileage check costs a fraction of a penny and never wakes the car.")
                    Link("How to get a token", destination: Self.setupGuideURL)
                }
            }

            if let errorMessage {
                Section {
                    Text(errorMessage)
                        .foregroundStyle(WiggleRoomColors.error)
                }
            }

            if !trackerNames.isEmpty {
                Section {
                    ForEach(Array(trackerNames.enumerated()), id: \.offset) { _, name in
                        Text(name)
                    }
                } header: {
                    Text("Trackers Using This Source")
                        .font(WiggleRoomFont.headline(15, weight: 650))
                }
            }
        }
        .task {
            trackerNames = (existingSource?.trackers ?? [])
                .map(\.name)
                .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        }
        .formStyle(.grouped)
        .navigationTitle(isEditing ? "Tesla" : "Add Tesla")
        .inlineNavigationBarIfAvailable()
        .toolbar {
            #if os(macOS)
            ToolbarItem(placement: .cancellationAction) {
                Button("Cancel") { dismiss() }
            }
            #endif
            ToolbarItem(placement: .confirmationAction) {
                Button {
                    Task { await save() }
                } label: {
                    if isSaving {
                        ProgressView()
                    } else {
                        Text(isEditing ? "Save" : "Connect")
                    }
                }
                .disabled(trimmedToken.isEmpty || isSaving)
            }
        }
    }

    private var trimmedToken: String {
        token.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func save() async {
        errorMessage = nil
        isSaving = true
        defer { isSaving = false }

        let trimmedName = displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedName = trimmedName.isEmpty ? "Tesla" : trimmedName
        guard !nameIsTaken(resolvedName) else {
            errorMessage = "A source named \u{201C}\(resolvedName)\u{201D} already exists."
            return
        }

        // A rename alone needs no request.
        if trimmedToken != storedToken {
            let draft = ConnectedSource(providerId: "tesla", displayName: resolvedName, credentialToken: trimmedToken)
            do {
                let vehicles = try await TeslaProvider(connection: draft).listAvailableTargets(for: draft)
                guard !vehicles.isEmpty else {
                    errorMessage = "That token works, but its Tesla account has no cars."
                    return
                }
            } catch {
                errorMessage = Self.errorMessage(for: error)
                return
            }
            if existingSource == nil {
                modelContext.insert(draft)
                try? modelContext.save()
                dismiss()
                return
            }
        }

        existingSource?.displayName = resolvedName
        existingSource?.credentialToken = trimmedToken
        try? modelContext.save()
        dismiss()
    }

    private func nameIsTaken(_ name: String) -> Bool {
        let descriptor = FetchDescriptor<ConnectedSource>(
            predicate: #Predicate { $0.providerId != "manual" }
        )
        let sources = (try? modelContext.fetch(descriptor)) ?? []
        let ownID = existingSource?.id
        return sources.contains {
            $0.id != ownID && $0.displayName.caseInsensitiveCompare(name) == .orderedSame
        }
    }

    private static func errorMessage(for error: Error) -> String {
        switch error {
        case TeslaAPIError.invalidToken:
            return "MyTeslaMate didn\u{2019}t accept that token. Copy it again from your MyTeslaMate API page."
        case TeslaAPIError.outOfCredits:
            return "Your MyTeslaMate account has no API credits left. Top up and try again."
        case TeslaAPIError.rateLimited:
            return "MyTeslaMate is busy right now \u{2014} try again in a moment."
        case TeslaAPIError.network:
            return "Can\u{2019}t reach MyTeslaMate. Check your connection and try again."
        default:
            return "Couldn\u{2019}t connect \u{2014} try again."
        }
    }
}

#Preview {
    NavigationStack {
        AddTeslaSourceView()
    }
    .modelContainer(PreviewData.container)
}
