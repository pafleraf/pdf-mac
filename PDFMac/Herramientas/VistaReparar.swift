import PDFKit
import SwiftUI

/// Reparar: recuperar lo que se pueda de un PDF dañado, con qpdf o Ghostscript.
struct VistaReparar: View {
    @State private var origen: URL?
    /// Páginas que el original abre tal cual, o `nil` si no se abre.
    @State private var paginasAntes: Int?
    @State private var estado = EstadoTarea.listo
    @State private var tarea: Task<Void, Never>?

    private let hayQpdf = MotorQpdf.localizar() != nil
    private let hayGhostscript = MotorGhostscript.localizar() != nil

    var body: some View {
        VStack(spacing: 0) {
            if let origen {
                Form {
                    Section {
                        LabeledContent("Archivo") {
                            HStack {
                                Text(origen.lastPathComponent).lineLimit(1).truncationMode(.middle)
                                Button("Cambiar…") { abrir(Dialogos.elegirPDF(varios: false).first) }
                                    .disabled(estado == .trabajando)
                            }
                        }
                        LabeledContent("Ahora") {
                            if let paginasAntes {
                                Text("Se abre en este Mac con \(paginas(paginasAntes))")
                            } else {
                                Text("No se puede abrir tal cual").foregroundStyle(.orange)
                            }
                        }
                        Text("Se guarda una copia con «-reparado» junto al original, que no se toca.")
                            .foregroundStyle(.secondary)
                    }
                    Section {
                        Text("Primero se prueba qpdf, que rehace el índice interno del archivo y conserva todo lo demás: marcadores, formularios y metadatos.")
                        Text("Si no basta, se prueba también Ghostscript, que reescribe el documento entero. Recupera más, por ejemplo un archivo cortado, pero puede perder formularios. Se queda el que recupere más páginas.")
                        Text("Lo que falta del archivo no se puede inventar: si se perdió un trozo, las páginas que estaban en él salen en blanco o no salen.")
                        if !hayQpdf || !hayGhostscript {
                            Text(hayQpdf ? "Ghostscript no está instalado: solo se probará qpdf. Instálalo con «brew install ghostscript»."
                                         : "qpdf no está instalado: solo se probará Ghostscript. Instálalo con «brew install qpdf».")
                                .foregroundStyle(.orange)
                        }
                    }
                    .font(.callout)
                    .foregroundStyle(.secondary)
                }
                .formStyle(.grouped)
            } else {
                ZonaSoltar(texto: "Elige el PDF que quieres reparar") { abrir(Dialogos.elegirPDF(varios: false).first) }
            }
            Divider()
            HStack {
                if !hayQpdf && !hayGhostscript {
                    Label(ErrorReparar.sinProgramas.localizedDescription, systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                } else {
                    AvisoTarea(estado: estado)
                }
                Spacer()
                if estado == .trabajando {
                    Button("Cancelar") { tarea?.cancel() }
                }
                Button("Reparar", action: reparar)
                    .keyboardShortcut(.defaultAction)
                    .disabled(origen == nil || (!hayQpdf && !hayGhostscript) || estado == .trabajando)
            }
            .padding(12)
        }
        .dropDestination(for: URL.self) { urls, _ in
            guard estado != .trabajando else { return false }
            abrir(soloPDF(urls).first)
            return true
        }
        .onDisappear { tarea?.cancel() }
        .navigationTitle("Reparar PDF")
    }

    private func abrir(_ url: URL?) {
        guard let url else { return }
        origen = url
        let documento = PDFDocument(url: url)
        paginasAntes = documento?.isLocked == false ? documento?.pageCount : nil
        estado = .listo
    }

    private func reparar() {
        guard let origen else { return }
        let destino = OperacionesPDF.nombreLibre(en: origen.deletingLastPathComponent(), base: "\(origen.nombreSinExtension)-reparado")
        estado = .trabajando
        tarea = Task {
            do {
                let resultado = try await Reparador.reparar(origen, en: destino)
                estado = Self.estado(de: resultado, destino: destino)
            } catch is CancellationError {
                estado = .fallo("Cancelado. No se ha guardado nada.")
            } catch {
                estado = .fallo(error.localizedDescription)
            }
            tarea = nil
        }
    }

    static func estado(de r: ResultadoReparacion, destino: URL) -> EstadoTarea {
        let guardado = "Guardado «\(destino.lastPathComponent)» con \(paginas(r.paginas))"
        if r.sinDanos {
            return .hecho(mensaje: "No se han encontrado daños. \(guardado), reescrito por qpdf", archivos: [destino])
        }
        var mensaje = guardado + (r.metodo == .qpdf ? ", reparado con qpdf" : ", reparado con Ghostscript")
        var aviso = false
        if let antes = r.paginasAntes, r.paginas < antes {
            mensaje += ". El original abría \(paginas(antes))"
            aviso = true
        }
        if r.enBlanco > 0 {
            mensaje += r.enBlanco == 1
                ? ". 1 página sale en blanco: estaba dañada o ya lo era"
                : ". \(r.enBlanco) páginas salen en blanco: estaban dañadas o ya lo eran"
            aviso = true
        }
        if r.metodo == .ghostscript {
            mensaje += ". Revisa formularios y marcadores"
            aviso = true
        }
        return aviso ? .hechoConAviso(mensaje: mensaje, archivos: [destino]) : .hecho(mensaje: mensaje, archivos: [destino])
    }
}
