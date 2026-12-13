import SwiftUI

struct ImageTranslationPreview: View {
    @EnvironmentObject private var model: AppModel
    let pending: PendingImageTranslation

    var body: some View {
        let image = NSImage(data: pending.data)
        VStack(alignment: .leading, spacing: 10) {
            ParagraphReadingViewport {
                VStack(alignment: .leading, spacing: 10) {
                    Text(L("Send this image to %@?", pending.configuration.destination))
                        .font(.headline)
                        .fixedSize(horizontal: false, vertical: true)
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
            }
            HStack {
                Button(L("Reselect Region")) { model.beginManualParagraphRegionSelection() }
                Spacer()
                Button(L("Cancel")) { model.dismissOverlay() }
                Button(L("Send Image")) { model.confirmImageTranslation(id: pending.id) }
                    .buttonStyle(.borderedProminent)
                    .disabled(image == nil || model.settings.localQueriesOnly)
            }
            .controlSize(.small)
        }
        .padding(16)
    }
}
