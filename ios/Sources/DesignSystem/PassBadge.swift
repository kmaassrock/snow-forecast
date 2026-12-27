import SwiftUI

extension PassID {
    var label: String { switch self { case .epic: "Epic"; case .ikon: "Ikon"; case .indy: "Indy" } }
}

struct PassBadge: View {
    let pass: PassID
    var body: some View {
        let (fill, ink): (Color, Color) = switch pass {
        case .epic: (SnowTheme.C.epic, .white)
        case .ikon: (SnowTheme.C.ikon, SnowTheme.C.onIkon)
        case .indy: (SnowTheme.C.indy, .white)
        }
        Text(pass.label).font(.caption2.weight(.bold)).foregroundStyle(ink).lineLimit(1).fixedSize()
            .padding(.horizontal, 6).padding(.vertical, 2)
            .background(fill, in: Capsule())
            .accessibilityLabel("\(pass.label) Pass")
    }
}
