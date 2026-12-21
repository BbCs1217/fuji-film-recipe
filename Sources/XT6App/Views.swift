import FujiPTP
import SwiftUI

typealias Choice = (key: String, label: String)

enum Labels {
    static let film: [Choice] = [
        ("provia", "PROVIA"), ("velvia", "Velvia"), ("astia", "ASTIA"), ("classic-chrome", "CLASSIC CHROME"),
        ("reala-ace", "REALA ACE"), ("forte-chrome", "FORTE CHROME"), ("pro-neg-hi", "PRO Neg. Hi"), ("pro-neg-std", "PRO Neg. Std"),
        ("classic-neg", "CLASSIC Neg."), ("nostalgic-neg", "NOSTALGIC Neg."), ("eterna", "ETERNA"),
        ("eterna-bleach-bypass", "ETERNA BLEACH BYPASS"), ("acros", "ACROS"), ("acros-ye", "ACROS + Ye"), ("acros-r", "ACROS + R"),
        ("acros-g", "ACROS + G"), ("monochrome", "흑백"), ("monochrome-ye", "흑백 + Ye"), ("monochrome-r", "흑백 + R"),
        ("monochrome-g", "흑백 + G"), ("sepia", "세피아"),
    ]
    static let effect: [Choice] = [("off", "끔"), ("weak", "약"), ("strong", "강")]
    static let grain: [Choice] = [("off", "끔"), ("weak-small", "약 · 작게"), ("weak-large", "약 · 크게"), ("strong-small", "강 · 작게"), ("strong-large", "강 · 크게")]
    static let whiteBalance: [Choice] = [
        ("white-priority", "자동 (백색 우선)"), ("auto", "자동"), ("ambience-priority", "자동 (분위기 우선)"), ("custom-1", "사용자 1"),
        ("custom-2", "사용자 2"), ("custom-3", "사용자 3"), ("kelvin", "색온도"), ("daylight", "맑은 날"), ("shade", "그늘"),
        ("fluorescent-1", "형광등 1"), ("fluorescent-2", "형광등 2"), ("fluorescent-3", "형광등 3"), ("incandescent", "백열등"), ("underwater", "수중"),
    ]
    /// 목록에서 시뮬레이션을 빨리 구분하기 위한 점 색.
    static func tint(_ film: String) -> Color {
        let hex: UInt32 = switch film {
        case "provia": 0x4A84C4
        case "velvia": 0xC94A5A
        case "astia": 0xDB9AAC
        case "classic-chrome": 0x7E95A0
        case "reala-ace": 0x4C9C80
        case "forte-chrome": 0xDE6B45
        case "pro-neg-hi", "pro-neg-std": 0xC2A17C
        case "classic-neg": 0x3E8E99
        case "nostalgic-neg": 0xD6A548
        case "eterna", "eterna-bleach-bypass": 0x7D8F7C
        case "sepia": 0x94745A
        default: 0x8E8E93
        }
        return Color(red: Double(hex >> 16) / 255, green: Double(hex >> 8 & 0xFF) / 255, blue: Double(hex & 0xFF) / 255)
    }
    static func film(_ key: String) -> String { film.first { $0.key == key }?.label ?? (key.isEmpty ? "알 수 없음" : key) }
    static func key(of slot: SlotSnapshot) -> String { Codes.filmSimulation.first { $0.value == slot.value(0xD192) }?.key ?? "" }
}

struct ContentView: View {
    @ObservedObject var model: Model

    var body: some View {
        HStack(spacing: 0) {
            RecipeList(model: model).frame(width: 232).background(Color(nsColor: .windowBackgroundColor))
            Divider().ignoresSafeArea()
            Group {
                if let recipe = model.selected {
                    Editor(recipe: Binding(get: { model.selected ?? recipe }, set: { model.selected = $0 }), problem: model.problem)
                } else {
                    Text("레시피를 고르거나 새로 만드세요").foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            Divider().ignoresSafeArea()
            SlotList(model: model).frame(width: 288).background(Color(nsColor: .windowBackgroundColor))
        }
        .frame(minWidth: 1000, minHeight: 600)
        .background(Color(nsColor: .textBackgroundColor))
    }
}

/// 이름과 시뮬레이션 두 줄. 레시피 목록과 슬롯이 함께 쓴다.
struct FilmLabel: View {
    let name: String
    let film: String

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(name.isEmpty ? "이름 없음" : name).foregroundStyle(name.isEmpty ? .secondary : .primary)
            HStack(spacing: 5) {
                Circle().fill(Labels.tint(film)).frame(width: 7, height: 7)
                Text(Labels.film(film)).font(.caption).foregroundStyle(.secondary)
            }
        }
        .lineLimit(1)
    }
}

struct RecipeList: View {
    @ObservedObject var model: Model

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("레시피").font(.headline)
                Spacer()
                Button { model.deleteSelected() } label: { Image(systemName: "trash") }
                    .buttonStyle(.borderless).disabled(model.selected == nil)
                    .accessibilityLabel("레시피 삭제").help("고른 레시피 삭제")
                Menu {
                    Button("웹에서 가져오기…") { model.importFromWeb() }
                    Button("새로 만들기") { model.add(Recipe(name: "NEW RECIPE", filmSimulation: "provia")) }
                    Divider()
                    Button("레시피 폴더 열기") { NSWorkspace.shared.open(model.folder.appendingPathComponent("recipes")) }
                } label: { Image(systemName: "plus") }
                    .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                    .accessibilityLabel("레시피 추가").help("레시피 추가")
            }
            .frame(height: 28).padding(.horizontal, 16).padding(.vertical, 8)
            List(selection: $model.selection) {
                ForEach(model.files) { file in
                    HStack {
                        FilmLabel(name: file.recipe.name, film: file.recipe.filmSimulation)
                        Spacer(minLength: 4)
                        Text(model.slotsHolding(file.recipe).map { "C\($0)" }.joined(separator: " "))
                            .font(.caption.weight(.medium)).foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 4)
                    .listRowSeparator(.hidden)
                    .tag(file.id)
                    .contextMenu {
                        Button("삭제…") {
                            model.selection = file.id
                            model.deleteSelected()
                        }
                    }
                }
            }
            .listStyle(.inset)
            .scrollContentBackground(.hidden)
            .onDeleteCommand { model.deleteSelected() }
        }
    }
}

struct SlotList: View {
    @ObservedObject var model: Model

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("카메라").font(.headline)
                Spacer()
                Button("읽기") { model.readCamera() }.disabled(model.busy).help("카메라의 C1~C7을 읽습니다")
            }
            .frame(height: 28).padding(.horizontal, 16).padding(.vertical, 8)
            if model.slots.isEmpty {
                Text("카메라의 CONNECTION MODE를 USB RAW CONV./BACKUP RESTORE로 바꾸고 USB로 연결한 뒤 읽기를 누르세요.")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true).padding(.horizontal, 16)
            } else {
                ScrollView {
                    VStack(spacing: 0) {
                        ForEach(model.slots, id: \.slot) { slot in
                            HStack(spacing: 10) {
                                Text("C\(slot.slot)").fontWeight(.semibold).monospacedDigit().foregroundStyle(.secondary).frame(width: 24, alignment: .leading)
                                FilmLabel(name: slot.name, film: Labels.key(of: slot))
                                Spacer(minLength: 4)
                                Button("쓰기") { model.write(to: slot.slot) }
                                    .disabled(model.selected == nil || model.problem != nil)
                                    .help("고른 레시피를 C\(slot.slot)에 씁니다")
                                Menu {
                                    Button("레시피로 저장") { model.importSlot(slot) }
                                    Button("초기화…") { model.reset(slot: slot.slot) }
                                } label: { Image(systemName: "ellipsis") }
                                    .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                                    .accessibilityLabel("C\(slot.slot) 추가 작업")
                            }
                            .padding(.horizontal, 16).padding(.vertical, 9)
                        }
                    }
                }
                .disabled(model.busy)
            }
            Spacer(minLength: 0)
            status.padding(16)
        }
    }

    private var status: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                if model.busy { ProgressView().controlSize(.mini) }
                Text(model.status).font(.callout).foregroundStyle(model.isError ? Color.red : Color.secondary)
                    .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            }
            if let undo = model.undo {
                Button("C\(undo.slot) 되돌리기") { model.undoLastWrite() }.disabled(model.busy).help("마지막 쓰기 전으로 되돌립니다")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct Editor: View {
    @Binding var recipe: Recipe
    let problem: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                header
                VStack(spacing: 8) {
                    row("화이트밸런스") {
                        HStack {
                            menu(Labels.whiteBalance, whiteBalance)
                            if let kelvin {
                                Stepper("\(String(kelvin))K", value: Binding(get: { kelvin }, set: { recipe.whiteBalance = "\($0)K" }), in: 2500...10000, step: 50)
                                    .monospacedDigit()
                            }
                        }
                    }
                    level("시프트 R", $recipe.whiteBalanceShift.red, -9...9)
                    level("시프트 B", $recipe.whiteBalanceShift.blue, -9...9)
                    if !recipe.isMonochrome {
                        level("컬러", $recipe.color, -4...4)
                    } else if recipe.filmSimulation != "sepia" {
                        level("따뜻함", mono(\.warmCool), -18...18)
                        level("마젠타", mono(\.magentaGreen), -18...18)
                    }
                    row("컬러 크롬") { segments(Labels.effect, $recipe.colorChrome) }
                    row("컬러 크롬 블루") { segments(Labels.effect, $recipe.colorChromeFXBlue) }
                }
                VStack(spacing: 8) {
                    row("다이내믹 레인지") {
                        Picker("다이내믹 레인지", selection: $recipe.dynamicRange) {
                            ForEach([0, 100, 200, 400], id: \.self) { Text($0 == 0 ? "자동" : String($0)).tag($0) }
                        }
                        .labelsHidden().pickerStyle(.segmented).tint(.gray)
                    }
                    slider("하이라이트", $recipe.highlight, -2...4, step: 0.5)
                    slider("섀도", $recipe.shadow, -2...4, step: 0.5)
                }
                VStack(spacing: 8) {
                    row("그레인") { menu(Labels.grain, $recipe.grain) }
                    level("샤프니스", $recipe.sharpness, -4...4)
                    level("노이즈 감소", $recipe.highISONR, -4...4)
                    VStack(spacing: 0) {
                        level("선명도", $recipe.clarity, -5...5)
                        if recipe.clarity != 0 {
                            row("", height: 14) { Text("드라이브 다이얼이 S일 때만 적용됩니다").font(.caption).foregroundStyle(.secondary) }
                        }
                    }
                    row("피부 보정") { segments(Labels.effect, $recipe.smoothSkin) }
                }
            }
            .frame(maxWidth: 480)
            .padding(.horizontal, 32).padding(.top, 8).padding(.bottom, 32)
            .frame(maxWidth: .infinity)
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 8) {
            TextField("이름", text: $recipe.name).textFieldStyle(.plain).font(.title.weight(.semibold)).frame(height: 28)
            HStack(spacing: 12) {
                menu(Labels.film, film)
                Spacer()
                if let source = recipe.source.flatMap(URL.init(string:)) {
                    Link(recipe.author.map { "\($0)의 레시피" } ?? "원본 보기", destination: source).font(.callout).lineLimit(1)
                }
            }
            if let problem { Text(problem).font(.callout).foregroundStyle(.red) }
            if let notes = recipe.notes {
                Text(notes).font(.callout).foregroundStyle(.secondary).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    /// 흑백과 컬러를 오갈 때 카메라가 거부하는 항목을 비운다.
    private var film: Binding<String> {
        Binding(get: { recipe.filmSimulation }, set: { new in
            var r = recipe
            r.filmSimulation = new
            if r.isMonochrome { r.color = 0 }
            if !r.isMonochrome || new == "sepia" { r.monochromaticColor = nil }
            recipe = r
        })
    }

    private var kelvin: Int? { recipe.whiteBalance.hasSuffix("K") ? Int(recipe.whiteBalance.dropLast()) : nil }

    private var whiteBalance: Binding<String> {
        Binding(get: { kelvin == nil ? recipe.whiteBalance : "kelvin" }, set: { recipe.whiteBalance = $0 == "kelvin" ? "5600K" : $0 })
    }

    private func mono(_ path: WritableKeyPath<Recipe.Mono, Int>) -> Binding<Int> {
        let zero = Recipe.Mono(warmCool: 0, magentaGreen: 0)
        return Binding(get: { (recipe.monochromaticColor ?? zero)[keyPath: path] }, set: { value in
            var m = recipe.monochromaticColor ?? zero
            m[keyPath: path] = value
            recipe.monochromaticColor = m == zero ? nil : m
        })
    }

    // MARK: 행

    private func row(_ title: String, height: CGFloat = 24, @ViewBuilder _ control: () -> some View) -> some View {
        HStack(spacing: 12) {
            Text(title).foregroundStyle(.secondary).frame(width: 104, alignment: .leading)
            control().frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(minHeight: height)
    }

    private func menu(_ options: [Choice], _ value: Binding<String>) -> some View {
        Picker("", selection: value) { ForEach(options, id: \.key) { Text($0.label).tag($0.key) } }.labelsHidden().fixedSize()
    }

    private func segments(_ options: [Choice], _ value: Binding<String>) -> some View {
        Picker("", selection: value) { ForEach(options, id: \.key) { Text($0.label).tag($0.key) } }.labelsHidden().pickerStyle(.segmented).tint(.gray)
    }

    private func level(_ title: String, _ value: Binding<Int>, _ range: ClosedRange<Int>) -> some View {
        slider(title, Binding(get: { Double(value.wrappedValue) }, set: { value.wrappedValue = Int($0.rounded()) }),
               Double(range.lowerBound)...Double(range.upperBound), step: 1)
    }

    /// 0에서 양쪽으로 채워지는 슬라이더. 눈금 표시 없이 step 단위로만 움직인다.
    private func slider(_ title: String, _ value: Binding<Double>, _ range: ClosedRange<Double>, step: Double) -> some View {
        let snapped = Binding(get: { value.wrappedValue }, set: { value.wrappedValue = ($0 / step).rounded() * step })
        let v = value.wrappedValue
        let text = v == 0 ? "0" : v == v.rounded() ? String(format: "%+.0f", v) : String(format: "%+.1f", v)
        return row(title) {
            HStack(spacing: 12) {
                Slider(value: snapped, in: range, neutralValue: 0) { Text(title) }.labelsHidden().controlSize(.small).tint(.gray)
                Text(text).monospacedDigit().frame(width: 34, alignment: .trailing)
            }
        }
    }
}
