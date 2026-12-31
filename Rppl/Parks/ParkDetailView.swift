import MapKit
import RpplCore
import SwiftUI
import UIKit

struct ParkDetailView: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let park: Park
    let entry: ParkEntry?
    let isFavorite: Bool
    /// Date from the Parks "Open" filter; nil for today or no filter.
    var plannedDate: Date?
    /// Pushed in the detail column beside the list in a wide window: wider margins.
    var isBesideList = false
    let onToggleFavorite: () -> Void

    @AppStorage(AppSettingsKey.mapUsesSatellite) private var usesSatellite = false
    @Environment(\.openURL) private var openURL
    @Environment(\.dismiss) private var dismiss
    @State private var weatherProvider = ParksWeatherProvider.shared
    /// Only read for the distance in the header; `refresh()` never asks for permission.
    @State private var location = ParksLocationProvider()
    @State private var weather: ParkWeather?
    @State private var plannedForecast: ParkDayForecast?
    @State private var waterTemperatureProvider = ParkWaterTemperatureProvider.shared
    @State private var waterTemperature: ParkWaterTemperature?
    /// Set once a water-temperature fetch attempt (successful or not) has completed, so "Not
    /// available" doesn't flash before the initial `.task` fetch resolves.
    @State private var waterTemperatureChecked = false
    @AppStorage(AppSettingsKey.parkWaterTemperatureEnabled) private var waterTemperatureEnabled = false
    @AppStorage(AppSettingsKey.didDeclineParkWaterTemperaturePrompt) private var didDeclineWaterTemperaturePrompt = false
    @State private var showWaterTemperaturePrompt = false
    @AppStorage(AppSettingsKey.parkEditorEnabled) private var editorEnabled = true
    @State private var showEditor = false
    @State private var resumeDraft: ParkEditDraft?
    @State private var askAboutDraft = false
    @State private var drafts = ParkDraftsController.shared
    @State private var showMail = false
    @State private var confirmRemove = false
    @State private var showReopeningEvent = false
    @State private var showShareWithRppl = false
    /// Fixed when the screen opens, so the sky and the camera angle do not change while it is open.
    @State private var openedAt = AppClock.now
    @State private var headerHeight: CGFloat = 0
    @State private var isTitleScrolledAway = false

    private var bookingURL: URL? {
        park.links?.first { $0.kind.lowercased() == "booking" }.flatMap { URL(string: $0.url) }
    }

    /// Section-level "these sections are changed" summary against the bundled version; empty for a brand-new custom park.
    private var changedSections: [ParkSection] {
        guard let base = entry?.bundledPark else { return [] }
        return ParkDiff.changedSections(from: base, to: park)
    }

    /// The park has a configured source but the (global) feature is off and the user hasn't already
    /// dismissed the inline offer — so there's something to invite them to turn on.
    private var showsWaterTemperaturePromptRow: Bool {
        park.waterTemperature != nil && !waterTemperatureEnabled && !didDeclineWaterTemperaturePrompt
    }

    /// The feature is on and a fetch attempt finished without a usable reading — no config, a
    /// failed/timed-out fetch, or a reading older than the provider's freshness cutoff all land
    /// here alike, shown as "Not available" instead of silently hiding the row.
    private var showsWaterTemperatureUnavailable: Bool {
        waterTemperatureEnabled && waterTemperatureChecked && waterTemperature == nil
    }

    /// What moves the park behind the screen; the bar hides its own buttons while the park is in front.
    @State private var parkMotion = ParkMotion()

    var body: some View {
        // Without opening times the Today card says so ("Opening hours unknown"); nothing to switch on.
        let daySchedule = park.schedule()
        detailContainer(daySchedule)
            .background(RpplBackdrop())
            .navigationTitle("")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                // One group with titled buttons: the bar can lay them out, or move them into its overflow,
                // as one stable item instead of rebuilding loose icon-only items. None while the park is in front.
                if !parkMotion.isImmersed {
                    ToolbarItemGroup(placement: .primaryAction) {
                        if isFavorite {
                            Button("Remove favorite", systemImage: "star.fill", action: onToggleFavorite)
                        } else {
                            Button("Add favorite", systemImage: "star", action: onToggleFavorite)
                        }
                        if editorEnabled {
                            editMenu
                        }
                    }
                }
            }
            .navigationBarBackButtonHidden(parkMotion.isImmersed)
            .alert("Share with Rppl?", isPresented: $showShareWithRppl) {
                Button("Share with Rppl") { sendToRppl() }
                Button("Other app or file") { ParkShare.share(park) }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Your changes to this park can go to the developers. Otherwise pick any app.")
            }
            .sheet(isPresented: $showEditor) {
                ParkEditorView(original: park, resuming: resumeDraft)
            }
            .alert("Continue your unsaved changes?", isPresented: $askAboutDraft) {
                Button("Continue editing") {
                    resumeDraft = drafts.draft(editing: park.id)
                    showEditor = true
                }
                Button("Start over", role: .destructive) {
                    if let draft = drafts.draft(editing: park.id) { drafts.delete(draft) }
                    resumeDraft = nil
                    showEditor = true
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("You have changes to this park that were not saved.")
            }
            .sheet(isPresented: $showMail) {
                ParkMailComposer(park: park, changedSections: changedSections) { showMail = false }
                    .ignoresSafeArea()
            }
            .alert(removeTitle, isPresented: $confirmRemove) {
                Button(removeTitle, role: .destructive) {
                    let removesCustomPark = entry?.origin == .custom
                    ParkStore.shared.removeUserVersion(id: park.id)
                    if removesCustomPark { dismiss() }
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text(removeMessage)
            }
            .task {
                drafts.reload()
                location.refresh()
                async let weatherResult = weatherProvider.weather(for: park)
                async let waterTemperatureResult = waterTemperatureProvider.temperature(for: park)
                weather = await weatherResult
                if let plannedDay {
                    plannedForecast = await weatherProvider.forecast(for: park, on: plannedDay)
                }
                waterTemperature = await waterTemperatureResult
                waterTemperatureChecked = true
            }
            .onChange(of: waterTemperatureEnabled) { _, isEnabled in
                guard isEnabled else { return }
                Task {
                    waterTemperature = await waterTemperatureProvider.temperature(for: park)
                    waterTemperatureChecked = true
                }
            }
            .alert(
                String(localized: "Show water temperature?"),
                isPresented: $showWaterTemperaturePrompt
            ) {
                Button(String(localized: "Not now"), role: .cancel) {
                    didDeclineWaterTemperaturePrompt = true
                }
                Button(String(localized: "OK")) {
                    waterTemperatureEnabled = true
                }
            } message: {
                Text(
                    "Rppl fetches this from an external, official water-monitoring service. The reading is an estimate. You can change this later in Settings."
                )
            }
    }

    // MARK: Park scene

    private var parkHeight: CGFloat { dynamicTypeSize.hidesDecoration ? 40 : 220 }

    /// The sky of the park now. What the phone has not measured stays clear.
    private var sky: SkyScene {
        SkyScene(
            startedAt: openedAt, endedAt: openedAt, latitude: park.location.lat, longitude: park.location.lon,
            weather: SessionWeather(
                temperatureCelsius: weather?.temperatureCelsius ?? 12, humidityPercent: 60,
                windSpeedKmh: weather?.windKmh, windDirectionDegrees: weather?.windDirectionDegrees
            )
        )
    }

    private func detailContainer(_ day: ParkDaySchedule) -> some View {
        ParkSceneScaffold(
            sessionId: "park-\(park.id)", sky: sky,
            park: ParkScene(place: park.location, cables: park.cables ?? [], photos: ParkPhotos.centers, fitsAllCables: true),
            headerHeight: headerHeight, parkHeight: parkHeight, title: isTitleScrolledAway ? park.compactName : nil, flies: true,
            motion: parkMotion
        ) {
            detailScroll(day)
                .environment(\.isOnParkScene, true)
        }
    }

    private func detailScroll(_ day: ParkDaySchedule) -> some View {
        ScrollView {
            VStack(spacing: 12) {
                parkHeader(day)
                // The tiles slide down when the park comes forward.
                Group {
                    actionRow
                    updateCard
                    if let plannedDay {
                        plannedDayCard(plannedDay)
                    }
                    todayCard(day)
                    upcomingChangesCard
                    openingTimesCard
                    blocksCard(day)
                    ForEach(Array((park.cables ?? []).enumerated()), id: \.offset) { _, cable in
                        cableCard(cable)
                    }
                    // Cable and prices first, then where it is, then who to call.
                    pricesCard
                    mapCard
                    contactCard
                    aboutCard
                    linksCard
                    footer
                    if let credit = ParkPhotos.credit(for: park) {
                        Link(destination: credit.license) {
                            Text("Aerial photo, edited: \(credit.owner)").multilineTextAlignment(.leading)
                        }
                        .font(.caption2)
                        .foregroundStyle(.white)
                    }
                }
                .parkSlidesDown()
            }
            .padding(.vertical, 8)
            .readableWidth()
        }
        .detailMargins(isBesideList ? LogbookLayout.wideInset : LogbookLayout.horizontalInset)
        // UI tests find the open park by its id (RpplSplitNavigationTests).
        .accessibilityIdentifier("park-detail-\(park.id)")
    }

    /// The name and today's opening on the park, then the open space it shows in. The map card below keeps the address.
    private func parkHeader(_ day: ParkDaySchedule) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 8) {
                if let place = placeLine {
                    Text(place)
                        .font(.subheadline)
                        .foregroundStyle(.white)
                }
                Text(park.compactName)
                    .font(.largeTitle.bold())
                    .foregroundStyle(.white)
                if let address = park.address {
                    addressButton(address)
                        .font(.subheadline)
                        .foregroundStyle(.white)
                        .shadow(color: .black.opacity(0.5), radius: 2)
                }
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Circle()
                        .fill(statusColor(day))
                        .frame(width: 8, height: 8)
                        .accessibilityHidden(true)
                    Text(headerStatus(day))
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.white)
                }
            }
            .padding(.top, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { headerHeight = $0 }
            .onGeometryChange(for: Bool.self) { proxy in
                // The name has left the top of the screen, whatever the text size.
                proxy.frame(in: .scrollView).minY < -proxy.size.height * 0.4
            } action: { isTitleScrolledAway = $0 }
            .parkSlidesUp()
            // The stack's own spacing follows the gap.
            Color.clear.frame(height: parkHeight - 20).parkTurnArea()
        }
    }

    /// "Nieuwegein · 6,9 km": the town, and how far when the phone knows where it is.
    private var placeLine: String? {
        let parts = [park.cityName, location.coordinate.map { DistanceFormat.kilometers(park.location.meters(to: $0)) }]
        let line = parts.compactMap { $0 }.joined(separator: " · ")
        return line.isEmpty ? nil : line
    }

    /// The text says the state; the dot only repeats it.
    private func statusColor(_ day: ParkDaySchedule) -> Color {
        if !day.isScheduleKnown { return .gray }
        return day.isOpen ? .green : .red
    }

    /// Navigate, book and the full-screen map, under the name and its address.
    private var actionRow: some View {
        actionButtons
            .padding(.top, 4)
    }

    /// The address starts directions, like the Navigate button; a long press copies the plain text, not a maps link.
    private func addressButton(_ address: String) -> some View {
        Button {
            ParkNavigation.openDirections(to: park)
        } label: {
            Label {
                Text(address).multilineTextAlignment(.leading)
            } icon: {
                Image(systemName: "mappin.and.ellipse")
            }
        }
        .buttonStyle(.plain)
        .copyable(address)
    }

    private var actionButtons: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                navigateButton
                bookButton
                mapButton
            }
            VStack(spacing: 8) {
                navigateButton
                HStack(spacing: 8) {
                    bookButton
                    mapButton
                }
            }
            VStack(spacing: 8) {
                navigateButton
                bookButton
                mapButton
            }
        }
    }

    private var navigateButton: some View {
        Button {
            ParkNavigation.openDirections(to: park)
        } label: {
            Label("Navigate", systemImage: "location.fill")
                .lineLimit(1)
                .frame(maxWidth: .infinity)
        }
        .buttonStyle(.borderedProminent)
        .controlSize(.large)
    }

    @ViewBuilder private var bookButton: some View {
        if let bookingURL {
            Link(destination: bookingURL) {
                Label("Book online", systemImage: "ticket")
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            .controlSize(.large)
        }
    }

    private var mapButton: some View {
        NavigationLink {
            ParkMapScreen(park: park, weather: weather)
        } label: {
            Label("Map", systemImage: "map")
                .lineLimit(1)
                .frame(maxWidth: .infinity)
        }
        .buttonStyle(.bordered)
        .controlSize(.large)
    }

    private func headerStatus(_ day: ParkDaySchedule) -> String {
        if !day.isScheduleKnown { return String(localized: "Opening hours unknown") }
        if day.isOpen, let window = day.windows.first { return ParkFormatting.openFromTo(window) }
        return String(localized: "Closed today")
    }

    // MARK: Editing

    private var removeTitle: String {
        entry?.origin == .custom ? String(localized: "Delete park") : String(localized: "Revert to app version")
    }

    private var removeMessage: String {
        entry?.origin == .custom
            ? String(localized: "This permanently deletes the park and all its details.")
            : String(localized: "This permanently removes your changes. The app version shows again.")
    }

    private func startEditing() {
        drafts.reload()
        if drafts.draft(editing: park.id) != nil {
            askAboutDraft = true
        } else {
            resumeDraft = nil
            showEditor = true
        }
    }

    /// Parks you changed or made can go to Rppl; for the rest Share is the plain share sheet.
    private var canShareWithRppl: Bool {
        guard let origin = entry?.origin else { return false }
        return origin == .custom || origin == .edited
    }

    private func shareTapped() {
        if canShareWithRppl {
            showShareWithRppl = true
        } else {
            ParkShare.share(park)
        }
    }

    private func sendToRppl() {
        if MailAvailability.canSend {
            showMail = true
        } else if let url = ParkShare.mailtoURL(for: park, changedSections: changedSections) {
            openURL(url)
        } else {
            ParkShare.share(park)
        }
    }

    private var editMenu: some View {
        Menu {
            Button("Edit", systemImage: "pencil") { startEditing() }
            Button("Share", systemImage: "square.and.arrow.up", action: shareTapped)
            if canShareWithRppl {
                Button(removeTitle, systemImage: "arrow.uturn.backward", role: .destructive) { confirmRemove = true }
            }
        } label: {
            Label("Edit park", systemImage: "ellipsis.circle")
        }
    }

    @ViewBuilder
    private var updateCard: some View {
        if let entry, entry.hasNewerBundled {
            VStack(alignment: .leading, spacing: 12) {
                sectionTitle("Update available")
                Text("This park was updated in the app since you edited it. Keep your version or switch to the app version?")
                    .font(.subheadline)
                    .foregroundStyle(Color.rpplMuted)
                ViewThatFits(in: .horizontal) {
                    HStack { updateButtons(entry) }
                    VStack(alignment: .leading) { updateButtons(entry) }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .logbookCardChrome()
        }
    }

    @ViewBuilder
    private func updateButtons(_ entry: ParkEntry) -> some View {
        Button("Keep my version") { ParkStore.shared.keepMine(entry) }
            .buttonStyle(.bordered)
        Button("Use app version") { ParkStore.shared.removeUserVersion(id: entry.id) }
            .buttonStyle(.borderedProminent)
    }

    // MARK: Cards

    private var mapCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            // A preview: tapping it opens the full-screen map (the whole window when folded, the detail column beside a list).
            ZStack {
                ParkMap(
                    park: park,
                    usesSatellite: usesSatellite,
                    weather: weather,
                    position: .constant(.region(ParkMap.region(for: park)))
                )
                .allowsHitTesting(false)
                NavigationLink {
                    ParkMapScreen(park: park, weather: weather)
                } label: {
                    Color.clear
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            .frame(height: 220)
            // The map runs to the edges of its tile, not inside a second border.
            .padding([.top, .horizontal], -RpplDesign.tilePadding)
            .accessibilityElement(children: .ignore)
            .accessibilityAddTraits(.isButton)
            .accessibilityLabel(Text("Map"))
            .accessibilityHint(Text("Shows full-screen map"))

            if let address = park.address {
                Text(address)
                    .font(.subheadline)
                    .foregroundStyle(Color.rpplMuted)
            }

            if park.wakesys == true {
                ParkChip(text: "Wakesys", systemImage: "ticket")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .logbookCardChrome()
        .clipShape(.rect(cornerRadius: RpplDesign.tileCornerRadius, style: .continuous))
    }

    /// The filter date when it is a day other than today.
    private var plannedDay: Date? {
        guard let plannedDate, !Calendar.current.isDateInToday(plannedDate) else { return nil }
        return plannedDate
    }

    /// Opening hours and forecast for the day picked in the Parks filter. No water temperature (a
    /// current reading says nothing about next week) and no "opens again": the day is the answer.
    private func plannedDayCard(_ date: Date) -> some View {
        let day = park.schedule(on: date)
        let dayText = date.formatted(.dateTime.day().month(.wide))
        return VStack(alignment: .leading, spacing: 12) {
            Text(date.formatted(.dateTime.weekday(.wide).day().month(.wide)).capitalized)
                .font(.headline)
                .foregroundStyle(Color.rpplText)

            if !day.isScheduleKnown {
                Text("Opening hours unknown")
                    .font(.title3.bold())
                    .foregroundStyle(Color.rpplMuted)
            } else if day.isOpen {
                ForEach(Array(day.windows.enumerated()), id: \.offset) { _, window in
                    Text("Open from \(ParkFormatting.time(window.startMinute)) to \(ParkFormatting.end(window)) on \(dayText)")
                        .font(.title3.bold())
                        .foregroundStyle(.yellow)
                }
            } else if day.isExpectedOpen {
                Text("Probably open on \(dayText)")
                    .font(.title3.bold())
                    .foregroundStyle(.yellow)
            } else {
                Text("Closed on \(dayText)")
                    .font(.title3.bold())
                    .foregroundStyle(.red)
            }

            ForEach(Array(day.notices.enumerated()), id: \.offset) { _, notice in
                noticeRow(kind: notice.kind, label: notice.label, note: notice.note)
            }

            if let forecast = plannedForecast {
                Divider().overlay(Color.rpplFill)
                Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 12, verticalSpacing: 8) {
                    conditionRow(
                        TemperatureFormat.celsiusRange(forecast.lowCelsius...forecast.highCelsius),
                        systemImage: "thermometer.medium"
                    )
                    conditionRow(windSummary(directionDegrees: forecast.windDirectionDegrees, kmh: forecast.windKmh), systemImage: "wind")
                    conditionRow(String(localized: "Rain chance \(Int((forecast.rainChance * 100).rounded()))%"), systemImage: "cloud.rain")
                    if forecast.isHighUV {
                        conditionRow(
                            String(localized: "High UV"),
                            systemImage: "sun.max.trianglebadge.exclamationmark",
                            tint: .orange
                        )
                    }
                }
                .font(.subheadline)
                AppleWeatherAttribution(info: forecast.attribution)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .logbookCardChrome()
    }

    private func todayCard(_ day: ParkDaySchedule) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionTitle("Today")

            if !day.isScheduleKnown {
                Text("Opening hours unknown")
                    .font(.title3.bold())
                    .foregroundStyle(Color.rpplMuted)
            } else if day.isOpen {
                ForEach(Array(day.windows.enumerated()), id: \.offset) { _, window in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(ParkFormatting.openFromTo(window))
                            .font(.title3.bold())
                            .foregroundStyle(Color.rpplText)
                        if let detail = windowDetail(window) {
                            Text(detail)
                                .font(.caption)
                                .foregroundStyle(Color.rpplMuted)
                        }
                    }
                }
                if !day.availableSlots.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Blocks")
                            .font(.caption)
                            .foregroundStyle(Color.rpplMuted)
                        FlowLayout {
                            ForEach(day.availableSlots, id: \.id) { slot in
                                ParkChip(
                                    text: ParkFormatting.slot(slot),
                                    tint: Color.rpplAccent,
                                    fill: Color.rpplAccent.opacity(0.14)
                                )
                            }
                        }
                    }
                }
            } else {
                Text("Closed today")
                    .font(.title3.bold())
                    .foregroundStyle(.red)
                if let next = ParkStatusBadge.nextOpening(for: park) {
                    reopeningText(next)
                }
            }

            ForEach(Array(day.notices.enumerated()), id: \.offset) { _, notice in
                noticeRow(kind: notice.kind, label: notice.label, note: notice.note)
            }

            if weather != nil || waterTemperature != nil || showsWaterTemperaturePromptRow || showsWaterTemperatureUnavailable {
                Divider().overlay(Color.rpplFill)
                conditionsSection(weather: weather, waterTemperature: waterTemperature)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .logbookCardChrome()
    }

    /// "Opens again on Thursday 21 October from 15:00", with the day opening the add-to-calendar sheet.
    @ViewBuilder
    private func reopeningText(_ next: ParkNextOpening) -> some View {
        if next.isApproximate {
            let month = next.day.monthText
            Text("Opens again around \(month)")
                .font(.subheadline)
                .foregroundStyle(Color.rpplMuted)
        } else {
            datedReopeningText(next)
        }
    }

    private func datedReopeningText(_ next: ParkNextOpening) -> some View {
        let zone = park.resolvedTimeZone
        let tomorrow = String(localized: "tomorrow")
        let day = next.isTomorrow
            ? tomorrow
            : next.start.formatted(Date.FormatStyle(timeZone: zone).weekday(.wide).day().month(.wide))
        let time = next.start.formatted(Date.FormatStyle(timeZone: zone).hour().minute())
        var text = AttributedString(
            next.isTomorrow
                ? String(localized: "Opens again \(day) from \(time)")
                : String(localized: "Opens again on \(day) from \(time)")
        )
        if let range = text.range(of: day), let url = URL(string: "rppl://add-reopening") {
            text[range].link = url
        }
        return Text(text)
            .font(.subheadline)
            .foregroundStyle(Color.rpplMuted)
            .environment(\.openURL, OpenURLAction { _ in
                showReopeningEvent = true
                return .handled
            })
            .sheet(isPresented: $showReopeningEvent) {
                ParkReopeningEventSheet(park: park, opening: next, bookingURL: bookingURL)
            }
    }

    private var waterTemperaturePromptRow: some View {
        Button {
            showWaterTemperaturePrompt = true
        } label: {
            Label(String(localized: "Show water temperature"), systemImage: "water.waves")
                .font(.subheadline)
        }
        .buttonStyle(.plain)
        .foregroundStyle(Color.rpplAccent)
    }

    private func conditionsSection(weather: ParkWeather?, waterTemperature: ParkWaterTemperature?) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            if waterTemperature != nil || showsWaterTemperatureUnavailable || showsWaterTemperaturePromptRow {
                Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 12, verticalSpacing: 8) {
                    if let waterTemperature {
                        conditionRow(TemperatureFormat.celsius(waterTemperature.celsius), systemImage: "water.waves")
                    } else if showsWaterTemperatureUnavailable {
                        conditionRow(String(localized: "Not available"), systemImage: "water.waves", tint: Color.rpplMuted)
                    }
                }
                .font(.subheadline)

                if waterTemperature == nil, showsWaterTemperaturePromptRow {
                    waterTemperaturePromptRow
                }

                if let waterTemperature {
                    Text(String(
                        localized: "Estimate near \(waterTemperature.stationName), via \(waterTemperature.providerName) · \(observedAtText(waterTemperature.observedAt))"
                    ))
                    .font(.caption2)
                    .foregroundStyle(Color.rpplMuted)
                    .fixedSize(horizontal: false, vertical: true)
                }
            }

            if let weather {
                if waterTemperature != nil || showsWaterTemperatureUnavailable || showsWaterTemperaturePromptRow {
                    Divider().overlay(Color.rpplFill)
                }
                Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 12, verticalSpacing: 8) {
                    conditionRow(TemperatureFormat.celsius(weather.temperatureCelsius), systemImage: "thermometer.medium")
                    conditionRow(windSummary(weather), systemImage: "wind")
                    conditionRow(weather.rainForecast.label, systemImage: "cloud.rain")
                    if weather.isHighUV {
                        conditionRow(
                            String(localized: "High UV"),
                            systemImage: "sun.max.trianglebadge.exclamationmark",
                            tint: .orange
                        )
                    }
                }
                .font(.subheadline)
                AppleWeatherAttribution(info: weather.attribution)
            }
        }
    }

    private func conditionRow(_ text: String, systemImage: String, tint: Color = Color.rpplText) -> some View {
        GridRow {
            Image(systemName: systemImage)
                .frame(width: 22, alignment: .center)
                .accessibilityHidden(true)
            Text(text)
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
        }
        .foregroundStyle(tint)
    }

    private func windSummary(_ weather: ParkWeather) -> String {
        windSummary(directionDegrees: weather.windDirectionDegrees, kmh: weather.windKmh)
    }

    private func windSummary(directionDegrees: Double, kmh: Double) -> String {
        let direction = CompassDirection8(degrees: directionDegrees)
        let speed = DistanceFormat.kilometersPerHour(kmh)
        let beaufort = BeaufortScale.label(forKmh: kmh)
        return "\(direction.name) · \(speed) · \(beaufort)"
    }

    /// When the station reading was taken, not when the app fetched it.
    private func observedAtText(_ date: Date) -> String {
        let time = date.formatted(date: .omitted, time: .shortened)
        if Calendar.current.isDateInToday(date) {
            return String(localized: "Today at \(time)")
        }
        let day = date.formatted(date: .numeric, time: .omitted)
        return String(localized: "\(day) at \(time)")
    }

    private func noticeRow(kind: String, label: String?, note: String?) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text([ParkFormatting.exceptionKind(kind), label].compactMap { $0 }.joined(separator: " · "))
                .font(.subheadline.bold())
                .foregroundStyle(kind == ParkExceptionKind.closed ? Color.red : Color.rpplAccent)
            if let note {
                Text(note)
                    .font(.caption)
                    .foregroundStyle(Color.rpplMuted)
            }
        }
    }

    /// Announced one-offs (extra opening hours, closures, events) still ahead. Hidden when there are none.
    private var upcomingChangesCard: some View {
        let occurrences = park.upcomingExceptionPeriods()
        return Group {
            if !occurrences.isEmpty {
                VStack(alignment: .leading, spacing: 12) {
                    sectionTitle("Upcoming changes")
                    ForEach(occurrences) { occurrence in
                        AdaptiveStack(rowAlignment: .firstTextBaseline) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(ParkFormatting.exceptionPeriod(occurrence, in: park))
                                    .font(.subheadline)
                                    .foregroundStyle(Color.rpplText)
                                Text([ParkFormatting.exceptionKind(occurrence.kind), occurrence.label].compactMap { $0 }.joined(separator: " · "))
                                    .font(.caption)
                                    .foregroundStyle(occurrence.kind == ParkExceptionKind.closed ? Color.red : Color.rpplMuted)
                                if let note = occurrence.note {
                                    Text(note)
                                        .font(.caption)
                                        .foregroundStyle(Color.rpplMuted)
                                }
                            }
                            if !dynamicTypeSize.isAccessibilitySize { Spacer(minLength: 8) }
                            if !occurrence.windows.isEmpty {
                                Text(occurrence.windows.map(ParkFormatting.window).joined(separator: ", "))
                                    .font(.subheadline)
                                    .monospacedDigit()
                                    .foregroundStyle(Color.rpplText)
                            }
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .logbookCardChrome()
            }
        }
    }

    private var openingTimesCard: some View {
        let months = ParkSchedule.months(for: park.opening)
        let current = ParkFormatting.currentMonth(in: park)
        return Group {
            if !months.isEmpty {
                VStack(alignment: .leading, spacing: 12) {
                    sectionTitle("Opening times")
                    ForEach(months) { entry in
                        monthTile(entry, isCurrent: entry.month == current)
                    }
                    if let note = park.opening?.note {
                        Text(note)
                            .font(.caption)
                            .foregroundStyle(Color.rpplMuted)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .logbookCardChrome()
            }
        }
    }

    private func monthTile(_ entry: ParkMonthSchedule, isCurrent: Bool) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(ParkFormatting.monthName(entry.month))
                .font(.subheadline.bold())
                .foregroundStyle(isCurrent ? Color.rpplAccent : Color.rpplText)
            ForEach(Array(entry.lines.enumerated()), id: \.offset) { _, line in
                VStack(alignment: .leading, spacing: 2) {
                    AdaptiveStack(rowAlignment: .firstTextBaseline) {
                        Text(lineTitle(line))
                            .foregroundStyle(Color.rpplText)
                        if !dynamicTypeSize.isAccessibilitySize { Spacer(minLength: 8) }
                        Text("\(line.open) – \(line.close)")
                            .monospacedDigit()
                            .foregroundStyle(Color.rpplText)
                    }
                    .font(.subheadline)
                    if let note = line.note {
                        Text(note)
                            .font(.caption)
                            .foregroundStyle(Color.rpplMuted)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .parkHighlightBackground(isCurrent, opacity: 0.14)
    }

    private func blocksCard(_ day: ParkDaySchedule) -> some View {
        let slots = park.opening?.slots ?? []
        let todayIds = Set(day.availableSlots.map(\.id))
        return Group {
            if !slots.isEmpty {
                VStack(alignment: .leading, spacing: 12) {
                    sectionTitle("Blocks")
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: dynamicTypeSize.isAccessibilitySize ? 1 : 2), spacing: 8) {
                        ForEach(slots, id: \.id) { slot in
                            blockTile(slot, highlighted: todayIds.contains(slot.id))
                        }
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        if let durations = ParkFormatting.bookingDurations(park.opening?.bookingMinutes) {
                            Text("Bookable for \(durations)")
                        }
                        if !todayIds.isEmpty {
                            Text("Highlighted blocks are available today")
                        }
                    }
                    .font(.caption)
                    .foregroundStyle(Color.rpplMuted)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .logbookCardChrome()
            }
        }
    }

    private func blockTile(_ slot: ParkSlot, highlighted: Bool) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(ParkFormatting.slot(slot))
                .font(.subheadline.bold())
                .monospacedDigit()
                .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 1)
                .minimumScaleFactor(dynamicTypeSize.isAccessibilitySize ? 1 : 0.7)
                .foregroundStyle(highlighted ? Color.rpplAccent : Color.rpplText)
            if let label = slotLabel(slot) {
                Text(label)
                    .font(.caption)
                    .foregroundStyle(Color.rpplMuted)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(8)
        .parkHighlightBackground(highlighted, opacity: 0.24)
    }

    private func cableCard(_ cable: ParkCable) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(cable.name ?? String(localized: "Cable")).font(.headline).foregroundStyle(Color.rpplText)
            FlowLayout {
                if let type = ParkFormatting.cableType(cable.direction) {
                    ParkChip(
                        text: type,
                        systemImage: cable.direction?.isLoop == true
                            ? "arrow.triangle.2.circlepath" : "arrow.left.and.right"
                    )
                }
                if let direction = ParkFormatting.loopDirection(cable.direction) {
                    ParkChip(
                        text: direction,
                        systemImage: cable.direction == .clockwise ? "arrow.clockwise" : "arrow.counterclockwise"
                    )
                }
                if let length = cable.effectiveLengthM {
                    ParkChip(text: DistanceFormat.meters(length), systemImage: "ruler")
                }
            }
            if let description = cable.description {
                Text(description)
                    .font(.subheadline)
                    .foregroundStyle(Color.rpplText)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .logbookCardChrome()
    }

    @ViewBuilder
    private var contactCard: some View {
        let phoneURL = park.phone.flatMap { URL(string: "tel:" + $0.filter { $0.isNumber || $0 == "+" }) }
        let mailURL = park.email.flatMap { URL(string: "mailto:\($0)") }
        let webURL = park.website.flatMap { URL(string: $0) }
        if park.address != nil || phoneURL != nil || mailURL != nil || webURL != nil {
            VStack(alignment: .leading, spacing: 12) {
                sectionTitle("Contact")
                if let address = park.address {
                    // Looks and works like the links below: a tap starts directions, a long press copies the address.
                    Button {
                        ParkNavigation.openDirections(to: park)
                    } label: {
                        contactRow(address, short: "Navigate", systemImage: "mappin.and.ellipse")
                    }
                    .copyable(address)
                }
                if let phone = park.phone, let phoneURL {
                    Link(destination: phoneURL) { contactRow(phone, short: "Call", systemImage: "phone") }
                        .copyable(phone)
                }
                if let email = park.email, let mailURL {
                    Link(destination: mailURL) { contactRow(email, short: "Mail", systemImage: "envelope") }
                        .copyable(email)
                }
                if let website = park.website, let webURL {
                    Link(destination: webURL) { contactRow(website, short: "Website", systemImage: "safari") }
                        .copyable(website)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .logbookCardChrome()
        }
    }

    @ViewBuilder
    private var pricesCard: some View {
        if let prices = park.prices, !prices.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                sectionTitle("Prices")
                ForEach(Array(prices.enumerated()), id: \.offset) { _, price in
                    priceRow(price)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .logbookCardChrome()
        }
    }

    /// One name with its amounts under it. A single plain amount sits on the name's line.
    @ViewBuilder
    private func priceRow(_ price: ParkPrice) -> some View {
        let options = price.options.filter { $0.amount != nil }
        // The amount sits under the name at accessibility sizes.
        if options.count == 1, let only = options.first, only.per == nil {
            AdaptiveStack(rowAlignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(price.name).foregroundStyle(Color.rpplText)
                    if let note = only.resolvedNote(parkLanguages: park.languages) { Text(note).font(.caption).foregroundStyle(Color.rpplMuted) }
                }
                if !dynamicTypeSize.isAccessibilitySize { Spacer(minLength: 8) }
                Text(ParkFormatting.amount(only) ?? "").bold().foregroundStyle(Color.rpplText).monospacedDigit()
            }
        } else {
            VStack(alignment: .leading, spacing: 4) {
                Text(price.name).foregroundStyle(Color.rpplText)
                ForEach(Array(options.enumerated()), id: \.offset) { _, option in
                    AdaptiveStack(rowAlignment: .firstTextBaseline) {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(ParkFormatting.perText(option, parkLanguages: park.languages) ?? option.resolvedNote(parkLanguages: park.languages) ?? "")
                                .font(.subheadline)
                                .foregroundStyle(Color.rpplMuted)
                            if option.per != nil, let note = option.resolvedNote(parkLanguages: park.languages) {
                                Text(note).font(.caption).foregroundStyle(Color.rpplMuted)
                            }
                        }
                        if !dynamicTypeSize.isAccessibilitySize { Spacer(minLength: 8) }
                        Text(ParkFormatting.amount(option) ?? "").bold().foregroundStyle(Color.rpplText).monospacedDigit()
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var aboutCard: some View {
        let facilities = park.facilities ?? []
        let description = park.description ?? ""
        if !facilities.isEmpty || !description.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                if !description.isEmpty {
                    sectionTitle("About")
                    Text(description)
                        .font(.subheadline)
                        .foregroundStyle(Color.rpplText)
                }
                if !facilities.isEmpty {
                    sectionTitle("Facilities")
                    FlowLayout {
                        ForEach(facilities, id: \.self) { ParkChip(text: $0) }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .logbookCardChrome()
        }
    }

    @ViewBuilder
    private var linksCard: some View {
        let links = (park.links ?? []).filter { $0.kind.lowercased() != "booking" }
        if !links.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                sectionTitle("Links")
                ForEach(Array(links.enumerated()), id: \.offset) { _, link in
                    if let url = URL(string: link.url) {
                        Link(destination: url) {
                            Label(ParkFormatting.linkKind(link.kind), systemImage: "link")
                        }
                        .copyable(link.url)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .logbookCardChrome()
        }
    }

    private var footer: some View {
        VStack(spacing: 6) {
            if park.opening?.isScheduleKnown == true {
                Text("Opening times may change and can be outdated. Verify with the park before booking.")
            }
            if let author = park.author, author.caseInsensitiveCompare("rppl") != .orderedSame {
                Text("Credits: \(author)")
            }
            if let badge = ParkOriginBadge.text(for: entry) {
                Text(badge)
            }
            if let updated = park.lastUpdated {
                Text("Last updated: \(updated.formatted(date: .long, time: .omitted))")
            }
        }
        .font(.caption)
        .foregroundStyle(Color.rpplMuted)
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 8)
        .padding(.top, 4)
    }

    // MARK: Helpers

    /// The address itself on one line; at accessibility sizes only what the link does (the address no
    /// longer fits and is in the destination anyway).
    private func contactRow(_ text: String, short: LocalizedStringKey, systemImage: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: systemImage)
                .frame(width: 24, alignment: .center)
            if dynamicTypeSize.isAccessibilitySize {
                Text(short)
            } else {
                Text(text)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
        }
    }

    private func sectionTitle(_ key: LocalizedStringKey) -> some View {
        Text(key)
            .textCase(.uppercase)
            .font(.caption.weight(.semibold))
            .foregroundStyle(RpplDesign.headerColor)
            .accessibilityLabel(Text(key))
            .accessibilityAddTraits(.isHeader)
    }

    private func slotLabel(_ slot: ParkSlot) -> String? {
        if let label = slot.label { return label }
        return park.opening?.numbered == false ? nil : String(localized: "Block \(slot.id)")
    }

    private func windowDetail(_ window: ParkTimeWindow) -> String? {
        let parts = [window.label.flatMap { ParkFormatting.isMonthLabel($0) ? nil : $0 }, window.note]
        let text = parts.compactMap { $0 }.joined(separator: " · ")
        return text.isEmpty ? nil : text
    }

    private func lineTitle(_ line: ParkScheduleLine) -> String {
        func date(_ iso: String) -> String { ParkFormatting.exceptionDate(iso, in: park) }
        var parts: [String] = []
        if let days = ParkFormatting.days(line.days) { parts.append(days) }
        if let label = line.label, !ParkFormatting.isMonthLabel(label) { parts.append(label) }
        if line.holidays != nil { parts.append(String(localized: "Public holidays")) }
        if line.schoolHolidays != nil { parts.append(String(localized: "School holidays")) }
        if let from = line.from { parts.append(String(localized: "from \(date(from))")) }
        if let until = line.until { parts.append(String(localized: "until \(date(until))")) }
        if let dates = line.dates { parts.append(dates.map(date).joined(separator: ", ")) }
        // Dates and holidays already say which days it is about.
        if line.days == nil, line.dates == nil, line.holidays == nil, line.schoolHolidays == nil {
            parts.insert(String(localized: "Daily"), at: 0)
        }
        return parts.joined(separator: " · ")
    }
}

/// One park on the map, interactive and full screen, with the map buttons in the navigation bar.
private struct ParkMapScreen: View {
    let park: Park
    let weather: ParkWeather?

    @AppStorage(AppSettingsKey.mapUsesSatellite) private var usesSatellite = false
    @State private var position: MapCameraPosition
    @State private var viewport = MapViewport()
    @State private var hasFramedPark = false
    @State private var location = ParksLocationProvider()
    @State private var pendingRecenter = false

    init(park: Park, weather: ParkWeather?) {
        self.park = park
        self.weather = weather
        _position = State(initialValue: .region(ParkMap.region(for: park)))
    }

    /// Only once location access is on: this map never asks for it.
    private var locateAction: (() -> Void)? {
        guard location.availability == .available else { return nil }
        return recenterOnUser
    }

    var body: some View {
        ParkMap(
            park: park,
            usesSatellite: usesSatellite,
            weather: weather,
            position: $position,
            showsUserLocation: location.availability == .available,
            // Out of the way of the bar buttons in the top corner.
            windRoseAlignment: .bottomTrailing
        )
        .mapScreen(viewport: $viewport, usesSatellite: $usesSatellite, reset: reset, locate: locateAction)
        .navigationTitle(park.compactName)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(removing: .title)
        // UI tests check that it opens and stays open (RpplSplitNavigationTests).
        .accessibilityIdentifier("park-map-\(park.id)")
        .onAppear { location.refresh() }
        .onChange(of: viewport) { _, _ in
            // The first frame that knows what bars and a sidebar cover; after that the map is the rider's.
            guard !hasFramedPark, let camera = viewport.camera(fitting: ParkMap.region(for: park)) else { return }
            hasFramedPark = true
            position = .camera(camera)
        }
        .onChange(of: location.coordinate) { _, coordinate in
            guard pendingRecenter, let coordinate else { return }
            pendingRecenter = false
            move(to: coordinate)
        }
    }

    private func reset() {
        guard let camera = viewport.camera(fitting: ParkMap.region(for: park)) else { return }
        withRpplAnimation {
            position = .camera(camera)
        }
    }

    private func recenterOnUser() {
        if let coordinate = location.coordinate {
            move(to: coordinate)
        } else {
            pendingRecenter = true
            location.refresh()
        }
    }

    private func move(to coordinate: ParkCoordinate) {
        let center = CLLocationCoordinate2D(latitude: coordinate.lat, longitude: coordinate.lon)
        withRpplAnimation {
            position = .camera(viewport.camera(centeredOn: center, distance: 5_000))
        }
    }
}

private struct ParkMap: View {
    let park: Park
    let usesSatellite: Bool
    let weather: ParkWeather?
    @Binding var position: MapCameraPosition
    var showsUserLocation = false
    var windRoseAlignment: Alignment = .topTrailing

    @State private var mapHeading: Double = 0
    @ScaledMetric(relativeTo: .caption2) private var markerSize: CGFloat = 18

    var body: some View {
        Map(position: $position) {
            Marker(park.name, coordinate: coordinate(park.location.lat, park.location.lon))
                .tint(.red)
            ForEach(startMarkers, id: \.id) { marker in
                Annotation("", coordinate: marker.coordinate, anchor: .center) {
                    Image(systemName: "location.north.fill")
                        .font(.system(size: markerSize / 2, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: markerSize, height: markerSize)
                        .background(Color.rpplAccent, in: Circle())
                        .overlay(Circle().strokeBorder(.white, lineWidth: 1.5))
                        .rotationEffect(.degrees((marker.bearing ?? 0) - mapHeading))
                        .accessibilityLabel(Text("Start"))
                }
            }
            ForEach(Array((park.cables ?? []).enumerated()), id: \.offset) { _, cable in
                let points = (cable.points ?? []).map { coordinate($0.lat, $0.lon) }
                if points.count >= 2 {
                    MapPolyline(coordinates: cable.direction?.isLoop == true ? points + [points[0]] : points)
                        .stroke(Color.rpplAccent, lineWidth: 3)
                }
            }
            if showsUserLocation {
                UserAnnotation()
            }
        }
        .mapStyle(usesSatellite ? .hybrid : .standard)
        .mapScreenControls()
        .onMapCameraChange(frequency: .continuous) { context in
            mapHeading = context.camera.heading
        }
        .overlay(alignment: windRoseAlignment) {
            if let weather {
                WindRoseView(
                    directionDegrees: weather.windDirectionDegrees,
                    speedKmh: weather.windKmh,
                    mapHeading: mapHeading
                )
                .padding(10)
            }
        }
    }

    private struct StartMarker {
        let id: String
        let coordinate: CLLocationCoordinate2D
        let bearing: Double?
    }

    private var startMarkers: [StartMarker] {
        (park.cables ?? []).enumerated().flatMap { cableIndex, cable in
            cable.starts.enumerated().map { startIndex, start in
                StartMarker(
                    id: "\(cableIndex)-\(startIndex)",
                    coordinate: coordinate(start.point.lat, start.point.lon),
                    bearing: start.bearingDegrees
                )
            }
        }
    }

    static func region(for park: Park) -> MKCoordinateRegion {
        let all = [park.location]
            + (park.cables ?? []).flatMap { ($0.points ?? []).map(\.coordinate) }
        let lats = all.map(\.lat)
        let lons = all.map(\.lon)
        let center = CLLocationCoordinate2D(
            latitude: (lats.min()! + lats.max()!) / 2,
            longitude: (lons.min()! + lons.max()!) / 2
        )
        let span = MKCoordinateSpan(
            latitudeDelta: max((lats.max()! - lats.min()!) * 1.6, 0.004),
            longitudeDelta: max((lons.max()! - lons.min()!) * 1.6, 0.004)
        )
        return MKCoordinateRegion(center: center, span: span)
    }

    private func coordinate(_ lat: Double, _ lon: Double) -> CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: lat, longitude: lon)
    }
}

private extension View {
    /// A long press offers to copy the plain value (a number, an address, a web address), never a link made from it.
    func copyable(_ value: String) -> some View {
        contextMenu {
            Button("Copy", systemImage: "doc.on.doc") { UIPasteboard.general.string = value }
        }
    }

    /// Accent tint layered over the normal nested fill, so highlights stay lighter than the card in dark mode.
    func parkHighlightBackground(_ highlighted: Bool, opacity: Double) -> some View {
        logbookNestedBackground(highlighted ? Color.rpplAccent.opacity(opacity) : Color.clear)
            .logbookNestedBackground(Color.rpplFill)
    }
}
