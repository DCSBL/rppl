import SwiftUI
import Charts
import MapKit
import RpplCore

enum LogbookSessionDetailSource: Equatable {
    case store(sessionId: String)
    /// Bundled Share export — viewed in memory only; not written to the phone store.
    case bundledExample
}

struct LogbookSessionDetailView: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let source: LogbookSessionDetailSource
    var store: SessionFileStore?
    /// Root of the split view's detail column: nothing to go back to.
    private var isEmbeddedInSplit = false
    /// The bar buttons of iPhone Duo stand in a trailing safe area the leading side does not have (as in `DetailMargins`).
    @State private var hasTrailingBar = false

    private static let setMapPointBudget = 200

    @State private var manifest: SessionManifest?
    @State private var showsMissingCaloriesInfo = false
    @State private var sessionStats: SessionStats?
    @State private var setTracks: [SessionSetTrack] = []
    @State private var soloSetIndex: Int?
    @State private var sessionMapTrackData: SessionMapTrackData?
    @State private var allLocations: [LocationSample] = []
    @State private var setTelemetry: [Int: SetTelemetry] = [:]
    @State private var mapFrame: MapTrackFrame?
    @State private var parks: [Park] = []
    @State private var tracksLoading = false
    @State private var cityName: String?
    @State private var loadPhase: LoadPhase = .loading
    /// Bumped to read the session again (after an edit). The load runs in `loadTask`, which outlives the
    /// view appearing and disappearing: a load tied to `.task` was cancelled when a park was pushed on top
    /// and, on a folded layout, not always restarted on the way back, leaving "Loading session…" up.
    @State private var reloadToken = 0
    @State private var loadTask: Task<Void, Never>?
    @State private var loadingToken: Int?
    /// The token whose load ran to the end, tracks and city included; nil until then.
    @State private var loadedToken: Int?
    @State private var errorText: String?
    @State private var showExportError = false
    @State private var exportErrorText: String?
    @State private var exportURL: URL?
    @State private var isExporting = false
    @State private var exportTask: Task<Void, Never>?
    @State private var showExportExplainer = false
    @State private var exportPurpose: ExportPurpose = .share
    @State private var pendingMail: SessionMail?
    @State private var weatherAttribution = WeatherAttributionProvider.shared
    @State private var connectivity = PhoneConnectivityService.shared
    @State private var showEditor = false
    @State private var showShareWithRppl = false
    @Environment(\.dismiss) private var dismiss
    @State private var flagDraft = SetFlagDraft(saved: nil)
    @State private var customFlags = UserDefaults.standard.stringArray(forKey: AppSettingsKey.customSetFlags) ?? []
    @State private var isEditingFlags = false
    @State private var showsDiscardDialog = false
    @State private var flagSaveError: String?
    @AppStorage(AppSettingsKey.didUnderstandExport) private var didUnderstandExport = false
    @AppStorage(AppSettingsKey.debugSetCharts) private var setChartsEnabled = false
    @AppStorage(AppSettingsKey.debugSetFlags) private var flagsEnabled = false
    /// Height of the text above the park; 0 until it is laid out.
    @State private var skyHeaderHeight: CGFloat = 0
    @State private var isTitleScrolledAway = false
    @State private var isLoadingSlow = false
    @State private var parkScene: ParkScene?
    /// What moves the park behind the screen; the bar hides its own buttons while the park is in front.
    @State private var parkMotion = ParkMotion()
    /// Peak g around each set end, by set index (needs the motion stream).
    @State private var setImpacts: [Int: Double] = [:]
    /// Walking and swimming: built from GPS when the sidecar predates the swum distance.
    @State private var walkData: WalkTrackData?

    private nonisolated enum ExportPurpose: Sendable {
        case share
        case mail
    }

    private enum LoadPhase: Equatable {
        case loading
        case ready
        case failed
    }

    init(sessionId: String, store: SessionFileStore) {
        self.source = .store(sessionId: sessionId)
        self.store = store
    }

    init(source: LogbookSessionDetailSource) {
        self.source = source
        self.store = nil
    }

    func embeddedInSplit(_ embedded: Bool = true) -> Self {
        var copy = self
        copy.isEmbeddedInSplit = embedded
        return copy
    }

    /// Typed in by hand: no map, speed, riding, calories or set list, and it can be edited.
    private var isManual: Bool { manifest?.manual != nil }

    /// Changes when a station lookup for a past session should (re)run; `nil` until all inputs are loaded.
    private var waterEstimateKey: String? {
        guard loadPhase == .ready, !parks.isEmpty, let manifest else { return nil }
        return "\(manifest.sessionId)|\(manifest.startedAt)|\(String(describing: manifest.endedAt))|\(matchedPark?.id ?? "")"
    }

    /// Flags can be edited (debug toggle on) on a stored session that has sets to flag.
    private var canEditFlags: Bool {
        guard flagsEnabled, case .store = source, loadPhase == .ready else { return false }
        return isManual || sessionStats?.sets.isEmpty == false
    }

    private var allowsExport: Bool {
        if case .store = source { return true }
        return false
    }

    /// A session with a map of its own: a manual one has none and keeps the card layout.
    private var showsImmersiveMap: Bool { !isManual }

    /// The weather of the park behind the whole screen; nil without stored weather or a place.
    private var skyScene: SkyScene? {
        guard loadPhase == .ready, let manifest,
              matchedPark != nil || ActivityCodes.isCableSport(manifest.activityCode) else { return nil }
        return SkyScene(manifest: manifest, endedAt: sessionStats?.endedAt, place: place)
    }

    private var place: ParkCoordinate? {
        manifest?.manual?.location
            ?? mapFrame.map { ParkCoordinate(lat: $0.centerLatitude, lon: $0.centerLongitude) }
            ?? matchedPark?.location
    }

    private var storedSessionId: String? {
        if case .store(let sessionId) = source { return sessionId }
        return nil
    }

    private var parkHeight: CGFloat { dynamicTypeSize.hidesDecoration ? 40 : 220 }

    var body: some View {
        detailContainer
            .background(RpplBackdrop())
            .confirmationDialog("Discard changes?", isPresented: $showsDiscardDialog, titleVisibility: .visible) {
                Button("Discard changes", role: .destructive) { endFlagEditing() }
                Button("Keep editing", role: .cancel) {}
            }
            .alert("Could not save flags", isPresented: Binding(get: { flagSaveError != nil }, set: { if !$0 { flagSaveError = nil } })) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(flagSaveError ?? "")
            }
            .task { await loadParks() }
            .task(id: waterEstimateKey) {
                guard waterEstimateKey != nil, let store, let manifest, let sessionStats else { return }
                if let estimate = await SessionWaterEstimate.fetchIfNeeded(
                    store: store, manifest: manifest, stats: sessionStats, park: matchedPark
                ) {
                    self.manifest?.waterTemperatureEstimate = estimate
                }
            }
            .onDisappear { cancelExport() }
            .toolbar {
                if isEditingFlags {
                    ToolbarItem(placement: .topBarLeading) {
                        Button("Discard", systemImage: "xmark") {
                            if flagDraft.isDirty { showsDiscardDialog = true } else { endFlagEditing() }
                        }
                        .labelStyle(.iconOnly)
                    }
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("Done") { if saveFlags() { isEditingFlags = false } }
                    }
                } else if !parkMotion.isImmersed {
                    if isManual, case .store = source, loadPhase == .ready {
                        ToolbarItem(placement: .topBarTrailing) {
                            Button("Edit session details", systemImage: "pencil") { showEditor = true }
                                .labelStyle(.iconOnly)
                        }
                    }
                    if canEditFlags {
                        ToolbarItem(placement: .topBarTrailing) {
                            Button("Edit flags", systemImage: isManual ? "flag" : "pencil") { beginFlagEditing() }
                                .labelStyle(.iconOnly)
                        }
                    }
                    if showsShare {
                        ToolbarItem(placement: .topBarTrailing) {
                            // Stays the same button while the file is written: swapping in a spinner made the
                            // bar re-layout (a flicker) on the first share, the only one that writes the file.
                            Button("Share", systemImage: "square.and.arrow.up", action: shareTapped)
                                .labelStyle(.iconOnly)
                                .disabled(isExporting)
                        }
                    }
                }
            }
            .navigationBarBackButtonHidden(isEditingFlags || parkMotion.isImmersed)
            .alert("Share with Rppl?", isPresented: $showShareWithRppl) {
                Button("Share with Rppl") { requestExport(.mail) }
                Button("Other app or file") { requestExport(.share) }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Rppl can send this session to the developers. Otherwise pick any app.")
            }
            .alert(
                "Export session?",
                isPresented: $showExportExplainer
            ) {
                Button("Understood") {
                    didUnderstandExport = true
                    startExport(exportPurpose)
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Exports the full session file: raw sensor data, nothing filtered or anonymized.")
            }
            .sheet(isPresented: $showEditor) {
                if case .store(let sessionId) = source {
                    ManualSessionEditorView(editing: sessionId, onSaved: { _ in reload() })
                }
            }
            .onChange(of: connectivity.sessionsRevision) { _, _ in
                if isManual { reload() }
            }
            .sheet(item: $pendingMail) { mail in
                SessionMailComposer(mail: mail) { pendingMail = nil }
            }
            .alert(
                "Could not export",
                isPresented: $showExportError,
                presenting: exportErrorText
            ) { _ in
                Button("OK", role: .cancel) {}
            } message: { message in
                Text(message)
            }
    }

    @ViewBuilder
    private var detailContainer: some View {
        let skyScene = skyScene
        // Also while loading, so the scroll view is not rebuilt once the session is there.
        if skyScene != nil || loadPhase == .loading {
            ParkSceneScaffold(
                sessionId: storedSessionId ?? manifest?.sessionId ?? "", sky: skyScene, park: parkScene,
                headerHeight: skyHeaderHeight, parkHeight: parkHeight, title: isTitleScrolledAway ? placeTitle : nil,
                motion: parkMotion
            ) {
                detailScroll(metrics: nil, isOnPark: skyScene != nil)
                    .environment(\.isOnParkScene, skyScene != nil)
            }
        } else if showsImmersiveMap {
            ImmersiveMapScaffold { metrics in
                immersiveMapContent(metrics)
            } content: { metrics in
                detailScroll(metrics: metrics)
            }
        } else {
            detailScroll(metrics: nil)
        }
    }

    private func detailScroll(metrics: ImmersiveMapMetrics?, isOnPark: Bool = false) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                switch loadPhase {
                case .loading:
                    ProgressView("Loading session…")
                        .frame(maxWidth: .infinity, minHeight: 240)
                        .opacity(isLoadingSlow ? 1 : 0)
                        .task {
                            // Most sessions are there sooner: no text that flashes by.
                            try? await Task.sleep(for: .milliseconds(400))
                            withRpplAnimation(.easeOut(duration: 0.2)) { isLoadingSlow = true }
                        }
                case .failed:
                    ContentUnavailableView(
                        "Could not load session",
                        systemImage: "exclamationmark.triangle",
                        description: Text(errorText ?? String(localized: "Try again later."))
                    )
                    .frame(minHeight: 240)
                case .ready:
                    if isOnPark {
                        parkHeader
                    } else if let metrics {
                        immersiveMapSpacer(metrics)
                        immersiveTitleBlock
                    } else if isManual {
                        ManualBadge().frame(maxWidth: .infinity, alignment: .leading)
                        parkFallbackMap
                    } else {
                        sessionMap
                    }
                    // The tiles slide down when the park comes forward.
                    Group {
                        parkLink
                            .disabled(isEditingFlags)
                        sessionStatsCard
                        if isOnPark {
                            // The park is already up there.
                            if isManual { parkFallbackMap } else { sessionMap }
                        }
                        if isManual { manualSetsSection } else { setsSection }
                    }
                    .parkSlidesDown()
                }
            }
            .padding(.bottom, 24)
            .readableWidth()
        }
        .detailMargins(isEmbeddedInSplit ? LogbookLayout.wideInset : LogbookLayout.horizontalInset)
        .onGeometryChange(for: Bool.self) { proxy in
            proxy.safeAreaInsets.trailing > proxy.safeAreaInsets.leading + 20
        } action: { hasTrailingBar = $0 }
        // UI tests find the open session by its park (RpplSplitNavigationTests).
        .accessibilityIdentifier("session-detail-\(manifest?.parkId ?? "loading")")
        .navigationTitle(barTitle(isOnPark: isOnPark))
        .navigationBarTitleDisplayMode(.inline)
        .tint(Color.rpplAccent)
        .onAppear { startLoadIfNeeded() }
        .onChange(of: reloadToken) { _, _ in startLoadIfNeeded() }
        // A session opened right at launch (a widget tap) can be looked up in the phone's local root before
        // the store is moved to its iCloud root, or before the copy into it finished. Read it again once
        // the store changes instead of leaving "Session not found" up.
        .onChange(of: connectivity.sessionsRevision) { _, _ in retryAfterStoreChange() }
        .onChange(of: store?.rootURL) { _, _ in retryAfterStoreChange() }
        .onChange(of: customFlags) { _, flags in UserDefaults.standard.set(flags, forKey: AppSettingsKey.customSetFlags) }
    }

    /// The date is in the title block under the map; a bar title over the map would sit on it. `ParkSceneScaffold`
    /// has a title of its own, and nothing flashes there while the session loads.
    private func barTitle(isOnPark: Bool) -> String {
        if isOnPark || loadPhase == .loading { return "" }
        return showsImmersiveMap && loadPhase == .ready ? "" : navigationTitle
    }

    private var navigationTitle: String {
        if case .bundledExample = source {
            return ActivityCodes.localizedTitle(for: manifest?.activityCode ?? "Example session")
        }
        guard let manifest else { return String(localized: "Session") }
        return LogbookFormatting.sessionDate(manifest.startedAt)
    }

    private var displayedMaxSpeedKmh: Double? {
        guard let stats = sessionStats else { return nil }
        return stats.maxSpeedKmh
            ?? SessionLocationHelpers.peakSpeedKmh(sets: stats.sets, locations: allLocations)
    }

    private var displayedCableSpeedKmh: Double? {
        guard let stats = sessionStats else { return nil }
        return stats.cableSpeedKmh
            ?? CableSpeedEstimator.cableSpeedKmh(
                setWindows: stats.sets.map { (start: $0.startedAt, end: $0.endedAt) },
                locations: allLocations
            )
    }

    private var walkedMeters: Double? {
        sessionStats?.walkedMeters ?? walkData?.walkedMeters
    }

    private var swumMeters: Double? {
        sessionStats?.swumMeters ?? walkData?.swumMeters
    }

    private var fallMarkers: [SessionFallMarker] {
        guard let sessionMapTrackData, let stats = sessionStats else { return [] }
        return SessionFallMarker.markers(mapData: sessionMapTrackData, sets: stats.sets, impacts: setImpacts)
    }

    @ViewBuilder
    private var sessionMap: some View {
        if sessionMapTrackData == nil, mapFrame == nil {
            if !tracksLoading, let matchedPark {
                parkMap(matchedPark)
            } else {
                mapPlaceholder(
                    tracksLoading
                        ? "Loading GPS…"
                        : (sessionStats?.sets.isEmpty == false ? "No set GPS" : "No GPS track")
                )
            }
        } else if let sessionMapTrackData {
            ZStack(alignment: .topLeading) {
                SessionMapView(
                    sessionMapData: sessionMapTrackData,
                    rendering: sessionRendering,
                    allowsInteraction: false,
                    preferredFrame: mapFrame,
                    cableOverlays: cableOverlays,
                    fallMarkers: fallMarkers
                )
                .allowsHitTesting(false)

                NavigationLink {
                    SessionMapFullscreenView(
                        sessionMapData: sessionMapTrackData,
                        rendering: sessionRendering,
                        title: navigationTitle,
                        preferredFrame: mapFrame,
                        cableOverlays: cableOverlays,
                        fallMarkers: fallMarkers
                    )
                } label: {
                    Color.clear
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            .frame(height: 300)
            .clipShape(.rect(cornerRadius: LogbookLayout.cardCornerRadius))
            .containerShape(.rect(cornerRadius: LogbookLayout.cardCornerRadius))
            .accessibilityElement(children: .ignore)
            .accessibilityAddTraits(.isButton)
            .accessibilityLabel(String(localized: "Session map"))
            .accessibilityHint(String(localized: "Shows full-screen map"))
            .overlay(alignment: .center) {
                if tracksLoading, !sessionMapTrackData.hasRenderableTrack {
                    ProgressView()
                        .padding(12)
                        .background(.ultraThinMaterial, in: Capsule())
                }
            }
        } else {
            mapPlaceholder("No GPS track")
        }
    }

    // MARK: Immersive map (debug)

    private var mapPlaceholderKey: LocalizedStringKey {
        tracksLoading
            ? "Loading GPS…"
            : (sessionStats?.sets.isEmpty == false ? "No set GPS" : "No GPS track")
    }

    /// The map behind the scroll view (`ImmersiveMapScaffold`): the same maps as `sessionMap`, without card chrome.
    @ViewBuilder
    private func immersiveMapContent(_ metrics: ImmersiveMapMetrics) -> some View {
        if loadPhase == .ready, !isManual {
            if let sessionMapTrackData {
                SessionMapView(
                    sessionMapData: sessionMapTrackData,
                    rendering: sessionRendering,
                    allowsInteraction: false,
                    preferredFrame: mapFrame,
                    cableOverlays: cableOverlays,
                    fallMarkers: fallMarkers
                )
                .fixedViewport(metrics.fitViewport)
                .allowsHitTesting(false)
                .overlay {
                    if tracksLoading, !sessionMapTrackData.hasRenderableTrack {
                        ProgressView()
                            .padding(12)
                            .background(.ultraThinMaterial, in: Capsule())
                    }
                }
            } else if mapFrame == nil, !tracksLoading, let matchedPark {
                SessionParkMapView(park: matchedPark, cableOverlays: cableOverlays)
                    .allowsHitTesting(false)
            } else {
                Text(mapPlaceholderKey)
                    .font(.subheadline)
                    .foregroundStyle(Color.rpplMuted)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color.rpplFill)
            }
        } else {
            Color.clear
        }
    }

    /// Empty room for the map at the top of the scroll content; tapping it opens the full-screen map.
    @ViewBuilder
    private func immersiveMapSpacer(_ metrics: ImmersiveMapMetrics) -> some View {
        if loadPhase == .ready, let sessionMapTrackData {
            NavigationLink {
                SessionMapFullscreenView(
                    sessionMapData: sessionMapTrackData,
                    rendering: sessionRendering,
                    title: navigationTitle,
                    preferredFrame: mapFrame,
                    cableOverlays: cableOverlays,
                    fallMarkers: fallMarkers
                )
            } label: {
                Color.clear
                    .frame(maxWidth: .infinity)
                    .frame(height: metrics.spacerHeight)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(String(localized: "Session map"))
            .accessibilityHint(String(localized: "Shows full-screen map"))
        } else {
            Color.clear.frame(height: metrics.spacerHeight)
        }
    }

    private var placeTitle: String {
        cityName ?? matchedPark?.compactName ?? ActivityCodes.localizedTitle(for: manifest?.activityCode)
    }

    /// The title block, then the open space the park shows in.
    private var parkHeader: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 8) {
                if isManual { ManualBadge() }
                immersiveTitleBlock
            }
            .padding(.top, 8)
            // On iPhone Duo, unfolded, the cards sit 8 pt from the divider; the loose header text gets the 16 pt of
            // the title inset on top, so it lines up with the text inside the cards.
            .padding(.leading, isEmbeddedInSplit && hasTrailingBar ? 16 : 0)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { skyHeaderHeight = $0 }
            .onGeometryChange(for: Bool.self) { proxy in
                // The place has left the top of the screen, whatever the text size.
                proxy.frame(in: .scrollView).minY < -proxy.size.height * 0.4
            } action: { isTitleScrolledAway = $0 }
            .parkSlidesUp()
            // The stack's own spacing follows the gap.
            Color.clear.frame(height: parkHeight - 20).parkTurnArea()
        }
    }

    /// Part of the session load, not a `.task` of the view: from the second session on SwiftUI cancels those while the
    /// screen slides in and never starts them again, which left every later session without its park.
    private func loadParkScene() async {
        guard let manifest else { return }
        if parks.isEmpty { await loadParks() }
        guard let place else { return }
        let locations = allLocations, cables = matchedPark?.cables ?? []
        var lap: AverageLap?
        if !locations.isEmpty, let sessionStats {
            lap = await AverageLaps.shared.lap(sessionId: manifest.sessionId, sets: sessionStats.sets) { locations }
        }
        parkScene = ParkScene(place: place, cables: cables, lap: lap, photos: ParkPhotos.centers)
    }

    /// One line on the park scene; captions stay for VoiceOver.
    @ViewBuilder
    private func weatherChip(_ metric: MetricKind, value: String, caption: LocalizedStringKey) -> some View {
        if skyScene == nil {
            StatChip(metric: metric, value: value, caption: caption)
        } else {
            StatChip(metric: metric, value: value)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text(caption))
                .accessibilityValue(value)
        }
    }

    /// Location, activity, sets and laps, time and weather, in normal flow right under the map.
    @ViewBuilder
    private var immersiveTitleBlock: some View {
        if let manifest, let stats = sessionStats {
            let titleColor = skyScene == nil ? Color.rpplText : .white
            let detailColor = skyScene == nil ? RpplDesign.secondaryText : .white
            VStack(alignment: .leading, spacing: 8) {
                // The place leads: it is how riders tell sessions apart. Without a known place the activity is the title.
                let activity = ActivityCodes.localizedTitle(for: manifest.activityCode)
                if let place = cityName ?? matchedPark?.compactName {
                    Text(activity)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(detailColor)
                    Text(place)
                        .font(.largeTitle.bold())
                        .foregroundStyle(titleColor)
                        .accessibilityIdentifier("session-title")
                } else {
                    Text(activity)
                        .font(.largeTitle.bold())
                        .foregroundStyle(titleColor)
                        .accessibilityIdentifier("session-title")
                }
                AdaptiveStack(rowAlignment: .firstTextBaseline, spacing: dynamicTypeSize.isAccessibilitySize ? 8 : 20) {
                    MetricValue(LogbookFormatting.countValue(stats.knownSetCount), caption: "Sets")
                    StatChip(metric: .laps, value: LogbookFormatting.countValue(stats.knownLapCount), caption: "Laps")
                }
                Text(verbatim: "\(manifest.startedAt.formatted(date: .long, time: .omitted)), \(LogbookFormatting.sessionTimeRange(start: manifest.startedAt, end: manifest.endedAt ?? stats.endedAt))")
                    .font(.subheadline)
                    .foregroundStyle(detailColor)
                if let weather = manifest.weather {
                    FlowLayout(spacing: 16) {
                        weatherChip(.air, value: TemperatureFormat.celsius(weather.temperatureCelsius), caption: "Air temperature")
                        weatherChip(.humidity, value: LogbookFormatting.humidityPercent(weather.humidityPercent), caption: "Humidity")
                        if let windSpeedKmh = weather.windSpeedKmh, let windDirectionDegrees = weather.windDirectionDegrees {
                            weatherChip(
                                .wind,
                                value: LogbookFormatting.windSummary(kmh: windSpeedKmh, directionDegrees: windDirectionDegrees),
                                caption: "Wind"
                            )
                        }
                        if let visibility = weather.poorVisibilityMeters {
                            weatherChip(.visibility, value: LogbookFormatting.visibility(visibility), caption: "Visibility")
                        }
                    }
                }
                if manifest.weather != nil {
                    AppleWeatherAttribution(info: weatherAttribution.info)
                        .task { await weatherAttribution.loadIfNeeded() }
                }
                if skyScene != nil, let credit = ParkPhotos.credit(for: matchedPark) {
                    Link(destination: credit.license) {
                        Text("Aerial photo, edited: \(credit.owner)").multilineTextAlignment(.leading)
                    }
                    .font(.caption2)
                    .foregroundStyle(.white)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    /// Manual sessions have no GPS: show the park they were typed in for, when one is set.
    @ViewBuilder
    private var parkFallbackMap: some View {
        if let matchedPark { parkMap(matchedPark) }
    }

    private func parkMap(_ park: Park) -> some View {
        SessionParkMapView(park: park, cableOverlays: cableOverlays)
            .frame(height: 300)
            .clipShape(.rect(cornerRadius: LogbookLayout.cardCornerRadius))
    }

    /// Manual park pick: stored as `manual`, so auto-matching never overrides it.
    private var parkSelection: Binding<String?> {
        Binding(
            get: { manifest?.parkId },
            set: { newId in
                guard let store, let sessionId = manifest?.sessionId else { return }
                let park = parks.first { $0.id == newId }
                Task {
                    try? await StoreIO.runOffMain {
                        try store.setManualPark(park, sessionId: sessionId)
                    }
                    manifest = try? store.readManifest(sessionId: sessionId)
                    cityName = park?.compactName
                    PhoneWatchViewSync.pushViewUpdate(store: store, sessionId: sessionId)
                    if park == nil {
                        let peek = try? store.peekLocationSamples(sessionId: sessionId)
                        cityName = await SessionCityResolver.shared.cityName(
                            sessionId: sessionId,
                            locations: peek ?? []
                        )
                        if let cityName {
                            try? store.updateDerivedCityName(cityName, sessionId: sessionId)
                        }
                    }
                }
            }
        )
    }

    /// Park this session's track sits in, matched on the derived map frame center.
    private var matchedPark: Park? {
        if let parkId = manifest?.parkId { return parks.first { $0.id == parkId } }
        if manifest?.parkIdSource == SessionParkSource.manual { return nil }
        guard let mapFrame else { return nil }
        let center = ParkCoordinate(lat: mapFrame.centerLatitude, lon: mapFrame.centerLongitude)
        return ParkListing.nearest(to: center, in: parks)
    }

    private var cableOverlays: [[CLLocationCoordinate2D]] {
        (matchedPark?.cables ?? []).compactMap { cable in
            var coordinates = (cable.points ?? []).map {
                CLLocationCoordinate2D(latitude: $0.lat, longitude: $0.lon)
            }
            guard coordinates.count >= 2 else { return nil }
            if cable.direction?.isLoop == true, let first = coordinates.first { coordinates.append(first) }
            return coordinates
        }
    }

    @ViewBuilder
    private var parkLink: some View {
        if let park = matchedPark {
            NavigationLink {
                ParkDetailContainer(park: park)
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: MetricKind.park.systemImage)
                        .foregroundStyle(MetricKind.park.tint)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(park.compactName)
                            .font(.headline)
                            .foregroundStyle(Color.rpplText)
                        Text("View park")
                            .font(.caption)
                            .foregroundStyle(Color.rpplMuted)
                    }
                    Spacer(minLength: 8)
                    Image(systemName: "chevron.right")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(Color.rpplMuted)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .rpplTileChrome()
            }
            .buttonStyle(.plain)
        }
    }

    private var sessionRendering: SessionMapRendering {
        SessionMapRendering(setTracks: setTracks, soloSetIndex: soloSetIndex)
    }

    @ViewBuilder
    private var sessionStatsCard: some View {
        if let stats = sessionStats {
            VStack(alignment: .leading, spacing: RpplDesign.tileSpacing) {
                if let manifest {
                    sessionInfoTile(manifest: manifest, stats: stats)
                    setsTile(stats, start: manifest.startedAt, end: manifest.endedAt ?? stats.endedAt)
                }

                InfoTileGrid {
                    if !isManual {
                        speedTile(stats)
                        ridingTile(stats)
                    }
                    distanceTile(stats)
                    if let wait = DockWaitStats.summary(sets: stats.sets) {
                        dockWaitTile(wait, gaps: DockWaitStats.gaps(sets: stats.sets))
                    }
                    if !isManual, let walked = walkedMeters {
                        onFootTile(walked: walked, swum: swumMeters)
                    }
                    if !stats.sets.isEmpty {
                        fallsTile(stats)
                    }
                    let measured = stats.waterTemperatureRangeCelsius.map { LogbookFormatting.waterTemperatureRange($0) }
                        ?? stats.averageWaterTemperatureCelsius.map { TemperatureFormat.celsius($0) }
                    if let estimate = manifest?.waterTemperatureEstimate, measured == nil {
                        InfoTile("Water temperature", metric: .water) {
                            MetricValue(LogbookFormatting.estimatedWaterTemperature(estimate.celsius))
                            Text(LogbookFormatting.waterEstimateSource(estimate))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    } else if stats.waterTemperatureAvailable {
                        InfoTile("Water temperature", metric: .water) {
                            // A wide spread means we can't tell which reading is right (Watch under the
                            // suit vs on top), so show low–high instead of a single value.
                            MetricValue(measured ?? TemperatureFormat.placeholder)
                        }
                    }
                    if let weather = manifest?.weather {
                        InfoTile("Air temperature", metric: .air) {
                            MetricValue(TemperatureFormat.celsius(weather.temperatureCelsius))
                            StatChip(
                                metric: .humidity,
                                value: LogbookFormatting.humidityPercent(weather.humidityPercent),
                                caption: "Humidity"
                            )
                            if let windSpeedKmh = weather.windSpeedKmh, let windDirectionDegrees = weather.windDirectionDegrees {
                                StatChip(
                                    metric: .wind,
                                    value: LogbookFormatting.windSummary(kmh: windSpeedKmh, directionDegrees: windDirectionDegrees),
                                    caption: "Wind"
                                )
                            }
                            if let precipitation = weather.precipitationMmPerHour, precipitation > 0 {
                                StatChip(
                                    metric: .precipitation,
                                    value: LogbookFormatting.precipitation(precipitation),
                                    caption: "Precipitation"
                                )
                            }
                            if let visibility = weather.poorVisibilityMeters {
                                StatChip(metric: .visibility, value: LogbookFormatting.visibility(visibility), caption: "Visibility")
                            }
                            AppleWeatherAttribution(info: weatherAttribution.info)
                                .task { await weatherAttribution.loadIfNeeded() }
                        }
                    }
                    if !isManual { energyTile(stats) }
                }
            }
        }
    }

    private func sessionInfoTile(manifest: SessionManifest, stats: SessionStats) -> some View {
        InfoTile("Session", metric: .duration) {
            infoRow("Time") {
                Text(
                    LogbookFormatting.sessionTimeRange(
                        start: manifest.startedAt,
                        end: manifest.endedAt ?? stats.endedAt
                    )
                )
                .multilineTextAlignment(dynamicTypeSize.isAccessibilitySize ? .leading : .trailing)
            }

            infoRow("Location") {
                if isManual {
                    Text(cityName ?? "-")
                } else {
                    Menu {
                        Picker("Park", selection: parkSelection) {
                            Text("No park").tag(String?.none)
                            ForEach(parks) { park in
                                Text(park.name).tag(String?.some(park.id))
                            }
                        }
                    } label: {
                        Text(cityName ?? "-")
                    }
                }
            }
        }
        .foregroundStyle(Color.rpplText)
    }

    /// Label and value on one line, as `LabeledContent`; label over value at accessibility sizes.
    @ViewBuilder
    private func infoRow<Value: View>(_ label: LocalizedStringKey, @ViewBuilder value: () -> Value) -> some View {
        if dynamicTypeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 2) {
                Text(label)
                    .font(.caption)
                    .foregroundStyle(RpplDesign.secondaryText)
                value()
            }
        } else {
            LabeledContent(label, content: value)
        }
    }

    private func speedTile(_ stats: SessionStats) -> some View {
        InfoTile("Speed", metric: .speed) {
            MetricValue(
                displayedMaxSpeedKmh.map { DistanceFormat.kilometersPerHour($0) } ?? "-",
                caption: "Max speed"
            )
            if dynamicTypeSize.hidesDecoration, let cable = displayedCableSpeedKmh {
                StatChip(metric: .speed, value: DistanceFormat.kilometersPerHour(cable), caption: "Cable speed")
            } else if let max = displayedMaxSpeedKmh, let cable = displayedCableSpeedKmh, max > 0 {
                // Names the bar and shows the exact cable speed it plots, then 0/max ticks
                // below so the fill (cable speed) and the 100% end (max speed) both read at a glance.
                HStack(spacing: 4) {
                    MetricIcon(metric: .speed)
                        .imageScale(.small)
                        .foregroundStyle(MetricKind.speed.tint)
                        .accessibilityHidden(true)
                    Text("Cable speed")
                        .font(.caption2)
                        .foregroundStyle(RpplDesign.secondaryText)
                    Spacer()
                    Text(verbatim: DistanceFormat.kilometersPerHour(cable))
                        .font(.caption2.weight(.semibold))
                        .monospacedDigit()
                        .foregroundStyle(Color.rpplText)
                }
                Gauge(value: MetricDisplay.fraction(cable, of: max)) {
                    Text("Cable speed")
                }
                .gaugeStyle(.rpplBar(tint: MetricKind.speed.tint, dot: true))
                .accessibilityHidden(true)
                HStack {
                    Text(verbatim: DistanceFormat.kilometersPerHour(0))
                    Spacer()
                    Text(verbatim: DistanceFormat.kilometersPerHour(max))
                }
                .font(.caption2)
                .monospacedDigit()
                .foregroundStyle(RpplDesign.secondaryText)
                .accessibilityHidden(true)
            }
            StatChip(
                metric: .speed,
                value: stats.averageSpeedKmh.map { DistanceFormat.kilometersPerHour($0) } ?? "-",
                caption: "Average speed"
            )
        }
    }

    private func ridingTile(_ stats: SessionStats) -> some View {
        InfoTile("Riding", metric: .riding) {
            if dynamicTypeSize.hidesDecoration {
                // The percentage no longer fits inside the ring.
                MetricValue(LogbookFormatting.percent(stats.ridingInactiveRatio), caption: "Riding")
            } else {
                Gauge(value: MetricDisplay.fraction(stats.ridingInactiveRatio, of: 1)) {
                    Text("Riding")
                } currentValueLabel: {
                    Text(LogbookFormatting.percent(stats.ridingInactiveRatio))
                }
                .gaugeStyle(.rpplRing(tint: MetricKind.riding.tint, lineWidth: 9))
                .frame(maxWidth: 96)
                .frame(maxWidth: .infinity)
            }

            StatChip(
                metric: .riding,
                value: LogbookFormatting.compactDuration(stats.ridingDuration),
                caption: "Riding"
            )
            StatChip(
                metric: .inactive,
                value: LogbookFormatting.compactDuration(stats.inactiveDuration),
                caption: "Inactive"
            )
        }
    }

    /// Full width: every set on the session timeline at its real start and length.
    private func setsTile(_ stats: SessionStats, start: Date, end: Date) -> some View {
        InfoTile("Sets & laps", metric: .sets) {
            AdaptiveStack(rowAlignment: .firstTextBaseline, spacing: dynamicTypeSize.isAccessibilitySize ? 8 : 16) {
                MetricValue(LogbookFormatting.countValue(stats.knownSetCount), caption: "Sets")
                StatChip(metric: .laps, value: LogbookFormatting.countValue(stats.knownLapCount), caption: "Laps")
                if !dynamicTypeSize.isAccessibilitySize { Spacer(minLength: 0) }
            }
            if let tallies = manifest?.manual?.tallies, tallies.count > 1 {
                ForEach(tallies.indices, id: \.self) { index in
                    LabeledContent(cableName(index)) {
                        Text(LogbookFormatting.setsAndLaps(sets: tallies[index].sets, laps: tallies[index].laps))
                    }
                    .font(.subheadline)
                }
            }
            if !stats.sets.isEmpty, end > start, !dynamicTypeSize.hidesDecoration {
                TimelineBar(
                    spans: stats.sets.map {
                        MetricDisplay.span(from: $0.startedAt, to: $0.endedAt, inRangeFrom: start, to: end)
                    },
                    tint: MetricKind.sets.tint
                )
                HStack {
                    Text(start.formatted(date: .omitted, time: .shortened))
                    Spacer()
                    Text(end.formatted(date: .omitted, time: .shortened))
                }
                .font(.caption2)
                .monospacedDigit()
                .foregroundStyle(RpplDesign.secondaryText)
            }
        }
    }

    // MARK: Set flags

    private func beginFlagEditing() {
        flagDraft = SetFlagDraft(saved: manifest?.setFlags)
        isEditingFlags = true
    }

    private func endFlagEditing() {
        flagDraft.discard()
        isEditingFlags = false
    }

    /// Writes the draft to the manifest. False (with an alert) when that fails.
    private func saveFlags() -> Bool {
        guard let store, case .store(let sessionId) = source else { return false }
        var result = flagDraft.draft
        if let manual = manifest?.manual { result = SetFlags.trimmed(result, toSetCount: manual.setCount ?? 0) }
        do {
            try store.setSetFlags(result, sessionId: sessionId)
            manifest = try store.readManifest(sessionId: sessionId)
            flagDraft = SetFlagDraft(saved: manifest?.setFlags)
            return true
        } catch {
            flagSaveError = error.localizedDescription
            return false
        }
    }

    /// Draft while editing, what is stored otherwise.
    private func flags(forSet index: Int) -> [String] {
        guard flagsEnabled else { return [] }
        return isEditingFlags
            ? flagDraft.flags(forSet: index)
            : manifest?.setFlags?[String(index)] ?? []
    }

    private func flagging(forSet index: Int) -> SetFlagging? {
        guard isEditingFlags else { return nil }
        return SetFlagging(
            selected: flagDraft.flags(forSet: index),
            customs: customFlags,
            toggle: { flagDraft.toggle($0, forSet: index) },
            addCustom: { text in
                guard let flag = SetFlags.normalized(custom: text) else { return }
                if SetFlags.kind(of: flag) == .custom, !SetFlags.contains(flag, in: customFlags) {
                    customFlags.append(flag)
                }
                if !SetFlags.contains(flag, in: flagDraft.flags(forSet: index)) {
                    flagDraft.toggle(flag, forSet: index)
                }
            },
            deleteCustom: { flag in
                flagDraft.removeEverywhere(flag)
                customFlags.removeAll { $0.caseInsensitiveCompare(flag) == .orderedSame }
            }
        )
    }

    /// Read mode lists only the manual sets that carry flags; edit mode offers every set.
    private var manualFlagSetIndexes: [Int] {
        guard let count = manifest?.manual?.setCount, count > 0 else { return [] }
        return (1...count).filter { isEditingFlags || !flags(forSet: $0).isEmpty }
    }

    /// Manual sessions: one flag spot per typed-in set, nothing else.
    @ViewBuilder
    private var manualSetsSection: some View {
        let indexes = manualFlagSetIndexes
        if !indexes.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                Text("Sets")
                    .font(.title3.bold())
                    .foregroundStyle(skyScene == nil ? Color.rpplText : .white)
                ForEach(indexes, id: \.self) { index in
                    ManualSetCard(index: index, flags: flags(forSet: index), flagging: flagging(forSet: index))
                }
            }
        }
    }

    private func distanceText(_ stats: SessionStats) -> String {
        guard isManual else { return DistanceFormat.kilometers(stats.totalDistanceMeters) }
        return stats.totalDistanceMeters > 0 ? DistanceFormat.approximateKilometers(stats.totalDistanceMeters) : "-"
    }

    private func cableName(_ index: Int) -> String {
        let cables = matchedPark?.cables ?? []
        return (cables.indices.contains(index) ? cables[index].name : nil) ?? String(localized: "Cable \(index + 1)")
    }

    private func distanceTile(_ stats: SessionStats) -> some View {
        InfoTile("Distance & duration", metric: .distance) {
            MetricValue(distanceText(stats), caption: "Distance")
            StatChip(
                metric: .duration,
                value: LogbookFormatting.compactDuration(stats.totalDuration),
                caption: "Duration"
            )
        }
    }

    /// Debug: the typical wait between sets, a busyness indicator for the dock. One bar per wait.
    private func dockWaitTile(_ wait: DockWaitSummary, gaps: [TimeInterval]) -> some View {
        InfoTile("Waiting at the dock", systemImage: "hourglass", tint: MetricKind.duration.tint) {
            MetricValue(LogbookFormatting.dockWait(wait.median), caption: "Typical wait between sets")
            DockWaitBars(gaps: gaps, median: wait.median, tint: MetricKind.duration.tint)
        }
    }

    /// Debug: meters walked between sets and an estimate of the swim back (`WalkTrackBuilder`).
    private func onFootTile(walked: Double, swum: Double?) -> some View {
        InfoTile("Walked & swum", systemImage: "figure.walk", tint: MetricKind.inactive.tint) {
            MetricValue(DistanceFormat.meters(walked), caption: "Walked")
            if let swum {
                StatChip(metric: .water, value: "~" + DistanceFormat.meters(swum), caption: "Swum")
            }
        }
    }

    /// How many sets ended in a fall and the hardest hit at the wrist (`SetImpact`, from the motion stream).
    private func fallsTile(_ stats: SessionStats) -> some View {
        let falls = stats.sets.filter { SetImpact.isFall(setImpacts[$0.index]) }.count
        let hardest = setImpacts.values.max()
        let tile = InfoTile("Falls", systemImage: "figure.fall", tint: MetricKind.energy.tint) {
            MetricValue(
                setImpacts.isEmpty ? "-" : String(localized: "\(falls) of \(stats.sets.count)"),
                caption: "Sets that ended in a fall"
            )
            if let hardest {
                StatChip(metric: .energy, value: SetImpact.label(hardest), caption: "Hardest hit at the wrist")
            }
        }
        return tile.overlay(alignment: .topTrailing) { ImpactInfoButton().padding(2) }
    }

    @ViewBuilder
    private func energyTile(_ stats: SessionStats) -> some View {
        if let total = stats.totalEnergyKilocalories {
            InfoTile("Calories", metric: .energy) {
                MetricValue(EnergyFormat.kilocalories(total), caption: "Total calories")
                if let active = stats.activeEnergyKilocalories {
                    StatChip(
                        metric: .energy,
                        value: EnergyFormat.kilocalories(active),
                        caption: "Active calories"
                    )
                }
            }
        } else {
            InfoTile("Calories", metric: .energy) {
                missingCaloriesValue
            }
        }
    }

    @ViewBuilder
    private var setsSection: some View {
        if let stats = sessionStats {
            VStack(alignment: .leading, spacing: 12) {
                Text("Sets")
                    .font(.title3.bold())
                    .foregroundStyle(skyScene == nil ? Color.rpplText : .white)

                if stats.sets.isEmpty {
                    Text("No sets detected.")
                        .font(.subheadline)
                        .foregroundStyle(skyScene == nil ? Color.rpplMuted : .white)
                } else {
                    // The set cards carry the same numbers; the chart's axis labels do not fit the largest sizes.
                    if stats.sets.count > 1, !dynamicTypeSize.hidesDecoration {
                        SetDurationChart(sets: stats.sets)
                    }
                    ForEach(stats.sets) { set in
                        SetDetailCard(
                            set: set,
                            locations: SessionLocationHelpers.downsample(
                                SessionLocationHelpers.locations(for: set, in: allLocations),
                                maxCount: Self.setMapPointBudget
                            ),
                            flags: flags(forSet: set.index),
                            flagging: flagging(forSet: set.index),
                            telemetry: setChartsEnabled ? setTelemetry[set.index] : nil,
                            impactG: setImpacts[set.index]
                        )
                    }
                }
            }
        }
    }

    private var missingCaloriesValue: some View {
        HStack(spacing: 6) {
            MetricValue("-")
            Button {
                showsMissingCaloriesInfo = true
            } label: {
                Image(systemName: "info.circle")
                    .font(.footnote)
                    .foregroundStyle(RpplDesign.secondaryText)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("About missing calories")
            .popover(isPresented: $showsMissingCaloriesInfo) {
                Text("No heart rate or calories recorded. The watch was likely worn over clothing and was unable to measure your heart rate.")
                    .font(.footnote)
                    .padding()
                    .rpplPopoverContent(maxWidth: 260)
            }
        }
    }

    private func mapPlaceholder(_ message: LocalizedStringKey) -> some View {
        Text(message)
            .font(.subheadline)
            .foregroundStyle(Color.rpplMuted)
            .frame(maxWidth: .infinity, minHeight: 120)
            .background(Color.rpplFill, in: .rect(cornerRadius: LogbookLayout.cardCornerRadius))
    }

    /// Re-reads the session after it was edited, keeping what is on screen meanwhile.
    private func reload() {
        reloadToken += 1
    }

    /// Only a failed load is retried; a session on screen is left alone.
    private func retryAfterStoreChange() {
        guard case .store = source, loadPhase == .failed else { return }
        WakeLog.debug(.ui, "session load retry after store change")
        errorText = nil
        loadPhase = .loading
        reload()
    }

    /// Starts the load for the current token unless it already ran or is running; a newer token replaces it.
    private func startLoadIfNeeded() {
        let token = reloadToken
        guard loadedToken != token else { return }
        if loadTask != nil, loadingToken == token { return }
        loadTask?.cancel()
        loadingToken = token
        loadTask = Task {
            await loadSession(token: token)
            if loadingToken == token { loadTask = nil }
        }
    }

    /// Park YAML parsing stays off the main actor so the first frame does not wait for it.
    private func loadParks() async {
        parks = (try? await StoreIO.runOffMain { ParkCatalog.loadApp() }) ?? []
    }

    /// Shows the session as soon as its summary is read; GPS tracks and the city name fill in after.
    /// Every await is followed by a cancellation check, so a load SwiftUI cancelled never writes.
    private func loadSession(token: Int) async {
        let source = source
        let store = store

        do {
            switch source {
            case .store(let sessionId):
                guard let store else {
                    throw SessionStoreError.ioFailure("Session store missing")
                }
                WakeLog.debug(.ui, "session load \(sessionId.prefix(8))…")
                let summary = try await StoreIO.runOffMain {
                    try SessionLoader.loadSummary(store: store, sessionId: sessionId)
                }
                try Task.checkCancellation()
                manifest = summary.manifest
                sessionStats = summary.stats
                mapFrame = summary.mapFrame
                sessionMapTrackData = summary.mapTracks
                let linkedPark = try? await StoreIO.runOffMain {
                    try store.linkPark(
                        sessionId: sessionId,
                        center: summary.mapFrame.map {
                            ParkCoordinate(lat: $0.centerLatitude, lon: $0.centerLongitude)
                        },
                        parks: ParkCatalog.loadApp()
                    )
                }
                try Task.checkCancellation()
                if let linkedPark {
                    manifest = (try? store.readManifest(sessionId: sessionId)) ?? summary.manifest
                    cityName = linkedPark.compactName
                    PhoneWatchViewSync.pushViewUpdate(store: store, sessionId: sessionId)
                } else {
                    cityName = summary.cityName
                }
                loadPhase = .ready
                WakeLog.debug(.ui, "session ready \(sessionId.prefix(8))…")

                try await loadTracks(store: store, sessionId: sessionId, sets: summary.stats.sets)
                try await resolveCityName(store: store, sessionId: sessionId)

            case .bundledExample:
                WakeLog.debug(.ui, "example session load (ephemeral, timeline → now)")
                let bundle = try await ExampleSessionPreload.shared.load()
                try Task.checkCancellation()
                applyFullBundle(bundle)
                loadPhase = .ready
                await loadParkScene()
            }
            loadedToken = token
        } catch is CancellationError {
            // The run that replaces this one sets its own state.
        } catch {
            tracksLoading = false
            // A failed track or city read leaves the session on screen.
            guard loadPhase != .ready else {
                WakeLog.error(.store, "LogbookSessionDetail after ready: \(error.localizedDescription)")
                return
            }
            errorText = error.localizedDescription
            loadPhase = .failed
            WakeLog.error(.store, "LogbookSessionDetail load: \(error.localizedDescription)")
        }
    }

    /// Geocodes the track only when the session has no city yet. Runs after the session is on screen:
    /// reverse geocoding can take long or never answer, and the session must not wait for it.
    private func resolveCityName(store: SessionFileStore, sessionId: String) async throws {
        if let cityName {
            SessionCityResolver.shared.remember(sessionId: sessionId, cityName: cityName)
            return
        }
        let peek = try await StoreIO.runOffMain {
            try store.peekLocationSamples(sessionId: sessionId)
        }
        try Task.checkCancellation()
        let resolved = await SessionCityResolver.shared.cityName(sessionId: sessionId, locations: peek)
        try Task.checkCancellation()
        guard let resolved else { return }
        cityName = resolved
        try? await StoreIO.runOffMain {
            try store.updateDerivedCityName(resolved, sessionId: sessionId)
        }
    }

    private func loadTracks(
        store: SessionFileStore,
        sessionId: String,
        sets: [SetSegmentStats]
    ) async throws {
        tracksLoading = true
        let locations = try await StoreIO.runOffMain {
            try store.readLocationSamples(sessionId: sessionId)
        }
        try Task.checkCancellation()
        let sortedLocations = locations.sorted { $0.timestamp < $1.timestamp }
        allLocations = sortedLocations
        applyTrackLayers(locations: sortedLocations, sets: sets)
        await loadParkScene()
        try Task.checkCancellation()
        let wantsCharts = UserDefaults.standard.bool(forKey: AppSettingsKey.debugSetCharts)
        let (telemetry, impacts) = try await StoreIO.runOffMain {
            let motion = (try? store.readMotionSamples(sessionId: sessionId)) ?? []
            let telemetry: [Int: SetTelemetry] = wantsCharts
                ? Dictionary(sets.map { set in
                    (set.index, SetTelemetryBuilder.build(
                        locations: sortedLocations, motion: motion, from: set.startedAt, to: set.endedAt
                    ))
                }, uniquingKeysWith: { first, _ in first })
                : [:]
            let impacts: [Int: Double] = Dictionary(sets.compactMap { set in
                SetImpact.peakG(motion: motion, around: set.endedAt).map { (set.index, $0) }
            }, uniquingKeysWith: { first, _ in first })
            return (telemetry, impacts)
        }
        try Task.checkCancellation()
        if wantsCharts { setTelemetry = telemetry }
        setImpacts = impacts
        if sessionStats?.walkedMeters == nil || sessionStats?.swumMeters == nil {
            walkData = WalkTrackBuilder.build(locations: sortedLocations, sets: sets)
        }
        if sessionMapTrackData == nil {
            sessionMapTrackData = SessionMapTrackBuilder.build(
                locations: sortedLocations,
                sets: sets
            )
        }
        tracksLoading = false
    }

    private func applyFullBundle(_ bundle: SessionLoadBundle) {
        let sortedLocations = bundle.locations.sorted { $0.timestamp < $1.timestamp }
        manifest = bundle.manifest
        sessionStats = bundle.stats
        allLocations = sortedLocations
        mapFrame = bundle.mapFrame
        sessionMapTrackData = SessionMapTrackBuilder.build(
            locations: sortedLocations,
            sets: bundle.stats.sets
        )
        cityName = bundle.cityName
        applyTrackLayers(locations: sortedLocations, sets: bundle.stats.sets)
    }

    /// Per-set GPS for the set menu; drops a selection whose set no longer exists.
    private func applyTrackLayers(locations: [LocationSample], sets: [SetSegmentStats]) {
        let tracks = SessionSetTrackBuilder.tracks(locations: locations, sets: sets)
        setTracks = tracks
        if let index = soloSetIndex, !tracks.contains(where: { $0.setIndex == index }) {
            soloSetIndex = nil
        }
    }

    private var showsShare: Bool { !isManual && allowsExport && loadPhase == .ready }

    /// With mail set up the person can share with Rppl or elsewhere; without it there is only the share sheet.
    private func shareTapped() {
        if MailAvailability.canSend {
            showShareWithRppl = true
        } else {
            requestExport(.share)
        }
    }

    private func requestExport(_ purpose: ExportPurpose) {
        guard allowsExport, exportTask == nil, !isExporting, loadPhase == .ready else { return }
        exportPurpose = purpose
        if didUnderstandExport {
            startExport(purpose)
        } else {
            showExportExplainer = true
        }
    }

    private func startExport(_ purpose: ExportPurpose) {
        guard allowsExport, exportTask == nil, !isExporting, loadPhase == .ready else { return }
        if purpose == .share, let exportURL {
            presentShareSheet(for: exportURL)
            return
        }
        showExportError = false
        exportErrorText = nil
        isExporting = true
        exportTask = Task(priority: .utility) {
            await prepareExport(purpose)
        }
    }

    private func cancelExport() {
        exportTask?.cancel()
        exportTask = nil
        isExporting = false
        exportURL = nil
    }

    private func prepareExport(_ purpose: ExportPurpose) async {
        guard case .store(let sessionId) = source, let store else {
            presentExportFailure(
                String(localized: "Session store missing. Try again from the logbook.")
            )
            return
        }
        WakeLog.debug(.ui, "export session \(sessionId.prefix(8))…")
        let resolvedCity = cityName

        do {
            let (url, manifest) = try await StoreIO.runOffMain {
                let package = try store.buildTransferPackage(sessionId: sessionId)
                try Task.checkCancellation()
                let fileName = SessionShareExport.fileName(
                    startedAt: package.manifest.startedAt,
                    locationName: package.derived?.cityName ?? resolvedCity
                )
                let exportURL = FileManager.default.temporaryDirectory.appendingPathComponent(fileName)
                try SessionShareExport.encode(package).write(to: exportURL, options: [.atomic])
                if purpose == .mail {
                    let zipURL = try SessionMailShare.zip(exportURL)
                    try? FileManager.default.removeItem(at: exportURL)
                    return (zipURL, package.manifest)
                }
                return (exportURL, package.manifest)
            }
            try Task.checkCancellation()
            finishExportTask()
            if purpose == .mail {
                presentMail(zipURL: url, manifest: manifest, cityName: resolvedCity)
            } else {
                exportURL = url
                presentShareSheet(for: url)
            }
            WakeLog.debug(.ui, "export OK \(sessionId.prefix(8))… \(url.lastPathComponent)")
        } catch is CancellationError {
            finishExportTask()
        } catch {
            presentExportFailure(Self.userFacingMessage(for: error))
            WakeLog.error(.store, "export: \(error.localizedDescription)")
        }
    }

    private func finishExportTask() {
        isExporting = false
        exportTask = nil
    }

    private func presentMail(zipURL: URL, manifest: SessionManifest, cityName: String?) {
        // Present on the next turn of the run loop, so it is not dropped while an alert is closing.
        let mail = SessionMail(
            zipURL: zipURL,
            subject: SessionMailShare.subject(manifest: manifest, cityName: cityName),
            body: SessionMailShare.mailBody(manifest: manifest)
        )
        Task { @MainActor in
            pendingMail = mail
        }
    }

    private func presentShareSheet(for url: URL) {
        // Present on the next turn of the run loop, so it is not dropped while an alert is closing.
        Task { @MainActor in
            ActivitySharePresenter.present(items: [url])
        }
    }

    private func presentExportFailure(_ message: String) {
        finishExportTask()
        exportErrorText = message
        // Present on the next turn of the run loop, so SwiftUI does not drop the alert.
        Task { @MainActor in
            showExportError = true
        }
    }

    private static func userFacingMessage(for error: Error) -> String {
        let description = error.localizedDescription.trimmingCharacters(in: .whitespacesAndNewlines)
        if description.isEmpty {
            return String(localized: "Something went wrong while preparing the export.")
        }
        return description
    }
}

private struct SetDetailCard: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let set: SetSegmentStats
    let locations: [LocationSample]
    var rendering: SessionMapRendering = .flat
    var flags: [String] = []
    var flagging: SetFlagging?
    var telemetry: SetTelemetry?
    var impactG: Double?

    /// Red fall figure or green check where the set ended, instead of the end pin.
    private var endMarker: SessionFallMarker? {
        guard let impactG, let last = locations.last else { return nil }
        return SessionFallMarker(setIndex: set.index, coordinate: MapCoordinate(last), impactG: impactG)
    }

    private var maxSpeedKmh: Double? {
        SessionLocationHelpers.peakSpeedKmh(for: set, locations: locations)
    }

    private var cableSpeedKmh: Double? {
        SessionLocationHelpers.cableSpeedKmh(for: set, locations: locations)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 8) {
                SetCardTitle(index: set.index)

                if !set.highlights.isEmpty {
                    FlowLayout(spacing: 6) {
                        ForEach(set.highlights, id: \.rawValue) { highlight in
                            HighlightChip(highlight)
                        }
                    }
                }

                SetFlagRow(title: String(localized: "Set \(set.index) flags"), flags: flags, flagging: flagging)
            }

            if locations.count >= 2 {
                ZStack {
                    SessionMapView(locations: locations, rendering: rendering, endMarker: endMarker)
                        .allowsHitTesting(false)

                    NavigationLink {
                        SessionMapFullscreenView(
                            locations: locations,
                            rendering: rendering,
                            title: String(localized: "Set \(set.index)"),
                            endMarker: endMarker
                        )
                    } label: {
                        Color.clear
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                .frame(height: 168)
                .logbookNestedClip()
                .accessibilityElement(children: .ignore)
                .accessibilityAddTraits(.isButton)
                .accessibilityLabel(String(localized: "Set \(set.index)"))
                .accessibilityHint(String(localized: "Shows full-screen map"))
            } else {
                Text("No GPS track for this set")
                    .font(.caption)
                    .foregroundStyle(Color.rpplMuted)
                    .frame(maxWidth: .infinity, minHeight: 80)
                    .logbookNestedBackground(Color.rpplFill)
            }

            if let telemetry, !telemetry.isEmpty, !dynamicTypeSize.hidesDecoration {
                SetTelemetryCharts(telemetry: telemetry)
            }

            FlowLayout(spacing: 16) {
                StatChip(metric: .duration, value: LogbookFormatting.compactDuration(set.duration), caption: "Duration")
                StatChip(metric: .distance, value: DistanceFormat.kilometers(set.distanceMeters), caption: "Distance")
                StatChip(metric: .laps, value: "\(set.lapCount)", caption: "Laps")
                StatChip(
                    metric: .speed,
                    value: maxSpeedKmh.map { DistanceFormat.kilometersPerHour($0) } ?? "-",
                    caption: "Max speed"
                )
                StatChip(
                    metric: .speed,
                    value: cableSpeedKmh.map { DistanceFormat.kilometersPerHour($0) } ?? "-",
                    caption: "Cable speed"
                )
                if let impactG { SetImpactChip(impactG: impactG) }
            }

            Text(
                LogbookFormatting.sessionTimeRange(start: set.startedAt, end: set.endedAt)
            )
            .font(.caption)
            .foregroundStyle(RpplDesign.secondaryText)
        }
        .rpplTileChrome()
    }
}

/// One bar per set, height = minutes. One color: highlight badges live on the set cards.
private struct SetDurationChart: View {
    let sets: [SetSegmentStats]

    var body: some View {
        InfoTile("Duration", metric: .duration) {
            Chart(sets) { set in
                BarMark(
                    x: .value("Set", String(set.index)),
                    y: .value("Duration", set.duration / 60)
                )
                .foregroundStyle(MetricKind.sets.tint)
                .cornerRadius(3)
            }
            .chartYAxis {
                AxisMarks(position: .leading) { value in
                    AxisGridLine()
                    AxisValueLabel {
                        if let minutes = value.as(Double.self) {
                            Text(verbatim: Duration.seconds(minutes * 60).formatted(
                                .units(allowed: [.minutes], width: .narrow)
                            ))
                        }
                    }
                }
            }
            .frame(height: 140)
        }
    }
}

#Preview {
    NavigationStack {
        LogbookSessionDetailView(
            sessionId: "preview",
            store: SessionFileStore(rootURL: FileManager.default.temporaryDirectory)
        )
    }
}
