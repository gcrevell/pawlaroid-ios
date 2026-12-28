import Foundation

struct NumberMistake: Error, Equatable {
    let message: String
}

/// Sizes are kept in bytes, and shown and typed in GiB.
extension Setting {
    private static let largestSafeNumber = 9_007_199_254_740_991  // the server refuses anything past JavaScript's exact integers

    private var unitSize: Int { unit == "bytes" ? 1_073_741_824 : 1 }
    private var stepSize: Int { Swift.max(step ?? unitSize, 1) }
    private var lowest: Int { min ?? -Self.largestSafeNumber }
    private var highest: Int { max ?? Self.largestSafeNumber }

    var numberAbove: Int? {
        guard let number = value.number, number < highest else { return nil }
        return Swift.min(Swift.max(number - pastStep(number) + stepSize, lowest), highest)
    }

    var numberBelow: Int? {
        guard let number = value.number, number > lowest else { return nil }
        let past = pastStep(number)
        return Swift.min(Swift.max(number - (past == 0 ? stepSize : past), lowest), highest)
    }

    private func pastStep(_ number: Int) -> Int {
        let remainder = number % stepSize
        return remainder < 0 ? remainder + stepSize : remainder
    }

    func unitName(for number: Int) -> String? {
        guard let unit else { return nil }
        if unit == "bytes" { return "GiB" }
        return number == 1 && unit.hasSuffix("s") ? String(unit.dropLast()) : unit
    }

    func quantity(_ number: Int) -> String {
        inUnits(number).formatted() + (unitName(for: number).map { " \($0)" } ?? "")
    }

    private func inUnits(_ number: Int) -> Double { Double(number) / Double(unitSize) }

    var range: String? {
        switch (min, max) {
        case (let min?, let max?): "\(inUnits(min).formatted()) to \(quantity(max))"
        case (let min?, nil): "\(quantity(min)) or more"
        case (nil, let max?): "\(quantity(max)) or less"
        case (nil, nil): nil
        }
    }

    var typedValue: String {
        value.number.map { inUnits($0).formatted(.number.grouping(.never)) } ?? ""
    }

    func number(typed text: String) -> Result<Int, NumberMistake> {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        guard let typed = formatter.number(from: text.trimmingCharacters(in: .whitespaces))?.doubleValue, typed.isFinite else {
            return .failure(.init(message: "Enter a number."))
        }
        guard typed == typed.rounded() else { return .failure(.init(message: "Enter a whole number.")) }
        let number = typed * Double(unitSize)
        if max == nil, number > Double(highest) { return .failure(.init(message: "Enter a smaller number.")) }
        guard number >= Double(lowest), number <= Double(highest) else {
            return .failure(.init(message: range.map { "Enter \($0)." } ?? "Enter a larger number."))
        }
        return .success(Int(number))
    }
}
