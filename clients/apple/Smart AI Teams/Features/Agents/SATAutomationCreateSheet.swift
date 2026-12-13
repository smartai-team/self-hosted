import SwiftUI

/// Shared entry point for custom setup or the canonical web template catalog.
struct SATAutomationCreateSheet: View {
    @Environment(AppSession.self) private var session
    @Environment(\.satTheme) private var theme
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var dynamicType
    let section: SATAutomationSection
    let agents: [AgentSummary]
    let scope: SATAutomationWorkspaceScope
    var workflowsAllowed: () -> Bool?
    var retryWorkflowAccess: () -> Void
    var onCreated: (CronJobItem) -> Void
    var onWorkflowCreated: (SATWorkflow) -> Void
    var onAccessDenied: () -> Void
    @State private var showingForm = false
    @State private var picked: SATAutomationTemplate?
    @State private var workflowCreation = SATWorkflowCreationState()

    var body: some View {
        Group {
            if showingForm {
                if section == .workflows {
                    SATNewWorkflowSheet(agents: agents, scope: scope, template: picked, model: workflowCreation, canCreate: workflowsAllowed,
                                        onBack: back, onCreated: onWorkflowCreated, onAccessDenied: onAccessDenied, onRetryAccess: retryWorkflowAccess)
                } else {
                    NewAutomationSheet(agents: agents, initialSection: section, initialTemplate: picked, onBack: back, onCreated: onCreated)
                }
            } else {
                picker
            }
        }
        .onChange(of: SATAutomationWorkspaceScope(session: session)) { _, current in
            if current != scope { dismiss() }
        }
    }

    private func back() { showingForm = false; picked = nil }

    private var picker: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 22) {
                    SATButton(title: "Create your own", systemImage: "square.and.pencil", kind: .primary, isLoading: false) {
                        picked = nil; workflowCreation = SATWorkflowCreationState(); showingForm = true
                    }
                    .disabled(section == .workflows && workflowsAllowed() != true)
                    if section == .workflows, workflowsAllowed() == nil {
                        Button("Retry access check", action: retryWorkflowAccess).font(.satCaption)
                    }
                    HStack(spacing: 14) {
                        Rectangle().fill(theme.palette.border).frame(height: 1)
                        Text("OR").font(.satCaption.weight(.semibold)).foregroundStyle(theme.palette.textMuted)
                        Rectangle().fill(theme.palette.border).frame(height: 1)
                    }
                    .accessibilityElement(children: .ignore).accessibilityLabel("Or")
                    Text("Pick a Template").font(.satTitle3).foregroundStyle(theme.palette.text)
                        .accessibilityAddTraits(.isHeader)
                    switch SATAutomationTemplateCatalog.bundled {
                    case .success(let catalog):
                        SATTemplateWaterfallLayout(columns: dynamicType.isAccessibilitySize ? 1 : 2, spacing: 12) {
                            ForEach(catalog.templates(for: section)) { template in
                                Button {
                                    picked = template
                                    workflowCreation = SATWorkflowCreationState(draft: template.workflow ?? .blank)
                                    showingForm = true
                                } label: { templateCard(template) }
                                .buttonStyle(SATPressStyle())
                                .accessibilityElement(children: .ignore)
                                .accessibilityLabel("Use \(template.title) template")
                                .accessibilityAddTraits(.isButton)
                                .accessibilityHint(template.accessibilitySummary)
                                .disabled(section == .workflows && workflowsAllowed() != true)
                            }
                        }
                    case .failure:
                        SATEmptyState(icon: "square.grid.2x2", title: "Templates unavailable", message: "You can still create your own. Please update the app to restore templates.")
                    }
                }
                .padding(16)
            }
            .background(theme.palette.bg)
            .navigationTitle(section.createTitle)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
    }

    private func templateCard(_ template: SATAutomationTemplate) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Image(template.assetName)
                .resizable().aspectRatio(template.coverRatio, contentMode: .fit)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 7) {
                Text(template.title).font(.satSubheadline.weight(.semibold)).foregroundStyle(theme.palette.text)
                    .fixedSize(horizontal: false, vertical: true)
                if let detail = template.detail {
                    Text(detail).font(.satCaption).foregroundStyle(theme.palette.textMuted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                HStack(spacing: 4) {
                    Image("SATLogo").resizable().scaledToFit().frame(width: 20, height: 20)
                    if template.kind == .workflow, let draft = template.workflow {
                        ForEach(Array(Set(draft.nodes.map(\.kind))).sorted(), id: \.self) { kind in
                            Image(systemName: kind == "human" ? "person.crop.circle" : kind == "agent" ? "sparkles" : kind == "start" ? "play.circle" : "checkmark.circle")
                                .font(.caption).foregroundStyle(theme.palette.textMuted)
                        }
                    } else if !template.toolIds.isEmpty {
                        Text(template.toolLabels.prefix(3).joined(separator: " · "))
                            .font(.system(size: 9, weight: .medium)).foregroundStyle(theme.palette.textMuted)
                            .lineLimit(2)
                    }
                }
                .accessibilityHidden(true)
            }
            .padding(11)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(theme.palette.surfaceMuted)
        .clipShape(RoundedRectangle(cornerRadius: 15, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 15, style: .continuous).stroke(theme.palette.border.opacity(0.5), lineWidth: 1))
    }

}

/// Intrinsic-height cards packed into the shortest column, in source reading order.
struct SATTemplateWaterfallLayout: Layout {
    var columns: Int
    var spacing: CGFloat
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 340
        return CGSize(width: width, height: placements(width: width, subviews: subviews).height)
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let packed = placements(width: bounds.width, subviews: subviews)
        for (index, point) in packed.points.enumerated() {
            subviews[index].place(at: CGPoint(x: bounds.minX + point.x, y: bounds.minY + point.y), anchor: .topLeading,
                                 proposal: .init(width: packed.width, height: nil))
        }
    }
    private func placements(width: CGFloat, subviews: Subviews) -> (points: [CGPoint], width: CGFloat, height: CGFloat) {
        let count = max(1, columns)
        let cardWidth = max(1, (width - CGFloat(count - 1) * spacing) / CGFloat(count))
        var heights = Array(repeating: CGFloat.zero, count: count)
        var points: [CGPoint] = []
        for view in subviews {
            let column = heights.indices.min(by: { heights[$0] < heights[$1] }) ?? 0
            points.append(CGPoint(x: CGFloat(column) * (cardWidth + spacing), y: heights[column]))
            heights[column] += view.sizeThatFits(.init(width: cardWidth, height: nil)).height + spacing
        }
        return (points, cardWidth, max(0, (heights.max() ?? 0) - (subviews.isEmpty ? 0 : spacing)))
    }
}
