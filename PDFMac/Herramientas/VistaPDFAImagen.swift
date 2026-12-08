import PDFKit
import SwiftUI

struct VistaPDFAImagen: View {
    @State private var origen: URL?
    @State private var total = 0
    @State private var tamanoPagina = CGSize.zero
    @State private var textoPaginas = ""
    @AppStorage("pdfAImagenFormato") private var formato = Conversiones.FormatoImagen.jpg
    @AppStorage("pdfAImagenPPP") private var ppp = 150
    @State private var estado = EstadoTarea.listo
    @State private var cancelacion: Cancelacion?

    private static let resoluciones = [72, 150, 300, 600]

    var body: some View {
        VStack(spacing: 0) {
            if let origen {
                Form {
                    Section {
                        LabeledContent("Archivo") {
                            HStack {
                                Text("\(origen.lastPathComponent) · \(paginas(total))")
                                Button("Cambiar…") { abrir(Dialogos.elegirPDF(varios: false).first) }
                            }
                        }
                        TextField("Páginas", text: $textoPaginas, prompt: Text("Todas (o por ejemplo: 1-3, 5)"))
                    }
                    Section {
                        Picker("Formato", selection: $formato) {
                            ForEach(Conversiones.FormatoImagen.allCases) { Text($0.nombre).tag($0) }
                        }
                        .pickerStyle(.segmented)
                        Picker("Resolución", selection: $ppp) {
                            ForEach(Self.resoluciones, id: \.self) { Text("\($0) ppp").tag($0) }
                        }
                        Text(consejo).font(.callout).foregroundStyle(.secondary)
                    }
                    Section {
                        switch numeros {
                        case let .success(numeros): Text(resumen(numeros)).foregroundStyle(.secondary)
                        case let .failure(error): Text(error.localizedDescription).foregroundStyle(.orange)
                        }
                    }
                }
                .formStyle(.grouped)
            } else {
                ZonaSoltar(texto: "Elige el PDF que quieres pasar a imágenes") { abrir(Dialogos.elegirPDF(varios: false).first) }
            }
            Divider()
            HStack {
                AvisoTarea(estado: estado)
                Spacer()
                if let cancelacion, estado == .trabajando {
                    Button("Cancelar") { cancelacion.cancelar() }
                }
                Button("Exportar imágenes", action: exportar)
                    .keyboardShortcut(.defaultAction)
                    .disabled(origen == nil || (try? numeros.get()) == nil || estado == .trabajando)
            }
            .padding(12)
        }
        .dropDestination(for: URL.self) { urls, _ in
            abrir(soloPDF(urls).first)
            return true
        }
        .navigationTitle("PDF a imagen")
    }

    private var consejo: String {
        switch (formato, ppp) {
        case (_, 72): "72 ppp: miniaturas o vista previa."
        case (.jpg, 150): "JPG a 150 ppp: para ver en pantalla o enviar por correo."
        case (.png, 150): "PNG a 150 ppp: texto y gráficos nítidos en pantalla."
        case (_, 300): "300 ppp: para imprimir."
        default: "\(ppp) ppp: mucho detalle; los archivos serán grandes."
        }
    }

    /// Páginas (desde 1) que se van a exportar. Vacío quiere decir todas.
    private var numeros: Result<[Int], Rangos.Error> {
        if textoPaginas.trimmingCharacters(in: .whitespaces).isEmpty {
            return .success(Array(1...max(1, total)))
        }
        return Result { () throws(Rangos.Error) in try Rangos.interpretar(textoPaginas, total: total).flatMap { Array($0) } }
    }

    private func resumen(_ numeros: [Int]) -> String {
        let ancho = Int((tamanoPagina.width * CGFloat(ppp) / 72).rounded())
        let alto = Int((tamanoPagina.height * CGFloat(ppp) / 72).rounded())
        let medida = "Primera página: \(ancho) × \(alto) píxeles."
        return numeros.count == 1
            ? "Se creará 1 imagen. \(medida)"
            : "Se crearán \(numeros.count) imágenes en una carpeta nueva. \(medida)"
    }

    private func abrir(_ url: URL?) {
        guard let url else { return }
        do {
            let documento = try OperacionesPDF.abrir(url)
            total = documento.pageCount
            if let primera = documento.page(at: 0) {
                let (ancho, alto) = Conversiones.pixeles(de: primera, ppp: 72)
                tamanoPagina = CGSize(width: ancho, height: alto)
            }
            origen = url
            textoPaginas = ""
            estado = .listo
        } catch {
            estado = .fallo(error.localizedDescription)
        }
    }

    private func exportar() {
        guard let origen, let numeros = try? numeros.get(),
              let carpeta = Dialogos.elegirCarpeta(en: origen.deletingLastPathComponent()) else { return }
        let formato = formato, ppp = ppp
        let senal = Cancelacion()
        cancelacion = senal
        estado = .trabajando
        Task {
            do {
                let creados = try await enSegundoPlano {
                    try Conversiones.pdfAImagenes(origen, paginas: numeros, formato: formato, ppp: ppp,
                                                  carpeta: carpeta, cancelacion: senal)
                }
                let mensaje = creados.count == 1
                    ? "Creada «\(creados[0].lastPathComponent)»"
                    : "Creadas \(creados.count) imágenes en «\(creados[0].deletingLastPathComponent().lastPathComponent)»"
                estado = .hecho(mensaje: mensaje, archivos: creados.count == 1 ? creados : [creados[0].deletingLastPathComponent()])
            } catch {
                estado = .fallo(error.localizedDescription)
            }
            cancelacion = nil
        }
    }
}
