//
//  SidebarRows.swift
//  todo block
//
//  Created by Codex on 2026/2/16.
//

import SwiftUI

struct SidebarRow: View {
    let symbol: String
    let title: String
    let isSelected: Bool
    var count: Int?

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: symbol)
                .font(.title3)
                .frame(width: 20)
                .foregroundStyle(isSelected ? TodoDesignTokens.tint : TodoDesignTokens.secondaryText)
                .accessibilityHidden(true)
            Text(title)
                .font(.body.weight(isSelected ? .semibold : .regular))
            Spacer(minLength: 0)
            if let count {
                Text(count, format: .number)
                    .font(.callout.monospacedDigit())
                    .accessibilityLabel("未完成 \(count) 项")
            }
        }
        .foregroundStyle(isSelected ? TodoDesignTokens.tint : TodoDesignTokens.text)
        .padding(.horizontal, 8)
        .frame(maxWidth: .infinity, minHeight: 36, alignment: .leading)
        .contentShape(.rect)
        .background {
            if isSelected {
                RoundedRectangle(cornerRadius: 7)
                    .fill(TodoDesignTokens.selectionTint)
                    .padding(.horizontal, -6)
                    .padding(.vertical, -4)
            }
        }
    }
}

struct SidebarTitle: View {
    let selection: SidebarDestination

    var body: some View {
        Group {
            switch selection {
            case .longTerm:
                Text("长期待办")
            case let .month(year, month):
                Text(verbatim: "\(year) 年 \(month) 月")
            }
        }
        .font(.title3.weight(.semibold))
        .foregroundStyle(TodoDesignTokens.text)
        .frame(minWidth: 100, alignment: .leading)
        .padding(.leading, 20)
    }
}

struct SidebarMonthSwitcher: View {
    let month: SidebarDestination
    let index: SidebarMonths
    let isExpanded: Bool
    @Binding var pickerYear: Int?
    let toggle: () -> Void
    let select: (SidebarDestination) -> Void

    var body: some View {
        if case let .month(year, number) = month {
            let yearToShow = pickerYear ?? year
            VStack(spacing: 16) {
                Rectangle().fill(Color(nsColor: TodoDesignTokens.rule)).frame(height: 1)
                HStack(spacing: 6) {
                    Button(action: toggle) {
                        HStack(spacing: 5) {
                            if isExpanded {
                                Text(verbatim: "\(yearToShow) 年").fixedSize()
                            } else {
                                ViewThatFits(in: .horizontal) {
                                    Text(verbatim: "\(year) 年 \(number) 月").fixedSize()
                                    Text(verbatim: "\(year).\(number)").fixedSize()
                                    Text(verbatim: "\(number) 月").fixedSize()
                                }
                            }
                            Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                                .font(.caption2.bold())
                        }
                        .font(.callout.weight(.semibold))
                        .padding(.horizontal, 7)
                        .frame(height: 28)
                        .background(TodoDesignTokens.selectionTint, in: .rect(cornerRadius: 7))
                        .contentShape(.rect)
                    }
                    .accessibilityLabel(Text(verbatim: isExpanded ? "\(yearToShow) 年" : "\(year) 年 \(number) 月"))
                    .help(isExpanded ? "收起月份列表" : "选择月份")
                    Spacer(minLength: 0)
                    if isExpanded {
                        let position = index.years.firstIndex(of: yearToShow)
                        SidebarMonthStep(
                            title: "上一年", symbol: "chevron.left",
                            destination: position.flatMap { index.years.dropFirst($0 + 1).first }
                        ) { pickerYear = $0 }
                        SidebarMonthStep(
                            title: "下一年", symbol: "chevron.right",
                            destination: position.flatMap { index.years.prefix($0).last }
                        ) { pickerYear = $0 }
                    } else {
                        let position = index.destinations.firstIndex(of: month)
                        SidebarMonthStep(
                            title: "上一个月份", symbol: "chevron.left",
                            destination: position.flatMap { index.destinations.dropFirst($0 + 1).first }, select: select
                        )
                        SidebarMonthStep(
                            title: "下一个月份", symbol: "chevron.right",
                            destination: position.flatMap { index.destinations.prefix($0).last }, select: select
                        )
                    }
                }
                .foregroundStyle(TodoDesignTokens.tint)
                .buttonStyle(.plain)
            }
            .padding(.top, 18)
        }
    }
}

private struct SidebarMonthStep<Destination>: View {
    let title: String
    let symbol: String
    let destination: Destination?
    let select: (Destination) -> Void

    var body: some View {
        Button {
            if let destination { select(destination) }
        } label: {
            Image(systemName: symbol)
                .font(.callout.weight(.medium))
                .frame(width: 26, height: 26)
                .background(TodoDesignTokens.windowBackground, in: .rect(cornerRadius: 7))
                .overlay {
                    RoundedRectangle(cornerRadius: 7).strokeBorder(TodoDesignTokens.tint.opacity(0.15))
                }
                .contentShape(.rect)
        }
        .disabled(destination == nil)
        .accessibilityLabel(title)
        .help(title)
    }
}
