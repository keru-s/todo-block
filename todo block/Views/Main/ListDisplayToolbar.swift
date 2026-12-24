import AppKit
import SwiftUI

enum TodoAppearance: String {
    case system, light, dark

    static let preferenceKey = "todoAppearance"
    static let completedKey = "showsCompletedInMainWindow"
    static let defaultShowsCompleted = true

    var appearance: NSAppearance? {
        switch self {
        case .system: nil
        case .light: NSAppearance(named: .aqua)
        case .dark: NSAppearance(named: .darkAqua)
        }
    }
}

struct ListDisplayToolbar<Trailing: View>: ToolbarContent {
    let showsCompleted: Bool
    let toggleCompleted: () -> Void
    @ViewBuilder let trailing: Trailing

    var body: some ToolbarContent {
        if #available(macOS 26.0, *) {
            ToolbarSpacer(.flexible, placement: .primaryAction)
        }
        ToolbarItem(placement: .primaryAction) {
            HStack(spacing: 10) {
                ListDisplayButtons(showsCompleted: showsCompleted, toggleCompleted: toggleCompleted)
                trailing
            }
            .padding(.trailing, 12)
            .accessibilityElement(children: .contain)
        }
        .withoutToolbarGlass()
    }
}

private struct ListDisplayButtons: View {
    let showsCompleted: Bool
    let toggleCompleted: () -> Void
    @Environment(\.colorScheme) private var colorScheme
    @AppStorage(TodoAppearance.preferenceKey) private var appearance = TodoAppearance.system

    var body: some View {
        let isDark = colorScheme == .dark
        let appearanceTitle = isDark ? "切换到浅色模式" : "切换到深色模式"
        let filterTitle = showsCompleted ? "隐藏已完成待办" : "显示已完成待办"
        Button {
            appearance = isDark ? .light : .dark
        } label: {
            Label(appearanceTitle, systemImage: isDark ? "sun.max" : "moon")
                .frame(width: 28, height: 28)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .labelStyle(.iconOnly)
        .font(.title3)
        .foregroundStyle(TodoDesignTokens.secondaryText)
        .accessibilityLabel(appearanceTitle)
        .accessibilityIdentifier("toggle-appearance")
        .help("\(appearanceTitle)，可在「显示」菜单中恢复跟随系统")

        Button(action: toggleCompleted) {
            Label(filterTitle, systemImage: showsCompleted ? "checklist" : "checklist.unchecked")
                .frame(width: 28, height: 28)
                .background(showsCompleted ? .clear : TodoDesignTokens.selectionTint, in: .rect(cornerRadius: 7))
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .labelStyle(.iconOnly)
        .font(.title3)
        .foregroundStyle(showsCompleted ? TodoDesignTokens.secondaryText : TodoDesignTokens.tint)
        .accessibilityLabel(filterTitle)
        .accessibilityIdentifier("toggle-completed")
        .accessibilityValue(showsCompleted ? "全部待办" : "已隐藏完成项")
        .help(filterTitle)
    }
}
