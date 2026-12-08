import SwiftUI

struct FeedbackMessage: Equatable {
    enum Tone: Equatable {
        case info
        case success
        case warning
        case error
    }

    let text: String
    let tone: Tone

    init(_ text: String, tone: Tone = .info) {
        self.text = text
        self.tone = tone
    }

    var color: Color {
        switch tone {
        case .info, .success: .secondary
        case .warning: .orange
        case .error: .red
        }
    }
}

struct FeedbackFooterText: View {
    let message: FeedbackMessage

    var body: some View {
        Group {
            if message.tone == .success {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                        .symbolRenderingMode(.hierarchical)
                    Text(message.text)
                        .foregroundStyle(.secondary)
                }
            } else {
                Text(message.text)
                    .foregroundStyle(message.color)
            }
        }
        .font(.footnote)
    }
}
