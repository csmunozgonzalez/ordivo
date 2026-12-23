import SwiftUI
import AppKit

struct PeopleView: View {
    @ObservedObject var appState: AppState
    /// Opens one photo in Organizar, where faces get their names.
    let openPhoto: (BatchTriageItem?) -> Void
    @State private var editing: PersonProfile?
    @State private var showTuning = false
    @Environment(\.look) private var look

    private var photos: [BatchTriageItem] { appState.batchItems.filter { $0.features.utiGroup == "image" } }
    private var strangers: [BatchTriageItem] {
        photos.filter { $0.features.faceCount > 0 && $0.features.recognizedPeople.isEmpty }
    }

    var body: some View {
        VStack(spacing: 0) {
            ScreenHeader(title: L10n.t("People", "Tu gente"), subtitle: L10n.t("Ordivo recognizes faces locally on this Mac using Core ML, without uploading anything.", "Ordivo los reconoce en tus fotos sin enviar nada fuera de este Mac.")) {
                Button(L10n.t("Tune", "Ajustar")) { showTuning = true }
                    .buttonStyle(GhostPill())
                    .popover(isPresented: $showTuning, arrowEdge: .bottom) { tuning }
                Button {
                    Task { await appState.reidentifyPhotosInCurrentBatch() }
                } label: {
                    HStack(spacing: 8) {
                        if appState.isReidentifyingPhotos { ProgressView().controlSize(.small) }
                        Text(appState.isReidentifyingPhotos ? L10n.t("Scanning…", "Buscando…") : L10n.t("Scan photos", "Buscar en las fotos"))
                    }
                }
                .buttonStyle(PrimaryPill())
                .disabled(appState.isReidentifyingPhotos || photos.isEmpty)
                .help(photos.isEmpty ? L10n.t("No photos in \(appState.sourceName)", "No hay fotos en \(appState.sourceName)") : L10n.t("Scan \(photos.count) photos in \(appState.sourceName)", "Mira las \(photos.count) fotos de \(appState.sourceName)"))
            }
            .padding(.horizontal, 36).padding(.top, 34)

            if appState.peopleProfiles.isEmpty && strangers.isEmpty {
                EmptyNotice(icon: "person.2", title: L10n.t("Your people appear here", "Aquí estará tu gente"),
                            detail: L10n.t("In Organize, open a photo with someone and enter their name. After 3 to 5 photos, Ordivo recognizes them automatically.", "En Organizar, abre una foto donde salga alguien y escribe su nombre. Con 3 a 5 fotos de cada persona, Ordivo la reconocerá sola."))
            } else {
                GeometryReader { geo in
                    ScrollView {
                        VStack(spacing: 24) {
                            people.frame(minHeight: max(0, geo.size.height - (strangers.isEmpty ? 40 : 230)))
                            if !strangers.isEmpty { unknown }
                        }
                        .padding(.horizontal, 36).padding(.vertical, 20)
                    }
                }
            }
        }
        .sheet(item: $editing) { PersonEditor(appState: appState, person: $0) }
    }

    private var people: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 148), spacing: 12)], spacing: 26) {
            ForEach(appState.peopleProfiles) { person in
                PersonBubble(person: person) { editing = person }
            }
            Button { openPhoto(strangers.first ?? photos.first) } label: {
                VStack(spacing: 12) {
                    Circle().strokeBorder(Color.white.opacity(0.34), style: StrokeStyle(lineWidth: 1.5, dash: [6, 6]))
                        .overlay(Image(systemName: "plus").font(.system(size: 30, weight: .light)).foregroundStyle(look.accent))
                        .frame(width: 136, height: 136)
                    VStack(spacing: 3) {
                        Text(L10n.t("Add someone", "Añadir a alguien")).font(.system(size: 18, weight: .semibold))
                        Text(L10n.t("From a photo", "Desde una foto")).font(.system(size: 13)).foregroundStyle(look.soft)
                    }
                }
                .padding(.vertical, 10)
                .frame(maxWidth: .infinity)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(L10n.t("Open a photo in Organize and enter their name", "Abre una foto en Organizar y escribe quién es"))
        }
    }

    private var unknown: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(strangers.count == 1 ? L10n.t("Recognize this person?", "¿Reconoces a esta persona?") : L10n.t("Recognize these people?", "¿Reconoces a estas personas?")).font(.system(size: 18, weight: .semibold))
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 16) {
                    ForEach(strangers.prefix(12)) { photo in
                        Button { openPhoto(photo) } label: {
                            HStack(spacing: 12) {
                                FileThumbnailView(url: photo.url, size: 64)
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(photo.features.faceCount == 1 ? L10n.t("1 face", "1 cara") : L10n.t("\(photo.features.faceCount) faces", "\(photo.features.faceCount) caras")).font(.system(size: 14, weight: .semibold))
                                    Text(L10n.t("Add name", "Ponerle nombre")).font(.system(size: 13)).foregroundStyle(look.accent)
                                }
                            }
                            .padding(.trailing, 14)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help(photo.filename)
                    }
                }
            }
        }
        .padding(22)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glass()
    }

    private var tuning: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(L10n.t("Face match strictness", "Qué tan parecida debe ser una cara")).font(.system(size: 14, weight: .semibold))
            Slider(value: Binding(get: { Double(appState.faceMatchThreshold) },
                                  set: { appState.updateFaceMatchThreshold(Float($0)) }), in: 0.35...0.85, step: 0.02) {
                Text(L10n.t("Similarity", "Parecido"))
            } minimumValueLabel: { Text(L10n.t("Strict", "Estricto")) } maximumValueLabel: { Text(L10n.t("Flexible", "Flexible")) }
                .labelsHidden()
            Text(L10n.t(
                "If relatives get mixed up, slide toward Strict. If someone isn't recognized, slide toward Flexible. Current: \(String(format: "%.2f", appState.faceMatchThreshold)); recommended: 0.45–0.55.",
                "Si confunde a familiares entre sí, llévalo hacia Estricto. Si no reconoce a alguien, hacia Flexible. Ahora está en \(String(format: "%.2f", appState.faceMatchThreshold)); lo recomendado es entre 0.45 y 0.55."
            ))
                .font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .padding(18)
        .frame(width: 340)
    }
}

struct PersonAvatar: View {
    let person: PersonProfile
    let size: CGFloat

    var body: some View {
        Group {
            if let data = person.avatarJPEGData, let image = NSImage(data: data) {
                Image(nsImage: image).resizable().scaledToFill()
            } else {
                ZStack {
                    Color(hex: ["E9785C", "7C68E0", "2F9DB5", "B5597F", "A8752F"][Int(person.name.unicodeScalars.reduce(0) { $0 + $1.value }) % 5])
                    Text(String(person.name.prefix(1)).uppercased()).font(.system(size: size * 0.4, weight: .semibold)).foregroundStyle(.white)
                }
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .overlay(Circle().strokeBorder(LinearGradient(colors: [.white.opacity(0.6), .white.opacity(0.08)], startPoint: .top, endPoint: .bottom), lineWidth: 1.5))
    }
}

private struct PersonBubble: View {
    let person: PersonProfile
    let edit: () -> Void
    @State private var hovering = false
    @Environment(\.look) private var look

    var body: some View {
        Button(action: edit) {
            VStack(spacing: 12) {
                PersonAvatar(person: person, size: 136)
                    .shadow(color: look.accent.opacity(hovering ? 0.45 : 0), radius: 26)
                    .scaleEffect(hovering ? 1.04 : 1)
                VStack(spacing: 3) {
                    Text(person.name).font(.system(size: 18, weight: .semibold)).lineLimit(1)
                    Text(person.samples.count == 1 ? L10n.t("1 reference photo", "1 foto de referencia") : L10n.t("\(person.samples.count) reference photos", "\(person.samples.count) fotos de referencia"))
                        .font(.system(size: 13)).foregroundStyle(person.samples.count >= 3 ? look.soft : look.accent)
                }
            }
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .animation(.spring(duration: 0.3), value: hovering)
        .onHover { hovering = $0 }
        .help(person.samples.count >= 3 ? L10n.t("Edit name and destination folder", "Cambiar nombre y carpeta") : L10n.t("3+ photos improve recognition accuracy", "Con 3 fotos o más, la reconocerá mejor"))
    }
}

private struct PersonEditor: View {
    @ObservedObject var appState: AppState
    let person: PersonProfile
    @State private var name: String
    @State private var category: String
    @State private var subtopic: String
    @State private var askDelete = false
    @Environment(\.dismiss) private var dismiss

    init(appState: AppState, person: PersonProfile) {
        self.appState = appState
        self.person = person
        _name = State(initialValue: person.name)
        _category = State(initialValue: person.targetCategory)
        _subtopic = State(initialValue: person.targetSubtopic)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            HStack(spacing: 16) {
                PersonAvatar(person: person, size: 72)
                VStack(alignment: .leading, spacing: 4) {
                    Text(person.name).font(.system(size: 22, weight: .bold))
                    Text(person.samples.count == 1 ? L10n.t("1 reference photo", "1 foto de referencia") : L10n.t("\(person.samples.count) reference photos", "\(person.samples.count) fotos de referencia")).foregroundStyle(.secondary)
                }
            }
            Form {
                TextField(L10n.t("Name", "Nombre"), text: $name)
                Picker(L10n.t("Photos go to", "Sus fotos van a"), selection: $category) {
                    ForEach(appState.categories) { Text($0.name).tag($0.name) }
                    if !appState.categories.contains(where: { $0.name == category }) { Text(category).tag(category) }
                }
                TextField(L10n.t("Subfolder", "Subcarpeta"), text: $subtopic, prompt: Text(L10n.t("Family/Trips 2026", "Familia/Viajes 2026")))
            }
            HStack(spacing: 10) {
                Button(L10n.t("Forget this person", "Olvidar a esta persona")) { askDelete = true }.buttonStyle(GhostPill(tint: OrdivoTheme.doubt))
                Spacer()
                Button(L10n.t("Cancel", "Cancelar")) { dismiss() }.buttonStyle(GhostPill()).keyboardShortcut(.cancelAction)
                Button(L10n.t("Save", "Guardar")) {
                    appState.updatePersonProfile(id: person.id, name: name, category: category, subtopic: subtopic)
                    dismiss()
                }
                .buttonStyle(PrimaryPill()).keyboardShortcut(.defaultAction)
                .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(26)
        .frame(width: 520)
        .environment(\.look, .people)
        .alert(L10n.t("Forget \(person.name)?", "¿Olvidar a \(person.name)?"), isPresented: $askDelete) {
            Button(L10n.t("Cancel", "Cancelar"), role: .cancel) {}
            Button(L10n.t("Forget", "Olvidar"), role: .destructive) { appState.deletePersonProfile(id: person.id); dismiss() }
        } message: {
            Text(L10n.t("Ordivo deletes their reference face embeddings and stops recognizing them. Your photos remain untouched.", "Ordivo borra sus fotos de referencia y deja de reconocerla. Tus fotos no se tocan."))
        }
    }
}

// MARK: - Faces of one photo

struct DetectedFacesInspectorSection: View {
    let item: BatchTriageItem
    @ObservedObject var appState: AppState
    @State private var draftNames: [UUID: String] = [:]
    @State private var editingCropIds: Set<UUID> = []
    @Environment(\.look) private var look

    private var crops: [DetectedFaceCrop] {
        appState.inspectedFaceItemId == item.id ? appState.inspectedFaceCrops : []
    }

    var body: some View {
        if appState.isLoadingFaceCrops && appState.inspectedFaceItemId == item.id {
            HStack(spacing: 6) {
                ProgressView().controlSize(.small)
                Text(L10n.t("Detecting faces…", "Buscando caras…"))
                    .font(.system(size: 12))
                    .foregroundColor(.secondary)
            }
            .padding(.vertical, 2)
        } else if !crops.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 5) {
                    Image(systemName: "person.crop.rectangle.stack.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(look.accent)
                    Text(crops.count == 1 ? L10n.t("1 person detected", "Aquí sale 1 persona") : L10n.t("\(crops.count) people detected", "Aquí salen \(crops.count) personas"))
                        .font(.system(size: 12, weight: .semibold))
                }

                ForEach(crops) { crop in
                    let isEditing = editingCropIds.contains(crop.id)
                    HStack(alignment: .top, spacing: 8) {
                        if let nsImg = NSImage(data: crop.thumbnailJPEG) {
                            Image(nsImage: nsImg)
                                .resizable()
                                .scaledToFill()
                                .frame(width: 40, height: 40)
                                .clipShape(Circle())
                                .overlay(
                                    Circle().stroke(crop.matchedPersonName != nil && !isEditing ? look.accent : look.accent.opacity(0.65), lineWidth: 1.5)
                                )
                        }

                        VStack(alignment: .leading, spacing: 4) {
                            if let matched = crop.matchedPersonName, !isEditing {
                                HStack(spacing: 5) {
                                    Text(matched)
                                        .font(.system(size: 12, weight: .bold))
                                        .foregroundColor(look.accent)
                                        .lineLimit(1)
                                    if let d = crop.matchDistance {
                                        Text(String(format: "%.2f", d))
                                            .font(.system(size: 12, design: .monospaced))
                                            .foregroundColor(.secondary)
                                    }
                                    Spacer(minLength: 2)
                                    Button(L10n.t("Yes", "Sí es")) {
                                        Task {
                                            await appState.labelDetectedFace(
                                                crop: crop,
                                                sourceFilename: item.filename,
                                                personName: matched,
                                                itemId: item.id
                                            )
                                        }
                                    }
                                    .buttonStyle(GhostPill())
                                    .controlSize(.small)
                                    .help(L10n.t("Confirm this is \(matched) and add this angle as reference", "Confirma que sí es \(matched) y añade este ángulo como referencia"))

                                    Button(L10n.t("Change", "Cambiar")) {
                                        editingCropIds.insert(crop.id)
                                        draftNames[crop.id] = ""
                                    }
                                    .buttonStyle(GhostPill())
                                    .controlSize(.small)
                                    .tint(.orange)
                                    .help(L10n.t("Correct if not \(matched)", "Corregir si no es \(matched)"))
                                }
                            } else {
                                HStack(spacing: 5) {
                                    TextField(crop.matchedPersonName != nil ? L10n.t("Who is it really?", "¿Quién es realmente?") : L10n.t("Who is this? (e.g., Mom, Alex)", "¿Quién es? (ej. Mamá, Ana)"), text: Binding(
                                        get: { draftNames[crop.id] ?? "" },
                                        set: { draftNames[crop.id] = $0 }
                                    ))
                                    .textFieldStyle(GlassTextFieldStyle())
                                    .font(.system(size: 12))
                                    .onSubmit { saveCrop(crop) }

                                    Button(L10n.t("Save", "Guardar")) { saveCrop(crop) }
                                        .buttonStyle(PrimaryPill())
                                        .controlSize(.small)
                                        .disabled((draftNames[crop.id] ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                                    if isEditing {
                                        Button {
                                            editingCropIds.remove(crop.id)
                                        } label: {
                                            Image(systemName: "xmark")
                                                .font(.system(size: 12, weight: .bold))
                                        }
                                        .buttonStyle(.plain)
                                        .foregroundColor(.secondary)
                                    }
                                }

                                let otherProfiles = appState.peopleProfiles.filter { $0.id != crop.matchedPersonId }
                                if !otherProfiles.isEmpty || crop.matchedPersonId != nil {
                                    ScrollView(.horizontal, showsIndicators: false) {
                                        HStack(spacing: 4) {
                                            ForEach(otherProfiles.prefix(8)) { p in
                                                Button(p.name) {
                                                    editingCropIds.remove(crop.id)
                                                    Task {
                                                        await appState.labelDetectedFace(
                                                            crop: crop,
                                                            sourceFilename: item.filename,
                                                            personName: p.name,
                                                            targetCategory: p.targetCategory,
                                                            targetSubtopic: p.targetSubtopic,
                                                            itemId: item.id
                                                        )
                                                    }
                                                }
                                                .buttonStyle(GhostPill())
                                                .controlSize(.small)
                                            }
                                            if let wrongName = crop.matchedPersonName {
                                                Button(L10n.t("Not \(wrongName)", "No es \(wrongName)")) {
                                                    editingCropIds.remove(crop.id)
                                                    Task {
                                                        await appState.rejectDetectedFaceMatch(
                                                            crop: crop,
                                                            sourceFilename: item.filename,
                                                            itemId: item.id
                                                        )
                                                    }
                                                }
                                                .buttonStyle(GhostPill())
                                                .controlSize(.small)
                                                .tint(.red)
                                                .help(L10n.t("Reject this match for \(wrongName) without assigning anyone", "Descarta este rostro de \(wrongName) sin asignarlo a nadie"))
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }
                    .padding(6)
                    .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 8))
                }
            }
            .padding(8)
            .background(look.accent.opacity(0.06), in: RoundedRectangle(cornerRadius: 9))
            .overlay(RoundedRectangle(cornerRadius: 9).stroke(look.accent.opacity(0.22), lineWidth: 0.75))
        }
    }

    private func saveCrop(_ crop: DetectedFaceCrop) {
        let name = (draftNames[crop.id] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        draftNames[crop.id] = ""
        editingCropIds.remove(crop.id)
        Task {
            await appState.labelDetectedFace(
                crop: crop,
                sourceFilename: item.filename,
                personName: name,
                itemId: item.id
            )
        }
    }
}
