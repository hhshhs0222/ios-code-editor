import SwiftUI

/// Dark palette shared by editor, gutter and terminal.
enum Theme {
    static let background = Color(red: 0.067, green: 0.075, blue: 0.094)
    static let panel = Color(red: 0.094, green: 0.106, blue: 0.129)
    static let panelAlt = Color(red: 0.118, green: 0.133, blue: 0.161)
    static let stroke = Color(red: 0.184, green: 0.204, blue: 0.243)
    static let text = Color(red: 0.839, green: 0.863, blue: 0.902)
    static let dim = Color(red: 0.478, green: 0.514, blue: 0.573)
    static let accent = Color(red: 0.353, green: 0.835, blue: 0.596)
    static let warn = Color(red: 0.965, green: 0.686, blue: 0.322)
    static let error = Color(red: 0.945, green: 0.435, blue: 0.435)

    static let uiBackground = UIColor(red: 0.067, green: 0.075, blue: 0.094, alpha: 1)
    static let uiPanel = UIColor(red: 0.094, green: 0.106, blue: 0.129, alpha: 1)
    static let uiText = UIColor(red: 0.839, green: 0.863, blue: 0.902, alpha: 1)
    static let uiDim = UIColor(red: 0.478, green: 0.514, blue: 0.573, alpha: 1)
    static let uiAccent = UIColor(red: 0.353, green: 0.835, blue: 0.596, alpha: 1)
    static let uiKeyword = UIColor(red: 0.796, green: 0.635, blue: 0.960, alpha: 1)
    static let uiString = UIColor(red: 0.945, green: 0.749, blue: 0.475, alpha: 1)
    static let uiComment = UIColor(red: 0.404, green: 0.455, blue: 0.514, alpha: 1)
    static let uiNumber = UIColor(red: 0.482, green: 0.792, blue: 0.945, alpha: 1)
    static let uiCursor = UIColor(red: 0.353, green: 0.835, blue: 0.596, alpha: 1)

    static func codeFont(_ size: CGFloat) -> UIFont {
        UIFont.monospacedSystemFont(ofSize: size, weight: .regular)
    }
}
