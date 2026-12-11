import SwiftUI
import UIKit

@main
struct ClipStencilApp: App {
    var body: some Scene {
        WindowGroup {
            PresetGallery()
                .preferredColorScheme(.dark)
                .tint(StudioColor.accent)
        }
    }
}

struct PresetGallery: View {
    private enum Route: Hashable {
        case project(UUID)
        case templates
        case template(String)
        case presetBulk(String)
        case templateBulk(String)
    }

    private enum Deletion {
        case project(VideoProject, name: String)
        case template(VideoTemplate)

        enum RowID: Equatable {
            case project(UUID)
            case template(String)
        }

        var rowID: RowID {
            switch self {
            case .project(let project, _): .project(project.id)
            case .template(let template): .template(template.id)
            }
        }

        var name: String {
            switch self {
            case .project(_, let name): name
            case .template(let template): template.preset.name
            }
        }

        var title: String {
            switch self {
            case .project: "Delete project"
            case .template: "Delete template"
            }
        }

        var message: String {
            switch self {
            case .project: "Delete “\(name)” from ClipStencil? This cannot be undone."
            case .template: "Delete “\(name)” from ClipStencil? Existing projects created from it will still work."
            }
        }
    }

    @Environment(\.dynamicTypeSize) private var textSize
    @State private var library = ProjectLibrary()
    @State private var path: [Route] = []
    @State private var templateDraft: VideoTemplate?
    @State private var errorMessage: String?
    @State private var pendingDeletion: Deletion?
    @State private var revealedDeleteRow: Deletion.RowID?

    private var confirmingDeletion: Binding<Bool> {
        Binding(
            get: { pendingDeletion != nil },
            set: { if !$0 { pendingDeletion = nil } }
        )
    }

    private var buildVersion: String {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "—"
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "—"
        return "Version \(version) · Build \(build)"
    }

    var body: some View {
        NavigationStack(path: $path) {
            List {
                homeRow(header, top: 16, bottom: 14)
                if let error = library.loadError {
                    homeRow(
                        VStack(alignment: .leading, spacing: 8) {
                            Label(error, systemImage: "exclamationmark.triangle")
                            Button("Reload", action: library.load)
                                .buttonStyle(StudioButtonStyle())
                        }
                    )
                }
                if !library.presets.isEmpty {
                    homeRow(templateHero, top: 14, bottom: 14)
                }
                recentTemplatesSection
                projectsSection
                homeRow(
                    Text(buildVersion)
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(StudioColor.muted),
                    top: 20, bottom: 16
                )
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .background(StudioColor.background.ignoresSafeArea())
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(for: Route.self, destination: destination)
            .onChange(of: path) { revealedDeleteRow = nil }
            .sheet(item: $templateDraft) { draft in
                TemplateDraftEditor(draft: draft, library: library)
            }
            .task { library.load() }
        }
        .alert(
            pendingDeletion?.title ?? "",
            isPresented: confirmingDeletion,
            presenting: pendingDeletion
        ) { deletion in
            Button("Cancel", role: .cancel) {}
            Button("Delete", role: .destructive) { delete(deletion) }
        } message: { deletion in
            Text(deletion.message)
        }
        .projectError($errorMessage)
    }

    private var header: some View {
        HStack(spacing: 12) {
            StudioGlyph(symbol: "film")
            Text("ClipStencil")
                .font(.largeTitle.bold())
                .accessibilityAddTraits(.isHeader)
        }
    }

    private var templateHero: some View {
        let singlePreset = library.presets.count == 1 ? library.presets.first : nil
        return VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("New template")
                        .font(.title.bold())
                        .accessibilityAddTraits(.isHeader)
                    if let singlePreset {
                        Text(singlePreset.name)
                            .font(.subheadline)
                            .foregroundStyle(StudioColor.muted)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                if !textSize.isAccessibilitySize {
                    StudioGlyph(symbol: "waveform", tint: StudioColor.mint)
                }
            }

            Group {
                if let singlePreset {
                    Button { draftTemplate(from: singlePreset) } label: { createTemplateLabel }
                } else {
                    Menu {
                        presetChoices { draftTemplate(from: $0) }
                    } label: {
                        createTemplateLabel
                    }
                }
            }
            .buttonStyle(StudioButtonStyle(prominent: true))
        }
        .padding(20)
        .studioCard(fill: StudioColor.hero)
    }

    private var createTemplateLabel: some View {
        Label("Create template", systemImage: "plus")
            .frame(maxWidth: .infinity)
    }

    @ViewBuilder
    private var projectsSection: some View {
        homeRow(
            Text("Recent projects")
                .font(.title3.bold())
                .accessibilityAddTraits(.isHeader),
            top: 22, bottom: 8
        )
        if library.projects.isEmpty {
            homeRow(StudioRowMessage(text: "Projects you create appear here.", symbol: "folder"))
        } else {
            ForEach(library.projects) { project in
                let preset = library.preset(for: project)
                let name = preset?.name ?? project.presetId
                homeSwipeRow(.project(project, name: name)) {
                    if preset != nil {
                        Button {
                            path.append(.project(project.id))
                        } label: {
                            StudioRow(
                                title: name,
                                symbol: "film",
                                detail: project.updatedAt.formatted(.dateTime.day().month().hour().minute())
                            )
                        }
                        .buttonStyle(.plain)
                    } else {
                        StudioRowMessage(text: "Unavailable project: \(name)", symbol: "exclamationmark.triangle")
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var recentTemplatesSection: some View {
        homeRow(recentTemplatesHeader, top: 6)
        if library.recentTemplates.isEmpty {
            homeRow(StudioRowMessage(text: "Templates you create appear here.", symbol: "waveform"))
        } else {
            ForEach(library.recentTemplates) { template in
                homeSwipeRow(.template(template)) {
                    Button {
                        path.append(.template(template.id))
                    } label: {
                        templateRowLabel(template)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private var recentTemplatesHeader: some View {
        let layout = textSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0))
            : AnyLayout(HStackLayout(spacing: 12))
        return layout {
            Text("Recent templates")
                .font(.title3.bold())
                .accessibilityAddTraits(.isHeader)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button {
                path.append(.templates)
            } label: {
                Text("See all")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(StudioColor.accent)
                    .padding(.horizontal, 4)
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("See all templates")
        }
    }

    private func homeRow<Content: View>(_ content: Content, top: CGFloat = 5, bottom: CGFloat = 5) -> some View {
        content
            .frame(maxWidth: 600, alignment: .leading)
            .frame(maxWidth: .infinity)
            .listRowInsets(EdgeInsets(top: top, leading: 20, bottom: bottom, trailing: 20))
            .listRowSeparator(.hidden)
            .listRowBackground(Color.clear)
    }

    private func homeSwipeRow<Content: View>(_ deletion: Deletion, @ViewBuilder content: () -> Content) -> some View {
        homeRow(
            HomeDeleteRow(
                title: deletion.title,
                isRevealed: revealedDeleteRow == deletion.rowID,
                setRevealed: { reveal in
                    if reveal {
                        revealedDeleteRow = deletion.rowID
                    } else if revealedDeleteRow == deletion.rowID {
                        revealedDeleteRow = nil
                    }
                },
                requestDeletion: {
                    revealedDeleteRow = nil
                    pendingDeletion = deletion
                },
                content: content()
            )
        )
    }

    private var templatesPage: some View {
        libraryPage("Templates") {
            if !library.presets.isEmpty {
                Menu {
                    presetChoices { draftTemplate(from: $0) }
                } label: {
                    StudioRow(title: "New from preset", symbol: "plus", detail: "Build a template with voice clips", tint: StudioColor.mint)
                }
            }
            if library.templates.isEmpty {
                StudioRowMessage(text: "Templates you create appear here.", symbol: "waveform")
            } else {
                ForEach(library.templates, content: templateRow)
            }
        }
        .toolbar {
            if !library.presets.isEmpty {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Menu("Create project from preset", systemImage: "film") {
                            presetChoices { createProject(using: $0) }
                        }
                        Menu("Bulk export from preset", systemImage: "square.stack.3d.up") {
                            presetChoices { path.append(.presetBulk($0.id)) }
                        }
                    } label: {
                        Label("Preset actions", systemImage: "ellipsis")
                    }
                }
                .studioToolbarItem()
            }
        }
    }

    private func templateRow(_ template: VideoTemplate) -> some View {
        managedRow(.template(template)) {
            NavigationLink(value: Route.template(template.id)) {
                templateRowLabel(template)
            }
        }
    }

    private func templateRowLabel(_ template: VideoTemplate) -> some View {
        StudioRow(title: template.preset.name, symbol: "waveform", detail: metadata(for: template.preset), tint: StudioColor.mint)
    }

    private func presetChoices(action: @escaping (VideoPreset) -> Void) -> some View {
        ForEach(library.presets) { preset in
            Button(preset.name) { action(preset) }
        }
    }

    private func managedRow<Content: View>(_ deletion: Deletion, @ViewBuilder content: () -> Content) -> some View {
        HStack(spacing: 8) {
            content()
            Menu {
                Button(deletion.title, systemImage: "trash", role: .destructive) {
                    pendingDeletion = deletion
                }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.headline)
                    .foregroundStyle(StudioColor.accent)
                    .frame(width: 44, height: 44)
                    .studioCard()
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("More actions for \(deletion.name)")
        }
    }

    private func delete(_ deletion: Deletion) {
        do {
            switch deletion {
            case .project(let project, _): try library.deleteProject(project)
            case .template(let template): try library.deleteTemplate(template)
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    @ViewBuilder
    private func destination(_ route: Route) -> some View {
        switch route {
        case .project(let id):
            if let project = library.projects.first(where: { $0.id == id }),
               let preset = library.preset(for: project) {
                ProjectEditor(projectID: id, preset: preset, library: library)
            }
        case .templates:
            templatesPage
        case .template(let id):
            if let template = library.templates.first(where: { $0.id == id }) {
                templateDetails(template)
            }
        case .presetBulk(let id):
            if let preset = library.presets.first(where: { $0.id == id }) {
                BulkEditor(preset: preset, store: library.store)
            }
        case .templateBulk(let id):
            if let template = library.templates.first(where: { $0.id == id }) {
                BulkEditor(preset: template.preset, store: library.store, template: template)
            }
        }
    }

    private func templateDetails(_ template: VideoTemplate) -> some View {
        libraryPage("Template") {
            StudioPageHeader(title: template.preset.name, subtitle: metadata(for: template.preset), symbol: "waveform")
                .padding(16)
                .studioCard()
            Button { templateDraft = template } label: {
                StudioRow(title: "Edit template", symbol: "slider.horizontal.3", tint: StudioColor.mint)
            }
            Button { createProject(using: template.preset, template: template) } label: {
                StudioRow(title: "Create project", symbol: "plus")
            }
            NavigationLink(value: Route.templateBulk(template.id)) {
                StudioRow(title: "Bulk export", symbol: "square.stack.3d.up", tint: StudioColor.amber)
            }
        }
    }

    private func libraryPage<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 12, content: content)
                .buttonStyle(.plain)
                .padding(20)
                .frame(maxWidth: 600)
                .frame(maxWidth: .infinity)
        }
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .background(StudioColor.background.ignoresSafeArea())
        .studioNavigation()
    }

    private func createProject(using preset: VideoPreset, template: VideoTemplate? = nil) {
        do {
            path.append(.project(try library.create(using: preset, template: template).id))
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func draftTemplate(from preset: VideoPreset) {
        templateDraft = VideoTemplate(preset: VideoPreset(
            schemaVersion: preset.schemaVersion, id: UUID().uuidString,
            name: preset.name, thumbnail: preset.thumbnail, canvas: preset.canvas,
            slots: preset.slots, exportSettings: preset.exportSettings
        ))
    }

    private func metadata(for preset: VideoPreset) -> String {
        let duration = (Double(preset.durationMs) / 1_000).formatted()
        return "\(preset.slots.count) slots · \(duration) s · \(preset.canvas.width) × \(preset.canvas.height)"
    }
}

private struct HomeDeleteRow<Content: View>: View {
    let title: String
    let isRevealed: Bool
    let setRevealed: (Bool) -> Void
    let requestDeletion: () -> Void
    let content: Content

    @Environment(\.layoutDirection) private var layoutDirection
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var dragDistance: CGFloat?

    private let buttonSide: CGFloat = 56
    private let buttonGap: CGFloat = 8

    private var revealDistance: CGFloat { buttonSide + buttonGap }
    private var swipeDirection: CGFloat { layoutDirection == .rightToLeft ? 1 : -1 }
    private var visibleDistance: CGFloat { dragDistance ?? (isRevealed ? revealDistance : 0) }

    var body: some View {
        content
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
            .accessibilityAction(named: Text(title), requestDeletion)
            .gesture(HomeRowPan(handlePan: updateSwipe))
            .offset(x: visibleDistance * swipeDirection)
            .background(alignment: .trailing) {
                Button(action: requestDeletion) {
                    VStack(spacing: 3) {
                        Image(systemName: "trash").font(.body.weight(.semibold))
                        Text("Delete").font(.caption2.weight(.semibold))
                    }
                    .foregroundStyle(.white)
                    .frame(width: buttonSide, height: buttonSide)
                    .background(Color(red: 0.76, green: 0.13, blue: 0.20), in: Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(title)
                .accessibilityHidden(!isRevealed)
                .allowsHitTesting(isRevealed && dragDistance == nil)
                .opacity(visibleDistance > 0 ? 1 : 0)
            }
            .clipped()
            .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: isRevealed)
    }

    private func updateSwipe(_ state: UIGestureRecognizer.State, translation: CGFloat) {
        let rest = isRevealed ? revealDistance : 0
        let distance = min(revealDistance, max(0, rest + translation * swipeDirection))
        switch state {
        case .began, .changed:
            dragDistance = distance
        case .ended, .cancelled, .failed:
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.18)) {
                if state == .ended {
                    setRevealed(distance >= revealDistance / 2)
                }
                dragDistance = nil
            }
        default:
            break
        }
    }
}

private struct HomeRowPan: UIGestureRecognizerRepresentable {
    let handlePan: (UIGestureRecognizer.State, CGFloat) -> Void

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let pan = UIPanGestureRecognizer()
        pan.maximumNumberOfTouches = 1
        pan.delegate = context.coordinator
        return pan
    }

    func handleUIGestureRecognizerAction(_ recognizer: UIPanGestureRecognizer, context: Context) {
        if recognizer.state == .began {
            recognizer.setTranslation(.zero, in: recognizer.view)
        }
        let translation = context.coordinator.initialTranslation + recognizer.translation(in: recognizer.view).x
        handlePan(recognizer.state, translation)
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var initialTranslation: CGFloat = 0

        func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            guard let pan = gestureRecognizer as? UIPanGestureRecognizer else { return false }
            let velocity = pan.velocity(in: pan.view)
            // UIKit may consume the first movement sample when the pan begins.
            initialTranslation = pan.translation(in: pan.view).x
            return abs(velocity.x) > abs(velocity.y)
        }

        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
        ) -> Bool {
            otherGestureRecognizer is UIPanGestureRecognizer
        }
    }
}

private struct StudioRowMessage: View {
    let text: String
    let symbol: String

    var body: some View {
        HStack(spacing: 12) {
            StudioGlyph(symbol: symbol)
            Text(text)
                .font(.subheadline)
                .foregroundStyle(StudioColor.muted)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(12)
        .studioCard()
    }
}

extension View {
    func projectError(_ message: Binding<String?>) -> some View {
        alert("ClipStencil", isPresented: Binding(
            get: { message.wrappedValue != nil },
            set: { if !$0 { message.wrappedValue = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(message.wrappedValue ?? "")
        }
    }
}
