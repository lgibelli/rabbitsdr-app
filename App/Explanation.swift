import SwiftUI

/// What a signal is and how it's read, as text.
struct Explanation: View {
    let about: HowItWorks
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(about.idea)
            if let head = about.table.first {
                Grid(alignment: .leading, horizontalSpacing: 28, verticalSpacing: 5) {
                    GridRow { Text(head.what); Text(head.value).gridColumnAlignment(.trailing) }.font(.headline)
                    Divider().gridCellUnsizedAxes(.horizontal)
                    ForEach(about.table.dropFirst(), id: \.what) { r in GridRow { Text(r.what); Text(r.value).monospacedDigit() } }
                }
                .padding(.vertical, 4).fixedSize()
            }
            if !about.more.isEmpty { Text(about.more) }
            Text(about.readingTitle).font(.headline).padding(.top, 4)
            Text(about.reading)
        }
        .textSelection(.enabled).fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// The same behind a button, where there is no room to show it all the time.
struct InfoButton: View {
    let about: HowItWorks
    @State private var shows = false
    var body: some View {
        Button("How it works", systemImage: "info.circle") { shows.toggle() }
            .labelStyle(.iconOnly).buttonStyle(.borderless).help("How it works: \(about.name)")
            .popover(isPresented: $shows, arrowEdge: .bottom) {
                VStack(alignment: .leading, spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) { Text(about.name).font(.title3.weight(.semibold)); Text(about.kind).foregroundStyle(.secondary) }
                    Explanation(about: about)
                }
                .padding(18).frame(width: 420)
            }
    }
}
