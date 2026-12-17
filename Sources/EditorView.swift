import SwiftUI
import UIKit

/// SwiftUI wrapper around the code editor surface.
struct EditorView: UIViewRepresentable {
    @Binding var text: String
    var fontSize: CGFloat = 13

    func makeUIView(context: Context) -> EditorTextView {
        let view = EditorTextView(fontSize: fontSize)
        view.onTextChange = { newValue in
            if text != newValue {
                text = newValue
            }
        }
        view.setText(text)
        return view
    }

    func updateUIView(_ uiView: EditorTextView, context: Context) {
        if uiView.currentText != text {
            uiView.setText(text)
        }
    }
}

/// UITextView + line-number gutter + syntax highlighting.
final class EditorTextView: UIView, UITextViewDelegate {

    /// TextKit 1 on purpose: the gutter reads `layoutManager`, and touching it on a
    /// TextKit 2 text view after layout raises an exception on iOS 16 and later.
    private let textView: UITextView = {
        if #available(iOS 16.0, *) {
            return UITextView(usingTextLayoutManager: false)
        }
        return UITextView()
    }()
    private let gutter = GutterView()
    private let font: UIFont

    var onTextChange: ((String) -> Void)?
    var currentText: String { textView.text }

    private let gutterWidth: CGFloat = 46

    init(fontSize: CGFloat) {
        font = Theme.codeFont(fontSize)
        super.init(frame: .zero)
        backgroundColor = Theme.uiBackground

        gutter.textView = textView
        gutter.backgroundColor = Theme.uiPanel
        gutter.isUserInteractionEnabled = false

        textView.delegate = self
        textView.backgroundColor = .clear
        textView.textColor = Theme.uiText
        textView.font = font
        textView.tintColor = Theme.uiAccent
        textView.autocapitalizationType = .none
        textView.autocorrectionType = .no
        textView.spellCheckingType = .no
        textView.smartQuotesType = .no
        textView.smartDashesType = .no
        textView.smartInsertDeleteType = .no
        textView.alwaysBounceVertical = true
        textView.keyboardDismissMode = .interactive
        textView.textContainerInset = UIEdgeInsets(top: 10, left: 8, bottom: 32, right: 8)
        textView.textContainer.lineFragmentPadding = 0
        textView.indicatorStyle = .white
        textView.typingAttributes = [
            .font: font,
            .foregroundColor: Theme.uiText,
        ]

        addSubview(gutter)
        addSubview(textView)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) unsupported") }

    override func layoutSubviews() {
        super.layoutSubviews()
        gutter.frame = CGRect(x: 0, y: 0, width: gutterWidth, height: bounds.height)
        textView.frame = CGRect(x: gutterWidth, y: 0, width: bounds.width - gutterWidth, height: bounds.height)
        gutter.setNeedsDisplay()
    }

    func setText(_ value: String) {
        textView.text = value
        refreshHighlight()
        gutter.setNeedsDisplay()
    }

    private func refreshHighlight() {
        Syntax.apply(to: textView.textStorage, font: font)
        textView.typingAttributes = [
            .font: font,
            .foregroundColor: Theme.uiText,
        ]
    }

    // MARK: - UITextViewDelegate

    func textViewDidChange(_ textView: UITextView) {
        refreshHighlight()
        gutter.setNeedsDisplay()
        onTextChange?(textView.text)
    }

    func textViewDidChangeSelection(_ textView: UITextView) {
        gutter.setNeedsDisplay()
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        gutter.setNeedsDisplay()
    }

    /// Keeps indentation on new lines.
    func textView(_ textView: UITextView, shouldChangeTextIn range: NSRange, replacementText text: String) -> Bool {
        guard text == "\n" else { return true }
        let ns = textView.text as NSString
        let lineRange = ns.lineRange(for: NSRange(location: max(0, range.location - 1), length: 0))
        let line = ns.substring(with: lineRange)
        var indent = ""
        for ch in line {
            if ch == " " || ch == "\t" { indent.append(ch) } else { break }
        }
        textView.insertText("\n" + indent)
        return false
    }
}

/// Draws 1-based line numbers aligned with the text view's line fragments.
final class GutterView: UIView {
    weak var textView: UITextView?
    private let font = Theme.codeFont(11)

    override func draw(_ rect: CGRect) {
        guard let tv = textView else { return }
        let lm = tv.layoutManager
        let tc = tv.textContainer
        Theme.uiPanel.setFill()
        UIRectFill(rect)

        let attrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: Theme.uiDim,
        ]
        let ns = tv.textStorage.string as NSString
        let offsetY = tv.contentOffset.y
        let insetTop = tv.textContainerInset.top
        var index = 0
        var line = 1
        let limit = min(ns.length, 200_000)

        while index <= limit {
            let lineRange = ns.lineRange(for: NSRange(location: index, length: 0))
            let glyphRange = lm.glyphRange(forCharacterRange: lineRange, actualCharacterRange: nil)
            let r = lm.boundingRect(forGlyphRange: glyphRange, in: tc)
            let y = r.minY + insetTop - offsetY
            if y > -20 && y < bounds.height {
                let s = "\(line)" as NSString
                let size = s.size(withAttributes: attrs)
                s.draw(at: CGPoint(x: bounds.width - size.width - 8, y: y), withAttributes: attrs)
            }
            if lineRange.length == 0 { break }
            index = lineRange.location + lineRange.length
            line += 1
            if line > 20_000 { break }
        }
    }
}
