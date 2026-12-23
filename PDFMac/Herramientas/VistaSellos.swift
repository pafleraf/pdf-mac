import PDFKit
import SwiftUI

/// Vista previa de una página con la capa aplicada. Se vuelve a dibujar en
/// segundo plano cada vez que cambia `clave`; una petición vieja se cancela.
struct PreviaPagina<Clave: Equatable & Sendable>: View {
    let clave: Clave
    let generar: @Sendable () throws -> CGImage
    @State private var imagen: CGImage?
    @State private var error: String?

    var body: some View {
        Group {
            if let imagen {
                Image(decorative: imagen, scale: 1)
                    .resizable()
                    .scaledToFit()
                    .shadow(radius: 2)
            } else if let error {
                Text(error).foregroundStyle(.orange).multilineTextAlignment(.center)
            } else {
                ProgressView()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(16)
        .background(.background.secondary)
        .task(id: clave) {
            let generar = generar
            do {
                let nueva = try await enSegundoPlano(generar)
                guard !Task.isCancelled else { return }
                imagen = nueva
                error = nil
            } catch {
                guard !Task.isCancelled else { return }
                imagen = nil
                self.error = error.localizedDescription
            }
        }
    }
}

/// Lo común a marca de agua y numeración: elegir el PDF, ajustes a la
/// izquierda, vista previa a la derecha y un botón que guarda una copia.
struct VistaSello<Ajustes: View, Clave: Equatable & Sendable>: View {
    let titulo: String
    let textoBoton: String
    let sufijo: String
    @Binding var origen: URL?
    @Binding var total: Int
    let clave: Clave
    let previa: @Sendable (URL) throws -> CGImage
    let aplicar: @Sendable (URL, URL) async throws -> String
    @ViewBuilder let ajustes: () -> Ajustes
    @State private var estado = EstadoTarea.listo

    var body: some View {
        VStack(spacing: 0) {
            if let origen {
                HSplitView {
                    Form {
                        Section {
                            LabeledContent("Archivo") {
                                HStack {
                                    Text("\(origen.lastPathComponent) · \(paginas(total))").lineLimit(1).truncationMode(.middle)
                                    Button("Cambiar…") { abrir(Dialogos.elegirPDF(varios: false).first) }
                                }
                            }
                        }
                        ajustes()
                    }
                    .formStyle(.grouped)
                    .frame(minWidth: 320, idealWidth: 380)
                    PreviaPagina(clave: Previa(url: origen, clave: clave)) { try previa(origen) }
                        .frame(minWidth: 260)
                }
            } else {
                ZonaSoltar(texto: "Elige el PDF") { abrir(Dialogos.elegirPDF(varios: false).first) }
            }
            Divider()
            HStack {
                AvisoTarea(estado: estado)
                Spacer()
                Button(textoBoton, action: guardar)
                    .keyboardShortcut(.defaultAction)
                    .disabled(origen == nil || estado == .trabajando)
            }
            .padding(12)
        }
        .dropDestination(for: URL.self) { urls, _ in
            abrir(soloPDF(urls).first)
            return true
        }
        .navigationTitle(titulo)
    }

    private struct Previa: Equatable, Sendable {
        let url: URL
        let clave: Clave
    }

    private func abrir(_ url: URL?) {
        guard let url else { return }
        do {
            total = try OperacionesPDF.numeroDePaginas(url)
            origen = url
            estado = .listo
        } catch {
            estado = .fallo(error.localizedDescription)
        }
    }

    private func guardar() {
        guard let origen else { return }
        let destino = OperacionesPDF.nombreLibre(en: origen.deletingLastPathComponent(), base: "\(origen.nombreSinExtension)-\(sufijo)")
        estado = .trabajando
        Task {
            do {
                let mensaje = try await Task.detached(priority: .userInitiated) { try await aplicar(origen, destino) }.value
                estado = .hecho(mensaje: mensaje, archivos: [destino])
            } catch {
                estado = .fallo(error.localizedDescription)
            }
        }
    }
}

// MARK: - Marca de agua

struct VistaMarcaDeAgua: View {
    @State private var origen: URL?
    @State private var total = 0
    @State private var opciones = OpcionesMarca()

    var body: some View {
        let actuales = opciones
        VistaSello(
            titulo: "Marca de agua", textoBoton: "Añadir marca", sufijo: "marca",
            origen: $origen, total: $total, clave: actuales,
            previa: { url in
                try Sellos.vistaPrevia(url, pagina: 0, ppp: 72) { try Sellos.prepararMarca($0, opciones: actuales) }
            },
            aplicar: { origen, destino in
                try Sellos.marcaDeAgua(origen, opciones: actuales, en: destino)
                return "Guardado «\(destino.lastPathComponent)»"
            }
        ) {
            Section {
                TextField("Texto", text: $opciones.texto, prompt: Text("Por ejemplo: CONFIDENCIAL"))
                Picker("Color", selection: $opciones.color) {
                    ForEach(OpcionesMarca.Color.allCases) { Text($0.nombre).tag($0) }
                }
                LabeledContent("Opacidad") {
                    HStack {
                        Slider(value: $opciones.opacidad, in: 0.1...1, step: 0.05)
                        Text(opciones.opacidad, format: .percent.precision(.fractionLength(0)))
                            .monospacedDigit()
                            .frame(width: 44, alignment: .trailing)
                    }
                }
                Picker("Dirección", selection: $opciones.disposicion) {
                    ForEach(OpcionesMarca.Disposicion.allCases) { Text($0.nombre).tag($0) }
                }
                .pickerStyle(.segmented)
                Picker("Tamaño", selection: $opciones.tamano) {
                    ForEach(OpcionesMarca.Tamano.allCases) { Text($0.nombre).tag($0) }
                }
                .pickerStyle(.segmented)
            }
            Section {
                Text("La marca va encima del contenido en todas las páginas. Se dibuja como contorno: no se mezcla con el texto al buscar o copiar. Si el PDF es un escaneo, pasa antes el OCR.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
    }
}

// MARK: - Numeración

struct VistaNumerar: View {
    @State private var origen: URL?
    @State private var total = 0
    @State private var opciones = OpcionesNumeracion()

    var body: some View {
        let actuales = opciones
        let total = max(1, total)
        VistaSello(
            titulo: "Numerar páginas", textoBoton: "Numerar", sufijo: "numerado",
            origen: $origen, total: $total, clave: actuales,
            previa: { url in
                try Sellos.vistaPrevia(url, pagina: actuales.desdePagina - 1, ppp: 72) { try Sellos.prepararNumeros($0, opciones: actuales) }
            },
            aplicar: { origen, destino in
                let numeradas = try Sellos.numerar(origen, opciones: actuales, en: destino)
                return "Guardado «\(destino.lastPathComponent)»: " + (numeradas == 1 ? "1 página numerada" : "\(numeradas) páginas numeradas")
            }
        ) {
            Section {
                Picker("Posición", selection: $opciones.posicion) {
                    ForEach(OpcionesNumeracion.Posicion.allCases) { Text($0.nombre).tag($0) }
                }
                Picker("Formato", selection: $opciones.formato) {
                    ForEach(OpcionesNumeracion.Formato.allCases) { formato in
                        Text(formato.texto(opciones.primerNumero, de: opciones.primerNumero + total - opciones.desdePagina)).tag(formato)
                    }
                }
                Stepper("Tamaño: \(Int(opciones.tamano)) pt", value: $opciones.tamano, in: 8...24, step: 1)
            }
            Section {
                Stepper("Empezar en la página \(opciones.desdePagina)", value: $opciones.desdePagina, in: 1...total)
                Stepper("Primer número: \(opciones.primerNumero)", value: $opciones.primerNumero, in: 0...9999)
                Text(opciones.desdePagina > 1
                     ? "Las primeras \(opciones.desdePagina - 1) páginas (portada…) no llevan número ni cuentan para el total."
                     : "Se numeran todas las páginas.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
        .onChange(of: self.total) { opciones.desdePagina = min(opciones.desdePagina, max(1, self.total)) }
    }
}
