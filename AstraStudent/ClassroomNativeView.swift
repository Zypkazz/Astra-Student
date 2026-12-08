import SwiftUI
import UIKit
import GoogleSignIn

@MainActor
final class ClassroomStore: ObservableObject {
    struct CourseData: Identifiable {
        let course: ClassroomCourse
        var work: [ClassroomWork] = []
        var submissions: [ClassroomSubmission] = []
        var loaded = false
        var id: String { course.id }
        func submission(_ work: ClassroomWork) -> ClassroomSubmission? {
            submissions.first { $0.courseWorkId == work.id }
        }
    }
    @Published private(set) var courses: [CourseData] = []
    @Published private(set) var connected = false
    @Published private(set) var loading = false
    @Published private(set) var lastSync: Date?
    @Published var error: String?
    private var restored = false
    private var api: ClassroomAPI {
        ClassroomAPI(accessToken: {
            guard let user = GIDSignIn.sharedInstance.currentUser else {
                throw ClassroomAPI.APIError.authorizationRequired
            }
            return try await user.refreshTokensIfNeeded().accessToken.tokenString
        })
    }
    func restore() async {
        guard !restored, !loading else { return }
        restored = true
        loading = true
        defer { loading = false }
        do {
            let user = try await GIDSignIn.sharedInstance.restorePreviousSignIn()
            connected = Set(ClassroomAPI.scopes).isSubset(of: Set(user.grantedScopes ?? []))
            if connected { await synchronize() }
        } catch { connected = false }
    }
    func signIn() async {
        guard !loading else { return }
        loading = true; error = nil
        defer { loading = false }
        guard let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first(where: { $0.activationState == .foregroundActive }),
              var presenter = scene.windows.first(where: { $0.isKeyWindow })?.rootViewController else {
            error = "Не вдалося відкрити вхід Google."; return
        }
        while let next = presenter.presentedViewController { presenter = next }
        do {
            let result = try await GIDSignIn.sharedInstance.signIn(withPresenting: presenter, hint: nil, additionalScopes: ClassroomAPI.scopes)
            connected = Set(ClassroomAPI.scopes).isSubset(of: Set(result.user.grantedScopes ?? []))
            if connected { courses = []; lastSync = nil; await synchronize() }
            else { error = "Потрібно дозволити читання курсів і власних завдань." }
        } catch {
            connected = false
            courses = []; lastSync = nil
            self.error = "Вхід Google не завершено. Перевірте тестових користувачів OAuth і дозволи навчального акаунта."
        }
    }
    func refresh() async {
        guard connected, !loading else { return }
        loading = true
        defer { loading = false }
        await synchronize()
    }
    private func synchronize() async {
        error = nil
        do {
            let client = api
            let list = try await client.courses()
            var next: [CourseData] = []
            var failed = 0
            for course in list {
                do {
                    let work = try await client.work(courseID: course.id)
                    let submissions = try await client.mySubmissions(courseID: course.id)
                    next.append(CourseData(course: course, work: work, submissions: submissions, loaded: true))
                } catch {
                    failed += 1
                    if let old = courses.first(where: { $0.id == course.id }) { next.append(old) }
                    else { next.append(CourseData(course: course)) }
                }
            }
            courses = next
            if failed == 0 { lastSync = Date() }
            else { error = "Частину курсів не вдалося оновити (\(failed)). Повторіть синхронізацію." }
        } catch {
            self.error = error.localizedDescription
        }
    }
    func signOut() {
        guard !loading else { return }
        GIDSignIn.sharedInstance.signOut()
        connected = false; courses = []; lastSync = nil; error = nil; restored = true
    }
    var tomorrow: [(course: CourseData, work: ClassroomWork)] {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Kyiv") ?? .current
        guard let day = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: Date())) else { return [] }
        return courses.flatMap { course in
            course.work.filter { item in
                guard let due = item.deadline, calendar.isDate(due, inSameDayAs: day) else { return false }
                return !["TURNED_IN", "RETURNED"].contains(course.submission(item)?.state ?? "")
            }.map { (course: course, work: $0) }
        }.sorted { ($0.work.deadline ?? .distantFuture) < ($1.work.deadline ?? .distantFuture) }
    }
}
struct ClassroomNativeView: View {
    @ObservedObject var store: ClassroomStore
    let accent: Color
    @AppStorage("astraLanguage") private var language = "uk"
    @AppStorage("astraNativeCourseOrder") private var order = ""
    @State private var selectedID: String?
    @State private var selectedWork: ClassroomWork?
    private func l(_ uk: String, _ ru: String, _ en: String) -> String { language == "ru" ? ru : language == "en" ? en : uk }
    private var ordered: [ClassroomStore.CourseData] {
        let ids = order.split(separator: "|").map(String.init)
        return store.courses.sorted {
            let a = ids.firstIndex(of: $0.id) ?? Int.max
            let b = ids.firstIndex(of: $1.id) ?? Int.max
            return a == b ? $0.course.name.localizedStandardCompare($1.course.name) == .orderedAscending : a < b
        }
    }
    private func move(_ id: String, _ offset: Int) {
        var ids = ordered.map(\.id)
        guard let i = ids.firstIndex(of: id), ids.indices.contains(i + offset) else { return }
        ids.swapAt(i, i + offset); order = ids.joined(separator: "|")
    }
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Text("Google Classroom").font(.title2.bold())
                    Spacer()
                    if store.connected {
                        Button { Task { await store.refresh() } } label: { Image(systemName: "arrow.clockwise") }.disabled(store.loading)
                        Button { store.signOut(); selectedID = nil } label: { Image(systemName: "rectangle.portrait.and.arrow.right") }.disabled(store.loading)
                    }
                }
                if store.loading { ProgressView().tint(accent) }
                if let error = store.error { Text(error).font(.footnote).foregroundStyle(.orange) }
                if !store.connected {
                    Text(l("Увійдіть у навчальний акаунт Google.", "Войди в учебный аккаунт Google.", "Sign in with your school Google account.")).font(.headline)
                    Text(l("Astra лише читає ваші курси, завдання та оцінки. Пароль вводиться у Google.", "Astra только читает курсы, задания и оценки. Пароль вводится в Google.", "Astra reads your courses, assignments and grades. Enter your password only in Google.")).font(.footnote).foregroundStyle(.secondary)
                    Button { Task { await store.signIn() } } label: {
                        Label(l("Увійти через Google", "Войти через Google", "Sign in with Google"), systemImage: "person.crop.circle").frame(maxWidth: .infinity)
                    }.buttonStyle(.borderedProminent).disabled(store.loading)
                } else {
                    if let date = store.lastSync { Text(date, style: .relative).font(.caption).foregroundStyle(.secondary) }
                    if let course = ordered.first(where: { $0.id == selectedID }) {
                        Button { selectedID = nil } label: { Label(l("Усі курси", "Все курсы", "All courses"), systemImage: "chevron.left") }
                        Text(course.course.name).font(.title.bold())
                        if !course.loaded { Text(l("Дані ще не завантажено", "Данные ещё не загружены", "Data not loaded")).foregroundStyle(.secondary) }
                        else if course.work.isEmpty { Text(l("Завдань немає", "Заданий нет", "No assignments")).foregroundStyle(.secondary) }
                        ForEach(course.work.sorted { ($0.deadline ?? .distantFuture) < ($1.deadline ?? .distantFuture) }) { work in
                            Button { selectedWork = work } label: {
                                VStack(alignment: .leading, spacing: 8) {
                                    Text(work.title).font(.headline).foregroundStyle(.white)
                                    if let due = work.deadline { Text(due, format: .dateTime.day().month().hour().minute()).font(.caption).foregroundStyle(.secondary) }
                                    if let sub = course.submission(work) {
                                        if let grade = sub.assignedGrade { Text(l("Оцінка: ", "Оценка: ", "Grade: ") + grade.formatted() + (work.maxPoints.map { " / " + $0.formatted() } ?? "")).foregroundStyle(accent) }
                                        else if sub.state == "TURNED_IN" { Text(l("Здано", "Сдано", "Turned in")).foregroundStyle(.green) }
                                        else if sub.state == "RETURNED" { Text(l("Повернено", "Возвращено", "Returned")).foregroundStyle(.secondary) }
                                        else { Text(l("Не здано", "Не сдано", "Not submitted")).foregroundStyle(.secondary) }
                                    }
                                }.frame(maxWidth: .infinity, alignment: .leading).padding(15).background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16))
                            }.buttonStyle(.plain)
                        }
                    } else {
                        if ordered.isEmpty && !store.loading { Text(l("Активних курсів немає", "Активных курсов нет", "No active courses")).foregroundStyle(.secondary) }
                        ForEach(ordered) { course in
                            HStack {
                                Button { selectedID = course.id } label: {
                                    VStack(alignment: .leading, spacing: 6) {
                                        Text(course.course.name).font(.headline).foregroundStyle(.white)
                                        if let section = course.course.section { Text(section).font(.caption).foregroundStyle(.secondary) }
                                        Text(course.loaded ? "\(course.work.count) " + l("завдань", "заданий", "assignments") : l("Не синхронізовано", "Не синхронизировано", "Not synced")).font(.caption).foregroundStyle(accent)
                                    }.frame(maxWidth: .infinity, alignment: .leading)
                                }.buttonStyle(.plain)
                                Menu {
                                    Button { move(course.id, -1) } label: { Label(l("Вгору", "Вверх", "Move up"), systemImage: "arrow.up") }
                                    Button { move(course.id, 1) } label: { Label(l("Вниз", "Вниз", "Move down"), systemImage: "arrow.down") }
                                } label: { Image(systemName: "ellipsis.circle").font(.title2) }
                            }.padding(16).background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18))
                        }
                    }
                }
            }.padding(18).frame(maxWidth: 900).frame(maxWidth: .infinity)
        }
        .refreshable { await store.refresh() }
        .task { await store.restore() }
        .sheet(item: $selectedWork) { work in
            NavigationStack {
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        Text(work.title).font(.title2.bold())
                        if let due = work.deadline { Text(due, format: .dateTime.day().month().hour().minute()).foregroundStyle(.secondary) }
                        Text(work.description ?? "").textSelection(.enabled)
                        if let raw = work.alternateLink, let url = URL(string: raw), url.scheme == "https", url.host == "classroom.google.com" {
                            Link(l("Відкрити оригінал", "Открыть оригинал", "Open original"), destination: url)
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading).padding()
                }.toolbar { ToolbarItem(placement: .confirmationAction) { Button(l("Готово","Готово","Done")) { selectedWork = nil } } }
            }.preferredColorScheme(.dark)
        }
    }
}
struct ClassroomTomorrowCard: View {
    @ObservedObject var store: ClassroomStore
    let accent: Color
    let open: () -> Void
    @AppStorage("astraLanguage") private var language = "uk"
    private func l(_ uk: String, _ ru: String, _ en: String) -> String { language == "ru" ? ru : language == "en" ? en : uk }
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label(l("Завдання на завтра","Задания на завтра","Due tomorrow"), systemImage: "calendar.badge.clock").font(.headline).foregroundStyle(accent)
                Spacer()
                Button { Task { await store.refresh() } } label: { Image(systemName: "arrow.clockwise") }.disabled(!store.connected || store.loading)
            }
            if store.loading { ProgressView() }
            if !store.connected {
                Button(l("Увійти в Classroom","Войти в Classroom","Sign in to Classroom"), action: open)
            } else {
                ForEach(Array(store.tomorrow.enumerated()), id: \.offset) { entry in
                    Button(action: open) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(entry.element.work.title).foregroundStyle(.white)
                            Text(entry.element.course.course.name).font(.caption).foregroundStyle(.secondary)
                        }.frame(maxWidth: .infinity, alignment: .leading)
                    }.buttonStyle(.plain)
                }
                if store.tomorrow.isEmpty && !store.loading {
                    Text(store.error != nil || store.lastSync == nil ? l("Дані неповні","Данные неполные","Data incomplete") : l("Немає знайдених завдань","Нет найденных заданий","No assignments found")).font(.caption).foregroundStyle(.secondary)
                }
            }
        }.padding(16).background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18))
            .task { await store.restore() }
    }
}
