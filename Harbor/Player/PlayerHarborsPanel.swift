import SwiftUI

/// Moves the film to Harbor on another device at home. The first time, that one shows a code to type here.
struct HarborsPanel: View {
    let vm: PlayerViewModel
    @State private var cast = HarborCast.shared
    @State private var code = ""
    @FocusState private var typing: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            switch cast.stage {
            case .code(let peer), .checking(let peer): codeEntry(peer)
            default: list
            }
        }
        .onAppear { cast.begin() }
        .onDisappear { cast.end() }
    }

    @ViewBuilder
    private var list: some View {
        note("It goes on over there from where you are now.")
        if let problem = cast.problem { note(problem, color: .ink) }
        ForEach(cast.peers) { peer in
            PlayerPanelRow(title: peer.name, detail: cast.isPaired(peer) ? peer.brand : "\(peer.brand) · asks for a code the first time",
                           isLoading: cast.stage.peer == peer) {
                Haptics.tap()
                cast.pick(peer, vm.castJob)
            } accessory: {
                Image(systemName: peer.symbol).foregroundStyle(Color.ink).frame(width: 28)
            }
            .disabled(cast.stage.isBusy)
        }
        if cast.peers.isEmpty {
            if cast.looking {
                HStack(spacing: 10) { ProgressView().tint(Color.ink); note("Looking for other Harbors…") }.padding(.leading, 14)
            } else if cast.problem == nil {
                note("No other Harbor is open on this Wi-Fi. Open Harbor on the other device. On a computer, also let other devices find it in Settings, Remotes.")
            }
        }
    }

    @ViewBuilder
    private func codeEntry(_ peer: HarborPeer) -> some View {
        note("Type the code shown on \(peer.name)")
        TextField("0000", text: $code)
            .font(Studio.on ? .studio(28, .semibold) : .system(size: 34, weight: .bold, design: .rounded)).monospacedDigit().multilineTextAlignment(.center)
            .foregroundStyle(Color.ink)
            .keyboardType(.numberPad).textContentType(.oneTimeCode)
            .focused($typing)
            .padding(.vertical, 10)
            .background(Studio.on ? Color.elevated : Color.white.opacity(0.1), in: RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
            .padding(.horizontal, 14)
            .accessibilityLabel("Code")
            .onChange(of: code) { _, now in
                let digits = String(now.filter(\.isASCII).filter(\.isNumber).prefix(4))
                if digits != now { code = digits } else if digits.count == 4 { cast.submit(code: digits) }
            }
            .onChange(of: cast.problem) { if cast.problem != nil { code = "" } }
            .onAppear { code = ""; typing = true }
        if let problem = cast.problem { note(problem, color: .ink) }
        PlayerPanelRow(title: "Back", isLoading: cast.stage.isBusy) { cast.back() }
    }

    private func note(_ text: String, color: Color = .inkMuted) -> some View {
        Text(text).font(.footnote).foregroundStyle(color)
            .padding(.horizontal, 14).padding(.vertical, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}
