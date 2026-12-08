import SwiftUI
import PhotosUI
import UIKit

struct AstraAvatar: View {
    let name: String
    let data: Data
    let accent: Color
    var size: CGFloat = 44

    private var initials: String {
        name.split(whereSeparator: \.isWhitespace).prefix(2).compactMap(\.first).map(String.init).joined().uppercased()
    }
    var body: some View {
        ZStack {
            Circle().fill(LinearGradient(colors: [accent.opacity(0.5), accent.opacity(0.12)], startPoint: .topLeading, endPoint: .bottomTrailing))
            if let image = UIImage(data: data) {
                Image(uiImage: image).resizable().scaledToFill()
            } else if !initials.isEmpty {
                Text(initials).font(.system(size: size * 0.36, weight: .semibold, design: .rounded)).foregroundStyle(.white)
            } else {
                Image(systemName: "person.fill").font(.system(size: size * 0.40, weight: .medium)).foregroundStyle(accent)
            }
        }.frame(width: size, height: size)
            .clipShape(Circle())
            .overlay { Circle().strokeBorder(accent.opacity(0.5), lineWidth: 1) }
    }
}

struct AstraProfileView: View {
    let accent: Color
    @Environment(\.dismiss) private var dismiss
    @AppStorage("astraDisplayName") private var displayName = ""
    @AppStorage("astraProfileAvatar") private var avatar = Data()
    @AppStorage("astraLanguage") private var language = "uk"
    @ObservedObject private var download = AstraModelDownloadStore.shared
    @State private var draft = ""
    @State private var photo: PhotosPickerItem?
    @State private var photoError = false
    @State private var photoLoading = false

    private func l(_ uk: String, _ ru: String, _ en: String) -> String {
        language == "ru" ? ru : language == "en" ? en : uk
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 18) {
                    VStack(spacing: 12) {
                        PhotosPicker(selection: $photo, matching: .images) {
                            AstraAvatar(name: draft, data: avatar, accent: accent, size: 94)
                                .overlay(alignment: .bottomTrailing) {
                                    Image(systemName: "camera.fill").font(.caption.bold()).padding(9)
                                        .background(.black, in: Circle()).foregroundStyle(accent)
                                }
                        }.buttonStyle(.plain)
                        Text(l("Змінити фото", "Изменить фото", "Change photo")).font(.caption).foregroundStyle(.secondary)
                        if photoLoading { ProgressView() }
                        if photoError { Text(l("Не вдалося завантажити фото", "Не удалось загрузить фото", "Could not load photo")).font(.caption).foregroundStyle(.orange) }
                        if !avatar.isEmpty {
                            Button(l("Видалити фото", "Удалить фото", "Remove photo"), role: .destructive) { photo = nil; avatar = Data() }.font(.caption)
                        }
                        TextField(l("Ваше ім’я", "Твоё имя", "Your name"), text: $draft)
                            .textContentType(.givenName).multilineTextAlignment(.center)
                            .font(.title2.weight(.semibold)).padding(12)
                            .background(.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 14))
                        Text("Astra Student").font(.caption.monospaced()).foregroundStyle(.secondary)
                    }.padding(20).frame(maxWidth: .infinity)
                        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 24))
                    VStack(alignment: .leading, spacing: 12) {
                        Label("Astra AI", systemImage: "sparkles").font(.headline).foregroundStyle(accent)
                        if download.downloading {
                            HStack {
                                Text(download.verifying ? l("Перевірка моделі", "Проверка модели", "Verifying model") : l("Завантаження Qwen", "Загрузка Qwen", "Downloading Qwen"))
                                Spacer()
                                if let percent = download.percent { Text("\(percent)%").monospacedDigit().foregroundStyle(.green) }
                            }
                            if let percent = download.percent {
                                ProgressView(value: Double(percent), total: 100).tint(.green)
                            } else { ProgressView().tint(.green) }
                            Button(l("Скасувати завантаження", "Отменить загрузку", "Cancel download"), role: .destructive) { download.cancel() }.font(.caption)
                        } else {
                            Label(download.installed ? l("Модель встановлено", "Модель установлена", "Model installed") : l("Модель не завантажена", "Модель не загружена", "Model not installed"),
                                  systemImage: download.installed ? "checkmark.circle.fill" : "arrow.down.circle")
                                .foregroundStyle(download.installed ? .green : .secondary)
                        }
                        if let error = download.error { Text(error).font(.caption).foregroundStyle(.orange) }
                        Text(l("Завантаження триває під час переходу між вкладками.", "Загрузка продолжается при переключении вкладок.", "Download continues while switching tabs.")).font(.caption).foregroundStyle(.secondary)
                    }.padding(18).frame(maxWidth: .infinity, alignment: .leading)
                        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 22))
                    Text(l("Ім’я та фото зберігаються лише на цьому пристрої.", "Имя и фото хранятся только на этом устройстве.", "Your name and photo are stored only on this device.")).font(.caption).foregroundStyle(.secondary)
                }.padding(18).frame(maxWidth: 540).frame(maxWidth: .infinity)
            }
            .navigationTitle(l("Профіль", "Профиль", "Profile"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(l("Закрити", "Закрыть", "Close")) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(l("Зберегти", "Сохранить", "Save")) {
                        displayName = String(draft.trimmingCharacters(in: .whitespacesAndNewlines).prefix(50))
                        dismiss()
                    }.disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }.tint(accent).preferredColorScheme(.dark)
            .onAppear { draft = displayName }
            .task(id: photo) {
                guard let item = photo else { return }
                photoLoading = true; photoError = false
                defer { if !Task.isCancelled { photoLoading = false } }
                do {
                    guard let data = try await item.loadTransferable(type: Data.self),
                          let image = UIImage(data: data), image.size.width > 0, image.size.height > 0 else {
                        if !Task.isCancelled { photoError = true }; return
                    }
                    try Task.checkCancellation()
                    let side: CGFloat = 256
                    let factor = max(side / image.size.width, side / image.size.height)
                    let size = CGSize(width: image.size.width * factor, height: image.size.height * factor)
                    let format = UIGraphicsImageRendererFormat(); format.scale = 1
                    let small = UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: format).image { _ in
                        image.draw(in: CGRect(x: (side-size.width)/2, y: (side-size.height)/2, width: size.width, height: size.height))
                    }
                    if let encoded = small.jpegData(compressionQuality: 0.86) { avatar = encoded }
                    else { photoError = true }
                } catch { if !Task.isCancelled { photoError = true } }
            }
    }
}
