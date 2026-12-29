import SwiftUI

@main
struct WristDemoWatchApp: App {
    var body: some Scene {
        WindowGroup {
            WatchHomeView()
        }
    }
}

struct WatchHomeView: View {
    @AppStorage("installationTestCount") private var count = 0

    var body: some View {
        ScrollView {
            VStack(spacing: 7) {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 27))
                    .foregroundStyle(.mint)
                    .accessibilityHidden(true)

                Text("Hello, S12!")
                    .font(.headline)

                Text("原生 watchOS Demo")
                    .font(.caption2)
                    .foregroundStyle(.secondary)

                Text(count.formatted())
                    .font(.system(size: 28, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .accessibilityLabel("当前计数 \(count)")

                Button {
                    if count < 999_999 {
                        count += 1
                    }
                } label: {
                    Label("测试 +1", systemImage: "plus.circle")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .tint(.mint)

                Button("重置计数", role: .destructive) {
                    count = 0
                }
                .buttonStyle(.borderless)
                .font(.caption2)
            }
            .padding(.horizontal, 3)
            .padding(.vertical, 4)
        }
    }
}
