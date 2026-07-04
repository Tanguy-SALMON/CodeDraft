import SwiftUI

struct PaletteView: View {
    @ObservedObject var model: PaletteModel
    @FocusState private var fieldFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .foregroundColor(.secondary)
                    .font(.system(size: 18))
                TextField("Search commands and files…", text: $model.query)
                    .textFieldStyle(.plain)
                    .font(.system(size: 22))
                    .focused($fieldFocused)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 14)

            Divider().opacity(0.2)

            if model.results.isEmpty && !model.query.isEmpty {
                Text("No results")
                    .foregroundColor(.secondary)
                    .font(.system(size: 14))
                    .padding(.vertical, 20)
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 2) {
                            ForEach(Array(model.results.enumerated()), id: \.element.id) { i, item in
                                PaletteRowView(item: item, selected: i == model.selection)
                                    .id(i)
                                    .onTapGesture {
                                        model.selection = i
                                        model.runSelected()
                                    }
                            }
                        }
                        .padding(8)
                    }
                    .onChange(of: model.selection) { _, s in
                        withAnimation(.easeOut(duration: 0.1)) { proxy.scrollTo(s) }
                    }
                }
                .frame(maxHeight: 360)
            }
        }
        .frame(width: 640)
        .background(.clear)
        .onAppear { fieldFocused = true }
    }
}

struct PaletteRowView: View {
    let item: PaletteItem
    let selected: Bool

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: item.isCommand ? "command" : "doc.text")
                .frame(width: 20)
                .foregroundColor(.primary)
                .font(.system(size: 14))

            VStack(alignment: .leading, spacing: 1) {
                Text(attributedTitle)
                    .font(.system(size: 14))
                    .lineLimit(1)
                if let sub = item.subtitle {
                    Text(sub)
                        .font(.system(size: 11))
                        .foregroundColor(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
            Spacer()

            if let shortcut = item.shortcutDisplay {
                Text(shortcut)
                    .font(.system(size: 12, weight: .medium, design: .rounded))
                    .foregroundColor(.secondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(.quaternary, in: .capsule)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(selected ? Color.accentColor.opacity(0.2) : Color.clear)
        .cornerRadius(6)
        .contentShape(Rectangle())
    }

    private var attributedTitle: AttributedString {
        attributed(item.title, idx: item.matchedIndices)
    }

    private func attributed(_ s: String, idx: [Int]) -> AttributedString {
        var a = AttributedString(s)
        let chars = Array(s)
        for i in idx {
            guard i < chars.count else { continue }
            let start = s.index(s.startIndex, offsetBy: i)
            let end = s.index(start, offsetBy: 1)
            if let lo = AttributedString.Index(start, within: a),
               let hi = AttributedString.Index(end, within: a) {
                a[lo..<hi].font = .system(size: 14, weight: .bold)
            }
        }
        return a
    }
}
