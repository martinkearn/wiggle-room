//
//  TrackerDetailView.swift
//  WiggleRoom
//

import SwiftUI
import SwiftData

/// Tracker detail / dashboard (§7.1): the two-ring visual as the primary
/// visual (with the difference-from-target as its centerpiece — that's the
/// key number, per §3.2), current value, live target, days remaining, and a
/// trend chart once at least one reading exists. Once the tracker's period
/// has actually ended, the dashboard switches into a completed presentation
/// (see `isCompleted`) — the live projection and update controls no longer
/// apply, so they're replaced with a final summary instead.
///
/// On iOS/iPadOS, updating is a pull-to-refresh gesture on the whole screen
/// (`.refreshable`, see `handleUpdateGesture()`) rather than a dedicated
/// button — today that opens the manual "log a reading" sheet, but the same
/// gesture is meant to double as the eventual refresh action for a real
/// auto-fetching connected source (Starling, Tesla), so there's exactly one
/// gesture to learn for "bring this tracker's figures up to date" no matter
/// where its data comes from. macOS has no pull gesture, so it keeps an
/// explicit "Update Current <figure>" button instead.
struct TrackerDetailView: View {
    @Environment(TrackerStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let tracker: Tracker

    @State private var isPresentingLogReading = false
    @State private var isPresentingEditTracker = false
    @State private var isPresentingDuplicateTracker = false
    @State private var isPresentingReadingHistory = false

    /// **Fully manual as of 2026-09-18** — this screen no longer ticks or
    /// auto-refreshes on any timer while open. Multiple devices each
    /// running their own independent foreground ticker (previously a flat
    /// 45s auto-fetch) turned out to be a real, avoidable source of extra
    /// Starling requests — every open detail screen on every device was
    /// polling on its own schedule, uncoordinated with any other. `now` is
    /// set once when the screen appears (and again after any refresh
    /// completes) rather than continuously advancing — figures are exact
    /// as of the last time this tracker was actually opened or refreshed,
    /// not live-ticking in between. The user updates it deliberately, via
    /// pull-to-refresh (iOS) or the Refresh/Update Current Balance button
    /// (macOS) — see `handleUpdateGesture()`/`updateBalanceButton`.
    /// Background refresh (`BackgroundRefreshScheduler`, §5.3) is
    /// unaffected — its own time-of-day-banded cadence continues exactly
    /// as before regardless of whether any detail screen is open anywhere.
    @State private var now: Date = .now

    /// Ever-incrementing rather than a toggled `Bool` — each increment
    /// always spins a fresh full turn forward from wherever the last one
    /// left off, so back-to-back updates never fight over rotation
    /// direction the way flipping true/false/true would.
    @State private var targetFlipCount = 0

    /// Shown once, the first time this dashboard is viewed after the
    /// tracker's period has actually ended still under budget/on track — see
    /// `checkForCompletionCelebration()`.
    @State private var isShowingCelebration = false

    /// Set whenever a Starling (or future auto-fetch provider) refresh
    /// fails — from opening this screen or a manual pull-to-refresh/button
    /// press — and shown as a distinct error line (§8.4) rather than
    /// silently leaving the last-known figure looking current. Cleared on
    /// the next successful refresh.
    @State private var refreshErrorMessage: String?

    /// Guards against overlapping fetches — the on-appear refresh and a
    /// manual pull-to-refresh could otherwise both be in flight at once for
    /// the same tracker.
    @State private var isRefreshingFromSource = false

    /// Refreshes the user asked for (a pull, or the macOS Update button)
    /// still in flight — a count, since a second pull can land before the
    /// first finishes. While any are, the rings wobble in place of the
    /// system spinner and the pull hint says the figure is updating. The
    /// on-open refresh doesn't count: the rings are playing their arrival
    /// then, and one motion at a time is the rule (§6).
    @State private var userRefreshesInFlight = 0

    /// The bound account's display name for a real, non-manual source —
    /// `Tracker` only stores `sourceTargetId` (a bare id), not a
    /// human-readable label, so this is resolved live once on appear
    /// (`resolveAccountNameIfNeeded()`), never re-fetched afterward, to
    /// avoid spending a Starling request on something that never changes
    /// for a given tracker. Falls back to the raw id if unresolved.
    @State private var resolvedAccountName: String?

    private var isCompleted: Bool {
        tracker.isCompleted(asOf: now)
    }

    private var pace: TrackerPace {
        tracker.pace(actualValue: tracker.latestReading?.value ?? tracker.startingValue, asOf: now)
    }

    /// The tracker's pace pinned to its own end date, using the last reading
    /// actually logged — the stable, final figure shown once completed,
    /// rather than the ever-moving live `pace` above.
    private var finalPace: TrackerPace? {
        guard let latest = tracker.latestReading else { return nil }
        return tracker.pace(actualValue: latest.value, asOf: tracker.endDate)
    }

    var body: some View {
        // `tracker` is a direct object reference, not resolved fresh from
        // a `@Query` on every render — SwiftData's own fine-grained
        // Observation still re-invokes this body whenever a property of
        // `tracker` that was previously read changes, *including* when the
        // tracker is deleted from somewhere else entirely (e.g. Settings'
        // Reset App Data, §12, running in a separate window from this
        // detail view). Reading any property on a model whose backing data
        // has been detached from its context is a hard SwiftData crash
        // ("This backing data was detached from a context without
        // resolving attributes"), not a recoverable error — so this checks
        // `modelContext` (`nil` once deleted) *before* touching anything
        // else on `tracker`, rather than after. Found via a real crash
        // report: resetting all data while this screen was open elsewhere.
        if tracker.modelContext == nil {
            ContentUnavailableView(
                "Tracker Deleted",
                systemImage: "trash",
                description: Text("This tracker no longer exists.")
            )
        } else {
            ZStack {
                dashboardScrollView

                if isShowingCelebration, let finalStatus = tracker.finalPaceStatus(asOf: now) {
                    CelebrationView(tracker: tracker, status: finalStatus) {
                        isShowingCelebration = false
                    }
                    .transition(.opacity)
                    .zIndex(1)
                }
            }
        }
    }

    private var dashboardScrollView: some View {
        ScrollView {
            VStack(spacing: 28) {
                #if os(macOS)
                // The window title can't take Fraunces, so the header is
                // drawn in the content instead — just the badge and the name
                // now, with the range and connection moved down into
                // `periodBar` and `detailList` (§7.1).
                HStack(spacing: 10) {
                    TrackerBadge(tracker: tracker, size: 34)
                    Text(tracker.name)
                        .font(WiggleRoomFont.headline(30, weight: 700))
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal)
                #endif
                // No more live countdown here — figures are fully manual
                // now (see `now`'s own doc comment) — just the pull-gesture
                // hint on iOS, above the rings alongside everything else
                // that's static context for this screen.
                #if !os(macOS)
                if let deviceBoundSourceNote {
                    deviceBoundSourceNoteText(deviceBoundSourceNote)
                        .padding(.top, 4)
                } else {
                    pullToUpdateHint
                        .padding(.top, 4)
                }
                #endif

                if isCompleted {
                    CompletedBadge()
                }

                VStack(spacing: 10) {
                    RingsView(tracker: tracker, now: now, isRefreshing: userRefreshesInFlight > 0)
                        .frame(width: 260, height: 260)
                        .padding(.vertical, 18)
                        .frame(maxWidth: .infinity)
                        .background(
                            WobblyCard.shape(1, scale: 1.3).fill(
                                RadialGradient(
                                    colors: [tracker.accentColor.opacity(0.22), tracker.accentColor.opacity(0.05)],
                                    center: .center, startRadius: 30, endRadius: 240
                                )
                            )
                        )
                        .padding(.horizontal)
                }

                if isCompleted {
                    completedSummary
                } else {
                    figuresRow
                    #if os(macOS)
                    if let deviceBoundSourceNote {
                        deviceBoundSourceNoteText(deviceBoundSourceNote)
                    } else {
                        updateBalanceButton
                    }
                    #endif
                }

                if let refreshErrorMessage {
                    Text(refreshErrorMessage)
                        .font(.wiggleText(.caption))
                        .foregroundStyle(WiggleRoomColors.error)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal)
                }

                periodBar

                if tracker.latestReading == nil {
                    Text(emptyReadingsMessage)
                        .font(.wiggleText(.footnote))
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal)
                } else if tracker.sortedReadings.count > 1 {
                    VStack(alignment: .leading, spacing: 10) {
                        ChartZoomControls(tracker: tracker, now: now) {
                            store.saveChanges()
                        }
                        TrendChartView(tracker: tracker, now: now)
                            .frame(height: 240)
                    }
                    .padding(14)
                    .trackerCard(tracker, variant: 1, strength: 0.08)
                    .padding(.horizontal)
                }

                // Beneath the chart, and outside its condition: a tracker
                // with no chart yet still has a budget, a daily rate and an
                // account to show.
                detailList
            }
            .padding(.bottom, 32)
            #if os(macOS)
            // Clears the toolbar, which reserves less height than the
            // in-content header needs. Smaller than it was, now that the
            // header is one line rather than three.
            .padding(.top, 18)
            #endif
        }
        #if !os(macOS)
        .refreshable {
            await handleUpdateGesture()
        }
        #endif
        // The header is the tracker's name and nothing else. The date range
        // and the "connection · account" line used to live under it — as a
        // navigation subtitle on macOS and a pinned strip below the bar on
        // iOS — and neither ever sat flush against the title: the iOS system
        // subtitle shows only one line and reserves space of its own whether
        // or not it is used, so a two-line strip had to be drawn separately
        // and always left a gap above it. Rather than keep chasing that gap,
        // both lines now sit lower down, in `periodBar` and `detailList`.
        .navigationTitle(tracker.name)
        #if os(macOS)
        .toolbar(removing: .title)
        #endif
        .inlineNavigationBarIfAvailable()
        #if !os(macOS)
        // The same badge the tracker wears in the list, drawn beside the
        // name in the bar itself so the screen is recognisably the row that
        // was tapped — it used to float on its own above the rings, which
        // read as a stray element rather than part of the heading. A
        // principal item replaces the bar's own title, so the name is
        // redrawn here in the same Fraunces the `UINavigationBarAppearance`
        // uses for inline titles (`installNavigationBarAppearance()`);
        // `.navigationTitle` above still stands for back buttons and the
        // navigation history. macOS keeps its badge in the in-content
        // header, since the window title can't take Fraunces at all.
        .toolbar {
            ToolbarItem(placement: .principal) {
                HStack(spacing: 7) {
                    TrackerBadge(tracker: tracker, size: 24)
                    Text(tracker.name)
                        .font(WiggleRoomFont.fraunces(size: 17, weight: 700, opticalSize: 20))
                        // Explicit, since toolbar content otherwise picks up
                        // the bar's brand tint meant for its buttons.
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                }
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(.isHeader)
            }
        }
        #endif
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    Button {
                        isPresentingEditTracker = true
                    } label: {
                        Label("Edit Tracker", systemImage: "pencil")
                    }
                    Button {
                        isPresentingDuplicateTracker = true
                    } label: {
                        Label("Duplicate Tracker", systemImage: "doc.on.doc")
                    }
                    Button {
                        isPresentingReadingHistory = true
                    } label: {
                        Label("\(tracker.terminology.currentFigure) History", systemImage: "clock")
                    }
                } label: {
                    Label("More", systemImage: "ellipsis.circle")
                }
            }
        }
        .sheet(isPresented: $isPresentingLogReading) {
            LogReadingView(tracker: tracker)
        }
        .sheet(isPresented: $isPresentingEditTracker) {
            // Delete now lives at the bottom of the Edit Tracker screen
            // itself, with a clear visual gap from the fields above (§7.1) —
            // moved out of this "…" menu, where it used to sit directly
            // under Edit Tracker with no separation, an easy mis-tap on
            // iOS. `onDelete` dismisses this dashboard too, since the
            // tracker it was showing no longer exists once the sheet closes.
            AddTrackerView(existingTracker: tracker, onDelete: { dismiss() })
        }
        .sheet(isPresented: $isPresentingDuplicateTracker) {
            AddTrackerView(templateTracker: tracker)
        }
        .sheet(isPresented: $isPresentingReadingHistory) {
            NavigationStack {
                ReadingHistoryView(tracker: tracker)
            }
        }
        .onAppear {
            now = Date.now
            checkForCompletionCelebration(asOf: now)
            // Always refresh once when a tracker is first opened, even
            // though there's no ongoing ticker anymore — opening the
            // screen is itself the signal "I want current data," same as
            // a manual pull-to-refresh would be.
            if !tracker.isManualEntry && !isCompleted {
                Task { await refreshFromSourceIfNeeded() }
            }
            if !tracker.isManualEntry && resolvedAccountName == nil {
                Task { await resolveAccountNameIfNeeded() }
            }
        }
        // Keyed on the reading's own id, not its value — logging a reading
        // that happens to match the previous one is still a genuine update
        // and should still visibly register, not silently no-op. Also
        // refreshes `now` — for a manual tracker this is the only place
        // that happens outside of appear, since logging a reading (not
        // `refreshFromSourceIfNeeded`) is that tracker's own "update" path.
        // The clock's own tick (every 30s, display-only — never fetches a
        // balance): advance `now`, and flip the Current Budget card only
        // if that figure actually changed at the displayed precision.
        .onChange(of: PaceClock.shared.tickCount) { _, _ in
            let before = tracker.formattedValue(pace.targetValueToday)
            now = PaceClock.shared.now
            if tracker.formattedValue(pace.targetValueToday) != before, !isCompleted {
                withAnimation(.easeInOut(duration: 0.7)) {
                    targetFlipCount += 1
                }
            }
        }
        .onChange(of: tracker.latestReading?.id) { _, _ in
            now = Date.now
            withAnimation(.easeInOut(duration: 0.7)) {
                targetFlipCount += 1
            }
            // A final reading logged after the period's already ended (a
            // late "closing out" update) can be what actually puts the
            // tracker under budget — worth checking here too, not just on
            // appear/refresh.
            checkForCompletionCelebration(asOf: now)
        }
    }

    /// Where the tracker is in its period: the start and end dates either
    /// side of how much is left, over a thin bar filled to the elapsed
    /// fraction. The connection and account that used to sit here are rows
    /// in `detailList`. With a set time of day the dates are long, so when
    /// all three don't fit on one line the remaining text takes a line of
    /// its own above the dates.
    private var periodBar: some View {
        let fraction = tracker.periodElapsedFraction(asOf: now)
        let remaining = periodRemainingText
        return VStack(spacing: 8) {
            ViewThatFits(in: .horizontal) {
                HStack {
                    Text(periodStartText)
                    Spacer(minLength: 8)
                    Text(remaining).foregroundStyle(.primary)
                    Spacer(minLength: 8)
                    Text(periodEndText)
                }
                VStack(spacing: 2) {
                    Text(remaining).foregroundStyle(.primary)
                    HStack {
                        Text(periodStartText)
                        Spacer(minLength: 8)
                        Text(periodEndText)
                    }
                }
            }
            .font(.wiggleText(.caption))
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .fixedSize(horizontal: false, vertical: true)

            GeometryReader { geo in
                let width = geo.size.width
                let filled = width * fraction
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.primary.opacity(0.12)).frame(height: 6)
                    Capsule().fill(tracker.accentColor).frame(width: max(filled, 6), height: 6)
                    Circle()
                        .fill(tracker.accentColor)
                        .frame(width: 14, height: 14)
                        .overlay(Circle().strokeBorder(.background, lineWidth: 2))
                        .offset(x: min(max(filled - 7, 0), max(width - 14, 0)))
                }
            }
            .frame(height: 14)
        }
        .padding(.horizontal)
        .readableColumn()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Period progress")
        .accessibilityValue("\(Int((fraction * 100).rounded())) percent, \(remaining)")
    }

    /// Everything that used to be a caption under the figure cards, as
    /// aligned label and value rows. The rows themselves come from
    /// `Tracker.detailRows(pace:asOf:account:)`.
    private var detailList: some View {
        let rows = tracker.detailRows(
            pace: isCompleted ? (finalPace ?? pace) : pace,
            asOf: now,
            account: sourceCaption
        )
        return VStack(spacing: 0) {
            ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                detailRow(row)
                if index < rows.count - 1 {
                    Divider()
                }
            }
        }
        .padding(.horizontal)
        .readableColumn()
    }

    private func detailRow(_ row: TrackerDetailRow) -> some View {
        // Label and value share a line when they fit; at an accessibility
        // text size, or for a long account name, the value drops beneath.
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline) {
                Text(row.label).foregroundStyle(.secondary)
                Spacer(minLength: 12)
                detailValue(row.value)
            }
            .fixedSize(horizontal: false, vertical: true)
            VStack(alignment: .leading, spacing: 2) {
                Text(row.label).foregroundStyle(.secondary)
                detailValue(row.value)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .font(Self.detailRowFont)
        .padding(.vertical, 10)
        .accessibilityElement(children: .combine)
    }

    private func detailValue(_ value: String) -> some View {
        Text(value)
            .font(Self.detailRowFont.weight(.medium))
            .foregroundStyle(.primary)
            .multilineTextAlignment(.trailing)
            #if os(macOS)
            .textSelection(.enabled)
            #endif
    }

    #if os(macOS)
    private static let detailRowFont = Font.wiggleText(.callout)
    #else
    private static let detailRowFont = Font.wiggleText(.subheadline)
    #endif

    /// The video-game-style completion celebration (see `CelebrationView`)
    /// fires once, the first time this dashboard sees the tracker's period
    /// has genuinely ended (`asOf >= tracker.endDate`) with a final status
    /// of `.good` — under budget for a budget tracker, on/under pace
    /// otherwise. `Tracker.hasCelebratedCompletion` makes this a one-shot:
    /// re-opening a long-finished tracker never replays it.
    private func checkForCompletionCelebration(asOf date: Date) {
        guard !tracker.hasCelebratedCompletion,
              let finalStatus = tracker.finalPaceStatus(asOf: date),
              finalStatus == .good
        else { return }
        tracker.hasCelebratedCompletion = true
        store.saveChanges()
        withAnimation(.easeIn(duration: 0.2)) {
            isShowingCelebration = true
        }
    }

    /// Two visually separate cards, not one shared row — the current
    /// figure and the pace figure are different things updated in different ways
    /// (one by logging a reading, one automatically by the clock) — but
    /// otherwise identical in shape/weight, since the update action now
    /// lives outside both of them (a pull-to-refresh gesture on iOS, an
    /// explicit button on macOS — see `handleUpdateGesture()`/
    /// `updateBalanceButton`).
    private var figuresRow: some View {
        HStack(alignment: .top, spacing: 12) {
            card(tint: pace.status.color) {
                figureContent(title: tracker.terminology.currentFigure, value: pace.currentValue)
            }

            // The tracker's reference colour, not its identity colour: this
            // card sits immediately beside a status-tinted one, and a red or
            // green tracker tinted both of them the same (see
            // `TrackerPalette`).
            card(tint: tracker.referenceColor, variant: 1) {
                figureContent(title: tracker.terminology.paceFigure, value: pace.targetValueToday)
            }
            // A little "just updated" flourish when a new reading lands —
            // a full turn rather than a half-flip so the card never rests
            // mirror-reversed mid-animation if interrupted by a second
            // rapid update.
            .rotation3DEffect(
                .degrees(Double(targetFlipCount) * 360),
                axis: (x: 0, y: 1, z: 0),
                perspective: 0.35
            )
        }
        .padding(.horizontal)
        .readableColumn()
    }

    /// Final-state replacement for `figuresRow` once the tracker has
    /// completed — the pace figure is a live projection that's no longer
    /// meaningful, so it's replaced with the stable final figure and status
    /// instead, pinned to `endDate` (see `finalPace`).
    private var completedSummary: some View {
        card(tint: (finalPace?.status ?? .warning).color) {
            figureContent(
                title: "Final \(tracker.terminology.currentFigure)",
                value: finalPace?.currentValue ?? tracker.startingValue,
                captions: [finalSummaryCaption].compactMap { $0 }
            )
        }
        .padding(.horizontal)
        .readableColumn()
    }

    private var finalSummaryCaption: String? {
        guard let finalPace else { return nil }
        return "\(finalPace.statusLine(for: tracker)) \(finalPace.displayDifference(for: tracker))"
    }

    #if !os(macOS)
    /// The system pull-to-refresh gesture's action (`.refreshable` above) —
    /// for a manual tracker this opens the log sheet; for a real
    /// auto-fetching connected source (Starling, Health) it re-fetches
    /// instead, with no new gesture or control to learn. A short pause before
    /// opening the log sheet gives the refresh control a beat to visibly
    /// settle before the sheet takes over, rather than the sheet snapping up
    /// mid-pull.
    ///
    /// A fetch returns from here at once rather than awaiting: the system
    /// spinner stays up exactly as long as this runs and can't be restyled,
    /// so it goes away with the pull and the rings' own wobble shows the
    /// fetch instead (`RingsView.isRefreshing`).
    private func handleUpdateGesture() async {
        guard !isCompleted else { return }
        guard tracker.isManualEntry else {
            Task { await refreshFromSourceIfNeeded(force: true, showsProgress: true) }
            return
        }
        try? await Task.sleep(for: .milliseconds(300))
        isPresentingLogReading = true
    }
    #endif

    /// Fetches a fresh value from the tracker's connected source and logs it
    /// (§5.3) — called on appear and from a manual pull-to-refresh/macOS
    /// button alike, now that this screen has no ongoing ticker of its own.
    /// `force` skips the already-in-flight guard, since a user's own manual
    /// pull should always go through even if the on-appear fetch happens to
    /// still be in flight. `showsProgress` marks a refresh the user asked
    /// for, which the rings and pull hint show (`userRefreshesInFlight`).
    private func refreshFromSourceIfNeeded(force: Bool = false, showsProgress: Bool = false) async {
        guard !tracker.isManualEntry, !isCompleted else { return }
        guard force || !isRefreshingFromSource else { return }
        isRefreshingFromSource = true
        if showsProgress { userRefreshesInFlight += 1 }
        defer {
            isRefreshingFromSource = false
            if showsProgress { userRefreshesInFlight -= 1 }
        }
        do {
            try await store.refreshFromSource(tracker)
            refreshErrorMessage = nil
        } catch {
            refreshErrorMessage = Self.errorMessage(for: error)
        }
        // `now` only otherwise moves on appear — refresh it here too so
        // Current Budget/the ring reflect the actual moment this fetch
        // completed, not whenever the screen happened to be opened.
        now = Date.now
        checkForCompletionCelebration(asOf: now)
        withAnimation(.easeInOut(duration: 0.7)) {
            targetFlipCount += 1
        }
    }

    /// Read-only resolution of the bound account's display name — fetches
    /// the source's current account list (the same call the target picker
    /// makes) and finds the one matching `tracker.sourceTargetId`. Never
    /// re-fetched on a tick, only once per appearance (guarded by the
    /// `resolvedAccountName == nil` check at the call site) — a tracker's
    /// bound account never changes after creation (§7.1), so there's
    /// nothing to keep polling for here. Falls back to the raw id (still
    /// shown via `sourceCaption`) if the fetch fails or the account is no
    /// longer listed.
    private func resolveAccountNameIfNeeded() async {
        guard let source = tracker.connectedSource, let targetId = tracker.sourceTargetId,
              let provider = store.provider(for: tracker)
        else { return }
        guard let targets = try? await provider.listAvailableTargets(for: source) else { return }
        resolvedAccountName = targets.first(where: { $0.id == targetId })?.displayName
    }

    /// "My Starling Account · Personal" — shown for a real, non-manual
    /// source so it's clear at a glance which connection/account this
    /// tracker's figures actually come from, without needing to open Edit
    /// Tracker. `nil` for a manual tracker (nothing to name).
    private var sourceCaption: String? {
        guard !tracker.isManualEntry, let source = tracker.connectedSource else { return nil }
        let account = resolvedAccountName ?? tracker.sourceTargetId ?? ""
        return account.isEmpty ? source.displayName : "\(source.displayName) \u{00B7} \(account)"
    }

    /// "3:45 PM" — same-day retry times are the common case, so no date
    /// component; a rate-limit cooldown is always at most a day out anyway.
    private static let retryTimeFormatter: Date.FormatStyle = .init().hour().minute()

    /// A short, distinct-from-stale-data error line (§8.4) — never leaves a
    /// failed refresh looking like a current, successful one.
    private static func errorMessage(for error: Error) -> String {
        switch error {
        case StarlingProviderError.notConnected:
            return "Not connected — reconnect this source in Settings."
        case StarlingAPIError.invalidToken:
            return "Connection expired — reconnect this source in Settings."
        case StarlingAPIError.rateLimited(let retryAfter):
            let resumeText = retryAfter.map { " Resumes at \(Date.now.addingTimeInterval($0).formatted(Self.retryTimeFormatter))." } ?? ""
            return "Update paused — Starling needs a breather.\(resumeText)"
        case StarlingAPIError.budgetExceeded(let resetsAt):
            return "Update paused — daily request limit reached. Resumes at \(resetsAt.formatted(Self.retryTimeFormatter))."
        case StarlingAPIError.network:
            return "Couldn't reach Starling — check your connection."
        case TeslaProviderError.notConnected:
            return "Not connected — add your MyTeslaMate token in Settings."
        case TeslaAPIError.invalidToken:
            return "MyTeslaMate token expired — paste a new one in Settings."
        case TeslaAPIError.vehicleAsleep:
            return "Car is asleep — mileage will update when it next wakes."
        case TeslaAPIError.noData:
            return "Tesla has no mileage for this car yet — will try again later."
        case TeslaAPIError.outOfCredits:
            return "Update paused — top up your MyTeslaMate credits."
        case TeslaAPIError.rateLimited:
            return "Update paused — Tesla needs a breather."
        case TeslaAPIError.network:
            return "Couldn't reach Tesla — check your connection."
        default:
            return "Couldn't update the balance — will try again soon."
        }
    }

    /// What to say when a tracker has no readings at all. A manual tracker is
    /// asked for one; a connected tracker is waiting on its source, and for a
    /// device-bound source that may well be another device, so telling the
    /// user to log one here would be the wrong instruction. Never an error —
    /// nothing has gone wrong, there is simply nothing recorded yet.
    private var emptyReadingsMessage: String {
        guard !tracker.isManualEntry, let provider = store.provider(for: tracker) else {
            return "No readings yet — log one to see your pace."
        }
        return "Nothing from \(provider.displayName) yet — a reading will appear when it has one, or add one by hand from \(tracker.terminology.currentFigure) History."
    }

    /// Why there's nothing to press: this tracker's source is read from a
    /// device that isn't this one. Apple Health doesn't exist on macOS at
    /// all, and this version doesn't read it on the watch either, so the
    /// figures here are the ones an iPhone or iPad recorded — a read-only
    /// view rather than a tracker that quietly fails to update. `nil` for a
    /// manual tracker and for any source this device can read itself.
    private var deviceBoundSourceNote: String? {
        guard !tracker.isManualEntry, !isCompleted,
              let provider = store.provider(for: tracker),
              !provider.isAvailableOnThisDevice
        else { return nil }
        return "\(provider.displayName) readings come from your iPhone or iPad."
    }

    private func deviceBoundSourceNoteText(_ note: String) -> some View {
        Text(note)
            .font(.wiggleText(.caption))
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.center)
            .padding(.horizontal)
    }

    #if !os(macOS)

    /// A persistent affordance for the pull-to-refresh gesture — unlike a
    /// button, `.refreshable`'s own control only appears once a pull is
    /// already underway, so without this there'd be nothing on screen
    /// hinting the gesture exists at all. Always "update current <figure>" —
    /// for a manual tracker it opens the log sheet, for a connected one it
    /// re-fetches the balance; either way the balance figure changes.
    /// ("Refresh" is reserved for re-evaluating the budget against the
    /// current time, which never changes the balance.)
    ///
    /// Says the figure is updating while a pull's fetch is in flight — the
    /// only sign of it under Reduce Motion, where the rings stay still, and
    /// what VoiceOver hears now the system spinner is gone.
    private var pullToUpdateHint: some View {
        let figure = tracker.terminology.currentFigure.lowercased()
        return Group {
            if userRefreshesInFlight > 0 {
                Label("Updating current \(figure)\u{2026}", systemImage: "arrow.triangle.2.circlepath")
            } else {
                Label("Pull down to update current \(figure)", systemImage: "arrow.down")
            }
        }
        .font(.wiggleText(.caption2))
        .foregroundStyle(.secondary)
    }
    #else
    /// macOS has no pull-to-refresh gesture, so it keeps an explicit button
    /// instead — moved out from inside the Current Balance card so both
    /// figure cards share identical visual weight. For a manual tracker
    /// this opens the log sheet; for an auto-fetch source (Starling) it
    /// re-fetches directly, same as iOS's pull-to-refresh.
    private var updateBalanceButton: some View {
        Button {
            if tracker.isManualEntry {
                isPresentingLogReading = true
            } else {
                Task { await refreshFromSourceIfNeeded(force: true, showsProgress: true) }
            }
        } label: {
            Label(
                "Update Current \(tracker.terminology.currentFigure)",
                systemImage: tracker.isManualEntry ? "plus.circle.fill" : "arrow.clockwise"
            )
            .font(.wiggleText(.subheadline, weight: .semibold))
            .frame(maxWidth: .infinity)
            .padding(.vertical, 4)
        }
        .buttonStyle(.borderedProminent)
        .buttonBorderShape(.capsule)
        .controlSize(.large)
        .tint(WiggleRoomColors.brand)
        .padding(.horizontal)
        .readableColumn()
        .disabled(isRefreshingFromSource && !tracker.isManualEntry)
    }
    #endif

    private func card(tint: Color, variant: Int = 0, @ViewBuilder content: () -> some View) -> some View {
        VStack(spacing: 12) {
            content()
        }
        .frame(maxWidth: .infinity)
        .padding(16)
        // Wash and border are drawn in the foreground style so a
        // status-tinted card cross-fades when the status changes, without
        // the fade reaching the card's figures or its size.
        .background {
            WobblyCard.shape(variant)
                .fill(.foreground.opacity(0.10))
                .crossFadingForeground(tint)
        }
        .overlay {
            WobblyCard.shape(variant)
                .strokeBorder(.foreground.opacity(0.20), lineWidth: 1)
                .crossFadingForeground(tint)
        }
    }

    private func figureContent(title: String, value: Decimal, captions: [String] = []) -> some View {
        VStack(spacing: 4) {
            Text(title)
                .font(WiggleRoomFont.cardLabel)
                .foregroundStyle(.secondary)
            let text = tracker.formattedValue(value)
            Text(text)
                .font(.wiggleNumber(size: 24, weight: .bold))
                .minimumScaleFactor(0.7)
                .lineLimit(1)
                .rollingFigure(value, text: text)
            // One stack for every sub-line so spacing between them is
            // identical on every card.
            VStack(spacing: 2) {
                ForEach(captions, id: \.self) { line in
                    Text(line)
                        .font(.wiggleText(.caption2))
                        .foregroundStyle(.tertiary)
                }
            }
        }
        .frame(maxWidth: .infinity)
    }

    private static let periodDateFormatter: Date.FormatStyle = .init()
        .month(.abbreviated)
        .day()

    private static let periodDateWithTimeFormatter: Date.FormatStyle = .init()
        .month(.abbreviated)
        .day()
        .hour()
        .minute()

    /// "12 Jan", or "12 Jan, 9:00 AM" only once the tracker actually has a
    /// set time of day (`hasExplicitTimes`) — otherwise both bounds sit at an
    /// implicit midnight, and printing that out as "12:00 AM" reads as a
    /// real, deliberately-chosen time rather than the meaningless default it
    /// actually is.
    private var periodDateFormatter: Date.FormatStyle {
        tracker.hasExplicitTimes ? Self.periodDateWithTimeFormatter : Self.periodDateFormatter
    }

    private var periodStartText: String {
        tracker.startDate.formatted(periodDateFormatter)
    }

    private var periodEndText: String {
        tracker.endDate.formatted(periodDateFormatter)
    }

    private var periodRemainingText: String {
        tracker.periodRemainingText(asOf: now)
    }
}

#Preview {
    NavigationStack {
        TrackerDetailView(tracker: PreviewData.makeSampleTracker())
    }
    .modelContainer(PreviewData.container)
    .environment(PreviewData.store)
}

private extension View {
    /// Caps the cards, the period bar and the detail list at a width that
    /// reads well, centred. A phone is narrower than this and is unaffected;
    /// it is for a wide Mac window or an iPad, where a label at one edge and
    /// its value 1,000 points away at the other would not scan. The rings
    /// and chart keep their own widths.
    func readableColumn() -> some View {
        frame(maxWidth: 560)
    }
}
