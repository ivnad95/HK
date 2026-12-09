import HousekeepingCore
import SwiftUI

/// One explained recommendation, using the existing review and navigation paths.
struct SmartCareNextStep: View {
    let recommendation: SmartCareRecommendation
    let model: SmartCareModel
    let flow: ModuleFlow

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: Metrics.gap) {
                explanation
                Spacer(minLength: Metrics.gap)
                action
            }
            VStack(alignment: .leading, spacing: Metrics.gap) {
                explanation
                action
            }
        }
        .padding(Metrics.card)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassSurface(cornerRadius: Metrics.cardRadius)
        .accessibilityElement(children: .contain)
    }

    private var explanation: some View {
        VStack(alignment: .leading, spacing: Metrics.tight) {
            SectionCaption("Suggested next step")
            Text(title).font(TypeScale.headline)
                .accessibilityAddTraits(.isHeader)
            Text(reason).font(TypeScale.body).foregroundStyle(Palette.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var title: String {
        switch recommendation {
        case .review(let part, let bytes): "Review \(Format.bytes(bytes)) in \(part.title)"
        case .startup(let items): "Check \(Format.items(items)) that start in the background"
        case .privacy: "Review your browser traces"
        case .access: "Complete the checks macOS couldn't allow"
        }
    }

    private var reason: String {
        switch recommendation {
        case .review(let part, _):
            part == .duplicates
                ? "This is your largest remaining space opportunity. Review exact copies; one copy of every set stays."
                : "This is your largest remaining space opportunity. Choose what to keep before confirming a move to the \(TrashWording.name)."
        case .startup:
            "These items are unsigned, use Apple-like names, or point to missing programs. These are review signals, not a malware verdict."
        case .privacy:
            "Browser history and website data were found. Clearing cookies can sign you out, so you choose them in Privacy & Integrity."
        case .access:
            "Some locations couldn't be read. Allow Full Disk Access in System Settings, then scan again; a missing result doesn't mean there's nothing there."
        }
    }

    private var action: some View {
        Button(actionTitle) {
            switch recommendation {
            case .review(let part, _):
                if let group = model.group(part) { flow.review(group: group) }
            case .startup: model.openPerformance()
            case .privacy: model.openProtection()
            case .access: model.openFullDiskAccess()
            }
        }
        .buttonStyle(SecondaryButtonStyle())
        .fixedSize()
    }

    private var actionTitle: String {
        switch recommendation {
        case .review: "Review Items"
        case .startup: "Open Resource Monitor"
        case .privacy: "Open Privacy & Integrity"
        case .access: "Open System Settings"
        }
    }
}
