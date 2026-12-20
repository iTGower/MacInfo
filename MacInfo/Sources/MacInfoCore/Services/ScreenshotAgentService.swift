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

        // RU / EN / DE / ES / ZH-Hans
        if ["обреж", "кроп", "crop", "окн", "zuschneid", "zuschnitt", "fenster", "recort", "ventana", "裁剪", "窗口"].contains(where: { joined.contains($0) }) {
            add(.autoCrop)
        }
        if ["фон", "background", "hintergrund", "fondo", "背景"].contains(where: { joined.contains($0) }) &&
           ["убер", "удал", "выреж", "remove", "entfern", "lösch", "quitar", "elimin", "移除", "删除", "去"].contains(where: { joined.contains($0) }) {
            add(.removeBg)
        }

        let hide = ["скр", "блюр", "разм", "замаз", "hide", "blur", "redact", "verberg", "schwärz", "weichzeichn", "ocult", "difumin", "desenfo", "隐藏", "模糊", "遮挡"].contains(where: { joined.contains($0) })
        if hide {
            if ["всё", "все", "личн", "all", "sensitive", "alles", "sensib", "todo", "privad", "全部", "所有", "隐私", "敏感"].contains(where: { joined.contains($0) }) {
                add(.redactAll)
            } else {
                if ["лиц", "аватар", "face", "gesicht", "rostro", "cara", "人脸", "头像", "脸"].contains(where: { joined.contains($0) }) { add(.redactFaces) }
                if ["им", "фамил", "контакт", "name", "kontakt", "nombre", "contacto", "姓名", "名字", "联系人"].contains(where: { joined.contains($0) }) { add(.redactNames) }
                if ["парол", "ключ", "токен", "password", "secret", "token", "passwort", "schlüssel", "contraseña", "clave", "密码", "密钥"].contains(where: { joined.contains($0) }) { add(.redactPasswords) }
                if ["почт", "email", "телефон", "номер", "ip", "telefon", "nummer", "correo", "teléfono", "número", "邮箱", "电话", "号码"].contains(where: { joined.contains($0) }) { add(.redactContacts) }
                if !plan.contains(.redactFaces) && !plan.contains(.redactPasswords) && !plan.contains(.redactContacts) && !plan.contains(.redactNames) { add(.redactAll) }
            }
        }

        if ["повтор", "деталь", "ещё раз", "deep", "again", "erneut", "detailliert", "volver", "detallad", "再次", "深度", "重新"].contains(where: { joined.contains($0) }) { add(.deepScan) }
        if ["красив", "градиент", "оформ", "beautify", "verschöner", "verlauf", "embellec", "degradad", "美化", "渐变"].contains(where: { joined.contains($0) }) { add(.beautify) }
        if ["скопир", "ocr", "copy", "kopier", "copiar", "复制", "识别"].contains(where: { joined.contains($0) }) { add(.ocrCopy) }
        if ["перевод", "перевед", "объясн", "разбер", "ошибк", "translate", "explain", "übersetz", "erklär", "fehler", "traduc", "explic", "error", "翻译", "解释", "错误"].contains(where: { joined.contains($0) }) { add(.aiExplain) }

        return plan
    }
}
