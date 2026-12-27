import StoreKit
import SwiftUI
import RpplCore

struct LogbookView: View {
    @Binding var navigation: LogbookNavigationRequest

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.requestReview) private var requestReview
    @State private var connectivity = PhoneConnectivityService.shared
    @AppStorage(AppSettingsKey.debugParkScene) private var parkSceneEnabled = false
    @State private var iCloud = PhoneICloudDriveController.shared
    /// Owned by `ContentView`, which the Statistics tab reads too; this view reloads it.
    let catalog: SessionCatalog
    @State private var pendingDeleteSessionId: String?
    @State private var showDeleteConfirmation = false
    @State private var showExampleSession = false
    @State private var showAddSession = false
    @State private var showStartSession = false
    @State private var liveSession = LiveSessionController.shared
    @State private var watchLive = WatchLiveController.shared
    @State private var showActionError = false
    @State private var actionErrorText: String?
    @State private var highlightSessionId: String?
    @State private var didOpenSession = false
    @State private var windowWidth: CGFloat = 0
    /// Width with the bars beside it (iPhone Duo folded): what the system measures its title margin by.
    @State private var titleWidth: CGFloat = 0
    @State private var selectedSessionId: String?
    /// Bumped by `select(_:)` when another session is picked while one is open beside the list, so the detail
    /// stack is rebuilt for it: replacing the item of a pushed destination makes SwiftUI report a pop, which
    /// cleared the new selection.
    @State private var detailStackToken = 0
    /// The session `select(_:)` is about to push on a rebuilt detail stack.
    @State private var switchingToSession: String?
    /// When the width class last changed (fold or unfold); the list reports a deselection around then.
    @State private var sizeClassChangedAt = Date.distantPast
    /// Collapsed (narrow), the list is the root; opening a session shows the detail on top.
    @State private var compactColumn = NavigationSplitViewColumn.sidebar
    @Environment(\.showAppSettings) private var showAppSettings

    private var useAccessibilityLayout: Bool {
        dynamicTypeSize.isAccessibilitySize
    }

    private var layout: WindowLayout {
        WindowLayout.resolve(width: Double(windowWidth), textSize: dynamicTypeSize.windowTextSize)
    }

    var body: some View {
        // Always a split view, also when narrow: there it collapses into one stack, so folding or unfolding
        // keeps the open session (and what was pushed on it). Column widths are the system's: on iPhone Duo
        // it puts the divider on the fold.
        NavigationSplitView(preferredCompactColumn: $compactColumn) {
            listContent
        } detail: {
            splitDetail
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { windowWidth = $0 }
        .onGeometryChange(for: CGFloat.self) { $0.size.width + $0.safeAreaInsets.leading + $0.safeAreaInsets.trailing } action: { titleWidth = $0 }
        .sheet(isPresented: $showAddSession) {
            ManualSessionEditorView(onSaved: flashHighlight)
        }
        .sheet(isPresented: $showStartSession) {
            LiveSessionStartView {
                // The start sheet is still leaving: open the running screen a beat later.
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(400))
                    liveSession.showsScreen = true
                }
            }
        }
        .alert(
            "Delete session?",
            isPresented: $showDeleteConfirmation
        ) {
            if iCloud.isSyncEnabled, iCloud.isICloudAvailable {
                Button("Delete from this iPhone", role: .destructive) {
                    if let sessionId = pendingDeleteSessionId {
                        hideSessionFromLogbook(sessionId)
                    }
                    pendingDeleteSessionId = nil
                }
                Button("Delete from iPhone and iCloud", role: .destructive) {
                    if let sessionId = pendingDeleteSessionId {
                        deleteSessionPermanently(sessionId)
                    }
                    pendingDeleteSessionId = nil
                }
            } else {
                Button("Delete from Rppl", role: .destructive) {
                    if let sessionId = pendingDeleteSessionId {
                        deleteSessionLocally(sessionId)
                    }
                    pendingDeleteSessionId = nil
                }
            }
            Button("Cancel", role: .cancel) {
                pendingDeleteSessionId = nil
            }
        } message: {
            Text(deleteConfirmationMessage)
        }
        .alert(
            "Could not delete session",
            isPresented: $showActionError,
            presenting: actionErrorText
        ) { _ in
            Button("OK", role: .cancel) {}
        } message: { message in
            Text(message)
        }
        .onAppear {
            connectivity.refreshSyncState()
            reloadCatalog()
            consumeNavigationRequests()
            requestReviewIfPending()
        }
        .onChange(of: catalog.isLoading) { _, loading in
            if !loading { armReviewPrompt() }
        }
        .onChange(of: connectivity.sessionsRevision) { _, _ in
            reloadCatalog()
        }
        .onChange(of: iCloud.acceptedSessionIDs) { _, _ in
            reloadCatalog()
        }
        // A reload also looks up the clouds of older sessions (`SessionBackfill`).
        .onChange(of: parkSceneEnabled) { _, _ in reloadCatalog() }
        // Fold and unfold keep the open session: beside the list it has to be pushed on a fresh stack, and
        // collapsed the detail column has to be on top.
        .onChange(of: horizontalSizeClass) { old, new in
            guard old != nil, old != new else { return }
            sizeClassChangedAt = Date()
            WakeLog.debug(.ui, "width class \(String(describing: old)) to \(String(describing: new)), selected \(selectedSessionId ?? "nil")")
            guard let id = selectedSessionId else { return }
            if new == .compact {
                compactColumn = .detail
            } else {
                switchingToSession = id
                detailStackToken += 1
                selectedSessionId = nil
                DispatchQueue.main.async {
                    guard switchingToSession == id else { return }
                    switchingToSession = nil
                    selectedSessionId = id
                }
            }
        }
        // Back from a session (narrow) or deselected: flash its row, maybe ask for a review.
        .onChange(of: selectedSessionId) { old, new in
            guard let old, new == nil, switchingToSession == nil else { return }
            didOpenSession = true
            flashHighlight(old)
            requestReviewIfPending()
        }
        .onChange(of: catalog.entries.map(\.manifest.sessionId)) { _, ids in
            if let selected = selectedSessionId, !ids.contains(selected) { selectedSessionId = nil }
        }
        .onChange(of: navigation.openSessionId) { _, _ in
            consumeNavigationRequests()
        }
        .onChange(of: navigation.highlightSessionId) { _, sessionId in
            if let sessionId {
                flashHighlight(sessionId)
                navigation.highlightSessionId = nil
            }
        }
    }

    private var listContent: some View {
        List(selection: sessionSelection) {
            if liveSession.session != nil || watchLive.snapshot != nil {
                Section {
                    Group {
                        if liveSession.session != nil {
                            LiveSessionBanner(controller: liveSession)
                        } else if let snapshot = watchLive.snapshot {
                            WatchLiveBanner(snapshot: snapshot) { liveSession.showsScreen = true }
                        }
                    }
                        .listRowInsets(LogbookLayout.rowInsets(top: 0, bottom: 8))
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                }
            }

            if connectivity.pendingAckCount > 0 {
                Section {
                    SyncStatusIndicator(
                        state: connectivity.syncState,
                        pendingCount: connectivity.pendingAckCount
                    )
                    .rpplTileChrome()
                    .listRowInsets(LogbookLayout.rowInsets(top: 0, bottom: 8))
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                }
            }

            Section {
                SeasonTotals(season: catalog.season, isLoading: catalog.isLoading, inset: titleInset)
                    // The sidebar of the split view starts its rows lower under the large title than the plain stack
                    // of Statistics; this takes it back (measured: -16 gives the 8 pt) so both tabs have the same gap.
                    .listRowInsets(LogbookLayout.rowInsets(top: -16, bottom: 0))
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
            }

            if catalog.isLoading && catalog.entries.isEmpty {
                Section {
                    HStack {
                        Spacer()
                        ProgressView("Loading sessions…")
                        Spacer()
                    }
                    .listRowInsets(LogbookLayout.rowInsets())
                    .listRowBackground(Color.clear)
                }
            } else if catalog.entries.isEmpty {
                Section {
                    ContentUnavailableView {
                        Label {
                            Text("No sessions yet")
                        } icon: {
                            Image("icon-simple")
                                .renderingMode(.template)
                                .resizable()
                                .scaledToFit()
                                .frame(width: 48, height: 48)
                                .foregroundStyle(Color.rpplMuted.opacity(0.45))
                        }
                    } description: {
                        Text(
                            "Record a park day with Apple Watch, or add a session by hand with the + button."
                        )
                    } actions: {
                        VStack(spacing: 12) {
                            Button("Show example session") {
                                showExampleSession = true
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            .tint(Color.rpplAccent)

                            Text(
                                "Apple Watch is recommended: it records your sets, laps, speed and route, and brings them here when your iPhone is nearby."
                            )
                            .font(.footnote)
                            .foregroundStyle(Color.rpplMuted)
                            .multilineTextAlignment(.center)
                        }
                    }
                    .foregroundStyle(Color.rpplText)
                    .onAppear { ExampleSessionPreload.warmUp() }
                    .listRowInsets(LogbookLayout.rowInsets())
                    .listRowBackground(Color.clear)
                }
            } else {
                ForEach(MonthGroup.groups(catalog.entries) { $0.manifest.startedAt }) { month in
                    // A row and not a section header: a pinned one would lie over the park of the card under it.
                    monthHeader(month)
                        .listRowInsets(LogbookLayout.rowInsets(top: 8, bottom: 2))
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                        .selectionDisabled()
                    ForEach(month.elements) { entry in
                        sessionRow(entry)
                        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                            Button(role: .destructive) {
                                WakeLog.debug(.ui, "swipe delete \(entry.manifest.sessionId.prefix(8))…")
                                pendingDeleteSessionId = entry.manifest.sessionId
                                showDeleteConfirmation = true
                            } label: {
                                Label("Delete", systemImage: "trash")
                            }
                        }
                        .listRowInsets(LogbookLayout.rowInsets(top: 6, bottom: 6))
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                    }
                }
            }
        }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .contentMargins(.horizontal, layout == .twoPane ? LogbookLayout.wideInset : LogbookLayout.horizontalInset, for: .scrollContent)
            .background(RpplBackdrop())
            .navigationTitle("Logbook")
            .navigationBarTitleDisplayMode(.large)
            .toolbar {
                // Settings above add in the vertical bar of iPhone Duo, settings left of add elsewhere.
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button("Settings", systemImage: "gearshape", action: showAppSettings)
                    if layout == .twoPane {
                        // Three buttons next to the sidebar button squeeze the title; one menu keeps it readable.
                        Menu("Add session", systemImage: "plus") {
                            if liveSession.session == nil {
                                Button("Start session", systemImage: "play.fill") { showStartSession = true }
                            }
                            Button("Add session", systemImage: "plus") { showAddSession = true }
                        }
                    } else {
                        if liveSession.session == nil {
                            Button("Start session", systemImage: "play.fill") { showStartSession = true }
                        }
                        Button("Add session", systemImage: "plus") { showAddSession = true }
                    }
                }
            }
            .tint(Color.rpplAccent)
            .navigationDestination(isPresented: $showExampleSession) {
                LogbookSessionDetailView(source: .bundledExample)
                    .toolbar(.visible, for: .navigationBar)
            }
    }

    /// Selecting the row opens the session: beside the list when wide, pushed when the split view is collapsed.
    private func sessionRow(_ entry: SessionEntry) -> some View {
        let sessionId = entry.manifest.sessionId
        return SessionCard(
            entry: entry,
            store: connectivity.store,
            isHighlighted: highlightSessionId == sessionId,
            isSelected: layout == .twoPane && selectedSessionId == sessionId,
            showsChevron: layout == .stack
        )
        .tag(sessionId)
    }

    /// Opens a session, or closes it with nil. Use this rather than setting `selectedSessionId`, so that
    /// switching sessions beside the list works: the detail stack is rebuilt (`detailStackToken`) empty and the
    /// new session is pushed on it once it exists. A stack created with a session already pushed reported a pop
    /// of it straight away, which closed it again.
    private func select(_ id: String?) {
        WakeLog.debug(.ui, "select session \(id ?? "nil") (was \(selectedSessionId ?? "nil"))")
        guard let id, let current = selectedSessionId, id != current, horizontalSizeClass != .compact else {
            switchingToSession = nil
            selectedSessionId = id
            return
        }
        switchingToSession = id
        detailStackToken += 1
        selectedSessionId = nil
        DispatchQueue.main.async {
            guard switchingToSession == id else { return }
            switchingToSession = nil
            selectedSessionId = id
        }
    }

    /// The list's selection, through `select(_:)`.
    private var sessionSelection: Binding<String?> {
        Binding(get: { switchingToSession ?? selectedSessionId }, set: { id in
            // A deselection right after the width class changed is the list rebuilding itself.
            if id == nil, Date().timeIntervalSince(sizeClassChangedAt) < 1 { return }
            select(id)
        })
    }

    /// Session pushed on the detail column's stack beside the list; nil while collapsed, where the session
    /// is the column's root. The system back button clears the selection.
    /// A stack replaced by `select(_:)` reports a pop as it goes, so only a pop of the session that is still
    /// selected clears the selection.
    private var pushedSessionId: Binding<String?> {
        let shown = selectedSessionId
        return Binding(
            get: { horizontalSizeClass == .compact ? nil : selectedSessionId },
            set: { item in
                WakeLog.debug(.ui, "pushed session set \(item == nil ? "nil" : "item"), shown \(shown ?? "nil"), selected \(selectedSessionId ?? "nil")")
                if item == nil, selectedSessionId == shown { selectedSessionId = nil }
            }
        )
    }

    /// Detail column. Beside the list: a stack with a placeholder, the selected session pushed on it (the
    /// system's push and back button). Collapsed: the session is the root, so back goes to the list.
    @ViewBuilder
    private var splitDetail: some View {
        if horizontalSizeClass == .compact, let sessionId = selectedSessionId {
            NavigationStack {
                LogbookSessionDetailView(sessionId: sessionId, store: connectivity.store)
                    .embeddedInSplit(layout == .twoPane)
                    .toolbar(.visible, for: .navigationBar)
            }
            .id(sessionId)
        } else {
            NavigationStack {
                ContentUnavailableView("No session selected", systemImage: "list.bullet.rectangle")
                    .foregroundStyle(Color.rpplMuted)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(RpplBackdrop())
                    .navigationDestination(item: pushedSessionId) { sessionId in
                        LogbookSessionDetailView(sessionId: sessionId, store: connectivity.store)
                            .embeddedInSplit()
                            .toolbar(.visible, for: .navigationBar)
                    }
            }
            .id(detailStackToken)
            // Beside the list the detail swaps in place, as in any split view; only collapsed does it slide in.
            .transaction { $0.disablesAnimations = true }
        }
    }

    private func consumeNavigationRequests() {
        if let sessionId = navigation.openSessionId {
            select(sessionId)
            compactColumn = .detail
            navigation.openSessionId = nil
            flashHighlight(sessionId)
        }
        if let sessionId = navigation.highlightSessionId {
            flashHighlight(sessionId)
            navigation.highlightSessionId = nil
        }
    }

    private func flashHighlight(_ sessionId: String) {
        highlightSessionId = sessionId
        Task {
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            if highlightSessionId == sessionId {
                highlightSessionId = nil
            }
        }
    }

    /// Count good sessions; reaching a milestone only arms the prompt (shown on return to the list).
    private func armReviewPrompt() {
        let goodIDs = catalog.entries.compactMap { entry -> String? in
            guard let stats = entry.stats,
                  ReviewPromptState.isGoodSession(manifest: entry.manifest, stats: stats) else { return nil }
            return entry.manifest.sessionId
        }
        var state = ReviewPromptStore.load()
        if state.record(goodSessionIDs: goodIDs) {
            WakeLog.debug(.ui, "review prompt armed good=\(state.countedSessionIDs.count) milestone=\(state.promptedMilestone)")
        }
        ReviewPromptStore.save(state)
    }

    /// Native review sheet right after the rider comes back from a session to the list.
    private func requestReviewIfPending() {
        guard didOpenSession else { return }
        var state = ReviewPromptStore.load()
        guard state.consumePending() else { return }
        ReviewPromptStore.save(state)
        if AppReleaseChannel.isTestFlight {
            WakeLog.debug(.ui, "review prompt skipped (TestFlight) good=\(state.countedSessionIDs.count)")
            return
        }
        WakeLog.debug(.ui, "review prompt requested good=\(state.countedSessionIDs.count) milestone=\(state.promptedMilestone)")
        #if !DEBUG
        requestReview()
        #endif
    }

    private func reloadCatalog() {
        catalog.reload(
            store: connectivity.store,
            acceptedSessionIDs: iCloud.logbookFilterIDs
        )
    }

    /// The inline title of the sidebar column (iPhone Duo, wide windows) sits 4 pt further in than `titleInset` assumes.
    private var titleInset: CGFloat { LogbookLayout.titleInset(layout, width: titleWidth) + (layout == .twoPane ? 4 : 0) }

    private func monthHeader(_ month: MonthGroup<SessionEntry>) -> some View {
        // The numbers sit under the month at accessibility sizes, where the two no longer share a line.
        AdaptiveStack(rowAlignment: .firstTextBaseline, columnAlignment: .leading, spacing: useAccessibilityLayout ? 2 : nil) {
            Text(LogbookFormatting.month(month.start))
                .font(.title3.bold())
                .foregroundStyle(Color.rpplText)
            if !useAccessibilityLayout { Spacer() }
            Text(LogbookFormatting.sessionsAndDistance(
                sessions: month.elements.count,
                meters: month.elements.reduce(0) { $0 + ($1.stats?.totalDistanceMeters ?? 0) }
            ))
                .font(.subheadline)
                .foregroundStyle(Color.rpplMuted)
        }
        .padding(.horizontal, titleInset)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }

    private var deleteConfirmationMessage: String {
        if iCloud.isSyncEnabled, iCloud.isICloudAvailable {
            return String(
                localized:
                    "Delete from This iPhone hides the session in Rppl here. Delete from iPhone and iCloud permanently removes it from all devices. This cannot be undone."
            )
        }
        return String(
            localized:
                "Permanently removes this session from Rppl on this iPhone. This cannot be undone."
        )
    }

    private func hideSessionFromLogbook(_ sessionId: String) {
        WakeLog.debug(.ui, "confirm hide \(sessionId.prefix(8))…")
        iCloud.hideSessionFromLogbook(sessionId)
        SessionCityResolver.shared.invalidate(sessionId: sessionId)
        reloadCatalog()
    }

    private func deleteSessionPermanently(_ sessionId: String) {
        WakeLog.debug(.ui, "confirm permanent delete \(sessionId.prefix(8))…")
        Task {
            do {
                try await iCloud.deleteSessionPermanently(sessionId)
                SessionCityResolver.shared.invalidate(sessionId: sessionId)
                PhoneWatchViewSync.pushViewDelete(sessionId: sessionId)
                WakeLog.debug(.store, "deleted session \(sessionId.prefix(8))…")
                reloadCatalog()
            } catch {
                presentDeleteError(error)
            }
        }
    }

    private func deleteSessionLocally(_ sessionId: String) {
        WakeLog.debug(.ui, "confirm local delete \(sessionId.prefix(8))…")
        do {
            try connectivity.store.deleteSession(sessionId: sessionId)
            SessionCityResolver.shared.invalidate(sessionId: sessionId)
            PhoneWatchViewSync.pushViewDelete(sessionId: sessionId)
            WakeLog.debug(.store, "deleted session \(sessionId.prefix(8))…")
            reloadCatalog()
        } catch {
            presentDeleteError(error)
        }
    }

    private func presentDeleteError(_ error: Error) {
        let description = error.localizedDescription.trimmingCharacters(in: .whitespacesAndNewlines)
        actionErrorText = description.isEmpty
            ? String(localized: "Something went wrong while deleting the session.")
            : description
        // Delete confirm alert still dismissing — defer so the error alert is not swallowed.
        Task { @MainActor in
            showActionError = true
        }
        WakeLog.error(.store, "delete session: \(error.localizedDescription)")
    }
}

extension SessionHighlight {
    var badgeIcon: String {
        switch self {
        case .longest: "clock.fill"
        case .mostWaterTime: "water.waves"
        case .mostLaps: "arrow.triangle.2.circlepath"
        case .highestRidePercentage: "chart.pie.fill"
        case .mostCalories: "flame.fill"
        case .longestSetEver: "ruler"
        case .mostSets: "square.stack.3d.up.fill"
        case .mostDistance: "map.fill"
        case .topSpeed: "gauge.with.dots.needle.67percent"
        case .laziest: "sofa.fill"
        case .coldest: "thermometer.snowflake"
        case .hottest: "sun.max.fill"
        case .windiest: "wind"
        case .rainiest: "cloud.rain.fill"
        case .iceBath: "snowflake"
        case .earlyBird: "sunrise.fill"
        case .nightOwl: "moon.stars.fill"
        }
    }

    var badgeTint: Color {
        switch self {
        case .longest: .orange
        case .mostWaterTime: .blue
        case .mostLaps: .purple
        case .highestRidePercentage: .green
        case .mostCalories: .red
        case .longestSetEver: .yellow
        case .mostSets: .pink
        case .mostDistance: .teal
        case .topSpeed: .purple
        case .laziest: .gray
        case .coldest: .cyan
        case .hottest: .orange
        case .windiest: .mint
        case .rainiest: .indigo
        case .iceBath: .blue
        case .earlyBird: .yellow
        case .nightOwl: .indigo
        }
    }
}

extension SetHighlight {
    var badgeIcon: String {
        switch self {
        case .longest: "ruler"
        case .longestTime: "clock.fill"
        case .shortest: "arrow.down.to.line"
        case .fastest: "bolt.fill"
        case .mostLaps: "arrow.triangle.2.circlepath"
        case .comeback: "arrow.counterclockwise"
        case .backToBack: "forward.fill"
        }
    }

    var badgeTint: Color {
        switch self {
        case .longest: .orange
        case .longestTime: .blue
        case .shortest: .gray
        case .fastest: .purple
        case .mostLaps: .pink
        case .comeback: .green
        case .backToBack: .teal
        }
    }
}

private struct SessionCard: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @AppStorage(AppSettingsKey.debugParkScene) private var parkSceneEnabled = false
    @State private var headerHeight: CGFloat = 0
    @State private var park: ParkScene?
    @State private var needsPark = false
    let entry: SessionEntry
    let store: SessionFileStore
    var isHighlighted = false
    /// Two-pane: the row whose session is open on the right.
    var isSelected = false
    var showsChevron = true

    private var useAccessibilityLayout: Bool {
        dynamicTypeSize.isAccessibilitySize
    }

    var body: some View {
        if parkSceneEnabled, entry.park != nil || ActivityCodes.isCableSport(entry.manifest.activityCode),
           let sky = SkyScene(manifest: entry.manifest, endedAt: entry.stats?.endedAt, place: place) {
            parkCard(sky)
        } else {
            tileCard
        }
    }

    private var tileCard: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .center, spacing: 12) {
                    activityIcon

                    VStack(alignment: .leading, spacing: 2) {
                        // Park name leads and wraps instead of truncating: it is how riders tell sessions apart.
                        // Without a known place the activity is the title.
                        let activity = ActivityCodes.localizedTitle(for: entry.manifest.activityCode)
                        Text(entry.cityName ?? activity)
                            .foregroundStyle(Color.rpplText)
                            .font(.headline)
                            .lineLimit(useAccessibilityLayout ? nil : 3)
                            .minimumScaleFactor(useAccessibilityLayout ? 1 : 0.75)
                            .fixedSize(horizontal: false, vertical: true)

                        sessionMeta
                            .foregroundStyle(RpplDesign.secondaryText)

                        if isManual { ManualBadge() }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }

                highlightChips

                Divider()
                    .overlay(Color.rpplFill)

                sessionStatsSummary
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            if showsChevron {
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(Color.rpplMuted)
                    .accessibilityHidden(true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .rpplTileChrome()
        .background(
            RoundedRectangle(cornerRadius: RpplDesign.tileCornerRadius, style: .continuous)
                .fill(isHighlighted || isSelected ? Color.rpplAccent.opacity(isSelected ? 0.2 : 0.12) : Color.clear)
        )
        .overlay {
            RoundedRectangle(cornerRadius: RpplDesign.tileCornerRadius, style: .continuous)
                .stroke(Color.rpplAccent, lineWidth: 2)
                .opacity(isSelected ? 1 : 0)
        }
        .modifier(SessionRowElement(isSelected: isSelected))
        .rpplAnimation(.easeOut(duration: 0.3), value: isHighlighted)
    }

    /// The card on the session's own park and weather: place and time above it, badges and numbers below. Same
    /// information as `tileCard`.
    private func parkCard(_ sky: SkyScene) -> some View {
        let parkHeight: CGFloat = dynamicTypeSize.hidesDecoration ? 40 : 150
        let shape = RoundedRectangle(cornerRadius: RpplDesign.tileCornerRadius, style: .continuous)
        return VStack(alignment: .leading, spacing: 0) {
            parkHeader
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { headerHeight = $0 }
            Color.clear.frame(height: parkHeight)
            VStack(alignment: .leading, spacing: 12) {
                highlightChips
                sessionStatsSummary
            }
        }
        .foregroundStyle(.white)
        .environment(\.isOnParkScene, true)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(RpplDesign.tilePadding)
        .background {
            if headerHeight > 0 {
                ParkSceneView(
                    sessionId: entry.id,
                    park: park,
                    sky: sky,
                    headerBottom: RpplDesign.tilePadding + headerHeight,
                    parkHeight: parkHeight,
                    stamp: { parkStamp(sky) },
                    needsPark: { needsPark = true }
                )
            }
        }
        .clipShape(shape)
        // The open part has no content of its own to tap.
        .contentShape(shape)
        .overlay {
            shape.strokeBorder(Color.rpplAccent, lineWidth: 3)
                .opacity(isSelected || isHighlighted ? 1 : 0)
        }
        .modifier(SessionRowElement(isSelected: isSelected))
        .rpplAnimation(.easeOut(duration: 0.3), value: isHighlighted)
        // Only when the stored picture of the card will not do: the lap means reading the whole session.
        .task(id: needsPark ? entry.id : nil) {
            guard needsPark, let place else { return }
            var lap: AverageLap?
            if !isManual, let sets = entry.stats?.sets {
                let store = store, sessionId = entry.id
                lap = await AverageLaps.shared.lap(sessionId: sessionId, sets: sets) {
                    try store.readLocationSamples(sessionId: sessionId)
                }
            }
            park = ParkScene(place: place, cables: entry.park?.cables ?? [], lap: lap, photos: ParkPhotos.centers)
        }
    }

    /// All the picture of the park card is made from: the lap follows from the sets.
    private func parkStamp(_ sky: SkyScene) -> String {
        "\(String(describing: place)) \(String(describing: entry.park?.cables)) \(sky) \(String(describing: entry.stats?.sets)) \(isManual) \(ParkPhotos.centers.count)"
    }

    private var parkHeader: some View {
        VStack(alignment: .leading, spacing: 4) {
            let activity = ActivityCodes.localizedTitle(for: entry.manifest.activityCode)
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text(entry.cityName ?? activity)
                    .font(.title3.bold())
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if showsChevron {
                    Image(systemName: "chevron.right")
                        .font(.footnote.weight(.semibold))
                        .accessibilityHidden(true)
                }
            }
            HStack(alignment: .top, spacing: 6) {
                WakeboardIcon()
                    .frame(width: 16, height: 16)
                    .accessibilityHidden(true)
                sessionMeta
            }
            if isManual { ManualBadge() }
        }
    }

    @ViewBuilder
    private var highlightChips: some View {
        if !entry.highlights.isEmpty {
            // At accessibility sizes every badge is a line of its own, so the card shows two and a count;
            // the session detail has them all.
            let shown = useAccessibilityLayout ? Array(entry.highlights.prefix(2)) : entry.highlights
            FlowLayout(spacing: 6) {
                ForEach(shown, id: \.rawValue) { highlight in
                    HighlightChip(highlight)
                }
                if shown.count < entry.highlights.count {
                    ParkChip(text: "+\(entry.highlights.count - shown.count)", tint: Color.rpplMuted)
                }
            }
        }
    }

    @ViewBuilder
    private var sessionMeta: some View {
        if useAccessibilityLayout {
            // Activity, date, time and duration each on a line: the joined line truncated at these sizes.
            VStack(alignment: .leading, spacing: 2) {
                ForEach(sessionMetaParts, id: \.self) { Text($0) }
            }
            .font(.footnote)
            .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            // When it does not fit on one line, the activity gets its own.
            ViewThatFits(in: .horizontal) {
                Text(sessionMetaParts.joined(separator: " · "))
                    .lineLimit(1)
                VStack(alignment: .leading, spacing: 2) {
                    Text(sessionMetaParts[0])
                    Text(sessionMetaParts.dropFirst().joined(separator: " · "))
                        .lineLimit(2)
                        .minimumScaleFactor(0.85)
                }
            }
            .font(.footnote)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var activityIcon: some View {
        WakeboardIcon()
            .foregroundStyle(MetricKind.riding.tint)
            .frame(width: 20, height: 20)
            .frame(width: 36, height: 36)
            .background(
                MetricKind.riding.tint.opacity(0.16),
                in: .rect(cornerRadius: 10, style: .continuous)
            )
            .accessibilityHidden(true)
    }

    /// The activity leads, unless it already is the title.
    private var sessionMetaParts: [String] {
        let date = LogbookFormatting.sessionDate(entry.manifest.startedAt)
        let range = LogbookFormatting.sessionTimeRange(
            start: entry.manifest.startedAt,
            end: entry.manifest.endedAt ?? entry.stats?.endedAt
        )
        let activity = entry.cityName == nil ? [] : [ActivityCodes.localizedTitle(for: entry.manifest.activityCode)]
        return activity + [date, range, durationText]
    }

    private var durationText: String {
        guard let stats = entry.stats else { return "-" }
        // Whole minutes: the detail has the seconds.
        let duration = stats.totalDuration
        return LogbookFormatting.duration(duration < 60 ? duration : (duration / 60).rounded() * 60)
    }

    private var isManual: Bool { entry.manifest.manual != nil }

    private var place: ParkCoordinate? { entry.manifest.manual?.location ?? entry.center ?? entry.park?.location }

    /// A manual session without a cable length has no distance to show.
    private var showsDistance: Bool { !isManual || (entry.stats?.totalDistanceMeters ?? 0) > 0 }

    private var distanceText: String {
        guard let stats = entry.stats else { return "-" }
        return isManual
            ? DistanceFormat.approximateKilometers(stats.totalDistanceMeters)
            : DistanceFormat.kilometers(stats.totalDistanceMeters)
    }

    private var setsText: String {
        guard let stats = entry.stats else { return "—" }
        return stats.knownSetCount.map(LogbookFormatting.setCount) ?? LogbookFormatting.unknownCount
    }

    private var lapsText: String {
        guard let stats = entry.stats else { return "—" }
        return stats.knownLapCount.map(LogbookFormatting.lapCount) ?? LogbookFormatting.unknownCount
    }

    @ViewBuilder
    private var sessionStatsSummary: some View {
        if useAccessibilityLayout {
            VStack(alignment: .leading, spacing: 8) {
                if showsDistance { StatChip(metric: .distance, value: distanceText) }
                StatChip(metric: .sets, value: setsText)
                StatChip(metric: .laps, value: lapsText)
            }
        } else {
            ViewThatFits(in: .horizontal) {
                statsRow(includeDistance: true, includeLaps: true)
                statsRow(includeDistance: true, includeLaps: false)
                statsRow(includeDistance: false, includeLaps: false)
            }
        }
    }

    private func statsRow(includeDistance: Bool, includeLaps: Bool) -> some View {
        HStack(spacing: 16) {
            if includeDistance, showsDistance {
                StatChip(metric: .distance, value: distanceText)
            }
            StatChip(metric: .sets, value: setsText)
            if includeLaps {
                StatChip(metric: .laps, value: lapsText)
            }
        }
    }
}

/// One element that opens the session, as the NavigationLink row was; a selection row alone reads
/// as loose texts to VoiceOver and to UI tests.
private struct SessionRowElement: ViewModifier {
    let isSelected: Bool

    func body(content: Content) -> some View {
        content
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }
}

#Preview {
    LogbookView(navigation: .constant(LogbookNavigationRequest()), catalog: SessionCatalog())
}
