package com.huytranst.datagallery.ui.screens

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlin.math.abs
import kotlin.math.round

private enum class CalcOp { ADD, SUB, MUL, DIV }

private sealed class CalcBtn(val title: String, val bg: Color, val fg: Color) {
    data object Clear : CalcBtn("AC", Color(0xFFA5A5A5), Color.Black)
    data object Negate : CalcBtn("+/-", Color(0xFFA5A5A5), Color.Black)
    data object Percent : CalcBtn("%", Color(0xFFA5A5A5), Color.Black)
    data object Divide : CalcBtn("÷", Color(0xFFFF9F0A), Color.White)
    data object Multiply : CalcBtn("×", Color(0xFFFF9F0A), Color.White)
    data object Subtract : CalcBtn("−", Color(0xFFFF9F0A), Color.White)
    data object Add : CalcBtn("+", Color(0xFFFF9F0A), Color.White)
    data object Equal : CalcBtn("=", Color(0xFFFF9F0A), Color.White)
    data object Decimal : CalcBtn(".", Color(0xFF333333), Color.White)
    data class Digit(val n: Int) : CalcBtn("$n", Color(0xFF333333), Color.White)
}

/**
 * Mặt nạ Máy tính giống hệt iOS:
 * - Mặc định cứng: 365024991 -> × -> 36 -> = để mở khóa vào ứng dụng chính.
 * - Hoặc kết quả phép tính (+, -, ×, ÷, %) trùng với Mã bảo vệ trong Cài đặt.
 */
@Composable
fun CalculatorMaskScreen(
    customPasscodeResult: String,
    onUnlock: () -> Unit
) {
    var displayText by remember { mutableStateOf("0") }
    var firstOperandText by remember { mutableStateOf("") }
    var firstValue by remember { mutableStateOf<Double?>(null) }
    var currentOp by remember { mutableStateOf<CalcOp?>(null) }
    var isTypingNumber by remember { mutableStateOf(false) }

    val rows = remember {
        listOf(
            listOf(CalcBtn.Clear, CalcBtn.Negate, CalcBtn.Percent, CalcBtn.Divide),
            listOf(CalcBtn.Digit(7), CalcBtn.Digit(8), CalcBtn.Digit(9), CalcBtn.Multiply),
            listOf(CalcBtn.Digit(4), CalcBtn.Digit(5), CalcBtn.Digit(6), CalcBtn.Subtract),
            listOf(CalcBtn.Digit(1), CalcBtn.Digit(2), CalcBtn.Digit(3), CalcBtn.Add),
            listOf(CalcBtn.Digit(0), CalcBtn.Decimal, CalcBtn.Equal)
        )
    }

    fun formatNumber(value: Double): String {
        if (value.isNaN() || value.isInfinite()) return "Lỗi"
        val rounded = round(value)
        return if (abs(value - rounded) < 1e-9 && abs(value) < 1e15) {
            rounded.toLong().toString()
        } else {
            val formatted = "%.8f".format(value).trimEnd('0').trimEnd('.')
            if (formatted == "-0") "0" else formatted
        }
    }

    fun resetState() {
        displayText = "0"
        firstOperandText = ""
        firstValue = null
        currentOp = null
        isTypingNumber = false
    }

    fun checkCustomPasscode(resultText: String): Boolean {
        val target = customPasscodeResult.trim()
        if (target.isEmpty()) return false
        if (resultText == target) return true
        val rVal = resultText.toDoubleOrNull()
        val tVal = target.toDoubleOrNull()
        if (rVal != null && tVal != null && abs(rVal - tVal) < 1e-9) return true
        return false
    }

    fun handleTap(btn: CalcBtn) {
        when (btn) {
            is CalcBtn.Digit -> {
                if (isTypingNumber) {
                    if (displayText == "0") {
                        displayText = "${btn.n}"
                    } else if (displayText.length < 14) {
                        displayText += "${btn.n}"
                    }
                } else {
                    displayText = "${btn.n}"
                    isTypingNumber = true
                }
            }
            CalcBtn.Decimal -> {
                if (isTypingNumber) {
                    if (!displayText.contains(".")) displayText += "."
                } else {
                    displayText = "0."
                    isTypingNumber = true
                }
            }
            CalcBtn.Clear -> resetState()
            CalcBtn.Negate -> {
                displayText.toDoubleOrNull()?.let { displayText = formatNumber(-it) }
            }
            CalcBtn.Percent -> {
                displayText.toDoubleOrNull()?.let {
                    val res = formatNumber(it / 100.0)
                    displayText = res
                    isTypingNumber = false
                    if (checkCustomPasscode(res)) {
                        resetState()
                        onUnlock()
                    }
                }
            }
            CalcBtn.Add, CalcBtn.Subtract, CalcBtn.Multiply, CalcBtn.Divide -> {
                val op = when (btn) {
                    CalcBtn.Add -> CalcOp.ADD
                    CalcBtn.Subtract -> CalcOp.SUB
                    CalcBtn.Multiply -> CalcOp.MUL
                    else -> CalcOp.DIV
                }
                if (firstValue != null && currentOp != null && isTypingNumber) {
                    val a = firstValue!!
                    val b = displayText.toDoubleOrNull() ?: 0.0
                    val res = when (currentOp!!) {
                        CalcOp.ADD -> a + b
                        CalcOp.SUB -> a - b
                        CalcOp.MUL -> a * b
                        CalcOp.DIV -> if (b == 0.0) Double.NaN else a / b
                    }
                    displayText = formatNumber(res)
                    firstValue = res
                    firstOperandText = displayText
                } else {
                    firstValue = displayText.toDoubleOrNull() ?: 0.0
                    firstOperandText = displayText
                }
                currentOp = op
                isTypingNumber = false
            }
            CalcBtn.Equal -> {
                if (currentOp == CalcOp.MUL &&
                    firstOperandText == "365024991" &&
                    displayText == "36"
                ) {
                    resetState()
                    onUnlock()
                    return
                }
                if (firstValue != null && currentOp != null) {
                    val a = firstValue!!
                    val b = displayText.toDoubleOrNull() ?: 0.0
                    val res = when (currentOp!!) {
                        CalcOp.ADD -> a + b
                        CalcOp.SUB -> a - b
                        CalcOp.MUL -> a * b
                        CalcOp.DIV -> if (b == 0.0) Double.NaN else a / b
                    }
                    val resText = formatNumber(res)
                    displayText = resText
                    firstValue = null
                    firstOperandText = ""
                    currentOp = null
                    isTypingNumber = false
                    if (checkCustomPasscode(resText)) {
                        resetState()
                        onUnlock()
                    }
                } else if (checkCustomPasscode(displayText)) {
                    resetState()
                    onUnlock()
                }
            }
        }
    }

    BoxWithConstraints(
        modifier = Modifier
            .fillMaxSize()
            .background(Color.Black)
            .navigationBarsPadding()
            .padding(horizontal = 16.dp, vertical = 20.dp)
    ) {
        val spacing = 12.dp
        val buttonSize = ((maxWidth - spacing * 3) / 4).coerceAtLeast(54.dp)
        val totalGridWidth = buttonSize * 4 + spacing * 3

        Column(
            modifier = Modifier
                .fillMaxSize(),
            verticalArrangement = Arrangement.Bottom,
            horizontalAlignment = Alignment.CenterHorizontally
        ) {
            Box(
                modifier = Modifier
                    .width(totalGridWidth)
                    .padding(horizontal = 6.dp, vertical = 8.dp),
                contentAlignment = Alignment.CenterEnd
            ) {
                Text(
                    text = displayText,
                    color = Color.White,
                    fontSize = (if (displayText.length > 8) 48 else 72).sp,
                    fontWeight = FontWeight.Light,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                    textAlign = TextAlign.End
                )
            }

            Spacer(modifier = Modifier.height(8.dp))

            rows.forEach { row ->
                Row(
                    modifier = Modifier
                        .width(totalGridWidth)
                        .padding(vertical = spacing / 2),
                    horizontalArrangement = Arrangement.spacedBy(spacing)
                ) {
                    row.forEach { btn ->
                        val isZero = btn == CalcBtn.Digit(0)
                        val isHighlighted = !isTypingNumber && (
                            (btn == CalcBtn.Divide && currentOp == CalcOp.DIV) ||
                                (btn == CalcBtn.Multiply && currentOp == CalcOp.MUL) ||
                                (btn == CalcBtn.Subtract && currentOp == CalcOp.SUB) ||
                                (btn == CalcBtn.Add && currentOp == CalcOp.ADD)
                            )
                        val label = if (btn == CalcBtn.Clear && (isTypingNumber || firstValue != null)) "C" else btn.title
                        val bg = if (isHighlighted) Color.White else btn.bg
                        val fg = if (isHighlighted) btn.bg else btn.fg

                        Box(
                            modifier = Modifier
                                .width(if (isZero) buttonSize * 2 + spacing else buttonSize)
                                .height(buttonSize)
                                .clip(if (isZero) RoundedCornerShape(50) else CircleShape)
                                .background(bg)
                                .clickable { handleTap(btn) }
                                .padding(start = if (isZero) buttonSize * 0.34f else 0.dp),
                            contentAlignment = if (isZero) Alignment.CenterStart else Alignment.Center
                        ) {
                            Text(
                                text = label,
                                color = fg,
                                fontSize = (buttonSize.value * 0.38f).sp,
                                fontWeight = FontWeight.Medium
                            )
                        }
                    }
                }
            }
        }
    }
}
