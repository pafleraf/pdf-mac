import SwiftUI
import UniformTypeIdentifiers

/// HTML a PDF: una dirección web o un archivo .html, impreso por páginas con WebKit.
struct VistaHTMLAPDF: View {
    enum Origen: String, CaseIterable, Identifiable {
        case web, archivo
        var id: Self { self }
        var nombre: String { self == .web ? "Dirección web" : "Archivo HTML" }
    }

    @State private var origen = Origen.web
    @State private var direccion = ""
    @State private var archivo: URL?
    @AppStorage("htmlPapel") private var papel = OpcionesHTML.Papel.a4
    @AppStorage("htmlHorizontal") private var horizontal = false
    @AppStorage("htmlMargen") private var margen = OpcionesHTML.Margen.normal
    @AppStorage("htmlFondos") private var fondos = false
    @State private var estado = EstadoTarea.listo
    @State private var tarea: Task<Void, Never>?

    private var url: URL? {
        origen == .web ? ConversorHTML.direccion(direccion) : archivo
    }

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section {
                    Picker("Convertir", selection: $origen) {
                        ForEach(Origen.allCases) { Text($0.nombre).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    if origen == .web {
                        TextField("Dirección", text: $direccion, prompt: Text("https://…"))
                            .onSubmit(convertir)
                        if !direccion.trimmingCharacters(in: .whitespaces).isEmpty, url == nil {
                            Text("No parece una dirección web.").foregroundStyle(.orange)
                        }
                        Text("Se guarda en Descargas con el título de la página como nombre. Se carga sin cookies ni sesión: las páginas que piden iniciar sesión saldrán como las ve alguien sin cuenta.")
                            .font(.callout).foregroundStyle(.secondary)
                    } else {
                        LabeledContent("Archivo") {
                            HStack {
                                if let archivo {
                                    Text(archivo.lastPathComponent).lineLimit(1).truncationMode(.middle)
                                }
                                Button(archivo == nil ? "Elegir…" : "Cambiar…") {
                                    if let elegido = Dialogos.elegirHTML() { archivo = elegido }
                                }
                            }
                        }
                        Text("Se guarda junto al archivo, con el mismo nombre. Las imágenes y estilos tienen que estar en la misma carpeta o en internet.")
                            .font(.callout).foregroundStyle(.secondary)
                    }
                }
                Section("Página") {
                    Picker("Papel", selection: $papel) {
                        ForEach(OpcionesHTML.Papel.allCases) { Text($0.nombre).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    Picker("Orientación", selection: $horizontal) {
                        Text("Vertical").tag(false)
                        Text("Horizontal").tag(true)
                    }
                    .pickerStyle(.segmented)
                    Picker("Márgenes", selection: $margen) {
                        ForEach(OpcionesHTML.Margen.allCases) { Text($0.nombre).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    Toggle("Incluir colores e imágenes de fondo", isOn: $fondos)
                    Text("Al imprimir, las webs suelen quitar los fondos para ahorrar tinta. Algunas también cambian de aspecto: menús que desaparecen o avisos de cookies que tapan el texto.")
                        .font(.callout).foregroundStyle(.secondary)
                }
            }
            .formStyle(.grouped)
            Divider()
            HStack {
                if estado == .trabajando {
                    ProgressView().controlSize(.small)
                    Text("Cargando la página y creando el PDF…")
                } else {
                    AvisoTarea(estado: estado)
                }
                Spacer()
                if estado == .trabajando {
                    Button("Cancelar") { tarea?.cancel() }
                }
                Button("Convertir a PDF", action: convertir)
                    .keyboardShortcut(.defaultAction)
                    .disabled(url == nil || estado == .trabajando)
            }
            .padding(12)
        }
        .dropDestination(for: URL.self) { urls, _ in
            guard estado != .trabajando,
                  let html = urls.first(where: { ["html", "htm"].contains($0.pathExtension.lowercased()) })
            else { return false }
            origen = .archivo
            archivo = html
            return true
        }
        .onDisappear { tarea?.cancel() }
        .navigationTitle("HTML a PDF")
    }

    private func convertir() {
        guard let url, estado != .trabajando else { return }
        let opciones = OpcionesHTML(papel: papel, horizontal: horizontal, margen: margen, fondos: fondos)
        let esArchivo = url.isFileURL
        estado = .trabajando
        tarea = Task {
            do {
                // El nombre de una web sale de su título, que solo se sabe al
                // cargarla: se guarda primero con uno provisional.
                let carpeta = esArchivo ? url.deletingLastPathComponent()
                    : (FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
                        ?? FileManager.default.homeDirectoryForCurrentUser)
                let base = esArchivo ? url.nombreSinExtension : (url.host() ?? "pagina-web")
                var destino = OperacionesPDF.nombreLibre(en: carpeta, base: base)
                let resultado = try await ConversorHTML.convertir(url, opciones: opciones, en: destino)
                if !esArchivo {
                    let nombre = ConversorHTML.nombre(desde: resultado.titulo, reserva: base)
                    let final = OperacionesPDF.nombreLibre(en: carpeta, base: nombre)
                    if final != destino, (try? FileManager.default.moveItem(at: destino, to: final)) != nil { destino = final }
                }
                estado = .hecho(mensaje: "Guardado «\(destino.lastPathComponent)» con \(paginas(resultado.paginas))",
                                archivos: [destino])
            } catch is CancellationError {
                estado = .fallo("Cancelado. No se ha guardado nada.")
            } catch {
                estado = .fallo(error.localizedDescription)
            }
            tarea = nil
        }
    }
}
