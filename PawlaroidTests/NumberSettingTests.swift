import Testing
@testable import Pawlaroid

private let gibibyte = 1_073_741_824

private func days(_ value: Int) -> Setting {
    number(.fullSyncDays, min: 1, max: 90, step: nil, unit: "days", value)
}

private func size(_ gibibytes: Int) -> Setting {
    number(.maxFileSizeBytes, min: gibibyte, max: nil, step: 10 * gibibyte, unit: "bytes", gibibytes * gibibyte)
}

private func number(_ key: SettingKey, min: Int?, max: Int?, step: Int?, unit: String?, _ value: Int) -> Setting {
    Setting(
        key: key, type: .number, name: key.rawValue, description: nil, info: nil, disabledWhen: nil,
        min: min, max: max, step: step, unit: unit, options: nil, value: .number(value))
}

struct NumberSettingTests {
    @Test("Days step by one and stop at both limits", arguments: [(7, 6, 8), (1, nil, 2), (90, 89, nil), (120, 90, nil), (0, nil, 1)] as [(Int, Int?, Int?)])
    func stepsDays(from value: Int, below: Int?, above: Int?) {
        #expect(days(value).numberBelow == below)
        #expect(days(value).numberAbove == above)
    }

    @Test("A size lands on whole steps of 10 GiB, stops at 1 GiB and has no top", arguments: [
        (55, 50, 60), (50, 40, 60), (10, 1, 20), (1, nil, 10), (5000, 4990, 5010),
    ] as [(Int, Int?, Int)])
    func stepsSizes(from value: Int, below: Int?, above: Int) {
        #expect(size(value).numberBelow == below.map { $0 * gibibyte })
        #expect(size(value).numberAbove == above * gibibyte)
    }

    @Test("Each mistake says what to enter", arguments: [
        ("", "Enter a number."), ("abc", "Enter a number."), ("12abc", "Enter a number."), ("7.5", "Enter a whole number."),
        ("0", "Enter 1 to 90 days."), ("-5", "Enter 1 to 90 days."), ("91", "Enter 1 to 90 days."), ("99999999999999999999", "Enter 1 to 90 days."),
    ])
    func mistakes(text: String, message: String) {
        #expect(days(7).number(typed: text) == .failure(.init(message: message)))
    }

    @Test("A size has to be 1 GiB or more, and one too large to send is refused")
    func sizeMistakes() {
        #expect(size(50).number(typed: "0") == .failure(.init(message: "Enter 1 GiB or more.")))
        #expect(size(50).number(typed: "8388608") == .failure(.init(message: "Enter a smaller number.")))
        #expect(size(50).number(typed: "99999999999999999999") == .failure(.init(message: "Enter a smaller number.")))
    }

    @Test("A typed number is sent as it is, and a size in bytes")
    func typedNumbers() {
        for number in [1, 14, 90] { #expect(days(7).number(typed: "\(number)") == .success(number)) }
        #expect(days(7).number(typed: " 14 ") == .success(14))
        #expect(size(50).number(typed: "100") == .success(107_374_182_400))
    }

    @Test("The range, the value and the field's text are in the shown unit")
    func texts() {
        #expect(days(7).range == "1 to 90 days")
        #expect(size(50).range == "1 GiB or more")
        #expect(number(.fullSyncDays, min: nil, max: 9, step: nil, unit: nil, 3).range == "9 or less")
        #expect(days(1).shownValue == "1 day")
        #expect(days(2).shownValue == "2 days")
        #expect(size(1).shownValue == "1 GiB")
        #expect(size(2000).typedValue == "2000")
    }
}
