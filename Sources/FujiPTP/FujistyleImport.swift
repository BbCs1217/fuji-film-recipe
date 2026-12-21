import Foundation

/// fujistyleapp.com의 공개 레시피 페이지 한 장을 레시피로 바꾼다. 페이지에 들어 있는 JSON의 영어 항목 이름을 쓰므로 언어와 무관하다.
public enum FujistyleImport {
    static let host = "www.fujistyleapp.com"

    public static func pageURL(_ text: String) throws -> URL {
        guard let url = URL(string: text.trimmingCharacters(in: .whitespacesAndNewlines)), url.scheme == "https",
              url.host == host || url.host == "fujistyleapp.com", url.path.contains("/fujifilm-recipes/"),
              url.lastPathComponent != "fujifilm-recipes" else {
            throw RecipeError("https://\(host)/…/fujifilm-recipes/… 형식의 레시피 주소가 필요합니다")
        }
        return url
    }

    /// `done`은 임의의 스레드에서 불린다.
    public static func fetch(_ url: URL, done: @escaping (Result<Recipe, Error>) -> Void) {
        URLSession.shared.dataTask(with: URLRequest(url: url, timeoutInterval: 20)) { data, response, error in
            done(Result {
                if let error { throw RecipeError("페이지를 받지 못했습니다: \(error.localizedDescription)") }
                guard let http = response as? HTTPURLResponse, http.statusCode == 200, let data else {
                    throw RecipeError("페이지를 받지 못했습니다 (HTTP \((response as? HTTPURLResponse)?.statusCode ?? 0))")
                }
                return try parse(html: String(decoding: data, as: UTF8.self), url: url)
            })
        }.resume()
    }

    public static func parse(html: String, url: URL) throws -> Recipe {
        guard let page = try embeddedRecipe(html), let title = page["title"] as? String,
              let groups = page["parameterGroups"] as? [[String: Any]] else {
            throw RecipeError("페이지에서 레시피를 찾지 못했습니다. 사이트 구조가 바뀌었을 수 있습니다")
        }
        var fields: [String: String] = [:]
        for item in groups.flatMap({ $0["items"] as? [[String: Any]] ?? [] }) {
            if let label = item["label"] as? String, let value = item["value"] as? String { fields[label] = value }
        }
        return try convert(title: title, author: (page["author"] as? [String: Any])?["userName"] as? String, fields: fields, url: url)
    }

    static func convert(title: String, author: String?, fields: [String: String], url: URL) throws -> Recipe {
        var rest = fields
        func take(_ label: String) -> String? { rest.removeValue(forKey: label) }
        func number(_ label: String) throws -> Double {
            guard let text = take(label) else { return 0 }
            guard let v = Double(text) else { throw RecipeError("\(label) 값 \"\(text)\"을(를) 모릅니다") }
            return v
        }
        func integer(_ label: String) throws -> Int {
            let v = try number(label)
            guard v == v.rounded() else { throw RecipeError("\(label) 값 \(v)은(는) 정수여야 합니다") }
            return Int(v)
        }
        func lookup(_ table: [String: String], _ label: String, _ fallback: String?) throws -> String {
            guard let text = take(label) else {
                guard let fallback else { throw RecipeError("페이지에 \(label) 항목이 없습니다") }
                return fallback
            }
            guard let v = table[normalize(text)] else { throw RecipeError("\(label) 값 \"\(text)\"을(를) 모릅니다") }
            return v
        }
        let effect = ["off": "off", "weak": "weak", "strong": "strong"]

        var r = Recipe(name: slotName(title), filmSimulation: try lookup(films, "Film Simulation", nil))
        var notes: [String] = []
        r.source = url.absoluteString
        r.author = author

        let roughness = try lookup(effect, "Grain Effect", "off")
        let size = take("Grain Size").map(normalize) ?? "none"
        if roughness != "off" {
            if !["small", "large"].contains(size) { notes.append("그레인 크기가 없어 작게로 정했습니다.") }
            r.grain = "\(roughness)-\(size == "large" ? "large" : "small")"
        }
        r.colorChrome = try lookup(effect, "Color Chrome Effect", "off")
        r.colorChromeFXBlue = try lookup(effect, "Color Chrome FX Blue", "off")

        if let wb = rest["White Balance"], wb.uppercased().hasSuffix("K"), let k = Int(wb.dropLast().trimmingCharacters(in: .whitespaces)) {
            rest["White Balance"] = nil
            r.whiteBalance = "\(k)K"
        } else {
            r.whiteBalance = try lookup(whiteBalances, "White Balance", "auto")
        }
        r.whiteBalanceShift = .init(red: try integer("WB Shift Red"), blue: try integer("WB Shift Blue"))
        if let dr = take("Dynamic Range") {
            guard let v = ["auto": 0, "dr100": 100, "dr200": 200, "dr400": 400][normalize(dr)] else { throw RecipeError("Dynamic Range 값 \"\(dr)\"을(를) 모릅니다") }
            r.dynamicRange = v
        }
        r.highlight = try number("Highlight")
        r.shadow = try number("Shadow")
        r.sharpness = try integer("Sharpness")
        r.highISONR = try integer("Noise Reduction")
        r.clarity = try integer("Clarity")
        let color = try integer("Color")
        if !r.isMonochrome { r.color = color } else if color != 0 { notes.append("흑백에서는 쓸 수 없는 Color \(color)을(를) 뺐습니다.") }

        // 슬롯에 저장되지 않는 값은 촬영할 때 직접 맞추도록 메모로 남긴다.
        if let iso = take("ISO") { notes.append("ISO \(iso)") }
        if let ev = take("Exp. Compensation"), Double(ev) != 0 { notes.append("노출 보정 \(ev)") }
        let camera = take("Camera")
        _ = take("Lens")
        if let camera, camera != "X-T6" { notes.append("원본 카메라 \(camera)") }
        for (label, value) in rest.sorted(by: { $0.key < $1.key }) { notes.append("가져오지 못한 항목: \(label) \(value)") }
        if !notes.isEmpty { r.notes = notes.joined(separator: "\n") }
        _ = try r.writes()
        return r
    }

    /// Next.js가 페이지에 나눠 담은 문자열 조각을 이어 붙이고, 그 안의 `"recipe":{…}` 객체를 꺼낸다.
    private static func embeddedRecipe(_ html: String) throws -> [String: Any]? {
        let pattern = try NSRegularExpression(pattern: #"self\.__next_f\.push\(\[1,("(?:[^"\\]|\\.)*")\]\)"#)
        let text = html as NSString
        let payload = pattern.matches(in: html, range: NSRange(location: 0, length: text.length)).compactMap {
            try? JSONSerialization.jsonObject(with: Data(text.substring(with: $0.range(at: 1)).utf8), options: .fragmentsAllowed) as? String
        }.joined()
        guard let start = payload.range(of: #""recipe":{"filmId""#) else { return nil }
        var depth = 0, inString = false, escaped = false
        let bytes = Array(payload[payload.index(start.lowerBound, offsetBy: 9)...].utf8)
        for (i, b) in bytes.enumerated() {
            if escaped { escaped = false; continue }
            if inString {
                if b == UInt8(ascii: "\\") { escaped = true } else if b == UInt8(ascii: "\"") { inString = false }
                continue
            }
            switch b {
            case UInt8(ascii: "\""): inString = true
            case UInt8(ascii: "{"), UInt8(ascii: "["): depth += 1
            case UInt8(ascii: "}"), UInt8(ascii: "]"):
                depth -= 1
                if depth == 0 { return try JSONSerialization.jsonObject(with: Data(bytes[...i])) as? [String: Any] }
            default: break
            }
        }
        return nil
    }

    private static func normalize(_ s: String) -> String { s.lowercased().filter { $0.isLetter || $0.isNumber } }

    /// 카메라 슬롯 이름은 영문 25자까지라 나머지 문자는 뺀다.
    static func slotName(_ title: String) -> String {
        let plain = title.applyingTransform(.init("Any-Latin; Latin-ASCII"), reverse: false) ?? title
        let ascii = plain.filter { $0 >= " " && $0 <= "~" }.split(separator: " ").joined(separator: " ")
        let name = String(ascii.prefix(25)).trimmingCharacters(in: .whitespaces)
        return name.isEmpty ? "FUJISTYLE" : name
    }

    private static let films: [String: String] = {
        var t = Dictionary(uniqueKeysWithValues: Codes.filmSimulation.keys.map { (normalize($0), $0) })
        t["proneghigh"] = "pro-neg-hi"
        t["pronegstandard"] = "pro-neg-std"
        t["bleachbypass"] = "eterna-bleach-bypass"
        return t
    }()
    private static let whiteBalances: [String: String] = {
        var t = Dictionary(uniqueKeysWithValues: Codes.whiteBalance.keys.map { (normalize($0), $0) })
        t["autowhitepriority"] = "white-priority"
        t["autoambiencepriority"] = "ambience-priority"
        return t
    }()
}

public extension Recipe {
    func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(self)
    }

    /// 기존 파일을 덮어쓰지 않고 새 파일로 저장한다.
    func saveNew(in folder: URL) throws -> URL {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let stem = name.lowercased().map { $0.isASCII && ($0.isLetter || $0.isNumber) ? String($0) : "-" }.joined()
            .split(separator: "-").joined(separator: "-")
        let base = stem.isEmpty ? "recipe" : stem
        var url = folder.appendingPathComponent("\(base).json"), n = 2
        while FileManager.default.fileExists(atPath: url.path) {
            url = folder.appendingPathComponent("\(base)-\(n).json")
            n += 1
        }
        try encoded().write(to: url, options: .withoutOverwriting)
        return url
    }
}
