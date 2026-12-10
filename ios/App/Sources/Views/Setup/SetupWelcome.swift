// Welcome (OnboardingScreen.welcome), Home with no saved scooter: the hero, "Your scooter, no cloud" at 32 sp, the four
// feature tiles, then Get started, Restore Volt backup and "I already have an owner file" pinned at the foot. Get
// started opens the path page; the link opens the owner-file page over it. Settings stays reachable from the gear (the
// iPhone has no scooter-less Home to Skip to: Home without a scooter is this page).

import SwiftUI
import UIKit
import VoltKit

struct SetupWelcomeView: View {
    @EnvironmentObject private var router: Router

    var body: some View {
        SetupPage(page: .welcome) {
            SetupHero(badge: false, descriptor: nil)
                .frame(height: CGFloat(SetupLayout.heroHeight(madeKey: false, screenHeight: 0)))
            SetupHeading(text: SetupText.welcomeTitle, big: true)
                .padding(.top, SetupLayout.heroGap)
            SetupWelcomeTiles()
                .padding(.top, SetupLayout.tilesTop)
        } bottom: {
            Button(SetupText.getStarted) { SetupSession.open(router: router, rerun: false) }
                .buttonStyle(SetupPrimaryButtonStyle())
                .accessibilityIdentifier("setup-get-started")
            Button(SetupText.restoreTitle) { AppSession.current?.askBackup(restore: true) }
                .buttonStyle(SetupSecondaryButtonStyle())
                .accessibilityLabel(SetupText.welcomeRestoreSpoken)
                .accessibilityIdentifier("onboarding-restore-backup")
                .padding(.top, SetupLayout.restoreTop)
            SetupLink(title: SetupText.haveOwnerFile) {
                SetupSession.open(router: router, rerun: false, then: .ownerFile, path: .ownerFile)
            }
            .accessibilityIdentifier("setup-have-owner-file")
        }
        // Welcome is Home's root: the gear (Settings) floats in the corner over the hero, so the page starts where
        // Android's does (no bar above it).
        .overlay(alignment: .topTrailing) {
            Button { router.path = [.settings] } label: {
                VoltLineIcon(key: "gear", size: 20)
                    .foregroundStyle(VoltPalette.text)
                    .frame(width: 44, height: 44)
                    .background(Circle().fill(VoltPalette.surface))
            }
            .buttonStyle(.voltDisc)
            .accessibilityLabel(L.settings)
            .padding(.trailing, SetupLayout.pageSide).padding(.top, SetupLayout.pageTop)
        }
    }
}

/// features(): four tiles in a row, each an icon over its one-line word; read as one item.
struct SetupWelcomeTiles: View {
    var body: some View {
        HStack(spacing: SetupLayout.tileGap) {
            ForEach(SetupLayout.tiles, id: \.icon) { tile in
                VStack(spacing: SetupLayout.tileLabelTop) {
                    VoltLineIcon(key: tile.icon, size: SetupLayout.tileIcon)
                        .foregroundStyle(VoltPalette.accent)
                    // The narrow label ladder (fitTileLabel): the full word while it fits, else its short rung, else the
                    // icon alone (the row is read as one item, so no word is lost); never a word cut mid-way. The
                    // last rung keeps the label's height so the four tiles stay level.
                    ViewThatFits(in: .horizontal) {
                        Text(TextCatalog.string(tile.key)).lineLimit(1)
                        Text(TextCatalog.string(tile.short)).lineLimit(1)
                        Text(TextCatalog.string(tile.short)).lineLimit(1).hidden().frame(width: 0)
                    }
                    .font(VoltTypeSpec(.regular, CGFloat(SetupLayout.tileLabel), .subheadline).font)
                    .foregroundStyle(VoltPalette.muted)
                }
                .padding(.horizontal, SetupLayout.tilePaddingH)
                .padding(.top, SetupLayout.tilePaddingTop)
                .padding(.bottom, SetupLayout.tilePaddingBottom)
                .frame(maxWidth: .infinity)
                .background(RoundedRectangle(cornerRadius: SetupLayout.tileRadius, style: .continuous).fill(VoltPalette.surface))
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(SetupText.welcomeTilesSpoken)
    }
}

/// Hero: the scooter's photo over a soft red floor glow; the last page adds the green check badge. Welcome shows the
/// UT5 MAX as a generic picture; the last page the connected model's own photo, the UT5 MAX's when it has none.
struct SetupHero: View {
    let badge: Bool
    let descriptor: DeviceDescriptor?
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let own = Self.ownPhoto(descriptor)
        let photo = own ?? Self.genericPhoto
        Canvas { context, size in
            let w = Double(size.width), h = Double(size.height)
            let aspect = photo.map { Double($0.size.width / max(1, $0.size.height)) }
            let g = SetupLayout.hero(width: w, height: h, photoAspect: aspect)
            let dark = scheme == .dark
            // The glow: a radial gradient squashed to 28% of its height about its centre.
            var glow = context
            glow.translateBy(x: g.glowX, y: g.glowY)
            glow.scaleBy(x: 1, y: 0.28)
            let r = g.glowRadius
            let alpha = SetupLayout.glowAlpha(dark: dark) / 255
            glow.fill(Path(ellipseIn: CGRect(x: -r, y: -r, width: 2 * r, height: 2 * r)),
                      with: .radialGradient(Gradient(colors: [VoltPalette.accent.opacity(alpha), VoltPalette.accent.opacity(0)]),
                                            center: .zero, startRadius: 0, endRadius: r))
            if let photo, let f = g.photo {
                context.draw(Image(uiImage: photo).resizable(), in: CGRect(x: f.x, y: f.y, width: f.width, height: f.height))
            }
            if badge {
                let bx = g.badgeX, by = g.badgeY, br = g.badgeRadius, ring = br + SetupLayout.badgeRing
                context.fill(Path(ellipseIn: CGRect(x: bx - ring, y: by - ring, width: 2 * ring, height: 2 * ring)), with: .color(VoltPalette.background))
                context.fill(Path(ellipseIn: CGRect(x: bx - br, y: by - br, width: 2 * br, height: 2 * br)), with: .color(VoltPalette.ok))
                var check = Path()
                check.move(to: CGPoint(x: bx - br * 0.38, y: by + br * 0.02))
                check.addLine(to: CGPoint(x: bx - br * 0.1, y: by + br * 0.3))
                check.addLine(to: CGPoint(x: bx + br * 0.4, y: by - br * 0.26))
                context.stroke(check, with: .color(dark ? VoltPalette.background : Color.white),
                               style: StrokeStyle(lineWidth: SetupLayout.badgeCheck, lineCap: .round, lineJoin: .round))
            }
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement()
        .accessibilityLabel(own != nil ? SetupText.heroModelConnected(ModelRegistry.modelName(descriptor))
                            : badge ? SetupText.heroConnected : SetupText.hero)
        .accessibilityAddTraits(.isImage)
    }

    /// The connected model's own photo, when it isn't the UT5 MAX (whose photo is the generic one).
    static func ownPhoto(_ d: DeviceDescriptor?) -> UIImage? {
        guard let d, !ModelRegistry.ut5Max(d) else { return nil }
        return ParkedPhoto.image(for: d)
    }

    /// R.drawable.ut5max.
    static let genericPhoto: UIImage? = Bundle.main.path(forResource: "ut5max", ofType: "webp").flatMap(UIImage.init(contentsOfFile:))
}
