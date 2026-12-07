import Foundation

@main
struct RailParserCheck {
    static func main() throws {
        let first = """
        <table><tr><th>Тип</th><th>Номер</th><th>Маршрут</th><th>Відправлення</th><th>Прибуття</th><th>В дорозі</th><th>Графік</th></tr>
        <tr><td><img alt="Електричка"></td><td><a>6602</a></td><td>Тетерів &rarr; Святошин</td><td><b>05.57</b><br>Буча</td><td>06.21<br>Святошин</td><td>24 хв</td><td><img title="Щоденно"></td></tr></table>
        """
        let second = """
        <table><thead><tr><th>Відправлення</th><th>Прибуття</th><th>Тривалість</th><th>Потяг</th><th>Курсує</th></tr></thead>
        <tbody><tr><td>06:00</td><td>06:20</td><td>20 хв</td><td>№ 6601 Святошин – Тетерів</td><td>щоденно</td></tr></tbody></table>
        """
        let a = RailHTML.parse(first), b = RailHTML.parse(second)
        precondition(a.count == 1 && a[0].departure == "05:57" && a[0].arrival == "06:21" && a[0].days.contains("Щоденно"))
        precondition(b.count == 1 && b[0].departure == "06:00" && b[0].arrival == "06:20" && b[0].days == "щоденно")
        precondition(RailHTML.parse("<html>Access denied</html>").isEmpty)
        print("Rail parser fixture checks passed")
        if CommandLine.arguments.count > 1 {
            let html = try String(contentsOfFile: CommandLine.arguments[1], encoding: .utf8)
            let rows = RailHTML.parse(html)
            print("Live table: \(rows.count) rows")
            if rows.isEmpty { throw NSError(domain: "RailParserCheck", code: 1) }
        }
    }
}
