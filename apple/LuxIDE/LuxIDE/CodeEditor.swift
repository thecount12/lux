import SwiftUI

#if os(macOS)
import AppKit

struct CodeEditor: NSViewRepresentable {
    @Binding var text: String
    var errorLines: Set<Int>
    var language: LuxHighlighter.Language = .lux
    @Binding var revealLine: Int?
    var onChange: () -> Void
    var onScroll: ((CGFloat) -> Void)? = nil

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = true
        scroll.borderType = .noBorder
        scroll.drawsBackground = false
        scroll.contentView.postsBoundsChangedNotifications = true

        let tv = NSTextView()
        tv.delegate = context.coordinator
        tv.isRichText = true
        tv.allowsUndo = true
        tv.isAutomaticQuoteSubstitutionEnabled = false
        tv.isAutomaticDashSubstitutionEnabled = false
        tv.isAutomaticTextReplacementEnabled = false
        tv.font = .monospacedSystemFont(ofSize: 13, weight: .regular)
        tv.backgroundColor = .clear
        tv.textContainerInset = NSSize(width: 8, height: 8)
        tv.minSize = NSSize(width: 0, height: 0)
        tv.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        tv.isVerticallyResizable = true
        tv.isHorizontallyResizable = true
        tv.autoresizingMask = [.width]
        tv.textContainer?.widthTracksTextView = true
        tv.textContainer?.containerSize = NSSize(
            width: scroll.contentSize.width,
            height: CGFloat.greatestFiniteMagnitude
        )
        if let layout = tv.layoutManager {
            layout.typesetterBehavior = .latestBehavior
        }
        tv.defaultParagraphStyle = {
            let p = NSMutableParagraphStyle()
            p.minimumLineHeight = 18
            p.maximumLineHeight = 18
            return p
        }()

        scroll.documentView = tv
        context.coordinator.textView = tv
        context.coordinator.scrollView = scroll
        context.coordinator.startScrollObserve()
        context.coordinator.applyHighlight(text: text, errorLines: errorLines)
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        context.coordinator.parent = self
        guard let tv = context.coordinator.textView else { return }
        if !context.coordinator.isEditing, tv.string != text {
            context.coordinator.applyHighlight(text: text, errorLines: errorLines)
        } else if context.coordinator.lastErrorLines != errorLines
                    || context.coordinator.lastLanguage != language {
            context.coordinator.applyHighlight(text: tv.string, errorLines: errorLines)
        }
        if let line = revealLine {
            context.coordinator.scrollToLine(line)
            DispatchQueue.main.async { self.revealLine = nil }
        }
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: CodeEditor
        weak var textView: NSTextView?
        weak var scrollView: NSScrollView?
        var isEditing = false
        var lastErrorLines: Set<Int> = []
        var lastLanguage: LuxHighlighter.Language = .lux
        private var scrollObserver: NSObjectProtocol?

        init(_ parent: CodeEditor) { self.parent = parent }

        deinit {
            if let scrollObserver {
                NotificationCenter.default.removeObserver(scrollObserver)
            }
        }

        func startScrollObserve() {
            guard let clip = scrollView?.contentView else { return }
            scrollObserver = NotificationCenter.default.addObserver(
                forName: NSView.boundsDidChangeNotification,
                object: clip,
                queue: .main
            ) { [weak self] _ in
                guard let self, let clip = self.scrollView?.contentView else { return }
                self.parent.onScroll?(clip.bounds.origin.y)
            }
        }

        func textDidBeginEditing(_ notification: Notification) { isEditing = true }

        func textDidEndEditing(_ notification: Notification) {
            isEditing = false
            guard let tv = textView else { return }
            applyHighlight(text: tv.string, errorLines: parent.errorLines)
        }

        func textDidChange(_ notification: Notification) {
            guard let tv = textView else { return }
            parent.text = tv.string
            parent.onChange()
            let selected = tv.selectedRanges
            applyHighlight(text: tv.string, errorLines: [])
            tv.selectedRanges = selected
        }

        func applyHighlight(text: String, errorLines: Set<Int>) {
            guard let tv = textView, let storage = tv.textStorage else { return }
            lastErrorLines = errorLines
            lastLanguage = parent.language
            let selected = tv.selectedRanges
            let origin = scrollView?.contentView.bounds.origin ?? .zero
            storage.setAttributedString(
                LuxHighlighter.attributed(text, language: parent.language, errorLines: errorLines, fontSize: 13)
            )
            tv.selectedRanges = selected
            if let scroll = scrollView {
                scroll.contentView.scroll(to: origin)
                scroll.reflectScrolledClipView(scroll.contentView)
            }
        }

        func scrollToLine(_ line: Int) {
            guard let tv = textView, line > 0 else { return }
            let ns = tv.string as NSString
            var current = 1
            var location = 0
            for i in 0..<ns.length {
                if current == line {
                    location = i
                    break
                }
                if ns.character(at: i) == 10 { current += 1 }
                if i == ns.length - 1, current == line {
                    location = i
                }
            }
            let range = NSRange(location: location, length: 0)
            tv.setSelectedRange(range)
            tv.scrollRangeToVisible(range)
        }
    }
}

#else
import UIKit

struct CodeEditor: UIViewRepresentable {
    @Binding var text: String
    var errorLines: Set<Int>
    var language: LuxHighlighter.Language = .lux
    @Binding var revealLine: Int?
    var onChange: () -> Void
    var onScroll: ((CGFloat) -> Void)? = nil

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> UITextView {
        let tv = UITextView()
        tv.delegate = context.coordinator
        tv.font = .monospacedSystemFont(ofSize: 13, weight: .regular)
        tv.backgroundColor = .clear
        tv.autocorrectionType = .no
        tv.autocapitalizationType = .none
        tv.smartQuotesType = .no
        tv.smartDashesType = .no
        tv.smartInsertDeleteType = .no
        tv.alwaysBounceHorizontal = true
        #if !os(visionOS)
        tv.keyboardDismissMode = .interactive
        #endif
        tv.textContainerInset = UIEdgeInsets(top: 8, left: 6, bottom: 8, right: 6)
        // Keep one source line = one visual row so the gutter stays aligned.
        tv.textContainer.widthTracksTextView = false
        tv.textContainer.lineBreakMode = .byClipping
        tv.textContainer.size = CGSize(
            width: CGFloat.greatestFiniteMagnitude,
            height: CGFloat.greatestFiniteMagnitude
        )
        let style = NSMutableParagraphStyle()
        style.minimumLineHeight = 18
        style.maximumLineHeight = 18
        tv.typingAttributes = [
            .font: UIFont.monospacedSystemFont(ofSize: 13, weight: .regular),
            .paragraphStyle: style,
        ]
        context.coordinator.textView = tv
        context.coordinator.applyHighlight(text: text, errorLines: errorLines)
        return tv
    }

    func updateUIView(_ tv: UITextView, context: Context) {
        context.coordinator.parent = self
        if !context.coordinator.isEditing, tv.text != text {
            context.coordinator.applyHighlight(text: text, errorLines: errorLines)
        } else if context.coordinator.lastErrorLines != errorLines
                    || context.coordinator.lastLanguage != language {
            context.coordinator.applyHighlight(text: tv.text, errorLines: errorLines)
        }
        if let line = revealLine {
            context.coordinator.scrollToLine(line)
            DispatchQueue.main.async { self.revealLine = nil }
        }
    }

    final class Coordinator: NSObject, UITextViewDelegate {
        var parent: CodeEditor
        weak var textView: UITextView?
        var isEditing = false
        var lastErrorLines: Set<Int> = []
        var lastLanguage: LuxHighlighter.Language = .lux

        init(_ parent: CodeEditor) { self.parent = parent }

        func textViewDidBeginEditing(_ textView: UITextView) { isEditing = true }

        func textViewDidEndEditing(_ textView: UITextView) {
            isEditing = false
            applyHighlight(text: textView.text, errorLines: parent.errorLines)
        }

        func textViewDidChange(_ textView: UITextView) {
            parent.text = textView.text
            parent.onChange()
            let selected = textView.selectedRange
            applyHighlight(text: textView.text, errorLines: [])
            textView.selectedRange = selected
        }

        func scrollViewDidScroll(_ scrollView: UIScrollView) {
            parent.onScroll?(scrollView.contentOffset.y)
        }

        func applyHighlight(text: String, errorLines: Set<Int>) {
            guard let tv = textView else { return }
            lastErrorLines = errorLines
            lastLanguage = parent.language
            let selected = tv.selectedRange
            let offset = tv.contentOffset
            tv.attributedText = LuxHighlighter.attributed(
                text,
                language: parent.language,
                errorLines: errorLines,
                fontSize: 13
            )
            tv.selectedRange = selected
            // Setting attributedText jumps UITextView to the end on long files.
            tv.layoutIfNeeded()
            let maxY = max(0, tv.contentSize.height - tv.bounds.height)
            let y = min(max(0, offset.y), maxY)
            tv.setContentOffset(CGPoint(x: offset.x, y: y), animated: false)
        }

        func scrollToLine(_ line: Int) {
            guard let tv = textView, line > 0 else { return }
            let ns = tv.text as NSString
            var current = 1
            var location = 0
            for i in 0..<ns.length {
                if current == line {
                    location = i
                    break
                }
                if ns.character(at: i) == 10 { current += 1 }
            }
            let range = NSRange(location: location, length: 0)
            tv.selectedRange = range
            tv.scrollRangeToVisible(range)
        }
    }
}
#endif
