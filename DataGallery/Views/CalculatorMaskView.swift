import SwiftUI

/// Giao diện mặt nạ giả dạng ứng dụng Máy tính iOS.
/// Bấm 365024991 -> × -> 36 -> = để mở khóa vào ứng dụng chính.
struct CalculatorMaskView: View {
    var onUnlock: () -> Void

    enum Operation: Equatable {
        case add, subtract, multiply, divide
    }

    @State private var displayText: String = "0"
    @State private var firstOperandText: String = ""
    @State private var firstValue: Double?
    @State private var currentOperation: Operation?
    @State private var isTypingNumber: Bool = false

    private enum CalcButton: Hashable {
        case clear
        case negate
        case percent
        case divide
        case multiply
        case subtract
        case add
        case equal
        case decimal
        case digit(Int)

        var title: String {
            switch self {
            case .clear: return "AC"
            case .negate: return "+/-"
            case .percent: return "%"
            case .divide: return "÷"
            case .multiply: return "×"
            case .subtract: return "−"
            case .add: return "+"
            case .equal: return "="
            case .decimal: return "."
            case .digit(let n): return "\(n)"
            }
        }

        var backgroundColor: Color {
            switch self {
            case .clear, .negate, .percent:
                return Color(red: 0.65, green: 0.65, blue: 0.65)
            case .divide, .multiply, .subtract, .add, .equal:
                return Color(red: 1.0, green: 0.62, blue: 0.04)
            default:
                return Color(red: 0.2, green: 0.2, blue: 0.2)
            }
        }

        var foregroundColor: Color {
            switch self {
            case .clear, .negate, .percent:
                return .black
            default:
                return .white
            }
        }
    }

    private let rows: [[CalcButton]] = [
        [.clear, .negate, .percent, .divide],
        [.digit(7), .digit(8), .digit(9), .multiply],
        [.digit(4), .digit(5), .digit(6), .subtract],
        [.digit(1), .digit(2), .digit(3), .add],
        [.digit(0), .decimal, .equal]
    ]

    var body: some View {
        GeometryReader { geo in
            let spacing: CGFloat = 12
            let horizontalPadding: CGFloat = 16
            let buttonSize = (geo.size.width - horizontalPadding * 2 - spacing * 3) / 4

            ZStack {
                Color.black.ignoresSafeArea()

                VStack(spacing: spacing) {
                    Spacer()

                    // Màn hình hiển thị số
                    HStack {
                        Spacer()
                        Text(displayText)
                            .font(.system(size: min(88, geo.size.width * 0.21), weight: .light))
                            .foregroundColor(.white)
                            .lineLimit(1)
                            .minimumScaleFactor(0.35)
                            .padding(.horizontal, 8)
                    }
                    .padding(.bottom, 8)

                    // Các hàng nút bấm
                    ForEach(rows, id: \.self) { row in
                        HStack(spacing: spacing) {
                            ForEach(row, id: \.self) { button in
                                let isZero = (button == .digit(0))
                                let isActiveOp = isOperationHighlighted(button)
                                let title = (button == .clear && (isTypingNumber || firstValue != nil)) ? "C" : button.title

                                Button {
                                    handleTap(button)
                                } label: {
                                    Text(title)
                                        .font(.system(size: buttonSize * 0.4, weight: .medium))
                                        .foregroundColor(isActiveOp ? button.backgroundColor : button.foregroundColor)
                                        .frame(
                                            width: isZero ? (buttonSize * 2 + spacing) : buttonSize,
                                            height: buttonSize,
                                            alignment: isZero ? .leading : .center
                                        )
                                        .padding(.leading, isZero ? buttonSize * 0.36 : 0)
                                        .background(isActiveOp ? Color.white : button.backgroundColor)
                                        .clipShape(Capsule())
                                }
                            }
                        }
                    }
                }
                .padding(.horizontal, horizontalPadding)
                .padding(.bottom, 20)
            }
        }
        .preferredColorScheme(.dark)
    }

    private func isOperationHighlighted(_ button: CalcButton) -> Bool {
        guard !isTypingNumber else { return false }
        switch (button, currentOperation) {
        case (.divide, .divide), (.multiply, .multiply), (.subtract, .subtract), (.add, .add):
            return true
        default:
            return false
        }
    }

    private func handleTap(_ button: CalcButton) {
        switch button {
        case .digit(let n):
            if isTypingNumber {
                if displayText == "0" {
                    displayText = "\(n)"
                } else if displayText.count < 14 {
                    displayText += "\(n)"
                }
            } else {
                displayText = "\(n)"
                isTypingNumber = true
            }

        case .decimal:
            if isTypingNumber {
                if !displayText.contains(".") {
                    displayText += "."
                }
            } else {
                displayText = "0."
                isTypingNumber = true
            }

        case .clear:
            displayText = "0"
            firstOperandText = ""
            firstValue = nil
            currentOperation = nil
            isTypingNumber = false

        case .negate:
            if let val = Double(displayText) {
                displayText = formatNumber(-val)
            }

        case .percent:
            if let val = Double(displayText) {
                displayText = formatNumber(val / 100.0)
                isTypingNumber = false
            }

        case .add:
            selectOperation(.add)
        case .subtract:
            selectOperation(.subtract)
        case .multiply:
            selectOperation(.multiply)
        case .divide:
            selectOperation(.divide)

        case .equal:
            // Kiểm tra mật khẩu bí mật: 365024991 × 36 =
            if currentOperation == .multiply,
               firstOperandText == "365024991",
               displayText == "36" {
                resetState()
                onUnlock()
                return
            }

            if let op = currentOperation, let lhs = firstValue, let rhs = Double(displayText) {
                let result = compute(lhs, op, rhs)
                displayText = formatNumber(result)
                firstValue = nil
                firstOperandText = ""
                currentOperation = nil
                isTypingNumber = false
            }
        }
    }

    private func selectOperation(_ op: Operation) {
        if let existingOp = currentOperation, let lhs = firstValue, isTypingNumber, let rhs = Double(displayText) {
            let result = compute(lhs, existingOp, rhs)
            displayText = formatNumber(result)
            firstValue = result
            firstOperandText = displayText
        } else {
            firstValue = Double(displayText)
            firstOperandText = displayText
        }
        currentOperation = op
        isTypingNumber = false
    }

    private func compute(_ lhs: Double, _ op: Operation, _ rhs: Double) -> Double {
        switch op {
        case .add: return lhs + rhs
        case .subtract: return lhs - rhs
        case .multiply: return lhs * rhs
        case .divide: return rhs == 0 ? 0 : lhs / rhs
        }
    }

    private func formatNumber(_ value: Double) -> String {
        if value.isNaN || value.isInfinite {
            return "Lỗi"
        }
        if value == floor(value) && abs(value) < 1e12 {
            return String(format: "%.0f", value)
        }
        let formatted = String(format: "%.8g", value)
        return formatted
    }

    private func resetState() {
        displayText = "0"
        firstOperandText = ""
        firstValue = nil
        currentOperation = nil
        isTypingNumber = false
    }
}
