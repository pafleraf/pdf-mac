import Foundation

/// Lo que se guarda de cada tabla elegida.
struct TablaParaGuardar: Equatable, Sendable {
    /// «Tabla 2».
    var nombre: String
    /// «pág. 3» o «págs. 3-5».
    var paginas: String
    var contenido: ConversorValores.Resultado
}

enum GuardarTablas {
    enum Formato: String, CaseIterable, Identifiable, Sendable {
        case hojas = "Excel, una hoja por tabla"
        case juntas = "Excel, todas en una hoja"
        case csv = "CSV, un archivo por tabla"
        var id: Self { self }
    }

    static func guardar(_ tablas: [TablaParaGuardar], formato: Formato, junto origen: URL) throws -> [URL] {
        let carpeta = origen.deletingLastPathComponent(), base = origen.nombreSinExtension
        if formato != .csv {
            let destino = Conversiones.libre(en: carpeta, base: "\(base)-tablas", extension: "xlsx")
            // Se escribe y se comprueba aparte: si algo no coincide, no queda nada.
            let temporal = carpeta.appendingPathComponent(".\(UUID().uuidString).xlsx")
            defer { try? FileManager.default.removeItem(at: temporal) }
            do {
                try LibroExcel.escribir(formato == .hojas ? porHojas(tablas) : [enUna(tablas)], en: temporal)
                try FileManager.default.moveItem(at: temporal, to: destino)
            } catch let error as ErrorTablas {
                throw error
            } catch {
                throw ErrorTablas.noSeEscribe(destino.lastPathComponent)
            }
            return [destino]
        }
        var hechos: [URL] = []
        do {
            for t in tablas {
                let destino = Conversiones.libre(en: carpeta, base: "\(base)-\(t.nombre.lowercased().replacingOccurrences(of: " ", with: "-"))", extension: "csv")
                try csv(t.contenido.valores).write(to: destino, options: .atomic)
                hechos.append(destino)
            }
        } catch {
            for url in hechos { try? FileManager.default.removeItem(at: url) }
            throw ErrorTablas.noSeEscribe("\(base).csv")
        }
        return hechos
    }

    static func porHojas(_ tablas: [TablaParaGuardar]) -> [HojaExcel] {
        tablas.map { HojaExcel(nombre: "\($0.nombre) (\($0.paginas))", filas: $0.contenido.valores,
                               negrita: $0.contenido.cabecera ? [0] : [], fijarPrimera: $0.contenido.cabecera) }
    }

    /// Una debajo de otra, cada una con su nombre encima.
    static func enUna(_ tablas: [TablaParaGuardar]) -> HojaExcel {
        var hoja = HojaExcel(nombre: "Tablas", filas: [])
        for t in tablas {
            if !hoja.filas.isEmpty { hoja.filas.append([]) }
            hoja.negrita.insert(hoja.filas.count)
            hoja.filas.append([.texto("\(t.nombre) (\(t.paginas))")])
            if t.contenido.cabecera { hoja.negrita.insert(hoja.filas.count) }
            hoja.filas += t.contenido.valores
        }
        return hoja
    }

    /// Como lo espera un Excel en español: punto y coma entre celdas, coma en los
    /// decimales y UTF-8 con su marca al principio para que lea bien las tildes.
    static func csv(_ filas: [[ValorCelda]]) -> Data {
        let lineas = filas.map { fila in
            fila.map { valor -> String in
                var t: String
                switch valor {
                case let .numero(n, formato):
                    var sinMiles = formato
                    sinMiles.miles = false
                    t = ConversorValores.visible(.numero(n, sinMiles))
                case let .texto(texto):
                    t = texto
                    // En un CSV Excel ejecutaría como fórmula lo que empieza así.
                    if let p = t.first, "=@".contains(p) || ("+-".contains(p) && t.contains { "(|!".contains($0) }) { t = "'" + t }
                default: t = ConversorValores.visible(valor)
                }
                return t.contains { ";\"\n\r".contains($0) } ? "\"" + t.replacingOccurrences(of: "\"", with: "\"\"") + "\"" : t
            }.joined(separator: ";")
        }
        return Data([0xEF, 0xBB, 0xBF]) + Data((lineas.joined(separator: "\r\n") + "\r\n").utf8)
    }
}
