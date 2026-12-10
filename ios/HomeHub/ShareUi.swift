import SwiftUI
import UIKit
import CoreImage.CIFilterBuiltins
import HomeHubCore

private let qrContext = CIContext()

/// The QR code for `link` (error correction M, as on Android), or nil when it does not fit into one code.
func qrImage(_ link: String) -> UIImage? {
    let filter = CIFilter.qrCodeGenerator()
    filter.message = Data(link.utf8)
    filter.correctionLevel = "M"
    guard let output = filter.outputImage else { return nil }
    let scaled = output.transformed(by: CGAffineTransform(scaleX: 12, y: 12))
    guard let cg = qrContext.createCGImage(scaled, from: scaled.extent) else { return nil }
    return UIImage(cgImage: cg)
}

/// Share dialog: the sender ticks what goes into the code; the QR code and "Copy link" follow the ticks. Dark on white
/// whatever the palette: scanners need that contrast.
struct ShareDialog: View {
    @EnvironmentObject private var vm: HomeModel
    @Environment(\.term) private var term
    let onDismiss: () -> Void
    @State private var household = true
    @State private var preferences = true
    /// Off every time the dialog opens; never remembered (docs/SHARING.md).
    @State private var passwords = false
    /// The link and its code for the ticked parts, made again only when a tick changes.
    @State private var link: String?
    @State private var qr: UIImage?

    private func update() {
        link = vm.shareLink(household: household, preferences: preferences, passwords: passwords)
        qr = link.flatMap(qrImage)
    }

    var body: some View {
        Dialog(title: "Share setup", onDismiss: onDismiss) {
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    CheckRow(label: "Devices, names, rooms, icons, order, TV", checked: $household)
                    CheckRow(label: "My preferences (menu, pages, look, remote, app shortcuts)", checked: $preferences)
                    if vm.bridgeLogin != nil {
                        CheckRow(label: "IR Bridge password", checked: $passwords)
                        if passwords { TText("Anyone who sees this code can read the password.", size: 13, color: term.warn) }
                    }
                    if link != nil {
                        if let image = qr {
                            Image(uiImage: image).interpolation(.none).resizable().aspectRatio(1, contentMode: .fit)
                                .padding(12).background(RoundedRectangle(cornerRadius: 8).fill(Color.white))
                                .accessibilityLabel("QR code with the ticked parts of this phone's setup")
                                .accessibilityIdentifier("qr")
                        } else {
                            TText("Too large for a QR code. Use \"Copy link\".")
                        }
                    } else {
                        TText("Tick at least one.", color: term.dim)
                    }
                    TText("Scan with the other phone's camera.", size: 13, color: term.dim)
                }
            }
            .frame(maxHeight: 520)
            .onAppear(perform: update)
            .onChange(of: household) { _ in update() }
            .onChange(of: preferences) { _ in update() }
            .onChange(of: passwords) { _ in update() }
        } buttons: {
            TButton(kind: .text, action: {
                if let link { UIPasteboard.general.string = link; vm.message = "Link copied" }
            }) { Text("Copy link") }
            .disabled(link == nil)
            TButton(kind: .text, action: onDismiss) { Text("Close") }
        }
    }
}

/// Asks before a received setup changes anything; shows only the parts the code carries.
struct ImportDialog: View {
    @Environment(\.term) private var term
    let setup: SharedSetup
    let localDeviceIds: Set<String>
    let onConfirm: (Bool) -> Void
    let onCancel: () -> Void
    @State private var takePreferences = true

    var body: some View {
        let shared = setup.household
        Dialog(title: "Import setup?", onDismiss: onCancel) {
            VStack(alignment: .leading, spacing: 8) {
                if let shared {
                    let outputs = shared.devices.reduce(0) { $0 + $1.channels }
                    let known = shared.devices.filter { localDeviceIds.contains($0.id) }.count
                    TText("\(shared.devices.count) devices, \(outputs) outputs (\(known) known, \(shared.devices.count - known) new).")
                    TText("Their names, rooms and order replace the ones here.", size: 13, color: term.dim)
                    if !shared.irBridge.isEmpty { TText("IR Bridge: \(shared.irBridge)", size: 13) }
                    if let tv = shared.tv { TText("TV for volume: \(tv.name)" + (tv.mac != nil ? ", with Wake-on-LAN" : ""), size: 13) }
                }
                if setup.secrets?.irBridge != nil { TText("IR Bridge password (stored in the Keychain).") }
                if setup.preferences != nil {
                    if shared != nil {
                        CheckRow(label: "Also take their preferences", checked: $takePreferences)
                    } else {
                        TText("Their preferences replace yours.")
                    }
                }
            }
        } buttons: {
            TButton(kind: .text, action: onCancel) { Text("Cancel") }
            TButton(kind: .text, action: { onConfirm(setup.preferences != nil && (takePreferences || shared == nil)) }) { Text("Import") }
                .accessibilityIdentifier("import")
        }
    }
}

private struct CheckRow: View {
    @Environment(\.term) private var term
    let label: String
    @Binding var checked: Bool

    var body: some View {
        Button { checked.toggle() } label: {
            HStack(spacing: 10) {
                ZStack {
                    term.buttonShape.strokeBorder(checked ? term.primary : term.border, lineWidth: 2).frame(width: 22, height: 22)
                    if checked { Glyph(name: "check", color: term.primary, size: 16, strokeWidth: 3) }
                }
                Text(label).font(term.font(14)).foregroundColor(term.text).frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(minHeight: 40)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityValue(checked ? "checked" : "not checked")
    }
}
