#!/usr/bin/env swift
// Genera PDF de prueba variados para medir compresión y compatibilidad.
// Uso: swift scripts/generar-corpus.swift [carpeta-destino]
// Por defecto escribe en pruebas/corpus/generados. Es determinista: mismo
// resultado en cada ejecución.

import CoreGraphics
import CoreImage
import CoreText
import Foundation
import ImageIO
import UniformTypeIdentifiers

let destino = URL(fileURLWithPath: CommandLine.arguments.count > 1
    ? CommandLine.arguments[1] : "pruebas/corpus/generados")
try FileManager.default.createDirectory(at: destino, withIntermediateDirectories: true)

let a4 = CGRect(x: 0, y: 0, width: 595.28, height: 841.89)
let margen: CGFloat = 56
let rgb = CGColorSpace(name: CGColorSpace.sRGB)!
let gris = CGColorSpace(name: CGColorSpace.genericGrayGamma2_2)!
let cmyk = CGColorSpace(name: CGColorSpace.genericCMYK)!
let ci = CIContext(options: [.workingColorSpace: rgb])

// MARK: - Utilidades

/// Generador pseudoaleatorio con semilla, para que el corpus sea reproducible.
struct Aleatorio: RandomNumberGenerator {
    var estado: UInt64
    mutating func next() -> UInt64 {
        estado = estado &* 6364136223846793005 &+ 1442695040888963407
        return estado
    }
}

func crearPDF(_ nombre: String, paginas: Int, dibujar: (CGContext, Int) -> Void) -> URL {
    var caja = a4
    let url = destino.appendingPathComponent(nombre)
    let info = [kCGPDFContextTitle: nombre, kCGPDFContextCreator: "PDF Mac · corpus"] as CFDictionary
    guard let ctx = CGContext(url as CFURL, mediaBox: &caja, info) else { fatalError("No se pudo crear \(nombre)") }
    for i in 0..<paginas {
        ctx.beginPDFPage(nil)
        dibujar(ctx, i)
        ctx.endPDFPage()
    }
    ctx.closePDF()
    return url
}

func dibujarTexto(_ texto: String, en rect: CGRect, ctx: CGContext, fuente: String = "Helvetica", tamano: CGFloat = 11) {
    let font = CTFontCreateWithName(fuente as CFString, tamano, nil)
    let atributos = [NSAttributedString.Key(kCTFontAttributeName as String): font]
    let cadena = NSAttributedString(string: texto, attributes: atributos)
    let marco = CTFramesetterCreateFrame(
        CTFramesetterCreateWithAttributedString(cadena),
        CFRange(location: 0, length: 0), CGPath(rect: rect, transform: nil), nil)
    CTFrameDraw(marco, ctx)
}

let parrafo = """
La paciente acude a revisión programada. Refiere mejoría parcial del dolor articular \
desde el último ajuste de tratamiento, con rigidez matutina de unos treinta minutos. \
No presenta fiebre ni otros síntomas generales. Se revisan analíticas recientes, \
se comentan dudas sobre la administración subcutánea y se refuerza la educación \
sobre signos de alarma. Próxima cita en tres meses, antes si empeora. \
(Texto ficticio de relleno para pruebas.)
"""

func textoPagina(_ n: Int) -> String {
    "Página \(n + 1)\n\n" + Array(repeating: parrafo, count: 7).joined(separator: "\n\n")
}

/// Imagen con aspecto de fotografía: degradado, manchas suaves y algo de grano.
/// El grano importa: es lo que hace que una foto real no comprima como un dibujo.
func imagenFoto(ancho: Int, alto: Int, semilla: Int) -> CGImage {
    let rect = CGRect(x: 0, y: 0, width: ancho, height: alto)
    let ruido = CIFilter(name: "CIRandomGenerator")!.outputImage!
        .transformed(by: .init(translationX: CGFloat(semilla * 977), y: CGFloat(semilla * 131)))
    let manchas = ruido.transformed(by: .init(scaleX: 60, y: 60)).applyingGaussianBlur(sigma: 45)
    let tonos: [(CIColor, CIColor)] = [
        (CIColor(red: 0.15, green: 0.35, blue: 0.65), CIColor(red: 0.95, green: 0.75, blue: 0.5)),
        (CIColor(red: 0.2, green: 0.45, blue: 0.2), CIColor(red: 0.85, green: 0.9, blue: 0.95)),
        (CIColor(red: 0.5, green: 0.2, blue: 0.3), CIColor(red: 0.95, green: 0.85, blue: 0.7)),
    ]
    let (c0, c1) = tonos[semilla % tonos.count]
    let degradado = CIFilter(name: "CILinearGradient", parameters: [
        "inputPoint0": CIVector(x: 0, y: 0), "inputPoint1": CIVector(x: CGFloat(ancho) * 0.3, y: CGFloat(alto)),
        "inputColor0": c0, "inputColor1": c1,
    ])!.outputImage!
    let base = CIFilter(name: "CISoftLightBlendMode", parameters: [
        kCIInputImageKey: manchas, kCIInputBackgroundImageKey: degradado,
    ])!.outputImage!
    let grano = CIFilter(name: "CIColorMatrix", parameters: [
        kCIInputImageKey: ruido,
        "inputRVector": CIVector(x: 0.008, y: 0, z: 0, w: 0),
        "inputGVector": CIVector(x: 0, y: 0.008, z: 0, w: 0),
        "inputBVector": CIVector(x: 0, y: 0, z: 0.008, w: 0),
        "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 0),
        "inputBiasVector": CIVector(x: -0.004, y: -0.004, z: -0.004, w: 1),
    ])!.outputImage!
    let foto = CIFilter(name: "CIAdditionCompositing", parameters: [
        kCIInputImageKey: grano, kCIInputBackgroundImageKey: base,
    ])!.outputImage!.cropped(to: rect)
    return ci.createCGImage(foto, from: rect, format: .RGBA8, colorSpace: rgb)!
}

/// Recodifica una imagen como JPEG y la devuelve como CGImage respaldada por
/// esos datos JPEG, de modo que Quartz la incrusta tal cual (DCTDecode),
/// igual que hace un móvil o un escáner que guarda en JPEG.
func comoJPEG(_ imagen: CGImage, calidad: Double) -> CGImage {
    let datos = NSMutableData()
    let dest = CGImageDestinationCreateWithData(datos, UTType.jpeg.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(dest, imagen, [kCGImageDestinationLossyCompressionQuality: calidad] as CFDictionary)
    CGImageDestinationFinalize(dest)
    let fuente = CGImageSourceCreateWithData(datos, nil)!
    return CGImageSourceCreateImageAtIndex(fuente, 0, nil)!
}

func convertir(_ imagen: CGImage, a espacio: CGColorSpace) -> CGImage {
    let componentes = espacio.numberOfComponents
    let ctx = CGContext(data: nil, width: imagen.width, height: imagen.height, bitsPerComponent: 8,
                        bytesPerRow: imagen.width * componentes, space: espacio,
                        bitmapInfo: CGImageAlphaInfo.none.rawValue)!
    ctx.draw(imagen, in: CGRect(x: 0, y: 0, width: imagen.width, height: imagen.height))
    return ctx.makeImage()!
}

/// Simula una página escaneada a 300 ppp: papel no del todo blanco, texto
/// algo torcido y motas de suciedad.
func paginaEscaneada(_ n: Int) -> CGImage {
    let escala: CGFloat = 300 / 72
    let ancho = Int(a4.width * escala), alto = Int(a4.height * escala)
    let ctx = CGContext(data: nil, width: ancho, height: alto, bitsPerComponent: 8,
                        bytesPerRow: ancho, space: gris, bitmapInfo: CGImageAlphaInfo.none.rawValue)!
    ctx.setFillColor(gray: 0.95, alpha: 1)
    ctx.fill(CGRect(x: 0, y: 0, width: ancho, height: alto))
    ctx.scaleBy(x: escala, y: escala)
    ctx.rotate(by: 0.006 * CGFloat(n % 2 == 0 ? 1 : -1))
    ctx.setFillColor(gray: 0.12, alpha: 1)
    dibujarTexto(textoPagina(n), en: a4.insetBy(dx: margen, dy: margen), ctx: ctx, fuente: "Times New Roman", tamano: 12)
    var azar = Aleatorio(estado: UInt64(n + 1))
    for _ in 0..<4000 {
        let x = CGFloat.random(in: 0..<a4.width, using: &azar)
        let y = CGFloat.random(in: 0..<a4.height, using: &azar)
        ctx.setFillColor(gray: CGFloat.random(in: 0.5...0.85, using: &azar), alpha: 1)
        ctx.fillEllipse(in: CGRect(x: x, y: y, width: 0.4, height: 0.4))
    }
    return ctx.makeImage()!
}

func dibujarGrafico(ctx: CGContext, en rect: CGRect, semilla: Int) {
    var azar = Aleatorio(estado: UInt64(semilla + 100))
    ctx.setStrokeColor(gray: 0.3, alpha: 1)
    ctx.setLineWidth(0.8)
    ctx.stroke(rect)
    let barras = 12
    let anchoBarra = rect.width / CGFloat(barras * 2)
    for i in 0..<barras {
        let h = CGFloat.random(in: 0.2...0.95, using: &azar) * rect.height
        ctx.setFillColor(red: 0.2, green: 0.4 + CGFloat(i) * 0.03, blue: 0.75, alpha: 1)
        ctx.fill(CGRect(x: rect.minX + anchoBarra * (CGFloat(i) * 2 + 0.5), y: rect.minY, width: anchoBarra, height: h))
    }
}

func ajustar(_ tamano: CGSize, en rect: CGRect) -> CGRect {
    let f = min(rect.width / tamano.width, rect.height / tamano.height)
    let w = tamano.width * f, h = tamano.height * f
    return CGRect(x: rect.midX - w / 2, y: rect.midY - h / 2, width: w, height: h)
}

// MARK: - Documentos

var generados: [URL] = []
let util = a4.insetBy(dx: margen, dy: margen)

// 1. Solo texto vectorial: ya debería ocupar poco; sirve de control.
generados.append(crearPDF("01-texto.pdf", paginas: 12) { ctx, n in
    dibujarTexto(textoPagina(n), en: util, ctx: ctx, fuente: n % 2 == 0 ? "Helvetica" : "Georgia")
})

// 2. Fotos de móvil (12 MP, JPEG calidad 0,85), una por página.
generados.append(crearPDF("02-fotos-movil.pdf", paginas: 6) { ctx, n in
    let foto = comoJPEG(imagenFoto(ancho: 4032, alto: 3024, semilla: n), calidad: 0.85)
    ctx.draw(foto, in: ajustar(CGSize(width: foto.width, height: foto.height),
                               en: util.divided(atDistance: 80, from: .minYEdge).remainder))
    dibujarTexto("Foto \(n + 1) de 6", en: CGRect(x: margen, y: margen, width: 300, height: 40), ctx: ctx)
})

// 3. Escaneo en gris a 300 ppp guardado sin pérdida (típico de escáner de oficina).
generados.append(crearPDF("03-escaneado-gris.pdf", paginas: 4) { ctx, n in
    ctx.draw(paginaEscaneada(n), in: a4)
})

// 4. Mixto: texto, gráfico vectorial e imagen RGB sin comprimir (Flate).
generados.append(crearPDF("04-mixto.pdf", paginas: 6) { ctx, n in
    let (arriba, abajo) = util.divided(atDistance: util.height * 0.45, from: .maxYEdge)
    let foto = imagenFoto(ancho: 2000, alto: 1500, semilla: n + 10)
    ctx.draw(foto, in: ajustar(CGSize(width: 2000, height: 1500), en: arriba.insetBy(dx: 0, dy: 8)))
    let (grafico, texto) = abajo.divided(atDistance: 180, from: .maxYEdge)
    dibujarGrafico(ctx: ctx, en: grafico.insetBy(dx: 0, dy: 10), semilla: n)
    dibujarTexto(parrafo + "\n\n" + parrafo, en: texto, ctx: ctx, tamano: 10)
})

// 5. Para imprenta: imágenes CMYK a 300 ppp y colores vectoriales CMYK.
generados.append(crearPDF("05-cmyk-imprenta.pdf", paginas: 2) { ctx, n in
    let foto = convertir(imagenFoto(ancho: 2067, alto: 1500, semilla: n + 20), a: cmyk)
    ctx.draw(foto, in: CGRect(x: margen, y: a4.height / 2, width: util.width, height: util.width * 1500 / 2067))
    ctx.setFillColorSpace(cmyk)
    for i in 0..<4 {
        var c: [CGFloat] = [0, 0, 0, 0, 1]
        c[i] = 1
        ctx.setFillColor(c)
        ctx.fill(CGRect(x: margen + CGFloat(i) * 120, y: 200, width: 100, height: 100))
    }
    ctx.setFillColor(gray: 0, alpha: 1)
    dibujarTexto("Prueba CMYK, página \(n + 1)", en: CGRect(x: margen, y: 120, width: 400, height: 40), ctx: ctx, tamano: 14)
})

// 6. Dañado: el mixto cortado al 60 %. La app debe detectarlo o repararlo, nunca colgarse.
let mixto = try Data(contentsOf: destino.appendingPathComponent("04-mixto.pdf"))
let danado = destino.appendingPathComponent("06-danado.pdf")
try mixto.prefix(mixto.count * 6 / 10).write(to: danado)
generados.append(danado)

/// Un escaneo mal hecho a 200 ppp: torcido, con borde negro, sombra y grano.
func escaneoTorcido(_ n: Int) -> CGImage {
    let escala: CGFloat = 200 / 72
    let ancho = Int(a4.width * escala), alto = Int(a4.height * escala)
    let ctx = CGContext(data: nil, width: ancho, height: alto, bitsPerComponent: 8, bytesPerRow: ancho * 4, space: rgb,
                        bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    ctx.setFillColor(gray: 0.05, alpha: 1)
    ctx.fill(CGRect(x: 0, y: 0, width: ancho, height: alto))
    ctx.scaleBy(x: escala, y: escala)
    ctx.translateBy(x: a4.midX, y: a4.midY)
    ctx.rotate(by: [-2.3, 1.7, 3.4, -1.2, 0.8, -4.5][n] * .pi / 180)
    ctx.translateBy(x: -a4.midX, y: -a4.midY)
    ctx.saveGState()
    ctx.clip(to: a4.insetBy(dx: 10, dy: 10))
    let papel = CGGradient(colorsSpace: rgb, colors: [CGColor(red: 0.95, green: 0.93, blue: 0.88, alpha: 1), CGColor(red: 0.62, green: 0.6, blue: 0.56, alpha: 1)] as CFArray, locations: [0, 1])!
    ctx.drawLinearGradient(papel, start: CGPoint(x: 110, y: 720), end: CGPoint(x: a4.maxX, y: 36), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    ctx.restoreGState()
    let hoja = a4.insetBy(dx: margen, dy: margen)
    func lapiz() {
        ctx.setStrokeColor(gray: 0.3, alpha: 0.25)
        ctx.move(to: CGPoint(x: 110, y: 90))
        for i in 1...30 { ctx.addLine(to: CGPoint(x: 110 + i * 4, y: 90 + i % 2 * 16)) }
        ctx.strokePath()
    }
    switch n {
    case 0, 5: // Texto, sello y una firma a lápiz.
        dibujarTexto(parrafo + "\n\n" + parrafo + "\n\n" + parrafo, en: hoja.divided(atDistance: 560, from: .maxYEdge).slice, ctx: ctx, fuente: "Times New Roman", tamano: 12)
        ctx.setStrokeColor(red: 0.2, green: 0.3, blue: 0.75, alpha: 0.6)
        ctx.setLineWidth(2)
        ctx.strokeEllipse(in: CGRect(x: 400, y: 80, width: 95, height: 60))
        ctx.setLineWidth(1)
        lapiz()
    case 1: // Con una foto.
        let (arriba, abajo) = hoja.divided(atDistance: 330, from: .maxYEdge)
        ctx.draw(imagenFoto(ancho: 1200, alto: 900, semilla: 31), in: ajustar(CGSize(width: 1200, height: 900), en: arriba))
        dibujarTexto(parrafo + "\n\n" + parrafo, en: abajo.insetBy(dx: 0, dy: 20), ctx: ctx, tamano: 11)
    case 2: dibujarGrafico(ctx: ctx, en: hoja.insetBy(dx: 20, dy: 200), semilla: 5)
    case 4: lapiz() // Casi vacía; la 4.ª lo está del todo.
    default: break
    }
    let datos = ctx.data!.assumingMemoryBound(to: UInt8.self)
    var azar = Aleatorio(estado: UInt64(n + 41))
    for i in 0..<ancho * alto {
        let grano = Int(azar.next() >> 60) - 8
        for k in 0..<3 { datos[i * 4 + k] = UInt8(clamping: Int(datos[i * 4 + k]) + grano) }
    }
    return ctx.makeImage()!
}

// 7. Escaneo torcido para «Mejorar escaneos»: la 4.ª página va vacía y la 5.ª solo lleva lápiz.
generados.append(crearPDF("07-escaneado-torcido.pdf", paginas: 6) { ctx, n in
    ctx.draw(comoJPEG(escaneoTorcido(n), calidad: 0.8), in: a4)
})

for url in generados {
    let bytes = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int) ?? 0
    print(url.lastPathComponent.padding(toLength: 24, withPad: " ", startingAt: 0) + String(format: "%8.2f MB", Double(bytes) / 1_048_576))
}
