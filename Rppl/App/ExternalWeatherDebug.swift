import Foundation

/// Debug-only comparison sources for the fog debug screen: Open-Meteo model data and the nearest
/// KNMI-run airport METAR (through Iowa Mesonet's archive). Internal testing only, never shown to
/// users, and every failure just becomes a line of text.
enum ExternalWeatherDebug {
    /// Airports with a METAR that KNMI/Belgocontrol/DWD publish: id, lat, lon.
    private struct Station {
        let id: String
        let lat: Double
        let lon: Double

        init(_ id: String, _ lat: Double, _ lon: Double) {
            self.id = id
            self.lat = lat
            self.lon = lon
        }
    }

    private static let stations: [Station] = [
        Station("EHAM", 52.31, 4.76), Station("EHRD", 51.96, 4.44), Station("EHEH", 51.45, 5.37), Station("EHGG", 53.12, 6.58),
        Station("EHBK", 50.92, 5.77), Station("EHLE", 52.46, 5.53), Station("EHTW", 52.27, 6.89), Station("EHWO", 51.45, 4.34),
        Station("EHVK", 51.66, 5.71), Station("EHDB", 52.10, 5.18), Station("EHTX", 53.22, 4.92), Station("EHKD", 52.92, 4.78),
        Station("EBBR", 50.90, 4.48), Station("EBAW", 51.19, 4.46), Station("EBOS", 51.20, 2.86), Station("EBCI", 50.46, 4.46),
        Station("EBLG", 50.64, 5.44), Station("EDDL", 51.29, 6.77), Station("EDLW", 51.52, 7.61), Station("EDDK", 50.87, 7.14),
    ]

    static func report(lat: Double, lon: Double, around moment: Date, hours: Int) async -> String {
        var out = "\nOPEN-METEO (model, historical forecast)\n"
        out += await openMeteo(lat: lat, lon: lon, moment: moment, hours: hours)
        out += "\nMETAR (nearest KNMI-area airport, Iowa Mesonet)\n"
        out += await metar(lat: lat, lon: lon, moment: moment, hours: hours)
        return out
    }

    private static func get(_ urlString: String) async throws -> Data {
        guard let url = URL(string: urlString) else { throw URLError(.badURL) }
        let (data, response) = try await URLSession.shared.data(for: URLRequest(url: url, timeoutInterval: 40))
        if let http = response as? HTTPURLResponse, http.statusCode != 200 { throw URLError(.badServerResponse) }
        return data
    }

    private static func day(_ date: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = "yyyy-MM-dd"
        return f.string(from: date)
    }

    private static func openMeteo(lat: Double, lon: Double, moment: Date, hours: Int) async -> String {
        let span = Double(hours) * 3_600
        let fields = "temperature_2m,dew_point_2m,relative_humidity_2m,visibility,cloud_cover,cloud_cover_low,wind_speed_10m,wind_gusts_10m"
        let urlString = "https://historical-forecast-api.open-meteo.com/v1/forecast?latitude=\(lat)&longitude=\(lon)"
            + "&start_date=\(day(moment.addingTimeInterval(-span)))&end_date=\(day(moment.addingTimeInterval(span)))"
            + "&hourly=\(fields)&timezone=UTC&timeformat=unixtime"
        do {
            let data = try await get(urlString)
            guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let hourly = root["hourly"] as? [String: Any],
                  let times = hourly["time"] as? [Double] ?? (hourly["time"] as? [Int])?.map(Double.init)
            else { return "  unexpected answer\n" }
            func value(_ key: String, _ i: Int) -> String {
                guard let arr = hourly[key] as? [Any], i < arr.count, let n = arr[i] as? NSNumber else { return "-" }
                return String(format: "%.1f", n.doubleValue)
            }
            var out = ""
            for (i, t) in times.enumerated() where abs(t - moment.timeIntervalSince1970) <= span {
                let stamp = Date(timeIntervalSince1970: t).formatted(.iso8601.year().month().day().time(includingFractionalSeconds: false).timeZone(separator: .omitted))
                let spread: String = {
                    guard let a = (hourly["temperature_2m"] as? [Any])?[i] as? NSNumber,
                          let b = (hourly["dew_point_2m"] as? [Any])?[i] as? NSNumber else { return "-" }
                    return String(format: "%.1f", a.doubleValue - b.doubleValue)
                }()
                out += "  \(stamp) vis \(value("visibility", i)) m · T \(value("temperature_2m", i)) · dew \(value("dew_point_2m", i)) · spread \(spread) · RH \(value("relative_humidity_2m", i))% · cloud \(value("cloud_cover", i))% (low \(value("cloud_cover_low", i))) · wind \(value("wind_speed_10m", i)) gust \(value("wind_gusts_10m", i)) km/h\n"
            }
            return out.isEmpty ? "  no hours\n" : out
        } catch {
            return "  failed: \(error.localizedDescription)\n"
        }
    }

    private static func metar(lat: Double, lon: Double, moment: Date, hours: Int) async -> String {
        func km(_ s: Station) -> Double {
            let dLat = (s.lat - lat) * 111
            let dLon = (s.lon - lon) * 111 * cos(lat * .pi / 180)
            return (dLat * dLat + dLon * dLon).squareRoot()
        }
        guard let station = stations.min(by: { km($0) < km($1) }) else { return "  no station\n" }
        let span = Double(hours) * 3_600
        let start = moment.addingTimeInterval(-span)
        let end = moment.addingTimeInterval(span + 86_400)
        let cal = Calendar(identifier: .gregorian)
        var utc = cal
        utc.timeZone = TimeZone(identifier: "UTC") ?? .gmt
        let s = utc.dateComponents([.year, .month, .day], from: start)
        let e = utc.dateComponents([.year, .month, .day], from: end)
        let urlString = "https://mesonet.agron.iastate.edu/cgi-bin/request/asos.py?station=\(station.id)"
            + "&data=tmpc&data=dwpc&data=relh&data=vsby&data=metar&tz=UTC&format=onlycomma&latlon=no&missing=M"
            + "&year1=\(s.year ?? 2026)&month1=\(s.month ?? 1)&day1=\(s.day ?? 1)"
            + "&year2=\(e.year ?? 2026)&month2=\(e.month ?? 1)&day2=\(e.day ?? 1)"
        do {
            let text = String(bytes: try await get(urlString), encoding: .utf8) ?? ""
            let parser = DateFormatter()
            parser.locale = Locale(identifier: "en_US_POSIX")
            parser.timeZone = TimeZone(identifier: "UTC")
            parser.dateFormat = "yyyy-MM-dd HH:mm"
            var out = "  \(station.id), \(Int(km(station))) km away\n"
            for line in text.split(separator: "\n").dropFirst() {
                let parts = line.split(separator: ",", maxSplits: 6, omittingEmptySubsequences: false).map(String.init)
                guard parts.count >= 7, let when = parser.date(from: parts[1]), abs(when.timeIntervalSince(moment)) <= span else { continue }
                let vis = Double(parts[5]).map { "\(Int($0 * 1_609.34)) m" } ?? "-"
                out += "  \(parts[1])Z vis \(vis) · T \(parts[2]) · dew \(parts[3]) · RH \(parts[4])% · \(parts[6])\n"
            }
            return out
        } catch {
            return "  failed: \(error.localizedDescription)\n"
        }
    }
}
