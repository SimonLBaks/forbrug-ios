import SwiftUI
import CoreMotion
import LocalAuthentication

@MainActor
final class Privacy: ObservableObject {
    @Published private(set) var required = UserDefaults.standard.bool(forKey: "lock-app")
    @Published private(set) var shake = UserDefaults.standard.bool(forKey: "shake-cover")
    @Published private(set) var hidden = UserDefaults.standard.bool(forKey: "lock-app")
    @Published private(set) var checking = false
    @Published var warning: String?
    private let motion = CMMotionManager()
    private var context: LAContext?
    private var running = false
    private var bump: TimeInterval = 0

    func phase(_ phase: ScenePhase) {
        running = phase == .active
        if phase == .background {
            context?.invalidate()
            if required { hidden = true }
        }
        observeMotion()
    }

    func hide() {
        hidden = true
        observeMotion()
    }

    func setShake(_ value: Bool) {
        shake = value
        UserDefaults.standard.set(value, forKey: "shake-cover")
        observeMotion()
    }

    private func observeMotion() {
        motion.stopAccelerometerUpdates()
        guard running, !hidden, shake, motion.isAccelerometerAvailable else { return }
        motion.accelerometerUpdateInterval = 0.06
        motion.startAccelerometerUpdates(to: .main) { [weak self] data, _ in
            guard let data else { return }
            let a = data.acceleration
            guard a.x*a.x + a.y*a.y + a.z*a.z > 6.25 else { return }
            let now = data.timestamp
            Task { @MainActor in
                guard let self, self.running, !self.hidden, self.shake else { return }
                let span = now - self.bump
                if span > 0.1 && span < 0.7 { self.hide() }
                if span > 0.1 { self.bump = now }
            }
        }
    }

    func reveal() async {
        if !required { hidden = false; observeMotion(); return }
        if await authenticate() { hidden = false; observeMotion() }
    }

    func setRequired(_ value: Bool) async {
        guard await authenticate() else { return }
        required = value
        UserDefaults.standard.set(value, forKey: "lock-app")
    }

    private func authenticate() async -> Bool {
        guard !checking else { return false }
        let local = LAContext()
        context = local
        checking = true
        defer { checking = false; context = nil }
        do {
            return try await local.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: "Access your private spending history")
        } catch {
            if (error as? LAError)?.code == .passcodeNotSet {
                warning = "Set a device passcode to use the Forbrug lock."
            }
            return false
        }
    }
}

struct PrivacyCover: View {
    @EnvironmentObject private var privacy: Privacy
    var body: some View {
        VStack(spacing: 18) {
            Image(systemName: privacy.required ? "lock.shield.fill" : "eye.slash.fill")
                .font(.largeTitle).foregroundStyle(Color.pine)
            Text("Forbrug").font(.title.bold())
            Button(privacy.required ? "Unlock" : "Show spending") {
                Task { await privacy.reveal() }
            }.buttonStyle(.borderedProminent).disabled(privacy.checking)
            if let warning = privacy.warning { Text(warning).font(.footnote) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.canvas.ignoresSafeArea())
    }
}

// Recognizable text marks are drawn locally. No merchant is queried when
// someone's transaction list appears.
struct MerchantBadge: View {
    let row: Posting
    let group: Category

    private static let marks: [String: (String, Color, Color)] = [
        "netto": ("netto", .yellow, .black), "føtex": ("føtex", .indigo, .white),
        "rema 1000": ("REMA", .blue, .white), "bilka": ("bilka", .cyan, .black),
        "lidl": ("LIDL", .yellow, .blue), "coop": ("coop", .red, .white),
        "spotify": ("SP", .green, .black), "netflix": ("N", .black, .red),
        "wolt": ("Wolt", .cyan, .black), "ikea": ("IKEA", .blue, .yellow),
        "dsb": ("DSB", .red, .white), "apple": ("apple", .black, .white),
        "youtube": ("YT", .red, .white), "zalando": ("Z", .orange, .white),
        "h&m": ("H&M", .white, .red), "jysk": ("JYSK", .blue, .white)
    ]

    var body: some View {
        if let merchant = Merchant.match(row.text), let mark = Self.marks[merchant.name.lowercased()] {
            Text(mark.0).font(.system(size: 21, weight: .black, design: .rounded))
                .lineLimit(1).minimumScaleFactor(0.42).foregroundStyle(mark.2)
                .padding(3).frame(width: 38, height: 38)
                .background(mark.1, in: RoundedRectangle(cornerRadius: 13))
                .accessibilityHidden(true)
        } else { Badge(group: group) }
    }
}
