import SwiftUI

struct QuickAccessActions {
    let copy: () -> Void
    let save: () -> Void
    let edit: () -> Void
    let pin: () -> Void
    let copyText: () -> Void
    let close: () -> Void
    let hover: (Bool) -> Void
    let dragURL: () -> URL?
}

/// Fixed-size horizontal card styled like CleanShot's overlay: the capture fills a rounded card with a
/// hairline border; hover darkens it and shows light Copy / Save pills plus dark round corner buttons.
/// Clicking the image (outside the buttons) opens the editor.
struct QuickAccessView: View {
    let thumbnail: NSImage
    let imageAspect: CGFloat
    let size: CGSize
    let actions: QuickAccessActions

    @State private var hovering = false

    static let padding: CGFloat = 10   // room around the card for its shadow
    private let corner: CGFloat = 11

    /// Very tall/wide captures (scrolling) are shown from the top instead of the centre.
    private var topAligned: Bool {
        let cardAspect = size.width / size.height
        let coverage = imageAspect > cardAspect ? cardAspect / imageAspect : imageAspect / cardAspect
        return coverage < 0.45 && imageAspect < cardAspect
    }

    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: corner, style: .continuous) }

    var body: some View {
        ZStack {
            Image(nsImage: thumbnail)
                .resizable()
                .interpolation(.high)
                .scaledToFill()
                .frame(width: size.width, height: size.height, alignment: topAligned ? .top : .center)
                .clipped()

            if hovering {
                Color.black.opacity(0.45)
                    .transition(.opacity)

                // One container so the glass buttons share a sampling region and blend as one layer.
                GlassEffectContainer(spacing: 8) {
                    ZStack {
                        VStack(spacing: 8) {
                            PillButton(title: "Copy", action: actions.copy)
                            PillButton(title: "Save", action: actions.save)
                        }
                        VStack {
                            HStack {
                                CornerButton(symbol: "xmark", help: "Close", action: actions.close)
                                Spacer()
                                CornerButton(symbol: "pin.fill", help: "Pin to Screen", action: actions.pin)
                            }
                            Spacer()
                            HStack {
                                CornerButton(symbol: "pencil", help: "Annotate", action: actions.edit)
                                Spacer()
                                CornerButton(symbol: "text.viewfinder", help: "Copy Text", action: actions.copyText)
                            }
                        }
                        .padding(6)
                    }
                }
                .transition(.opacity)
            }
        }
        .frame(width: size.width, height: size.height)
        .clipShape(shape)
        .overlay(shape.strokeBorder(.white.opacity(0.22), lineWidth: 1))
        .overlay(shape.stroke(.black.opacity(0.35), lineWidth: 0.5))
        .shadow(color: .black.opacity(0.35), radius: 7, y: 3)
        .padding(Self.padding)
        .contentShape(Rectangle())
        .onHover { inside in
            withAnimation(.easeOut(duration: 0.15)) { hovering = inside }
            actions.hover(inside)
        }
        .onTapGesture { actions.edit() }
        .onDrag {
            if let url = actions.dragURL(), let provider = NSItemProvider(contentsOf: url) {
                return provider
            }
            return NSItemProvider()
        }
        // The hover-only buttons are invisible to VoiceOver and the keyboard: expose the card as one
        // element whose default action opens the editor, with the other actions in its Actions menu.
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Screenshot")
        .accessibilityHint("Opens the editor")
        .accessibilityAddTraits([.isButton, .isImage])
        .accessibilityAction { actions.edit() }
        .accessibilityAction(named: "Copy") { actions.copy() }
        .accessibilityAction(named: "Save") { actions.save() }
        .accessibilityAction(named: "Copy Text") { actions.copyText() }
        .accessibilityAction(named: "Pin to Screen") { actions.pin() }
        .accessibilityAction(named: "Close") { actions.close() }
    }
}

/// Copy / Save: system glass buttons (the material handles hover, press and contrast over the image).
private struct PillButton: View {
    let title: LocalizedStringKey
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title).frame(minWidth: 44)
        }
        .buttonStyle(.glass)
        .controlSize(.large) // 28 pt tall
    }
}

/// Round glass icon button pinned to a corner, 28 pt (macOS default control size).
private struct CornerButton: View {
    let symbol: String
    let help: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label(help, systemImage: symbol).labelStyle(.iconOnly)
                .frame(width: 16, height: 16)
        }
        .buttonStyle(.glass)
        .buttonBorderShape(.circle)
        .controlSize(.large) // ≈ 30 pt with the 16 pt glyph box
        .help(help)
    }
}
