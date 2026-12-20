import Foundation
import NaturalLanguage

enum ScreenshotAgentTool: String, CaseIterable {
    case redactAll = "redact_all"
    case redactFaces = "redact_faces"
    case redactPasswords = "redact_passwords"
    case redactContacts = "redact_contacts"
    case redactNames = "redact_names"
    case deepScan = "deep_scan"
    case autoCrop = "auto_crop"
    case removeBg = "remove_bg"
    case beautify = "beautify"
    case ocrCopy = "ocr_copy"
    case aiExplain = "ai_explain"

    var localizedTitle: String {
        switch self {
        case .redactAll: return L("Скрытие личных данных")
        case .redactFaces: return L("Скрытие лиц")
        case .redactPasswords: return L("Скрытие паролей и ключей")
        case .redactContacts: return L("Скрытие почт, телефонов и IP")
        case .redactNames: return L("Скрытие имён контактов")
        case .deepScan: return L("Повторный детальный поиск")
        case .autoCrop: return L("Умная обрезка по окну")
        case .removeBg: return L("Удаление фона")
        case .beautify: return L("Оформление на градиентном фоне")
        case .ocrCopy: return L("Распознавание и копирование текста")
        case .aiExplain: return L("AI-перевод и разбор текста")
        }
    }
}

@MainActor
final class ScreenshotAgentService {
    static let shared = ScreenshotAgentService()
    private init() {}

    func planActions(for prompt: String) async -> [ScreenshotAgentTool] {
        let fastPlan = parseWithNaturalLanguage(prompt)
        if !fastPlan.isEmpty { return fastPlan }

        let ai = LocalAIService.shared
        guard !ai.installedModels.isEmpty else { return [] }

        let plannerSystem = "You are an image editor planner. Output ONLY a JSON array from: [\"redact_all\",\"redact_faces\",\"redact_passwords\",\"redact_contacts\",\"auto_crop\",\"remove_bg\",\"beautify\",\"ocr_copy\",\"ai_explain\"]."
        if let raw = try? await ai.ask(systemPrompt: plannerSystem, userContent: prompt) {
            return ScreenshotAgentTool.allCases.filter { raw.contains($0.rawValue) }
        }
        return []
    }

    private func parseWithNaturalLanguage(_ input: String) -> [ScreenshotAgentTool] {
        let lower = input.lowercased()
        let tagger = NLTagger(tagSchemes: [.lemma])
        tagger.string = lower
        var lemmas: [String] = []
        tagger.enumerateTags(in: lower.startIndex..<lower.endIndex, unit: .word, scheme: .lemma) { tag, range in
            lemmas.append(tag?.rawValue ?? String(lower[range]))
            return true
        }
        let joined = lower + " " + lemmas.joined(separator: " ")

        var plan: [ScreenshotAgentTool] = []
        func add(_ t: ScreenshotAgentTool) { if !plan.contains(t) { plan.append(t) } }

        if joined.contains("обреж") || joined.contains("кроп") || joined.contains("crop") || joined.contains("окн") { add(.autoCrop) }
        if (joined.contains("убер") || joined.contains("удал") || joined.contains("выреж") || joined.contains("remove")) && (joined.contains("фон") || joined.contains("background")) { add(.removeBg) }

        let hide = joined.contains("скр") || joined.contains("блюр") || joined.contains("разм") || joined.contains("замаз") || joined.contains("hide") || joined.contains("blur") || joined.contains("redact")
        if hide {
            if joined.contains("всё") || joined.contains("все") || joined.contains("личн") || joined.contains("all") {
                add(.redactAll)
            } else {
                if joined.contains("лиц") || joined.contains("аватар") || joined.contains("face") { add(.redactFaces) }
                if joined.contains("им") || joined.contains("фамил") || joined.contains("контакт") || joined.contains("name") { add(.redactNames) }
                if joined.contains("парол") || joined.contains("ключ") || joined.contains("токен") || joined.contains("password") || joined.contains("secret") { add(.redactPasswords) }
                if joined.contains("почт") || joined.contains("email") || joined.contains("телефон") || joined.contains("номер") || joined.contains("ip") { add(.redactContacts) }
                if !plan.contains(.redactFaces) && !plan.contains(.redactPasswords) && !plan.contains(.redactContacts) && !plan.contains(.redactNames) { add(.redactAll) }
            }
        }

        if joined.contains("повтор") || joined.contains("деталь") || joined.contains("ещё раз") || joined.contains("deep") || joined.contains("again") { add(.deepScan) }
        if joined.contains("красив") || joined.contains("градиент") || joined.contains("оформ") || joined.contains("beautify") { add(.beautify) }
        if joined.contains("скопир") || joined.contains("ocr") { add(.ocrCopy) }
        if joined.contains("перевод") || joined.contains("перевед") || joined.contains("объясн") || joined.contains("разбер") || joined.contains("ошибк") || joined.contains("translate") || joined.contains("explain") { add(.aiExplain) }

        return plan
    }
}
