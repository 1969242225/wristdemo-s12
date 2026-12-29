import SwiftUI

@main
struct WristDemoApp: App {
    var body: some Scene {
        WindowGroup {
            PhoneHomeView()
        }
    }
}

struct PhoneHomeView: View {
    var body: some View {
        NavigationStack {
            VStack(spacing: 20) {
                Image(systemName: "applewatch.radiowaves.left.and.right")
                    .font(.system(size: 62, weight: .medium))
                    .foregroundStyle(.mint)
                    .accessibilityHidden(true)
                Text("腕上 Demo")
                    .font(.largeTitle.bold())
                Text("iPhone 宿主已启动")
                    .font(.headline)
                    .foregroundStyle(.secondary)
                VStack(alignment: .leading, spacing: 12) {
                    Label("打开 Apple Watch 上的「腕上 Demo」", systemImage: "applewatch")
                    Label("点击手表按钮，检查计数是否增加", systemImage: "hand.tap")
                    Label("关闭后重新打开，验证本地保存", systemImage: "checkmark.circle")
                }
                .font(.body)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(20)
                .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 20))
                Text("测试版 0.1 · 无需联网或登录")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            .padding(24)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .navigationTitle("安装验证")
            .navigationBarTitleDisplayMode(.inline)
        }
    }
}
