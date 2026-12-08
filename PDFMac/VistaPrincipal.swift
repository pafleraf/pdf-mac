import SwiftUI

struct VistaPrincipal: View {
    @State private var estadoMotor = "Buscando Ghostscript…"

    private let columnas = [GridItem(.adaptive(minimum: 200, maximum: 260), spacing: 16)]

    @State private var ruta: [Herramienta] = []

    var body: some View {
        NavigationStack(path: $ruta) {
            inicio
                .navigationDestination(for: Herramienta.self) { herramienta in
                    switch herramienta {
                    case .comprimir: VistaComprimir()
                    case .unir: VistaUnir()
                    case .dividir: VistaDividir()
                    case .rotar: VistaPaginas(modo: .rotar)
                    case .organizar: VistaPaginas(modo: .organizar)
                    case .pdfAImagen: VistaPDFAImagen()
                    case .imagenAPDF: VistaImagenAPDF()
                    case .officeAPDF: VistaOfficeAPDF()
                    case .ocr: VistaOCR()
                    case .marcaDeAgua: VistaMarcaDeAgua()
                    case .numerar: VistaNumerar()
                    case .proteger: VistaContrasena()
                    case .pdfA: VistaPDFA()
                    case .firmar: VistaFirmar()
                    }
                }
        }
        .frame(minWidth: 720, minHeight: 480)
    }

    private var inicio: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    Text("Herramientas PDF")
                        .font(.largeTitle.bold())
                    LazyVGrid(columns: columnas, spacing: 16) {
                        ForEach(Herramienta.allCases) { herramienta in
                            Button { ruta.append(herramienta) } label: {
                                TarjetaHerramienta(herramienta: herramienta)
                            }
                            .buttonStyle(.plain)
                            .disabled(!herramienta.disponible)
                        }
                    }
                }
                .padding(24)
            }
            Divider()
            HStack {
                Text(estadoMotor)
                Spacer()
                Text("Versión de desarrollo")
            }
            .font(.footnote)
            .foregroundStyle(.secondary)
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
        }
        .navigationTitle("PDF Mac")
        .task { await comprobarMotor() }
    }

    private func comprobarMotor() async {
        guard let motor = MotorGhostscript.localizar() else {
            estadoMotor = "Ghostscript no encontrado: instala con «brew install ghostscript»"
            return
        }
        do {
            estadoMotor = "Ghostscript \(try await motor.version())"
        } catch {
            estadoMotor = "Ghostscript no responde"
        }
    }
}

private struct TarjetaHerramienta: View {
    let herramienta: Herramienta

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Image(systemName: herramienta.simbolo)
                .font(.title)
                .foregroundStyle(.tint)
            Text(herramienta.nombre)
                .font(.headline)
            Text(herramienta.descripcion)
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            if !herramienta.disponible {
                Text("Fase \(herramienta.fase)")
                    .font(.caption)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 2)
                    .background(.quaternary, in: Capsule())
            }
        }
        .frame(maxWidth: .infinity, minHeight: 150, alignment: .topLeading)
        .padding(16)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 12))
        .contentShape(RoundedRectangle(cornerRadius: 12))
        .opacity(herramienta.disponible ? 1 : 0.6)
    }
}

#Preview {
    VistaPrincipal()
}
