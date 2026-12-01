import Foundation

public struct PrometheusSample: Sendable, Equatable {
    public let name: String
    public let labels: [String: String]
    public let value: Double

    public init(name: String, labels: [String: String] = [:], value: Double) {
        self.name = name
        self.labels = labels
        self.value = value
    }
}

public enum PrometheusMetricsParser: Sendable {
    public static func parse(_ text: String) -> [PrometheusSample] {
        guard !text.isEmpty else { return [] }

        var samples: [PrometheusSample] = []
        text.enumerateLines { rawLine, _ in
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !line.isEmpty, !line.hasPrefix("#") else {
                return
            }
            if let sample = parseLine(line) {
                samples.append(sample)
            }
        }
        return samples
    }

    public static func sum(ofMetric metricName: String, in samples: [PrometheusSample]) -> Double? {
        var found = false
        var total = 0.0
        for sample in samples where sample.name == metricName {
            found = true
            total += sample.value
        }
        return found ? total : nil
    }

    public static func firstValue(ofMetric metricName: String, in samples: [PrometheusSample]) -> Double? {
        samples.first(where: { $0.name == metricName })?.value
    }

    private static func parseLine(_ line: String) -> PrometheusSample? {
        var idx = line.startIndex
        let end = line.endIndex

        while idx < end && !line[idx].isWhitespace && line[idx] != "{" {
            idx = line.index(after: idx)
        }

        let metricName = String(line[..<idx])
        guard !metricName.isEmpty else {
            return nil
        }

        var labels: [String: String] = [:]
        if idx < end && line[idx] == "{" {
            guard let closingBrace = findClosingLabelBrace(in: line, from: line.index(after: idx)) else {
                return nil
            }
            let labelContent = String(line[line.index(after: idx)..<closingBrace])
            labels = parseLabels(labelContent)
            idx = line.index(after: closingBrace)
        }

        let remainder = line[idx...].trimmingCharacters(in: .whitespaces)
        guard !remainder.isEmpty else {
            return nil
        }

        let valueToken: String
        if let firstSpace = remainder.firstIndex(where: \.isWhitespace) {
            valueToken = String(remainder[..<firstSpace])
        } else {
            valueToken = String(remainder)
        }

        guard let value = Double(valueToken), value.isFinite else {
            return nil
        }

        return PrometheusSample(name: metricName, labels: labels, value: value)
    }

    private static func findClosingLabelBrace(in line: String, from start: String.Index) -> String.Index? {
        var idx = start
        var inQuotes = false
        var escaped = false

        while idx < line.endIndex {
            let ch = line[idx]
            if escaped {
                escaped = false
            } else if ch == "\\" && inQuotes {
                escaped = true
            } else if ch == "\"" {
                inQuotes.toggle()
            } else if ch == "}" && !inQuotes {
                return idx
            }
            idx = line.index(after: idx)
        }
        return nil
    }

    private static func parseLabels(_ raw: String) -> [String: String] {
        let trimmed = raw.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return [:] }

        var labels: [String: String] = [:]
        var idx = trimmed.startIndex
        let end = trimmed.endIndex

        while idx < end {
            while idx < end && (trimmed[idx] == "," || trimmed[idx].isWhitespace) {
                idx = trimmed.index(after: idx)
            }
            guard idx < end else { break }

            let keyStart = idx
            while idx < end && trimmed[idx] != "=" {
                idx = trimmed.index(after: idx)
            }
            let key = trimmed[keyStart..<idx].trimmingCharacters(in: .whitespaces)
            guard idx < end, trimmed[idx] == "=" else { break }
            idx = trimmed.index(after: idx)

            while idx < end && trimmed[idx].isWhitespace {
                idx = trimmed.index(after: idx)
            }
            guard idx < end, trimmed[idx] == "\"" else { break }
            idx = trimmed.index(after: idx)

            var value = ""
            var escaped = false
            while idx < end {
                let ch = trimmed[idx]
                if escaped {
                    switch ch {
                    case "n": value.append("\n")
                    case "\"": value.append("\"")
                    case "\\": value.append("\\")
                    default: value.append(ch)
                    }
                    escaped = false
                } else if ch == "\\" {
                    escaped = true
                } else if ch == "\"" {
                    idx = trimmed.index(after: idx)
                    break
                } else {
                    value.append(ch)
                }
                idx = trimmed.index(after: idx)
            }

            if !key.isEmpty {
                labels[key] = value
            }
        }

        return labels
    }
}
