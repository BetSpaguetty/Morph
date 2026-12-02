//
//  HomeView.swift
//  Morph
//
//  Created by Betsabé Oliveira Nogueira on 13/11/26.
//
import SwiftUI

struct HomeView: View {
    @Environment(MorphRouter.self) private var router
    @Environment(SineTonePlayer.self) private var tonePlayer: SineTonePlayer?

    // Tom marrom-oliva profundo e quente para integrar a logo à iluminação amarelada da tela
    private let logoTopColor = Color(red: 0.235, green: 0.200, blue: 0.086)    // #3C3316
    private let logoBottomColor = Color(red: 0.180, green: 0.153, blue: 0.063) // #2E2710

    var body: some View {
        GeometryReader { geometry in
            let horizontalInset: CGFloat = 20
            let verticalInset: CGFloat = 16
            let availableWidth = max(0, geometry.size.width - horizontalInset * 2)
            let availableHeight = max(0, geometry.size.height - verticalInset * 2)
            let scale = min(1, min(availableWidth / 620, availableHeight / 430))
            let logoWidth = 620 * scale
            let logoHeight = 200 * scale
            let buttonWidth = 350 * scale
            let buttonHeight = 100 * scale

            VStack(spacing: 10 * scale) {
                Image("logo_morph")
                    .renderingMode(.template)
                    .resizable()
                    .scaledToFit()
                    .foregroundStyle(
                        LinearGradient(
                            colors: [logoTopColor, logoBottomColor],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .opacity(0.90)
                    .frame(width: logoWidth, height: logoHeight)

                Button {
                    let openEditor = {
                        guard router.current == nil else { return }
                        router.push(.editor(fileID: nil))
                    }
                    if let tonePlayer {
                        tonePlayer.duckAndPerform(hold: 0.40, action: openEditor)
                    } else {
                        openEditor()
                    }
                } label: {
                    Image("botao_create")
                        .resizable()
                        .scaledToFit()
                        .frame(width: buttonWidth, height: buttonHeight)
                        .crtHitAdjusted()
                }
                .buttonStyle(.plain)

                Button {
                    let openFiles = {
                        guard router.current == nil else { return }
                        router.push(.files)
                    }
                    if let tonePlayer {
                        tonePlayer.duckAndPerform(hold: 0.30, action: openFiles)
                    } else {
                        openFiles()
                    }
                } label: {
                    Image("botao_files")
                        .resizable()
                        .scaledToFit()
                        .frame(width: buttonWidth, height: buttonHeight)
                        .crtHitAdjusted()
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, horizontalInset)
            .padding(.vertical, verticalInset)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .blendMode(.multiply)
    }
}

#Preview {
    ZStack {
        Color(red: 0.910, green: 0.847, blue: 0.588) // #E8D896
            .ignoresSafeArea()
        HomeView()
            .environment(MorphRouter())
    }
}
