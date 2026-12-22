import SwiftUI

/// What the app has to say of another device, over the tab bar until the user
/// closes it.
struct NoticeCard<Actions: View, Content: View>: View {
    let title: LocalizedStringKey
    let systemImage: String
    let close: () -> Void
    @ViewBuilder let actions: Actions
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Label(title, systemImage: systemImage)
                    .fontWeight(.semibold)
                Spacer()
                actions
                    .fontWeight(.semibold)
                Button(action: close) {
                    Image(systemName: "xmark")
                        .fontWeight(.semibold)
                        .foregroundStyle(.secondary)
                }
                .accessibilityLabel("Close")
            }
            content
        }
        .font(.subheadline)
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
        .padding(.horizontal, 12)
        .padding(.bottom, 6)
        .transition(.move(edge: .bottom).combined(with: .opacity))
    }
}

/// Workouts deleted on another device that Apple Health still has: whether
/// they go there too is the user's to say.
struct LeftInHealthRow: View {
    let left: Int
    let removed: Int
    let remove: () -> Void

    var body: some View {
        if left > 0 {
            HStack(alignment: .firstTextBaseline) {
                Text(left == 1 ? "Still in Apple Health." : "\(left) of them still in Apple Health.")
                Spacer()
                Button("Remove There Too", action: remove)
                    .fontWeight(.semibold)
                    .buttonStyle(.borderless)
            }
        } else if removed > 0 {
            Text("Removed from Apple Health.")
                .foregroundStyle(.secondary)
        }
    }
}
