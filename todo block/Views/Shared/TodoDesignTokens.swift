//
//  TodoDesignTokens.swift
//  todo block
//

import AppKit
import SwiftUI

enum TodoDesignTokens {
    static let indentWidth: CGFloat = 24
    static let paper = adaptive(0xFFFFFF, 0x16202E)
    static let sidebar = adaptive(0xF0FAFF, 0x192B3D)
    static let selection = adaptive(0xCCEFFF, 0x1C4769)
    static let accent = adaptive(0x006EAC, 0x63D0FC, contrast: .labelColor)
    static let urgent = adaptive(0xCE4B23, 0xFF9773, contrast: .labelColor)
    static let ink = adaptive(0x152E40, 0xECF5FF, contrast: .labelColor)
    static let muted = adaptive(0x536C7D, 0xA7BBCF, contrast: .labelColor)
    static let outline = adaptive(0x6E879A, 0x839BB6, contrast: .labelColor)
    static let rule = adaptive(0xE0ECF3, 0x2B3D50, contrast: .separatorColor)
    static let windowBackground = Color(nsColor: paper)
    static let selectionTint = Color(nsColor: selection)
    static let tint = Color(nsColor: accent)
    static let text = Color(nsColor: ink)
    static let secondaryText = Color(nsColor: muted)

    private static func adaptive(_ light: Int, _ dark: Int, contrast: NSColor? = nil) -> NSColor {
        func color(_ rgb: Int) -> NSColor {
            NSColor(
                srgbRed: CGFloat(rgb >> 16) / 255,
                green: CGFloat(rgb >> 8 & 255) / 255,
                blue: CGFloat(rgb & 255) / 255,
                alpha: 1
            )
        }

        let day = color(light)
        let night = color(dark)
        return NSColor(name: nil) { appearance in
            let name = appearance.bestMatch(from: [
                .accessibilityHighContrastAqua, .accessibilityHighContrastDarkAqua, .aqua, .darkAqua
            ])
            return resolve(name, day: day, night: night, contrast: contrast)
        }
    }

    static func resolve(_ name: NSAppearance.Name?, day: NSColor, night: NSColor, contrast: NSColor?) -> NSColor {
        switch name {
        case .accessibilityHighContrastAqua: contrast ?? day
        case .accessibilityHighContrastDarkAqua: contrast ?? night
        case .darkAqua: night
        default: day
        }
    }
}

extension ToolbarContent {
    @ToolbarContentBuilder
    func withoutToolbarGlass() -> some ToolbarContent {
        if #available(macOS 26.0, *) {
            sharedBackgroundVisibility(.hidden)
        } else {
            self
        }
    }
}
