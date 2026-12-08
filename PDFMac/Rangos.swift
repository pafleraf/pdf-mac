import Foundation

/// Interpreta rangos de páginas escritos a mano, como «1-3, 5, 8-».
/// Las páginas empiezan en 1. «8-» significa de la 8 hasta el final.
enum Rangos {
    enum Error: LocalizedError, Equatable {
        case vacio
        case noEntendido(String)
        case fueraDeRango(String, total: Int)
        case alReves(String)

        var errorDescription: String? {
            switch self {
            case .vacio: "Escribe al menos una página o un rango, por ejemplo «1-3, 5»."
            case let .noEntendido(texto): "No se entiende «\(texto)». Usa números y guiones, por ejemplo «1-3, 5, 8-»."
            case let .fueraDeRango(texto, total): "«\(texto)» se sale del documento, que tiene \(total) páginas."
            case let .alReves(texto): "«\(texto)» está al revés: el primer número debe ser el menor."
            }
        }
    }

    static func interpretar(_ texto: String, total: Int) throws(Error) -> [ClosedRange<Int>] {
        let trozos = texto
            .split(whereSeparator: { $0 == "," || $0 == ";" })
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        guard !trozos.isEmpty else { throw .vacio }
        return try trozos.map { trozo throws(Error) in try rango(trozo, total: total) }
    }

    private static func rango(_ trozo: String, total: Int) throws(Error) -> ClosedRange<Int> {
        // Admite guion normal, guion largo y raya, que el corrector a veces cambia.
        let partes = trozo.split(separator: /\s*[-–—]\s*/, omittingEmptySubsequences: false)
            .map { $0.trimmingCharacters(in: .whitespaces) }
        let inicio: Int
        let fin: Int
        switch partes.count {
        case 1:
            guard let n = Int(partes[0]) else { throw .noEntendido(trozo) }
            inicio = n; fin = n
        case 2:
            guard let a = Int(partes[0]) else { throw .noEntendido(trozo) }
            if partes[1].isEmpty {
                inicio = a; fin = total
            } else {
                guard let b = Int(partes[1]) else { throw .noEntendido(trozo) }
                inicio = a; fin = b
            }
        default:
            throw .noEntendido(trozo)
        }
        guard inicio >= 1, fin <= total, inicio <= total else { throw .fueraDeRango(trozo, total: total) }
        guard inicio <= fin else { throw .alReves(trozo) }
        return inicio...fin
    }

    /// Grupos de `tamano` páginas seguidas: 1-3, 4-6, 7.
    static func bloques(de tamano: Int, total: Int) -> [ClosedRange<Int>] {
        guard tamano > 0, total > 0 else { return [] }
        return stride(from: 1, through: total, by: tamano).map { $0...min($0 + tamano - 1, total) }
    }
}
