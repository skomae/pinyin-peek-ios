import SwiftUI
import UIKit

/// Where the photo sits in the frozen screen, and how its pixels map to points.
struct PhotoLayout {
    /// The photo's rect in view coordinates.
    let image: CGRect
    /// View points per image pixel.
    let scale: CGFloat

    init(size: CGSize, imageBounds: CGRect) {
        guard imageBounds.width > 0, imageBounds.height > 0 else {
            image = CGRect(origin: .zero, size: size)
            scale = 1
            return
        }
        let scale = min(size.width / imageBounds.width, size.height / imageBounds.height)
        let width = imageBounds.width * scale
        let height = imageBounds.height * scale
        image = CGRect(x: (size.width - width) / 2, y: (size.height - height) / 2, width: width, height: height)
        self.scale = scale
    }

    /// Image pixels → view points.
    func viewRect(_ rect: CGRect) -> CGRect {
        CGRect(x: image.minX + rect.minX * scale,
               y: image.minY + rect.minY * scale,
               width: rect.width * scale,
               height: rect.height * scale)
    }

    /// View points → image pixels, clamped to the photo.
    func imageRect(_ rect: CGRect) -> CGRect {
        let clamped = rect.intersection(image) ?? .null
        guard !clamped.isNull, clamped.width > 0, clamped.height > 0 else { return .null }
        return CGRect(x: (clamped.minX - image.minX) / scale,
                      y: (clamped.minY - image.minY) / scale,
                      width: clamped.width / scale,
                      height: clamped.height / scale)
    }
}

/// The frozen screen: the shot, the drag-to-select gesture, the reading drawn
/// over it, and the translation bar.
///
/// Ported from skomae/pinyin-peek's frozen state: drag to box an area and it
/// is read and annotated; press "Whole image" and the entire photo is read,
/// split into sentences natively, and each sentence is translated on its own,
/// with a numbered badge marking it on the photo.
struct FrozenScreen: View {
    let model: PeekModel
    @State private var drag: CGRect?

    var body: some View {
        GeometryReader { proxy in
            let layout = PhotoLayout(size: proxy.size, imageBounds: model.imageBounds)
            ZStack {
                Color.black.ignoresSafeArea()
                if let photo = model.captured {
                    Image(uiImage: photo)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .frame(width: layout.image.width, height: layout.image.height)
                        .position(x: layout.image.midX, y: layout.image.midY)
                }
                AnnotationOverlay(model: model, layout: layout, drag: drag)
                    .allowsHitTesting(false)
                Rectangle()
                    .fill(.clear)
                    .contentShape(Rectangle())
                    .gesture(selectionGesture(in: layout))
            }
            VStack(spacing: 0) {
                Spacer()
                if model.isProcessing {
                    Label("Reading…", systemImage: "text.viewfinder")
                        .font(.footnote)
                        .padding(8)
                        .background(.black.opacity(0.6), in: Capsule())
                        .padding(.bottom, 8)
                }
                TranslationBar(model: model)
                buttons
            }
        }
    }

    private var buttons: some View {
        HStack(spacing: 16) {
            Button("Retake") { model.retake() }
            if model.hasSelection {
                Button("Clear") { model.reselect() }
            }
            Button {
                model.readWholeImage()
            } label: {
                Label("Whole image", systemImage: "list.number")
            }
            .buttonStyle(.borderedProminent)
            Button {
                model.readMenu()
            } label: {
                Label("Menu", systemImage: "menucard")
            }
            .buttonStyle(.bordered)
            Button {
                model.setEnglishOverlay(!model.englishOverlay)
            } label: {
                Label(model.englishOverlay ? "EN ✓" : "EN", systemImage: "character.bubble")
            }
            .buttonStyle(.bordered)
        }
        .padding()
        .background(.black.opacity(0.55))
    }

    private func selectionGesture(in layout: PhotoLayout) -> some Gesture {
        DragGesture(minimumDistance: 6)
            .onChanged { value in
                let start = clamp(value.startLocation, layout)
                let now = clamp(value.location, layout)
                drag = CGRect(x: min(start.x, now.x), y: min(start.y, now.y),
                              width: abs(now.x - start.x), height: abs(now.y - start.y))
            }
            .onEnded { value in
                defer { drag = nil }
                let start = clamp(value.startLocation, layout)
                let now = clamp(value.location, layout)
                let viewRect = CGRect(x: min(start.x, now.x), y: min(start.y, now.y),
                                      width: abs(now.x - start.x), height: abs(now.y - start.y))
                let imageRect = layout.imageRect(viewRect)
                guard imageRect.width > 8, imageRect.height > 8 else { return } // a tap, not a selection
                model.readSelection(imageRect)
            }
    }

    private func clamp(_ point: CGPoint, _ layout: PhotoLayout) -> CGPoint {
        CGPoint(x: min(max(point.x, layout.image.minX), layout.image.maxX),
                y: min(max(point.y, layout.image.minY), layout.image.maxY))
    }
}

/// The bottom bar: a whole-image reading lists every sentence with its
/// translation, filling in one at a time; a selection shows the passage and
/// its translation.
struct TranslationBar: View {
    let model: PeekModel

    var body: some View {
        Group {
            if let whole = model.wholeImage {
                ScrollView {
                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(whole.sentences.indices, id: \.self) { i in
                            HStack(alignment: .top, spacing: 10) {
                                Text("\(i + 1)")
                                    .font(.caption.bold())
                                    .foregroundStyle(.black)
                                    .frame(width: 22, height: 22)
                                    .background(Circle().fill(badgeGreen))
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(whole.sentences[i].text)
                                        .foregroundStyle(.white)
                                    if whole.translations[i].isEmpty {
                                        if model.isTranslating {
                                            ProgressView()
                                                .controlSize(.small)
                                                .tint(.white)
                                        }
                                    } else {
                                        Text(whole.translations[i])
                                            .foregroundStyle(.white.opacity(0.75))
                                    }
                                }
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding()
                }
                .frame(maxHeight: 240)
                .background(.black.opacity(0.75))
            } else if !model.recognizedText.isEmpty || !model.translation.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    if !model.recognizedText.isEmpty {
                        Text(model.recognizedText)
                            .foregroundStyle(.white)
                    }
                    if model.isTranslating {
                        ProgressView()
                            .controlSize(.small)
                            .tint(.white)
                    } else if !model.translation.isEmpty {
                        Text(model.translation)
                            .foregroundStyle(.white.opacity(0.75))
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding()
                .background(.black.opacity(0.75))
            }
        }
    }
}

/// Draws the reading over the photo: pinyin over each character, a gloss beside
/// each word, numbered badges on the sentences of a whole-image reading, and
/// the selection rectangle while dragging.
struct AnnotationOverlay: View {
    let model: PeekModel
    let layout: PhotoLayout
    let drag: CGRect?

    var body: some View {
        Canvas { context, _ in
            if let drag {
                context.fill(Path(drag), with: .color(badgeGreen.opacity(0.12)))
                context.stroke(Path(drag), with: .color(badgeGreen), lineWidth: 2)
            }
            // The EN style replaces the pinyin and glosses with translation
            // captions over the sentences.
            if !model.englishOverlay {
                for word in model.words {
                    drawWord(word, in: context)
                }
            }
            if let whole = model.wholeImage {
                drawBadges(whole, in: context)
                if model.englishOverlay {
                    drawTranslationCaptions(whole, in: context)
                }
            }
        }
    }

    private func drawWord(_ word: AnnotatedWord, in context: GraphicsContext) {
        for ch in word.chars {
            let box = layout.viewRect(ch.box)
            guard box.width > 0, box.height > 0, !ch.pinyin.isEmpty else { continue }
            let fontSize = min(22, max(9, box.height * 0.48))
            let text = Text(ch.pinyin).font(.system(size: fontSize, weight: .semibold))
            if word.vertical {
                // Pinyin sits beside the character in a column.
                drawOutlined(context, text, at: CGPoint(x: box.maxX + 2, y: box.midY),
                             anchor: .leading, color: pinyinGreen)
            } else {
                drawOutlined(context, text, at: CGPoint(x: box.midX, y: box.minY - 2),
                             anchor: .bottom, color: pinyinGreen)
            }
        }
        guard !word.gloss.isEmpty else { return }
        let box = layout.viewRect(word.box)
        let fontSize = min(15, max(9, box.height * 0.4))
        let text = Text(word.gloss).font(.system(size: fontSize, weight: .medium))
        if word.vertical {
            drawOutlined(context, text, at: CGPoint(x: box.minX, y: box.maxY + 4),
                         anchor: .top, color: .white)
        } else {
            drawOutlined(context, text, at: CGPoint(x: box.maxX + 6, y: box.midY),
                         anchor: .leading, color: .white)
        }
    }

    private func drawBadges(_ whole: WholeImage, in context: GraphicsContext) {
        let radius: CGFloat = 11
        for (i, sentence) in whole.sentences.enumerated() {
            let box = layout.viewRect(sentence.box)
            // The badge sits at the sentence's top-left corner, just outside it.
            let center = CGPoint(x: max(radius, box.minX - 2), y: max(radius, box.minY - 2))
            let circle = CGRect(x: center.x - radius, y: center.y - radius,
                                width: radius * 2, height: radius * 2)
            context.fill(Path(ellipseIn: circle), with: .color(badgeGreen))
            context.draw(Text("\(i + 1)")
                .font(.system(size: 12, weight: .bold))
                .foregroundColor(.black), at: CGPoint(x: circle.midX, y: circle.midY))
        }
    }

    /// EN style: each sentence's translation as a caption pill above its box.
    /// A pill because a translation is a phrase, not a syllable — dark behind
    /// it so it stays readable over any photo.
    private func drawTranslationCaptions(_ whole: WholeImage, in context: GraphicsContext) {
        let captionYellow = Color(red: 1.0, green: 0.878, blue: 0.541)
        for (i, sentence) in whole.sentences.enumerated() {
            let english = whole.translations[i]
            guard !english.isEmpty else { continue }
            let box = layout.viewRect(sentence.box)
            let fontSize = min(16, max(10, box.height * 0.42))
            let text = Text(english)
                .font(.system(size: fontSize, weight: .semibold))
                // Text-only modifiers: font and foregroundColor both answer Text.
                // lineLimit is a View modifier and answers some View, which
                // resolve/draw do not take — captions stay one line.
                .foregroundColor(captionYellow)
            // Measured with UIKit, not context.resolve: this SDK's resolve only
            // takes Image. The font matches the Text's exactly, so the pill and
            // the glyphs agree.
            let font = UIFont.systemFont(ofSize: fontSize, weight: .semibold)
            let textSize = (english as NSString).size(withAttributes: [.font: font])
            let pad: CGFloat = 5
            let pillWidth = textSize.width + pad * 2
            let pillHeight = textSize.height + pad * 2
            let pill = CGRect(x: box.midX - pillWidth / 2, y: box.minY - pillHeight - 2,
                              width: pillWidth, height: pillHeight)
            // A caption that would land off the photo is left out, like a gloss
            // with no free space. (intersection answers CGRect, null when empty.)
            guard pill.intersects(layout.image) else { continue }
            let background = Path(roundedRect: pill, cornerRadius: 6)
            context.fill(background, with: .color(.black.opacity(0.78)))
            context.draw(text, at: CGPoint(x: pill.midX, y: pill.midY))
        }
    }

    /// Text with a dark outline, so it stays readable over any photo.
    private func drawOutlined(_ context: GraphicsContext, _ text: Text, at point: CGPoint,
                              anchor: UnitPoint, color: Color) {
        let outline = text.foregroundColor(.black)
        for dx: CGFloat in [-1.2, 0, 1.2] {
            for dy: CGFloat in [-1.2, 0, 1.2] where dx != 0 || dy != 0 {
                context.draw(outline, at: CGPoint(x: point.x + dx, y: point.y + dy), anchor: anchor)
            }
        }
        context.draw(text.foregroundColor(color), at: point, anchor: anchor)
    }
}

/// The badge green — the same one the Android app numbers its sentences with.
private let badgeGreen = Color(red: 0.494, green: 0.949, blue: 0.604) // #7EF29A
private let pinyinGreen = Color(red: 0.494, green: 0.949, blue: 0.604)