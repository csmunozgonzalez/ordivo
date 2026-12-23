import SwiftUI
import AppKit

struct HistoryView: View {
    @ObservedObject var appState: AppState
    @State private var searchText = ""
    @State private var shown = HistoryView.page
    @State private var undoing: Set<Date> = []
    @State private var askDay: Day?
    @Environment(\.look) private var look

    private static let page = 200

    private struct Day: Identifiable {
        let date: Date
        var records: [MoveRecord]
        /// All of that day, also the ones that are not on screen yet.
        var total: Int
        var id: Date { date }
    }

    private var found: [MoveRecord] {
        guard !searchText.isEmpty else { return appState.moveHistory }
        return appState.moveHistory.filter {
            $0.filename.localizedCaseInsensitiveContains(searchText) || $0.destinationPath.localizedCaseInsensitiveContains(searchText)
        }
    }

    var body: some View {
        let found = found
        VStack(alignment: .leading, spacing: 18) {
            ScreenHeader(title: L10n.t("History", "Historial"), subtitle: L10n.t("Undoing returns the file to its original folder and corrects what Ordivo learned.", "Al deshacer, el archivo vuelve a su carpeta y Ordivo corrige lo que había aprendido.")) {
                HStack(spacing: 7) {
                    Image(systemName: "magnifyingglass").foregroundStyle(look.soft)
                    TextField(L10n.t("Search history", "Buscar en el historial"), text: $searchText).textFieldStyle(.plain)
                }
                .font(.system(size: 13.5)).padding(.horizontal, 13).frame(width: 230, height: 38).glassField(radius: 19)
            }
            if appState.moveHistory.isEmpty {
                EmptyNotice(icon: "clock", title: L10n.t("No moves yet", "Aún no hay movimientos"), detail: L10n.t("Every file Ordivo organizes is recorded here with 1-click Undo.", "Cada archivo que Ordivo ordene quedará anotado aquí, con su botón para deshacer."))
            } else if found.isEmpty {
                EmptyNotice(icon: "magnifyingglass", title: L10n.t("No matches", "Nada coincide"), detail: L10n.t("Try another part of the filename or folder.", "Prueba con otra parte del nombre o de la carpeta."))
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(days(found)) { day in
                            dayHeader(day)
                            ForEach(day.records) { row($0) }
                        }
                        if found.count > shown {
                            Button(L10n.t("Show more", "Mostrar más")) { shown += Self.page }.buttonStyle(GhostPill()).padding(.vertical, 20)
                        }
                    }
                    .padding(.trailing, 10)
                }
            }
        }
        .padding(.horizontal, 36).padding(.top, 34).padding(.bottom, 20)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .onChange(of: searchText) { shown = Self.page }
        .alert(L10n.t("Undo \(askDay.map { pending($0).count } ?? 0) moves?", "¿Deshacer \(askDay.map { pending($0).count } ?? 0) movimientos?"), isPresented: Binding(get: { askDay != nil }, set: { if !$0 { askDay = nil } }), presenting: askDay) { day in
            Button(L10n.t("Cancel", "Cancelar"), role: .cancel) {}
            Button(L10n.t("Undo all", "Deshacer todos")) {
                undoing.insert(day.date)
                let records = pending(day).map(\.id)
                Task {
                    let back = await appState.undoRecords(records)
                    undoing.remove(day.date)
                    appState.statusBanner = back == records.count
                        ? L10n.t("\(back) files returned to their original folders.", "\(back) archivos volvieron a su carpeta.")
                        : L10n.t("\(back) returned. \(records.count - back) could not be restored.", "\(back) volvieron a su carpeta. \(records.count - back) no se pudieron devolver.")
                }
            }
        } message: { day in
            Text(L10n.t("Each file from \(title(day.date).lowercased()) returns to its original folder.", "Cada archivo de \(title(day.date).lowercased()) vuelve a la carpeta donde estaba."))
        }
    }

    private func days(_ records: [MoveRecord]) -> [Day] {
        var days: [Day] = [], position: [Date: Int] = [:]
        for (number, record) in records.enumerated() {
            let date = Calendar.current.startOfDay(for: record.timestamp)
            if let index = position[date] {
                days[index].total += 1
                if number < shown { days[index].records.append(record) }
            } else if number < shown {
                position[date] = days.count
                days.append(Day(date: date, records: [record], total: 1))
            }
        }
        return days
    }

    private func pending(_ day: Day) -> [MoveRecord] { day.records.filter { !$0.undone } }

    private func title(_ date: Date) -> String {
        if Calendar.current.isDateInToday(date) { return L10n.t("Today", "Hoy") }
        if Calendar.current.isDateInYesterday(date) { return L10n.t("Yesterday", "Ayer") }
        let text = date.formatted(.dateTime.weekday(.wide).day().month(.wide).year().locale(L10n.locale))
        return text.prefix(1).uppercased() + text.dropFirst()
    }

    private func dayHeader(_ day: Day) -> some View {
        let pending = pending(day).count
        return HStack(spacing: 12) {
            Text(title(day.date)).font(.system(size: 18, weight: .semibold))
            Text(day.total == 1 ? L10n.t("1 file", "1 archivo") : L10n.t("\(day.total.formatted()) files", "\(day.total.formatted()) archivos")).font(.system(size: 14)).foregroundStyle(look.soft)
            Spacer()
            if undoing.contains(day.date) {
                ProgressView().controlSize(.small)
            } else if pending > 1 && pending <= 100 && day.records.count == day.total {
                Button(L10n.t("Undo all \(pending)", "Deshacer los \(pending)")) { askDay = day }.buttonStyle(GhostPill()).controlSize(.small).disabled(appState.isOrganizingBatch)
            }
        }
        .padding(.top, 20).padding(.bottom, 8)
        .accessibilityElement(children: .contain)
    }

    private func row(_ record: MoveRecord) -> some View {
        HStack(spacing: 14) {
            Image(systemName: record.undone ? "arrow.uturn.backward" : record.discardReason != nil ? "trash" : record.wasDeduplicated ? "doc.on.doc" : record.wasAutoMoved ? "bolt.fill" : "checkmark")
                .font(.system(size: 14, weight: .semibold)).foregroundStyle(record.undone ? look.soft.opacity(0.7) : look.accent).frame(width: 22)
                .help(record.undone ? L10n.t("Restored", "Devuelto") : record.discardReason != nil ? L10n.t("In Trash", "Está en la Papelera") : record.wasDeduplicated ? L10n.t("Already saved: deduplicated", "Ya estaba guardado: se unificó") : record.wasAutoMoved ? L10n.t("Auto-moved by Ordivo", "Lo movió Ordivo solo") : L10n.t("Approved by you", "Lo aprobaste tú"))
            VStack(alignment: .leading, spacing: 3) {
                Text(record.renamedTo ?? record.filename).font(.system(size: 14.5, weight: .medium)).strikethrough(record.undone).lineLimit(1).truncationMode(.middle)
                    .help(record.renamedTo.map { L10n.t("Before: \(record.filename)\nNow: \($0)", "Antes: \(record.filename)\nAhora: \($0)") } ?? record.filename)
                Text(record.discardReason.map { L10n.t("Trash. \($0)", "Papelera. \($0)") } ?? ([record.category] + (record.subtopic ?? "").split(separator: "/").map(String.init)).joined(separator: " › "))
                    .font(.system(size: 13)).foregroundStyle(look.soft).lineLimit(1).truncationMode(.middle).help(record.destinationPath)
            }
            Spacer(minLength: 12)
            Text(record.timestamp.formatted(date: .omitted, time: .shortened)).font(.system(size: 13)).monospacedDigit().foregroundStyle(look.soft)
            if record.undone {
                Text(L10n.t("Restored", "Devuelto")).font(.system(size: 13)).foregroundStyle(look.soft)
            } else {
                Button(L10n.t("Show in Finder", "Ver en Finder")) { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: record.destinationPath)]) }.buttonStyle(GhostPill())
                Button(L10n.t("Undo", "Deshacer")) { appState.undoRecord(record) }.buttonStyle(GhostPill(tint: look.accent)).disabled(appState.isOrganizingBatch)
            }
        }
        .controlSize(.small)
        .frame(height: 58)
        .opacity(record.undone ? 0.7 : 1)
        .overlay(alignment: .top) { Rectangle().fill(OrdivoTheme.hairline).frame(height: 1) }
    }
}
