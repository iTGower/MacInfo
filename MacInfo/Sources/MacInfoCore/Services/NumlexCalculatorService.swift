import Combine
import Foundation
import NumlexCore

@MainActor
public final class NumlexCalculatorService: ObservableObject {
    public static let shared = NumlexCalculatorService()

    @Published public private(set) var rates: Rates
    @Published public private(set) var lastUpdated: Date?

    private static let cacheKey = "MacInfo.NumlexRatesCache.v1"

    private init() {
        if let cached = UserDefaults.standard.dictionary(forKey: Self.cacheKey) as? [String: Double],
           let valid = validatedRates(base: "USD", rates: cached) {
            self.rates = valid
            self.lastUpdated = UserDefaults.standard.object(forKey: Self.cacheKey + ".date") as? Date
        } else {
            self.rates = Self.fallbackRates()
        }
        Task { await refreshRatesIfNeeded() }
    }

    public func refreshRatesIfNeeded() async {
        if let last = lastUpdated, Date().timeIntervalSince(last) < 6 * 3600 { return }
        guard let url = URL(string: "https://er-api.com") else { return }
        do {
            let (data, _) = try await URLSession.shared.data(from: url)
            if let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any],
               let rawRates = obj["rates"] as? [String: Double],
               let valid = validatedRates(base: "USD", rates: rawRates) {
                self.rates = valid
                let now = Date()
                self.lastUpdated = now
                UserDefaults.standard.set(valid.rates, forKey: Self.cacheKey)
                UserDefaults.standard.set(now, forKey: Self.cacheKey + ".date")
            }
        } catch {
            // Keep cached or fallback offline rates silently
        }
    }

    public func evaluate(_ expression: String) -> String? {
        let trimmed = expression.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let res = QuickCalculation.evaluate(
            trimmed,
            rates: rates,
            decimalPlaces: 4,
            language: NumlexCore.AppLanguage(rawValue: String(Locale.preferredLanguages.first?.prefix(2).lowercased() ?? "en")) ?? .en
        )
        return res.copyText
    }

    /// Проверяет запрос пользователя перед отправкой в Colibri AI:
    /// если в тексте есть вычисление, конвертация величин/валют или расчёт дат,
    /// возвращает точный результат из NumlexCore, чтобы LLM не галлюцинировала в цифрах.
    public func verifiedContextForPrompt(_ prompt: String) -> String? {
        let trimmed = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.rangeOfCharacter(from: .decimalDigits) != nil else { return nil }

        // 1. Прямая проверка всей строки (например: "120 € in $", "256 GB in GiB", "15% of 4800")
        if let direct = evaluate(trimmed), direct != trimmed {
            return "\(trimmed) = \(direct)"
        }

        // 2. Извлечение подвыражений в скобках [calc: ...] или формул после "=" / ":"
        let candidates = trimmed
            .components(separatedBy: CharacterSet(charactersIn: "\n?;"))
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { $0.rangeOfCharacter(from: .decimalDigits) != nil && $0.count <= 140 }

        var verifiedLines: [String] = []
        for line in candidates.prefix(3) {
            let cleaned = line
                .replacingOccurrences(of: "(?i)^(сколько будет|посчитай|переведи|calculate|convert|what is)\\s+", with: "", options: .regularExpression)
                .trimmingCharacters(in: CharacterSet(charactersIn: " .!?"))
            if let ans = evaluate(cleaned), ans != cleaned {
                verifiedLines.append("\(cleaned) = \(ans)")
            }
        }
        return verifiedLines.isEmpty ? nil : verifiedLines.joined(separator: "; ")
    }

    private static func fallbackRates() -> Rates {
        validatedRates(base: "USD", rates: [
            "USD": 1.0, "EUR": 0.92, "GBP": 0.79, "UAH": 41.5,
            "PLN": 3.98, "CHF": 0.88, "JPY": 154.0, "CNY": 7.24,
            "CAD": 1.39, "AUD": 1.53, "SEK": 10.6, "NOK": 10.9
        ]) ?? Rates(base: "USD", rates: ["USD": 1.0])
    }
}
