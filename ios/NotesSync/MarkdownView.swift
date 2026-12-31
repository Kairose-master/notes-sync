import SwiftUI

struct MarkdownView: View {
    let text: String

    var body: some View {
        let blocks = Markdown.blocks(text)
        LazyVStack(alignment: .leading, spacing: 10) {
            ForEach(blocks.indices, id: \.self) { view(blocks[$0]) }
        }
        .textSelection(.enabled)
    }

    @ViewBuilder private func view(_ block: Markdown.Block) -> some View {
        switch block {
        case .heading(let level, let text):
            Text(Markdown.inline(text)).font(level == 1 ? .title.bold() : level == 2 ? .title2.bold() : .headline)
                .padding(.top, 4).accessibilityAddTraits(.isHeader)
        case .paragraph(let text):
            Text(Markdown.inline(text))
        case .item(let indent, let marker, let checked, let text):
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                if let checked {
                    Image(systemName: checked ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(checked ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                        .accessibilityLabel(checked ? "Done" : "Not done")
                } else {
                    Text(marker).foregroundStyle(.secondary)
                }
                Text(Markdown.inline(text))
            }
            .padding(.leading, CGFloat(min(indent, 12)) * 8)
        case .quote(let text):
            Text(Markdown.inline(text)).foregroundStyle(.secondary).padding(.leading, 12)
                .overlay(alignment: .leading) { Rectangle().fill(.tertiary).frame(width: 3) }
        case .code(let text):
            ScrollView(.horizontal) { Text(verbatim: text).font(.callout.monospaced()).padding(12) }
                .background(Color(.secondarySystemBackground), in: .rect(cornerRadius: 8))
        case .table(let rows):
            ScrollView(.horizontal) {
                Grid(alignment: .topLeading, horizontalSpacing: 16, verticalSpacing: 8) {
                    ForEach(rows.indices, id: \.self) { r in
                        GridRow {
                            ForEach(rows[r].indices, id: \.self) { c in
                                Text(Markdown.inline(rows[r][c])).fontWeight(r == 0 ? .semibold : .regular).frame(maxWidth: 260, alignment: .leading)
                            }
                        }
                        if r == 0 { Divider() }
                    }
                }
            }
        case .rule:
            Divider()
        }
    }
}
