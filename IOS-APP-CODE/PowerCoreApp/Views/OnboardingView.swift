import SwiftUI

struct OnboardingView: View {
    let completed: () -> Void
    @State private var page = 0

    private let pages: [OnboardingPage] = [
        .init(
            image: "StoryMeteorEvent",
            eyebrow: "THE GREAT METEOR EVENT",
            title: "The meteor did not explode. It fractured.",
            body: "Glowing shards landed near a few unexpected riders. Nobody knows why the fragments chose them."
        ),
        .init(
            image: "StoryAwakening",
            eyebrow: "AWAKEN THE CORE",
            title: "Attach it. Move. Watch it wake.",
            body: "A Power Core reacts to speed and motion with light, sound, energy, and a personality of its own."
        ),
        .init(
            image: "StoryResonance",
            eyebrow: "CORE RESONANCE",
            title: "Every shard remembers the others.",
            body: "When riders get close, their Cores recognize one another and unlock shared missions and energy bonuses."
        ),
        .init(
            image: "StoryGuardian",
            eyebrow: "BUILT FOR BOTH WORLDS",
            title: "Adventure for kids. Tools for parents.",
            body: "The kid experience stays magical while Guardian Mode keeps battery, ride, and future safety features organized."
        )
    ]

    var body: some View {
        ZStack {
            PowerCoreBackground()
            VStack(spacing: 16) {
                HStack {
                    Image("MeteorMark")
                        .resizable()
                        .scaledToFit()
                        .frame(width: 46, height: 34)
                    Spacer()
                    Text("\(page + 1) / \(pages.count)")
                        .font(.caption.bold())
                        .foregroundStyle(PowerCoreTheme.textPrimary.opacity(0.65))
                }
                .padding(.horizontal)

                TabView(selection: $page) {
                    ForEach(Array(pages.enumerated()), id: \.offset) { index, item in
                        VStack(spacing: 20) {
                            Image(item.image)
                                .resizable()
                                .scaledToFill()
                                .frame(maxWidth: .infinity)
                                .frame(height: 255)
                                .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
                                .overlay(RoundedRectangle(cornerRadius: 26).stroke(PowerCoreTheme.textPrimary.opacity(0.16)))

                            VStack(spacing: 12) {
                                Text(item.eyebrow)
                                    .font(.caption.bold())
                                    .tracking(2)
                                    .foregroundStyle(PowerCoreTheme.orange)
                                Text(item.title)
                                    .font(PowerCoreTheme.displayFont(30))
                                    .multilineTextAlignment(.center)
                                    .foregroundStyle(PowerCoreTheme.textPrimary)
                                Text(item.body)
                                    .font(.body)
                                    .multilineTextAlignment(.center)
                                    .foregroundStyle(PowerCoreTheme.textPrimary.opacity(0.72))
                                    .padding(.horizontal, 6)
                            }
                            Spacer()
                        }
                        .padding(.horizontal)
                        .tag(index)
                    }
                }
                .tabViewStyle(.page(indexDisplayMode: .always))

                Button {
                    if page == pages.count - 1 {
                        completed()
                    } else {
                        withAnimation { page += 1 }
                    }
                } label: {
                    Label(page == pages.count - 1 ? "BEGIN DISCOVERY" : "CONTINUE", systemImage: "arrow.right")
                }
                .buttonStyle(PrimaryGlowButtonStyle())
                .padding(.horizontal)
                .padding(.bottom, 10)
            }
            .padding(.top, 12)
        }
    }
}

private struct OnboardingPage {
    let image: String
    let eyebrow: String
    let title: String
    let body: String
}
