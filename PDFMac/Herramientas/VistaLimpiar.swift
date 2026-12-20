import SwiftUI

/// Limpiar datos ocultos: enseña lo que el PDF lleva y no se ve, y guarda una copia sin ello.
struct VistaLimpiar: View {
    private enum Lectura: Equatable {
        case leyendo
        case leido(DatosOcultos)
        case fallo(String)
    }

    @State private var origen: URL?
    @State private var lectura = Lectura.leyendo
    @State private var marcadas: Set<ParteOculta> = []
    @State private var estado = EstadoTarea.listo
    @State private var tarea: Task<Void, Never>?

    private let hayQpdf = MotorQpdf.localizar() != nil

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
                        Text("Se guarda una copia con «-limpio» junto al original, que no se toca. El texto y las imágenes de las páginas no cambian: para tapar un nombre o un DNI está «Censurar PDF». Los comentarios sí se ven, así que al quitarlos desaparecen también de la página.")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                    switch lectura {
                    case .leyendo:
                        Section {
                            HStack(spacing: 8) {
                                ProgressView().controlSize(.small)
                                Text("Mirando lo que lleva dentro…")
                            }
                        }
                    case let .fallo(mensaje):
                        Section {
                            Label(mensaje, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.red)
                        }
                    case let .leido(datos):
                        secciones(datos)
                    }
                }
                .formStyle(.grouped)
            } else {
                ZonaSoltar(texto: "Elige el PDF que quieres limpiar") { abrir(Dialogos.elegirPDF(varios: false).first) }
            }
            Divider()
            HStack {
                if !hayQpdf {
                    Label(ErrorLimpieza.sinQpdf.localizedDescription, systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                } else {
                    AvisoTarea(estado: estado)
                }
                Spacer()
                Button("Guardar copia limpia", action: limpiar)
                    .keyboardShortcut(.defaultAction)
                    .disabled(!sePuedeLimpiar || estado == .trabajando)
            }
            .padding(12)
        }
        .dropDestination(for: URL.self) { urls, _ in
            guard estado != .trabajando else { return false }
            abrir(soloPDF(urls).first)
            return true
        }
        .onDisappear { tarea?.cancel() }
        .navigationTitle("Limpiar datos ocultos")
    }

    private var datos: DatosOcultos? {
        if case let .leido(datos) = lectura { return datos }
        return nil
    }

    /// Hay algo marcado que existe, o versiones anteriores (que se quitan siempre).
    private var sePuedeLimpiar: Bool {
        guard hayQpdf, let datos else { return false }
        return datos.versionesAnteriores > 0 || marcadas.contains { datos.tiene($0) }
    }

    @ViewBuilder
    private func secciones(_ datos: DatosOcultos) -> some View {
        if datos.limpio {
            Section {
                Label("No lleva nada escondido de lo que esta herramienta busca.", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.green)
            }
        } else {
            Section {
                ForEach(ParteOculta.allCases.filter { datos.tiene($0) }) { parte in
                    VStack(alignment: .leading, spacing: 4) {
                        Toggle(isOn: marcada(parte)) {
                            Text(parte.nombre).fontWeight(.medium)
                        }
                        detalle(parte, datos)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .padding(.leading, 20)
                            .textSelection(.enabled)
                    }
                    .padding(.vertical, 2)
                }
                if datos.versionesAnteriores > 0 {
                    VStack(alignment: .leading, spacing: 4) {
                        Label(datos.versionesAnteriores == 1 ? "1 versión anterior guardada dentro" : "\(datos.versionesAnteriores) versiones anteriores guardadas dentro",
                              systemImage: "clock.arrow.circlepath")
                            .fontWeight(.medium)
                        Text("El archivo se guardó encima de sí mismo y conserva lo que tenía antes, a veces con texto que luego se borró. Se quita siempre.")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 2)
                }
            } header: {
                Text("Lo que lleva y no se ve")
            }
        }
        if datos.formulario || datos.capasOcultas {
            Section {
                if datos.capasOcultas {
                    Label("Tiene capas ocultas: puede haber contenido dentro de las páginas que no se ve. Esta herramienta no lo quita.",
                          systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                }
                if datos.formulario {
                    Text("Los campos del formulario se quedan con lo que tengan escrito. Para dejarlos fijos usa «Rellenar formularios» con «Que no se pueda cambiar».")
                        .foregroundStyle(.secondary)
                }
            }
            .font(.callout)
        }
    }

    @ViewBuilder
    private func detalle(_ parte: ParteOculta, _ datos: DatosOcultos) -> some View {
        switch parte {
        case .informacion:
            VStack(alignment: .leading, spacing: 2) {
                ForEach(datos.informacion, id: \.self) { dato in
                    Text("\(dato.nombre): \(dato.valor)")
                }
            }
        case .xmp:
            VStack(alignment: .leading, spacing: 2) {
                ForEach(datos.detalleXMP, id: \.self) { dato in
                    Text("\(dato.nombre): \(dato.valor)")
                }
                if datos.xmp > 1 || datos.detalleXMP.isEmpty {
                    Text(datos.xmp == 1 ? "Una descripción en XML dentro del archivo" : "\(datos.xmp) descripciones en XML (del documento, de imágenes…)")
                }
            }
        case .comentarios:
            Text(textoComentarios(datos))
        case .adjuntos:
            VStack(alignment: .leading, spacing: 2) {
                ForEach(Array(datos.adjuntos.enumerated()), id: \.offset) { _, nombre in
                    Text(nombre)
                }
            }
        case .javascript:
            Text(datos.javascript == 1 ? "1 sitio con código que se ejecuta al abrir o al tocar algo" : "\(datos.javascript) sitios con código que se ejecuta al abrir o al tocar algo")
        case .datosPrograma:
            Text("Lo que el programa que hizo el PDF guarda para sí (\(datos.datosPrograma == 1 ? "1 sitio" : "\(datos.datosPrograma) sitios"))")
        case .miniaturas:
            Text(datos.miniaturas == 1 ? "1 página con miniatura guardada" : "\(datos.miniaturas) páginas con miniatura guardada")
        case .marcadores:
            Text("El índice que aparece al lado en Vista Previa. Sus títulos pueden decir más que el documento.")
        }
    }

    private func textoComentarios(_ datos: DatosOcultos) -> String {
        let total = datos.totalComentarios
        let cabecera = total == 1 ? "1 comentario" : "\(total) comentarios"
        let paginas = datos.comentarios.keys.sorted()
        let clases = datos.clasesDeComentario.isEmpty ? "" : ": \(datos.clasesDeComentario)"
        if paginas.count == 1, let pagina = paginas.first { return "\(cabecera) en la página \(pagina + 1)\(clases)" }
        let porPagina = paginas.map { "página \($0 + 1): \(datos.comentarios[$0]!)" }
        return "\(cabecera) (\(porPagina.joined(separator: ", ")))\(clases)"
    }

    private func marcada(_ parte: ParteOculta) -> Binding<Bool> {
        Binding(
            get: { marcadas.contains(parte) },
            set: { if $0 { marcadas.insert(parte) } else { marcadas.remove(parte) } }
        )
    }

    private func abrir(_ url: URL?) {
        guard let url else { return }
        tarea?.cancel()
        origen = url
        estado = .listo
        lectura = .leyendo
        guard hayQpdf else {
            lectura = .fallo(ErrorLimpieza.sinQpdf.localizedDescription)
            return
        }
        tarea = Task {
            do {
                let datos = try await Limpieza.leer(url)
                guard origen == url else { return }
                // Todo marcado menos los marcadores, que suelen servir para algo.
                marcadas = Set(ParteOculta.allCases.filter { datos.tiene($0) && $0 != .marcadores })
                lectura = .leido(datos)
            } catch is CancellationError {
            } catch {
                guard origen == url else { return }
                lectura = .fallo(error.localizedDescription)
            }
        }
    }

    private func limpiar() {
        guard let origen, let datos else { return }
        let quitar = marcadas.filter { datos.tiene($0) }
        let destino = OperacionesPDF.nombreLibre(en: origen.deletingLastPathComponent(), base: "\(origen.nombreSinExtension)-limpio")
        estado = .trabajando
        tarea = Task {
            do {
                // Con nada marcado, se quitan solo las versiones anteriores.
                let resultado = try await Limpieza.limpiar(origen, en: destino, quitar: quitar)
                estado = .hecho(mensaje: Self.mensaje(resultado, destino: destino), archivos: [destino])
            } catch is CancellationError {
                estado = .fallo("Cancelado. No se ha guardado nada.")
            } catch {
                estado = .fallo(error.localizedDescription)
            }
            tarea = nil
        }
    }

    static func mensaje(_ r: ResultadoLimpieza, destino: URL) -> String {
        var partes = ParteOculta.allCases.filter { r.quitado.contains($0) }.map(\.enFrase)
        let versiones = r.antes.versionesAnteriores
        if versiones > 0 { partes.append(versiones == 1 ? "una versión anterior" : "\(versiones) versiones anteriores") }
        let lista = partes.count > 1 ? partes.dropLast().joined(separator: ", ") + " y " + partes.last! : partes.first ?? "nada"
        return "Guardado «\(destino.lastPathComponent)». Quitado: \(lista)."
    }
}
