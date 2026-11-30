import PhotosUI
import SwiftUI
import UIKit

struct LoginView: View {
    @ObservedObject var viewModel: AppViewModel

    @State private var qrPayload: QRCodePayload?
    @State private var pin: String = ""
    @State private var scanStatus: String?
    @State private var showCameraScanner: Bool = false
    @State private var selectedPhotoItem: PhotosPickerItem?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 22) {
                    VStack(spacing: 8) {
                        Image(systemName: "calendar.badge.clock")
                            .font(.system(size: 48))
                            .foregroundStyle(.tint)
                        Text("Pronote Native")
                            .font(.largeTitle.bold())
                        Text("Connexion rapide par QR Code Pronote")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    }
                    .padding(.top, 16)

                    GlassCard(cornerRadius: 18, padding: 18) {
                        VStack(alignment: .leading, spacing: 14) {
                            Label("1. Récupère ton QR Code", systemImage: "qrcode")
                                .font(.headline)

                            Text("Sur Pronote web : clique sur l'icône QR Code en haut à droite (Mon compte → QR Code), choisis un code à 4 chiffres, puis scanne-le ou importe-le.")
                                .font(.caption)
                                .foregroundStyle(.secondary)

                            ZStack {
                                RoundedRectangle(cornerRadius: 14, style: .continuous)
                                    .strokeBorder(
                                        qrPayload != nil ? Color.green.opacity(0.6) : Color.secondary.opacity(0.35),
                                        style: StrokeStyle(lineWidth: 1.5, dash: [6])
                                    )
                                    .background(
                                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                                            .fill(qrPayload != nil ? Color.green.opacity(0.08) : Color.secondary.opacity(0.05))
                                    )

                                VStack(spacing: 8) {
                                    if let payload = qrPayload {
                                        Image(systemName: "checkmark.circle.fill")
                                            .font(.title)
                                            .foregroundStyle(.green)
                                        Text("QR Code détecté !")
                                            .font(.headline)
                                        Text(URL(string: payload.url)?.host ?? payload.url)
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                            .lineLimit(1)
                                            .truncationMode(.middle)
                                    } else {
                                        Image(systemName: "qrcode.viewfinder")
                                            .font(.title)
                                            .foregroundStyle(.secondary)
                                        Text("Scanne ou importe ton QR Code")
                                            .font(.subheadline)
                                            .foregroundStyle(.secondary)
                                    }
                                }
                                .padding()
                            }
                            .frame(minHeight: 112)

                            VStack(spacing: 10) {
                                Button {
                                    scanStatus = nil
                                    showCameraScanner = true
                                } label: {
                                    Label("Scanner avec la caméra", systemImage: "camera.viewfinder")
                                        .frame(maxWidth: .infinity)
                                }
                                .buttonStyle(.borderedProminent)
                                .controlSize(.large)

                                HStack(spacing: 10) {
                                    PhotosPicker(selection: $selectedPhotoItem, matching: .images) {
                                        Label("Choisir une photo", systemImage: "photo.on.rectangle")
                                            .frame(maxWidth: .infinity)
                                    }
                                    .buttonStyle(.bordered)
                                    .controlSize(.regular)

                                    Button {
                                        pasteFromClipboard()
                                    } label: {
                                        Label("Coller", systemImage: "doc.on.clipboard")
                                            .frame(maxWidth: .infinity)
                                    }
                                    .buttonStyle(.bordered)
                                    .controlSize(.regular)
                                }
                            }

                            if let scanStatus {
                                Text(scanStatus)
                                    .font(.caption)
                                    .foregroundStyle(.red)
                            }

                            Divider()
                                .padding(.vertical, 4)

                            Label("2. Code PIN à 4 chiffres", systemImage: "lock.fill")
                                .font(.headline)

                            SecureField("Code PIN (4 chiffres)", text: $pin)
                                .keyboardType(.numberPad)
                                .textFieldStyle(.roundedBorder)
                                .onChange(of: pin) { _, newValue in
                                    let digits = newValue.filter(\.isNumber)
                                    if digits.count > 4 {
                                        pin = String(digits.prefix(4))
                                    } else if digits != newValue {
                                        pin = digits
                                    }
                                }
                                .onSubmit {
                                    submit()
                                }

                            Button {
                                submit()
                            } label: {
                                HStack {
                                    Spacer()
                                    if viewModel.isLoading {
                                        ProgressView()
                                            .tint(.white)
                                    } else {
                                        Text("Se connecter")
                                            .fontWeight(.semibold)
                                    }
                                    Spacer()
                                }
                            }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.large)
                            .disabled(qrPayload == nil || pin.count != 4 || viewModel.isLoading)

                            if let error = viewModel.errorMessage {
                                Text(error)
                                    .font(.callout)
                                    .foregroundStyle(.red)
                                    .textSelection(.enabled)
                            }
                        }
                    }
                }
                .padding(20)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(AmbientBackground())
            .sheet(isPresented: $showCameraScanner) {
                CameraQRScannerView(
                    onCodeScanned: { payload in
                        qrPayload = payload
                        scanStatus = nil
                        showCameraScanner = false
                    },
                    onError: { message in
                        scanStatus = message
                        showCameraScanner = false
                    },
                    onCancel: {
                        showCameraScanner = false
                    }
                )
                .ignoresSafeArea()
            }
            .onChange(of: selectedPhotoItem) { _, newItem in
                guard let newItem else { return }
                Task {
                    await decodePhotoItem(newItem)
                    selectedPhotoItem = nil
                }
            }
        }
    }

    private func submit() {
        guard let qrPayload, pin.count == 4 else { return }
        let enteredPin = pin
        Task {
            await viewModel.loginWithQRCode(payload: qrPayload, pin: enteredPin)
            if viewModel.credentials != nil {
                pin = ""
                self.qrPayload = nil
            }
        }
    }

    private func pasteFromClipboard() {
        scanStatus = nil
        do {
            qrPayload = try QRCodeScanner.decodeFromClipboard()
            Haptics.play(.success)
        } catch {
            scanStatus = error.localizedDescription
            Haptics.play(.error)
        }
    }

    private func decodePhotoItem(_ item: PhotosPickerItem) async {
        scanStatus = nil
        do {
            guard let data = try await item.loadTransferable(type: Data.self) else {
                scanStatus = QRScannerError.invalidImage.localizedDescription
                return
            }
            qrPayload = try QRCodeScanner.decode(data: data)
            Haptics.play(.success)
        } catch {
            scanStatus = error.localizedDescription
            Haptics.play(.error)
        }
    }
}
