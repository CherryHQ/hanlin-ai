import LocalAuthentication
import SwiftUI

/// Optional Face ID / Touch ID / device passcode lock for the app.
@MainActor
final class AppBiometricLock: ObservableObject {
    static let shared = AppBiometricLock()
    static let enabledKey = "hanlin.biometricLockEnabled"

    @Published var isEnabled: Bool {
        didSet {
            UserDefaults.standard.set(isEnabled, forKey: Self.enabledKey)
            if !isEnabled { isLocked = false }
        }
    }
    @Published private(set) var isLocked = false
    @Published private(set) var errorMessage: String?

    private init() {
        let enabled = UserDefaults.standard.bool(forKey: Self.enabledKey)
        self.isEnabled = enabled
        self.isLocked = enabled
    }

    func lockIfEnabled() {
        if isEnabled {
            isLocked = true
            errorMessage = nil
        }
    }

    func unlock() async {
        guard isLocked else { return }
        let context = LAContext()
        var error: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) else {
            errorMessage = error?.localizedDescription ?? String(localized: "设备未启用面容 ID 或密码解锁。")
            return
        }
        do {
            let reason = String(localized: "解锁翰林院以访问您的对话与个人数据")
            let ok = try await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason)
            if ok {
                isLocked = false
                errorMessage = nil
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

struct BiometricLockOverlay: View {
    @ObservedObject var lock: AppBiometricLock

    var body: some View {
        ZStack {
            Color(.systemBackground).ignoresSafeArea()
            VStack(spacing: 20) {
                Image(systemName: "lock.shield")
                    .font(.system(size: 52))
                    .foregroundColor(.hlBluefont)
                Text("翰林院已锁定")
                    .font(.title2.bold())
                if let errorMessage = lock.errorMessage {
                    Text(verbatim: errorMessage)
                        .font(.caption)
                        .foregroundColor(.secondary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal)
                }
                Button {
                    Task { await lock.unlock() }
                } label: {
                    Label("使用面容 ID 或密码解锁", systemImage: "faceid")
                        .padding(.horizontal, 20)
                        .padding(.vertical, 10)
                }
                .buttonStyle(.borderedProminent)
            }
            .padding()
        }
        .task { await lock.unlock() }
    }
}
