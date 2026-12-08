import Foundation

// Read-only API layer. OAuth authorization belongs to the signed-in student's session.
// Never store access tokens in source code, logs, or the classroom cache.
struct ClassroomCourse: Codable, Identifiable {
    let id: String
    let name: String
    let section: String?
    let descriptionHeading: String?
    let alternateLink: String?
    let courseState: String?
}
struct ClassroomDueDate: Codable {
    let year: Int?
    let month: Int?
    let day: Int?
}
struct ClassroomDueTime: Codable {
    let hours: Int?
    let minutes: Int?
    let seconds: Int?
    let nanos: Int?
}
struct ClassroomWork: Codable, Identifiable {
    let id: String
    let courseId: String
    let title: String
    let description: String?
    let alternateLink: String?
    let dueDate: ClassroomDueDate?
    let dueTime: ClassroomDueTime?
    let maxPoints: Double?
    let state: String?
    var deadline: Date? {
        guard let dueDate, let year = dueDate.year, let month = dueDate.month, let day = dueDate.day else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return calendar.date(from: DateComponents(year: year, month: month, day: day,
            hour: dueTime?.hours ?? 0, minute: dueTime?.minutes ?? 0, second: dueTime?.seconds ?? 0))
    }
}
struct ClassroomSubmission: Codable, Identifiable {
    let id: String
    let courseId: String?
    let courseWorkId: String?
    let state: String?
    let late: Bool?
    let assignedGrade: Double?
    let alternateLink: String?
}
private struct ClassroomCoursePage: Decodable {
    let courses: [ClassroomCourse]?
    let nextPageToken: String?
}
private struct ClassroomWorkPage: Decodable {
    let courseWork: [ClassroomWork]?
    let nextPageToken: String?
}
private struct ClassroomSubmissionPage: Decodable {
    let studentSubmissions: [ClassroomSubmission]?
    let nextPageToken: String?
}

struct ClassroomAPI {
    static let scopes = [
        "https://www.googleapis.com/auth/classroom.courses.readonly",
        "https://www.googleapis.com/auth/classroom.coursework.me.readonly"
    ]
    enum APIError: LocalizedError {
        case invalidURL, authorizationRequired, forbidden, rateLimited, invalidResponse, paginationLoop
        case http(Int)
        var errorDescription: String? {
            switch self {
            case .invalidURL: return "Invalid Classroom API URL."
            case .authorizationRequired: return "Google authorization must be renewed."
            case .forbidden: return "Access denied. Check the school account permissions."
            case .rateLimited: return "Google request limit reached. Try again later."
            case .invalidResponse: return "Invalid response from Google Classroom."
            case .paginationLoop: return "Google returned repeated pagination tokens."
            case .http(let status): return "Google Classroom HTTP \(status)."
            }
        }
    }
    let accessToken: () async throws -> String
    var session = URLSession.shared
    private func fetch<T: Decodable>(_ path: [String], query: [URLQueryItem], type: T.Type) async throws -> T {
        var url = URL(string: "https://classroom.googleapis.com/v1")!
        for component in path { url.appendPathComponent(component) }
        guard var parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else { throw APIError.invalidURL }
        parts.queryItems = query
        guard let target = parts.url else { throw APIError.invalidURL }
        let token = try await accessToken()
        guard !token.isEmpty else { throw APIError.authorizationRequired }
        var request = URLRequest(url: target)
        request.timeoutInterval = 30
        request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        let (data, response) = try await session.data(for: request)
        guard let response = response as? HTTPURLResponse else { throw APIError.invalidResponse }
        switch response.statusCode {
        case 200..<300: return try JSONDecoder().decode(type, from: data)
        case 401: throw APIError.authorizationRequired
        case 403: throw APIError.forbidden
        case 429: throw APIError.rateLimited
        default: throw APIError.http(response.statusCode)
        }
    }
    private func pages<P: Decodable, E>(_ path: [String], query: [URLQueryItem], type: P.Type, extract: (P) -> ([E], String?)) async throws -> [E] {
        var result: [E] = []
        var next: String?
        var visited = Set<String>()
        repeat {
            try Task.checkCancellation()
            var items = query + [URLQueryItem(name: "pageSize", value: "100")]
            if let next {
                guard visited.insert(next).inserted else { throw APIError.paginationLoop }
                items.append(URLQueryItem(name: "pageToken", value: next))
            }
            let page = try await fetch(path, query: items, type: type)
            let (entries, token) = extract(page)
            result.append(contentsOf: entries)
            next = token?.isEmpty == false ? token : nil
        } while next != nil
        return result
    }
    func courses() async throws -> [ClassroomCourse] {
        try await pages(["courses"], query: [.init(name: "studentId", value: "me"), .init(name: "courseStates", value: "ACTIVE")], type: ClassroomCoursePage.self) {
            ($0.courses ?? [], $0.nextPageToken)
        }
    }
    func work(courseID: String) async throws -> [ClassroomWork] {
        try await pages(["courses", courseID, "courseWork"], query: [], type: ClassroomWorkPage.self) {
            ($0.courseWork ?? [], $0.nextPageToken)
        }
    }
    func mySubmissions(courseID: String) async throws -> [ClassroomSubmission] {
        try await pages(["courses", courseID, "courseWork", "-", "studentSubmissions"], query: [.init(name: "userId", value: "me")], type: ClassroomSubmissionPage.self) {
            ($0.studentSubmissions ?? [], $0.nextPageToken)
        }
    }
}
