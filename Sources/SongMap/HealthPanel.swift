import SongMapCore
import SwiftUI

struct HealthPanel: View {
    @Environment(Model.self) private var model

    @State private var tall: CGFloat = 511

    var body: some View {
        Panel(title: "Library check", width: 560, close: { model.panel = nil }) {
            // Content-sized up to 511 pt; longer reports scroll.
            ScrollView { list.onGeometryChange(for: CGFloat.self) { $0.size.height } action: { tall = $0 } }
            .frame(height: min(tall, 511))
        }
        .onAppear { if case .idle = model.health { model.checkHealth() } }
    }

    private var list: some View {
        LazyVStack(alignment: .leading, spacing: 8) {
            switch model.health {
            case .idle: EmptyView()
            case .checking(let done, let total): checking(done, total)
            case .done(let health): report(health)
            }
        }
        .padding(18).frame(maxWidth: .infinity, alignment: .leading)
    }

    private func checking(_ done: Int, _ total: Int) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Checked \(done) of \(total) songs.").font(Look.font(14))
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Rectangle().fill(Look.rule)
                    Rectangle().fill(Look.ink).frame(width: total > 0 ? g.size.width * CGFloat(done) / CGFloat(total) : 0)
                }
            }
            .frame(height: 6).accessibilityHidden(true)
        }
    }

    /// One row of a list. `id` is unique across the whole panel, so a file can sit in two sections.
    private struct Line: Identifiable {
        let id: String, title: String, path: String
        var group = false, extra = ""
    }

    @ViewBuilder private func report(_ h: Health) -> some View {
        Text("Nothing is ever deleted or changed here.").font(Look.font(14))
        if h.copies.isEmpty && h.broken.isEmpty && h.muffled.isEmpty {
            Text("Everything looks fine.").font(Look.font(14)).padding(.top, 6)
        }
        if !h.copies.isEmpty {
            heading("Stored twice", h.copies.count)
            ForEach(copyLines(h.copies)) { line in
                if line.group {
                    Text(line.title).font(Look.font(14)).lineLimit(1).padding(.top, 8)
                } else {
                    fileRow(place(line.path), line.path)
                }
            }
        }
        if !h.broken.isEmpty {
            heading("Cannot be opened", h.broken.count)
            ForEach(h.broken.map { Line(id: "b|" + $0, title: "", path: $0) }) { line in
                fileRow(URL(fileURLWithPath: line.path).lastPathComponent, line.path)
            }
        }
        if !h.muffled.isEmpty {
            heading("Sounds muffled", h.muffled.count)
            Text("These have no treble above the number shown, so they probably came from a low-quality source. Slowed versions often sound like this on purpose.")
                .font(Look.font(13)).opacity(0.72).fixedSize(horizontal: false, vertical: true)
            ForEach(h.muffled.map { Line(id: "m|" + $0.path, title: title($0.path), path: $0.path, extra: String(format: "up to %.1f kHz", $0.top / 1000)) }) { line in
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(line.title).font(Look.font(14)).lineLimit(1)
                        Text(place(line.path)).font(Look.font(12)).opacity(0.72).lineLimit(1).truncationMode(.middle).help(folder(line.path))
                    }
                    Spacer(minLength: 8)
                    Text(line.extra).font(Look.font(13))
                    Button("Show in Finder") { model.showInFinder(line.path) }.buttonStyle(Block(filled: false))
                }
                .padding(.top, 4)
            }
        }
        Button("Check again") { model.checkHealth() }.buttonStyle(Block(filled: false)).padding(.top, 14)
    }

    private func heading(_ text: String, _ count: Int) -> some View {
        Text("\(text) (\(count))").font(Look.font(15, "W8")).padding(.top, 14)
    }

    private func fileRow(_ label: String, _ path: String) -> some View {
        HStack(spacing: 12) {
            Text(label).font(Look.font(13)).lineLimit(1).truncationMode(.middle).help(folder(path))
            Spacer(minLength: 8)
            Button("Show in Finder") { model.showInFinder(path) }.buttonStyle(Block(filled: false))
        }
        .padding(.leading, 12)
    }

    /// Each song heading, then its files, in one flat list.
    private func copyLines(_ groups: [[String]]) -> [Line] {
        groups.flatMap { g in [Line(id: "g|" + g[0], title: title(g[0]), path: g[0], group: true)] + g.map { Line(id: "c|" + $0, title: "", path: $0) } }
    }

    private func title(_ path: String) -> String {
        model.songs.first { $0.path == path }?.title ?? URL(fileURLWithPath: path).deletingPathExtension().lastPathComponent
    }

    /// "Music" for files directly in the Music folder, else the name of their folder.
    private func place(_ path: String) -> String {
        let dir = URL(fileURLWithPath: path).deletingLastPathComponent()
        return dir.standardizedFileURL == Library.shared.music.standardizedFileURL ? "Music" : dir.lastPathComponent
    }

    private func folder(_ path: String) -> String {
        (URL(fileURLWithPath: path).deletingLastPathComponent().path as NSString).abbreviatingWithTildeInPath
    }
}
