import SwiftUI

struct ImageTranslationPreview: View {
    @EnvironmentObject private var model: AppModel
    let pending: PendingImageTranslation

    var body: some View {
        switch pending.payload {
        case .image(let data, let configuration):
            let image = NSImage(data: data)
            preview(title: L("Send this image to %@?", configuration.destination),
                    action: L("Send Image"), isValid: image != nil) {
                if let image {
                    Image(nsImage: image)
                        .resizable()
                        .scaledToFit()
                        .frame(maxWidth: .infinity, maxHeight: 180)
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                        .overlay(RoundedRectangle(cornerRadius: 6).stroke(.secondary.opacity(0.35)))
                        .accessibilityLabel(Text(L("Selected area")))
                } else {
                    Text(L("Image translation failed"))
                }
            }
        case .text(let plan, let service):
            preview(
                title: L("Only the recognized text below will be sent to %@. The image stays on this Mac.", service.destination),
                action: L("Send Text"), isValid: !plan.texts.isEmpty
            ) {
                if let configuration = service.configuration {
                    Text(verbatim: "\(L("Model")) · \(configuration.model)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Text(verbatim: plan.texts.joined(separator: "\n"))
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func preview(
        title: String,
        action: String,
        isValid: Bool,
        @ViewBuilder content: () -> some View
    ) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            ParagraphReadingViewport {
                VStack(alignment: .leading, spacing: 10) {
                    Text(title)
                        .font(.headline)
                        .fixedSize(horizontal: false, vertical: true)
                    content()
                }
            }
            HStack {
                Button(L("Reselect Region")) { model.beginManualParagraphRegionSelection() }
                Spacer()
                Button(L("Cancel")) { model.dismissOverlay() }
                Button(action) { model.confirmImageTranslation(id: pending.id) }
                    .buttonStyle(.borderedProminent)
                    .disabled(!isValid || model.settings.localQueriesOnly)
            }
            .controlSize(.small)
        }
        .padding(16)
    }
}
