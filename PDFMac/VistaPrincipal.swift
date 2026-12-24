import SwiftUI

struct VistaPrincipal: View {
    @State private var estadoMotor = "Buscando Ghostscript…"

    private let columnas = [GridItem(.adaptive(minimum: 200, maximum: 260), spacing: 16)]

    @State private var ruta: [Herramienta] = []
    /// Categoría elegida en la barra; vacío es «Todos». Se recuerda entre aperturas.
    @AppStorage("categoriaElegida") private var elegida = ""

    private var categoria: Categoria? { Categoria(rawValue: elegida) }

    var body: some View {
        NavigationStack(path: $ruta) {
            inicio
                .navigationDestination(for: Herramienta.self) { herramienta in
                    switch herramienta {
                    case .comprimir: VistaComprimir()
                    case .reparar: VistaReparar()
                    case .unir: VistaUnir()
                    case .dividir: VistaDividir()
                    case .rotar: VistaPaginas(modo: .rotar)
                    case .organizar: VistaPaginas(modo: .organizar)
                    case .hojas: VistaHojas()
                    case .pdfAImagen: VistaPDFAImagen()
                    case .extraerImagenes: VistaExtraerImagenes()
                    case .imagenAPDF: VistaImagenAPDF()
                    case .officeAPDF: VistaOfficeAPDF()
                    case .htmlAPDF: VistaHTMLAPDF()
                    case .pdfAMarkdown: VistaPDFAMarkdown()
                    case .tablas: VistaTablas()
                    case .pdfAWord: VistaPDFAWord()
                    case .censurar: VistaCensurar()
                    case .limpiar: VistaLimpiar()
                    case .ocr: VistaOCR()
                    case .marcaDeAgua: VistaMarcaDeAgua()
                    case .numerar: VistaNumerar()
                    case .recortar: VistaRecortar()
                    case .tamano: VistaTamano()
                    case .marcadores: VistaMarcadores()
                    case .rellenar: VistaRellenar()
                    case .anadirTexto: VistaAnadir()
                    case .proteger: VistaContrasena()
                    case .pdfA: VistaPDFA()
                    case .comparar: VistaComparar()
                    case .firmar: VistaFirmar()
                    }
                }
        }
        .frame(minWidth: 720, minHeight: 480)
    }

    private var inicio: some View {
        VStack(spacing: 0) {
            // Fuera del desplazamiento: se queda fija arriba y centrada en la
            // ventana, aparezca o no la barra de desplazamiento.
            BarraCategorias(elegida: $elegida)
                .frame(maxWidth: .infinity)
                .padding(.top, 16)
                .padding(.bottom, 4)
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    Text("Herramientas PDF")
                        .font(.largeTitle.bold())
                    LazyVGrid(columns: columnas, spacing: 16) {
                        ForEach(Herramienta.lista(categoria)) { herramienta in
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
                Text(InfoApp.textoVersion)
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

/// Versión de la app, leída de su configuración (`MARKETING_VERSION` en project.yml).
enum InfoApp {
    static var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
    }

    static var textoVersion: String { "Versión \(version) · en desarrollo" }
}

/// Barra de categorías arriba en el centro: una cápsula con las opciones y la
/// elegida resaltada en otra cápsula que se desliza al cambiar.
private struct BarraCategorias: View {
    @Binding var elegida: String
    @Namespace private var espacio

    private var opciones: [(clave: String, nombre: String)] {
        [("", "Todos")] + Categoria.allCases.map { ($0.rawValue, $0.nombre) }
    }

    var body: some View {
        HStack(spacing: 2) {
            ForEach(opciones, id: \.clave) { opcion in
                let activa = opcion.clave == elegida
                Button {
                    withAnimation(.snappy(duration: 0.25)) { elegida = opcion.clave }
                } label: {
                    // El ancho es siempre el de la negrita: así la barra no se
                    // mueve al cambiar de opción.
                    Text(opcion.nombre)
                        .font(.body.weight(.semibold))
                        .hidden()
                        .overlay {
                            Text(opcion.nombre)
                                .font(.body.weight(activa ? .semibold : .medium))
                                .foregroundStyle(activa ? Color.black : Color.white.opacity(0.9))
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 7)
                        .background {
                            if activa {
                                Capsule()
                                    .fill(Color.white.opacity(0.88))
                                    .matchedGeometryEffect(id: "elegida", in: espacio)
                            }
                        }
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(activa ? .isSelected : [])
            }
        }
        .padding(4)
        .background(Color(white: 0.16).opacity(0.92), in: Capsule())
        .overlay(Capsule().strokeBorder(Color.white.opacity(0.08)))
        .shadow(color: .black.opacity(0.18), radius: 6, y: 2)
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
